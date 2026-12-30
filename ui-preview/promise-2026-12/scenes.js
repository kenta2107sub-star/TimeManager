"use strict";
// ホームの絵。案の比較は ../home-scene-2026-12/index.html。ここには、曜日で使う7つだけを置く。
// 約束は { s: 予定の開始, l: 長さ, n: 名前, a: 始めた時刻, e: 終えた時刻 }（分）。始めていなければ a と e は Infinity
const Scenes = (() => {
let t=0,days=1,season=0,found=false,clockw=0,PS=[],still=false;
const state=p=>t>=p.a?(t<p.e?"doing":"done"):t<p.s?"yet":"wait";
const rest=ps=>ps.length?state(ps.at(-1))==="done":t>=1410; // 約束がない日は23:30に休む
const full=c=>c.length===4?"#"+[...c.slice(1)].map(x=>x+x).join(""):c;
const mix=(a,b,k,_=(a=full(a),b=full(b)))=>"#"+[1,3,5].map(i=>Math.round(parseInt(a.slice(i,i+2),16)*(1-k)+parseInt(b.slice(i,i+2),16)*k).toString(16).padStart(2,"0")).join("");
const KEY=[[360,"#f9b8a8","#ffe6b8",.12],[425,"#fbd0b0","#fff0c9",.04],[470,"#a9d9f0","#eaf6ee",0],[1000,"#8ecbee","#e3f3f4",0],[1040,"#f6b98a","#ffe3ae",.06],[1080,"#f0885f","#ffc98a",.2],[1125,"#6a4a86","#e58a72",.55],[1200,"#1f2852","#4a4f86",.85],[1435,"#141b3d","#2f3a6b",1]];
function sky(){let i=0;while(i<KEY.length-2&&t>KEY[i+1][0])i++;const[a,b]=[KEY[i],KEY[i+1]],k=Math.min(1,Math.max(0,(t-a[0])/(b[0]-a[0])));return{top:mix(a[1],b[1],k),low:mix(a[2],b[2],k),n:a[3]+(b[3]-a[3])*k}}
const dim=(c,n,to="#141b3d")=>mix(c,to,n*.62);
const wave=(sp,ph=0)=>still?0:Math.sin(clockw/1000*sp+ph);
const cir=(x,y,r,f,o="")=>`<circle cx="${x}" cy="${y}" r="${r}" fill="${f}" ${o}/>`,rec=(x,y,w,h,f,r=0,o="")=>`<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="${r}" fill="${f}" ${o}/>`,pa=(d,f,o="")=>`<path d="${d}" fill="${f}" ${o}/>`,ln=(d,c,w,o="")=>`<path d="${d}" fill="none" stroke="${c}" stroke-width="${w}" stroke-linecap="round" stroke-linejoin="round" ${o}/>`;
const tx=(x,y,s,f="#fff",o="")=>`<text x="${x}" y="${y}" fill="${f}" font-size="9" font-weight="700" ${o}>${s}</text>`;
const STAR=[...Array(26)].map((_,i)=>[(i*61+17)%346,(i*37+9)%58+3,.6+(i%3)*.35]);
function heaven(id,more=1){const s=sky(),day=(t-360)/(1140-360),ng=(t-1080)/(1435-1080);
 return`<defs><linearGradient id="${id}" x2="0" y2="1"><stop stop-color="${s.top}"/><stop offset="1" stop-color="${s.low}"/></linearGradient></defs>${rec(0,0,350,130,`url(#${id})`)}`+
 (s.n>.4?STAR.map(([x,y,r],i)=>cir(x,y,r*more,"#fff8dc",`opacity="${Math.max(0,(s.n-.4)*1.5*(.65+.35*wave(1.6,i))).toFixed(2)}"`)).join(""):"")+
 (day<1.02?cir(20+day*310,86-Math.sin(Math.max(0,day)*Math.PI)*58,12,"#ffd34d"):"")+
 (ng>.05?(x=>cir(x,34-ng*8,11,"#f6ecc0")+cir(x+5,31-ng*8,9.5,s.top))(40+ng*70):"")}
const cloud=(x,y,k,c,o)=>`<g transform="translate(${x} ${y}) scale(${k})" opacity="${o}">${cir(0,0,8,c)+cir(10,-4,10,c)+cir(21,0,8,c)+rec(-3,0,28,8,c,4)}</g>`;
const clouds=(n,sp=1)=>[[60,30,.9],[190,22,.7],[290,38,1]].map(([x,y,k],i)=>cloud(((x+(still?0:clockw/1000*2.2*sp))%400)-30,y,k,dim("#ffffff",n,"#39406e"),.85-.45*n)).join("");

/* 列車：次の約束の駅へ、時刻どおりに走る。始めるまで駅で止まって待つ */
function rail(){const s=sky(),n=s.n,ps=PS;let x=14,mode="run",at=null,prevE=330,px=14;
 for(const p of ps){if(state(p)==="yet"){x=px+(p.x-px)*Math.max(0,(t-prevE)/(p.s-prevE));at=null;break}if(state(p)!=="done"){x=p.x;at=p;mode=state(p);break}prevE=p.e;px=p.x;x=null}
 const bed=x===null||!ps.length;if(!ps.length)x=t<1410?14+Math.max(0,t-360)/1050*300:334;else if(bed)x=Math.min(334,px+(t-prevE)/6*48);const sleep=bed&&x>=332,run=!at&&!sleep;
 const g1=dim("#8fbf86",n),g2=dim("#5f9a62",n),g3=dim("#3f7a4d",n);const roll=still?0:clockw/1000;
 let o=heaven("sk1")+clouds(n)+pa("M0 88 Q50 56 110 82 T230 74 T350 84V130H0Z",g1)+pa("M0 98 Q80 76 170 94 T350 90V130H0Z",g2);
 o+=[14,92,168,250,306].map((q,i)=>rec(q-1.5,86,3,10,dim("#7b5b3e",n))+cir(q,82,7+(i%2)*2,g3)).join("")+rec(0,103,350,27,dim("#c9b48a",n));
 for(let i=0;i<30;i++)o+=rec(i*12+2,107,5,7,dim("#8a6b4b",n),1);
 o+=rec(0,106,350,1.8,dim("#5b5f66",n*.5))+rec(0,112,350,1.8,dim("#5b5f66",n*.5));
 for(const p of ps){const k=state(p),c=k==="done"||k==="doing"?(p.late?"#ffb347":"#59d98c"):k==="wait"?"#ff5d4d":"#e8ece6";const lit=n>.3;
  o+=rec(p.x-17,99,36,5,dim("#e9e2d0",n),1)+rec(p.x-13,82,2.5,17,dim("#6b4f3a",n))+rec(p.x+11,82,2.5,17,dim("#6b4f3a",n))+pa(`M${p.x-18} 83L${p.x-11} 75H${p.x+13}L${p.x+20} 83Z`,dim(["#d8574a","#3f86c4","#d98a2b","#7a62c9"][p.i%4],n*.7))+(lit?cir(p.x,86,9,"#ffe39a",'opacity=".45"'):"");
  const fl=wave(3,p.i)*2;o+=rec(p.x+21,68,1.6,34,dim("#4a4f55",n*.5))+(k==="yet"?cir(p.x+21.8,68,2.4,c):pa(`M${p.x+22.5} 68q6 ${-2+fl} 13 1v8q-7 ${-2-fl} -13 1z`,c));}
 o+=rec(322,84,26,20,dim("#f3e6cf",n))+pa("M318 86L335 71L352 86Z",dim("#a6402f",n*.7))+rec(329,90,12,9,sleep?"#2a3154":n>.3?"#ffe08a":"#9ec9de",1);
 const bob=run?wave(14)*.5:0,w=(q,r=3.4)=>`<g transform="translate(${q} 105)">${cir(0,0,r,"#23282c")}<path d="M${-r+.8} 0H${r-.8}M0 ${-r+.8}V${r-.8}" stroke="#cfd6d2" stroke-width=".9" transform="rotate(${run?roll*260%360:20})"/></g>`,win=n>.3&&!sleep?"#ffe08a":"#cfe9f5";
 if(!sleep)o+=`<g transform="translate(${x.toFixed(1)} ${bob.toFixed(2)})">`+rec(-33,88,17,15,"#2e7d52",2)+rec(-34.5,86,20,3,"#1b5137",1.5)+rec(-30.5,91,4.5,5,win,1)+rec(-23.5,91,4.5,5,win,1)+rec(-16,100,4,2,"#23282c")+rec(-12,85,11,18,"#c2412d",2)+rec(-13.5,82.5,14,3.2,"#7d2619",1.5)+rec(-9.5,88,6,6,win,1)+rec(-2,91,16,12,"#c2412d",5)+rec(8,83,4.5,9,"#7d2619",1)+cir(14.5,97,2,n>.3?"#fff3b0":"#f7d774")+(n>.3?pa("M15 96L46 88V105L15 99Z","#fff3b0",'opacity=".28"'):"")+[-29,-20].map(q=>w(q)).join("")+[-7,1,9].map(q=>w(q)).join("")+"</g>";
 if(!sleep)for(let i=0;i<4;i++){const k=((still?0:clockw/1000*(run?.7:.3))+i/4)%1;o+=cir(x+10-k*(run?26:4),80-k*20,2+k*5,dim("#ffffff",n*.4),`opacity="${((1-k)*(at?.45:.8)).toFixed(2)}"`)}
 if(mode==="wait")o+=rec(x-26,56,58,15,"#fff",7.5)+tx(x+3,66.5,t-at.s<1?"出発の時刻":`出発待ち ${Math.floor(t-at.s)}分`,"#a6402f",'text-anchor="middle"')+cir(x+15,97,3.4,"#ff5d4d",`opacity="${(.55+.45*wave(6)).toFixed(2)}"`);
 if(sleep)o+=[0,1,2].map(i=>tx(338+i*3.4,66-i*8+wave(1.5,i),"z","#fff",`opacity="${.9-i*.2}"`)).join("");
 return o}

/* 猫：しゃべらない。いまの約束と同じことを先に始めて待っている */
function cat(){const s=sky(),n=s.n,ps=PS,cur=ps.find(p=>["wait","doing"].includes(state(p))),next=ps.find(p=>state(p)==="yet"),done=rest(ps),wait=cur&&state(cur)==="wait";
 const lamp=n>.35&&!done;const wall=mix("#f3e2c7","#33305a",done?.95:n*.55),fr=mix("#a9764a","#3b2f45",done?.8:n*.4);
 let o=rec(0,0,350,130,wall)+`<svg x="34" y="6" width="150" height="92" viewBox="60 0 230 141" preserveAspectRatio="none">${heaven("sk3")+clouds(n)+pa("M0 100 Q90 70 180 96 T350 90V141H0Z",dim("#6da26b",n))}</svg>`+`<rect x="34" y="6" width="150" height="92" fill="none" stroke="${fr}" stroke-width="5"/>`+rec(107.5,6,3,92,fr)+rec(24,96,302,7,fr,2)+rec(0,103,350,27,mix("#d9b98c","#26264a",done?.95:n*.6));
 o+=pa(`M28 0H52Q${46+wave(.8)*2} 50 40 96H28Z`,mix("#d8574a","#4a2f55",done?.8:n*.45))+pa(`M190 0H166Q${172-wave(.8)*2} 50 178 96H190Z`,mix("#d8574a","#4a2f55",done?.8:n*.45));
 o+=rec(327,62,3,34,fr)+pa("M315 62L321 44H336L342 62Z",lamp?"#ffd25e":mix("#e8b04b","#4a4468",n*.8))+(lamp?pa("M313 62L300 96H350L344 62Z","#ffe9a6",'opacity=".38"'):"");
 const c="#e08a3c",d="#b9622a",cream="#fff1dd",br=wave(1.6)*.8,pose=done?"sleep":cur?cur.n:"idle",sw=wave(wait?6:2)*(wait?9:5);
 if(pose==="sleep"||(pose==="idle"&&t<415)){o+=`<g transform="translate(262 97)">`+pa("M-42 0Q-44 -7 -30 -8H36Q44 -7 42 0Z","#7a62c9")+pa(`M-28 -5C-32 ${-26-br} -8 ${-33-br} 8 ${-30-br}C28 ${-27-br} 32 -14 28 -5Z`,c)+ln(`M26 -8C36 -4 16 -1 -6 -5`,d,6)+cir(-16,-13,11,c)+pa("M-25 -18L-25 -29L-16 -23Z",c)+pa("M-14 -23L-7 -29L-7 -17Z",c)+ln("M-22 -12q2.5 2.5 5 0M-13 -12q2.5 2.5 5 0","#4a2c17",1.3)+pa("M-15.6 -9.5h2.4l-1.2 1.6z","#c9545a")+"</g>"+(done?[0,1,2].map(i=>tx(256+i*7,62-i*9+wave(1.5,i)*2,"z","#fff",`opacity="${.95-i*.2}"`)).join(""):"");return o}
 const jump=pose==="朝の運動"?-Math.abs(wave(5))*13:0,look=wait?0:pose==="読書"?1.4:0,blink=!still&&clockw%3700<140;
 o+=`<g transform="translate(264 ${97+jump})">`+ln(`M17 -5C36 -4 ${40+sw} -20 ${31+sw} -33`,c,6)+pa(`M-19 0C-22 -26 -12 ${-42-br} 0 ${-42-br}C12 ${-42-br} 22 -26 19 0Z`,c)+pa("M-9 0C-10 -16 -6 -25 0 -25C6 -25 10 -16 9 0Z",cream)+ln("M-15 -24l6 1.5M-16 -18l6 1M15 -24l-6 1.5M16 -18l-6 1",d,2)+rec(-14,-5,11,5.5,cream,2.7)+rec(3,-5,11,5.5,cream,2.7);
 o+=`<g transform="translate(0 ${-br})">`+pa("M-16 -52L-15 -70L-3 -61Z",c)+pa("M16 -52L15 -70L3 -61Z",c)+pa("M-13 -58L-12.6 -65L-7 -61Z","#f2b5a0")+pa("M13 -58L12.6 -65L7 -61Z","#f2b5a0")+`<ellipse cx="0" cy="-48" rx="18" ry="15" fill="${c}"/>`+`<ellipse cx="0" cy="-42.5" rx="9" ry="7" fill="${cream}"/>`+ln("M-3 -62v5M0 -63v6M3 -62v5",d,1.8);
 o+=blink?ln("M-10 -49h5M5 -49h5","#4a2c17",1.6):cir(-7.5,-49+look,wait?3.8:3,"#2b1a10")+cir(7.5,-49+look,wait?3.8:3,"#2b1a10")+cir(-6.5,-50.2+look,1.1,"#fff")+cir(8.5,-50.2+look,1.1,"#fff");
 o+=pa("M-1.8 -45h3.6L0 -42.8Z","#c9545a")+ln("M-3 -41q1.5 1.5 3 0q1.5 1.5 3 0","#4a2c17",1.1)+ln("M-10 -43l-10 -1.5M-10 -41l-9 1.5M10 -43l10 -1.5M10 -41l9 1.5","#fff",.8)+"</g>";
 if(pose==="読書"||pose==="勉強")o+=pa("M-17 -21L0 -17L17 -21V-7L0 -3L-17 -7Z",pose==="読書"?"#3f86c4":"#2e8b84")+pa("M-14.5 -20.5L0 -17V-4.4L-14.5 -8Z","#fff")+pa("M14.5 -20.5L0 -17V-4.4L14.5 -8Z","#f1f4f2")+ln("M-11 -16l8 2M-11 -13l8 2M11 -16l-8 2M11 -13l-8 2","#a9b5ae",1);
 if(pose==="寝る準備")o+=rec(-5,-24,10,11,"#9fd3ef",2)+`<g transform="rotate(${wave(7)*(wait?0:8)} 0 -26)">`+ln("M2 -20L9 -37","#fff",2.6)+rec(5.5,-42,6.5,5,"#59b0e0",1)+"</g>"+pa("M-24 -31h9v17h-9z","#ff9fb0",'opacity=".95"');
 o+="</g>";if(pose==="朝の運動")o+=cir(214,91+Math.abs(wave(5,1))*-6,6,"#d8574a");
 if(wait)o+=rec(176,46,62,15,"#fff",7.5)+tx(207,56.5,t-cur.s<1?"待ってる":`${Math.floor(t-cur.s)}分 待ってる`,"#a6402f",'text-anchor="middle"');
 return o}

/* 季節：約束には左右されず、日ごとに景色が替わり、1つ何かが隠れている */
const SEA=[["12月","#eef4f6","#d5e3e8","#b9ccd3"],["4月","#a9d08c","#83b86f","#5f9a56"],["8月","#6fbf73","#3f9a5b","#2a7a4a"],["10月","#d9b15a","#c98a3b","#a5642c"]];
function year(){const s=sky(),n=s.n,[,a,b,c]=SEA[season];let o=heaven("sk4")+clouds(n);const q=x=>dim(x,n*.9);
 o+=pa("M70 90L128 36L186 90Z",q(season===0?"#9fb3c4":"#7f9fb0"))+pa("M128 36L108 55L118 52L128 60L139 51L148 55Z",q("#fff"))+pa("M0 90Q70 66 150 88T350 78V130H0Z",q(b))+pa("M0 104Q90 84 200 102T350 96V130H0Z",q(a));
 const tree=(x,y,k)=>rec(x-2*k,y-14*k,4*k,16*k,q("#7b5b3e"))+(season===0?[0,1,2].map(i=>pa(`M${x-(13-i*3)*k} ${y-(10+i*9)*k}L${x} ${y-(26+i*9)*k}L${x+(13-i*3)*k} ${y-(10+i*9)*k}Z`,q("#3f7a5d"))+pa(`M${x-(6-i)*k} ${y-(19+i*9)*k}L${x} ${y-(26+i*9)*k}L${x+(6-i)*k} ${y-(19+i*9)*k}Z`,q("#fff"))).join(""):cir(x-8*k,y-20*k,9*k,q(season===1?"#f7bcd0":c))+cir(x+8*k,y-20*k,9*k,q(season===1?"#f4a9c4":c))+cir(x,y-28*k,11*k,q(season===1?"#fbd0de":season===3?"#d8574a":"#4fae62")));
 const fx=[264,262,80,286][season],pop=found?Math.min(1,1):.18;
 o+=tree(34,104,1)+tree(312,100,1.15);
 const hid=season===0?`<g transform="translate(${fx} ${104-pop*17})">`+pa("M-9 18Q-10 -1 0 -1Q10 -1 9 18Z","#e08a3c")+pa("M-8 3L-8 -8L-1 -1Z","#e08a3c")+pa("M8 3L8 -8L1 -1Z","#e08a3c")+pa("M-6 5Q0 15 6 5Q0 9 -6 5Z","#fff")+cir(-3,4,1.2,"#2b1a10")+cir(3,4,1.2,"#2b1a10")+cir(0,8,1.1,"#2b1a10")+"</g>"
 :season===1?`<g transform="translate(${fx} ${104-pop*15})">`+rec(-5,-11,4,13,"#fff",2)+rec(1,-11,4,13,"#fff",2)+cir(0,5,8,"#fff")+cir(-3,4,1.2,"#c9545a")+cir(3,4,1.2,"#c9545a")+"</g>"
 :season===2?`<g transform="translate(${fx} ${106-pop*12})">`+pa("M-11 8Q-11 -6 0 -6Q11 -6 11 8Z","#4a8a5a")+ln("M-5 6L-2 -5M5 6L2 -5M-9 1H9","#2f6b43",1.2)+cir(14,4,4,"#8fc47e")+cir(15.5,3,1,"#1f2a22")+"</g>"
 :`<g transform="translate(${fx} ${104-pop*14})">`+cir(0,5,9,"#8b6a55")+cir(-7,-3,3,"#8b6a55")+cir(7,-3,3,"#8b6a55")+`<ellipse cx="-4" cy="4" rx="3.6" ry="2.6" fill="#4a372c"/><ellipse cx="4" cy="4" rx="3.6" ry="2.6" fill="#4a372c"/>`+cir(-3.6,4,1,"#fff")+cir(3.6,4,1,"#fff")+cir(0,8,1.3,"#2b1a10")+"</g>";
 o+=hid+pa("M0 112Q110 98 220 109T350 106V130H0Z",q(season===0?"#ffffff":a))+(season===0?cir(262,111,13,q("#fff"))+cir(278,113,11,q("#fff")):`<g>${[-12,-4,5,13].map((d,i)=>cir(fx+d,112,7+(i%2)*2,q(c))).join("")}</g>`);
 if(season===0)o+=cir(170,108,11,q("#fff"))+cir(170,93,8,q("#fff"))+cir(167,92,1.1,"#1f2a22")+cir(173,92,1.1,"#1f2a22")+pa("M170 94l8 1.5l-8 1.2z","#e8833a")+rec(163,99,14,3.4,"#d8574a",1.7)+rec(164,82,12,4,"#3b4a58",1)+rec(166.5,75,7,8,"#3b4a58",1)+[212,222,217].map((x,i)=>rec(x,92-(i===2?8:0),5,20+(i===2?8:0),q("#4f9a5e"),2)).join("")+rec(209,104,21,9,q("#c9b48a"),2)+cir(219,103,2.4,"#d8574a");
 if(season===2)o+=ln("M196 108V84",q("#4f8a4a"),2.2)+[0,45,90,135,180,225,270,315].map(r=>`<ellipse cx="196" cy="74" rx="3" ry="6" fill="${q("#ffc93d")}" transform="rotate(${r} 196 82)"/>`).join("")+cir(196,82,4.6,q("#7b4a22"));
 if(season!==2)for(let i=0;i<(season===0?26:14);i++){const v=still?i*13:clockw/1000*(season===0?11:9)+i*31,y=(v+i*17)%136,x=(i*53+wave(.9,i)*9+v*.35)%356;o+=season===0?cir(x,y,1.1+i%3*.5,"#fff",'opacity=".9"'):`<ellipse cx="${x}" cy="${y}" rx="2.6" ry="1.5" fill="${season===1?"#ffd3e0":"#e0662f"}" transform="rotate(${v*8%360} ${x} ${y})"/>`}
 if(found)o+=rec(fx-46,62,92,16,"#fff",8)+tx(fx,73.5,["きつね","うさぎ","かめ","たぬき"][season]+"を見つけた","#206045",'text-anchor="middle"');
 return o+`<rect data-find="1" x="${fx-30}" y="76" width="60" height="54" fill="transparent" style="cursor:pointer"/>`}

const tag=(x,y,w,s,c="#a6402f")=>rec(x-w/2,y,w,15,"#fff",7.5)+tx(x,y+10.5,s,c,'text-anchor="middle"');
const mins=p=>Math.floor(t-p.s);

/* 水そう：始めた約束の魚が岩かげから出てくる。始めないと、ふぐがふくらむ */
let food=null;
function tank(){const n=sky().n,ps=PS,wait=ps.find(p=>state(p)==="wait"),off=rest(ps),w=still?0:clockw/1000;
 const a=mix("#7fd3e6","#0f2a55",off?1:n*.8),b=mix("#2f8fc0","#081a3a",off?1:n*.85);
 let o=`<defs><linearGradient id="tk" x2="0" y2="1"><stop stop-color="${a}"/><stop offset="1" stop-color="${b}"/></linearGradient></defs>`+rec(0,0,350,130,"url(#tk)");
 if(n<.5)o+=[30,120,230,300].map((x,i)=>pa(`M${x+wave(.4,i)*8} 0h26l-34 130h-34z`,"#fff",`opacity="${(.13*(1-n*2)).toFixed(2)}"`)).join("");
 o+=pa("M0 116Q60 106 130 114T260 111T350 116V130H0Z",mix("#ecd9a6","#3c4a6b",n*.8))+pa("M262 118Q258 84 284 82Q296 66 318 78Q344 84 342 118Z",mix("#8a8f9c","#2a3557",n*.8))+pa("M286 118Q284 98 300 97Q316 98 314 118Z",mix("#4a5162","#111a33",n*.8));
 [[22,46,"#3fae6a"],[34,34,"#2f8f58"],[212,40,"#e2607a"],[224,28,"#c94b68"],[250,30,"#3fae6a"]].forEach(([x,h,c],i)=>{const v=wave(1.1,i)*6;o+=ln(`M${x} 118Q${x-6+v/2} ${118-h/2} ${x+v} ${118-h}`,dim(c,n),5)});
 for(let i=0;i<9;i++){const k=((w*.16+i/9)%1);o+=cir(150+i%3*5+wave(2,i)*3,114-k*112,1.2+i%3*.8,"#fff",'opacity=".5"')}
 const pull=food&&w-food.w<4?Math.min(1,(4-(w-food.w))*.8,(w-food.w)*1.5):0;
 if(pull>0)for(let i=0;i<7;i++)o+=cir(food.x+(i-3)*6,food.y+(w-food.w)*9+i%3*4,1.5,"#ffcf6b",`opacity="${pull.toFixed(2)}"`);
 const C=[["#ff7a3d","#fff"],["#ffd23f","#3b4a58"],["#5b8def","#ffe08a"],["#c98bdb","#fff"]];
 ps.forEach((p,i)=>{const st=state(p),out=st==="doing"||st==="done";if(!out)return;const k=Math.min(1,(t-p.a)/10),sp=.22+i*.05;let x=150+Math.sin(w*sp+i*1.9)*112,y=[62,84,50,74][i%4]+Math.sin(w*.7+i)*8,dir=Math.cos(w*sp+i*1.9)>=0?1:-1;
  if(off){x=[52,96,176,300][i%4];y=104+wave(.8,i);dir=1}
  x=300+(x-300)*k;y=106+(y-106)*k;if(pull>0&&!off){const tx0=food.x+(i-1.5)*16;dir=tx0>x?1:-1;x+=(tx0-x)*pull*.8;y+=(food.y+12+i*4-y)*pull*.8}
  const f=wave(off?1:7,i)*3,[c,d]=C[i%4];o+=`<g transform="translate(${x.toFixed(1)} ${y.toFixed(1)}) scale(${dir*1.15} 1.15)">`+pa(`M-9 0L-18 ${-6+f}V${6+f}Z`,c)+`<ellipse rx="11" ry="7" fill="${c}"/>`+(i%4===0?rec(-1.5,-6.8,3,13.6,d,1)+rec(-7,-5,2.4,10,d,1):i%4===2?rec(-6,-1.4,14,2.8,d,1.4):pa("M-4 -6.5Q0 -13 5 -6Z",d))+(off?ln("M4 -1.5q1.8 1.5 3.6 0","#16324f",1.2):cir(6,-1.5,1.9,"#fff")+cir(6.5,-1.5,1.1,"#16324f"))+"</g>"});
 const big=wait?Math.min(1,.12+mins(wait)/22):0,R=9+big*17,fx=wait?228:off?236:206+wave(.35)*26,fy=wait?72+wave(1.4)*3:off?110:66+wave(.9)*8;
 o+=`<g transform="translate(${fx.toFixed(1)} ${fy.toFixed(1)})">`+(big>.1?[...Array(14)].map((_,i)=>{const q=i/14*6.283;return ln(`M${(Math.cos(q)*R).toFixed(1)} ${(Math.sin(q)*R).toFixed(1)}L${(Math.cos(q)*(R+4)).toFixed(1)} ${(Math.sin(q)*(R+4)).toFixed(1)}`,"#b98a2f",1.6)}).join(""):"")+pa(`M${R-2} 0l9 ${-5+wave(5)*2}v10z`,"#e0a93a")+cir(0,0,R,"#f2c14e")+`<path d="M${-R*.94} ${R*.32}A${R} ${R} 0 0 0 ${R*.94} ${R*.32}Q0 ${R*.05} ${-R*.94} ${R*.32}Z" fill="#fff6e0"/>`+[[-.1,-.6],[.35,-.45],[.55,-.1]].map(([q,z])=>cir(q*R,z*R,R*.1,"#b98a2f")).join("");
 o+=off?ln(`M${-R*.6} -1q1.6 1.5 3.2 0`,"#2b1a10",1.2):cir(-R*.55,-R*.1,2+big*1.6,"#fff")+cir(-R*.6,-R*.1,1.1+big*.9,"#2b1a10")+cir(-R*.02,-R*.1,2+big*1.6,"#fff")+cir(-R*.07,-R*.1,1.1+big*.9,"#2b1a10")+(wait?ln(`M${-R*.78} ${-R*.38}l${R*.3} ${R*.12}M${R*.2} ${-R*.38}l${-R*.3} ${R*.12}`,"#2b1a10",1.6):"");
 o+=cir(-R*.3,R*.24,1.3+big*1.2,"#c9545a")+"</g>";
 if(wait)o+=tag(172,64,66,mins(wait)?`ぷくー ${mins(wait)}分`:"そろそろかな");
 if(off)o+=[80,150,205].map((x,i)=>{const y=52+i%2*14+wave(.7,i)*7;return cir(x,y,16,"#bfe8ff",'opacity=".18"')+pa(`M${x-9} ${y}Q${x-9} ${y-11} ${x} ${y-11}Q${x+9} ${y-11} ${x+9} ${y}Z`,"#d9f1ff",'opacity=".85"')+[-6,-2,2,6].map(q=>ln(`M${x+q} ${y}q${wave(1.4,q)*3} 6 0 12`,"#d9f1ff",1,'opacity=".7"')).join("")}).join("");
 return o+`<rect data-food="1" width="350" height="130" fill="transparent" style="cursor:pointer"/>`}

/* 玉ころがし：開始を押すと玉が次の門まで転がり、最後は鈴を鳴らして灯りを消す */
const lerp=(A,B,m=12)=>[...Array(m+1)].map((_,i)=>[A[0]+(B[0]-A[0])*i/m,A[1]+(B[1]-A[1])*i/m]);
const hop=(A,B,h,m=12)=>[...Array(m+1)].map((_,i)=>{const k=i/m;return[A[0]+(B[0]-A[0])*k,A[1]+(B[1]-A[1])*k-h*4*k*(1-k)]});
const RUN=[[...lerp([22,50],[72,60])],[...hop([72,60],[98,80],14),...hop([98,80],[126,80],20),...hop([126,80],[156,72],22)],[...lerp([156,72],[204,88]),...[...Array(25)].map((_,i)=>{const q=i/24*6.283;return[204+Math.sin(q)*17,71+Math.cos(q)*17]}),...lerp([204,88],[240,82])],[...hop([240,82],[256,90],8),...hop([256,90],[272,98],8),...hop([272,98],[288,106],8),...lerp([288,106],[322,110])]];
function roll(){const n=sky().n,ps=PS,off=rest(ps),w=still?0:clockw/1000,dark=off?1:n*.38;let o=rec(0,0,350,130,mix("#fbf0dc","#262a52",dark));
 for(let i=0;i<18;i++)for(let j=0;j<7;j++)o+=cir(i*20+8,j*20+6,.9,mix("#e6d3b1","#3a4070",dark));
 o+=rec(0,120,350,10,mix("#c98f56","#3b3358",dark));
 const cd=x=>mix(x,"#262a52",dark*.7);const gate=[[72,60],[156,72],[240,82],[322,110]];
 // 始めた約束の数だけ、玉が先へ進む
 let pos=[22,50],moving=false,at=0;const cut=i=>Math.round(4*i/ps.length),part=i=>RUN.slice(cut(i),cut(i+1)).flat();ps.forEach((p,i)=>{const st=state(p);if(st==="doing"||st==="done"){const k=Math.min(1,(t-p.a)/14),L=part(i);if(!L.length)return;const q=k*(L.length-1),j=Math.floor(q),u=q-j,A=L[j],B=L[Math.min(L.length-1,j+1)];pos=[A[0]+(B[0]-A[0])*u,A[1]+(B[1]-A[1])*u];moving=k<1;at=i+1}});
 const poly=L=>"M"+L.map(q=>q.map(v=>v.toFixed(1)).join(" ")).join("L"),dn="translate(0 6)";
 o+=[[18,56,64],[76,66,54],[156,78,42],[240,88,32],[300,115,5]].map(([x,y,h])=>rec(x-2,y,4,h,cd("#a9764a"))).join("");
 o+=ln("M16 48L74 60",cd("#d8574a"),4,`transform="${dn}"`)+[98,126].map((x,i)=>rec(x-11,88,22,4,cd("#3f86c4"),2)+ln(`M${x-7} 93l4 5l-4 5l4 5l-4 5M${x+7} 93l-4 5l4 5l-4 5l4 5`,cd("#7f95a5"),1.6)+rec(x-10,113,20,7,cd("#a9764a"),1)).join("")+ln(poly(RUN[2]),cd("#d98a2b"),4,`transform="${dn}"`)+[[240,82],[256,90],[272,98]].map(([x,y])=>rec(x-1,y+6,17,114-y,cd("#8c79d1"),1)).join("")+ln("M288 106L326 111",cd("#2e8b84"),4,`transform="${dn}"`);
 const gear=(x,y,rr,c,v)=>`<g transform="translate(${x} ${y}) rotate(${moving?w*v*40%360:12})">${[...Array(8)].map((_,i)=>rec(-1.8,-rr-2.5,3.6,5,c,1,`transform="rotate(${i*45})"`)).join("")+cir(0,0,rr,c)+cir(0,0,rr*.4,mix("#fbf0dc","#262a52",dark))}</g>`;
 o+=gear(46,96,12,cd("#c9a227"),1)+gear(69,104,8,cd("#8a9a8e"),-1.5)+gear(186,108,9,cd("#c9a227"),-1.3);
 ps.forEach((p,i)=>{const g=cut(i),[x,y]=g===0?[34,50]:gate[g-1],st=state(p),open=st==="doing"||st==="done",c=open?(p.late?"#ffb347":"#4fc985"):st==="wait"?"#ff5d4d":"#b9c4bb";o+=`<g transform="translate(${x+7} ${y-9}) rotate(${open?-70:0} 0 0)">${rec(-1.4,0,2.8,16,cd(c),1.4)}</g>`+cir(x+7,y-10,3.6,c)+(st==="wait"?cir(x+7,y-10,7,"#ff5d4d",`opacity="${(.3+.25*wave(6)).toFixed(2)}"`):"")});
 const ring=off&&ps.length&&t-ps.at(-1).a<ps.at(-1).l+30?wave(9)*14:0;o+=rec(333,64,3,56,cd("#a9764a"))+`<g transform="translate(334 70) rotate(${ring})">`+pa("M-9 16Q-9 0 0 0Q9 0 9 16Z",cd("#f0c040"))+cir(0,18,2.6,cd("#b98a2f"))+"</g>"+rec(299,40,2,12,cd("#7b5b3e"))+pa("M288 60L294 50H306L312 60Z",off?"#4a4f7a":"#ffcf4a")+(off?"":pa("M286 60L266 120H334L314 60Z","#ffe9a6",`opacity="${(.12+n*.2).toFixed(2)}"`));
 const wt=ps.find(p=>state(p)==="wait"),jx=wt?wave(22)*.9:0,[bx,by]=pos;o+=`<g transform="translate(${(bx+jx).toFixed(1)} ${by.toFixed(1)}) rotate(${moving?bx*9%360:0})">`+cir(0,0,6,"#e0453a")+pa("M-6 0A6 6 0 0 1 6 0Z","#ff8a73")+cir(-2,-2.4,1.5,"#fff",'opacity=".9"')+"</g>";
 if(wt)o+=tag(bx-34,by-30,62,mins(wt)?`うずうず ${mins(wt)}分`:"いつでもどうぞ");
 if(off)o+=[0,1,2].map(i=>tx(318+i*6,58-i*8+wave(1.5,i),"z","#fff",`opacity="${.9-i*.2}"`)).join("");
 return o}

/* 気球で日本一周：約束を1つ守るごとに少し進み、日がたつと別の土地へ着く */
const PLACE=[["東京",1],["富士山",4],["京都",9],["鳥取砂丘",14],["宮島",20],["沖縄",30]];
function land(i,n){const q=(c,k=.9)=>dim(c,n*k);let o="";
 if(i===0){o+=[[0,66,24],[22,78,22],[42,58,20],[60,74,30],[196,70,26],[220,56,22],[240,76,30],[268,62,24],[290,80,30],[318,68,34]].map(([x,y,w],j)=>rec(x,y,w,70,q(["#a9bccb","#bccbd6"][j%2]))+(n>.35?[0,1,2,3].map(z=>(z+j)%3?rec(x+4+(z%2)*8,y+6+(z>>1)*10,4,5,"#ffd97a",.5):"").join(""):"")).join("");
  o+=ln("M126 112L139 40L152 112M131 88H147M134 70H144M128 102H150",q("#e4572e",.5),3)+ln("M131 88L150 102M147 88L128 102M134 70L147 88M144 70L131 88",q("#e4572e",.5),1.4)+rec(132,84,14,5,q("#fff",.6),1)+rec(135,66,8,4,q("#fff",.6),1)+ln("M139 40V28",q("#e4572e",.5),1.6)+rec(0,110,350,20,q("#7f9a7c"))}
 if(i===1)o+=pa("M40 104L128 34Q140 28 152 34L244 104Z",q("#6f8fb0"))+pa("M106 52L128 34Q140 28 152 34L176 52L164 50L156 58L146 50L137 59L128 50L117 57Z",q("#fff",.7))+pa("M0 98Q80 86 170 97T350 92V130H0Z",q("#6da26b"))+pa("M70 112Q170 98 290 112Q170 126 70 112Z",q("#9fd3ef"))+[18,40,300,326].map(x=>pa(`M${x-8} 106L${x} 84L${x+8} 106Z`,q("#3f7a4d"))).join("");
 if(i===2){o+=pa("M0 92Q90 66 190 84T350 76V130H0Z",q("#7f9f6d"));for(let j=0;j<5;j++){const y=106-j*14,w=26-j*3;o+=rec(140-w*.62,y-9,w*1.24,9,q("#b5452f"))+rec(140-w*.35,y-7,w*.7,5,n>.35?"#ffe08a":q("#f6e7cf"))+pa(`M${140-w*1.25} ${y-8}Q${140-w} ${y-11} ${140-w*.7} ${y-14}H${140+w*.7}Q${140+w} ${y-11} ${140+w*1.25} ${y-8}Z`,q("#4a4f58",.5))}o+=ln("M140 36V24",q("#c9a227"),1.8)+rec(0,106,350,24,q("#c9b98f"));o+=[[40,96],[72,100],[214,98],[262,96],[312,99]].map(([x,y],j)=>rec(x-1.5,y,3,12,q("#6b4a35"))+cir(x-6,y-3,8,q(j%2?"#d8574a":"#e8833a"))+cir(x+6,y-3,8,q(j%2?"#e8833a":"#c23b2e"))+cir(x,y-9,8,q("#e0662f"))).join("")}
 if(i===3)o+=pa("M0 84H350V96H0Z",q("#4b9cc9"))+pa("M0 104Q70 64 160 96T350 82V130H0Z",q("#e9c27a"))+pa("M70 82Q120 82 160 96Q120 100 84 118Q90 96 70 82Z",q("#cf9f55"))+pa("M0 118Q120 98 230 112T350 104V130H0Z",q("#f2d295"))+`<g transform="translate(196 104)">`+pa("M-16 0Q-16 -9 -10 -10Q-7 -18 -3 -10Q1 -18 5 -10Q12 -9 12 0Z",q("#a9764a"))+ln("M11 -4Q18 -5 18 -14",q("#a9764a"),4)+pa("M15 -17h9v5h-7z",q("#a9764a"))+ln("M-12 -1V9M-6 -1V9M5 -1V9M10 -1V9",q("#8a5d38"),2.2)+"</g>";
 if(i===4)o+=pa("M0 88Q60 52 130 78T260 66T350 82V100H0Z",q("#5f8f6a"))+rec(0,94,350,36,q("#4fa3c7"))+[0,1,2,3,4,5].map(j=>ln(`M${(j*67+(still?0:clockw/1000*5))%370-20} ${102+j%3*8}h22`,q("#a9dcee"),1.4)).join("")+rec(120,52,6,56,q("#e4452e",.5),1)+rec(156,52,6,56,q("#e4452e",.5),1)+rec(112,60,58,5,q("#e4452e",.5))+pa("M102 50Q141 44 180 50L177 42Q141 38 105 42Z",q("#e4452e",.5))+pa("M103 42Q141 36 179 42L178 39Q141 33 104 39Z",q("#3b3f46",.4))+rec(114,84,3.4,24,q("#e4452e",.5))+rec(165,84,3.4,24,q("#e4452e",.5))+rec(138,50,6,11,q("#3b3f46",.4),1);
 if(i===5)o+=rec(0,80,350,50,q("#38bfc4"))+rec(0,80,350,7,q("#2387b0"))+[0,1,2,3].map(j=>ln(`M${(j*97+(still?0:clockw/1000*6))%380-20} ${92+j%2*7}h26`,q("#c9f5f0"),1.6)).join("")+pa("M0 112Q120 98 210 110T350 102V130H0Z",q("#fbeecb"))+[[60,112,1],[292,108,1.2]].map(([x,y,k])=>ln(`M${x} ${y}Q${x+6*k} ${y-22*k} ${x+3*k} ${y-42*k}`,q("#a9764a"),4*k)+[-150,-110,-60,-20,20,195].map(d=>{const g=d*Math.PI/180;return ln(`M${x+3*k} ${y-42*k}q${Math.cos(g)*11*k} ${Math.sin(g)*11*k-5*k} ${Math.cos(g)*22*k} ${Math.sin(g)*14*k+3*k+wave(1.2,d)}`,q("#2f9e5f"),4*k)}).join("")).join("")+pa("M150 108h26l-4 7h-18z",q("#d8574a"));
 return o}
function trip(){const s=sky(),n=s.n,ps=PS,off=rest(ps),wait=ps.find(p=>state(p)==="wait");let pi=0;PLACE.forEach(([,d],i)=>{if(days>=d)pi=i});
 let o=heaven("sk5")+clouds(n)+land(pi,n);const prog=ps.length?ps.reduce((a,p)=>a+(state(p)==="done"?1:state(p)==="doing"?.4:0),0)/ps.length:Math.min(1,Math.max(0,t-360)/1050);
 let x=36+prog*268,y=60+wave(.7)*3,fl=1;if(wait){y=Math.min(84,62+mins(wait)*1.1)+wave(.7);fl=.25}if(t<400)y=84;
 if(off){const k=Math.min(1,(ps.length?t-ps.at(-1).e:20)/8);y=60+k*30;fl=0;x=304;
  if(k>=1){o+=pa("M268 112L286 88L304 112Z",dim("#e8833a",n*.5))+pa("M281 112L286 97L291 112Z",dim("#7a3d1a",n*.5))+pa("M306 112Q300 104 318 106Q340 100 342 112Z",dim("#d8574a",n*.6))+rec(320,101,10,10,dim("#8a5d38",n),1)+[0,1,2].map(i=>tx(292+i*6,82-i*8+wave(1.5,i),"z","#fff",`opacity="${.9-i*.2}"`)).join("");return o+sign()}}
 function sign(){return rec(8,104,104,19,"#ffffffe6",9.5)+tx(60,117,`守った日 ${days}　${PLACE[pi][0]}`,"#206045",'text-anchor="middle"')}
 const c=["#e4572e","#fff3d6","#2e8b84","#fff3d6","#e4572e"];o+=`<g transform="translate(${x.toFixed(1)} ${y.toFixed(1)}) rotate(${wave(.6)*2})">`+(n>.35&&fl>.3?cir(0,-6,24,"#ffd97a",'opacity=".3"'):"")+c.map((q,i)=>pa(`M0 -24Q${(i-2.5)*11} -22 ${(i-2.5)*7.2} -4Q${(i-2.5)*4} 6 ${(i-2.5)*2.2} 11H${(i-1.5)*2.2}Q${(i-1.5)*4} 6 ${(i-1.5)*7.2} -4Q${(i-1.5)*11} -22 0 -24Z`,dim(q,n*.35))).join("")+ln("M-5 11L-4 18M5 11L4 18","#6b4a35",1)+rec(-5.5,18,11,8,dim("#a9764a",n*.5),1.5)+cir(-1.5,16,2.6,"#f3c9a0")+pa("M-4.4 15a3 3 0 0 1 6 0z","#3f86c4")+(fl?pa(`M-2 12.5Q0 ${12-7*fl-wave(12)*1.2} 2 12.5Z`,"#ffb52e"):"")+"</g>";
 if(wait)o+=tag(x-48,y-8,62,mins(wait)?`下がる… ${mins(wait)}分`:"出発の時刻");
 return o+sign()}

/* 塔：約束を1つ守ると部品が1つ付き、1日で1階ぶん建つ。毎日高くなる */
function tower(){const s=sky(),n=s.n,ps=PS,off=rest(ps),wait=ps.find(p=>state(p)==="wait"),q=(c,k=.85)=>dim(c,n*k),w=still?0:clockw/1000;let o=heaven("sk6");
 const high=days>=20,mid=days>=7;
 o+=high?[[20,112,2.6],[110,118,2.2],[180,114,2.8],[290,120,2.4],[340,112,2]].map(([x,y,k],i)=>cloud(x+wave(.25,i)*5-20,y,k,q("#fff",.7),.95)).join(""):[[0,70,30],[28,84,26],[56,62,24],[82,80,30],[168,76,26],[196,66,24],[318,72,34]].map(([x,y,g],i)=>rec(x,y+(mid?30:0),g,80,q(["#a9bccb","#bccbd6"][i%2]))+(n>.35?[0,1,2,3].map(z=>(z+i)%3?rec(x+5+(z%2)*9,y+(mid?30:0)+6+(z>>1)*10,4,5,"#ffd97a",.5):"").join(""):"")).join("");
 if(!mid&&!high)o+=rec(0,116,350,14,q("#8fae86"));if(high)o+=`<g transform="translate(${(w*12)%420-40} 52)">`+pa("M0 0h20q6 1 7 4H2z",q("#fff"))+pa("M8 2l-4 9h4l7 -9z",q("#cfd9df"))+pa("M0 0l-3 -6h4l4 6z",q("#d8574a"))+"</g>";
 const X=236,W=70,F=24,below=Math.min(2,days-1),base=mid||high?130:116,top=base-F*(below+1);
 const floor=(y,f,lit,parts)=>{let g="";if(parts>=1)g+=rec(X,y+3,W,F-3,q(["#f3e2c7","#f1dcd6"][f%2]))+rec(X-3,y+F-3,W+6,3,q("#a9764a"));if(parts>=2)g+=[8,29,50].map(d=>rec(X+d,y+8,12,9,lit?"#ffd25e":q("#8fc1d8"),1)+rec(X+d+5.4,y+8,1.2,9,q("#f3e2c7"))).join("");if(parts>=3)g+=[8,29,50].map(d=>rec(X+d-1,y+17,14,3,q("#7b5b3e"),1)+cir(X+d+2,y+16.5,2,q("#e2607a"))+cir(X+d+6,y+16,2.2,q("#4fae62"))+cir(X+d+10,y+16.5,2,q("#ffc93d"))).join("");if(parts>=4)g+=pa(`M${X-7} ${y+4}L${X+4} ${y-6}H${X+W-4}L${X+W+7} ${y+4}Z`,q("#3f86c4"));return g};
 for(let f=0;f<below;f++)o+=floor(base-F*(f+1),f+days,n>.35&&!off,3);
 let parts=0;ps.forEach(p=>{const st=state(p);if(st==="done"||(st==="doing"&&t-p.a>8))parts=Math.max(1,Math.round(4*(p.i+1)/ps.length))});o+=floor(top,below+days,n>.35&&!off,parts);
 const load=ps.find(p=>state(p)==="wait"||(state(p)==="doing"&&t-p.a<=8)),nx=ps.find(p=>state(p)==="yet"),cur=load||nx,piece=Math.min(3,parts);
 o+=rec(120,44,5,90,q("#e8a92e",.5))+[52,66,80,94,108].map(y=>ln(`M121 ${y}l3 12M124 ${y}l-3 12`,q("#a8741a",.5),1)).join("")+ln("M88 46H300",q("#e8a92e",.5),4)+ln("M122.5 36L92 45M122.5 36L250 45",q("#7b6a45",.5),1)+rec(90,47,14,9,q("#5b6570",.5),1)+rec(125,48,11,11,q("#d8574a",.6),1.5)+rec(128,50,6,5,n>.35&&!off?"#ffe08a":q("#cfe9f5"),1);
 if(cur){const k=load&&state(load)==="doing"?Math.min(1,(t-load.a)/8):0,sway=(load&&k===0?wave(2.2)*9:wave(.8)*2)*(1-k),cx=(load?154:160)+(X+W/2-(load?154:160))*k,cy=(load?70:62)+(top+6-(load?70:62))*k*k;o+=ln(`M${cx} 46L${cx+sway} ${cy-6}`,q("#4a4f55",.4),1.2)+`<g transform="translate(${(cx+sway).toFixed(1)} ${cy.toFixed(1)})">`+ln("M-12 0L0 -6L12 0",q("#4a4f55",.4),1.2)+[rec(-15,0,30,13,q("#f3e2c7"),1),rec(-13,0,26,12,q("#7b5b3e"),1)+rec(-11,2,10,8,q("#8fc1d8"))+rec(1,2,10,8,q("#8fc1d8")),rec(-13,5,26,6,q("#7b5b3e"),1)+cir(-7,4,3.4,q("#e2607a"))+cir(0,3,3.6,q("#4fae62"))+cir(7,4,3.4,q("#ffc93d")),pa("M-19 10L-10 0H10L19 10Z",q("#3f86c4"))][piece]+"</g>"}
 const mx=off?X+58:206,my=off?top+22:base-12;if(!off){o+=(high||mid?rec(186,base-3,46,3,q("#a9764a"),1):"")+`<g transform="translate(${mx} ${my-(wait?0:Math.abs(wave(4))*1.5)})">`+rec(-4,-3,8,11,q("#e8833a",.5),2.5)+cir(0,-7,4.4,q("#f3c9a0",.4))+pa("M-5.2 -8a5.2 5.2 0 0 1 10.4 0h1.4v1.4h-13.2v-1.4z",q("#ffd23f",.3))+cir(-1.4,-6.4,.8,"#2b1a10")+cir(1.8,-6.4,.8,"#2b1a10")+(wait?rec(4,-3,4,4,"#fff",1)+ln(`M6 -5q1.5 -2 0 -4`,"#fff",.9):ln(`M4 0l4 ${-4+wave(4)*2}`,q("#e8833a",.5),2.4))+"</g>"}
 if(wait)o+=tag(204,base-56,62,mins(wait)?`お茶して待つ ${mins(wait)}分`.replace("お茶して待つ","休けい"):"合図まち");
 if(off)o+=[0,1,2].map(i=>tx(X+W+4+i*6,top-4-i*8+wave(1.5,i),"z","#fff",`opacity="${.9-i*.2}"`)).join("");
 return o+rec(8,104,42,19,"#ffffffe6",9.5)+tx(29,117,`${days}階`,"#206045",'text-anchor="middle"')}


const LIST=[["列車",rail],["猫",cat],["水そう",tank],["玉ころがし",roll],["塔",tower],["気球",trip],["季節",year]];
return{names:LIST.map(x=>x[0]),
 draw(i,env){({t,days,season,found,clockw,still}=env);PS=env.ps.map((p,k,all)=>({...p,i:k,x:all.length>1?52+234*k/(all.length-1):170,late:p.a===Infinity?0:Math.max(0,p.a-p.s)}));return LIST[i][1]()},
 feed(x,y){food={x:Math.max(30,Math.min(320,x)),y:Math.min(70,Math.max(24,y)),w:clockw/1000}}};
})();
