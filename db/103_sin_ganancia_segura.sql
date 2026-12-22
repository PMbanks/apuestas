-- 103 (22-12). Ninguna combinacion de lados de un partido da ganancia segura: los partidos con extra.
-- Va DESPUES de 102. Se puede ejecutar varias veces. Prueba: 103_prueba.sql (se deshace sola, acaba en "PRUEBA SUPERADA").
-- NO cambia saldos, cuotas ni apuestas ya hechas: solo mira las nuevas. Las cuotas normales las arregla el sincronizador (sync/cuotas.mjs).
--
-- QUE PASABA: la apuesta del dia paga x1,25 a cualquier acierto y la cuota mejorada sube del 25 al 50 %. Apostando a todos los lados de
-- ese partido se ganaba siempre: con la del dia, alrededor de un 24 % y sin tope.
-- AHORA: en un partido con extra se puede apostar a varias cosas, pero no a un juego de apuestas que cubra TODOS los resultados. Cuentan
-- las sueltas, los retos y las patas de combinadas que el jugador tenga abiertas. La que cerraria el circulo se rechaza con su motivo.
-- Y pick_daily no elige un partido que alguien ya tenga cubierto. Dos jugadores de acuerdo, uno a cada lado, siguen pudiendo.
-- El pago se sigue redondeando a la moneda, como siempre: con muchas apuestas de 2 a 5 monedas se puede aranar alguna moneda.
--
-- Para quitarlo: drop trigger apuesta_sin_cubrir on bets; drop trigger apuesta_sin_cubrir on combo_legs; y pick_daily, la de 004.

-- ---------- si unas elecciones cubren todos los resultados posibles del partido ----------
-- Se prueban resultados inventados con mk_resultado, el mismo que paga. Con un resultado se esta a salvo si gana alguna o si se devuelven
-- todas (justo en la linea, o un mapa que no se juega). Si unas se devuelven y otras pierden, se mira si bastan las que se devuelven:
-- las otras se pueden cancelar despues.
create or replace function lados_que_salvan(m matches, picks text[]) returns text[]
language sql immutable set search_path = public as $$
  select case when bool_or(r = 'won') then picks else coalesce(array_agg(x) filter (where r = 'void'), '{}') end from (select x, mk_resultado(m, x) r from unnest(picks) x) z
$$;
create or replace function lados_cubren(m matches, picks text[]) returns boolean
language plpgsql immutable set search_path = public as $$
declare h int; a int; d int; t int; k int; i int; need int; w text; j text; js text[]; q text[]; ds int[]; ts int[]; gs jsonb; libre boolean;
  p0 int; p1 int; r0 int; r1 int; a0 int; a1 int; t0 int; t1 int; x0 int; x1 int;
