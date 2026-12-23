// node sync/vencidos-prueba.mjs            (con VIVO=1 pregunta ademas a ESPN de verdad: que la cartelera de la UFC se pueda pedir por numero)
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';
import { nba } from './nba.mjs';
import { cierraRapido } from './cierre-rapido.mjs';
import * as resultado from './resultado.mjs';
import { sinGananciaSegura } from './cuotas.mjs';

const source = readFileSync(new URL('./sync.mjs', import.meta.url), 'utf8')
  .replace(/^import .*$/gm, '').replace(/^main\(\)\.catch.*$/m, '');
const now = '2026-12-22T20:00:00Z';
const old = '2026-12-19T20:00:00Z';
const future = '2026-12-23T20:00:00Z';
const moved = '2026-12-20T20:00:00Z';
const match = (id, sport, league) => ({ id, sport, league, league_name: league, starts_at: old, updated_at: old });
const basketball = match('espn:nba:1', 'b', 'nba');
const football = match('espn:esp.1:1', 'f', 'esp.1');
const esports = match('ps:csgo:1', 'c', 'csgo');
const ufc = { ...match('espn:ufc:1', 'u', 'ufc'), espn_event: '100' };
const nbaBoard = '/basketball/nba/scoreboard?dates=20261219&limit=100';
const nbaSummary = '/basketball/nba/summary?event=1';
const footballBoard = '/soccer/esp.1/scoreboard?dates=202612&limit=1000';
const footballSummary = '/soccer/esp.1/summary?event=1';
const ufcBoard = '/mma/ufc/scoreboard?dates=20261218-20261220&limit=200';
const ufcCartelera = '/mma/ufc/scoreboard/100';               // summary?event= no existe para la UFC: ESPN responde 404 siempre
const pandaMatch = '/matches/1';
const emptyBoard = { events: [] };
const otherMatch = { events: [{ id: '2' }] };
const scheduled = { name: 'STATUS_SCHEDULED', state: 'pre', completed: false };
const postponed = { name: 'STATUS_POSTPONED', state: 'pre', completed: false };
const final = { name: 'STATUS_FINAL', state: 'post', completed: true };
const live = { name: 'STATUS_IN_PROGRESS', state: 'in', completed: false };
const espn = (type, date = old, scores = []) => ({ id: '1', date, status: { type }, competitors: ['home', 'away'].map((homeAway, i) => ({
  homeAway, score: scores[i], team: { id: String(10 + i), displayName: `Equipo ${i}` },
})) });
const summary = (competition) => ({ header: { competitions: [competition] } });
const panda = (status, extra) => ({
  id: 1, status, begin_at: old, scheduled_at: old, winner_id: null, end_at: null,
  opponents: [{ opponent: { id: 10, name: 'A' } }, { opponent: { id: 11, name: 'B' } }], ...extra,
});

async function run(pending, answers) {
  const requests = new Set(), unexpected = [], pushes = [];
  class FixedDate extends Date { static now() { return Date.parse(now); } }
  const context = {
    Date: FixedDate, nba, ...resultado, sinGananciaSegura, console: { log() {} }, setTimeout: (callback) => callback(),
    process: { env: { SUPABASE_URL: 'https://db.test', SUPABASE_ANON_KEY: 'mock', SYNC_SECRET: 'mock', PANDASCORE_KEY: 'mock' } },
    fetch: async (target, options) => {
      const url = new URL(target);
      if (url.hostname === 'db.test' && url.pathname.endsWith('/sync_vencidos')) return Response.json([pending]);
      if (url.hostname === 'db.test' && url.pathname.endsWith('/sync_push')) {
        pushes.push(...JSON.parse(options.body).p_rows);
        return Response.json(pushes.length);
      }
      const path = url.pathname.replace('/apis/site/v2/sports', '') + url.search;
      requests.add(path);
      if (!Object.hasOwn(answers, path)) {
        unexpected.push(target);
        throw new Error('Solicitud sin simular');
      }
      const answer = answers[path];
      if (answer instanceof Error) throw answer;
      return typeof answer === 'number' ? new Response(null, { status: answer }) : Response.json(answer);
    },
  };
  const reviewed = await vm.runInNewContext(`${source}\nrevisaVencidos({ getJson, american, sube, fromProbs, tvEspn, now: NOW })`, context);
  assert.deepEqual(unexpected, []);
  assert.deepEqual(requests, new Set(Object.keys(answers)));
  return { reviewed: JSON.parse(JSON.stringify(reviewed)), pushes };
}

