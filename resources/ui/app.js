'use strict';

const byID = id => document.getElementById(id);
const clip = (value, minimum, maximum) => Math.min(maximum, Math.max(minimum, value));
const precise = seconds => seconds.toFixed(2) + ' s';
function stamp(seconds) {
  const s = Math.floor(Math.max(0, seconds));
  return [Math.floor(s / 3600), Math.floor(s / 60) % 60, s % 60]
    .map(number => String(number).padStart(2, '0')).join(':');
}
const state = {
  mode:'ready', total:0, segment:0, rate:0, levelL:0, levelR:0, inTime:0, outTime:0,
  previewing:false, previewTime:0, format:'wav', bitrate:320, sourceID:'system',
  sources:[{id:'system',name:'Mac output'}], sourceValid:true, preRoll:false,
  version:'', build:'', saved:false, choosingLocation:false, notice:'', wave:null
};
const channel = window.webkit?.messageHandlers?.ghost;
function send(action, fields = {}) { channel?.postMessage({action, ...fields}); }
let connected = false;
let frameRequest = 0;
let drag = null;
let localRange = null;

function scheduleDraw() {
  if (frameRequest) return;
  frameRequest = requestAnimationFrame(() => { frameRequest = 0; drawWave(); });
}

window.ghostUpdate = function (patch) {
  if (!patch || typeof patch !== 'object') return;
  const previousMode = state.mode;
  Object.assign(state, patch);
  if (previousMode !== state.mode) {
    drag = null;
    localRange = null;
    if (state.mode === 'ready' && !patch.wave) state.wave = null;
  }
  if (localRange && !drag && (
    (Math.abs(state.inTime - localRange.start) < .002 && Math.abs(state.outTime - localRange.end) < .002)
    || performance.now() - localRange.updated > 1500)) localRange = null;
  connected = true;
  updateControls();
  updateLevels();
  scheduleDraw();
  if (previousMode !== 'trim' && state.mode === 'trim') byID('inHandle').focus({preventScroll:true});
};

const sourceName = () => state.sources?.find(source => source.id === state.sourceID)?.name
  || (state.sourceID === 'system' ? 'Mac output' : 'Selected app');
