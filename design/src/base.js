'use strict';
const $ = (s,el=document) => el.querySelector(s);
const $$ = (s,el=document) => [...el.querySelectorAll(s)];
const M = createBloodMotion(T), m = T.motion, G = T.geometry;
const esc = s => String(s).replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('"','&quot;');
const icons = {
  motion:'M3 12h4l3-9 4 18 3-9h4',
  components:'M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 14h7v7h-7z',
  colors:'M12 21a9 9 0 1 1 9-9c0 3-2.1 3.3-4.6 3.3h-1.6c-1.3 0-2 .9-1.4 2.3.8 1.7.2 3.4-1.4 3.4zM7 11h.1m2.8-4h.1m4.9.3h.1m2.1 3.6h.1',
  typography:'M3 6V4h12v2M9 4v16M6 20h6M14 11h7m-3-3v9q0 3 3 3',
  themes:'M21 12A9 9 0 1 1 3 12a9 9 0 1 1 18 0ZM12 3v18A9 9 0 0 0 12 3Z',
  assets:'M2 6a2 2 0 012-2h5l2.4 3H20a2 2 0 012 2v9a2 2 0 01-2 2H4a2 2 0 01-2-2ZM2 10h20',
  download:'M12 3v12m-5-5 5 5 5-5M4 15v4a1 1 0 001 1h14a1 1 0 001-1v-4',
  replay:'M3.5 10a8.5 8.5 0 1 1 .6 5.9 M3.5 4.5V10H9',
  down:'m6 9 6 6 6-6', expand:'M14 4h6v6M10 20H4v-6M20 4l-6 6M4 20l6-6',
  play:'M6.5 4.5c0-.9.7-1.3 1.5-.8l12 7.4q1.4.9 0 1.8L8 20.3c-.8.5-1.5 0-1.5-.8Z',
  pause:'M6 5h4v14H6zm8 0h4v14h-4z', close:'M5 5l14 14M5 19 19 5',
  copy:'M9 8h11v13H9zM15 5V3H4v13h2',
  tick:'m4 13 5 5L20 6', mic:'M9 6a3 3 0 0 1 6 0v6a3 3 0 0 1-6 0zM6 12a6 6 0 0 0 12 0M12 18v3',
  up:'M12 20V4M4 12l8-8 8 8', share:'M12 15V2m-4 4 4-4 4 4M7 10H4v11h16V10h-3',
  file:'M5 3h9l5 5v13H5zM14 3v5h5M9 13h6M9 17h4',
  sliders:'M3 7h4m4 0h10M3 17h10m4 0h4M7 5h4v4H7zM13 15h4v4h-4z',
  code:'m7 6-6 6 6 6m10-12 6 6-6 6M14 3l-4 18',
  image:'M3 4h18v16H3zM3 17l6-6 9 9m-4-5 3-3 4 4M16 8h.2',
  lock:'M6 10h12v11H6zM8 10V7a4 4 0 018 0v3',
  sound:'M3 10v4m4-8v12m5-15v18m5-15v12m4-8v4'
};
function icon(id,size=16) {
  const solid=['play','pause','themes'].includes(id);
  return `<svg class="ico" width="${size}" height="${size}" viewBox="0 0 24 24" fill="${solid?'currentColor':'none'}" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="${solid?1.2:1.7}" aria-hidden="true"><path d="${icons[id]}"/>${id==='colors'?'<path d="M7 11h.1m2.8-4h.1m4.9.3h.1m2.1 3.6h.1" stroke-width="3"/>':''}</svg>`;
}
