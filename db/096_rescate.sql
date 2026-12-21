-- 096 (21-12). Segunda pasada anti trampas: el rescate con el dinero aparcado en un juego.
-- Va DESPUES de 095. Se puede ejecutar varias veces. Prueba: 096_prueba.sql (se deshace sola, acaba en "PRUEBA SUPERADA").
-- NO cambia saldos ni datos: solo redefine claim_rescue.
--
-- QUE PASABA: 094 miraba apuestas, combinadas, predicciones, retos y Minas, pero no los demas juegos. Se podia abrir un cara o cruz
-- con todo el saldo, pedir el rescate (saldo 0) y retirar el reto: el saldo entero de vuelta MAS 100, cada semana. Igual con una puja
-- que va ganando en un container, una mesa de Dudo, una batalla de cajas sin empezar, etc.
-- AHORA: con dinero puesto en cualquier juego sin resolver no hay rescate. Antes de mirar se cierran las rondas ya vencidas (jg_tick),
-- para que una ronda que nadie ha vuelto a abrir no deje el rescate bloqueado. Las piezas del inventario no cuentan (como hasta ahora).
create or replace function claim_rescue() returns int
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); amt int := coalesce((select (value #>> '{}')::int from settings where key = 'rescue_amount'), 100); minas boolean := false; v_mesa bigint;
begin
  if me is null or not is_player() then raise exception 'Tienes que entrar primero'; end if;
  perform jg_tick();                                    -- antes del candado: mismo orden que al apostar (ronda y despues jugador)
  for v_mesa in select m.id from dd_mesa m join dd_jugador j on j.mesa = m.id where j.player = me and m.estado = 'espera' and m.caduca <= jg_ahora() loop
    perform dd_tick(v_mesa, false);                     -- una mesa caducada DEVUELVE la entrada: se anula antes de mirar el saldo
  end loop;
  perform pg_advisory_xact_lock(hashtext(me::text));
  if (select coalesce(sum(amount), 0) from ledger where player = me) >= 10 then raise exception 'El rescate es solo si te quedas a cero'; end if;
  if to_regclass('public.jg_minas') is not null then        -- con SQL dinamico: sin la tabla, la consulta ni se prepara
    execute 'select exists (select 1 from jg_minas where player = $1 and estado = ''curso'')' into minas using me;
  end if;
  if minas or exists (select 1 from bets where player = me and status = 'open')
     or exists (select 1 from combos where player = me and status = 'open')
     or exists (select 1 from ex_pred where player = me and status = 'open')
     or exists (select 1 from challenges where status in ('pending', 'accepted') and (from_player = me or (to_player = me and status = 'accepted')))
     or exists (select 1 from jg_bj where player = me and estado = 'curso')
     or exists (select 1 from jg_moneda where creador = me and estado = 'abierto')
     or exists (select 1 from jg_crash_apuestas where player = me and estado = 'viva')
     or exists (select 1 from jg_ruleta_apuestas a join jg_ruleta r on r.id = a.ronda where a.player = me and r.estado <> 'pagada')
     or exists (select 1 from jg_carrera_apuestas a join jg_carrera r on r.id = a.ronda where a.player = me and r.estado <> 'pagada')
     or exists (select 1 from bjm_mano h join bjm_ronda r on r.id = h.ronda where h.player = me and r.estado <> 'fin')
     or exists (select 1 from dd_jugador j join dd_mesa m on m.id = j.mesa where j.player = me and not j.fuera and not j.devuelto
                and m.estado in ('espera', 'juego'))
     or exists (select 1 from cs_battle_seats s join cs_battles b on b.id = s.battle_id where s.player = me and b.status = 'open')
     or exists (select 1 from ct_rondas where lider = me and estado = 'pujas' and cierra > jg_ahora())
     or exists (select 1 from mk_jackpot_ent e join mk_jackpot k on k.id = e.jackpot_id where e.player = me and k.status = 'abierto')
     or exists (select 1 from mk_tratos where de = me and status = 'abierto' and da_vb > 0) then
    raise exception 'Tienes apuestas en juego: espera a que acaben';
  end if;
  insert into ledger(player, amount, kind, note, week) values (me, amt, 'rescate', 'Rescate', madrid_week())
  on conflict (player, week) where kind = 'rescate' do nothing;
  if not found then raise exception 'Ya has pedido el rescate esta semana'; end if;
  perform bump();
  return amt;
end $$;
-- (create or replace no toca los permisos: claim_rescue sigue para authenticated)
select bump();
