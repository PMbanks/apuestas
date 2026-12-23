-- Prueba de db/102 en el editor SQL de Supabase. Usa jugadores y partidos propios.
-- Al final lanza "PRUEBA SUPERADA" a propósito para deshacer los cambios.
do $$
declare
  yo uuid := gen_random_uuid(); otro uuid := gen_random_uuid();
  prefijo text := 'zz102:' || yo::text || ':';
  clave text := (select value #>> '{}' from settings where key = 'sync_secret');
  fin timestamptz := (madrid_week()::timestamp at time zone 'Europe/Madrid');
  gana bigint; jugador bigint; combo bigint; reto bigint; veneno bigint; sana bigint;
  resultado jsonb; f text; n int; antes bigint; id_nba text := prefijo || 'nba';
  hoja jsonb := '{"details":{"bxok":true,"bx":{"77":[20,1,1,1]}}}'; malo text; otra bigint; tardia bigint; suma bigint; mixta bigint; equipo bigint; jug2 bigint; vacia bigint;
begin
  insert into auth.users(id, email) values (yo, yo::text || '@example.invalid'), (otro, otro::text || '@example.invalid');
  insert into players(id, username, name, ini) values (yo, prefijo || 'a', 'Prueba 102 A', 'A'), (otro, prefijo || 'b', 'Prueba 102 B', 'B');
  insert into ledger(player, amount, kind, note) values (yo, 20000, 'ajuste', 'prueba 102'), (otro, 20000, 'ajuste', 'prueba 102');
  perform set_config('request.jwt.claim.sub', yo::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', yo::text, 'role', 'authenticated')::text, true);

  -- 1) un resumen semanal de más de 500 letras se parte y no se pierde nadie
  delete from chat where player is null and created_at >= fin and (body like 'Paga del lunes%' or body like 'Resumen de la semana%');
  create temp table zz102 on commit drop as
    select gen_random_uuid() as id, 'zz102 jugador de nombre largo ' || i as nombre from generate_series(1, 30) i;
  insert into auth.users(id, email) select id, id::text || '@example.invalid' from zz102;
  insert into players(id, username, name, ini) select id, id::text, nombre, 'Z' from zz102;
  insert into ledger(player, amount, kind, note, created_at) select id, 100, 'premio', 'prueba 102', fin - interval '1 day' from zz102;
  perform pay_week();
  perform pay_week();
  if (select count(*) from chat where player is null and created_at >= fin and body like 'Resumen de la semana: %') < 2
     or (select count(*) from chat where player is null and created_at >= fin and body like 'Paga del lunes%') <> 1 then
    raise exception 'FALLO: el resumen largo no se parte o el aviso de la paga no sale una sola vez';
  end if;
  select count(*) into n from zz102 z where (select count(*) from chat c where c.player is null and c.created_at >= fin
    and c.body like 'Resumen de la semana: %' and c.body ~ (z.nombre || ' ▲100( |$)')) = 1;
  if n <> 30 then raise exception 'FALLO: en el resumen partido salen % de 30', n; end if;

  insert into matches(id, sport, league, league_name, home, away, starts_at, status, odds_1, odds_x, odds_2, bo, details, odds_mk)
    select prefijo || x.id, x.sport, 'zz', 'zz', 'Uno', 'Dos', now() + interval '2 hours', 'scheduled', 2, x.odds_x, 2, 3, '{}', x.mk::jsonb
      from (values ('congela', 'f', 3, '{}'), ('reto', 'f', 3, '{}'), ('veneno', 'f', 3, '{}'), ('sano', 'f', 3, '{}'), ('pata', 'f', 3, '{}'), ('luego', 'f', 3, '{}'),
                   ('nba', 'b', null, '{"J1:77:PO17.5": 2, "J1:77:PU17.5": 2}'), ('nba2', 'b', null, '{"J1:77:PO17.5": 2, "TO209.5": 2, "TU209.5": 2}'),
                   ('nba3', 'b', null, '{"J1:77:PO17.5": 2}'), ('nba4', 'b', null, '{"J1:77:PO17.5": 2}'), ('nba5', 'b', null, '{"J1:77:PO17.5": 2}')) x(id, sport, odds_x, mk);

  -- 2) un final guardado no vuelve atrás ni cambia de ganador; un final sin ganador no entra
  perform place_bet(prefijo || 'congela', '1', 100);
  if sync_push(clave, (select jsonb_agg(to_jsonb(m) || '{"status":"final","score":"1:0"}') from matches m where id = prefijo || 'congela')) <> 0 then
    raise exception 'FALLO: guarda un final sin ganador';
  end if;
  perform sync_push(clave, (select jsonb_agg(to_jsonb(m) || '{"status":"final","score":"1:0","winner":"1"}') from matches m where id = prefijo || 'congela'));
  foreach f in array array['{"status":"live","winner":null}', '{"status":"scheduled","winner":null}', '{"status":"canceled","winner":null}',
                           '{"score":"0:1","winner":"2"}', '{"score":"2:0"}'] loop
    if sync_push(clave, (select jsonb_agg(to_jsonb(m) || f::jsonb) from matches m where id = prefijo || 'congela')) <> 0
       or (select status || score || winner from matches where id = prefijo || 'congela') is distinct from 'final1:01' then
      raise exception 'FALLO: un final sin liquidar cambia con %', f;
    end if;
  end loop;

  -- 5) los tres caminos de un reto bloquean el partido y miran la hora de verdad; sus apuestas se pagan
  foreach f in array array['challenge_create(text,uuid,text,integer)', 'challenge_join(bigint,text)', 'challenge_answer(bigint,boolean,text)'] loop
    if pg_get_functiondef(f::regprocedure) !~ 'pg_advisory_xact_lock.*from matches where id = [a-z_.]+ for share.*clock_timestamp\(\)' then
      raise exception 'FALLO: % no bloquea el partido', f;
    end if;
  end loop;
  reto := challenge_create(prefijo || 'reto', null, '1', 100);
  perform set_config('request.jwt.claim.sub', otro::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', otro::text, 'role', 'authenticated')::text, true);
  perform challenge_join(reto, '2');
  perform set_config('request.jwt.claim.sub', yo::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', yo::text, 'role', 'authenticated')::text, true);

  -- 6) NBA sin hoja
  gana := (place_bet(id_nba, '1', 100) ->> 'bet')::bigint;
  jugador := (place_bet(id_nba, 'J1:77:PO17.5', 100) ->> 'bet')::bigint;
  combo := (place_combo(jsonb_build_array(jsonb_build_object('match', id_nba, 'pick', 'J1:77:PO17.5'),
            jsonb_build_object('match', prefijo || 'pata', 'pick', '1')), 100) ->> 'combo')::bigint;
  equipo := (place_combo(jsonb_build_array(jsonb_build_object('match', id_nba, 'pick', '1'),
             jsonb_build_object('match', prefijo || 'pata', 'pick', '1')), 100) ->> 'combo')::bigint;
  -- nba2: se corrige el marcador; nba3: se corrige el ganador; nba4: se anula
  suma := (place_bet(prefijo || 'nba2', 'TO209.5', 100) ->> 'bet')::bigint;
  otra := (place_bet(prefijo || 'nba3', '2', 100) ->> 'bet')::bigint;
  mixta := (place_combo(jsonb_build_array(jsonb_build_object('match', prefijo || 'nba3', 'pick', '1'),
             jsonb_build_object('match', prefijo || 'nba4', 'pick', 'J1:77:PO17.5')), 100) ->> 'combo')::bigint;
  tardia := (place_combo(jsonb_build_array(jsonb_build_object('match', prefijo || 'nba3', 'pick', '1'),
             jsonb_build_object('match', prefijo || 'luego', 'pick', '1')), 100) ->> 'combo')::bigint;
  jug2 := (place_bet(prefijo || 'nba4', 'J1:77:PO17.5', 100) ->> 'bet')::bigint;
  perform place_bet(prefijo || 'nba3', 'J1:77:PO17.5', 100);
  vacia := (place_bet(prefijo || 'nba5', 'J1:77:PO17.5', 100) ->> 'bet')::bigint;
  veneno := (place_bet(prefijo || 'veneno', '1', 100) ->> 'bet')::bigint;
  sana := (place_bet(prefijo || 'sano', '1', 100) ->> 'bet')::bigint;
  update matches set starts_at = now() - interval '80 hours', status = 'live' where starts_with(id, prefijo) and status = 'scheduled' and id <> prefijo || 'luego';
  perform sync_push(clave, (select jsonb_agg(to_jsonb(m) || jsonb_build_object('status', 'final', 'winner', '1', 'score', case when sport = 'b' then '110:100' else '1:0' end)
                                     || case when id = prefijo || 'nba5' then '{"details":{"bxok":true,"bx":{}}}'::jsonb else '{}' end)
                              from matches m where starts_with(id, prefijo) and status = 'live'));

  -- la fila del sincronizador anterior (bxok false) también espera; el marcador corregido llega antes de cerrar
  update matches set details = '{"bxok":false,"bx":{}}' where id = prefijo || 'nba4';
  if sync_push(clave, (select jsonb_agg(to_jsonb(m) || hoja || '{"score":"108:100"}') from matches m where id = prefijo || 'nba2')) <> 1 then
    raise exception 'FALLO: no entra la hoja con el marcador corregido';
  end if;

  -- 61 finales más viejos que solo esperan la hoja no dejan fuera a los demás
  insert into matches(id, sport, league, league_name, home, away, starts_at, status, score, winner, odds_1, odds_2, details, updated_at)
    select prefijo || 'cola' || i, 'b', 'zz', 'zz', 'Uno', 'Dos', now() - interval '80 hours', 'final', '110:100', '1', 2, 2, '{}', '2000-01-01' from generate_series(1, 61) i;
  insert into bets(player, match_id, pick, stake, odds) select yo, prefijo || 'cola' || i, 'J1:77:PO17.5', 1, 2 from generate_series(1, 61) i;

  -- 1) la paga y un partido que fallan no paran a los demás
  execute 'create or replace function pay_week() returns int language plpgsql as $f$ begin raise exception ''paga rota''; end $f$';
  execute format('create function pg_temp.veneno() returns trigger language plpgsql as $f$ begin if new.id = %s then raise exception ''apuesta rota''; end if; return new; end $f$', veneno);
  create trigger zz102_veneno before update on bets for each row execute function pg_temp.veneno();
  resultado := sync_close(clave);
  for n in 1..50 loop
    exit when not exists (select 1 from bets where id in (sana, gana, suma, otra) and status = 'open');
    resultado := sync_close(clave);
  end loop;
  if not resultado -> 'fallos' @> '["pay_week: paga rota"]' or not resultado -> 'fallos' @> jsonb_build_array('settle_match ' || prefijo || 'veneno: apuesta rota') then
    raise exception 'FALLO: sync_close no cuenta lo que ha fallado: %', resultado;
  end if;
  if (select status || ':' || payout from bets where id = sana) is distinct from 'won:200'
     or (select status from bets where id = veneno) is distinct from 'open' or (select settled from matches where id = prefijo || 'veneno') then
    raise exception 'FALLO: un partido que falla para a los demás, o se queda a medias';
  end if;
  drop trigger zz102_veneno on bets;
  perform settle_match(prefijo || 'veneno');
  if (select status || ':' || payout from bets where id = veneno) is distinct from 'won:200' then raise exception 'FALLO: lo que falló no se paga después'; end if;

  -- 104: un reto nuevo no lleva apuestas a la banca; se reparte lo puesto (100 + 100)
  if exists (select 1 from bets where challenge_id = reto) or not exists (select 1 from ledger where player = yo and amount = 200 and note like 'Reto ganado a %')
     or (select status from challenges where id = reto) is distinct from 'won_from' then
    raise exception 'FALLO: el reto no se liquida';
  end if;
  if (select status || ':' || payout from bets where id = gana) is distinct from 'won:200'
     or (select status from bets where id = jugador) is distinct from 'open' or (select status from combos where id = combo) is distinct from 'open'
     or (select settled from matches where id = id_nba) or (select status || ':' || payout from combos where id = equipo) is distinct from 'won:400' then
    raise exception 'FALLO: sin hoja no paga al ganador, o cierra las de jugadores';
  end if;
  if (select status from bets where id = suma) is distinct from 'lost' then raise exception 'FALLO: el total se paga con el marcador sin corregir'; end if;
  if (select status from bets where id = jug2) is distinct from 'open' then raise exception 'FALLO: bxok false devuelve las de jugadores'; end if;
  -- nba5 pasa de en juego a final con la hoja marcada como entera pero vacía: espera igual, y admite la buena
  if (select status from matches where id = prefijo || 'nba5') is distinct from 'final' or (select status from bets where id = vacia) is distinct from 'open' then
    raise exception 'FALLO: una hoja vacía devuelve las de jugadores';
  end if;
  -- los que solo esperan la hoja no ocupan sitio en el cierre
  if exists (select 1 from matches m where m.id in (id_nba, prefijo || 'nba3', prefijo || 'nba4', prefijo || 'nba5') and not nba_espera(m)) then
    raise exception 'FALLO: un partido que solo espera la hoja sigue en la cola';
  end if;
  -- cambia el ganador: lo pagado se queda, lo abierto se resuelve con el nuevo; después se anula el otro partido
  if (select result from combo_legs where combo_id = mixta and match_id = prefijo || 'nba3') is distinct from 'won' then raise exception 'FALLO: la pata de equipo no se resuelve'; end if;
  -- la carrera (pagar mientras se guarda la corrección) necesita dos conexiones: aquí se mira que tome el candado antes de tocar las patas
  if pg_get_functiondef('sync_push(text,jsonb)'::regprocedure) !~ 'from combos c where c.status = ''open''.*for update;\s+update combo_legs l set result = null' then
    raise exception 'FALLO: la corrección no bloquea las combinadas antes de tocar sus patas';
  end if;
  if sync_push(clave, (select jsonb_agg(to_jsonb(m) || hoja || '{"score":"100:110","winner":"2"}') from matches m where id = prefijo || 'nba3')) <> 1 then raise exception 'FALLO: no entra la hoja con otro ganador'; end if;
  -- el otro partido de una combinada se cierra antes de volver a mirar este: no se paga con el ganador viejo
  update matches set status = 'final', score = '1:0', winner = '1' where id = prefijo || 'luego';
  perform settle_match(prefijo || 'luego');
  if (select status from combos where id = tardia) is distinct from 'open' then raise exception 'FALLO: una combinada se paga con un ganador ya corregido'; end if;
  perform settle_match(prefijo || 'nba3');          -- aparte: en la misma expresión, las consultas verían los valores de antes
  if not (select settled from matches where id = prefijo || 'nba3')
     or (select status from bets where id = otra) is distinct from 'lost' or (select status from combos where id = mixta) is distinct from 'lost'
     or (select status from combos where id = tardia) is distinct from 'lost' then
    raise exception 'FALLO: el ganador corregido no llega a lo que sigue abierto, o toca lo pagado';
  end if;
  if sync_push(clave, (select jsonb_agg(to_jsonb(m) || '{"status":"canceled","score":null,"winner":null}') from matches m where id = prefijo || 'nba4')) <> 1 then raise exception 'FALLO: no entra la anulación'; end if;
  perform settle_match(prefijo || 'nba4');
  if (select status || ':' || payout from bets where id = jug2) is distinct from 'void:100' then
    raise exception 'FALLO: una anulación no llega a las de jugadores';
  end if;
  if sync_push(clave, (select jsonb_agg(to_jsonb(m) || hoja) from matches m where id = prefijo || 'nba5')) <> 1 then raise exception 'FALLO: tras una hoja vacía no entra la buena'; end if;
  perform settle_match(prefijo || 'nba5');
  if (select status || ':' || payout from bets where id = vacia) is distinct from 'won:200' then raise exception 'FALLO: tras una hoja vacía no se paga con la buena'; end if;
  if not exists (select 1 from jsonb_array_elements(sync_vencidos(clave)) r where r ->> 'id' = id_nba) then
    raise exception 'FALLO: el partido sin hoja no se vuelve a pedir a los 3 días';
  end if;
  -- aunque alguien lo diera por revisado, no se anula
  perform sync_close(clave, (select jsonb_agg(jsonb_build_object('id', id, 'starts_at', starts_at, 'updated_at', updated_at)) from matches where id = id_nba));
  if (select status from matches where id = id_nba) is distinct from 'final' or (select status from bets where id = jugador) is distinct from 'open' then
    raise exception 'FALLO: se anula un final que espera la hoja';
  end if;
  foreach malo in array array['{"status":"live","winner":null}', '{"status":"scheduled","winner":null}', '{"score":"100:110","winner":"2"}', '{"details":{"bxok":false}}', '{"details":{"bxok":true}}', '{"details":{"bxok":true,"bx":{}}}'] loop
    if sync_push(clave, (select jsonb_agg(to_jsonb(m) || malo::jsonb) from matches m where id = id_nba)) <> 0 then
      raise exception 'FALLO: un final que espera la hoja cambia con %', malo;
    end if;
  end loop;
  if sync_push(clave, (select jsonb_agg(to_jsonb(m) || hoja) from matches m where id = id_nba)) <> 1 then raise exception 'FALLO: no entra la hoja'; end if;
  select sum(amount) into antes from ledger where player = yo;
  perform settle_match(id_nba);
  if (select status || ':' || payout from bets where id = jugador) is distinct from 'won:200' or not (select settled from matches where id = id_nba)
     or (select status || ':' || payout from combos where id = combo) is distinct from 'won:400' then
    raise exception 'FALLO: con la hoja no se cierran las de jugadores y la combinada';
  end if;
  perform settle_match(id_nba);
  if (select sum(amount) from ledger where player = yo) is distinct from antes + 600 then raise exception 'FALLO: con la hoja no se cobra exactamente una vez'; end if;
  raise exception 'PRUEBA SUPERADA';
end $$;
