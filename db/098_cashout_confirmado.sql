-- 098 (21-12). Cash out en directo confirmado con la SIGUIENTE lectura del marcador (Ed: si).
-- Va DESPUES de 097. Se puede ejecutar varias veces. Prueba: 098_prueba.sql (se deshace sola, acaba en "PRUEBA SUPERADA").
-- NO cambia saldos ni apuestas ya hechas. Despues de cargarlo hay que publicar la app de este mismo cambio: una app vieja ya no puede
-- cancelar en directo (le dice que recargue), para que nunca ensene "cancelada" algo que aun no se ha cobrado.
--
-- QUE PASABA: cash_out pagaba al momento con el ultimo marcador guardado (hasta 3 minutos viejo). Quien veia un gol o una ronda en
-- la emision antes que la base podia retirar la apuesta al valor de antes.
-- AHORA, con el partido en juego (sueltas y combinadas):
--   * Pedir el cash out NO mueve dinero: deja la peticion en cash_pide y la apuesta sigue abierta.
--   * Al llegar la siguiente lectura de ex_live se cobra lo que se enseno, salvo que (igual que en las apuestas en directo):
--       futbol: cambie el marcador (cualquier gol); Valorant y CS2: cambien los mapas, falten las rondas o empeore la probabilidad
--       del elegido; en todos: el valor de ahora quede por debajo del 90 % del ensenado (con el 10 % de margen de la casa, asi nunca
--       se paga mas de lo que vale de verdad) o ya no haya cash out. Si se cancela, no se ha movido nada y la apuesta sigue.
--   * Si el partido acaba antes, o no llega lectura en 3 minutos, la peticion muere sola: la apuesta se paga como siempre.
--   * Una peticion por apuesta a la vez (indice unico); pulsar otra vez devuelve la misma. No se puede retirar la peticion.
-- Antes de empezar el partido (y una combinada sin ningun partido en juego) se sigue cobrando al momento: no hay marcador que mirar.
-- OJO: 024_prueba y 033_prueba esperan el cobro al momento en directo; despues de 098 ya no valen para este punto.

create table if not exists cash_pide (
  id bigint generated always as identity primary key,
  player uuid not null references players(id) on delete cascade,
  bet_id bigint references bets(id) on delete cascade,
  combo_id bigint references combos(id) on delete cascade,
  value int not null check (value > 0),
  snap jsonb not null,                        -- un elemento por partido en juego: {match, pick, odds, at, marc, p}
  estado text not null default 'espera' check (estado in ('espera', 'cobrado', 'no')),
  why text,
  pedido timestamptz not null default clock_timestamp(),
  fin timestamptz,
  check ((bet_id is null) <> (combo_id is null))
);
create unique index if not exists cash_pide_una_bet on cash_pide(bet_id) where estado = 'espera' and bet_id is not null;
create unique index if not exists cash_pide_una_combo on cash_pide(combo_id) where estado = 'espera' and combo_id is not null;
create index if not exists cash_pide_jugador on cash_pide(player, pedido);
alter table cash_pide enable row level security;                             -- sin politica: solo las funciones lo ven
do $$ begin
  execute 'revoke all on table cash_pide from anon, authenticated';
exception when others then null;
end $$;

create or replace function co_plazo() returns interval language sql immutable as $$ select interval '3 minutes' $$;

-- lo que dice AHORA el directo de un partido para una eleccion: la lectura (hora y marcador) y su probabilidad
create or replace function co_foto(p_match text, p_pick text, p_odds numeric) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare b bets; m matches; lv ex_live;
begin
  select * into m from matches where id = p_match; if not found then return null; end if;
  select * into lv from ex_live where match_id = p_match; if not found then return null; end if;
  b.status := 'open'; b.boost := null; b.pick := p_pick; b.stake := 100; b.odds := p_odds;
  return jsonb_build_object('match', p_match, 'pick', p_pick, 'odds', p_odds, 'at', lv.at, 'marc', ex_live_snap(m.sport, lv.data),
    'p', ex_cash_value(b, m) -> 'p');
end $$;

