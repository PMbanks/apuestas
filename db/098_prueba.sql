-- Prueba de db/098_cashout_confirmado.sql, para el editor SQL de Supabase (va despues de 098). Con un jugador de verdad que no este
-- fuera y partidos inventados (zz98:...). Comprueba: en juego el cash out no paga al momento; pulsar dos veces es una sola peticion;
-- se cobra una sola vez con la lectura siguiente; gol, mapa o ronda en contra, valor hundido, partido acabado o sin lectura en 3
-- minutos = no se cobra y no se mueve nada; combinadas esperan a TODOS sus partidos en juego; antes de empezar cobra al momento.
-- Al final lanza un error A PROPOSITO para que se deshaga todo: "PRUEBA SUPERADA".
do $$
declare
  sec text := (select value #>> '{}' from settings where key = 'sync_secret');
  yo uuid := (select id from players where not excluido order by created_at, id limit 1);
  r jsonb; q jsonb; b1 bigint; b2 bigint; c1 bigint; v int; s0 bigint; s text; n int;
begin
  if sec is null then raise exception 'FALLO: no hay clave del sincronizador'; end if;
  if yo is null then raise exception 'FALLO: no hay ningun jugador para probar'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', yo::text, 'role', 'authenticated')::text, true);
  perform pay_week();
  insert into ledger(player, amount, kind, note) values (yo, 20000, 'ajuste', 'prueba 098');
  insert into matches(id, sport, league, league_name, home, away, starts_at, status, score, odds_1, odds_x, odds_2, bo, details)
  select 'zz98:' || x, 'f', 'espn:esp.1', 'Liga', 'Local ' || x, 'Visitante ' || x, now() + interval '2 hours', 'scheduled', null, 2.00, 3.20, 3.50, null, '{}'
    from unnest(array['gol', 'ok', 'tarde', 'fin', 'valor', 'c1', 'c2', 'c3', 'pre']) x;
  insert into matches(id, sport, league, league_name, home, away, starts_at, status, score, odds_1, odds_2, bo, details)
  select 'zz98:' || x, 'v', 'ps:valorant:9', 'VCT', 'Nova ' || x, 'Rival ' || x, now() + interval '2 hours', 'scheduled', null, 1.80, 2.00, 3, '{}'
    from unnest(array['contra', 'favor', 'mapa']) x;

  -- una apuesta antes de empezar y el partido pasa a jugarse, con la lectura de hace un minuto
  create temp table zz98_b(m text primary key, b bigint) on commit drop;
  insert into zz98_b select x, (place_bet('zz98:' || x, '1', 100) ->> 'bet')::bigint
    from unnest(array['gol', 'ok', 'tarde', 'fin', 'valor', 'contra', 'favor', 'mapa', 'pre']) x;
  c1 := (place_combo('[{"match":"zz98:c1","pick":"1"},{"match":"zz98:c2","pick":"1"}]'::jsonb, 100) ->> 'combo')::bigint;

  -- antes del partido sigue cobrando al momento
  r := cash_out((select b from zz98_b where m = 'pre'));
  if coalesce((r->>'pendiente')::boolean, false) or (select status from bets where id = (select b from zz98_b where m = 'pre')) <> 'cashout' then
    raise exception 'FALLO: antes de empezar deberia cobrar al momento: %', r; end if;

  update matches set starts_at = now() - interval '30 minutes', status = 'live' where id like 'zz98:%' and id <> 'zz98:pre';
  insert into ex_live(match_id, data, at)
    select id, case when sport = 'f' then '{"k":"f","hs":0,"as":0,"min":30,"per":1}'::jsonb else '{"k":"s","a":0,"b":0,"bo":3,"ra":5,"rb":5}'::jsonb end, now() - interval '1 minute'
      from matches where id like 'zz98:%' and id <> 'zz98:pre';

  -- una app vieja no puede cancelar en directo (y no se mueve nada)
  b1 := (select b from zz98_b where m = 'gol');
  begin perform cash_out(b1); raise exception 'FALLO: una app vieja cancela en directo';
  exception when others then if sqlerrm not like 'Recarga%' then raise; end if; end;

  -- pedir no mueve dinero; pedir otra vez es la misma peticion
  select coalesce(sum(amount), 0) into s0 from ledger where player = yo;
  r := cash_out(b1, null, true);
  if not (r->>'pendiente')::boolean then raise exception 'FALLO: en juego no queda pendiente: %', r; end if;
  if cash_out(b1, null, true) ->> 'id' <> r ->> 'id' or (select count(*) from cash_pide where bet_id = b1) <> 1 then raise exception 'FALLO: dos peticiones de la misma apuesta'; end if;
  if (select coalesce(sum(amount), 0) from ledger where player = yo) <> s0 or (select status from bets where id = b1) <> 'open' then raise exception 'FALLO: pedir ha movido dinero'; end if;
  if (select x -> 'pide' ->> 'value' from jsonb_array_elements(cash_out_quotes()) x where (x->>'bet')::bigint = b1) is distinct from r ->> 'value' then
    raise exception 'FALLO: cash_out_quotes no dice que esta esperando'; end if;

  -- gol antes de confirmar: no se cobra, la apuesta sigue
  perform sync_ex_live_put(sec, '[{"match":"zz98:gol","data":{"k":"f","hs":0,"as":1,"min":31,"per":1}}]');
  if (select estado || why from cash_pide where bet_id = b1) <> 'noCambió el marcador' or (select status from bets where id = b1) <> 'open'
     or (select coalesce(sum(amount), 0) from ledger where player = yo) <> s0 then raise exception 'FALLO: con gol no se ha cancelado bien'; end if;

  -- sin cambios: se cobra lo ensenado, una sola vez
  b1 := (select b from zz98_b where m = 'ok');
  v := (cash_out(b1, null, true) ->> 'value')::int;
  perform sync_ex_live_put(sec, '[{"match":"zz98:ok","data":{"k":"f","hs":0,"as":0,"min":31,"per":1}}]');
  perform sync_ex_live_put(sec, '[{"match":"zz98:ok","data":{"k":"f","hs":0,"as":0,"min":32,"per":1}}]');
  if (select status from bets where id = b1) <> 'cashout' or (select payout from bets where id = b1) <> v
     or (select count(*) from ledger where bet_id = b1 and amount > 0) <> 1 or (select amount from ledger where bet_id = b1 and amount > 0) <> v
     or (select estado from cash_pide where bet_id = b1) <> 'cobrado' then raise exception 'FALLO: no se ha cobrado una vez lo ensenado (%)', v; end if;
  begin perform cash_out(b1, null, true); raise exception 'FALLO: se cobra dos veces';
  exception when others then if sqlerrm like 'FALLO%' then raise; end if; end;

  -- la misma lectura no confirma
  b1 := (select b from zz98_b where m = 'tarde');
  perform cash_out(b1, null, true);
  update ex_live set data = data where match_id = 'zz98:tarde';
  if (select estado from cash_pide where bet_id = b1 and estado = 'espera') is null then raise exception 'FALLO: confirma con la misma lectura'; end if;
  -- sin lectura en 3 minutos: caduca, y la que llegue tarde no paga
  update cash_pide set pedido = clock_timestamp() - interval '4 minutes' where bet_id = b1;
  perform sync_ex_live_put(sec, '[{"match":"zz98:tarde","data":{"k":"f","hs":0,"as":0,"min":34,"per":1}}]');
  if (select estado || why from cash_pide where bet_id = b1) <> 'noNo llegó una lectura nueva del marcador' or (select status from bets where id = b1) <> 'open' then
    raise exception 'FALLO: una peticion caducada no se ha cerrado bien'; end if;
  -- y se puede pedir otra vez
  update ex_live set at = now() - interval '1 minute' where match_id = 'zz98:tarde';
  r := cash_out(b1, null, true);
  if (select count(*) from cash_pide where bet_id = b1) <> 2 then raise exception 'FALLO: no deja pedir otra vez: %', r; end if;
  update cash_pide set pedido = clock_timestamp() - interval '4 minutes' where bet_id = b1 and estado = 'espera';
  if (select x ->> 'estado' from jsonb_array_elements(cash_pendientes()) x where (x->>'id')::bigint = (r->>'id')::bigint) <> 'no' then raise exception 'FALLO: cash_pendientes no caduca'; end if;

  -- el partido acaba antes de la lectura: no hay cash out y la apuesta se paga como siempre
  b1 := (select b from zz98_b where m = 'fin');
  perform cash_out(b1, null, true);
  update matches set status = 'final', winner = '1', score = '1:0' where id = 'zz98:fin';
  if (select estado from cash_pide where bet_id = b1) <> 'no' then raise exception 'FALLO: la peticion sigue viva con el partido acabado'; end if;
  perform settle_match('zz98:fin');
  if (select status from bets where id = b1) <> 'won' or (select count(*) from ledger where bet_id = b1 and amount > 0) <> 1 then raise exception 'FALLO: la apuesta no se ha pagado como siempre'; end if;

  -- mismo marcador pero ya vale mucho menos (del 30 al 89 empatando)
  b1 := (select b from zz98_b where m = 'valor');
  perform cash_out(b1, null, true);
  perform sync_ex_live_put(sec, '[{"match":"zz98:valor","data":{"k":"f","hs":0,"as":0,"min":89,"per":2}}]');
  if (select estado from cash_pide where bet_id = b1) <> 'no' or (select status from bets where id = b1) <> 'open' then
    raise exception 'FALLO: paga de mas con el valor hundido'; end if;

  -- series: ronda en contra cancela; a favor cobra lo ensenado; cambio de mapa cancela
  b1 := (select b from zz98_b where m = 'contra');
  perform cash_out(b1, null, true);
  perform sync_ex_live_put(sec, '[{"match":"zz98:contra","data":{"k":"s","a":0,"b":0,"bo":3,"ra":5,"rb":7}}]');
  if (select estado from cash_pide where bet_id = b1) <> 'no' or (select status from bets where id = b1) <> 'open' then raise exception 'FALLO: ronda en contra y cobra'; end if;
  b1 := (select b from zz98_b where m = 'favor');
  v := (cash_out(b1, null, true) ->> 'value')::int;
  perform sync_ex_live_put(sec, '[{"match":"zz98:favor","data":{"k":"s","a":0,"b":0,"bo":3,"ra":7,"rb":5}}]');
  if (select status from bets where id = b1) <> 'cashout' or (select payout from bets where id = b1) <> v then raise exception 'FALLO: ronda a favor y no cobra lo ensenado'; end if;
  b1 := (select b from zz98_b where m = 'mapa');
  perform cash_out(b1, null, true);
  perform sync_ex_live_put(sec, '[{"match":"zz98:mapa","data":{"k":"s","a":1,"b":0,"bo":3,"ra":0,"rb":0}}]');
  if (select estado from cash_pide where bet_id = b1) <> 'no' then raise exception 'FALLO: cambia de mapa y cobra'; end if;

  -- combinada con dos partidos en juego: espera a los dos, cobra una vez
  select coalesce(sum(amount), 0) into s0 from ledger where player = yo;
  r := combo_cash_out(c1, null, true);
  v := (r->>'value')::int;
  if not (r->>'pendiente')::boolean or combo_cash_out(c1, null, true) ->> 'id' <> r ->> 'id' then raise exception 'FALLO: la combinada no queda pendiente una vez: %', r; end if;
  if (select coalesce(sum(amount), 0) from ledger where player = yo) <> s0 then raise exception 'FALLO: pedir la combinada ha movido dinero'; end if;
  perform sync_ex_live_put(sec, '[{"match":"zz98:c1","data":{"k":"f","hs":0,"as":0,"min":31,"per":1}}]');
  if (select status from combos where id = c1) <> 'open' or (select estado from cash_pide where combo_id = c1) <> 'espera' then raise exception 'FALLO: la combinada no espera al segundo partido'; end if;
  perform sync_ex_live_put(sec, '[{"match":"zz98:c2","data":{"k":"f","hs":0,"as":0,"min":31,"per":1}}]');
  perform sync_ex_live_put(sec, '[{"match":"zz98:c2","data":{"k":"f","hs":0,"as":0,"min":32,"per":1}}]');
  if (select status from combos where id = c1) <> 'cashout' or (select payout from combos where id = c1) <> v
     or (select coalesce(sum(amount), 0) from ledger where player = yo) <> s0 + v then raise exception 'FALLO: la combinada no ha cobrado una vez lo ensenado'; end if;

  -- nadie sin cuenta puede pedir, y nadie puede resolver a mano
  foreach s in array array['cash_out(bigint,integer,boolean)', 'combo_cash_out(bigint,integer,boolean)', 'cash_pendientes()'] loop
    if has_function_privilege('anon', s, 'execute') then raise exception 'FALLO: anon puede llamar a %', s; end if;
    if not has_function_privilege('authenticated', s, 'execute') then raise exception 'FALLO: un jugador no puede llamar a %', s; end if;
  end loop;
  foreach s in array array['co_resuelve(bigint)', 'co_no(bigint,text)', 'co_foto(text,text,numeric)', 'co_caduca(uuid)', 'co_pide_j(bigint,bigint)'] loop
    if has_function_privilege('authenticated', s, 'execute') then raise exception 'FALLO: un jugador puede llamar a %', s; end if;
  end loop;
  if has_table_privilege('authenticated', 'cash_pide', 'select') or has_table_privilege('authenticated', 'cash_pide', 'insert') then raise exception 'FALLO: cash_pide se toca desde la app'; end if;
  if to_regprocedure('cash_out(bigint,integer)') is not null or to_regprocedure('combo_cash_out(bigint,integer)') is not null then raise exception 'FALLO: quedan las funciones viejas'; end if;

  raise exception 'PRUEBA SUPERADA: en juego el cash out se confirma con la siguiente lectura, se cobra una sola vez y si no se confirma no se mueve nada';
end $$;
