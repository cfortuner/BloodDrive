// The Mac renderer compiles the checked-in result. Node is only needed to update it.
import { readFileSync, writeFileSync } from 'node:fs';
import { strict as assert } from 'node:assert';
import { fileURLToPath } from 'node:url';

process.chdir(fileURLToPath(new URL('..', import.meta.url)));
const file = 'src/design_tokens.blood';
const t = JSON.parse(readFileSync('design/tokens/blooddrive.json', 'utf8'));
const lines = [
  '// Generated from design/tokens/blooddrive.json by node scripts/design-tokens.mjs --write',
  '// Colors are sRGB with trailing alpha. Distances are in points and durations in ms.',
  'namespace drive',
];
function color(name, key) {
  const value = t.pigment[key];
  assert.match(value, /^#[0-9a-f]{6}$/i, 'Invalid pigment ' + key);
  lines.push(`pub const ${name}: u64 = 0x${value.slice(1).toUpperCase()}FF`);
}
function number(name, value) {
  assert.ok(Number.isFinite(value) && value > 0 && !/e/i.test(String(value)), 'Invalid ' + name);
  lines.push(`pub const ${name}: f64 = ${Number.isInteger(value) ? value.toFixed(1) : value}`);
}
function group(title, source, names, suffix = '') {
  lines.push('', '// ' + title);
  for (const key of names) {
    const name = key.replace(/[A-Z]/g, c => '_' + c).toUpperCase();
    number(name + suffix, source[key]);
  }
}

// Only the established native palette and roles cross this boundary.
// Library backgrounds, Oxblood and the two brand studies stay in the preview.
lines.push('');
for (const key of ['wine','coal','scarlet','ruby','rose','blush']) color(key.toUpperCase(), key);
const {studio, paper} = t.themes;
for (const [name,key] of Object.entries({
  BAR_SURFACE:'bar', BAR_EDGE:'border', BAR_CRIMSON:'focus', BAR_HINT:'hint', BAR_LIVE:'live'
})) {
  assert.equal(studio.colors[key], paper.colors[key], 'The native bar uses a shared ' + key);
  color(name, studio.colors[key]);
}
for (const theme of [studio, paper]) {
  const kind = theme.light ? 'LIGHT' : 'DARK';
  const type = t.type[kind.toLowerCase()];
  lines.push('');
  for (const key of ['caption','text','caret']) color(kind + '_' + key.toUpperCase(), theme.colors[key]);
  number(kind + '_SIZE', type.size);
  number(kind + '_LINE', type.line);
}

group('Overlay geometry', t.geometry, [
  'idleWidth','draftWidth','listeningWidth','listeningHeight','barBorder',
  'darkInset','darkHeight','lightInset','lightHeight','pointerRim',
  'ringWidth','ringHeight','boxWidth','boxHeight','boxRadius','markerWidth','markerHeight'
]);
assert.ok(t.materials.markerOpacity <= 1);
number('MARKER_OPACITY', t.materials.markerOpacity);

const m = t.motion;
group('Overlay and pointer', m, ['enter','fadeIn','fadeOut','glide','pressDelay','press','changeGuide'], '_MS');
group('Pen', m, ['approachDelay','approach','arrowDelay','inkDelay','arrow','ring','highlight','box','releaseDelay','release'], '_MS');
group('Caption', m, ['lead','revealBase','perGrapheme','minReveal','maxReveal','hold','caretFade'], '_MS');
group('Lens rates in radians per second', m, ['lensSpin','lensPulse']);
lines.push('', '// Meter peaks in points');
assert.equal(m.meterPeaks.length, 4);
m.meterPeaks.forEach((peak,i) => number('METER_PEAK_' + i, peak));

// These constraints keep the guide handoff continuous and the quiet clock settled.
assert.equal(m.approachDelay + m.approach, m.changeGuide);
assert.ok(m.changeGuide <= Math.min(m.arrowDelay, m.inkDelay));
assert.ok(m.glide <= m.pressDelay && m.minReveal <= m.maxReveal);
assert.ok(m.lead + m.maxReveal + m.hold + m.caretFade < 3900,
  'Captions must finish before the session clock sleeps');
const penEnd = Math.max(m.arrowDelay + m.arrow, m.inkDelay + Math.max(m.ring, m.box, m.highlight));
assert.ok(Math.max(m.pressDelay + m.press, penEnd + m.releaseDelay + m.release) <= 1300,
  'Review the settled frame in guidance.blood before extending a sequence');

const source = lines.join('\n') + '\n';
if (process.argv.length === 3 && process.argv[2] === '--write') {
  writeFileSync(file, source);
  console.log('Updated ' + file);
} else {
  assert.equal(process.argv.length, 2, 'Usage: node scripts/design-tokens.mjs [--write]');
  if (readFileSync(file, 'utf8') !== source) {
    console.error(file + ' is stale. Run node scripts/design-tokens.mjs --write');
    process.exitCode = 1;
  } else {
    console.log('Native design tokens match the kit.');
  }
}
