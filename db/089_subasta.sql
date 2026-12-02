-- 089 (PM 02-12). SUBASTA A CIEGAS de cajas, para jugar con los amigos.
-- PM: una ronda ensena una CAJA (una de las cajas normales, con su nombre y su dibujo; lo que trae no se sabe). Cada uno puja EN SECRETO
-- mientras corre la cuenta atras. La puja mas alta se la lleva, paga lo que pujo y abre la caja como siempre (el objeto va a su
-- inventario); puede valer mas o menos de lo que pago. Los que pierden no pagan nada. Al acabar se ensenan todas las pujas.
-- Va DESPUES de 086 (usa cs_tirada de 085, jg_* de 010/073, jg_pulso de 073, jg_feed de 077 y gm_oculto de 086). Se puede ejecutar
-- varias veces. Prueba: 089_prueba.sql (se deshace sola, acaba en "PRUEBA SUPERADA").
--
-- COMO VA
--   * Cualquiera abre una subasta (sb_crear) con la caja que elija o una al azar (de las activas, sin Cosmeticos, que siguen en
--     mantenimiento). Solo hay UNA subasta abierta a la vez (indice unico): todos juegan la misma, como la ruleta.
--   * Dura subasta_segundos (60). Se cierra antes si en la mesa hay al menos 2 y TODOS los de la mesa han pujado.
--     En la mesa (sb_dentro) esta quien la abrio, quien entra y quien puja. Se puede salir (y se quita la puja).
--   * Puja: entre el precio de salida y subasta_tope_x (3) veces lo que cuesta la caja en la tienda, y nunca mas que tu saldo.
--     Se puede cambiar o retirar mientras dure. Al cambiarla cuenta la hora del cambio (para los empates).
--   * PRECIO DE SALIDA (lo pone la casa): lo que devuelve de media esa caja al abrirla (cs_giro_ajuste_c: 'nuevo', con los tickets), por
--     subasta_reserva_pct (100 %), redondeado hacia arriba y nunca mas que la caja en la tienda. Asi, aunque nadie mas puje, ganar una
--     subasta nunca es dinero gratis (pagas al menos lo que vale de media), y siempre sale mas barata que la tienda si nadie sube.
--   * GANA la puja mas alta. EMPATE: gana quien pujo ANTES (hora exacta de la puja; si son iguales, por id del jugador). Se ensena.
--   * SECRETO: las pujas estan en sb_pujas, con RLS y sin ningun permiso para la app: nadie puede leerlas directamente. La unica forma
--     de verlas es sb_estado(), que mientras dura la subasta solo da TU puja y, de los demas, si han pujado o no (sin cantidad). Las
--     cantidades salen cuando la subasta se cierra. Por Realtime solo va jg_pulso (un contador), nunca una cantidad.
--   * DINERO, SIN RESERVAR (decidido): pujar NO quita dinero. Reservarlo en el ledger cambiaria tu saldo, y el saldo de todos se ve en
--     la app (Liga, perfil): cualquiera podria adivinar tu puja secreta mirando cuanto te ha bajado. Por eso: al pujar se comprueba que
--     la tienes, y AL CERRAR se vuelve a comprobar con el mismo candado por jugador que usa todo lo que gasta (pg_advisory_xact_lock de
--     jg_cobrar, cs_open...), en la misma transaccion que cobra. Si el de la puja mas alta ya no tiene ese dinero, pierde su turno
--     (sin_saldo, se ensena) y gana la siguiente puja valida. El saldo nunca queda en negativo.
--   * CIERRE: sb_cerrar, bloqueando la fila de la ronda (for update) y solo si sigue en 'pujas'. En UNA transaccion: cobra al ganador
--     (ledger kind 'subasta', una sola fila), abre la caja con cs_tirada (la MISMA funcion y las mismas probabilidades que cs_open,
--     tickets incluidos) y la mete en su inventario (cs_inv, como una apertura normal), y marca la ronda 'hecha'. Una segunda llamada ve
--     la ronda ya cerrada y no hace nada: se cobra una vez. Sin pujas validas: 'desierta', nadie paga nada y no se abre nada.
--     No hay servidor propio: se cierra cuando alguien mira (sb_estado), puja o abre otra, como la ruleta y la carrera.
--   * AVISO: al abrir una subasta entra una fila en jg_feed (juego 'subasta', cantidad 0): los que tienen la app abierta ven
--     "X ha abierto una subasta". Mirar: la subasta es de todos, cualquiera la ve en directo en su pestana sin pujar.