function chooseSources() {
  const items = Array.from(state.sources || []);
  if (!items.some(source => source.id === 'system')) items.unshift({id:'system',name:'Mac output'});
  if (!items.some(source => source.id === state.sourceID)) items.push({id:state.sourceID,name:'Unavailable app'});
  updateSelector('sourceSelect',items,state.sourceID);
  const microphones = [{id:'',name:'Off'}, ...(state.microphones || [])];
  const uid = state.microphoneUID || '';
  if (!microphones.some(mic => mic.id === uid)) microphones.push({id:uid,name:'Unavailable microphone'});
  updateSelector('microphoneSelect',microphones,uid);
}
function updateSelector(id,items,selected) {
  const selector = byID(id);
  // Avoid replacing an open native popup menu on each capture tick.
  const key = JSON.stringify(items);
  if (key !== selector.dataset.choices) {
    const options = items.map(source => new Option(source.name, source.id));
    selector.replaceChildren(...options);
    selector.dataset.choices = key;
  }
  if (selector.value !== selected) selector.value = selected;
}
function updateControls() {
  const recording = state.mode === 'recording', paused = state.mode === 'paused';
  const armed = state.mode === 'armed', ready = state.mode === 'ready';
  const trimming = state.mode === 'trim', stopped = state.mode === 'stopped';
  const saving = state.mode === 'saving', take = stopped || trimming;
  document.body.dataset.mode = state.mode;
  byID('totalTime').textContent = stamp(state.total);
  byID('sectionTime').textContent = stamp(state.segment);
  byID('version').textContent = state.version && state.build ? 'v' + state.version + ' · build ' + state.build : '';
  const rec = byID('rec');
  rec.classList.toggle('active',recording);
  rec.disabled = !connected || !(ready || armed || paused) || (!paused && state.sourceValid === false);
  rec.setAttribute('aria-label',paused ? 'Resume recording' : 'Record');
  rec.title = paused ? 'Resume this take in a new section' : 'Start recording';
  byID('pause').disabled = !recording;
  byID('stop').disabled = !(recording || paused);
  byID('sourceShortcut').disabled = !(ready || armed) || !connected;
  byID('sourceName').textContent = sourceName();
  byID('microphoneSelect').disabled = armed;
  byID('sourceSelect').disabled = armed;
  byID('preRoll').checked = state.preRoll;
  chooseSources();
  byID('formatShortcut').disabled = saving;
  byID('prefsFormat').value = state.format;
  byID('prefsBitrate').value = String(state.bitrate);
  byID('bitrateRow').hidden = state.format !== 'mp3';
  const rate = state.rate > 0 ? (state.rate / 1000).toLocaleString(undefined,{maximumFractionDigits:2}) + ' kHz' : '';
  byID('formatSummary').textContent = state.format === 'mp3' ? 'MP3 · ' + state.bitrate + ' kbps' : (rate ? 'WAV · ' + rate : 'WAV');
  byID('screenInfo').textContent = ({paused:'Paused',armed:'Pre-roll armed',stopped:'Take complete',saving:'Saving…',trim:'Trim'})[state.mode] || '';
  byID('waveTitle').textContent = trimming ? 'Trim waveform' : 'Stereo waveform';
  byID('reviewBar').hidden = !trimming;
  byID('inHandle').hidden = !trimming;
  byID('outHandle').hidden = !trimming;
  byID('preview').textContent = state.previewing ? '■ Stop preview' : '▶ Play selection';
  byID('takeActions').hidden = !take;
  byID('editAgain').hidden = !stopped;
  byID('saveAgain').hidden = !stopped;
  byID('note').textContent = state.notice || (paused ? 'Press REC to resume.' : '');
  window.updateLibrary?.();
}
byID('rec').onclick = () => send('record');
byID('pause').onclick = () => send('pause');
byID('stop').onclick = () => send('stop');
byID('newTake').onclick = () => send('newTake');
byID('editAgain').onclick = () => send('trim');
byID('saveAgain').onclick = byID('reviewSave').onclick = () => send('save');
byID('preview').onclick = () => send(state.previewing ? 'stopPreview' : 'preview');
byID('formatShortcut').onclick = () => { byID('formatSheet').showModal(); byID('prefsFormat').focus(); };
byID('sourceShortcut').onclick = () => { send('sources'); byID('sourceSheet').showModal(); byID('sourceSelect').focus(); };
byID('doneFormat').onclick = () => byID('formatSheet').close();
byID('doneSource').onclick = () => byID('sourceSheet').close();
byID('microphoneSelect').onchange = event => send('microphone',{uid:event.target.value});
byID('sourceSelect').onchange = event => send('source',{sourceID:event.target.value});
byID('preRoll').onchange = event => send('arm',{enabled:event.target.checked});
function prefsChanged() {
  const format = byID('prefsFormat').value;
  byID('bitrateRow').hidden = format !== 'mp3';
  send('prefs',{format,bitrate:Number(byID('prefsBitrate').value)});
}
byID('prefsFormat').onchange = prefsChanged;
byID('prefsBitrate').onchange = prefsChanged;

