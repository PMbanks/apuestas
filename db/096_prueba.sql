-- Prueba de db/096_rescate.sql, para el editor SQL de Supabase (va despues de 096). Con dos jugadores de verdad que no esten fuera.
-- Comprueba que con el saldo aparcado en un cara o cruz o en un trato no hay rescate y que, a cero y sin nada en juego, si lo hay.
-- Al final lanza un error A PROPOSITO para que se deshaga todo: "PRUEBA SUPERADA".
do $$
declare
  yo uuid := (select id from players where not excluido order by created_at, id limit 1);
  otro uuid := (select id from players where not excluido order by created_at, id offset 1 limit 1);
  reto bigint; mio int;
begin
  if otro is null then raise exception 'FALLO: hacen falta dos jugadores'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', yo::text, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', yo::text, true);
  -- nada en juego de antes (se deshace todo al final)
  update bets set status = 'void' where player = yo and status = 'open';
  update combos set status = 'void' where player = yo and status = 'open';
  update ex_pred set status = 'void' where player = yo and status = 'open';
  update challenges set status = 'void' where status in ('pending', 'accepted') and (from_player = yo or to_player = yo);
  update jg_minas set estado = 'perdida' where player = yo and estado = 'curso';
  update jg_bj set estado = 'fin' where player = yo and estado = 'curso';
  update jg_moneda set estado = 'cancelado' where creador = yo and estado = 'abierto';
  update jg_crash_apuestas set estado = 'perdida' where player = yo and estado = 'viva';
  delete from jg_ruleta_apuestas where player = yo and ronda in (select id from jg_ruleta where estado <> 'pagada');
  delete from jg_carrera_apuestas where player = yo and ronda in (select id from jg_carrera where estado <> 'pagada');
  delete from bjm_mano where player = yo;
  update dd_jugador set fuera = true where player = yo;
  delete from cs_battle_seats where player = yo and battle_id in (select id from cs_battles where status = 'open');
  update ct_rondas set estado = 'desierto' where lider = yo and estado = 'pujas';
  delete from mk_jackpot_ent where player = yo and jackpot_id in (select id from mk_jackpot where status = 'abierto');
  update mk_tratos set status = 'cancelado' where de = yo and status = 'abierto';
  delete from ledger where player = yo and kind = 'rescate' and week = madrid_week();
  mio := (select coalesce(sum(amount), 0) from ledger where player = yo);
  insert into ledger(player, amount, kind, note) values (yo, 500 - mio, 'ajuste', 'prueba 096');

  reto := (moneda_crear(500, otro, 'cara') ->> 'id')::bigint;
  begin perform claim_rescue(); raise exception 'FALLO: rescate con el saldo en un cara o cruz';
  exception when others then if sqlerrm not like '%en juego%' then raise exception 'FALLO: cara o cruz: %', sqlerrm; end if; end;
  perform moneda_cancelar(reto);

  update settings set value = '{"mercado": false, "dudo": false, "cosmeticos": false}' where key = 'mantenimiento';
  insert into mk_tratos(de, para, da_vb) values (yo, otro, 500);
  insert into ledger(player, amount, kind, note) values (yo, -500, 'trato', 'prueba 096');
  begin perform claim_rescue(); raise exception 'FALLO: rescate con el saldo en un trato';
  exception when others then if sqlerrm not like '%en juego%' then raise exception 'FALLO: trato: %', sqlerrm; end if; end;
  update mk_tratos set status = 'cancelado' where de = yo and status = 'abierto';

  if claim_rescue() <> coalesce((select (value #>> '{}')::int from settings where key = 'rescue_amount'), 100) then raise exception 'FALLO: a cero y sin nada en juego no hay rescate'; end if;
  raise exception 'PRUEBA SUPERADA: con dinero puesto en un juego no hay rescate; a cero y sin nada en juego, si';
end $$;
