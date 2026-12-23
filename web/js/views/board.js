/**
 * Horizon board: panoramic cam, surf, access controls, ramp grid,
 * tide + forecast, recent changes. Mounts once; granular updaters subscribe
 * to store keys, and the ramp grid reconciles keyed card elements so the
 * 60-second poll never replays animations or drops scroll position.
 */

import { escapeHTML, prettyRampName, titleCase, sinceString, clock, categoryFromStatus } from '../format.js';
import { boardAside, buildVerdict, statusPhrase, nextExtreme, tideIsRising } from '../verdict.js';
import { sortRampsForCity } from '../order.js';
import { windIcon, windReading } from '../wind.js';
import { brand, horizonChart, icon, isOvernightClosed, splitSurf } from '../horizon.js';
import { events as solarEvents } from '../solar.js';
import { mountCam, setCamSource, unmountCam, pickCamera, camSource, camSelectable } from '../cam.js';
import { loadCameras } from '../api.js';

const capFirst = (s) => s.charAt(0).toUpperCase() + s.slice(1);

function statusWord(accessStatus) {
  return capFirst(statusPhrase(accessStatus));
}

export function createBoardView(store) {
  let root = null;
  const unsubs = [];
  const cardEls = new Map(); // access_id -> element
  const prints = {};         // section fingerprints, so idle polls touch nothing

  // ----- derived data -----

  const cityRamps = (s) => (s.ramps || []).filter(
    (r) => (r.city || '').toUpperCase() === s.selectedCity,
  );

  function visibleRamps(s) {
    let list = sortRampsForCity(cityRamps(s), s.selectedCity);
    if (s.selectedStatus !== 'all') {
      list = list.filter((r) => cardCategory(r, s) === s.selectedStatus);
    }
    return list;
  }

  // ----- mount -----

  function mount(container) {
    root = container;
    root.classList.add('horizon');
    document.title = 'Volusia Beach Info — Live Ramp Status';
    root.innerHTML = `
      <header class="mast" id="today">
        <a class="wordmark" href="#today"><span id="sun-mark"></span>Volusia Beach Info</a>
        <nav class="board-nav" aria-label="Board">
          <a href="#today">${icon('sunset', 23)}Today</a>
          <a href="#access">${icon('car', 23)}Ramps</a>
          <a href="#outlook">${icon('cal', 23)}Outlook</a>
          <button type="button" data-gallery>${icon('camera', 23)}Cameras</button>
        </nav>
        <div class="temperatures"></div>
        <time id="board-clock"></time>
        <a class="get-app" aria-label="Get the app" href="https://apps.apple.com/us/app/volusia-beach-info/id6761724123" rel="noopener">${icon('phone', 19)}<span>Get the app</span></a>
      </header>
      <div id="delay" role="status" hidden></div>
      <section id="cam-section" aria-label="Beach cameras" hidden>
        <div class="panorama">
          <div class="cam-frame">
            <video id="cam-video" muted playsinline autoplay></video>
            <img class="cam-still" id="cam-still" alt="" hidden>
            <div class="cam-offline" id="cam-offline" hidden>
              <h3 id="cam-offline-title">Cam offline</h3>
              <p id="cam-offline-note">Reconnecting.</p>
            </div>
          </div>

          <div class="cam-controls">
            <button type="button" data-gallery aria-label="Choose camera">
              <span class="cam-mode" id="cam-mode">Cam</span><span id="cam-name"></span>⌄
            </button>
            <div class="transport">
              <button id="playback" aria-label="Play" hidden>${icon('play', 18)}</button>
              <button data-step="-1" aria-label="Previous camera">${icon('back', 18)}</button>
              <button data-step="1" aria-label="Next camera">${icon('forward', 18)}</button>
              <button id="expand-camera" aria-label="Expand camera">${icon('expand', 18)}</button>
            </div>
          </div>
        </div>
        <div id="cam-tabs" hidden></div>
      </section>
      <button id="summary" type="button" aria-controls="access">
        ${icon('car', 32)}
        <span class="summary-copy">
          <span id="summary-city"></span>
          <strong id="verdict-headline"></strong>
          <span id="verdict-subline"></span>
          <span id="verdict-aside" hidden></span>
        </span>
        <span class="ramp-count"><b></b><small>Ramps open</small></span>
      </button>
      <section class="conditions">
        <div class="surf-read">
          <div class="surf-copy">
            <div class="eyebrow">Surf report <span id="observation"></span></div>
            <h1 id="surf-title"></h1>
            <p id="surf-line"></p>
          </div>
          <div class="measurements">
            <div>${icon('swell', 39)}<small>Offshore</small><strong id="offshore"></strong></div>
            <a href="/wind" id="wind-link"><span id="bearing" aria-hidden="true"></span><small id="wind-label">Wind forecast</small><strong id="wind"></strong></a>
            <a href="/water">${icon('water', 38)}<small>Water</small><strong id="water"></strong></a>
            <div id="risk">${icon('flag', 38)}<small>Rip risk</small><strong></strong></div>
          </div>
        </div>
        <a href="/tide" id="wave-chart"></a>
      </section>
      <div class="temperatures"></div>
      <section id="access">
        <div class="access-head">
          <h2>Beach access</h2>
          <select id="city-select" aria-label="City"></select>
          <span id="freshness-text">Waiting for data</span>
          <div class="filters" id="filters">
            <button class="filter-btn" data-status="all" aria-pressed="true">All <span class="count">0</span></button>
            <button class="filter-btn" data-status="open" aria-pressed="false">Open <span class="count">0</span></button>
            <button class="filter-btn" data-status="limited" aria-pressed="false">Limited <span class="count">0</span></button>
            <button class="filter-btn" data-status="closed" aria-pressed="false">Closed <span class="count">0</span></button>
          </div>

        </div>
        <div id="ramp-grid" aria-live="polite"></div>
      </section>
      <div id="outlook">
        <section class="weekend" id="weekend-section" hidden>
          <div class="weekend-cols">
            <div class="weekend-main" id="weekend-main">
              <div class="section-head">
                <span class="kicker">When should I go?</span>
                <span class="section-note" id="weekend-note">The week ahead</span>
              </div>
              <p class="weekend-headline" id="weekend-headline"></p>
              <div class="weekend-days" id="weekend-days"></div>
            </div>
          </div>
        </section>
        <div class="tide-weather">
          <section>
            <div class="section-head">
              <span class="kicker">Today's tide</span>
              <span class="section-note" id="tide-note"></span>
            </div>

            <div class="tide-extremes" id="tide-extremes"></div>
          </section>
          <section>
            <div class="section-head">
              <span class="kicker">Forecast</span>
              <span class="section-note">NWS · six periods</span>
            </div>
            <div class="forecast-grid" id="forecast-grid"></div>
          </section>
        </div>

      </div>
      <section class="changes">
        <div class="section-head">
          <span class="kicker">Recent changes</span>
          <span class="section-note">County feed</span>
        </div>
        <table class="changes-table"><tbody id="changes-body"></tbody></table>
      </section>

      <section class="apps" id="apps-section">
        <div class="section-head">
          <span class="kicker">On your phone and TV</span>
          <span class="section-note">Free on the App Store</span>
        </div>
        <div class="apps-grid">
          <a class="app-tile hover-accent" href="https://apps.apple.com/us/app/volusia-beach-info/id6761724123" rel="noopener">
            <span class="app-tile-k">iPhone &amp; iPad</span>
            <span class="app-tile-h">Volusia Beach Info <span class="chev">›</span></span>
            <span class="app-tile-d">The board in your pocket: Home Screen widgets, the live cam sideways, and Ask by voice — one tap from a widget.</span>
          </a>
          <a class="app-tile hover-accent" href="https://apps.apple.com/us/app/volusia-beach-info/id6761724123?platform=appleTV" rel="noopener">
            <span class="app-tile-k">Apple TV</span>
            <span class="app-tile-h">Volusia Beach Info for TV <span class="chev">›</span></span>
            <span class="app-tile-d">The panoramic cam and the ledger across the room, with the week's outlook and Ask on the remote.</span>
          </a>
        </div>
      </section>

      <footer class="foot">
        <span id="foot-sources">NOAA · NWS · Volusia County feed</span>
        <span class="foot-links"><a href="https://apps.apple.com/us/app/volusia-beach-info/id6761724123" rel="noopener">App Store</a> · <a href="/support">Support</a> · <a href="/privacy">Privacy</a> · <a href="https://donwb.com" rel="author">donwb.com</a></span>
        <span id="foot-updated" class="tabular"></span>
      </footer>
    `;

    bindEvents();

    const sub = (keys, fn) => unsubs.push(store.subscribe(keys, fn));
    sub(['now', 'phase'], updateClock);
    sub(['ramps', 'selectedCity'], updateCityControls);
    sub(['ramps', 'outlook', 'selectedCity', 'selectedStatus', 'stale'], updateFiltersAndGrid);
    sub(['ramps', 'tide', 'outlook', 'selectedCity', 'stale', 'dataAgeMs'], updateVerdict);
    sub(['tide', 'weather', 'outlook', 'now'], updateStats);
    sub(['tide', 'chart', 'now'], updateTideSection);
    sub(['weather'], updateForecast);
    sub(['weekend'], updateWeekend);
    const resize = new ResizeObserver(() => { if (root) updateTideSection(store.state); });
    resize.observe($('#wave-chart'));
    unsubs.push(() => resize.disconnect());
    sub(['activity'], updateChanges);
    sub(['config', 'cameras', 'selectedCameraId'], updateCam);
    sub(['verifiedAt', 'stale', 'dataAgeMs', 'config'], updateChrome);

    const s = store.state;
    updateClock(s); updateCityControls(s); updateFiltersAndGrid(s); updateVerdict(s);
    updateStats(s); updateTideSection(s); updateForecast(s); updateWeekend(s); updateChanges(s);
    updateCam(s); updateChrome(s);
  }

  function unmount() {
    while (unsubs.length) unsubs.pop()();
    unmountCam();
    cardEls.clear();
    Object.keys(prints).forEach((k) => delete prints[k]);
    root.classList.remove('horizon');
    root = null;
  }

  const $ = (sel) => root.querySelector(sel);

  // ----- events -----

  function bindEvents() {
    $('#filters').addEventListener('click', (e) => {
      const btn = e.target.closest('.filter-btn');
      if (btn) store.set({ selectedStatus: btn.dataset.status });
    });

    $('#city-select').addEventListener('change', e => {
      store.set({ selectedCity: e.target.value, selectedStatus: 'all' });
    });
    $('#summary').addEventListener('click', () => {
      store.set({ selectedStatus: 'all' });
      $('#access').scrollIntoView();
    });

    for (const today of root.querySelectorAll('a[href="#today"]')) {
      today.addEventListener('click', event => {
        event.preventDefault();
        document.documentElement.scrollTop = 0;
      });
    }
    const links = [...root.querySelectorAll('.board-nav a')];
    const updateNavigation = () => {
      const position = $('#outlook').getBoundingClientRect().top <= 85 ? '#outlook'
        : $('#access').getBoundingClientRect().top <= 85 ? '#access' : '#today';
      for (const link of links) {
        if (link.hash === position) link.setAttribute('aria-current', 'location');
        else link.removeAttribute('aria-current');
      }
    };
    document.addEventListener('scroll', updateNavigation, { passive: true });
    unsubs.push(() => document.removeEventListener('scroll', updateNavigation));
    updateNavigation();

    const video = $('#cam-video');
    const section = $('#cam-section');
    const toggle = $('#playback');
    function playback() {
      toggle.innerHTML = icon(video.paused ? 'play' : 'stop', 18);
      toggle.setAttribute('aria-label', video.paused ? 'Play' : 'Pause');
      if (root && video.isConnected && video.paused && $('#cam-mode').classList.contains('cam-mode--live')) {
        $('#cam-mode').textContent = 'Paused';
      }
    }
    video.addEventListener('pause', playback);
    video.addEventListener('playing', playback);
    toggle.addEventListener('click', () => {
      if (video.paused) video.play().catch(() => playback());
      else video.pause();
    });
    for (const trigger of root.querySelectorAll('[data-gallery]')) {
      trigger.addEventListener('click', () => {
        const open = section.classList.toggle('show-tabs');
        if (open) section.scrollIntoView({ block: 'nearest' });
      });
    }
    $('#cam-tabs').addEventListener('click', (e) => {
      const tab = e.target.closest('.cam-tab');
      if (tab && !tab.disabled) {
        store.set({ selectedCameraId: tab.dataset.cam });
        section.classList.remove('show-tabs');
      }
    });
    for (const btn of root.querySelectorAll('[data-step]')) {
      btn.addEventListener('click', () => {
        const { cameras, selectedCameraId } = store.state;
        const list = (cameras?.cameras || []).filter(camSelectable);
        const i = list.indexOf(pickCamera(cameras, selectedCameraId));
        if (list.length) store.set({ selectedCameraId: list[(i + Number(btn.dataset.step) + list.length) % list.length].id });
      });
    }
    function expand() {
      const full = section.classList.toggle('expanded');
      $('#expand-camera').setAttribute('aria-label', full ? 'Close camera' : 'Expand camera');
      for (const element of root.children) {
        if (element !== section) element.inert = full;
      }
      if (!full) section.scrollIntoView({ block: 'nearest' });
    }
    $('#expand-camera').addEventListener('click', expand);
    const escape = event => {
      if (event.key === 'Escape' && section.classList.contains('expanded')) expand();
    };
    document.addEventListener('keydown', escape);
    unsubs.push(() => document.removeEventListener('keydown', escape));
  }

  function cityList() {
    const seen = new Set();
    for (const r of store.state.ramps || []) {
      if (r.city) seen.add(r.city.toUpperCase());
    }
    return [...seen].sort();
  }

  // ----- updaters -----

  function updateClock(s) {
    $('#board-clock').textContent = clock(s.now);
    $('#sun-mark').innerHTML = brand(document.documentElement.dataset.ground === 'day');
  }

  function updateChrome(s) {
    $('#delay').hidden = !s.stale;
    if (s.stale) {
      const minutes = Math.max(1, Math.round((s.dataAgeMs || 0) / 60_000));
      $('#delay').textContent = `Ramp updates delayed · Last verified ${minutes}m ago`;
      $('#freshness-text').textContent = `Stale · ${minutes} min`;
    } else {
      $('#freshness-text').textContent = s.verifiedAt == null ? 'Waiting for data' : `Updated ${clock(new Date(s.verifiedAt))}`;
    }
    const station = s.config?.tide_station;
    $('#foot-sources').textContent = `NOAA ${station || ''} · NWS api.weather.gov · Volusia County feed`.replace('  ', ' ');
    $('#foot-updated').textContent = s.verifiedAt == null ? '' : `Updated ${clock(new Date(s.verifiedAt))}`;
  }

  function updateCityControls(s) {
    const cities = cityList();
    const print = cities.join('|') + '::' + s.selectedCity;
    if (prints.cities !== print) {
      prints.cities = print;
      $('#city-select').innerHTML = cities.map(c =>
        `<option value="${escapeHTML(c)}">${escapeHTML(titleCase(c))}</option>`).join('');
      $('#city-select').value = s.selectedCity;
    }
  }

  function updateFiltersAndGrid(s) {
    const inCity = cityRamps(s);
    const counts = {
      all: inCity.length,
      open: inCity.filter((r) => cardCategory(r, s) === 'open').length,
      limited: inCity.filter((r) => cardCategory(r, s) === 'limited').length,
      closed: inCity.filter((r) => cardCategory(r, s) === 'closed').length,
    };
    const tally = $('#summary .ramp-count');
    const total = counts.all;
    const unknown = !total || s.stale;
    const overnight = !unknown && (overnightOutlook(s) || cityVerdict(s)?.state === 'overnight');
    const open = overnight ? 0 : counts.open;
    tally.querySelector('b').textContent = total ? `${unknown ? '—' : open}/${total}` : '—';
    tally.setAttribute('aria-label', unknown ? 'Open ramp count unavailable' : `${open} of ${total} ramps open`);
    $('#summary').dataset.signal = unknown || overnight ? 'muted'
      : open === total ? 'open' : open === 0 ? 'closed' : 'limited';
    for (const btn of root.querySelectorAll('.filter-btn')) {
      btn.querySelector('.count').textContent = counts[btn.dataset.status];
      btn.setAttribute('aria-pressed', String(btn.dataset.status === s.selectedStatus));
    }
    updateGrid(s);
  }

  // Overnight the outlook is authoritative: a card that says Open next to
  // "opens around 8am" contradicts itself (same rule as tvOS/iOS).
  const cardCategory = (ramp, s) =>
    isOvernightClosed(ramp, s) ? 'closed' : (ramp.status_category || categoryFromStatus(ramp.access_status));

  function cardHTML(ramp, s) {
    const overnight = isOvernightClosed(ramp, s);
    const word = overnight ? 'Overnight' : statusWord(ramp.access_status).replace(/^Permit holder only$/i, 'Permit only');
    const name = prettyRampName(ramp.ramp_name);
    const note = s.stale ? 'Last known status' : riskHint(ramp, s) || (overnight ? '' : sinceLine(ramp, s));
    return `<span class="name">${escapeHTML(name)}</span>
      <span class="state" data-overnight="${overnight}">${escapeHTML(word)}</span>
      <span class="hint">${escapeHTML(note)}</span>${icon('forward', 15)}`;
  }

  /**
   * The card's forward-looking hint from the server outlook: the board
   * always looks ahead, so a tide-closed ramp shows its reopen estimate
   * ("often back open around 5pm") instead of a since time, and a drivable
   * ramp the server flags shows its closure hint ("tide closure possible
   * ~1:30pm", or "closes for the day ~6:30pm" when the tide is quiet). This
   * line only ever looks forward — the since line is the place for history.
   * Closures we cannot predict (turtles, capacity) keep the since line. The
   * bare fallbacks cover older servers during deploy skew.
   */
  function riskHint(ramp, s) {
    const ro = (s.outlook?.ramps || []).find((r) => r.access_id === ramp.access_id);
    if (!ro) return '';
    if (ro.risk === 'closed_now') return ro.reopen?.label || '';
    const cat = ramp.status_category || categoryFromStatus(ramp.access_status);
    if (cat === 'closed') return '';
    if (ro.risk !== 'likely' && ro.risk !== 'possible' && ro.risk !== 'scheduled') return '';
    if (ro.short) return ro.short;
    return ro.risk === 'scheduled' ? 'closes at the end of the day' : 'could close on the tide';
  }

  function sinceLine(ramp, s) {
    if (!ramp.status_since) return '';
    const when = sinceString(new Date(ramp.status_since), s.now);
    return s.stale ? `as of ${when}` : `since ${when}`;
  }

  function updateGrid(s) {
    const grid = $('#ramp-grid');
    const list = visibleRamps(s);

    if (!s.ramps) {
      grid.innerHTML = '<div class="grid-empty boot-loading">Loading ramps…</div>';
      cardEls.clear();
      return;
    }
    if (!list.length) {
      grid.innerHTML = '<div class="grid-empty">No ramps match this filter.</div>';
      cardEls.clear();
      return;
    }
    // Clear any empty-state markup left behind.
    if (grid.querySelector('.grid-empty')) {
      grid.innerHTML = '';
      cardEls.clear();
    }

    const seen = new Set();
    list.forEach((ramp) => {
      seen.add(ramp.access_id);
      let el = cardEls.get(ramp.access_id);
      const cat = cardCategory(ramp, s);
      const print = [cat, ramp.ramp_name, ramp.access_status, ramp.status_since,
        s.stale, isOvernightClosed(ramp, s), riskHint(ramp, s)].join('|');

      if (!el) {
        el = document.createElement('a');
        el.href = `/ramp/${ramp.id}`;
        el.dataset.accessId = ramp.access_id;
        el.className = `access-row is-${cat}`;
        el.innerHTML = cardHTML(ramp, s);
        el.dataset.print = print;
        cardEls.set(ramp.access_id, el);
      } else if (el.dataset.print !== print) {
        el.className = `access-row is-${cat}`;
        el.innerHTML = cardHTML(ramp, s);
        el.dataset.print = print;
      }
    });

    // Drop cards that fell out of the filter.
    for (const [id, el] of cardEls) {
      if (!seen.has(id)) {
        el.remove();
        cardEls.delete(id);
      }
    }

    // Reorder only when the DOM order differs — appending an existing node
    // moves it without recreating, preserving focus and scroll.
    const desired = list.map((r) => cardEls.get(r.access_id));
    const currentOrder = [...grid.children];
    if (desired.some((el, i) => currentOrder[i] !== el)) {
      desired.forEach((el) => grid.appendChild(el));
    } else {
      // First render appends everything.
      desired.forEach((el) => {
        if (!el.isConnected) grid.appendChild(el);
      });
    }
  }

  /**
   * The outlook entry proving the beach is in its overnight window —
   * outside driving hours every ramp is closed_now/overnight, so any one
   * speaks for the board. The county feed may still read OPEN after the
   * turtle sweep; the outlook is authoritative for this display.
   */
  const overnightOutlook = (s) =>
    (s.outlook?.ramps || []).find((r) => r.risk === 'closed_now' && r.reason === 'overnight');

  const cityVerdict = (s) =>
    s.outlook?.cities?.find((c) => (c.city || '').toUpperCase() === s.selectedCity);

  /**
   * The verdict: the server's city copy (outlook.cities) rendered verbatim
   * when the board is live — the same headline tvOS and iOS show, so every
   * device tells one story — and buildVerdict otherwise (older server, or
   * stale data, where the client builder carries the stale voice).
   */
  function updateVerdict(s) {
    const ramps = cityRamps(s);
    let verdict = null;
    let aside = '';
    if (!s.stale && ramps.length) {
      const cv = cityVerdict(s);
      const overnight = overnightOutlook(s);
      if (cv) {
        aside = boardAside(cv, ramps, s.outlook.generated_at);
        verdict = { headline: cv.headline, subline: cv.detail };
      } else if (overnight) {
        verdict = { headline: 'Driving is done for today', subline: overnight.detail || overnight.headline };
      }
    }
    verdict ??= buildVerdict({
      ramps,
      tide: s.tide,
      sunset: solarEvents(s.now).sunset,
      now: s.now,
      dataAgeMs: s.stale ? s.dataAgeMs : null,
    });
    $('#summary-city').textContent = titleCase(s.selectedCity);
    $('#summary').disabled = !ramps.length;
    $('#verdict-headline').textContent = ramps.length ? verdict.headline : 'Waiting for ramps';
    $('#verdict-subline').textContent = ramps.length ? verdict.subline : '';
    $('#verdict-aside').textContent = aside;
    $('#verdict-aside').hidden = !aside;
  }

  function updateStats(s) {
    const report = s.outlook?.surf_report;
    const surf = s.outlook?.surf;
    const period = s.weather?.forecast?.[0];
    const [headline, aside] = splitSurf(report?.line);
    const end = headline.endsWith('.');
    $('#surf-title').innerHTML = escapeHTML(end ? headline.slice(0,-1) : headline) + (end ? '<span>.</span>' : '');
    $('#surf-line').textContent = aside;
    const observed = Date.parse(report?.observed_at || surf?.observed_at);
    $('#observation').textContent = Number.isFinite(observed) ? '·  Buoy read at ' + sinceString(new Date(observed), s.now) : '';
    const readings = [];
    if (Number.isFinite(surf?.wave_height_ft)) readings.push(surf.wave_height_ft.toFixed(1) + ' <small>ft</small>');
    if (Number.isFinite(surf?.dominant_period_s)) readings.push(Math.round(surf.dominant_period_s) + ' <small>s</small>');
    $('#offshore').innerHTML = readings.join(' · ') || '—';
    const wind = windReading(period?.wind_direction, period?.wind_speed);
    const link = $('#wind-link');
    const description = 'Wind forecast · ' + wind.description;
    // The clock updates independently. Keep the same SVG between readings.
    if (link.title !== description) {
      link.title = description;
      link.setAttribute('aria-label', description);
      $('#bearing').innerHTML = windIcon(wind.angle) || icon('wind', 38);
      $('#wind-label').textContent = wind.label;
      $('#wind').innerHTML = escapeHTML(wind.value).replace(/ mph$/, ' <small>mph</small>');
    }
    $('#water').textContent = s.tide?.water_temp_avg == null ? '—' : Math.round(s.tide.water_temp_avg) + '°';
    $('#risk strong').textContent = report?.rip_risk || '—';
    $('#risk').dataset.level = report?.rip_risk?.toLowerCase() || '';
    const sunset = solarEvents(s.now).sunset;
    const temp = period ? `<span>${icon(period.is_daytime ? 'sun' : 'moon',24)}
      <small>${period.is_daytime ? 'High' : 'Low'}</small>${escapeHTML(period.temperature)}°</span>` : '';
    for (const el of root.querySelectorAll('.temperatures')) {
      el.innerHTML = temp + (sunset ? `<span>${icon('sunset',24)}<small>Sunset</small>${clock(sunset).replace(' PM','')}</span>` : '');
    }
  }

  function updateTideSection(s) {
    const width = $('#wave-chart').clientWidth;
    const print = JSON.stringify([s.tide?.predictions, s.chart?.high_low, s.chart?.tomorrow_high_low,
      Math.floor(s.now.getTime() / 60000), width]);
    if (prints.tide === print || !width) return;
    prints.tide = print;
    $('#wave-chart').innerHTML = horizonChart(s.tide, s.chart, +s.now, width);
    if (!s.tide?.predictions?.length) return;
    const next = nextExtreme(s.tide, s.now);
    const dir = (next ? next.type === 'H' : tideIsRising(s.tide)) ? 'Rising' : 'Dropping';
    $('#tide-note').textContent = next ? `${dir} · next ${next.label.toLowerCase()} ${clock(next.time)}` : dir;
    $('#tide-extremes').innerHTML = s.tide.predictions.slice(0, 4).map(p => `
      <div class="tide-extreme">
        <div class="ex-label">${p.type === 'H' ? 'High' : 'Low'}</div>
        <div class="ex-time">${clock(new Date(p.time))}</div>
        <div class="ex-height">${p.height == null ? '' : p.height.toFixed(1) + ' ft'}</div>
      </div>`).join('');
  }


  function updateForecast(s) {
    const forecast = s.weather?.forecast;
    if (!forecast?.length) return;
    const print = forecast.slice(0, 6).map((p) => p.name + p.temperature).join('|');
    if (prints.forecast === print) return;
    prints.forecast = print;

    $('#forecast-grid').innerHTML = forecast.slice(0, 6).map((p) => `
      <div class="forecast-cell">
        <div class="fc-name">${escapeHTML(p.name)}</div>
        <div class="fc-temp">${p.temperature}°</div>
        <div class="fc-desc">${escapeHTML(p.short_description || '')}</div>
      </div>
    `).join('');
  }

  function updateWeekend(s) {
    const wk = s.weekend;
    $('#weekend-section').hidden = !wk?.days?.length;
    if (!wk?.days?.length) return;
    const print = wk.generated_at + ':' + wk.days.map((d) => d.date + d.verdict).join('|');
    if (prints.weekend === print) return;
    prints.weekend = print;

    $('#weekend-headline').textContent = wk.headline || '';
    $('#weekend-note').textContent = `Next ${wk.days.length} days`;
    $('#weekend-days').style.setProperty('--wk-count', String(wk.days.length));
    $('#weekend-days').innerHTML = wk.days.map((d) => {
      const temp = d.high_temp_f != null
        ? `${Math.round(d.high_temp_f)}°${d.feels_like_f != null ? ` (feels ${Math.round(d.feels_like_f)}°)` : ''}`
        : null;
      const attrs = [
        temp,
        d.rain_chance_pct != null ? `${Math.round(d.rain_chance_pct)}% rain` : null,
        d.wind_label || null,
      ].filter(Boolean).join(' · ');
      return `
      <div class="wk-day${d.is_weekend ? ' wk-weekend' : ''}" data-verdict="${escapeHTML(d.verdict)}">
        <div class="wk-top">
          <span class="wk-name">${escapeHTML(d.weekday.slice(0, 3))}</span>
          <span class="wk-pill">${escapeHTML(d.verdict.replace('_', ' '))}</span>
        </div>
        <p class="wk-line">${escapeHTML(d.headline)}</p>
        ${d.why ? `<p class="wk-why">${escapeHTML(d.why)}</p>` : ''}
        ${d.best_window && !d.headline.includes(d.best_window.label) ? `<p class="wk-window">Best stretch ~${escapeHTML(d.best_window.label)}</p>` : ''}
        ${attrs ? `<div class="wk-attrs">${escapeHTML(attrs)}</div>` : ''}
      </div>`;
    }).join('');
  }

  function updateChanges(s) {
    const entries = s.activity;
    if (!entries?.length) return;
    const print = entries[0]?.recorded_at + ':' + entries.length;
    if (prints.changes === print) return;
    prints.changes = print;

    $('#changes-body').innerHTML = entries.slice(0, 8).map((e) => `
      <tr>
        <td class="col-time">${escapeHTML(sinceString(new Date(e.recorded_at), store.state.now))}</td>
        <td class="col-name">${escapeHTML(prettyRampName(e.ramp_name || e.access_id))}</td>
        <td>${escapeHTML(statusWord(e.access_status))}</td>
      </tr>
    `).join('');
  }

  function updateCam(s) {
    const camera = pickCamera(s.cameras, s.selectedCameraId);
    // pickCamera stepped over a dark default for us. Record that choice so it
    // holds for the session: the roster refreshes on every poll, and without
    // this the default coming back online would yank the video to a different
    // beach mid-watch. store.set notifies synchronously, so the nested call
    // renders and this one steps aside.
    if (camera && !s.selectedCameraId && camera.id !== s.cameras?.default_id) {
      store.set({ selectedCameraId: camera.id });
      return;
    }
    const source = camSource(camera, s.config?.video_stream_url);
    const section = $('#cam-section');
    const scenario = new URLSearchParams(location.search).get('scenario');
    const available = !!(source.url || source.stillUrl || scenario === 'camoff');
    for (const btn of root.querySelectorAll('[data-gallery], [data-step]')) {
      btn.disabled = !available || (s.cameras?.cameras?.length || 0) < 2;
    }
    $('#playback').hidden = !source.url || scenario === 'camoff';
    if (!available) {
      if (section.classList.contains('expanded')) $('#expand-camera').click();
      section.setAttribute('hidden', '');
      return;
    }
    section.removeAttribute('hidden');
    const camName = camera?.name || titleCase(s.selectedCity);
    $('#cam-name').textContent = camName;
    $('#cam-still').alt = `Latest photo from the ${camName} cam`;
    $('#cam-offline-title').textContent = `${camName} cam offline`;

    updateCamTabs(s, camera);

    const elements = {
      frame: $('.cam-frame'),
      video: $('#cam-video'),
      still: $('#cam-still'),
      mode: $('#cam-mode'),
      offline: $('#cam-offline'),
      offlineNote: $('#cam-offline-note'),
    };
    if (!elements.video.dataset.bound) {
      elements.video.dataset.bound = '1';
      mountCam(elements, source, {
        forceOffline: scenario === 'camoff',
        resolveUrl: camResolveUrl,
      });
    } else if (scenario !== 'camoff') {
      setCamSource(source);
    }
  }

  /** The cam switcher chips; hidden until the roster has a second camera. */
  function updateCamTabs(s, activeCamera) {
    const tabs = $('#cam-tabs');
    const cams = s.cameras?.cameras || [];
    if (cams.length < 2) {
      tabs.setAttribute('hidden', '');
      return;
    }
    tabs.removeAttribute('hidden');

    const print = cams.map((c) => c.id + ':' + (camSelectable(c) ? 1 : 0)).join('|')
      + '@' + (activeCamera?.id || '');
    if (prints.camTabs === print) return;
    prints.camTabs = print;

    tabs.innerHTML = cams.map((c) => `
      <button class="cam-tab" data-cam="${escapeHTML(c.id)}"
        aria-pressed="${c.id === activeCamera?.id}" ${camSelectable(c) ? '' : 'disabled'}>
        ${escapeHTML(c.name)}
      </button>
    `).join('');
  }

  /** Playback-failure recovery: re-fetch the roster, replay the selected cam. */
  async function camResolveUrl() {
    const roster = await loadCameras();
    store.set({ cameras: roster });
    return camSource(pickCamera(roster, store.state.selectedCameraId)).url;
  }

  return { mount, unmount };
}
