// Minas (PM 03-11, db/073). Tablero de 5x5: eliges cuantas minas (1 a 24) y cuanto pones; cada casilla buena sube el multiplicador
// y te puedes retirar cuando quieras; una mina se lleva lo apostado. Las minas las decide la base al empezar y quedan cerradas con un
// hash; cada casilla se abre con una llamada (minas_abrir), asi que el navegador no sabe donde estan hasta que acaba la partida.
// Multiplicador tras k buenas con m minas = casa(m) x C(25,k) / C(25-m,k) (la misma formula que minas_mult en la base), tope x1000.
// casa(m): 0,95 desde db/084 (PM 05-11); desde db/090 (PM 02-12, "las de 5 estan demasiado rotas") 0,93 de 1 a 5 minas, 0,94 de 6 a 12 y 0,95 de 13 a 24.
// juegos.js deja un hueco [data-jx-hueco] en la pestana Minas y llama a GM_MINAS.montar(hueco, ctx, { rank }).
'use strict';
(function () {
  const { N, X, esc, coin, quieto, suena, dic, msgErr, clics, cantidad, engancha, stake, txt, html, lee, guarda, fx } = GM_JX;
  const J = GM_JX.juego('minas');
  const en = GM_JX.en;
  const t = dic({
    'Apuesta': 'Bet', 'Todo': 'All', 'Minas': 'Mines', 'Multiplicador': 'Multiplier', 'Si te retiras': 'If you cash out', 'Siguiente casilla': 'Next tile',
    'Empezar': 'Start', 'Retirar': 'Cash out', 'Casilla al azar': 'Random tile', 'Últimas partidas': 'Latest games', 'Partida': 'Game', 'semilla': 'seed', 'comprobado': 'verified',
    'Elige cuántas minas y cuánto pones. Cada casilla buena sube el multiplicador; retírate antes de pisar una mina.': 'Pick how many mines and how much you bet. Every safe tile raises the multiplier; cash out before you hit a mine.',
    'Abre una casilla': 'Open a tile', 'Pon una cantidad': 'Enter an amount', 'Preparando el tablero…': 'Getting the board ready…', 'Todavía no ha jugado nadie': 'Nobody has played yet',
    'Las minas se deciden al empezar y quedan cerradas con este hash. Al acabar sale la semilla: sha256(semilla:casillas) tiene que dar el hash.': 'The mines are decided when you start and locked with this hash. When the game ends the seed is revealed: sha256(seed:tiles) must give the hash.',
    'Tabla de multiplicadores': 'Multiplier table', 'Cobrado': 'Cashed out', 'Mina': 'Mine',
  });

  let el = null, hooks = {}, D = null, err = null;
  const S = { on: false, ocupa: false, saldo: null, ultima: 0, m: Math.min(24, Math.max(1, parseInt(lee('mn-minas'), 10) || 3)), visto: null, abiertasV: new Set(), finVisto: null, verif: {}, tR: 0 };
  const saldo = () => (S.saldo != null ? S.saldo : J.ctx ? J.ctx.saldo : 0);
  const visible = () => !!(el && el.isConnected && !document.hidden);
  const casa = (m) => m <= 5 ? 0.93 : m <= 12 ? 0.94 : 0.95;   // = minas_casa en la base (db/090, PM 02-12)
  // con enteros exactos (BigInt) y una division entera al final, igual que minas_mult: ni un centimo de diferencia con lo que se cobra
  const mult = (m, k) => { if (k <= 0) return 1; let a = 1n, b = 1n; for (let i = 0; i < k; i++) { a *= BigInt(25 - i); b *= BigInt(25 - m - i) } const c = BigInt(Math.round(casa(m) * 100)) * a / b; return Number(c > 100000n ? 100000n : c) / 100 };
  // lo que se cobra: floor(stake x mult) como en la base, con el multiplicador en centesimas enteras (25 x 1,16 da 29, no 28,999...)
  const cobra = (st, x) => Math.floor(Number(st) * Math.round(Number(x) * 100) / 100);

  /* ---------- dibujos propios: gema tallada y bomba con mecha ---------- */
  const GEMA = `<svg viewBox="0 0 64 64" aria-hidden="true"><defs><linearGradient id="mn-g1" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#b6ffe0"/><stop offset=".55" stop-color="#2bd47d"/><stop offset="1" stop-color="#0d7a48"/></linearGradient><linearGradient id="mn-g2" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#7dffc4"/><stop offset="1" stop-color="#169a5b"/></linearGradient></defs>
    <path d="M18 14h28l12 14-26 26L6 28z" fill="url(#mn-g1)"/><path d="M18 14l6 14h16l6-14z" fill="url(#mn-g2)"/><path d="M6 28h52L32 54z" fill="#1fae67" opacity=".85"/><path d="M24 28l8 26 8-26z" fill="#5ff0ab" opacity=".9"/><path d="M6 28l12-14 6 14zM58 28L46 14l-6 14z" fill="#9dffd2" opacity=".55"/><path d="M21 17l3 7" stroke="#fff" stroke-width="2.4" stroke-linecap="round" opacity=".85"/></svg>`;
  const BOMBA = `<svg viewBox="0 0 64 64" aria-hidden="true"><defs><radialGradient id="mn-b1" cx=".35" cy=".35" r=".75"><stop offset="0" stop-color="#5a6070"/><stop offset=".45" stop-color="#262a33"/><stop offset="1" stop-color="#0c0e12"/></radialGradient></defs>
    <circle cx="29" cy="37" r="19" fill="url(#mn-b1)"/><rect x="34" y="14" width="10" height="9" rx="2" transform="rotate(38 39 18)" fill="#3a3f4b"/><path d="M44 13c3-5 8-6 11-3" fill="none" stroke="#c9a46a" stroke-width="2.6" stroke-linecap="round"/>
    <g class="mn-chispa"><path d="M56 9l2-5 1 5 5 1-5 2-1 5-2-5-5-1z" fill="#ffd166"/><circle cx="57" cy="10" r="2.2" fill="#fff6d6"/></g><ellipse cx="22" cy="29" rx="6" ry="4" fill="#fff" opacity=".18" transform="rotate(-30 22 29)"/></svg>`;

  function crea() {
    el = document.createElement('div');
    el.className = 'mn'; el.setAttribute('data-notr', '');
    let celdas = '';
    for (let i = 0; i < 25; i++) celdas += `<button type="button" class="mn-c" data-mn="abrir" data-v="${i}" aria-label="${i + 1}" style="--o:${(i % 5) + Math.floor(i / 5)}"><span class="mn-ci"><span class="mn-f"></span><span class="mn-b"></span></span></button>`;
    el.innerHTML = `
      <div class="mn-side">
        <p class="mn-how">${t('Elige cuántas minas y cuánto pones. Cada casilla buena sube el multiplicador; retírate antes de pisar una mina.')}</p>
        <div data-amt>${cantidad(t, saldo())}</div>
        <div class="mn-mines"><div class="jg-lab"><span class="lab">${t('Minas')}</span><b class="num" data-mv>${S.m}</b></div>
          <input type="range" min="1" max="24" step="1" value="${S.m}" data-mn-m aria-label="${t('Minas')}">
          <div class="jg-q">${[1, 3, 5, 10, 24].map((m) => `<button type="button" data-mn="m" data-v="${m}">${m}</button>`).join('')}</div></div>
        <button type="button" class="go" data-mn="go"><span data-gol>${t('Empezar')}</span><span class="jg-pay" data-gop></span></button>
        <button type="button" class="go ghost" data-mn="azar" hidden>${t('Casilla al azar')}</button>
        <p class="jg-aviso" data-aviso></p>
        <p class="mn-fair" data-fair></p>
      </div>
      <div class="mn-main">
        <div class="mn-head">
          <div><span class="lab">${t('Multiplicador')}</span><b class="num mn-x" data-x>×1,00</b></div>
          <div><span class="lab">${t('Si te retiras')}</span><b class="num" data-pay>0</b></div>
          <div><span class="lab">${t('Siguiente casilla')}</span><b class="num" data-nx></b></div>
        </div>
        <div class="mn-board" data-board>${celdas}<div class="mn-flash" data-flash></div><div class="mn-gana"></div></div>
        <p class="mn-msg" data-msg></p>
        <div class="mn-lt"><span class="lab">${t('Tabla de multiplicadores')}</span><span class="mn-lt2 num" data-ltk></span></div>
        <div class="mn-lad" data-lad><div class="mn-lad-in" data-ladin></div></div>
        <div class="mn-rec" data-ult></div>
      </div>`;
    engancha(el, saldo, () => boton());
    el.addEventListener('input', (e) => { if (e.target.matches('[data-mn-m]')) ponMinas(+e.target.value) });
    clics(el, 'data-mn', (b) => accion(b.dataset.mn, b.dataset.v));
    // PM 02-12 ("tiene lag"): respuesta al momento al poner el dedo; el resultado (gema o mina) solo sale cuando contesta la base
    const suelta = () => { const c = el.querySelector('.mn-c.pulsa'); if (c) c.classList.remove('pulsa') };
    el.addEventListener('pointerdown', (e) => {
      const c = e.target.closest && e.target.closest('.mn-c'); if (!c || c.disabled || S.ocupa || !enJuego() || (e.button || 0) !== 0) return;
      suelta(); c.classList.add('pulsa'); S.sonPd = performance.now(); fx('sonido', 'casilla');
    });
    // pointerleave no sube: se escucha en captura, y un dedo que se suelta fuera del tablero tambien limpia (Codex 02-12)
    ['pointerup', 'pointercancel', 'pointerleave'].forEach((n) => el.addEventListener(n, () => requestAnimationFrame(suelta), true));
    window.addEventListener('pointerup', () => requestAnimationFrame(suelta));
    document.addEventListener('visibilitychange', () => { if (!document.hidden && S.on && visible() && !S.ocupa) carga() });   // nunca con una casilla esperando a la base
  }
  function ponMinas(m) {
    if (enJuego()) return;
    S.finVisto = null;   // al cambiar las minas se deja de ensenar la partida acabada: tablero, cabeza y pista vuelven juntos a limpio
    S.m = Math.min(24, Math.max(1, m | 0)); guarda('mn-minas', S.m);
    const r = el.querySelector('[data-mn-m]'); if (r && +r.value !== S.m) r.value = S.m;
    r && r.style.setProperty('--p', ((S.m - 1) / 23 * 100).toFixed(1) + '%');
    txt(el.querySelector('[data-mv]'), String(S.m));
    tablero();
    cabeza(); escalera(); boton();
  }

  /* ---------- datos ---------- */
  const partida = () => D && D.partida;
  // Ver en directo (espectar.js, PM 04-11): cada paso de la partida sale a los amigos que miran. Las minas sin abrir no van (aqui tampoco se saben)
  function cuenta() { try { const p = partida(); if (p) window.dispatchEvent(new CustomEvent('gm:espectar', { detail: { j: 'minas', p } })) } catch {} }
  const enJuego = () => !!(partida() && partida().estado === 'curso');
  async function carga() {
    if (!J.ctx) return;
    if (!visible()) { if (S.on && el && !document.hidden && (S.reint = (S.reint || 0) + 1) <= 15) { clearTimeout(S.tR); S.tR = setTimeout(carga, 200) } return }
    S.reint = 0; S.ultima = Date.now();
    try { const d = await J.rpc('minas_estado'); err = null; recibe(d) } catch (e) { err = msgErr(e, 'db/073'); pinta() }
  }
  function recibe(d) {
    const antes = partida();
    D = d; S.saldo = d.saldo;
    const p = d.partida;
    // una partida ya acabada solo se ensena destapada si se acabo aqui (en esta visita); si no, tablero limpio
    if (p && p.estado === 'curso') { S.finVisto = null; if (S.visto !== p.id) { S.visto = p.id; S.abiertasV = new Set(p.abiertas) } cuenta() }
    else if (!(antes && p && antes.id === p.id) && S.finVisto !== (p && p.id)) S.finVisto = null;
    pinta();
  }

  /* ---------- pintar ---------- */
  function pinta() {
    if (!el) return;
    const msg = el.querySelector('[data-msg]');
    if (err) { txt(msg, err); msg.className = 'mn-msg lose'; return }
    if (!D) { txt(msg, t('Preparando el tablero…')); return }
    el.querySelectorAll('[data-jx-saldo]').forEach((x) => (x.textContent = N(saldo())));
    const p = partida();
    if (p && p.estado === 'curso' && p.minas !== S.m) { S.m = p.minas; const r = el.querySelector('[data-mn-m]'); if (r) r.value = S.m; txt(el.querySelector('[data-mv]'), String(S.m)) }
    el.querySelector('[data-mn-m]').disabled = enJuego();
    el.querySelector('[data-mn-m]').style.setProperty('--p', ((S.m - 1) / 23 * 100).toFixed(1) + '%');
    el.querySelectorAll('[data-mn="m"]').forEach((b) => { b.disabled = enJuego(); b.classList.toggle('on', +b.dataset.v === S.m) });
    tablero(); cabeza(); escalera(); boton(); recientes(); justo();
    if (!S.ocupa && !(S.finVisto && p && p.id === S.finVisto)) { txt(msg, enJuego() ? t('Abre una casilla') : ''); msg.className = 'mn-msg' }
  }
  // el tablero: clases por casilla (sin rehacer los nodos, para que las animaciones no se corten)
  function tablero(nueva) {
    const p = partida(), cur = enJuego(), fin = p && !cur && S.finVisto === p.id;
    const ab = new Set(cur || fin ? p.abiertas : []), mapa = new Set(fin && p.mapa ? p.mapa : []), orden = cur || fin ? p.abiertas : [];
    const bx = fin && p.boom != null ? [p.boom % 5, Math.floor(p.boom / 5)] : null;
    el.querySelector('[data-board]').classList.toggle('vivo', cur);
    el.querySelectorAll('.mn-c').forEach((c) => {
      const i = +c.dataset.v, b = c.querySelector('.mn-b');
      let k = 'mn-c';
      if (ab.has(i)) { k += ' abierta gema'; if (nueva === i) k += ' anim'; if (b._k !== 'g') { b._k = 'g'; b.innerHTML = GEMA } }
      else if (fin && p.boom === i) { k += ' abierta bomba boom'; if (b._k !== 'b') { b._k = 'b'; b.innerHTML = BOMBA } }
      else if (fin) { const m = mapa.has(i); k += ' vista ' + (m ? 'bomba' : 'gema'); const kk = m ? 'b' : 'g'; if (b._k !== kk) { b._k = kk; b.innerHTML = m ? BOMBA : GEMA } }
      if (S.pend === i) k += ' espera';
      if (c.className !== k) c.className = k;
      // al pisar una mina las demas se destapan en ola desde ella; sin mina, todas a la vez
      const d = fin && !ab.has(i) ? (bx ? (0.12 + 0.045 * Math.hypot(i % 5 - bx[0], Math.floor(i / 5) - bx[1])).toFixed(3) + 's' : '.15s') : '';
      if (c._d !== d) { c._d = d; if (d) c.style.setProperty('--d', d); else c.style.removeProperty('--d') }
      const w = ab.has(i) ? String(orden.indexOf(i)) : '';
      if (c._w !== w) { c._w = w; if (w) c.style.setProperty('--w', w); else c.style.removeProperty('--w') }
      // mientras contesta la base no se desactivan las 25 (cada cambio de disabled recalculaba estilos en todo el tablero): accion() ya
      // ignora toques con S.ocupa
      const dis = !cur || ab.has(i); if (c.disabled !== dis) c.disabled = dis;
    });
  }
  function cabeza() {
    const p = partida(), cur = enJuego(), fin = p && !cur && S.finVisto === p.id;
    const k = cur || fin ? p.abiertas.length : 0, m = cur || fin ? p.minas : S.m, st = cur || fin ? p.stake : stake.v;
    const x = cur || fin ? Number(p.mult) : 1;
    const xe = el.querySelector('[data-x]');
    const xs = '×' + X(x);
    if (xe._t !== xs && k && xe._t != null && xe.animate && !GM_JX.quieto()) { try { xe.animate([{ transform: 'scale(1)' }, { transform: 'scale(1.16)', offset: .4 }, { transform: 'scale(1)' }], { duration: 340, easing: 'cubic-bezier(.2,.8,.3,1)' }) } catch {} }
    txt(xe, xs); if (xe.className !== 'num mn-x') xe.className = 'num mn-x';
    const pay = fin ? p.pago : cobra(st, x);
    html(el.querySelector('[data-pay]'), (k || fin ? N(pay) : '·') + (k || fin ? coin() : ''));
    const nx = k < 25 - m ? (cur && p.siguiente != null ? Number(p.siguiente) : mult(m, k + 1)) : null;   // en juego, lo que dice la base
    txt(el.querySelector('[data-nx]'), nx && !fin ? '×' + X(nx) : '·');
  }
  // PM 05-11 ("hazlo mas bonito"): la tabla es una pista de pasos, uno por casilla buena, con el color del multiplicador como en el
  // crash (blanco, oro, naranja, verde, cian). El paso en el que estas brilla con lo que cobras si te retiras; el siguiente late con lo
  // que cobrarias; la pista se desliza sola hasta el paso actual. Al acabar se queda como acabo (cobrado o la mina en el paso siguiente).
  const PARADAS = [[1, [244, 242, 236]], [2, [242, 193, 78]], [5, [255, 140, 56]], [10, [43, 212, 125]], [30, [77, 224, 255]]];
  function colorX(m) {
    let i = 0; while (i < PARADAS.length - 2 && m >= PARADAS[i + 1][0]) i++;
    const [a, ca] = PARADAS[i], [b, cb] = PARADAS[i + 1], u = Math.min(1, Math.max(0, (m - a) / (b - a)));
    return 'rgb(' + ca.map((v, j) => Math.round(v + (cb[j] - v) * u)).join(',') + ')';
  }
  // PM 02-12: la pista se construye una vez por numero de minas y en cada casilla solo cambian clases y textos (antes se rehacian
  // los 24 pasos con innerHTML en cada toque: muchos cambios de DOM y recalculo de estilos en el movil)
  function escalera() {
    const p = partida(), cur = enJuego(), fin = !!(p && !cur && S.finVisto === p.id && p.minas === S.m);
    const m = cur || fin ? p.minas : S.m, k = cur || fin ? p.abiertas.length : 0, max = Math.min(25 - m, 24), st = cur || fin ? p.stake : stake.v;
    const boom = fin && p.boom != null;
    const box = el.querySelector('[data-ladin]');
    if (box._m !== m) {
      box._m = m; let h = '';
      for (let i = 1; i <= max; i++) h += `<div class="mn-st"><i class="mn-tag"></i><span class="mn-dot"><b class="num"></b></span><b class="num mn-sx"></b><em class="num"></em></div>`;
      box.innerHTML = h; box._h = null;
    }
    const pasos = box.children;
    for (let i = 1; i <= max; i++) {
      const n = pasos[i - 1]; if (!n) break;
      // el paso actual y el siguiente, con lo que dice la base (una partida empezada antes de un cambio de tabla cobra lo guardado)
      const x = (cur || fin) && i === k ? Number(p.mult) : cur && i === k + 1 && p.siguiente != null ? Number(p.siguiente) : mult(m, i), ahora = (cur || (fin && !boom)) && i === k, sig = cur && i === k + 1, pum = boom && i === k + 1;
      const cls = 'mn-st' + (i <= k ? ' ok' : '') + (ahora ? ' cur' : '') + (sig ? ' sig' : '') + (pum ? ' boom' : '') + (fin ? ' fin' : '');
      const tag = ahora ? t(fin ? 'Cobrado' : 'Si te retiras') : sig ? t('Siguiente casilla') : pum ? t('Mina') : '';
      const pay = ahora ? N(fin ? p.pago : cobra(st, x)) : sig ? N(cobra(st, x)) : '';
      if (n.className !== cls) n.className = cls;
      const c = colorX(x); if (n._c !== c) { n._c = c; n.style.setProperty('--c', c) }
      const [tg, dot, sx, em] = [n.children[0], n.children[1].firstChild, n.children[2], n.children[3]];
      txt(tg, tag); txt(dot, pum ? '✕' : String(i)); txt(sx, '×' + X(x)); html(em, pay ? `${pay}${coin()}` : '');
    }
    txt(el.querySelector('[data-ltk]'), cur || fin ? (en() ? `${k} of ${max}` : `${k} de ${max}`) : (en() ? `up to ×${X(mult(m, max))}` : `hasta ×${X(mult(m, max))}`));
    centra();
  }
  // lleva la pista al paso actual: se desliza con transform (se queda aunque la app descuelgue y vuelva a colgar el nodo); si la pista
  // aun no tiene ancho (nodo fuera de la pagina), lo hace el ResizeObserver en cuanto lo tenga
  function centra() {
    const L = el && el.querySelector('[data-lad]'), I = L && L.firstElementChild; if (!I) return;
    if (!L._ro && window.ResizeObserver) { L._ro = new ResizeObserver(() => centra()); L._ro.observe(L) }
    if (!L.clientWidth) return;
    const s = I.querySelector('.cur') || I.querySelector('.sig') || I.querySelector('.boom');
    const x = s ? Math.max(0, Math.min(I.scrollWidth - L.clientWidth, Math.round(s.offsetLeft + s.offsetWidth / 2 - L.clientWidth / 2))) : 0;
    const tr = `translate3d(${-x}px,0,0)`;
    if (I.style.transform !== tr) I.style.transform = tr;
  }
  function boton() {
    const b = el.querySelector('[data-mn="go"]'), az = el.querySelector('[data-mn="azar"]'), p = partida();
    if (enJuego()) {
      const k = p.abiertas.length;
      txt(b.querySelector('[data-gol]'), t('Retirar')); txt(b.querySelector('[data-gop]'), k ? N(cobra(p.stake, p.mult)) : '');
      b.className = 'go jg-out'; b.disabled = !k || S.ocupa; az.hidden = false; az.disabled = S.ocupa;
    } else {
      txt(b.querySelector('[data-gol]'), (en() ? 'Start for ' : 'Empezar por ') + N(stake.v)); txt(b.querySelector('[data-gop]'), '');
      b.className = 'go'; b.disabled = S.ocupa; az.hidden = true;
    }
  }
  // las 5 ultimas jugadas de todos: el bloque comun (jx.js ultimas, db/077)
  function recientes() { if (S.ult) S.ult.refresca() }
  function justo() {
    const p = partida(), f = el.querySelector('[data-fair]');
    if (!p || (!enJuego() && S.finVisto !== p.id)) { html(f, ''); return }
    let h = `<span title="${esc(t('Las minas se deciden al empezar y quedan cerradas con este hash. Al acabar sale la semilla: sha256(semilla:casillas) tiene que dar el hash.'))}">${t('Partida')} ${p.id} · sha256 <code>${esc(p.hash.slice(0, 10))}…${esc(p.hash.slice(-6))}</code></span>`;
    if (p.semilla && p.mapa) {
      h += ` · ${t('semilla')} <code>${esc(p.semilla.slice(0, 8))}…</code>`;
      const v = S.verif[p.id];
      if (v === true) h += ` <b class="ok">✓ ${t('comprobado')}</b>`;
      else if (v === undefined && window.crypto && crypto.subtle) {
        S.verif[p.id] = null;
        crypto.subtle.digest('SHA-256', new TextEncoder().encode(p.semilla + ':' + p.mapa.join(','))).then((b) => {
          S.verif[p.id] = [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, '0')).join('') === p.hash; justo();
        }).catch(() => {});
      }
    }
    html(f, h);
  }

  /* ---------- jugar ---------- */
  // lo pesado de fuera (refrescar la app entera, el ranking) espera a que acaben las animaciones y a un hueco libre del navegador:
  // en el movil cada refresco entero es un tiron de cientos de ms y antes caia en mitad del giro o de la celebracion
  const luego = (fn, min, max) => setTimeout(() => { try { if (window.requestIdleCallback) requestIdleCallback(() => fn(), { timeout: max }); else fn() } catch { fn() } }, min);
  function aviso(m) { txt(el.querySelector('[data-aviso]'), m || '') }
  async function accion(a, v) {
    if (a === 'm') return ponMinas(+v);
    if (S.ocupa) return;
    aviso('');
    if (a === 'go') return enJuego() ? cobrar() : empezar();
    if (a === 'abrir') return abrir(+v);
    if (a === 'azar') { const p = partida(); if (!p) return; const libres = []; for (let i = 0; i < 25; i++) if (!p.abiertas.includes(i)) libres.push(i); if (libres.length) abrir(libres[Math.floor(Math.random() * libres.length)]) }
  }
  async function empezar() {
    if (!(stake.v >= 1)) return aviso(t('Pon una cantidad'));
    if (stake.v > saldo()) return aviso(en() ? `You do not have that much: ${N(saldo())} left` : `No tienes tanto: te quedan ${N(saldo())}`);
    S.ocupa = true; boton();
    try {
      const r = await J.rpc('minas_empezar', { p_stake: stake.v, p_minas: S.m });
      S.saldo = r.saldo; S.finVisto = null; S.visto = r.partida.id;
      D = { ...D, partida: r.partida }; suena('ficha'); cuenta();
      const bd = el.querySelector('[data-board]'); bd.classList.remove('nueva', 'cobra', 'pum'); void bd.offsetWidth; bd.classList.add('nueva');
      clearTimeout(S.tN); S.tN = setTimeout(() => bd.classList.remove('nueva'), 800);
      if (J.ctx.refresh) luego(() => J.ctx.refresh(), 700, 2500);   // la app entera, cuando ya ha entrado el tablero y hay hueco
    } catch (e) { const m = msgErr(e, 'db/073'); aviso(m); J.toast(esc(m)) }
    finally { S.ocupa = false; pinta() }
  }
  async function abrir(i) {
    if (!enJuego()) return;
    S.ocupa = true; S.pend = i; tablero(); boton(); if (!(performance.now() - (S.sonPd || 0) < 1500)) fx('sonido', 'casilla'); S.sonPd = 0;
    let r = null;
    try { r = await J.rpc('minas_abrir', { p_casilla: i }) } catch (e) { const m = msgErr(e, 'db/073'); aviso(m); J.toast(esc(m)) }
    S.pend = null; S.ocupa = false;
    if (!r) { pinta(); return }
    D = { ...D, partida: r.partida }; S.saldo = r.saldo; cuenta();
    const msg = el.querySelector('[data-msg]');
    if (r.mina) {
      S.finVisto = r.partida.id; fx('sonido', 'explosion');
      pinta();
      const bd = el.querySelector('[data-board]'); bd.classList.remove('pum', 'cobra'); void bd.offsetWidth; bd.classList.add('pum');
      clearTimeout(S.tP); S.tP = setTimeout(() => bd.classList.remove('pum'), 1300);
      setTimeout(() => fx('pierde', r.partida.stake, { el: { getBoundingClientRect: () => bd.getBoundingClientRect() } }), 450);
      txt(msg, en() ? `Mine! You lose ${N(r.partida.stake)}` : `¡Mina! Pierdes ${N(r.partida.stake)}`); msg.className = 'mn-msg lose';
      fin();
    } else if (r.partida.estado === 'cobrada') {
      S.finVisto = r.partida.id; pinta();
      gana(r.partida);
      txt(msg, en() ? `All safe tiles! ×${X(r.partida.mult)} · +${N(r.partida.pago)}` : `¡Todas las buenas! ×${X(r.partida.mult)} · +${N(r.partida.pago)}`); msg.className = 'mn-msg win';
      fin();
    } else {
      fx('sonido', 'gema'); tablero(i); cabeza(); escalera(); boton(); justo(); txt(msg, '');
      // la gema nueva solo brilla una vez: si la app vuelve a colgar el tablero, no se repite
      const c = el.querySelector(`.mn-c[data-v="${i}"]`); clearTimeout(S.tA); S.tA = setTimeout(() => { if (c) c.classList.remove('anim') }, 1000);
    }
  }
  async function cobrar() {
    const p = partida(); if (!p || !p.abiertas.length) return;
    S.ocupa = true; boton();
    try {
      const r = await J.rpc('minas_cobrar');
      D = { ...D, partida: r.partida }; S.saldo = r.saldo; S.finVisto = r.partida.id; cuenta();
      S.ocupa = false; pinta(); gana(r.partida);
      const msg = el.querySelector('[data-msg]');
      txt(msg, en() ? `Cashed out at ×${X(r.partida.mult)} · +${N(r.partida.pago)}` : `Te retiras en ×${X(r.partida.mult)} · +${N(r.partida.pago)}`); msg.className = 'mn-msg win';
      fin();
    } catch (e) { const m = msgErr(e, 'db/073'); aviso(m); J.toast(esc(m)) }
    finally { S.ocupa = false; boton() }
  }
  // el momento de ganar: jingle y estallido de monedas con lo que te llevas limpio
  function gana(p) {
    const bd = el.querySelector('[data-board]');
    bd.classList.remove('cobra'); void bd.offsetWidth; bd.classList.add('cobra');
    clearTimeout(S.tC); S.tC = setTimeout(() => bd.classList.remove('cobra'), 1600);
    fx('sonido', 'gema'); fx('gana', p.pago - p.stake, { el: { getBoundingClientRect: () => bd.getBoundingClientRect() } });
  }
  function fin() {
    if (J.ctx.refresh) luego(() => J.ctx.refresh(), 1300, 2000);
    if (hooks.rank) luego(hooks.rank, 1700, 2000);
    setTimeout(() => { J.rpc('minas_estado').then((d) => { const keep = S.finVisto; D = d; S.saldo = d.saldo; S.finVisto = keep; recientes() }).catch(() => {}) }, 1900);
  }

  window.GM_MINAS = {
    montar(hueco, c, h) {
      J.ctx = c; hooks = h || {};
      if (!el) crea();
      if (hueco && hueco !== el) { hueco.replaceWith(el); centra() }
      if (S.saldo == null && c.saldo != null) S.saldo = c.saldo;
      if (!S.ult) { S.ult = GM_JX.ultimas('minas', J); el.querySelector('[data-ult]').replaceWith(S.ult.el); S.ult.el.classList.add('mn-rec') }
      S.ult.arranca();
      if (!S.on) { S.on = true; pinta(); carga(); return }
      if (Date.now() - S.ultima > 15000 && !S.ocupa) carga(); else el.querySelectorAll('[data-jx-saldo]').forEach((x) => (x.textContent = N(saldo())));
    },
    para() { S.on = false; if (S.ult) S.ult.para() },
    ocupado: () => S.ocupa,
    svg: { GEMA, BOMBA },      // espectar.js pinta el tablero de quien mira con los mismos dibujos
  };
})();