-- las fotos de los partidos en juego de una combinada
create or replace function co_fotos_combo(p_combo bigint) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(coalesce(co_foto(l.match_id, l.pick, l.odds), jsonb_build_object('match', l.match_id, 'pick', l.pick, 'odds', l.odds, 'at', now()))), '[]'::jsonb)
    from combo_legs l join matches m on m.id = l.match_id
   where l.combo_id = p_combo and l.result is null and m.status = 'live'
$$;

-- un partido de una peticion: null = todavia la misma lectura, 'ok' = confirmado, otro texto = por que no
create or replace function co_juzga(p_leg jsonb) returns text
language plpgsql stable security definer set search_path = public as $$
declare m matches; f jsonb; antes jsonb := p_leg -> 'marc'; ahora jsonb;
begin
  select * into m from matches where id = p_leg ->> 'match';
  if not found or m.status <> 'live' then return 'El partido acabó antes de confirmar el marcador'; end if;
  f := co_foto(m.id, p_leg ->> 'pick', (p_leg ->> 'odds')::numeric);
  if f is null or (f ->> 'at')::timestamptz <= (p_leg ->> 'at')::timestamptz then return null; end if;
  ahora := f -> 'marc';
  if m.sport = 'f' then
    if antes is distinct from ahora then return 'Cambió el marcador'; end if;
  elsif m.sport <> 'b' then
    if (antes ->> 'a') is distinct from (ahora ->> 'a') or (antes ->> 'b') is distinct from (ahora ->> 'b')
       or (antes ->> 'ra' is not null and ahora ->> 'ra' is null)
       or coalesce((f ->> 'p')::numeric, 0) < coalesce((p_leg ->> 'p')::numeric, 0) - 0.0005 then
      return 'Cambió el marcador';
    end if;
  end if;
  return 'ok';
end $$;

create or replace function co_no(p_id bigint, p_why text) returns void
language sql security definer set search_path = public as $$
  update cash_pide set estado = 'no', why = p_why, fin = clock_timestamp() where id = p_id and estado = 'espera'
$$;

create or replace function co_caduca(p_player uuid) returns void
language sql security definer set search_path = public as $$
  update cash_pide set estado = 'no', why = 'No llegó una lectura nueva del marcador', fin = clock_timestamp()
   where player = p_player and estado = 'espera' and pedido < clock_timestamp() - co_plazo()
$$;