const nbaResult = {
  [nbaBoard]: otherMatch, [nbaSummary]: summary(espn(final, moved, ['111', '107'])),
  '/basketball/nba/teams/10/roster': {}, '/basketball/nba/teams/11/roster': {},
};
const sinHoja = (type, scores, date = old) => ({
  [nbaBoard]: { events: [{ id: '1', competitions: [espn(type, date, scores)] }] },
  '/basketball/nba/teams/10/roster': {}, '/basketball/nba/teams/11/roster': {},
});
const ufcStatus = '/v2/sports/mma/leagues/ufc/events/100/competitions/1/status';
const ufcSinGanador = { events: [{ id: '100', competitions: [{ id: '1', date: old, status: { type: final }, competitors: ['10', '11'].map((id) => (
  { winner: false, athlete: { id, displayName: id } })) }] }] };
// scoreboard/<evento> devuelve el evento tal cual, con todos sus combates y sin header (comprobado con ESPN el 22-12)
const otroCombate = { id: '2', date: moved, status: { type: final }, competitors: [
  { winner: false, athlete: { id: '12', displayName: 'C' } }, { winner: true, athlete: { id: '13', displayName: 'D' } }] };
const ufcResult = { id: '100', name: 'UFC', competitions: [otroCombate, {
  id: '1', date: moved, status: { type: final }, competitors: [
    { winner: true, athlete: { id: '10', displayName: 'A' } },
    { winner: false, athlete: { id: '11', displayName: 'B' } },
  ],
}] };
const cases = [
  ['marcador vacío, ficha no disponible', basketball, { [nbaBoard]: emptyBoard, [nbaSummary]: 503 }, 'open'],
  ['marcador fallido', basketball, { [nbaBoard]: 503 }, 'open'],
  ['falta del marcador, ficha con error de conexión', basketball, { [nbaBoard]: otherMatch, [nbaSummary]: new Error('sin conexión') }, 'open'],
  ['falta del marcador, ficha con otro ID', basketball, { [nbaBoard]: otherMatch, [nbaSummary]: summary({ ...espn(scheduled), id: '2' }) }, 'open'],
  ['falta del marcador, ficha 404', basketball, { [nbaBoard]: otherMatch, [nbaSummary]: 404 }, 'open'],
  ['marcador vacío, ficha vacía', basketball, { [nbaBoard]: emptyBoard, [nbaSummary]: { header: { competitions: [] } } }, 'open'],
  ['marcador vacío, sigue sin jugarse', basketball, { [nbaBoard]: emptyBoard, [nbaSummary]: summary(espn(scheduled)) }, 'reviewed'],
  ['marcador vacío, pendiente en una ficha sin equipos', basketball, { [nbaBoard]: emptyBoard, [nbaSummary]: summary({ id: '1', date: old, status: { type: scheduled } }) }, 'open'],
  ['aplazado ESPN sin fecha nueva', basketball, { [nbaBoard]: emptyBoard, [nbaSummary]: summary(espn(postponed)) }, 'open'],
  ['aplazado en el marcador, pendiente en la ficha', basketball, { [nbaBoard]: { events: [{ id: '1', competitions: [espn(postponed)] }] }, [nbaSummary]: summary(espn(scheduled)) }, 'open'],
  ['aplazado ESPN dado por completado', football, { [footballBoard]: emptyBoard, [footballSummary]: summary(espn({ ...postponed, state: 'post', completed: true }, old, ['0', '0'])) }, 'open'],
  ['retrasado ESPN', basketball, { [nbaBoard]: { events: [{ id: '1', competitions: [espn({ name: 'STATUS_DELAYED', state: 'pre', completed: false })] }] } }, 'open'],
  ['anulado ESPN', football, { [footballBoard]: { events: [{ id: '1', competitions: [espn({ name: 'STATUS_CANCELED', state: 'post', completed: false })] }] } }, 'canceled', old],
  ['final NBA con la ficha caída', basketball, { ...sinHoja(final, ['111', '107']), [nbaSummary]: 503 }, 'final', old, '1'],
  ['final NBA con un marcador nulo', basketball, { [nbaBoard]: { events: [{ id: '1', competitions: [espn(final, old, ['111', null])] }] } }, 'open'],
  ['final de fútbol con el marcador a medias', football, { [footballBoard]: { events: [{ id: '1', competitions: [espn(final, old, ['2'])] }] } }, 'open'],
  ['marcador vacío, en directo', basketball, { [nbaBoard]: emptyBoard, [nbaSummary]: summary(espn(live)) }, 'open'],
  ['marcador vacío, final sin marcador', basketball, { [nbaBoard]: emptyBoard, [nbaSummary]: summary(espn(final)) }, 'open'],
  ['final NBA en otra fecha', basketball, nbaResult, 'final', moved, '1'],
  ['marcador con partido pendiente y ficha 404, fuentes en conflicto', basketball, { [nbaBoard]: { events: [{ id: '1', competitions: [espn(scheduled)] }] }, [nbaSummary]: 404 }, 'open'],
  ['aplazado ESPN con fecha futura', basketball, { [nbaBoard]: emptyBoard, [nbaSummary]: summary(espn(postponed, future)) }, 'scheduled', future],
  ['final de fútbol desde la ficha', football, { [footballBoard]: emptyBoard, [footballSummary]: summary(espn(final, moved, ['1', '3'])) }, 'final', moved, '2'],
  ['fútbol listado como pendiente, ficha con fecha futura', football, { [footballBoard]: { events: [{ id: '1', competitions: [espn(scheduled)] }] }, [footballSummary]: summary(espn(scheduled, future)) }, 'scheduled', future],
  ['combate recuperado desde su cartelera', ufc, { [ufcBoard]: emptyBoard, [ufcCartelera]: ufcResult }, 'final', moved, '1'],
  ['combate pendiente en el marcador, final en su cartelera', ufc, { [ufcBoard]: { events: [{ id: '100', competitions: [{ ...ufcResult.competitions[1], date: old, status: { type: scheduled }, competitors: ufcResult.competitions[1].competitors.map((x) => ({ ...x, winner: false })) }] }] }, [ufcCartelera]: ufcResult }, 'final', moved, '1'],
  ['combate retirado de su cartelera', ufc, { [ufcBoard]: emptyBoard, [ufcCartelera]: { ...ufcResult, competitions: [otroCombate] } }, 'open'],
  ['cartelera UFC con otro número', ufc, { [ufcBoard]: emptyBoard, [ufcCartelera]: { ...ufcResult, id: '101' } }, 'open'],
  ['combate sin el número de su cartelera', { ...ufc, espn_event: null }, { [ufcBoard]: emptyBoard }, 'open'],
  ['cartelera UFC desaparecida, paradero del combate incierto', ufc, { [ufcBoard]: emptyBoard, [ufcCartelera]: 404 }, 'open'],
  ['combate con empate confirmado', ufc, { [ufcBoard]: ufcSinGanador, [ufcStatus]: { result: { name: 'draw' } } }, 'canceled', old],
  ['combate sin resultado confirmado', ufc, { [ufcBoard]: ufcSinGanador, [ufcStatus]: { result: { name: 'no-contest' } } }, 'canceled', old],
  ['combate acabado, ganador sin publicar', ufc, { [ufcBoard]: ufcSinGanador, [ufcStatus]: {} }, 'open'],
  ['combate acabado sin ganador, ficha caída', ufc, { [ufcBoard]: ufcSinGanador, [ufcStatus]: 503 }, 'open'],
  ['ficha PandaScore 404', esports, { [pandaMatch]: 404 }, 'open'],
  ['ficha PandaScore vacía', esports, { [pandaMatch]: [] }, 'open'],
  ['ficha PandaScore sin contenido', esports, { [pandaMatch]: 204 }, 'open'],
  ['aplazado PandaScore sin fecha', esports, { [pandaMatch]: panda('postponed', { begin_at: null, scheduled_at: null }) }, 'open'],
  ['aplazado PandaScore a la misma hora', esports, { [pandaMatch]: panda('postponed') }, 'open'],
  ['empate PandaScore', esports, { [pandaMatch]: panda('finished', { draw: true, end_at: now }) }, 'canceled', old],
  ['acabado PandaScore sin ganador ni empate', esports, { [pandaMatch]: panda('finished', { end_at: now }) }, 'open'],
  ['acabado PandaScore sin marcador', esports, { [pandaMatch]: panda('finished', { winner_id: 10, end_at: now }) }, 'open'],
  ['ficha PandaScore fallida', esports, { [pandaMatch]: 429 }, 'open'],
  ['ficha PandaScore ambigua', esports, { [pandaMatch]: {} }, 'open'],
  ['PandaScore aún sin jugar', esports, { [pandaMatch]: panda('not_started') }, 'reviewed'],
  ['PandaScore con un rival vacío', esports, { [pandaMatch]: panda('not_started', { opponents: [null, null] }) }, 'open'],
  ['PandaScore en directo', esports, { [pandaMatch]: panda('running') }, 'open'],
  ['aplazado PandaScore con nueva fecha', esports, { [pandaMatch]: panda('postponed', { scheduled_at: future }) }, 'scheduled', future],
  ['aplazado PandaScore con indicios de resultado', esports, { [pandaMatch]: panda('postponed', { results: [{ team_id: 10, score: 2 }] }) }, 'open'],
  ['final PandaScore', esports, { [pandaMatch]: panda('finished', { winner_id: 10, end_at: now, results: [{ team_id: 10, score: 2 }, { team_id: 11, score: 1 }] }) }, 'final', old, '1'],
];

