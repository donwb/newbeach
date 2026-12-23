// Forecast compass points name the source. The arrow follows the air, north up.
const windPoints = 'N NNE NE ENE E ESE SE SSE S SSW SW WSW W WNW NW NNW'.split(' ');
const spoken = [
  'north', 'north northeast', 'northeast', 'east northeast',
  'east', 'east southeast', 'southeast', 'south southeast',
  'south', 'south southwest', 'southwest', 'west southwest',
  'west', 'west northwest', 'northwest', 'north northwest',
];

export function bearing(direction) {
  const index = windPoints.indexOf(direction?.trim().toUpperCase());
  return index < 0 ? null : 22.5 * index;
}

export function windReading(direction, speed) {
  const raw = speed?.trim() || '';
  const from = direction?.trim().toUpperCase();
  const source = bearing(from);
  if (from === 'CALM' || /^(calm|0|0 mph|0 to 0 mph)$/i.test(raw)) {
    return { label: 'Wind', value: 'Calm', description: 'Calm' };
  }
  const value = raw.replace(' to ', '–') || '—';
  if (!raw || source == null) {
    const variable = raw && (from === 'VRB' || from === 'VARIABLE');
    return { label: variable ? 'Wind varies' : 'Wind', value,
      description: variable ? 'Variable, ' + raw : raw || 'Unavailable' };
  }
  const angle = (source + 180) % 360;
  const to = windPoints[angle / 22.5];
  const travel = 'From ' + spoken[source / 22.5] + ' toward ' + spoken[angle / 22.5];
  return { angle, from, to, label: 'Wind to ' + to, value, description: travel + ', ' + raw };
}

// Keep the arrow steady. Only the two side strokes move.
export function windIcon(angle) {
  if (!Number.isFinite(angle)) return '';
  return `<svg class="wind-flow" viewBox="0 0 48 48" aria-hidden="true" fill="none"
    stroke="currentColor" stroke-width="3" stroke-linecap="round" stroke-linejoin="round">
    <g transform="rotate(${angle} 24 24)">
      <path d="M24 42V5M12 17L24 5 36 17" stroke-width="3.5"/>
      <path class="gust" d="M7 32V22"/><path class="gust" d="M41 26V16"/>
    </g></svg>`;
}
