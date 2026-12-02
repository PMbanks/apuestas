-- 091 (PM 02-12). Subasta de containers: prueba, para el editor SQL de Supabase. Va DESPUES de 091_containers.sql.
-- Lanza un error A PROPOSITO para que se deshaga todo. Si todo va bien dice "PRUEBA SUPERADA" con el resumen; si no, "FALLO: ...".
-- Coge 3 jugadores de verdad que esten dentro (excluido = false) y les pone saldo DENTRO de la prueba. Comprueba:
--   1. El vistazo no ensena precios ni rarezas, ni lo que hay bajo la lona o en las cajas; la tabla no se lee como la app.
--   2. Minimo 2: solo no se puede empezar ni pujar. Solo un container vivo a la vez. Pujar sin sentarse: no.
--   3. Pujas a la vista: salida, paso minimo, tope, saldo; se retiene la puja y se devuelve la del que iba ganando; no contra ti mismo.
--   4. Cierre: el ganador paga UNA vez (lo retenido), los demas a cero, lo de dentro va a su garaje; cerrar otra vez no hace nada.
--   5. Vender: cada cosa una vez, por su precio, solo el dueno.
--   6. Sin pujas: desierto, nada se mueve. Mesa que no empieza: caduca.
--   7. Precios que no se repiten y, en 600 containers de todos los temas, lo de dentro vale de media lo esperado (4 sigmas) y
--      ganar a la salida devuelve el 94,3 % (la casa, 6 %).

