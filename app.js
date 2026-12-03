const rows = [
  ['👨🏻','1***3','49,918.07','—','—'],['👨🏽','1***3','49,918.07','—','—'],['🧑🏽','1***7','49,918.07','—','—'],['👩🏼','0***d','47,196.37','—','—'],['👨🏾','4***0','39,749.62','—','—'],['🧔🏿','0***6','38,937.00','—','—'],['🧑🏻','1***7','29,950.84','—','—'],['👨🏿','1***1','19,967.22','—','—'],['👩🏽','1***1','19,967.22','—','—'],['🧑🏻','5***8','12,450.00','—','—'],['👨🏽','7***2','9,875.00','—','—'],['👩🏻','2***4','5,000.00','—','—']
];
const history = [ ['1.27x','blue'],['11.51x',''],['8.55x',''],['2.19x',''],['3.23x',''],['1.76x','blue'],['3.05x',''],['1.00x','low'],['2.94x',''],['1.88x','blue'] ];
const $ = (selector, root=document) => root.querySelector(selector);
const $$ = (selector, root=document) => [...root.querySelectorAll(selector)];
const list = $('#bet-list');
function renderRows(mode='all') {
  let visible = [...rows];
  if(mode==='top') visible.sort((a,b)=>parseFloat(b[2].replace(',',''))-parseFloat(a[2].replace(',','')));
  if(mode==='previous') visible=visible.slice(0,7);
  list.innerHTML=visible.map(row=>`<div class="bet-row"><div class="player"><span class="player-avatar">${row[0]}</span><span class="player-name">${row[1]}</span></div><span>${row[2]}</span><span>${row[3]}</span><span class="win">${row[4]}</span></div>`).join('');
}
renderRows();
$('#history-strip').innerHTML=history.map(([value,color])=>`<span class="history-chip ${color}">${value}</span>`).join('')+'<button class="history-more">•••</button>';

$$('.bets-tabs button').forEach(button=>button.addEventListener('click',()=>{
  $$('.bets-tabs button').forEach(item=>item.classList.remove('selected'));
  button.classList.add('selected'); renderRows(button.dataset.list);
}));

$$('.bet-panel').forEach(panel=>{
  const input=$('.stake-input',panel), betButton=$('.bet-button',panel), amount=$('.bet-amount',panel), action=$('.bet-action',panel);
  function update(){const value=Math.max(0,Number(input.value.replace(',','.'))||0);input.value=String(value);amount.textContent=`${value.toLocaleString('fr-FR')} XAF`;}
  input.addEventListener('change',update); input.addEventListener('input',()=>{amount.textContent=`${(Number(input.value.replace(',','.'))||0).toLocaleString('fr-FR')} XAF`;});
  $('.minus',panel).addEventListener('click',()=>{input.value=Math.max(0,(Number(input.value)||0)-10);update();});
  $('.plus-step',panel).addEventListener('click',()=>{input.value=(Number(input.value)||0)+10;update();});
  $$('.quick-stakes button',panel).forEach(button=>button.addEventListener('click',()=>{input.value=button.textContent.replace(',','');update();}));
  $$('.bet-tabs button[data-mode]',panel).forEach(button=>button.addEventListener('click',()=>{
    $$('.bet-tabs button[data-mode]',panel).forEach(item=>item.classList.remove('active'));button.classList.add('active');
    if(button.dataset.mode==='auto'){panel.dataset.auto='true';}else{delete panel.dataset.auto;}
  }));
  $('.panel-toggle',panel).addEventListener('click',()=>panel.classList.toggle('collapsed'));
  betButton.addEventListener('click',()=>{
    if(betButton.classList.contains('placed')&&isFlying){const won=(Number(input.value)||50)*flightMultiplier;action.textContent=`ENCAISSÉ ${flightMultiplier.toFixed(2)}x`;amount.textContent=`${won.toLocaleString('fr-FR',{maximumFractionDigits:2})} XAF`;betButton.classList.remove('placed');betButton.classList.add('cashed');return;}
    if(!isFlying){action.textContent='PARI PLACÉ';betButton.classList.add('placed');}else{action.textContent='EN ATTENTE';}
  });
});

let isFlying=false, flightMultiplier=1, round=8421, timer=null;
const card=$('#flight-card'), multiplier=$('#multiplier'), plane=$('#plane'), line=$('.curve-path'), status=$('#flight-status'), crash=$('#crash-flash');
function setWaiting(){
  isFlying=false;flightMultiplier=1;
  card.classList.remove('flying');crash.classList.remove('show');multiplier.style.color='#fff';multiplier.innerHTML='1.00<span>x</span>';
  line.querySelector('.curve-path').setAttribute('d','M0 500');
  line.querySelector('.area-path').setAttribute('d','M0 500 L0 500 Z');
  plane.style.left='-30%';plane.style.top='90%';plane.style.transform='rotate(-13deg)';
  $$('.bet-button').forEach(button=>{button.classList.remove('placed','cashed');$('.bet-action',button).textContent='PARI';});
  setTimeout(startFlight,3500);
}
function startFlight(){
  isFlying=true;card.classList.add('flying');const duration=7800,started=Date.now(),crashAt=3.83;
  timer=setInterval(()=>{
    const progress=Math.min(1,(Date.now()-started)/duration);
    flightMultiplier=Math.exp(Math.log(crashAt)*progress);
    multiplier.innerHTML=`${flightMultiplier.toFixed(2)}<span>x</span>`;
    const x=progress*580,y=500-progress*150;
    const curve=`M0 500 C${x*.3} 500 ${x*.52} ${500-progress*275} ${x} ${y}`;
    line.querySelector('.curve-path').setAttribute('d',curve);
    line.querySelector('.area-path').setAttribute('d',`${curve} L${x} 500 L0 500 Z`);
    plane.style.left=`calc(${x/10}% - 1.5%)`;plane.style.top=`calc(${y/5}% - 20%)`;
    plane.style.transform=`rotate(${-Math.atan2(progress*125,Math.max(1,progress*580*.48))*180/Math.PI}deg)`;
    if(progress>=1){clearInterval(timer);endFlight(crashAt);}
  },70);
}
function endFlight(value){
  isFlying=false;flightMultiplier=value;multiplier.style.color='#ff1749';multiplier.innerHTML=`${value.toFixed(2)}<span>x</span>`;
  $('#crash-value').textContent=`${value.toFixed(2)}x`;crash.classList.add('show');
  $$('.bet-button').forEach(button=>{if(button.classList.contains('placed')){button.classList.remove('placed');$('.bet-action',button).textContent='PARI';}});
  const chip=document.createElement('span');chip.className='history-chip';chip.textContent=`${value.toFixed(2)}x`;$('#history-strip').prepend(chip);
  round++;
  setTimeout(setWaiting,1800);
}
setWaiting();
