-- 104 (22-12). Cierra las trampas de la auditoria del 22-12 y los retos dejan de crear monedas. PM: si a las dos cosas.
-- Va DESPUES de 103. Se puede ejecutar varias veces. Prueba: 104_prueba.sql (se deshace sola, acaba en "PRUEBA SUPERADA").
-- NO cambia apuestas, combinadas, predicciones, retos ni saldos que ya existan: lo de antes lleva r104 vacio y se paga, se cancela y
-- se vende como cuando se hizo; los retos abiertos (v2 = true) terminan con las condiciones con las que se aceptaron.
--  1) VENDER O CANCELAR SIN RIESGO. Antes de empezar se podia cancelar gratis si la cuota subia y vender con ganancia si bajaba: esperar
--     no costaba nada. Ahora se cancela gratis solo en los 5 minutos de despues de apostar y con la cuota igual; despues se vende por lo
--     que vale (un 5 % menos) y nunca por mas de lo apostado. Las combinadas igual (antes no se podian vender sin empezar).
--  2) LA CUOTA QUE FALTA Y VUELVE. Si DraftKings, o el dato con el que se calcula la cuota, desaparece un rato, se queda la que habia.
--     El sincronizador marca con odds_flojas = true las filas calculadas sin datos (no se guarda en la tabla).
--  3) BLACKJACK. Con las cartas repartidas, dejar la mesa 5 minutos devolvia la apuesta. Ahora la mano se planta y se juega.
--  4) REDONDEO. Lo que se cobra va hacia abajo. Con apuestas de 1 el redondeo pagaba 2 a cuota 1,50 y dejaba cubrir todos los resultados
--     con ganancia (la regla de 103 no lo veia).
--  5) RETOS (cambia la norma del 02-11). El ganador cobra lo que puso el y lo que puso el rival, nada de la banca. Sin rival antes de
--     empezar, o si nadie acierta, se devuelve todo. Es el camino v2 = false, que ya existia (066 y 102).
-- Pruebas de antes que comprueban la norma vieja y con 104 cargada ya no pasan enteras: 036, 037, 039, 052, 054, 066 y 067.

-- las rondas de blackjack que ya estaban abandonadas se cierran con la regla de antes
select bjm_tick();

-- ---------- lo nuevo lleva r104 = true; lo que ya existe se queda vacio ----------
alter table bets add column if not exists r104 boolean;
alter table combos add column if not exists r104 boolean;
alter table ex_pred add column if not exists r104 boolean;
alter table bets alter column r104 set default true;
alter table combos alter column r104 set default true;
alter table ex_pred alter column r104 set default true;

create or replace function paga_redonda(x numeric, nueva boolean) returns int
language sql immutable as $$ select case when nueva then floor(x) else round(x) end::int $$;

-- cancelar devolviendo todo: lo de antes, hasta que empiece; lo nuevo, 5 minutos y con la misma cuota
create or replace function apuesta_gratis(b bets, m matches) returns boolean
language plpgsql stable security definer set search_path = public as $$
declare cur numeric;
begin
  if b.status <> 'open' or m.status <> 'scheduled' or m.starts_at <= clock_timestamp() then return false; end if;
  if b.r104 is not true then return true; end if;
  if b.live or b.created_at <= clock_timestamp() - interval '5 minutes' then return false; end if;
  cur := mk_cuota(m, b.pick);
  if b.boost is not null then cur := round(cur * (100 + b.boost) / 100.0, 2); end if;
  return coalesce(cur = b.odds, false);
end $$;

create or replace function combo_gratis(c combos) returns boolean
language plpgsql stable security definer set search_path = public as $$
begin
  if c.status <> 'open' or exists (select 1 from combo_legs l join matches m on m.id = l.match_id
       where l.combo_id = c.id and (m.status <> 'scheduled' or m.starts_at <= clock_timestamp())) then return false; end if;
  if c.r104 is not true then return true; end if;
  return c.created_at > clock_timestamp() - interval '5 minutes'
    and not exists (select 1 from combo_legs l join matches m on m.id = l.match_id
                     where l.combo_id = c.id and mk_cuota(m, l.pick) is distinct from l.odds);
end $$;
revoke all on function paga_redonda(numeric, boolean), apuesta_gratis(bets, matches), combo_gratis(combos) from public;
do $$ begin
  execute 'revoke all on function paga_redonda(numeric, boolean), apuesta_gratis(bets, matches), combo_gratis(combos) from anon, authenticated';
exception when others then null;
end $$;

-- ---------- 1) cancelar (de 003 y 029) ----------
create or replace function cancel_bet(p_bet bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); b bets; m matches;
begin
  if me is null or not is_player() then raise exception 'Tienes que entrar primero'; end if;
  perform pg_advisory_xact_lock(hashtext(me::text));
  select * into b from bets where id = p_bet;
  if not found or b.player <> me then raise exception 'Esa apuesta no es tuya'; end if;
  select * into m from matches where id = b.match_id for share;          -- mismo orden que cash_out: jugador, partido, apuesta
  select * into b from bets where id = p_bet for update;
  if b.status <> 'open' then raise exception 'Esa apuesta ya está cerrada'; end if;
  if m.status <> 'scheduled' or m.starts_at <= clock_timestamp() then raise exception 'El partido ya ha empezado: no se puede cancelar'; end if;
  if not apuesta_gratis(b, m) then raise exception 'Ya no se puede cancelar gratis: solo en los 5 minutos después de apostar y si la cuota no ha cambiado'; end if;
  update bets set status = 'void', payout = b.stake, settled_at = now() where id = b.id;
  insert into ledger(player, amount, kind, note, bet_id)
    values (me, b.stake, 'devolucion', 'Cancelada: ' || pick_name(m, b.pick) || ' ' || fmt_odds(b.odds), b.id);
  perform bump();
  return jsonb_build_object('devuelto', b.stake, 'saldo', (select coalesce(sum(amount), 0) from ledger where player = me));
