-- El ID del combate identifica la competición dentro del resumen de su cartelera de ESPN.
create or replace function sync_vencidos(p_secret text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if p_secret is null or p_secret is distinct from (select value #>> '{}' from settings where key = 'sync_secret') then
    raise exception 'Clave de sincronización no válida';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'sport', m.sport, 'league', m.league,
                    'league_name', m.league_name, 'starts_at', m.starts_at, 'updated_at', m.updated_at,
                    'espn_event', case when m.sport = 'u' then m.details #>> '{espn,event}' end)
                    order by m.starts_at, m.id)
    from matches m where not m.settled and m.status in ('scheduled','live')
      and m.sport <> 'r' and m.starts_at <= now() - interval '72 hours'), '[]');
end $$;
