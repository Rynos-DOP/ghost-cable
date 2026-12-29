'use strict';
(() => {
  const $=byID;
  let conversation=true, flags=false;
  const displayName=(r,k)=>k==='video'?'Video playback':r.speakers[k];
  const engineNames={Whisper:'Whisper',Parakeet:'Fast · Parakeet',Turbo:'Precision · Turbo',Nemotron:'Nemotron · Beta',Qwen:'Multilingual · Qwen'};
  const dbText=n=>(n>0?'+':'')+n+' dB';
  const monitors=document.querySelectorAll('.monitor');
  for(const box of monitors){
    box.querySelector('input').oninput=e=>send('levels',{monitorDB:+e.target.value});
    box.querySelector('button').onclick=()=>send('levels',{monitorDB:0});
  }
  $('micDB').oninput=e=>send('levels',{micDB:+e.target.value});
  for(const key of ['autoLevel','liveEnabled'])$(key).onchange=e=>send('levels',{[key]:e.target.checked});
  function fillEngines(select){
    const available=state.engines||['Whisper'];
    if(select.dataset.set!==available.join()){
      select.dataset.set=available.join();select.replaceChildren();
      for(const [key,title] of Object.entries(engineNames)){
        const o=new Option(title+(available.includes(key)?'':' · unavailable'),key);
        o.disabled=!available.includes(key);select.add(o);
      }
    }
    select.value=state.engine||'Whisper';
  }
  function tab(room){
    show('recorder');
    if(room!==(state.sourceID==='meeting')){
      if(['ready','armed'].includes(state.mode))send('room',{enabled:room});
      else $('note').textContent='Finish this take and choose New take to switch modes.';
    }
  }
  $('meetingTab').onclick=()=>tab(true);
  for(let n=1;n<=8;n++)$('roomCount').add(new Option(n===1?'Solo · 1 speaker':n+' speakers',n));
  $('roomChannels').onchange=e=>send('stereoRoom',{enabled:e.target.value==='2'});
  $('roomMic').onfocus=()=>send('sources');
  $('roomMic').onchange=e=>send('microphone',{uid:e.target.value});
  $('roomCount').onchange=e=>act('settings',{roomCount:+e.target.value});
  $('roomEngine').onchange=e=>act('settings',{engine:e.target.value,language:'auto'});
  $('autoRoom').onchange=e=>act('settings',{roomAuto:e.target.checked});
  function review(view){
    conversation=view==='read';flags=view==='flags';lastLine=-1;
    $('search').value='';renderList();$('list').scrollTop=0;drawPosition();
  }
  $('readView').onclick=()=>review('read');
  $('editView').onclick=()=>review('edit');
  $('checkView').onclick=()=>review('flags');
  $('nextFlag').onclick=()=>{
    if(conversation)review('edit');
    const all=[...$('list').querySelectorAll('.flagged')];
    if(!all.length)return;
    const next=all.find(el=>+el.dataset.index>Number($('nextFlag').dataset.last??-1))||all[0];
    $('nextFlag').dataset.last=next.dataset.index;
    lastLine=+next.dataset.index;next.scrollIntoView({block:'center'});play(selected().lines[lastLine].start/1000);
  };
  $('engine').onchange=()=>{$('engineHint').textContent={
    Nemotron:'Unified · experimental European speech recognition.',
    Turbo:'Whisper Large v3 Turbo · local, higher compute.',
    Whisper:'Multilingual · built-in Small or a custom model.',
    Parakeet:'Fast English and European speech. Choose Qwen for Mandarin.',
    Qwen:'Mandarin and English · use Detect automatically for mixed speech. Other languages may have approximate timing.'
  }[$('engine').value];};
  let page='recorder', selection='', filter='All recordings', lastRecords=null, priorPage='', mixID='';
  let pausedAt=0, lastLine=-1, lastJob='', priorPlaying='';
  const records=()=>state.records||[];
  const selected=()=>records().find(r=>r.id===selection);
  const status=()=>state.libraryStatus||{jobs:{},message:''};
  const jobs=()=>status().jobs;
  const label=t=>stamp(t).replace(/^00:/,'');
  const act=(name,fields={})=>send('lib.'+name,{id:selection,...fields});
  function element(tag,text,cls=''){
    const e=document.createElement(tag);e.textContent=text;e.className=cls;return e;
  }
  function button(text,click,cls='quiet-btn'){
    const b=element('button',text,cls);b.onclick=click;return b;
  }
  function bars(canvas,peaks,position){
    const ctx=canvas.getContext('2d'), w=canvas.width,h=canvas.height;
    ctx.clearRect(0,0,w,h);ctx.fillStyle='#35442d';
    const n=Math.min(Math.floor(w/4),peaks?.length||0);
    for(let i=0;i<n;i++){
      const size=Math.max(2,Math.min(h,Math.sqrt(peaks[Math.floor(i*peaks.length/n)])*h));
      ctx.fillRect(i*w/n,(h-size)/2,w/n-1,size);
    }
    if(position!==undefined){ctx.fillStyle='#dc1826';ctx.fillRect(position*w,0,3,h);}
  }
  function choose(id){
    if(selection!==id){flags=false;conversation=records().find(r=>r.id===id)?.source?.startsWith('Meeting')!==true;act('stop');selection=id;pausedAt=0;lastLine=-1;}
  }
  function show(next){
    if(page==='recorder' && state.previewing)send('stopPreview');
    if(next==='recorder')act('stop');
    delete $('nextFlag').dataset.last;page=next;$('search').value='';lastRecords=null;lastLine=-1;
    refresh();scheduleDraw();
  }
  $('libTab').onclick=()=>show('library');
  $('recTab').onclick=()=>tab(false);
  $('back').onclick=()=>show('library');
  $('import').onclick=()=>act('import');
  $('search').oninput=()=>renderList();
  $('micShortcut').onclick=()=>$('sourceShortcut').click();
  $('settings').onclick=$('speechShortcut').onclick=()=>{
    $('callers').value=state.callers||0;$('voices').value=state.voices||2;$('policy').value=state.policy||'ask';$('lang').value=state.language||'auto';
    $('sortformer').checked=!!state.sortformer;fillEngines($('engine'));$('engine').onchange();$('speechSheet').showModal();
  };
  $('doneSpeech').onclick=()=>{
    act('settings',{sortformer:$('sortformer').checked,engine:$('engine').value,callers:Number($('callers').value),voices:Number($('voices').value),policy:$('policy').value,language:$('lang').value});$('speechSheet').close();
  };
  $('chooseModel').onclick=()=>act('model');
  $('resetModel').onclick=()=>act('defaultModel');
  $('openText').onclick=()=>{
    if(selected()?.lines?.length)show('detail');else act('transcribe');
  };
  $('routing').onchange=()=>{
    const layout=$('routing').value;
    $('routeHint').textContent={split:'Left · source / Right · microphone',mixed:'Source and microphone together in one stereo file.',tracks:'Two matching files in a new “Name - Tracks” folder.'}[layout];
    $('enhanceBox').hidden=layout!=='mixed';
    if(layout!=='mixed')$('enhanceSpeech').checked=false;
    const gain=layout==='mixed'?50:100;
    for(const id of ['appLevel','micLevel']){$(id).value=gain;$(id).oninput();}
  };
  $('closeMix').onclick=()=>$('mixSheet').close();
  for(const id of ['appLevel','micLevel']){
    const f=$(id);f.oninput=()=>f.nextElementSibling.textContent=f.value+'%';
  }
  for(const type of ['Wav','Mp3'])$('export'+type).onclick=()=>{
    $('mixSheet').close();
    act('audio',{id:mixID,layout:$('enhanceSpeech').checked?'speech':$('routing').value,type:type.toLowerCase(),app:$('appLevel').value/100,mic:$('micLevel').value/100});
  };
  function play(time) {
    if(!$('listen').disabled){pausedAt=0;act('play',{time});}
  }
  $('listen').onclick=()=>{
    if(status().playing===selection)act('pause');
    else if(status().paused===selection)act('play');
    else play(pausedAt);
  };
  $('scrub').onclick=e=>{
    pausedAt=selected().duration*clip(e.offsetX/$('scrub').clientWidth,0,.999);
    play(pausedAt);drawPosition();
  };
  function side(){
    const root=$('filters'),r=selected();root.replaceChildren();
    if(page==='detail' && r){
      root.append(element('strong',r.title),element('small',r.source+' · '+label(r.duration)));
      root.append(element('small',(r.engine||'Whisper')+' · '+(r.detection||'Local')));
      const controls=element('details','');
      controls.append(element('summary','Detection & engines'));
      const switchEngine=element('select','');fillEngines(switchEngine);
      switchEngine.onchange=()=>act('settings',{engine:switchEngine.value,language:'auto'});
      controls.append(switchEngine);
      const count=element('select','');
      count.setAttribute('aria-label',r.dual?'Callers excluding microphone':'Speakers');
      for(let n=2;n<=8;n++)count.add(new Option(n+(r.dual?' callers · mic separate':' speakers'),n));
      count.value=Math.max(2,r.requested||(r.dual?state.callers:state.voices)||2);
      const detect=button(r.labeled?'Re-detect speakers':'Detect speakers',()=>act('detect',{count:Number(count.value)}),'labelAction');
      detect.title='Replace speaker labels while keeping text and timestamps. You can undo the last detection.';
      count.className='labelAction';
      const retry=button('Re-transcribe as copy',()=>{
        act('retry',{id:r.id,count:Number(count.value)});filter='All recordings';show('library');
      },'labelAction');
      retry.title='Run speech recognition and speaker detection again in a new library entry.';
      if(r.channelLabels)controls.append(element('small','Speakers follow left and right microphones.'),retry);else controls.append(count,detect,retry);
      if(!r.channelLabels && !r.dual && new Set(r.lines.filter(l=>l.speaker!=='video').map(l=>l.speaker)).size>1)
        root.append(button('Combine as one speaker',()=>act('detect',{count:1}),'labelAction'));
      if(r.priorLabels)root.append(button('Undo detection',()=>act('undoLabels'),'labelAction'));
      root.querySelectorAll('.labelAction').forEach(e=>e.disabled=!!jobs()[r.id]);
      for(const key of Object.keys(r.speakers).sort().filter(k=>k.startsWith('voice') || r.lines.some(l=>l.speaker===k))){
        const name=element('input','');name.value=r.speakers[key];name.maxLength=60;
        name.onchange=()=>act('speaker',{key,text:name.value.trim()||r.speakers[key]});
        const clips=r.lines.filter(l=>l.speaker===key).sort((a,b)=>(+!!a.check)-(+!!b.check)||(b.end-b.start)-(a.end-a.start));
        const sample=clips[0];if(!sample)continue;
        const preview=button('▶',()=>{if(!$('listen').disabled)act('play',{time:sample.start/1000,until:Math.min(sample.end/1000,sample.start/1000+6)});},'sample');
        preview.title='Listen to '+name.value;preview.setAttribute('aria-label',preview.title);
        const field=element('label',{app:'App audio',mic:'Microphone',mixed:'Mixed audio'}[key]||(r.dual?'Caller ':'Speaker ')+key.slice(5));const pair=element('div','','namePair');pair.append(name,preview);
        field.htmlFor=name.id='name-'+key;root.append(field,pair);
        const strip=element('canvas','','sampleWave');strip.width=320;strip.height=36;

        if(r.samples?.[key]?.length)bars(strip,r.samples[key]);else strip.hidden=true;
        root.append(strip);
      }
      const exclude=element('input','');exclude.type='checkbox';exclude.checked=!!r.excludeVideo;
      exclude.onchange=()=>act('exclude',{enabled:exclude.checked});
      const field=element('label','','exclude');field.append(exclude,' Exclude video playback from export');root.append(field);
      const select=element('select','');
      for(const [value,text] of [['','Export transcript…'],['txt','Text'],['md','Markdown'],['srt','Subtitles · SRT']])select.add(new Option(text,value));
      select.onchange=()=>{if(select.value)act('exportText',{type:select.value,conversation});select.value='';};
      const copy=button('Copy transcript',()=>act('exportText',{type:'copy',conversation}));
      select.disabled=copy.disabled=conversation&&!r.conversation;
      root.append(select,copy,controls);
      return;
    }
    for(const title of ['All recordings','Starred','In progress']){
      const b=button(title,()=>{filter=title;show('library');},filter===title?'selected':'');
      b.append(element('small',records().filter(r=>matches(r,title)).length));root.append(b);
    }
    if(r){
      const b=button(r.dual?'Mix & export audio…':'Export audio…',()=>{
        mixID=r.id;$('enhanceSpeech').checked=false;$('faders').hidden=!r.dual;
        $('routing').value=r.dual?'split':'mixed';$('routing').onchange();
        $('mixSheet').showModal();
      });
      b.disabled=!!jobs()[r.id];
      const remove=button('Move to Trash…',()=>act('delete'));remove.disabled=b.disabled;
      root.append(b,remove);
    }
  }
  function matches(r,title) {
    return title==='All recordings'||(title==='Starred'?r.star:jobs()[r.id]);
  }
  function renderList(){
    const root=$('list'),query=$('search').value.toLowerCase().trim();
    const oldScroll=root.scrollTop;root.replaceChildren();
    if(page==='detail' && selected()){
      const r=selected();
      const n=r.lines.filter(l=>l.check).length;
      $('checkView').textContent='Needs review · '+n;
      $('nextFlag').disabled=!n;
      for(const [id,on] of [['readView',conversation],['editView',!conversation&&!flags],['checkView',flags]])$(id).classList.toggle('selected',on);
      if(!r.conversation)act('read');
      if(conversation && !r.conversation){
        root.append(element('p','Formatting conversation…','passage'));
      }else if(conversation){
        for(const row of r.conversation){
          if(!(displayName(r,row.speaker)+' '+row.text).toLowerCase().includes(query))continue;
          const block=element('div','','passage turn'),p=element('p','');
          block.append(button(label(row.start/1000),()=>play(row.start/1000),'timeLink'),element('strong',displayName(r,row.speaker)),p);
          row.parts.forEach((text,n)=>{
            const i=row.index+n,span=element('span',text);
            span.dataset.index=i;span.title=label(r.lines[i].start/1000);
            span.onclick=()=>{if(window.getSelection().isCollapsed)play(r.lines[i].start/1000);};
            if(n)p.append(' ');p.append(span);
          });
          root.append(block);
        }
      }else r.lines.forEach((line,i)=>{
        if(flags&&!line.check)return;
        if(!(displayName(r,line.speaker)+' '+line.text).toLowerCase().includes(query))return;
        const block=element('div','','passage');block.dataset.index=i;
        const t=button(label(line.start/1000),null,'timeLink');
        block.onclick=e=>{
          if(e.target.closest('select,.confirm') || (e.target===p && !window.getSelection().isCollapsed))return;
          play(line.start/1000);
        };
        const p=element('p',line.text);p.contentEditable='plaintext-only';
        p.onblur=()=>{if(p.textContent!==line.text)act('text',{id:r.id,index:i,text:p.textContent});};
        const speaker=element('select','','voiceLabel');
        speaker.setAttribute('aria-label','Speaker at '+label(line.start/1000));
        for(const k of Object.keys(r.speakers)){
          if(r.dual?(['mic','app'].includes(k)||k.startsWith('voice')):k==='mixed'||k.startsWith('voice'))speaker.add(new Option(r.speakers[k],k));
        }
        speaker.add(new Option('Video playback','video'));
        speaker.value=line.speaker;
        speaker.onchange=()=>act('assign',{index:i,key:speaker.value});
        block.append(t,speaker);
        if(line.check){
          block.classList.add('flagged');
          const ok=button(line.overlap?'Overlap · Confirm':'⚑ Confirm speaker',()=>act('assign',{index:i,key:line.speaker}),'confirm');block.append(ok);
        }
        block.append(p);root.append(block);
      });
      lastLine=-1;
    }else{
      const filtered=records().filter(r=>matches(r,filter) && (r.title+' '+r.source).toLowerCase().includes(query));
      if(!filtered.some(r=>r.id===selection))choose(filtered[0]?.id||'');
      for(const r of filtered){
        const row=element('div','','recordRow'+(selection===r.id?' active':''));
        row.tabIndex=0;row.setAttribute('role','button');
        row.onclick=()=>{choose(r.id);renderList();side();drawPosition();};
        row.onkeydown=e=>{if(e.key==='Enter')row.click();};
        const star=button(r.star?'★':'☆',e=>{e.stopPropagation();act('star',{id:r.id});},'rowButton');
        star.title=r.star?'Remove star':'Star this recording';
        const track=element('div','','track');
        track.append(element('strong',r.title),element('small',new Date(r.date).toLocaleDateString()+' · '+r.source));
        const graph=element('canvas','','spark');graph.width=320;graph.height=70;bars(graph,r.peaks);
        const job=jobs()[r.id];
        const tag=element('span',job?Math.floor(job.progress*100)+'%':r.lines?'✓ Ready':'Transcribe','tag');
        if(job){
          const bar=element('progress','');bar.value=job.progress;tag.title=job.kind;tag.append(bar);
        }else{
          tag.replaceChildren(button(r.lines?'✓ Ready':'Transcribe',e=>{
            e.stopPropagation();choose(r.id);if(r.lines)show('detail');else act('transcribe');
          }));
        }
        row.append(star,track,graph,element('span',label(r.duration),'length'),tag);root.append(row);
      }
    }
    if(page==='detail')$('libTitle').textContent=conversation?'Transcript':'Speaker review';
    if(!root.children.length)root.append(element('p',records().length?'No matches.':'Save a take or import audio to start your library.'));
    root.scrollTop=oldScroll;
    if(page!=='recorder')side();
    drawPosition();
  }
  function drawPosition(){
    const r=selected();$('dock').hidden=!r;if(!r)return;
    const playing=status().playing===selection;
    const time=playing||status().paused===selection?status().position:pausedAt;
    $('playTime').textContent=label(time);$('duration').textContent=label(r.duration);
    const glyph=playing?'Ⅱ':'▶';
    if($('listen').textContent!==glyph)$('listen').textContent=glyph;
    $('listen').setAttribute('aria-label',playing?'Pause playback':'Play recording');
    $('listen').disabled=['armed','recording','paused'].includes(state.mode);
    $('listen').title=$('listen').disabled?'Stop capture to listen':'Play or pause';
    $('openText').hidden=page==='detail';
    $('openText').disabled=!!jobs()[r.id];
    $('openText').textContent=jobs()[r.id]?.kind || (r.lines?'Open transcript':'Transcribe');
    bars($('scrub'),r.peaks,time/r.duration);
    if(page!=='detail')return;
    const i=r.lines.findLastIndex(line=>line.start<=time*1000 && line.end>=time*1000);
    if(i!==lastLine){
      lastLine=i;
      document.querySelector('[data-index].active')?.classList.remove('active');
      const active=document.querySelector('[data-index="'+i+'"]');
      active?.classList.add('active');
      if(playing && !$('search').value && !document.activeElement.isContentEditable)active?.scrollIntoView({block:'nearest'});
    }
  }
  function refresh(){
    const recorder=page==='recorder',detail=page==='detail';
    for(const box of document.querySelectorAll('.time-module,.source,.instrument'))box.hidden=!recorder;
    $('library').hidden=$('shelf').hidden=recorder;
    $('library').classList.toggle('detail',detail);
    $('import').hidden=detail;$('back').hidden=!detail;
    $('reviewTools').hidden=!detail;
    document.body.classList.toggle('reviewing',detail);
    $('libTitle').textContent=detail?(conversation?'Transcript':'Speaker review'):'Recordings';
    $('search').placeholder=detail?'Search transcript':'Search recordings';
    const room=state.sourceID==='meeting';
    const active=['recording','paused'].includes(state.mode);
    $('gainBox').hidden=!room || !(active || ['ready','armed'].includes(state.mode));
    $('micDB').disabled=$('autoLevel').checked=!!state.autoLevel;
    $('micDB').value=state.micDB||0;
    $('dbRead').textContent=state.autoLevel&&!active?'—':dbText(Math.round((state.autoLevel?state.appliedDB:state.micDB)||0));
    $('liveEnabled').disabled=!state.liveAvailable;
    $('liveEnabled').checked=!!state.liveEnabled;
    const box=$('captionBox');
    box.hidden=!room || !(state.liveEnabled || state.caption) || !(active || ['ready','armed'].includes(state.mode));
    const preview=state.loadingCaptions?'Loading local captions… You can record while the model loads.':active?(state.caption||'Listening…'):'Parakeet · Live preview will appear here. Use headphones to keep music out of the mic.';
    if(box.textContent!==preview){box.textContent=preview;box.scrollTop=box.scrollHeight;}
    for(const control of monitors){
      control.hidden=!control.closest('#dock') && state.mode!=='trim';
      control.querySelector('input').value=state.monitorDB||0;
      control.querySelector('output').textContent=dbText(state.monitorDB||0);
    }
    const stereoRoom=room && !!state.stereoRoom;
    document.body.classList.toggle('stereoRoom',stereoRoom);
    $('roomChannels').value=stereoRoom?'2':'1';
    $('roomChannels').disabled=state.mode!=='ready';
    $('autoLevel').disabled=false;
    if(stereoRoom){
      $('micDB').disabled=$('autoLevel').disabled=true;
      $('autoLevel').checked=false;
      $('micDB').value=0;
      $('dbRead').textContent='0 dB';
    }
    document.body.classList.toggle('room',room);
    $('meetingTab').classList.toggle('selected',recorder&&room);
    $('roomSetup').hidden=$('roomOptions').hidden=!room;
    $('sourceShortcut').hidden=$('micShortcut').hidden=$('speechShortcut').hidden=room;
    $('remaining').hidden=!['ready','armed','paused','recording'].includes(state.mode);
    $('remaining').textContent=state.remaining>=0?'≈ '+stamp(state.remaining)+' left · '+state.limitReason:'Time left unavailable';
    $('remaining').title='Estimated from free space, save headroom and the per-file WAV limit.';
    $('remaining').classList.toggle('low',state.remaining>=0&&state.remaining<600);
    if(room){
      updateSelector('roomMic',state.microphones?.length?state.microphones:[{id:'',name:'No microphone'}],state.microphoneUID);
      $('roomMic').disabled=state.mode!=='ready';
      if(!state.microphones?.length)$('roomMic').selectedIndex=0;
      $('roomCount').disabled=stereoRoom;$('roomCount').value=stereoRoom?2:state.roomCount||0;fillEngines($('roomEngine'));
      $('autoRoom').checked=!!state.roomAuto;
      $('waveTitle').textContent=state.mode==='trim'?'Trim meeting':stereoRoom?'Left mic / Right mic · separate voices':'Room microphone';
      if(state.sourceValid===false && state.mode==='ready')$('note').textContent='Select an available microphone.';
      if(state.mode==='ready'||state.mode==='recording')$('screenInfo').textContent=stereoRoom?'Stereo · 48 kHz':'Mono · 48 kHz';
    }
    $('recTab').classList.toggle('selected',recorder&&!room);$('libTab').classList.toggle('selected',!recorder);
    $('recTab').textContent=!room&&state.mode==='recording'&&!recorder?'● '+stamp(state.total):'Recorder';
    $('meetingTab').textContent=room&&state.mode==='recording'&&!recorder?'● '+stamp(state.total):'Meeting';
    $('micShortcut').disabled=$('sourceShortcut').disabled;
    $('micName').textContent=state.microphones?.find(m=>m.id===state.microphoneUID)?.name || (state.microphoneUID?'Unavailable':'Off');
    $('policyName').textContent=({off:'Off',auto:'After saving',ask:'Ask me'})[state.policy]||'Ask me';
    $('modelName').textContent=state.model||'Built-in · Small';
    $('shelfVersion').textContent=$('version').textContent;
    const dual=!room&&!!state.microphoneUID && ['recording','paused'].includes(state.mode);
    document.body.classList.toggle('dual',dual);
    document.querySelectorAll('.lanes b,.meter-row b').forEach((b,i)=>b.textContent=room&&!stereoRoom?'M':(dual?['App','Mic']:['L','R'])[i%2]);
    document.querySelector('.meter-heading h2').textContent=room?'Microphone level':'Peak level';
    if(dual)$('waveTitle').textContent='App & microphone';
    const jobList=Object.values(jobs()),job=(jobs()[selection]?.kind!=='Queued' && jobs()[selection])||jobList.find(j=>j.kind!=='Queued')||jobList[0];
    const typing=jobList.some(j=>['Transcribing','Detecting speakers'].includes(j.kind));
    let pose=detail?'read':recorder?state.mode:'library';
    if(!['recording','paused','armed'].includes(pose) && job)pose=typing?'typing':'saving';
    ghostLCD(pose,state.choosingLocation,Math.max(state.levelL||0,state.levelR||0));
    const ask=records().find(r=>r.ask && !r.lines && !jobs()[r.id]);
    const jobText=job?job.kind+' · '+Math.floor(job.progress*100)+'%':'';
    const panel=$('speechProgress');
    panel.hidden=!job;
    if(job){
      const estimate=job.eta>0?' · about '+label(Math.ceil(job.eta))+(job.stageOnly?' left in this step':' left'):'';
      panel.firstElementChild.textContent=jobText+estimate;
      panel.lastElementChild.value=job.progress;
    }
    $('libNote').textContent=job?'':status().message||(detail?conversation?'Click text to listen. Choose All passages to edit or assign speakers.':'Click a passage to listen. Edit text or choose a speaker.':'');
    const key=jobText+(ask?.id||'');
    if(key!==lastJob){
      lastJob=key;const box=$('job');box.replaceChildren();box.hidden=!job&&!ask;
      if(job){
        const bar=element('progress','');bar.value=job.progress;
        box.append(bar,element('span',jobText),button('Library',()=>show('library')));
      }else if(ask){
        box.append(button('Transcribe '+ask.title+'?',()=>act('transcribe',{id:ask.id})),button('Later',()=>act('dismiss',{id:ask.id})));
      }
    }
    if(recorder && !job && status().message && !state.notice && state.mode==='ready')$('note').textContent=status().message;
    if(!recorder){
      if(priorPlaying && !status().playing && pausedAt===0)lastLine=-1;
      priorPlaying=status().playing;
      if(lastRecords!==state.records || priorPage!==page){
        const before=lastRecords?.find(r=>r.id===selection);
        if(detail && before && JSON.stringify(before)===JSON.stringify(selected()) && priorPage===page){
          lastRecords=state.records;
          $('filters').querySelectorAll('.labelAction').forEach(e=>e.disabled=!!jobs()[selection]);
        }else
        if(!document.activeElement.isContentEditable && !document.activeElement.closest('#filters input')){
          lastRecords=state.records;priorPage=page;renderList();
        }
      }
      drawPosition();
    }
  }
  window.updateLibrary=refresh;
  refresh();send('ready');
})();
