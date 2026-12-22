-- 102: cierres seguros (repaso de cuentas del 22-12). Va DESPUES de 100 y 101; se puede ejecutar varias veces. Prueba: 102_prueba.sql.
--  1) UN AVISO DEL CHAT NO PARA LOS CIERRES. El resumen semanal podia pasar de 500 letras: pay_week fallaba, y con ella todos los pagos
--     (y apostar, que tambien la llama). Ahora el resumen se parte en varios mensajes, y en sync_close cada parte y cada partido van por
--     separado: lo que falle se deshace solo, se reintenta en la siguiente pasada y sale en 'fallos' (sync.mjs lo escribe en el registro).
--  2) UN FINAL YA GUARDADO NO CAMBIA (salvo lo que dice el 6). Entre sync_push y sync_close una lectura vieja podia devolverlo a 'live' o cambiar el ganador.
--     Un final sin ganador no se guarda: settle_match lo devolveria todo.
--  5) RETOS. challenge_create, challenge_join y challenge_answer bloquean el partido (FOR SHARE, como place_bet en 093) despues del
--     candado del jugador: el cierre espera a que la apuesta entre y la paga con las demas.
--  6) NBA SIN HOJA DE JUGADORES. Un final sin la hoja entera (details.bxok = true y details.bx con jugadores) paga ganador,
--     handicap y total, tambien dentro de las combinadas; solo esperan las apuestas a jugadores (antes se devolvian a las 8 h).
--     Mientras espera, sync_push admite la hoja entera con el resultado que traiga (lo que siga abierto se paga con ese; lo ya pagado
--     no se toca) o que el proveedor lo anule. sync_vencidos devuelve tambien esos partidos a los 3 dias, para volver a pedirla.
--     Si la hoja no va a llegar, las de jugadores se devuelven a mano:
--       update matches set details = details || '{"sin_hoja": true}' where id = '...' and not settled and status = 'final';
-- (3, 4 y 7 son del sincronizador: sync/resultado.mjs. Un aplazado ya no se devuelve solo, ni a los 3 dias.) Si uno no se va a
-- jugar y el proveedor no lo anula, se anula a mano y el siguiente cierre lo devuelve todo:
--   update matches set status = 'canceled', updated_at = now() where id = '...' and not settled and status in ('scheduled', 'live');
-- Apuestas que ya se quedaran abiertas por el fallo 5 (solo mirar):
--   select b.id, b.match_id, b.challenge_id from bets b join matches m on m.id = b.match_id where b.status = 'open' and m.settled;

-- ---------- 6) final de la NBA que aun espera la hoja de jugadores ----------
-- la hoja vale si viene marcada como entera y trae jugadores: una vacia, o que no es un objeto, es como si no hubiera llegado
create or replace function nba_hoja(d jsonb) returns boolean
language sql immutable set search_path = public as $$
  select coalesce(d ->> 'bxok' = 'true' and jsonb_typeof(d -> 'bx') = 'object' and d -> 'bx' <> '{}', false)
$$;
create or replace function nba_sin_hoja(m matches) returns boolean
language sql immutable set search_path = public as $$
  select m.sport = 'b' and m.status = 'final' and not nba_hoja(m.details) and (m.details ->> 'sin_hoja') is distinct from 'true'
$$;
-- lo unico que queda por cerrar son jugadores: hasta que llegue la hoja no hay nada que hacer con el partido
create or replace function nba_espera(m matches) returns boolean
language sql stable set search_path = public as $$
  select nba_sin_hoja(m)
    and not exists (select 1 from bets b where b.match_id = m.id and b.status = 'open' and b.pick !~ '^J')
    and not exists (select 1 from combo_legs l join combos c on c.id = l.combo_id
                     where l.match_id = m.id and c.status = 'open' and l.result is null and l.pick !~ '^J')
    and (exists (select 1 from bets b where b.match_id = m.id and b.status = 'open')
      or exists (select 1 from combo_legs l join combos c on c.id = l.combo_id
                  where l.match_id = m.id and c.status = 'open' and l.result is null))
$$;
revoke all on function nba_hoja(jsonb), nba_sin_hoja(matches), nba_espera(matches) from public;
do $$ begin
  execute 'revoke all on function nba_hoja(jsonb), nba_sin_hoja(matches), nba_espera(matches) from anon, authenticated';
