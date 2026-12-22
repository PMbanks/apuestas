// node sync/cuotas-prueba.mjs
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';
import { CASA, ajusta, asegurado, justa, maximoSeguro, sinGananciaSegura } from './cuotas.mjs';
import * as f1 from './f1.mjs';
import { nba, propsModelo } from './nba.mjs';
import * as resultado from './resultado.mjs';

// las cuotas se hacen con las funciones de verdad de sync.mjs
const source = readFileSync(new URL('./sync.mjs', import.meta.url), 'utf8').replace(/^import .*$/gm, '').replace(/^main\(\)\.catch.*$/m, '');
const { sube, american, fromProbs, twoWay, mercadosFutbol, mercadosSerie } = vm.runInNewContext(`${source}\n({ sube, american, fromProbs, twoWay, mercadosFutbol, mercadosSerie })`,
  { ...resultado, sinGananciaSegura, process: { env: {} }, console, URL, Intl, setTimeout });
let semilla = 7; const azar = () => { semilla = (semilla * 48271) % 2147483647; return semilla / 2147483647; };
const entre = (a, b) => a + (b - a) * azar(), elige = (xs) => xs[Math.floor(azar() * xs.length)];
const TOPE = 1 / CASA + 1e-6;
const fila = (sport, o, odds_mk, mas = {}) => ({ id: 'x', status: 'scheduled', sport, odds_1: sube(o[0]), odds_x: sube(o[1]), odds_2: sube(o[2]), odds_mk, ...mas });
const todas = (r) => [r.odds_1, r.odds_x, r.odds_2, ...Object.values(r.odds_mk || {})];

// arregla una tanda de partidos y comprueba lo que tiene que cumplir cada uno. Devuelve cuantos tenian ganancia segura antes
function tanda(filas, bajadaMaxima = 0.06) {
  let antes = 0;
  for (const r of JSON.parse(JSON.stringify(filas))) {                                // las de sync.mjs vienen de otro contexto (vm)
    const copia = structuredClone(r), n = sinGananciaSegura(r), que = JSON.stringify(r);
    assert.deepEqual(r, copia, 'no toca la fila que recibe');
    if (maximoSeguro(r) > 1 + 1e-9) antes++;
    assert.ok(maximoSeguro(n) <= TOPE, `${maximoSeguro(n)} ${que}`);
    assert.deepEqual(Object.keys(n.odds_mk || {}), Object.keys(r.odds_mk || {}), 'no se pierde ningún mercado');
    const a = todas(r), b = todas(n);
    b.forEach((o, i) => {
      if (a[i] == null) return assert.equal(o, a[i]);
      assert.ok(o <= a[i] && o >= 1.01 && Math.abs(o * 100 - Math.round(o * 100)) < 1e-6, `${a[i]} -> ${o}`);
      assert.ok(o >= a[i] * (1 - bajadaMaxima) - 0.02, `baja demasiado: ${a[i]} -> ${o} ${que}`);
    });
    assert.deepEqual(sinGananciaSegura(n), n, 'repetirlo no cambia nada');
  }
  return antes;
}
// DraftKings: cuotas de verdad con su margen (de un 2 a un 7 %) en formato americano
const americana = (o) => { const x = o >= 2 ? Math.round((o - 1) * 100) : -Math.round(100 / (o - 1)); return american(String(x)); };
const casa = (ps) => { const m = entre(1.02, 1.07); return ps.map((p) => americana(Math.max(1.02, 1 / (p * m)))); };

test('un mercado: la suma llega al mínimo y lo que ya estaba bien no se toca', () => {
  assert.deepEqual(ajusta([1.9, 1.9]), [1.9, 1.9]);
  assert.deepEqual(ajusta([2.02, 2.02]), [1.99, 1.99]);
  const s = ajusta([1.08, 26.25]); assert.ok(1 / s[0] + 1 / s[1] >= CASA && s[0] > 1, String(s));
});