for (const [name, pending, answers, outcome, date, winner] of cases) {
  test(name, async () => {
    const { reviewed, pushes } = await run(pending, answers);
    const { id, starts_at, updated_at } = pending;
    assert.deepEqual(reviewed, outcome === 'reviewed' ? [{ id, starts_at, updated_at }] : []);
    if (!date) return assert.deepEqual(pushes, []);
    assert.deepEqual(pushes.map((row) => [row.id, row.status, Date.parse(row.starts_at), row.winner]),
      [[id, outcome, Date.parse(date), winner ?? null]]);
  });
}

// ---------- la pasada normal ----------
const enPasada = { ...resultado, nba, process: { env: {} }, console, fetch: async (url) => (String(url).includes('/competitions/1/status')
  ? Response.json({ result: { name: 'draw' } }) : new Response(null, { status: 404 })), setTimeout: (callback) => callback() };
const { filaFutbol, filasUfc, filaEsports } = vm.runInNewContext(`${source}\n({ filaFutbol, filasUfc, filaEsports })`, enPasada);
const estado = (name, state, completed = false) => ({ name, state, completed });
const futbol = (type, scores) => { const r = filaFutbol('esp.1', 'LaLiga', null, { id: '1', competitions: [espn(type, old, scores)] }); return [r.status, r.score, r.winner]; };

