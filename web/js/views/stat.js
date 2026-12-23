/**
 * Stat screens — /tide, /water, /wind. One shared view: kicker, big title,
 * 2px rule, then rows of facts. Same content as the board's stat cells,
 * expanded, at real URLs.
 */

import { escapeHTML, titleCase, clock, easternMidnight, easternParts } from '../format.js';
import { windIcon, windReading } from '../wind.js';
import { nextExtreme, tideIsRising } from '../verdict.js';
import { curvePoints, renderTideChartSVG } from '../tide.js';

const TITLES = { tide: 'Tide', water: 'Water · Air', wind: 'Wind' };

// These pages are web-only. Keep the local commentary separate from
// measurements and use the board's Eastern morning/midday/evening cadence.
const lines = {
  Rising: [
    "The Atlantic's scooting its chair up.",
    "Funny how the ocean always gets the front row.",
    "That dry spot was nice while it lasted.",
    "The tide has its eye on your cooler.",
    "The moon's redoing the seating chart.",
  ],
  Dropping: [
    "The Atlantic's backing out. Give it a minute.",
    "The Atlantic's returning some sand.",
    "More beach by the minute. Same amount of shade.",
    "Here come the shell collectors.",
    "The moon's finally giving some sand back.",
  ],
  water: [
    "Still waiting on the official big-toe reading.",
    "We also accept “fine once you're in.”",
    "Your cousin from Buffalo says it's warm.",
    "The first ankle's the hardest.",
    "The wetsuit aisle would like a word.",
  ],
  wind: [
    "The flag at the lifeguard stand had it first.",
    "The official forecast for your hair.",
    "The Inlet crowd checked this before coffee.",
    "Your beach umbrella reads this page too.",
    "The seagulls knew before we did.",
  ],
};

export function statAside(kind, s) {
  if (s.stale || /thunder|lightning|hurricane|tropical storm/i.test(s.weather?.current?.description || '')) return '';
  if (kind === 'water' && /moderate|high/i.test(s.outlook?.surf_report?.rip_risk || '')) return '';
  const key = kind === 'tide' ? s.tide?.tide_direction : kind;
  const pool = lines[key];
  if (!Array.isArray(pool)) return '';
  if (kind === 'water' && !(s.tide?.water_temp_avg > 0)) return '';
  if (kind === 'wind' && !s.weather?.current?.wind_speed) return '';
  const { year, month, day, hour } = easternParts(s.now);
  const days = Date.UTC(year, month - 1, day) / 86_400_000;
  const part = hour < 11 ? 0 : hour < 16 ? 1 : 2;
  return pool[(days * 3 + part) % pool.length];
}

