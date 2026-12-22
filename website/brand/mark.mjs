// The Seddly mark: one stroke that starts as a speech bubble and whose tail
// swings up into a tick. Something said, then something kept.
//
// This file is the only definition of the mark. `npm run brand` renders every
// platform's icon from it, so change it here and never by hand in a catalog.

/** Drawn on a 1024 grid, centred, stroke only. */
export const MARK_PATH =
  'M664 268H386a130 130 0 0 0-130 130v92a130 130 0 0 0 130 130h16l60 136L768 372';
export const MARK_STROKE = 96;

/** Farthest painted point from the centre of the grid. Used for safe zones. */
export const MARK_RADIUS = 340;

export const COLORS = {
  brand: '#3F4FD6',
  brandTop: '#4C5CE0',
  brandBottom: '#3442C0',
  darkTop: '#1B1D33',
  darkBottom: '#0E0F1C',
  brandOnDark: '#A3ADFF',
};

export const markGroup = (stroke, scale = 1) => `
  <g transform="translate(512 512) scale(${scale}) translate(-512 -512)">
    <path d="${MARK_PATH}" fill="none" stroke="${stroke}" stroke-width="${MARK_STROKE}"
      stroke-linecap="round" stroke-linejoin="round"/>
  </g>`;

/** A full icon as an SVG string. `radius` is on the 1024 grid; 0 is a full-bleed square. */
export function iconSvg({
  top = COLORS.brandTop,
  bottom = COLORS.brandBottom,
  stroke = '#FFFFFF',
  scale = 1,
  radius = 0,
} = {}) {
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">
  <defs><linearGradient id="g" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="${top}"/><stop offset="1" stop-color="${bottom}"/>
  </linearGradient></defs>
  <rect width="1024" height="1024" rx="${radius}" fill="url(#g)"/>${markGroup(stroke, scale)}
</svg>
`;
}
