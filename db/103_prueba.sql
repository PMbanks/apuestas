-- Prueba de db/103 en el editor SQL de Supabase (va despues de 103). Usa un jugador y partidos propios.
-- Al final lanza "PRUEBA SUPERADA" a propósito para deshacer los cambios.
do $$
declare
  yo uuid := gen_random_uuid(); otro uuid := gen_random_uuid();
  pre text := 'zz103:' || yo::text || ':';
  aviso text := 'Este partido paga extra: no puedes apostar a todos los resultados a la vez';
  f matches; v matches; b matches; u matches; b1 bigint; r record; n int; dia date := (now() at time zone 'Europe/Madrid')::date;
begin
  insert into auth.users(id, email) values (yo, yo::text || '@example.invalid'), (otro, otro::text || '@example.invalid');
  insert into players(id, username, name, ini) values (yo, pre, 'Prueba 103', 'P'), (otro, pre || '2', 'Prueba 103 b', 'Q');
  perform set_config('request.jwt.claim.sub', yo::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', yo::text, 'role', 'authenticated')::text, true);
  insert into ledger(player, amount, kind, note) values (yo, 90000, 'ajuste', 'prueba 103'), (otro, 90000, 'ajuste', 'prueba 103');
  insert into matches(id, sport, league, league_name, home, away, starts_at, status, odds_1, odds_x, odds_2, bo, details, odds_mk)
    select pre || x.id, x.sport, 'prueba', 'prueba', 'Uno', 'Dos', now() + interval '2 hours', 'scheduled', x.o1, x.ox, x.o2, x.bo, x.de::jsonb, x.mk::jsonb
      from (values ('normal', 'f', 2.6, 3.4, 2.8, null::int, '{}', '{"O1.5":1.3,"NG":2.1}'), ('dia', 'f', 2.6, 3.4, 2.8, null, '{}', '{"O1.5":1.3,"NG":2.1,"GG":1.8,"O2.5":2.0}'),
                   ('mejor', 'v', 1.9, null, 1.9, 3, '{"mt":"best_of"}', '{"S0-2":3.5,"S1-2":3.6,"S2-0":3.5}'), ('nba', 'b', 1.9, null, 2.0, null, '{}', '{"SP1-1.5":2.0,"SP2+1.5":1.9}'),
                   ('ufc', 'u', 1.8, null, 2.1, null, '{}', null)) x(id, sport, o1, ox, o2, bo, de, mk);
  select * into f from matches where id = pre || 'dia'; select * into v from matches where id = pre || 'mejor';
  select * into b from matches where id = pre || 'nba'; select * into u from matches where id = pre || 'ufc';

  -- que juegos de elecciones cubren todos los resultados
  for r in select * from (values
      ('f', '{1,X,2}', true), ('f', '{1,2}', false), ('f', '{1}', false), ('f', '{NG,O1.5}', true), ('f', '{X,NG,O2.5}', true), ('f', '{1,NG,O2.5}', false), ('f', '{GG,U3.5}', false), ('f', '{O2.5,U2.5}', true), ('f', '{O2.5,U1.5}', false),
      ('v', '{1,2}', true), ('v', '{1,S0-2}', false), ('v', '{1,S0-2,S1-2}', true), ('v', '{S2-0,H2+1.5}', true), ('v', '{W1-1,W1-2}', true), ('v', '{W3-1,W3-2}', true), ('v', '{W3-1,2}', false), ('v', '{W1-1,W2-1,2}', true), ('v', '{MO2.5,S2-0}', false), ('v', '{MO2.5,S2-0,S0-2}', true),
      ('b', '{1,2}', true), ('b', '{1,SP2+1.5}', true), ('b', '{2,SP1-1.5}', false), ('b', '{SP1-5,SP2+5}', true), ('b', '{SP1-5,SP2+4.5}', false), ('b', '{SP1-5,2,SP2+5}', true), ('b', '{SP1-5,2}', false), ('v', '{W3-1,2,W3-2}', true), ('b', '{SP1-5.5,SP2+5.5}', true), ('b', '{TO220.5,TU220.5}', true), ('b', '{TO220.5,TU221.5}', true), ('b', '{TO221.5,TU220.5}', false), ('b', '{1,TU220.5}', false),
      ('b', '{J1:7:PO20.5,J1:7:PU20.5}', true), ('b', '{J1:7:PO20.5,J1:7:RU9.5}', false), ('b', '{J1:7:PO8.5,J1:7:TU2.5}', true), ('b', '{J1:7:PO9.5,J1:7:TU2.5}', false), ('b', '{J1:7:TU2.5,J1:7:RU4.5,J1:7:XO14.5}', false), ('b', '{J1:7:TU2.5,J1:7:RU4.5,J1:7:XO13.5}', true), ('b', '{J1:7:PO20,J1:7:PU20}', false), ('b', '{J1:7:PO5.5,J1:7:RO5.5,J1:7:AO5.5,J1:7:XU15.5}', true), ('b', '{J1:7:PO5.5,J1:7:RO5.5,J1:7:AO5.5,J1:7:XU14.5}', false), ('b', '{J1:7:PO20.5,J2:8:PU20.5}', false),
      ('u', '{1,2}', true), ('u', '{1,1}', false)) x(s, p, si) loop
    if lados_cubren(case r.s when 'f' then f when 'v' then v when 'b' then b else u end, r.p::text[]) is distinct from r.si then raise exception 'FALLO: lados_cubren % %: se esperaba %', r.s, r.p, r.si; end if;
  end loop;

  -- un partido normal: a todos los lados, como siempre
  perform place_bet(pre || 'normal', '1', 100); perform place_bet(pre || 'normal', 'X', 100); perform place_bet(pre || 'normal', '2', 100);

  -- la apuesta del dia: varias si, todas no; ni sueltas, ni retos, ni combinadas; cancelar una deja sitio
  update settings set value = 'true' where key = 'daily_on';
  delete from daily where day = dia; insert into daily(day, match_id) values (dia, pre || 'dia');
  perform place_bet(pre || 'dia', '1', 100); perform place_bet(pre || 'dia', '1', 50);
  b1 := (place_bet(pre || 'dia', 'X', 100) ->> 'bet')::bigint;
  perform place_bet(pre || 'dia', 'GG', 100);
  begin perform place_bet(pre || 'dia', '2', 100); raise exception 'FALLO: del dia, los tres lados'; exception when others then if sqlerrm <> aviso then raise; end if; end;
  begin perform challenge_create(pre || 'dia', otro, '2', 100); raise exception 'FALLO: del dia, con un reto'; exception when others then if sqlerrm <> aviso then raise; end if; end;
  begin perform place_combo(jsonb_build_array(jsonb_build_object('match', pre || 'dia', 'pick', '2'), jsonb_build_object('match', pre || 'ufc', 'pick', '1')), 100);
    raise exception 'FALLO: del dia, con una combinada'; exception when others then if sqlerrm <> aviso then raise; end if; end;
  if (select count(*) from combos where player = yo) <> 0 then raise exception 'FALLO: ha quedado una combinada sin patas'; end if;
  perform cancel_bet(b1);
  perform place_bet(pre || 'dia', '2', 100);
  begin perform place_bet(pre || 'dia', 'X', 100); raise exception 'FALLO: del dia, la que faltaba'; exception when others then if sqlerrm <> aviso then raise; end if; end;
  -- otro jugador no tiene nada que ver, y con el extra apagado tampoco (al encenderlo pagaria)
  perform set_config('request.jwt.claim.sub', otro::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', otro::text, 'role', 'authenticated')::text, true);
  perform place_bet(pre || 'dia', 'NG', 100);
  begin perform place_bet(pre || 'dia', 'O1.5', 100); raise exception 'FALLO: mercados cruzados'; exception when others then if sqlerrm <> aviso then raise; end if; end;
  update settings set value = 'false' where key = 'daily_on';
  begin perform place_bet(pre || 'dia', 'O1.5', 100); raise exception 'FALLO: con el extra apagado'; exception when others then if sqlerrm <> aviso then raise; end if; end;
  update settings set value = 'true' where key = 'daily_on';

  -- cuota mejorada: primero la mejorada y luego el resto, o al reves
  insert into ex_boosts(week, match_id, pick, pct) values (madrid_week(), pre || 'mejor', '1', 50) on conflict (week) do update set match_id = excluded.match_id, pick = excluded.pick, pct = excluded.pct;
  perform place_bet(pre || 'mejor', '1', 100); perform place_bet(pre || 'mejor', 'S0-2', 100);
  begin perform place_bet(pre || 'mejor', 'S1-2', 100); raise exception 'FALLO: mejorada y los demas resultados'; exception when others then if sqlerrm <> aviso then raise; end if; end;
  perform set_config('request.jwt.claim.sub', yo::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', yo::text, 'role', 'authenticated')::text, true);
  perform place_combo(jsonb_build_array(jsonb_build_object('match', pre || 'mejor', 'pick', '2'), jsonb_build_object('match', pre || 'ufc', 'pick', '1')), 100);
  begin perform place_bet(pre || 'mejor', '1', 100); raise exception 'FALLO: la mejorada despues de la combinada'; exception when others then if sqlerrm <> aviso then raise; end if; end;

  -- las apuestas de antes no cambian: cubierto antes de ser el del dia, se paga con su extra igual que siempre
  perform place_bet(pre || 'nba', '1', 100); perform place_bet(pre || 'nba', '2', 100);
  update daily set match_id = pre || 'nba' where day = dia;
  update matches set status = 'final', score = '100:90', winner = '1' where id = pre || 'nba';
  perform settle_match(pre || 'nba');
  select payout into n from bets where match_id = pre || 'nba' and status = 'won';
  if n is distinct from round(100 * 1.9 * (select (value #>> '{}')::numeric from settings where key = 'daily_bonus'))::int then raise exception 'FALLO: el pago de una apuesta de antes ha cambiado: %', n; end if;

  -- pick_daily se salta el que alguien ya tiene cubierto (los dos con las cuotas mas igualadas de todos)
  delete from daily where day = dia;
  insert into matches(id, sport, league, league_name, home, away, starts_at, status, odds_1, odds_x, odds_2, details)
    select pre || x, 'f', 'esp.1', 'prueba', 'Uno', 'Dos', now() + interval '31 minutes' + g * interval '1 second', 'scheduled', 2.7, 3.2, 2.7, '{}' from (values ('cubierto', 0), ('libre', 1)) y(x, g);
  perform place_bet(pre || 'cubierto', x, 10) from unnest(array['1', 'X', '2']) x;
  if pick_daily() is distinct from pre || 'libre' then raise exception 'FALLO: pick_daily elige %', (select match_id from daily where day = dia); end if;
  raise exception 'PRUEBA SUPERADA: en un partido con extra nadie cubre todos los resultados; lo demas y lo ya apostado, igual';
end $$;
