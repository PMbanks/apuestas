-- Prueba de db/092_acceso.sql, para el editor SQL de Supabase (va despues de 092). No ensena ni escribe la clave: solo la usa.
-- Comprueba: (1) la fila sync_secret no se puede borrar, renombrar, dejar null, vacia o corta, ni vaciar settings con truncate, y si cambiar por otra larga; una clave mala
-- no entra en sync_push; (2) la app (rol authenticated) ya no puede llamar a gm_ocultos ni a gm_patron_ocultos y si a las de si o no;
-- ninguna politica usa las dos de dentro; leyendo las tablas como la app no sale nadie de fuera (ni un aviso del chat que lo nombre).
-- Al final lanza un error A PROPOSITO para que se deshaga todo: "PRUEBA SUPERADA".
do $$
declare
  sec text := (select value #>> '{}' from settings where key = 'sync_secret');
  yo uuid := (select id from players where not excluido order by created_at, id limit 1);
  fuera uuid := (select id from players where excluido and length(name) >= 3 order by created_at, id limit 1);
  pat text; n int; t text; ok boolean;
begin
  if sec is null then raise exception 'FALLO: no hay clave del sincronizador'; end if;
  if yo is null then raise exception 'FALLO: no hay ningun jugador para probar'; end if;

  -- 1) la clave
  begin delete from settings where key = 'sync_secret'; raise exception 'FALLO: se puede borrar la clave';
  exception when others then if sqlerrm like 'FALLO%' then raise; end if; end;
  begin update settings set value = '""' where key = 'sync_secret'; raise exception 'FALLO: se puede dejar vacia';
  exception when others then if sqlerrm like 'FALLO%' then raise; end if; end;
  begin update settings set value = 'null'::jsonb where key = 'sync_secret'; raise exception 'FALLO: se puede dejar null';
  exception when others then if sqlerrm like 'FALLO%' then raise; end if; end;
  begin update settings set value = '"corta"' where key = 'sync_secret'; raise exception 'FALLO: se puede dejar corta';
  exception when others then if sqlerrm like 'FALLO%' then raise; end if; end;
  begin update settings set key = 'sync_secret_x' where key = 'sync_secret'; raise exception 'FALLO: se puede renombrar';
  exception when others then if sqlerrm like 'FALLO%' then raise; end if; end;
  begin truncate settings; raise exception 'FALLO: se puede vaciar settings con truncate';
  exception when others then if sqlerrm like 'FALLO%' then raise; end if; end;
  begin perform sync_push('', '[]'::jsonb); raise exception 'FALLO: sync_push acepta una clave vacia';
  exception when others then if sqlerrm like 'FALLO%' then raise; end if; end;
  begin perform sync_push(sec || 'x', '[]'::jsonb); raise exception 'FALLO: sync_push acepta una clave mala';
  exception when others then if sqlerrm like 'FALLO%' then raise; end if; end;
  perform sync_push(sec, '[]'::jsonb);                                         -- la buena sigue entrando
  update settings set value = to_jsonb(sec || '-otra') where key = 'sync_secret';   -- cambiarla por otra larga si (se deshace al final)
  if (select value #>> '{}' from settings where key = 'sync_secret') <> sec || '-otra' then raise exception 'FALLO: no se pudo cambiar la clave'; end if;
  update settings set value = to_jsonb(sec) where key = 'sync_secret';

  -- 2) los excluidos
  if has_function_privilege('authenticated', 'gm_ocultos()', 'execute') then raise exception 'FALLO: la app puede llamar a gm_ocultos'; end if;
  if has_function_privilege('authenticated', 'gm_patron_ocultos()', 'execute') then raise exception 'FALLO: la app puede llamar a gm_patron_ocultos'; end if;
  if has_function_privilege('anon', 'gm_ocultos()', 'execute') or has_function_privilege('anon', 'gm_patron_ocultos()', 'execute') then raise exception 'FALLO: anon puede llamarlas'; end if;
  if not has_function_privilege('authenticated', 'gm_oculto(uuid)', 'execute') or not has_function_privilege('authenticated', 'gm_nombra_oculto(text)', 'execute')
     or not has_function_privilege('authenticated', 'gm_lista_oculta(uuid[])', 'execute') then raise exception 'FALLO: la app no puede llamar a las de si o no'; end if;
  select string_agg(tablename, ', ') into t from pg_policies where schemaname = 'public' and coalesce(qual, '') ~ 'gm_ocultos|gm_patron_ocultos';
  if t is not null then raise exception 'FALLO: estas politicas usan gm_ocultos o gm_patron_ocultos: %', t; end if;
  select count(*) into n from pg_policies where schemaname = 'public' and policyname = 'gm_excluidos';
  if n < 5 then raise exception 'FALLO: solo hay % politicas gm_excluidos', n; end if;
  -- las vistas (las que leen las funciones de la app) siguen igual y funcionan
  perform set_config('request.jwt.claims', json_build_object('sub', yo::text, 'role', 'authenticated')::text, true);
  if jsonb_array_length(get_state() -> 'players') <> (select count(*) from players where not excluido) then raise exception 'FALLO: get_state no da a todos los que quedan'; end if;

  if fuera is not null then
    pat := gm_patron_ocultos();
    insert into chat(body) values ((select name from players where id = fuera) || ' gana 5 (aviso de prueba 092)');
    insert into chat(body) values ('Aviso de prueba 092 sin nadie de fuera');
    set local role authenticated;
    begin perform gm_ocultos(); raise exception 'FALLO: como la app se puede llamar a gm_ocultos';
    exception when insufficient_privilege then null; end;
    begin perform gm_patron_ocultos(); raise exception 'FALLO: como la app se puede llamar a gm_patron_ocultos';
    exception when insufficient_privilege then null; end;
    select count(*) into n from chat where body ~ pat;
    if n > 0 then raise exception 'FALLO: la app lee % avisos del chat que nombran a uno de fuera', n; end if;
    select count(*) into n from chat where body = 'Aviso de prueba 092 sin nadie de fuera';
    if n <> 1 then raise exception 'FALLO: la app no lee un aviso normal del chat'; end if;
    select count(*) into n from players where id = fuera;
    if n > 0 then raise exception 'FALLO: la app ve a uno de fuera en players'; end if;
    select count(*) into n from jg_feed where player = fuera;
    if n > 0 then raise exception 'FALLO: la app ve el feed de uno de fuera'; end if;
    ok := gm_oculto(fuera);
    if not ok then raise exception 'FALLO: gm_oculto no dice que esta fuera'; end if;
    reset role;
  end if;

  raise exception 'PRUEBA SUPERADA: la clave del sincronizador no se puede borrar, vaciar, acortar ni renombrar (y si cambiar por otra larga); la app ya no pide ids ni nombres de los de fuera, las politicas solo preguntan si o no y siguen sin ensenarlos';
end $$;
