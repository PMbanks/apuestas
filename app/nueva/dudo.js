// Dudo, dados mentirosos (PM 02-12, db/088). Mesa de 2 a 6 amigos: todos ponen la misma entrada, cada uno tiene 5 dados que solo
// ve el, se sube la puja por turnos y quien no se la cree dice DUDO. El ultimo con dados se lleva el bote.
// Todo lo decide la base (dd_*): los dados, el turno, el tiempo y el dinero. Aqui solo se pide y se pinta; los dados de los demas
// no llegan nunca al navegador hasta que alguien dice Dudo (dd_estado solo trae los tuyos).
// juegos.js deja un hueco [data-jx-hueco] en la pestana Dudo y llama a GM_DUDO.montar(hueco, ctx, hooks).
// En directo: jg_pulso ('dudo') por Realtime y, por si acaso, un sondeo corto mientras la mesa se ve.
'use strict';
(function () {
  const { N, esc, coin, quieto, dic, msgErr, clics, cantidad, engancha, stake, txt, html, lee, guarda, fx, ms } = GM_JX;
  const J = GM_JX.juego('dudo');
  const en = GM_JX.en;
  const t = dic({
    'Dudo': "Liar's Dice", 'Dados mentirosos': 'Bluff with dice', 'Cómo se juega': 'How to play', 'Entrada': 'Buy in', 'Apuesta': 'Buy in', 'Todo': 'All',
    'Jugadores': 'Players', 'Abrir mesa': 'Open a table', 'Mesas': 'Tables', 'Sentarse': 'Sit down', 'Ver': 'Watch', 'Volver a mi mesa': 'Back to my table',
    'No hay ninguna mesa abierta. Abre una y avisa a tus amigos.': 'No open tables. Open one and tell your friends.',
    'Últimas mesas': 'Latest tables', 'Tus partidas': 'Your games', 'Todavía no se ha jugado ninguna': 'No games played yet',
    'esperando': 'waiting', 'en juego': 'playing', 'acabada': 'finished', 'bote': 'pot', 'Bote': 'Pot', 'Mesa': 'Table', 'ronda': 'round', 'Ronda': 'Round',
    'Sala': 'Lobby', 'Levantarse': 'Stand up', 'Abandonar': 'Leave', 'Empezar': 'Start', 'Cancelar mesa': 'Cancel table',
    'Pujar': 'Bid', '¡Dudo!': 'Liar!', 'Tus dados': 'Your dice', 'Tapar': 'Hide', 'Mirar': 'Peek', 'Puja': 'Bid', 'Cantidad': 'Quantity', 'Cara': 'Face',
    'Te toca': 'Your turn', 'Te toca abrir': 'You open', 'Agitando los cubiletes': 'Shaking the cups', 'Esperando jugadores': 'Waiting for players',
    'Estás mirando: los dados de cada uno solo se ven cuando alguien dice Dudo.': 'You are watching: everyone’s dice are shown only when someone calls liar.',
    'Se anula sola si no empieza en': 'Cancelled automatically if it does not start in', 'Empieza sola cuando se llene.': 'Starts by itself when full.',
    'Quien abrió la mesa puede empezar ya.': 'Whoever opened it can start now.', 'Empieza cuando quieras (2 o más).': 'Start whenever you want (2 or more).',
    'uno': 'one', 'unos': 'ones', 'dos': 'twos', 'treses': 'threes', 'cuatros': 'fours', 'cincos': 'fives', 'seises': 'sixes',
    'Había': 'There were', 'Hay': 'There are', 'La puja aguanta': 'The bid holds', 'La puja no aguanta': 'The bid fails', 'pierde un dado': 'loses a die',
    'pierdes un dado': 'you lose a die', 'se queda fuera': 'is out', 'te quedas fuera': 'you are out', 'duda de': 'calls liar on',
    'dudas de': 'you call liar on', 'de': 'by', 'por tiempo': 'out of time', 'gana la mesa': 'wins the table', 'Ganas la mesa': 'You win the table',
    'se lleva': 'takes', 'Se lleva': 'Takes', 'Te llevas': 'You take', 'Volver a la sala': 'Back to the lobby', 'Otra mesa igual': 'Same table again',
    'Mesa cancelada: se ha devuelto la entrada.': 'Table cancelled: the buy in was refunded.', '¿Seguro? Pierdes la entrada': 'Sure? You lose your buy in',
    'abre': 'opens', 'ha abierto': 'opened', 'fuera': 'out', 'Ganador': 'Winner', 'se ha ido': 'left the table', 'sin jugar dos turnos': 'missed two turns',
    'Se vuelve a tirar.': 'Everyone rolls again.', 'Abre': 'Opens', 'Sube': 'Raises', 'Duda': 'Liar', 'solo': 'auto', 'Tú': 'You',
    'Le toca a': 'Turn:', 'jugadores': 'players', 'Sin pujas todavía': 'No bids yet', 'Pujas de esta ronda': 'Bids this round',
    'dados en la mesa': 'dice on the table', 'Tienes que subir la puja': 'You have to raise the bid', 'Cargando la mesa…': 'Loading the table…',
    'comodín': 'wild', 'Los unos son comodines': 'Ones are wild', 'Se van': 'Leave', 'Ya estás en una mesa': 'You are already at a table',
  });
  const HOW = {
    es: ['Todos ponen la misma entrada y cada uno recibe 5 dados que solo ve él.',
      'Por turnos se sube la puja: cuántos dados de una cara crees que hay entre TODOS los de la mesa.',
      'Los unos son comodines y cuentan como cualquier cara, salvo si se puja a unos.',
      'Subir es pedir más dados, o los mismos de una cara más alta. Pasar a unos vale con la mitad (redondeando hacia arriba) y volver de unos pide el doble más uno.',
      'Si no te la crees, di ¡Dudo! y se levantan los cubiletes: si hay al menos lo pujado pierde un dado quien dudó; si no, quien pujó. Sin dados estás fuera.',
      'El último con dados se lleva el bote entero.',
      'Tienes 30 segundos por turno: si se acaban, dudas solo (o abres con lo mínimo). Dos turnos seguidos sin jugar o irte a mitad de partida te deja fuera y pierdes la entrada.'],
    en: ['Everyone pays the same buy in and gets 5 dice only they can see.',
      'Take turns raising the bid: how many dice of one face you think there are among ALL the dice on the table.',
      'Ones are wild and count as any face, unless the bid is on ones.',
      'A raise means more dice, or the same number of a higher face. Switching to ones needs half (rounded up); switching back from ones needs double plus one.',
      'If you do not believe it, call Liar! and the cups come up: if there are at least that many, the caller loses a die; otherwise the bidder does. No dice left and you are out.',
      'The last player with dice takes the whole pot.',
      'You have 30 seconds per turn: if time runs out you call liar automatically (or open with the minimum). Missing two turns in a row or leaving mid game puts you out and you lose your buy in.'],
  };
  const CARAS = { 1: ['uno', 'unos'], 2: ['dos', 'dos'], 3: ['tres', 'treses'], 4: ['cuatro', 'cuatros'], 5: ['cinco', 'cincos'], 6: ['seis', 'seises'] };
  const CARAS_EN = { 1: ['one', 'ones'], 2: ['two', 'twos'], 3: ['three', 'threes'], 4: ['four', 'fours'], 5: ['five', 'fives'], 6: ['six', 'sixes'] };
  const cara = (c, n) => (en() ? CARAS_EN : CARAS)[c][n === 1 ? 0 : 1];
  const seLleva = (u) => (u === me() ? t('Te llevas') : `<b>${esc(J.nom(u))}</b> ${t('se lleva')}`);
  const pujaTxt = (n, c) => `${N(n)} ${cara(c, n)}`;
  // "Chris duda de tu puja: 3 cincos" / "Dudas de 3 cincos de Johan" / "Chris duda de 3 cincos de Johan"
  function quienDuda(r) {
    const p = `<b>${pujaTxt(r.n, r.cara)}</b>`, a = esc(J.nom(r.dudo)), b = esc(J.nom(r.de));
    if (r.dudo === me()) return en() ? `You call liar on ${p} by ${b}` : `Dudas de ${p} de ${b}`;
    if (r.de === me()) return en() ? `${a} calls liar on your bid: ${p}` : `${a} duda de tu puja: ${p}`;
    return en() ? `${a} calls liar on ${p} by ${b}` : `${a} duda de ${p} de ${b}`;
  }

  /* ---------- dibujos: dados y cubilete ---------- */
  const PIPS = { 1: [[20, 20]], 2: [[11, 11], [29, 29]], 3: [[11, 11], [20, 20], [29, 29]], 4: [[11, 11], [29, 11], [11, 29], [29, 29]],
    5: [[11, 11], [29, 11], [20, 20], [11, 29], [29, 29]], 6: [[11, 10], [29, 10], [11, 20], [29, 20], [11, 30], [29, 30]] };
  const dado = (v, cls = '') => `<svg class="dd-d ${v === 1 ? 'uno' : ''} ${cls}" viewBox="0 0 40 40" role="img" aria-label="${v}"><rect x="1.5" y="1.5" width="37" height="37" rx="9"/>${(PIPS[v] || []).map(([x, y]) => `<circle cx="${x}" cy="${y}" r="${v === 1 ? 6 : 3.7}"/>`).join('')}</svg>`;
  const CUBI = `<svg class="dd-cup" viewBox="0 0 64 70" aria-hidden="true"><path class="dd-cup-b" d="M17 7h30l8 56H9z"/><path class="dd-cup-s" d="M22 7h5l-3 56h-7z"/><ellipse class="dd-cup-t" cx="32" cy="7" rx="15" ry="4"/><path class="dd-cup-l" d="M15.6 19h32.8M11.2 52h41.6" /><rect class="dd-cup-r" x="7" y="60" width="50" height="7" rx="3.5"/></svg>`;
  const ARO = `<svg class="dd-ring" viewBox="0 0 48 48" aria-hidden="true"><circle class="b" cx="24" cy="24" r="21"/><circle class="f" cx="24" cy="24" r="21" pathLength="100"/></svg>`;

  let el = null, hooks = {};
  const S = {
    on: false, ocupa: false, mesa: null, L: null, D: null, err: null, max: Math.min(6, Math.max(2, parseInt(lee('dd-max'), 10) || 4)),
    sel: { n: 1, c: 2 }, selK: '', tapa: lee('dd-tapa') === '1', como: lee('dd-como') !== '0', tP: 0, tC: 0, iv: 0, seguro: 0,
    rondaVista: '', revVista: '', finVisto: '', evVisto: '', rev: null, ultima: 0, gen: 0,
  };
  const saldo = () => (S.D && S.D.saldo != null ? S.D.saldo : S.L && S.L.saldo != null ? S.L.saldo : J.ctx ? J.ctx.saldo : 0);
  const visible = () => !!(el && el.isConnected && !document.hidden);
  const me = () => J.ctx && J.ctx.me;

  function crea() {
    el = document.createElement('div');
    el.className = 'dd'; el.setAttribute('data-notr', '');
    el.innerHTML = `<div class="dd-body" data-body></div><p class="jg-aviso dd-aviso" data-aviso></p>`;
    engancha(el, saldo, () => botonCrear());
    clics(el, 'data-dd', (b) => accion(b.dataset.dd, b.dataset.v));
    document.addEventListener('visibilitychange', () => { if (!document.hidden && S.on && visible()) carga(); else prog() });
    window.addEventListener('gm:jg-aviso', (e) => { const j = e.detail && e.detail.juego; if ((j === 'dudo' || j === 'dudo_ya') && S.on && visible() && !S.mesa) setTimeout(carga, 300) });
  }
  const aviso = (m) => txt(el && el.querySelector('[data-aviso]'), m || '');

  /* ---------- datos ---------- */
  async function carga() {
    clearTimeout(S.tC);
    if (!S.on || !el || !J.ctx) return;
    if (!visible()) return;
    const id = S.mesa, gen = S.gen;
    try {
      if (id) {
        const d = await J.rpc('dd_estado', { p_mesa: id });
        if (S.mesa !== id) return;
        if (gen !== S.gen || S.ocupa) { prog(); return }      // llego despues de una jugada tuya: es vieja
        S.D = d; S.err = null;
      } else {
        const l = await J.rpc('dd_lobby');
        if (gen !== S.gen) { prog(); return }
        S.L = l; S.err = null;
        if (l.mia && !S.salioDe) { S.mesa = l.mia; return carga() }
      }
    } catch (e) {
      const m = msgErr(e, 'db/088');
      if (id && /no existe/i.test((e && e.message) || '')) { S.mesa = null; S.D = null; return carga() }
      S.err = m;
    }
    S.ultima = Date.now();
    pinta();
    prog();
  }
  // la siguiente consulta: al vencer el plazo, o cada poco mientras se juega (por si el aviso en directo se pierde)
  function prog() {
    clearTimeout(S.tC);
    if (!S.on || !visible()) return;
    let w = 6000;
    const m = S.mesa && S.D && S.D.mesa;
    if (m && m.estado === 'juego') {
      w = 2500;
      if (m.plazo) w = Math.max(250, Math.min(w, ms(m.plazo) - J.ahora() + 200));
    } else if (m && m.estado === 'espera') w = 3500;
    else if (m) w = 15000;
    S.tC = setTimeout(carga, w);
  }

  /* ---------- pintar ---------- */
  function pinta() {
    if (!el) return;
    const body = el.querySelector('[data-body]');
    if (S.err && !(S.mesa ? S.D : S.L)) { html(body, `<p class="jg-err">${esc(S.err)}</p>`); return }
    if (S.mesa) {
      if (!S.D || !S.D.mesa || S.D.mesa.id !== S.mesa) { html(body, `<p class="dd-carga">${t('Cargando la mesa…')}</p>`); return }
      pintaMesa(body);
    } else {
      if (!S.L) { html(body, `<p class="dd-carga">${t('Cargando la mesa…')}</p>`); return }
      pintaSala(body);
    }
    reloj();
  }

  /* ----- la sala: abrir mesa, mesas abiertas, ultimas ----- */
  function pintaSala(body) {
    const L = S.L;
    if (!body.querySelector('[data-sala]')) {
      body.innerHTML = `<div class="dd-sala" data-sala>
        <header class="dd-hd"><div><span class="lab">${t('Dados mentirosos')}</span><h2 class="dd-h">${t('Dudo')}</h2></div>
          <button type="button" class="dd-como-b" data-dd="como" aria-expanded="${S.como}">${t('Cómo se juega')}</button></header>
        <div class="dd-como" data-como ${S.como ? '' : 'hidden'}>${como()}</div>
        <div class="dd-nueva">
          <div class="dd-nueva-c" data-amt>${cantidad(t, saldo()).replace('>' + t('Apuesta') + '<', '>' + t('Entrada') + '<')}</div>
          <div class="dd-max"><div class="jg-lab"><span class="lab">${t('Jugadores')}</span><b class="num" data-maxv>${S.max}</b></div>
            <div class="dd-maxb">${[2, 3, 4, 5, 6].map((n) => `<button type="button" data-dd="max" data-v="${n}">${n}</button>`).join('')}</div></div>
          <button type="button" class="go" data-dd="crear"><span>${t('Abrir mesa')}</span><span class="jg-pay" data-crp></span></button>
        </div>
        <section class="dd-lista"><span class="lab dd-sec">${t('Mesas')}</span><div data-mesas></div></section>
        <section class="dd-lista dd-ult"><span class="lab dd-sec">${t('Tus partidas')}</span><div data-mias></div></section>
        <section class="dd-lista dd-ult"><span class="lab dd-sec">${t('Últimas mesas')}</span><div data-ultimas></div></section>
      </div>`;
    }
    body.querySelectorAll('[data-jx-saldo]').forEach((x) => (x.textContent = N(saldo())));
    body.querySelectorAll('[data-dd="max"]').forEach((b) => b.classList.toggle('on', +b.dataset.v === S.max));
    txt(body.querySelector('[data-maxv]'), String(S.max));
    botonCrear();
    const mesas = L.mesas || [];
    html(body.querySelector('[data-mesas]'), mesas.length ? mesas.map(filaMesa).join('') : `<p class="dd-vacio">${t('No hay ninguna mesa abierta. Abre una y avisa a tus amigos.')}</p>`);
    const mias = L.mias || [];
    html(body.querySelector('[data-mias]'), mias.length ? mias.map((x) => {
      const neto = (x.pago || 0) - x.buyin;
      return `<div class="dd-r ${neto > 0 ? 'w' : 'l'}"><span class="dd-r-n">${t('Mesa')} <b class="num">#${x.id}</b></span><span class="dd-r-m">${x.n} ${t('jugadores')} · ${x.puesto ? x.puesto + (en() ? ord(x.puesto) : 'º') : ''}</span><b class="num dd-r-v">${neto > 0 ? '+' + N(neto) : '−' + N(-neto)}</b></div>`;
    }).join('') : `<p class="dd-vacio">${t('Todavía no se ha jugado ninguna')}</p>`);
    const ult = L.ultimas || [];
    html(body.querySelector('[data-ultimas]'), ult.length ? ult.map((x) => `<div class="dd-r"><span class="dd-r-av">${J.av(x.ganador)}</span><span class="dd-r-n">${seLleva(x.ganador)} <b class="num">${N(x.bote)}</b>${coin()}</span><span class="dd-r-ps">${(x.jugadores || []).filter((p) => p !== x.ganador).map((p) => J.av(p)).join('')}</span></div>`).join('')
      : `<p class="dd-vacio">${t('Todavía no se ha jugado ninguna')}</p>`);
  }
  const ord = (n) => (n % 100 >= 11 && n % 100 <= 13 ? 'th' : (['th', 'st', 'nd', 'rd'][n % 10] || 'th'));
  function como() { return `<ol>${HOW[en() ? 'en' : 'es'].map((x) => `<li>${esc(x)}</li>`).join('')}</ol>` }
  function filaMesa(m) {
    const js = m.jugadores || [], dentro = js.some((j) => j.player === me()), lleno = js.length >= m.max_jug;
    const est = m.estado === 'espera' ? t('esperando') : m.estado === 'juego' ? t('en juego') : t('acabada');
    const huecos = m.estado === 'espera' ? Array.from({ length: Math.max(0, m.max_jug - js.length) }, () => '<span class="dd-hueco"></span>').join('') : '';
    let b;
    if (dentro && m.estado !== 'fin') b = `<button type="button" class="dd-bt on" data-dd="ver" data-v="${m.id}">${t('Volver a mi mesa')}</button>`;
    else if (m.estado === 'espera' && !lleno) b = `<button type="button" class="dd-bt on" data-dd="unir" data-v="${m.id}">${t('Sentarse')} <span class="num">${N(m.buyin)}</span>${coin()}</button>`;
    else b = `<button type="button" class="dd-bt" data-dd="ver" data-v="${m.id}">${t('Ver')}</button>`;
    const quien = m.estado === 'fin' && m.ganador ? `${seLleva(m.ganador)} <b class="num">${N(m.bote)}</b>${coin()}` : `<b>${esc(J.nom(m.creador))}</b> · ${t('Entrada')} <b class="num">${N(m.buyin)}</b>${coin()}`;
    return `<div class="dd-m ${m.estado}"><div class="dd-m-i"><span class="dd-m-t">${quien}</span><span class="dd-m-s"><i class="dd-pt ${m.estado}"></i>${est} · ${js.length}/${m.max_jug}${m.estado === 'juego' ? ` · ${t('ronda')} ${m.ronda}` : ''}</span></div>
      <div class="dd-m-p">${js.map((j) => `<span class="dd-m-a ${j.fuera ? 'fuera' : ''}">${J.av(j.player)}</span>`).join('')}${huecos}</div>${b}</div>`;
  }
  function botonCrear() {
    if (!el) return;
    const b = el.querySelector('[data-dd="crear"]'); if (!b) return;
    const v = stake.v || 0;
    b.disabled = S.ocupa || v < 1 || v > saldo();
    txt(el.querySelector('[data-crp]'), v > 0 ? `${t('Bote')} ${N(v * S.max)}` : '');
  }

  /* ----- la mesa ----- */
  const yoVivo = () => { const D = S.D; const j = D && D.jugadores.find((x) => x.player === me()); return !!(j && !j.fuera) };
  const reveActual = () => { const m = S.D && S.D.mesa; return !!(m && m.revelado && m.revelado.ronda === m.ronda && (m.fase === 'revela' || m.estado === 'fin')) };
  function pintaMesa(body) {
    const D = S.D, m = D.mesa;
    const k = 'm' + m.id + ':' + D.jugadores.map((j) => j.player).join(',');
    if (body.dataset.k !== k) {
      body.dataset.k = k;
      body.innerHTML = `<div class="dd-mesa" data-mesa>
        <header class="dd-hd dd-hd2"><button type="button" class="dd-back" data-dd="sala" aria-label="${t('Sala')}"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M15 5l-7 7 7 7"/></svg><span>${t('Sala')}</span></button>
          <div class="dd-hd-m"><span class="lab">${t('Mesa')} #${m.id}</span><b class="num" data-bote></b></div><div data-salir></div></header>
        <p class="dd-mira" data-mira hidden>${t('Estás mirando: los dados de cada uno solo se ven cuando alguien dice Dudo.')}</p>
        <div class="dd-felt" data-felt>
          <div class="dd-seats n${D.jugadores.length}" data-seats>${D.jugadores.map(asiento).join('')}</div>
          <div class="dd-mid" data-mid>
            <div class="dd-cd" data-cd>${ARO}<b class="num" data-cds></b></div>
            <div class="dd-bid" data-bid></div>
            <p class="dd-st" data-st></p>
          </div>
          <div class="dd-rev" data-rev hidden></div>
          <div class="dd-fin" data-fin hidden></div>
        </div>
        <div class="dd-yo" data-yo></div>
        <div class="dd-ctl" data-ctl></div>
        <div class="dd-hist" data-hist></div>
      </div>`;
      S.revVista = ''; S.rev = null;
    }
    // cabecera
    html(body.querySelector('[data-bote]'), m.estado === 'espera' ? `${t('Entrada')} ${N(m.buyin)}${coin()}` : `${t('Bote')} ${N(m.bote)}${coin()}`);
    const dentro = D.yo && !(D.jugadores.find((j) => j.player === me()) || {}).fuera;
    const salir = !dentro || m.estado === 'fin' || m.estado === 'anulada' ? '' : m.estado === 'espera'
      ? (m.creador === me() ? `<button type="button" class="dd-bt" data-dd="cancelar">${t('Cancelar mesa')}</button>` : `<button type="button" class="dd-bt" data-dd="salir">${t('Levantarse')}</button>`)
      : `<button type="button" class="dd-bt ${S.seguro > Date.now() ? 'rojo' : ''}" data-dd="salir">${S.seguro > Date.now() ? t('¿Seguro? Pierdes la entrada') : t('Abandonar')}</button>`;
    html(body.querySelector('[data-salir]'), salir);
    body.querySelector('[data-mira]').hidden = !!D.yo || m.estado !== 'juego';
    // asientos
    D.jugadores.forEach((j) => asientoAlDia(body.querySelector(`[data-seat="${j.player}"]`), j));
    // centro, mis dados, controles, pujas
    centro(body);
    misDados(body);
    controles(body);
    historial(body);
    // momentos: ronda nueva (agitar), revelacion, alguien se fue, final
    momentos(body);
  }
  function asiento(j) {
    return `<div class="dd-seat" data-seat="${esc(j.player)}"><div class="dd-cupw"><div class="dd-rv" data-rv></div><div class="dd-cupm">${CUBI}</div><span class="dd-av">${J.av(j.player)}${ARO}</span></div>
      <b class="dd-nm">${esc(J.nom(j.player))}</b><span class="dd-pips" data-pips></span><span class="dd-tag" data-tag></span></div>`;
  }
  function asientoAlDia(s, j) {
    if (!s) return;
    const m = S.D.mesa, ultima = [...S.D.pujas].reverse().find((p) => p.player === j.player && p.tipo === 'puja');
    s.classList.toggle('turno', m.estado === 'juego' && m.fase === 'pujas' && m.turno === j.player);
    s.classList.toggle('fuera', !!j.fuera && m.estado !== 'espera');
    s.classList.toggle('gana', m.estado === 'fin' && m.ganador === j.player && (!S.rev || S.rev.hecho));
    s.classList.toggle('yo', j.player === me());
    const pips = m.estado === 'espera' ? '' : Array.from({ length: 5 }, (_, i) => `<i class="${i < j.dados ? 'on' : ''}"></i>`).join('');
    html(s.querySelector('[data-pips]'), pips);
    let tag = '';
    if (m.estado === 'fin' && m.ganador === j.player && (!S.rev || S.rev.hecho)) tag = `<em class="dd-gana">${t('Ganador')}</em>`;
    else if (j.fuera && m.estado !== 'espera') tag = `<em>${j.se_fue ? t('se ha ido') : t('fuera')}</em>`;
    else if (ultima && m.fase === 'pujas') tag = `<span class="num">${N(ultima.n)}</span>×${dado(ultima.cara, 'xs')}`;
    else if (m.estado === 'espera' && j.player === m.creador) tag = `<em>${t('abre')}</em>`;
    html(s.querySelector('[data-tag]'), tag);
  }
  function centro(body) {
    const D = S.D, m = D.mesa, bid = body.querySelector('[data-bid]'), st = body.querySelector('[data-st]');
    let hb = '', ts = '';
    if (m.estado === 'espera') {
      const n = D.jugadores.length;
      hb = `<span class="lab">${t('Esperando jugadores')}</span><b class="num dd-big">${n}<small>/${m.max_jug}</small></b>`;
      ts = m.creador === me() ? (n >= 2 ? t('Empieza cuando quieras (2 o más).') : t('Empieza sola cuando se llene.')) : `${t('Empieza sola cuando se llene.')} ${n >= 2 ? t('Quien abrió la mesa puede empezar ya.') : ''}`;
    } else if (m.estado === 'anulada') {
      hb = `<b class="dd-big2">${t('Mesa cancelada: se ha devuelto la entrada.')}</b>`;
    } else if (m.estado === 'juego' && m.fase === 'pujas') {
      const p = m.puja;
      hb = p ? `<span class="lab">${t('Puja')} · ${esc(J.nom(p.de))}</span><span class="dd-bidv"><b class="num">${N(p.n)}</b><span class="dd-x">×</span>${dado(p.cara, 'lg')}</span><em class="dd-bidt">${pujaTxt(p.n, p.cara)}</em>`
        : `<span class="lab">${t('Ronda')} ${m.ronda}</span><b class="dd-big2">${t('Sin pujas todavía')}</b>`;
      const tirando = ms(m.plazo) - J.ahora() > D.cfg.turno * 1000 + 100;
      ts = tirando ? t('Agitando los cubiletes') : m.turno === me() ? (p ? t('Te toca') : t('Te toca abrir')) : `${t('Le toca a')} ${esc(J.nom(m.turno))}`;
      ts += ` · <span class="num">${N(m.total)}</span> ${t('dados en la mesa')}`;
    } else if (m.estado === 'juego' && m.fase === 'revela' && !reveActual()) {
      const ev = m.evento;
      hb = ev ? `<b class="dd-big2">${esc(J.nom(ev.player))} ${ev.motivo === 'se_fue' ? t('se ha ido') : t('sin jugar dos turnos')}</b>` : '';
      ts = t('Se vuelve a tirar.');
    }
    html(bid, hb);
    html(st, ts);
    el.classList.toggle('dd-mio', m.estado === 'juego' && m.fase === 'pujas' && m.turno === me());
  }
  function misDados(body) {
    const D = S.D, m = D.mesa, box = body.querySelector('[data-yo]');
    if (!D.yo || m.estado !== 'juego' || !yoVivo()) { html(box, ''); return }
    // durante la revelacion tus dados son los de esa ronda (ya a la vista de todos); entre rondas, nada
    const rv = m.fase === 'revela' && reveActual() ? ((m.revelado.dados || []).find((x) => x.player === me()) || {}).dados : null;
    if (m.fase === 'revela' && !rv) { html(box, ''); return }
    const mios = rv || D.mios || [];
    const k = m.ronda + ':' + mios.join('');
    const h = `<div class="dd-yo-h"><span class="lab">${t('Tus dados')}</span><button type="button" class="dd-tapa" data-dd="tapa" aria-pressed="${S.tapa}">${S.tapa ? t('Mirar') : t('Tapar')}</button></div>
      <div class="dd-mios ${S.tapa ? 'tapados' : ''}" data-mios data-k="${k}">${mios.length ? mios.map((v) => dado(v, marcado(v))).join('') : `<p class="dd-st">${t('Agitando los cubiletes')}</p>`}</div>
      <p class="dd-wild">${dado(1, 'xs')} ${t('Los unos son comodines')}</p>`;
    html(box, h);
  }
  // en tus dados se marca lo que cuenta para la puja que hay ahora
  function marcado(v) { const p = S.D.mesa.puja; if (!p) return ''; return v === p.cara || (p.cara !== 1 && v === 1) ? 'cuenta' : '' }

  // lo minimo que vale con cada cara (como dd_puja_ok en la base)
  function minN(c) {
    const p = S.D.mesa.puja;
    if (!p) return 1;
    if (p.cara === 1 && c === 1) return p.n + 1;
    if (p.cara !== 1 && c === 1) return Math.ceil(p.n / 2);
    if (p.cara === 1 && c !== 1) return 2 * p.n + 1;
    return c > p.cara ? p.n : p.n + 1;
  }
  function selPorDefecto() {
    const m = S.D.mesa, p = m.puja, mios = S.D.mios || [];
    if (!p) {
      const cnt = [0, 0, 0, 0, 0, 0, 0]; mios.forEach((v) => cnt[v]++);
      let c = 6; for (let k = 6; k >= 2; k--) if (cnt[k] > cnt[c]) c = k;
      return { n: Math.max(1, Math.min(m.total, cnt[c] + cnt[1])), c };
    }
    if (p.cara === 1) return { n: p.n + 1, c: 1 };
    if (p.cara < 6) return { n: p.n, c: p.cara + 1 };
    return { n: p.n + 1, c: 2 };
  }
  function controles(body) {
    const D = S.D, m = D.mesa, box = body.querySelector('[data-ctl]');
    if (m.estado === 'espera') {
      const n = D.jugadores.length;
      let h = '';
      if (!D.yo) h = n < m.max_jug ? `<button type="button" class="go" data-dd="unir" data-v="${m.id}">${t('Sentarse')} · <span class="num">${N(m.buyin)}</span></button>` : '';
      else if (m.creador === me()) h = `<button type="button" class="go" data-dd="empezar" ${n < 2 ? 'disabled' : ''}>${t('Empezar')}</button>`;
      h += `<p class="dd-st dd-cad">${t('Se anula sola si no empieza en')} <b class="num" data-cad></b></p>`;
      html(box, h); return;
    }
    if (m.estado === 'fin' || m.estado === 'anulada') {
      html(box, `<div class="dd-fin-b"><button type="button" class="go" data-dd="otra">${t('Otra mesa igual')}</button><button type="button" class="go ghost" data-dd="sala">${t('Volver a la sala')}</button></div>`); return;
    }
    const mio = m.fase === 'pujas' && m.turno === me() && yoVivo();
    if (!mio) { html(box, ''); return }
    const k = m.id + ':' + m.ronda + ':' + D.pujas.length;
    let nuevo = false;
    if (S.selK !== k) { S.selK = k; S.sel = selPorDefecto(); nuevo = true }
    // te toca: si los botones quedan por debajo de la pantalla (movil), se suben a la vista
    if (nuevo) requestAnimationFrame(() => { try { const r = box.getBoundingClientRect(); if (r.bottom > innerHeight - 70) box.scrollIntoView({ block: 'end', behavior: quieto() ? 'auto' : 'smooth' }) } catch {} });
    const p = m.puja, tot = m.total;
    if (S.sel.n < minN(S.sel.c)) S.sel.n = minN(S.sel.c);
    const ok = S.sel.n <= tot && S.sel.n >= minN(S.sel.c);
    const caras = [1, 2, 3, 4, 5, 6].map((c) => `<button type="button" class="dd-cara ${S.sel.c === c ? 'on' : ''}" data-dd="c" data-v="${c}" ${minN(c) > tot ? 'disabled' : ''} aria-label="${cara(c, 2)}">${dado(c)}</button>`).join('');
    html(box, `<div class="dd-pj">
        <div class="dd-cant"><span class="lab">${t('Cantidad')}</span><div class="dd-step"><button type="button" data-dd="n" data-v="-1" ${S.sel.n <= minN(S.sel.c) ? 'disabled' : ''} aria-label="−">−</button><b class="num">${S.sel.n}</b><button type="button" data-dd="n" data-v="1" ${S.sel.n >= tot ? 'disabled' : ''} aria-label="+">+</button></div></div>
        <div class="dd-caras"><span class="lab">${t('Cara')}</span><div class="dd-caras-b">${caras}</div></div>
      </div>
      <div class="dd-acc"><button type="button" class="go" data-dd="pujar" ${ok ? '' : 'disabled'}>${t('Pujar')} <span class="dd-acc-p">${pujaTxt(S.sel.n, S.sel.c)}</span></button>
        ${p ? `<button type="button" class="go dd-dudo" data-dd="dudo">${t('¡Dudo!')}</button>` : ''}</div>`);
  }
  function historial(body) {
    const D = S.D, m = D.mesa, box = body.querySelector('[data-hist]');
    const ps = D.pujas.filter((p) => p.tipo !== 'sale');
    if (m.estado !== 'juego' || !ps.length) { html(box, ''); return }
    html(box, `<span class="lab dd-sec">${t('Pujas de esta ronda')}</span><ol class="dd-hl">${ps.map((p) => `<li>${J.av(p.player)}<span class="dd-hl-n"><b>${esc(J.nom(p.player))}</b> ${p.tipo === 'dudo' ? `<em class="rojo">${t('Duda')}</em>` : `${pujaTxt(p.n, p.cara)}`}${p.auto ? ` <em>(${t('solo')})</em>` : ''}</span>${p.tipo === 'puja' ? `<span class="dd-hl-d"><b class="num">${p.n}</b>×${dado(p.cara, 'xs')}</span>` : ''}</li>`).reverse().join('')}</ol>`);
  }

  /* ---------- los momentos: agitar, revelar, final ---------- */
  function momentos(body) {
    const D = S.D, m = D.mesa;
    // ronda nueva: se agitan los cubiletes y salen tus dados
    if (m.estado === 'juego' && m.fase === 'pujas') {
      const k = m.id + ':' + m.ronda;
      if (S.rondaVista !== k) {
        const reciente = ms(m.plazo) - J.ahora() > D.cfg.turno * 1000 - 1500;
        S.rondaVista = k;
        if (reciente && !quieto()) agita(body);
      }
    }
    // alguien se fue
    if (m.evento && m.evento.at && S.evVisto !== m.id + ':' + m.evento.at) {
      const nuevo = S.evVisto !== '' && J.ahora() - ms(m.evento.at) < 15000;
      S.evVisto = m.id + ':' + m.evento.at;
      if (nuevo) J.toast(`<b>${esc(J.nom(m.evento.player))}</b> ${m.evento.motivo === 'se_fue' ? t('se ha ido') : t('sin jugar dos turnos')}`);
    } else if (!m.evento && S.evVisto === '') S.evVisto = m.id + ':0';
    // revelacion (Dudo)
    if (reveActual()) {
      const r = m.revelado, k = m.id + ':' + r.ronda;
      if (S.revVista !== k) {
        S.revVista = k;
        const fin = m.estado === 'fin' ? ms(m.fin_at) + D.cfg.revela * 1000 : ms(m.plazo);
        const quedan = fin - J.ahora();
        revela(body, r, quedan > 1800 && !quieto(), quedan);
      }
    } else if (S.rev && m.estado === 'juego' && m.fase === 'pujas') { cierraRev(body) }
    // final
    if (m.estado === 'fin' && S.finVisto !== String(m.id) && (!S.rev || S.rev.hecho)) final(body);
  }
  function agita(body) {
    fx('sonido', 'dados');
    body.querySelectorAll('.dd-seat:not(.fuera) .dd-cupm').forEach((c, i) => { c.classList.remove('agita'); void c.offsetWidth; c.style.animationDelay = (i * 60) + 'ms'; c.classList.add('agita') });
    const mi = body.querySelector('[data-mios]');
    if (mi) { mi.classList.remove('sale'); void mi.offsetWidth; mi.classList.add('sale') }
    setTimeout(() => fx('sonido', 'cubilete'), 950);
  }
  // Dudo: banner, se levantan los cubiletes uno a uno, se cuenta dado a dado y sale quien pierde
  function revela(body, r, animado, quedan) {
    const box = body.querySelector('[data-rev]'), felt = body.querySelector('[data-felt]');
    S.rev = { k: r.ronda, timers: [], hecho: false };
    const T = (f, w) => S.rev.timers.push(setTimeout(f, w));
    box.hidden = false;
    box.innerHTML = `<div class="dd-rev-in"><b class="dd-rev-t">${t('¡Dudo!')}</b>
      <p class="dd-rev-q">${quienDuda(r)}${r.auto ? ` <em>(${t('por tiempo')})</em>` : ''}</p>
      <div class="dd-rev-c"><span class="lab">${t('Hay')}</span><b class="num" data-cuenta>0</b><span class="dd-rev-f">${dado(r.cara, 'lg')}</span></div>
      <p class="dd-rev-v" data-veredicto></p></div>`;
    felt.classList.add('revelando');
    // los dados de cada uno, debajo de su cubilete
    const dados = new Map((r.dados || []).map((x) => [x.player, x.dados || []]));
    body.querySelectorAll('[data-seat]').forEach((s) => {
      const ds = dados.get(s.dataset.seat) || [];
      const rv = s.querySelector('[data-rv]');
      rv.innerHTML = ds.map((v) => dado(v, v === r.cara || (r.cara !== 1 && v === 1) ? 'cuenta' : 'no')).join('');
      s.classList.remove('arriba', 'pierde');
    });
    const orden = [...body.querySelectorAll('[data-seat]')].filter((s) => dados.has(s.dataset.seat));
    const contar = box.querySelector('[data-cuenta]');
    let cuenta = 0;
    const veredicto = () => {
      txt(contar, String(r.cuenta));
      const v = box.querySelector('[data-veredicto]');
      const pierdeYo = r.pierde === me();
      v.innerHTML = `<b class="${r.aguanta ? 'si' : 'no'}">${r.aguanta ? t('La puja aguanta') : t('La puja no aguanta')}</b><span>${pierdeYo ? t('Tú') : esc(J.nom(r.pierde))} ${pierdeYo ? (r.fuera ? t('te quedas fuera') : t('pierdes un dado')) : (r.fuera ? t('se queda fuera') : t('pierde un dado'))}</span>`;
      v.classList.add('on');
      const sp = body.querySelector(`[data-seat="${r.pierde}"]`);
      if (sp) sp.classList.add('pierde');
      if (animado) {
        if (pierdeYo) fx('sonido', 'pierde');
        else if (r.dudo === me() || r.de === me()) fx('sonido', 'gema');
        else fx('sonido', 'campana');
      }
      if (S.rev) S.rev.hecho = true;
      if (S.rev && S.D && S.D.mesa.estado === 'fin') S.rev.timers.push(setTimeout(() => { if (S.D && S.D.mesa.estado === 'fin') pinta() }, animado ? 2200 : 0));
    };
    if (!animado) {
      orden.forEach((s) => s.classList.add('arriba'));
      veredicto();
      return;
    }
    fx('sonido', 'dudo');
    // cabe entera en lo que queda de revelacion (quien llega tarde la ve mas deprisa)
    const hay = Math.max(1500, (quedan || 8000) - 700), ini = Math.min(1100, hay * 0.22), paso = Math.max(140, Math.min(520, (hay - ini - 500) / Math.max(1, orden.length)));
    orden.forEach((s, i) => T(() => {
      s.classList.add('arriba');
      fx('sonido', 'cubilete');
      const ds = s.querySelectorAll('.dd-rv .dd-d.cuenta');
      ds.forEach((d, k) => T(() => { cuenta++; txt(contar, String(cuenta)); d.classList.add('cuenta-on'); fx('sonido', 'tick') }, 140 + k * 70));
    }, ini + i * paso));
    T(veredicto, ini + orden.length * paso + 400);
  }
  function cierraRev(body) {
    if (S.rev) S.rev.timers.forEach(clearTimeout);
    S.rev = null;
    const box = body.querySelector('[data-rev]'); if (box) { box.hidden = true; box.innerHTML = '' }
    const felt = body.querySelector('[data-felt]'); if (felt) felt.classList.remove('revelando');
    body.querySelectorAll('[data-seat]').forEach((s) => { s.classList.remove('arriba', 'pierde'); const rv = s.querySelector('[data-rv]'); if (rv) rv.innerHTML = '' });
  }
  function final(body) {
    const D = S.D, m = D.mesa;
    S.finVisto = String(m.id);
    const box = body.querySelector('[data-fin]'), felt = body.querySelector('[data-felt]');
    if (felt) felt.classList.add('acabada');
    const gano = m.ganador === me();
    const yoJugue = D.yo;
    const recien = J.ahora() - ms(m.fin_at) < 30000;
    box.hidden = false;
    box.innerHTML = `<div class="dd-fin-in"><span class="dd-fin-av">${J.av(m.ganador, 'xl')}<i class="dd-corona"></i></span>
      <b class="dd-fin-t">${gano ? t('Ganas la mesa') : `${esc(J.nom(m.ganador))} ${t('gana la mesa')}`}</b>
      <p class="dd-fin-s">${gano ? t('Te llevas') : t('Se lleva')} <b class="num">${N(m.bote)}</b>${coin()}</p></div>`;
    body.querySelectorAll('[data-seat]').forEach((s) => asientoAlDia(s, D.jugadores.find((j) => j.player === s.dataset.seat)));
    if (recien && yoJugue) {
      if (gano) fx('gana', m.bote - m.buyin, { el: box }); else fx('sonido', 'pierde');
      if (J.ctx.refresh) setTimeout(() => J.ctx.refresh(), 400);
    }
  }

  /* ---------- reloj: el aro del turno y la cuenta de la mesa que espera ---------- */
  function reloj() {
    clearInterval(S.iv); S.iv = 0;
    if (!el || !S.D || !S.mesa) return;
    const paso = () => {
      if (!visible() || !S.D || !S.mesa) { clearInterval(S.iv); S.iv = 0; return }
      const m = S.D.mesa, cd = el.querySelector('[data-cd]');
      if (m.estado === 'juego' && m.fase === 'pujas' && m.plazo) {
        const total = S.D.cfg.turno * 1000, falta = Math.max(0, ms(m.plazo) - J.ahora()), f = Math.min(1, falta / total);
        if (cd) {
          cd.classList.add('on'); cd.classList.toggle('prisa', falta < 8000);
          const c = cd.querySelector('.f'); if (c) c.style.strokeDashoffset = String(100 - f * 100);
          txt(cd.querySelector('[data-cds]'), String(Math.ceil(Math.min(falta, total) / 1000)));
        }
        const s = el.querySelector('.dd-seat.turno .dd-av .f'); if (s) s.style.strokeDashoffset = String(100 - f * 100);
        if (falta < 5500 && falta > 0 && m.turno === me() && Math.ceil(falta / 1000) !== S.ultTick) { S.ultTick = Math.ceil(falta / 1000); fx('sonido', 'tick') }
      } else if (cd) cd.classList.remove('on');
      if (m.estado === 'espera') txt(el.querySelector('[data-cad]'), mmss(ms(m.caduca) - J.ahora()));
      if (S.seguro && S.seguro < Date.now()) { S.seguro = 0; pinta() }
    };
    paso();
    S.iv = setInterval(paso, 250);
  }
  const mmss = (w) => { const s = Math.max(0, Math.ceil(w / 1000)); return Math.floor(s / 60) + ':' + String(s % 60).padStart(2, '0') };

  /* ---------- acciones ---------- */
  async function accion(a, v) {
    if (a === 'como') { S.como = !S.como; guarda('dd-como', S.como ? '1' : '0'); const c = el.querySelector('[data-como]'); if (c) c.hidden = !S.como; const b = el.querySelector('[data-dd="como"]'); if (b) b.setAttribute('aria-expanded', S.como); return }
    if (a === 'max') { S.max = +v; guarda('dd-max', S.max); return pinta() }
    if (a === 'tapa') { S.tapa = !S.tapa; guarda('dd-tapa', S.tapa ? '1' : '0'); return pinta() }
    if (a === 'n') { S.sel.n = Math.max(1, S.sel.n + (+v)); return pinta() }
    if (a === 'c') { S.sel.c = +v; S.sel.n = Math.max(S.sel.n, minN(S.sel.c)); if (S.sel.c === 1 && S.D.mesa.puja && S.D.mesa.puja.cara !== 1) S.sel.n = minN(1); return pinta() }
    if (a === 'ver') { cierraTodo(); S.mesa = +v; S.D = null; S.salioDe = null; pinta(); return carga() }
    if (a === 'sala') { cierraTodo(); S.salioDe = S.mesa; S.mesa = null; S.D = null; pinta(); return carga() }
    if (S.ocupa) return;
    if (a === 'salir' && S.D && S.D.mesa.estado === 'juego' && !(S.seguro > Date.now())) { S.seguro = Date.now() + 3500; return pinta() }
    S.ocupa = true; S.gen++; aviso('');
    try {
      let r = null;
      if (a === 'crear' || a === 'otra') {
        const buy = a === 'otra' ? S.D.mesa.buyin : stake.v, max = a === 'otra' ? S.D.mesa.max_jug : S.max;
        if (!(buy >= 1)) return;
        S.como = false; guarda('dd-como', '0');
        r = await J.rpc('dd_crear', { p_buyin: buy, p_max: max });
        cierraTodo(); S.mesa = r.mesa.id; S.salioDe = null; fx('sonido', 'ficha');
      } else if (a === 'unir') {
        r = await J.rpc('dd_unirse', { p_mesa: +v });
        cierraTodo(); S.mesa = r.mesa.id; S.salioDe = null; fx('sonido', 'ficha');
      } else if (a === 'empezar') r = await J.rpc('dd_empezar', { p_mesa: S.mesa });
      else if (a === 'cancelar') r = await J.rpc('dd_cancelar', { p_mesa: S.mesa });
      else if (a === 'salir') { S.seguro = 0; r = await J.rpc('dd_salir', { p_mesa: S.mesa }); if (r.mesa.estado !== 'juego') { S.salioDe = S.mesa; S.mesa = null; S.D = null; r = null } }
      else if (a === 'pujar') { r = await J.rpc('dd_pujar', { p_mesa: S.mesa, p_n: S.sel.n, p_cara: S.sel.c, ...visto() }); fx('sonido', 'ficha') }
      else if (a === 'dudo') r = await J.rpc('dd_dudar', { p_mesa: S.mesa, ...visto() });
      if (r) S.D = r;
      if (J.ctx.refresh && ['crear', 'otra', 'unir', 'cancelar', 'salir'].includes(a)) setTimeout(() => J.ctx.refresh(), 300);
    } catch (e) {
      const m = msgErr(e, 'db/088'); aviso(m); J.toast(esc(m));
    } finally { S.ocupa = false; S.gen++ }
    pinta(); prog();
    if (!S.mesa || !S.D) carga();
  }
  // la jugada sobre la que actuas: si la mesa ya cambio (tu clic llego tarde), la base no la aplica a otra puja
  const visto = () => ({ p_ronda: S.D.mesa.ronda, p_paso: S.D.pujas.filter((p) => p.tipo === 'puja').length });
  function cierraTodo() {
    if (S.rev) S.rev.timers.forEach(clearTimeout);
    S.rev = null; S.revVista = ''; S.rondaVista = ''; S.finVisto = ''; S.evVisto = ''; S.selK = '';
    const b = el && el.querySelector('[data-body]'); if (b) { b.dataset.k = ''; b.innerHTML = '' }
  }

  window.GM_DUDO = {
    montar(hueco, c, h) {
      J.ctx = c; hooks = h || {};
      if (!el) crea();
      if (hueco && hueco !== el) hueco.replaceWith(el);
      J.escucha(() => { if (S.on && visible()) carga() });
      if (!S.on) { S.on = true; pinta(); carga(); return }
      if (Date.now() - S.ultima > 4000 && !S.ocupa) carga(); else { pinta(); prog() }
    },
    para() { S.on = false; clearTimeout(S.tC); clearInterval(S.iv); S.iv = 0; J.calla() },
    ocupado: () => S.ocupa || !!(S.rev && !S.rev.hecho),
    // avisos-juego.js: tocar "X abre una mesa de Dudo" lleva a la sala
    sala() { if (S.mesa && S.D && S.D.mesa.estado !== 'juego') { cierraTodo(); S.mesa = null; S.D = null } if (S.on) carga() },
  };
})();
