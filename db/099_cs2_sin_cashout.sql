-- 099 (21-12). CS2 sin cash out en directo (Ed: si), como ya pasa con las apuestas en directo.
-- Va DESPUES de 098. Se puede ejecutar varias veces. Prueba: 099_prueba.sql (se deshace sola, acaba en "PRUEBA SUPERADA").
-- NO cambia saldos ni apuestas. Solo cierra las peticiones de cash out de CS2 que estuvieran esperando (no se habia movido dinero).
--
-- QUE PASABA: las lecturas de CS2 no traen las rondas del mapa. La confirmacion de 098 solo veia cambios de mapa, asi que quien
-- veia las rondas en la emision podia retirar una apuesta que iba perdiendo al valor de principio de mapa.
-- AHORA: con un partido de CS2 en juego no hay cash out de sus apuestas sueltas ni de las combinadas que lo lleven sin resolver.
-- Antes de empezar sigue igual. Todo pasa por ex_cash_value (la de 093 mas una linea), que usan sueltas y combinadas.

create or replace function ex_cash_value(b bets, m matches) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  win int := round(b.stake * b.odds)::int; cur numeric; v numeric; lv ex_live; p numeric; sh numeric; p0 numeric; pm numeric; pr numeric; q numeric;
  bo int; need int; a int; c int; mins numeric; rem numeric; pw numeric; lam numeric; nuevo boolean := b.pick not in ('1', 'X', '2'); k int; w text;
begin
  if b.status <> 'open' then return jsonb_build_object('ok', false, 'why', 'La apuesta ya está cerrada'); end if;
  if b.boost is not null then return jsonb_build_object('ok', false, 'why', 'Las apuestas con cuota mejorada no admiten cash out'); end if;
  if m.status = 'scheduled' and m.starts_at > now() then
    cur := mk_cuota(m, b.pick);
    if cur is null or cur <= 1 then return jsonb_build_object('ok', false, 'why', 'Ahora no hay cuota para ese resultado'); end if;
    v := b.stake * b.odds / cur * 0.95;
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
  return jsonb_build_object('ok', true, 'mode', 'live', 'win', win, 'value', least(win, greatest(1, round(v)))::int, 'p', round(p, 3));
end $$;

update cash_pide r set estado = 'no', why = 'En CS2 no se cancela en directo', fin = clock_timestamp()
 where r.estado = 'espera'
   and exists (select 1 from jsonb_array_elements(r.snap) x join matches m on m.id = x->>'match' where m.sport = 'c');
select bump();
