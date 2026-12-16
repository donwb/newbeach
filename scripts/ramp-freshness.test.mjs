// Run with deno test scripts/ramp-freshness.test.mjs or node --test on Node 22+.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { rampSnapshot } from '../web/js/api.js';
import { boardAside, buildVerdict, STALE_THRESHOLD_MS } from '../web/js/verdict.js';

const now = Date.parse('2026-12-15T14:00:00Z');
const ago = seconds => new Date(now - seconds * 1000).toISOString();
const row = age => ({ ramp_name: 'FLAGLER AV', access_status: 'CLOSED', last_updated: ago(age) });
const health = clean => ({ ingester: { last_poll_at: ago(30), last_clean_poll_at: clean } });

test('a failed attempt cannot clear a stale warning', () => {
  const { ramps, verifiedAt } = rampSnapshot([row(30)], health(ago(360)), now);
  const dataAgeMs = now - verifiedAt;
  assert.equal(dataAgeMs, 360000);
  const verdict = buildVerdict({ ramps, dataAgeMs });
  assert.match(verdict.headline, /^Last known/);
  assert.match(verdict.subline, /6 minutes ago/);
});

test('the oldest row bounds freshness even after a restart or health timeout', () => {
  for (const status of [null, health('0001-01-01T00:00:00Z'), health(ago(5))]) {
    const snapshot = rampSnapshot([row(10), row(360)], status, now);
    assert.equal(now - snapshot.verifiedAt, 360000);
  }
});

test('failed fetches cannot advance a cached board and a clean refresh recovers', () => {
  const previous = rampSnapshot([row(360)], health(ago(360)), now);
  for (const rows of [null, [], [{}]]) {
    const next = rampSnapshot(rows, rows?.length ? null : health(ago(5)), now) ?? previous;
    assert.equal(next, previous);
  }
  const recovered = rampSnapshot([row(12)], health(ago(5)), now);
  assert.ok(now - recovered.verifiedAt < STALE_THRESHOLD_MS);
});

test('a cached aside disappears on a status change or an expired outlook', () => {
  const cv = { aside: "I-4 just woke up.", ramp_count: 1 };
  assert.equal(boardAside(cv, [{ status_since: ago(300) }], ago(60), now), cv.aside);
  assert.equal(boardAside(cv, [{ status_since: ago(20) }], ago(60), now), '');
  assert.equal(boardAside(cv, [{}], ago(800), now), '');
  assert.equal(boardAside(cv, [], ago(60), now), '');
  assert.equal(boardAside({ ramp_count: 1 }, [{}], ago(60), now), '');
});
