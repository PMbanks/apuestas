-- Prueba de db/100 en el editor SQL de Supabase. Usa un jugador y partidos propios.
-- Al final lanza "PRUEBA SUPERADA" a propósito para deshacer los cambios.
do $$
declare
  yo uuid := gen_random_uuid();
  prefijo text := 'zz100:' || yo::text || ':';
  clave text := (select value #>> '{}' from settings where key = 'sync_secret');
  viejo bigint; nuevo bigint; sinconsulta bigint; f1 bigint; combo bigint;
  candidatos jsonb; revisados jsonb; resultado jsonb;
  saldo_antes bigint; saldo_despues bigint;
begin
  insert into auth.users(id, email) values (yo, yo::text || '@example.invalid');
  insert into players(id, username, name, ini) values (yo, prefijo, 'Prueba 100', 'P');
  perform set_config('request.jwt.claim.sub', yo::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', yo::text, 'role', 'authenticated')::text, true);
  perform pay_week();
  insert into ledger(player, amount, kind, note) values (yo, 20000, 'ajuste', 'prueba 100');
  insert into matches(id, sport, league, league_name, home, away, starts_at, status, odds_1, odds_2, bo, details, odds_mk)
    select prefijo || nombre, sport, liga, liga, 'Uno', 'Dos', now() + interval '2 hours',
           'scheduled', 1.80, 2.00, 3, details, mercados
      from (values
        ('viejo', 'v', 'ps:valorant:9', '{}'::jsonb, '{}'::jsonb),
        ('pata', 'v', 'ps:valorant:9', '{}', '{}'),
        ('nuevo', 'v', 'ps:valorant:9', '{}', '{}'),
        ('sinconsulta', 'v', 'ps:valorant:9', '{}', '{}'),
        ('resultado', 'v', 'ps:valorant:9', '{}', '{}'),
        ('anulado', 'v', 'ps:valorant:9', '{}', '{}'),
        ('f1', 'r', 'f1', '{"kind":"wdc","dr":{"piloto":"Piloto"}}', '{"FC:piloto":2}')
      ) as datos(nombre, sport, liga, details, mercados);
  viejo := (place_bet(prefijo || 'viejo', '1', 100) ->> 'bet')::bigint;
  nuevo := (place_bet(prefijo || 'nuevo', '1', 100) ->> 'bet')::bigint;
  sinconsulta := (place_bet(prefijo || 'sinconsulta', '1', 100) ->> 'bet')::bigint;
  f1 := (place_bet(prefijo || 'f1', 'FC:piloto', 100) ->> 'bet')::bigint;
  combo := (place_combo(jsonb_build_array(jsonb_build_object('match', prefijo || 'viejo', 'pick', '1'),
            jsonb_build_object('match', prefijo || 'pata', 'pick', '1')), 100) ->> 'combo')::bigint;

  update matches set starts_at = now() - interval '72 hours', status = 'live'
   where id in (prefijo || 'viejo', prefijo || 'pata', prefijo || 'sinconsulta', prefijo || 'resultado');
  update matches set starts_at = now() - interval '71 hours' where id = prefijo || 'nuevo';
  update matches set starts_at = now() - interval '84 hours', status = 'live' where id = prefijo || 'f1';
  update matches set status = 'canceled' where id = prefijo || 'anulado';
  if sync_push(clave, (select jsonb_agg(to_jsonb(m) || '{"status":"scheduled"}') from matches m where id = prefijo || 'anulado')) <> 0 then
    raise exception 'FALLO: sync_push reabre un anulado aún sin liquidar';
  end if;

  perform sync_close(clave);
  if (select status from matches where id = prefijo || 'viejo') is distinct from 'live' then
    raise exception 'FALLO: el cierre sin consulta anula un vencido';
  end if;
  select jsonb_agg(r) into candidatos from jsonb_array_elements(sync_vencidos(clave)) r where starts_with(r->>'id', prefijo);
  if jsonb_array_length(candidatos) is distinct from 4
     or exists (select 1 from jsonb_array_elements(candidatos) r where r->>'id' in (prefijo || 'nuevo', prefijo || 'f1')) then
    raise exception 'FALLO: candidatos incorrectos %', candidatos;
  end if;
  if sync_push(clave, (select jsonb_agg(to_jsonb(m) || '{"status":"final","score":"2:0","winner":"1"}')
                        from matches m where id = prefijo || 'resultado')) <> 1 then
    raise exception 'FALLO: no guarda el resultado recuperado';
  end if;
  -- Además de las consultas válidas, simula una revisión caducada y dos partidos que no deben caducar.
  select jsonb_agg(r) into revisados from jsonb_array_elements(candidatos) r where r->>'id' <> prefijo || 'sinconsulta';
  revisados := revisados || (select jsonb_agg(jsonb_build_object('id', id, 'starts_at', starts_at, 'updated_at', updated_at))
                               from matches where id in (prefijo || 'nuevo', prefijo || 'f1'))
                         || (select jsonb_agg(jsonb_build_object('id', id, 'starts_at', starts_at,
                                                  'updated_at', updated_at - interval '1 minute'))
                               from matches where id = prefijo || 'sinconsulta');
  select sum(amount) into saldo_antes from ledger where player = yo;
  resultado := sync_close(clave, revisados);
  if (resultado->>'anulados')::int is distinct from 2 or
     (select count(*) from matches where id in (prefijo || 'viejo', prefijo || 'pata') and status = 'canceled' and settled) <> 2 then
    raise exception 'FALLO: el lote vencido no se anula y liquida en el mismo cierre %', resultado;
  end if;
  if (select status || ':' || payout from bets where id = viejo) is distinct from 'void:100'
     or (select status || ':' || payout from combos where id = combo) is distinct from 'void:100' then
    raise exception 'FALLO: no se liquidan la suelta y la combinada por lo apostado';
  end if;
  if (select count(*) from bets where id in (nuevo, sinconsulta, f1) and status = 'open') <> 3
     or (select status from matches where id = prefijo || 'resultado') is distinct from 'final' then
    raise exception 'FALLO: se anula antes de plazo, sin consulta vigente, un final o la F1';
  end if;
  if sync_push(clave, (select jsonb_agg(to_jsonb(m) || '{"status":"scheduled"}') from matches m
                        where id in (prefijo || 'viejo', prefijo || 'resultado'))) <> 0 then
    raise exception 'FALLO: sync_push modifica un partido liquidado';
  end if;
  select sum(amount) into saldo_despues from ledger where player = yo;
  resultado := sync_close(clave, revisados);
  if (resultado->>'anulados')::int is distinct from 0
     or saldo_despues is distinct from saldo_antes + 200
     or saldo_despues is distinct from (select sum(amount) from ledger where player = yo)
     or not exists (select 1 from ledger where player = yo and bet_id = viejo and amount > 0
                    having count(*) = 1 and min(amount) = 100 and min(kind) = 'devolucion')
     or not exists (select 1 from ledger where player = yo and note = 'Combinada anulada'
                    having count(*) = 1 and min(amount) = 100 and min(kind) = 'devolucion') then
    raise exception 'FALLO: falta una devolución exacta de 100 o se duplica al repetir el cierre';
  end if;
  if sync_f1_anula(clave, array[prefijo || 'f1']) <> 1 then
    raise exception 'FALLO: la F1 no se puede anular con su propia regla';
  end if;
  -- settle_match es el mismo que usa sync_close. Se comprueba este partido directamente para aislarlo de la cola general.
  perform settle_match(prefijo || 'f1');
  if (select status || ':' || payout from bets where id = f1) is distinct from 'void:100' then
    raise exception 'FALLO: no se devuelve la apuesta de F1 tras su propia anulación';
  end if;
  raise exception 'PRUEBA SUPERADA';
end $$;