test('fútbol: un aplazamiento o un marcador a medias no cierran el partido', () => {
  assert.deepEqual(futbol(estado('STATUS_POSTPONED', 'post'), ['0', '0']), ['scheduled', null, null]);
  assert.deepEqual(futbol(estado('STATUS_POSTPONED', 'post'), ['1', '0']), ['live', '1:0', null]);
  assert.deepEqual(futbol(estado('STATUS_CANCELED', 'post'), ['0', '0']), ['canceled', null, null]);
  for (const visitante of [undefined, null, '', '-', 'x']) assert.deepEqual(futbol(final, ['2', visitante]), ['live', '2:0', null]);
  assert.deepEqual(futbol(final, ['2', '0']), ['final', '2:0', '1']);
  assert.deepEqual(futbol(final, [1, 1]), ['final', '1:1', 'X']);
});

test('UFC: solo se devuelve con el empate confirmado', async () => {
  const pelea = (id, type, ganan) => ({ id: '100', competitions: [{ id, date: old, status: { type }, competitors: ganan.map((winner, i) => (
    { order: i, winner, athlete: { id: String(i), displayName: String(i) } })) }] });
  const de = async (...x) => { const [r] = await filasUfc([pelea(...x)]); return [r.status, r.winner]; };
  assert.deepEqual(await de('1', final, [false, false]), ['canceled', null]);
  assert.deepEqual(await de('2', final, [false, false]), ['live', null]);
  assert.deepEqual(await de('2', final, [true, true]), ['live', null]);
  assert.deepEqual(await de('2', final, [false, true]), ['final', '2']);
  assert.deepEqual(await de('2', estado('STATUS_POSTPONED', 'post'), [false, false]), ['scheduled', null]);
});

