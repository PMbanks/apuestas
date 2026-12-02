-- 091 (PM 02-12). SUBASTA DE CONTAINERS. Sustituye a la Subasta a ciegas (089) en la pestana Subasta.
-- PM: "haz que sea por ejemplo un container y que se pueda pujar, luego lo que hay dentro se puede vender, que haya diferentes precios y
--      que no se repitan siempre los precios, que haya cosas algo mas escondidas... solo se podra hacer para 2 personas minimo, no se
--      podra hacer solo. Cambialo por el auction de ahora".
-- Va DESPUES de 089 (y de 086, 085, 077, 073, 010). Se puede ejecutar varias veces. Prueba: 091_prueba.sql (se deshace sola).
--
-- COMO VA (como Storage Wars, Bid Wars o Storage Hunter: un vistazo desde la puerta, pujas a la vista, y luego a vender lo que hay)
--   1. MESA. Cualquiera abre un container de un tema (garaje, almacen, naviera, lujo, misterio). La base lo llena YA, en secreto
--      (ct_objetos, sin permisos para la app), y todos ven el VISTAZO: la puerta entreabierta, unas cosas a la vista (nombre y estado,
--      sin precio), otras bajo una lona (solo una silueta y una pista) y otras en cajas cerradas (solo el tamano). Las pistas, las
--      siluetas y los tamanos son de adorno: no dicen lo que vale lo de debajo (si lo dijeran se podria abrir y abrir containers
--      hasta ver una buena senal). Solo una mesa o subasta a la vez.
--   2. MINIMO 2. La subasta solo empieza con 2 o mas sentados en la mesa (sin contar a los excluidos de 086); nadie puede jugarla solo.
--      La mesa que no empieza en ct_mesa_min (5) minutos caduca y no pasa nada.
--   3. PUJAS A LA VISTA, de subida. Primera puja: al menos la SALIDA. Cada puja sube al menos ct_paso_pct (5 %, minimo 5) y como mucho
--      ct_tope_x (4) veces la salida (y 100.000). Cada puja deja el reloj en al menos ct_reloj_puja (10 s); al empezar, ct_reloj_ini
--      (25 s). Quien va ganando no puede pujar otra vez contra si mismo. Solo pujan los sentados; se puede sentar gente mientras.
--   4. DINERO RETENIDO (ahora las pujas se ven, asi que se puede): al pujar se cobra la puja ENTERA en el ledger (jg_cobrar: mismo
--      candado y misma comprobacion de saldo que todo lo que gasta, nunca mas de lo que tienes) y a quien iba ganando se le devuelve
--      la suya en la misma transaccion. Al cerrar, la puja retenida del ganador ES el pago: no se cobra nada mas. Los que pierden quedan
--      a cero. kind 'container' (retener y devolver). Todo bajo el candado de la fila de la subasta (for update): una puja cada vez.
--   5. CIERRE (cuando alguien mira o puja, como la ruleta): con puja -> 'vendido', los objetos pasan al ganador ('garaje'); sin pujas
--      -> 'desierto' y no se mueve nada. Una segunda llamada ve el estado cambiado y no hace nada.
--   6. VENDER. Al cerrar se ve todo lo que habia (precio, rareza y estado) para todos. El ganador vende cada cosa (o todas) por su
--      precio: ct_vender pasa cada objeto de 'garaje' a 'vendido' con un UPDATE condicional y paga ese precio una vez (kind
--      'container_venta'). Lo que no vende se queda en su garaje con el mismo precio (no se vuelve a tirar: no se puede esperar a un
--      precio mejor).
--   7. PRECIOS QUE NO SE REPITEN: cada objeto tiene una base (de un catalogo propio para la chatarra y lo comun, y los objetos de Lujo
--      de cs_items para lo raro y las joyas, segun el tema), por su ESTADO (roto 0,35, usado 0,75, bueno 1, como nuevo 1,2) y por el
--      MERCADO del dia (0,80 a 1,25 al azar). Todo con jg_rand (azar fuerte) en la base.
--   8. LA CASA (ct_margen_pct = 6 %): la SALIDA es lo que valen las cosas a la vista (su precio de verdad) mas lo que valen DE MEDIA
--      las tapadas segun como estan tapadas (lona o caja, con las probabilidades de cada rareza), por 1,06. Ganar a la salida devuelve
--      de media el 94,3 %; pujar mas, menos. Como la salida ya cuenta lo que se ve, abrir containers hasta ver uno bueno no sirve.
--   9. AVISO: al abrir la mesa entra una fila en jg_feed (juego 'container', cantidad 0): "X abre un container".
--  10. La Subasta a ciegas (089) se cierra: sb_crear ya no abre subastas (sb_rondas y su historial se quedan como estan).

insert into settings(key, value) values ('ct_margen_pct', '6'), ('ct_paso_pct', '5'), ('ct_tope_x', '4'), ('ct_reloj_ini', '25'),
  ('ct_reloj_puja', '10'), ('ct_mesa_min', '5')
on conflict (key) do nothing;
insert into jg_pulso(juego) values ('container') on conflict (juego) do nothing;

