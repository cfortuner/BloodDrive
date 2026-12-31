// Specimens are functions of elapsed time. Scrubbing never depends on prior frames.
const artboard = content => `<svg class="drawing" viewBox="0 0 300 144" aria-hidden="true">${content}</svg>`;
const pointer = (w=21)=>`<i class="cursor" style="width:${w}px"></i>`;
const place=(el,x,y,k=1)=>el.style.transform=`translate(${x}px,${y}px) scale(${k})`;
const mix=(a,b,t)=>a+(b-a)*t;
const motionBoard=content=>`<span class="board" aria-hidden="true">${content}</span>`;
const targets=(cx,cy)=>`<g class="target" transform="translate(${cx} ${cy})"><circle r="23" opacity=".22"/><circle r="14" opacity=".47"/><circle r="6" fill="var(--bd-stroke)" stroke="none"/></g>`;
// One set of specimen functions for the gallery, exported element and live inspector.
function makeSpecimens(T) {
const M = createBloodMotion(T), m = T.motion, G = T.geometry;
function glideDemo(host){
  host.innerHTML=artboard(`<path d="M56 105L211 45" class="bd-ink" stroke-dasharray="2 5" stroke-width="1.7"/>
    <circle cx="56" cy="105" r="9" fill="var(--bd-stroke)" opacity=".18"/><circle cx="56" cy="105" r="3.6" fill="var(--bd-stroke)"/>
    ${targets(211,45)}<circle class="pulse bd-ink" cx="211" cy="45"/>`)+pointer(42);
  const p=$('.cursor',host), ring=$('.pulse',host);
  return t=>{
    const {flight,scale}=M.sample(t), k=M.phase(t,m.press,m.pressDelay);
    place(p,53+155*flight,102-60*flight,scale);
    ring.setAttribute('r',7+30*k); ring.style.opacity=k?1-k:0;
  };
}
function voiceDemo(host) {
  host.innerHTML=`<span class="wave">${Array.from({length:49},()=>'<i></i>').join('')}</span>`;
  const bars=$$('i',host);
  const env=x=>Math.exp(-x*x);
  return ms=>{
    const t=M.phase(ms,m.brandStudy.wave), phase=(1-t)*Math.PI*4;
    bars.forEach((b,i)=>{
      const x=(i-24)/24, u=x+.08*Math.sin(phase);
      const w= .94*env((u+.19)*6)+.44*env((u+.54)*7)+.72*env((u-.16)*9)+.35*env((u-.5)*8)+.13*env((u-.8)*8);
      const oscillation=.58+.22*Math.cos(i*.96+phase)+.2*Math.sin(i*2-phase*2);
      const h=5+100*w*oscillation*(.27+.73*M.ease(M.phase(t,.18)));
      b.style.height=h+'px';
      b.style.opacity= .5+.5*(1-Math.abs(x));
    });
  };
}
function ringPath(){
  return Array.from({length:121},(_,i)=>{
    const a=(2.045*i/120-.57)*Math.PI, c=Math.cos(a),s=Math.sin(a);
    const shake=Math.sin(3*a)*.62+Math.cos(5*a)*.28;
    return (i?'L':'M')+(150+(G.ringWidth*.5+shake)*c+.8*s).toFixed(2)+' '+(72+(G.ringHeight*.49+shake)*s-1.25*c).toFixed(2);
  }).join('');
}
const exportKey=`<span class="exportKey">${icon('share',14)}Export</span>`;
const inky={
  ring:[`<path d="${ringPath()}" class="stroke bd-ink" stroke-width="2.7"/>`,exportKey,[216,95]],
  arrow:[`${targets(224,99)}<path d="M111 49Q180 42 213 92" class="stroke bd-ink" stroke-width="2.7"/><path d="M201 87L213 92 212 79" class="wings bd-ink" stroke-width="2.7"/>`,'<span class="bd-chip here">Start here</span>',[230,108]],
  highlight:[`<path d="M${150-G.markerWidth/2} 72h${G.markerWidth}" class="stroke" stroke="var(--bd-marker)" opacity="${T.materials.markerOpacity}" stroke-width="${G.markerHeight}"/>`,'<span class="markText">Quarterly report</span>',[255,88]],
  box:[`<rect x="${150-G.boxWidth/2}" y="${72-G.boxHeight/2}" width="${G.boxWidth}" height="${G.boxHeight}" rx="${G.boxRadius}" class="stroke bd-ink" stroke-width="2.5"/>`,`<span class="fileRow">${icon('file',22)}<span>Project brief<small>PDF &nbsp; 1.2 MB</small></span>${icon('down',15)}</span>`,[252,113]]
};
function inkDemo(host,kind){
  const [path,body,end]=inky[kind];
  host.innerHTML=(kind==='highlight'?artboard(path)+body:body+artboard(path))+pointer(19);
  const s=$('.stroke',host), wings=$('.wings',host), p=$('.cursor',host);
  const len=s.getTotalLength(), wingLength=wings?.getTotalLength();
  s.style.strokeDasharray=len;
  if(wings)wings.style.strokeDasharray=wingLength;
  return t=>{
    const state=M.sample(t), k=state[kind], u=wings?M.clamp(k/.8):k;
    s.style.strokeDashoffset=len*(1-u);
    s.style.opacity=k>0?'':0;
    if(wings)wings.style.strokeDashoffset=wingLength*(1-M.phase(k,.2,.8));
    const pt=s.getPointAtLength(u*len);
    const rest=M.ease(M.phase(t,m.release,inkTime(kind)+m.releaseDelay));
    place(p,mix(mix(120,pt.x,state.approach),end[0],rest),mix(mix(98,pt.y,state.approach),end[1],rest));
    p.style.opacity= M.phase(t,100,60);
  };
}
const captionText='Click Export', cue=M.caption(captionText);
function captionDemo(host) {
  host.innerHTML=`<span class="bd-caption"><span></span><i class="bd-caret"></i></span>`;
  const label=$('.bd-caption span',host), cursor=$('.bd-caret',host);
  return t=>{
    label.textContent=cue.at(t);
    cursor.style.opacity=1-M.phase(t,m.caretFade,m.lead+cue.duration+m.hold);
  };
}
function barDemo(host) {
  host.innerHTML=`<span class="bd-bar"><span style="flex:1;text-align:left">Control computer</span>${icon('mic',19)}</span>`;
  const bar=$('.bd-bar',host);
  return t=>{
    const {enter}=M.sample(t);
    bar.style.transform=`translateY(${(1-enter)*12}px) scale(${.92+enter*.08})`;
    bar.style.opacity=enter;
  };
}
const petalColors=['#FFD3D8','#FF98A3','#FF8594','#FC7E8F','#F97485','#F66A7E','#F26177','#EF5A70','#EB526A','#E64A64','#E2445E','#DE405A','#DB3B57','#D83754','#D53351'];
function lens() {
  return `<span class="lens"><svg viewBox="-30 -30 60 60" aria-hidden="true"><g>${petalColors.map((c,i)=>`<g fill="${c}"><circle r="${13.75-i*.28}"/>${Array.from({length:6},(_,j)=>`<circle transform="rotate(${j*60})" cy="${13.4-i*.43}" r="${13.75-i*.28}"/>`).join('')}</g>`).join('')}</g><path d="M-5 -5L6 -1.3L1 1L-1 6Z" fill="#211419" stroke="#211419" stroke-width="6" stroke-linejoin="round"/></svg></span>`;
}
function lensDemo(host) {
  host.innerHTML=lens();
  const flower=$('svg>g',host);
  return ms=>{
    const t=ms*.001, turn=t*m.lensSpin+.22*Math.sin(t*1.6)+.24;
    flower.setAttribute('transform',`rotate(${turn*180/Math.PI}) scale(${1+.018*Math.sin(t*m.lensPulse)})`);
  };
}
function rippleDemo(host) {
  host.innerHTML=artboard([0,1,2,3].map(()=>'<ellipse cx="150" cy="94" class="bd-ink" stroke-width="1.8"/>').join(''))+'<i class="drop"></i>';
  const drop=$('.drop',host),waves=$$('ellipse',host);
  return t=>{
    const p=M.phase(t,m.brandStudy.ripple);
    drop.style.transform=`translateY(${-32*Math.pow(1-M.phase(p,.24),2)+7*Math.sin(M.phase(p,.48)*Math.PI)}px)`;
    waves.forEach((w,i)=>{
      const v=M.phase(p,.78,.20+i*.135);
      w.setAttribute('rx',116*v);
      w.setAttribute('ry',24*v);
      w.style.opacity=(1-v*.77)*M.phase(v,.1);
    });
  };
}
const inkTime=kind=>(kind==='arrow'?m.arrowDelay:m.inkDelay)+m[kind];
const inkDuration=kind=>inkTime(kind)+m.releaseDelay+m.release;
const inkItem=(id,name,when,how)=>({
  id,name,when,how,source:'scene.blood · ink.blood',fn:host=>inkDemo(host,id),
  duration:inkDuration(id),main:m[id],key:id,fields:['approachDelay','approach',id==='arrow'?'arrowDelay':'inkDelay',id,'releaseDelay','release'],
  still:'Draw the entire mark at once. Park the tip clear of the target.'
});
const clips=[
  {id:'glide',name:'Pointer glide',key:'glide',fn:glideDemo,main:m.glide,duration:m.pressDelay+m.press,fields:['glide','pressDelay','press','flightSegments','pressKeys'],
   when:'Point to a single control. Land the tip first, then press without sliding off the target.',
   how:`Four cubic segments slow the approach. At ${m.pressDelay} ms, compress to ${m.pressKeys[1][1]*100}%, rebound to ${Number((m.pressKeys[2][1]*100).toFixed(2))}% and settle. The dashed path is a guide for this preview.`,
   still:'Place the pointer at the target at normal scale.',source:'cursor.blood · scene.blood'},
  {id:'wave',name:'Voice waveform',fn:voiceDemo,main:m.brandStudy.wave,duration:m.brandStudy.wave,key:'brandStudy.wave',fields:['brandStudy.wave'],study:true,
   when:'Use this decorative signal in an onboarding example or release graphic.',
   how:'A single simulated phrase rises from a narrow line. For real input, use the four-stem meter under Components. Silence should stay still.',
   still:'Use the static waveform only in an illustration.',source:'Brand study'},
  inkItem('ring','Focus ring','Circle one button when its location matters more than the path to it.','A short approach leads into a slightly irregular ellipse. Let the line overlap at the top, then move the pen outside the ring.'),
  {id:'lens',name:'Listening lens',fn:lensDemo,main:m.lensPreview,duration:m.lensPreview,key:'lensPreview',fields:['lensPreview','lensSpin','lensPulse'],
   when:'Show the lens above the compact bar only after audio input is ready.',
   how:'Six lobes turn gently around a stationary pointer. The native lens runs while listening. This preview samples a short interval and enlarges the lens.',
   still:'Keep the lens stationary and the Listening label visible.',source:'bar.blood'},
  {id:'bar',name:'Bar entrance',fn:barDemo,main:m.enter,duration:m.enter,key:'enter',fields:['enter','fadeIn','fadeOut'],
   when:'Bring the command bar into view without pulling focus from the current task.',
   how:'The bar fades in with cubic ease-out. Guidance marks use separate smooth fades. The short rise and scale are a suggested web treatment.',
   still:'Show the complete bar in place.',source:'main.blood · scene.blood'},
  {id:'caption',name:'Caption reveal',fn:captionDemo,main:cue.duration,duration:m.lead+cue.duration+m.hold+m.caretFade,key:'minReveal',fields:['lead','revealBase','perGrapheme','minReveal','maxReveal','hold','caretFade','revealKeys'],
   when:'Give one instruction beside the relevant control. Anchor the left edge while the words arrive.',
   how:`Lead with a dot. Reveal complete graphemes over ${m.revealBase} ms plus ${m.perGrapheme} ms each, clamped to ${m.minReveal}–${m.maxReveal} ms. Hold the dot for ${m.hold} ms and fade it.`,
   still:'Present the whole instruction without a moving dot.',source:'caption.blood'},
  inkItem('arrow','Guidance arrow','Connect an instruction to a distant target when a ring would be ambiguous.','Draw the shaft over the first 80% of the stroke. Stop the tip at the point while the two wings finish.'),
  inkItem('highlight','Text highlight','Mark the exact words someone should read or select.','Sweep one translucent strip behind the text. Leave punctuation and descenders readable.'),
  inkItem('box','Region outline','Group a related set of fields or a whole panel.',`Follow the rounded perimeter at a constant speed. Use a ${G.boxRadius} pt radius on a standard ${G.boxWidth} × ${G.boxHeight} pt region.`),
  {id:'ripple',name:'Contact ripple',fn:rippleDemo,main:m.brandStudy.ripple,duration:m.brandStudy.ripple,key:'brandStudy.ripple',fields:['brandStudy.ripple'],study:true,
   when:'Reserve one contact ripple for a brand reveal or an empty state.',
   how:'A single drop settles before the outer ripples appear. Keep this flourish outside the working overlay.',
   still:'Hold the drop above a still pool.',source:'Brand study'}
];
clips.splice(9,0,
  {id:'change',name:'Guide handoff',main:m.changeGuide,duration:m.changeGuide,key:'changeGuide',fields:['changeGuide'],source:'transitions.blood',
   when:'Move from the last resting position to the beginning of a new mark.',
   how:'Curve inward by up to 18% of the distance, capped at 82 pt. The whole route is drawn here for inspection. In Studio only the short trailing segment is visible.',
   still:'Place the next guide immediately.',
   fn:host=>{
     host.innerHTML=artboard(`<path class="bd-ink" stroke-dasharray="2 5" stroke-width="1.7" d="M51 91Q143 46 242 70"/><circle cx="51" cy="91" r="5" fill="var(--bd-marker)"/>${targets(242,70)}`)+pointer(28);
     return t=>{
       const u=M.sample(t).change, k=2*u*(1-u);
       place($('.cursor',host),49+191*u-3.5*k,89-21*u-34.5*k,1+.11*k);
     };
   }},
  {id:'press',name:'Pointer press',main:m.press,duration:m.press,key:'press',fields:['press','pressKeys'],source:'cursor.blood',
   when:'Signal one click after arriving. Scale about the tip so it stays over the actual control.',
   how:'Smooth each interval between the compression, overshoot and recovery keys. The radiating rings illustrate the point of contact.',
   still:'Leave the pointer at full size without a pulse.',
   fn:host=>{
     host.innerHTML=artboard(targets(131,53))+pointer(56);
     return t=>{
       const p=M.phase(t,m.press);
       place($('.cursor',host),127,49,M.press(t));
       $('.target',host).setAttribute('transform',`translate(131 53) scale(${1+.8*Math.sin(Math.PI*p)})`);
     };
   }}
);
return {clips, inky, exportKey, lens};
}
const {clips, inky, exportKey, lens} = makeSpecimens(T);