test('NBA: retrasos, aplazamientos, marcador a medias y hoja', async () => {
  const boxscore = { players: ['10', '11'].map((id) => ({ team: { id }, statistics: [{ keys: ['minutes', 'points', 'rebounds', 'assists', 'threePointFieldGoalsMade-threePointFieldGoalsAttempted'],
    athletes: Array.from({ length: 5 }, (_, i) => ({ athlete: { id: id + i, displayName: id + i }, stats: ['30', '10', '5', '4', '2-5'] })) }] })) };
  const de = async (type, scores, { horas = 80, ficha = null } = {}) => {
    const NOW = Date.parse(now), ctx = { now: NOW, sube: (x) => x, american: () => null, fromProbs: (x) => x, tvEspn: () => [], getJson: async (url) => (url.includes('/summary') ? ficha : null) };
    const [r] = await nba(ctx, [{ id: '1', competitions: [espn(type, new Date(NOW - horas * 36e5).toISOString(), scores)] }]);
    return [r.status, r.winner, r.details.bxok];
  };
  assert.deepEqual(await de(estado('STATUS_POSTPONED', 'post'), ['0', '0']), ['scheduled', null, undefined]);
  assert.deepEqual(await de(estado('STATUS_DELAYED', 'pre'), []), ['scheduled', null, undefined]);
  assert.deepEqual(await de(estado('STATUS_DELAYED', 'in'), ['50', '40']), ['live', null, undefined]);
  assert.deepEqual(await de(estado('STATUS_SUSPENDED', 'post', true), ['50', '40']), ['live', null, undefined]);
  for (const mal of [['111', null], [undefined, '90'], ['100', '100']]) assert.deepEqual(await de(final, mal), ['live', null, undefined]);
  const bien = ['50', '49'], vacia = { header: { id: '1' } };
  boxscore.players[1].statistics[0].athletes[0].stats[1] = '9';
  assert.deepEqual(await de(final, bien, { ficha: { ...vacia, boxscore } }), ['final', '1', true]);
  assert.deepEqual(await de(final, bien, { horas: 4 }), ['live', null, undefined]);
  assert.deepEqual(await de(final, bien, { horas: 20, ficha: vacia }), ['final', '1', undefined]);
  assert.deepEqual(await de(final, bien), ['final', '1', undefined]);
  assert.deepEqual(await de(final, bien, { ficha: vacia }), ['final', '1', undefined]);
  assert.deepEqual(await de(final, ['50', '45'], { ficha: { ...vacia, boxscore } }), ['final', '1', undefined]);   // faltan jugadores en la hoja
  // un jugador más, a cero: la suma sigue cuadrando, así que solo su fila dice si la hoja está entera
  const filas = boxscore.players[0].statistics[0].athletes, athlete = { id: '199', displayName: '199' };
  const con = async (fila) => { filas.push(fila); const r = await de(final, bien, { ficha: { ...vacia, boxscore } }); filas.pop(); return r[2]; };
  for (const fila of [{ stats: ['--', '0', '4', '--', '0-0'] }, { stats: [] }, {}, { didNotPlay: false, stats: [] }, { stats: ['--', '0', '0', '0', '0-0'] }])
    assert.equal(await con({ athlete, ...fila }), undefined, JSON.stringify(fila));
  assert.equal(await con({ stats: [] }), undefined);                                   // sin saber quién es
  assert.equal(await con({ athlete, didNotPlay: true, stats: [] }), true);             // no jugó: la hoja vale
  assert.equal(await con({ athlete, stats: ['12', '0', '0', '0', '0-1'] }), true);     // jugó y se quedó a cero
});

