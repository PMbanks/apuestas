-- Prueba de db/090_minas_nerf.sql, para el editor SQL de Supabase (va despues de 090). Con un jugador de verdad que no este fuera.
-- Comprueba: (0) la casa: 0,93 de 1 a 5 minas, 0,94 de 6 a 12, 0,95 de 13 a 24, y la app no puede llamar a minas_casa;
-- (1) la tabla entera (24 x hasta 24 casillas) es casa(m) x C(25,k) / C(25-m,k) en centimos hacia abajo con tope x1000, sube con
-- cada casilla y con mas minas, y lo que devuelve retirarse en cada casilla (sin tope) esta entre el 92 % y casa(m), nunca por
-- encima; (2) una partida de 5 minas de verdad: no se ven las minas, cada casilla buena pone el multiplicador nuevo, "siguiente"
-- dice el de la proxima, retirarse paga stake x mult una vez; (3) pisar una mina pierde lo apostado.
-- Al final lanza un error A PROPOSITO para que se deshaga todo: "PRUEBA SUPERADA".
do $$
declare
  yo uuid := (select id from players where not coalesce(excluido, false) order by created_at, id limit 1);
  r jsonb; g jg_minas; sm jg_minas_secreto; c int; k int; m int; v numeric; x numeric; xa numeric; p numeric; rtp numeric;
  b0 int; n int := 0; v_min numeric := 1; v_max numeric := 0;
