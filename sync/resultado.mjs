// Cuando un partido se puede dar por acabado o anulado. Pagar y devolver no tienen vuelta atras (db/102), asi que un aplazamiento,
// un parón o un dato que falta nunca cierran nada: el partido sigue abierto hasta que el proveedor lo diga claro.
// Lo usan la pasada, los cierres rapidos y la revision de vencidos (sync.mjs, cierre-rapido.mjs y nba.mjs).

// un marcador de verdad: entero, no null ni '' (Number() convierte los dos en 0)
export const entero = (v) => ((typeof v === 'number' || typeof v === 'string') && /^\d+$/.test(String(v).trim()) ? Number(v) : null);

// estado de una competicion de ESPN: canceled, final, live, scheduled, aplazado, parado, o null si no esta claro
export function estadoEspn(c) {
  const st = c?.status?.type, nombre = st?.name || '';
  if (/CANCELED|ABANDONED|FORFEIT/.test(nombre)) return 'canceled';
  if (/POSTPONED/.test(nombre)) return 'aplazado';
  if (/SUSPENDED|DELAYED/.test(nombre)) return 'parado';
  if (st?.state === 'post' && st.completed === true) return 'final';
  if (st?.completed === false && ['pre', 'in'].includes(st.state)) return st.state === 'in' ? 'live' : 'scheduled';
  return null;
}
const conPuntos = (c) => !!c?.competitors?.some((x) => x?.winner === true || Number(x?.score) > 0);
// el mismo estado, con los nombres de la base (scheduled, live, final, canceled). Un aplazado que ya habia empezado a puntuar se
// queda en juego: como pendiente admitiria apuestas con el marcador ya visto
export function estadoFila(c) {
  const e = estadoEspn(c), state = c?.status?.type?.state;
  if (e === 'aplazado') return conPuntos(c) ? 'live' : 'scheduled';
  if (e && e !== 'parado') return e;
  return state === 'in' || state === 'post' ? 'live' : 'scheduled';
}

// UFC: ESPN marca igual un empate, un combate sin resultado y un ganador que aun no ha puesto. Solo la ficha del combate lo distingue
export const sinGanadorUfc = (ficha) => ['draw', 'no-contest'].includes(ficha?.result?.name);

// PandaScore: como queda un partido entre a y b. Acabado sin ganador solo se anula si dice que es un empate; con ganador, el
// marcador tiene que estar entero y cuadrar (salvo abandono)
export function cierrePanda(m, a, b) {
  const sc = (id) => entero((Array.isArray(m.results) ? m.results : []).find((r) => r?.team_id === id)?.score);
  const x = sc(a), y = sc(b), score = `${x ?? 0}:${y ?? 0}`, abierto = { status: 'live', score, winner: null };
  if (m.status === 'canceled') return { status: 'canceled', score: null, winner: null };
  if (m.status !== 'finished') return m.status === 'running' ? abierto : { status: 'scheduled', score: null, winner: null };
  if (m.winner_id == null) return m.draw === true ? { status: 'canceled', score: null, winner: null } : abierto;
  const winner = m.winner_id === a ? '1' : m.winner_id === b ? '2' : null;
  if (!winner) return abierto;
  const [gana, pierde] = winner === '1' ? [x, y] : [y, x], serie = m.match_type === 'best_of', bo = serie && m.number_of_games % 2 ? m.number_of_games : null;
  if (!m.forfeit && ((serie && !m.number_of_games) || x === null || y === null || gana <= pierde || (bo && gana !== (bo + 1) / 2))) return abierto;
  return { status: 'final', score, winner };
}
