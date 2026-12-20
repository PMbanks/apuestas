-- 095 (20-12). El mantenimiento que ordeno PM, tambien en la base (revision de Codex, punto 7). PM: "cerrarlas".
-- Mercado (30-10), cajas de Cosmeticos (30-10) y Dudo (11-12) estan cerrados en la app, pero sus funciones seguian abiertas en la base:
-- con una llamada a mano se podia vender, comprar, hacer tratos, contratos, entrar al jackpot, abrir mesas de Dudo o cajas de Cosmeticos.
-- Ahora la base dice que no a todo lo NUEVO, y deja como estaba todo lo que DEVUELVE o CIERRA lo pendiente:
--   * Mercado: no se puede poner a la venta, comprar, proponer ni aceptar un trato, hacer un contrato ni entrar al jackpot.
--     Si se puede retirar una venta, cancelar o rechazar un trato, salir del jackpot, y el jackpot pendiente se sortea o se devuelve solo.
--   * Dudo: no se puede abrir ni unirse a una mesa. Las mesas que haya siguen su curso: cancelar, salir, jugar y anularse solas a los
--     10 minutos devolviendo la entrada.
--   * Cosmeticos: no se abren sus cajas (ni compradas ni las que ya tengas: se quedan guardadas) ni se crean batallas con ellas. Una batalla
--     ya abierta sigue: se puede unir, cancelar y se resuelve.
-- Va DESPUES de 094. Se puede ejecutar varias veces. Prueba: 095_prueba.sql (se deshace sola, acaba en "PRUEBA SUPERADA").
-- NO cambia saldos, piezas, mesas ni nada guardado: un ajuste nuevo, disparadores y dos funciones de abrir cajas con una comprobacion mas.
--
-- REABRIR una parte cuando PM lo diga (y quitar el MANT de la app, que va aparte):
--   update settings set value = value || '{"mercado": false}' where key = 'mantenimiento';     -- o "dudo", o "cosmeticos"
insert into settings(key, value) values ('mantenimiento', '{"mercado": true, "dudo": true, "cosmeticos": true}') on conflict (key) do nothing;

create or replace function gm_mant(p text) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select (value ->> p)::boolean from settings where key = 'mantenimiento'), false)
$$;

-- disparador comun: tg_argv = (parte, nombre para el aviso, estado nuevo que se cierra en un UPDATE)
create or replace function gm_trg_mant() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not gm_mant(tg_argv[0]) then return new; end if;
  if tg_op = 'UPDATE' then
    -- en un cambio de estado solo se para el que cierra la operacion (comprar, aceptar); retirar, cancelar y rechazar siguen
    if tg_argv[2] is null or not (new.status is distinct from old.status and new.status = tg_argv[2]) then return new; end if;
  end if;
  raise exception '% está en mantenimiento', tg_argv[1];
end $$;

create or replace function gm_trg_mant_batalla() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if gm_mant('cosmeticos') and exists (select 1 from cs_cases where id = any(new.cases) and cat = 'cosmeticos') then
    raise exception 'Las cajas de Cosméticos están en mantenimiento';
  end if;
  return new;
end $$;

drop trigger if exists gm_mant on mk_ventas;
create trigger gm_mant before insert on mk_ventas for each row execute function gm_trg_mant('mercado', 'El Mercado');
drop trigger if exists gm_mant_cierra on mk_ventas;
create trigger gm_mant_cierra before update of status on mk_ventas for each row execute function gm_trg_mant('mercado', 'El Mercado', 'vendida');
drop trigger if exists gm_mant on mk_tratos;
create trigger gm_mant before insert on mk_tratos for each row execute function gm_trg_mant('mercado', 'El Mercado');
drop trigger if exists gm_mant_cierra on mk_tratos;
create trigger gm_mant_cierra before update of status on mk_tratos for each row execute function gm_trg_mant('mercado', 'El Mercado', 'aceptado');
drop trigger if exists gm_mant on mk_contratos;
create trigger gm_mant before insert on mk_contratos for each row execute function gm_trg_mant('mercado', 'El Mercado');
drop trigger if exists gm_mant on mk_jackpot_ent;
create trigger gm_mant before insert on mk_jackpot_ent for each row execute function gm_trg_mant('mercado', 'El Mercado');
drop trigger if exists gm_mant on dd_mesa;
create trigger gm_mant before insert on dd_mesa for each row execute function gm_trg_mant('dudo', 'Dudo');
drop trigger if exists gm_mant on dd_jugador;
create trigger gm_mant before insert on dd_jugador for each row execute function gm_trg_mant('dudo', 'Dudo');
drop trigger if exists gm_mant on cs_battles;
create trigger gm_mant before insert on cs_battles for each row execute function gm_trg_mant_batalla();