-- ---------- los temas ----------
create table if not exists ct_temas (
  tema text primary key,
  nombre text not null, nombre_en text not null,
  color text not null,
  n_min int not null, n_max int not null,
  p_chatarra numeric not null, p_comun numeric not null, p_raro numeric not null, p_joya numeric not null,
  cajas text[] not null,                      -- patrones (like) de las cajas de Lujo de donde salen lo raro y las joyas
  pistas text[] not null, pistas_en text[] not null,
  orden int not null default 0
);
insert into ct_temas values
  ('garaje', 'Garaje', 'Garage', '#c2410c', 5, 7, 0.55, 0.32, 0.11, 0.02,
   array['lujo-motor', 'lujo-motos', 'lujo-coches', 'lujo-ed-german-engine', 'lujo-ed-heritage-motors', 'lujo-ed-american-driver', 'lujo-patinetes', 'lujo-tecnologia-basica'],
   array['Huele a gasolina y a goma vieja', 'Hay manchas de aceite en el suelo', 'Alguien dejo las llaves puestas', 'Se oye algo metalico al mover la lona'],
   array['Smells of petrol and old rubber', 'There are oil stains on the floor', 'Someone left the keys in', 'Something metallic clinks under the tarp'], 1),
  ('almacen', 'Almacén', 'Warehouse', '#2563eb', 6, 8, 0.45, 0.38, 0.14, 0.03,
   array['lujo-tecnologia%', 'lujo-gaming', 'lujo-camaras', 'lujo-ed-pro-setup', 'lujo-ed-streamer-setup', 'lujo-ed-10-gaming', 'lujo-ed-xbox-vs-playstation', 'lujo-ed-5-console-legends', 'lujo-ed-only-mac', 'lujo-ed-cinematic-view'],
   array['Cajas apiladas hasta el techo', 'Hay cables por todas partes', 'Polvo de anos encima de todo', 'Una etiqueta dice FRAGIL'],
   array['Boxes stacked to the ceiling', 'Cables everywhere', 'Years of dust on everything', 'A label says FRAGILE'], 2),
  ('naviera', 'Naviera', 'Shipping', '#0f766e', 6, 8, 0.40, 0.38, 0.18, 0.04,
   array['lujo-zapatillas%', 'lujo-streetwear', 'lujo-moda-calle', 'lujo-ed-nike', 'lujo-ed-jordan', 'lujo-ed-street-soles', 'lujo-patinetes', 'lujo-gafas', 'lujo-viajes'],
   array['Viene de un puerto lejano', 'Huele a mar y a carton mojado', 'Los papeles de aduana estan rotos', 'Nadie reclamo este envio'],
   array['It came from a faraway port', 'Smells of sea and wet cardboard', 'The customs papers are torn', 'Nobody claimed this shipment'], 3),
  ('lujo', 'Lujo', 'Luxury', '#b45309', 5, 7, 0.30, 0.35, 0.27, 0.08,
   array['lujo-relojes%', 'lujo-joyas', 'lujo-moda-joyas', 'lujo-bolsos', 'lujo-perfumes', 'lujo-oro', 'lujo-ed-1-patek', 'lujo-ed-master-of-time', 'lujo-ed-rado-vs-tudor', 'lujo-ed-cartier-treasure', 'lujo-ed-pandora', 'lujo-ed-1-louis-vuitton', 'lujo-ed-chanel-prestige', 'lujo-ed-birkin-addict', 'lujo-ed-100-bags', 'lujo-ed-1-versace'],
   array['Era de una mansion embargada', 'Huele a perfume caro', 'Hay estuches de terciopelo', 'El candado era de oro'],
   array['It belonged to a repossessed mansion', 'Smells of expensive perfume', 'There are velvet cases', 'The padlock was gold'], 5),
  ('misterio', 'Misterio', 'Mystery', '#7c3aed', 5, 8, 0.55, 0.20, 0.15, 0.10,
   array['lujo-cartas', 'lujo-cripto', 'lujo-oro', 'lujo-ed-gold-digger', 'lujo-ed-fortune-box', 'lujo-ed-legendary-pulls', 'lujo-ed-5-pokemon', 'lujo-ed-panini', 'lujo-%'],
   array['Nadie sabe de quien era', 'La puerta estaba soldada', 'Dentro hay una nota que dice NO ABRIR', 'Lleva cerrado veinte anos'],
   array['Nobody knows whose it was', 'The door was welded shut', 'Inside there is a note saying DO NOT OPEN', 'It has been locked for twenty years'], 4)
on conflict (tema) do update set nombre = excluded.nombre, nombre_en = excluded.nombre_en, color = excluded.color, n_min = excluded.n_min,
  n_max = excluded.n_max, p_chatarra = excluded.p_chatarra, p_comun = excluded.p_comun, p_raro = excluded.p_raro, p_joya = excluded.p_joya,
  cajas = excluded.cajas, pistas = excluded.pistas, pistas_en = excluded.pistas_en, orden = excluded.orden;

