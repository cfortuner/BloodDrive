const renderers={motion:renderMotion,components:renderComponents,colors:renderColors,typography:renderType,themes:renderThemes,assets:renderAssets};
function visit(){
  const dest=location.hash.slice(1);
  page=Object.hasOwn(renderers,dest)?dest:'motion';
  if(dialog.open)dialog.close();
  const scroll=window.scrollY>$('nav').offsetTop-1 || $('nav').getBoundingClientRect().top<=1;
  resize.disconnect();
  [...activePlayers].forEach(p=>p.pause());gallery=[];
  main.replaceChildren();
  $$('#tabs a').forEach(a=>{
    if(a.hash==='#'+page){
      a.setAttribute('aria-current','page');
      const tabs=$('#tabs');
      if(a.offsetLeft<tabs.scrollLeft || a.getBoundingClientRect().right>tabs.getBoundingClientRect().right)tabs.scrollLeft=a.offsetLeft-24;
    }else a.removeAttribute('aria-current');
  });
  renderers[page]();
  syncMotion();
  if(scroll)window.scrollTo(0,$('.hero').offsetTop+$('.hero').offsetHeight);
}
setTheme(theme);
window.addEventListener('hashchange',visit);
visit();
