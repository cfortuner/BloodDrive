// One-shot previews. Follows OS motion settings. No application state or network.
const quiet=matchMedia('(prefers-reduced-motion: reduce)');
class BloodMotion extends HTMLElement {
  static get observedAttributes(){return ['name','theme','still']}
  constructor(){
    super();
    this.attachShadow({mode:'open'});
    this.shadowRoot.innerHTML='<style>'+skin+'</style><div class="viewport">'+motionBoard('')+'</div>';
    this.viewport=$('.viewport',this.shadowRoot);
    this.board=$('.board',this.shadowRoot);
    this.resize=new ResizeObserver(([{contentRect:r}])=>{
      this.board.style.transform=`scale(${Math.min(r.width/300,r.height/144)})`;
    });
    this.onPreference=()=>{if(this.reduced)this.seek(this.duration)};
  }
  get reduced(){return quiet.matches||this.hasAttribute('still')}
  connectedCallback(){
    this.resize.observe(this.viewport);
    quiet.addEventListener('change',this.onPreference);
    this.setup();
  }
  disconnectedCallback(){
    this.pause();this.resize.disconnect();quiet.removeEventListener('change',this.onPreference);
  }
  attributeChangedCallback(name,old,value){
    if(!this.isConnected||old===value)return;
    if(name==='theme')this.setTheme();
    else if(name==='still')this.onPreference();
    else this.setup();
  }
  setTheme(){
    const key=this.getAttribute('theme');
    this.viewport.dataset.bdTheme=Object.hasOwn(T.themes,key)?key:'studio';
  }
  setup(){
    this.pause();this.setTheme();
    const c=clips.find(item=>item.id===this.getAttribute('name'))||clips[0];
    this.duration=c.duration;
    this.paint=c.fn(this.board);
    this.seek(c.duration);
    if(this.hasAttribute('autoplay'))this.play();
  }
  pause(){cancelAnimationFrame(this.request)}
  seek(ms){
    this.pause();
    if(!this.paint)return;
    this.time=this.reduced?this.duration:Math.max(0,Math.min(this.duration,Number(ms)||0));
    this.paint(this.time);
  }
  play(start=0){
    this.seek(start);
    if(this.reduced||!this.isConnected)return;
    const origin=performance.now()-this.time;
    const update=now=>{
      this.seek(now-origin);
      if(this.time<this.duration)this.request=requestAnimationFrame(update);
      else this.dispatchEvent(new Event('finish'));
    };
    this.request=requestAnimationFrame(update);
  }
}
if(!customElements.get('blood-motion')) customElements.define('blood-motion',BloodMotion);
