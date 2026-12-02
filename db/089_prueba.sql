-- 089 (PM 02-12). Subasta a ciegas: prueba, para el editor SQL de Supabase. Va DESPUES de 089_subasta.sql.
-- Lanza un error A PROPOSITO para que se deshaga todo (no queda ni una subasta, ni un movimiento, ni un objeto).
-- Si todo va bien dice "PRUEBA SUPERADA" con el resumen; si no, "FALLO: ...".
-- Coge 4 jugadores de verdad que esten dentro (excluido = false) y les pone saldo DENTRO de la prueba. Comprueba:
--   1. Tres pujan a la vez: las pujas no se ven (ni en sb_estado de los otros, ni de quien mira, ni leyendo las tablas como la app).
--   2. Con una sola persona en la mesa no se cierra antes; con todos los de la mesa pujando, si.
--   3. Empate en lo mas alto: gana quien pujo antes, y se ensena. Paga UNA vez lo que pujo (aunque se vuelva a cerrar), los demas no
--      pagan nada, la caja se abre con cs_tirada y el objeto va a su inventario.
--   4. Pujas de mas de lo que tienes, por debajo de la salida o por encima del tope: no entran. Pujar con la subasta cerrada: no.
--   5. Si al cerrar el de la puja mas alta ya no tiene ese dinero: no paga, sale "sin saldo" y gana la siguiente.
--   6. Sin pujas: desierta, nadie paga, no se abre nada. Solo una subasta abierta a la vez. Retirar y salir.
--   7. Muchas subastas de una caja: lo que sale de media es lo que devuelve esa caja con cs_tirada (dentro de 4 sigmas) y cada objeto
--      es de esa caja con su precio de verdad.