-- resolver una peticion. Solo aqui se cobra un cash out en directo.
create or replace function co_resuelve(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare r cash_pide; leg jsonb; res text; falta boolean := false; b bets; m matches; c combos; q jsonb; n int;
begin
  select * into r from cash_pide where id = p_id and estado = 'espera' for update;
  if not found then return; end if;
  if r.pedido < clock_timestamp() - co_plazo() then perform co_no(r.id, 'No llegó una lectura nueva del marcador'); return; end if;
  for leg in select * from jsonb_array_elements(r.snap) loop
    res := co_juzga(leg);
    if res is null then falta := true;
    elsif res <> 'ok' then perform co_no(r.id, res); perform bump(); return;
    end if;
  end loop;
  if falta then return; end if;

  if r.bet_id is not null then
    select * into b from bets where id = r.bet_id for update;
    if b.status <> 'open' then perform co_no(r.id, 'La apuesta ya está cerrada'); return; end if;
    select * into m from matches where id = b.match_id;
    q := ex_cash_value(b, m);
  else
    select * into c from combos where id = r.combo_id for update;
    if c.status <> 'open' then perform co_no(r.id, 'La combinada ya está cerrada'); return; end if;
    q := combo_cash_value(c);
  end if;
  if not coalesce((q ->> 'ok')::boolean, false) then perform co_no(r.id, coalesce(q ->> 'why', 'Ahora no se puede cancelar')); perform bump(); return; end if;
  if (q ->> 'value')::int < floor(r.value * 0.9) then perform co_no(r.id, 'El marcador ha cambiado lo que vale'); perform bump(); return; end if;

  if r.bet_id is not null then
    update bets set status = 'cashout', payout = r.value, settled_at = now(), live_snap = null where id = b.id and status = 'open';
    if not found then perform co_no(r.id, 'La apuesta ya está cerrada'); return; end if;
    insert into ledger(player, amount, kind, note, bet_id)
      values (r.player, r.value, 'cashout', 'Cash out: ' || pick_name(m, b.pick) || ' ' || fmt_odds(b.odds) || ' · ' || m.home || ' vs ' || m.away, b.id);
    insert into chat(body) values (pname(r.player) || ' retira ' || pick_name(m, b.pick) || ' (' || m.home || ' vs ' || m.away || ') y cobra ' || fmt_int(r.value) || ' de ' || fmt_int(b.stake));
  else
    update combos set status = 'cashout', payout = r.value, settled_at = now() where id = c.id and status = 'open';
    if not found then perform co_no(r.id, 'La combinada ya está cerrada'); return; end if;
    select count(*) into n from combo_legs where combo_id = c.id;
    insert into ledger(player, amount, kind, note) values (r.player, r.value, 'cashout', 'Combinada de ' || n || ' cancelada en directo');
    insert into chat(body) values (pname(r.player) || ' cancela una combinada de ' || n || ' en directo y cobra ' || fmt_int(r.value) || ' de ' || fmt_int(c.stake));
  end if;
  update cash_pide set estado = 'cobrado', fin = clock_timestamp() where id = r.id;
  perform bump();
end $$;

-- cada lectura nueva del directo resuelve las peticiones que la esperan. Un fallo en una no rompe la pasada del sincronizador.
-- (el nombre va despues de ex_live_revision: primero se revisan las apuestas en directo y despues los cash out)
create or replace function co_live_trg() returns trigger
language plpgsql security definer set search_path = public as $$
declare r record;
begin
  for r in select id from cash_pide where estado = 'espera' and snap @> jsonb_build_array(jsonb_build_object('match', new.match_id)) order by id loop
    begin
      perform co_resuelve(r.id);
    exception when others then
      raise warning 'db/098: cash out % sin confirmar: %', r.id, sqlerrm;
      perform co_no(r.id, 'No se pudo confirmar el marcador');
    end;
  end loop;
  return null;
end $$;
drop trigger if exists ex_live_zcash on ex_live;
create trigger ex_live_zcash after insert or update on ex_live for each row execute function co_live_trg();

-- el partido deja de estar en juego: ya no habra lectura que confirme
create or replace function co_fin_trg() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if old.status = 'live' and new.status is distinct from 'live' then
    update cash_pide set estado = 'no', why = 'El partido acabó antes de confirmar el marcador', fin = clock_timestamp()
     where estado = 'espera' and snap @> jsonb_build_array(jsonb_build_object('match', new.id));
  end if;
  return new;
end $$;
drop trigger if exists co_fin on matches;
create trigger co_fin before update of status on matches for each row execute function co_fin_trg();

-- pedir el cash out (la de 024). Antes del partido cobra al momento; en juego deja la peticion.
drop function if exists cash_out(bigint, int);
create or replace function cash_out(p_bet bigint, p_min int default null, p_espera boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); b bets; m matches; q jsonb; f jsonb; v int; bal int; r cash_pide;
begin
  if me is null or not is_player() then raise exception 'Tienes que entrar primero'; end if;
  perform pg_advisory_xact_lock(hashtext(me::text));
  select * into b from bets where id = p_bet;
  if not found or b.player <> me then raise exception 'Esa apuesta no es tuya'; end if;
  perform co_caduca(me);
  select * into r from cash_pide where bet_id = p_bet and estado = 'espera';
  if found then return jsonb_build_object('pendiente', true, 'id', r.id, 'value', r.value, 'stake', b.stake, 'mode', 'live'); end if;
  select * into m from matches where id = b.match_id for share;         -- el cierre del partido espera
  select * into b from bets where id = p_bet for update;
  if b.status <> 'open' then raise exception 'Esa apuesta ya está cerrada'; end if;
  select ex_cash_value(b, m), co_foto(m.id, b.pick, b.odds) into q, f;  -- una sola consulta: valor y lectura son la misma
  if not (q->>'ok')::boolean then raise exception '%', coalesce(q->>'why', 'Ahora no se puede retirar'); end if;
  v := (q->>'value')::int;
  if p_min is not null and v < p_min then raise exception 'El valor ha cambiado: ahora son % (te enseñaban %)', fmt_int(v), fmt_int(p_min); end if;
  if q->>'mode' = 'live' then
    if not coalesce(p_espera, false) then raise exception 'Recarga la página para cancelar en directo'; end if;
    insert into cash_pide(player, bet_id, value, snap) values (me, b.id, v, jsonb_build_array(f)) returning * into r;
    return jsonb_build_object('pendiente', true, 'id', r.id, 'value', v, 'stake', b.stake, 'mode', 'live');
  end if;
  if m.starts_at <= clock_timestamp() then raise exception 'El partido acaba de empezar: mira otra vez lo que vale'; end if;
  update bets set status = 'cashout', payout = v, settled_at = now() where id = b.id;
  insert into ledger(player, amount, kind, note, bet_id)
    values (me, v, 'cashout', 'Cash out: ' || pick_name(m, b.pick) || ' ' || fmt_odds(b.odds) || ' · ' || m.home || ' vs ' || m.away, b.id);
  insert into chat(body) values (pname(me) || ' retira ' || pick_name(m, b.pick) || ' (' || m.home || ' vs ' || m.away || ') y cobra ' || fmt_int(v) || ' de ' || fmt_int(b.stake));
  select coalesce(sum(amount), 0) into bal from ledger where player = me;
  perform bump();
  return jsonb_build_object('value', v, 'stake', b.stake, 'beneficio', v - b.stake, 'saldo', bal, 'mode', q->>'mode');
end $$;

-- combinadas (la de 033) igual
drop function if exists combo_cash_out(bigint, int);
create or replace function combo_cash_out(p_id bigint, p_min int default null, p_espera boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); c combos; q jsonb; f jsonb; v int; n int; r cash_pide;
begin
  if me is null or not is_player() then raise exception 'Tienes que entrar primero'; end if;
  perform pg_advisory_xact_lock(hashtext(me::text));
  select * into c from combos where id = p_id;
  if not found or c.player <> me then raise exception 'Esa combinada no es tuya'; end if;
  perform co_caduca(me);
  select * into r from cash_pide where combo_id = p_id and estado = 'espera';
  if found then return jsonb_build_object('pendiente', true, 'id', r.id, 'value', r.value, 'stake', c.stake); end if;
  perform 1 from matches where id in (select match_id from combo_legs where combo_id = p_id) order by id for share;
  select * into c from combos where id = p_id for update;
  select combo_cash_value(c), co_fotos_combo(c.id) into q, f;           -- una sola consulta: valor y lecturas son las mismas
  if not coalesce((q->>'ok')::boolean, false) then raise exception '%', coalesce(q->>'why', 'Ahora no se puede cancelar'); end if;
  v := (q->>'value')::int;
  if p_min is not null and v < p_min then raise exception 'El valor ha cambiado: ahora son % (te enseñaban %)', fmt_int(v), fmt_int(p_min); end if;
  if jsonb_array_length(f) > 0 then
    if not coalesce(p_espera, false) then raise exception 'Recarga la página para cancelar en directo'; end if;
    insert into cash_pide(player, combo_id, value, snap) values (me, c.id, v, f) returning * into r;
    return jsonb_build_object('pendiente', true, 'id', r.id, 'value', v, 'stake', c.stake);
  end if;
  if exists (select 1 from combo_legs l join matches m on m.id = l.match_id
             where l.combo_id = c.id and l.result is null and m.starts_at <= clock_timestamp()) then
    raise exception 'El partido acaba de empezar: mira otra vez lo que vale';
  end if;
  update combos set status = 'cashout', payout = v, settled_at = now() where id = p_id;
  select count(*) into n from combo_legs where combo_id = p_id;
  insert into ledger(player, amount, kind, note) values (me, v, 'cashout', 'Combinada de ' || n || ' cancelada en directo');
  insert into chat(body) values (pname(me) || ' cancela una combinada de ' || n || ' en directo y cobra ' || fmt_int(v) || ' de ' || fmt_int(c.stake));
  perform bump();
  return jsonb_build_object('value', v, 'stake', c.stake, 'beneficio', v - c.stake);
end $$;

-- los valores (024 y 033), diciendo ademas cual esta esperando confirmacion ('pide')
create or replace function co_pide_j(p_bet bigint, p_combo bigint) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('pide', (select jsonb_build_object('id', r.id, 'value', r.value) from cash_pide r
    where (r.bet_id = p_bet or r.combo_id = p_combo) and r.estado = 'espera' and r.pedido >= clock_timestamp() - co_plazo()))
$$;

create or replace function cash_out_quote(p_bet bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); b bets; m matches;
begin
  if me is null or not is_player() then raise exception 'Tienes que entrar primero'; end if;
  select * into b from bets where id = p_bet;
  if not found or b.player <> me then raise exception 'Esa apuesta no es tuya'; end if;
  select * into m from matches where id = b.match_id;
  return jsonb_build_object('bet', b.id, 'stake', b.stake) || ex_cash_value(b, m) || co_pide_j(b.id, null);
end $$;

create or replace function cash_out_quotes() returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid();
begin
  if me is null or not is_player() then raise exception 'Tienes que entrar primero'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('bet', b.id, 'match', b.match_id, 'stake', b.stake) || ex_cash_value(b, m) || co_pide_j(b.id, null) order by b.created_at desc, b.id desc), '[]'::jsonb)
            from bets b join matches m on m.id = b.match_id where b.player = me and b.status = 'open');
