-- 094 (20-12). Predicciones rapidas y rescate: tres trampas que encontro la revision de Codex (puntos 3, 8 y 9). PM: "cerrarlas".
-- Va DESPUES de 093. Se puede ejecutar varias veces. Prueba: 094_prueba.sql (se deshace sola, acaba en "PRUEBA SUPERADA").
-- NO cambia saldos ni predicciones ya hechas (salvo que la proxima lectura del directo demuestre que una ronda ya habia empezado: entonces
-- esa prediccion se devuelve, como las demas anuladas).
--
-- 3) RONDAS DE VALORANT YA EMPEZADAS. Se admitian predicciones con la ultima lectura del mapa de hasta 20 minutos y la ronda actual se
--    estimaba suponiendo rondas de 155 s (las mas lentas): con datos viejos, la "primera ronda que se puede apostar" ya podia estar jugada.
--    Y al pagar no se miraba cuando empezo. Ahora:
--      * la lectura del mapa tiene que ser de los ultimos 6 minutos (pred_obs_max, 360 s; el sincronizador lee cada 5 min o menos);
--      * la ronda actual se estima con rondas de 120 s (pred_ronda_ritmo), mas cerca de lo normal, y el margen de 3 rondas sigue;
--      * cada lectura nueva del mapa (sync_ex_pred_put) anula y devuelve las predicciones a una ronda que ya ha acabado y que, contando
--        como minimo 45 s por ronda (pred_ronda_min), tuvo que empezar ANTES de que se hiciera la prediccion.
-- 8) LA CUOTA LA PONIA EL NAVEGADOR. Si la cuota que mandaba la app estaba a 0,05 o menos de la de verdad, se guardaba la de la app: se
--    podia mandar siempre 0,05 de mas. Ahora se guarda la MENOR de las dos (la que viste si ha subido, la de verdad si no), y si se alejan
--    mas de 0,05 sigue el aviso de siempre.
--    Ademas, la primera ronda admitida nunca puede haber empezado ya aunque todas las rondas desde la lectura duraran lo minimo
--    (45 s, pred_ronda_min): como poco la siguiente a las que caben en ese tiempo. Y la hora se mira despues del candado del jugador
--    (clock_timestamp), tambien para la ventana de gol en futbol.
-- 9) RESCATE CON DINERO EN JUEGO. El rescate miraba el saldo y las apuestas simples abiertas, pero no las combinadas, las predicciones,
--    los retos ni una partida de Minas a medias, y sin el candado del jugador. Ahora mira todo eso bajo el candado del jugador.
insert into settings(key, value) values ('pred_obs_max', '360'), ('pred_ronda_ritmo', '120'), ('pred_ronda_min', '45') on conflict (key) do nothing;

-- 8) gol en 10 minutos (la de 049) con la cuota que no sube
create or replace function ex_pred_gol(p_match text, p_pick text, p_stake int, p_odds numeric default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); m matches; o numeric; bal int; pid bigint; mx int := ex_set_int('pred_max', 50); d1 timestamptz := now() + make_interval(secs => ex_set_int('pred_gol_retraso', 180)); d2 timestamptz := d1 + interval '10 minutes'; cu jsonb;
begin
  if me is null or not is_player() then raise exception 'Tienes que entrar primero'; end if;
  perform pay_week();
  perform pg_advisory_xact_lock(hashtext(me::text));                       -- 094: el candado primero y la hora de verdad despues
  d1 := clock_timestamp() + make_interval(secs => ex_set_int('pred_gol_retraso', 180)); d2 := d1 + interval '10 minutes';
  select * into m from matches where id = p_match;
  if not found then raise exception 'Ese partido no existe'; end if;
  if m.sport <> 'f' or m.details->'espn' is null then raise exception 'Este partido no admite predicciones rápidas'; end if;
  if m.status <> 'live' or m.starts_at > now() or m.starts_at < now() - interval '4 hours' then raise exception 'El partido no está en juego ahora mismo'; end if;
  if p_pick not in ('si', 'no') then raise exception 'Elige sí o no'; end if;
  if p_stake is null or p_stake < 1 or p_stake > mx then raise exception 'La predicción rápida va de 1 a %', mx; end if;
  cu := ex_pred_cuotas(m);
  if not (cu->>'ok')::boolean then raise exception '%', cu->>'why'; end if;
  o := (cu->>p_pick)::numeric;
  if p_odds is not null then
    if abs(o - p_odds) > 0.05 then raise exception 'La cuota ha cambiado: ahora es % (te enseñaban %)', replace(o::text, '.', ','), replace(p_odds::text, '.', ','); end if;
    o := least(o, p_odds);                                                -- 094: la que vio el jugador, pero nunca por encima de la de verdad
  end if;
  perform ex_pred_puede(me, p_match);
  select coalesce(sum(amount), 0) into bal from ledger where player = me;
  if p_stake > bal then raise exception 'No tienes saldo suficiente: te quedan %', fmt_int(bal); end if;
  insert into ex_pred(player, match_id, kind, pick, stake, odds, win_from, win_to)
    values (me, p_match, 'gol', p_pick, p_stake, o, d1, d2) returning id into pid;
  insert into ledger(player, amount, kind, note)
    values (me, -p_stake, 'pred_apuesta', 'Gol en 10 min: ' || case p_pick when 'si' then 'sí' else 'no' end || ' ' || fmt_odds(o) || ' · ' || m.home || ' vs ' || m.away);
  perform bump();
  return jsonb_build_object('id', pid, 'saldo', bal - p_stake, 'odds', o, 'desde', d1, 'hasta', d2);
