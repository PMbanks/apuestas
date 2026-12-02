// Subasta a ciegas (PM 02-12, db/089). Una caja normal (CS2 o Lujo) sale a subasta: cada uno puja EN SECRETO mientras corre la cuenta
// atras (60 s, o menos si todos los de la mesa ya han pujado). La puja mas alta se la lleva, paga lo que pujo y abre la caja con la
// misma tira de Cajas; los demas no pagan nada. Al cerrar se abren las pujas una a una, de la mas baja a la mas alta, con suspense.
// Todo lo de dinero lo hace la base (sb_pujar, sb_cerrar): aqui solo se pide y se pinta. Las pujas de los demas NO llegan al navegador
// hasta que la subasta se cierra (sb_estado solo manda tu puja y quien ha pujado), asi que no hay nada que espiar.
// juegos.js deja un hueco [data-jx-hueco] en la pestana Subasta y llama a GM_SUBASTA.montar(hueco, ctx, { rank }).
'use strict';
(function () {
  const { N, esc, coin, quieto, ms, dic, msgErr, clics, txt, html, lee, guarda, fx } = GM_JX;
  const J = GM_JX.juego('subasta');
  const en = GM_JX.en;
  const t = dic({
    'Subasta a ciegas': 'Blind auction', 'Pujas secretas': 'Sealed bids', 'Abre una subasta': 'Start an auction', 'Abrir subasta': 'Start auction',
    'Abriendo…': 'Starting…', 'Sorpresa': 'Surprise', 'Una caja al azar': 'A random box', 'En tienda': 'In shop', 'Salida': 'Starting bid',
    'Caja en subasta': 'Box up for auction', 'segundos': 'seconds', 'En la mesa': 'At the table', 'ha pujado': 'has bid', 'has pujado': 'have bid', 'pensando': 'thinking',
    'Pujar en secreto': 'Place sealed bid', 'Cambiar puja': 'Change bid', 'Tu puja secreta': 'Your sealed bid', 'Retirar puja': 'Withdraw bid',
    'Salir de la mesa': 'Leave the table', 'Sentarme en la mesa': 'Take a seat', 'Nadie más la ve hasta el final': 'Nobody else sees it until the end',
    'Pon una cantidad': 'Enter an amount', 'Pujando…': 'Bidding…', 'Más que en la tienda. Toca otra vez': 'More than the shop price. Tap again',
    'Se cierra cuando pujen todos': 'It closes when everyone has bid', 'Cerrando la subasta…': 'Closing the auction…', 'Se abren las pujas': 'Opening the bids',
    'sobre cerrado': 'sealed', 'sin saldo': 'no funds', 'Nadie ha pujado': 'Nobody bid', 'La caja vuelve a su sitio': 'The box goes back on the shelf',
    'Ninguna puja válida': 'No valid bid', 'Abriendo la caja': 'Opening the box',
    'se lleva': 'takes', 'Pagó': 'Paid', 'Vale': 'Worth', 'Ya está en tu inventario': 'It is already in your inventory', 'Últimas subastas': 'Latest auctions',
    'Todavía no ha habido ninguna': 'There have not been any yet', 'desierta': 'no bids', 'sin pujas válidas': 'no valid bids', 'por': 'for', 'Última subasta': 'Last auction',
    'Preparando la subasta…': 'Getting the auction ready…', 'Abrir otra': 'Start another', 'Todo': 'All', 'Lujo': 'Luxury', 'Cargando cajas…': 'Loading boxes…',
    'Todos pujan en secreto 60 segundos. La puja más alta se lleva la caja y la abre; los demás no pagan nada.': 'Everyone bids in secret for 60 seconds. The highest bid takes the box and opens it; everyone else pays nothing.',
    'Empate: gana quien pujó antes. La salida la pone la casa: lo que vale de media la caja.': 'Tie: the earliest bid wins. The house sets the starting bid: what the box is worth on average.',
    'Puedes cambiarla o retirarla hasta el final.': 'You can change or withdraw it until the end.', 'Mirando': 'Watching',
    'Hay una subasta en marcha': 'An auction is live', 'Pujar': 'Bid', 'de': 'of', 'han pujado': 'have bid', 'Sale ganando': 'Comes out ahead', 'Sale perdiendo': 'Comes out behind', 'Queda igual': 'Breaks even',
    'Tu puja': 'Your bid', 'Pagaste': 'You paid', 'Te la llevas tú': 'You take it', '¡Es tuya!': 'It is yours!', 'Adjudicada a': 'Sold to', 'La puja mínima es': 'The minimum bid is', 'La puja máxima es': 'The maximum bid is', 'No tienes saldo suficiente: te quedan': 'Not enough balance: you have', 'Ganas tú': 'You win', 'Te quedas sin ella': 'You miss out',
    'Empate: gana quien pujó antes': 'Tie: the earliest bid wins',
  });
  const L = (es, eng) => (en() ? eng : es);
  const CDN = 'https://community.akamai.steamstatic.com/economy/image/';
  const src = (p, s = 256) => (!p ? '' : /^https?:/.test(p) ? p : `${CDN}${p}/${s}fx${s}f`);
  const pic = (p, cls = '') => (p ? `<img class="${cls}" src="${esc(src(p))}" alt="" decoding="async" onerror="this.style.visibility='hidden'">` : '');
  const RAR = { esp: '#e4ae39', cov: '#eb4b4b', cla: '#d32ce6', res: '#8847ff', mil: '#4b69ff' };
  const MAZO = '<svg viewBox="0 0 48 48" aria-hidden="true"><g class="sb-mz-c" transform="rotate(-45 20 17)"><rect x="9" y="10" width="22" height="13" rx="3"/><rect x="6.5" y="8" width="4.5" height="17" rx="1.6"/><rect x="29" y="8" width="4.5" height="17" rx="1.6"/><rect x="18.2" y="22" width="3.6" height="25" rx="1.8"/></g><rect class="sb-mz-b" x="2" y="41" width="22" height="5" rx="2.5"/></svg>';
  const SOBRE = '<svg viewBox="0 0 40 28" aria-hidden="true"><rect x="1.5" y="1.5" width="37" height="25" rx="4"/><path d="M2.5 3.5l17.5 13 17.5-13"/></svg>';
  const VUELTA = 900;                      // ms entre puja y puja al abrirlas
  const MAZO_MS = 1700, RESULTADO_MS = 900;

  let el = null, hooks = {}, D = null, err = null;
  const S = { on: false, tPoll: 0, tCd: 0, ocupa: false, saldo: null, ultima: 0, cargando: false, otra: false, sure: null, sureT: 0,
    seq: 0, hecho: 0, formR: null,
    caja: lee('sb-caja') || '', cat: lee('sb-cat') === 'lujo' ? 'lujo' : 'cs2', puja: null, cajas: null, rev: null, vistas: new Set(), fin: null, verH: null, msg: '', msgK: '' };

  const saldo = () => (S.saldo != null ? S.saldo : J.ctx ? J.ctx.saldo : 0);
  const visible = () => !!(el && el.isConnected && !document.hidden);
  const ronda = () => D && D.ronda;
  const abierta = () => { const r = ronda(); return !!(r && r.estado === 'pujas') };
  const quedan = () => { const r = ronda(); return r ? Math.max(0, (ms(r.cierra) - J.ahora()) / 1000) : 0 };
  const yo = () => J.ctx && J.ctx.me;
  const dentro = (r) => !!(r && (r.dentro || []).some((d) => d.player === yo()));
  const suena = (n) => fx('sonido', n);
  const espera = (m) => new Promise((ok) => setTimeout(ok, m));
  const neto = (r) => (r && r.item ? r.item.value - r.pago : 0);
  const signo = (v) => (v > 0 ? '+' + N(v) : v < 0 ? '−' + N(-v) : '0');
  const seg = (s) => { const v = (Math.round(s * 10) / 10).toFixed(1); return (en() ? v : v.replace('.', ',')) + ' s' };

  /* ---------- montar una vez ---------- */
  function crea() {
    el = document.createElement('div');
    el.className = 'sba'; el.setAttribute('data-notr', '');
    el.innerHTML = `
      <header class="sb-h"><span class="sb-mazo" data-sb-mazo>${MAZO}</span>
        <div class="sb-ht"><span class="lab">${t('Pujas secretas')}</span><h2>${t('Subasta a ciegas')}</h2></div></header>
      <div class="sb-esc" data-sb-esc></div>
      <p class="sb-msg" data-sb-msg role="status"></p>
      <section class="sb-hist"><span class="lab">${t('Últimas subastas')}</span><div data-sb-hist></div></section>`;
    clics(el, 'data-sb', (b) => accion(b.dataset.sb, b.dataset.v));
    el.addEventListener('input', (e) => {
      if (!e.target.matches('[data-sb-in]')) return;
      S.puja = Math.min(100000, parseInt(e.target.value.replace(/\D/g, ''), 10) || 0); S.sure = null; boton();
    });
    el.addEventListener('focusout', (e) => { if (e.target.matches('[data-sb-in]') && S.puja) e.target.value = N(S.puja) });
    el.addEventListener('keydown', (e) => { if (e.key === 'Enter' && e.target.matches('[data-sb-in]')) { e.preventDefault(); accion('pujar') } });
    document.addEventListener('visibilitychange', () => { if (!document.hidden && S.on && visible()) carga(); else programa() });
  }

  /* ---------- datos ---------- */
  async function carga() {
    if (!J.ctx) return;
    if (!visible()) { programa(); return }
    if (S.cargando) { S.otra = true; return }
    S.cargando = true; S.ultima = Date.now();
    try { const d = await pide('sb_estado'); if (d) recibe(d); err = null } catch (e) { err = errTxt(e); pinta() }
    S.cargando = false;
    if (S.otra) { S.otra = false; carga() }
    programa();
  }
  // cada respuesta lleva el numero de su peticion: una respuesta de una peticion anterior a la ultima aplicada no pisa nada
  // (un sb_estado lento que llega despues de pujar o de cerrar traeria la subasta de antes)
  async function pide(fn, args) {
    const n = ++S.seq, d = await J.rpc(fn, args);
    if (n < S.hecho) return null;
    S.hecho = n; return d;
  }
  // los errores de la base, en ingles si hace falta
  function errTxt(e) {
    const m = msgErr(e, 'db/089');
    if (!en()) return m;
    const R = [[/^La puja mínima es (.+)$/, 'The minimum bid is $1'], [/^La puja máxima es (.+)$/, 'The maximum bid is $1'], [/^Esa subasta ya ha cerrado$/, 'That auction has already closed'],
      [/^Esa subasta no existe$/, 'That auction does not exist'], [/^Ya hay una subasta en marcha: entra en esa$/, 'An auction is already live: join that one'],
      [/^Esa caja no se puede subastar$/, 'That box cannot be auctioned'], [/^No tienes saldo suficiente: te quedan (.+)$/, 'Not enough balance: you have $1 left'], [/^Tienes que entrar primero$/, 'You need to log in first']];
    for (const [re, x] of R) if (re.test(m)) return m.replace(re, x);
    return m;
  }
  async function cajas() {
    if (S.cajas || !J.ctx) return;
    try {
      const l = await J.rpc('cs_cases');
      S.cajas = (l || []).filter((c) => c.cat !== 'cosmeticos');
      if (!abierta() && !S.ocupa) pinta();
    } catch {}
  }
  function recibe(d) {
    const antes = ronda();
    D = d; S.saldo = d.saldo;
    const r = d.ronda;
    // la subasta se acaba de cerrar (o se cerro hace poco y no se ha visto aqui): se abren las pujas con suspense
    if (r && r.estado !== 'pujas' && !S.vistas.has(r.id)) {
      S.vistas.add(r.id);
      const hace = (J.ahora() - ms(r.cerrada)) / 1000;
      if (hace < 25 && !S.rev && visible()) { revela(r); return }
      S.fin = r;
    }
    if (r && r.estado === 'pujas' && antes && antes.id === r.id && antes.mia == null && r.mia) suena('ficha');
    if (!S.rev) pinta();
  }
  // cada cuanto se vuelve a pedir: con la subasta abierta, justo al acabar el tiempo (para que se cierre) y cada 5 s por si se pierde un pulso
  function programa() {
    clearTimeout(S.tPoll);
    if (!S.on || !visible()) return;
    let m = 15000;
    if (abierta()) m = Math.min(5000, Math.max(250, quedan() * 1000 + 350));
    S.tPoll = setTimeout(carga, m);
  }

  /* ---------- pintar ---------- */
  function pinta() {
    if (!el || S.rev) return;
    const esc0 = el.querySelector('[data-sb-esc]');
    if (err) { mensaje(err, 'lose'); }
    if (!D) { if (!err) html(esc0, `<p class="sb-carga">${t('Preparando la subasta…')}</p>`); historial(); return }
    if (abierta()) { S.quedo = null; vivo(esc0) }
    // la subasta que se acaba de ver abrir se queda en pantalla (pujas, tira y premio) hasta que se toca Abrir otra o empieza otra
    else if (S.quedo && ronda() && ronda().id === S.quedo && esc0.querySelector('.sb-rev')) { historial(); return }
    else lobby(esc0);
    historial();
    if (!err && S.msgK !== 'fijo') mensaje('', '');
    reloj();
  }
  function mensaje(m, k) { const p = el && el.querySelector('[data-sb-msg]'); if (!p) return; txt(p, m); p.className = 'sb-msg ' + (k || ''); S.msgK = m ? k : '' }

  // ---- sin subasta abierta: la ultima y abrir otra ----
  function lobby(nodo) {
    const ult = S.fin || (ronda() && ronda().estado !== 'pujas' ? ronda() : null);
    const lista = S.cajas || [], hay = lista.length;
    const grupo = lista.filter((c) => (S.cat === 'lujo' ? c.cat === 'lujo' : c.cat !== 'lujo'));
    if (S.caja && !lista.some((c) => c.id === S.caja) && hay) S.caja = '';
    const sel = lista.find((c) => c.id === S.caja);
    const cartas = [`<button class="sb-cj sorpresa ${!S.caja ? 'on' : ''}" data-sb="caja" data-v=""><span class="sb-cj-i"><b>?</b></span><span class="sb-cj-n">${t('Sorpresa')}</span><span class="sb-cj-p">${t('Una caja al azar')}</span></button>`]
      .concat(grupo.map((c) => `<button class="sb-cj ${S.caja === c.id ? 'on' : ''}" data-sb="caja" data-v="${esc(c.id)}"><span class="sb-cj-i">${pic(c.image)}</span><span class="sb-cj-n">${esc(c.name)}</span><span class="sb-cj-p num">${N(c.price)}${coin()}</span></button>`)).join('');
    const h = `${ult ? ultimaHtml(ult) : ''}
      <section class="sb-nueva">
        <div class="sb-nt"><h3>${t('Abre una subasta')}</h3>
          <p>${t('Todos pujan en secreto 60 segundos. La puja más alta se lleva la caja y la abre; los demás no pagan nada.')}</p>
          <p class="sb-nt2">${t('Empate: gana quien pujó antes. La salida la pone la casa: lo que vale de media la caja.')}</p></div>
        <nav class="sb-cats"><button class="${S.cat === 'cs2' ? 'on' : ''}" data-sb="cat" data-v="cs2">CS2</button><button class="${S.cat === 'lujo' ? 'on' : ''}" data-sb="cat" data-v="lujo">${t('Lujo')}</button></nav>
        <div class="sb-cjs" data-sb-cjs>${hay ? cartas : `<p class="sb-carga">${t('Cargando cajas…')}</p>`}</div>
        <div class="sb-go-w"><button class="go sb-go" data-sb="crear" ${S.ocupa ? 'disabled' : ''}>${S.ocupa ? `<span>${t('Abriendo…')}</span>` : `<span class="sb-go-m">${MAZO}</span><span>${t('Abrir subasta')}</span>${sel ? `<em data-notr>${esc(sel.name)}</em>` : ''}`}</button></div>
      </section>`;
    if (html(nodo, h)) {
      // la caja elegida a la vista en la tira
      const on = nodo.querySelector('.sb-cj.on'), w = nodo.querySelector('[data-sb-cjs]');
      if (on && w && !w._v) { w._v = 1; w.scrollLeft = Math.max(0, on.offsetLeft - w.clientWidth / 2 + on.offsetWidth / 2) }
    }
    if (!S.cajas) cajas();
  }
  function ultimaHtml(r) {
    const c = `<span class="sb-u-c">${pic(r.imagen)}</span>`;
    if (r.estado === 'desierta') return `<section class="sb-ult des"><span class="lab">${t('Última subasta')}</span><div class="sb-u">${c}<p><b data-notr>${esc(r.nombre)}</b><em>${(r.pujas || []).length ? t('Ninguna puja válida') : t('Nadie ha pujado')}. ${t('La caja vuelve a su sitio')}</em></p></div></section>`;
    return `<section class="sb-ult"><span class="lab">${t('Última subasta')}</span>${resultadoHtml(r, false)}</section>`;
  }
  // el premio de una subasta cerrada: quien, que ha salido, cuanto pago y si sale ganando
  function resultadoHtml(r, grande) {
    const tira = window.GM_CAJAS && GM_CAJAS.tira, it = r.item, x = it && tira ? tira.item(it.item) : null, v = neto(r);
    const col = x ? RAR[x.rarity] || RAR.mil : 'var(--acc)';
    const nm = x && x.name && x.name !== '·' ? x.name : L('Un objeto de la caja', 'An item from the box');
    const yoGano = r.ganador === yo();
    return `<div class="sb-res ${grande ? 'grande' : ''} ${v > 0 ? 'w' : v < 0 ? 'l' : ''}" style="--c:${col}">
      <span class="sb-res-i">${x && x.image ? pic(x.image) : pic(r.imagen)}</span>
      <div class="sb-res-t"><p class="sb-res-q">${J.av(r.ganador, 'sm')}${yoGano ? `<b>${t('Te la llevas tú')}</b>` : `<b>${esc(J.nom(r.ganador))}</b> ${t('se lleva')}`}</p>
        <b class="sb-res-n" data-notr>${esc(nm)}</b>
        <p class="sb-res-v"><span>${t(yoGano ? 'Pagaste' : 'Pagó')} <b class="num">${N(r.pago)}</b>${coin()}</span><span>${t('Vale')} <b class="num">${N(it ? it.value : 0)}</b>${coin()}</span><b class="num sb-net">${signo(v)}</b></p>
        ${grande && yoGano ? `<p class="sb-res-y">${t('Ya está en tu inventario')}</p>` : ''}</div></div>`;
  }

  // ---- la subasta abierta ----
  function vivo(nodo) {
    const r = ronda(), mia = r.mia, me = dentro(r), todos = r.dentro || [], pujaron = todos.filter((d) => d.pujo).length;
    if (S.puja == null || S.pujaR !== r.id) { S.pujaR = r.id; S.puja = mia ? mia.cantidad : r.reserva }
    const mesa = todos.map((d) => `<li class="${d.pujo ? 'si' : ''} ${d.player === yo() ? 'yo' : ''}">${J.av(d.player, 'xl')}<span><b>${esc(J.nom(d.player))}</b><em>${d.pujo ? t(d.player === yo() ? 'has pujado' : 'ha pujado') : t('pensando') + '…'}</em></span>${d.pujo ? `<i class="sb-sello">${SOBRE}</i>` : ''}</li>`).join('');
    const chips = [['Salida', r.reserva], ['+10 %', Math.ceil(r.reserva * 1.1)], ['+25 %', Math.ceil(r.reserva * 1.25)], ['En tienda', r.tienda]]
      .filter(([, v]) => v <= r.tope).map(([k, v]) => `<button type="button" data-sb="q" data-v="${v}">${k.startsWith('+') ? k : t(k)}</button>`).join('');
    const h = `<section class="sb-vivo">
      <div class="sb-caja"><span class="sb-halo" aria-hidden="true"></span><span class="sb-caja-i">${pic(r.imagen)}</span><span class="sb-q" aria-hidden="true">?</span></div>
      <div class="sb-datos">
        <span class="lab">${t('Caja en subasta')}</span>
        <h3 data-notr>${esc(r.nombre)}</h3>
        <p class="sb-pre"><span>${t('En tienda')} <b class="num">${N(r.tienda)}</b>${coin()}</span><span>${t('Salida')} <b class="num">${N(r.reserva)}</b>${coin()}</span></p>
        <div class="sb-reloj" data-sb-reloj><svg viewBox="0 0 120 120" aria-hidden="true"><circle class="sb-rt" cx="60" cy="60" r="52"/><circle class="sb-rp" data-sb-ring cx="60" cy="60" r="52" pathLength="100" stroke-dasharray="100" stroke-dashoffset="0"/></svg>
          <b class="num" data-sb-cd></b><small>${t('segundos')}</small></div>
        <p class="sb-todos">${t('Se cierra cuando pujen todos')} · <b class="num">${pujaron}</b> ${t('de')} <b class="num">${todos.length}</b></p>
      </div>
      <div class="sb-mesa"><span class="lab">${t('En la mesa')} · ${todos.length}</span><ul>${mesa}</ul>
        ${me ? '' : `<button class="sb-link" data-sb="entrar">${t('Sentarme en la mesa')}</button>`}</div>
      <div class="sb-pujar">
        ${mia ? `<p class="sb-mia"><span class="lab">${t('Tu puja secreta')}</span><b class="num">${N(mia.cantidad)}</b>${coin()}<em>${t('Nadie más la ve hasta el final')}</em></p>` : ''}
        <div class="sb-lab"><span class="lab">${mia ? t('Cambiar puja') : t('Tu puja')}</span><span class="sb-sal"><span class="num">${N(saldo())}</span>${coin()}</span></div>
        <label class="sb-amt"><input data-sb-in inputmode="numeric" autocomplete="off" value="${N(S.puja || 0)}" aria-label="${t('Tu puja')}">${coin()}</label>
        <div class="sb-qs">${chips}</div>
        <button class="go sb-bid" data-sb="pujar" data-sb-bid></button>
        <p class="sb-help">${t('Puedes cambiarla o retirarla hasta el final.')}</p>
        <div class="sb-otros">${mia ? `<button class="sb-link" data-sb="retirar">${t('Retirar puja')}</button>` : ''}${me ? `<button class="sb-link" data-sb="salir">${t('Salir de la mesa')}</button>` : ''}</div>
      </div></section>`;
    const f = document.activeElement, escribiendo = f && f.matches && f.matches('[data-sb-in]') && nodo.contains(f) && S.formR === r.id;
    if (escribiendo) {
      // no se rehace el campo mientras se escribe: solo lo de alrededor
      const m = nodo.querySelector('.sb-mesa ul'); if (m) html(m, mesa);
      const tt = nodo.querySelector('.sb-todos'); if (tt) tt.innerHTML = `${t('Se cierra cuando pujen todos')} · <b class="num">${pujaron}</b> ${t('de')} <b class="num">${todos.length}</b>`;
    } else { if (f && nodo.contains(f)) f.blur(); html(nodo, h); S.formR = r.id }
    boton();
  }
  function boton() {
    const b = el && el.querySelector('[data-sb-bid]'), r = ronda(); if (!b || !r) return;
    const v = S.puja || 0, mia = r.mia;
    let k;
    if (S.ocupa) k = `<span>${t('Pujando…')}</span>`;
    else if (S.sure === 'caro') k = `<span>${t('Más que en la tienda. Toca otra vez')}</span>`;
    else k = `<span class="sb-go-m">${MAZO}</span><span>${mia ? t('Cambiar puja') : t('Pujar en secreto')}</span><b class="num">${N(v)}</b>${coin()}`;
    html(b, k);
    b.disabled = S.ocupa || !v || v < r.reserva || v > r.tope || v > saldo() || (mia && mia.cantidad === v);
    // por que no se puede (el boton apagado no lo dice)
    const hp = el.querySelector('.sb-help');
    const por = !v ? '' : v < r.reserva ? `${t('La puja mínima es')} ${N(r.reserva)}` : v > r.tope ? `${t('La puja máxima es')} ${N(r.tope)}`
      : v > saldo() ? `${t('No tienes saldo suficiente: te quedan')} ${N(saldo())}` : '';
    if (hp) { txt(hp, por || t('Puedes cambiarla o retirarla hasta el final.')); hp.classList.toggle('lose', !!por) }
    b.classList.toggle('armado', S.sure === 'caro');
  }
  // la cuenta atras: el numero y el aro, sin repintar nada mas
  function reloj() {
    cancelAnimationFrame(S.tCd);
    if (!el || !abierta()) return;
    const paso = () => {
      if (!el.isConnected || !abierta()) return;
      const r = ronda(), q = quedan(), tot = Math.max(1, (ms(r.cierra) - ms(r.creada)) / 1000);
      const b = el.querySelector('[data-sb-cd]'), ring = el.querySelector('[data-sb-ring]');
      txt(b, q > 0 ? String(Math.ceil(q)) : '0');
      if (b) b.classList.toggle('pocos', q <= 10);
      if (ring) { ring.style.strokeDashoffset = (100 - (q / tot) * 100).toFixed(2); ring.classList.toggle('pocos', q <= 10) }
      const s = Math.ceil(q);
      if (s !== S.tic && q > 0 && s <= 5) suena('tick');
      S.tic = s;
      if (q <= 0) { const w = el.querySelector('.sb-todos'); if (w) txt(w, t('Cerrando la subasta…')); el.querySelectorAll('[data-sb="pujar"],[data-sb="retirar"],[data-sb="salir"],[data-sb="entrar"],[data-sb="q"]').forEach((x) => (x.disabled = true)); return }   // a cero: la consulta de cierre ya esta programada
      S.tCd = requestAnimationFrame(paso);
    };
    S.tCd = requestAnimationFrame(paso);
  }

  // ---- ultimas subastas ----
  function historial() {
    const nodo = el && el.querySelector('[data-sb-hist]'); if (!nodo || !D) return;
    const xs = (D.historial || []).concat([]);
    const r = ronda(); if (r && r.estado !== 'pujas' && !S.rev) xs.unshift(r);
    const vistos = new Set(), l = xs.filter((x) => (vistos.has(x.id) ? false : vistos.add(x.id))).slice(0, 8);
    const tira = window.GM_CAJAS && GM_CAJAS.tira;
    html(nodo, l.length ? l.map((x) => {
      if (x.estado === 'desierta') return `<div class="sb-hr-w"><div class="sb-hr des"><span class="sb-hr-c">${pic(x.imagen)}</span><span class="sb-hr-n"><b data-notr>${esc(x.nombre)}</b><em>${(x.pujas || []).length ? t('sin pujas válidas') : t('desierta')}</em></span><span></span><span></span></div></div>`;
      const v = neto(x), it = x.item && tira ? tira.item(x.item.item) : null;
      const abierta = S.verH === x.id, pujas = x.pujas || [], ganadora = pujas.find((p) => p.player === x.ganador), empate = ganadora && pujas.filter((p) => !p.sin_saldo && p.cantidad === ganadora.cantidad).length > 1;
      const detalle = abierta ? `<div class="sb-hr-det">${empate ? `<p class="sb-hr-emp">${t('Empate: gana quien pujó antes')}</p>` : ''}<ul>${pujas.map((p) => `<li class="${p.player === x.ganador ? 'gana' : ''} ${p.sin_saldo ? 'nosal' : ''}">${J.av(p.player, 'sm')}<b>${esc(J.nom(p.player))}</b><span class="num">${N(p.cantidad)}${coin()}</span>${p.sin_saldo ? `<em>${t('sin saldo')}</em>` : ''}</li>`).join('')}</ul></div>` : '';
      return `<div class="sb-hr-w"><button type="button" class="sb-hr ${v > 0 ? 'w' : v < 0 ? 'l' : ''} ${abierta ? 'abierta' : ''}" data-sb="ver" data-v="${esc(x.id)}" aria-expanded="${abierta}"><span class="sb-hr-c">${pic(x.imagen)}</span>
        <span class="sb-hr-n"><b data-notr>${esc(x.nombre)}</b><em>${J.av(x.ganador, 'sm')}${esc(J.nom(x.ganador))} ${t('por')} <span class="num">${N(x.pago)}</span>${it && it.name && it.name !== '·' ? ` · <span data-notr>${esc(it.name)}</span>` : ''}</em></span>
        <span class="num sb-hr-v">${N(x.item ? x.item.value : 0)}${coin()}</span><b class="num sb-hr-x">${signo(v)}</b></button>${detalle}</div>`;
    }).join('') : `<p class="sb-vacio">${t('Todavía no ha habido ninguna')}</p>`);
  }

  /* ---------- al cerrar: se abren las pujas, el mazo y la caja ---------- */
  async function revela(r) {
    S.rev = { id: r.id }; S.fin = r;
    cancelAnimationFrame(S.tCd);
    const nodo = el.querySelector('[data-sb-esc]');
    const pujas = (r.pujas || []).slice().reverse();                     // de la mas baja a la mas alta
    const rapido = quieto() || document.documentElement.classList.contains('sin-anim');
    const per = rapido ? 120 : Math.max(650, Math.min(VUELTA, 5600 / Math.max(1, pujas.length)));
    const cartas = pujas.map((p, i) => `<li class="sb-pj ${p.sin_saldo ? 'nosal' : ''}" data-i="${i}" data-p="${esc(p.player)}">${J.av(p.player, 'xl')}<span class="sb-pj-n"><b>${esc(J.nom(p.player))}</b><em>${p.sin_saldo ? t('sin saldo') : ''}</em></span>
      <span class="sb-pj-s"><i class="sb-pj-sobre">${SOBRE}<small>${t('sobre cerrado')}</small></i><b class="num sb-pj-v">${N(p.cantidad)}${coin()}</b></span></li>`).join('');
    html(nodo, `<section class="sb-rev">
      <div class="sb-rev-h"><span class="sb-caja-m">${pic(r.imagen)}</span><div><span class="lab" data-notr>${esc(r.nombre)}</span><h3 data-sb-rt>${r.pujas && r.pujas.length ? t('Se abren las pujas') : t('Nadie ha pujado')}</h3></div></div>
      ${pujas.length ? `<ol class="sb-pjs" data-sb-pjs>${cartas}</ol>` : ''}
      <div class="sb-mazo-g" data-sb-golpe aria-hidden="true">${MAZO}</div>
      <p class="sb-empate" data-sb-emp></p>
      <div class="sb-abre" data-sb-abre></div>
    </section>`);
    mensaje('', '');
    let completo = false;
    try {
      // 1. las pujas, una a una
      const lis = [...nodo.querySelectorAll('.sb-pj')];
      for (let i = 0; i < lis.length; i++) {
        await espera(i === lis.length - 1 && lis.length > 1 ? per + 700 : per);   // la mas alta se hace esperar
        if (!vivoRev()) throw 0;
        lis[i].classList.add('abierta');
        suena(i === lis.length - 1 ? 'gema' : 'ficha');
      }
      await espera(rapido ? 100 : 500);
      if (!vivoRev()) throw 0;
      // 2. el mazo
      const titulo = nodo.querySelector('[data-sb-rt]');
      if (r.estado === 'desierta') {
        txt(titulo, r.pujas && r.pujas.length ? t('Ninguna puja válida') : t('Nadie ha pujado'));
        nodo.querySelector('[data-sb-emp]').textContent = t('La caja vuelve a su sitio');
        suena('pierde');
        await espera(rapido ? 200 : 1600);
        completo = true;
        return;
      }
      const gan = lis.find((x) => x.dataset.p === r.ganador && !x.classList.contains('nosal')) || lis[lis.length - 1];
      if (gan) { gan.classList.add('gana'); const g = nodo.querySelector('[data-sb-golpe]'); if (g) gan.appendChild(g) }   // el mazo cae sobre la ganadora
      nodo.querySelector('.sb-rev').classList.add('golpe');
      suena('bolaCae'); setTimeout(() => suena('campana'), 120);
      const adj = r.ganador === yo() ? `${t('¡Es tuya!')} · ${N(r.pago)}` : `${t('Adjudicada a')} ${J.nom(r.ganador)} · ${N(r.pago)}`;
      txt(titulo, adj);
      const top = (r.pujas || []).filter((p) => !p.sin_saldo && p.cantidad === r.pago);
      if (top.length > 1) {
        const segundo = top.find((p) => p.player !== r.ganador);
        const dif = segundo ? (ms(segundo.creada) - ms(top[0].creada)) / 1000 : 0;
        const s0 = seg(Math.max(0.1, dif));
        nodo.querySelector('[data-sb-emp]').textContent = r.ganador === yo()
          ? L(`Empate a ${N(r.pago)}: ganas tú, pujaste ${s0} antes`, `Tie at ${N(r.pago)}: you win, you bid ${s0} earlier`)
          : L(`Empate a ${N(r.pago)}: gana ${J.nom(r.ganador)}, pujó ${s0} antes`, `Tie at ${N(r.pago)}: ${J.nom(r.ganador)} wins, bid ${s0} earlier`);
      }
      await espera(rapido ? 200 : MAZO_MS);
      if (!vivoRev()) throw 0;
      // 3. la caja, con la misma tira de Cajas
      await abre(nodo.querySelector('[data-sb-abre]'), r, rapido);
      // 4. lo que ha salido
      txt(titulo, adj);
      const v = neto(r), res = nodo.querySelector('[data-sb-abre]');
      res.insertAdjacentHTML('beforeend', resultadoHtml(r, true));
      if (r.ganador === yo()) { if (v > 0) fx('gana', v, { el: res.lastElementChild }); else if (v < 0) fx('pierde', -v, { el: res.lastElementChild }); else suena('monedas') }
      await espera(rapido ? 200 : RESULTADO_MS);
      completo = true;
    } catch (e) { /* si algo falla en la animacion, se ensena el resultado quieto */ }
    finally {
      S.rev = null; S.quedo = completo ? r.id : null;   // si se salio a medias, al volver se ve el resultado quieto
      const sec = nodo.querySelector('.sb-rev');
      if (completo && sec && !sec.querySelector('[data-sb="otra"]')) sec.insertAdjacentHTML('beforeend', `<div class="sb-go-w"><button class="go sb-go" data-sb="otra"><span class="sb-go-m">${MAZO}</span><span>${t('Abrir otra')}</span></button></div>`);
      pinta();
      const c = J.ctx; if (c && c.refresh) try { c.refresh() } catch {}
      programa();
    }
  }
  const vivoRev = () => S.on && !!el && el.isConnected && !document.hidden;
  async function abre(hueco, r, rapido) {
    const tira = window.GM_CAJAS && GM_CAJAS.tira, inv = r.item;
    if (!hueco || !inv) return;
    txt(el.querySelector('[data-sb-rt]'), t('Abriendo la caja'));
    if (!tira) return;
    let info = null;
    try { info = await tira.prepara(J.ctx, r.caja, inv) } catch { return }
    const t0 = tira.nueva(info, inv);
    if (rapido) { if (tira.esTk(inv)) tira.fin(t0, inv); hueco.innerHTML = `<div class="ca sb-ca"><div class="cj-idle ca-tiras n1">${tira.html(t0, true)}</div></div>`; tr(hueco); return }
    hueco.innerHTML = `<div class="ca sb-ca"><div class="cj-spin ca-tiras n1">${tira.html(t0, false)}</div></div>`;
    tr(hueco);
    const strip = hueco.querySelector('.cj-strip');
    try { const rr = strip.getBoundingClientRect(); if (rr.bottom > innerHeight - 70 || rr.top < 56) strip.scrollIntoView({ block: 'center', behavior: 'smooth' }) } catch {}
    await tira.gira(strip, t0);
    if (tira.esTk(inv)) await tira.ticket(strip, t0, inv, info);
  }
  const tr = (n) => { if (window.GM_LANG && n && en()) try { GM_LANG.traduce(n) } catch {} };

  /* ---------- acciones ---------- */
  async function llama(fn, args) {
    S.ocupa = true; boton(); pinta();
    try { const d = await pide(fn, args); if (d) recibe(d); err = null; return true }
    catch (e) { mensaje(errTxt(e), 'lose'); S.msgK = 'fijo'; setTimeout(() => { if (S.msgK === 'fijo') { S.msgK = ''; mensaje('', '') } }, 4000); carga(); return false }
    finally { S.ocupa = false; if (!S.rev) pinta(); programa() }
  }
  async function accion(a, v) {
    const r = ronda();
    if (a === 'ver') { S.verH = S.verH === +v ? null : +v; historial(); return }
    if (a === 'cat') { S.cat = v === 'lujo' ? 'lujo' : 'cs2'; guarda('sb-cat', S.cat); const w = el.querySelector('[data-sb-cjs]'); if (w) w._v = 0; pinta(); return }
    if (a === 'caja') { S.caja = v || ''; guarda('sb-caja', S.caja); pinta(); return }
    if (a === 'q') { S.puja = +v; S.sure = null; const i = el.querySelector('[data-sb-in]'); if (i) i.value = N(S.puja); boton(); return }
    if (S.ocupa || S.rev) return;
    if (a === 'otra') { S.quedo = null; S.fin = ronda() && ronda().estado !== 'pujas' ? ronda() : S.fin; pinta(); try { el.scrollIntoView({ block: 'start', behavior: 'smooth' }) } catch {} return }
    if (a === 'crear') { if (await llama('sb_crear', { p_caja: S.caja || null })) { suena('campana'); S.fin = null } return }
    if (!r || r.estado !== 'pujas') return;
    if (a === 'entrar') { await llama('sb_entrar', { p_id: r.id }); return }
    if (a === 'salir') { await llama('sb_salir', { p_id: r.id }); return }
    if (a === 'retirar') { if (await llama('sb_retirar', { p_id: r.id })) S.puja = r.reserva; return }
    if (a === 'pujar') {
      if (S.formR !== r.id) { pinta(); return }          // el formulario es de otra subasta: primero se ve la nueva
      const x = S.puja || 0;
      if (!x) { mensaje(t('Pon una cantidad'), 'lose'); return }
      // mas de lo que cuesta en la tienda: se confirma con otro toque
      if (x > r.tienda && S.sure !== 'caro') { S.sure = 'caro'; boton(); clearTimeout(S.sureT); S.sureT = setTimeout(() => { S.sure = null; boton() }, 3500); return }
      S.sure = null;
      if (await llama('sb_pujar', { p_id: r.id, p_cantidad: x })) suena('ficha');
    }
  }

  window.GM_SUBASTA = {
    montar(hueco, c, h) {
      J.ctx = c; hooks = h || {};
      if (!el) crea();
      if (hueco && hueco !== el) hueco.replaceWith(el);
      if (S.saldo == null && c.saldo != null) S.saldo = c.saldo;
      cajas();
      if (!S.on) { S.on = true; J.escucha(carga); pinta(); carga(); return }
      if (Date.now() - S.ultima > 1500) carga(); else programa();
    },
    para() { S.on = false; clearTimeout(S.tPoll); cancelAnimationFrame(S.tCd); J.calla() },
    ocupado: () => !!S.rev || S.ocupa,
    refresca: () => carga(),
    _d: () => ({ D, S }),
  };
})();