end $$;

create or replace function cancel_combo(p_id bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); c combos;
begin
  if me is null or not is_player() then raise exception 'Tienes que entrar primero'; end if;
  perform pg_advisory_xact_lock(hashtext(me::text));
  select * into c from combos where id = p_id;
  if not found or c.player <> me then raise exception 'Esa combinada no es tuya'; end if;
  perform 1 from matches where id in (select match_id from combo_legs where combo_id = p_id) order by id for share;
  select * into c from combos where id = p_id for update;
  if c.status <> 'open' then raise exception 'Esa combinada ya está cerrada'; end if;
  if exists (select 1 from combo_legs l join matches m on m.id = l.match_id
             where l.combo_id = p_id and (m.status <> 'scheduled' or m.starts_at <= clock_timestamp())) then
    raise exception 'Ya ha empezado uno de sus partidos: no se puede cancelar';
  end if;
  if not combo_gratis(c) then raise exception 'Ya no se puede cancelar gratis: solo en los 5 minutos después de apostar y si la cuota no ha cambiado'; end if;
  update combos set status = 'void', payout = c.stake, settled_at = now() where id = p_id;
  insert into ledger(player, amount, kind, note) values (me, c.stake, 'devolucion', 'Combinada cancelada');
  perform bump();
  return jsonb_build_object('devuelto', c.stake, 'saldo', (select coalesce(sum(amount), 0) from ledger where player = me));
end $$;

-- ---------- 1 y 4) lo que vale una apuesta (de 099) ----------
create or replace function ex_cash_value(b bets, m matches) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  win int := paga_redonda(b.stake * b.odds, b.r104); cur numeric; v numeric; lv ex_live; p numeric; sh numeric; p0 numeric; pm numeric; pr numeric; q numeric;
  bo int; need int; a int; c int; mins numeric; rem numeric; pw numeric; lam numeric; nuevo boolean := b.pick not in ('1', 'X', '2'); k int; w text;