// The meter gives extra horizontal space to the last six dB of headroom.
const anchors = [[-60,0],[-24,.25],[-12,.47],[-6,2/3],[-3,5/6],[0,1]];
const dots = [[],[]];
function colorForDB(db) {
  if (db < -6) return '#20221c';
  const [a,b,t] = db < -3 ? [[255,199,0],[255,121,0],(db+6)/3] : [[255,121,0],[213,22,38],(db+3)/3];
  return 'rgb(' + a.map((v,i) => Math.round(v+(b[i]-v)*t)).join(',') + ')';
}
anchors.forEach(([db,position]) => {
  const label = document.createElement('span');
  label.style.left = position * 100 + '%';
  label.textContent = String(db).replace('-','−');
  byID('scale').append(label);
});
for (let i=0; i<43; i++) {
  const pos = i/42;
  const hi = anchors.findIndex((p,index) => index>0 && p[1]>=pos);
  const [loDB,loPos] = anchors[hi-1], [hiDB,hiPos] = anchors[hi];
  const db = loDB + (hiDB-loDB) * (pos-loPos)/(hiPos-loPos);
  for (const [index,id] of ['levelL','levelR'].entries()) {
    const dot = document.createElement('i');
    byID(id).append(dot);
    dots[index].push({element:dot,db,color:colorForDB(db),on:false});
  }
}
function updateLevels() {
  for (const [ch,value] of [state.levelL,state.levelR].entries()) {
    const db = 20 * Math.log10(Math.max(value || 0,.000001));
    const meterID = ch ? 'levelR' : 'levelL';
    byID(meterID).setAttribute('aria-valuenow',String(clip(Math.round(db),-60,0)));
    for (const dot of dots[ch]) {
      const on = dot.db <= db;
      if (on !== dot.on) { dot.on = on; dot.element.style.backgroundColor = on ? dot.color : ''; }
    }
  }
}

function range() {
  return localRange || {start:state.inTime,end:state.outTime};
}
function modifyRange(which, value) {
  const current = range();
  const gap = Math.min(.025,state.total);
  let {start,end} = current;
  if (which === 'in') start = clip(value,0,Math.max(0,end-gap));
  else end = clip(value,Math.min(state.total,start+gap),state.total);
  localRange = {start,end,updated:performance.now()};
  scheduleDraw();
}
function commitRange() {
  if (localRange) send('range',{inTime:localRange.start,outTime:localRange.end});
}
for (const [which,id] of [['in','inHandle'],['out','outHandle']]) {
  const element = byID(id);
  element.onpointerdown = event => {
    if (state.mode !== 'trim') return;
    if (state.previewing) send('stopPreview');
    event.preventDefault(); element.focus(); element.setPointerCapture(event.pointerId);
    drag = {id:event.pointerId,which};
  };
  element.onpointermove = event => {
    if (!drag || drag.id !== event.pointerId || drag.which !== which) return;
    const box = byID('plot').getBoundingClientRect();
    modifyRange(which,(event.clientX - box.left) / box.width * state.total);
  };
  element.onlostpointercapture = () => {
    if (drag && drag.which === which) { drag = null; commitRange(); }
  };
  element.onkeydown = event => {
    const current = range(), step = event.shiftKey ? 1 : .05;
    const at = which === 'in' ? current.start : current.end;
    const keyValues = {ArrowLeft:at-step,ArrowDown:at-step,ArrowUp:at+step,ArrowRight:at+step,Home:0,End:state.total};
    if (!(event.key in keyValues)) return;
    event.preventDefault(); if (state.previewing) send('stopPreview');
    modifyRange(which,keyValues[event.key]); commitRange();
  };
}

