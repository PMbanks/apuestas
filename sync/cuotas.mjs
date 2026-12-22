// Ninguna combinacion de apuestas de un partido da ganancia segura (PM, 22-12).
// QUE PASABA: el margen de la casa (6 % en el modelo, un 4 o 5 % en DraftKings) se quedaba en nada, o por debajo, al sumar el +5 %
// (sube, en sync.mjs) y con los minimos y redondeos: en algunos partidos apostar a todos los lados ganaba siempre un poco.
// QUE HACE: sinGananciaSegura(fila) mira las cuotas justo antes de guardarlas y baja solo las que hagan falta.
//   1. Cada mercado por separado (1 X 2, mas y menos de una linea, ambos marcan...): la suma de 1 / cuota llega como poco a CASA.
//   2. Todas las cuotas del partido a la vez, entre mercados distintos: lo mas que se puede asegurar repartiendo el dinero entre
//      ellas, sea cual sea el resultado (un juego de suma cero, asegurado()), no pasa de 1 / CASA.
// La F1 tiene un codigo por piloto y sale de una sola simulacion: basta con que ninguna cuota pase de la justa (justa(), en f1.mjs).
// Las apuestas ya hechas guardan su cuota y no cambian. La cuota mejorada y la apuesta del dia suben despues: van en db/103.
export const CASA = 1.005;
const MIN = 1.01, EPS = 1e-9;
const abajo = (x) => Math.floor(x * 100 + 1e-6) / 100;
export const justa = (p) => Math.max(MIN, abajo(1 / (p * CASA)));

// ---------- 1. un mercado: las cuotas de todos sus lados ----------
export function ajusta(cuotas) {
  const suma = (xs) => xs.reduce((t, o) => t + 1 / o, 0);
  if (suma(cuotas) >= CASA) return cuotas;
  let k = suma(cuotas) / CASA, out = cuotas;
  do { out = cuotas.map((o) => Math.min(o, Math.max(MIN, abajo(o * k)))); k *= 0.999; } while (suma(out) < CASA);
  return out;
}

// ---------- 2. lo que se puede asegurar con varias apuestas ----------
// pagos[i][w]: lo que devuelve 1 moneda en la apuesta i si sale w (la cuota, 1 si se anula, 0 si falla). Devuelve { v, mezcla }: la
// parte del dinero que vuelve pase lo que pase con el mejor reparto, y ese reparto. v > 1 es ganancia segura. Simplex con la regla de
// Bland: max suma(y) con pagos * y <= 1, y v = 1 / suma(y). Un resultado que no cubre ninguna apuesta hace v = 0.
export function asegurado(pagos) {
  const m = pagos.length, vistos = new Set(), cols = [];
  for (let w = 0; w < (pagos[0]?.length || 0); w++) {
    const col = pagos.map((f) => f[w]), k = col.join();
    if (!vistos.has(k)) { vistos.add(k); cols.push(col); }
  }
  const nada = { v: 0, mezcla: new Array(m).fill(0) };
  if (!cols.length || cols.some((c) => c.every((x) => x <= 0))) return nada;
  const n = cols.length, T = pagos.map((_, i) => [...cols.map((c) => c[i]), ...pagos.map((__, j) => (i === j ? 1 : 0)), 1]);
  const z = [...cols.map(() => -1), ...new Array(m + 1).fill(0)], base = pagos.map((_, i) => n + i);
  for (let paso = 0; ; paso++) {
    const e = z.findIndex((x, j) => j < n + m && x < -EPS);
    if (e < 0) break;
    let s = -1;
    for (let i = 0; i < m; i++) {
      if (T[i][e] <= EPS) continue;
      const d = s < 0 ? -1 : T[i][n + m] / T[i][e] - T[s][n + m] / T[s][e];
      if (d < -1e-12 || (Math.abs(d) <= 1e-12 && base[i] < base[s])) s = i;
    }
    if (s < 0 || paso > 5000) throw new Error('cuotas: no se puede comprobar el partido');
    const p = T[s][e]; T[s] = T[s].map((x) => x / p); base[s] = e;
    for (const f of [...T.filter((_, i) => i !== s), z]) { const q = f[e]; if (q) for (let j = 0; j < f.length; j++) f[j] -= q * T[s][j]; }
  }
  const total = z[n + m];
  return { v: 1 / total, mezcla: pagos.map((_, i) => Math.max(0, z[n + i]) / total) };
}

