-- Prueba de db/104_trampas_retos.sql, para el editor SQL de Supabase. Jugadores y partidos propios (zz104:...).
-- Al final lanza "PRUEBA SUPERADA" a propósito para deshacer los cambios.
do $$
declare
  yo uuid := gen_random_uuid(); otro uuid := gen_random_uuid(); tres uuid := gen_random_uuid();
  pre text := 'zz104:' || yo::text || ':'; clave text := (select value #>> '{}' from settings where key = 'sync_secret');
  gratis constant text := 'Ya no se puede cancelar gratis: solo en los 5 minutos después de apostar y si la cuota no ha cambiado';
  b bigint; b2 bigint; c bigint; c2 bigint; r jsonb; n int; s0 bigint; s1 bigint; x record; ro bigint; caso text; p104 bigint;
begin
  insert into auth.users(id, email) select u, u::text || '@example.invalid' from unnest(array[yo, otro, tres]) u;
  insert into players(id, username, name, ini) values (yo, pre || 'a', 'Prueba 104 A', 'A'), (otro, pre || 'b', 'Prueba 104 B', 'B'), (tres, pre || 'c', 'Prueba 104 C', 'C');
  insert into ledger(player, amount, kind, note) select u, 100000, 'ajuste', 'prueba 104' from unnest(array[yo, otro, tres]) u;
  perform set_config('request.jwt.claim.sub', yo::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', yo::text, 'role', 'authenticated')::text, true);
  perform pay_week();
  update settings set value = 'false' where key = 'daily_on';
  insert into matches(id, sport, league, league_name, home, away, starts_at, status, odds_1, odds_x, odds_2, odds_src, bo, details, odds_mk)
    select pre || y, 'f', 'zz', 'prueba', 'Uno', 'Dos', now() + interval '3 hours', 'scheduled', 2.5, 3.3, 2.9, 'draftkings', null, '{}', '{"O2.5": 1.9, "U2.5": 1.9, "GG": 1.9, "NG": 1.9}'::jsonb
      from unnest(array['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i', 'j', 'k', 'dk', 'mod', 'reto1', 'reto2', 'reto3', 'reto4', 'reto5', 'par', 'viejo']) y;

  -- 1) recien hecha y con la cuota igual: se cancela y vuelve todo; con la cuota cambiada o a los 5 minutos, no
  select coalesce(sum(amount), 0) into s0 from ledger where player = yo;
  b := (place_bet(pre || 'a', '1', 1000) ->> 'bet')::bigint;
  if not (cash_out_quote(b) ->> 'gratis')::boolean then raise exception 'FALLO: recien hecha y no sale gratis'; end if;
  perform cancel_bet(b);
  if (select sum(amount) from ledger where player = yo) <> s0 then raise exception 'FALLO: cancelar no devuelve todo'; end if;
  b := (place_bet(pre || 'a', '1', 1000) ->> 'bet')::bigint;
  update matches set odds_1 = 3.2 where id = pre || 'a';
  if (cash_out_quote(b) ->> 'gratis')::boolean then raise exception 'FALLO: con la cuota cambiada sale gratis'; end if;
  begin perform cancel_bet(b); raise exception 'FALLO: cancela con la cuota subida'; exception when others then if sqlerrm <> gratis then raise; end if; end;
  r := cash_out_quote(b);
  if (r ->> 'value')::int <> floor(1000 * 2.5 / 3.2 * 0.95) then raise exception 'FALLO: valor con la cuota subida: %', r; end if;
  update matches set odds_1 = 1.5 where id = pre || 'a';
  r := cash_out_quote(b);
  if (r ->> 'value')::int <> 1000 then raise exception 'FALLO: vender antes de empezar da mas de lo apostado: %', r; end if;
  update matches set odds_1 = 2.5 where id = pre || 'a';
  update bets set created_at = clock_timestamp() - interval '6 minutes' where id = b;
  begin perform cancel_bet(b); raise exception 'FALLO: cancela a los 6 minutos'; exception when others then if sqlerrm <> gratis then raise; end if; end;
  r := cash_out(b, null, true);
  if (r ->> 'value')::int <> 950 or (select status from bets where id = b) <> 'cashout' then raise exception 'FALLO: vender a la misma cuota: %', r; end if;
  -- una de antes (r104 vacio) sigue igual: cancelar hasta que empiece y vender sin tope
  b := (place_bet(pre || 'viejo', '1', 1000) ->> 'bet')::bigint;
  b2 := (place_bet(pre || 'viejo', '1', 1) ->> 'bet')::bigint;
  update bets set r104 = null, created_at = now() - interval '2 days' where id in (b, b2);
  update matches set odds_1 = 1.5 where id = pre || 'viejo';
  if (cash_out_quote(b) ->> 'value')::int <> round(1000 * 2.5 / 1.5 * 0.95) then raise exception 'FALLO: una apuesta de antes ya no vale lo mismo: %', cash_out_quote(b); end if;
  perform cancel_bet(b);
  update matches set status = 'final', score = '1:0', winner = '1' where id = pre || 'viejo';
  perform settle_match(pre || 'viejo');
  if (select payout from bets where id = b2) <> 3 then raise exception 'FALLO: una apuesta de antes ya no se redondea igual'; end if;

  -- cuota mejorada: gratis solo si la mejorada sigue igual
  insert into ex_boosts(week, match_id, pick, pct) values (madrid_week(), pre || 'b', '1', 50) on conflict (week) do update set match_id = excluded.match_id, pick = excluded.pick, pct = excluded.pct;
  b := (place_bet(pre || 'b', '1', 100) ->> 'bet')::bigint;
  if not (cash_out_quote(b) ->> 'gratis')::boolean then raise exception 'FALLO: mejorada recien hecha y no sale gratis'; end if;
  update matches set odds_1 = 2.6 where id = pre || 'b';
  begin perform cancel_bet(b); raise exception 'FALLO: mejorada con la cuota cambiada'; exception when others then if sqlerrm <> gratis then raise; end if; end;

  -- combinadas: igual, tambien con dos del mismo partido, y si solo hay anulados
  c := (place_combo(jsonb_build_array(jsonb_build_object('match', pre || 'c', 'pick', '1'), jsonb_build_object('match', pre || 'd', 'pick', '1')), 1000) ->> 'combo')::bigint;
  c2 := (place_combo(jsonb_build_array(jsonb_build_object('match', pre || 'e', 'pick', '1'), jsonb_build_object('match', pre || 'e', 'pick', 'GG')), 1000) ->> 'combo')::bigint;
  select y into r from jsonb_array_elements(combo_cash_quotes()) y where (y ->> 'combo')::bigint = c;
  if not (r ->> 'gratis')::boolean or (r ->> 'value')::int <> 950 then raise exception 'FALLO: combinada recien hecha: %', r; end if;
  update matches set odds_1 = 3 where id = pre || 'd';
  begin perform cancel_combo(c); raise exception 'FALLO: combinada con la cuota cambiada'; exception when others then if sqlerrm <> gratis then raise; end if; end;
  update matches set odds_1 = 1.5 where id in (pre || 'c', pre || 'd', pre || 'e');
  select y into r from jsonb_array_elements(combo_cash_quotes()) y where (y ->> 'combo')::bigint = c;
  if (r ->> 'gratis')::boolean or (r ->> 'value')::int <> 1000 or r ->> 'mode' <> 'pre' then raise exception 'FALLO: combinada, mas de lo apostado: %', r; end if;
  select y into r from jsonb_array_elements(combo_cash_quotes()) y where (y ->> 'combo')::bigint = c2;
  if (r ->> 'value')::int <> 1000 then raise exception 'FALLO: combinada del mismo partido: %', r; end if;
  update combo_legs set result = 'void' where combo_id = c and match_id = pre || 'c';
  if (combo_cash_value((select k from combos k where id = c)) ->> 'value')::int > 1000 then raise exception 'FALLO: con uno anulado y nada jugado vale mas de lo apostado'; end if;
  update combo_legs set result = 'won' where combo_id = c and match_id = pre || 'c';
  if (combo_cash_value((select k from combos k where id = c)) ->> 'value')::int <= 1000 then raise exception 'FALLO: con uno acertado ya puede valer mas de lo apostado'; end if;
  r := combo_cash_out(c2, null, true);
  if (r ->> 'value')::int <> 1000 or not exists (select 1 from ledger where player = yo and note = 'Combinada de 2 vendida antes de empezar' and amount = 1000) then raise exception 'FALLO: vender una combinada: %', r; end if;
  c2 := (place_combo(jsonb_build_array(jsonb_build_object('match', pre || 'f', 'pick', '1'), jsonb_build_object('match', pre || 'g', 'pick', '1')), 500) ->> 'combo')::bigint;
  perform cancel_combo(c2);
  if (select status || payout from combos where id = c2) <> 'void500' then raise exception 'FALLO: cancelar una combinada recien hecha'; end if;

  -- dos del mismo partido a 2,50 x 1,90 x 0,85 = 4,0375, que se juega a 4,04: recien hecha vale el 95 % justo
  c := (place_combo(jsonb_build_array(jsonb_build_object('match', pre || 'par', 'pick', '1'), jsonb_build_object('match', pre || 'par', 'pick', 'GG')), 1000) ->> 'combo')::bigint;
  if (combo_cash_value((select k from combos k where id = c)) ->> 'value')::int <> 950 then raise exception 'FALLO: combinada del mismo partido recien hecha: %', combo_cash_value((select k from combos k where id = c)); end if;
  perform cancel_combo(c);

  -- en directo, una de 1 a 1,90 cobraria 1: ni con todo a favor se vende por 1 (el margen se aplica a lo que se cobraria)
  update matches set odds_1 = 1.9 where id = pre || 'j';
  b := (place_bet(pre || 'j', '1', 1) ->> 'bet')::bigint; b2 := (place_bet(pre || 'j', '1', 1000) ->> 'bet')::bigint;
  update matches set status = 'live', starts_at = now() - interval '80 minutes', score = '3:0' where id = pre || 'j';
  insert into ex_live(match_id, data) values (pre || 'j', '{"k": "f", "min": 80, "hs": 3, "as": 0}') on conflict (match_id) do update set data = excluded.data, at = now();
  r := (select ex_cash_value(ap, pt) from bets ap join matches pt on pt.id = ap.match_id where ap.id = b);
  if (r ->> 'ok')::boolean then raise exception 'FALLO: en directo, una de 1 se vende por %', r; end if;
  r := (select ex_cash_value(ap, pt) from bets ap join matches pt on pt.id = ap.match_id where ap.id = b2);
  if not (r ->> 'ok')::boolean then raise exception 'FALLO: en directo ya no se vende: %', r; end if;

  -- 4) redondeo: hacia abajo en apuestas, combinadas y predicciones, y una de 1 no se vende por 1
  update matches set odds_1 = 1.5 where id in (pre || 'h', pre || 'i');
  b := (place_bet(pre || 'h', '1', 1) ->> 'bet')::bigint; b2 := (place_bet(pre || 'h', '1', 3) ->> 'bet')::bigint;
  r := cash_out_quote(b);
  if (r ->> 'ok')::boolean then raise exception 'FALLO: una de 1 se vende por %', r; end if;
  c := (place_combo(jsonb_build_array(jsonb_build_object('match', pre || 'h', 'pick', '1'), jsonb_build_object('match', pre || 'i', 'pick', '1')), 3) ->> 'combo')::bigint;
  update matches set status = 'final', score = '1:0', winner = '1' where id in (pre || 'h', pre || 'i');
  perform settle_match(pre || 'h'); perform settle_match(pre || 'i');
  if (select payout from bets where id = b) <> 1 or (select payout from bets where id = b2) <> 4 or (select payout from combos where id = c) <> 6 then
    raise exception 'FALLO: redondeo % % %', (select payout from bets where id = b), (select payout from bets where id = b2), (select payout from combos where id = c); end if;
  insert into ex_pred(player, match_id, kind, pick, stake, odds) values (yo, pre || 'j', 'gol', 'si', 1, 1.8) returning id into p104;
  perform sync_ex_pred_resolve(clave, jsonb_build_array(jsonb_build_object('id', p104, 'res', 'won')));
  if (select payout from ex_pred where id = p104) <> 1 then raise exception 'FALLO: redondeo de una prediccion'; end if;

  -- 2) la cuota que falta y vuelve: DraftKings no pasa a modelo, ni una fila floja pisa la que hay; con datos si cambia
  for x in select * from (values ('dk', '{"odds_src":"modelo","odds_1":2.1,"odds_x":3.1,"odds_2":3.4,"odds_mk":{"O2.5":2.2,"U2.5":1.6}}', false),
                                 ('dk', '{"odds_src":"draftkings","odds_flojas":true,"odds_1":2.1,"odds_x":3.1,"odds_2":3.4,"odds_mk":{"O2.5":2.2,"U2.5":1.6}}', false),
                                 ('dk', '{"odds_src":"draftkings","odds_1":2.1,"odds_x":3.1,"odds_2":3.4,"odds_mk":{"O2.5":2.2,"U2.5":1.6}}', true),
                                 ('mod', '{"odds_src":"modelo","odds_flojas":true,"odds_1":2.1,"odds_x":3.1,"odds_2":3.4,"odds_mk":{"O2.5":2.2,"U2.5":1.6}}', false),
                                 ('mod', '{"odds_src":"modelo","odds_1":2.1,"odds_x":3.1,"odds_2":3.4,"odds_mk":{"O2.5":2.2,"U2.5":1.6}}', true)) y(id, fila, cambia) loop
    if x.id = 'mod' then update matches set odds_src = 'modelo' where id = pre || 'mod'; end if;
    if sync_push(clave, (select jsonb_agg(to_jsonb(m) || x.fila::jsonb) from matches m where id = pre || x.id)) <> 1 then raise exception 'FALLO: sync_push no guarda %', x; end if;
    if (select odds_1 = 2.1 and odds_x = 3.1 and odds_2 = 3.4 and (odds_mk ->> 'O2.5')::numeric = 2.2 from matches where id = pre || x.id) <> x.cambia
       or (select odds_1 = 2.5 and odds_x = 3.3 and odds_2 = 2.9 and (odds_mk ->> 'O2.5')::numeric = 1.9 from matches where id = pre || x.id) = x.cambia then
      raise exception 'FALLO: cuota que falta y vuelve: %', x; end if;
  end loop;

  -- la F1 solo lleva cuotas de mercados (odds_1 vacia): una fila floja tampoco las pisa, y una buena si
  perform sync_push(clave, jsonb_build_array(jsonb_build_object('id', pre || 'f1', 'sport', 'r', 'league', 'zz', 'league_name', 'prueba', 'home', 'GP', 'away', '', 'starts_at', now() + interval '3 hours', 'status', 'scheduled', 'details', '{}'::jsonb, 'odds_src', 'modelo', 'odds_mk', '{"FW:uno": 2.5}'::jsonb)));
  select odds_mk::text into caso from matches where id = pre || 'f1';
  if caso is null then raise exception 'FALLO: la F1 no guarda sus cuotas'; end if;
  perform sync_push(clave, (select jsonb_agg(to_jsonb(m) || '{"odds_mk": {"FW:uno": 9}, "odds_flojas": true}') from matches m where id = pre || 'f1'));
  if (select odds_mk::text from matches where id = pre || 'f1') <> caso then raise exception 'FALLO: una fila floja pisa las cuotas de la F1'; end if;
  perform sync_push(clave, (select jsonb_agg(to_jsonb(m) || '{"odds_mk": {"FW:uno": 9}}') from matches m where id = pre || 'f1'));
  if (select odds_mk::text from matches where id = pre || 'f1') = caso then raise exception 'FALLO: con datos la F1 no cambia'; end if;

  -- 3) blackjack: con las cartas repartidas, dejar la mesa no devuelve la apuesta (solo si no hay nadie jugando ahora)
  if not exists (select 1 from bjm_ronda where estado <> 'fin') then
    for i in 1 .. 20 loop
      select coalesce(sum(amount), 0) into s0 from ledger where player = yo;
      perform bjm_apostar(100, null);
      select id into ro from bjm_ronda where estado <> 'fin' order by id desc limit 1;
      update bjm_ronda set cierra = jg_ahora() - interval '1 second' where id = ro;
      perform bjm_tick();
      exit when (select estado from bjm_ronda where id = ro) = 'turnos';       -- si sale blackjack se paga al momento: otra vez
    end loop;
    if (select estado from bjm_ronda where id = ro) = 'turnos' then
      update bjm_ronda set plazo = jg_ahora() - interval '6 minutes', repartida = jg_ahora() - interval '7 minutes' where id = ro;
      perform bjm_tick();
      if (select estado from bjm_ronda where id = ro) is distinct from 'fin' then raise exception 'FALLO: la ronda abandonada no se juega: %', (select estado from bjm_ronda where id = ro); end if;
      select coalesce(sum(amount), 0) into s1 from ledger where player = yo;
      if s1 - (s0 - 100) <> (select coalesce(sum(pago), 0) from bjm_mano where ronda = ro) then raise exception 'FALLO: la ronda abandonada paga otra cosa que lo que sale'; end if;
      if exists (select 1 from ledger where player = yo and note like '%se quedo sin nadie%') then raise exception 'FALLO: devuelve la mano'; end if;
    end if;
  end if;

  -- 5) retos: el ganador se lleva lo de los dos y entre los dos no se crea ni una moneda
  foreach caso in array array['1', '2', 'X'] loop
    perform set_config('request.jwt.claims', json_build_object('sub', yo::text, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', yo::text, true);
    select sum(amount) filter (where player = yo), sum(amount) filter (where player = otro) into s0, s1 from ledger;
    c := challenge_create(pre || 'reto' || case caso when '1' then '1' when '2' then '2' else '3' end, otro, '1', 500);
    if (select v2 from challenges where id = c) or exists (select 1 from bets where challenge_id = c) or (select sum(amount) from ledger where player = yo) <> s0 - 500 then raise exception 'FALLO: un reto nuevo apuesta a la banca'; end if;
    perform set_config('request.jwt.claims', json_build_object('sub', otro::text, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', otro::text, true);
    perform challenge_answer(c, true, '2');
    update matches set status = 'final', winner = caso, score = case caso when '1' then '1:0' when '2' then '0:1' else '1:1' end where id = (select match_id from challenges where id = c);
    perform settle_challenges();
    n := case caso when '1' then 500 when '2' then -500 else 0 end;
    if (select sum(amount) from ledger where player = yo) <> s0 + n or (select sum(amount) from ledger where player = otro) <> s1 - n then
      raise exception 'FALLO: reto con resultado %: % y %', caso, (select sum(amount) from ledger where player = yo) - s0, (select sum(amount) from ledger where player = otro) - s1; end if;
  end loop;
  -- sin rival al empezar, y cancelado: se devuelve
  select sum(amount) into s1 from ledger where player = otro;
  c := challenge_create(pre || 'reto4', null, '1', 500); perform challenge_cancel(c);
  c := challenge_create(pre || 'reto4', null, '1', 500);
  update matches set starts_at = now() - interval '1 minute' where id = pre || 'reto4';
  perform settle_challenges();
  if (select status from challenges where id = c) <> 'expired' or (select sum(amount) from ledger where player = otro) <> s1 then raise exception 'FALLO: reto sin rival no se devuelve'; end if;
  -- quien entra el tercero tambien tiene dinero puesto: no hay rescate mientras el reto sigue en juego
  c := challenge_create(pre || 'reto5', null, '1', 500);
  perform set_config('request.jwt.claims', json_build_object('sub', yo::text, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', yo::text, true);
  perform challenge_join(c, '2');
  perform set_config('request.jwt.claims', json_build_object('sub', tres::text, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', tres::text, true);
  perform challenge_join(c, '2');
  insert into ledger(player, amount, kind, note) select tres, -sum(amount), 'ajuste', 'prueba 104' from ledger where player = tres;
  begin perform claim_rescue(); raise exception 'FALLO: rescate con un reto en juego'; exception when others then if sqlerrm not like 'Tienes apuestas en juego%' then raise; end if; end;
  -- uno abierto con las condiciones de antes (v2) se paga como se acepto: su cuota de la banca, redondeada como entonces, y lo del rival
  insert into challenges(match_id, from_player, to_player, from_pick, stake, v2) values (pre || 'k', otro, yo, '1', 101, true) returning id into c;
  perform reto_apuesta(c, otro, (select m from matches m where id = pre || 'k'), '1', 101, 'Reto a A: ');
  perform set_config('request.jwt.claims', json_build_object('sub', yo::text, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', yo::text, true);
  perform challenge_answer(c, true, '2');
  if exists (select 1 from bets where challenge_id = c and r104) or (select count(*) from bets where challenge_id = c) <> 2 then raise exception 'FALLO: el reto de antes cambia de reglas'; end if;
  update matches set status = 'final', winner = '1', score = '1:0' where id = pre || 'k';
  perform settle_challenges();
  if (select payout || '+' || reto_extra from bets where challenge_id = c and player = otro) <> '253+101' then raise exception 'FALLO: el reto de antes paga %', (select payout || '+' || reto_extra from bets where challenge_id = c and player = otro); end if;

  if has_function_privilege('authenticated', 'apuesta_gratis(bets, matches)', 'execute') or has_function_privilege('authenticated', 'combo_gratis(combos)', 'execute')
     or has_function_privilege('anon', 'paga_redonda(numeric, boolean)', 'execute') then raise exception 'FALLO: un jugador puede llamar a una funcion interna'; end if;
  -- las contrasenas apuntadas no las lee un jugador: ni la tabla ni las funciones del admin
  begin perform admin_pass_ver(); raise exception 'FALLO: un jugador lee las contrasenas'; exception when others then if sqlerrm like 'FALLO%' then raise; end if; end;
  raise exception 'PRUEBA SUPERADA: cancelar y vender sin riesgo, cuota que vuelve, blackjack abandonado, redondeo y retos sin banca; lo de antes, igual';
end $$;
