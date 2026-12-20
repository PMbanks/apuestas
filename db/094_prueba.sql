-- Prueba de db/094_predicciones.sql, para el editor SQL de Supabase (va despues de 094). Con dos jugadores de verdad que no esten fuera y
-- partidos inventados (zz94:...). Comprueba: (8) mandar una cuota 0,04 por encima no la sube (se guarda la de verdad) y una por debajo se
-- respeta; (3) con la lectura del mapa de hace 7 minutos no se predice; con una fresca, la primera ronda admitida es la de siempre; la
-- lectura siguiente devuelve la prediccion a una ronda ya acabada que empezo despues de apostar y deja la de una que se aposto con tiempo;
-- (9) el rescate no se da con una combinada abierta y si sin ella.
-- Al final lanza un error A PROPOSITO para que se deshaga todo: "PRUEBA SUPERADA".
do $$
declare
  sec text := (select value #>> '{}' from settings where key = 'sync_secret');
  yo uuid := (select id from players where not excluido order by created_at, id limit 1);
  otro uuid := (select id from players where not excluido order by created_at, id offset 1 limit 1);
  m matches; q jsonb; o numeric; r jsonb; p1 bigint; p2 bigint; c bigint; bal int;
begin
  if sec is null then raise exception 'FALLO: no hay clave del sincronizador'; end if;
  if otro is null then raise exception 'FALLO: hacen falta dos jugadores'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', yo::text, 'role', 'authenticated')::text, true);
  perform pay_week();
  insert into ledger(player, amount, kind, note) values (yo, 5000, 'ajuste', 'prueba 094'), (otro, 5000, 'ajuste', 'prueba 094');
  insert into matches(id, sport, league, league_name, home, away, starts_at, status, score, odds_1, odds_2, bo, details) values
    ('zz94:f1', 'f', 'esp.1', 'LaLiga', 'Local', 'Fuera', now() - interval '25 minutes', 'live', '0:0', 1.80, 4.20, null, '{"espn":{"sport":"soccer","league":"esp.1","event":"1"}}'),
    ('zz94:f2', 'f', 'esp.1', 'LaLiga', 'Otro', 'Mas', now() - interval '25 minutes', 'live', '0:0', 1.80, 4.20, null, '{"espn":{"sport":"soccer","league":"esp.1","event":"2"}}'),
    ('zz94:v2', 'v', 'ps:valorant:9', 'VCT', 'Siete', 'Ocho', now() - interval '30 minutes', 'live', '0:0', 1.70, 2.20, 3, '{}'),
    ('zz94:v', 'v', 'ps:valorant:9', 'VCT', 'Nova', 'Rival', now() - interval '30 minutes', 'live', '0:0', 1.70, 2.20, 3, '{}');
  perform sync_ex_live_put(sec, '[{"match":"zz94:f1","data":{"k":"f","hs":0,"as":0,"min":20,"per":1}},{"match":"zz94:f2","data":{"k":"f","hs":0,"as":0,"min":20,"per":1}},{"match":"zz94:v","data":{"k":"s","a":0,"b":0,"bo":3,"ra":2,"rb":0}},{"match":"zz94:v2","data":{"k":"s","a":0,"b":0,"bo":3,"ra":8,"rb":6}}]'::jsonb);

  -- 8) la cuota que manda la app no sube la de verdad
  select * into m from matches where id = 'zz94:f1';
  q := ex_pred_cuotas(m);
  if not (q->>'ok')::boolean then raise exception 'FALLO: no hay cuotas de gol: %', q; end if;
  o := (q->>'si')::numeric;
  r := ex_pred_gol('zz94:f1', 'si', 10, o + 0.04);
  if (r->>'odds')::numeric <> o or (select odds from ex_pred where id = (r->>'id')::bigint) <> o then raise exception 'FALLO: mandando % se guarda % (la de verdad es %)', o + 0.04, r->>'odds', o; end if;
  r := ex_pred_gol('zz94:f2', 'si', 10, o - 0.04);
  if (r->>'odds')::numeric <> o - 0.04 then raise exception 'FALLO: mandando una cuota menor no se respeta la que vio (%)', r->>'odds'; end if;
  begin perform ex_pred_gol('zz94:f2', 'no', 10, 9.99); raise exception 'FALLO: una cuota muy distinta entra';
  exception when others then if sqlerrm like 'FALLO%' then raise; end if; end;

  -- 3) Valorant: lectura vieja no; fresca si, desde la ronda de siempre
  insert into ex_pred_obs(match_id, ref, n, at) values ('zz94:v', 'ascent', 2, now() - interval '7 minutes')
    on conflict (match_id, ref) do update set n = excluded.n, at = excluded.at;
  begin perform ex_pred_ronda('zz94:v', 'ascent', 7, '1', 10); raise exception 'FALLO: se predice con la lectura del mapa de hace 7 minutos';
  exception when others then if sqlerrm like 'FALLO%' then raise; end if; end;
  update ex_pred_obs set at = now() where match_id = 'zz94:v' and ref = 'ascent';
  begin perform ex_pred_ronda('zz94:v', 'ascent', 5, '1', 10); raise exception 'FALLO: se predice la ronda 5 con 2 jugadas';
  exception when others then if sqlerrm like 'FALLO%' then raise; end if; end;
  p1 := (ex_pred_ronda('zz94:v', 'ascent', 6, '1', 10) ->> 'id')::bigint;
  -- otra de otro jugador, hecha hace 10 minutos a la ronda 5 (con tiempo de sobra)
  insert into ex_pred(player, match_id, kind, pick, ref, n, stake, odds, placed_at) values (otro, 'zz94:v', 'ronda', '2', 'ascent', 5, 10, 2.00, now() - interval '10 minutes') returning id into p2;
  -- lectura siguiente: 7 rondas jugadas. La 6 acabo y, con 45 s por ronda como poco, empezo hace mas de 90 s: antes de p1, que es de ahora
  perform sync_ex_pred_put(sec, '[{"match":"zz94:v","ref":"ascent","n":7}]'::jsonb);
  if (select status from ex_pred where id = p1) <> 'void' or (select count(*) from ledger where player = yo and kind = 'pred_devol' and amount = 10 and note like '%ronda 6%') <> 1 then
    raise exception 'FALLO: la prediccion a una ronda ya empezada no se devuelve una vez';
  end if;
  if (select status from ex_pred where id = p2) <> 'open' then raise exception 'FALLO: se devuelve una prediccion hecha con tiempo'; end if;
  if (select n from ex_pred_obs where match_id = 'zz94:v' and ref = 'ascent') <> 7 then raise exception 'FALLO: no se apunta la lectura'; end if;

  -- 3) lectura de hace 5 minutos con 14 rondas: con rondas de 45 s podrian ir 20 jugadas, asi que la primera admitida es la 22
  insert into ex_pred_obs(match_id, ref, n, at) values ('zz94:v2', 'bind', 14, now() - interval '300 seconds')
    on conflict (match_id, ref) do update set n = excluded.n, at = excluded.at;
  begin perform ex_pred_ronda('zz94:v2', 'bind', 21, '1', 10); raise exception 'FALLO: se admite una ronda que con rondas cortas ya podria haber empezado';
  exception when others then if sqlerrm like 'FALLO%' then raise; end if; end;
  perform ex_pred_ronda('zz94:v2', 'bind', 22, '1', 10);
  if pg_get_functiondef('ex_pred_gol(text,text,integer,numeric)'::regprocedure) !~ 'd1 := clock_timestamp\(\)' then raise exception 'FALLO: la ventana de gol no se calcula con la hora de despues del candado'; end if;
  if pg_get_functiondef('claim_rescue()'::regprocedure) !~ 'execute ' then raise exception 'FALLO: el rescate no mira Minas con SQL dinamico'; end if;

  -- 9) rescate
  perform set_config('request.jwt.claims', json_build_object('sub', otro::text, 'role', 'authenticated')::text, true);
  update ex_pred set status = 'lost', settled_at = now() where player = otro and status = 'open';
  update challenges set status = 'void' where status in ('pending', 'accepted') and (from_player = otro or to_player = otro);
  update bets set status = 'void', settled_at = now() where player = otro and status = 'open';
  update combos set status = 'void', settled_at = now() where player = otro and status = 'open';
  delete from ledger where player = otro and kind = 'rescate' and week = madrid_week();
  select coalesce(sum(amount), 0) into bal from ledger where player = otro;
  if bal <> 0 then insert into ledger(player, amount, kind, note) values (otro, -bal, 'ajuste', 'prueba 094 a cero'); end if;
  insert into combos(player, stake, odds) values (otro, 100, 3.00) returning id into c;
  begin perform claim_rescue(); raise exception 'FALLO: rescate con una combinada abierta';
  exception when others then if sqlerrm like 'FALLO%' then raise; end if; if sqlerrm not like 'Tienes apuestas en juego%' then raise exception 'FALLO: rescate dice %', sqlerrm; end if; end;
  update combos set status = 'lost', settled_at = now() where id = c;
  if claim_rescue() <= 0 then raise exception 'FALLO: sin nada en juego no da el rescate'; end if;

  raise exception 'PRUEBA SUPERADA: la cuota de la app no sube la de verdad; Valorant solo con lectura fresca y se devuelve lo apostado a una ronda ya empezada (y no lo hecho con tiempo); el rescate mira tambien combinadas, predicciones, retos y Minas';
end $$;
