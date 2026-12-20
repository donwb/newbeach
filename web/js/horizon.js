import { clock } from './format.js';
import { curveAnchors, heightAt } from './tide.js';

// The same line art as the panoramic TV board.
const symbols = {
  wind: '<path d="M4 17h20a6 6 0 1 0-6-6M4 24h33a6 6 0 1 1-6 6M4 31h14a6 6 0 1 1-6 6"/>',
  expand: '<path d="M6 18V6h12M30 6h12v12M6 30v12h12m12 0h12V30" stroke-width="3.5"/>',
  stop: '<path d="M17 10v28m14-28v28" stroke-width="7"/>',
  play: '<path d="m15 8 24 16-24 16Z" fill="currentColor"/>',
  camera: '<rect x="4" y="11" width="27" height="26" rx="6"/><path d="M31 20l12-7v22l-12-7Z"/>',
  cal:
    '<rect x="5" y="9" width="38" height="34" rx="6"/><path d="M15 5v8m18-8v8M5 19h38M14 28h2m7 0h2m7 0h2m-20 7h2m7 0h2"/>',
  phone: '<rect x="12" y="3" width="24" height="42" rx="6"/><path d="M21 38h6"/>',

  swell: '<path d="M3 30c7 0 11-4 14-10C23 8 37 4 45 17c-11-4-18 9-7 13h7M3 37q6 4 11 0t11 0 11 0 9 0"/>',
  water:
    '<path d="M17 31V10a5 5 0 0 1 10 0v21a9 9 0 1 1-10 0M22 16v21M33 12h7M33 19h4M33 26h7"/><circle cx="22" cy="37" r="3" fill="currentColor"/>',
  flag:
    '<path d="M10 43V6M10 9c10-9 20 7 31-1v21c-11 8-21-8-31 1Z" /><path d="M10 9c10-9 20 7 31-1v21c-11 8-21-8-31 1Z" fill="currentColor" opacity=".2"/>',
  sunset:
    '<path d="M3 33h42M9 39h30M18 45h12M12 33a12 12 0 0 1 24 0M24 3v12m-5-5 5 5 5-5M4 15l5 5m30 0 5-5"/>',
  sun:
    '<circle cx="24" cy="24" r="10"/><path d="M24 3v6m0 30v6M3 24h6m30 0h6M9 9l4 4m22 22 4 4M9 39l4-4M35 13l4-4"/>',
  moon: '<path d="M38 32A18 18 0 0 1 16 8a18 18 0 1 0 22 24Z"/><path d="M34 5v12m-6-6h12M43 20v4m-2-2h4"/>',
  forward: '<path d="m17 10 14 14-14 14" stroke-width="5"/>',
  back: '<path d="m31 10-14 14 14 14" stroke-width="5"/>',
  car: '<path d="m6 22 6-12h24l6 12M4 23h40v14H4ZM8 38v4m32-4v4M10 30h5m18 0h5M4 17l3 2m37-2-3 2"/>',
};
export function icon(name, w) {
  return '<svg width="' + w + '" height="' + w +
    '" viewBox="0 0 48 48" fill="none" stroke="currentColor" stroke-width="2.65" stroke-linecap="round" stroke-linejoin="round">' +
    symbols[name] + '</svg>';
}
export function brand(day) {
  return '<svg width="78" height="72" viewBox="0 0 78 72" fill="none" stroke="currentColor" stroke-width="3.4" stroke-linecap="round">' +
    (day
      ? '<path d="M18 35a21 21 0 1 1 42 0"/>'
      : '<path d="M22 31a19 19 0 0 1 14-23 19 19 0 0 0 23 23l-2 3"/><path d="M54 4v12m-6-6h12" stroke-width="2.5"/>') +
    '<path d="M3 40q9-6 18 0t18 0 18 0 18 0M8 51q7-5 15 0t16 0 16 0 15 0M19 61q6 4 20 0t20 0"/></svg>';
}
export function windIcon(deg) {
  return '<svg width="54" height="54" viewBox="-27 -27 54 54"><circle r="24" fill="none" stroke="currentColor" stroke-width="2.6"/><path d="M0 -17L11 13 0 8 -11 13Z" transform="rotate(' +
    deg + ')" fill="currentColor"/></svg>';
}

// The server owns the language. Split only at the first sentence boundary.
export function splitSurf(line) {
  const text = line?.trim() || 'No surf read right now.';
  const i = text.indexOf('. ');
  return i < 0 ? [text, ''] : [text.slice(0, i + 1), text.slice(i + 2)];
}

export function bearing(direction) {
  const points = 'N NNE NE ENE E ESE SE SSE S SSW SW WSW W WNW NW NNW'.split(' ');
  const index = points.indexOf(direction?.toUpperCase());
  return index < 0 ? null : 22.5 * index;
}

