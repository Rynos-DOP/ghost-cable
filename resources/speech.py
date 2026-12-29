"""Local Build 19 engines. Input is the library's private 16 kHz PCM scratch file."""
import os,sys,json,pathlib,subprocess,wave,re,difflib
os.environ.update(HF_HUB_OFFLINE='1',HF_HUB_DISABLE_TELEMETRY='1',TRANSFORMERS_OFFLINE='1')
base=pathlib.Path.home()/'Library/Application Support/Ghost Cable/Engines13'
engine,path,lang,speaker,dest=sys.argv[1:]
words=[]
def add(word,a,b,join=False):
    if not word.strip():return
    start=max(0,round(a*1000))
    words.append(dict(text=word.strip(),start=start,end=max(start+1,round(b*1000)),speaker=speaker,join=join))
def progress(x):print('p',round(x*1000),flush=True)
def parakeet():
    import audioop
    # Report real progress on long meetings. Split near a quiet boundary and
    # retain absolute times even when a whole block is silent.
    with wave.open(path,'rb') as f:
        assert (f.getframerate(),f.getsampwidth(),f.getnchannels())==(16000,2,1)
        n=f.getnframes()
        start=0
        while start<n:
            f.setpos(start)
            buf=f.readframes(180*16000)
            if not buf:raise EOFError('short WAV')
            if start+len(buf)//2<n:
                end=min(range(len(buf)-5*32000,len(buf)-3200,1600),
                        key=lambda i:audioop.rms(buf[i:i+3200],2))
                buf=buf[:end+1600]
            if audioop.max(buf,2)>0:
                clip=dest+'.wav'
                with wave.open(clip,'wb') as w:
                    w.setparams((1,2,16000,0,'NONE','not compressed'))
                    w.writeframes(buf)
                decode(clip,start/16000)
            start+=len(buf)//2
            progress(start/n)
def decode(clip,offset):
    out=dest+'.raw'
    pathlib.Path(out).unlink(missing_ok=True)
    exe=base/'fluid19' if (base/'fluid19').exists() else base/'fluidaudiocli'
    cmd=[str(exe),'transcribe',clip,'--model-version','nemotron-unified' if engine=='Nemotron' else 'v3','--word-timestamps','--output-json',out]
    if engine=='Parakeet' and exe.name=='fluid19':
        cmd.extend(['--local-model-dir',str(base.parent.parent/'FluidAudio/Models/parakeet-tdt-0.6b-v3')])
    if lang!='auto':cmd.extend(['--unified-language' if engine=='Nemotron' else '--language',lang])
    subprocess.run(cmd,check=True,stdout=subprocess.DEVNULL)
    result=json.load(open(out))
    for w in result['wordTimings']:add(w['word'],offset+w['startTime'],offset+w['endTime'])
    if result['text'].strip() and not result['wordTimings']:raise ValueError('missing timestamps')
def qwen():
    from mlx_audio.stt.utils import load_model,load_audio
    from mlx_audio.stt.models.qwen3_asr.qwen3_asr import split_audio_into_chunks
    model=load_model(str(base/'qmodel'))
    align=load_model(str(base/'qalign'))
    x=load_audio(path)
    languages=dict(en='English',zh='Chinese',fr='French',ja='Japanese',ko='Korean',de='German',es='Spanish',pt='Portuguese',it='Italian')
    for chunk,t in split_audio_into_chunks(x,16000,60):
        duration=len(chunk)/16000
        if not chunk.any():
            progress(min(1,(t+duration)*16000/len(x)))
            continue
        result=model.generate(chunk,temperature=0.,language=languages.get(lang),max_tokens=1600)
        text=result.text.strip()
        if text:
            language='Chinese' if re.search('[一-鿿]',text) else 'English'
            marks=align.generate(chunk,text=text,language=language).items
            # Retain ASR punctuation and original spacing even when the aligner
            # separates Han characters or normalizes numbers differently.
            tokens=list(re.finditer(r"[一-鿿][^\w\s]*|(?:[^一-鿿\s]+)",text))
            norm=lambda w:re.sub(r'[^\w]','',w.lower())
            pairs=difflib.SequenceMatcher(None,[norm(m.group()) for m in tokens],
                   [norm(m.text) for m in marks],autojunk=False)
            anchors={i+n:j+n for i,j,size in pairs.get_matching_blocks() for n in range(size)}
            pos=0
            for i,m in enumerate(tokens):
                if marks:
                    pos=anchors.get(i,min(pos,len(marks)-1))
                    a,b=marks[pos].start_time,marks[pos].end_time
                    if i+1 not in anchors or anchors[i+1]>pos:pos+=1
                else:a,b=i*duration/len(tokens),(i+1)*duration/len(tokens)
                add(m.group(),t+min(duration,a),t+min(duration,b),i>0 and not text[m.start()-1].isspace())
        progress(min(1,(t+duration)*16000/len(x)))
progress(.01)
if engine=='Qwen':qwen()
elif engine in ('Parakeet','Nemotron'):parakeet()
else:raise ValueError('unknown engine')
json.dump(words,open(dest,'w'),ensure_ascii=False)
progress(1)
