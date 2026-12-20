-- 093 (20-12). Apuestas: cuatro trampas que encontro la revision de Codex (puntos 2, 4, 5 y 6). PM: "cerrarlas".
-- Va DESPUES de 092. Se puede ejecutar varias veces. Prueba: 093_prueba.sql (se deshace sola, acaba en "PRUEBA SUPERADA").
-- NO cambia saldos ni apuestas ya hechas: redefine funciones y, si no hay ningun cobro doble ya apuntado, pone un indice unico.
--
-- 2) RETIRADA Y CIERRE A LA VEZ. Si el partido acababa justo cuando alguien hacia cash out de una apuesta en directo aun en revision,
--    el cierre (ex_live_fin_trg) podia leerla abierta y devolverla DESPUES de pagar la retirada: cobraba dos veces. Ahora el cierre
--    anula con un solo UPDATE que vuelve a exigir que siga abierta y devuelve solo las filas que ese UPDATE cambio. Ademas, un indice
--    unico (ledger_un_cobro_por_apuesta) impide dos cobros (premio, devolucion o cash out) de la misma apuesta pase lo que pase.
-- 4) DIRECTO DE ESPORTS CON RONDAS VIEJAS. La revision de una apuesta en directo solo miraba los mapas: una cuota sacada de un marcador
--    de rondas viejo quedaba confirmada aunque el equipo elegido hubiera ganado rondas en el stream. Ahora en Valorant y CS2:
--      * solo hay cuota en directo con el marcador de rondas del mapa en juego (CS2 no lo trae: su directo queda cerrado, como entre mapas);
--      * se anula y se devuelve si cambian los mapas o si, con el modelo de rondas de la cuota, el equipo elegido tiene ahora MAS
--        probabilidad de ganar el mapa que cuando aposto (ganar rondas, o acercarse a 13 con la misma ventaja: 10-8 a 12-10). Si baja,
--        sigue: eso no se puede aprovechar. El futbol sigue igual (cualquier gol anula).
--      * la cuota y la foto del marcador salen de la MISMA lectura del directo (se bloquea mientras se apuesta).
-- 5) APOSTAR MIENTRAS SE CIERRA EL PARTIDO. place_bet, place_live_bet y place_combo leian el partido sin bloquearlo: una apuesta podia
--    entrar con el estado de antes y quedarse fuera del pago (abierta para siempre). Y now() es la hora del principio de la transaccion,
--    aunque haya esperado un bloqueo. Ahora bloquean el partido (FOR SHARE, las combinadas en orden de id) despues del candado del
--    jugador y miran estado y hora con clock_timestamp(). El sincronizador espera a que la apuesta entre y la paga con las demas.
-- 6) CASH OUT DE ALGO YA PERDIDO. Un mapa suelto ya perdido valia 0, pero la formula le daba un minimo (el 1 % de lo que pagaria):
--    se recuperaba algo de una apuesta perdida. Ahora, con probabilidad 0 no hay cash out. Lo ya ganado sigue igual (se puede cobrar
--    antes, por debajo de lo que pagaria: no se aprovecha).

-- 2) el partido acaba con apuestas en directo aun en revision: se anulan con UN update que vuelve a exigir que sigan abiertas
-- (si una se ha retirado a la vez, ya no esta 'open' y no se devuelve) y solo se devuelve lo que ese update cambio
create or replace function ex_live_fin_trg() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.status in ('final', 'canceled') and old.status is distinct from new.status then
    with anuladas as (
      update bets set status = 'void', payout = stake, settled_at = now(), live_snap = null
       where match_id = new.id and status = 'open' and live and live_snap is not null
      returning id, player, stake)
    insert into ledger(player, amount, kind, note, bet_id)
      select player, stake, 'devolucion', 'Anulada en directo: el partido acabó antes de confirmarla', id from anuladas;
  end if;
  return new;
end $$;

-- 2) un solo cobro por apuesta (premio, devolucion o cash out). Si ya hubiera alguno doble, no se crea y se avisa (no se toca nada).
do $$
declare n int;
begin
  select count(*) into n from (select bet_id from ledger where bet_id is not null and amount > 0 group by bet_id having count(*) > 1) x;
  if n = 0 then
    execute 'create unique index if not exists ledger_un_cobro_por_apuesta on ledger(bet_id) where bet_id is not null and amount > 0';
  else
    raise notice 'db/093: % apuestas ya tienen dos cobros en el monedero; NO se crea el indice unico. Verlas: select bet_id, count(*) from ledger where bet_id is not null and amount > 0 group by 1 having count(*) > 1;', n;
  end if;
