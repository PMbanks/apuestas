-- 088 (PM 02-12). DUDO (dados mentirosos, "Liar's Dice", reglas del Perudo) para jugar con los amigos.
-- PM: "algo muy guapo y divertido", para jugar con amigos.
-- Va DESPUES de 086 (usa gm_oculto) y no depende de 087. Se puede ejecutar varias veces. Prueba: 088_prueba.sql (se deshace sola).
--
-- EL JUEGO
--   * Una mesa de 2 a 6 jugadores. Quien la abre elige la entrada (lo mismo para todos) y cuantos caben. Cada uno paga la entrada
--     al sentarse (ledger, kind 'dudo'). Empieza sola cuando se llena o cuando quien la abrio pulsa Empezar (con 2 o mas).
--     Si en 10 minutos no ha empezado (5 mas cada vez que entra alguien) se anula y se devuelve todo. Antes de empezar, cualquiera
--     se puede levantar y se le devuelve su entrada; quien la abrio la puede cancelar (se devuelve a todos).
--   * Cada jugador tiene 5 dados escondidos (solo los ve el). En cada ronda se tiran todos y, por turnos, cada uno SUBE la puja
--     ("tres cincos": hay al menos tres cincos entre TODOS los dados de la mesa) o dice DUDO.
--   * Los UNOS son comodines: cuentan como cualquier cara, salvo si la puja es de unos (entonces solo cuentan los unos).
--   * Subir: mas cantidad de la misma cara o de cualquier cara, o la misma cantidad de una cara mas alta. Pasar a unos: vale con la
--     mitad redondeada hacia arriba (5 cuatros -> 3 unos). Volver de unos a otra cara: el doble mas uno (3 unos -> 7 de lo que sea).
--     Nunca mas de los dados que quedan en la mesa.
--   * DUDO: se levantan todos los cubiletes y se cuenta. Si hay al menos lo pujado, pierde un dado quien dudo; si no, quien pujo.
--     Quien pierde el dado empieza la ronda siguiente (si se quedo sin dados, el siguiente). Sin dados = fuera.
--   * El ultimo con dados se lleva el bote entero (todas las entradas). Sin comision de la casa: como cara o cruz, entre amigos.
--   * Turno de 30 s. Si se acaba: si hay puja, dudas solo; si abres tu, se abre con lo minimo (un dado de una cara al azar, que no dice nada de tus dados).
--     Dos turnos seguidos sin jugar = fuera (pierdes la entrada). Irse a mitad de partida = fuera y pierdes la entrada; los demas
--     vuelven a tirar.
--
-- SEGURIDAD: los dados viven en dd_secreto, que nadie puede leer (RLS sin politicas y sin permisos). Todo sale por dd_estado, que
-- solo ensena TUS dados; los de los demas solo se ven en 'revelado' cuando alguien dice Dudo (y para entonces ya no sirven: la ronda
-- se ha acabado y la siguiente se tira de nuevo). Todas las tablas de la mesa solo se tocan desde estas funciones (security definer,
-- con jg_yo() = auth.uid()). Cada mesa va en fila con su cerrojo (dd_cerrojo) y cada jugador con el suyo al sentarse, asi dos
-- llamadas a la vez no pagan dos veces ni juegan el mismo turno. El bote se paga una sola vez: el paso de 'juego' a 'fin' se hace con
-- la fila bloqueada, y la devolucion de cada entrada queda marcada (devuelto).
--
-- EL TIEMPO, como la mesa de blackjack (db/040): sin servidor propio. Cada llamada a dd_estado o dd_lobby pasa por dd_tick, que
-- resuelve lo vencido segun el reloj de la base (turnos agotados, fin de la revelacion, mesas que caducan). Los plazos se encadenan
-- desde el anterior, asi que si nadie mira durante un rato, al volver se resuelve todo lo que habria pasado.
-- El aviso en directo va por jg_pulso (juego 'dudo', db/073) y la app escucha sus UPDATE. Al abrir una mesa y al empezar entra una
-- fila en jg_feed ('dudo' y 'dudo_ya') para el aviso "X abre una mesa de Dudo".

-- ---------- tablas ----------
create table if not exists dd_mesa (
  id bigint generated always as identity primary key,
  creador uuid not null references players,
  buyin int not null check (buyin between 1 and 100000),
  max_jug smallint not null check (max_jug between 2 and 6),
  estado text not null default 'espera' check (estado in ('espera','juego','fin','anulada')),
  fase text check (fase in ('pujas','revela')),
  ronda int not null default 0,
  turno uuid references players,                -- a quien le toca (fase pujas)
  plazo timestamptz,                                                -- fin del turno (pujas) o de la revelacion (revela)
  puja_n smallint,
  puja_cara smallint check (puja_cara between 1 and 6),
  puja_de uuid references players,
  sale uuid references players,                  -- quien abre la ronda siguiente (durante la revelacion)
  revelado jsonb,                                                   -- el ultimo Dudo: todos los dados de esa ronda, la cuenta y quien pierde
  evento jsonb,                                                     -- el ultimo "se fue" / "fuera por tiempo"
  bote int not null default 0,
  ganador uuid references players,
  creada timestamptz not null default clock_timestamp(),
  caduca timestamptz not null,                                      -- si no ha empezado antes, se anula y se devuelve
  empezada timestamptz,
  fin_at timestamptz
);
create index if not exists dd_mesa_estado on dd_mesa(estado, id);