end $$;
-- 3) y 8) ronda de Valorant (la de 049): lectura fresca, ritmo normal y la cuota que no sube
create or replace function ex_pred_ronda(p_match text, p_ref text, p_round int, p_pick text, p_stake int, p_odds numeric default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); m matches; o numeric; bal int; pid bigint; mx int := ex_set_int('pred_max', 50); ob ex_pred_obs; e numeric; lo int; hi int; rf text := lower(trim(coalesce(p_ref, ''))); mg int := ex_set_int('pred_ronda_margen', 3); nlo int; nhi int; cu jsonb;
begin
  if me is null or not is_player() then raise exception 'Tienes que entrar primero'; end if;
  perform pay_week();
  perform pg_advisory_xact_lock(hashtext(me::text));                       -- 094: el candado primero y la hora de verdad despues
  select * into m from matches where id = p_match;
  if not found then raise exception 'Ese partido no existe'; end if;
  if m.sport <> 'v' then raise exception 'Este partido no admite predicciones rápidas'; end if;
  if m.status <> 'live' or m.starts_at > now() or m.starts_at < now() - interval '12 hours' then raise exception 'El partido no está en juego ahora mismo'; end if;
  if rf = '' or length(rf) > 40 then raise exception 'Falta el mapa'; end if;
  if p_pick not in ('1', '2') then raise exception 'Elige un equipo'; end if;
  if p_stake is null or p_stake < 1 or p_stake > mx then raise exception 'La predicción rápida va de 1 a %', mx; end if;
  select * into ob from ex_pred_obs where match_id = p_match and ref = rf;
  if not found or ob.at < now() - make_interval(secs => ex_set_int('pred_obs_max', 360)) then
    raise exception 'Aún no tengo datos frescos de este mapa: espera al próximo ciclo del sincronizador';
  end if;
  e := greatest(0, extract(epoch from clock_timestamp() - ob.at));
  nlo := ob.n + floor(e / greatest(40, ex_set_int('pred_ronda_ritmo', 120)))::int;
  nhi := ob.n + 1 + ceil(e / 40)::int;
  if nlo <= 13 and nhi >= 9 then raise exception 'Estamos cerca del descanso entre mitades: sin predicciones hasta pasarlo'; end if;
  if nlo >= 19 then raise exception 'El mapa está acabando: sin predicciones hasta el siguiente'; end if;
  lo := nlo + 1 + mg;
  hi := nhi + 1 + mg;
  -- 094: aunque todas las rondas desde la lectura hubieran durado lo minimo, la primera admitida aun no ha empezado
  lo := greatest(lo, ob.n + floor(e / greatest(20, ex_set_int('pred_ronda_min', 45)))::int + 2);
  if p_round is null or p_round < lo then raise exception 'Esa ronda puede haber empezado ya en el directo: la primera que se puede apostar es la %', lo; end if;
  if p_round > hi then raise exception 'Esa ronda está demasiado lejos'; end if;
  cu := ex_pred_cuotas(m);
  if not (cu->>'ok')::boolean then raise exception '%', cu->>'why'; end if;
  o := (cu->>case p_pick when '1' then 'c1' else 'c2' end)::numeric;
  if p_odds is not null then
    if abs(o - p_odds) > 0.05 then raise exception 'La cuota ha cambiado: ahora es % (te enseñaban %)', replace(o::text, '.', ','), replace(p_odds::text, '.', ','); end if;
    o := least(o, p_odds);                                                -- 094: nunca por encima de la de verdad
  end if;
  perform ex_pred_puede(me, p_match);
  if exists (select 1 from ex_pred where player = me and match_id = p_match and kind = 'ronda' and ref = rf and n = p_round) then
    raise exception 'Ya has apostado a esa ronda';
  end if;
  select coalesce(sum(amount), 0) into bal from ledger where player = me;
  if p_stake > bal then raise exception 'No tienes saldo suficiente: te quedan %', fmt_int(bal); end if;
  insert into ex_pred(player, match_id, kind, pick, ref, n, stake, odds) values (me, p_match, 'ronda', p_pick, rf, p_round, p_stake, o) returning id into pid;
  insert into ledger(player, amount, kind, note)
    values (me, -p_stake, 'pred_apuesta', 'Ronda ' || p_round || ' de ' || initcap(rf) || ': ' || pick_name(m, p_pick) || ' ' || fmt_odds(o));
  perform bump();
  return jsonb_build_object('id', pid, 'saldo', bal - p_stake, 'odds', o);