exception when others then null;
end $$;

-- ---------- 1) la paga del lunes (de 070): el resumen, en los mensajes que hagan falta ----------
create or replace function pay_week() returns int
language plpgsql security definer set search_path = public as $$
declare
  amt int := (select (value #>> '{}')::int from settings where key = 'weekly_amount');
  wk date := madrid_week();
  ini timestamptz := ((wk - 7)::timestamp at time zone 'Europe/Madrid');
  fin timestamptz := (wk::timestamp at time zone 'Europe/Madrid');
  res text := '';
  p record;
begin
  if wk < (select (value #>> '{}')::date from settings where key = 'season_start') then return 0; end if;
  if exists (select 1 from chat where player is null and body like 'Paga del lunes%' and created_at >= fin) then return 0; end if;
  perform pg_advisory_xact_lock(hashtext('pay_week'));      -- dos llamadas a la vez no escriben el aviso dos veces
  if exists (select 1 from chat where player is null and body like 'Paga del lunes%' and created_at >= fin) then return 0; end if;
  -- lo ganado o perdido la semana pasada por cada uno, sin contar la paga
  -- 102: el chat admite 500 letras; al llegar a 450 sigue en otro mensaje
  for p in select left(pl.name, 400) || ' ' || case when t.neto >= 0 then '▲' else '▼' end || fmt_int(least(abs(t.neto), 2147483647)::int) as trozo
             from players pl
             join (select player, sum(amount) as neto from ledger
                   where kind in ('apuesta','premio','devolucion') and created_at >= ini and created_at < fin group by player) t on t.player = pl.id
            order by t.neto desc, pl.id loop
    if res <> '' and char_length(res) + char_length(p.trozo) > 450 then
      insert into chat(body) values ('Resumen de la semana: ' || res);
      res := '';
    end if;
    res := res || case when res = '' then '' else ' · ' end || p.trozo;
  end loop;
  if res <> '' then
    insert into chat(body) values ('Resumen de la semana: ' || res);
  end if;
  insert into chat(body) values ('Paga del lunes: +' || fmt_int(amt) || ' para cada uno. Reclámala en Recompensas');
  if to_regproc('aviso_nuevo') is not null then
    for p in select id from players loop
      perform aviso_nuevo(p.id, 'paga', 'Ya puedes reclamar la paga del lunes', '+' || fmt_int(amt) || ' en Recompensas. Si no la reclamas esta semana, se pierde',
        'Your Monday pay is ready', '+' || fmt_en(amt) || ' in Rewards. If you do not claim it this week, it is gone', 'inicio');
    end loop;
  end if;
  perform bump();
  return 0;
end $$;

-- ---------- 5) retos (de 066) con el partido bloqueado y la hora de verdad ----------
create or replace function challenge_create(p_match text, p_to uuid, p_pick text, p_stake int) returns bigint
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); m matches; bal int; cid bigint;
begin
  if me is null or not is_player() then raise exception 'Tienes que entrar primero'; end if;
  if p_to is not null and (p_to = me or not exists (select 1 from players where id = p_to)) then raise exception 'Elige a un amigo'; end if;
  if p_stake is null or p_stake < 1 then raise exception 'El reto mínimo es 1'; end if;
  if p_stake > 100000 then raise exception 'El reto máximo es 100.000'; end if;
  if exists (select 1 from matches where id = p_match and (status <> 'scheduled' or starts_at <= clock_timestamp())) then raise exception 'Ese partido ya ha empezado'; end if;   -- quien llega tarde no espera a ningun candado
  perform pay_week();
  perform pg_advisory_xact_lock(hashtext(me::text));
  select * into m from matches where id = p_match for share;   -- 102: el cierre del partido espera a que esta apuesta entre
  if not found or m.status <> 'scheduled' or m.starts_at <= clock_timestamp() then raise exception 'Ese partido ya ha empezado'; end if;
  if p_pick is null or p_pick not in ('1','X','2') or (p_pick = 'X' and m.odds_x is null) then raise exception 'Elige 1, X o 2'; end if;
  select coalesce(sum(amount), 0) into bal from ledger where player = me;
  if p_stake > bal then raise exception 'No tienes saldo suficiente: te quedan %', fmt_int(bal); end if;
  insert into challenges(match_id, from_player, to_player, from_pick, stake, v2) values (p_match, me, p_to, p_pick, p_stake, true) returning id into cid;
  perform reto_apuesta(cid, me, m, p_pick, p_stake, case when p_to is null then 'Reto abierto: ' else 'Reto a ' || pname(p_to) || ': ' end);
  insert into chat(body)
    values (pname(me) || case when p_to is null then ' abre un reto para cualquiera: ' else ' reta a ' || pname(p_to) || ': ' end
            || m.home || ' vs ' || m.away || ', ' || fmt_int(p_stake) || ' a ' || pick_name(m, p_pick) || ' ' || fmt_odds(mk_cuota(m, p_pick)));
  perform bump();
  return cid;
end $$;

create or replace function challenge_join(p_id bigint, p_pick text) returns void
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); c challenges; m matches; bal int; n int; ya int;
begin
  if me is null or not is_player() then raise exception 'Tienes que entrar primero'; end if;
  select * into c from challenges where id = p_id for update;
  if not found then raise exception 'Ese reto no existe'; end if;
  if c.status not in ('pending', 'accepted') then raise exception 'Ese reto está cerrado'; end if;
  if c.status = 'pending' and c.to_player is not null then
    raise exception '%', case when c.to_player = me then 'Ese reto es para ti: acéptalo' else 'Ese reto es para otro amigo' end;
  end if;
  if c.from_player = me then raise exception 'No puedes entrar en tu propio reto'; end if;
  select count(*) into ya from challenge_entries(c.id) x where x.player = me;
  if ya > 0 or c.to_player = me then raise exception 'Ya estás dentro de este reto'; end if;
  if exists (select 1 from matches where id = c.match_id and (status <> 'scheduled' or starts_at <= clock_timestamp())) then raise exception 'Ese partido ya ha empezado'; end if;
  perform pay_week();
  perform pg_advisory_xact_lock(hashtext(me::text));
  select * into m from matches where id = c.match_id for share;   -- 102: el cierre del partido espera a que esta apuesta entre
  if m.status <> 'scheduled' or m.starts_at <= clock_timestamp() then raise exception 'Ese partido ya ha empezado'; end if;
  if p_pick is null or p_pick not in ('1','X','2') or (p_pick = 'X' and m.odds_x is null) then raise exception 'Elige un resultado válido'; end if;
  select coalesce(sum(amount), 0) into bal from ledger where player = me;
  if c.stake > bal then raise exception 'No tienes saldo suficiente: te quedan %', fmt_int(bal); end if;
  if c.status = 'pending' and p_pick <> c.from_pick then
    update challenges set status = 'accepted', to_player = me, to_pick = p_pick where id = c.id;
  else
    insert into challenge_players(challenge_id, player, pick) values (c.id, me, p_pick);
  end if;
  select count(*) into n from challenge_entries(c.id);
  if c.v2 then
    perform reto_apuesta(c.id, me, m, p_pick, c.stake, 'Reto de ' || pname(c.from_player) || ': ');
  else
    insert into ledger(player, amount, kind, note) values (me, -c.stake, 'apuesta', 'Reto de ' || pname(c.from_player) || ': ' || pick_name(m, p_pick));
  end if;
  insert into chat(body) values (pname(me) || ' entra en el reto de ' || pname(c.from_player) || ': ' || pick_name(m, p_pick) || ', ' || fmt_int(c.stake * n) || ' en juego');
  perform bump();
end $$;

create or replace function challenge_answer(p_id bigint, p_accept boolean, p_pick text default null) returns void
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); c challenges; m matches; bal int;
begin
  if me is null or not is_player() then raise exception 'Tienes que entrar primero'; end if;
  select * into c from challenges where id = p_id for update;
  if not found or c.to_player is distinct from me then raise exception 'Ese reto no es para ti'; end if;
  if c.status <> 'pending' then raise exception 'Ese reto ya está cerrado'; end if;
  select * into m from matches where id = c.match_id;
  if not p_accept then
    update challenges set status = 'declined', settled_at = now() where id = c.id;
    if c.v2 then
      insert into chat(body) values (pname(me) || ' no acepta el reto de ' || pname(c.from_player) || ' (' || m.home || ' vs ' || m.away || '): su apuesta sigue en pie');
    else
      insert into ledger(player, amount, kind, note) values (c.from_player, c.stake, 'devolucion', 'Reto rechazado por ' || pname(me));
      insert into chat(body) values (pname(me) || ' no acepta el reto de ' || pname(c.from_player) || ' (' || m.home || ' vs ' || m.away || ')');
    end if;
    perform bump(); return;
  end if;
  if exists (select 1 from matches where id = c.match_id and (status <> 'scheduled' or starts_at <= clock_timestamp())) then raise exception 'Ese partido ya ha empezado'; end if;
  perform pay_week();
  perform pg_advisory_xact_lock(hashtext(me::text));
  select * into m from matches where id = c.match_id for share;   -- 102: el cierre del partido espera a que esta apuesta entre
  if m.status <> 'scheduled' or m.starts_at <= clock_timestamp() then raise exception 'Ese partido ya ha empezado'; end if;
  if p_pick is null or p_pick = c.from_pick or p_pick not in ('1','X','2') or (p_pick = 'X' and m.odds_x is null) then raise exception 'Elige un resultado distinto al suyo'; end if;
  select coalesce(sum(amount), 0) into bal from ledger where player = me;
  if c.stake > bal then raise exception 'No tienes saldo suficiente: te quedan %', fmt_int(bal); end if;
  update challenges set status = 'accepted', to_pick = p_pick where id = c.id;
  if c.v2 then
    perform reto_apuesta(c.id, me, m, p_pick, c.stake, 'Reto de ' || pname(c.from_player) || ': ');
  else
    insert into ledger(player, amount, kind, note) values (me, -c.stake, 'apuesta', 'Reto de ' || pname(c.from_player) || ': ' || pick_name(m, p_pick));
  end if;
  insert into chat(body) values (pname(me) || ' acepta el reto de ' || pname(c.from_player) || ': ' || pick_name(m, c.from_pick) || ' contra ' || pick_name(m, p_pick) || ', ' || fmt_int(c.stake * 2) || ' en juego');
  perform bump();