begin
  if b.status <> 'open' then return jsonb_build_object('ok', false, 'why', 'La apuesta ya está cerrada'); end if;
  if b.boost is not null then return jsonb_build_object('ok', false, 'why', 'Las apuestas con cuota mejorada no admiten cash out'); end if;
  if m.status = 'scheduled' and m.starts_at > now() then
    cur := mk_cuota(m, b.pick);
    if cur is null or cur <= 1 then return jsonb_build_object('ok', false, 'why', 'Ahora no hay cuota para ese resultado'); end if;
    v := b.stake * b.odds / cur * 0.95;
    if b.r104 then                                                                    -- 104: vender antes de empezar nunca da mas de lo apostado
      v := least(b.stake, floor(v));
      if v < 1 then return jsonb_build_object('ok', false, 'mode', 'pre', 'why', 'Ahora vale menos de 1 moneda'); end if;
      return jsonb_build_object('ok', true, 'mode', 'pre', 'win', win, 'value', v::int);
    end if;
    return jsonb_build_object('ok', true, 'mode', 'pre', 'win', win, 'value', least(win, greatest(1, round(v)))::int);
  end if;
  if m.status <> 'live' then return jsonb_build_object('ok', false, 'why', 'El partido no está en juego'); end if;
  if m.sport = 'c' then return jsonb_build_object('ok', false, 'why', 'En CS2 no se cancela en directo'); end if;   -- 099
  if m.sport = 'u' then return jsonb_build_object('ok', false, 'why', 'La UFC no tiene cash out en directo'); end if;
  if m.sport = 'r' then return jsonb_build_object('ok', false, 'why', 'La Fórmula 1 no tiene cash out en directo'); end if;
  if nuevo and not mk_encaja(m, b.pick) then return jsonb_build_object('ok', false, 'why', 'Ahora no se puede retirar'); end if;
  select * into lv from ex_live where match_id = m.id;
  if not found or lv.at < now() - interval '3 minutes' then return jsonb_build_object('ok', false, 'why', 'Sin datos frescos del directo'); end if;
  if m.sport = 'b' then
    -- NBA (039): marcador, cuarto y reloj; los jugadores con lo que llevan
    if b.pick = 'X' then return jsonb_build_object('ok', false, 'why', 'Ahora no se puede retirar'); end if;
    if lv.data->>'k' is distinct from 'b' then return jsonb_build_object('ok', false, 'why', 'Sin datos frescos del directo'); end if;
    p := mk_nba_p(m, b.pick, lv.data);
    if p is null then return jsonb_build_object('ok', false, 'why', case when b.pick ~ '^J' then 'Ese jugador aún no ha salido a pista' else 'Sin datos frescos del directo' end); end if;
  elsif m.sport = 'f' then
    if lv.data->>'k' <> 'f' or lv.data->>'min' is null or lv.data->>'hs' is null or lv.data->>'as' is null then return jsonb_build_object('ok', false, 'why', 'Sin datos frescos del directo'); end if;
    if coalesce((lv.data->>'per')::int, 1) > 2 then return jsonb_build_object('ok', false, 'why', 'Prórroga: sin cash out'); end if;
    mins := (lv.data->>'min')::numeric;
    rem := case when mins >= 90 then 2 else 92 - mins end;
    sh := case when m.odds_1 > 1 and m.odds_2 > 1 then least(0.75, greatest(0.25, (1 / m.odds_1) / ((1 / m.odds_1) + (1 / m.odds_2)))) else 0.5 end;
    if nuevo then
      lam := mk_lambda(m) * greatest(rem, 0.5) / 90.0;
      p := mk_fut_p(b.pick, (lv.data->>'hs')::int, (lv.data->>'as')::int, lam * sh, lam * (1 - sh));
    else
      p := ex_fut_prob(b.pick, (lv.data->>'hs')::int - (lv.data->>'as')::int, rem, sh);
    end if;
  else
    if lv.data->>'k' <> 's' or lv.data->>'a' is null or lv.data->>'b' is null or b.pick = 'X' then return jsonb_build_object('ok', false, 'why', 'Sin datos frescos del directo'); end if;
    bo := coalesce(nullif((lv.data->>'bo')::int, 0), m.bo, 3); if bo not in (1, 3, 5, 7) then bo := 3; end if;
    if nuevo and bo <> m.bo then return jsonb_build_object('ok', false, 'why', 'Ahora no se puede retirar'); end if;
    need := (bo + 1) / 2; a := (lv.data->>'a')::int; c := (lv.data->>'b')::int;
    p0 := case when m.odds_1 > 1 and m.odds_2 > 1 then (1 / m.odds_1) / ((1 / m.odds_1) + (1 / m.odds_2)) else 0.5 end;
    pm := ex_map_p(least(0.97, greatest(0.03, p0)), bo);
    if a >= need or c >= need then return jsonb_build_object('ok', false, 'why', 'La serie está decidida: espera al pago'); end if;
    if lv.data->>'ra' is not null and lv.data->>'rb' is not null then
      pr := 0.5 + (pm - 0.5) * 0.35;
      q := ex_round_win((lv.data->>'ra')::int, (lv.data->>'rb')::int, pr, pm);
    else q := pm; end if;
    if nuevo and left(b.pick, 1) = 'W' then
      -- mapa suelto (037): ya jugado, ganado o perdido; el que se juega, por q; uno de despues, por pm (y lo que se devolveria)
      k := substr(b.pick, 2, 1)::int;
      if k <= a + c then
        w := mk_mapa_w(m, k);
        if w is null then return jsonb_build_object('ok', false, 'why', 'Ahora no se puede retirar'); end if;
        p := case when w = substr(b.pick, 4, 1) then 1 else 0 end;
      elsif k = a + c + 1 then
        p := case substr(b.pick, 4, 1) when '1' then q else 1 - q end;
      else
        p := q * mk_mapa_p(b.pick, a + 1, c, need, pm, b.odds) + (1 - q) * mk_mapa_p(b.pick, a, c + 1, need, pm, b.odds);
      end if;
    elsif nuevo then
      p := q * mk_serie_p(b.pick, a + 1, c, need, pm) + (1 - q) * mk_serie_p(b.pick, a, c + 1, need, pm);
    else
      pw := q * ex_w(a + 1, c, need, pm) + (1 - q) * ex_w(a, c + 1, need, pm);
      p := case b.pick when '1' then pw else 1 - pw end;
    end if;
  end if;
  -- 093: si ya esta perdida (probabilidad 0: mapa ya perdido, linea que ya no se alcanza...), sin cash out: antes daba un minimo
  if p is null or p <= 0 then return jsonb_build_object('ok', false, 'why', 'Esa apuesta ya está perdida: no tiene cash out'); end if;
  v := b.stake * b.odds * least(0.99, greatest(0.01, p)) * 0.90;
  if b.r104 then                                                                      -- 104: sobre lo que se cobraria de verdad y sin el minimo de 1
    v := win * least(0.99, greatest(0.01, p)) * 0.90;
    if v < 1 then return jsonb_build_object('ok', false, 'why', 'Ahora vale menos de 1 moneda', 'p', round(p, 3)); end if;
    return jsonb_build_object('ok', true, 'mode', 'live', 'win', win, 'value', least(win, floor(v))::int, 'p', round(p, 3));
  end if;
  return jsonb_build_object('ok', true, 'mode', 'live', 'win', win, 'value', least(win, greatest(1, round(v)))::int, 'p', round(p, 3));
end $$;

-- ---------- 1 y 4) lo que vale una combinada (de 067) ----------
create or replace function combo_cash_value(c combos) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare l combo_legs; m matches; b bets; q jsonb; p numeric := 1; paga numeric := c.stake; empezado boolean := false; cur numeric; v numeric;
  ids text[] := '{}'; juntas text[]; vivas boolean := false; ganadas int := 0; cuotas numeric[] := '{}'; pids text[] := '{}';