test('lo que se puede asegurar: casos con la cuenta hecha a mano', () => {
  const v = (p) => Math.round(asegurado(p).v * 1e6) / 1e6;
  assert.equal(v([[2, 0], [0, 2]]), 1);
  assert.equal(v([[2.1, 0], [0, 2.1]]), 1.05);
  assert.equal(v([[2, 0, 0], [0, 3, 0]]), 0);                                      // un resultado sin cubrir
  assert.equal(v([[2, 0, 1], [0, 2, 1]]), 1);                                      // justo en la línea: se devuelve
  assert.equal(v([[3, 0, 0], [0, 3, 0], [0, 0, 3], [0, 1.6, 1.6]]), 1.043478);     // 1 y "no 1": 1 / (1/3 + 1/1,6)
  for (let t = 0; t < 300; t++) {
    const m = 2 + Math.floor(azar() * 5), n = 2 + Math.floor(azar() * 8);
    const pagos = Array.from({ length: m }, () => { const o = entre(1.1, 6); return Array.from({ length: n }, () => (azar() < 0.5 ? o : 0)); });
    const { v: x, mezcla } = asegurado(pagos), peor = (q) => Math.min(...pagos[0].map((_, w) => pagos.reduce((s, f, i) => s + q[i] * f[w], 0)));
    if (x) { assert.ok(Math.abs(peor(mezcla) - x) < 1e-6 && Math.abs(mezcla.reduce((s, q) => s + q, 0) - 1) < 1e-9); }
    for (let k = 0; k < 40; k++) { const q = pagos.map(() => -Math.log(azar())), s = q.reduce((c, d) => c + d, 0); assert.ok(peor(q.map((d) => d / s)) <= x + 1e-9); }
  }
});

test('mercados cruzados: ganador y hándicap, goles y ambos marcan', () => {
  // cada mercado por separado está bien, pero gana el local + visitante con +1,5 cubre todos los resultados
  const r = { status: 'scheduled', sport: 'b', odds_1: 1.9, odds_x: null, odds_2: 2.0, odds_mk: { 'SP1-1.5': 1.7, 'SP2+1.5': 2.3 } };
  assert.ok(maximoSeguro(r) > 1.03); assert.equal(tanda([r], 0.1), 1);
  const g = { status: 'scheduled', sport: 'f', odds_1: 2.5, odds_x: 3.2, odds_2: 2.8, odds_mk: { 'O1.5': 1.5, 'U1.5': 2.5, GG: 1.4, NG: 3.2 } };
  assert.ok(maximoSeguro(g) > 1); assert.equal(tanda([g], 0.15), 1);
});

test('fútbol: DraftKings y modelo, con goles y ambos marcan', () => {
  const filas = Array.from({ length: 400 }, () => {
    const p1 = entre(0.06, 0.8), x = entre(0.1, 0.3) * (1 - p1 * 0.5), ps = [p1, x, 1 - p1 - x], real = azar() < 0.6;
    if (ps[2] < 0.03) ps[2] = 0.03;
    const o = real ? casa(ps) : fromProbs(ps), po = entre(0.35, 0.65), t = casa([po, 1 - po]);
    return fila('f', o, mercadosFutbol(o, real && azar() < 0.8 ? { linea: elige([2.5, 3.5]), over: t[0], under: t[1] } : null, real));
  });
  assert.ok(tanda(filas) > 0, 'la prueba tiene que incluir partidos que antes fallaban');
});

test('series: ganador, resultado exacto, hándicap, mapas', () => {
  const filas = Array.from({ length: 300 }, () => { const p = entre(0.01, 0.99), bo = elige([1, 3, 5]); return fila('v', fromProbs([p, null, 1 - p]), mercadosSerie(p, bo), { bo }); });
  assert.ok(tanda(filas, 0.1) > 0);
});

test('UFC: un favorito muy claro ya no se cubre con el otro lado', () => {
  const r = fila('u', twoWay(0.95, 0.05), undefined);
  assert.ok(maximoSeguro(r) > 1.02);
  tanda([r, ...Array.from({ length: 200 }, () => fila('u', twoWay(entre(0.05, 0.95), entre(0.05, 0.95)), undefined))]);
});