end $$;

-- 4) lo que se mira del marcador: goles en futbol; en series, mapas y rondas del mapa en juego
create or replace function ex_live_snap(p_sport text, d jsonb) returns jsonb
language sql immutable as $$
  select case when p_sport = 'f' then jsonb_build_object('h', d->>'hs', 'a', d->>'as')
              else jsonb_build_object('a', d->>'a', 'b', d->>'b', 'ra', d->>'ra', 'rb', d->>'rb') end
$$;

-- 4) la revision. Futbol: cualquier gol anula. Series: anula si cambian los mapas, si faltan rondas o si la probabilidad del elegido de
-- ganar el mapa (ex_round_win, el mismo modelo que da la cuota) es mayor que al apostar.
-- Las que se apostaron antes de esta version (sin rondas en la foto) se revisan como antes, solo por mapas.
create or replace function ex_live_revisa(p_match text) returns int
language plpgsql security definer set search_path = public as $$
declare m matches; lv ex_live; b record; n int := 0; ahora jsonb; antes jsonb; mal boolean; q0 numeric; q1 numeric; p0 numeric; pm numeric; pr numeric; bo int;
begin
  select * into m from matches where id = p_match; if not found then return 0; end if;
  select * into lv from ex_live where match_id = p_match; if not found then return 0; end if;
  ahora := ex_live_snap(m.sport, lv.data);
  for b in select bets.*, p.name from bets join players p on p.id = bets.player
           where match_id = p_match and status = 'open' and live and live_snap is not null for update of bets loop
    if lv.at <= (b.live_snap->>'at')::timestamptz then continue; end if;          -- todavia es la misma lectura
    antes := b.live_snap - 'at';
    if m.sport = 'f' then
      mal := antes is distinct from ahora;
    else
      mal := (antes->>'a') is distinct from (ahora->>'a') or (antes->>'b') is distinct from (ahora->>'b');
      if not mal and antes->>'ra' is not null and antes->>'rb' is not null then
        if ahora->>'ra' is null or ahora->>'rb' is null then
          mal := true;                                                            -- sin rondas no se puede confirmar
        else
          bo := coalesce(nullif((lv.data->>'bo')::int, 0), m.bo, 3); if bo not in (1, 3, 5, 7) then bo := 3; end if;
          p0 := case when m.odds_1 > 1 and m.odds_2 > 1 then (1 / m.odds_1) / ((1 / m.odds_1) + (1 / m.odds_2)) else 0.5 end;
          pm := ex_map_p(least(0.97, greatest(0.03, p0)), bo);
          pr := 0.5 + (pm - 0.5) * 0.35;
          q0 := ex_round_win((antes->>'ra')::int, (antes->>'rb')::int, pr, pm);     -- el local gana el mapa, al apostar
          q1 := ex_round_win((ahora->>'ra')::int, (ahora->>'rb')::int, pr, pm);     -- y ahora
          mal := case b.pick when '1' then q1 > q0 + 0.000001 when '2' then q1 < q0 - 0.000001 else q1 <> q0 end;
        end if;
      end if;
    end if;
    if not mal then
      update bets set live_snap = null where id = b.id;
    else
      update bets set status = 'void', payout = b.stake, settled_at = now(), live_snap = null where id = b.id;
      insert into ledger(player, amount, kind, note, bet_id) values (b.player, b.stake, 'devolucion', 'Anulada en directo: cambió el marcador justo al apostar', b.id);
      insert into chat(body) values (b.name || ' recupera ' || fmt_int(b.stake) || ': su apuesta en directo en ' || m.home || ' vs ' || m.away || ' se anula porque cambió el marcador justo al apostar');
    end if;
    n := n + 1;
  end loop;
  if n > 0 then perform bump(); end if;
  return n;
end $$;