// ---------- que paga cada codigo en cada resultado: true gana, false pierde, null se anula (como mk_resultado en la base) ----------
const linea = (s) => parseFloat(s);
function futbol(cods) {
  const res = [];
  for (let h = 0; h <= 8; h++) for (let a = 0; a <= 8; a++) res.push([h, a]);
  const gana = (c, [h, a]) => (c === '1' ? h > a : c === 'X' ? h === a : c === '2' ? h < a : c === 'GG' ? h > 0 && a > 0 : c === 'NG' ? !(h > 0 && a > 0)
    : (c[0] === 'O') === (h + a > linea(c.slice(1))));
  return [{ cods, res, gana }];
}
function series(cods, bo) {
  const need = (bo + 1) / 2, res = [];
  const sigue = (w, x, y) => { if (x === need || y === need) res.push({ w, x, y }); else { sigue([...w, '1'], x + 1, y); sigue([...w, '2'], x, y + 1); } };
  sigue([], 0, 0);
  const gana = (c, { w, x, y }) => {
    if (c === '1' || c === '2') return (c === '1') === (x > y);
    if (c[0] === 'S') return c === `S${x}-${y}`;
    if (c[0] === 'H') return (c[1] === '1' ? x - y : y - x) + linea(c.slice(3)) > 0;
    if (c[0] === 'M') return (c[1] === 'O') === (x + y > linea(c.slice(2)));
    const k = +c[1]; return k > w.length ? null : w[k - 1] === c[3];
  };
  return [{ cods, res, gana }];
}
const alrededor = (ls) => ls.flatMap((l) => [Math.ceil(l) - 1, Math.floor(l), Math.floor(l) + 1]);
function baloncesto(cods) {
  const grupos = [], dif = cods.filter((c) => /^([12]$|SP)/.test(c)), tot = cods.filter((c) => /^T[OU]/.test(c));
  // la diferencia (positiva: gana el local), el total y cada jugador se miran por separado
  if (dif.length) grupos.push({ cods: dif, res: [...new Set([-60, -1, 1, 60, ...alrededor(dif.filter((c) => c[0] === 'S').map((c) => (c[2] === '1' ? -1 : 1) * linea(c.slice(3))))])].filter((d) => d),
    gana: (c, d) => { if (c === '1' || c === '2') return (c === '1') === (d > 0); const x = (c[2] === '1' ? d : -d) + linea(c.slice(3)); return x === 0 ? null : x > 0; } });
  const encima = (c, x, l) => (x === l ? null : (c === 'O') === (x > l));
  if (tot.length) grupos.push({ cods: tot, res: [0, 999, ...alrededor(tot.map((c) => linea(c.slice(2))))], gana: (c, t) => encima(c[1], t, linea(c.slice(2))) });
  const jug = new Map();
  for (const c of cods.filter((x) => x[0] === 'J')) { const k = c.split(':').slice(0, 2).join(':'); jug.set(k, [...(jug.get(k) || []), c]); }
  for (const cs of jug.values()) {
    const de = (s) => [...new Set([0, 99, ...alrededor(cs.filter((c) => c.split(':')[2][0] === s).map((c) => linea(c.split(':')[2].slice(2))))])].filter((x) => x >= 0), res = [];
    for (const P of new Set([...de('P'), ...de('X'), ...de('T').map((t) => 3 * t)])) for (const R of de('R')) for (const A of de('A')) for (const T of de('T')) if (P >= 3 * T) res.push({ P, R, A, T, X: P + R + A });
    grupos.push({ cods: cs, res, gana: (c, r) => { const q = c.split(':')[2]; return encima(q[1], r[q[0]], linea(q.slice(2))); } });
  }
  return grupos;
}
const grupos = (r, cods) => (r.sport === 'f' ? futbol(cods) : r.sport === 'b' ? baloncesto(cods)
  : (r.sport === 'v' || r.sport === 'c') && [3, 5].includes(r.bo) ? series(cods, r.bo)
    : [{ cods, res: cods.includes('X') ? ['1', 'X', '2'] : ['1', '2'], gana: (c, x) => c === x }]);

