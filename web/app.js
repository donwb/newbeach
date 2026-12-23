/**
 * Volusia Beach Info — Volusia County, FL
 * Boot module: store, poll loop, sun-following ground, router.
 *
 * Dev scrubber (harmless in production):
 *   ?t=HH:MM                     freeze the clock at an Eastern wall time
 *   ?scenario=stale|closed|limited|camoff   force a board state
 */

import { createStore } from './js/store.js';
import { loadAll, loadTideChart, rampSnapshot } from './js/api.js';
import { startGroundEngine } from './js/sky.js';
import { createRouter } from './js/router.js';
import { createBoardView } from './js/views/board.js?v=43';
import { createDetailView } from './js/views/detail.js?v=41';
import { createStatView } from './js/views/stat.js?v=43';
import { STALE_THRESHOLD_MS } from './js/verdict.js';
import { easternParts, easternToUtc } from './js/format.js';

const params = new URLSearchParams(location.search);
const scenario = params.get('scenario');

// ---- clock (scrubber-aware) ----

function makeClock() {
  const t = params.get('t');
  if (t && /^\d{1,2}:\d{2}$/.test(t)) {
    const [h, m] = t.split(':').map(Number);
    const p = easternParts(new Date());
    const frozen = easternToUtc(p.year, p.month, p.day, h, m);
    return () => new Date(frozen);
  }
  return () => new Date();
}
const clockFn = makeClock();

// ---- store + ground ----

const store = createStore();
store.set({ now: clockFn() });

function recomputeStale(patch = {}) {
  const verifiedAt = patch.verifiedAt ?? store.state.verifiedAt;
  const age = scenario === 'stale' ? 14 * 60_000
    : verifiedAt == null ? null : Math.max(0, Date.now() - verifiedAt);
  const stale = age != null && age > STALE_THRESHOLD_MS;
  document.documentElement.dataset.stale = String(stale);
  store.set({ ...patch, dataAgeMs: age, stale });
}

startGroundEngine({
  clockFn,
  onTick: (ground) => {
    store.set({ now: clockFn(), phase: ground.phase });
    recomputeStale();
  },
});

// ---- scenario transforms (dev) ----

function applyScenario(ramps) {
  if (!ramps || !scenario) return ramps;
  const patch = (name, status) => ramps.map((r) => (
    r.ramp_name === name
      ? { ...r, access_status: status, status_category: null, status_since: new Date(Date.now() - 47 * 60_000).toISOString() }
      : r
  ));
  if (scenario === 'closed') {
    return patch('CRAWFORD RD', 'CLOSED FOR HIGH TIDE')
      .map((r) => (r.ramp_name === 'CRAWFORD RD' ? { ...r, status_category: 'closed' } : r));
  }
  if (scenario === 'limited') {
    return patch('BEACHWAY AV', 'OPEN - ENTRANCE ONLY')
      .map((r) => (r.ramp_name === 'BEACHWAY AV' ? { ...r, status_category: 'limited' } : r));
  }
  return ramps;
}

// ---- poll loop ----

async function poll() {
  // The chart is optional. A slow prediction request must never delay ramp freshness.
  loadTideChart().then(chart => { if (chart) store.set({ chart }); }).catch(() => {});
  const data = await loadAll();
  // Publish ramps and their age together. Health alone cannot refresh old rows.
  const patch = rampSnapshot(data.ramps, data.health) ?? {};
  if (patch.ramps) patch.ramps = applyScenario(patch.ramps);
  if (data.tide) patch.tide = data.tide;
  if (data.weather) patch.weather = data.weather;
  if (data.activity) patch.activity = data.activity;
  if (data.config) patch.config = data.config;
  if (data.outlook) patch.outlook = data.outlook;
  if (data.weekend) patch.weekend = data.weekend;
  if (data.cameras) patch.cameras = data.cameras;
  recomputeStale(patch);
}

poll();
setInterval(poll, 60_000);

// ---- router ----

const router = createRouter({
  container: document.getElementById('view'),
  routes: {
    board: createBoardView(store),
    detail: createDetailView(store),
    stat: createStatView(store),
  },
});
router.start();

// ---- service worker ----

if ('serviceWorker' in navigator) {
  if (params.has('nosw')) {
    // Dev escape hatch: ?nosw unregisters the worker and clears its caches
    // so local iteration always hits the filesystem.
    navigator.serviceWorker.getRegistrations().then((regs) => regs.forEach((r) => r.unregister()));
    if (window.caches) caches.keys().then((keys) => keys.forEach((k) => caches.delete(k)));
  } else {
    window.addEventListener('load', () => {
      navigator.serviceWorker.register('/sw.js').catch(() => { /* offline support is best-effort */ });
    });
  }
}