// db/104: una cuota calculada sin datos va marcada, para que la base no pise con ella la que ya tenía
test('cuotas sin datos: van marcadas en los cuatro deportes', async () => {
  const luego = new Date(Date.parse(now) + 36e5).toISOString(), pre = estado('STATUS_SCHEDULED', 'pre'), rec = (w) => (w ? [{ type: 'total', name: 'total', summary: w }] : []);
  const comp = (a, b, mas = {}) => { const c = espn(pre, luego, []); return { ...c, ...mas, competitors: c.competitors.map((x, i) => ({ ...x, records: rec([a, b][i]) })) } };
  const f = (a, b, mas) => { const r = filaFutbol('esp.1', 'LaLiga', null, { id: '1', competitions: [comp(a, b, mas)] }); return [r.odds_src, r.odds_flojas] };
  assert.deepEqual(f('5-1-1', '4-2-1'), ['modelo', undefined]);
  assert.deepEqual(f('5-1-1', null), ['modelo', true]);
  const l = (o) => ({ close: { odds: o } });
  assert.deepEqual(f(null, null, { odds: [{ moneyline: { home: l('+100'), draw: l('+250'), away: l('+200') } }] }), ['draftkings', undefined]);
  const u = async (a, b) => { const [r] = await filasUfc([{ id: '100', competitions: [{ id: '9', date: luego, status: { type: pre }, competitors: [a, b].map((x, i) => ({ order: i, athlete: { id: String(i), displayName: String(i) }, records: rec(x) })) }] }]); return [r.odds_src, r.odds_flojas] };
  assert.deepEqual(await u('10-1-0', '9-2-0'), ['modelo', undefined]);
  assert.deepEqual(await u('10-1-0', null), ['modelo', true]);
  const n = async (a, b) => { const ctx = { now: Date.parse(now), sube: (x) => x, american: () => null, fromProbs: (x) => x, tvEspn: () => [], getJson: async () => null };
    const [r] = await nba(ctx, [{ id: '1', competitions: [comp(a, b)] }]); return [r.odds_src, r.odds_flojas] };
  assert.deepEqual(await n('10-5', '9-6'), ['modelo', undefined]);
  assert.deepEqual(await n('10-5', null), ['modelo', true]);
  // esports: la ficha sale de lo guardado en la base; sin la de uno, 50/50 de relleno
  const e = async (cache) => {
    const ctx = { ...enPasada, sinGananciaSegura: (r) => r, process: { env: { PANDASCORE_KEY: 'x', SUPABASE_URL: 'https://base.invalid', SUPABASE_ANON_KEY: 'x', SYNC_SECRET: 'x' } },
      fetch: async (url) => (String(url).includes('sync_teams_get') ? Response.json(cache) : new Response(null, { status: 503 })) };
    const r = { status: 'scheduled', bo: 3, starts_at: luego, details: { game: 'csgo', mt: 'best_of', ids: { a: 1, b: 2 }, tape: [] } };
    const { fichasEsports, listo } = vm.runInNewContext(`${source}\n({ fichasEsports, listo: !!(PS && SB && SECRET) })`, ctx);
    assert.ok(listo, 'la prueba no llega a leer las fichas');
    await fichasEsports([r]); return [r.odds_src, r.odds_flojas];
  };
  const ficha = { t: Date.now(), w: 5, g: 10, f: 'GGPPG' };
  assert.deepEqual(await e({ 'csgo:1': ficha, 'csgo:2': ficha }), ['modelo', undefined]);
  assert.deepEqual(await e({ 'csgo:1': ficha }), ['modelo', true]);
});