begin
  if c.status <> 'open' then return jsonb_build_object('ok', false, 'why', 'La combinada ya está cerrada'); end if;
  -- partidos con dos o mas apuestas aun sin resolver
  juntas := array(select match_id from combo_legs where combo_id = c.id and result is null group by match_id having count(*) > 1);
  for l in select * from combo_legs where combo_id = c.id order by match_id, pick loop
    if l.result = 'lost' then return jsonb_build_object('ok', false, 'why', 'Ya ha fallado un partido'); end if;
    if l.result = 'void' then empezado := true; continue; end if;
    paga := paga * l.odds; ids := ids || l.match_id;
    if l.result = 'won' then empezado := true; ganadas := ganadas + 1; continue; end if;
    select * into m from matches where id = l.match_id;
    if not (m.status = 'scheduled' and m.starts_at > now()) then empezado := true; vivas := true;
    elsif c.r104 then                                                                 -- 104: la cuota de ahora de lo que no ha empezado
      cur := mk_cuota(m, l.pick);
      if cur is null or cur <= 1 then return jsonb_build_object('ok', false, 'why', 'Ahora no hay cuota para uno de sus partidos'); end if;
      cuotas := cuotas || cur; pids := pids || l.match_id;
    end if;
    if l.match_id = any(juntas) then continue; end if;
    if m.status = 'scheduled' and m.starts_at > now() then
      cur := mk_cuota(m, l.pick);
      if cur is null or cur <= 1 then return jsonb_build_object('ok', false, 'why', 'Ahora no hay cuota para uno de sus partidos'); end if;
      p := p * least(0.97, 1 / (cur * 1.05));
    else
      b.status := 'open'; b.boost := null; b.pick := l.pick; b.stake := 100; b.odds := l.odds;
      q := ex_cash_value(b, m);
      if not coalesce((q->>'ok')::boolean, false) or q->>'p' is null then
        return jsonb_build_object('ok', false, 'why', coalesce(q->>'why', 'Sin datos frescos del directo'));
      end if;
      p := p * (q->>'p')::numeric;
    end if;
  end loop;
  -- 104: nada acertado ni en juego (tampoco si solo hay anulados): se vende por lo que vale, nunca por mas de lo apostado
  if c.r104 and ganadas = 0 and not vivas then
    paga := c.stake * least(round(paga * cmb_factor(ids) / c.stake, 2), 1000);      -- la misma cuota redondeada que cmb_total
    v := least(c.stake, floor(paga / greatest(1, cmb_total(cuotas, pids)) * 0.95));
    if v < 1 then return jsonb_build_object('ok', false, 'mode', 'pre', 'why', 'Ahora vale menos de 1 moneda'); end if;
    return jsonb_build_object('ok', true, 'mode', 'pre', 'win', floor(paga)::int, 'value', v::int);
  end if;
  if not empezado then return jsonb_build_object('ok', false, 'mode', 'pre', 'why', 'Aún no ha empezado ninguno: cancélala y te devuelve todo'); end if;
  if cardinality(juntas) > 0 then
    return jsonb_build_object('ok', false, 'why', 'Lleva varias apuestas del mismo partido: sin cash out hasta que acabe ese partido');
  end if;
  paga := least(paga * cmb_factor(ids), c.stake * 1000);
  v := paga * least(0.99, greatest(0.001, p)) * 0.90;
  if c.r104 then
    v := floor(paga) * least(0.99, greatest(0.001, p)) * 0.90;                          -- 104: sobre lo que se cobraria de verdad
    if v < 1 then return jsonb_build_object('ok', false, 'why', 'Ahora vale menos de 1 moneda'); end if;
    return jsonb_build_object('ok', true, 'mode', 'live', 'win', floor(paga)::int, 'value', least(floor(paga), floor(v))::int);
  end if;
  return jsonb_build_object('ok', true, 'mode', 'live', 'win', round(paga)::int, 'value', least(round(paga), greatest(1, round(v)))::int);
end $$;

-- ---------- 1) vender una combinada (de 098): el texto dice si fue antes de empezar ----------
create or replace function combo_cash_out(p_id bigint, p_min int default null, p_espera boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); c combos; q jsonb; f jsonb; v int; n int; r cash_pide;
begin
  if me is null or not is_player() then raise exception 'Tienes que entrar primero'; end if;
  perform pg_advisory_xact_lock(hashtext(me::text));
  select * into c from combos where id = p_id;
  if not found or c.player <> me then raise exception 'Esa combinada no es tuya'; end if;
  perform co_caduca(me);
  select * into r from cash_pide where combo_id = p_id and estado = 'espera';
  if found then return jsonb_build_object('pendiente', true, 'id', r.id, 'value', r.value, 'stake', c.stake); end if;
  perform 1 from matches where id in (select match_id from combo_legs where combo_id = p_id) order by id for share;
  select * into c from combos where id = p_id for update;
  select combo_cash_value(c), co_fotos_combo(c.id) into q, f;           -- una sola consulta: valor y lecturas son las mismas
  if not coalesce((q->>'ok')::boolean, false) then raise exception '%', coalesce(q->>'why', 'Ahora no se puede cancelar'); end if;
  v := (q->>'value')::int;
  if p_min is not null and v < p_min then raise exception 'El valor ha cambiado: ahora son % (te enseñaban %)', fmt_int(v), fmt_int(p_min); end if;
  if jsonb_array_length(f) > 0 then
    if not coalesce(p_espera, false) then raise exception 'Recarga la página para cancelar en directo'; end if;
    insert into cash_pide(player, combo_id, value, snap) values (me, c.id, v, f) returning * into r;
    return jsonb_build_object('pendiente', true, 'id', r.id, 'value', v, 'stake', c.stake);
  end if;
  if exists (select 1 from combo_legs l join matches m on m.id = l.match_id
             where l.combo_id = c.id and l.result is null and m.starts_at <= clock_timestamp()) then
    raise exception 'El partido acaba de empezar: mira otra vez lo que vale';
  end if;
  update combos set status = 'cashout', payout = v, settled_at = now() where id = p_id;
  select count(*) into n from combo_legs where combo_id = p_id;
  insert into ledger(player, amount, kind, note) values (me, v, 'cashout', 'Combinada de ' || n || case when q->>'mode' = 'pre' then ' vendida antes de empezar' else ' cancelada en directo' end);
  insert into chat(body) values (pname(me) || case when q->>'mode' = 'pre' then ' vende una combinada de ' || n || ' antes de empezar y cobra ' else ' cancela una combinada de ' || n || ' en directo y cobra ' end || fmt_int(v) || ' de ' || fmt_int(c.stake));
  perform bump();
  return jsonb_build_object('value', v, 'stake', c.stake, 'beneficio', v - c.stake, 'mode', q->>'mode');