insert into settings(key, value) values ('subasta_segundos', '60'), ('subasta_reserva_pct', '100'), ('subasta_tope_x', '3')
on conflict (key) do nothing;

insert into jg_pulso(juego) values ('subasta') on conflict (juego) do nothing;

-- ---------- las tablas: nadie de la app las lee directas (RLS sin politicas y sin permisos); todo pasa por las funciones ----------
create table if not exists sb_rondas (
  id bigint generated always as identity primary key,
  caja text not null references cs_cases,
  creador uuid not null references players on delete cascade,
  creada timestamptz not null default clock_timestamp(),
  cierra timestamptz not null,
  precio int not null,                                   -- lo que costaba la caja en la tienda al abrir la subasta
  reserva int not null check (reserva >= 1),             -- precio de salida (la puja minima)
  estado text not null default 'pujas' check (estado in ('pujas', 'hecha', 'desierta')),
  ganador uuid references players on delete set null,
  pago int,
  inv_id bigint references cs_inv on delete set null,    -- lo que salio de la caja
  cerrada timestamptz
);
create unique index if not exists sb_rondas_una_abierta on sb_rondas (estado) where estado = 'pujas';
create unique index if not exists sb_rondas_inv on sb_rondas (inv_id) where inv_id is not null;

create table if not exists sb_dentro (
  ronda bigint not null references sb_rondas on delete cascade,
  player uuid not null references players on delete cascade,
  entro timestamptz not null default clock_timestamp(),
  primary key (ronda, player)
);

create table if not exists sb_pujas (
  ronda bigint not null references sb_rondas on delete cascade,
  player uuid not null references players on delete cascade,
  cantidad int not null check (cantidad >= 1),
  creada timestamptz not null default clock_timestamp(),  -- hora de la puja (o de su ultimo cambio): decide los empates
  cambios int not null default 0,
  sin_saldo boolean not null default false,              -- al cerrar ya no tenia ese dinero: no cuenta
  primary key (ronda, player)
);

alter table sb_rondas enable row level security;
alter table sb_dentro enable row level security;
alter table sb_pujas enable row level security;
revoke all on sb_rondas, sb_dentro, sb_pujas from public, anon, authenticated;

-- ---------- el precio de salida de una caja ----------
create or replace function sb_reserva(p_case text) returns int
language plpgsql volatile security definer set search_path = public as $$
declare c cs_cases; a jsonb; ev numeric;
begin
  select * into c from cs_cases where id = p_case;
  if c.id is null then raise exception 'Esa caja no existe'; end if;
  a := cs_giro_ajuste_c(p_case);
  ev := coalesce((a->>'nuevo')::numeric, c.ev, c.price * 0.8);
  return greatest(1, least(c.price, ceil(ev * cs_ajuste_n('subasta_reserva_pct', 100) / 100)))::int;
end $$;

-- ---------- la puja mas alta posible en una ronda ----------
create or replace function sb_tope(r sb_rondas) returns int
language sql stable security definer set search_path = public as $$
  select greatest(r.reserva, least(100000, floor(r.precio * cs_ajuste_n('subasta_tope_x', 3))::int))
$$;

