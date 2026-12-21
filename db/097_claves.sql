-- 097 (21-12). Segunda pasada anti trampas: las contrasenas que inventa la app eran faciles de probar.
-- Va DESPUES de 096. Se puede ejecutar varias veces. Prueba: 097_prueba.sql (se deshace sola, acaba en "PRUEBA SUPERADA").
-- NO cambia ninguna contrasena ya puesta: solo las que se creen o se reinicien a partir de ahora.
--
-- QUE PASABA: admin_alta y admin_reset_pass daban palabra-palabra-numero de 3 cifras con listas de 10 palabras que estan en el repo:
-- 90.000 posibles, sacadas con random(). El usuario es el nombre en minusculas, asi que se podia ir probando hasta entrar como otro.
-- AHORA: el numero tiene 6 cifras (90 millones) y sale del azar fuerte de la base (jg_rand). Mismo aspecto.

create or replace function admin_reset_pass(p_player uuid) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare pw text; u text; n text;
begin
  if auth.uid() is null or not exists (select 1 from players where id = auth.uid() and is_admin) then
    raise exception 'Solo el admin puede cambiar contraseñas';
  end if;
  select username, name into u, n from players where id = p_player;
  if u is null then raise exception 'Ese jugador no existe'; end if;
  pw := (array['racha','jugada','penalti','remate','chilena','regate','golazo','parada','derbi','tribuna'])[1 + floor(jg_rand() * 10)::int]
     || '-' || (array['corona','nocaut','bote','cuota','combo','trofeo','tiro','pase','copa','liga'])[1 + floor(jg_rand() * 10)::int]
     || '-' || (100000 + floor(jg_rand() * 900000)::int)::text;
  update auth.users set encrypted_password = extensions.crypt(pw, extensions.gen_salt('bf')), updated_at = now() where id = p_player;
  if not found then raise exception 'Ese jugador no tiene cuenta'; end if;
  insert into pass_visible(player, pass, at) values (p_player, pw, now()) on conflict (player) do update set pass = excluded.pass, at = excluded.at;
  insert into pass_log(player, quien) values (p_player, 'admin');
  return jsonb_build_object('usuario', u, 'nombre', n, 'contrasena', pw);
end $$;

create or replace function admin_alta(p_nombre text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  n text := btrim(coalesce(p_nombre, ''));
  u text; pw text; col text; ini text; uid uuid;
begin
  if auth.uid() is null or not exists (select 1 from players where id = auth.uid() and is_admin) then
    raise exception 'Solo el admin puede añadir amigos';
  end if;
  if length(n) < 2 or length(n) > 20 then raise exception 'El nombre tiene que tener de 2 a 20 letras'; end if;
  u := lower(regexp_replace(translate(n, 'ÁÉÍÓÚÜÑáéíóúüñ', 'AEIOUUNaeiouun'), '[^A-Za-z0-9]', '', 'g'));
  if length(u) < 2 then raise exception 'Ese nombre no sirve como usuario'; end if;
  if exists (select 1 from players where username = u) or exists (select 1 from auth.users where email = u || '@apuestas.app') then
    raise exception 'Ya hay un jugador que se llama así';
  end if;
  ini := upper(left(u, 2));
  select 'c' || g into col from generate_series(1, 12) g where not exists (select 1 from players where color = 'c' || g) order by g limit 1;
  if col is null then raise exception 'No quedan colores libres'; end if;
  pw := (array['racha','jugada','penalti','remate','chilena','regate','golazo','parada','derbi','tribuna'])[1 + floor(jg_rand() * 10)::int]
     || '-' || (array['corona','nocaut','bote','cuota','combo','trofeo','tiro','pase','copa','liga'])[1 + floor(jg_rand() * 10)::int]
     || '-' || (100000 + floor(jg_rand() * 900000)::int)::text;
  uid := admin_create_player(u, n, ini, col, pw);
  insert into pass_visible(player, pass, at) values (uid, pw, now()) on conflict (player) do update set pass = excluded.pass, at = excluded.at;
  return jsonb_build_object('usuario', u, 'contrasena', pw, 'nombre', n, 'color', col);
end $$;

-- admin_reset_pass esta entre las funciones que no ven a los excluidos (086): hay que rehacer despues de redefinirla
select gm_visibles_rehacer();
select bump();
