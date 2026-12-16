'use strict';

// Everything is drawn in LCD cells. Feet, hands, head and cable use separate
// phases so the ghost leads with its eyes and the cloth follows the movement.
const ghostLCD = (() => {
  const canvas = document.getElementById('ghost');
  const ctx = canvas.getContext('2d');
  const reduced = matchMedia('(prefers-reduced-motion: reduce)');
  const {sin,cos,round,abs,PI} = Math;
  const cells = new Uint8Array(48*48);
  const idle = ['float','jack','wave','dance','stretch','juggle','nap','dance','jack','peek'];
  let mode='ready', since=performance.now(), last='', surprise=0, level=0;
  const dot=(x,y,v=1)=>{
    x=round(x); y=round(y);
    if(x>=0 && x<24 && y>=0 && y<24) {
      const i=y*96+x*2;
      cells[i]=cells[i+1]=cells[i+48]=cells[i+49]=v;
    }
  };
  function line(x,y,u,v,color=1) {
    const n=Math.max(1,Math.ceil(Math.max(abs(x-u),abs(y-v))));
    for(let i=0;i<=n;i++)dot(x+(u-x)*i/n,y+(v-y)*i/n,color);
  }
  function path(points,color=1) {
    for(let i=2;i<points.length;i+=2)line(points[i-2],points[i-1],points[i],points[i+1],color);
  }
  function box(x,y,w,h,color=1) {
    for(let i=0;i<h;i++)line(x,y+i,x+w-1,y+i,color);
  }
  function star(x,y,t) {
    dot(x,y);
    if(sin(t*7)>0){line(x-1,y,x+1,y);line(x,y-1,x,y+1);}
  }
  function note(x,y) {
    box(x-1,y,2,2);line(x,y,x,y-3);dot(x+1,y-3);
  }
  function phantom(t, x, y, nap, listening){
 const a=cells,p=2*PI*t/8, nod=sin(8*p)*Math.max(0,sin(p*2));
 const eyes=t>1.3&&t<2.6?-2:t>5&&t<6.6?1:0;
 const blink=(t>2.65&&t<2.84)||(t>6.9&&t<7.09);
 function point(x,y,c=1){x=round(x);y=round(y);if(x>=0&&x<48&&y>=0&&y<48)a[y*48+x]=c;}
 function line(x,y,u,v,c=1,w=1){
  const n=Math.ceil(Math.max(abs(x-u),abs(y-v),1));
  for(let j=0;j<=n;j++)for(let i=0;i<w;i++)for(let k=0;k<w;k++)point(x+(u-x)*j/n+i,y+(v-y)*j/n+k,c);
 }
 function stroke(b,c=1,w=1){for(let i=2;i<b.length;i+=2)line(b[i-2],b[i-1],b[i],b[i+1],c,w);}
 function poly(b,c=1){
  for(let y=0;y<48;y++){
   const hits=[];
   for(let i=0,j=b.length-2;i<b.length;j=i,i+=2){
    const x=b[i],z=b[i+1],u=b[j],v=b[j+1];
    if((z>y)!=(v>y))hits.push(x+(y-z)*(u-x)/(v-z));
   }
   hits.sort((x,y)=>x-y);
   for(let i=0;i+1<hits.length;i+=2)for(let x=Math.ceil(hits[i]);x<=hits[i+1];x++)point(x,y,c);
  }
  stroke([...b,b[0],b[1]],c);
 }
 function move(b,dx=x,dy=y){return b.map((n,i)=>n+(i%2?dy:dx));}
 const arm=round(2*sin(4*p)+2*nod), drift=round(2*sin(3*p-1)), tail=round(2*cos(3*p));
 const edge=(b,w=2)=>{poly(b,0);stroke([...b,b[0],b[1]],1,w);};
  const cloak=move([11,19,14,11,19,7,28,6,34,9,37,16,37,23,33,28,32,32,34+drift,38,39+tail,42,29+tail,40,24+tail,44,22+tail,39,15+tail,43,17+tail,37,5+tail,42,10+drift,34,9,29]);
  edge(cloak,1);
  poly(move([11,24,15,28,14,34,7+tail,40,11,33]));
  poly(move([33,26,29,31,28+drift,36,25+tail,42,30+tail,39,36+tail,41,31,35]));
  stroke(move([17,37,22,32,19,38]));stroke(move([24,37,25,33]));
  for(let i=0;i<7;i++)line(14+i+x,25+y+i%2,17+i+x,28+y+i%2,1);
 // The old asymmetric headphones, broad band and separate padded shells.
 stroke(move([9,17,10,11,14,6,19,3,28,3,34,5,39,10,40,17]),1,2);
 stroke(move([12,12,16,7,21,5,28,5,34,8]),1,1);
 for(const d of [0,1]){
  const e=d?36:8;
  poly(move([e,16,e+2,13,e+5,13,e+6,15,e+6,22,e+4,25,e+1,24,e,22]));
  stroke(move([e+1,21,e+1,17,e+3,15]),0);
  line(e+4+x,16+y,e+4+x,22+y,0);
 }
 if(listening){
 // Long sleeve and trailing hem. The hand lifts toward the ear pad.
 const handY=round(2.5*sin(3*p+.9));
 const sleeve=move([13,23,9,26,5,27+handY,2,31+handY,2,34+handY,7,34+handY,13,31,16,28]);
  poly(sleeve,0);stroke(sleeve);
 const touch=move([32,28,35,25,38,23+arm,38,19+arm,40,18+arm,42,20+arm,42,26+arm,39,30+arm,35,32+arm,32,30]);
 edge(touch,1);stroke(move([33,27,36,28,39,24+arm,39,21+arm]));
  const cable=round(sin(3*p-1)*2);
  stroke(move([38,29+arm,40+cable,34,43+cable,36,45,39,44,43,41,44,39,43]));
  stroke(move([39,43,37,41]),1,2);
  line(37+x,41+y,35+x,39+y);
 }
 for(const ex of [20,29]){
  const ex0=ex+eyes+x,ey=14+y+(ex===20?1:0);
  if(nap || blink)line(ex0-1,ey+3,ex0+3,ey+3,1);
  else stroke([ex0-1,ey,ex0+1,ey,ex0+1,ey+4,ex0,ey+5],1,2);
 }
 stroke(move([21,23,24,23,29,21]));
 }
  function render(now) {
    const t=reduced.matches?0:(now-since)/1000;
    let action=mode;
    if(mode==='ready' || mode==='stopped')action=idle[Math.floor(t/4.6)%idle.length];
    if(mode==='recording')action=t<1.6?'plug':(t%13>10?'dance':'listen');
    if(mode==='armed')action='jack';
    if(mode==='paused')action=t%12<7?'wait':'nap';
    if(mode==='trim')action='listen';
    if(now<surprise && !reduced.matches)action='wave';
    const frame=action+Math.floor(t*12);
    if(frame===last)return;
    last=frame;
    cells.fill(0);
    const dance=action==='dance', nap=action==='nap', typing=action==='typing';
    const table=['library','typing','read','saving'].includes(action);
    const plug=['plug','jack'].includes(action);
    const phase=t*(dance?8:3.6);
    const bounce=dance?2.2:action==='listen'?1+level*1.5:1.1;
    let x=round(11+(plug?-3:table?0:sin(t*1.8)*(dance?3:1.5)));
    let y=round(2+sin(phase)*bounce);
    if(table)y=round(1+sin(phase)*.7);
    if(nap)y=round(4+sin(t*2));
    if(action==='peek')y+=round(8*(1+sin(t*2))/2);
    if(action==='stretch')y=round(2+2*cos(t*2.8));
    const listening=['float','listen','peek','wait','nap','where'].includes(action);
    const p=PI*t/4;
    const dx=listening?round(sin(2*p)):Math.max(-5,Math.min(4,2*(x-11)));
    const dy=action==='float'?round(1.6*sin(3*p)+sin(8*p)*Math.max(0,sin(2*p))):Math.max(-3,2*y-4);
    phantom(t%8,dx,dy,nap,listening);
    const cheek=12+round(dy/2);
    function hand(d,hx,hy) {
      const shoulder=x+d*5;
      const elbow=round((shoulder+hx)/2)+d;
      path([shoulder,cheek+2,elbow,cheek+4,hx,hy]);
      path([shoulder-d,cheek+4,elbow,cheek+6,hx+d,hy+1]);
      box(hx-1,hy,3,2);dot(hx,hy,0);
    }
    if(table){
      box(0,16,24,8,0);
      if(typing){
        path([2,18,21,18,23,22,0,22,2,18]);
        for(let i=3;i<21;i+=3){dot(i,19);dot(i-1,20);}
        line(7,21,15,21);
        for(const d of [-1,1]){
          const tap=round(1.5*sin(t*13)*d);
          hand(d,x+d*3+round(sin(t*6)),17+tap);
        }
        star(21,3,t);
      }else if(action==='read'){
        for(const d of [-1,1]){
          path([11,17,11+d*5,15,11+d*9,15,11+d*9,21,11+d*5,21,11,23,11,17]);
          line(11+d*3,18,11+d*7,17);line(11+d*3,20,11+d*6,19);
          box(10+d*9,18,3,2);
        }
        if(t%3<1)path([11,22,11+8*cos(PI*(t%3)),19,11+8*cos(PI*(t%3)),14,11,17]);
      }else{
        const shift=round(3*sin(t*3));
        box(3,17,18,6);box(4,18,16,4,0);
        for(let i=0;i<3;i++)line(5,18+i,18,18+i);
        box(6+shift,14,10,7,0);
        path([6+shift,20,6+shift,14,15+shift,14,15+shift,20,6+shift,20]);
        box(9+shift,16,4,3);dot(11+shift,17,0);
        hand(1,16+shift,15);
      }
    }else if(plug){
      const advance=action==='plug'?Math.min(1,Math.max(0,(t-.35)*1.6)):.35+.25*sin(t*3);
      const tip=round(18+advance*5),h=action==='plug'?14:round(14+sin(t*3)*2);
      hand(-1,x-6,cheek+5);hand(1,tip-6,h);
      path([tip-6,h,tip-7,h+3,tip-6,20,tip-4,22,20,22,22,20,22,18+sin(t*5)]);
      box(tip-5,h-1,3,3);line(tip-2,h,tip,h);dot(tip-1,h-1);
      if(action==='plug'){line(23,12,23,16);if(advance===1)star(21,10,t);}
    }else{
      const wave=action==='wave'||action==='stretch';
      if(!listening){
      hand(-1,x-8+round(sin(t*4)),dance||wave?cheek-1+3*sin(phase*1.7):cheek+4+sin(phase));
      hand(1,x+7+round(sin(t*3)),action==='listen'?y+9+sin(t*4):dance||wave?cheek-1-3*sin(phase):cheek+4);
      }
      if(dance || action==='listen')note(21,5-round(2*sin(phase)));
      if(action==='juggle'){const a=t*4;star(11+9*sin(a),12-10*abs(cos(a)),t);}
      if(nap)path([18,3,21,3,18,6,21,6]);
      if(action==='wave')star(2,4,t);
      if(action==='where')path([19,2,21,1,23,2,21,4,21,5]);
    }
    document.getElementById('ghostQuestion').hidden=mode!=='where';
    ctx.clearRect(0,0,288,288);
    for(let i=0;i<cells.length;i++){
      ctx.fillStyle=cells[i]?'#304027':'#b8c3a3';
      ctx.fillRect(i%48*6,Math.floor(i/48)*6,5,5);
    }
    canvas.setAttribute('aria-label','Headphone ghost · '+action);
  }
  canvas.onclick=()=>{surprise=performance.now()+1900;last='';};
  setInterval(()=>{if(!document.hidden)render(performance.now());},80);
  return function update(next,where,peak=0) {
    if(where)next='where';
    if(next!==mode){mode=next;since=performance.now();last='';}
    level=Math.min(1,peak);
    render(performance.now());
  };
})();
