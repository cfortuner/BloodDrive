import {copyFileSync,existsSync,readFileSync,writeFileSync,readdirSync} from 'node:fs';
import { buildSync } from 'esbuild';
import {execFileSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {basename,extname} from 'node:path';
process.chdir(fileURLToPath(new URL('..',import.meta.url)));
const read = file => readFileSync(file,'utf8');
const t=JSON.parse(read('tokens/blooddrive.json'));
const dash = key=>key.replace(/[A-Z]/g,x=>'-'+x.toLowerCase());
const fields=(o,prefix,unit='')=>Object.entries(o).map(([key,v])=>`  --${prefix}${dash(key)}: ${v}${unit};`).join('\n');
const css=[
  '/* Generated from blooddrive.json. The default theme is Studio. */',':root {',
  fields(Object.fromEntries(t.layout.space.map(n=>[n,n])),'bd-space-','px'),
  fields(t.layout.radius,'bd-radius-','px'),
  fields(t.pigment,'bd-color-'), fields(t.geometry,'bd-','px'),
  fields(Object.fromEntries(Object.entries(t.motion).filter(([k,v])=>typeof v==='number'&&!['lensSpin','lensPulse'].includes(k))),'bd-ms-','ms'),
  fields({ripple:t.motion.brandStudy.ripple,wave:t.motion.brandStudy.wave},'bd-ms-','ms'),
  fields({...t.materials,markerOpacity:t.materials.markerOpacity*100+'%'},'bd-'),
  ...Object.entries(t.type).map(([k,v])=>`  --bd-font-${k}: ${v.weight} ${v.size}px/${v.line}px ${v.family};\n  --bd-track-${k}: ${v.tracking}px;`),
  '}',...Object.entries(t.themes).map(([id,theme])=>{
    const aliases=Object.entries(theme.colors).map(([key,v])=>{
      if(!v.startsWith('#')&&!t.pigment[v])throw new Error('Unknown pigment '+v);
      return [key,v.startsWith('#')?v:'var(--bd-color-'+v+')'];
    });
    return (id==='studio'?':root, ':'')+'[data-bd-theme="'+id+'"] {\n'+fields(Object.fromEntries(aliases),'bd-')+'\n'+fields(theme.kit,'bd-kit-')+'\n}';
  }),''
].join('\n');
writeFileSync('tokens/blooddrive.css',css);
const alias=Object.keys(t.themes.studio.kit).map(k=>'--'+k+':var(--bd-kit-'+k+')').join(';');
// In the app repo, refresh shared assets. The exported kit already includes them.
if (existsSync('../scripts/design-tokens.mjs')) {
  copyFileSync('../Resources/AppIcon.svg','assets/AppIcon.svg');
  copyFileSync('../LICENSE','assets/Studio-LICENSE.txt');
}
const assets=readdirSync('assets').filter(x=>!x.startsWith('.')).sort().map(x=>'assets/'+x);
const mime={svg:'image/svg+xml',webp:'image/webp',css:'text/css',json:'application/json',ttf:'font/ttf',js:'text/javascript'};
const encode=file=>[mime[extname(file).slice(1)]||'text/plain',readFileSync(file).toString('base64')];
const files=Object.fromEntries(assets.map(file=>[basename(file),encode(file)]));
const url=name=>'data:'+files[name].join(';base64,');
const resources=['README.md',...assets,'tokens/blooddrive.json','tokens/blooddrive.css','src/components.css','src/motion.js','blood-motion.js'];
const zip=paths=>execFileSync('zip',['-q','-X','-',...paths],{maxBuffer:20000000});
const common=css+'[data-bd-theme]{'+alias+'}\n'+read('src/components.css');
const specimens=read('src/specimens.css');
const skin=common.replaceAll(':root',':host')+
  ':host{--pointer-image:url("'+url('Pointer.svg')+'");--drop:url("'+url('Drop.svg')+'");--sans:-apple-system,BlinkMacSystemFont,Arial,sans-serif}'+
  read('src/element.css')+specimens;
const scripts=names=>names.map(f=>read('src/'+f+'.js')).join('\n');
const element=['/* BloodDrive • studio adaptations covered by assets/Studio-LICENSE.txt */',
  '(()=>{ const T='+JSON.stringify(t)+', skin='+JSON.stringify(skin)+';',
  'const createBloodMotion = (()=>{const module={exports:{}};',read('src/motion.js'),'return module.exports;})();',
  scripts(['base','specimens','element']), '})();'].join('\n');
writeFileSync('blood-motion.js',element);
for(const file of resources)files[basename(file)]=encode(file);
files['System.zip']=['application/zip',zip(resources).toString('base64')];
// Bundle the real DOM panel into the offline preview only. Neither the
// native application nor the reusable blood-motion element needs Knobs.
const panel=buildSync({
  absWorkingDir:process.cwd(),entryPoints:['src/tune.mjs'],bundle:true,format:'iife',globalName:'KitPanel',
  target:'es2022',minify:true,write:false,legalComments:'inline'
}).outputFiles[0].text;
const notices=['knobs','rolling-number'].map(name=>
  '/* @kitlangton/'+name+'\n'+read('node_modules/@kitlangton/'+name+'/LICENSE')+'*/'
).join('\n');
const js=[notices,panel,scripts(['motion','base','ui','specimens','player','sections','main'])].join('\n');
const data={ART:url('ruby.webp'),POINTER:url('Pointer.svg'),DROP:url('Drop.svg'),FONT:url('Anton-Regular.ttf'),
  TOKENS:JSON.stringify(t),FILES:JSON.stringify(files),
  CSS:common+read('src/kit.css')+specimens,JS:js};
const html=read('src/shell.html').replace(/@@([A-Z]+)@@/g,(_,k)=>data[k]);
writeFileSync('index.html',html);
const source=['src','tools'].flatMap(dir=>readdirSync(dir).filter(x=>!x.startsWith('.')).sort().map(x=>dir+'/'+x));
writeFileSync('BloodDrive-Design-Kit.zip',zip([...new Set(['index.html','package.json','package-lock.json',...resources,...source])]));
console.log('Built standalone index and design kit',t.version);
