/**
 * API access. All paths are relative — the site is served by the same Go API
 * it talks to.
 */

async function fetchJSON(path, { timeoutMs = 15_000 } = {}) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const res = await fetch(path, { signal: controller.signal });
    if (!res.ok) throw new Error(`${path} -> ${res.status}`);
    return await res.json();
  } finally {
    clearTimeout(timer);
  }
}

/**
 * The board's data in one sweep. Individual failures resolve to null so a
 * flaky endpoint degrades that section instead of the page.
 */
export async function loadAll() {
  const [ramps, tide, weather, activity, config, health, outlook, weekend, cameras] = await Promise.allSettled([
    fetchJSON('/api/v2/ramps'),
    fetchJSON('/api/v2/tides'),
    fetchJSON('/api/v2/weather'),
    fetchJSON('/api/v2/activity?limit=20'),
    fetchJSON('/api/v2/config'),
    fetchJSON('/api/v2/health'),
    fetchJSON('/api/v2/outlook'),
    fetchJSON('/api/v2/outlook/weekend'),
    fetchJSON('/api/v2/cameras'),
  ]);
  const value = (r) => (r.status === 'fulfilled' ? r.value : null);
  return {
    ramps: value(ramps),
    tide: value(tide),
    weather: value(weather),
    activity: value(activity),
    config: value(config),
    health: value(health),
    outlook: value(outlook),
    weekend: value(weekend),
    cameras: value(cameras),
  };
}

/** The camera roster: { cameras: [{id, name, location, stream_url}], default_id }. */
export function loadCameras() {
  return fetchJSON('/api/v2/cameras');
}

export function loadTideChart() {
  return fetchJSON('/api/v2/tides/chart');
}

export function loadIntervals(rampId, hours = 48) {
  return fetchJSON(`/api/v2/ramps/${rampId}/intervals?hours=${hours}`);
}

export async function refreshVideo() {
  const res = await fetch('/api/v2/video/refresh', { method: 'POST' });
  if (!res.ok) throw new Error(`video refresh -> ${res.status}`);
  return res.json();
}

// The ingester rewrites last_updated on every observation, even for unchanged
// statuses. A successful HTTP request or an attempted poll proves nothing.
// Keep the oldest observation as a bound even when health is unavailable
// or the server hasn't completed a clean poll since startup.
export function rampSnapshot(ramps, health, now = Date.now()) {
  if (!Array.isArray(ramps) || !ramps.length) return null;
  const valid = (ms) => Number.isFinite(ms) && ms > Date.UTC(2020, 0, 1);
  const clean = Date.parse(health?.ingester?.last_clean_poll_at);
  let verifiedAt = valid(clean) ? Math.min(now, clean) : null;
  for (const ramp of ramps) {
    const observed = Date.parse(ramp.last_updated);
    if (!valid(observed)) {
      if (!valid(clean)) return null;
      continue;
    }
    verifiedAt = Math.min(verifiedAt ?? now, observed);
  }
  return { ramps, verifiedAt };
}