begin
  if coalesce(cardinality(picks), 0) < 2 then return false; end if;
  if m.sport = 'r' and exists (select 1 from unnest(picks) x where x !~ '^[12]$') then return false; end if;
  m.status := 'final';
  if m.sport = 'f' then
    for h in 0..8 loop for a in 0..8 loop                                 -- sin prorroga: en una copa puede rechazar alguna de mas, nunca de menos
      m.score := h || ':' || a; m.winner := case when h > a then '1' when h < a then '2' else 'X' end; m.details := jsonb_build_object('r90', m.score);
      q := lados_que_salvan(m, picks); if q <> picks then return lados_cubren(m, q); end if;
    end loop; end loop;
    return true;
  elsif m.sport in ('v', 'c') and m.bo in (3, 5) then
    need := (m.bo + 1) / 2;
    for k in 0 .. (1 << m.bo) - 1 loop                                    -- cada bit, quien gana ese mapa; se para al decidirse la serie
      h := 0; a := 0; i := 0; gs := '[]';
      while h < need and a < need loop
        w := case when (k >> i) & 1 = 1 then '1' else '2' end; i := i + 1;
        if w = '1' then h := h + 1; else a := a + 1; end if;
        gs := gs || jsonb_build_object('n', i, 'st', 'finished', 'w', w);
      end loop;
      m.score := h || ':' || a; m.winner := case when h > a then '1' else '2' end;
      m.details := jsonb_build_object('mt', 'best_of', 'ids', jsonb_build_object('a', '1', 'b', '2'), 'games', gs);
      q := lados_que_salvan(m, picks); if q <> picks then return lados_cubren(m, q); end if;
    end loop;
    return true;
  elsif m.sport = 'b' then
    -- el partido (diferencia y total) por un lado y cada jugador por el suyo: esta cubierto si lo esta alguno de ellos
    js := array(select x from unnest(picks) x where x !~ '^J');
    if cardinality(js) >= 2 then
      libre := false;
      ds := array(select distinct x from (select unnest(array[-51, -50, -2, -1, 1, 2, 50, 51]) x union
        select case substr(y, 3, 1) when '1' then -1 else 1 end * floor(mk_nba_linea(y))::int + g from unnest(js) y, generate_series(-2, 2) g where y ~ '^SP') z where x <> 0);
      ts := array(select distinct x from (select unnest(array[200, 201]) x union
        select floor(mk_nba_linea(y))::int + g from unnest(js) y, generate_series(-2, 3) g where y ~ '^T') z);
      <<partido>>
      foreach d in array ds loop foreach t in array ts loop
        if (t + d) % 2 <> 0 or t <= abs(d) then continue; end if;
        m.score := ((t + d) / 2) || ':' || ((t - d) / 2); m.winner := case when d > 0 then '1' else '2' end;
        q := lados_que_salvan(m, js); if q <> js then if lados_cubren(m, q) then return true; end if; libre := true; exit partido; end if;
      end loop; end loop;
      if not libre then return true; end if;
    end if;
    -- cada jugador: que fallen todas es que cada estadistica quede entre su "menos de" mas alto y su "mas de" mas bajo, y eso se
    -- calcula exacto: cada triple son 3 puntos, y X es puntos + rebotes + asistencias
    for j in select distinct split_part(x, ':', 2) from unnest(picks) x where x ~ '^J' loop
      select greatest(coalesce(max(l) filter (where e = 'P' and not o), 0), 3 * coalesce(max(l) filter (where e = 'T' and not o), 0)), coalesce(min(l) filter (where e = 'P' and o), 999),
             coalesce(max(l) filter (where e = 'R' and not o), 0), coalesce(min(l) filter (where e = 'R' and o), 999),
             coalesce(max(l) filter (where e = 'A' and not o), 0), coalesce(min(l) filter (where e = 'A' and o), 999),
             coalesce(max(l) filter (where e = 'T' and not o), 0), coalesce(min(l) filter (where e = 'T' and o), 999),
             coalesce(max(l) filter (where e = 'X' and not o), 0), coalesce(min(l) filter (where e = 'X' and o), 9999)
        into p0, p1, r0, r1, a0, a1, t0, t1, x0, x1
        from (select left(split_part(x, ':', 3), 1) e, substr(split_part(x, ':', 3), 2, 1) = 'O' o,
                     case when substr(split_part(x, ':', 3), 2, 1) = 'O' then floor(mk_nba_linea(x)) else ceil(mk_nba_linea(x)) end::int l
                from unnest(picks) x where x ~ '^J' and split_part(x, ':', 2) = j) z;
      if not (p0 <= p1 and r0 <= r1 and a0 <= a1 and t0 <= t1 and x0 <= x1 and p0 + r0 + a0 <= x1 and p1 + r1 + a1 >= x0) then return true; end if;
    end loop;
    return false;
  end if;
  return picks @> array['1', '2'] and (m.odds_x is null or 'X' = any(picks));
end $$;

-- ---------- lo que un jugador tiene abierto en un partido (sueltas, retos y patas de combinadas) ----------
create or replace function lados_abiertos(p_player uuid, p_match text, p_menos bigint default null) returns text[]
language sql stable security definer set search_path = public as $$
  select array(select pick from bets where player = p_player and match_id = p_match and status = 'open'
         union select l.pick from combo_legs l join combos c on c.id = l.combo_id
                where c.player = p_player and c.status = 'open' and l.match_id = p_match and c.id is distinct from p_menos)