-- ---------- el catalogo de chatarra y cosas comunes (lo raro y las joyas salen de cs_items de Lujo) ----------
create table if not exists ct_catalogo (
  id text primary key,
  nombre text not null, nombre_en text not null, icono text not null,
  rareza text not null check (rareza in ('chatarra', 'comun')),
  temas text[] not null,
  base_min int not null, base_max int not null
);
insert into ct_catalogo values
  ('neumatico', 'Neumático pinchado', 'Flat tyre', '🛞', 'chatarra', array['garaje', 'misterio'], 3, 25),
  ('pintura', 'Lata de pintura seca', 'Dried paint can', '🪣', 'chatarra', array['garaje', 'almacen'], 2, 15),
  ('tornillos', 'Caja de tornillos', 'Box of screws', '🔩', 'chatarra', array['garaje', 'almacen'], 4, 22),
  ('silla', 'Silla rota', 'Broken chair', '🪑', 'chatarra', array['almacen', 'garaje', 'misterio'], 3, 30),
  ('bombilla', 'Bombillas fundidas', 'Burnt bulbs', '💡', 'chatarra', array['almacen'], 2, 12),
  ('revistas', 'Revistas viejas', 'Old magazines', '📰', 'chatarra', array['almacen', 'misterio'], 2, 20),
  ('peluche', 'Peluche gastado', 'Worn teddy bear', '🧸', 'chatarra', array['misterio', 'naviera'], 3, 28),
  ('cables', 'Cables enredados', 'Tangled cables', '🔌', 'chatarra', array['almacen'], 2, 18),
  ('paraguas', 'Paraguas roto', 'Broken umbrella', '☂️', 'chatarra', array['misterio', 'naviera'], 2, 14),
  ('botas', 'Botas embarradas', 'Muddy boots', '🥾', 'chatarra', array['garaje', 'naviera'], 4, 35),
  ('maceta', 'Maceta agrietada', 'Cracked flower pot', '🪴', 'chatarra', array['misterio'], 2, 16),
  ('vhs', 'Cintas VHS', 'VHS tapes', '📼', 'chatarra', array['almacen', 'misterio'], 3, 30),
  ('calcetines', 'Calcetines sueltos', 'Odd socks', '🧦', 'chatarra', array['naviera', 'misterio'], 1, 10),
  ('gafas_gas', 'Gafas de gasolinera', 'Gas station sunglasses', '🕶️', 'chatarra', array['naviera', 'lujo'], 3, 20),
  ('bolso_falso', 'Bolso de imitación', 'Knock-off handbag', '👜', 'chatarra', array['lujo'], 5, 40),
  ('reloj_falso', 'Reloj de imitación', 'Fake watch', '⌚', 'chatarra', array['lujo', 'misterio'], 4, 38),
  ('perchas', 'Perchas doradas', 'Gold-painted hangers', '🪝', 'chatarra', array['lujo', 'almacen'], 2, 18),
  ('carton', 'Caja de cartón vacía', 'Empty cardboard box', '📦', 'chatarra', array['garaje', 'almacen', 'naviera', 'lujo', 'misterio'], 1, 8),
  ('herramientas', 'Caja de herramientas', 'Toolbox', '🧰', 'comun', array['garaje', 'almacen'], 60, 180),
  ('bici', 'Bicicleta vieja', 'Old bicycle', '🚲', 'comun', array['garaje', 'naviera'], 80, 220),
  ('taladro', 'Taladro', 'Power drill', '🛠️', 'comun', array['garaje'], 50, 150),
  ('guitarra', 'Guitarra eléctrica', 'Electric guitar', '🎸', 'comun', array['almacen', 'misterio'], 80, 220),
  ('radio', 'Radio antigua', 'Vintage radio', '📻', 'comun', array['almacen', 'misterio'], 40, 160),
  ('tele', 'Televisor de tubo', 'Tube TV', '📺', 'comun', array['almacen'], 30, 120),
  ('retro', 'Consola retro', 'Retro console', '🕹️', 'comun', array['almacen', 'naviera'], 90, 220),
  ('camara', 'Cámara de fotos', 'Film camera', '📷', 'comun', array['almacen', 'lujo'], 70, 200),
  ('patines', 'Patines', 'Roller skates', '🛼', 'comun', array['naviera'], 40, 130),
  ('balon', 'Balón firmado', 'Signed football', '⚽', 'comun', array['misterio', 'naviera'], 50, 220),
  ('vinilos', 'Discos de vinilo', 'Vinyl records', '💿', 'comun', array['almacen', 'misterio'], 40, 180),
  ('skate', 'Monopatín', 'Skateboard', '🛹', 'comun', array['naviera'], 40, 140),
  ('maleta', 'Maleta de piel', 'Leather suitcase', '🧳', 'comun', array['naviera', 'lujo'], 50, 170),
  ('perfume', 'Perfume a medias', 'Half-used perfume', '🧴', 'comun', array['lujo'], 60, 200),
  ('panuelo', 'Pañuelo de seda', 'Silk scarf', '🧣', 'comun', array['lujo'], 40, 150),
  ('casco', 'Casco de moto', 'Motorbike helmet', '⛑️', 'comun', array['garaje'], 50, 160),
  ('bateria', 'Batería de coche', 'Car battery', '🔋', 'comun', array['garaje'], 40, 120),
  ('trofeo', 'Trofeo antiguo', 'Old trophy', '🏆', 'comun', array['misterio', 'almacen'], 30, 150),
  ('telefono', 'Teléfono de rueda', 'Rotary phone', '☎️', 'comun', array['misterio', 'almacen'], 30, 110),
  ('buceo', 'Equipo de buceo', 'Diving gear', '🤿', 'comun', array['naviera'], 30, 90),
  ('cuadro', 'Cuadro al óleo', 'Oil painting', '🖼️', 'comun', array['lujo', 'misterio'], 60, 220)