create table if not exists dd_jugador (
  mesa bigint not null references dd_mesa on delete cascade,
  player uuid not null references players,
  asiento smallint not null check (asiento between 1 and 6),
  dados smallint not null default 5 check (dados between 0 and 5),
  fuera boolean not null default false,
  puesto smallint,                                                  -- 1 el ganador; 2, 3... segun cayeron
  sin_jugar smallint not null default 0,                            -- turnos seguidos que se le acabaron
  se_fue boolean not null default false,
  pagado int not null default 0,                                    -- la entrada que puso
  devuelto boolean not null default false,
  pago int not null default 0,                                      -- lo que se llevo
  entra timestamptz not null default clock_timestamp(),
  primary key (mesa, player),
  unique (mesa, asiento)
);
create index if not exists dd_jugador_player on dd_jugador(player, mesa);

create table if not exists dd_secreto (                             -- SIN politicas ni permisos: nadie lo lee
  mesa bigint not null references dd_mesa on delete cascade,
  player uuid not null references players,
  dados smallint[] not null,
  primary key (mesa, player)
);

create table if not exists dd_puja (
  id bigint generated always as identity primary key,
  mesa bigint not null references dd_mesa on delete cascade,
  ronda int not null,
  player uuid not null references players,
  tipo text not null check (tipo in ('puja','dudo','sale')),
  n smallint,
  cara smallint,
  auto boolean not null default false,
  at timestamptz not null default clock_timestamp()
);
create index if not exists dd_puja_mesa on dd_puja(mesa, ronda, id);

alter table dd_mesa    enable row level security;
alter table dd_jugador enable row level security;
alter table dd_secreto enable row level security;
alter table dd_puja    enable row level security;
revoke all on dd_mesa, dd_jugador, dd_secreto, dd_puja from public, anon, authenticated;
-- sin ninguna politica: todo sale por dd_estado y dd_lobby

insert into jg_pulso(juego) values ('dudo') on conflict (juego) do nothing;

-- ---------- tiempos ----------
create or replace function dd_t_turno() returns interval language sql immutable as $$ select interval '30 seconds' $$;
create or replace function dd_t_revela() returns interval language sql immutable as $$ select interval '8 seconds' $$;     -- lo que dura levantar los cubiletes
create or replace function dd_t_tirada() returns interval language sql immutable as $$ select interval '2500 milliseconds' $$;  -- agitar los cubiletes
create or replace function dd_t_evento() returns interval language sql immutable as $$ select interval '3 seconds' $$;    -- "X se ha ido"
create or replace function dd_t_espera() returns interval language sql immutable as $$ select interval '10 minutes' $$;

-- ---------- utilidades internas ----------
create or replace function dd_cerrojo(p_mesa bigint) returns void
language sql security definer set search_path = public as $$ select pg_advisory_xact_lock(hashtext('dudo:' || p_mesa)) $$;

-- las internas solo apuntan que hay que avisar (y si se ha movido dinero); dd_avisa() lo hace al final de cada llamada publica,
-- siempre en el mismo orden: bump() (saldos) y luego jg_pulso. Asi nadie se queda esperando con un cerrojo cogido al reves.
create or replace function dd_marca(p_dinero boolean) returns void
language sql security definer set search_path = public as $$
  select set_config('dudo.avisa', '1', true), case when p_dinero then set_config('dudo.bump', '1', true) end
$$;
create or replace function dd_avisa() returns void
language plpgsql security definer set search_path = public as $$
begin
  if current_setting('dudo.bump', true) = '1' then perform set_config('dudo.bump', '', true); perform bump(); end if;
  if current_setting('dudo.avisa', true) = '1' then perform set_config('dudo.avisa', '', true); perform jg_late('dudo'); end if;
end $$;

-- la puja nueva (n, c) sube a la vieja (n0, c0)? Los unos son comodines: pasar a unos, la mitad redondeada arriba; volver, el doble mas uno
create or replace function dd_puja_ok(n0 int, c0 int, n int, c int) returns boolean
language sql immutable as $$
  select case
    when n is null or c is null or n < 1 or c not between 1 and 6 then false
    when n0 is null then true
    when c0 = 1 and c = 1 then n > n0
    when c0 <> 1 and c = 1 then n >= (n0 + 1) / 2
    when c0 = 1 and c <> 1 then n >= 2 * n0 + 1
    else n > n0 or (n = n0 and c > c0)
  end
$$;

-- cuantos dados cuentan para una cara (los unos valen de comodin salvo si se puja a unos)
create or replace function dd_cuenta(p_dados smallint[], p_cara int) returns int
language sql immutable as $$
  select count(*)::int from unnest(p_dados) d where d = p_cara or (p_cara <> 1 and d = 1)