end $$;

create or replace function combo_cash_quotes() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare me uuid := auth.uid();
begin
  if me is null or not is_player() then raise exception 'Tienes que entrar primero'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('combo', c.id, 'stake', c.stake) || combo_cash_value(c) || co_pide_j(null, c.id) order by c.created_at desc), '[]'::jsonb)
            from combos c where c.player = me and c.status = 'open');
end $$;

-- como van mis peticiones de los ultimos 10 minutos (la app lo pregunta mientras espera, y al volver a abrirse)
create or replace function cash_pendientes() returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid();
begin
  if me is null or not is_player() then raise exception 'Tienes que entrar primero'; end if;
  perform co_caduca(me);
  return (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'bet', r.bet_id, 'combo', r.combo_id, 'value', r.value,
                   'stake', coalesce(b.stake, c.stake), 'estado', r.estado, 'why', r.why) order by r.id), '[]'::jsonb)
            from cash_pide r left join bets b on b.id = r.bet_id left join combos c on c.id = r.combo_id
           where r.player = me and r.pedido > clock_timestamp() - interval '10 minutes');
end $$;

-- ---------- quien puede llamar a que ----------
revoke all on function co_plazo(), co_foto(text, text, numeric), co_fotos_combo(bigint), co_juzga(jsonb), co_no(bigint, text), co_caduca(uuid),
  co_resuelve(bigint), co_live_trg(), co_fin_trg(), co_pide_j(bigint, bigint) from public;
revoke all on function cash_out(bigint, int, boolean), combo_cash_out(bigint, int, boolean), cash_pendientes() from public;
do $$ begin
  execute 'revoke all on function co_plazo(), co_foto(text, text, numeric), co_fotos_combo(bigint), co_juzga(jsonb), co_no(bigint, text), co_caduca(uuid),
    co_resuelve(bigint), co_live_trg(), co_fin_trg(), co_pide_j(bigint, bigint) from anon, authenticated';
  execute 'revoke all on function cash_out(bigint, int, boolean), combo_cash_out(bigint, int, boolean), cash_pendientes() from anon';
exception when others then null;
end $$;
grant execute on function cash_out(bigint, int, boolean), combo_cash_out(bigint, int, boolean), cash_pendientes() to authenticated;

-- las funciones redefinidas vuelven a leer sin los jugadores fuera (086)
select gm_visibles_rehacer();
select bump();
