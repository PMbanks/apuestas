// Subasta de containers (PM 02-12, db/091). Sustituye a la Subasta a ciegas en la pestana Subasta de Juegos.
// Como en Storage Wars: alguien abre un container (garaje, almacen, naviera, misterio, lujo) y todos echan un VISTAZO desde la puerta
// (unas cosas a la vista, otras bajo una lona y otras en cajas cerradas). Con 2 o mas sentados empieza la subasta: pujas a la vista,
// cada puja deja el reloj en 10 s ("va una, van dos, adjudicado"). Quien gana se lleva todo, lo destapa una cosa tras otra y lo vende.
// Todo lo de dinero y lo que hay dentro lo decide la base (ct_*): aqui solo se pide y se pinta. Lo tapado NO llega al navegador hasta
// que la subasta se cierra. juegos.js deja un hueco [data-jx-hueco] y llama a GM_CONTAINER.montar(hueco, ctx, {}).
'use strict';
(function () {
  const { N, esc, coin, quieto, ms, dic, msgErr, clics, txt, html, lee, guarda, fx } = GM_JX;
  const J = GM_JX.juego('container');
  const en = GM_JX.en;
  const t = dic({
    'Subasta de containers': 'Container auction', 'Abre un container': 'Open a container', 'Abrir container': 'Open container', 'Abriendo…': 'Opening…',
    'cosas': 'items', 'a': 'to', 'Mínimo 2 en la mesa. Nadie puede jugarlo solo.': 'At least 2 at the table. Nobody can play it alone.',
    'Echáis un vistazo desde la puerta, pujáis a la vista y cada puja deja el reloj en 10 segundos. Quien gana se lleva todo lo de dentro y lo vende.': 'Take a look from the door, bid in the open and every bid puts the clock back to 10 seconds. The winner takes everything inside and sells it.',
    'Hay cosas a la vista, otras bajo una lona y otras en cajas cerradas. Lo tapado puede ser chatarra o una joya.': 'Some items are in plain sight, some under a tarp and some in closed boxes. What is covered can be junk or a gem.',
    'Vistazo': 'Peek', 'Bajo la lona': 'Under a tarp', 'Caja cerrada': 'Closed box', 'pequeña': 'small', 'mediana': 'medium', 'grande': 'large',
    'Salida': 'Starting bid', 'En la mesa': 'At the table', 'Sentarme': 'Take a seat', 'Levantarme': 'Leave the seat', 'Empezar subasta': 'Start the auction',
    'Faltan': 'Waiting for', 'para empezar': 'more to start', 'Ya podéis empezar': 'You can start now', 'La mesa se cierra en': 'The table closes in',
    'Puja actual': 'Current bid', 'Sin pujas todavía': 'No bids yet', 'va ganando': 'is winning', 'Vas ganando tú': 'You are winning',
    'Pujar': 'Bid', 'Sentarme para pujar': 'Take a seat to bid', '¡Va una!': 'Going once!', '¡Van dos!': 'Going twice!', '¡Adjudicado!': 'Sold!',
    'Tu puja se queda guardada. Si te superan, te la devolvemos al momento.': 'Your bid is held. If someone outbids you, you get it back at once.',
    'Pujas': 'Bids', 'Todavía no ha pujado nadie': 'Nobody has bid yet', 'segundos': 'seconds', 'Cerrando…': 'Closing…',
    'Chatarra': 'Junk', 'Común': 'Common', 'Raro': 'Rare', 'Joya': 'Gem', 'Roto': 'Broken', 'Usado': 'Used', 'Bueno': 'Good', 'Como nuevo': 'Like new',
    'Dentro': 'Inside', 'Pagó': 'Paid', 'Pagaste': 'You paid', 'Vender': 'Sell', 'Vendido': 'Sold', 'Vender todo por': 'Sell everything for',
    'Abrir otro': 'Open another', 'Último container': 'Last container', 'Nadie pujó. Esto es lo que había dentro': 'Nobody bid. This is what was inside',
    'Tu garaje': 'Your garage', 'Lo que ganaste y aún no has vendido. El precio no cambia.': 'What you won and have not sold yet. The price does not change.',
    'Últimos containers': 'Latest containers', 'Todavía no se ha subastado ninguno': 'None auctioned yet', 'desierto': 'no bids', 'por': 'for',
    'Preparando la subasta…': 'Getting the auction ready…', 'Se lo lleva': 'Goes to', 'Te lo llevas tú': 'You take it', 'Destapando': 'Uncovering',
    'Mesa caducada: nadie se sentó': 'Table expired: nobody sat down', 'Pista': 'Hint', 'Mirando': 'Watching', 'lo mejor': 'best find',
    'Sale ganando': 'Comes out ahead', 'Sale perdiendo': 'Comes out behind', 'Sales ganando': 'You come out ahead', 'Sales perdiendo': 'You come out behind',
    'Vendiendo…': 'Selling…', 'Hecho': 'Done', 'Pon una cantidad': 'Enter an amount',
  });
  const L = (es, eng) => (en() ? eng : es);
  const RAR = { chatarra: ['Chatarra', '#8a919c'], comun: ['Común', '#4b8cff'], raro: ['Raro', '#c04bff'], joya: ['Joya', '#f2c14e'] };
  const COND = { roto: 'Roto', usado: 'Usado', bueno: 'Bueno', nuevo: 'Como nuevo' };
  const FORMA = { alargado: '▬', redondo: '●', alto: '▮', plano: '▭', bulto: '◆' };
  const TAM = { pequena: 'pequeña', mediana: 'mediana', grande: 'grande' };
  const MAZO = '<svg viewBox="0 0 48 48" aria-hidden="true"><g class="ct-mz" transform="rotate(-45 20 17)"><rect x="9" y="10" width="22" height="13" rx="3"/><rect x="6.5" y="8" width="4.5" height="17" rx="1.6"/><rect x="29" y="8" width="4.5" height="17" rx="1.6"/><rect x="18.2" y="22" width="3.6" height="25" rx="1.8"/></g><rect class="ct-mz-b" x="2" y="41" width="22" height="5" rx="2.5"/></svg>';

  let el = null, D = null, err = null;
  const S = { on: false, tPoll: 0, tCd: 0, ocupa: false, saldo: null, ultima: 0, cargando: false, otra: false, seq: 0, hecho: 0,
    tema: lee('ct-tema') || 'garaje', puja: null, pujaR: null, rev: null, vistas: new Set(), quedo: null, msgK: '', llamada: '', vendiendo: false };

  const saldo = () => (S.saldo != null ? S.saldo : J.ctx ? J.ctx.saldo : 0);
  const visible = () => !!(el && el.isConnected && !document.hidden);
  const ronda = () => D && D.ronda;
  const viva = () => { const r = ronda(); return !!(r && (r.estado === 'mesa' || r.estado === 'pujas')) };
  const quedan = () => { const r = ronda(); return r && r.cierra ? Math.max(0, (ms(r.cierra) - J.ahora()) / 1000) : 0 };
  const yo = () => J.ctx && J.ctx.me;
  const sentado = (r) => !!(r && (r.dentro || []).includes(yo()));
  const suena = (n) => fx('sonido', n);
  const espera = (m) => new Promise((ok) => setTimeout(ok, m));
  const nom = (o) => esc(en() && o.nombre_en ? o.nombre_en : o.nombre);
  const signo = (v) => (v > 0 ? '+' + N(v) : v < 0 ? '−' + N(-v) : '0');
  const mmss = (s) => { s = Math.max(0, Math.ceil(s)); return Math.floor(s / 60) + ':' + String(s % 60).padStart(2, '0') };
  const tema = (k) => ((D && D.temas) || []).find((x) => x.tema === k) || { tema: k, nombre: k, nombre_en: k, color: '#c2410c', n_min: 5, n_max: 8 };
  const tnom = (x) => esc(en() ? x.nombre_en : x.nombre);
  const vivoRev = () => S.on && !!el && el.isConnected && !document.hidden;
  const tr = (n) => { if (window.GM_LANG && n && en()) try { GM_LANG.traduce(n) } catch {} };

  // la imagen o el icono de una cosa (las de Lujo traen URL entera de la app publicada; se pide la misma ruta en local)
  function cara(o, cls = '') {
    if (o.imagen) { const s = /^https?:\/\/pmbanks\.github\.io\/apuestas\/img\//.test(o.imagen) ? o.imagen.replace(/^https?:\/\/pmbanks\.github\.io\/apuestas\//, location.pathname.includes('/nueva/') ? '../' : '') : o.imagen; return `<img class="${cls}" src="${esc(s)}" alt="" decoding="async" onerror="this.style.visibility='hidden'">` }
    return `<span class="ct-emo ${cls}">${esc(o.icono || '📦')}</span>`;
  }

  /* ---------- el container: dos puertas de chapa que se abren en 3D ---------- */
  function contenedor(color, abre, interior = '') {
    return `<div class="ct-cont" style="--c:${esc(color)}" data-abre="${abre}" aria-hidden="true">
      <div class="ct-in"><div class="ct-luz"></div><div class="ct-dentro">${interior}</div></div>
      <div class="ct-pu izq"><i class="ct-barra"></i><i class="ct-barra b2"></i><i class="ct-placa"></i></div>
      <div class="ct-pu der"><i class="ct-barra"></i><i class="ct-barra b2"></i><i class="ct-asa"></i></div>
      <div class="ct-suelo"></div></div>`;
  }
  // las siluetas de dentro (de adorno: bultos y cajas apiladas)
  const bultos = (n) => Array.from({ length: Math.min(9, n || 6) }, (_, i) => `<i class="ct-b b${i % 5}"></i>`).join('');

  /* ---------- montar una vez ---------- */
  function crea() {
    el = document.createElement('div');
    el.className = 'ctn'; el.setAttribute('data-notr', '');
    el.innerHTML = `
      <header class="ct-h"><span class="ct-hi">${MAZO}</span><div><span class="lab">${L('Pujas a la vista', 'Open bidding')}</span><h2>${t('Subasta de containers')}</h2></div></header>
      <div class="ct-esc" data-ct-esc></div>
      <p class="ct-msg" data-ct-msg role="status"></p>
      <section class="ct-gar" data-ct-gar></section>
      <section class="ct-hist"><span class="lab">${t('Últimos containers')}</span><div data-ct-hist></div></section>`;
    clics(el, 'data-ct', (b) => accion(b.dataset.ct, b.dataset.v));
    el.addEventListener('input', (e) => {
      if (!e.target.matches('[data-ct-in]')) return;
      S.puja = Math.min(100000, parseInt(e.target.value.replace(/\D/g, ''), 10) || 0); boton();
    });
    el.addEventListener('focusout', (e) => { if (e.target.matches('[data-ct-in]') && S.puja) e.target.value = N(S.puja) });
    el.addEventListener('keydown', (e) => { if (e.key === 'Enter' && e.target.matches('[data-ct-in]')) { e.preventDefault(); accion('pujar') } });
    document.addEventListener('visibilitychange', () => { if (!document.hidden && S.on && visible()) carga(); else programa() });
  }

  /* ---------- datos ---------- */
  async function pide(fn, args) {
    const n = ++S.seq, d = await J.rpc(fn, args);
    if (n < S.hecho) return null;            // una respuesta de una peticion anterior a la ultima aplicada no pisa nada
    S.hecho = n; return d;
  }
  function errTxt(e) {
    const m = msgErr(e, 'db/091');
    if (!en()) return m;
    const R = [[/^La puja mínima ahora es (.+)$/, 'The minimum bid now is $1'], [/^La puja máxima es (.+)$/, 'The maximum bid is $1'],
      [/^Hacen falta al menos 2 en la mesa$/, 'At least 2 players must be at the table'], [/^Siéntate primero$/, 'Take a seat first'],
      [/^Siéntate en la mesa para pujar$/, 'Take a seat to bid'], [/^Vas ganando tú: espera a que alguien suba$/, 'You are winning: wait for someone to raise'],
      [/^La subasta de ese container ya ha acabado$/, 'That container auction is over'], [/^Ya hay un container en marcha: entra en ese$/, 'A container is already live: join that one'],
      [/^Ese container ya no está( en la mesa)?$/, 'That container is gone'], [/^Con la subasta empezada no te puedes levantar$/, 'You cannot leave once the auction has started'],
      [/^Eso ya está vendido o no es tuyo$/, 'That is already sold or not yours'], [/^No tienes saldo suficiente: te quedan (.+)$/, 'Not enough balance: you have $1 left']];
    for (const [re, x] of R) if (re.test(m)) return m.replace(re, x);
    return m;
  }
  async function carga() {
    if (!J.ctx) return;
    if (!visible()) { programa(); return }
    if (S.cargando) { S.otra = true; return }
    S.cargando = true; S.ultima = Date.now();
    try { const d = await pide('ct_estado'); if (d) recibe(d); err = null } catch (e) { err = errTxt(e); pinta() }
    S.cargando = false;
    if (S.otra) { S.otra = false; carga() }
    programa();
  }
  function recibe(d) {
    const antes = ronda();
    D = d; S.saldo = d.saldo;
    const r = d.ronda;
    if (r && antes && antes.id === r.id && r.estado === 'pujas' && antes.puja !== r.puja) {
      S.bigDe = antes.puja || antes.reserva;                                   // el numero grande sube contando desde aqui
      if (r.lider !== yo()) suena('ficha');
      // iba ganando yo y me han superado: aviso, sonido flojo y temblor
      if (antes.lider === yo() && r.lider !== yo() && antes.puja) { S.superado = { cant: antes.puja, t: Date.now() }; suena('pierde') }
    }
    if (r && antes && antes.id === r.id && antes.estado === 'mesa' && r.estado === 'pujas') suena('campana');
    // se acaba de cerrar (o se cerro hace poco y no se ha visto aqui): se destapa todo
    if (r && (r.estado === 'vendido' || r.estado === 'desierto') && !S.vistas.has(r.id)) {
      S.vistas.add(r.id);
      const hace = (J.ahora() - ms(r.cerrada)) / 1000;
      if (hace < 30 && !S.rev && visible()) { revela(r); return }
    }
    if (!S.rev) pinta();
  }
  function programa() {
    clearTimeout(S.tPoll);
    if (!S.on || !visible()) return;
    const r = ronda();
    let m = 15000;
    if (r && r.estado === 'pujas') m = Math.min(3000, Math.max(250, quedan() * 1000 + 350));
    else if (r && r.estado === 'mesa') m = Math.min(5000, Math.max(500, (ms(r.caduca) - J.ahora()) + 400));
    S.tPoll = setTimeout(carga, m);
  }

  /* ---------- pintar ---------- */
  function mensaje(m, k) { const p = el && el.querySelector('[data-ct-msg]'); if (!p) return; txt(p, m); p.className = 'ct-msg ' + (k || ''); S.msgK = m ? k : '' }
  function pinta() {
    if (!el || S.rev) return;
    const esc0 = el.querySelector('[data-ct-esc]');
    if (err) mensaje(err, 'lose');
    if (!D) { if (!err) html(esc0, `<p class="ct-carga">${t('Preparando la subasta…')}</p>`); return }
    const r = ronda();
    if (viva()) { S.quedo = null; if (r.estado === 'mesa') mesa(esc0, r); else pujas(esc0, r) }
    else if (S.quedo && r && r.id === S.quedo && esc0.querySelector('.ct-rev')) { /* se queda lo destapado */ }
    else lobby(esc0);
    garaje(); historial();
    if (!err && S.msgK !== 'fijo') mensaje('', '');
    reloj();
  }

  // ---- el vistazo: lo que se ve desde la puerta ----
  function hueco(o, rev) {
    if (rev) return revTile(o, false);
    if (o.clase === 'vista') return `<div class="ct-o vista">${cara(o, 'ct-o-i')}<span class="ct-o-n">${nom(o)}</span><em class="ct-o-c">${t(COND[o.cond] || '')}</em></div>`;
    if (o.clase === 'lona') return `<div class="ct-o lona f-${esc(o.forma || 'bulto')}"><span class="ct-lona"><i>${FORMA[o.forma] || '◆'}</i></span><span class="ct-o-n">${t('Bajo la lona')}</span><em class="ct-o-c">?</em></div>`;
    return `<div class="ct-o caja t-${esc(o.tam || 'mediana')}"><span class="ct-caja"><i></i></span><span class="ct-o-n">${t('Caja cerrada')}</span><em class="ct-o-c">${t(TAM[o.tam] || 'mediana')}</em></div>`;
  }
  function vistazo(r) {
    const os = r.objetos || [];
    return `<section class="ct-vz"><div class="ct-vz-h"><span class="lab">${t('Vistazo')} · ${os.length} ${t('cosas')}</span><p class="ct-pista">“${esc(en() ? r.pista_en : r.pista)}”</p></div>
      <div class="ct-grid">${os.map((o) => hueco(o)).join('')}</div></section>`;
  }

  // ---- sin container vivo: abrir uno, el ultimo y lo de antes ----
  function lobby(nodo) {
    const ts = D.temas || [], r = ronda();
    if (!ts.some((x) => x.tema === S.tema) && ts.length) S.tema = ts[0].tema;
    const ult = r && (r.estado === 'vendido' || r.estado === 'desierto') ? r : null, cad = r && r.estado === 'caducado' ? r : null;
    const h = `${ult ? `<section class="ct-ult"><span class="lab">${t('Último container')}</span>${resumen(ult, false)}</section>` : ''}
      ${cad ? `<p class="ct-cad">${t('Mesa caducada: nadie se sentó')}</p>` : ''}
      <section class="ct-nuevo">
        <div class="ct-nt"><h3>${t('Abre un container')}</h3>
          <p>${t('Echáis un vistazo desde la puerta, pujáis a la vista y cada puja deja el reloj en 10 segundos. Quien gana se lleva todo lo de dentro y lo vende.')}</p>
          <p class="ct-nt2">${t('Hay cosas a la vista, otras bajo una lona y otras en cajas cerradas. Lo tapado puede ser chatarra o una joya.')}</p>
          <p class="ct-min"><b>${t('Mínimo 2 en la mesa. Nadie puede jugarlo solo.')}</b></p></div>
        <div class="ct-temas" data-ct-temas>${ts.map((x) => `<button class="ct-tm ${S.tema === x.tema ? 'on' : ''}" data-ct="tema" data-v="${esc(x.tema)}" style="--c:${esc(x.color)}">
          ${contenedor(x.color, 0)}<b>${tnom(x)}</b><em>${x.n_min} ${t('a')} ${x.n_max} ${t('cosas')}</em></button>`).join('')}</div>
        <div class="ct-go-w"><button class="go ct-go" data-ct="crear" ${S.ocupa ? 'disabled' : ''}>${S.ocupa ? `<span>${t('Abriendo…')}</span>` : `<span class="ct-go-m">${MAZO}</span><span>${t('Abrir container')}</span><em>${tnom(tema(S.tema))}</em>`}</button></div>
      </section>`;
    html(nodo, h);
  }
  function resumen(r, grande) {
    const os = r.objetos || [], val = os.reduce((a, o) => a + (o.precio || 0), 0), mejor = os.slice().sort((a, b) => (b.precio || 0) - (a.precio || 0))[0];
    if (r.estado === 'desierto') return `<div class="ct-res des">${contenedor(r.color, 2, '')}<div><b>${tnom(r)}</b><em>${t('Nadie pujó. Esto es lo que había dentro')}: <span class="num">${N(val)}</span>${coin()}</em></div></div>`;
    const v = val - (r.pago || 0), mio = r.ganador === yo();
    return `<div class="ct-res ${v > 0 ? 'w' : v < 0 ? 'l' : ''} ${grande ? 'grande' : ''}">${mejor ? `<span class="ct-res-i" style="--r:${RAR[mejor.rareza] ? RAR[mejor.rareza][1] : '#888'}">${cara(mejor)}</span>` : ''}
      <div class="ct-res-t"><p class="ct-res-q">${J.av(r.ganador, 'sm')}${mio ? `<b>${t('Te lo llevas tú')}</b>` : `${t('Se lo lleva')} <b>${esc(J.nom(r.ganador))}</b>`} · ${tnom(r)}</p>
        <p class="ct-res-v"><span>${t(mio ? 'Pagaste' : 'Pagó')} <b class="num">${N(r.pago)}</b>${coin()}</span><span>${t('Dentro')} <b class="num">${N(val)}</b>${coin()}</span><b class="num ct-net">${signo(v)}</b></p>
        ${mejor ? `<p class="ct-res-m">${t('lo mejor')}: <span>${nom(mejor)}</span> <b class="num">${N(mejor.precio)}</b>${coin()}</p>` : ''}</div></div>`;
  }

  // ---- la mesa: el vistazo y quien se sienta ----
  function mesa(nodo, r) {
    const n = (r.dentro || []).length, falta = Math.max(0, 2 - n), yoS = sentado(r);
    const h = `<section class="ct-viva">
      <div class="ct-esc-a">${contenedor(r.color, 1, bultos(r.n))}
        <div class="ct-cab"><span class="lab">${tnom(r)}</span><p class="ct-sal">${t('Salida')} <b class="num">${N(r.reserva)}</b>${coin()}</p></div></div>
      <div class="ct-lado">
        <div class="ct-mesa"><span class="lab">${t('En la mesa')} · ${n}</span>
          <ul>${(r.dentro || []).map((u) => `<li class="${u === yo() ? 'yo' : ''}">${J.av(u, 'xl')}<b>${esc(J.nom(u))}</b></li>`).join('')}${falta ? Array.from({ length: falta }, () => '<li class="vacio"><span class="ct-silla"></span><b>?</b></li>').join('') : ''}</ul>
          <p class="ct-falta">${falta ? `${t('Faltan')} <b class="num">${falta}</b> ${t('para empezar')}` : t('Ya podéis empezar')}</p>
          <p class="ct-cdm">${t('La mesa se cierra en')} <b class="num" data-ct-cad>${mmss((ms(r.caduca) - J.ahora()) / 1000)}</b></p></div>
        <div class="ct-acc">${yoS ? `<button class="go ct-go" data-ct="empezar" ${falta || S.ocupa ? 'disabled' : ''}><span class="ct-go-m">${MAZO}</span><span>${t('Empezar subasta')}</span></button>
            <button class="ct-link" data-ct="levantar">${t('Levantarme')}</button>`
          : `<button class="go ct-go" data-ct="sentar" ${S.ocupa ? 'disabled' : ''}><span>${t('Sentarme')}</span></button>`}</div>
      </div></section>${vistazo(r)}`;
    html(nodo, h);
  }

  // ---- las pujas ----
  function pujas(nodo, r) {
    const yoS = sentado(r), lider = r.lider, min = r.puja == null ? r.reserva : r.puja + r.paso;
    if (S.pujaR !== r.id || (S.puja || 0) < min) { S.pujaR = r.id; S.puja = min }
    const chips = [[min, t('Pujar') + ' ' + N(min)], [Math.ceil(Math.max(min, (r.puja || r.reserva) * 1.1)), '+10 %'], [Math.ceil(Math.max(min, (r.puja || r.reserva) * 1.25)), '+25 %']]
      .filter(([v], i, a) => v <= r.tope && a.findIndex((x) => x[0] === v) === i);
    const lista = (r.pujas || []).map((p, i) => `<li class="${i === 0 ? 'top' : ''}">${J.av(p.player, 'sm')}<b>${esc(J.nom(p.player))}</b><span class="num">${N(p.cantidad)}</span>${coin()}</li>`).join('');
    const h = `<section class="ct-viva pujando">
      <div class="ct-esc-a">${contenedor(r.color, 1, bultos(r.n))}
        <div class="ct-cab"><span class="lab">${tnom(r)}</span><p class="ct-sal">${t('Salida')} <b class="num">${N(r.reserva)}</b>${coin()}</p></div></div>
      <div class="ct-lado">
        <div class="ct-actual"><span class="lab">${r.puja ? t('Puja actual') : t('Sin pujas todavía')}</span>
          <p class="ct-big"><b class="num" data-ct-big>${N(r.puja || r.reserva)}</b>${coin()}</p>
          <p class="ct-lider">${lider ? (lider === yo() ? `${J.av(lider, 'sm')}<b>${t('Vas ganando tú')}</b>` : `${J.av(lider, 'sm')}<b>${esc(J.nom(lider))}</b> ${t('va ganando')}`) : ''}</p>
          <div class="ct-reloj"><i data-ct-bar></i></div>
          <p class="ct-llama" data-ct-llama><b class="num" data-ct-cd></b> ${t('segundos')}</p></div>
        <div class="ct-pujar">${!yoS ? `<button class="go ct-go" data-ct="sentar"><span>${t('Sentarme para pujar')}</span></button>`
          : lider === yo() ? `<p class="ct-gano">${t('Vas ganando tú')}</p>`
          : `<div class="ct-qs">${chips.map(([v, k]) => `<button type="button" class="ct-q" data-ct="q" data-v="${v}">${k}</button>`).join('')}</div>
             <div class="ct-fila"><label class="ct-amt"><input data-ct-in inputmode="numeric" autocomplete="off" value="${N(S.puja)}" aria-label="${t('Pujar')}">${coin()}</label>
             <button class="go ct-bid" data-ct="pujar" data-ct-bid></button></div>`}
          <p class="ct-help">${t('Tu puja se queda guardada. Si te superan, te la devolvemos al momento.')}</p></div>
        <div class="ct-pujas"><span class="lab">${t('Pujas')}</span>${lista ? `<ul>${lista}</ul>` : `<p class="ct-vacio">${t('Todavía no ha pujado nadie')}</p>`}</div>
      </div></section>${vistazo(r)}`;
    const f = document.activeElement, escribiendo = f && f.matches && f.matches('[data-ct-in]') && nodo.contains(f) && nodo.dataset.r === String(r.id) && nodo.dataset.p === String(r.puja);
    if (escribiendo) return boton();
    if (f && nodo.contains(f)) f.blur();
    html(nodo, h); nodo.dataset.r = r.id; nodo.dataset.p = r.puja;
    boton(); subeBig(r); avisoSuperado();
  }
  // la puja grande sube contando desde la anterior (una vez por puja nueva)
  function subeBig(r) {
    const b = el.querySelector('[data-ct-big]'), de = S.bigDe; S.bigDe = null;
    if (!b || de == null || !r.puja || de === r.puja) return;
    b.classList.remove('ct-destella'); void b.offsetWidth; b.classList.add('ct-destella');
    if (quieto()) return;
    const t0 = performance.now(), a = de, z = r.puja;
    const paso = (t) => { if (!b.isConnected) return; const k = Math.min(1, (t - t0) / 500), e = 1 - Math.pow(1 - k, 3); b.textContent = N(a + (z - a) * e); if (k < 1) requestAnimationFrame(paso) };
    requestAnimationFrame(paso);
  }
  // "te han superado": 3 s en la zona de pujar
  function avisoSuperado() {
    const s0 = S.superado; if (!s0) return;
    if (Date.now() - s0.t > 3000) { S.superado = null; return }
    const z = el.querySelector('.ct-pujar'), big = el.querySelector('.ct-big');
    if (z && !z.querySelector('.ct-super')) z.insertAdjacentHTML('afterbegin', `<p class="ct-super">${L('Te han superado: te devolvemos', 'You were outbid:')} <b class="num">${N(s0.cant)}</b>${coin()}${en() ? ' returned' : ''}</p>`);
    if (big && !s0.temblo) { s0.temblo = 1; big.classList.remove('ct-tiembla'); void big.offsetWidth; big.classList.add('ct-tiembla') }
    clearTimeout(S.tSuper); S.tSuper = setTimeout(() => { S.superado = null; const x = el && el.querySelector('.ct-super'); if (x) x.remove() }, 3000 - (Date.now() - s0.t));
  }
  function boton() {
    const b = el && el.querySelector('[data-ct-bid]'), r = ronda(); if (!b || !r || r.estado !== 'pujas') return;
    const v = S.puja || 0, min = r.puja == null ? r.reserva : r.puja + r.paso;
    html(b, S.ocupa ? `<span>…</span>` : `<span class="ct-go-m">${MAZO}</span><span>${t('Pujar')}</span>`);
    b.disabled = S.ocupa || v < min || v > r.tope || v > saldo() || quedan() <= 0;
    const hp = el.querySelector('.ct-help');
    const por = v < min ? L(`La puja mínima ahora es ${N(min)}`, `The minimum bid now is ${N(min)}`) : v > r.tope ? L(`La puja máxima es ${N(r.tope)}`, `The maximum bid is ${N(r.tope)}`)
      : v > saldo() ? L(`No tienes saldo suficiente: te quedan ${N(saldo())}`, `Not enough balance: you have ${N(saldo())} left`) : '';
    if (hp) { txt(hp, por || t('Tu puja se queda guardada. Si te superan, te la devolvemos al momento.')); hp.classList.toggle('lose', !!por) }
  }
  // el reloj: la barra, los segundos y "va una, van dos"
  function reloj() {
    cancelAnimationFrame(S.tCd); clearTimeout(S.tCd);
    if (!el || !viva()) return;
    const paso = () => {
      if (!el.isConnected || !viva()) return;
      const r = ronda();
      if (r.estado === 'mesa') {
        const c = el.querySelector('[data-ct-cad]'); txt(c, mmss((ms(r.caduca) - J.ahora()) / 1000));
        S.tCd = setTimeout(() => requestAnimationFrame(paso), 500); return;
      }
      const q = quedan(), bar = el.querySelector('[data-ct-bar]'), cd = el.querySelector('[data-ct-cd]'), ll = el.querySelector('[data-ct-llama]');
      txt(cd, String(Math.ceil(q)));
      if (bar) bar.style.transform = `scaleX(${Math.min(1, q / 25).toFixed(3)})`;
      const k = q <= 0 ? 'fin' : q <= 3 ? 'dos' : q <= 6 ? 'una' : '';
      if (ll && k !== S.llamada) {
        S.llamada = k; ll.className = 'ct-llama ' + k;
        if (k === 'una') { ll.innerHTML = `<b>${t('¡Va una!')}</b>`; suena('tick') }
        else if (k === 'dos') { ll.innerHTML = `<b>${t('¡Van dos!')}</b>`; suena('tick') }
        else if (k === 'fin') ll.innerHTML = `<b>${t('Cerrando…')}</b>`;
        else ll.innerHTML = `<b class="num" data-ct-cd>${Math.ceil(q)}</b> ${t('segundos')}`;
      }
      if (q <= 0) { el.querySelectorAll('[data-ct="pujar"],[data-ct="q"]').forEach((x) => (x.disabled = true)); return }
      S.tCd = requestAnimationFrame(paso);
    };
    S.llamada = null;
    S.tCd = requestAnimationFrame(paso);
  }

  // ---- lo destapado: una cosa con su precio ----
  function revTile(o, tapada) {
    const rr = RAR[o.rareza] || RAR.chatarra, mio = ronda() && ronda().ganador === yo() && o.estado === 'garaje';
    return `<div class="ct-o rev ${esc(o.clase)} r-${esc(o.rareza)} ${tapada ? 'tapada' : ''} ${o.estado === 'vendido' ? 'vendida' : ''}" style="--r:${rr[1]}" data-o="${o.id}">
      <span class="ct-tapa">${o.clase === 'lona' ? `<span class="ct-lona"><i>${FORMA[o.forma] || '◆'}</i></span>` : o.clase === 'caja' ? '<span class="ct-caja"><i></i></span>' : ''}</span>
      <span class="ct-dent">${cara(o, 'ct-o-i')}<span class="ct-o-n">${nom(o)}</span>
        <em class="ct-o-c"><i class="ct-rz">${t(rr[0])}</i> · ${t(COND[o.cond] || '')}</em><b class="num ct-o-p">${N(o.precio)}${coin()}</b>
        ${mio ? `<button class="ct-vend" data-ct="vender" data-v="${o.id}">${t('Vender')}</button>` : o.estado === 'vendido' ? `<i class="ct-vdo">${t('Vendido')}</i>` : ''}</span></div>`;
  }

  /* ---------- al cerrar: se abren las puertas y se destapa una cosa tras otra ---------- */
  async function revela(r) {
    S.rev = { id: r.id }; cancelAnimationFrame(S.tCd); clearTimeout(S.tCd);
    const nodo = el.querySelector('[data-ct-esc]');
    const os = (r.objetos || []).slice();
    const orden = os.filter((o) => o.clase === 'vista').concat(os.filter((o) => o.clase !== 'vista').sort((a, b) => a.precio - b.precio));   // lo tapado al final, lo mejor lo ultimo
    const rapido = quieto() || document.documentElement.classList.contains('sin-anim');
    const vendido = r.estado === 'vendido', mio = r.ganador === yo();
    html(nodo, `<section class="ct-rev">
      <div class="ct-esc-a">${contenedor(r.color, 1, bultos(r.n))}<div class="ct-cab"><span class="lab">${tnom(r)}</span>
        <h3 data-ct-tit>${vendido ? `${t('¡Adjudicado!')} ${esc(J.nom(r.ganador))} · ${N(r.pago)}` : t('Nadie pujó. Esto es lo que había dentro')}</h3></div></div>
      <div class="ct-cuenta"><span>${t('Dentro')} <b class="num" data-ct-tot>0</b>${coin()}</span>${vendido ? `<span>${t(mio ? 'Pagaste' : 'Pagó')} <b class="num">${N(r.pago)}</b>${coin()}</span><b class="num ct-net" data-ct-net></b>` : ''}</div>
      <div class="ct-grid rev">${orden.map((o) => revTile(o, true)).join('')}</div>
      <div class="ct-fin" data-ct-fin></div></section>`);
    tr(nodo);
    mensaje('', '');
    let completo = false;
    try {
      if (vendido) { const g = nodo.querySelector('.ct-cab'); g.insertAdjacentHTML('beforeend', `<span class="ct-golpe">${MAZO}</span>`); suena('bolaCae'); setTimeout(() => suena('campana'), 120) }
      await espera(rapido ? 100 : 1300);
      if (!vivoRev()) throw 0;
      nodo.querySelector('.ct-cont').dataset.abre = '2';                         // se abren las dos puertas
      await espera(rapido ? 100 : 900);
      let tot = 0;
      const tiles = [...nodo.querySelectorAll('.ct-grid.rev .ct-o')], tt = nodo.querySelector('[data-ct-tot]'), net = nodo.querySelector('[data-ct-net]');
      for (let i = 0; i < orden.length; i++) {
        const o = orden[i], tl = tiles[i];
        if (!vivoRev()) throw 0;
        if (!rapido) {
          if (o.clase === 'caja') { tl.classList.add('sacude'); await espera(650) }
          else if (o.clase === 'lona') { tl.classList.add('tira'); await espera(300) }
        }
        tl.classList.remove('tapada', 'sacude', 'tira'); tl.classList.add('sale');
        try { tl.scrollIntoView({ block: 'nearest', behavior: rapido ? 'auto' : 'smooth' }) } catch {}
        tot += o.precio; txt(tt, N(tot));
        if (net) { const v = tot - r.pago; txt(net, signo(v)); net.className = 'num ct-net ' + (v > 0 ? 'w' : v < 0 ? 'l' : '') }
        suena(o.rareza === 'joya' ? 'gema' : o.rareza === 'raro' ? 'campana' : 'ficha');
        if (o.rareza === 'joya' && !rapido) fx('gana', o.precio, { el: tl });
        await espera(rapido ? 40 : o.clase === 'vista' ? 420 : o.rareza === 'joya' ? 1300 : 750);
      }
      if (vendido && mio) { const v = tot - r.pago; if (v > 0) suena('monedas'); else if (v < 0) fx('pierde', -v, { el: nodo.querySelector('.ct-cuenta') }) }
      completo = true;
    } catch (e) { /* si se sale a medias, al volver se ve quieto */ }
    finally {
      S.rev = null; S.quedo = completo ? r.id : null;
      if (completo) finRev(nodo, r);
      pinta();
      const c = J.ctx; if (c && c.refresh) try { c.refresh() } catch {}
      programa();
    }
  }
  // lo de abajo de lo destapado: vender todo (si es tuyo) y abrir otro
  function finRev(nodo, r) {
    const f = nodo.querySelector('[data-ct-fin]'); if (!f) return;
    const mios = (r.objetos || []).filter((o) => o.estado === 'garaje' && r.ganador === yo() && !nodo.querySelector(`.ct-o.vendida[data-o="${o.id}"]`)), suma = mios.reduce((a, o) => a + o.precio, 0);
    const tit = nodo.querySelector('[data-ct-tit]');
    if (r.estado === 'vendido' && tit) {
      const v = (r.objetos || []).reduce((a, o) => a + o.precio, 0) - r.pago, mio = r.ganador === yo();
      txt(tit, `${mio ? t(v >= 0 ? 'Sales ganando' : 'Sales perdiendo') : `${J.nom(r.ganador)} · ${t(v >= 0 ? 'Sale ganando' : 'Sale perdiendo')}`} ${signo(v)}`);
    }
    html(f, `${mios.length ? `<button class="go ct-go" data-ct="vendertodo" data-v="${mios.map((o) => o.id).join(',')}"><span>${t('Vender todo por')}</span><b class="num">${N(suma)}</b>${coin()}</button>` : ''}
      <button class="go ghost ct-go" data-ct="otro"><span class="ct-go-m">${MAZO}</span><span>${t('Abrir otro')}</span></button>`);
    nodo.querySelectorAll('.ct-o.rev').forEach((x) => x.classList.remove('tapada'));
  }
  // al vender sin repintar lo destapado: solo cambian las cosas vendidas y los botones
  function marcaVendidas(ids) {
    const nodo = el.querySelector('.ct-rev'); if (!nodo) return;
    for (const id of ids) {
      const tl = nodo.querySelector(`.ct-o[data-o="${id}"]`); if (!tl) continue;
      tl.classList.add('vendida'); const b = tl.querySelector('.ct-vend'); if (b) b.outerHTML = `<i class="ct-vdo">${t('Vendido')}</i>`;
    }
    const r = ronda(); if (r) finRev(nodo, r);
  }

  // ---- tu garaje ----
  function garaje() {
    const g = el && el.querySelector('[data-ct-gar]'); if (!g || !D) return;
    const xs = D.garaje || [], suma = xs.reduce((a, o) => a + o.precio, 0);
    // lo de la subasta que se esta ensenando ya tiene sus botones ahi
    const aqui = S.quedo && el.querySelector('.ct-rev') ? S.quedo : null, l = xs.filter((o) => o.ronda !== aqui);
    html(g, l.length ? `<span class="lab">${t('Tu garaje')} · ${l.length}</span><p class="ct-gar-t">${t('Lo que ganaste y aún no has vendido. El precio no cambia.')}</p>
      <div class="ct-gar-l">${l.map((o) => `<div class="ct-gi" style="--r:${(RAR[o.rareza] || RAR.chatarra)[1]}">${cara(o, 'ct-gi-i')}<span><b>${nom(o)}</b><em>${t((RAR[o.rareza] || RAR.chatarra)[0])} · ${t(COND[o.cond] || '')}</em></span>
        <b class="num">${N(o.precio)}${coin()}</b><button class="ct-vend" data-ct="vender" data-v="${o.id}">${t('Vender')}</button></div>`).join('')}</div>
      ${l.length > 1 ? `<button class="go ghost ct-go" data-ct="vendertodo" data-v="${l.map((o) => o.id).join(',')}"><span>${t('Vender todo por')}</span><b class="num">${N(l.reduce((a, o) => a + o.precio, 0))}</b>${coin()}</button>` : ''}` : '');
    void suma;
  }

  // ---- ultimos containers ----
  function historial() {
    const nodo = el && el.querySelector('[data-ct-hist]'); if (!nodo || !D) return;
    const xs = (D.historial || []).slice(), r = ronda();
    if (r && (r.estado === 'vendido' || r.estado === 'desierto') && !S.rev) xs.unshift({ id: r.id, tema: r.tema, estado: r.estado, ganador: r.ganador, pago: r.pago,
      valor: (r.objetos || []).reduce((a, o) => a + o.precio, 0), mejor: (r.objetos || []).slice().sort((a, b) => b.precio - a.precio)[0], n: (r.objetos || []).length });
    const vistos = new Set(), l = xs.filter((x) => (vistos.has(x.id) ? false : vistos.add(x.id))).slice(0, 8);
    html(nodo, l.length ? l.map((x) => {
      const tm = tema(x.tema), v = (x.valor || 0) - (x.pago || 0), des = x.estado === 'desierto';
      return `<div class="ct-hr ${des ? 'des' : v > 0 ? 'w' : v < 0 ? 'l' : ''}"><span class="ct-hr-c" style="--c:${esc(tm.color)}"></span>
        <span class="ct-hr-n"><b>${tnom(tm)}</b><em>${des ? t('desierto') : `${J.av(x.ganador, 'sm')}${esc(J.nom(x.ganador))} ${t('por')} <span class="num">${N(x.pago)}</span>`}${x.mejor ? ` · ${nom(x.mejor)}` : ''}</em></span>
        <span class="num ct-hr-v">${N(x.valor)}${coin()}</span><b class="num ct-hr-x">${des ? '·' : signo(v)}</b></div>`;
    }).join('') : `<p class="ct-vacio">${t('Todavía no se ha subastado ninguno')}</p>`);
  }

  /* ---------- acciones ---------- */
  async function llama(fn, args) {
    S.ocupa = true; boton();
    try { const d = await pide(fn, args); if (d) recibe(d); err = null; return d || true }
    catch (e) { mensaje(errTxt(e), 'lose'); S.msgK = 'fijo'; setTimeout(() => { if (S.msgK === 'fijo') { S.msgK = ''; mensaje('', '') } }, 4000); carga(); return false }
    finally { S.ocupa = false; if (!S.rev) { if (el.querySelector('.ct-rev') && S.quedo) { garaje(); historial() } else pinta() } programa() }
  }
  async function vender(ids) {
    if (!ids.length || S.vendiendo) return;
    S.vendiendo = true;
    const d = await llama('ct_vender', { p_ids: ids });
    S.vendiendo = false;
    if (!d) return;
    // d === true: vendio, pero una respuesta mas nueva ya se aplico (puede ser de antes de la venta): se marca igual y se vuelve a pedir
    if (d.vendido) { suena('monedas'); fx('gana', d.vendido, { el: el.querySelector('[data-ct-fin]') || el.querySelector('[data-ct-gar]') }) } else carga();
    marcaVendidas(ids); const c = J.ctx; if (c && c.refresh) try { c.refresh() } catch {}
  }
  async function accion(a, v) {
    const r = ronda();
    if (a === 'tema') { S.tema = v; guarda('ct-tema', v); pinta(); return }
    if (a === 'q') { S.puja = +v; const i = el.querySelector('[data-ct-in]'); if (i) i.value = N(S.puja); boton(); if (!S.ocupa) accion('pujar'); return }
    if (S.ocupa || S.rev) return;
    if (a === 'otro') { S.quedo = null; pinta(); try { el.scrollIntoView({ block: 'start', behavior: 'smooth' }) } catch {} return }
    if (a === 'vender') { vender([+v]); return }
    if (a === 'vendertodo') { vender(String(v || '').split(',').map(Number).filter(Boolean).slice(0, 60)); return }   // la base vende hasta 60 de una vez
    if (a === 'crear') { if (await llama('ct_crear', { p_tema: S.tema })) suena('campana'); return }
    if (!r) return;
    if (a === 'sentar') { await llama('ct_sentar', { p_id: r.id }); return }
    if (a === 'levantar') { await llama('ct_levantar', { p_id: r.id }); return }
    if (a === 'empezar') { await llama('ct_empezar', { p_id: r.id }); return }
    if (a === 'pujar') {
      if (r.estado !== 'pujas') return;
      const nodo = el.querySelector('[data-ct-esc]');
      if (nodo.dataset.r !== String(r.id)) { pinta(); return }        // lo que se ve es de otra subasta
      const x = S.puja || 0;
      if (!x) { mensaje(t('Pon una cantidad'), 'lose'); return }
      if (await llama('ct_pujar', { p_id: r.id, p_cantidad: x })) suena('ficha');
    }
  }

  window.GM_CONTAINER = {
    montar(hueco, c) {
      J.ctx = c;
      if (!el) crea();
      if (hueco && hueco !== el) hueco.replaceWith(el);
      if (S.saldo == null && c.saldo != null) S.saldo = c.saldo;
      if (!S.on) { S.on = true; J.escucha(carga); pinta(); carga(); return }
      if (Date.now() - S.ultima > 1500) carga(); else programa();
    },
    para() { S.on = false; clearTimeout(S.tPoll); cancelAnimationFrame(S.tCd); clearTimeout(S.tCd); J.calla() },
    ocupado: () => !!S.rev || S.ocupa,
    refresca: () => carga(),
    _d: () => ({ D, S }),
  };
})();