on conflict (id) do update set nombre = excluded.nombre, nombre_en = excluded.nombre_en, icono = excluded.icono, rareza = excluded.rareza,
  temas = excluded.temas, base_min = excluded.base_min, base_max = excluded.base_max;

-- ---------- las subastas, lo que hay dentro, la mesa y las pujas ----------
create table if not exists ct_rondas (
  id bigint generated always as identity primary key,
  tema text not null references ct_temas,
  creador uuid not null references players on delete cascade,
  creada timestamptz not null default clock_timestamp(),
  caduca timestamptz not null,                              -- la mesa, si no empieza
  empezo timestamptz,
  cierra timestamptz,                                       -- el reloj de las pujas
  reserva int not null check (reserva >= 1),
  esperado numeric not null,                                -- lo que vale de media lo de dentro (sin el margen)
  pista text not null, pista_en text not null,
  estado text not null default 'mesa' check (estado in ('mesa', 'pujas', 'vendido', 'desierto', 'caducado')),
  lider uuid references players on delete set null,
  puja int,
  ganador uuid references players on delete set null,
  pago int,
  cerrada timestamptz
);
create unique index if not exists ct_rondas_una_viva on ct_rondas ((true)) where estado in ('mesa', 'pujas');

create table if not exists ct_objetos (
  id bigint generated always as identity primary key,
  ronda bigint not null references ct_rondas on delete cascade,
  slot int not null,
  origen text not null,                                     -- id de ct_catalogo o de cs_items
  nombre text not null, nombre_en text not null,
  icono text, imagen text,
  rareza text not null check (rareza in ('chatarra', 'comun', 'raro', 'joya')),
  cond text not null check (cond in ('roto', 'usado', 'bueno', 'nuevo')),
  mercado numeric not null,
  precio int not null check (precio >= 1),
  clase text not null check (clase in ('vista', 'lona', 'caja')),
  forma text, tam text,                                     -- lona: silueta; caja: tamano (de adorno)
  dueno uuid references players on delete set null,
  estado text not null default 'dentro' check (estado in ('dentro', 'garaje', 'vendido', 'perdido')),
  vendido timestamptz,
  unique (ronda, slot)
);
create index if not exists ct_objetos_dueno on ct_objetos (dueno, estado);

create table if not exists ct_dentro (
  ronda bigint not null references ct_rondas on delete cascade,
  player uuid not null references players on delete cascade,
  entro timestamptz not null default clock_timestamp(),
  primary key (ronda, player)
);

create table if not exists ct_pujas (
  id bigint generated always as identity primary key,
  ronda bigint not null references ct_rondas on delete cascade,
  player uuid not null references players on delete cascade,
  cantidad int not null check (cantidad >= 1),
  creada timestamptz not null default clock_timestamp()
);
create index if not exists ct_pujas_ronda on ct_pujas (ronda, id desc);

alter table ct_temas enable row level security;
alter table ct_catalogo enable row level security;
alter table ct_rondas enable row level security;
alter table ct_objetos enable row level security;
alter table ct_dentro enable row level security;
alter table ct_pujas enable row level security;
revoke all on ct_temas, ct_catalogo, ct_rondas, ct_objetos, ct_dentro, ct_pujas from public, anon, authenticated;

-- ---------- probabilidades fijas (las mismas para el generador y para la salida) ----------
create or replace function ct_cond_f(c text) returns numeric language sql immutable as $$
  select case c when 'roto' then 0.35 when 'usado' then 0.75 when 'bueno' then 1.0 else 1.2 end
$$;
-- E[estado] = 0,15*0,35 + 0,45*0,75 + 0,30*1 + 0,10*1,2 = 0,81 ; E[mercado] = (0,80 + 1,25) / 2 = 1,025
create or replace function ct_factor_medio() returns numeric language sql immutable as $$ select 0.81 * 1.025 $$;
-- como se tapa cada rareza: (vista, lona, caja)
create or replace function ct_w(r text, c text) returns numeric language sql immutable as $$
  select (case r when 'chatarra' then array[0.65, 0.30, 0.05] when 'comun' then array[0.45, 0.35, 0.20]
                 when 'raro' then array[0.25, 0.35, 0.40] else array[0.10, 0.30, 0.60] end)[case c when 'vista' then 1 when 'lona' then 2 else 3 end]
$$;