end $$;

-- ---------- 1) los valores (de 098), diciendo ademas si aun se cancela gratis ('gratis') ----------
create or replace function cash_out_quote(p_bet bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); b bets; m matches;
begin
  if me is null or not is_player() then raise exception 'Tienes que entrar primero'; end if;
  select * into b from bets where id = p_bet;
  if not found or b.player <> me then raise exception 'Esa apuesta no es tuya'; end if;
  select * into m from matches where id = b.match_id;
  return jsonb_build_object('bet', b.id, 'stake', b.stake) || ex_cash_value(b, m) || co_pide_j(b.id, null) || jsonb_build_object('gratis', apuesta_gratis(b, m));
end $$;

create or replace function cash_out_quotes() returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid();
begin
  if me is null or not is_player() then raise exception 'Tienes que entrar primero'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('bet', b.id, 'match', b.match_id, 'stake', b.stake) || ex_cash_value(b, m) || co_pide_j(b.id, null) || jsonb_build_object('gratis', apuesta_gratis(b, m)) order by b.created_at desc, b.id desc), '[]'::jsonb)
            from bets b join matches m on m.id = b.match_id where b.player = me and b.status = 'open');
end $$;

create or replace function combo_cash_quotes() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare me uuid := auth.uid();
begin
  if me is null or not is_player() then raise exception 'Tienes que entrar primero'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('combo', c.id, 'stake', c.stake) || combo_cash_value(c) || co_pide_j(null, c.id) || jsonb_build_object('gratis', combo_gratis(c)) order by c.created_at desc), '[]'::jsonb)
            from combos c where c.player = me and c.status = 'open');
end $$;

