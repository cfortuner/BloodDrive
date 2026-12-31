// The Knobs store owns editing, randomization, undo, reset and saved variants.
// Each inspector starts from the repository tokens, never a previous experiment.
import { defineControls, knob } from '@kitlangton/knobs';
import { mountPanel } from '@kitlangton/knobs/panel';

export function createTuner(id, tokens) {
  const m = tokens.motion;
  const range = (label, value, min, max, step = 5, unit = 'ms') =>
    knob(value, {label, min, max, step, unit});

  // Reserve time for the pen to lift and the pointer to settle by 1300 ms.
  const stroke = kind => range('Draw', m[kind], 80,
    1300 - (kind === 'arrow' ? m.arrowDelay : m.inkDelay) - m.releaseDelay - m.release);
  const press = range('Press', m.press, 100, 550);
  const schema = {
    glide: {
      glide: range('Travel', m.glide, 90, 500),
      gap: range('Before press', m.pressDelay - m.glide, 0, 180),
      press
    },
    press: {press},
    ring: {ring: stroke('ring')},
    box: {box: stroke('box')},
    highlight: {
      highlight: stroke('highlight'),
      opacity: range('Marker opacity', Math.round(tokens.materials.markerOpacity * 100), 30, 65, 1, '%')
    },
    arrow: {arrow: stroke('arrow')},
    bar: {enter: range('Entrance', m.enter, 75, 350)},
    change: {changeGuide: range('Handoff', m.changeGuide, 175, Math.min(m.inkDelay, m.arrowDelay))},
    caption: {
      lead: range('Lead', m.lead, 65, 225),
      minReveal: range('Reveal', m.minReveal, 280, Math.min(900, m.maxReveal)),
      hold: range('Hold', m.hold, 300, 1200, 25),
      caretFade: range('Dot fade', m.caretFade, 40, 275)
    },
    lens: {
      lensSpin: range('Rotation', m.lensSpin, .05, 1.5, .01, 'rad/s'),
      lensPulse: range('Breathing', m.lensPulse, 1, 9, .1, 'rad/s')
    },
    wave: {wave: range('Phrase', m.brandStudy.wave, 400, 3000, 25)},
    ripple: {ripple: range('Ripple', m.brandStudy.ripple, 500, 3200, 25)}
  }[id];

  const controls = defineControls('blooddrive-' + id, schema, {
    enabled: true, persist: 'variants', toggleKey: false,
    ship: () => import('@kitlangton/knobs/panel')
  });
  function read() {
    const values = controls.get();
    const next = structuredClone(tokens);
    const {gap, opacity, ...timing} = values;
    Object.assign(id === 'wave' || id === 'ripple' ? next.motion.brandStudy : next.motion, timing);
    if (gap !== undefined) next.motion.pressDelay = next.motion.glide + gap;
    if (id === 'change') next.motion.approach = next.motion.changeGuide - m.approachDelay;
    if (opacity !== undefined) next.materials.markerOpacity = opacity / 100;
    return next;
  }
  return {controls, read};
}

export function mount(container, id, tokens, onTune) {
  const {controls, read} = createTuner(id, tokens);
  const panel = mountPanel(controls, container, {
    title: 'Knobs', theme: tokens.themes[document.documentElement.dataset.bdTheme].light ? 'light' : 'dark',
    density: 'compact', renderer: 'dom', session: false, sound: false, toggleKey: false
  });
  let last;
  function sync() {
    const snapshot = JSON.stringify(controls.get());
    if (snapshot === last) return;
    last = snapshot;
    onTune(read());
  }
  const off = controls.subscribe(sync);
  sync();
  return () => { off(); panel.dispose(); };
}