-- lo raro y las joyas de un tema: objetos de las cajas de Lujo del tema con su valor dentro de la banda
create or replace function ct_pool(p_tema text, p_rareza text) returns table (id text, nombre text, imagen text, base int)
language sql stable security definer set search_path = public as $$
  with b as (select case p_rareza when 'raro' then 150 else 600 end as lo, case p_rareza when 'raro' then 599 else 4000 end as hi),
       t as (select * from ct_temas where tema = p_tema),
       x as (select distinct i.id, i.name, i.image, i.price[1] as base
               from cs_items i join cs_case_items ci on ci.item_id = i.id join cs_cases c on c.id = ci.case_id, t, b
              where c.cat = 'lujo' and c.id like any (t.cajas) and i.price[1] between b.lo and b.hi)
  select x.id, x.name, x.image, x.base from x
  union all   -- por si un tema se queda sin nada en la banda: cualquier objeto de Lujo de la banda
  select i.id, i.name, i.image, i.price[1] from cs_items i, b
   where not exists (select 1 from x) and i.id like 'lujo%' and i.price[1] between b.lo and b.hi
$$;

-- lo que vale de media una cosa de una rareza en un tema (base media por el estado y el mercado medios)
create or replace function ct_ev_rareza(p_tema text, p_rareza text) returns numeric
language sql stable security definer set search_path = public as $$
  select ct_factor_medio() * case when p_rareza in ('chatarra', 'comun')
    then (select avg((base_min + base_max) / 2.0) from ct_catalogo where rareza = p_rareza and p_tema = any (temas))
    else (select avg(base) from ct_pool(p_tema, p_rareza)) end
$$;

-- lo que vale de media una cosa tapada asi (lona o caja) en un tema
create or replace function ct_ev_clase(p_tema text, p_clase text) returns numeric
language sql stable security definer set search_path = public as $$
  with t as (select * from ct_temas where tema = p_tema),
       r as (select 'chatarra' as r, t.p_chatarra as p from t union all select 'comun', t.p_comun from t
             union all select 'raro', t.p_raro from t union all select 'joya', t.p_joya from t)
  select sum(r.p * ct_w(r.r, p_clase) * ct_ev_rareza(p_tema, r.r)) / nullif(sum(r.p * ct_w(r.r, p_clase)), 0) from r
$$;

-- ---------- llenar un container (en secreto) ----------
create or replace function ct_llenar(p_id bigint, p_tema text) returns numeric
language plpgsql volatile security definer set search_path = public as $$
declare t ct_temas; n int; k int; x double precision; rar text; cond text; clase text; merc numeric; base int; c record;
  esp numeric := 0; formas text[] := array['alargado', 'redondo', 'alto', 'plano', 'bulto']; tams text[] := array['pequena', 'mediana', 'grande'];
  wv numeric; wl numeric; ev_l numeric; ev_c numeric;
begin
  select * into t from ct_temas where tema = p_tema;
  ev_l := ct_ev_clase(p_tema, 'lona'); ev_c := ct_ev_clase(p_tema, 'caja');
  n := t.n_min + floor(jg_rand() * (t.n_max - t.n_min + 1))::int;
  for k in 1..n loop
    x := jg_rand();
    rar := case when x < t.p_chatarra then 'chatarra' when x < t.p_chatarra + t.p_comun then 'comun'
                when x < t.p_chatarra + t.p_comun + t.p_raro then 'raro' else 'joya' end;
    x := jg_rand();
    cond := case when x < 0.15 then 'roto' when x < 0.60 then 'usado' when x < 0.90 then 'bueno' else 'nuevo' end;
    merc := round((0.80 + 0.45 * jg_rand())::numeric, 3);
    x := jg_rand(); wv := ct_w(rar, 'vista'); wl := ct_w(rar, 'lona');
    clase := case when x < wv then 'vista' when x < wv + wl then 'lona' else 'caja' end;
    if rar in ('chatarra', 'comun') then
      select * into c from ct_catalogo where rareza = rar and p_tema = any (temas) order by jg_rand() limit 1;
      base := c.base_min + floor(jg_rand() * (c.base_max - c.base_min + 1))::int;
      insert into ct_objetos(ronda, slot, origen, nombre, nombre_en, icono, imagen, rareza, cond, mercado, precio, clase, forma, tam)
        values (p_id, k, c.id, c.nombre, c.nombre_en, c.icono, null, rar, cond, merc, greatest(1, round(base * ct_cond_f(cond) * merc))::int, clase,
                case when clase = 'lona' then formas[1 + floor(jg_rand() * 5)::int] end, case when clase = 'caja' then tams[1 + floor(jg_rand() * 3)::int] end);
    else
      select * into c from ct_pool(p_tema, rar) order by jg_rand() limit 1;
      insert into ct_objetos(ronda, slot, origen, nombre, nombre_en, icono, imagen, rareza, cond, mercado, precio, clase, forma, tam)
        values (p_id, k, c.id, c.nombre, c.nombre, null, c.imagen, rar, cond, merc, greatest(1, round(c.base * ct_cond_f(cond) * merc))::int, clase,
                case when clase = 'lona' then formas[1 + floor(jg_rand() * 5)::int] end, case when clase = 'caja' then tams[1 + floor(jg_rand() * 3)::int] end);
    end if;
    -- lo que vale de media: lo que se ve, por su precio; lo tapado, por lo que vale de media tapado asi
    if clase = 'vista' then esp := esp + (select o.precio from ct_objetos o where o.ronda = p_id and o.slot = k);
    else esp := esp + case clase when 'lona' then ev_l else ev_c end; end if;
  end loop;
  return esp;
