-- Prueba de db/097_claves.sql, para el editor SQL de Supabase (va despues de 097). Con el admin y otro jugador de verdad que no este fuera.
-- Al final lanza un error A PROPOSITO para que se deshaga todo (tambien el cambio de contrasena): "PRUEBA SUPERADA".
do $$
declare
  jefe uuid := (select id from players where is_admin and not excluido order by created_at, id limit 1);
  otro uuid := (select p.id from players p join auth.users u on u.id = p.id where not p.excluido and not p.is_admin order by p.created_at, p.id limit 1);
  pw text;
begin
  if jefe is null or otro is null then raise exception 'FALLO: hacen falta el admin y otro jugador'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', jefe::text, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', jefe::text, true);
  pw := admin_reset_pass(otro) ->> 'contrasena';
  if pw !~ '^[a-z]+-[a-z]+-[0-9]{6}$' then raise exception 'FALLO: la contrasena nueva no es palabra-palabra-6 cifras'; end if;
  if not exists (select 1 from auth.users where id = otro and encrypted_password = extensions.crypt(pw, encrypted_password)) then raise exception 'FALLO: la contrasena que se ensena no es la que entra'; end if;
  if pg_get_functiondef('admin_alta(text)'::regprocedure) ~ 'random\(\)' then raise exception 'FALLO: admin_alta sigue con random()'; end if;
  if has_function_privilege('anon', 'admin_reset_pass(uuid)', 'execute') then raise exception 'FALLO: sin sesion se puede llamar a admin_reset_pass'; end if;
  raise exception 'PRUEBA SUPERADA: las contrasenas nuevas llevan 6 cifras al azar fuerte; las de antes no cambian';
end $$;