-- 4) cuota en directo (la de 052): en series hace falta el marcador de rondas
create or replace function ex_live_odds(m matches, p_pick text) returns numeric
language plpgsql stable security definer set search_path = public as $$
declare b bets; q jsonb; p numeric; mg numeric := coalesce((select (value #>> '{}')::numeric from settings where key = 'live_margen'), 1.08); lv ex_live;
begin
  if m.status <> 'live' or m.sport in ('u', 'b', 'r') then return null; end if;
  if m.sport = 'f' then
    select * into lv from ex_live where match_id = m.id;
    if not found or coalesce((lv.data->>'min')::numeric, 0) >= 80 or coalesce((lv.data->>'per')::int, 1) > 2 then return null; end if;
  elsif p_pick = 'X' then return null;
  else
    -- 093: en Valorant y CS2, solo con el marcador de rondas del mapa en juego (sin el, la cuota no sabe como va el mapa)
    select * into lv from ex_live where match_id = m.id;
    if not found or lv.data->>'ra' is null or lv.data->>'rb' is null then return null; end if;
  end if;
  b.status := 'open'; b.boost := null; b.pick := p_pick; b.stake := 100; b.odds := 2;
  q := ex_cash_value(b, m);
  if not coalesce((q->>'ok')::boolean, false) or q->>'mode' <> 'live' or q->>'p' is null then return null; end if;
  p := (q->>'p')::numeric;
  if p <= 0.02 or p >= 0.97 then return null; end if;
  return least(15, greatest(1.05, round(1 / (p * mg), 2)));
end $$;
-- 6) cuanto vale ahora una apuesta (la de 052): sin cash out si ya esta perdida
create or replace function ex_cash_value(b bets, m matches) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  win int := round(b.stake * b.odds)::int; cur numeric; v numeric; lv ex_live; p numeric; sh numeric; p0 numeric; pm numeric; pr numeric; q numeric;
  bo int; need int; a int; c int; mins numeric; rem numeric; pw numeric; lam numeric; nuevo boolean := b.pick not in ('1', 'X', '2'); k int; w text;
begin
  if b.status <> 'open' then return jsonb_build_object('ok', false, 'why', 'La apuesta ya está cerrada'); end if;
  if b.boost is not null then return jsonb_build_object('ok', false, 'why', 'Las apuestas con cuota mejorada no admiten cash out'); end if;
  if m.status = 'scheduled' and m.starts_at > now() then
    cur := mk_cuota(m, b.pick);
    if cur is null or cur <= 1 then return jsonb_build_object('ok', false, 'why', 'Ahora no hay cuota para ese resultado'); end if;
    v := b.stake * b.odds / cur * 0.95;
    return jsonb_build_object('ok', true, 'mode', 'pre', 'win', win, 'value', least(win, greatest(1, round(v)))::int);
  end if;
  if m.status <> 'live' then return jsonb_build_object('ok', false, 'why', 'El partido no está en juego'); end if;
  if m.sport = 'u' then return jsonb_build_object('ok', false, 'why', 'La UFC no tiene cash out en directo'); end if;
  if m.sport = 'r' then return jsonb_build_object('ok', false, 'why', 'La Fórmula 1 no tiene cash out en directo'); end if;
  if nuevo and not mk_encaja(m, b.pick) then return jsonb_build_object('ok', false, 'why', 'Ahora no se puede retirar'); end if;
  select * into lv from ex_live where match_id = m.id;
  if not found or lv.at < now() - interval '3 minutes' then return jsonb_build_object('ok', false, 'why', 'Sin datos frescos del directo'); end if;
  if m.sport = 'b' then
    -- NBA (039): marcador, cuarto y reloj; los jugadores con lo que llevan
    if b.pick = 'X' then return jsonb_build_object('ok', false, 'why', 'Ahora no se puede retirar'); end if;
    if lv.data->>'k' is distinct from 'b' then return jsonb_build_object('ok', false, 'why', 'Sin datos frescos del directo'); end if;
    p := mk_nba_p(m, b.pick, lv.data);
    if p is null then return jsonb_build_object('ok', false, 'why', case when b.pick ~ '^J' then 'Ese jugador aún no ha salido a pista' else 'Sin datos frescos del directo' end); end if;
  elsif m.sport = 'f' then
    if lv.data->>'k' <> 'f' or lv.data->>'min' is null or lv.data->>'hs' is null or lv.data->>'as' is null then return jsonb_build_object('ok', false, 'why', 'Sin datos frescos del directo'); end if;
    if coalesce((lv.data->>'per')::int, 1) > 2 then return jsonb_build_object('ok', false, 'why', 'Prórroga: sin cash out'); end if;
    mins := (lv.data->>'min')::numeric;
    rem := case when mins >= 90 then 2 else 92 - mins end;
    sh := case when m.odds_1 > 1 and m.odds_2 > 1 then least(0.75, greatest(0.25, (1 / m.odds_1) / ((1 / m.odds_1) + (1 / m.odds_2)))) else 0.5 end;
    if nuevo then
      lam := mk_lambda(m) * greatest(rem, 0.5) / 90.0;
      p := mk_fut_p(b.pick, (lv.data->>'hs')::int, (lv.data->>'as')::int, lam * sh, lam * (1 - sh));
    else
      p := ex_fut_prob(b.pick, (lv.data->>'hs')::int - (lv.data->>'as')::int, rem, sh);
    end if;
  else
    if lv.data->>'k' <> 's' or lv.data->>'a' is null or lv.data->>'b' is null or b.pick = 'X' then return jsonb_build_object('ok', false, 'why', 'Sin datos frescos del directo'); end if;
    bo := coalesce(nullif((lv.data->>'bo')::int, 0), m.bo, 3); if bo not in (1, 3, 5, 7) then bo := 3; end if;
    if nuevo and bo <> m.bo then return jsonb_build_object('ok', false, 'why', 'Ahora no se puede retirar'); end if;
    need := (bo + 1) / 2; a := (lv.data->>'a')::int; c := (lv.data->>'b')::int;
    p0 := case when m.odds_1 > 1 and m.odds_2 > 1 then (1 / m.odds_1) / ((1 / m.odds_1) + (1 / m.odds_2)) else 0.5 end;
    pm := ex_map_p(least(0.97, greatest(0.03, p0)), bo);
    if a >= need or c >= need then return jsonb_build_object('ok', false, 'why', 'La serie está decidida: espera al pago'); end if;
    if lv.data->>'ra' is not null and lv.data->>'rb' is not null then
      pr := 0.5 + (pm - 0.5) * 0.35;
      q := ex_round_win((lv.data->>'ra')::int, (lv.data->>'rb')::int, pr, pm);
    else q := pm; end if;
    if nuevo and left(b.pick, 1) = 'W' then
      -- mapa suelto (037): ya jugado, ganado o perdido; el que se juega, por q; uno de despues, por pm (y lo que se devolveria)
      k := substr(b.pick, 2, 1)::int;
      if k <= a + c then
        w := mk_mapa_w(m, k);
        if w is null then return jsonb_build_object('ok', false, 'why', 'Ahora no se puede retirar'); end if;
        p := case when w = substr(b.pick, 4, 1) then 1 else 0 end;
      elsif k = a + c + 1 then
        p := case substr(b.pick, 4, 1) when '1' then q else 1 - q end;
      else
        p := q * mk_mapa_p(b.pick, a + 1, c, need, pm, b.odds) + (1 - q) * mk_mapa_p(b.pick, a, c + 1, need, pm, b.odds);
      end if;
    elsif nuevo then
      p := q * mk_serie_p(b.pick, a + 1, c, need, pm) + (1 - q) * mk_serie_p(b.pick, a, c + 1, need, pm);
    else
      pw := q * ex_w(a + 1, c, need, pm) + (1 - q) * ex_w(a, c + 1, need, pm);
      p := case b.pick when '1' then pw else 1 - pw end;
    end if;
  end if;
  -- 093: si ya esta perdida (probabilidad 0: mapa ya perdido, linea que ya no se alcanza...), sin cash out: antes daba un minimo
  if p is null or p <= 0 then return jsonb_build_object('ok', false, 'why', 'Esa apuesta ya está perdida: no tiene cash out'); end if;
  v := b.stake * b.odds * least(0.99, greatest(0.01, p)) * 0.90;
  return jsonb_build_object('ok', true, 'mode', 'live', 'win', win, 'value', least(win, greatest(1, round(v)))::int, 'p', round(p, 3));
end $$;
-- 5) apostar (la de 036) con el partido bloqueado y la hora de verdad
create or replace function place_bet(p_match text, p_pick text, p_stake int) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  m matches;
  o numeric;
  bal int;
  bid bigint;
  pct int;
  tope int;
  usado int;
begin
  if me is null or not exists (select 1 from players where id = me) then raise exception 'Tienes que entrar primero'; end if;
  perform pay_week();
  perform pg_advisory_xact_lock(hashtext(me::text));      -- dos apuestas a la vez del mismo jugador no se pisan
  select * into m from matches where id = p_match for share;   -- 093: el cierre del partido espera a que esta apuesta entre
  if not found then raise exception 'Ese partido no existe'; end if;
  if m.status <> 'scheduled' or m.starts_at <= clock_timestamp() then raise exception 'Este partido ya ha empezado: apuestas cerradas'; end if;
  if not mk_valido(p_pick) then raise exception 'Elige 1, X o 2'; end if;
  o := mk_cuota(m, p_pick);
  if o is null or o <= 1 then raise exception 'Esa opción no se puede apostar'; end if;
  if p_stake is null or p_stake < 1 then raise exception 'La apuesta mínima es 1'; end if;
  pct := case when p_pick in ('1', 'X', '2') then ex_boost_pct(p_match, p_pick) end;
  if pct is not null then
    o := round(o * (100 + pct) / 100.0, 2);
    tope := coalesce((select (value #>> '{}')::int from settings where key = 'boost_tope'), 1000);
    select coalesce(sum(stake), 0) into usado from bets where player = me and match_id = p_match and boost is not null and status <> 'void';
    if usado + p_stake > tope then
      raise exception 'La cuota mejorada admite hasta % por jugador en este partido y te quedan %', fmt_int(tope), fmt_int(greatest(0, tope - usado));
    end if;
  end if;
  select coalesce(sum(amount), 0) into bal from ledger where player = me;
  if p_stake > bal then raise exception 'No tienes saldo suficiente: te quedan %', fmt_int(bal); end if;
  insert into bets(player, match_id, pick, stake, odds, boost) values (me, p_match, p_pick, p_stake, o, pct) returning id into bid;
  insert into ledger(player, amount, kind, note, bet_id)
    values (me, -p_stake, 'apuesta', pick_name(m, p_pick) || ' ' || fmt_odds(o) || case when pct is not null then ' · cuota mejorada' else '' end, bid);
  perform bump();
  return jsonb_build_object('bet', bid, 'saldo', bal - p_stake, 'odds', o, 'boost', pct);
end $$;
-- 5) apostar en directo (la de 031) igual
create or replace function place_live_bet(p_match text, p_pick text, p_stake int, p_min numeric default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); m matches; lv ex_live; o numeric; bal int; bid bigint; tope int; usado int;
begin
  if me is null or not exists (select 1 from players where id = me) then raise exception 'Tienes que entrar primero'; end if;
  perform pay_week();
  perform pg_advisory_xact_lock(hashtext(me::text));
  select * into m from matches where id = p_match for share;   -- 093: el cierre del partido espera a que esta apuesta entre
  if not found then raise exception 'Ese partido no existe'; end if;
  if m.status <> 'live' then raise exception 'El partido no está en juego'; end if;
  if p_pick not in ('1', 'X', '2') then raise exception 'Elige 1, X o 2'; end if;
  if p_stake is null or p_stake < 1 then raise exception 'La apuesta mínima es 1'; end if;
  select * into lv from ex_live where match_id = m.id for share;   -- 093: la cuota y la foto salen de esta misma lectura
  if not found or lv.at < clock_timestamp() - interval '3 minutes' then raise exception 'Esperando datos del directo: prueba en un momento'; end if;
  o := ex_live_odds(m, p_pick);
  if o is null then raise exception 'Ahora no hay cuota en directo para eso'; end if;
  if p_min is not null and o < p_min - 0.001 then raise exception 'La cuota ha bajado a %: mírala otra vez', fmt_odds(o); end if;
  tope := coalesce((select (value #>> '{}')::int from settings where key = 'live_tope'), 1000);
  select coalesce(sum(stake), 0) into usado from bets where player = me and match_id = p_match and live and status <> 'void';
  if usado + p_stake > tope then raise exception 'En directo puedes apostar hasta % por partido y te quedan %', fmt_int(tope), fmt_int(greatest(0, tope - usado)); end if;
  select coalesce(sum(amount), 0) into bal from ledger where player = me;
  if p_stake > bal then raise exception 'No tienes saldo suficiente: te quedan %', fmt_int(bal); end if;
  insert into bets(player, match_id, pick, stake, odds, live, live_snap) values (me, p_match, p_pick, p_stake, o, true, ex_live_snap(m.sport, lv.data) || jsonb_build_object('at', lv.at))
    returning id into bid;
  insert into ledger(player, amount, kind, note, bet_id) values (me, -p_stake, 'apuesta', pick_name(m, p_pick) || ' ' || fmt_odds(o) || ' · en directo', bid);
  perform bump();
  return jsonb_build_object('bet', bid, 'saldo', bal - p_stake, 'odds', o);
end $$;
-- 5) combinadas (la de 067) igual, con los partidos en orden
create or replace function place_combo(p_legs jsonb, p_stake int) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); l jsonb; m matches; o numeric; tot numeric; n int; bal int; cid bigint; gps text[] := '{}';
  ids text[] := '{}'; picks text[] := '{}'; odds numeric[] := '{}'; i int; por int; why text; nm int;
begin
  if me is null or not exists (select 1 from players where id = me) then raise exception 'Tienes que entrar primero'; end if;
  perform pay_week();
  if p_legs is null or jsonb_typeof(p_legs) <> 'array' then raise exception 'Elige los partidos de la combinada'; end if;
  n := jsonb_array_length(p_legs);
  if n < 2 then raise exception 'Una combinada lleva 2 partidos como mínimo'; end if;
  if n > 8 then raise exception 'Una combinada lleva 8 partidos como máximo'; end if;
  if p_stake is null or p_stake < 1 then raise exception 'La apuesta mínima es 1'; end if;
  perform pg_advisory_xact_lock(hashtext(me::text));
  -- 093: los partidos de la combinada, bloqueados en orden de id antes de mirarlos (el cierre espera a que la combinada entre)
  perform 1 from matches where id in (select x->>'match' from jsonb_array_elements(p_legs) x) order by id for share;
  for l in select * from jsonb_array_elements(p_legs) loop
    select * into m from matches where id = l->>'match';
    if not found then raise exception 'Ese partido no existe'; end if;
    -- F1 (052): dos patas del mismo Gran Premio (o dos de campeonato) estan relacionadas: una sola por fin de semana
    if m.sport = 'r' then
      if (m.details ->> 'gp') = any(gps) then raise exception 'Una combinada no puede llevar dos apuestas del mismo Gran Premio'; end if;
      gps := gps || (m.details ->> 'gp');
    end if;
    if m.status <> 'scheduled' or m.starts_at <= clock_timestamp() then raise exception '% vs % ya ha empezado: quítalo de la combinada', m.home, m.away; end if;
    if not mk_valido(l->>'pick') then raise exception 'Esa elección no es válida'; end if;
    o := mk_cuota(m, l->>'pick');
    if o is null or o <= 1 then raise exception 'Esa opción de % vs % no se puede apostar', m.home, m.away; end if;
    -- 067: del mismo partido, solo lo compatible y como mucho 3
    por := 0;
    for i in 1 .. cardinality(ids) loop
      if ids[i] = m.id then
        por := por + 1;
        why := cmb_choque(m, picks[i], l->>'pick');
        if why is not null then
          raise exception 'No se pueden combinar % y % (% vs %): %', pick_name(m, picks[i]), pick_name(m, l->>'pick'), m.home, m.away, why;
        end if;
      end if;
    end loop;
    if por >= 3 then raise exception 'Como mucho 3 apuestas del mismo partido (% vs %)', m.home, m.away; end if;
    ids := ids || m.id; picks := picks || (l->>'pick'); odds := odds || o;
  end loop;
  tot := cmb_total(odds, ids);
  if tot <= 1 then raise exception 'Con el ajuste por ir del mismo partido la cuota no pasa de 1,00'; end if;
  nm := (select count(distinct x) from unnest(ids) x);
  select coalesce(sum(amount), 0) into bal from ledger where player = me;
  if p_stake > bal then raise exception 'No tienes saldo suficiente: te quedan %', fmt_int(bal); end if;
  insert into combos(player, stake, odds) values (me, p_stake, tot) returning id into cid;
  insert into combo_legs(combo_id, match_id, pick, odds)
    select cid, x->>'match', x->>'pick', mk_cuota(mm, x->>'pick')
    from jsonb_array_elements(p_legs) x join matches mm on mm.id = x->>'match';
  insert into ledger(player, amount, kind, note) values (me, -p_stake, 'apuesta', 'Combinada de ' || n || ' · cuota ' || fmt_odds(tot));
  insert into chat(body) select p.name || ' hace una combinada de ' || cmb_que(n, nm) || ' por ' || fmt_int(p_stake) || ' a cuota ' || fmt_odds(tot) from players p where p.id = me;
  perform bump();
  return jsonb_build_object('combo', cid, 'odds', tot, 'saldo', bal - p_stake, 'ajuste', cmb_factor(ids));
end $$;
-- (create or replace no toca los permisos: place_bet, place_live_bet y place_combo siguen para authenticated; lo interno sigue cerrado)
revoke all on function ex_live_snap(text, jsonb), ex_live_revisa(text), ex_live_fin_trg(), ex_live_odds(matches, text) from public;
do $$ begin
  execute 'revoke all on function ex_live_snap(text, jsonb), ex_live_revisa(text), ex_live_fin_trg(), ex_live_odds(matches, text) from anon, authenticated';
exception when others then null;
end $$;
select bump();