end $$;
-- 3) cada lectura de un mapa: antes de apuntarla, devuelve las predicciones a rondas ya acabadas que empezaron antes de apostar
-- (la ronda R acabo y despues se han jugado nn - R rondas mas, cada una de pred_ronda_min segundos como poco: R empezo antes de
--  ahora - (nn - R + 1) * pred_ronda_min; si la prediccion es posterior, se hizo con la ronda ya en marcha)
create or replace function sync_ex_pred_put(p_secret text, p_rows jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare r jsonb; k int := 0; x ex_pred; rf text; nn int; mn int := greatest(20, ex_set_int('pred_ronda_min', 45)); dev int := 0;
begin
  -- 094: tambien si la clave guardada faltara (p_secret <> null da null y el if dejaria pasar)
  if p_secret is null or (select value #>> '{}' from settings where key = 'sync_secret') is null
     or p_secret <> (select value #>> '{}' from settings where key = 'sync_secret') then raise exception 'Clave de sincronización no válida'; end if;
  for r in select * from jsonb_array_elements(coalesce(p_rows, '[]'::jsonb)) loop
    if not exists (select 1 from matches where id = r->>'match') then continue; end if;
    rf := lower(trim(r->>'ref')); nn := greatest(0, (r->>'n')::int);
    for x in select * from ex_pred where match_id = r->>'match' and kind = 'ronda' and ref = rf and status = 'open' and n <= nn
               and placed_at > now() - make_interval(secs => (nn - n + 1) * mn) for update loop
      update ex_pred set status = 'void', payout = x.stake, settled_at = now(),
             evidence = 'La ronda ' || x.n || ' ya había empezado cuando se hizo la predicción: se devuelve' where id = x.id;
      insert into ledger(player, amount, kind, note) values (x.player, x.stake, 'pred_devol', 'Predicción devuelta: la ronda ' || x.n || ' ya había empezado');
      dev := dev + 1;
    end loop;
    insert into ex_pred_obs(match_id, ref, n, at) values (r->>'match', rf, nn, now())
    on conflict (match_id, ref) do update set n = greatest(ex_pred_obs.n, excluded.n), at = now();
    k := k + 1;
  end loop;
  delete from ex_pred_obs where at < now() - interval '3 days';
  if dev > 0 then perform bump(); end if;
  return k;
end $$;

-- 9) rescate: saldo y todo lo que esta en juego, mirado bajo el candado del jugador
create or replace function claim_rescue() returns int
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); amt int := coalesce((select (value #>> '{}')::int from settings where key = 'rescue_amount'), 100); minas boolean := false;
begin
  if me is null or not is_player() then raise exception 'Tienes que entrar primero'; end if;
  perform pg_advisory_xact_lock(hashtext(me::text));
  if (select coalesce(sum(amount), 0) from ledger where player = me) >= 10 then raise exception 'El rescate es solo si te quedas a cero'; end if;
  if to_regclass('public.jg_minas') is not null then        -- con SQL dinamico: sin la tabla, la consulta ni se prepara
    execute 'select exists (select 1 from jg_minas where player = $1 and estado = ''curso'')' into minas using me;
  end if;
  if minas or exists (select 1 from bets where player = me and status = 'open')
     or exists (select 1 from combos where player = me and status = 'open')
     or exists (select 1 from ex_pred where player = me and status = 'open')
     or exists (select 1 from challenges where status in ('pending', 'accepted') and (from_player = me or (to_player = me and status = 'accepted'))) then
    raise exception 'Tienes apuestas en juego: espera a que acaben';
  end if;
  insert into ledger(player, amount, kind, note, week) values (me, amt, 'rescate', 'Rescate', madrid_week())
  on conflict (player, week) where kind = 'rescate' do nothing;
  if not found then raise exception 'Ya has pedido el rescate esta semana'; end if;
  perform bump();
  return amt;
end $$;

-- (create or replace no toca los permisos: ex_pred_gol, ex_pred_ronda y claim_rescue siguen para authenticated, sync_ex_pred_put con la clave)
select bump();