$$;

-- el siguiente jugador con dados despues de p_desde, por orden de asiento y dando la vuelta
create or replace function dd_siguiente(p_mesa bigint, p_desde uuid) returns uuid
language sql stable security definer set search_path = public as $$
  select j.player from dd_jugador j
   where j.mesa = p_mesa and not j.fuera
   order by (j.asiento <= coalesce((select asiento from dd_jugador where mesa = p_mesa and player = p_desde), 0)), j.asiento
   limit 1
$$;

-- si ya estas en una mesa que no ha acabado (y sigues con dados), no puedes abrir ni entrar en otra
create or replace function dd_libre(me uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from dd_jugador j join dd_mesa m on m.id = j.mesa where j.player = me and not j.fuera and m.estado in ('espera','juego')) then
    raise exception 'Ya estás en una mesa de Dudo: acábala o levántate primero';
  end if;
end $$;

-- tira los dados de todos los que siguen y abre la ronda. p_desde: desde cuando cuenta el reloj
create or replace function dd_ronda_nueva(p_mesa bigint, p_sale uuid, p_desde timestamptz) returns void
language plpgsql security definer set search_path = public as $$
declare v_sale uuid;
begin
  v_sale := case when exists (select 1 from dd_jugador where mesa = p_mesa and player = p_sale and not fuera) then p_sale else dd_siguiente(p_mesa, p_sale) end;
  delete from dd_secreto where mesa = p_mesa;
  insert into dd_secreto(mesa, player, dados)
  select j.mesa, j.player, (select array_agg(x order by x) from (select (1 + floor(jg_rand() * 6))::smallint x from generate_series(1, j.dados)) t)
    from dd_jugador j where j.mesa = p_mesa and not j.fuera and j.dados > 0;
  update dd_mesa set ronda = ronda + 1, fase = 'pujas', turno = v_sale, plazo = p_desde + dd_t_tirada() + dd_t_turno(),
         puja_n = null, puja_cara = null, puja_de = null, sale = null
   where id = p_mesa;
end $$;

-- paga el bote al ultimo que queda y cierra la mesa (una sola vez: solo desde 'juego', con la fila bloqueada)
create or replace function dd_fin(p_mesa bigint) returns void
language plpgsql security definer set search_path = public as $$
declare m dd_mesa; v_gana uuid; v_n int;
begin
  select * into m from dd_mesa where id = p_mesa for update;
  if m.id is null or m.estado <> 'juego' then return; end if;
  select player into v_gana from dd_jugador where mesa = p_mesa and not fuera order by asiento limit 1;
  if v_gana is null then   -- no deberia pasar: el ultimo en caer gana
    select player into v_gana from dd_jugador where mesa = p_mesa order by puesto nulls first, asiento limit 1;
  end if;
  select count(*) into v_n from dd_jugador where mesa = p_mesa;
  update dd_jugador set puesto = 1, pago = m.bote where mesa = p_mesa and player = v_gana;
  delete from dd_secreto where mesa = p_mesa;
  update dd_mesa set estado = 'fin', ganador = v_gana, fase = null, turno = null, plazo = null, sale = null, fin_at = jg_ahora() where id = p_mesa;
  perform jg_abonar(v_gana, m.bote, 'dudo', 'Dudo: ganas la mesa #' || p_mesa || ' (' || v_n || ' jugadores)');
  insert into chat(body) values ('Dudo: ' || jg_nombre(v_gana) || ' gana la mesa de ' || v_n || ' y se lleva ' || fmt_int(m.bote));
  perform dd_marca(true);
end $$;

-- anula una mesa que no ha empezado: devuelve cada entrada (una vez)
create or replace function dd_anular(p_mesa bigint) returns void
language plpgsql security definer set search_path = public as $$
declare m dd_mesa; j dd_jugador;
begin
  select * into m from dd_mesa where id = p_mesa for update;
  if m.id is null or m.estado <> 'espera' then return; end if;
  for j in select * from dd_jugador where mesa = p_mesa and pagado > 0 and not devuelto for update loop
    perform jg_abonar(j.player, j.pagado, 'dudo', 'Dudo: entrada devuelta (mesa #' || p_mesa || ')');
    update dd_jugador set devuelto = true where mesa = p_mesa and player = j.player;
  end loop;
  update dd_mesa set estado = 'anulada', fin_at = jg_ahora() where id = p_mesa;
  perform dd_marca(true);
end $$;

-- empieza la partida: el bote son todas las entradas; abre al azar
create or replace function dd_arranca(p_mesa bigint) returns void
language plpgsql security definer set search_path = public as $$
declare m dd_mesa; v_sale uuid;
begin
  select * into m from dd_mesa where id = p_mesa for update;
  if m.id is null or m.estado <> 'espera' then return; end if;
  if (select count(*) from dd_jugador where mesa = p_mesa) < 2 then raise exception 'Hacen falta al menos 2 jugadores'; end if;
  select player into v_sale from dd_jugador where mesa = p_mesa order by jg_rand() limit 1;
  update dd_mesa set estado = 'juego', empezada = jg_ahora(), bote = (select coalesce(sum(pagado), 0) from dd_jugador where mesa = p_mesa), ronda = 0
   where id = p_mesa;
  perform dd_ronda_nueva(p_mesa, v_sale, jg_ahora());
  insert into jg_feed(player, juego, stake) select m.creador, 'dudo_ya', bote from dd_mesa where id = p_mesa;