export function createStatView(store) {
  let root = null;
  let kind = 'tide';
  const unsubs = [];

  const $ = (sel) => root.querySelector(sel);

  function mount(container, params) {
    root = container;
    kind = params.kind || 'tide';
    document.title = `${TITLES[kind]} — Volusia Beach Info`;

    root.innerHTML = `
      <header class="topbar">
        <a class="back-link" href="/"><span class="arrow">←</span> Board</a>
        <div class="topbar-right">
          <span class="clock tabular" id="stat-clock"></span>
        </div>
      </header>
      <section class="stat-screen">
        <div class="hero-kicker kicker">${escapeHTML(titleCase(store.state.selectedCity))}</div>
        <h1>${TITLES[kind]}</h1>
        <p id="stat-aside" class="verdict-aside" hidden></p>
        <div class="stat-body" id="stat-body"></div>
      </section>
    `;

    const sub = (keys, fn) => unsubs.push(store.subscribe(keys, fn));
    sub(['now'], (s) => { $('#stat-clock').textContent = clock(s.now); });
    sub(['tide', 'weather', 'outlook', 'now', 'stale'], update);
    $('#stat-clock').textContent = clock(store.state.now);
    update(store.state);
  }

  function unmount() {
    while (unsubs.length) unsubs.pop()();
    previousWind = undefined;
    root = null;
  }

  const row = (label, value, note = '') => `
    <div class="stat-row">
      <span>${escapeHTML(label)}${note ? ` <span class="section-note">${escapeHTML(note)}</span>` : ''}</span>
      <span class="row-value">${escapeHTML(value)}</span>
    </div>
  `;

  let previousWind;
  function update(s) {
    const aside = $('#stat-aside');
    aside.textContent = statAside(kind, s);
    aside.hidden = !aside.textContent;
    const body = $('#stat-body');
    if (kind === 'tide') {
      body.innerHTML = renderTide(s);
    } else if (kind === 'water') {
      body.innerHTML = renderWater(s);
    } else {
      const html = renderWind(s);
      if (html !== previousWind) body.innerHTML = previousWind = html;
    }
  }

  function renderTide(s) {
    if (!s.tide) return '<p class="boot-loading">Loading tide data…</p>';
    const dayStart = easternMidnight(s.now).getTime();
    const points = curvePoints(s.tide.predictions, dayStart, dayStart + 86_400_000, 10);
    const chart = renderTideChartSVG({ points, nowMs: s.now.getTime(), nowStroke: 'limited' });
    const next = nextExtreme(s.tide, s.now);
    return `
      <div class="tide-chart-wrap">${chart}</div>
      <div class="stat-rows" style="margin-top: 24px">
        ${row('Direction', tideIsRising(s.tide) ? 'Rising' : 'Dropping')}
        ${next ? row(`Next ${next.label.toLowerCase()}`, clock(next.time)) : ''}
        ${(s.tide.predictions || []).map((p) => row(
          p.type === 'H' ? 'High' : 'Low',
          `${clock(new Date(p.time))}`,
          p.height != null ? `${p.height < 0 ? '−' : ''}${Math.abs(p.height).toFixed(1)} ft` : '',
        )).join('')}
        ${s.tide.tide_percentage != null ? row('Tide level', `${s.tide.tide_percentage}%`) : ''}
      </div>
    `;
  }

  function renderWater(s) {
    const c = s.weather?.current;
    const temps = s.tide?.water_temps || [];
    if (!c && !temps.length) return '<p class="boot-loading">Loading conditions…</p>';
    return `
      <div class="stat-rows">
        ${s.tide?.water_temp_avg != null ? row('Water (avg)', `${Math.round(s.tide.water_temp_avg)}°F`) : ''}
        ${temps.map((t) => row(t.station_name, `${Math.round(t.temp_f)}°F`, 'water')).join('')}
        ${c?.temperature_f != null ? row('Air', `${Math.round(c.temperature_f)}°F`, c.description || '') : ''}
        ${c?.humidity != null ? row('Humidity', `${c.humidity}%`) : ''}
        ${c?.uv_index != null ? row('UV index', String(c.uv_index)) : ''}
      </div>
    `;
  }

  function renderWind(s) {
    const c = s.weather?.current;
    const forecast = s.weather?.forecast || [];
    if (!c && !forecast.length) return '<p class="boot-loading">Loading wind data…</p>';
    const windRow = (label, reading) => {
      const wind = windReading(reading.wind_direction, reading.wind_speed);
      const caption = wind.to ? 'From ' + wind.from + ' toward ' + wind.to : wind.label === 'Wind varies' ? 'Variable' : '';
      return `<div class="stat-row wind-row">
        <span>${escapeHTML(label)}<small>${caption}</small></span>
        <span class="row-value" aria-label="${escapeHTML(wind.description)}">
          ${windIcon(wind.angle)}${escapeHTML(wind.value)}
        </span>
      </div>`;
    };
    return `
      <div class="stat-rows">
        ${c ? windRow('Now', c) : ''}
        ${c?.wind_gust ? row('Gusts', c.wind_gust) : ''}
        ${forecast.slice(0, 6).map((p) => windRow(p.name, p)).join('')}
      </div>
    `;
  }

  return { mount, unmount };
}