const COD = { f: /^([OU]\d\.5|GG|NG)$/, b: /^(SP[12][+-]\d+(\.5)?|T[OU]\d+(\.5)?|J[12]:\d+:[PRATX][OU]\d+\.5)$/, v: /^(S\d-\d|H[12]\+\d\.5|M[OU]\d\.5|W\d-[12])$/ };
COD.c = COD.v;
// los lados de un mismo mercado comparten nombre
const mercado = (c) => (/^[1X2]$/.test(c) ? '1X2' : /^[GN]G$/.test(c) ? 'GG' : /^SP/.test(c) ? 'SP' + (c[2] === '1' ? -1 : 1) * linea(c.slice(3)) : /^S\d/.test(c) ? 'S'
  : c[0] === 'H' ? c : c[0] === 'W' ? c.slice(0, 2) : c.replace(/^(J[12]:\d+:[PRATX]|[TM])?[OU]/, '$1*'));

// lo mas que se puede asegurar en un partido con sus cuotas, sin tocar nada (para las pruebas y para revisar lo publicado)
export function maximoSeguro(r) {
  const o = cuotasDe(r), cods = Object.keys(o);
  return cods.length ? Math.max(...grupos(r, cods).map((g) => asegurado(pagos(g, o)).v)) : 0;
}
const cuotasDe = (r) => Object.fromEntries([...[['1', r.odds_1], ['X', r.odds_x], ['2', r.odds_2]], ...Object.entries(r.odds_mk || {}).filter(([c]) => COD[r.sport]?.test(c))].filter(([, o]) => o > 1));
const pagos = (g, o) => g.cods.map((c) => g.res.map((w) => { const x = g.gana(c, w); return x === null ? 1 : x ? o[c] : 0; }));

export function sinGananciaSegura(r) {
  if (r.status !== 'scheduled') return r;
  const o = cuotasDe(r), porMercado = new Map(), quita = new Set();
  for (const c of Object.keys(o)) { const k = mercado(c); porMercado.set(k, [...(porMercado.get(k) || []), c]); }
  for (const cs of porMercado.values()) {
    // un lado suelto (los demas no tienen cuota) no cubre todos los resultados: ahi manda el paso 2
    if (cs.length > 1) ajusta(cs.map((c) => o[c])).forEach((x, i) => { o[cs[i]] = x; });
  }
  for (const g of grupos(r, Object.keys(o))) {
    for (let i = 0; ; i++) {
      const { v, mezcla } = asegurado(pagos(g, o));
      if (v <= 1 / CASA + 1e-7) break;
      if (i >= 60) { g.cods.filter((c) => !/^[1X2]$/.test(c)).forEach((c) => { quita.add(c); delete o[c]; }); break; }   // no deberia pasar: solo queda el 1 X 2, ya ajustado
      g.cods.forEach((c, j) => { if (mezcla[j] > EPS) o[c] = Math.max(MIN, Math.min(o[c] - 0.01, abajo(o[c] / (v * CASA)))); });
    }
  }
  const mk = r.odds_mk && Object.fromEntries(Object.entries(r.odds_mk).filter(([c]) => !quita.has(c)).map(([c, x]) => [c, o[c] ?? x]));
  return { ...r, odds_1: o['1'] ?? r.odds_1, odds_x: o.X ?? r.odds_x, odds_2: o['2'] ?? r.odds_2, odds_mk: mk };
}