-- ---------- cerrar (si toca): cobra al ganador una vez y abre su caja ----------
create or replace function sb_cerrar(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare r sb_rondas; b record; bal int; gana_p uuid; gana_c int; g record; iid bigint; nombre text; n_dentro int; n_pujan int; uno boolean := false;
begin
  select * into r from sb_rondas where id = p_id for update;
  if not found or r.estado <> 'pujas' then return; end if;
  if jg_ahora() < r.cierra then
    -- antes de hora solo si en la mesa hay al menos 2 y todos han pujado
    select count(*) into n_dentro from sb_dentro d where d.ronda = p_id and not gm_oculto(d.player);
    select count(*) into n_pujan from sb_dentro d where d.ronda = p_id and not gm_oculto(d.player)
      and exists (select 1 from sb_pujas p where p.ronda = p_id and p.player = d.player);
    if n_dentro < 2 or n_pujan < n_dentro then return; end if;
  end if;
  -- de la mas alta a la mas baja; empate: la que llego antes. Primero se mira el saldo sin candado (los que no llegan quedan fuera
  -- sin tocar a nadie); al que llega se le pone el MISMO candado que todo lo que gasta (jg_cobrar, cs_open...) y se vuelve a mirar.
  -- Nunca se espera por un segundo candado de jugador teniendo ya otro (si el primero fallo justo entre medias, el siguiente solo se
  -- intenta sin esperar; si esta ocupado, no se cierra ahora y se vuelve a intentar en la siguiente mirada): sin interbloqueos.
  update sb_pujas set sin_saldo = false where ronda = p_id and sin_saldo;      -- por si un intento anterior no llego a cerrar
  for b in select p.player, p.cantidad from sb_pujas p where p.ronda = p_id order by p.cantidad desc, p.creada, p.player loop
    select coalesce(sum(amount), 0) into bal from ledger where player = b.player;
    if b.cantidad > bal or gm_oculto(b.player) then
      update sb_pujas set sin_saldo = true where ronda = p_id and player = b.player;
      continue;
    end if;
    if not uno then perform pg_advisory_xact_lock(hashtext(b.player::text)); uno := true;
    elsif not pg_try_advisory_xact_lock(hashtext(b.player::text)) then return;
    end if;
    select coalesce(sum(amount), 0) into bal from ledger where player = b.player;
    if b.cantidad <= bal then gana_p := b.player; gana_c := b.cantidad; exit; end if;
    update sb_pujas set sin_saldo = true where ronda = p_id and player = b.player;
  end loop;
  if gana_p is null then
    update sb_rondas set estado = 'desierta', cerrada = jg_ahora() where id = p_id;
  else
    select c.name into nombre from cs_cases c where c.id = r.caja;
    insert into ledger(player, amount, kind, note) values (gana_p, -gana_c, 'subasta', 'Subasta #' || p_id || ': ' || nombre);
    select * into g from cs_tirada(r.caja);                     -- la misma apertura que cs_open (probabilidades y tickets)
    insert into cs_inv(player, item_id, wear, fl, st, value, case_id, opened_by, bonus)
      values (gana_p, g.o_item, g.o_wear, g.o_fl, g.o_st, g.o_value, r.caja, gana_p, g.o_bonus) returning id into iid;
    update sb_rondas set estado = 'hecha', ganador = gana_p, pago = gana_c, inv_id = iid, cerrada = jg_ahora() where id = p_id;
  end if;
  perform jg_late('subasta');
  perform bump();
end $$;

-- ---------- una ronda para la app: mientras dura, ni una cantidad que no sea la tuya ----------
create or replace function sb_ronda_j(r sb_rondas, me uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('id', r.id, 'caja', r.caja, 'nombre', c.name, 'imagen', c.image, 'cat', c.cat, 'creador', r.creador,
      'creada', r.creada, 'cierra', r.cierra, 'precio', r.precio, 'tienda', c.price, 'reserva', r.reserva, 'tope', sb_tope(r),
      'estado', r.estado, 'cerrada', r.cerrada,
      'dentro', (select coalesce(jsonb_agg(jsonb_build_object('player', d.player,
                   'pujo', exists (select 1 from sb_pujas p where p.ronda = r.id and p.player = d.player)) order by d.entro, d.player), '[]'::jsonb)
                 from sb_dentro d where d.ronda = r.id and not gm_oculto(d.player)),
      'mia', (select jsonb_build_object('cantidad', p.cantidad, 'creada', p.creada) from sb_pujas p where p.ronda = r.id and p.player = me))
    || case when r.estado = 'pujas' then '{}'::jsonb else jsonb_build_object(
      'ganador', r.ganador, 'pago', r.pago,
      'pujas', (select coalesce(jsonb_agg(jsonb_build_object('player', p.player, 'cantidad', p.cantidad, 'creada', p.creada, 'sin_saldo', p.sin_saldo)
                  order by p.cantidad desc, p.creada, p.player), '[]'::jsonb) from sb_pujas p where p.ronda = r.id and not gm_oculto(p.player)),
      'item', (select cs_inv_j(i) from cs_inv i where i.id = r.inv_id)) end
  from cs_cases c where c.id = r.caja
$$;

-- ---------- lo que pinta la app: la ronda de ahora (o la ultima) y las 8 anteriores ----------
create or replace function sb_estado() returns jsonb
language plpgsql volatile security definer set search_path = public as $$
declare me uuid := jg_yo(); r sb_rondas;
begin
  if not is_player() then raise exception 'Tienes que entrar primero'; end if;
  select * into r from sb_rondas where estado = 'pujas' order by id desc limit 1;
  if found and jg_ahora() >= r.cierra then perform sb_cerrar(r.id); end if;
  select * into r from sb_rondas order by id desc limit 1;
  return jsonb_build_object('now', jg_ahora(), 'ventana', cs_ajuste_n('subasta_segundos', 60)::int, 'saldo', jg_saldo(me),
    'ronda', case when r.id is null then null else sb_ronda_j(r, me) end,
    'historial', (select coalesce(jsonb_agg(sb_ronda_j(h, me) order by h.id desc), '[]'::jsonb) from sb_rondas h
                   where h.id in (select x.id from sb_rondas x where x.estado <> 'pujas' and x.id <> coalesce(r.id, 0)
                                    and not gm_oculto(x.creador) and not gm_oculto(x.ganador) order by x.id desc limit 8)));
end $$;

-- ---------- abrir una subasta ----------
create or replace function sb_crear(p_caja text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := jg_yo(); r sb_rondas; c cs_cases; seg int;
begin
  if not is_player() then raise exception 'Tienes que entrar primero'; end if;
  perform pg_advisory_xact_lock(hashtext('sb_rondas'));
  select * into r from sb_rondas where estado = 'pujas' order by id desc limit 1;
  if found then
    perform sb_cerrar(r.id);
    if (select x.estado from sb_rondas x where x.id = r.id) = 'pujas' then raise exception 'Ya hay una subasta en marcha: entra en esa'; end if;
  end if;
  if coalesce(p_caja, '') = '' then
    select * into c from cs_cases where active and cat <> 'cosmeticos' order by cs_rand() limit 1;
  else
    select * into c from cs_cases where id = p_caja and active and cat <> 'cosmeticos';
  end if;
  if c.id is null then raise exception 'Esa caja no se puede subastar'; end if;
  seg := greatest(15, least(300, cs_ajuste_n('subasta_segundos', 60)::int));
  insert into sb_rondas(caja, creador, cierra, precio, reserva)
    values (c.id, me, jg_ahora() + make_interval(secs => seg), c.price, sb_reserva(c.id)) returning * into r;
  insert into sb_dentro(ronda, player) values (r.id, me);
  insert into jg_feed(player, juego, stake) values (me, 'subasta', 0);    -- el aviso a los que tienen la app abierta
  perform jg_late('subasta');
  return sb_estado();
end $$;

-- ---------- sentarse en la mesa (sin pujar todavia) ----------
create or replace function sb_entrar(p_id bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := jg_yo(); r sb_rondas;
begin
  if not is_player() then raise exception 'Tienes que entrar primero'; end if;
  select * into r from sb_rondas where id = p_id for update;
  if not found then raise exception 'Esa subasta no existe'; end if;
  if r.estado <> 'pujas' or jg_ahora() >= r.cierra then raise exception 'Esa subasta ya ha cerrado'; end if;
  insert into sb_dentro(ronda, player) values (p_id, me) on conflict do nothing;
  perform jg_late('subasta');
  return sb_estado();
end $$;

-- ---------- levantarse de la mesa (y quitar la puja, si la hay) ----------
create or replace function sb_salir(p_id bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := jg_yo(); r sb_rondas;
begin
  if not is_player() then raise exception 'Tienes que entrar primero'; end if;
  select * into r from sb_rondas where id = p_id for update;
  if not found then raise exception 'Esa subasta no existe'; end if;
  if r.estado <> 'pujas' or jg_ahora() >= r.cierra then raise exception 'Esa subasta ya ha cerrado'; end if;
  delete from sb_pujas where ronda = p_id and player = me;
  delete from sb_dentro where ronda = p_id and player = me;
  perform jg_late('subasta');
  perform sb_cerrar(p_id);      -- si solo faltaba el, ya han pujado todos los que quedan
  return sb_estado();
end $$;

-- ---------- pujar (o cambiar la puja) ----------
create or replace function sb_pujar(p_id bigint, p_cantidad int) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := jg_yo(); r sb_rondas; bal int; tope int;
begin
  if not is_player() then raise exception 'Tienes que entrar primero'; end if;
  select * into r from sb_rondas where id = p_id for update;
  if not found then raise exception 'Esa subasta no existe'; end if;
  if r.estado <> 'pujas' or jg_ahora() >= r.cierra then raise exception 'Esa subasta ya ha cerrado'; end if;
  if p_cantidad is null or p_cantidad < r.reserva then raise exception 'La puja mínima es %', fmt_int(r.reserva); end if;
  tope := sb_tope(r);
  if p_cantidad > tope then raise exception 'La puja máxima es %', fmt_int(tope); end if;
  bal := jg_saldo(me);
  if p_cantidad > bal then raise exception 'No tienes saldo suficiente: te quedan %', fmt_int(bal); end if;
  insert into sb_dentro(ronda, player) values (p_id, me) on conflict do nothing;
  insert into sb_pujas(ronda, player, cantidad) values (p_id, me, p_cantidad)
    on conflict (ronda, player) do update
      set cantidad = excluded.cantidad,
          creada = case when sb_pujas.cantidad = excluded.cantidad then sb_pujas.creada else clock_timestamp() end,
          cambios = sb_pujas.cambios + case when sb_pujas.cantidad = excluded.cantidad then 0 else 1 end;
  perform jg_late('subasta');
  perform sb_cerrar(p_id);      -- si ya han pujado todos los de la mesa, se cierra ahora
  return sb_estado();
end $$;

-- ---------- retirar la puja (sigues en la mesa) ----------
create or replace function sb_retirar(p_id bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := jg_yo(); r sb_rondas;
begin
  if not is_player() then raise exception 'Tienes que entrar primero'; end if;
  select * into r from sb_rondas where id = p_id for update;
  if not found then raise exception 'Esa subasta no existe'; end if;
  if r.estado <> 'pujas' or jg_ahora() >= r.cierra then raise exception 'Esa subasta ya ha cerrado'; end if;
  delete from sb_pujas where ronda = p_id and player = me;
  perform jg_late('subasta');
  return sb_estado();
end $$;

-- ---------- quien puede llamar a que ----------
revoke all on function sb_reserva(text), sb_tope(sb_rondas), sb_cerrar(bigint), sb_ronda_j(sb_rondas, uuid) from public, anon, authenticated;
revoke all on function sb_estado(), sb_crear(text), sb_entrar(bigint), sb_salir(bigint), sb_pujar(bigint, int), sb_retirar(bigint) from public, anon;
grant execute on function sb_estado(), sb_crear(text), sb_entrar(bigint), sb_salir(bigint), sb_pujar(bigint, int), sb_retirar(bigint) to authenticated;

select gm_visibles_rehacer();
