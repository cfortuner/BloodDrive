/* Pass the parsed blooddrive.json object to createBloodMotion. All times in milliseconds. */
(function (root) {
  function createBloodMotion(tokens) {
    const m = tokens.motion;
    const clamp = t => Math.max(0, Math.min(1, t));
    const phase = (ms, duration, delay = 0) => clamp((ms - delay) / duration);
    const ease = t => t*t*(3-2*t);
    function keys(points, time, curve = t => t) {
      const t = clamp(time);
      for (let i=1; i<points.length; ++i) {
        const [x,y] = points[i-1], [u,v] = points[i];
        if (t <= u) return y + (v-y)*curve((t-x)/(u-x));
      }
      return points[points.length-1][1];
    }
    function flight(t) {
      const p=clamp(t)*4, i=Math.min(3,Math.floor(p)), u=p-i, v=1-u;
      const [a,b,c,d]=m.flightSegments[i];
      return v*v*v*a + 3*v*v*u*b + 3*v*u*u*c + u*u*u*d;
    }
    function press(ms) { return keys(m.pressKeys, phase(ms,m.press), ease); }
    function meter(level) {
      const amp=clamp(2*Math.sqrt(Math.max(0,level)/1000));
      return m.meterPeaks.map(peak => 3+peak*amp);
    }
    const segmenter = typeof Intl !== 'undefined' && Intl.Segmenter ?
      new Intl.Segmenter(undefined, {granularity:'grapheme'}) : null;
    function caption(text) {
      const chars=segmenter ? Array.from(segmenter.segment(text),s=>s.segment) : Array.from(text);
      const duration=Math.min(m.maxReveal,Math.max(m.minReveal,m.revealBase+chars.length*m.perGrapheme));
      return {duration, at(ms,reduced=false) {
        const f=keys(m.revealKeys,phase(ms,duration,m.lead));
        return reduced ? text : chars.slice(0,Math.round(f*chars.length)).join('');
      }};
    }
    function sample(ms, reduced=false) {
      const t = reduced ? Infinity : ms;
      const shift=phase(t,m.changeGuide);
      return {
        flight:flight(phase(t,m.glide)), scale:press(t-m.pressDelay),
        enter:1-Math.pow(1-phase(t,m.enter),3),
        opacity:ease(phase(t,m.fadeIn)), change:ease(shift+.2*shift*(1-shift)),
        approach:flight(phase(t,m.approach,m.approachDelay)),
        arrow:phase(t,m.arrow,m.arrowDelay), ring:phase(t,m.ring,m.inkDelay),
        highlight:phase(t,m.highlight,m.inkDelay), box:phase(t,m.box,m.inkDelay)
      };
    }
    return {sample,flight,press,caption,meter,keys,phase,clamp,ease};
  }
  if (typeof module !== 'undefined' && module.exports) module.exports=createBloodMotion;
  else root.createBloodMotion=createBloodMotion;
})(globalThis);