end $$;

-- ---------- cerrar (si toca) ----------
create or replace function ct_cerrar(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare r ct_rondas;
begin
  select * into r from ct_rondas where id = p_id for update;
  if not found then return; end if;
  if r.estado = 'mesa' and jg_ahora() >= r.caduca then
    update ct_rondas set estado = 'caducado', cerrada = jg_ahora() where id = p_id;
    update ct_objetos set estado = 'perdido' where ronda = p_id and estado = 'dentro';
    perform jg_late('container'); return;
  end if;
  if r.estado <> 'pujas' or jg_ahora() < r.cierra then return; end if;
  if r.lider is null then
    update ct_rondas set estado = 'desierto', cerrada = jg_ahora() where id = p_id;
    update ct_objetos set estado = 'perdido' where ronda = p_id and estado = 'dentro';
  else
    -- la puja retenida del lider ya esta en el ledger: es el pago. No se cobra nada mas
    update ct_rondas set estado = 'vendido', ganador = r.lider, pago = r.puja, cerrada = jg_ahora() where id = p_id;
    update ct_objetos set estado = 'garaje', dueno = r.lider where ronda = p_id and estado = 'dentro';
  end if;
  perform jg_late('container');
  perform bump();
end $$;

-- ---------- lo que ve la app de una subasta ----------
-- mientras esta viva: solo el vistazo (lo de la vista sin precio; lo tapado sin nada que lo delate). Al cerrar: todo
create or replace function ct_ronda_j(r ct_rondas, me uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('id', r.id, 'tema', r.tema, 'nombre', t.nombre, 'nombre_en', t.nombre_en, 'color', t.color,
      'creador', r.creador, 'creada', r.creada, 'caduca', r.caduca, 'empezo', r.empezo, 'cierra', r.cierra, 'reserva', r.reserva,
      'paso', greatest(5, ceil(coalesce(r.puja, r.reserva) * cs_ajuste_n('ct_paso_pct', 5) / 100))::int,
      'tope', least(100000, r.reserva * cs_ajuste_n('ct_tope_x', 4))::int,
      'pista', r.pista, 'pista_en', r.pista_en, 'estado', r.estado, 'lider', r.lider, 'puja', r.puja, 'ganador', r.ganador, 'pago', r.pago,
      'cerrada', r.cerrada, 'n', (select count(*) from ct_objetos o where o.ronda = r.id),
      'dentro', (select coalesce(jsonb_agg(d.player order by d.entro, d.player), '[]'::jsonb) from ct_dentro d where d.ronda = r.id and not gm_oculto(d.player)),
      'pujas', (select coalesce(jsonb_agg(jsonb_build_object('player', p.player, 'cantidad', p.cantidad, 'creada', p.creada) order by p.id desc), '[]'::jsonb)
                  from (select * from ct_pujas p0 where p0.ronda = r.id and not gm_oculto(p0.player) order by p0.id desc limit 12) p),
      'objetos', (select coalesce(jsonb_agg(case when r.estado in ('mesa', 'pujas') then
                     case o.clase when 'vista' then jsonb_build_object('slot', o.slot, 'clase', 'vista', 'nombre', o.nombre, 'nombre_en', o.nombre_en,
                                                                      'icono', o.icono, 'imagen', o.imagen, 'cond', o.cond)
                                  when 'lona' then jsonb_build_object('slot', o.slot, 'clase', 'lona', 'forma', o.forma)
                                  else jsonb_build_object('slot', o.slot, 'clase', 'caja', 'tam', o.tam) end
                   else jsonb_build_object('id', o.id, 'slot', o.slot, 'clase', o.clase, 'forma', o.forma, 'tam', o.tam, 'nombre', o.nombre,
                     'nombre_en', o.nombre_en, 'icono', o.icono, 'imagen', o.imagen, 'cond', o.cond, 'rareza', o.rareza, 'precio', o.precio,
                     'estado', o.estado) end order by o.slot), '[]'::jsonb) from ct_objetos o where o.ronda = r.id))
  from ct_temas t where t.tema = r.tema
$$;

-- ---------- lo que pinta la app ----------
create or replace function ct_estado() returns jsonb
language plpgsql volatile security definer set search_path = public as $$
declare me uuid := jg_yo(); r ct_rondas;
begin
  if not is_player() then raise exception 'Tienes que entrar primero'; end if;
  for r in select * from ct_rondas where estado in ('mesa', 'pujas') loop perform ct_cerrar(r.id); end loop;
  select * into r from ct_rondas order by id desc limit 1;
  return jsonb_build_object('now', jg_ahora(), 'saldo', jg_saldo(me),
    'temas', (select jsonb_agg(jsonb_build_object('tema', t.tema, 'nombre', t.nombre, 'nombre_en', t.nombre_en, 'color', t.color, 'n_min', t.n_min, 'n_max', t.n_max) order by t.orden) from ct_temas t),
    'ronda', case when r.id is null or (r.estado = 'caducado' and r.cerrada < jg_ahora() - interval '2 minutes') then null else ct_ronda_j(r, me) end,
    'garaje', (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'ronda', o.ronda, 'nombre', o.nombre, 'nombre_en', o.nombre_en, 'icono', o.icono,
                 'imagen', o.imagen, 'cond', o.cond, 'rareza', o.rareza, 'precio', o.precio) order by o.precio desc), '[]'::jsonb)
               from ct_objetos o where o.dueno = me and o.estado = 'garaje'),
    'historial', (select coalesce(jsonb_agg(jsonb_build_object('id', h.id, 'tema', h.tema, 'estado', h.estado, 'ganador', h.ganador, 'pago', h.pago,
                    'valor', (select coalesce(sum(o.precio), 0) from ct_objetos o where o.ronda = h.id),
                    'mejor', (select jsonb_build_object('nombre', o.nombre, 'nombre_en', o.nombre_en, 'icono', o.icono, 'imagen', o.imagen, 'rareza', o.rareza, 'precio', o.precio)
                                from ct_objetos o where o.ronda = h.id order by o.precio desc limit 1),
                    'n', (select count(*) from ct_objetos o where o.ronda = h.id), 'cerrada', h.cerrada) order by h.id desc), '[]'::jsonb)
                  from (select * from ct_rondas x where x.estado in ('vendido', 'desierto') and x.id <> coalesce(r.id, 0)
                          and not gm_oculto(x.ganador) order by x.id desc limit 8) h));