-- abrir cajas (la de 081) sin las de Cosmeticos
create or replace function cs_open(p_case text, p_n int default 1) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); caja cs_cases; bal int; precio int; g record; iid bigint; res jsonb := '[]'::jsonb;
begin
  if me is null or not is_player() then raise exception 'Tienes que entrar primero'; end if;
  if p_n is null or p_n < 1 or p_n > 5 then raise exception 'Se abren de 1 a 5 cajas a la vez'; end if;
  select * into caja from cs_cases where id = p_case and active;
  if not found then raise exception 'Esa caja no existe'; end if;
  if caja.cat = 'cosmeticos' and gm_mant('cosmeticos') then raise exception 'Las cajas de Cosméticos están en mantenimiento'; end if;   -- 095
  perform pay_week();
  perform pg_advisory_xact_lock(hashtext(me::text));      -- lo mismo que al apostar: dos gastos a la vez no se pisan
  select coalesce(sum(amount), 0) into bal from ledger where player = me;
  precio := caja.price * p_n;
  if precio > bal then raise exception 'No tienes saldo suficiente: te quedan %', fmt_int(bal); end if;
  insert into ledger(player, amount, kind, note)
    values (me, -precio, 'caja', caja.name || case when p_n > 1 then ' × ' || p_n else '' end);
  for k in 1..p_n loop
    select * into g from cs_tirada(p_case);
    insert into cs_inv(player, item_id, wear, fl, st, value, case_id, opened_by, bonus)
      values (me, g.o_item, g.o_wear, g.o_fl, g.o_st, g.o_value, p_case, me, g.o_bonus) returning id into iid;
    res := res || jsonb_build_array((select cs_inv_j(i) from cs_inv i where i.id = iid));
  end loop;
  perform bump();
  return jsonb_build_object('items', res, 'saldo', bal - precio);
end $$;
-- abrir una caja que ya es tuya (la de 081) sin las de Cosmeticos
create or replace function cs_open_owned(p_id bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); o cs_owned; g record; iid bigint;
begin
  if me is null or not is_player() then raise exception 'Tienes que entrar primero'; end if;
  select * into o from cs_owned where id = p_id and player = me for update;
  if o.id is null then raise exception 'Esa caja no es tuya'; end if;
  if o.status <> 'own' then raise exception 'Esa caja ya está abierta'; end if;
  if gm_mant('cosmeticos') and exists (select 1 from cs_cases where id = o.case_id and cat = 'cosmeticos') then
    raise exception 'Las cajas de Cosméticos están en mantenimiento: la tuya se queda guardada';   -- 095
  end if;
  update cs_owned set status = 'used', used_at = now() where id = p_id;
  select * into g from cs_tirada(o.case_id);
  insert into cs_inv(player, item_id, wear, fl, st, value, case_id, opened_by, bonus)
    values (me, g.o_item, g.o_wear, g.o_fl, g.o_st, g.o_value, o.case_id, me, g.o_bonus) returning id into iid;
  perform bump();
  return jsonb_build_object('items', jsonb_build_array((select cs_inv_j(i) from cs_inv i where i.id = iid)), 'caja', o.case_id);
end $$;
revoke all on function gm_mant(text), gm_trg_mant(), gm_trg_mant_batalla() from public;
do $$ begin
  execute 'revoke all on function gm_mant(text), gm_trg_mant(), gm_trg_mant_batalla() from anon, authenticated';
exception when others then null;
end $$;
-- (create or replace no toca los permisos: cs_open y cs_open_owned siguen para authenticated)
select bump();
