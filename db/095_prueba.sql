-- Prueba de db/095_mantenimiento.sql, para el editor SQL de Supabase (va despues de 095). Con dos jugadores de verdad que no esten fuera.
-- Comprueba, con el mantenimiento puesto: Mercado (vender, comprar, proponer y aceptar tratos, jackpot), Dudo (abrir y unirse) y cajas de
-- Cosmeticos (abrir compradas o propias, crear batallas) dicen que no; y que lo pendiente se cierra y devuelve: retirar una venta, cancelar un
-- trato, cancelar una mesa de Dudo (devuelve la entrada). Lo pendiente se crea en la prueba con el mantenimiento quitado un momento.
-- Al final lanza un error A PROPOSITO para que se deshaga todo: "PRUEBA SUPERADA".
do $$
declare
  yo uuid := (select id from players where not excluido order by created_at, id limit 1);
  otro uuid := (select id from players where not excluido order by created_at, id offset 1 limit 1);
  item text := (select i.id from cs_items i join cs_case_items ci on ci.item_id = i.id join cs_cases c on c.id = ci.case_id where c.cat = 'skins' limit 1);
  cosm text := (select id from cs_cases where cat = 'cosmeticos' and active order by id limit 1);
  inv bigint; venta bigint; trato bigint; mesa bigint; b0 int; b1 int; n int;
begin
  if otro is null then raise exception 'FALLO: hacen falta dos jugadores'; end if;
  if item is null then raise exception 'FALLO: no encuentro ninguna skin para la prueba'; end if;
  if not (gm_mant('mercado') and gm_mant('dudo') and gm_mant('cosmeticos')) then raise exception 'FALLO: el mantenimiento no esta puesto en settings'; end if;
  if has_function_privilege('authenticated', 'gm_mant(text)', 'execute') then raise exception 'FALLO: la app puede llamar a gm_mant'; end if;
  insert into ledger(player, amount, kind, note) values (yo, 50000, 'ajuste', 'prueba 095'), (otro, 50000, 'ajuste', 'prueba 095');
  insert into cs_inv(player, item_id, value, opened_by) values (yo, item, 100, yo) returning id into inv;

  -- lo pendiente, creado con el mantenimiento quitado un momento
  update settings set value = '{"mercado": false, "dudo": false, "cosmeticos": false}' where key = 'mantenimiento';
  perform set_config('request.jwt.claims', json_build_object('sub', yo::text, 'role', 'authenticated')::text, true);
  venta := (mk_vender(inv, 500) ->> 'id')::bigint;
  trato := (mk_trato_crear(otro, '{}'::bigint[], 50, '{}'::bigint[], 0, 'prueba 095') ->> 'id')::bigint;
  perform dd_crear(200, 4);
  select id into mesa from dd_mesa where creador = yo and estado = 'espera' order by id desc limit 1;
  if venta is null or trato is null or mesa is null then raise exception 'FALLO: no se pudo preparar lo pendiente'; end if;
  update settings set value = '{"mercado": true, "dudo": true, "cosmeticos": true}' where key = 'mantenimiento';

  -- lo nuevo: no
  begin perform mk_trato_crear(otro, '{}'::bigint[], 10, '{}'::bigint[], 0, 'x'); raise exception 'FALLO: se propone un trato';
  exception when others then if sqlerrm not like '%mantenimiento%' then raise exception 'FALLO: trato nuevo: %', sqlerrm; end if; end;
  begin perform mk_jackpot_entrar(50, '{}'::bigint[]); raise exception 'FALLO: se entra al jackpot';
  exception when others then if sqlerrm not like '%mantenimiento%' then raise exception 'FALLO: jackpot: %', sqlerrm; end if; end;
  begin perform dd_crear(200, 4); raise exception 'FALLO: se abre una mesa de Dudo';
  exception when others then if sqlerrm not like '%mantenimiento%' and sqlerrm not like '%mesa%' then raise exception 'FALLO: mesa nueva: %', sqlerrm; end if; end;
  if cosm is not null then
    begin perform cs_open(cosm, 1); raise exception 'FALLO: se abre una caja de Cosmeticos';
    exception when others then if sqlerrm not like '%mantenimiento%' then raise exception 'FALLO: caja de Cosmeticos: %', sqlerrm; end if; end;
    begin perform cs_battle_create('1v1', array[cosm]); raise exception 'FALLO: batalla con caja de Cosmeticos';
    exception when others then if sqlerrm not like '%mantenimiento%' then raise exception 'FALLO: batalla: %', sqlerrm; end if; end;
    insert into cs_owned(player, case_id, source) values (yo, cosm, 'prueba') returning id into n;
    begin perform cs_open_owned(n); raise exception 'FALLO: se abre una caja de Cosmeticos propia';
    exception when others then if sqlerrm not like '%mantenimiento%' then raise exception 'FALLO: caja propia: %', sqlerrm; end if; end;
    if (select status from cs_owned where id = n) <> 'own' then raise exception 'FALLO: la caja propia no se queda guardada'; end if;
  end if;
  perform set_config('request.jwt.claims', json_build_object('sub', otro::text, 'role', 'authenticated')::text, true);
  begin perform mk_comprar(venta); raise exception 'FALLO: se compra en el Mercado';
  exception when others then if sqlerrm not like '%mantenimiento%' then raise exception 'FALLO: comprar: %', sqlerrm; end if; end;
  begin perform mk_trato_aceptar(trato); raise exception 'FALLO: se acepta un trato';
  exception when others then if sqlerrm not like '%mantenimiento%' then raise exception 'FALLO: aceptar: %', sqlerrm; end if; end;
  begin perform dd_unirse(mesa); raise exception 'FALLO: se une a una mesa de Dudo';
  exception when others then if sqlerrm not like '%mantenimiento%' then raise exception 'FALLO: unirse: %', sqlerrm; end if; end;
  begin perform mk_vender(inv, 100); raise exception 'FALLO: se vende';
  exception when others then if sqlerrm like 'FALLO%' then raise; end if; end;

  -- lo pendiente: se cierra y devuelve
  perform set_config('request.jwt.claims', json_build_object('sub', yo::text, 'role', 'authenticated')::text, true);
  perform mk_retirar(venta);
  if (select status from mk_ventas where id = venta) <> 'retirada' or (select status from cs_inv where id = inv) <> 'own' then raise exception 'FALLO: no se puede retirar la venta'; end if;
  b0 := (select coalesce(sum(amount), 0) from ledger where player = yo);
  perform mk_trato_cancelar(trato);
  if (select status from mk_tratos where id = trato) <> 'cancelado' then raise exception 'FALLO: no se puede cancelar el trato'; end if;
  perform dd_cancelar(mesa);
  b1 := (select coalesce(sum(amount), 0) from ledger where player = yo);
  if (select estado from dd_mesa where id = mesa) <> 'anulada' then raise exception 'FALLO: no se puede cancelar la mesa de Dudo'; end if;
  if b1 - b0 <> 250 then raise exception 'FALLO: al cancelar trato y mesa se devuelven % (y son 50 + 200)', b1 - b0; end if;
  -- una caja normal se sigue abriendo
  perform cs_open((select c.id from cs_cases c where c.cat = 'skins' and c.active order by c.price limit 1), 1);

  raise exception 'PRUEBA SUPERADA: con el mantenimiento, Mercado, Dudo y cajas de Cosmeticos no admiten nada nuevo; retirar, cancelar y devolver siguen funcionando; las cajas normales se abren';
end $$;
