-- 092 (20-12). Dos cerrojos de acceso que encontro la revision de Codex (puntos 1 y 12). PM: "cerrarlas".
-- Va DESPUES de 091. Se puede ejecutar varias veces. Prueba: 092_prueba.sql (se deshace sola, acaba en "PRUEBA SUPERADA").
-- NO cambia saldos ni datos: solo un disparador en settings, dos funciones de si/no, permisos y las politicas de "visibles".
--
-- 1) LA CLAVE DEL SINCRONIZADOR NO PUEDE FALTAR NI QUEDAR VACIA. Todas las funciones sync_* comparan
--      p_secret <> (select value from settings where key = 'sync_secret')
--    y si esa fila faltara (o valiera null), la comparacion da null y el "if" deja pasar a cualquiera: partidos, cuotas y resultados
--    quedarian abiertos desde fuera. Si valiera '' bastaria con mandar ''. Hoy la clave esta puesta (las pruebas 050, 060 y 066 lo
--    exigen y pasaron) y ningun camino de la API puede tocarla (settings no admite escritura y admin_set no la acepta), asi que no es
--    explotable hoy; esto hace que no pueda llegar a serlo:
--      * al cargar este fichero se comprueba que la clave existe y tiene 16 letras o mas (si no, falla entero y no cambia nada);
--      * un disparador impide borrar la fila, cambiarle el nombre o dejarla vacia, null o corta (lo que sea que lo intente), y otro
--        impide vaciar settings entera con TRUNCATE (que no pasa por los disparadores de cada fila).
--    Cambiar la clave sigue siendo posible (update con otra de 16 o mas, y la misma en el secreto SYNC_SECRET de GitHub).
--
-- 2) LAS FUNCIONES QUE NOMBRAN A LOS EXCLUIDOS YA NO SE PUEDEN LLAMAR DESDE LA APP. gm_ocultos() (sus ids) y gm_patron_ocultos() (sus
--    nombres) estaban abiertas a cualquier jugador porque las politicas de lectura las usaban. Ahora las politicas usan solo
--    funciones que contestan si o no (gm_oculto(id), gm_nombra_oculto(texto), gm_lista_oculta(ids)) y esas dos quedan para dentro.
--    Las vistas de "visibles" (las que leen las funciones de la app, con permisos de dueno) no cambian.

-- ---------- 1) la clave del sincronizador ----------
do $$
declare v jsonb := (select value from settings where key = 'sync_secret');
begin
  if v is null or jsonb_typeof(v) <> 'string' or length(v #>> '{}') < 16 then
    raise exception 'db/092: falta la clave del sincronizador (settings.sync_secret) o es corta. Ponla antes (la misma que SYNC_SECRET en GitHub) y vuelve a cargar este fichero';
  end if;
end $$;

create or replace function gm_trg_sync_secret() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'TRUNCATE' then raise exception 'settings no se puede vaciar: lleva la clave del sincronizador (db/092)'; end if;
  if tg_op = 'DELETE' then
    if old.key = 'sync_secret' then raise exception 'La clave del sincronizador no se puede borrar (db/092)'; end if;
    return old;
  end if;
  if tg_op = 'UPDATE' and old.key = 'sync_secret' and new.key is distinct from 'sync_secret' then
    raise exception 'La clave del sincronizador no se puede renombrar (db/092)';
  end if;
  if new.key = 'sync_secret' and (new.value is null or jsonb_typeof(new.value) <> 'string' or length(new.value #>> '{}') < 16) then
    raise exception 'La clave del sincronizador tiene que ser un texto de 16 letras o más (db/092)';
  end if;
  return new;
end $$;
revoke all on function gm_trg_sync_secret() from public;
do $$ begin
  execute 'revoke all on function gm_trg_sync_secret() from anon, authenticated';
exception when others then null;
end $$;
drop trigger if exists gm_sync_secret on settings;
create trigger gm_sync_secret before insert or update or delete on settings for each row execute function gm_trg_sync_secret();
drop trigger if exists gm_sync_secret_truncate on settings;
create trigger gm_sync_secret_truncate before truncate on settings for each statement execute function gm_trg_sync_secret();

-- ---------- 2) los excluidos: las politicas solo preguntan si o no ----------
-- (gm_oculto(uuid) ya existe desde 086 y contesta si o no)
create or replace function gm_nombra_oculto(t text) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(t ~ gm_patron_ocultos(), false)
$$;
create or replace function gm_lista_oculta(p uuid[]) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(p && gm_ocultos(), false)
$$;
grant execute on function gm_nombra_oculto(text), gm_lista_oculta(uuid[]) to authenticated;

-- la condicion de cada politica (cond_rls), sacada de la de la vista cambiando las llamadas que devuelven ids o nombres por las de si o no
update gm_visibles_tablas set cond_rls =
  replace(replace(
    regexp_replace(coalesce(cond_rls, cond), 'coalesce\((\w+) <> all \(\(select public\.gm_ocultos\(\)\)::uuid\[\]\), true\)', '(not public.gm_oculto(\1))', 'g'),
    'not coalesce(body ~ (select public.gm_patron_ocultos()), false)', '(not public.gm_nombra_oculto(body))'),
    'not coalesce(jugadores && (select public.gm_ocultos())::uuid[], false)', '(not public.gm_lista_oculta(jugadores))');
do $$
declare t text;
begin
  select string_agg(tabla, ', ') into t from gm_visibles_tablas where cond_rls ~ 'gm_ocultos|gm_patron_ocultos';
  if t is not null then raise exception 'db/092: estas politicas aun llaman a gm_ocultos o gm_patron_ocultos: %', t; end if;
end $$;

-- solo las funciones de dentro (con permisos de dueno) pueden pedir los ids y los nombres
revoke all on function gm_ocultos(), gm_patron_ocultos() from public;
do $$ begin
  execute 'revoke all on function gm_ocultos(), gm_patron_ocultos() from anon, authenticated';
exception when others then null;
end $$;

select gm_visibles_rehacer();
select bump();
