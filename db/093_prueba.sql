-- Prueba de db/093_apuestas.sql, para el editor SQL de Supabase (va despues de 093). Con un jugador de verdad que no este fuera y
-- partidos inventados (zz93:...). Comprueba: (2) al acabar el partido se devuelven solo las apuestas en directo que siguen abiertas (una ya
-- retirada no cobra otra vez) y el indice unico no deja un segundo cobro de la misma apuesta; (4) Valorant sin marcador de rondas no tiene
-- cuota en directo; con rondas si; si el elegido gana rondas antes de la siguiente lectura se anula y se devuelve, si las pierde queda
-- confirmada; (5) las tres funciones de apostar bloquean el partido y usan la hora de verdad, y apostar sigue funcionando (simple y
-- combinada) y se cierra con el partido empezado; (6) sin cash out de un mapa ya perdido; el ya ganado y la serie si.
-- Al final lanza un error A PROPOSITO para que se deshaga todo: "PRUEBA SUPERADA".
do $$
declare
  sec text := (select value #>> '{}' from settings where key = 'sync_secret');
  yo uuid := (select id from players where not excluido order by created_at, id limit 1);
  r jsonb; m matches; b8 bigint; b9 bigint; b1 bigint; b2 bigint; b3 bigint; b4 bigint; b5 bigint; b6 bigint; b7 bigint; n int; s text;
begin
  if sec is null then raise exception 'FALLO: no hay clave del sincronizador'; end if;
  if yo is null then raise exception 'FALLO: no hay ningun jugador para probar'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', yo::text, 'role', 'authenticated')::text, true);
  perform pay_week();
  insert into ledger(player, amount, kind, note) values (yo, 20000, 'ajuste', 'prueba 093');
  insert into matches(id, sport, league, league_name, home, away, starts_at, status, score, odds_1, odds_2, bo, details) values
    ('zz93:v', 'v', 'ps:valorant:9', 'VCT', 'Nova', 'Rival', now() - interval '40 minutes', 'live', '0:0', 1.80, 2.00, 3, '{}'),
    ('zz93:v2', 'v', 'ps:valorant:9', 'VCT', 'Uno', 'Dos', now() - interval '40 minutes', 'live', '0:0', 1.80, 2.00, 3, '{}'),
    ('zz93:v3', 'v', 'ps:valorant:9', 'VCT', 'Tres', 'Cuatro', now() - interval '60 minutes', 'live', '1:0', 1.80, 2.00, 3,
      '{"ids":{"a":"A","b":"B"},"games":[{"n":"1","st":"finished","w":"A"}]}'),
    ('zz93:v4', 'v', 'ps:valorant:9', 'VCT', 'Cinco', 'Seis', now() - interval '40 minutes', 'live', '0:0', 1.80, 2.00, 3, '{}'),
    ('zz93:f1', 'f', 'esp.1', 'LaLiga', 'Local', 'Fuera', now() + interval '2 days', 'scheduled', null, 2.10, 3.20, null, '{}'),
    ('zz93:f2', 'f', 'esp.1', 'LaLiga', 'Otro', 'Mas', now() + interval '2 days', 'scheduled', null, 1.90, 3.60, null, '{}'),
    ('zz93:f3', 'f', 'esp.1', 'LaLiga', 'Tarde', 'Ya', now() - interval '1 second', 'scheduled', null, 1.90, 3.60, null, '{}');
  update matches set odds_x = 3.30 where id like 'zz93:f%';

  -- 4) sin marcador de rondas no hay cuota en directo en Valorant
  perform sync_ex_live_put(sec, '[{"match":"zz93:v","data":{"k":"s","a":0,"b":0,"bo":3,"ra":null,"rb":null}}]'::jsonb);
  select * into m from matches where id = 'zz93:v';
  if ex_live_odds(m, '1') is not null then raise exception 'FALLO: hay cuota en directo sin marcador de rondas'; end if;
  begin perform place_live_bet('zz93:v', '1', 100); raise exception 'FALLO: se apuesta en directo sin marcador de rondas';
  exception when others then if sqlerrm like 'FALLO%' then raise; end if; end;
  update ex_live set data = '{"k":"s","a":0,"b":0,"bo":3,"ra":5,"rb":5}' where match_id = 'zz93:v';
  if ex_live_odds(m, '1') is null or ex_live_odds(m, '2') is null then raise exception 'FALLO: con rondas no hay cuota en directo'; end if;
  b1 := (place_live_bet('zz93:v', '1', 100) ->> 'bet')::bigint;
  b2 := (place_live_bet('zz93:v', '2', 100) ->> 'bet')::bigint;
  if (select live_snap->>'ra' from bets where id = b1) is distinct from '5' then raise exception 'FALLO: la foto de la apuesta no lleva las rondas'; end if;
  -- siguiente lectura: Nova (local) gana una ronda: la de Nova se anula, la de Rival queda confirmada
  update ex_live set data = '{"k":"s","a":0,"b":0,"bo":3,"ra":6,"rb":5}', at = now() + interval '20 seconds' where match_id = 'zz93:v';
  if (select status from bets where id = b1) <> 'void' then raise exception 'FALLO: la apuesta al que gano rondas no se anula'; end if;
  if (select count(*) from ledger where bet_id = b1 and kind = 'devolucion' and amount = 100) <> 1 then raise exception 'FALLO: no se devuelve una vez la anulada'; end if;
  if (select status from bets where id = b2) <> 'open' or (select live_snap from bets where id = b2) is not null then raise exception 'FALLO: la apuesta al que perdio rondas no queda confirmada'; end if;

  -- 4) de 10-8 a 12-10: la misma ventaja, pero el local esta mas cerca de ganar el mapa: la suya se anula, la del visitante sigue
  perform sync_ex_live_put(sec, '[{"match":"zz93:v4","data":{"k":"s","a":0,"b":0,"bo":3,"ra":10,"rb":8}}]'::jsonb);
  b8 := (place_live_bet('zz93:v4', '1', 100) ->> 'bet')::bigint;
  b9 := (place_live_bet('zz93:v4', '2', 100) ->> 'bet')::bigint;
  update ex_live set data = '{"k":"s","a":0,"b":0,"bo":3,"ra":12,"rb":10}', at = now() + interval '20 seconds' where match_id = 'zz93:v4';
  if (select status from bets where id = b8) <> 'void' then raise exception 'FALLO: de 10-8 a 12-10 la apuesta al que lidera no se anula'; end if;
  if (select status from bets where id = b9) <> 'open' or (select live_snap from bets where id = b9) is not null then raise exception 'FALLO: de 10-8 a 12-10 la del visitante no queda confirmada'; end if;
  if pg_get_functiondef('place_live_bet(text,text,integer,numeric)'::regprocedure) !~ 'from ex_live where match_id = m.id for share' then raise exception 'FALLO: place_live_bet no bloquea la lectura del directo'; end if;

  -- 2) el partido acaba con una en revision y otra ya retirada (cash out a la vez)
  perform sync_ex_live_put(sec, '[{"match":"zz93:v2","data":{"k":"s","a":1,"b":0,"bo":3,"ra":3,"rb":2}}]'::jsonb);
  b3 := (place_live_bet('zz93:v2', '1', 100) ->> 'bet')::bigint;
  b4 := (place_live_bet('zz93:v2', '2', 100) ->> 'bet')::bigint;
  update bets set status = 'cashout', payout = 40, settled_at = now() where id = b4;       -- como si el cash out hubiera entrado justo antes
  insert into ledger(player, amount, kind, note, bet_id) values (yo, 40, 'cashout', 'prueba 093', b4);
  update matches set status = 'final', winner = '1', score = '2:0' where id = 'zz93:v2';
  if (select status from bets where id = b3) <> 'void' or (select count(*) from ledger where bet_id = b3 and kind = 'devolucion') <> 1 then
    raise exception 'FALLO: la apuesta en revision no se devuelve una vez al acabar';
  end if;
  if (select status from bets where id = b4) <> 'cashout' or (select count(*) from ledger where bet_id = b4 and amount > 0) <> 1 then
    raise exception 'FALLO: la apuesta retirada cobra otra vez al acabar';
  end if;
  if to_regclass('public.ledger_un_cobro_por_apuesta') is null then raise exception 'FALLO: falta el indice ledger_un_cobro_por_apuesta (mira el aviso al cargar 093)'; end if;
  begin insert into ledger(player, amount, kind, note, bet_id) values (yo, 100, 'premio', 'prueba 093 doble', b3); raise exception 'FALLO: entra un segundo cobro de la misma apuesta';
  exception when unique_violation then null; end;

  -- 5) bloqueo y hora de verdad en las tres; apostar sigue funcionando y se cierra con el partido empezado
  foreach s in array array['place_bet(text,text,integer)', 'place_live_bet(text,text,integer,numeric)', 'place_combo(jsonb,integer)'] loop
    if pg_get_functiondef(s::regprocedure) !~ 'for share' or pg_get_functiondef(s::regprocedure) !~ 'clock_timestamp\(\)' then raise exception 'FALLO: % no bloquea el partido o no usa la hora de verdad', s; end if;
  end loop;
  b5 := (place_bet('zz93:f1', '1', 50) ->> 'bet')::bigint;
  if (select odds from bets where id = b5) <> 2.10 then raise exception 'FALLO: la apuesta simple no guarda la cuota'; end if;
  r := place_combo('[{"match":"zz93:f1","pick":"2"},{"match":"zz93:f2","pick":"1"}]'::jsonb, 30);
  if (r->>'combo') is null then raise exception 'FALLO: la combinada no entra'; end if;
  begin perform place_bet('zz93:f3', '1', 50); raise exception 'FALLO: se apuesta con el partido ya empezado';
  exception when others then if sqlerrm like 'FALLO%' then raise; end if; end;
  begin perform place_combo('[{"match":"zz93:f1","pick":"1"},{"match":"zz93:f3","pick":"1"}]'::jsonb, 30); raise exception 'FALLO: combinada con un partido ya empezado';
  exception when others then if sqlerrm like 'FALLO%' then raise; end if; end;

  -- 6) mapa 1 ya jugado (lo gano el local): el perdido no tiene cash out; el ganado (por debajo de lo que paga) y la serie si
  perform sync_ex_live_put(sec, '[{"match":"zz93:v3","data":{"k":"s","a":1,"b":0,"bo":3,"ra":2,"rb":1}}]'::jsonb);
  insert into bets(player, match_id, pick, stake, odds) values (yo, 'zz93:v3', 'W1-2', 100, 2.00) returning id into b6;
  insert into bets(player, match_id, pick, stake, odds) values (yo, 'zz93:v3', 'W1-1', 100, 2.00) returning id into b7;
  r := cash_out_quote(b6);
  if (r->>'ok')::boolean then raise exception 'FALLO: hay cash out de un mapa ya perdido: %', r; end if;
  r := cash_out_quote(b7);
  if not (r->>'ok')::boolean then raise exception 'FALLO: el mapa ya ganado deberia seguir teniendo cash out: %', r; end if;
  if (r->>'value')::int >= 200 then raise exception 'FALLO: el cash out del mapa ganado paga todo: %', r; end if;
  insert into bets(player, match_id, pick, stake, odds) values (yo, 'zz93:v3', '1', 100, 1.80) returning id into b6;
  r := cash_out_quote(b6);
  if not (r->>'ok')::boolean then raise exception 'FALLO: la serie en juego no tiene cash out: %', r; end if;

  raise exception 'PRUEBA SUPERADA: al acabar se devuelve solo lo que sigue abierto y no hay dos cobros de una apuesta; Valorant en directo solo con rondas, de una sola lectura, y se anula si el elegido tiene mas probabilidad de ganar el mapa en la siguiente (tambien de 10-8 a 12-10); apostar bloquea el partido y mira la hora de verdad; sin cash out de un mapa ya perdido';
end $$;