end $$;

-- ---------- 6) combinadas (de 067): sin la hoja, las patas de jugadores siguen sin resultado ----------
create or replace function combo_resuelve(p_match text) returns int
language plpgsql security definer set search_path = public as $$
declare m matches; c combos; n int := 0; pend int; perd int; gan int; prod numeric; pay int; nm text; npart int;
begin
  select * into m from matches where id = p_match;
  if not found or m.status not in ('final', 'canceled') then return 0; end if;
  update combo_legs l set result = mk_resultado(m, l.pick)
    where l.match_id = p_match and l.result is null and not (nba_sin_hoja(m) and l.pick ~ '^J');
  for c in select * from combos where status = 'open' and id in (select combo_id from combo_legs where match_id = p_match) order by id for update loop
    select count(*) filter (where result is null), count(*) filter (where result = 'lost'), count(*) filter (where result = 'won'), count(distinct match_id)
      into pend, perd, gan, npart from combo_legs where combo_id = c.id;
    nm := (select name from players where id = c.player);
    if perd > 0 then
      update combos set status = 'lost', settled_at = now() where id = c.id;
      insert into chat(body) values (nm || ' perdió una combinada de ' || fmt_int(c.stake));
    elsif pend = 0 and gan = 0 then
      update combos set status = 'void', payout = c.stake, settled_at = now() where id = c.id;
      insert into ledger(player, amount, kind, note) values (c.player, c.stake, 'devolucion', 'Combinada anulada');
    elsif pend = 0 then
      -- las acertadas (las anuladas no cuentan, ni para la cuota ni para el recorte); nunca menos de lo apostado
      select cmb_total(array_agg(odds order by match_id, pick), array_agg(match_id order by match_id, pick)) into prod
        from combo_legs where combo_id = c.id and result = 'won';
      prod := greatest(prod, 1);
      pay := round(c.stake * prod)::int;
      update combos set status = 'won', payout = pay, settled_at = now() where id = c.id;
      insert into ledger(player, amount, kind, note) values (c.player, pay, 'premio', 'Combinada · cuota ' || fmt_odds(prod));
      insert into chat(body) values (nm || ' ganó ' || fmt_int(pay) || ' con una combinada de ' || cmb_que(pend + gan + perd, npart));
    end if;
    n := n + 1;
  end loop;
  if n > 0 then perform bump(); end if;
  return n;