// Match HorizonTideWindow. Never present reflected interpolation anchors as
// observed/predicted turns. Include tomorrow after the final turn today.
export function tideWindow(tide, chart, now, width) {
  const byTime = new Map();
  const candidates = [
    ...(chart?.high_low || []),
    ...(chart?.tomorrow_high_low || []),
    ...(tide?.predictions || []),
  ];
  for (const p of candidates) {
    const time = Date.parse(p.time);
    if (!Number.isFinite(time) || !['H', 'L'].includes(p.type)) continue;
    if (byTime.get(time)?.height == null) byTime.set(time, { ...p, time });
  }
  const all = [...byTime.values()].sort((a, b) => a.time - b.time);
  const index = all.findIndex((t) => t.time > now);
  const next = all[index];
  const count = width < 510 ? 2 : width < 760 ? 3 : 4;
  const start = Math.max(0, index - count + 1);
  const turns = all.slice(start, start + count);
  const valid = next && turns.length > 1 &&
    turns.every((t, i) => Number.isFinite(t.height) && (!i || turns[i - 1].type !== t.type));
  if (!valid) return { turns: [], next };
  const first = Math.min(now, turns[0].time);
  const last = turns.at(-1).time;
  const padding = Math.max(3600000, (last - first) * (count === 2 ? .42 : count === 3 ? .22 : .153));
  return { turns, next, start: first - padding, end: last + padding };
}

export function horizonChart(tide, chart, now, width) {
  const { turns, next, start, end } = tideWindow(tide, chart, now, width);
  const label = (t) => (t.type === 'H' ? 'High ' : 'Low ') + clock(new Date(t.time));
  const unavailable = `<span>Tide chart unavailable${next ? ' · Next ' + label(next) : ''}</span>`;
  if (!turns.length) return unavailable;
  const compact = width < 510, h = compact ? 128 : width < 1000 ? 144 : 170;
  const font = compact ? 12 : width < 1000 ? 14 : 17;
  const anchors = curveAnchors(turns, start, end);
  const low = Math.min(...turns.map((t) => t.height)), high = Math.max(...turns.map((t) => t.height));
  if (low === high) return unavailable;
  const x = (time) => (time - start) / (end - start) * width;
  const y = (time) => 40 + (high - heightAt(time, anchors)) / (high - low) * (h - 80);
  const px = x(now), py = y(now);
  let path = '';
  for (let i = 0; i <= width; i += 2) {
    path += (i ? 'L' : 'M') + i + ' ' + y(start + (end - start) * i / width).toFixed(2);
  }
  const closest = turns.reduce((a, b) => Math.abs(a.time - now) < Math.abs(b.time - now) ? a : b);
  const above = closest.type === 'L';
  const direction = next.type === 'H' ? 'Tide rising ↗' : 'Tide falling ↘';
  const clamp = (v, margin) => Math.max(margin, Math.min(width - margin, v));
  let cx = px;
  const ticks = turns.map((t) => {
    const upper = t.type === 'H';
    const title = (t === next && !compact ? 'Next ' : '') + label(t);
    const half = title.length * font * .26;
    const tx = clamp(x(t.time), half + 4);
    const gap = half + font * 3.5;
    if (upper === above && Math.abs(tx - cx) < gap) cx = tx + (px < tx ? -gap : gap);
    return `<g fill="var(${t === next ? '--gold' : '--ink'})">
      <circle cx="${x(t.time)}" cy="${y(t.time)}" r="3.5" stroke="var(--sea)"/>
      <text x="${tx}" y="${upper ? 24 : h - 13}">${title}</text></g>`;
  }).join('');
  return `<svg viewBox="0 0 ${width} ${h}" role="img" aria-label="${direction} · Next ${label(next)}"
      font-size="${font}" text-anchor="middle" font-weight="600">
    <defs>
      <linearGradient id="tide-fill" x2="0" y2="1">
        <stop stop-color="var(--aqua)" stop-opacity=".28"/>
        <stop offset="1" stop-color="var(--aqua)" stop-opacity=".02"/>
      </linearGradient>
      <path id="wave" d="${path}"/>
    </defs>
    <path d="${path}V${h}H0Z" fill="url(#tide-fill)"/>
    <g stroke="var(--aqua)" fill="none">
      ${
    [3, 6, 9, 12, 15, 18, 21].map((d) => `<use href="#wave" y="${d}" opacity="${.13 - d * .005}"/>`).join('')
  }
      <use href="#wave" stroke-width="2"/>
    </g>
    ${ticks}
    <g fill="var(--gold)">
      <path d="M${px} ${py}V${
    above ? 31 : h - 31
  }" stroke="currentColor" stroke-width="1.5" stroke-dasharray="3 3"/>
      <circle cx="${px}" cy="${py}" r="10" opacity=".35"/>
      <circle cx="${px}" cy="${py}" r="5" stroke="var(--sea)"/>
      <text x="${clamp(cx, font * 3.35)}" y="${above ? 24 : h - 13}" font-weight="700">${direction}</text>
    </g></svg>`;
}

/** Use the server's overnight closure consistently for the grid and detail.
 *  When updates are stale the only claim is the last observed row. */
export function isOvernightClosed(ramp, state) {
  if (state.stale) return false;
  const entry = state.outlook?.ramps?.find(r => r.access_id === ramp.access_id);
  return entry?.risk === 'closed_now' && entry.reason === 'overnight';
}
