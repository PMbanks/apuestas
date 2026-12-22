-- 100: a las 72 h se devuelve lo apostado si el proveedor confirma que el partido sigue sin resultado.
-- La F1 sigue con la regla de Jolpica (052). Una consulta fallida o sin el partido no confirma nada.
create or replace function sync_vencidos(p_secret text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if p_secret is null or p_secret is distinct from (select value #>> '{}' from settings where key = 'sync_secret') then
    raise exception 'Clave de sincronización no válida';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'sport', m.sport, 'league', m.league,
                    'league_name', m.league_name, 'starts_at', m.starts_at, 'updated_at', m.updated_at)
                    order by m.starts_at, m.id)
    from matches m where not m.settled and m.status in ('scheduled','live')
      and m.sport <> 'r' and m.starts_at <= now() - interval '72 hours'), '[]');
end $$;

create or replace function sync_close(p_secret text, p_revisados jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare mid text; rv int := 0; st int := 0; paid int; rt int; bt int; anulados text[];
begin
  if p_secret is null or p_secret is distinct from (select value #>> '{}' from settings where key = 'sync_secret') then
    raise exception 'Clave de sincronización no válida';
  end if;
  paid := pay_week();
  bt := bote_semanal();
  perform pick_daily();
  -- Si la hora o los datos del proveedor cambiaron, se vuelve a revisar en la siguiente pasada.
  with lote as (
    select m.id from matches m
      where not m.settled and m.status in ('scheduled','live')
        and m.sport <> 'r' and m.starts_at <= now() - interval '72 hours'
        and exists (select 1 from jsonb_to_recordset(coalesce(p_revisados, '[]'))
                         as r(id text, starts_at timestamptz, updated_at timestamptz)
                     where r.id = m.id and r.starts_at = m.starts_at and r.updated_at = m.updated_at)
      order by m.id limit 60 for update of m skip locked
  ), cambios as (
    update matches m set status = 'canceled', updated_at = now()
      from lote where lote.id = m.id returning m.id
  )
  select array(select id from cambios order by id) into anulados;
  for mid in select m.id from matches m where not m.revealed and m.status in ('live','final')
             and exists (select 1 from bets b where b.match_id = m.id) loop
    perform reveal_match(mid); rv := rv + 1;
  end loop;
  rt := settle_challenges();
  update matches m set settled = true where not m.settled and m.status in ('final','canceled')
    and not exists (select 1 from bets b where b.match_id = m.id and b.status = 'open');
  foreach mid in array anulados loop
    st := st + settle_match(mid);
  end loop;
  for mid in select id from matches where not settled and status in ('final','canceled') limit 60 loop
    st := st + settle_match(mid);
  end loop;
  return jsonb_build_object('revelados', rv, 'pagadas', st, 'pagas', paid, 'retos', rt, 'bote', bt, 'anulados', cardinality(anulados));
end $$;

-- Los cierres rápidos siguen pagando finales y anulaciones del proveedor.
create or replace function sync_close(p_secret text) returns jsonb
language sql security definer set search_path = public as $$
  select sync_close(p_secret, '[]'::jsonb);
$$;

revoke all on function sync_vencidos(text), sync_close(text, jsonb) from public;
grant execute on function sync_vencidos(text), sync_close(text, jsonb) to anon, authenticated;

-- Igual que en 036, con la comprobación de estado también bajo el bloqueo del upsert.
create or replace function sync_push(p_secret text, p_rows jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare r jsonb; n int := 0;
begin
  if p_secret is null or p_secret <> (select value #>> '{}' from settings where key = 'sync_secret') then
    raise exception 'Clave de sincronización no válida';
  end if;
  for r in select * from jsonb_array_elements(coalesce(p_rows, '[]')) loop
    if exists (select 1 from matches where id = r->>'id' and (settled or status = 'canceled')) then continue; end if;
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
      odds_1 = case when excluded.status = 'scheduled' and excluded.odds_1 is not null then excluded.odds_1 else matches.odds_1 end,
      odds_x = case when excluded.status = 'scheduled' and excluded.odds_1 is not null then excluded.odds_x else matches.odds_x end,
      odds_2 = case when excluded.status = 'scheduled' and excluded.odds_2 is not null then excluded.odds_2 else matches.odds_2 end,
      odds_src = case when excluded.status = 'scheduled' and excluded.odds_src is not null then excluded.odds_src else matches.odds_src end,
      odds_mk = case when excluded.status = 'scheduled' and excluded.odds_mk is not null then excluded.odds_mk else matches.odds_mk end,
      updated_at = now()
    where not matches.settled and matches.status <> 'canceled';
    if found then n := n + 1; end if;
  end loop;
  return n;
end $$;