let rulerKey = '';
function drawRuler(start,width) {
  const labels = Array.from({length:5},(_,i) => {
    const time = start + i/4*width;
    return (width<4 ? time.toFixed(1) : Math.round(time)) + 's';
  });
  const key = labels.join('/');
  if (key === rulerKey) return;
  rulerKey = key;
  byID('ruler').replaceChildren(...labels.map((text,i) => {
    const span = document.createElement('span'); span.style.left = i*25 + '%'; span.textContent = text; return span;
  }));
}
const gridCell = document.createElement('canvas');
gridCell.width = gridCell.height = 4;
const cellContext = gridCell.getContext('2d');
cellContext.fillStyle = '#b8c3a3';
cellContext.fillRect(0,0,3.5,3.5);
function drawWave() {
  const canvas = byID('wave'), rect = canvas.getBoundingClientRect();
  const dpr = Math.min(window.devicePixelRatio || 1,2);
  const w = rect.width,h = rect.height;
  if (!w || !h) return;
  const physicalW = Math.round(w*dpr), physicalH = Math.round(h*dpr);
  if (canvas.width !== physicalW || canvas.height !== physicalH) {
    canvas.width = physicalW; canvas.height = physicalH;
  }
  const ctx = canvas.getContext('2d');
  ctx.setTransform(dpr,0,0,dpr,0,0);
  ctx.clearRect(0,0,w,h);
  ctx.fillStyle = ctx.createPattern(gridCell,'repeat');
  ctx.fillRect(0,0,w,h);
  const edit = state.mode === 'trim';
  const live = ['recording','paused','armed','ready'].includes(state.mode);
  const wave = state.wave;
  const start = Math.max(0,wave?.start || 0);
  const end = live ? Math.max(start+16,wave?.end || state.total) : Math.max(.001,state.total);
  const width = Math.max(end-start,.001);
  const waveSpan = (wave?.end || 0)-start;
  const cols = Math.max(1,Math.floor(w / 4));
  const selection = range();
  for (let ch=0;ch<(state.sourceID==="meeting" && !state.stereoRoom ?1:2);ch++) {
    const signal = (ch ? wave?.right : wave?.left) || [];
    const mid = Math.round(h*(state.sourceID==="meeting" && !state.stereoRoom ?.5:ch ? .73 : .25)/4)*4;
    const maxHeight = Math.floor((state.sourceID==="meeting" && !state.stereoRoom ?.44:.21)*h/4);
    for (let x=0;x<cols;x++) {
      const time = start+x*4/w*width, next = start+(x+1)*4/w*width;
      let peak = 0;
      if (waveSpan>0 && time < wave.end && signal.length) {
        const from = clip(Math.floor((time-start)/waveSpan*signal.length),0,signal.length-1);
        const to = clip(Math.ceil((next-start)/waveSpan*signal.length),from+1,signal.length);
        for (let i=from;i<to;i++) peak = Math.max(peak,signal[i]);
      }
      const extent = Math.round(Math.min(1,Math.pow(peak,.8)) * maxHeight);
      ctx.fillStyle = edit && (time < selection.start || time >= selection.end) ? '#869275' : extent ? '#35442d' : '#91a17f';
      for (let y=-extent; y<=extent; y++) ctx.fillRect(x*4,mid+y*4,3.5,3.5);
    }
  }
  if (edit) {
    const inPct = clip(selection.start/width,0,1), outPct = clip(selection.end/width,0,1);
    ctx.fillStyle = '#35452916';
    ctx.fillRect(0,0,w*inPct,h); ctx.fillRect(w*outPct,0,w*(1-outPct),h);
    for (const [id,time,pct] of [['inHandle',selection.start,inPct],['outHandle',selection.end,outPct]]) {
      const handle = byID(id);
      handle.style.left = pct*100 + '%';
      handle.setAttribute('aria-valuemin','0'); handle.setAttribute('aria-valuemax',String(state.total));
      handle.setAttribute('aria-valuenow',time.toFixed(3)); handle.setAttribute('aria-valuetext',precise(time));
    }
    byID('bounds').textContent = precise(selection.start) + ' – ' + precise(selection.end) + ' · ' + precise(selection.end-selection.start);
  }
  if (state.mode === 'recording' || state.mode === 'paused' || state.previewing) {
    const time = state.previewing ? state.previewTime : state.total;
    ctx.fillStyle = state.previewing ? '#002f6c' : '#c8102e';
    ctx.fillRect(clip((time-start)/width*w,0,w-2),0,2,h);
  }
  drawRuler(start,width);
}
new ResizeObserver(scheduleDraw).observe(byID('plot'));
document.fonts.ready.then(scheduleDraw);
updateControls(); scheduleDraw();

