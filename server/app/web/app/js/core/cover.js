// A page's banner (CONTRACT §2.1): `preset:<name>`, `nsfile://<id>` or a web picture, plus `#y=0-100`.
import { clamp } from './util.js';
import { fileId } from './files.js';

export const PRESETS = [
  ['gray', '#E4E3E0'], ['brown', '#EADBD1'], ['orange', '#F8DCC4'], ['yellow', '#FBEBB8'], ['green', '#D5EAD6'],
  ['blue', '#D2E3F1'], ['purple', '#E3D9F0'], ['pink', '#F4DCE6'], ['red', '#F6D6D2'],
  ['loft', '#2A3BD6', '#5B7CF5'], ['highlighter', '#FFE14D', '#FFB648'], ['dusk', '#2A3BD6', '#D14D8A'],
  ['sea', '#0F7C8C', '#3B5BDB'], ['meadow', '#2F9E6B', '#B8D96A'], ['ember', '#D9482B', '#F2A93B'],
  ['night', '#14182B', '#2E3560'], ['sand', '#EFE6D2', '#D9C7A3'],
].map(([name, a, b]) => ({ name, label: label(name), group: b ? 'Gradients' : 'Colors', css: b ? `linear-gradient(to bottom right, ${a}, ${b})` : a }));

// Drawn by brand/make-covers.py; the number is the height kept in view when the picture is cropped.
const ART = {
  Geometric: { tiles: 50, ribbons: 50, facets: 50, blocks: 50, overprint: 50, arches: 50 },
  Nature: { ridges: 45, dunes: 46, pines: 86, harbour: 50, valley: 50, poppies: 54 },
  Space: { saturn: 50, eclipse: 50, earthrise: 43, nebula: 45, spiral: 50, starchart: 50 },
};
const picture = (name) => new URL(`../../img/covers/${name}.webp`, import.meta.url).pathname;
export const ARTWORK = Object.entries(ART).flatMap(([group, set]) => Object.entries(set).map(([name, focus]) => ({
  name, label: label(name), group, focus, src: picture(name), thumb: picture(`${name}-thumb`),
})));
export const COVER_GROUPS = ['Geometric', 'Nature', 'Space', 'Colors', 'Gradients'].map((g) => [g, [...ARTWORK, ...PRESETS].filter((p) => p.group === g)]);

function label(name) { return name[0].toUpperCase() + name.slice(1); }

export function parseCover(raw) {
  let s = raw?.trim();
  if (!s) return null;
  let y = 50;
  const m = /^(.*)#y=(\d+(?:\.\d+)?)$/.exec(s);
  if (m) { s = m[1]; y = clamp(Number(m[2]), 0, 100); }
  if (s.startsWith('preset:')) {
    const name = s.slice(7);
    const art = ARTWORK.find((p) => p.name === name);
    if (art) return { base: s, y: art.focus, src: art.src, thumb: art.thumb, preset: true };
    return { base: s, y, css: (PRESETS.find((p) => p.name === name) ?? PRESETS[0]).css, src: null, preset: true };
  }
  const id = fileId(s);
  if (id) return { base: s, y, src: `/api/v1/files/${id}` };
  return /^https?:\/\//.test(s) ? { base: s, y, src: s } : null;
}

export const coverText = (base, y) => (base.startsWith('preset:') || Math.round(y) === 50 ? base : `${base}#y=${Math.round(y)}`);

/** What "Add cover" picks: one of the six geometric artworks, at random. */
export function suggestedCover() {
  const g = ARTWORK.filter((p) => p.group === 'Geometric');
  return `preset:${g[Math.floor(Math.random() * g.length)].name}`;
}