begin
  if yo is null then raise exception 'FALLO: no hay ningun jugador para probar'; end if;

  -- 0) la casa
  if minas_casa(1) <> 0.93 or minas_casa(5) <> 0.93 or minas_casa(6) <> 0.94 or minas_casa(12) <> 0.94 or minas_casa(13) <> 0.95 or minas_casa(24) <> 0.95 then
    raise exception 'FALLO: casa de minas % % % % % %', minas_casa(1), minas_casa(5), minas_casa(6), minas_casa(12), minas_casa(13), minas_casa(24);
  end if;
  if has_function_privilege('authenticated', 'minas_casa(int)', 'execute') or has_function_privilege('anon', 'minas_casa(int)', 'execute') then
    raise exception 'FALLO: la app puede llamar a minas_casa';
  end if;
  if has_function_privilege('authenticated', 'minas_mult(int,int)', 'execute') then raise exception 'FALLO: la app puede llamar a minas_mult'; end if;

  -- 1) la tabla entera
  for m in 1 .. 24 loop
    v := 1; p := 1; xa := 0;
    for k in 1 .. 25 - m loop
      v := v * (25 - k + 1)::numeric / (25 - m - k + 1);
      p := p * (25 - m - k + 1)::numeric / (25 - k + 1);
      x := least(1000, floor(minas_casa(m) * v * 100 + 0.000000001) / 100);   -- v dividido paso a paso: el + 1e-9 quita el error de redondeo
      if minas_mult(m, k) is distinct from x then raise exception 'FALLO: minas_mult(%, %) = % y deberia ser %', m, k, minas_mult(m, k), x; end if;
      if x < xa then raise exception 'FALLO: con % minas baja de % a % en la casilla %', m, xa, x, k; end if;
      if m > 1 and k <= 25 - m and x < minas_mult(m - 1, k) then raise exception 'FALLO: % minas paga menos que % en la casilla %', m, m - 1, k; end if;
      if x < 1000 then
        rtp := p * x;
        if rtp > minas_casa(m) + 0.000001 or rtp < 0.92 then raise exception 'FALLO: con % minas retirarse en la casilla % devuelve %', m, k, rtp; end if;
        v_min := least(v_min, rtp); v_max := greatest(v_max, rtp); n := n + 1;
      end if;
      xa := x;
    end loop;
  end loop;
  if minas_mult(5, 1) <> 1.16 or minas_mult(5, 4) <> 2.42 or minas_mult(10, 1) <> 1.56 or minas_mult(24, 1) <> 23.75 or minas_mult(5, 20) <> 1000 or minas_mult(3, 0) <> 1 or minas_mult(22, 2) <> 95 then
    raise exception 'FALLO: puntos de la tabla % % % % % % %', minas_mult(5, 1), minas_mult(5, 4), minas_mult(10, 1), minas_mult(24, 1), minas_mult(5, 20), minas_mult(3, 0), minas_mult(22, 2);
  end if;

  -- 2) una partida de 5 minas de verdad
  perform set_config('request.jwt.claim.sub', yo::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', yo::text, 'role', 'authenticated')::text, true);
  perform pay_week();
  delete from jg_minas where player = yo and estado = 'curso';
  insert into ledger(player, amount, kind, note) select yo, 20000 - (select coalesce(sum(amount), 0) from ledger where player = yo)::int, 'ajuste', 'prueba 090';
  r := minas_empezar(1000, 5);
  if r->'partida'->'mapa' is distinct from 'null'::jsonb or r->'partida'->>'semilla' is not null then raise exception 'FALLO: las minas se ven al empezar'; end if;
  if (r->'partida'->>'siguiente')::numeric is distinct from 1.16 then raise exception 'FALLO: la primera casilla con 5 minas dice x% y es x1,16', r->'partida'->>'siguiente'; end if;
  b0 := jg_saldo(yo);
  if b0 is distinct from 19000 then raise exception 'FALLO: empezar cobro mal (saldo %)', b0; end if;
  select * into g from jg_minas where player = yo and estado = 'curso';
  select * into sm from jg_minas_secreto where partida = g.id;
  k := 0;
  for c in 0 .. 24 loop
    exit when k = 4;
    if not c = any(sm.mapa) then
      r := minas_abrir(c); k := k + 1;
      if (r->>'mina')::boolean is not false then raise exception 'FALLO: una casilla buena dio mina'; end if;
      if r->'partida'->'mapa' is distinct from 'null'::jsonb then raise exception 'FALLO: las minas se ven a media partida'; end if;
      if (r->'partida'->>'mult')::numeric is distinct from minas_mult(5, k) then raise exception 'FALLO: tras % buenas x% y la tabla dice x%', k, r->'partida'->>'mult', minas_mult(5, k); end if;
      if (r->'partida'->>'siguiente')::numeric is distinct from minas_mult(5, k + 1) then raise exception 'FALLO: siguiente x% y la tabla dice x%', r->'partida'->>'siguiente', minas_mult(5, k + 1); end if;
    end if;
  end loop;
  if (r->'partida'->>'mult')::numeric is distinct from 2.42 then raise exception 'FALLO: 4 buenas con 5 minas dan x% y no x2,42', r->'partida'->>'mult'; end if;
  r := minas_cobrar();
  if jg_saldo(yo) is distinct from 19000 + 2420 then raise exception 'FALLO: retirarse a x2,42 con 1000 deja el saldo en % (y es %)', jg_saldo(yo), 19000 + 2420; end if;
  if (r->'partida'->>'pago')::int is distinct from 2420 or coalesce(r->'partida'->'mapa', 'null'::jsonb) = 'null'::jsonb then raise exception 'FALLO: la partida cobrada no dice el pago o no ensena las minas'; end if;
  begin r := minas_cobrar(); raise exception 'FALLO: se pudo cobrar dos veces'; exception when others then if sqlerrm like 'FALLO%' then raise; end if; end;
  if jg_saldo(yo) is distinct from 21420 then raise exception 'FALLO: el segundo cobro movio dinero'; end if;

  -- 3) pisar una mina
  r := minas_empezar(500, 5);
  select * into sm from jg_minas_secreto where partida = (r->'partida'->>'id')::bigint;
  r := minas_abrir(sm.mapa[1]);
  if (r->>'mina')::boolean is not true or r->'partida'->>'estado' is distinct from 'perdida' or (r->'partida'->>'pago')::int is distinct from 0 then raise exception 'FALLO: pisar una mina no pierde'; end if;
  if jg_saldo(yo) is distinct from 21420 - 500 then raise exception 'FALLO: la mina devolvio algo (saldo %)', jg_saldo(yo); end if;

  raise exception 'PRUEBA SUPERADA: casa 93 %% con 1 a 5 minas, 94 %% con 6 a 12, 95 %% con 13 a 24; % retiradas posibles sin tope devuelven entre % y %; 5 minas: x1,16 tras 1 (antes 1,18), x2,42 tras 4 (antes 2,48); partida, cobro y mina bien',
    n, round(v_min * 100, 2), round(v_max * 100, 2);
end $$;
