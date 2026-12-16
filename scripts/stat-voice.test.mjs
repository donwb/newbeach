import { test } from 'node:test';
import assert from 'node:assert/strict';
import { statAside } from '../web/js/views/stat.js';

const now = new Date('2026-03-07T09:30:00-05:00');
const state = { now, tide: { tide_direction: 'Rising', water_temp_avg: 78 },
  weather: { current: { wind_speed: '7 mph' } } };

test('stat copy rotates on Eastern dayparts and stays put across refreshes', () => {
  for (const kind of ['wind', 'water', 'tide']) {
    const line = statAside(kind, state);
    assert.ok(line);
    assert.equal(statAside(kind, { ...state, now: new Date(+now + 60_000) }), line);
    assert.notEqual(statAside(kind, { ...state, now: new Date(+now + 2 * 3600_000) }), line);
    assert.equal(statAside(kind, { now }), '');
    assert.equal(statAside(kind, { ...state, stale: true }), '');
  }
  assert.notEqual(statAside('tide', state), statAside('tide', { now, tide: { tide_direction: 'Dropping' } }));
});

test('storm conditions get the readings without commentary', () => {
  const weather = { current: { wind_speed: '22 mph', description: 'Thunderstorms and rain' } };
  for (const kind of ['wind', 'water', 'tide']) assert.equal(statAside(kind, { ...state, weather }), '');
});

test('an elevated rip risk keeps water temperatures factual', () => {
  for (const rip_risk of ['High', 'Moderate']) {
    assert.equal(statAside('water', { ...state, outlook: { surf_report: { rip_risk } } }), '');
  }
});