end $$;

-- una puja (ya comprobado que es su turno). p_desde: desde cuando cuenta el turno del siguiente
create or replace function dd_puja_hace(p_mesa bigint, p_player uuid, p_n int, p_cara int, p_auto boolean, p_desde timestamptz) returns void
language plpgsql security definer set search_path = public as $$
declare m dd_mesa; v_total int;
begin
  select * into m from dd_mesa where id = p_mesa for update;
  select coalesce(sum(dados), 0) into v_total from dd_jugador where mesa = p_mesa and not fuera;
  if p_cara is null or p_cara not between 1 and 6 then raise exception 'Elige una cara del 1 al 6'; end if;
  if p_n is null or p_n < 1 then raise exception 'La cantidad mínima es 1'; end if;
  if p_n > v_total then raise exception 'Solo quedan % dados en la mesa', v_total; end if;
  if not dd_puja_ok(m.puja_n, m.puja_cara, p_n, p_cara) then raise exception 'Tienes que subir la puja'; end if;
  insert into dd_puja(mesa, ronda, player, tipo, n, cara, auto) values (p_mesa, m.ronda, p_player, 'puja', p_n, p_cara, p_auto);
  update dd_mesa set puja_n = p_n, puja_cara = p_cara, puja_de = p_player, turno = dd_siguiente(p_mesa, p_player), plazo = p_desde + dd_t_turno()
   where id = p_mesa;
end $$;

-- DUDO: se levantan los cubiletes y se cuenta
create or replace function dd_resolver(p_mesa bigint, p_quien uuid, p_auto boolean, p_desde timestamptz) returns void
language plpgsql security definer set search_path = public as $$
declare m dd_mesa; v_cuenta int; v_aguanta boolean; v_pierde uuid; v_dados jsonb; v_fuera boolean; v_vivos int;
begin
  select * into m from dd_mesa where id = p_mesa for update;
  if m.id is null or m.estado <> 'juego' or m.fase <> 'pujas' or m.puja_n is null then return; end if;
  select coalesce(sum(dd_cuenta(s.dados, m.puja_cara)), 0) into v_cuenta from dd_secreto s where s.mesa = p_mesa;
  v_aguanta := v_cuenta >= m.puja_n;
  v_pierde := case when v_aguanta then p_quien else m.puja_de end;
  select coalesce(jsonb_agg(jsonb_build_object('player', j.player, 'dados', to_jsonb(s.dados)) order by j.asiento), '[]'::jsonb) into v_dados
    from dd_jugador j join dd_secreto s on s.mesa = j.mesa and s.player = j.player where j.mesa = p_mesa;
  insert into dd_puja(mesa, ronda, player, tipo, auto) values (p_mesa, m.ronda, p_quien, 'dudo', p_auto);
  update dd_jugador set dados = dados - 1, fuera = (dados - 1 = 0) where mesa = p_mesa and player = v_pierde returning fuera into v_fuera;
  select count(*) into v_vivos from dd_jugador where mesa = p_mesa and not fuera;
  if v_fuera then update dd_jugador set puesto = v_vivos + 1 where mesa = p_mesa and player = v_pierde; end if;
  delete from dd_secreto where mesa = p_mesa;
  update dd_mesa set revelado = jsonb_build_object('ronda', m.ronda, 'n', m.puja_n, 'cara', m.puja_cara, 'de', m.puja_de, 'dudo', p_quien,
           'auto', p_auto, 'cuenta', v_cuenta, 'aguanta', v_aguanta, 'pierde', v_pierde, 'fuera', v_fuera, 'dados', v_dados),
         fase = 'revela', plazo = p_desde + dd_t_revela(), turno = null,
         sale = case when v_fuera then dd_siguiente(p_mesa, v_pierde) else v_pierde end
   where id = p_mesa;
  if v_vivos <= 1 then perform dd_fin(p_mesa); end if;
end $$;