test('PandaScore: la pasada y el cierre rápido deciden lo mismo', async () => {
  const marcador = (a, b) => ({ results: [{ team_id: 10, score: a }, { team_id: 11, score: b }] });
  for (const [m, status, winner] of [
    [{ winner_id: 11, ...marcador(1, 2) }, 'final', '2'], [{ winner_id: 10, forfeit: true }, 'final', '1'],
    [{ winner_id: 10 }, 'live', null], [{ winner_id: 10, ...marcador(2, null) }, 'live', null], [{ winner_id: 10, ...marcador(1, 1) }, 'live', null],
    [{ winner_id: 10, match_type: 'best_of', number_of_games: 3, ...marcador(1, 0) }, 'live', null], [{ winner_id: 10, match_type: 'best_of', number_of_games: 3, ...marcador(2, 0) }, 'final', '1'],
    [{ winner_id: 10, match_type: 'best_of', ...marcador(1, 0) }, 'live', null], [{ winner_id: 99, ...marcador(2, 1) }, 'live', null], [{ ...marcador(1, 1) }, 'live', null], [{ draw: true, ...marcador(1, 1) }, 'canceled', null],
  ]) {
    const partido = panda('finished', m), fila = filaEsports('csgo', partido, Date.parse(old));
    assert.deepEqual([fila.status, fila.winner], [status, winner], JSON.stringify(m));
    const guardados = [];
    await cierraRapido({ rows: [{ ...fila, status: 'live', winner: null }], getJson: async () => [partido], secret: 's', ps: 'k', log() {},
      rpc: async (fn, { p_rows }) => { if (fn === 'sync_push') guardados.push(...p_rows); return {}; } });
    assert.deepEqual(guardados.map((r) => [r.status, r.score, r.winner]), status === 'final' ? [[status, fila.score, winner]] : [], JSON.stringify(m));
  }
});

test('un bloqueo mutuo en la base se repite; cualquier otro error no', async () => {
  const llama = async (...respuestas) => {
    let n = 0;
    const rpc = vm.runInNewContext(`${source}\nrpc`, { ...resultado, nba, console, setTimeout: (callback) => callback(),
      process: { env: { SUPABASE_URL: 'https://db.test', SUPABASE_ANON_KEY: 'mock' } }, fetch: async () => { const [status, cuerpo] = respuestas[Math.min(n++, respuestas.length - 1)]; return Response.json(cuerpo, { status }); } });
    return [await rpc('sync_push', {}).catch(() => 'error'), n];
  };
  const bloqueo = [500, { code: '40P01', message: 'deadlock detected' }];
  assert.deepEqual(await llama(bloqueo, [200, 7]), [7, 2]);
  assert.deepEqual(await llama(bloqueo), ['error', 4]);
  assert.deepEqual(await llama([400, { code: 'P0001', message: 'no' }], [200, 7]), ['error', 1]);
});

// las respuestas de arriba son inventadas: esto comprueba que ESPN sigue contestando con esa forma
test('ESPN de verdad: la cartelera de la UFC por número', { skip: !process.env.VIVO }, async () => {
  const d = await (await fetch('https://site.api.espn.com/apis/site/v2/sports/mma/ufc/scoreboard/600061268')).json();
  const combate = d.competitions.find((c) => c.id === '401932715');
  assert.equal(d.id, '600061268');
  assert.equal(resultado.estadoEspn(combate), 'final');
  assert.deepEqual(combate.competitors.filter((x) => x.winner).map((x) => x.athlete.displayName), ['Johnny Walker']);
});
