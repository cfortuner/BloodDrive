import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import { Script } from 'node:vm';
const require=createRequire(import.meta.url);
process.chdir(fileURLToPath(new URL('..',import.meta.url)));
const T=JSON.parse(readFileSync('tokens/blooddrive.json'));
const a=require('../src/motion.js')(T);
const m=T.motion;
let prev=-1;
for(let i=0;i<=1000;i++){
  const u=a.flight(i/1000);
  assert.ok(u>=prev && u<=1);
  prev=u;
}
for(const [t,value] of m.pressKeys)assert.equal(a.press(t*m.press),value);
assert.equal(a.sample(m.glide).flight,1);
assert.equal(a.sample(-10).flight,0);
assert.equal(a.sample(0,true).scale,1);
for(const k of ['arrow','ring','highlight','box']){
  const delay=k==='arrow'?m.arrowDelay:m.inkDelay;
  assert.equal(a.sample(delay)[k],0);
  assert.equal(a.sample(delay+m[k])[k],1);
  assert.equal(a.sample(0,true)[k],1);
}
assert.deepEqual(a.meter(0),[3,3,3,3]);
assert.deepEqual(a.meter(1000),[8,15,11.5,7]);
const cue=a.caption('á🩸');
assert.equal(cue.duration,m.minReveal);
assert.equal(cue.at(0,true),'á🩸');
assert.equal(a.caption('A'.repeat(500)).duration,m.maxReveal);
for(let i=0;i<555;i++)assert.ok(['','á','á🩸'].includes(cue.at(i)));
const css=readFileSync('tokens/blooddrive.css','utf8');
for(const k of Object.keys(T.themes))assert.ok(css.includes('[data-bd-theme="'+k+'"]'));
const html=readFileSync('index.html','utf8');
assert.ok(!/@@[A-Z]+@@/.test(html));
new Script(html.split('<script>')[1].split('</script>')[0]);
let registered;
new Script(readFileSync('blood-motion.js','utf8')).runInNewContext({
  matchMedia:()=>({matches:false}), HTMLElement:class {},
  customElements:{get(){},define(name){registered=name}}
});
assert.equal(registered,'blood-motion');
const bundle='BloodDrive-Design-Kit.zip';
execFileSync('unzip',['-tq',bundle]);
const names=execFileSync('unzip',['-Z1',bundle],{encoding:'utf8'}).trim().split('\n');
for(const name of names){
  assert.ok(!name.includes('..')&&!name.startsWith('/'));
  assert.deepEqual(execFileSync('unzip',['-p',bundle,name],{maxBuffer:5000000}),readFileSync(name));
}
console.log('Verified motion math, scripts, themes and '+names.length+' packaged files.');