test('NBA: la fila entera, con hándicap, total y jugadores', async () => {
  const antes = [], ln = (x) => (x > 0 ? '+' : '') + x;
  for (let i = 0; i < 60; i++) {
    const am = (p) => { const [a, b] = [p, 1 - p].map((q) => 1 / (q * entre(1.02, 1.05))); return [a, b].map((o) => (o >= 2 ? '+' + Math.round((o - 1) * 100) : String(-Math.round(100 / (o - 1))))); };
    const p = entre(0.1, 0.9), ml = am(p), sp = am(entre(0.45, 0.55)), to = am(entre(0.45, 0.55)), l = (p > 0.5 ? -1 : 1) * elige([1, 1.5, 2.5, 5, 7.5]), t = elige([220, 224.5, 231.5]), q = (o, line) => ({ close: { odds: o, line } });
    const equipo = (homeAway, id) => ({ homeAway, team: { id, displayName: id }, records: [] });
    const [r] = await nba({ now: Date.parse('2026-12-22T00:00:00Z'), sube, american, fromProbs, tvEspn: () => [], getJson: async () => null }, [{ id: '1', competitions: [{ date: '2026-12-22T20:00:00Z', status: { type: { name: 'STATUS_SCHEDULED', state: 'pre', completed: false } },
      competitors: [equipo('home', '10'), equipo('away', '11')], odds: [{ moneyline: { home: q(ml[0]), away: q(ml[1]) }, pointSpread: { home: q(sp[0], ln(l)), away: q(sp[1], ln(-l)) }, total: { over: q(to[0], 'o' + t), under: q(to[1], 'u' + t) } }] }] }]);
    assert.equal(Object.keys(r.odds_mk).length, 4);
    const ficha = (id) => { const P = entre(5, 30), R = entre(2, 10), A = entre(2, 9); return { [id]: ['N', 30, [P, R, A, P / entre(4.5, 9), P + R + A], [5, 2, 2, 1, 7]] }; };
    Object.assign(r.odds_mk, propsModelo({ 10: ficha('7'), 11: ficha('8') }, '10', '11', { sube, fromProbs }).mk);
    antes.push(r);
  }
  assert.ok(tanda(antes, 0.12) > 0);
});

test('F1: ninguna cuota por encima de la justa', () => {
  for (let i = 0; i < 4000; i++) {
    const p = entre(0.02, 0.98), o = [p, 1 - p].map((q) => f1.cuota(q, { sube, min: 0.02, maxP: 0.98, tope: 40 }));
    if (o[0] && o[1]) assert.ok(1 / o[0] + 1 / o[1] >= 1.0049, `${p}: ${o}`);
    const q = entre(0.004, 0.97), c = f1.cuota(q, { sube }); assert.ok(c > 1 && c * q <= 1 / CASA + 1e-9, `${q}: ${c}`);
  }
  assert.equal(justa(0.5), 1.99);
});

test('lo demás no cambia: en juego, acabados y códigos que no conoce', () => {
  for (const r of [{ status: 'live', sport: 'f', odds_1: 9, odds_x: 9, odds_2: 9 }, { status: 'final', sport: 'u', winner: '1' }]) assert.deepEqual(sinGananciaSegura(r), r);
  const carrera = { status: 'scheduled', sport: 'r', odds_1: null, odds_x: null, odds_2: null, odds_mk: { 'FW:norris': 3.1 } };
  assert.deepEqual(sinGananciaSegura(carrera), carrera);
  // un jugador con más de 20,5 puntos y menos de 30,5 en total: con 15 puntos y 20 rebotes fallan las dos, no hay nada que bajar
  const jugador = { status: 'scheduled', sport: 'b', odds_1: null, odds_x: null, odds_2: null, odds_mk: { 'J1:7:PO20.5': 2.4, 'J1:7:XU30.5': 2.4 } };
  assert.deepEqual(sinGananciaSegura(jugador), jugador);
  const suelto = { status: 'scheduled', sport: 'r', odds_1: 1.03, odds_x: null, odds_2: null, odds_mk: null };
  assert.deepEqual(sinGananciaSegura(suelto), suelto);                              // con un solo lado no hay nada que cubrir
  // si algo falla al comprobar, el partido va sin cuotas nuevas y la pasada sigue
  const { segura } = vm.runInNewContext(`${source}\n({ segura })`, { ...resultado, process: { env: {} }, console: { log() {} }, sinGananciaSegura() { throw new Error('mal') } });
  assert.deepEqual({ ...segura({ id: 'x', status: 'scheduled', odds_1: 2, odds_2: 3 }) }, { id: 'x', status: 'scheduled', odds_1: null, odds_x: null, odds_2: null, odds_mk: null });
});
