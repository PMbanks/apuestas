// Logos casi negros (PM 20-12): se miran una vez los colores de cada logo de equipo o liga y, si no se iba a ver sobre el
// fondo oscuro, se le marca con .logo-oscuro (entero.css le pone detras un fondo claro). Se recuerda en este aparato.
'use strict';
(function () {
  const SITIOS = /^https:\/\/(cdn-api\.pandascore\.co|cdn\.pandascore\.co|a\.espncdn\.com)\//, CLAVE = 'gm-logo-oscuro-1';
  let memo = {};
  try { memo = JSON.parse(localStorage.getItem(CLAVE)) || {} } catch {}
  const cola = [], vistos = new Set();
  let libre = true, luego = 0;
  const guarda = () => { clearTimeout(luego); luego = setTimeout(() => { try { localStorage.setItem(CLAVE, JSON.stringify(memo)) } catch {} }, 800) };
  const pon = (im) => im.classList.toggle('logo-oscuro', memo[im.getAttribute('src')] === 1);

  // oscuro = casi nada de lo pintado es claro ni de color vivo (un rojo o un azul fuertes se ven aunque sean oscuros)
  function oscuro(im) {
    const c = document.createElement('canvas'); c.width = c.height = 32;
    const x = c.getContext('2d', { willReadFrequently: true }); x.drawImage(im, 0, 0, 32, 32);
    const d = x.getImageData(0, 0, 32, 32).data;
    let pintado = 0, seVe = 0;
    for (let i = 0; i < d.length; i += 4) {
      if (d[i + 3] < 128) continue;
      pintado++;
      const r = d[i], g = d[i + 1], b = d[i + 2];
      if (0.2126 * r + 0.7152 * g + 0.0722 * b > 85 || Math.max(r, g, b) - Math.min(r, g, b) > 90) seVe++;
    }
    return pintado > 12 && seVe / pintado < 0.12 ? 1 : 0;
  }
  function sigue() {
    if (!libre || !cola.length) return;
    libre = false;
    const u = cola.shift(), im = new Image();
    const fin = () => { libre = true; (window.requestIdleCallback || setTimeout)(sigue) };
    im.crossOrigin = 'anonymous';
    im.onload = () => {
      try { memo[u] = oscuro(im); guarda(); if (memo[u]) document.querySelectorAll('img').forEach((i) => { if (i.getAttribute('src') === u) pon(i) }) } catch {}
      fin();
    };
    im.onerror = fin;
    im.src = u;
  }
  function mira(im) {
    const u = im.getAttribute('src');
    if (!u || !SITIOS.test(u) || im.classList.contains('face') || im.classList.contains('fl')) return;
    if (u in memo) return pon(im);
    if (!vistos.has(u)) { vistos.add(u); cola.push(u); sigue() }
  }
  const dentro = (n) => { if (n.nodeType !== 1) return; if (n.tagName === 'IMG') mira(n); else n.querySelectorAll('img').forEach(mira) };
  new MutationObserver((ms) => { for (const m of ms) { if (m.type === 'attributes') dentro(m.target); else m.addedNodes.forEach(dentro) } })
    .observe(document.body, { childList: true, subtree: true, attributes: true, attributeFilter: ['src'] });
  dentro(document.body);
})();
