-- Prueba de db/088_dudo.sql (Dudo, dados mentirosos), para el editor SQL de Supabase. Va despues de 088.
-- Con cuatro jugadores de verdad (excluido = false). Los dados se fijan tocando dd_secreto y el reloj se adelanta tocando la mesa
-- (esto corre como administrador). Prueba:
--   1) permisos: nadie lee ni toca las tablas de la mesa; las funciones internas no se pueden llamar; sin entrar no se juega;
--   2) una partida COMPLETA de 3: entradas, empieza sola al llenarse, cada uno solo ve SUS dados (el espectador ninguno), las reglas de
--      subir (unos comodines, pasar a unos con la mitad, volver con el doble mas uno, tope de dados, turno), Dudo que aguanta y que no,
--      quien pierde abre, quien se queda sin dados sale, el ultimo cobra el bote UNA vez y las cuentas cuadran al centimo;
--   3) el tiempo: abrir solo, dudar solo, la revelacion caduca sola, dos turnos sin jugar = fuera; irse a mitad (los demas vuelven a
--      tirar) y con dos, irse da la victoria al otro;
--   4) devoluciones: levantarse antes de empezar, la mesa que caduca, cancelar (solo quien la abrio), empezar antes de llenarse;
--   5) limites: no estar en dos mesas, no entrar en una empezada, sin saldo no se abre ni se sienta, entradas y plazas fuera de rango;
--   6) 25 partidas al azar (pujas, dudas, tiempos y abandonos al azar): cada mesa paga una vez y el dinero de cada una suma cero.
-- Al final lanza un error A PROPOSITO para que se deshaga todo: no queda nada guardado. Si todo va bien, el error dice
-- "PRUEBA SUPERADA" con el resumen. Si algo falla, dice "FALLO" y que.
create or replace function pg_temp.como(p uuid) returns void language sql as $f$
  select set_config('request.jwt.claims', case when p is null then '' else format('{"sub":"%s","role":"authenticated"}', p) end, true)
$f$;
-- lo que ha movido una mesa en el ledger (entradas, premio y devoluciones), por jugador o de todos
create or replace function pg_temp.neto(p_mesa bigint, p uuid) returns int language sql as $f$
  select coalesce(sum(amount), 0)::int from ledger where kind = 'dudo' and note ~ ('#' || p_mesa || '([^0-9]|$)') and (p is null or player = p)
$f$;
create or replace function pg_temp.falla(p text) returns boolean language plpgsql as $f$
begin execute p; return false; exception when others then return true; end $f$;

do $$
declare
  jug uuid[] := array(select id from players where not excluido order by created_at, id limit 4);
  fuera_id uuid := (select id from players where excluido limit 1);
  r jsonb; m1 bigint; m2 bigint; m3 bigint; m4 bigint; m5 bigint; m6 bigint; i int; k int; nj int; c int; v int; pasos int;
  quien uuid; otro uuid; uno uuid; dos uuid; resumen text := ''; err text; rd dd_mesa; antes int; s0 int[]; tot int;
  partidas int := 0; rondas int := 0; dudas int := 0; tiempos int := 0; idas int := 0; gente uuid[];
  internas text[] := array['dd_tick(bigint, boolean)', 'dd_vista(uuid, bigint)', 'dd_resolver(bigint, uuid, boolean, timestamp with time zone)',
    'dd_fin(bigint)', 'dd_anular(bigint)', 'dd_arranca(bigint)', 'dd_ronda_nueva(bigint, uuid, timestamp with time zone)',
    'dd_puja_hace(bigint, uuid, integer, integer, boolean, timestamp with time zone)', 'dd_eliminar(bigint, uuid, text, timestamp with time zone)',
    'dd_siguiente(bigint, uuid)', 'dd_libre(uuid)', 'dd_cerrojo(bigint)', 'dd_avisa()', 'dd_marca(boolean)', 'dd_misma(dd_mesa, integer, integer)'];
  publicas text[] := array['dd_estado(bigint)', 'dd_lobby()', 'dd_crear(integer, integer)', 'dd_unirse(bigint)',
    'dd_empezar(bigint)', 'dd_cancelar(bigint)', 'dd_salir(bigint)', 'dd_pujar(bigint, integer, integer, integer, integer)', 'dd_dudar(bigint, integer, integer)'];