-- alguien sale de la partida (se va o se le acabo el tiempo dos veces): pierde la entrada; los demas vuelven a tirar
create or replace function dd_eliminar(p_mesa bigint, p_player uuid, p_motivo text, p_desde timestamptz) returns void
language plpgsql security definer set search_path = public as $$
declare m dd_mesa; v_vivos int; v_sale uuid;
begin
  select * into m from dd_mesa where id = p_mesa for update;
  if m.id is null or m.estado <> 'juego' then return; end if;
  if not exists (select 1 from dd_jugador where mesa = p_mesa and player = p_player and not fuera) then return; end if;
  select count(*) into v_vivos from dd_jugador where mesa = p_mesa and not fuera;
  update dd_jugador set fuera = true, dados = 0, se_fue = (p_motivo = 'se_fue'), puesto = v_vivos where mesa = p_mesa and player = p_player;
  insert into dd_puja(mesa, ronda, player, tipo, auto) values (p_mesa, m.ronda, p_player, 'sale', p_motivo <> 'se_fue');
  update dd_mesa set evento = jsonb_build_object('tipo', 'fuera', 'player', p_player, 'motivo', p_motivo, 'ronda', m.ronda, 'at', jg_ahora()) where id = p_mesa;
  if v_vivos - 1 <= 1 then perform dd_fin(p_mesa); return; end if;
  if m.fase = 'pujas' then
    -- la ronda se corta: nadie gana ni pierde dados, se vuelve a tirar y abre a quien le tocaba (o el siguiente)
    v_sale := case when m.turno is not null and m.turno <> p_player then m.turno else dd_siguiente(p_mesa, p_player) end;
    delete from dd_secreto where mesa = p_mesa;
    update dd_mesa set fase = 'revela', plazo = p_desde + dd_t_evento(), turno = null, sale = v_sale,
           puja_n = null, puja_cara = null, puja_de = null where id = p_mesa;
  else
    -- en plena revelacion: la revelacion sigue; si abria el que se va, abre el siguiente
    if m.sale is null or m.sale = p_player then update dd_mesa set sale = dd_siguiente(p_mesa, p_player) where id = p_mesa; end if;
  end if;
end $$;

-- pone al dia una mesa segun el reloj
create or replace function dd_tick(p_mesa bigint, p_espera boolean default true) returns void
language plpgsql security definer set search_path = public as $$
declare m dd_mesa; v_i int := 0; v_sj int;
begin
  if not exists (select 1 from dd_mesa where id = p_mesa and ((estado = 'espera' and caduca <= jg_ahora()) or (estado = 'juego' and plazo <= jg_ahora()))) then
    return;                                                           -- nada vencido: ni cerrojo
  end if;
  if p_espera then perform dd_cerrojo(p_mesa);
  elsif not pg_try_advisory_xact_lock(hashtext('dudo:' || p_mesa)) then return;   -- otro la esta moviendo: ya lo hara el
  end if;
  loop
    v_i := v_i + 1;
    exit when v_i > 200;
    select * into m from dd_mesa where id = p_mesa for update;
    exit when m.id is null;
    if m.estado = 'espera' then
      if m.caduca <= jg_ahora() then perform dd_anular(p_mesa); perform dd_marca(false); end if;
      exit;
    end if;
    exit when m.estado <> 'juego' or m.plazo is null or m.plazo > jg_ahora();
    if m.fase = 'revela' then
      perform dd_ronda_nueva(p_mesa, m.sale, m.plazo);
    else
      update dd_jugador set sin_jugar = sin_jugar + 1 where mesa = p_mesa and player = m.turno returning sin_jugar into v_sj;
      if v_sj >= 2 then
        perform dd_eliminar(p_mesa, m.turno, 'tiempo', m.plazo);
      elsif m.puja_n is not null then
        perform dd_resolver(p_mesa, m.turno, true, m.plazo);
      else
        -- abre solo con lo minimo: un dado de una cara AL AZAR (del 2 al 6), que no diga nada de sus dados
        perform dd_puja_hace(p_mesa, m.turno, 1, 2 + floor(jg_rand() * 5)::int, true, m.plazo);
      end if;
    end if;
    perform dd_marca(false);
  end loop;
end $$;

-- lo que ve un jugador de una mesa: TUS dados y nada mas de lo escondido
create or replace function dd_vista(me uuid, p_mesa bigint) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare m dd_mesa;
begin
  select * into m from dd_mesa where id = p_mesa;
  if m.id is null then raise exception 'Esa mesa no existe'; end if;
  return jsonb_build_object(
    'now', jg_ahora(),
    'cfg', jsonb_build_object('turno', extract(epoch from dd_t_turno()), 'revela', extract(epoch from dd_t_revela()), 'tirada', extract(epoch from dd_t_tirada())),
    'mesa', jsonb_build_object('id', m.id, 'creador', m.creador, 'buyin', m.buyin, 'max_jug', m.max_jug, 'estado', m.estado, 'fase', m.fase,
       'ronda', m.ronda, 'turno', m.turno, 'plazo', m.plazo, 'bote', m.bote, 'ganador', m.ganador, 'creada', m.creada, 'caduca', m.caduca,
       'empezada', m.empezada, 'fin_at', m.fin_at, 'revelado', m.revelado, 'evento', m.evento,
       'puja', case when m.puja_n is null then null else jsonb_build_object('n', m.puja_n, 'cara', m.puja_cara, 'de', m.puja_de) end,
       'total', (select coalesce(sum(dados), 0) from dd_jugador where mesa = m.id and not fuera)),
    'jugadores', (select coalesce(jsonb_agg(jsonb_build_object('player', j.player, 'asiento', j.asiento, 'dados', j.dados, 'fuera', j.fuera,
                    'puesto', j.puesto, 'se_fue', j.se_fue, 'pago', j.pago, 'sin_jugar', j.sin_jugar) order by j.asiento), '[]'::jsonb)
                  from dd_jugador j where j.mesa = m.id),
    'pujas', (select coalesce(jsonb_agg(jsonb_build_object('player', p.player, 'tipo', p.tipo, 'n', p.n, 'cara', p.cara, 'auto', p.auto, 'at', p.at) order by p.id), '[]'::jsonb)
              from dd_puja p where p.mesa = m.id and p.ronda = m.ronda),
    'mios', case when m.estado = 'juego' then (select to_jsonb(s.dados) from dd_secreto s where s.mesa = m.id and s.player = me) end,
    'yo', exists (select 1 from dd_jugador where mesa = m.id and player = me),
    'saldo', jg_saldo(me));
