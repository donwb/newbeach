import { test } from 'node:test';
import assert from 'node:assert/strict';
import { bearing, windReading, windIcon } from '../web/js/wind.js';
import { horizonChart, isOvernightClosed, splitSurf, tideWindow } from '../web/js/horizon.js';
import { categoryFromStatus } from '../web/js/format.js';

test('keeps every sentence and distinguishes north from variable wind', () => {
  const line = 'Knee-high. Bring the log. Leave the ego.';
  assert.deepEqual(splitSurf(line), ['Knee-high.', 'Bring the log. Leave the ego.']);
  assert.deepEqual(splitSurf('Flat.'), ['Flat.', '']);
  assert.equal(bearing('N'), 0);
  assert.equal(bearing('nnw'), 337.5);
  assert.equal(bearing('VRB'), null);
});

test('the arrow and label follow travel, keeping source and speed in the description', () => {
  const compass = 'N NNE NE ENE E ESE SE SSE S SSW SW WSW W WNW NW NNW'.split(' ');
  compass.forEach((source, i) => {
    const wind = windReading(source.toLowerCase(), '5 to 10 mph');
    const dest = (i + 8) % 16;
    assert.equal(wind.angle, dest * 22.5);
    assert.equal(wind.label, 'Wind to ' + compass[dest]);
    assert.equal(wind.value, '5–10 mph');
    assert.ok(windIcon(wind.angle).includes('rotate(' + wind.angle + ' 24 24)'));
  });
  assert.equal(windReading('E', '10 mph').description, 'From east toward west, 10 mph');
  assert.equal(windReading('W', '0 to 10 mph').angle, 90);
});

test('calm, missing, variable and unknown winds have no moving arrow', () => {
  for (const args of [['S', '0 mph'], ['N', 'Calm'], ['VRB', '12 mph'], ['Variable', '3 mph'],
    [null, '5 mph'], ['NNW', null], ['<script>', '4 mph'], []]) {
    assert.equal(windIcon(windReading(...args).angle), '');
  }
  assert.equal(windReading('N', '0 mph').value, 'Calm');
  assert.equal(windReading('VRB', '12 mph').label, 'Wind varies');
});

test('permit-only is limited and only a current overnight outlook overrides observations', () => {
  assert.equal(categoryFromStatus('OPEN - PERMIT HOLDER ONLY'), 'limited');
  const ramp = { access_id: 'NS-108' };
  const outlook = { ramps: [{ ...ramp, risk: 'closed_now', reason: 'overnight' }] };
  assert.equal(isOvernightClosed(ramp, { outlook }), true);
  assert.equal(isOvernightClosed(ramp, { outlook, stale: true }), false);
  assert.equal(isOvernightClosed({ access_id: 'NS-110' }, { outlook }), false);
});

const start = Date.parse('2026-12-19T00:00:00-05:00');
const at = (hour) => start + hour * 3600000;
const turn = (hour, type, height) => ({ time: new Date(at(hour)).toISOString(), type, height });
const chart = {
  high_low: [turn(1, 'H', 4), turn(7, 'L', .6), turn(13, 'H', 4), turn(19, 'L', .5)],
  tomorrow_high_low: [turn(25, 'H', 3.9)],
};

test('charts keep the next real tide across midnight at each screen width', () => {
  for (const [width, count] of [[382, 2], [700, 3], [1440, 4]]) {
    const data = tideWindow(null, chart, at(21), width);
    assert.equal(data.turns.length, count);
    assert.equal(data.next.time, at(25));
    assert.ok(data.start < at(21) && data.end > at(25));
    const svg = horizonChart(null, chart, at(21), width);
    assert.match(svg, /Tide rising/);
    assert.match(svg, /High 1:00 AM/);
    assert.doesNotMatch(svg, /NaN|undefined/);
  }
});

test('incomplete or expired data never produces fictional tide labels', () => {
  const tide = { predictions: [turn(1, 'H', null), turn(7, 'L', .6)] };
  assert.match(horizonChart(tide, null, at(4), 382), /unavailable · Next Low/);
  assert.match(horizonChart(tide, chart, at(4), 382), /Tide falling/);
  assert.match(horizonChart(null, chart, at(26), 1440), /unavailable/);
  assert.equal(tideWindow(null, chart, at(25), 1440).next, undefined);
});
