const activePlayers=new Set();
let animation=0, previousFrame=0;
function frame(now){
  animation=0;
  const delta=Math.max(0,now-previousFrame)*speed;
  previousFrame=now;
  activePlayers.forEach(p=>p.seek(p.t+delta));
  if(activePlayers.size)animation=requestAnimationFrame(frame);
}
function player(host,clip,update){
  const paint=clip.fn(host);
  const p={
    t:0,clip,playing:false,
    seek(t){
      p.t=Math.max(0,Math.min(clip.duration,t));
      if(p.t===clip.duration){activePlayers.delete(p);p.playing=false;}
      paint(p.t);
      update?.(p);
    },
    pause(){activePlayers.delete(p);p.playing=false;update?.(p)},
    play(from=0){
      if(reduced){p.seek(clip.duration);return;}
      p.playing=true;p.seek(from);activePlayers.add(p);
      if(!animation){
        previousFrame=performance.now();animation=requestAnimationFrame(frame);
      }
    }
  };
  p.seek(clip.duration);return p;
}
let gallery=[], inspector, disposePanel;
const resize=new ResizeObserver(entries=>entries.forEach(({target,contentRect:r})=>{
  const board=$('.board',target);
  if(board)board.style.transform=`scale(${Math.min(r.width/300,r.height/144)})`;
}));
const speedMenu=()=>`<label class="picker speed"><select aria-label="Playback speed" class="speedSelect">${[.25,.5,1,1.5,2].map(n=>`<option value="${n}" ${n===speed?'selected':''}>${n}×</option>`).join('')}</select>${icon('down',14)}</label>`;
const reduceControl=()=>`<label class="switch">Reduce motion<input type="checkbox" class="reduce" ${reduced?'checked':''}><span></span></label>`;
const msText=n=>n>=1000?(n/1000)+' s':n+' ms';
function syncMotion(){
  root.dataset.reduce=reduced;
  $$('.reduce').forEach(el=>el.checked=reduced);
  $$('[data-play],#inkPlay, #replay, #toggle,.speedSelect,#scrub').forEach(el=>el.disabled=reduced);
  if(reduced){
    gallery.forEach(p=>p.seek(p.clip.duration));
    [...activePlayers].forEach(p=>p.seek(p.clip.duration));
    if(inspector)inspector.seek(inspector.clip.duration);
  }
}
document.addEventListener('change',e=>{
  if(e.target.matches('.speedSelect')){
    speed=+e.target.value;$$('.speedSelect').forEach(el=>el.value=speed);
  }
  if(e.target.matches('.reduce')){
    reduced=e.target.checked;storage.put('reduce',reduced?'1':'0');syncMotion();
  }
});
prefs.addEventListener('change',()=>{reduced=prefs.matches||storage.get('reduce')==='1';syncMotion()});
function renderMotion(){
  main.innerHTML=pageTitle('Motion library',reduceControl()+speedMenu()+`<button id="replay">${icon('replay')}Replay all</button>`)+
   `<div class="grid">${clips.map((clip,i)=>`<article class="tile">
    <button class="stage" aria-label="Inspect ${clip.name}" data-detail="${i}">
      ${motionBoard('')}<span class="expand">${icon('expand',16)}</span>
    </button>
    <div class="tile-foot"><div><button data-detail="${i}" class="textButton">${clip.name}</button>
    <small>${msText(clip.main)}<span class="bullet"></span>${clip.study?'Brand study':clip.id==='lens'?'Sample':'Studio'}</small></div>
    <button class="circle" aria-label="Play ${clip.name}" data-play="${i}">${icon('play',15)}</button></div>
   </article>`).join('')}</div>
   <p class="footnote">Times refer to the main movement. Open a preview to tune it with Kit Langton’s Knobs and export your settings.</p>`;
  const playAll=()=>gallery.forEach(p=>p.play());
  gallery=$$('.tile',main).map((tile,i)=>{
    const stage=$('.stage',tile), b=$('[data-play]',tile);
    resize.observe(stage);
    let playing=false;
    const p=player($('.board',tile),clips[i],s=>{
      if(playing===s.playing)return;
      playing=s.playing;
      b.innerHTML=icon(playing?'pause':'play',15);
      b.setAttribute('aria-label',(playing?'Pause ':'Play ')+s.clip.name);
    });
    b.onclick=()=>p.playing?p.pause():p.play(p.t===p.clip.duration?0:p.t);
    $$('[data-detail]',tile).forEach(el=>el.onclick=()=>inspect(i));
    return p;
  });
  $('#replay').onclick=playAll;
  syncMotion();
  if(!reduced)playAll();
}
function inspect(i){
  gallery.forEach(p=>p.seek(p.clip.duration));
  const c=clips[i];
  dialog.innerHTML=`<div class="modal-head"><h2 id="detail-title">${c.name}</h2><button id="dismiss" aria-label="Close preview">${icon('close',19)}</button></div>
  <div class="stage">${motionBoard('')}</div>
  <div class="transport"><button class="circle" id="toggle" aria-label="Play"></button>
  <input type="range" aria-label="Sequence position" max="${c.duration}" min="0" step="1" id="scrub">
  <output></output>${speedMenu()}</div>
  <div class="tuner">
    <div id="knobs"></div>
    <div class="between"><small id="experiment">Preview only</small><button id="saveTokens">${icon('download',15)}Save tokens</button></div>
  </div>
  <div class="details">
    <div class="between"><span class="eyebrow">${c.source}</span>${reduceControl()}</div>
    <p id="how"></p><p><b>Reduced motion</b> &nbsp;${c.still}</p>
    <p>This embed uses the original values. To keep a variation, save the token file and rebuild the kit.</p>
    <div class="embed between"><code>&lt;blood-motion name="${c.id}"&gt;</code>${codeButton('<blood-motion name="'+c.id+'" autoplay></blood-motion>','Copy HTML')}</div>
    <div class="snippet"><div class="between"><code>motion.${c.key}</code>${codeButton('','Copy JSON')}</div><pre></pre></div>
  </div>`;
  dialog.showModal();
  resize.observe($('.stage',dialog));
  const change=$('#scrub'), toggle=$('#toggle'),out=$('output',dialog);
  function showTime(p){
    const duration=p.clip.duration;
    change.value=p.t;out.value=`${Math.round(p.t)} / ${duration} ms`;
    const action=p.playing?'pause':p.t===duration?'replay':'play';
    if(action!==toggle.dataset.action){
      toggle.dataset.action=action;
      toggle.innerHTML=icon(action,16);
      toggle.setAttribute('aria-label',action);
    }
  }
  disposePanel=KitPanel.mount($('#knobs'),c.id,T,tokens=>{
    inspector?.pause();
    const tuned=makeSpecimens(tokens).clips[i];
    const subset=Object.fromEntries(tuned.fields.map(key=>['motion.'+key,key.split('.').reduce((v,k)=>v[k],tokens.motion)]));
    if(c.id==='highlight')subset['materials.markerOpacity']=tokens.materials.markerOpacity;
    if(c.id==='change')subset['motion.approach']=tokens.motion.approach;
    const json=JSON.stringify(subset,null,2).replace(/\[\s+([0-9.,\s]+?)\s+\]/g,(_,n)=>'['+n.replace(/\s+/g,' ')+']');
    $('#experiment').textContent=JSON.stringify(tokens)===JSON.stringify(T)?'Original values':'Preview only · edited';
    $('#how').textContent=tuned.when+' '+tuned.how;
    $('.snippet pre',dialog).textContent=json;
    $('.snippet button',dialog).dataset.copy=json;
    $('#saveTokens').onclick=()=>download('blooddrive.json',new Blob([JSON.stringify(tokens,null,2)+'\n'],{type:'application/json'}));
    change.max=tuned.duration;
    inspector=player($('.board',dialog),tuned,showTime);
    inspector.play();
  });
  syncMotion();
  change.oninput=()=>{const t=+change.value;inspector.pause();inspector.seek(t)};
  toggle.onclick=()=>inspector.playing?inspector.pause():inspector.play(inspector.t===c.duration?0:inspector.t);
  $('#dismiss').onclick=()=>dialog.close();
}
dialog.addEventListener('click',e=>{
  const r=dialog.getBoundingClientRect();
  if(e.target===dialog&&(e.clientX<r.left||e.clientX>r.right||e.clientY<r.top||e.clientY>r.bottom))dialog.close();
});
dialog.addEventListener('close',()=>{
  disposePanel?.();disposePanel=null;
  inspector?.pause();inspector=null;
  const stage=$('.stage',dialog);if(stage)resize.unobserve(stage);
  dialog.replaceChildren();
});