begin
  if cardinality(jug) < 4 then raise exception 'FALLO: hacen falta cuatro jugadores'; end if;
  perform pay_week();
  update dd_mesa set estado = 'anulada' where estado in ('espera', 'juego');                -- la sala vacia (se deshace al final)
  insert into ledger(player, amount, kind, note)
    select p, 10000 - (select coalesce(sum(amount), 0) from ledger where player = p)::int, 'ajuste', 'prueba 088' from unnest(jug) p;
  for i in 1..4 loop if jg_saldo(jug[i]) <> 10000 then raise exception 'FALLO: no consigo dejar a todos con 10.000'; end if; end loop;

  -- ===================================================== 1) permisos
  if exists (select 1 from unnest(array['dd_mesa', 'dd_jugador', 'dd_secreto', 'dd_puja']) t(tabla)
              cross join unnest(array['select', 'insert', 'update', 'delete']) p(priv)
             where has_table_privilege('authenticated', tabla, priv) or has_table_privilege('anon', tabla, priv)) then
    raise exception 'FALLO: un jugador puede leer o tocar las tablas de la mesa'; end if;
  if exists (select 1 from pg_policies where tablename in ('dd_mesa', 'dd_jugador', 'dd_secreto', 'dd_puja') and permissive = 'PERMISSIVE') then
    raise exception 'FALLO: hay politicas de lectura en las tablas de la mesa'; end if;
  foreach err in array internas loop
    if has_function_privilege('authenticated', err, 'execute') or has_function_privilege('anon', err, 'execute') then raise exception 'FALLO: se puede llamar a %', err; end if;
  end loop;
  foreach err in array publicas loop
    if has_function_privilege('anon', err, 'execute') then raise exception 'FALLO: sin entrar se puede llamar a %', err; end if;
    if not has_function_privilege('authenticated', err, 'execute') then raise exception 'FALLO: un jugador no puede llamar a %', err; end if;
  end loop;
  perform pg_temp.como(null);
  if not pg_temp.falla('select dd_lobby()') then raise exception 'FALLO: sin sesion se ve la sala'; end if;
  begin perform dd_lobby(); exception when others then err := sqlerrm; end;
  if err not like '%Tienes que entrar primero%' then raise exception 'FALLO: sin sesion da otro error: %', err; end if;
  if fuera_id is not null then
    perform pg_temp.como(fuera_id);
    if not pg_temp.falla('select dd_crear(10, 2)') then raise exception 'FALLO: un excluido abre mesa'; end if;
  end if;
  resumen := resumen || 'permisos ok. ';

  -- ===================================================== 2) partida completa de 3
  antes := (select p.v from jg_pulso p where p.juego = 'dudo');
  perform pg_temp.como(jug[1]); r := dd_crear(100, 3); m1 := (r->'mesa'->>'id')::bigint;
  if (select p.v from jg_pulso p where p.juego = 'dudo') <= antes then raise exception 'FALLO: abrir no toca el pulso en directo'; end if;
  if jg_saldo(jug[1]) <> 9900 or r->'mesa'->>'estado' <> 'espera' then raise exception 'FALLO: abrir no cobra la entrada o no espera'; end if;
  if not exists (select 1 from jg_feed where player = jug[1] and juego = 'dudo' and stake = 100 and creada > now() - interval '1 minute') then raise exception 'FALLO: abrir no avisa en jg_feed'; end if;
  perform pg_temp.como(jug[2]); r := dd_unirse(m1);
  if r->'mesa'->>'estado' <> 'espera' then raise exception 'FALLO: empieza con 2 de 3'; end if;
  if not pg_temp.falla(format('select dd_unirse(%s)', m1)) then raise exception 'FALLO: se sienta dos veces'; end if;
  perform pg_temp.como(jug[3]); r := dd_unirse(m1);
  select * into rd from dd_mesa where id = m1;
  if rd.estado <> 'juego' or rd.bote <> 300 or rd.ronda <> 1 or rd.fase <> 'pujas' or rd.turno is null then raise exception 'FALLO: al llenarse no empieza bien: %', to_jsonb(rd); end if;
  for i in 1..3 loop if jg_saldo(jug[i]) <> 9900 then raise exception 'FALLO: la entrada de % no es 100', i; end if; end loop;
  if (select count(*) from dd_secreto where mesa = m1 and cardinality(dados) = 5 and 1 <= all(dados) and 6 >= all(dados)) <> 3 then raise exception 'FALLO: no se tiran 5 dados a cada uno'; end if;
  if not exists (select 1 from jg_feed where juego = 'dudo_ya' and stake = 300 and creada > now() - interval '1 minute') then raise exception 'FALLO: empezar no avisa en jg_feed'; end if;
  -- cada uno ve SOLO sus dados; el espectador ninguno; los demas no salen en ningun sitio
  for i in 1..3 loop
    perform pg_temp.como(jug[i]); r := dd_estado(m1);
    if r->'mios' is distinct from (select to_jsonb(dados) from dd_secreto where mesa = m1 and player = jug[i]) then raise exception 'FALLO: % no ve sus dados', i; end if;
    if r->'mesa'->'revelado' <> 'null'::jsonb or jsonb_path_exists(r, 'strict $.**.dados ? (@.type() == "array")') then raise exception 'FALLO: se ven dados de otros: %', r; end if;
  end loop;
  perform pg_temp.como(jug[4]); r := dd_estado(m1);
  if r->'mios' <> 'null'::jsonb or (r->>'yo')::boolean or jsonb_path_exists(r, 'strict $.**.dados ? (@.type() == "array")') then raise exception 'FALLO: quien mira ve dados'; end if;
  -- dados fijos y abre el 1
  update dd_secreto set dados = case player when jug[1] then '{1,2,3,4,5}'::smallint[] when jug[2] then '{1,5,5,6,6}'::smallint[] else '{2,3,4,5,6}'::smallint[] end where mesa = m1;
  update dd_mesa set turno = jug[1], plazo = jg_ahora() + interval '1 minute' where id = m1;
  perform pg_temp.como(jug[1]);
  if not pg_temp.falla(format('select dd_dudar(%s)', m1)) then raise exception 'FALLO: se duda sin puja'; end if;
  if not pg_temp.falla(format('select dd_pujar(%s, 0, 5)', m1)) or not pg_temp.falla(format('select dd_pujar(%s, 2, 7)', m1)) then raise exception 'FALLO: puja imposible'; end if;
  r := dd_pujar(m1, 2, 5);
  if (r->'mesa'->>'turno')::uuid <> jug[2] then raise exception 'FALLO: el turno no pasa al siguiente asiento'; end if;
  if not pg_temp.falla(format('select dd_pujar(%s, 3, 5)', m1)) then raise exception 'FALLO: se puja fuera de turno'; end if;
  perform pg_temp.como(jug[2]);
  if not pg_temp.falla(format('select dd_pujar(%s, 2, 4)', m1)) or not pg_temp.falla(format('select dd_pujar(%s, 2, 5)', m1)) or not pg_temp.falla(format('select dd_pujar(%s, 1, 6)', m1)) then
    raise exception 'FALLO: se acepta bajar o igualar'; end if;
  -- una jugada que llega tarde (sobre otra ronda o con otra puja encima) no se aplica
  if not pg_temp.falla(format('select dd_dudar(%s, 1, 0)', m1)) or not pg_temp.falla(format('select dd_pujar(%s, 4, 5, 2, 1)', m1)) then raise exception 'FALLO: se aplica una jugada vieja'; end if;
  r := dd_pujar(m1, 4, 5, 1, 1);                                                            -- 4 cincos
  perform pg_temp.como(jug[3]);
  if not pg_temp.falla(format('select dd_pujar(%s, 1, 1)', m1)) then raise exception 'FALLO: pasar a unos con menos de la mitad'; end if;
  r := dd_pujar(m1, 2, 1);                                                                  -- 4 cincos -> 2 unos
  perform pg_temp.como(jug[1]);
  if not pg_temp.falla(format('select dd_pujar(%s, 4, 3)', m1)) then raise exception 'FALLO: volver de unos con menos del doble mas uno'; end if;
  if not pg_temp.falla(format('select dd_pujar(%s, 16, 6)', m1)) then raise exception 'FALLO: mas dados de los que hay'; end if;
  r := dd_pujar(m1, 5, 3);                                                                  -- 2 unos -> 5 treses
  perform pg_temp.como(jug[2]); r := dd_dudar(m1);
  -- treses + unos: jug1 {1,3} jug2 {1} jug3 {3} = 4 < 5: no aguanta, pierde quien pujo (1)
  if (r->'mesa'->'revelado'->>'cuenta')::int <> 4 or (r->'mesa'->'revelado'->>'aguanta')::boolean or (r->'mesa'->'revelado'->>'pierde')::uuid <> jug[1]
     or jsonb_array_length(r->'mesa'->'revelado'->'dados') <> 3 or r->'mesa'->>'fase' <> 'revela' then raise exception 'FALLO: Dudo que no aguanta: %', r->'mesa'; end if;
  if (select dados from dd_jugador where mesa = m1 and player = jug[1]) <> 4 then raise exception 'FALLO: quien pujo no pierde el dado'; end if;
  if exists (select 1 from dd_secreto where mesa = m1) then raise exception 'FALLO: los dados viejos siguen guardados'; end if;
  if not pg_temp.falla(format('select dd_pujar(%s, 1, 2)', m1)) then raise exception 'FALLO: se puja durante la revelacion'; end if;
  -- la revelacion caduca sola: ronda 2, abre quien perdio, con 4 dados
  update dd_mesa set plazo = jg_ahora() - interval '1 second' where id = m1;
  perform pg_temp.como(jug[4]); r := dd_estado(m1);
  if (r->'mesa'->>'ronda')::int <> 2 or r->'mesa'->>'fase' <> 'pujas' or (r->'mesa'->>'turno')::uuid <> jug[1] or (r->'mesa'->>'total')::int <> 14 then raise exception 'FALLO: la ronda 2 no empieza bien: %', r->'mesa'; end if;
  if (select cardinality(dados) from dd_secreto where mesa = m1 and player = jug[1]) <> 4 then raise exception 'FALLO: con 4 dados se tiran otros 5'; end if;
  if (r->'mesa'->'revelado'->>'ronda')::int <> 1 then raise exception 'FALLO: se pierde la revelacion anterior'; end if;
  -- puja de unos: solo cuentan los unos (3), aguanta y pierde quien duda (2), que abre la siguiente
  update dd_secreto set dados = case player when jug[1] then '{1,1,2,2}'::smallint[] when jug[2] then '{1,3,3,3,3}'::smallint[] else '{5,5,5,5,5}'::smallint[] end where mesa = m1;
  perform pg_temp.como(jug[1]); r := dd_pujar(m1, 3, 1);
  perform pg_temp.como(jug[2]); r := dd_dudar(m1);
  if (r->'mesa'->'revelado'->>'cuenta')::int <> 3 or not (r->'mesa'->'revelado'->>'aguanta')::boolean or (r->'mesa'->'revelado'->>'pierde')::uuid <> jug[2] then raise exception 'FALLO: Dudo a unos: %', r->'mesa'->'revelado'; end if;
  -- puja de cincos: cuentan cincos y unos (3 + 1 + 5... aqui se fija)
  update dd_mesa set plazo = jg_ahora() - interval '1 second' where id = m1;
  r := dd_estado(m1);
  if (r->'mesa'->>'turno')::uuid <> jug[2] then raise exception 'FALLO: no abre quien perdio el dado'; end if;
  update dd_jugador set dados = 1 where mesa = m1;
  update dd_secreto set dados = '{2}' where mesa = m1;
  update dd_mesa set plazo = jg_ahora() + interval '1 minute' where id = m1;
  r := dd_pujar(m1, 1, 6);
  perform pg_temp.como(jug[3]); r := dd_dudar(m1);                                         -- no hay seises: pierde el 2 y sale
  if not (select fuera from dd_jugador where mesa = m1 and player = jug[2]) or (select puesto from dd_jugador where mesa = m1 and player = jug[2]) <> 3 then raise exception 'FALLO: sin dados no sale'; end if;
  if (r->'mesa'->>'estado') <> 'juego' or (r->'mesa'->'revelado'->>'fuera')::boolean is not true then raise exception 'FALLO: con 2 vivos se acaba'; end if;
  update dd_mesa set plazo = jg_ahora() - interval '1 second' where id = m1;
  r := dd_estado(m1);
  if (r->'mesa'->>'turno')::uuid <> jug[3] or (select count(*) from dd_secreto where mesa = m1) <> 2 then raise exception 'FALLO: tras salir, no abre el siguiente o se le tiran dados al que salio'; end if;
  update dd_secreto set dados = '{4}' where mesa = m1;
  r := dd_pujar(m1, 2, 4);
  update dd_mesa set turno = jug[3] where id = m1;                                          -- (a mano) su propia puja
  if not pg_temp.falla(format('select dd_dudar(%s)', m1)) then raise exception 'FALLO: se duda de la propia puja'; end if;
  update dd_mesa set turno = jug[1] where id = m1;
  perform pg_temp.como(jug[1]); r := dd_dudar(m1);                                         -- hay 2 cuatros: aguanta, el 1 sale y gana el 3
  select * into rd from dd_mesa where id = m1;
  if rd.estado <> 'fin' or rd.ganador <> jug[3] or (select pago from dd_jugador where mesa = m1 and player = jug[3]) <> 300 then raise exception 'FALLO: el ultimo no gana: %', to_jsonb(rd); end if;
  if (select puesto from dd_jugador where mesa = m1 and player = jug[1]) <> 2 or (select puesto from dd_jugador where mesa = m1 and player = jug[3]) <> 1 then raise exception 'FALLO: puestos'; end if;
  if jg_saldo(jug[1]) <> 9900 or jg_saldo(jug[2]) <> 9900 or jg_saldo(jug[3]) <> 10200 or pg_temp.neto(m1, null) <> 0 then
    raise exception 'FALLO: las cuentas no cuadran: % % % (mesa %)', jg_saldo(jug[1]), jg_saldo(jug[2]), jg_saldo(jug[3]), pg_temp.neto(m1, null); end if;
  -- nada paga dos veces
  perform dd_fin(m1); perform dd_tick(m1); perform dd_resolver(m1, jug[1], false, jg_ahora()); perform dd_anular(m1); perform dd_eliminar(m1, jug[3], 'se_fue', jg_ahora());
  for i in 1..4 loop perform pg_temp.como(jug[i]); r := dd_estado(m1); r := dd_lobby(); end loop;
  if jg_saldo(jug[3]) <> 10200 or pg_temp.neto(m1, null) <> 0 or (select estado from dd_mesa where id = m1) <> 'fin' then raise exception 'FALLO: se paga dos veces'; end if;
  perform pg_temp.como(jug[3]); r := dd_lobby();
  if r->'mia' <> 'null'::jsonb or (r->'mias'->0->>'pago')::int <> 300 or (r->'mias'->0->>'puesto')::int <> 1 then raise exception 'FALLO: la sala no ensena tu resultado: %', r->'mias'; end if;
  if not exists (select 1 from chat where body like 'Dudo:%' and created_at > now() - interval '1 minute') then raise exception 'FALLO: no sale en el chat'; end if;
  resumen := resumen || 'partida de 3 ok (solo tus dados, reglas, comodines, pago 300 una vez). ';

  -- ===================================================== 3) el tiempo y los que se van (4 jugadores, entrada 50)
  s0 := array[jg_saldo(jug[1]), jg_saldo(jug[2]), jg_saldo(jug[3]), jg_saldo(jug[4])];
  perform pg_temp.como(jug[1]); r := dd_crear(50, 4); m2 := (r->'mesa'->>'id')::bigint;
  for i in 2..4 loop perform pg_temp.como(jug[i]); r := dd_unirse(m2); end loop;
  select * into rd from dd_mesa where id = m2;
  if rd.estado <> 'juego' or rd.bote <> 200 then raise exception 'FALLO: la de 4 no empieza'; end if;
  quien := rd.turno;
  -- abre solo con lo minimo
  update dd_mesa set plazo = jg_ahora() - interval '1 second' where id = m2;
  perform pg_temp.como(jug[1]); r := dd_estado(m2);
  if not exists (select 1 from dd_puja where mesa = m2 and player = quien and tipo = 'puja' and auto and n = 1) or (r->'mesa'->'puja'->>'n')::int <> 1 then raise exception 'FALLO: no abre solo'; end if;
  if (select sin_jugar from dd_jugador where mesa = m2 and player = quien) <> 1 then raise exception 'FALLO: no cuenta el turno perdido'; end if;
  otro := (r->'mesa'->>'turno')::uuid;
  if otro = quien then raise exception 'FALLO: tras abrir solo no pasa el turno'; end if;
  -- duda solo
  update dd_mesa set plazo = jg_ahora() - interval '1 second' where id = m2;
  r := dd_estado(m2);
  if r->'mesa'->>'fase' <> 'revela' or (r->'mesa'->'revelado'->>'dudo')::uuid <> otro or not (r->'mesa'->'revelado'->>'auto')::boolean then raise exception 'FALLO: no duda solo: %', r->'mesa'; end if;
  -- la revelacion caduca y otro vuelve a no jugar dos veces seguidas: fuera
  update dd_mesa set plazo = jg_ahora() - interval '1 second' where id = m2;
  r := dd_estado(m2);
  if r->'mesa'->>'fase' <> 'pujas' then raise exception 'FALLO: la revelacion no caduca'; end if;
  update dd_mesa set turno = otro, plazo = jg_ahora() - interval '1 second' where id = m2;  -- (a mano) le vuelve a tocar y se le pasa
  r := dd_estado(m2);
  if not (select fuera and not se_fue from dd_jugador where mesa = m2 and player = otro) or r->'mesa'->'evento'->>'motivo' <> 'tiempo' then raise exception 'FALLO: dos turnos sin jugar no echan: %', r->'mesa'; end if;
  if (select bote from dd_mesa where id = m2) <> 200 then raise exception 'FALLO: cambia el bote'; end if;
  -- irse a mitad de ronda con 3 vivos: se vuelve a tirar
  update dd_mesa set plazo = jg_ahora() - interval '1 second' where id = m2;
  r := dd_estado(m2);
  if r->'mesa'->>'fase' <> 'pujas' then raise exception 'FALLO: no se vuelve a tirar tras echar a uno'; end if;
  k := (r->'mesa'->>'ronda')::int;
  uno := (select player from dd_jugador where mesa = m2 and not fuera and player <> (r->'mesa'->>'turno')::uuid order by asiento limit 1);
  perform pg_temp.como(uno); r := dd_salir(m2);
  if not (select fuera and se_fue from dd_jugador where mesa = m2 and player = uno) or r->'mesa'->>'fase' <> 'revela' or r->'mesa'->'puja' <> 'null'::jsonb
     or exists (select 1 from dd_secreto where mesa = m2) then raise exception 'FALLO: irse no corta la ronda: %', r->'mesa'; end if;
  if (r->>'saldo')::int <> s0[array_position(jug, uno)] - 50 then raise exception 'FALLO: quien se va recupera algo'; end if;
  update dd_mesa set plazo = jg_ahora() - interval '1 second' where id = m2;
  r := dd_estado(m2);
  if (r->'mesa'->>'ronda')::int <> k + 1 or (select count(*) from dd_secreto where mesa = m2) <> 2 then raise exception 'FALLO: tras irse no se tira de nuevo para los 2'; end if;
  -- con dos, irse da la victoria al otro
  select array_agg(player order by asiento) into gente from dd_jugador where mesa = m2 and not fuera;
  perform pg_temp.como(gente[1]); r := dd_salir(m2);
  select * into rd from dd_mesa where id = m2;
  if rd.estado <> 'fin' or rd.ganador <> gente[2] then raise exception 'FALLO: con dos, irse no da la victoria al otro'; end if;
  if pg_temp.neto(m2, null) <> 0 or pg_temp.neto(m2, gente[2]) <> 150 then raise exception 'FALLO: cuentas de la de 4: % %', pg_temp.neto(m2, null), pg_temp.neto(m2, gente[2]); end if;
  for i in 1..4 loop
    if jg_saldo(jug[i]) <> s0[i] + (case when jug[i] = gente[2] then 150 else -50 end) then raise exception 'FALLO: saldo de % tras la de 4', i; end if;
  end loop;
  resumen := resumen || 'tiempo (abre solo, duda solo, dos sin jugar fuera) e irse ok. ';

  -- ===================================================== 4) devoluciones
  s0 := array[jg_saldo(jug[1]), jg_saldo(jug[2]), jg_saldo(jug[3]), jg_saldo(jug[4])];
  perform pg_temp.como(jug[1]); r := dd_crear(100, 4); m3 := (r->'mesa'->>'id')::bigint;
  if not pg_temp.falla(format('select dd_empezar(%s)', m3)) then raise exception 'FALLO: empieza solo uno'; end if;
  perform pg_temp.como(jug[2]); r := dd_unirse(m3);
  if (select caduca - creada from dd_mesa where id = m3) < interval '14 minutes 59 seconds' then raise exception 'FALLO: entrar no da 5 minutos mas'; end if;
  perform pg_temp.como(jug[3]); r := dd_unirse(m3);
  if not pg_temp.falla(format('select dd_cancelar(%s)', m3)) or not pg_temp.falla(format('select dd_empezar(%s)', m3)) then raise exception 'FALLO: cancela o empieza quien no la abrio'; end if;
  r := dd_salir(m3);                                                                         -- el 3 se levanta: se le devuelve
  if jg_saldo(jug[3]) <> s0[3] or exists (select 1 from dd_jugador where mesa = m3 and player = jug[3]) then raise exception 'FALLO: levantarse no devuelve'; end if;
  perform pg_temp.como(jug[1]); r := dd_salir(m3);                                          -- se va quien la abrio: pasa al 2
  if jg_saldo(jug[1]) <> s0[1] or (select creador from dd_mesa where id = m3) <> jug[2] then raise exception 'FALLO: irse el que abre'; end if;
  update dd_mesa set caduca = jg_ahora() - interval '1 second' where id = m3;              -- caduca sin empezar
  perform pg_temp.como(jug[4]); r := dd_lobby(); r := dd_lobby(); r := dd_estado(m3);
  if (select estado from dd_mesa where id = m3) <> 'anulada' or jg_saldo(jug[2]) <> s0[2] or pg_temp.neto(m3, null) <> 0 then raise exception 'FALLO: caducar no devuelve una vez'; end if;
  perform pg_temp.como(jug[1]); r := dd_crear(100, 3); m4 := (r->'mesa'->>'id')::bigint;
  perform pg_temp.como(jug[2]); r := dd_unirse(m4);
  perform pg_temp.como(jug[1]); r := dd_cancelar(m4); r := dd_estado(m4);
  if (select estado from dd_mesa where id = m4) <> 'anulada' or jg_saldo(jug[1]) <> s0[1] or jg_saldo(jug[2]) <> s0[2] or pg_temp.neto(m4, null) <> 0 then raise exception 'FALLO: cancelar no devuelve'; end if;
  if not pg_temp.falla(format('select dd_unirse(%s)', m4)) then raise exception 'FALLO: se entra en una mesa anulada'; end if;
  -- empezar antes de llenarse
  perform pg_temp.como(jug[3]); r := dd_crear(70, 6); m5 := (r->'mesa'->>'id')::bigint;
  perform pg_temp.como(jug[4]); r := dd_unirse(m5);
  perform pg_temp.como(jug[3]); r := dd_empezar(m5);
  if r->'mesa'->>'estado' <> 'juego' or (r->'mesa'->>'bote')::int <> 140 then raise exception 'FALLO: empezar con 2 de 6'; end if;
  perform pg_temp.como(jug[1]);
  if not pg_temp.falla(format('select dd_unirse(%s)', m5)) then raise exception 'FALLO: se entra en una mesa empezada'; end if;
  perform pg_temp.como(jug[4]); r := dd_salir(m5);
  if pg_temp.neto(m5, jug[3]) <> 70 or pg_temp.neto(m5, null) <> 0 then raise exception 'FALLO: cuentas de la de 2'; end if;
  resumen := resumen || 'devoluciones ok. ';

  -- ===================================================== 5) limites
  perform pg_temp.como(jug[1]); r := dd_crear(10, 2); m6 := (r->'mesa'->>'id')::bigint;
  if not pg_temp.falla('select dd_crear(10, 2)') then raise exception 'FALLO: dos mesas a la vez'; end if;
  perform pg_temp.como(jug[2]); r := dd_crear(10, 3); m3 := (r->'mesa'->>'id')::bigint;
  if not pg_temp.falla(format('select dd_unirse(%s)', m6)) then raise exception 'FALLO: se sienta en dos mesas'; end if;
  r := dd_salir(m3);
  if not pg_temp.falla('select dd_crear(0, 3)') or not pg_temp.falla('select dd_crear(100001, 3)') or not pg_temp.falla('select dd_crear(10, 1)') or not pg_temp.falla('select dd_crear(10, 7)')
     or not pg_temp.falla('select dd_crear(null, 3)') then raise exception 'FALLO: se aceptan entradas o plazas fuera de rango'; end if;
  insert into ledger(player, amount, kind, note) values (jug[4], 5 - jg_saldo(jug[4]), 'ajuste', 'prueba 088');
  perform pg_temp.como(jug[4]);
  antes := (select count(*) from dd_mesa);
  if not pg_temp.falla('select dd_crear(10, 2)') or (select count(*) from dd_mesa) <> antes then raise exception 'FALLO: sin saldo se abre mesa'; end if;
  if not pg_temp.falla(format('select dd_unirse(%s)', m6)) or exists (select 1 from dd_jugador where mesa = m6 and player = jug[4]) or jg_saldo(jug[4]) <> 5 then raise exception 'FALLO: sin saldo se sienta'; end if;
  perform pg_temp.como(jug[1]); r := dd_cancelar(m6);
  resumen := resumen || 'limites ok. ';

  -- ===================================================== 6) 25 partidas al azar
  insert into ledger(player, amount, kind, note) select p, 100000 - jg_saldo(p), 'ajuste', 'prueba 088' from unnest(jug) p;
  for k in 1..25 loop
    nj := 2 + (k % 3);                                                                       -- 2, 3 o 4 jugadores
    perform pg_temp.como(jug[1]); r := dd_crear(10 + k, nj); m6 := (r->'mesa'->>'id')::bigint;
    for i in 2..nj loop perform pg_temp.como(jug[i]); r := dd_unirse(m6); end loop;
    pasos := 0;
    loop
      pasos := pasos + 1;
      if pasos > 600 then raise exception 'FALLO: la partida % no acaba', m6; end if;
      select * into rd from dd_mesa where id = m6;
      exit when rd.estado = 'fin';
      if rd.estado <> 'juego' then raise exception 'FALLO: estado raro %', rd.estado; end if;
      -- en cada paso: los dados escondidos cuadran con los que le quedan a cada uno
      if rd.fase = 'pujas' and exists (select 1 from dd_jugador j left join dd_secreto s on s.mesa = j.mesa and s.player = j.player
                                         where j.mesa = m6 and coalesce(cardinality(s.dados), 0) <> case when j.fuera then 0 else j.dados end) then
        raise exception 'FALLO: los dados escondidos no cuadran en la mesa %', m6; end if;
      if rd.fase = 'revela' or random() < 0.04 then
        update dd_mesa set plazo = jg_ahora() - interval '1 second' where id = m6;
        if rd.fase = 'pujas' then tiempos := tiempos + 1; else rondas := rondas + 1; end if;
        perform pg_temp.como(jug[4]); r := dd_estado(m6);
        continue;
      end if;
      if random() < 0.01 then                                                               -- alguien se va
        perform pg_temp.como((select player from dd_jugador where mesa = m6 and not fuera order by random() limit 1)); r := dd_salir(m6);
        idas := idas + 1; continue;
      end if;
      perform pg_temp.como(rd.turno);
      tot := (select sum(dados) from dd_jugador where mesa = m6 and not fuera);
      if rd.puja_n is not null and (random() < 0.3 or rd.puja_n >= tot) then r := dd_dudar(m6); dudas := dudas + 1; continue; end if;
      if rd.puja_n is null then v := 1 + floor(random() * 2)::int; c := 1 + floor(random() * 6)::int;
      else
        v := rd.puja_n; c := rd.puja_cara;
        case floor(random() * 3)::int
          when 0 then if c = 1 then v := v + 1; elsif c < 6 then c := c + 1; else v := v + 1; end if;
          when 1 then if c = 1 then v := 2 * v + 1; c := 2 + floor(random() * 5)::int; else v := (v + 1) / 2; c := 1; end if;
          else v := v + 1;
        end case;
      end if;
      if v > tot or not dd_puja_ok(rd.puja_n, rd.puja_cara, v, c) then r := case when rd.puja_n is null then dd_pujar(m6, 1, 2) else dd_dudar(m6) end; continue; end if;
      r := dd_pujar(m6, v, c);
    end loop;
    if (select count(*) from dd_jugador where mesa = m6 and puesto = 1) <> 1 or (select pago from dd_jugador where mesa = m6 and puesto = 1) <> (10 + k) * nj
       or pg_temp.neto(m6, null) <> 0 or pg_temp.neto(m6, rd.ganador) <> (10 + k) * (nj - 1) then raise exception 'FALLO: la partida al azar % no cuadra', m6; end if;
    perform dd_fin(m6); perform pg_temp.como(jug[1]); r := dd_estado(m6);
    if pg_temp.neto(m6, null) <> 0 then raise exception 'FALLO: la partida al azar % paga dos veces', m6; end if;
    partidas := partidas + 1;
  end loop;
  if (select sum(jg_saldo(p)) from unnest(jug) p) <> 400000 then raise exception 'FALLO: tras 25 partidas el dinero total no es el mismo'; end if;
  resumen := resumen || format('%s partidas al azar (%s rondas, %s dudas, %s turnos que caducan, %s que se van) cuadran. ', partidas, rondas, dudas, tiempos, idas);

  raise exception 'PRUEBA SUPERADA (se deshace todo): %', resumen;
end $$;