end $$;

-- ---------- lo que llama la app ----------
create or replace function dd_estado(p_mesa bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := jg_yo();
begin
  perform dd_tick(p_mesa);
  perform dd_avisa();
  return dd_vista(me, p_mesa);
end $$;

-- la sala: mesas abiertas y en juego, la tuya, las ultimas acabadas y tus resultados
create or replace function dd_lobby() returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := jg_yo(); r record;
begin
  for r in select id from dd_mesa where (estado = 'espera' and caduca <= jg_ahora()) or (estado = 'juego' and plazo <= jg_ahora()) order by id limit 10 loop
    perform dd_tick(r.id, false);
  end loop;
  perform dd_avisa();
  return jsonb_build_object(
    'now', jg_ahora(),
    'saldo', jg_saldo(me),
    'mia', (select m.id from dd_mesa m join dd_jugador j on j.mesa = m.id where j.player = me and not j.fuera and m.estado in ('espera','juego') order by m.id desc limit 1),
    'mesas', (select coalesce(jsonb_agg(x.o order by x.k, x.id desc), '[]'::jsonb) from (
        select m.id, case m.estado when 'espera' then 0 when 'juego' then 1 else 2 end k,
          jsonb_build_object('id', m.id, 'creador', m.creador, 'buyin', m.buyin, 'max_jug', m.max_jug, 'estado', m.estado, 'bote', m.bote,
            'caduca', m.caduca, 'empezada', m.empezada, 'ganador', m.ganador, 'ronda', m.ronda, 'fin_at', m.fin_at,
            'jugadores', (select coalesce(jsonb_agg(jsonb_build_object('player', j.player, 'dados', j.dados, 'fuera', j.fuera) order by j.asiento), '[]'::jsonb)
                          from dd_jugador j where j.mesa = m.id)) o
          from dd_mesa m
         where m.estado in ('espera','juego') or (m.estado = 'fin' and m.fin_at > jg_ahora() - interval '3 minutes')
         order by m.id desc limit 20) x),
    'ultimas', (select coalesce(jsonb_agg(x.o order by x.id desc), '[]'::jsonb) from (
        select m.id, jsonb_build_object('id', m.id, 'buyin', m.buyin, 'bote', m.bote, 'ganador', m.ganador, 'fin_at', m.fin_at,
            'jugadores', (select coalesce(jsonb_agg(j.player order by j.puesto nulls last, j.asiento), '[]'::jsonb) from dd_jugador j where j.mesa = m.id)) o
          from dd_mesa m where m.estado = 'fin' order by m.id desc limit 8) x),
    'mias', (select coalesce(jsonb_agg(x.o order by x.id desc), '[]'::jsonb) from (
        select m.id, jsonb_build_object('id', m.id, 'buyin', m.buyin, 'bote', m.bote, 'puesto', j.puesto, 'pago', j.pago, 'n', (select count(*) from dd_jugador k where k.mesa = m.id),
            'se_fue', j.se_fue, 'fin_at', m.fin_at) o
          from dd_mesa m join dd_jugador j on j.mesa = m.id and j.player = me where m.estado = 'fin' order by m.id desc limit 8) x));
end $$;

-- abrir una mesa: pagas tu entrada y te sientas el primero
create or replace function dd_crear(p_buyin int, p_max int) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := jg_yo(); v_id bigint;
begin
  if gm_oculto(me) then raise exception 'Esta cuenta no tiene acceso'; end if;
  if p_max is null or p_max not between 2 and 6 then raise exception 'La mesa es de 2 a 6 jugadores'; end if;
  if p_buyin is null or p_buyin < 1 then raise exception 'La entrada mínima es 1'; end if;
  if p_buyin > 100000 then raise exception 'La entrada máxima es 100.000'; end if;
  perform pg_advisory_xact_lock(hashtext('dudo-p:' || me));
  perform dd_libre(me);
  perform pay_week();
  insert into dd_mesa(creador, buyin, max_jug, caduca) values (me, p_buyin, p_max, jg_ahora() + dd_t_espera()) returning id into v_id;
  perform dd_cerrojo(v_id);
  perform jg_cobrar(me, p_buyin, 'dudo', 'Dudo: entrada a la mesa #' || v_id);
  insert into dd_jugador(mesa, player, asiento, pagado) values (v_id, me, 1, p_buyin);
  insert into jg_feed(player, juego, stake) values (me, 'dudo', p_buyin);
  perform dd_marca(true);
  perform dd_avisa();
  return dd_vista(me, v_id);
end $$;

-- sentarse en una mesa que espera: pagas la entrada; si se llena, empieza
create or replace function dd_unirse(p_mesa bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := jg_yo(); m dd_mesa; v_n int; v_as smallint;
begin
  if gm_oculto(me) then raise exception 'Esta cuenta no tiene acceso'; end if;
  perform pg_advisory_xact_lock(hashtext('dudo-p:' || me));
  perform dd_cerrojo(p_mesa);
  perform dd_tick(p_mesa);
  select * into m from dd_mesa where id = p_mesa for update;
  if m.id is null then raise exception 'Esa mesa no existe'; end if;
  if exists (select 1 from dd_jugador where mesa = p_mesa and player = me) then raise exception 'Ya estás en esta mesa'; end if;
  if m.estado <> 'espera' then raise exception 'Esa mesa ya no admite a nadie'; end if;
  perform dd_libre(me);
  select count(*) into v_n from dd_jugador where mesa = p_mesa;
  if v_n >= m.max_jug then raise exception 'La mesa está llena'; end if;
  select g into v_as from generate_series(1, 6) g where not exists (select 1 from dd_jugador where mesa = p_mesa and asiento = g) order by g limit 1;
  perform pay_week();
  perform jg_cobrar(me, m.buyin, 'dudo', 'Dudo: entrada a la mesa #' || p_mesa);
  insert into dd_jugador(mesa, player, asiento, pagado) values (p_mesa, me, v_as, m.buyin);
  update dd_mesa set caduca = greatest(caduca, jg_ahora()) + interval '5 minutes' where id = p_mesa;
  if v_n + 1 >= m.max_jug then perform dd_arranca(p_mesa); end if;
  perform dd_marca(true);
  perform dd_avisa();
  return dd_vista(me, p_mesa);
end $$;

-- quien abrio la mesa la puede empezar ya (con 2 o mas)
create or replace function dd_empezar(p_mesa bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := jg_yo(); m dd_mesa;
begin
  perform dd_cerrojo(p_mesa);
  perform dd_tick(p_mesa);
  select * into m from dd_mesa where id = p_mesa for update;
  if m.id is null then raise exception 'Esa mesa no existe'; end if;
  if m.estado <> 'espera' then raise exception 'Esa mesa ya ha empezado'; end if;
  if m.creador <> me then raise exception 'Solo quien abrió la mesa la puede empezar'; end if;
  if (select count(*) from dd_jugador where mesa = p_mesa) < 2 then raise exception 'Hacen falta al menos 2 jugadores'; end if;
  perform dd_arranca(p_mesa);
  perform dd_marca(false);
  perform dd_avisa();
  return dd_vista(me, p_mesa);
end $$;

-- quien abrio la mesa la cancela antes de empezar: se devuelve a todos
create or replace function dd_cancelar(p_mesa bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := jg_yo(); m dd_mesa;
begin
  perform dd_cerrojo(p_mesa);
  perform dd_tick(p_mesa);
  select * into m from dd_mesa where id = p_mesa for update;
  if m.id is null then raise exception 'Esa mesa no existe'; end if;
  if m.estado = 'anulada' and m.creador = me then perform dd_avisa(); return dd_vista(me, p_mesa); end if;   -- ya la anulo el reloj
  if m.estado <> 'espera' then raise exception 'Esa mesa ya ha empezado'; end if;
  if m.creador <> me then raise exception 'Solo quien abrió la mesa la puede cancelar'; end if;
  perform dd_anular(p_mesa);
  perform dd_marca(false);
  perform dd_avisa();
  return dd_vista(me, p_mesa);
end $$;

-- levantarse: antes de empezar se te devuelve; en juego, quedas fuera y pierdes la entrada
create or replace function dd_salir(p_mesa bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := jg_yo(); m dd_mesa; j dd_jugador;
begin
  perform pg_advisory_xact_lock(hashtext('dudo-p:' || me));
  perform dd_cerrojo(p_mesa);
  perform dd_tick(p_mesa);
  select * into m from dd_mesa where id = p_mesa for update;
  if m.id is null then raise exception 'Esa mesa no existe'; end if;
  select * into j from dd_jugador where mesa = p_mesa and player = me for update;
  if j.mesa is null then raise exception 'No estás en esta mesa'; end if;
  if m.estado = 'espera' then
    delete from dd_jugador where mesa = p_mesa and player = me;
    if j.pagado > 0 and not j.devuelto then perform jg_abonar(me, j.pagado, 'dudo', 'Dudo: entrada devuelta (mesa #' || p_mesa || ')'); end if;
    if not exists (select 1 from dd_jugador where mesa = p_mesa) then
      update dd_mesa set estado = 'anulada', fin_at = jg_ahora() where id = p_mesa;
    elsif m.creador = me then
      update dd_mesa set creador = (select player from dd_jugador where mesa = p_mesa order by asiento limit 1) where id = p_mesa;
    end if;
    perform dd_marca(true);
  elsif m.estado = 'juego' and not j.fuera then
    perform dd_eliminar(p_mesa, me, 'se_fue', jg_ahora());
  end if;
  perform dd_marca(false);
  perform dd_avisa();
  return dd_vista(me, p_mesa);
end $$;

-- la jugada que el navegador estaba viendo: si ya no es la de ahora (llego tarde), no se aplica a otra puja
create or replace function dd_misma(m dd_mesa, p_ronda int, p_paso int) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_ronda is null then return; end if;
  if p_ronda <> m.ronda or p_paso is distinct from (select count(*)::int from dd_puja where mesa = m.id and ronda = m.ronda and tipo = 'puja') then
    raise exception 'La mesa ha cambiado mientras jugabas: mírala otra vez';
  end if;
end $$;

drop function if exists dd_pujar(bigint, int, int);
drop function if exists dd_dudar(bigint);
create or replace function dd_pujar(p_mesa bigint, p_n int, p_cara int, p_ronda int default null, p_paso int default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := jg_yo(); m dd_mesa;
begin
  perform dd_cerrojo(p_mesa);
  perform dd_tick(p_mesa);
  select * into m from dd_mesa where id = p_mesa for update;
  if m.id is null then raise exception 'Esa mesa no existe'; end if;
  if m.estado <> 'juego' or m.fase <> 'pujas' or m.turno is distinct from me then raise exception 'No es tu turno'; end if;
  perform dd_misma(m, p_ronda, p_paso);
  perform dd_puja_hace(p_mesa, me, p_n, p_cara, false, jg_ahora());
  update dd_jugador set sin_jugar = 0 where mesa = p_mesa and player = me;
  perform dd_marca(false);
  perform dd_avisa();
  return dd_vista(me, p_mesa);
end $$;

create or replace function dd_dudar(p_mesa bigint, p_ronda int default null, p_paso int default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := jg_yo(); m dd_mesa;
begin
  perform dd_cerrojo(p_mesa);
  perform dd_tick(p_mesa);
  select * into m from dd_mesa where id = p_mesa for update;
  if m.id is null then raise exception 'Esa mesa no existe'; end if;
  if m.estado <> 'juego' or m.fase <> 'pujas' or m.turno is distinct from me then raise exception 'No es tu turno'; end if;
  perform dd_misma(m, p_ronda, p_paso);
  if m.puja_n is null then raise exception 'Todavía no ha pujado nadie: abre tú'; end if;
  if m.puja_de = me then raise exception 'No puedes dudar de tu propia puja'; end if;
  update dd_jugador set sin_jugar = 0 where mesa = p_mesa and player = me;
  perform dd_resolver(p_mesa, me, false, jg_ahora());
  perform dd_marca(false);
  perform dd_avisa();
  return dd_vista(me, p_mesa);
end $$;

-- ---------- permisos ----------
revoke all on function dd_t_turno(), dd_t_revela(), dd_t_tirada(), dd_t_evento(), dd_t_espera(), dd_cerrojo(bigint), dd_avisa(),
  dd_puja_ok(int, int, int, int), dd_cuenta(smallint[], int), dd_siguiente(bigint, uuid), dd_libre(uuid), dd_ronda_nueva(bigint, uuid, timestamptz),
  dd_fin(bigint), dd_anular(bigint), dd_arranca(bigint), dd_puja_hace(bigint, uuid, int, int, boolean, timestamptz),
  dd_resolver(bigint, uuid, boolean, timestamptz), dd_eliminar(bigint, uuid, text, timestamptz), dd_tick(bigint, boolean), dd_vista(uuid, bigint),
  dd_marca(boolean), dd_misma(dd_mesa, int, int)
  from public, anon, authenticated;
revoke all on function dd_estado(bigint), dd_lobby(), dd_crear(int, int), dd_unirse(bigint), dd_empezar(bigint), dd_cancelar(bigint),
  dd_salir(bigint), dd_pujar(bigint, int, int, int, int), dd_dudar(bigint, int, int) from public, anon;
grant execute on function dd_estado(bigint), dd_lobby(), dd_crear(int, int), dd_unirse(bigint), dd_empezar(bigint), dd_cancelar(bigint),
  dd_salir(bigint), dd_pujar(bigint, int, int, int, int), dd_dudar(bigint, int, int) to authenticated;

-- regla de 086: lo que tiene jugadores se apunta en visibles y se rehace (aqui solo se crean tablas nuevas; no se tocan funciones de
-- gm_visibles_funcs). Los excluidos no pueden abrir ni sentarse (gm_oculto) y la base ya no les deja entrar.
insert into gm_visibles_tablas(tabla, cond) values
  ('dd_jugador', 'coalesce(player <> all ((select public.gm_ocultos())::uuid[]), true)'),
  ('dd_puja', 'coalesce(player <> all ((select public.gm_ocultos())::uuid[]), true)')
on conflict (tabla) do update set cond = excluded.cond;
select gm_visibles_rehacer();