create or replace function pg_temp.yo(u uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claim.sub', coalesce(u::text, ''), true);
  perform set_config('request.jwt.claims', json_build_object('sub', u::text, 'role', 'authenticated')::text, true);
end $f$;

-- deja a un jugador con este saldo exacto (solo dentro de la prueba)
create or replace function pg_temp.saldo(u uuid, v int) returns void language plpgsql as $f$
declare b int;
begin
  select coalesce(sum(amount), 0) into b from ledger where player = u;
  if b <> v then insert into ledger(player, amount, kind, note) values (u, v - b, 'ajuste', 'prueba 089'); end if;
end $f$;

create or replace function pg_temp.bal(u uuid) returns int language sql as $f$ select coalesce(sum(amount), 0)::int from ledger where player = u $f$;

-- espera que falle con ese texto
create or replace function pg_temp.falla(q text, que text) returns void language plpgsql as $f$
begin
  begin
    execute q;
  exception when others then
    if sqlerrm not like '%' || que || '%' then raise exception 'FALLO: "%" fallo con "%" y se esperaba "%"', q, sqlerrm, que; end if;
    return;
  end;
  raise exception 'FALLO: "%" no ha fallado (se esperaba "%")', q, que;
end $f$;

do $$
declare j uuid[]; a uuid; b uuid; c uuid; d uuid; caja text; precio int; res jsonb; e jsonb; r sb_rondas; rid bigint; pa int; pb int; pc int;
  b0 int; c0 int; a0 int; d0 int; n int; t text; leer boolean; it cs_items; inv cs_inv; resumen text := ''; ev jsonb; st record; mw record; k int; inv0 bigint;
begin
  -- 0. lo que hace falta y nada abierto
  if to_regclass('public.sb_rondas') is null then raise exception 'FALLO: falta cargar 089_subasta.sql'; end if;
  if pg_get_functiondef('sb_cerrar(bigint)'::regprocedure) not like '%cs_tirada(r.caja)%' then raise exception 'FALLO: sb_cerrar no abre la caja con cs_tirada'; end if;
  for r in select * from sb_rondas where estado = 'pujas' loop          -- si alguien estaba jugando, se cierra (y se deshace al final)
    update sb_rondas set cierra = clock_timestamp() - interval '1 second' where id = r.id; perform sb_cerrar(r.id);
  end loop;
  select array_agg(id order by created_at) into j from (select id, created_at from players where not excluido order by created_at limit 4) x;
  if cardinality(j) < 4 then raise exception 'FALLO: hacen falta 4 jugadores dentro'; end if;
  a := j[1]; b := j[2]; c := j[3]; d := j[4];
  select id, price into caja, precio from cs_cases where active and cat = 'skins' order by abs(price - 200), id limit 1;
  if caja is null then raise exception 'FALLO: no hay cajas de CS2 activas'; end if;
  perform pg_temp.saldo(a, 10000); perform pg_temp.saldo(b, 10000); perform pg_temp.saldo(c, 10000); perform pg_temp.saldo(d, 10);

  -- 1. A abre la subasta; con uno solo no se cierra aunque puje
  inv0 := (select coalesce(max(id), 0) from cs_inv);
  perform pg_temp.yo(a); res := sb_crear(caja);
  rid := (res->'ronda'->>'id')::bigint; select * into r from sb_rondas where id = rid;
  if r.estado <> 'pujas' or r.caja <> caja or r.creador <> a then raise exception 'FALLO: la subasta no se ha abierto bien (%)', res->'ronda'; end if;
  if r.reserva <> sb_reserva(caja) or r.reserva > precio or r.reserva < 1 then raise exception 'FALLO: precio de salida % para una caja de %', r.reserva, precio; end if;
  if r.cierra - r.creada < interval '14 seconds' then raise exception 'FALLO: la subasta dura muy poco'; end if;
  if not exists (select 1 from jg_feed where player = a and juego = 'subasta') then raise exception 'FALLO: no ha salido el aviso en jg_feed'; end if;
  perform pg_temp.falla('select sb_crear(null)', 'Ya hay una subasta en marcha');
  pa := r.reserva + 3; pb := r.reserva + 9; pc := r.reserva + 9;           -- B y C empatan arriba; B puja antes
  if pb > sb_tope(r) then raise exception 'FALLO: la caja de prueba no deja margen para pujar'; end if;
  a0 := pg_temp.bal(a); b0 := pg_temp.bal(b); c0 := pg_temp.bal(c); d0 := pg_temp.bal(d);
  perform sb_pujar(rid, pa);
  if (select estado from sb_rondas where id = rid) <> 'pujas' then raise exception 'FALLO: con uno solo en la mesa se ha cerrado antes de hora'; end if;

  -- 4. lo que no entra
  perform pg_temp.yo(d);
  perform pg_temp.falla(format('select sb_pujar(%s, %s)', rid, greatest(r.reserva, 11)), 'No tienes saldo suficiente');
  perform pg_temp.falla(format('select sb_pujar(%s, %s)', rid, r.reserva - 1), 'La puja mínima');
  perform pg_temp.yo(b);
  perform pg_temp.falla(format('select sb_pujar(%s, %s)', rid, sb_tope(r) + 1), 'La puja máxima');
  if exists (select 1 from sb_pujas where ronda = rid and player in (b, d)) then raise exception 'FALLO: ha entrado una puja que no valia'; end if;

  -- C entra (sin pujar) y B puja: aun no se cierra (falta C)
  perform pg_temp.yo(c); perform sb_entrar(rid);
  perform pg_temp.yo(b); perform sb_pujar(rid, pb);
  if (select estado from sb_rondas where id = rid) <> 'pujas' then raise exception 'FALLO: se ha cerrado sin que pujen todos los de la mesa'; end if;

  -- 1. SECRETO: C (en la mesa, sin pujar) y D (mirando) no ven ninguna cantidad; B solo la suya
  for k in 1..3 loop
    perform pg_temp.yo((array[c, d, b])[k]); e := sb_estado()->'ronda'; t := e::text;
    if e ? 'pujas' or e ? 'ganador' or e ? 'item' then raise exception 'FALLO: con la subasta abierta se ven las pujas (%)', t; end if;
    n := (length(t) - length(replace(t, '"cantidad"', ''))) / length('"cantidad"');
    if k < 3 and (n <> 0 or e->'mia' <> 'null'::jsonb) then raise exception 'FALLO: quien no ha pujado ve una cantidad (%)', t; end if;
    if k = 3 and (n <> 1 or (e->'mia'->>'cantidad')::int <> pb) then raise exception 'FALLO: B no ve bien su puja (%)', t; end if;
    if (select count(*) from jsonb_array_elements(e->'dentro') x where (x->>'pujo')::boolean) <> 2 then raise exception 'FALLO: no se ve quien ha pujado (%)', e->'dentro'; end if;
  end loop;
  -- y leyendo las tablas como la app (rol authenticated): nada
  leer := null;
  begin
    execute 'set local role authenticated';
    begin
      perform count(*) from sb_pujas; leer := true;
    exception when insufficient_privilege then leer := false;
    end;
    execute 'reset role';
  exception when others then leer := null;   -- este editor no deja cambiar de rol: se queda sin mirar
  end;
  if leer then raise exception 'FALLO: la app puede leer sb_pujas directamente'; end if;
  resumen := resumen || format('Pujas secretas: con la subasta abierta nadie ve una cantidad que no sea la suya (sb_estado) %s. ',
    case when leer is null then '(la lectura directa no se pudo probar en este editor)' else 'y la tabla no se puede leer como la app' end);

  -- 3. C puja lo mismo que B (despues): estan todos los de la mesa -> se cierra ya. Gana B (empate, pujo antes)
  perform pg_sleep(0.02);
  perform pg_temp.yo(c); res := sb_pujar(rid, pc);
  select * into r from sb_rondas where id = rid;
  if r.estado <> 'hecha' then raise exception 'FALLO: con todos los de la mesa pujando no se ha cerrado (%)', r.estado; end if;
  if r.ganador <> b or r.pago <> pb then raise exception 'FALLO: empate en % y gana % con %, tenia que ganar B (pujo antes)', pb, r.ganador, r.pago; end if;
  e := res->'ronda';
  if (e->'pujas'->0->>'player')::uuid <> b or (e->'pujas'->1->>'player')::uuid <> c or (e->'pujas'->2->>'player')::uuid <> a then raise exception 'FALLO: las pujas no salen en orden (%)', e->'pujas'; end if;
  if (e->'pujas'->0->>'creada')::timestamptz > (e->'pujas'->1->>'creada')::timestamptz then raise exception 'FALLO: en el empate no se ve quien pujo antes'; end if;
  if (e->>'ganador')::uuid <> b or e->'item' is null or (e->'item'->>'player')::uuid <> b then raise exception 'FALLO: lo que ve la app al cerrar no cuadra (%)', e; end if;
  -- paga una vez aunque se vuelva a cerrar y a mirar
  perform sb_cerrar(rid); perform sb_estado(); perform pg_temp.yo(a); perform sb_estado();
  if (select count(*) from ledger where kind = 'subasta' and note like 'Subasta #' || rid || ':%') <> 1 then raise exception 'FALLO: el ganador no ha pagado exactamente una vez'; end if;
  if pg_temp.bal(b) <> b0 - pb then raise exception 'FALLO: B tenia % y ahora % (pujo %)', b0, pg_temp.bal(b), pb; end if;
  if pg_temp.bal(a) <> a0 or pg_temp.bal(c) <> c0 or pg_temp.bal(d) <> d0 then raise exception 'FALLO: alguien que no ha ganado ha pagado'; end if;
  -- la caja: un objeto de esa caja, de B, con su precio de verdad
  select * into inv from cs_inv where id = r.inv_id;
  if inv.player <> b or inv.opened_by <> b or inv.case_id <> caja or inv.status <> 'own' then raise exception 'FALLO: el objeto no ha ido al inventario de B'; end if;
  if not exists (select 1 from cs_case_items where case_id = caja and item_id = inv.item_id) then raise exception 'FALLO: el objeto no es de esa caja'; end if;
  select * into it from cs_items where id = inv.item_id;
  if inv.value <> greatest(1, coalesce(it.price[1 + case when inv.st then 5 else 0 end + coalesce(inv.wear, 0)], 1)) then raise exception 'FALLO: el objeto vale % y su precio es otro', inv.value; end if;
  if (select count(*) from cs_inv where id > inv0) <> 1 then raise exception 'FALLO: se ha abierto mas de una caja'; end if;
  resumen := resumen || format('Tres pujas (%s, %s y %s, salida %s): empate arriba, gana quien pujo antes; paga %s una sola vez y se lleva %s (%s); los otros no pagan. ',
    pa, pb, pc, r.reserva, pb, it.name, inv.value);
  perform pg_temp.falla(format('select sb_pujar(%s, %s)', rid, pb + 1), 'ya ha cerrado');

  -- 5. al cerrar, el de arriba ya no tiene el dinero: gana el siguiente
  perform pg_temp.yo(a); res := sb_crear(caja); rid := (res->'ronda'->>'id')::bigint; select * into r from sb_rondas where id = rid;
  perform sb_pujar(rid, r.reserva + 2);
  perform pg_temp.yo(c); perform sb_entrar(rid);                            -- C en la mesa sin pujar: no se cierra antes
  perform pg_temp.yo(b); perform sb_pujar(rid, r.reserva + 5);
  perform pg_temp.saldo(b, r.reserva + 4);                                  -- B gasta en otra cosa: ya no llega
  a0 := pg_temp.bal(a); b0 := pg_temp.bal(b);
  update sb_rondas set cierra = clock_timestamp() - interval '1 second' where id = rid;
  perform pg_temp.yo(d); res := sb_estado();                               -- alguien mira: se cierra
  select * into r from sb_rondas where id = rid;
  if r.estado <> 'hecha' or r.ganador <> a or r.pago <> r.reserva + 2 then raise exception 'FALLO: sin saldo al cerrar, tenia que ganar A (% % %)', r.estado, r.ganador, r.pago; end if;
  if not (select sin_saldo from sb_pujas where ronda = rid and player = b) then raise exception 'FALLO: la puja de B no sale como sin saldo'; end if;
  if pg_temp.bal(b) <> b0 or pg_temp.bal(a) <> a0 - r.pago then raise exception 'FALLO: con B sin saldo las cuentas no cuadran'; end if;
  resumen := resumen || 'Si al cerrar el de arriba ya no tiene el dinero, no paga (sale sin saldo) y gana la siguiente puja. ';

  -- 6. sin pujas: desierta
  perform pg_temp.saldo(a, 2000000); perform pg_temp.saldo(b, 2000000);      -- la caja al azar puede ser de lujo y cara
  perform pg_temp.yo(c); res := sb_crear(null); rid := (res->'ronda'->>'id')::bigint; select * into r from sb_rondas where id = rid;
  if (select cat from cs_cases where id = r.caja) = 'cosmeticos' then raise exception 'FALLO: ha salido una caja de Cosmeticos'; end if;
  perform pg_temp.yo(a); perform sb_entrar(rid); perform sb_pujar(rid, r.reserva); perform sb_retirar(rid);
  perform pg_temp.yo(b); perform sb_pujar(rid, r.reserva); perform sb_salir(rid);
  if exists (select 1 from sb_pujas where ronda = rid) then raise exception 'FALLO: retirar o salir no quita la puja'; end if;
  if exists (select 1 from sb_dentro where ronda = rid and player = b) then raise exception 'FALLO: salir no saca de la mesa'; end if;
  a0 := pg_temp.bal(a); b0 := pg_temp.bal(b); c0 := pg_temp.bal(c); n := (select count(*) from cs_inv);
  update sb_rondas set cierra = clock_timestamp() - interval '1 second' where id = rid;
  perform sb_estado();
  select * into r from sb_rondas where id = rid;
  if r.estado <> 'desierta' or r.ganador is not null or r.inv_id is not null then raise exception 'FALLO: sin pujas no ha quedado desierta (%)', r.estado; end if;
  if pg_temp.bal(a) <> a0 or pg_temp.bal(b) <> b0 or pg_temp.bal(c) <> c0 or (select count(*) from cs_inv) <> n then raise exception 'FALLO: una subasta desierta ha movido algo'; end if;
  if exists (select 1 from ledger where kind = 'subasta' and note like 'Subasta #' || rid || ':%') then raise exception 'FALLO: una subasta desierta ha cobrado'; end if;
  resumen := resumen || 'Sin pujas queda desierta y no se mueve nada; solo una subasta abierta a la vez; retirar y salir quitan la puja. ';

  -- 7. muchas subastas de la misma caja: lo que sale es lo de cs_tirada (las probabilidades de las cajas)
  perform pg_temp.saldo(a, 1000000);
  create temp table sale_089 (v int, item text) on commit drop;
  for k in 1..300 loop
    perform pg_temp.yo(a); res := sb_crear(caja); rid := (res->'ronda'->>'id')::bigint;
    perform sb_pujar(rid, (res->'ronda'->>'reserva')::int);
    update sb_rondas set cierra = clock_timestamp() - interval '1 second' where id = rid;
    perform sb_cerrar(rid);
    insert into sale_089 select i.value, i.item_id from sb_rondas s join cs_inv i on i.id = s.inv_id where s.id = rid and s.ganador = a;
  end loop;
  select count(*) as n, avg(v)::numeric as m into st from sale_089;
  if st.n <> 300 then raise exception 'FALLO: de 300 subastas solo % abren la caja', st.n; end if;
  if exists (select 1 from sale_089 s where not exists (select 1 from cs_case_items ci where ci.case_id = caja and ci.item_id = s.item)) then raise exception 'FALLO: sale algo que no es de la caja'; end if;
  -- y 300 aperturas directas con cs_tirada (la de cs_open): las dos muestras tienen que ser la misma (Mann-Whitney, |z| < 4)
  create temp table tira_089 on commit drop as select (cs_tirada(caja)).o_value as v from generate_series(1, 300);
  select (sum(rk) filter (where de = 's') - 300 * 301 / 2.0 - 300 * 300 / 2.0) / sqrt(300 * 300 * 601 / 12.0) as z,
         avg(v) filter (where de = 't') as mt
    into mw from (select de, v, rank() over (order by v) + (count(*) over (partition by v) - 1) / 2.0 as rk
                  from (select 's' as de, v from sale_089 union all select 't', v from tira_089) u) x;
  if abs(mw.z) > 4 then
    raise exception 'FALLO: lo que sale en las subastas no se parece a cs_tirada (z = %, medias % y %)', round(mw.z, 2), round(st.m, 1), round(mw.mt, 1);
  end if;
  resumen := resumen || format('300 subastas de %s (%s en tienda, salida %s) contra 300 aperturas con cs_tirada: la misma distribucion (z = %s; medias %s y %s; lo que devuelve la caja de media: %s).',
    (select name from cs_cases where id = caja), precio, sb_reserva(caja), round(mw.z, 2), round(st.m, 1), round(mw.mt, 1), round((cs_giro_ajuste_c(caja)->>'nuevo')::numeric, 1));

  raise exception 'PRUEBA SUPERADA (no se ha guardado nada). %', resumen;
end $$;
