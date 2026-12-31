const cap=s=>s.charAt(0).toUpperCase()+s.slice(1);
const segmented=(list,name)=>`<div class="segments" role="group" aria-label="${name}">${list.map((s,i)=>`<button data-value="${s}" aria-pressed="${i===0}">${cap(s)}</button>`).join('')}</div>`;
function selectOne(group,key){
  $$('button',group).forEach(b=>b.setAttribute('aria-pressed',b.dataset.value===key));
}
const stateInfo={
  idle:'Type to expand the bar, or press the mic to preview voice input.',
  draft:'Edit the draft. Press Return to preview a response or Escape to reset.',
  listening:'The lens appears when input is ready. Keep Stop within reach.',
  working:'Keep the task in the chip. Stop returns to the idle state.',
  watching:'Make screen observation explicit with a live indicator, text and a stop button.',
  controlling:'Keep the control state visible for the entire action. Stop ends the preview.'
};
const stop=`<button type="button" class="bd-action bd-stop" aria-label="Stop preview" title="Stop"></button>`;
const mic=`<button type="button" class="microphone" aria-label="Preview listening" title="Preview listening">${icon('mic',19)}</button>`;
function renderComponents(){
  main.innerHTML=pageTitle('Components',reduceControl())+
    `<div class="panel" id="barPanel">
       <div class="panel-heading between"><h3>Command bar</h3>${segmented(Object.keys(stateInfo),'Command bar state')}</div>
       <div class="mesh" id="barScene"></div>
       <div class="panel-info between"><div aria-live="polite"><code id="size"></code><p id="hint"></p></div><span id="barCopy"></span></div>
     </div>
     <div class="duo">
       <div class="panel" id="annotation">
        <div class="panel-heading between"><h3>Guidance</h3>${segmented(['ring','arrow','highlight','box'],'Ink tool')}</div>
        <div class="mesh">${motionBoard('')}</div>
        <div class="panel-info between"><div><code id="inkSpec"></code><p id="inkUse"></p></div><button class="circle" id="inkPlay" aria-label="Replay annotation">${icon('replay')}</button></div>
       </div>
       <div class="panel"><div class="panel-heading between"><h3>Voice meter</h3><code>4 stems</code></div>
         <div class="mesh" id="meterScene"><div class="bd-bar"><span class="bd-label">Listening</span><span class="bd-meter">${'<i></i>'.repeat(4)}</span>${stop}</div></div>
         <div class="panel-info"><label class="meterControl">Input level<input type="range" aria-label="Simulated input level" min="0" max="1000" value="125" id="level"><output id="reading"></output></label>
         <p>At silence each stem rests at 3 pt. Constant input holds still.</p></div>
       </div>
     </div>
     <div class="panel">
       <div class="panel-heading between"><h3>Caption styles</h3>${codeButton('<span class="bd-caption">Select Export</span>','Copy HTML')}</div>
       <div class="duo captions">${['studio','paper'].map((k,i)=>`<div data-bd-theme="${k}" class="mesh"><span class="bd-caption">Select Export</span><small>${i?'Light':'Dark'} · ${T.type[i?'light':'dark'].size} / ${T.type[i?'light':'dark'].line} pt</small></div>`).join('')}</div>
     </div>
     <div class="duo specs">
       <div class="panel">
         <div class="between"><h3>Surfaces</h3><small>Studio</small></div>
         ${['bar','focus','chip'].map(k=>`<button data-copy="var(--bd-${k}-shadow)" title="Copy shadow variable"><span class="surfaceSample" style="box-shadow:var(--bd-${k}-shadow)"></span><span>${cap(k)} shadow<small>${T.materials[k+'Shadow']}</small></span>${icon('copy',15)}</button>`).join('')}
       </div>
       <div class="panel">
         <div class="between"><h3>Spacing</h3><small>Proposed scale</small></div>
         <div class="scale">${T.layout.space.map(n=>`<button data-copy="var(--bd-space-${n})" title="Copy --bd-space-${n}"><i style="height:${n*2}px"></i>${n}</button>`).join('')}</div>
         <p>Use this scale for supporting layouts. Keep native controls at their measured sizes.</p>
       </div>
     </div>
     <p class="footnote">These controls simulate Studio locally. They never record audio, view the screen or issue commands. Dimensions are in points before fitting to the preview.</p>`;
  const scene=$('#barScene'), states=$('#barPanel .segments');
  let draft='Show me how to export this file', state;
  function setState(next,focus=false){
    state=next;
    selectOne(states,next);
    const compact=next==='listening', editable=['idle','draft'].includes(state);
    const bar=`<form class="bd-bar" data-state="${next}">
      ${editable?`<input aria-label="Demo command" placeholder="Control computer" value="${next==='draft'?esc(draft):''}">${mic}<button type="submit" class="bd-action submit" aria-label="Preview response">${icon('up',15)}</button>`:
       compact?'Listening'+stop:`${next==='working'?'':'<i class="liveDot"></i>'}<span class="bd-label">${next==='working'?'Talk or type':cap(next)+' · Stop'}</span>${mic}${stop}`}
     </form>`;
    scene.innerHTML=`<div class="barStack">${compact?lens():''}${bar}${next==='working'?'<span class="bd-chip task">Finding Export…</span>':''}</div>`;
    const input=$('input',scene),form=$('form',scene);
    const describe=()=>{
      const w=compact?G.listeningWidth:state==='draft'?G.draftWidth:G.idleWidth;
      $('#size').textContent=cap(state)+'  ·  '+w+' × '+(compact?G.listeningHeight:G.barHeight)+' pt';
      $('#hint').textContent=stateInfo[state];
      const sample=form.cloneNode(true);
      if(editable)$('input',sample).removeAttribute('value');
      $('#barCopy').innerHTML=codeButton(sample.outerHTML,'Copy HTML');
    };
    describe();
    if(input){
      if(focus){input.focus();input.setSelectionRange(input.value.length,input.value.length)}
      input.oninput=()=>{
        draft=input.value;
        state=form.dataset.state=draft?'draft':'idle';selectOne(states,state);describe();
      };
      form.onsubmit=e=>{e.preventDefault();if(input.value.trim())setState('working')};
    }
    const listen=$('.microphone',scene),end=$('.bd-stop',scene);
    if(listen)listen.onclick=()=>setState('listening');
    if(end)end.onclick=()=>setState('idle');
  }
  setState('idle');
  states.onclick=e=>{
    const b=e.target.closest('button');if(!b)return;
    if(b.dataset.value==='draft'&&!draft)draft='Show me how to export this file';
    setState(b.dataset.value,b.dataset.value==='draft');
  };
  scene.onkeydown=e=>{if(e.key==='Escape')setState('idle')};
  const annot=$('#annotation'),inkTools=$('.segments',annot);
  resize.observe($('.mesh',annot));
  let pen;
  function setInk(id,play){
    pen?.pause();
    const c=clips.find(clip=>clip.id===id);
    selectOne(inkTools,id);
    pen=player($('.board',annot),c);
    $('#inkSpec').textContent={ring:`${G.ringWidth} × ${G.ringHeight} pt`,arrow:'80% shaft · 20% wings',
      highlight:`${G.markerWidth} × ${G.markerHeight} pt · ${T.materials.markerOpacity*100}% opacity`,
      box:`${G.boxWidth} × ${G.boxHeight} pt · ${G.boxRadius} pt radius`}[id];
    $('#inkUse').textContent=c.when;
    if(play)pen.play();
  }
  setInk('ring',false);
  inkTools.onclick=e=>{const b=e.target.closest('button');if(b)setInk(b.dataset.value,true)};
  $('#inkPlay').onclick=()=>pen.play();
  const level=$('#level');
  level.oninput=()=>{
    const heights=M.meter(+level.value);
    $$('.bd-meter i').forEach((stem,i)=>stem.style.height=heights[i]+'px');
    $('#reading').value=level.value+' / 1000';
    $('#meterScene .bd-label').textContent=+level.value?'Listening':'Silent';
  };
  level.oninput();
  $('#meterScene .bd-stop').onclick=()=>{level.value=0;level.oninput()};
  $('#meterScene .bd-stop').setAttribute('aria-label','Set meter to silence');
}
const getButton=(key,label,ic='download')=>`<button data-get="${key}">${icon(ic,15)}${label}</button>`;
const resolveColor=v=>T.pigment[v]||v;
function luminance(hex){
  const c=hex.slice(1).match(/../g).map(v=>parseInt(v,16)/255).map(x=>x<=.04045?x/12.92:((x+.055)/1.055)**2.4);
  return .2126*c[0]+.7152*c[1]+.0722*c[2];
}
function ratio(a,b){
  const u=luminance(a),v=luminance(b);
  return ((Math.max(u,v)+.05)/(Math.min(u,v)+.05)).toFixed(2);
}
function renderColors(){
  const colors=active().colors;
  const palette=Object.entries(T.pigment).map(([name,hex])=>`<article class="panel">
    <button class="paint" style="background:${hex};color:${luminance(hex)>.3?'#151114':'white'}" data-copy="${hex}" aria-label="Copy ${name} hex">${icon('copy',17)}</button>
    <div class="between"><div><h3>${cap(name)}</h3><small>${hex}</small></div><button class="circle" data-copy="var(--bd-color-${name})" aria-label="Copy ${name} CSS variable" title="Copy CSS variable">${icon('code')}</button></div>
  </article>`).join('');
  main.innerHTML=pageTitle('Color palette',getButton('blooddrive.css','CSS')+getButton('blooddrive.json','JSON'))+
    `<div class="palette">${palette}</div>
     <p class="footnote">Select a swatch to copy the hex value. Use the code icon to copy its CSS variable.</p>`+
    pageTitle(active().name+' roles')+`<div class="duo roles"><div class="panel">${Object.entries(colors).map(([name,v])=>`<button data-copy="var(--bd-${name})" title="Copy CSS variable"><i style="background:${resolveColor(v)}"></i><code>--bd-${name}</code><small>${resolveColor(v)}</small>${icon('copy',14)}</button>`).join('')}</div>
     <div class="panel contrast"><h3>Text contrast</h3><p>Ratios use the solid sRGB fills for the current theme. Aim for at least 4.5∶1 for small text.</p>
     ${[['text','caption','Caption'],['live','bar','Active session'],['hint','bar','Placeholder'],['caret','caption','Caret']].map(([a,b,label])=>{
       const bg=resolveColor(colors[b]),fg=resolveColor(colors[a]);
       return `<div class="between samplePair"><span style="background:${bg};color:${fg}">${label}</span><code>${ratio(fg,bg)}∶1</code></div>`;
     }).join('')}<p>Use ruby for the pointer body, scarlet for directional ink and rose for the caption dot. A live session always includes a written state.</p></div></div>`;
}
function renderType(){
  const samples=['BloodDrive','SHOW ME WHERE','Choose a window to share.','Click Export to continue.','Control computer','Watching · Stop',`RUBY   /   ${T.pigment.ruby}   /   ${m.glide} MS`];
  main.innerHTML=pageTitle('Typography',getButton('Anton-Regular.ttf','Anton')+getButton('OFL.txt','License'))+
    `<div class="typeEdit"><input type="text" id="try" aria-label="Preview text" placeholder="Type to preview the scale…" maxlength="140"><button id="resetType">Reset</button></div>
    <div class="panel typeList">${Object.entries(T.type).map(([key,v],i)=>`<div class="typeRow">
      <div><h3>${v.name}</h3><p>${v.use}</p><small>${v.origin} · ${v.family.split(',')[0].replace('-apple-system','System UI')}</small></div>
      <div class="typeDemo" style="--size:${v.size}px;--track:${v.tracking}px;font:var(--bd-font-${key});letter-spacing:var(--bd-track-${key})">${samples[i]}</div>
      <div class="between"><small>${v.size} / ${v.line} pt<br>${v.tracking} pt track</small><button class="circle" title="Copy CSS" aria-label="Copy ${v.name} CSS" data-copy="font: var(--bd-font-${key}); letter-spacing: var(--bd-track-${key});">${icon('copy',15)}</button></div>
    </div>`).join('')}</div><p class="footnote">Display and Poster are for brand surfaces. Keep the system font in the overlay. This page uses local font fallbacks outside macOS.</p>`;
  const field=$('#try');
  field.oninput=()=>$$('.typeDemo').forEach((el,i)=>el.textContent=field.value||samples[i]);
  $('#resetType').onclick=()=>{field.value='';field.oninput();field.focus()};
}
function renderThemes(){
  main.innerHTML=pageTitle('Themes')+
   `<div class="grid" id="themeCards">${Object.entries(T.themes).map(([key,t])=>`<div class="panel">
      <div class="themePreview mesh" data-bd-theme="${key}">
        <div class="bd-bar"><i class="liveDot"></i><span class="bd-label">Watching · Stop</span>${icon('mic',17)}<i class="mockStop"></i></div>
        <div class="bd-caption">Select Export</div>
        <div class="themeTarget">${exportKey}${artboard(inky.ring[0])}${pointer(19)}</div>
      </div>
      <div class="themeFoot"><div class="between"><h3>${t.name}</h3><small>${t.type}</small></div>
        <p>${t.use}</p><button data-theme="${key}"></button></div>
    </div>`).join('')}</div>
    <p class="footnote">Studio and Paper describe the existing dark and light captions. The surrounding library colors and Oxblood are proposals. Changing the theme only affects this preview.</p>`+
    pageTitle('Brand studies')+
    `<div class="grid studies">
       <div class="panel"><div class="study liquid"><span>BloodDrive</span></div><div class="themeFoot"><h3>Ruby glass</h3><p>Reserve a single luminous drop for the first view. A dark surface and a sharp rim give it weight. Keep ripples away from text.</p><small>BLOOD · Tomorrow</small></div></div>
       <div class="panel"><div class="study poster"><span>SHOW ME<br>WHERE<span>.</span></span>${pointer(58)}</div><div class="themeFoot"><h3>Impact type</h3><p>Use one short phrase in condensed type. Let the pointer land on the punctuation. One contact is enough.</p><small>BLOODSHOT · Switchblade · Blood-Hex</small></div></div>
       <div class="panel"><div class="study desktop"><div class="window"><span>● ● ●</span><strong>Quarterly report</strong><i></i><i></i><i></i>${exportKey}</div>${pointer(23)}</div><div class="themeFoot"><h3>Deadpan desktop</h3><p>Let the normal UI deliver the joke. Keep the action legible, then give one small detail an outsized reaction. Save the gag for a demo.</p><small>Automations · Darkline · Tear</small></div></div>
    </div>`;
  setTheme(theme);
}
function renderAssets(){
  const pictures=[
    ['Drop.svg','Droplet mark','Proposed · transparent SVG','drop'],
    ['Pointer.svg','Ruby pointer','Studio study · SVG','ptr'],
    ['AppIcon.svg','App icon','Studio original · SVG','app'],
    ['ruby.webp','Ruby glass','Original · 3000 × 1000 WebP','artwork']
  ];
  const docs=[
    ['blooddrive.json','Design tokens','Colors, roles, dimensions, type and motion'],
    ['blooddrive.css','CSS variables','Theme aliases, type styles and durations'],
    ['components.css','Overlay styles','Command bar, caption, chip, meter and ink'],
    ['blood-motion.js','Motion elements','All 12 previews as a standalone web component'],
    ['motion.js','Motion helpers','Timing curves, voice meter and text reveal'],
    ['Anton-Regular.ttf','Anton Regular','Display typeface for brand studies'],
    ['OFL.txt','Font license','Include when redistributing Anton'],
    ['Studio-LICENSE.txt','Studio license','Include with Studio assets and adaptations'],
    ['README.md','Usage guide','Setup, examples, decisions and provenance']
  ];
  main.innerHTML=pageTitle('Assets',getButton('System.zip','Download resources'))+
   `<div class="mosaic">${pictures.map(([file,label,info,klass])=>`<div class="panel"><div class="mesh asset ${klass}"><img src="data:${files[file].join(';base64,')}" alt="${label}"></div>
    <div class="tile-foot"><div><h3>${label}</h3><small>${info}</small></div><button data-get="${file}" class="circle" aria-label="Download ${label}">${icon('download',17)}</button></div>
    </div>`).join('')}</div>`+pageTitle('Developer files')+
    `<div class="panel files">${docs.map(([file,label,info])=>`<div class="row">${icon('file',20)}<div><h3>${label}</h3><small>${file}</small></div><p>${info}</p><button data-get="${file}" aria-label="Download ${file}">${icon('download',15)}<span>Download</span></button></div>`).join('')}</div>
    <p class="footnote">The resource ZIP contains all artwork, tokens, component styles, motion helpers, the typeface, notices and usage guide.</p>`;
}