end $$;

-- ---------- 6) pagar (de 052): sin la hoja de la NBA, las de jugadores esperan ----------
create or replace function settle_match(p_match text) returns int
language plpgsql security definer set search_path = public as $$
declare m matches; b record; n int := 0; res text; extra numeric := 1; pay int; r text; vs text; sin_hoja boolean;
begin
  select * into m from matches where id = p_match for update;
  if not found or m.settled or m.status not in ('final','canceled') then return 0; end if;
  sin_hoja := nba_sin_hoja(m);
  if (select (value #>> '{}')::boolean from settings where key = 'daily_on') and exists (select 1 from daily where match_id = p_match) then
    extra := (select (value #>> '{}')::numeric from settings where key = 'daily_bonus');
  end if;
  res := m.home || ' ' || coalesce(m.score, '') || ' ' || m.away;
  -- F1 (052): un Gran Premio no es "A vs B" (el duelo entre pilotos si)
  vs := case when m.sport = 'r' and coalesce(m.details ->> 'kind', '') <> 'duel' then m.home || ' · ' || m.away else m.home || ' vs ' || m.away end;
  if m.sport = 'r' and coalesce(m.details ->> 'kind', '') <> 'duel' then res := vs || coalesce(' · ' || nullif(m.score, ''), ''); end if;
  for b in select bets.*, p.name from bets join players p on p.id = bets.player
           where match_id = p_match and status = 'open' and not (sin_hoja and pick ~ '^J') for update of bets loop
    r := mk_resultado(m, b.pick);
    if m.status = 'canceled' or m.winner is null then
      update bets set status = 'void', payout = b.stake, settled_at = now() where id = b.id;
      insert into ledger(player, amount, kind, note, bet_id) values (b.player, b.stake, 'devolucion', 'Anulado: ' || vs, b.id);
      insert into chat(body) values (b.name || ' recupera ' || fmt_int(b.stake) || ': ' || vs || ' no se ha jugado');
    elsif r = 'void' then
      update bets set status = 'void', payout = b.stake, settled_at = now() where id = b.id;
      insert into ledger(player, amount, kind, note, bet_id)
        values (b.player, b.stake, 'devolucion', 'Anulado: ' || pick_name(m, b.pick) || ' · ' || vs, b.id);
      insert into chat(body) values (b.name || ' recupera ' || fmt_int(b.stake) || ': ' || pick_name(m, b.pick) || ' en ' || vs
        || case when m.sport = 'r' then ' no cuenta: el piloto no tomó la salida o falta el dato oficial'
                when m.sport = 'b' and b.pick ~ '^J' then ' no ha jugado o no tiene estadística'
                when m.sport = 'b' then ' ha caído justo en la línea'
                when m.sport = 'f' then ' no tiene resultado de los 90 minutos' when b.pick ~ '^W' then ' no se ha jugado' else ' no tiene una serie completa' end);
    elsif r = 'won' then
      pay := round(b.stake * b.odds * extra)::int;
      update bets set status = 'won', payout = pay, settled_at = now() where id = b.id;
      insert into ledger(player, amount, kind, note, bet_id)
        values (b.player, pay, 'premio', pick_name(m, b.pick) || ' ' || fmt_odds(b.odds) || case when extra > 1 then ' · apuesta del día' else '' end, b.id);
      insert into chat(body) values (b.name || ' ganó ' || fmt_int(pay) || ' con ' || pick_name(m, b.pick) || ' · ' || res || case when extra > 1 then ' · apuesta del día' else '' end);
    else
      update bets set status = 'lost', settled_at = now() where id = b.id;
      insert into chat(body) values (b.name || ' perdió ' || fmt_int(b.stake) || ' con ' || pick_name(m, b.pick) || ' · ' || res);
    end if;
    n := n + 1;
  end loop;
  -- 102: faltan los jugadores: se resuelve lo demas de las combinadas y el partido queda sin cerrar hasta que llegue la hoja
  if sin_hoja then
    if exists (select 1 from combo_legs l join combos c on c.id = l.combo_id
                where l.match_id = p_match and c.status = 'open' and l.result is null and l.pick !~ '^J') then
      perform combo_resuelve(p_match);
    end if;
    if nba_espera(m) then
      if n > 0 then perform bump(); end if;
      return n;
    end if;
  end if;
  update matches set settled = true where id = p_match;
  perform bump();
  return n;
end $$;

-- ---------- 6) vencidos (de 101): tambien los finales de la NBA que esperan la hoja (sync_close no los anula) ----------
create or replace function sync_vencidos(p_secret text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if p_secret is null or p_secret is distinct from (select value #>> '{}' from settings where key = 'sync_secret') then
    raise exception 'Clave de sincronización no válida';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'sport', m.sport, 'league', m.league,
                    'league_name', m.league_name, 'starts_at', m.starts_at, 'updated_at', m.updated_at,
                    'espn_event', case when m.sport = 'u' then m.details #>> '{espn,event}' end)
                    order by m.starts_at, m.id)
    from matches m where not m.settled and (m.status in ('scheduled','live') or nba_sin_hoja(m))
      and m.sport <> 'r' and m.starts_at <= now() - interval '72 hours'), '[]');
end $$;

-- ---------- 1) cerrar (de 100) ----------
create or replace function sync_close(p_secret text, p_revisados jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare mid text; rv int := 0; st int := 0; paid int; rt int; bt int; anulados text[] := '{}'; fallos text[] := '{}';
begin
  if p_secret is null or p_secret is distinct from (select value #>> '{}' from settings where key = 'sync_secret') then
    raise exception 'Clave de sincronización no válida';
  end if;
  -- 102: cada parte por separado; un fallo se deshace solo y no para los pagos
  begin paid := pay_week(); exception when others then fallos := fallos || ('pay_week: ' || sqlerrm); end;
  begin bt := bote_semanal(); exception when others then fallos := fallos || ('bote_semanal: ' || sqlerrm); end;
  begin perform pick_daily(); exception when others then fallos := fallos || ('pick_daily: ' || sqlerrm); end;
  -- Si la hora o los datos del proveedor cambiaron, se vuelve a revisar en la siguiente pasada.
  for mid in select m.id from matches m
      where not m.settled and m.status in ('scheduled','live')
        and m.sport <> 'r' and m.starts_at <= now() - interval '72 hours'
        and exists (select 1 from jsonb_to_recordset(coalesce(p_revisados, '[]'))
                         as r(id text, starts_at timestamptz, updated_at timestamptz)
                     where r.id = m.id and r.starts_at = m.starts_at and r.updated_at = m.updated_at)
      order by m.id limit 60 for update of m skip locked loop
    begin
      update matches set status = 'canceled', updated_at = now() where id = mid;
      anulados := anulados || mid;
    exception when others then fallos := fallos || ('anular ' || mid || ': ' || sqlerrm);
    end;
  end loop;
  for mid in select m.id from matches m where not m.revealed and m.status in ('live','final')
             and exists (select 1 from bets b where b.match_id = m.id) loop
    begin perform reveal_match(mid); rv := rv + 1; exception when others then fallos := fallos || ('reveal_match ' || mid || ': ' || sqlerrm); end;
  end loop;
  begin rt := settle_challenges(); exception when others then fallos := fallos || ('settle_challenges: ' || sqlerrm); end;
  begin
    update matches m set settled = true where not m.settled and m.status in ('final','canceled') and not nba_sin_hoja(m)
      and not exists (select 1 from bets b where b.match_id = m.id and b.status = 'open');
  exception when others then fallos := fallos || ('sin apuestas abiertas: ' || sqlerrm);
  end;
  -- primero los que acaban de caducar; los que solo esperan la hoja de la NBA no entran, para que no ocupen el sitio de los demas
  for mid in (select x from unnest(anulados) x) union all
             (select m.id from matches m where not m.settled and m.status in ('final','canceled') and m.id <> all (anulados) and not nba_espera(m)
               order by m.updated_at, m.id limit 60) loop
    begin st := st + settle_match(mid); exception when others then fallos := fallos || ('settle_match ' || mid || ': ' || sqlerrm); end;
  end loop;
  return jsonb_build_object('revelados', rv, 'pagadas', st, 'pagas', paid, 'retos', rt, 'bote', bt, 'anulados', cardinality(anulados),
    'fallos', to_jsonb(fallos));
end $$;

-- ---------- 2) guardar (de 100) ----------
create or replace function sync_push(p_secret text, p_rows jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare r jsonb; n int := 0;
begin
  if p_secret is null or p_secret <> (select value #>> '{}' from settings where key = 'sync_secret') then
    raise exception 'Clave de sincronización no válida';
  end if;
  for r in select * from jsonb_array_elements(coalesce(p_rows, '[]')) loop
    if exists (select 1 from matches where id = r->>'id' and (settled or status = 'canceled')) then continue; end if;
    if r->>'status' = 'final' and r->>'winner' is null then continue; end if;
    insert into matches(id, sport, league, league_name, league_logo, stage, tag, venue, home, away, home_logo, away_logo,
                        starts_at, status, score, winner, bo, details, odds_1, odds_x, odds_2, odds_src, odds_mk, updated_at)
    values (r->>'id', r->>'sport', r->>'league', r->>'league_name', r->>'league_logo', r->>'stage', r->>'tag', r->>'venue',
            r->>'home', r->>'away', r->>'home_logo', r->>'away_logo', (r->>'starts_at')::timestamptz, r->>'status', r->>'score',
            r->>'winner', (r->>'bo')::int, coalesce(r->'details', '{}'), (r->>'odds_1')::numeric, (r->>'odds_x')::numeric,
            (r->>'odds_2')::numeric, r->>'odds_src', mk_limpia(r->'odds_mk'), now())
    on conflict (id) do update set
      sport = excluded.sport, league = excluded.league, league_name = excluded.league_name, league_logo = excluded.league_logo,
      stage = excluded.stage, tag = excluded.tag, venue = excluded.venue, home = excluded.home, away = excluded.away,
      home_logo = keep_logo(matches.home_logo, excluded.home_logo), away_logo = keep_logo(matches.away_logo, excluded.away_logo),
      starts_at = excluded.starts_at, status = excluded.status,
      score = excluded.score, winner = excluded.winner, bo = excluded.bo, details = excluded.details,
      odds_1 = case when excluded.status = 'scheduled' and excluded.odds_1 is not null then excluded.odds_1 else matches.odds_1 end,
      odds_x = case when excluded.status = 'scheduled' and excluded.odds_1 is not null then excluded.odds_x else matches.odds_x end,
      odds_2 = case when excluded.status = 'scheduled' and excluded.odds_2 is not null then excluded.odds_2 else matches.odds_2 end,
      odds_src = case when excluded.status = 'scheduled' and excluded.odds_src is not null then excluded.odds_src else matches.odds_src end,
      odds_mk = case when excluded.status = 'scheduled' and excluded.odds_mk is not null then excluded.odds_mk else matches.odds_mk end,
      updated_at = now()
    -- 102: un final guardado no cambia, salvo el de la NBA que espera la hoja: admite la hoja entera, con su resultado, o que se anule
    where not matches.settled and (matches.status in ('scheduled','live')
      or (nba_sin_hoja(matches) and (excluded.status = 'canceled'
          or (excluded.status = 'final' and nba_hoja(excluded.details)))));
    if found then
      n := n + 1;
      -- el resultado puede venir corregido: las patas ya miradas de las combinadas abiertas se vuelven a mirar antes de pagar nada
      -- Con el mismo candado que toma quien las paga (combo_resuelve y el cash out): o cobra antes de la correccion, o espera y ve las
      -- patas ya sin resultado. Sin el podia leer la pata vieja y pagar mientras la correccion se guardaba.
      if r->>'sport' = 'b' and r->>'status' in ('final','canceled') then
        perform 1 from combos c where c.status = 'open'
          and c.id in (select combo_id from combo_legs where match_id = r->>'id' and result is not null) order by c.id for update;
        update combo_legs l set result = null from combos c
         where c.id = l.combo_id and c.status = 'open' and l.match_id = r->>'id' and l.result is not null;
      end if;
    end if;
  end loop;
  return n;
end $$;

-- pay_week y challenge_create vuelven a leer sin los jugadores fuera (086). Los permisos no cambian: create or replace no los toca
select gm_visibles_rehacer();
select bump();