-- ---------- 4) pagar (de 102 y 022) ----------
create or replace function settle_match(p_match text) returns int
language plpgsql security definer set search_path = public as $$
declare m matches; b record; n int := 0; res text; extra numeric := 1; pay int; r text; vs text; sin_hoja boolean;
begin
  select * into m from matches where id = p_match for update;
  if not found or m.settled or m.status not in ('final','canceled') then return 0; end if;
  sin_hoja := nba_sin_hoja(m);
  if (select (value #>> '{}')::boolean from settings where key = 'daily_on') and exists (select 1 from daily where match_id = p_match) then
    extra := (select (value #>> '{}')::numeric from settings where key = 'daily_bonus');
  end if;
  res := m.home || ' ' || coalesce(m.score, '') || ' ' || m.away;
  -- F1 (052): un Gran Premio no es "A vs B" (el duelo entre pilotos si)
  vs := case when m.sport = 'r' and coalesce(m.details ->> 'kind', '') <> 'duel' then m.home || ' · ' || m.away else m.home || ' vs ' || m.away end;
  if m.sport = 'r' and coalesce(m.details ->> 'kind', '') <> 'duel' then res := vs || coalesce(' · ' || nullif(m.score, ''), ''); end if;
  for b in select bets.*, p.name from bets join players p on p.id = bets.player
           where match_id = p_match and status = 'open' and not (sin_hoja and pick ~ '^J') for update of bets loop
    r := mk_resultado(m, b.pick);
    if m.status = 'canceled' or m.winner is null then
      update bets set status = 'void', payout = b.stake, settled_at = now() where id = b.id;
      insert into ledger(player, amount, kind, note, bet_id) values (b.player, b.stake, 'devolucion', 'Anulado: ' || vs, b.id);
      insert into chat(body) values (b.name || ' recupera ' || fmt_int(b.stake) || ': ' || vs || ' no se ha jugado');
    elsif r = 'void' then
      update bets set status = 'void', payout = b.stake, settled_at = now() where id = b.id;
      insert into ledger(player, amount, kind, note, bet_id)
        values (b.player, b.stake, 'devolucion', 'Anulado: ' || pick_name(m, b.pick) || ' · ' || vs, b.id);
      insert into chat(body) values (b.name || ' recupera ' || fmt_int(b.stake) || ': ' || pick_name(m, b.pick) || ' en ' || vs
        || case when m.sport = 'r' then ' no cuenta: el piloto no tomó la salida o falta el dato oficial'
                when m.sport = 'b' and b.pick ~ '^J' then ' no ha jugado o no tiene estadística'
                when m.sport = 'b' then ' ha caído justo en la línea'
                when m.sport = 'f' then ' no tiene resultado de los 90 minutos' when b.pick ~ '^W' then ' no se ha jugado' else ' no tiene una serie completa' end);
    elsif r = 'won' then
      pay := paga_redonda(b.stake * b.odds * extra, b.r104);   -- 104: hacia abajo
      update bets set status = 'won', payout = pay, settled_at = now() where id = b.id;
      insert into ledger(player, amount, kind, note, bet_id)
        values (b.player, pay, 'premio', pick_name(m, b.pick) || ' ' || fmt_odds(b.odds) || case when extra > 1 then ' · apuesta del día' else '' end, b.id);
      insert into chat(body) values (b.name || ' ganó ' || fmt_int(pay) || ' con ' || pick_name(m, b.pick) || ' · ' || res || case when extra > 1 then ' · apuesta del día' else '' end);
    else
      update bets set status = 'lost', settled_at = now() where id = b.id;
      insert into chat(body) values (b.name || ' perdió ' || fmt_int(b.stake) || ' con ' || pick_name(m, b.pick) || ' · ' || res);
    end if;
    n := n + 1;
  end loop;
  -- 102: faltan los jugadores: se resuelve lo demas de las combinadas y el partido queda sin cerrar hasta que llegue la hoja
  if sin_hoja then
    if exists (select 1 from combo_legs l join combos c on c.id = l.combo_id
                where l.match_id = p_match and c.status = 'open' and l.result is null and l.pick !~ '^J') then
      perform combo_resuelve(p_match);
    end if;
    if nba_espera(m) then
      if n > 0 then perform bump(); end if;
      return n;
    end if;
  end if;
  update matches set settled = true where id = p_match;
  perform bump();
  return n;
end $$;

create or replace function combo_resuelve(p_match text) returns int
language plpgsql security definer set search_path = public as $$
declare m matches; c combos; n int := 0; pend int; perd int; gan int; prod numeric; pay int; nm text; npart int;
begin
  select * into m from matches where id = p_match;
  if not found or m.status not in ('final', 'canceled') then return 0; end if;
  update combo_legs l set result = mk_resultado(m, l.pick)
    where l.match_id = p_match and l.result is null and not (nba_sin_hoja(m) and l.pick ~ '^J');
  for c in select * from combos where status = 'open' and id in (select combo_id from combo_legs where match_id = p_match) order by id for update loop
    select count(*) filter (where result is null), count(*) filter (where result = 'lost'), count(*) filter (where result = 'won'), count(distinct match_id)
      into pend, perd, gan, npart from combo_legs where combo_id = c.id;
    nm := (select name from players where id = c.player);
    if perd > 0 then
      update combos set status = 'lost', settled_at = now() where id = c.id;
      insert into chat(body) values (nm || ' perdió una combinada de ' || fmt_int(c.stake));
    elsif pend = 0 and gan = 0 then
      update combos set status = 'void', payout = c.stake, settled_at = now() where id = c.id;
      insert into ledger(player, amount, kind, note) values (c.player, c.stake, 'devolucion', 'Combinada anulada');
    elsif pend = 0 then
      -- las acertadas (las anuladas no cuentan, ni para la cuota ni para el recorte); nunca menos de lo apostado
      select cmb_total(array_agg(odds order by match_id, pick), array_agg(match_id order by match_id, pick)) into prod
        from combo_legs where combo_id = c.id and result = 'won';
      prod := greatest(prod, 1);
      pay := paga_redonda(c.stake * prod, c.r104);   -- 104: hacia abajo
      update combos set status = 'won', payout = pay, settled_at = now() where id = c.id;
      insert into ledger(player, amount, kind, note) values (c.player, pay, 'premio', 'Combinada · cuota ' || fmt_odds(prod));
      insert into chat(body) values (nm || ' ganó ' || fmt_int(pay) || ' con una combinada de ' || cmb_que(pend + gan + perd, npart));
    end if;
    n := n + 1;
  end loop;
  if n > 0 then perform bump(); end if;
  return n;
end $$;

create or replace function sync_ex_pred_resolve(p_secret text, p_rows jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare x jsonb; r ex_pred; m matches; n int := 0; pay int; res text;
begin
  if p_secret is null or p_secret <> (select value #>> '{}' from settings where key = 'sync_secret') then raise exception 'Clave de sincronización no válida'; end if;
  for x in select * from jsonb_array_elements(coalesce(p_rows, '[]'::jsonb)) loop
    res := x->>'res';
    if res is null or res not in ('won', 'lost', 'void') then continue; end if;
    select * into r from ex_pred where id = (x->>'id')::bigint for update;
    if not found or r.status <> 'open' then continue; end if;
    select * into m from matches where id = r.match_id;
    if res = 'won' then
      pay := paga_redonda(r.stake * r.odds, r.r104);   -- 104: hacia abajo
      update ex_pred set status = 'won', payout = pay, settled_at = now(), evidence = left(x->>'ev', 300) where id = r.id;
      insert into ledger(player, amount, kind, note) values (r.player, pay, 'pred_premio', ex_pred_nota(r, m));
      insert into chat(body) values (pname(r.player) || ' acertó la predicción rápida de ' || m.home || ' vs ' || m.away || ' y cobra ' || fmt_int(pay));
    elsif res = 'lost' then
      update ex_pred set status = 'lost', settled_at = now(), evidence = left(x->>'ev', 300) where id = r.id;
    else
      update ex_pred set status = 'void', payout = r.stake, settled_at = now(), evidence = left(x->>'ev', 300) where id = r.id;
      insert into ledger(player, amount, kind, note) values (r.player, r.stake, 'pred_devol', 'Predicción devuelta: ' || coalesce(left(x->>'ev', 80), 'sin resultado'));
    end if;
    n := n + 1;
  end loop;
  if n > 0 then perform bump(); end if;
  return n;
end $$;

-- ---------- 2) guardar (de 102) ----------
create or replace function sync_push(p_secret text, p_rows jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare r jsonb; n int := 0; guarda boolean;
begin
  if p_secret is null or p_secret <> (select value #>> '{}' from settings where key = 'sync_secret') then
    raise exception 'Clave de sincronización no válida';
  end if;
  -- 104: en orden de id, el mismo en que cancelar o vender una combinada cierra sus partidos: asi no se bloquean entre si
  for r in select x from jsonb_array_elements(coalesce(p_rows, '[]')) with ordinality t(x, o) order by x->>'id', o loop
    if exists (select 1 from matches where id = r->>'id' and (settled or status = 'canceled')) then continue; end if;
    if r->>'status' = 'final' and r->>'winner' is null then continue; end if;
    -- 104: si el proveedor deja de dar la cuota (o el dato con el que se calcula) un rato, la fila trae una de relleno. Se queda ENTERA la
    -- que habia, con sus mercados, para que nadie apueste a la de relleno esperando a que vuelva la buena.
    guarda := r->>'status' = 'scheduled' and exists (select 1 from matches where id = r->>'id' and ((odds_1 is not null and odds_2 is not null) or odds_mk is not null)
      and ((odds_src is distinct from 'modelo' and odds_src is not null and r->>'odds_src' = 'modelo') or r->>'odds_flojas' = 'true'));
    insert into matches(id, sport, league, league_name, league_logo, stage, tag, venue, home, away, home_logo, away_logo,
                        starts_at, status, score, winner, bo, details, odds_1, odds_x, odds_2, odds_src, odds_mk, updated_at)
    values (r->>'id', r->>'sport', r->>'league', r->>'league_name', r->>'league_logo', r->>'stage', r->>'tag', r->>'venue',
            r->>'home', r->>'away', r->>'home_logo', r->>'away_logo', (r->>'starts_at')::timestamptz, r->>'status', r->>'score',
            r->>'winner', (r->>'bo')::int, coalesce(r->'details', '{}'), (r->>'odds_1')::numeric, (r->>'odds_x')::numeric,
            (r->>'odds_2')::numeric, r->>'odds_src', mk_limpia(r->'odds_mk'), now())
    on conflict (id) do update set
      sport = excluded.sport, league = excluded.league, league_name = excluded.league_name, league_logo = excluded.league_logo,
      stage = excluded.stage, tag = excluded.tag, venue = excluded.venue, home = excluded.home, away = excluded.away,
      home_logo = keep_logo(matches.home_logo, excluded.home_logo), away_logo = keep_logo(matches.away_logo, excluded.away_logo),
      starts_at = excluded.starts_at, status = excluded.status,
      score = excluded.score, winner = excluded.winner, bo = excluded.bo, details = excluded.details,
      odds_1 = case when not guarda and excluded.status = 'scheduled' and excluded.odds_1 is not null then excluded.odds_1 else matches.odds_1 end,
      odds_x = case when not guarda and excluded.status = 'scheduled' and excluded.odds_1 is not null then excluded.odds_x else matches.odds_x end,
      odds_2 = case when not guarda and excluded.status = 'scheduled' and excluded.odds_2 is not null then excluded.odds_2 else matches.odds_2 end,
      odds_src = case when not guarda and excluded.status = 'scheduled' and excluded.odds_src is not null then excluded.odds_src else matches.odds_src end,
      odds_mk = case when not guarda and excluded.status = 'scheduled' and excluded.odds_mk is not null then excluded.odds_mk else matches.odds_mk end,
      updated_at = now()
    -- 102: un final guardado no cambia, salvo el de la NBA que espera la hoja: admite la hoja entera, con su resultado, o que se anule
    where not matches.settled and (matches.status in ('scheduled','live')
      or (nba_sin_hoja(matches) and (excluded.status = 'canceled'
          or (excluded.status = 'final' and nba_hoja(excluded.details)))));
    if found then
      n := n + 1;
      -- el resultado puede venir corregido: las patas ya miradas de las combinadas abiertas se vuelven a mirar antes de pagar nada
      -- Con el mismo candado que toma quien las paga (combo_resuelve y el cash out): o cobra antes de la correccion, o espera y ve las
      -- patas ya sin resultado. Sin el podia leer la pata vieja y pagar mientras la correccion se guardaba.
      if r->>'sport' = 'b' and r->>'status' in ('final','canceled') then
        perform 1 from combos c where c.status = 'open'
          and c.id in (select combo_id from combo_legs where match_id = r->>'id' and result is not null) order by c.id for update;
        update combo_legs l set result = null from combos c
         where c.id = l.combo_id and c.status = 'open' and l.match_id = r->>'id' and l.result is not null;
      end if;
    end if;
  end loop;
  return n;
end $$;

-- ---------- 3) blackjack (de 054) ----------
create or replace function bjm_tick() returns void
language plpgsql security definer set search_path = public as $$
declare r bjm_ronda; v_n int := 0; h record; v_pasado interval := interval '5 minutes';
begin
  -- mesa abandonada ANTES de repartir: se devuelve todo. Con las cartas en la mesa no (104): las manos se plantan y se paga lo que salga
  if exists (select 1 from bjm_ronda where estado = 'apuestas' and cierra < jg_ahora() - v_pasado) then
    perform bjm_cerrojo();
    select * into r from bjm_ronda where estado = 'apuestas' and cierra < jg_ahora() - v_pasado order by id desc limit 1 for update;
    if r.id is not null then
      for h in select player, sum(total)::int as total from bjm_mano where ronda = r.id group by player loop
        perform jg_abonar(h.player, h.total, 'blackjack', 'Blackjack: mano anulada, la mesa se quedo sin nadie. Te devolvemos la apuesta');
      end loop;
      delete from bjm_mano where ronda = r.id;
      delete from bjm_ronda where id = r.id;
      perform bjm_avisa();
    end if;
  end if;
  if not exists (select 1 from bjm_ronda where estado <> 'fin' and ((estado = 'apuestas' and cierra <= jg_ahora()) or (estado = 'turnos' and coalesce(plazo, repartida + v_pasado) <= jg_ahora())))
     and not exists (select 1 from bjm_asiento where visto < jg_ahora() - bjm_t_ausente() or sin_jugar >= 5) then
    return;
  end if;
  perform bjm_cerrojo();
  delete from bjm_asiento s where (s.sin_jugar >= 5 or s.player in (select a.player from bjm_asiento a group by a.player having max(a.visto) < jg_ahora() - bjm_t_ausente()))
     and not exists (select 1 from bjm_mano m join bjm_ronda r2 on r2.id = m.ronda where r2.estado <> 'fin' and m.asiento = s.asiento and m.player = s.player);
  loop
    v_n := v_n + 1;
    exit when v_n > 30;
    select * into r from bjm_ronda where estado <> 'fin' order by id desc limit 1;
    exit when r.id is null;
    if r.estado = 'apuestas' then
      exit when jg_ahora() < r.cierra;
      perform bjm_repartir(r.id, bjm_baraja());
    else
      exit when r.plazo is not null and jg_ahora() < r.plazo;
      update bjm_mano set estado = 'plantada', auto = true where ronda = r.id and asiento = r.turno and estado = 'juega';
      perform bjm_siguiente(r.id, null);
    end if;
    perform bjm_avisa();
  end loop;
end $$;

-- ---------- 5) retos (de 066 y 102): los nuevos, sin banca. reto_apuesta solo la usan los v2 que ya estaban abiertos ----------
create or replace function reto_apuesta(p_ch bigint, p_player uuid, m matches, p_pick text, p_stake int, p_nota text) returns bigint
language plpgsql security definer set search_path = public as $$
declare o numeric; bid bigint;
begin
  o := mk_cuota(m, p_pick);
  if o is null or o <= 1 then raise exception 'Ese lado no tiene cuota ahora mismo: no se puede retar'; end if;
  insert into bets(player, match_id, pick, stake, odds, challenge_id, r104) values (p_player, m.id, p_pick, p_stake, o, p_ch, null) returning id into bid;
  insert into ledger(player, amount, kind, note, bet_id) values (p_player, -p_stake, 'apuesta', p_nota || pick_name(m, p_pick) || ' ' || fmt_odds(o), bid);
  return bid;
end $$;

create or replace function challenge_create(p_match text, p_to uuid, p_pick text, p_stake int) returns bigint
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); m matches; bal int; cid bigint;
begin
  if me is null or not is_player() then raise exception 'Tienes que entrar primero'; end if;
  if p_to is not null and (p_to = me or not exists (select 1 from players where id = p_to)) then raise exception 'Elige a un amigo'; end if;
  if p_stake is null or p_stake < 1 then raise exception 'El reto mínimo es 1'; end if;
  if p_stake > 100000 then raise exception 'El reto máximo es 100.000'; end if;
  if exists (select 1 from matches where id = p_match and (status <> 'scheduled' or starts_at <= clock_timestamp())) then raise exception 'Ese partido ya ha empezado'; end if;   -- quien llega tarde no espera a ningun candado
  perform pay_week();
  perform pg_advisory_xact_lock(hashtext(me::text));
  select * into m from matches where id = p_match for share;   -- 102: el cierre del partido espera a que esta apuesta entre
  if not found or m.status <> 'scheduled' or m.starts_at <= clock_timestamp() then raise exception 'Ese partido ya ha empezado'; end if;
  if p_pick is null or p_pick not in ('1','X','2') or (p_pick = 'X' and m.odds_x is null) then raise exception 'Elige 1, X o 2'; end if;
  select coalesce(sum(amount), 0) into bal from ledger where player = me;
  if p_stake > bal then raise exception 'No tienes saldo suficiente: te quedan %', fmt_int(bal); end if;
  insert into challenges(match_id, from_player, to_player, from_pick, stake, v2) values (p_match, me, p_to, p_pick, p_stake, false) returning id into cid;
  insert into ledger(player, amount, kind, note)
    values (me, -p_stake, 'apuesta', case when p_to is null then 'Reto abierto: ' else 'Reto a ' || pname(p_to) || ': ' end || pick_name(m, p_pick));
  insert into chat(body)
    values (pname(me) || case when p_to is null then ' abre un reto para cualquiera: ' else ' reta a ' || pname(p_to) || ': ' end
            || m.home || ' vs ' || m.away || ', ' || fmt_int(p_stake) || ' a ' || pick_name(m, p_pick));
  perform bump();
  return cid;
end $$;

-- ---------- 5) el rescate (de 096): con dinero puesto en un reto no hay, tampoco si se entro el tercero o despues ----------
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
     or exists (select 1 from challenges where status in ('pending', 'accepted') and (from_player = me or exists (select 1 from challenge_entries(challenges.id) x where x.player = me)))   -- 104: todos los que han puesto dinero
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

-- (create or replace no toca los permisos.) Las vistas y las funciones que leen sin los jugadores fuera (086), con la columna nueva
select gm_visibles_rehacer();
select bump();
