-- 090 (PM 02-12: "las minas de 5 estan demasiado rotas, nerfealas"). Va despues de 084 (y de 086).
-- Mirado en la base antes de tocar nada (02-12): NO hay fallo que se aproveche. Las minas no salen de la base hasta acabar
-- (jg_minas_secreto sin lectura, mapa y semilla null en curso), las funciones internas (minas_fin, jg_abonar...) no se pueden
-- llamar desde la app, todos los pagos cuadran con stake x minas_mult, y quien mas juega a 5 minas pisa minas a su ritmo
-- (1801 casillas, 367 minas, se esperaban 384: normal). Lo que pasaba: muchisimo volumen a 5 minas retirandose a las 3 a 5
-- casillas, con apuestas de hasta 16.000 y una racha buena (devolvio el 99,5 % con la casa al 5 %; es suerte, no trampa).
-- El arreglo: la casa se queda mas con pocas minas. Multiplicador tras k buenas con m minas = casa(m) x C(25,k) / C(25-m,k),
-- en centimos hacia abajo, tope x1000, con casa(m) = 0,93 de 1 a 5 minas, 0,94 de 6 a 12 y 0,95 (como ahora) de 13 a 24.
-- Devuelve el 93 % con 1 a 5 minas (antes el 95 %), el 94 % con 6 a 12 y el 95 % con 13 a 24, se retire uno donde se retire
-- (menos el redondeo y el tope). Sube siempre con cada casilla y con mas minas. El cliente (minas.js, mult) lleva la misma tabla.
-- Las partidas a medias siguen: lo ya abierto vale lo que valia y cada casilla nueva paga con la tabla nueva.
-- No toca saldos ni partidas viejas. Se puede ejecutar varias veces. Prueba: db/090_prueba.sql ("PRUEBA SUPERADA").

create or replace function minas_casa(p_minas int) returns numeric
language sql immutable as $$
  select case when p_minas <= 5 then 0.93 when p_minas <= 12 then 0.94 else 0.95 end::numeric
$$;

-- Con enteros exactos (arriba 25 x 24 x ..., abajo (25-m) x (24-m) x ...) y una sola division entera al final: la version vieja
-- dividia en cada paso y a veces se quedaba un centimo corto (22 minas, 2 buenas daba x94,99 en vez de x95). minas.js hace lo mismo.
create or replace function minas_mult(p_minas int, p_k int) returns numeric
language plpgsql immutable as $$
declare a numeric := 1; b numeric := 1; i int;
begin
  if p_k is null or p_k <= 0 then return 1; end if;
  for i in 0 .. p_k - 1 loop a := a * (25 - i); b := b * (25 - p_minas - i); end loop;
  return (least(100000, div(round(minas_casa(p_minas) * 100) * a, b)) / 100)::numeric(10,2);   -- centimos hacia abajo, tope x1000
end $$;

-- como minas_mult: solo la usan las funciones de la base, la app no la llama
revoke all on function minas_casa(int) from public;
do $$ begin
  execute 'revoke all on function minas_casa(int) from anon, authenticated';
exception when others then null;
end $$;

-- comprobacion: 5 minas, 1 buena = 1,16 (antes 1,18); 5 minas, 4 buenas = 2,42 (antes 2,48); 10 minas, 1 buena = 1,56 (antes 1,58);
-- 24 minas, 1 buena = 23,75 (igual)
select minas_mult(5, 1) as cinco_una, minas_mult(5, 4) as cinco_cuatro, minas_mult(10, 1) as diez_una, minas_mult(24, 1) as veinticuatro_una;