end $$;

-- ---------- abrir un container (la mesa) ----------
create or replace function ct_crear(p_tema text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := jg_yo(); t ct_temas; r ct_rondas; esp numeric; k int;
begin
  if not is_player() then raise exception 'Tienes que entrar primero'; end if;
  perform pg_advisory_xact_lock(hashtext('ct_rondas'));
  for r in select * from ct_rondas where estado in ('mesa', 'pujas') loop perform ct_cerrar(r.id); end loop;
  if exists (select 1 from ct_rondas where estado in ('mesa', 'pujas')) then raise exception 'Ya hay un container en marcha: entra en ese'; end if;
  select * into t from ct_temas where tema = p_tema;
  if t.tema is null then raise exception 'Ese container no existe'; end if;
  k := 1 + floor(jg_rand() * cardinality(t.pistas))::int;
  insert into ct_rondas(tema, creador, caduca, reserva, esperado, pista, pista_en)
    values (t.tema, me, jg_ahora() + make_interval(mins => greatest(1, least(30, cs_ajuste_n('ct_mesa_min', 5)::int))), 1, 0, t.pistas[k], t.pistas_en[k])
    returning * into r;
  esp := ct_llenar(r.id, t.tema);
  update ct_rondas set esperado = round(esp, 2), reserva = greatest(1, ceil(esp * (1 + cs_ajuste_n('ct_margen_pct', 6) / 100)))::int where id = r.id;
  insert into ct_dentro(ronda, player) values (r.id, me);
  insert into jg_feed(player, juego, stake) values (me, 'container', 0);
  perform jg_late('container');
  return ct_estado();
end $$;

-- ---------- sentarse / levantarse ----------
create or replace function ct_sentar(p_id bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := jg_yo(); r ct_rondas;
begin
  if not is_player() then raise exception 'Tienes que entrar primero'; end if;
  perform ct_cerrar(p_id);
  select * into r from ct_rondas where id = p_id for update;
  if not found or r.estado not in ('mesa', 'pujas') then raise exception 'Ese container ya no está'; end if;
  insert into ct_dentro(ronda, player) values (p_id, me) on conflict do nothing;
  perform jg_late('container');
  return ct_estado();
end $$;

create or replace function ct_levantar(p_id bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := jg_yo(); r ct_rondas;
begin
  if not is_player() then raise exception 'Tienes que entrar primero'; end if;
  select * into r from ct_rondas where id = p_id for update;
  if not found or r.estado <> 'mesa' then raise exception 'Con la subasta empezada no te puedes levantar'; end if;
  delete from ct_dentro where ronda = p_id and player = me;
  perform jg_late('container');
  return ct_estado();
end $$;

-- ---------- empezar: solo con 2 o mas en la mesa ----------
create or replace function ct_empezar(p_id bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := jg_yo(); r ct_rondas; n int;
begin
  if not is_player() then raise exception 'Tienes que entrar primero'; end if;
  perform ct_cerrar(p_id);
  select * into r from ct_rondas where id = p_id for update;
  if not found or r.estado <> 'mesa' then raise exception 'Ese container ya no está en la mesa'; end if;
  if not exists (select 1 from ct_dentro where ronda = p_id and player = me) then raise exception 'Siéntate primero'; end if;
  select count(*) into n from ct_dentro d where d.ronda = p_id and not gm_oculto(d.player);
  if n < 2 then raise exception 'Hacen falta al menos 2 en la mesa'; end if;
  update ct_rondas set estado = 'pujas', empezo = jg_ahora(),
    cierra = jg_ahora() + make_interval(secs => greatest(10, least(120, cs_ajuste_n('ct_reloj_ini', 25)::int))) where id = p_id;
  perform jg_late('container');
  return ct_estado();
end $$;

-- ---------- pujar: se retiene la puja entera y se devuelve la del que iba ganando ----------
create or replace function ct_pujar(p_id bigint, p_cantidad int) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := jg_yo(); r ct_rondas; minimo int; tope int; n int;
begin
  if not is_player() then raise exception 'Tienes que entrar primero'; end if;
  perform ct_cerrar(p_id);
  select * into r from ct_rondas where id = p_id for update;
  if not found then raise exception 'Ese container no existe'; end if;
  if r.estado <> 'pujas' or jg_ahora() >= r.cierra then raise exception 'La subasta de ese container ya ha acabado'; end if;
  if not exists (select 1 from ct_dentro where ronda = p_id and player = me) then raise exception 'Siéntate en la mesa para pujar'; end if;
  select count(*) into n from ct_dentro d where d.ronda = p_id and not gm_oculto(d.player);
  if n < 2 then raise exception 'Hacen falta al menos 2 en la mesa'; end if;
  if r.lider = me then raise exception 'Vas ganando tú: espera a que alguien suba'; end if;
  minimo := case when r.puja is null then r.reserva else r.puja + greatest(5, ceil(r.puja * cs_ajuste_n('ct_paso_pct', 5) / 100))::int end;
  tope := least(100000, r.reserva * cs_ajuste_n('ct_tope_x', 4))::int;
  if p_cantidad is null or p_cantidad < minimo then raise exception 'La puja mínima ahora es %', fmt_int(minimo); end if;
  if p_cantidad > tope then raise exception 'La puja máxima es %', fmt_int(tope); end if;
  perform jg_cobrar(me, p_cantidad, 'container', 'Puja por el container #' || p_id);          -- candado y saldo de siempre
  if r.lider is not null then
    perform jg_abonar(r.lider, r.puja, 'container', 'Te han superado en el container #' || p_id || ': te devolvemos tu puja');
  end if;
  insert into ct_pujas(ronda, player, cantidad) values (p_id, me, p_cantidad);
  update ct_rondas set lider = me, puja = p_cantidad,
    cierra = greatest(r.cierra, jg_ahora() + make_interval(secs => greatest(5, least(60, cs_ajuste_n('ct_reloj_puja', 10)::int)))) where id = p_id;
  perform jg_late('container');
  perform bump();
  return ct_estado();
end $$;

-- ---------- vender lo que has ganado (cada cosa una vez, por su precio) ----------
create or replace function ct_vender(p_ids bigint[]) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := jg_yo(); o record; tot int := 0; n int := 0;
begin
  if not is_player() then raise exception 'Tienes que entrar primero'; end if;
  if p_ids is null or cardinality(p_ids) = 0 or cardinality(p_ids) > 60 then raise exception 'Elige qué vender'; end if;
  -- sin el candado del jugador (pg_advisory de jg_cobrar): vender solo abona, y el UPDATE condicional ya bloquea cada fila (dos ventas a
  -- la vez de lo mismo: la segunda espera y ya no la ve en 'garaje'). Con el candado, ct_estado de abajo cogia la fila de la subasta viva
  -- despues del candado del jugador, al reves que ct_pujar (fila y luego jg_cobrar): abrazo mortal si vendes mientras pujas en otra pestana.
  for o in update ct_objetos set estado = 'vendido', vendido = jg_ahora()
             where id = any (p_ids) and dueno = me and estado = 'garaje' returning id, ronda, nombre, precio loop
    insert into ledger(player, amount, kind, note) values (me, o.precio, 'container_venta', 'Venta: ' || o.nombre || ' (container #' || o.ronda || ')');
    tot := tot + o.precio; n := n + 1;
  end loop;
  if n = 0 then raise exception 'Eso ya está vendido o no es tuyo'; end if;
  perform bump();
  return ct_estado() || jsonb_build_object('vendido', tot, 'vendidos', n);
end $$;

-- ---------- la Subasta a ciegas (089) ya no abre subastas ----------
create or replace function sb_crear(p_caja text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  raise exception 'La subasta a ciegas se ha cambiado por la subasta de containers';
end $$;

-- ---------- quien puede llamar a que ----------
revoke all on function ct_cond_f(text), ct_factor_medio(), ct_w(text, text), ct_pool(text, text), ct_ev_rareza(text, text), ct_ev_clase(text, text),
  ct_llenar(bigint, text), ct_cerrar(bigint), ct_ronda_j(ct_rondas, uuid) from public, anon, authenticated;
revoke all on function ct_estado(), ct_crear(text), ct_sentar(bigint), ct_levantar(bigint), ct_empezar(bigint), ct_pujar(bigint, int), ct_vender(bigint[]) from public, anon;
grant execute on function ct_estado(), ct_crear(text), ct_sentar(bigint), ct_levantar(bigint), ct_empezar(bigint), ct_pujar(bigint, int), ct_vender(bigint[]) to authenticated;

select gm_visibles_rehacer();
