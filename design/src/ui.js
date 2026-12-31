const root = document.documentElement, main = $('#main'), dialog = $('#detail');
const storage={
  get(k){try{return localStorage.getItem('bd-kit-'+k)}catch{}},
  put(k,v){try{localStorage.setItem('bd-kit-'+k,v)}catch{}}
};
const prefs=matchMedia('(prefers-reduced-motion: reduce)');
let reduced=prefs.matches||storage.get('reduce')==='1', speed=1;
let theme=Object.hasOwn(T.themes,storage.get('theme'))?storage.get('theme'):'studio';
const active=()=>T.themes[theme];
function setTheme(id) {
  theme=root.dataset.bdTheme=$('#theme').value=id;
  storage.put('theme',id);
  $$('#themeCards button').forEach(btn=>{
    const on=btn.dataset.theme===id;
    btn.innerHTML=on?icon('tick')+'Selected':'Use '+T.themes[btn.dataset.theme].name;
    btn.setAttribute('aria-pressed',on);
  });
  if (page==='colors') renderColors();
}
let toastTimer;
function note(s,copiedText) {
  clearTimeout(toastTimer);
  if(dialog.open){
    const button=$('[data-copy]:focus',dialog)||$$('[data-copy]',dialog).find(el=>el.dataset.copy===copiedText);
    if(button){
      button.originalLabel??=button.innerHTML;clearTimeout(button.timer);
      button.innerHTML=icon('tick',15)+'Copied';
      button.timer=setTimeout(()=>button.innerHTML=button.originalLabel,1300);return;
    }
  }
  const el=$('#toast');el.textContent=s;el.classList.add('show');
  toastTimer=setTimeout(()=>el.classList.remove('show'),1850);
}
async function copy(s) {
  try { await navigator.clipboard.writeText(s); }
  catch {
    const box=document.createElement('textarea');
    (dialog.open?dialog:document.body).append(box);
    box.style='position:fixed;left:-200vw;top:0'; box.value=s; box.select();
    const ok=document.execCommand('copy');box.remove();
    if(!ok){ window.prompt('Copy this value',s);return; }
  }
  note('Copied to clipboard',s);
}
function save(name){
  const [mime,b64]=files[name];
  download(name,new Blob([Uint8Array.from(atob(b64),c=>c.charCodeAt(0))],{type:mime}));
}
function download(name,blob){
  const url=URL.createObjectURL(blob);
  const a=document.createElement('a');
  a.href=url;a.download=name==='System.zip'?'BloodDrive-Resources.zip':name;
  document.body.append(a);a.click();a.remove();
  setTimeout(()=>URL.revokeObjectURL(url),60000);
}
const codeButton=(s,label='Copy')=>`<button data-copy="${esc(s)}">${icon('copy',15)}${label}</button>`;

const pageTitle=(s,tools='')=>`<div class="section-head"><h2>${s}</h2>${tools?'<div class="tools">'+tools+'</div>':''}</div>`;
const tabs=['Motion','Components','Colors','Typography','Themes','Assets'];
let page;
$$('[data-icon]').forEach(el=>el.innerHTML=icon(el.dataset.icon));
$('#theme').innerHTML=Object.entries(T.themes).map(([key,t])=>`<option value="${key}">${t.name}</option>`).join('');
$('#theme').onchange=e=>setTheme(e.target.value);
$('#tabs').innerHTML=tabs.map(s=>`<a href="#${s.toLowerCase()}">${icon(s.toLowerCase(),18)}${s}</a>`).join('');
document.addEventListener('click',e=>{
  const b=e.target.closest('button');
  if(!b)return;
  const d=b.dataset;
  if(d.copy!==undefined) copy(d.copy);
  if(d.get) save(d.get);
  if(d.theme) setTheme(d.theme);
});
