// node sync/vencidos-prueba.mjs
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';
import { nba } from './nba.mjs';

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
const ufcSummary = '/mma/ufc/summary?event=100';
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
    Date: FixedDate, nba, setTimeout: (callback) => callback(),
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
const ufcResult = { header: { id: '100', competitions: [{
  id: '1', date: moved, status: { type: final }, competitors: [
    { winner: true, athlete: { id: '10', displayName: 'A' } },
    { winner: false, athlete: { id: '11', displayName: 'B' } },
  ],
}] } };
const cases = [
  ['marcador vacío, ficha no disponible', basketball, { [nbaBoard]: emptyBoard, [nbaSummary]: 503 }, 'open'],
  ['marcador fallido', basketball, { [nbaBoard]: 503 }, 'open'],
  ['falta del marcador, ficha con error de conexión', basketball, { [nbaBoard]: otherMatch, [nbaSummary]: new Error('sin conexión') }, 'open'],
  ['falta del marcador, ficha con otro ID', basketball, { [nbaBoard]: otherMatch, [nbaSummary]: summary({ ...espn(scheduled), id: '2' }) }, 'open'],
  ['falta del marcador, ficha 404', basketball, { [nbaBoard]: otherMatch, [nbaSummary]: 404 }, 'reviewed'],
  ['marcador vacío, ficha vacía', basketball, { [nbaBoard]: emptyBoard, [nbaSummary]: { header: { competitions: [] } } }, 'reviewed'],
  ['marcador vacío, sigue sin jugarse', basketball, { [nbaBoard]: emptyBoard, [nbaSummary]: summary({ id: '1', date: old, status: { type: scheduled } }) }, 'reviewed'],
  ['marcador vacío, en directo', basketball, { [nbaBoard]: emptyBoard, [nbaSummary]: summary(espn(live)) }, 'open'],
  ['marcador vacío, final sin marcador', basketball, { [nbaBoard]: emptyBoard, [nbaSummary]: summary(espn(final)) }, 'open'],
  ['final NBA en otra fecha', basketball, nbaResult, 'final', moved, '1'],
  ['marcador con partido pendiente y ficha 404, fuentes en conflicto', basketball, { [nbaBoard]: { events: [{ id: '1', competitions: [espn(scheduled)] }] }, [nbaSummary]: 404 }, 'open'],
  ['aplazado ESPN con fecha futura', basketball, { [nbaBoard]: emptyBoard, [nbaSummary]: summary(espn(postponed, future)) }, 'scheduled', future],
  ['final de fútbol desde la ficha', football, { [footballBoard]: emptyBoard, [footballSummary]: summary(espn(final, moved, ['1', '3'])) }, 'final', moved, '2'],
  ['fútbol listado como pendiente, ficha con fecha futura', football, { [footballBoard]: { events: [{ id: '1', competitions: [espn(scheduled)] }] }, [footballSummary]: summary(espn(scheduled, future)) }, 'scheduled', future],
  ['combate recuperado desde su cartelera', ufc, { [ufcBoard]: emptyBoard, [ufcSummary]: ufcResult }, 'final', moved, '1'],
  ['cartelera UFC desaparecida, paradero del combate incierto', ufc, { [ufcBoard]: emptyBoard, [ufcSummary]: 404 }, 'open'],
  ['ficha PandaScore 404', esports, { [pandaMatch]: 404 }, 'reviewed'],
  ['ficha PandaScore vacía', esports, { [pandaMatch]: [] }, 'reviewed'],
  ['ficha PandaScore sin contenido', esports, { [pandaMatch]: 204 }, 'reviewed'],
  ['ficha PandaScore fallida', esports, { [pandaMatch]: 429 }, 'open'],
  ['ficha PandaScore ambigua', esports, { [pandaMatch]: {} }, 'open'],
  ['PandaScore aún sin jugar', esports, { [pandaMatch]: panda('not_started') }, 'reviewed'],
  ['PandaScore en directo', esports, { [pandaMatch]: panda('running') }, 'open'],
  ['aplazado PandaScore con nueva fecha', esports, { [pandaMatch]: panda('postponed', { scheduled_at: future }) }, 'scheduled', future],
  ['aplazado PandaScore con indicios de resultado', esports, { [pandaMatch]: panda('postponed', { results: [{ team_id: 10, score: 2 }] }) }, 'open'],
  ['final PandaScore', esports, { [pandaMatch]: panda('finished', { winner_id: 10, end_at: now }) }, 'final', old, '1'],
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
