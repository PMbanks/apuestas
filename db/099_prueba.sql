-- Prueba de db/099_cs2_sin_cashout.sql, para el editor SQL de Supabase (va despues de 099). Con un jugador de verdad que no este
-- fuera y partidos inventados (zz99:...). Comprueba: antes de empezar CS2 sigue cobrando al momento; con CS2 en juego no hay cash out
-- de la suelta ni de la combinada que lo lleva (no queda ninguna peticion ni se mueve dinero); Valorant en juego sigue igual.
-- Al final lanza un error A PROPOSITO para que se deshaga todo: "PRUEBA SUPERADA".
do $$
declare
  yo uuid := (select id from players where not excluido order by created_at, id limit 1);
  r jsonb; pre bigint; cs bigint; va bigint; c1 bigint; s0 bigint; why constant text := 'En CS2 no se cancela en directo';
begin
  if yo is null then raise exception 'FALLO: no hay ningun jugador para probar'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', yo::text, 'role', 'authenticated')::text, true);
  perform pay_week();
  insert into ledger(player, amount, kind, note) values (yo, 20000, 'ajuste', 'prueba 099');
  insert into matches(id, sport, league, league_name, home, away, starts_at, status, odds_1, odds_2, bo, details) values
    ('zz99:pre', 'c', 'ps:csgo:9', 'CS', 'Nova', 'Rival', now() + interval '2 hours', 'scheduled', 1.80, 2.00, 3, '{}'),
    ('zz99:cs', 'c', 'ps:csgo:9', 'CS', 'Alfa', 'Beta', now() + interval '2 hours', 'scheduled', 1.80, 2.00, 3, '{}'),
    ('zz99:cs2', 'c', 'ps:csgo:9', 'CS', 'Gama', 'Delta', now() + interval '2 hours', 'scheduled', 1.80, 2.00, 3, '{}'),
    ('zz99:v', 'v', 'ps:valorant:9', 'VCT', 'Uno', 'Dos', now() + interval '2 hours', 'scheduled', 1.80, 2.00, 3, '{}'),
    ('zz99:v2', 'v', 'ps:valorant:9', 'VCT', 'Tres', 'Cuatro', now() + interval '2 hours', 'scheduled', 1.80, 2.00, 3, '{}');
  pre := (place_bet('zz99:pre', '1', 100) ->> 'bet')::bigint;
  cs := (place_bet('zz99:cs', '1', 100) ->> 'bet')::bigint;
  va := (place_bet('zz99:v', '1', 100) ->> 'bet')::bigint;
  c1 := (place_combo('[{"match":"zz99:cs2","pick":"1"},{"match":"zz99:v2","pick":"1"}]'::jsonb, 100) ->> 'combo')::bigint;

  -- antes de empezar, como siempre
  r := cash_out(pre, null, true);
  if coalesce((r->>'pendiente')::boolean, false) or (select status from bets where id = pre) <> 'cashout' then raise exception 'FALLO: CS2 antes de empezar no cobra al momento: %', r; end if;

  update matches set starts_at = now() - interval '30 minutes', status = 'live' where id in ('zz99:cs', 'zz99:cs2', 'zz99:v', 'zz99:v2');
  insert into ex_live(match_id, data, at)
    select id, case when sport = 'c' then '{"k":"s","a":0,"b":0,"bo":3,"ra":null,"rb":null}'::jsonb else '{"k":"s","a":0,"b":0,"bo":3,"ra":5,"rb":5}'::jsonb end, now()
      from matches where id in ('zz99:cs', 'zz99:cs2', 'zz99:v', 'zz99:v2');
  select coalesce(sum(amount), 0) into s0 from ledger where player = yo;

  r := cash_out_quote(cs);
  if (r->>'ok')::boolean or r->>'why' <> why then raise exception 'FALLO: CS2 en juego ofrece cash out: %', r; end if;
  begin perform cash_out(cs, null, true); raise exception 'FALLO: CS2 en juego se deja pedir';
  exception when others then if sqlerrm <> why then raise; end if; end;
  r := (select x from jsonb_array_elements(combo_cash_quotes()) x where (x->>'combo')::bigint = c1);
  if (r->>'ok')::boolean or r->>'why' <> why then raise exception 'FALLO: la combinada con CS2 en juego ofrece cash out: %', r; end if;
  begin perform combo_cash_out(c1, null, true); raise exception 'FALLO: la combinada con CS2 en juego se deja pedir';
  exception when others then if sqlerrm <> why then raise; end if; end;
  if (select count(*) from cash_pide where bet_id = cs or combo_id = c1) <> 0 or (select coalesce(sum(amount), 0) from ledger where player = yo) <> s0
     or (select status from bets where id = cs) <> 'open' or (select status from combos where id = c1) <> 'open' then
    raise exception 'FALLO: CS2 en juego ha dejado una peticion o movido dinero'; end if;

  r := cash_out(va, null, true);
  if not coalesce((r->>'pendiente')::boolean, false) then raise exception 'FALLO: Valorant en juego ya no deja pedir: %', r; end if;

  raise exception 'PRUEBA SUPERADA: CS2 sin cash out en juego (sueltas y combinadas), antes de empezar igual, Valorant igual';
end $$;