$$;

-- ---------- al apostar ----------
create or replace function apuesta_sin_cubrir() returns trigger
language plpgsql security definer set search_path = public as $$
declare n jsonb := to_jsonb(new); jug uuid; cid bigint; abiertos text[]; m matches;
begin
  if tg_table_name = 'bets' then jug := (n ->> 'player')::uuid;
  else cid := (n ->> 'combo_id')::bigint; select player into jug from combos where id = cid; end if;
  abiertos := lados_abiertos(jug, new.match_id, cid);
  if abiertos <@ array[new.pick] then return new; end if;                 -- nada mas en este partido, o lo mismo
  -- pick_daily no puede estar eligiendo a la vez: no veria esta apuesta ni esta el partido que elige. Sin esperar, para no bloquearse
  if not pg_try_advisory_xact_lock_shared(hashtext('pick_daily')) then raise exception 'Se está eligiendo la apuesta del día. Prueba otra vez en un momento'; end if;
  if n ->> 'boost' is not null
     or exists (select 1 from bets where player = jug and match_id = new.match_id and status = 'open' and boost is not null)
     or exists (select 1 from daily where match_id = new.match_id) then      -- aunque el extra este apagado: al encenderlo pagaria
    select * into m from matches where id = new.match_id;
    if lados_cubren(m, abiertos || new.pick) then
      raise exception 'Este partido paga extra: no puedes apostar a todos los resultados a la vez';
    end if;
  end if;
  return new;
end $$;
drop trigger if exists apuesta_sin_cubrir on bets;
create trigger apuesta_sin_cubrir before insert on bets for each row execute function apuesta_sin_cubrir();
drop trigger if exists apuesta_sin_cubrir on combo_legs;
create trigger apuesta_sin_cubrir before insert on combo_legs for each row execute function apuesta_sin_cubrir();

-- ---------- la apuesta del dia (la de 004): nunca un partido que alguien ya tenga cubierto ----------
create or replace function pick_daily() returns text
language plpgsql security definer set search_path = public as $$
declare d date := (now() at time zone 'Europe/Madrid')::date; mid text; no text[];
begin
  select match_id into mid from daily where day = d;
  if mid is not null then return mid; end if;
  -- si alguien esta apostando a varias cosas de un partido en este momento, se deja para la pasada siguiente
  if not pg_try_advisory_xact_lock(hashtext('pick_daily')) then return null; end if;
  select match_id into mid from daily where day = d;
  if mid is not null then return mid; end if;
  no := array(select m.id from matches m where m.status = 'scheduled' and m.starts_at between now() and now() + interval '26 hours'
              and exists (select 1 from players p where lados_cubren(m, lados_abiertos(p.id, m.id))));
  select id into mid from matches
   where status = 'scheduled' and starts_at > now() + interval '30 minutes' and odds_1 is not null and odds_2 is not null
     and (starts_at at time zone 'Europe/Madrid')::date = d
     and league in ('esp.1','eng.1','ger.1','ita.1','fra.1','uefa.champions','uefa.europa','esp.copa_del_rey')
     and id <> all (no)
   order by abs(odds_1 - odds_2), starts_at limit 1;
  if mid is null then
    select id into mid from matches
     where status = 'scheduled' and starts_at between now() + interval '30 minutes' and now() + interval '24 hours'
       and odds_1 is not null and odds_2 is not null and id <> all (no)
     order by (sport = 'f') desc, abs(odds_1 - odds_2), starts_at limit 1;
  end if;
  if mid is not null then insert into daily(day, match_id) values (d, mid) on conflict do nothing; end if;
  return mid;
end $$;

revoke all on function lados_que_salvan(matches, text[]), lados_cubren(matches, text[]), lados_abiertos(uuid, text, bigint), apuesta_sin_cubrir() from public;
do $$ begin
  execute 'revoke all on function lados_que_salvan(matches, text[]), lados_cubren(matches, text[]), lados_abiertos(uuid, text, bigint), apuesta_sin_cubrir() from anon, authenticated';
exception when others then null;
end $$;
