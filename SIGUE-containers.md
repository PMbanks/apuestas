# SIGUE: Subasta de containers (rama `subasta`, en origin como `containers-wip`; worktree D:/eddwi/claude/sandbox/wt-subasta), 02-12 ~03:00

PM 02-12: cambiar la Subasta a ciegas (publicada v20261202012728, db/089 cargada) por una SUBASTA DE CONTAINERS.

## Diseno decidido (todo en db/091_containers.sql, comentado arriba del fichero)
- 5 temas (garaje, almacen, naviera, misterio, lujo). Al abrir se llena en secreto (ct_objetos sin permisos). VISTAZO: cosas a la vista
  (nombre y estado, sin precio), bajo lona (silueta) y en cajas (tamano); siluetas, tamanos y pistas de adorno (no delatan el valor).
- MINIMO 2 sentados para empezar y para pujar. Mesa caduca a los 5 min. Un container vivo a la vez.
- Pujas A LA VISTA de subida: paso 5 % (min 5), tope 4x salida, cada puja deja el reloj en al menos 10 s (25 s al empezar).
  Puja RETENIDA en el ledger con jg_cobrar (kind 'container') y devuelta al superado con jg_abonar; al cerrar, la retenida es el pago.
- Precios: base (catalogo propio chatarra/comun con emoji; raro/joya = objetos de Lujo de cs_items del tema, bandas 150-599 y 600-4000)
  x estado (roto 0,35 / usado 0,75 / bueno 1 / como nuevo 1,2) x mercado (0,80 a 1,25). No se repiten.
- Casa 6 %: salida = (precio real de lo visible + valor medio de lo tapado segun lona o caja) x 1,06; ganar a la salida devuelve 94,3 %.
- Vender: ct_vender (cada cosa una vez, kind 'container_venta'); lo no vendido queda en "Tu garaje" al mismo precio.
- Aviso jg_feed 'container' al abrir. sb_crear (089) pasa a dar error; el historial sb_* queda intacto.

## Hecho (commits en la rama, SIN publicar)
- db/091_containers.sql + db/091_prueba.sql: PRUEBA SUPERADA en local (PGlite: D:/eddwi/claude/sandbox/apuestas-subasta/corre91.mjs).
- app/nueva/container.js + container.css (sustituyen subasta.js/css, borrados); hooks en juegos.js (pestana "Containers", clave 'subasta'),
  avisos-juego.js, actividad.js, app.js (KIND), i18n.js, index.html; cajas.js sin el export `tira`. Copiado a app/.
- E2E (app real + base local) en es/en a 390 y 1440, todo bien: D:/eddwi/claude/sandbox/apuestas-subasta/e2e-ct.cjs (capturas/ct-*).
- Novedad 'containers-0212' (sustituye a 'subasta-0212') + app/img/novedades/containers.webp.

## Falta
1. Codex: la pieza fallo por el limite de uso (la hice yo: aviso "te han superado" y el numero que sube). FALTA la revision. Prompt:
   D:/eddwi/claude/sandbox/codex-encargos/subasta-containers-revision.md. Desde el worktree:
   codex exec --sandbox read-only -m gpt-6.2-sol -c model_reasoning_effort="high" "$(cat <prompt>)" < /dev/null   (el < /dev/null hace falta)
   Arreglar lo real; volver a pasar corre91.mjs y e2e-ct.cjs (W/H/GMLANG).
2. Cargar en Supabase db/091_containers.sql ENTERO y luego db/091_prueba.sql (fichero inyectado + monaco, como siempre).
3. Publicar: git rebase origin/main; copiar nueva -> app (sed ../img/ -> img/); hora de la Novedad
   (python D:/eddwi/claude/sandbox/apuestas-subasta/novedad-ct.py HH:MM); versiona (D:/eddwi/claude/sandbox/apuestas-subasta/versiona-wt.sh);
   commit PMbanks + Co-Authored-By, push a main.
4. TRASPASO.md linea de arriba y bitacora 'subasta-containers' a hecho.

## Estado de Supabase (comprobado 02-12 ~03:00)
- 089 (Subasta a ciegas): cargada y publicada, funciona en la web.
- 091: NADA cargado (select to_regclass('public.ct_rondas') = NULL; ninguna funcion ct_*). Un intento a las ~02:15 choco con
  "Session expired" antes de ejecutarse. Hay que cargarla ENTERA justo antes de publicar (desactiva sb_crear).