create or replace function pg_temp.yo(u uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claim.sub', coalesce(u::text, ''), true);
  perform set_config('request.jwt.claims', json_build_object('sub', u::text, 'role', 'authenticated')::text, true);
end $f$;
create or replace function pg_temp.saldo(u uuid, v int) returns void language plpgsql as $f$
declare b int;
begin
  select coalesce(sum(amount), 0) into b from ledger where player = u;
  if b <> v then insert into ledger(player, amount, kind, note) values (u, v - b, 'ajuste', 'prueba 091'); end if;
end $f$;
create or replace function pg_temp.bal(u uuid) returns int language sql as $f$ select coalesce(sum(amount), 0)::int from ledger where player = u $f$;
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
declare j uuid[]; a uuid; b uuid; c uuid; res jsonb; e jsonb; r ct_rondas; rid bigint; a0 int; b0 int; c0 int; x jsonb; leer boolean;
  paso int; p1 int; p2 int; ids bigint[]; tot int; n int; st record; resumen text := ''; tema text; k int; esp numeric; l0 bigint; q record;
begin
  if to_regclass('public.ct_rondas') is null then raise exception 'FALLO: falta cargar 091_containers.sql'; end if;
  for r in select * from ct_rondas where estado in ('mesa', 'pujas') loop          -- si alguien estaba jugando, se cierra (y se deshace)
    update ct_rondas set caduca = clock_timestamp() - interval '1 second', cierra = clock_timestamp() - interval '1 second' where id = r.id;
    perform ct_cerrar(r.id);
  end loop;
  select array_agg(id order by created_at) into j from (select id, created_at from players where not excluido order by created_at limit 3) z;
  if cardinality(j) < 3 then raise exception 'FALLO: hacen falta 3 jugadores dentro'; end if;
  a := j[1]; b := j[2]; c := j[3];
  perform pg_temp.saldo(a, 50000); perform pg_temp.saldo(b, 50000); perform pg_temp.saldo(c, 10);
  perform pg_temp.falla('select sb_crear(null)', 'se ha cambiado');

  -- 1. A abre un container: el vistazo
  perform pg_temp.yo(a); res := ct_crear('lujo'); e := res->'ronda'; rid := (e->>'id')::bigint;
  select * into r from ct_rondas where id = rid;
  if r.estado <> 'mesa' or r.creador <> a then raise exception 'FALLO: el container no se ha abierto bien'; end if;
  if (select count(*) from ct_objetos where ronda = rid) not between 5 and 7 then raise exception 'FALLO: el container de lujo no tiene entre 5 y 7 cosas'; end if;
  if r.reserva <> ceil(r.esperado * 1.06) then raise exception 'FALLO: la salida % no es lo esperado % por 1,06', r.reserva, r.esperado; end if;
  if not exists (select 1 from jg_feed where player = a and juego = 'container') then raise exception 'FALLO: no ha salido el aviso en jg_feed'; end if;
  for x in select * from jsonb_array_elements(e->'objetos') loop
    if x ? 'precio' or x ? 'rareza' or x ? 'id' or x ? 'mercado' then raise exception 'FALLO: el vistazo ensena precio o rareza (%)', x; end if;
    if x->>'clase' <> 'vista' and (x ? 'nombre' or x ? 'icono' or x ? 'imagen' or x ? 'cond') then raise exception 'FALLO: se ve lo que hay tapado (%)', x; end if;
  end loop;
  if (select count(*) from jsonb_array_elements(e->'objetos')) <> (select count(*) from ct_objetos where ronda = rid) then raise exception 'FALLO: el vistazo no tiene todos los huecos'; end if;
  leer := null;
  begin
    execute 'set local role authenticated';
    begin perform count(*) from ct_objetos; leer := true; exception when insufficient_privilege then leer := false; end;
    execute 'reset role';
  exception when others then leer := null;
  end;
  if leer then raise exception 'FALLO: la app puede leer ct_objetos directamente'; end if;
  resumen := resumen || format('Vistazo sin precios ni rarezas ni nada de lo tapado%s. ', case when leer is null then '' else ' y ct_objetos no se lee como la app' end);

  -- 2. minimo 2
  perform pg_temp.falla(format('select ct_empezar(%s)', rid), 'al menos 2');
  perform pg_temp.falla(format('select ct_pujar(%s, %s)', rid, r.reserva), 'ya ha acabado');
  perform pg_temp.falla('select ct_crear(''garaje'')', 'Ya hay un container');
  perform pg_temp.yo(b); perform ct_sentar(rid);
  perform pg_temp.yo(c); perform pg_temp.falla(format('select ct_empezar(%s)', rid), 'Siéntate');
  perform pg_temp.yo(b); perform ct_empezar(rid);
  select * into r from ct_rondas where id = rid;
  if r.estado <> 'pujas' or r.cierra is null then raise exception 'FALLO: con 2 en la mesa no ha empezado'; end if;
  perform pg_temp.yo(a); perform pg_temp.falla(format('select ct_levantar(%s)', rid), 'no te puedes levantar');
  resumen := resumen || 'Solo no se puede empezar ni pujar; con 2 sentados, si. ';

  -- 3. pujas
  a0 := pg_temp.bal(a); b0 := pg_temp.bal(b); c0 := pg_temp.bal(c);
  perform pg_temp.yo(c); perform pg_temp.falla(format('select ct_pujar(%s, %s)', rid, r.reserva), 'Siéntate');
  perform pg_temp.yo(a); perform pg_temp.falla(format('select ct_pujar(%s, %s)', rid, r.reserva - 1), 'mínima');
  perform ct_pujar(rid, r.reserva);
  if pg_temp.bal(a) <> a0 - r.reserva then raise exception 'FALLO: a A no se le ha retenido la puja'; end if;
  perform pg_temp.falla(format('select ct_pujar(%s, %s)', rid, r.reserva + 100), 'Vas ganando');
  paso := greatest(5, ceil(r.reserva * 0.05))::int;
  perform pg_temp.yo(b); perform pg_temp.falla(format('select ct_pujar(%s, %s)', rid, r.reserva + paso - 1), 'mínima');
  p1 := r.reserva + paso; perform ct_pujar(rid, p1);
  if pg_temp.bal(a) <> a0 or pg_temp.bal(b) <> b0 - p1 then raise exception 'FALLO: al superar a A no se le devuelve o a B no se le retiene'; end if;
  perform pg_temp.yo(a); perform pg_temp.falla(format('select ct_pujar(%s, %s)', rid, r.reserva * 4 + 1), 'máxima');
  perform pg_temp.yo(c); perform ct_sentar(rid); perform pg_temp.falla(format('select ct_pujar(%s, %s)', rid, p1 + greatest(5, ceil(p1 * 0.05))::int + 1), 'No tienes saldo');
  if pg_temp.bal(c) <> c0 then raise exception 'FALLO: a C le ha movido el saldo una puja que no valia'; end if;
  perform pg_temp.yo(a); p2 := p1 + greatest(5, ceil(p1 * 0.05))::int + 3; perform ct_pujar(rid, p2);
  select * into r from ct_rondas where id = rid;
  if r.lider <> a or r.puja <> p2 or r.cierra < clock_timestamp() + interval '8 seconds' then raise exception 'FALLO: la puja no deja el reloj en 10 s o no cambia el lider'; end if;
  if (select count(*) from jsonb_array_elements(ct_estado()->'ronda'->'pujas')) <> 3 then raise exception 'FALLO: no se ven las 3 pujas'; end if;
  resumen := resumen || format('Pujas a la vista (salida %s, %s, %s): se retiene cada puja y se devuelve la anterior; salida, paso, tope, saldo y contra ti mismo no. ', r.reserva, p1, p2);

  -- 4. cierre
  update ct_rondas set cierra = clock_timestamp() - interval '1 second' where id = rid;
  perform pg_temp.yo(c); res := ct_estado();
  select * into r from ct_rondas where id = rid;
  if r.estado <> 'vendido' or r.ganador <> a or r.pago <> p2 then raise exception 'FALLO: no se ha vendido a A por %', p2; end if;
  perform ct_cerrar(rid); perform ct_estado();
  if pg_temp.bal(a) <> a0 - p2 or pg_temp.bal(b) <> b0 or pg_temp.bal(c) <> c0 then raise exception 'FALLO: al cerrar las cuentas no cuadran (A % B % C %)', pg_temp.bal(a) - a0, pg_temp.bal(b) - b0, pg_temp.bal(c) - c0; end if;
  if (select coalesce(sum(amount), 0) from ledger where player = a and kind = 'container' and note like '%#' || rid || '%') <> -p2 then raise exception 'FALLO: A no ha pagado exactamente su puja'; end if;
  if exists (select 1 from ct_objetos where ronda = rid and (dueno is distinct from a or estado <> 'garaje')) then raise exception 'FALLO: lo de dentro no esta en el garaje de A'; end if;
  for x in select * from jsonb_array_elements(res->'ronda'->'objetos') loop
    if not (x ? 'precio' and x ? 'rareza' and x ? 'nombre') then raise exception 'FALLO: al cerrar no se ve todo (%)', x; end if;
  end loop;
  -- 5. vender
  select array_agg(id order by slot), sum(precio) into ids, tot from ct_objetos where ronda = rid;
  perform pg_temp.yo(b); perform pg_temp.falla(format('select ct_vender(array[%s]::bigint[])', ids[1]), 'no es tuyo');
  perform pg_temp.yo(a); l0 := pg_temp.bal(a);
  res := ct_vender(ids[1:2]);
  perform pg_temp.falla(format('select ct_vender(array[%s]::bigint[])', ids[1]), 'ya está vendido');
  res := ct_vender(ids);
  if pg_temp.bal(a) <> l0 + tot then raise exception 'FALLO: vender todo da % y lo de dentro vale %', pg_temp.bal(a) - l0, tot; end if;
  if (select count(*) from ledger where player = a and kind = 'container_venta' and note like '%#' || rid || ')') <> cardinality(ids) then raise exception 'FALLO: no hay una venta por cosa'; end if;
  resumen := resumen || format('Gana A con %s, paga una vez, B y C a cero; vende las %s cosas por %s una sola vez (%s). ',
    p2, cardinality(ids), tot, case when tot > p2 then 'sale ganando' else 'sale perdiendo' end);

  -- 6. desierto y caducado
  perform pg_temp.yo(b); res := ct_crear('garaje'); rid := (res->'ronda'->>'id')::bigint;
  perform pg_temp.yo(a); perform ct_sentar(rid); perform ct_empezar(rid);
  a0 := pg_temp.bal(a); b0 := pg_temp.bal(b);
  update ct_rondas set cierra = clock_timestamp() - interval '1 second' where id = rid; perform ct_estado();
  select * into r from ct_rondas where id = rid;
  if r.estado <> 'desierto' or pg_temp.bal(a) <> a0 or pg_temp.bal(b) <> b0 or exists (select 1 from ct_objetos where ronda = rid and estado <> 'perdido') then raise exception 'FALLO: sin pujas no queda desierto'; end if;
  perform pg_temp.yo(c); res := ct_crear('misterio'); rid := (res->'ronda'->>'id')::bigint;
  update ct_rondas set caduca = clock_timestamp() - interval '1 second' where id = rid; perform ct_estado();
  if (select estado from ct_rondas where id = rid) <> 'caducado' then raise exception 'FALLO: la mesa que no empieza no caduca'; end if;
  resumen := resumen || 'Sin pujas: desierto; mesa sin empezar: caduca; nada se mueve. ';

  -- 7. muchos containers: precios y lo que devuelve
  for k in 1..600 loop
    tema := (array['garaje', 'almacen', 'naviera', 'lujo', 'misterio'])[1 + (k % 5)];
    insert into ct_rondas(tema, creador, caduca, reserva, esperado, pista, pista_en, estado) values (tema, a, clock_timestamp(), 1, 0, '-', '-', 'caducado') returning id into rid;
    esp := ct_llenar(rid, tema);
    update ct_rondas set esperado = round(esp, 2), reserva = ceil(esp * 1.06) where id = rid;
  end loop;
  with s as (select r2.id, r2.esperado, r2.reserva, (select sum(o.precio) from ct_objetos o where o.ronda = r2.id) as v
               from ct_rondas r2 where r2.pista = '-' and r2.creador = a)
  select count(*) as n, sum(v) as v, sum(esperado) as e, sum(reserva) as res, sqrt(sum((v - esperado) ^ 2)) as sd into st from s;
  if abs(st.v - st.e) > 4 * st.sd then raise exception 'FALLO: lo de dentro vale % y se esperaba % (sd %)', st.v, round(st.e), round(st.sd); end if;
  if st.e / st.res not between 0.94 and 0.945 then raise exception 'FALLO: la salida no deja la casa en el 6 %% (%)', round(st.e / st.res, 4); end if;
  -- precios que no se repiten: la misma cosa casi nunca vale lo mismo
  select count(*) as cosas, count(distinct (origen, precio)) as distintos into st from ct_objetos o join ct_rondas r2 on r2.id = o.ronda where r2.pista = '-' and r2.creador = a;
  if st.distintos < 0.5 * st.cosas then raise exception 'FALLO: los precios se repiten demasiado (% distintos de %)', st.distintos, st.cosas; end if;
  select count(*) filter (where o.clase <> 'vista' and o.rareza in ('raro', 'joya'))::numeric / nullif(count(*) filter (where o.rareza in ('raro', 'joya')), 0) as tap,
         count(*) filter (where o.rareza = 'joya') as joyas, count(*) as total into st
    from ct_objetos o join ct_rondas r2 on r2.id = o.ronda where r2.pista = '-' and r2.creador = a;
  with s as (select r2.esperado, r2.reserva, (select sum(o.precio) from ct_objetos o where o.ronda = r2.id) as v from ct_rondas r2 where r2.pista = '-' and r2.creador = a)
  select round(100 * sum(v) / sum(reserva), 1) as rtp, round(100 * sum(esperado) / sum(reserva), 2) as rtp_e into q from s;
  resumen := resumen || format('600 containers: %s cosas (%s joyas, el %s %% de lo raro y las joyas tapado), lo de dentro vale lo esperado (4 sigmas), ganar a la salida devuelve %s %% (esperado %s %%).',
    st.total, st.joyas, round(100 * st.tap), q.rtp, q.rtp_e);

  raise exception 'PRUEBA SUPERADA (no se ha guardado nada). %', resumen;
end $$;
