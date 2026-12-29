#import "GCCapture.h"
#import "Library.h"
#import "Monitor.h"
#import "Export.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <AudioToolbox/AudioToolbox.h>
#import <sys/stat.h>
#import <copyfile.h>

extern void gc_remix(float *,const float *,size_t,float,float);
static NSFileManager *files(void) { return NSFileManager.defaultManager; }
static NSError *issue(NSString *text) {
    return [NSError errorWithDomain:@"GhostCable" code:1 userInfo:@{NSLocalizedDescriptionKey:text}];
}
static NSURL *child(NSURL *root,NSString *file) { return [root URLByAppendingPathComponent:file]; }
static BOOL fileCopy(NSURL *src, NSURL *dst, NSError **error) {
    if(copyfile(src.fileSystemRepresentation,dst.fileSystemRepresentation,NULL,COPYFILE_DATA|COPYFILE_CLONE|COPYFILE_EXCL)==0)return YES;
    *error=issue([NSString stringWithFormat:@"Could not keep the audio in Library (%s).",strerror(errno)]);
    return NO;
}
static NSArray *peaksFor(NSURL *url,double start,double length) {
    AVAudioFile *file=[[AVAudioFile alloc] initForReading:url error:nil];
    if(!file)return @[];
    double hz=file.processingFormat.sampleRate;
    AVAudioPCMBuffer *buf=[[AVAudioPCMBuffer alloc] initWithPCMFormat:file.processingFormat frameCapacity:4096];
    NSMutableArray *peaks=[NSMutableArray array];
    for(int i=0;i<160;i++){
        file.framePosition=llround((start+length*i/160)*hz);
        if(![file readIntoBuffer:buf frameCount:MIN(4096,MAX(1,length*hz/160)) error:nil])break;
        float peak=0;
        for(unsigned c=0;c<buf.format.channelCount;c++)
            for(unsigned k=0;k<buf.frameLength;k++)peak=fmaxf(peak,fabsf(buf.floatChannelData[c][k]));
        [peaks addObject:@(peak)];
    }
    return peaks;
}

// Read only the saved range. An isolated source can be reconstructed from
// synchronized Float32 masters before feeding the resampler.
typedef struct {float gain,envelope,quiet;} GCDynamics;
extern void gc_enhance(GCDynamics *,float *,size_t,float);
extern void *gc_meter(double,bool);
extern void gc_measure(void *,const float *,size_t);
extern float gc_meter_finish(void *);
extern void gc_master(float *,size_t,float);
#include "Words.inc"
#include "Stereo.inc"
static BOOL renderProcessed(NSURL *input,NSURL *side,NSURL *out,double start,double duration,
                        float app,float mic,BOOL split,BOOL speech,BOOL enhance,BOOL monoOutput,NSMutableData *analysis,NSError **error) {
    ExtAudioFileRef inputFile=NULL,sideFile=NULL,dest=NULL;
    double hz=0;int64_t frames=0;
    if(!GCReadAudioInfo(input,&hz,&frames,error))return NO;
    AudioStreamBasicDescription stereo={.mFormatID=kAudioFormatLinearPCM,.mSampleRate=hz,
        .mFormatFlags=kAudioFormatFlagIsFloat|kAudioFormatFlagIsPacked,.mBitsPerChannel=32,
        .mFramesPerPacket=1,.mBytesPerFrame=8,.mBytesPerPacket=8,.mChannelsPerFrame=2};
    AudioStreamBasicDescription target=stereo;
    if(speech){
        target.mSampleRate=16000;target.mChannelsPerFrame=1;target.mBitsPerChannel=16;
        target.mFormatFlags=kAudioFormatFlagIsSignedInteger|kAudioFormatFlagIsPacked;
        target.mBytesPerFrame=target.mBytesPerPacket=2;
    }
    int64_t first=llround(hz*start),left=MIN(frames,llround((start+duration)*hz))-first;
    OSStatus rc=ExtAudioFileOpenURL((__bridge CFURLRef)input,&inputFile);
    if(!rc && side)rc=ExtAudioFileOpenURL((__bridge CFURLRef)side,&sideFile);
    for(int i=0;i<(side?2:1) && !rc;i++){
        ExtAudioFileRef f=i?sideFile:inputFile;
        rc=ExtAudioFileSetProperty(f,kExtAudioFileProperty_ClientDataFormat,sizeof(stereo),&stereo);
        if(!rc && first)rc=ExtAudioFileSeek(f,first);
    }
    if(!rc)rc=ExtAudioFileCreateWithURL((__bridge CFURLRef)out,kAudioFileWAVEType,&target,NULL,0,&dest);
    if(!rc)rc=ExtAudioFileSetProperty(dest,kExtAudioFileProperty_ClientDataFormat,sizeof(stereo),&stereo);
    SInt64 selected=left;
    float scale=1;
    for(int pass=enhance?0:1;pass<2 && !rc;pass++){
    if(enhance && pass){
        rc=ExtAudioFileSeek(inputFile,first);
        if(!rc && side)rc=ExtAudioFileSeek(sideFile,first);
        left=selected;
    }
    void *meter=pass?NULL:gc_meter(hz,monoOutput);
    GCDynamics state={1,0,0};
    float history[1024]={0};int pos=0;
    float pcm[8192],raw[8192];
    while(!rc && left>0){
        UInt32 n=(UInt32)MIN(4096,left);
        AudioBufferList block={1,{{2,n*8,pcm}}};
        rc=ExtAudioFileRead(inputFile,&n,&block);
        if(rc)break;
        if(!n){if(side || left>4096)rc=-1;break;}
        if(side){
            UInt32 count=n;
            AudioBufferList second={1,{{2,n*8,raw}}};
            rc=ExtAudioFileRead(sideFile,&count,&second);
            if(rc || count!=n){rc=-1;break;}
            gc_remix(pcm,raw,n,split?0:app,mic);
            if(split)for(UInt32 j=0;j<n;j++)pcm[2*j]=(raw[2*j]+raw[2*j+1])*.5f*app;
        }
        if(analysis){
            int ch=mic>0;
            GCWindow window=measurePair(pcm,n,hz);
            if(!ch)[analysis appendBytes:&window length:sizeof(window)];
            for(UInt32 j=0;j<n;j++){
                // Subtract only the correlated part, keeping independent speech.
                history[pos]=pcm[2*j+1-ch];
                float v=pcm[2*j+ch];
                if(window.bleed==ch+1)v-=window.scale*history[(pos+1024-window.lag)%1024];
                pcm[2*j]=pcm[2*j+1]=v;
                pos=(pos+1)%1024;
            }
        }
        if(enhance){
            UInt32 stride=MAX(1,(UInt32)(hz/100));
            for(UInt32 i=0;i<n;i+=stride)gc_enhance(&state,pcm+2*i,MIN(stride,n-i),(float)hz);
        }
        if(meter)gc_measure(meter,pcm,n);
        else{
            if(enhance)gc_master(pcm,n,scale);
            rc=ExtAudioFileWrite(dest,n,&block);
        }
        left-=n;
    }
    if(meter)scale=gc_meter_finish(meter);
    }
    if(inputFile)ExtAudioFileDispose(inputFile);
    if(sideFile)ExtAudioFileDispose(sideFile);
    if(dest){OSStatus last=ExtAudioFileDispose(dest);if(!rc)rc=last;}
    if(rc){*error=issue([NSString stringWithFormat:@"Audio conversion failed (%d).",(int)rc]);return NO;}
    return YES;
}
static BOOL renderAudio(NSURL *input,NSURL *side,NSURL *out,double start,double duration,float app,float mic,BOOL split,BOOL speech,NSError **error){
    return renderProcessed(input,side,out,start,duration,app,mic,split,speech,NO,NO,nil,error);
}



static NSArray *recognize(NSURL *audio,NSURL *model,NSString *language,NSString *speaker,
                          void (^report)(double),NSError **error) {
    NSURL *prefix=child(audio.URLByDeletingLastPathComponent,NSUUID.UUID.UUIDString);
    NSURL *json=[prefix URLByAppendingPathExtension:@"json"];
    for(int attempt=0;attempt<2;attempt++){
        NSTask *task=[NSTask new];
        task.executableURL=child(NSBundle.mainBundle.executableURL.URLByDeletingLastPathComponent,@"whisper-cli");
        NSMutableArray *args=[@[@"-m",model.path,@"-f",audio.path,@"-l",language,@"-ojf",@"-of",prefix.path,
            @"-pp",@"-t",@"4",@"-ml",@"84",@"-sow",@"-sns"] mutableCopy];
        if([model.lastPathComponent isEqual:@"ggml-small.bin"] && !attempt)
            [args addObjectsFromArray:@[@"-nfa",@"-dtw",@"small"]];
        if(attempt)[args addObject:@"-ng"];
        task.arguments=args;
        NSPipe *pipe=[NSPipe pipe];task.standardError=pipe;task.standardOutput=NSFileHandle.fileHandleWithNullDevice;
        if(![task launchAndReturnError:error])return nil;
        NSRegularExpression *pattern=[NSRegularExpression regularExpressionWithPattern:@"progress = +([0-9]+)%" options:0 error:nil];
        for(;;) { @autoreleasepool {
            NSData *part=pipe.fileHandleForReading.availableData;
            if(!part.length)break;
            NSString *s=[[NSString alloc] initWithData:part encoding:NSUTF8StringEncoding]?:@"";
            NSTextCheckingResult *match=[pattern firstMatchInString:s options:0 range:NSMakeRange(0,s.length)];
            if(match)report([[s substringWithRange:[match rangeAtIndex:1]] doubleValue]/100.);
        } }
        [task waitUntilExit];
        if(!task.terminationStatus)break;
        if(attempt){*error=issue(@"Whisper could not read the model or audio. Try the built-in model.");return nil;}
    }
    NSData *data=[NSData dataWithContentsOfURL:json options:0 error:error];
    if(!data)return nil;
    NSDictionary *result=[NSJSONSerialization JSONObjectWithData:data options:0 error:error];
    if(!result)return nil;
    AVAudioFile *file=[[AVAudioFile alloc] initForReading:audio error:error];
    if(!file)return nil;
    return timedWords(result[@"transcription"],speaker,llround(1000.*file.length/file.processingFormat.sampleRate));
}

#include "Conversation.inc"
#include "Voices.inc"
#include "Engines.inc"
typedef int (^GCStage)(int,int,int,double,double);
static int runStage(void *ctx,int phase,int track,int count,double base,double span){
    return ((__bridge GCStage)ctx)(phase,track,count,base,span);
}
extern bool gc_speech(void *,bool,bool,int,int (*)(void *,int,int,int,double,double));
extern void gc_catalog(const char *,void *,void (*)(void *,const char *,const void *,size_t));
extern bool gc_store(const char *,const char *,const void *,size_t);
static void loadItem(void *context,const char *key,const void *bytes,size_t n){@autoreleasepool{
    NSData *data=[NSData dataWithBytes:bytes length:n];
    id r=[NSPropertyListSerialization propertyListWithData:data options:NSPropertyListMutableContainers format:nil error:nil];
    if([r isKindOfClass:NSDictionary.class] && [r[@"id"] isEqual:@(key)] &&
        [r[@"file"] isKindOfClass:NSString.class] && [r[@"file"] isEqual:[r[@"file"] lastPathComponent]])
        [(__bridge NSMutableArray *)context addObject:r];
}}
static BOOL storeItem(NSURL *root,NSDictionary *item,NSError **error){
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:item format:NSPropertyListBinaryFormat_v1_0 options:0 error:error];
    if(!data)return NO;
    if(gc_store(root.fileSystemRepresentation,[item[@"id"] UTF8String],data.bytes,data.length))return YES;
    if(error)*error=[NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:nil];
    return NO;
}
@implementation GCLibrary {
    NSArray *readingLines,*readingRows;
    NSDictionary *sampleWaves;
    dispatch_queue_t readingQueue;
    BOOL suspended;
    NSURL *root;
    NSMutableArray<NSMutableDictionary *> *records;
    NSMutableDictionary *jobs;
    NSMutableSet *destinations;
    dispatch_queue_t speechQueue;
    AVAudioEngine *outputEngine;
    AVAudioFile *playingFile;
    AVAudioPlayerNode *audio;
    AVAudioUnitEQ *monitorGain;
    double pausedPosition;
    double startPosition;
    NSUInteger playbackToken;
    NSString *playingID,*message;
    double offset,limit;
    NSUserDefaults *settings;
}
- (instancetype)initWithFolder:(NSURL *)directory {
    if((self=[super init])){
        root=directory;records=[NSMutableArray array];jobs=[NSMutableDictionary dictionary];destinations=[NSMutableSet set];
        settings=NSUserDefaults.standardUserDefaults;
        readingQueue=dispatch_queue_create("local.ghostcable.reading",DISPATCH_QUEUE_SERIAL);
        speechQueue=dispatch_queue_create("local.ghostcable.transcription",DISPATCH_QUEUE_SERIAL);
        [files() createDirectoryAtURL:root withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:nil];
        gc_catalog(root.fileSystemRepresentation,(__bridge void *)records,loadItem);
        [records sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"date" ascending:NO]]];
    }
    return self;
}
- (NSArray *)availableEngines{return engines();}
- (NSString *)policy{return [settings stringForKey:@"transcribe"]?:@"ask";}
- (NSString *)language{return [settings stringForKey:@"language"]?:@"auto";}
- (NSString *)model{return [settings stringForKey:@"model"]?:@"Built-in · Small";}
- (NSURL *)folder:(NSDictionary *)r{return child(root,r[@"id"]);}
- (NSURL *)master:(NSDictionary *)r{return child([self folder:r],r[@"file"]);}
- (NSURL *)side:(NSDictionary *)r{return [r[@"dual"] boolValue]?child([self folder:r],@"playback.wav"):nil;}
- (void)store:(NSDictionary *)r {
    if(!storeItem(root,r,NULL))message=@"Could not update the library. Check free disk space.";
}
- (void)refresh {if(self.changed)self.changed();}
- (void)setMonitorDB:(float)db{monitorGain.globalGain=db;}
- (void)stop{
    ++playbackToken;suspended=NO;[audio stop];[outputEngine stop];
    outputEngine=nil;playingFile=nil;audio=nil;monitorGain=nil;playingID=nil;
}
- (double)playhead{
    if(suspended)return pausedPosition;
    AVAudioTime *render=audio.lastRenderTime;
    AVAudioTime *t=render?[audio playerTimeForNodeTime:render]:nil;
    return startPosition+(t && t.sampleRate>0?t.sampleTime/t.sampleRate:0);
}
- (BOOL)busy{return jobs.count>0;}
- (BOOL)playing{return audio!=nil && !suspended;}
- (NSArray *)items{
    if(!readingRows)return records;
    NSMutableArray *items=[records mutableCopy];
    for(NSUInteger i=0;i<records.count;i++)if(records[i][@"lines"]==readingLines){
        NSMutableDictionary *view=[records[i] mutableCopy];view[@"conversation"]=readingRows;view[@"samples"]=sampleWaves?:@{};items[i]=view;
    }
    return items;
}
- (NSDictionary *)status {
    double cursor=audio?[self playhead]:0;
    if(audio && !suspended && cursor>=limit)[self stop];
    return @{@"jobs":jobs,@"paused":suspended?playingID:@"",@"playing":suspended?@"":(playingID?:@""),@"position":@(audio?MAX(0,cursor-offset):0),@"message":message?:@""};
}
- (void)progress:(NSString *)kind record:(NSDictionary *)r fraction:(double)fraction {
    NSDictionary *prior=jobs[r[@"id"]];
    double now=NSProcessInfo.processInfo.systemUptime;
    double since=[prior[@"kind"] isEqual:kind]?[prior[@"since"] doubleValue]:now;
    double initial=[prior[@"kind"] isEqual:kind]?[prior[@"initial"] doubleValue]:fraction;
    BOOL stageOnly=[kind isEqual:@"Transcribing"] && [settings integerForKey:([r[@"dual"] boolValue]?@"callers":@"voiceCount")]!=1;
    double eta=fraction>initial+.02 && now-since>1?((stageOnly?.5:1.)-fraction)*(now-since)/(fraction-initial):-1;
    jobs[r[@"id"]]=@{@"stageOnly":@(stageOnly),@"since":@(since),@"initial":@(initial),@"eta":@(eta),@"kind":kind,@"progress":@(MIN(.999,MAX(0,fraction)))};
    [self refresh];
}
- (void)addPeaks:(NSMutableDictionary *)r {
    NSURL *url=[self master:r];double start=[r[@"start"] doubleValue],duration=[r[@"duration"] doubleValue];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
        NSArray *peaks=peaksFor(url,start,duration);
        dispatch_async(dispatch_get_main_queue(),^{
            if(![self->records containsObject:r])return;
            r[@"peaks"]=peaks;[self store:r];[self refresh];
        });
    });
}
- (NSMutableDictionary *)create:(NSURL *)url title:(NSString *)title source:(NSString *)label start:(double)start end:(double)end side:(NSURL *)side error:(NSError **)error {
    NSString *uid=NSUUID.UUID.UUIDString;
    NSURL *dir=child(root,uid);
    if(![files() createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:error])return nil;
    NSString *filename=[@"audio" stringByAppendingPathExtension:url.pathExtension];
    NSMutableDictionary *r=[@{@"id":uid,@"file":filename,@"title":title,@"source":label,@"start":@(start),
        @"duration":@(end-start),@"date":@(NSDate.date.timeIntervalSince1970*1000),@"dual":@(side!=nil),
        @"speakers":@{@"mic":@"Me",@"app":@"Caller",@"mixed":@"Audio"}} mutableCopy];
    if(!fileCopy(url,child(dir,filename),error) || (side && !fileCopy(side,child(dir,@"playback.wav"),error))
        || !storeItem(root,r,error)){
        [files() removeItemAtURL:dir error:nil];return nil;
    }
    [records insertObject:r atIndex:0];[self addPeaks:r];
    return r;
}
- (void)transcribe:(NSMutableDictionary *)r {[self transcribe:r requested:0];}
- (void)transcribe:(NSMutableDictionary *)r requested:(int)requested {
    NSString *uid=r[@"id"];
    BOOL existing=[r[@"lines"] count]>0;
    if(jobs[uid] || (existing && r[@"labeled"] && !requested))return;
    NSURL *master=[self master:r],*side=[self side:r];
    double start=[r[@"start"] doubleValue],length=[r[@"duration"] doubleValue];
    NSURL *model=[settings URLForKey:@"modelURL"]?:[NSBundle.mainBundle URLForResource:@"ggml-small" withExtension:@"bin"];
    int voices=[settings objectForKey:@"voiceCount"]?MAX(1,MIN(8,[settings integerForKey:@"voiceCount"])):2;
    if(side)voices=MAX(0,MIN(8,[settings integerForKey:@"callers"]));
    if([r[@"source"] isEqual:@"Meeting"] || [r[@"source"] isEqual:@"Meeting · Stereo"])voices=[r[@"roomCount"] intValue];
    if(requested)voices=requested;
    NSString *engine=[settings stringForKey:@"engine"]?:@"Whisper";
    if(!existing && ![engines() containsObject:engine]){message=@"Local engine unavailable. Choose Whisper in settings.";[self refresh];return;}
    if(!existing && [engine isEqual:@"Parakeet"] && [@[@"zh",@"ja",@"ko"] containsObject:self.language]){
        message=@"For this language, choose Qwen or Whisper.";[self refresh];return;
    }
    BOOL wantsPair=!existing && !side && [r[@"source"] isEqual:@"Meeting · Stereo"];
    if(wantsPair)voices=2;
    if([engine isEqual:@"Turbo"])model=child(engineRoot(),@"turbo.bin");
    BOOL preferSort=[settings boolForKey:@"sortformer"] && !side && voices<=4;
    BOOL detect=voices!=1;
    if(existing && voices==1){message=@"Choose at least two voices in transcription settings.";return;}
    NSString *language=self.language;
    [self progress:@"Queued" record:r fraction:0];
    dispatch_async(speechQueue,^{ @autoreleasepool {
        __block NSError *error=nil;
        NSURL *dir=child(files().temporaryDirectory,NSUUID.UUID.UUIDString);
        [files() createDirectoryAtURL:dir withIntermediateDirectories:NO attributes:@{NSFilePosixPermissions:@0700} error:&error];
        NSMutableArray *lines=[NSMutableArray array];
        __block NSArray *turns=nil;
        BOOL pair=wantsPair && distinctMics(master,start,length);
        __block BOOL sorted=NO;
        NSMutableData *analysis=pair?[NSMutableData data]:nil;
        __block NSArray *leftWords=nil;
        GCStage stage=^int(int phase,int i,int count,double base,double span){
            if(phase==2){turns=@[];return 0;}
            NSURL *input=child(dir,i?@"voice.wav":@"audio.wav");
            void (^report)(double)=^(double p){
                dispatch_async(dispatch_get_main_queue(),^{
                    [self progress:phase?@"Detecting speakers":@"Transcribing" record:r fraction:base+p*span];
                });
            };
            if(phase){
                report(0);turns=preferSort?sortformerTurns(input,count):nil;
                sorted=turns.count>0;
                if(!turns.count)turns=voiceTurns(input,count,report);
                if(count<0)turns=sustainedTurns(turns);
                NSMutableSet *clusters=[NSMutableSet set];
                for(NSArray *turn in turns)[clusters addObject:turn.lastObject];
                return (int)clusters.count;
            }
            if(count)report(0);
            if(!renderProcessed(master,side,input,start,length,i?0:1,i?1:0,NO,YES,NO,NO,analysis,&error))return -1;
            if(!count)return 0;
            NSString *channel=side?(i?@"mic":@"app"):@"mixed";
            if(pair)channel=i?@"voice2":@"voice1";
            NSArray *part=([engine isEqual:@"Whisper"] || [engine isEqual:@"Turbo"])?recognize(input,model,language,channel,report,&error):externalWords(engine,input,language,channel,report,&error);
            if(pair){
                if(!i)leftWords=part;
                else if(part)[lines addObjectsFromArray:mergePair(leftWords,part,analysis)];
                return error?-1:(int)part.count;
            }
            if(part)[lines addObjectsFromArray:i?passages(part):part];
            return error?-1:(int)lines.count;
        };
        if(!error && !gc_speech((__bridge void *)stage,side!=nil || pair,existing,pair?1:voices,runStage) && !error)
            error=[NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadUnknownError userInfo:nil];
        [files() removeItemAtURL:dir error:nil];
        [lines sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"start" ascending:YES]]];
        dispatch_async(dispatch_get_main_queue(),^{
            [self->jobs removeObjectForKey:uid];
            if(!error && (existing || lines.count)){
                if(!existing){r[@"lines"]=lines;r[@"engine"]=engine;}
                NSDictionary *prior=existing?@{@"lines":r[@"lines"],@"keys":[r[@"lines"] valueForKey:@"speaker"],@"names":r[@"speakers"],@"count":r[@"requested"]?:@0,@"labeled":r[@"labeled"]?:@NO}:nil;
                r[@"detection"]=pair?@"L/R":sorted?@"Sortformer":detect?@"Standard":@"Off";
                BOOL updated=turns.count && labelVoices(r,turns);
                if(pair){
                    r[@"speakers"]=@{@"voice1":r[@"speakers"][@"voice1"]?:@"Left mic",
                                     @"voice2":r[@"speakers"][@"voice2"]?:@"Right mic"};
                    r[@"labeled"]=@YES;r[@"requested"]=@2;r[@"channelLabels"]=@YES;updated=YES;
                }else if(!existing){
                    NSMutableArray *source=[NSMutableArray array],*combined=[NSMutableArray array];
                    for(NSDictionary *l in r[@"lines"]){
                        if([l[@"speaker"] isEqual:@"mic"])[combined addObject:l];
                        else [source addObject:l];
                    }
                    [combined addObjectsFromArray:passages(source)];
                    [combined sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"start" ascending:YES]]];
                    r[@"lines"]=combined;r[@"requested"]=@(voices);
                }
                if(updated && existing){
                    r[@"priorLabels"]=prior;r[@"requested"]=@(voices);
                }
                self->message=existing?(updated?@"Speaker labels updated.":@"No speakers detected. Previous labels kept."):!detect || updated?@"Transcript ready.":@"Transcript saved. Choose a speaker count in settings and retry detection.";
                if(wantsPair && !pair)self->message=@"Identical channels. Used mixed speaker detection.";
            }
            else self->message=error.localizedDescription?:@"No speech detected.";
            [self store:r];[self refresh];
        });
    }});
}
- (void)export:(NSMutableDictionary *)r destination:(NSURL *)dest format:(NSString *)kind bitrate:(NSInteger)quality
           app:(float)app mic:(float)mic layout:(NSString *)layout completion:(void (^)(BOOL,NSString *))completion {
    BOOL room=[r[@"source"] isEqual:@"Meeting"];
    BOOL enhance=[layout isEqual:@"speech"];
    BOOL tracks=[layout isEqual:@"tracks"],split=[layout isEqual:@"split"];
    if(tracks)dest=child(dest.URLByDeletingLastPathComponent,[dest.lastPathComponent.stringByDeletingPathExtension stringByAppendingString:@" - Tracks"]);
    NSString *destinationKey=dest.URLByResolvingSymlinksInPath.path.lowercaseString;
    if([destinations containsObject:destinationKey]){
        message=@"An export to that file is already running. Choose a different name.";
        if(completion)completion(NO,message);
        [self refresh];return;
    }
    [destinations addObject:destinationKey];
    NSString *uid=r[@"id"];
    NSURL *src=[self master:r],*side=[self side:r];
    double start=[r[@"start"] doubleValue],duration=[r[@"duration"] doubleValue];
    NSProgress *progress=[NSProgress progressWithTotalUnitCount:1];
    NSDate *begin=NSDate.date;
    [self progress:@"Saving" record:r fraction:0];
    NSTimer *timer=[NSTimer scheduledTimerWithTimeInterval:.25 repeats:YES block:^(NSTimer *timer){
        double p=progress.fractionCompleted;
        NSString *status=p>.01?[NSString stringWithFormat:@"Saving · %.0fs left",ceil(-begin.timeIntervalSinceNow*(1-p)/p)]:@"Saving";
        [self progress:status record:r fraction:p];
    }];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        NSError *error=nil;
        NSURL *remix=nil;
        BOOL ok=YES;
        if((tracks || split) && !side){ok=NO;error=issue(@"Separate audio is unavailable for this recording.");}
        if(ok && tracks){
            NSURL *stage=child(dest.URLByDeletingLastPathComponent,[@".ghost-cable-" stringByAppendingString:NSUUID.UUID.UUIDString]);
            ok=[files() createDirectoryAtURL:stage withIntermediateDirectories:NO attributes:@{NSFilePosixPermissions:@0700} error:&error];
            if(ok){
                for(int i=0;i<2 && ok;i++){
                    NSURL *file=child(stage,[(i?@"02 - Microphone":@"01 - Source") stringByAppendingPathExtension:kind]);
                    NSURL *temp=child(stage,@"render.wav");
                    ok=renderAudio(src,side,temp,start,duration,i?0:app,i?mic:0,NO,NO,&error);
                    if(ok)ok=GCExportTake(temp,file,0,duration,kind,quality,nil,nil,&error);
                    if(ok)ok=[files() removeItemAtURL:temp error:&error];
                    progress.totalUnitCount=2;progress.completedUnitCount=i+1;
                }
                if(ok)ok=[files() moveItemAtURL:stage toURL:dest error:&error];
                if(!ok)[files() removeItemAtURL:stage error:nil];
            }
        }else if(ok && (enhance || (side && (split || app!=.5 || mic!=.5)))){
            remix=child(files().temporaryDirectory,[NSUUID.UUID.UUIDString stringByAppendingString:@".wav"]);
            ok=renderProcessed(src,side,remix,start,duration,app,mic,split,NO,enhance,room && [kind isEqual:@"wav"],nil,&error);
        }
        if(ok && !tracks)ok=GCExportTake(remix?:src,dest,remix?0:start,remix?duration:start+duration,(room && [kind isEqual:@"wav"])?@"roomWav":kind,quality,progress,nil,&error);
        if(remix)[files() removeItemAtURL:remix error:nil];
        dispatch_async(dispatch_get_main_queue(),^{
            [timer invalidate];[self->jobs removeObjectForKey:uid];
            [self->destinations removeObject:destinationKey];
            self->message=ok?[@"Saved " stringByAppendingString:dest.lastPathComponent]:error.localizedDescription;
            if(completion)completion(ok,self->message);
            [self refresh];
        });
    });
}
- (BOOL)save:(NSURL *)url to:(NSURL *)dest title:(NSString *)title source:(NSString *)label
        from:(double)start end:(double)end format:(NSString *)format bitrate:(NSInteger)kbps layout:(NSString *)layout
        completion:(void (^)(BOOL,NSString *))completion {
    if([destinations containsObject:dest.URLByResolvingSymlinksInPath.path.lowercaseString]){
        completion(NO,@"An export to that file is running. Choose a different name.");return NO;
    }
    NSURL *side=[url URLByAppendingPathExtension:@"app"];
    if(![files() fileExistsAtPath:side.path] || ![GCCapture recoverWAVAtURL:side error:nil] ||
       [files() attributesOfItemAtPath:side.path error:nil].fileSize != [files() attributesOfItemAtPath:url.path error:nil].fileSize)side=nil;
    if(!side && ![layout isEqual:@"mixed"]){
        completion(NO,@"Isolated audio unavailable. Save a mixed copy instead.");return NO;
    }
    NSError *error=nil;
    NSMutableDictionary *r=[self create:url title:title source:label start:start end:end side:side error:&error];
    if(!r){completion(NO,error.localizedDescription);return NO;}
    if(([label isEqual:@"Meeting"] || [label isEqual:@"Meeting · Stereo"])){
        r[@"roomCount"]=@([settings integerForKey:@"roomCount"]);[self store:r];
    }
    NSString *policy=([label isEqual:@"Meeting"] || [label isEqual:@"Meeting · Stereo"])?([settings boolForKey:@"roomAuto"]?@"auto":@"off"):self.policy;
    [self export:r destination:dest format:format bitrate:kbps app:[layout isEqual:@"mixed"]?.5:1 mic:[layout isEqual:@"mixed"]?.5:1 layout:layout completion:^(BOOL ok,NSString *result){
        if(ok && [policy isEqual:@"auto"])[self transcribe:r];
        if(ok && [policy isEqual:@"ask"]){r[@"ask"]=@YES;[self store:r];}
        completion(ok,result);
    }];
    return YES;
}
- (void)handleTranscript:(NSDictionary *)msg record:(NSMutableDictionary *)r window:(NSWindow *)window {
    NSArray *lines=r[@"lines"];
    NSString *kind=msg[@"type"];
    if(!lines.count || ![@[@"txt",@"md",@"srt",@"copy"] containsObject:kind])return;
    if([msg[@"conversation"] boolValue] && ![kind isEqual:@"srt"]){
        if(lines!=readingLines || !readingRows){message=@"Formatting conversation. Please try again.";return;}
        lines=readingRows;
    }
    NSMutableString *text=[NSMutableString string];
    int index=0;
    for(NSDictionary *line in lines){
        if([r[@"excludeVideo"] boolValue] && [line[@"speaker"] isEqual:@"video"])continue;
        NSString *(^time)(NSInteger)=^NSString *(NSInteger ms){
            return [NSString stringWithFormat:@"%02ld:%02ld:%02ld,%03ld",ms/3600000,ms/60000%60,ms/1000%60,ms%1000];
        };
        NSString *from=time([line[@"start"] integerValue]),*to=time([line[@"end"] integerValue]);
        NSString *speaker=[line[@"speaker"] isEqual:@"video"]?@"Video playback":r[@"speakers"][line[@"speaker"]];
        if([line[@"check"] boolValue] && ![kind isEqual:@"srt"])speaker=[speaker stringByAppendingString:@" [check]"];
        if([kind isEqual:@"srt"])[text appendFormat:@"%d\n%@ --> %@\n%@: %@\n\n",++index,from,to,speaker,line[@"text"]];
        else [text appendFormat:[kind isEqual:@"md"]?@"**%@ · %@**  \n%@\n\n":@"%@ · %@\n%@\n\n",[from substringToIndex:8],speaker,line[@"text"]];
    }
    if(!text.length){message=@"All passages are excluded.";return;}
    if([kind isEqual:@"copy"]){
        NSPasteboard *board=NSPasteboard.generalPasteboard;
        [board clearContents];[board setString:text forType:NSPasteboardTypeString];message=@"Transcript copied.";return;
    }
    NSSavePanel *panel=[NSSavePanel savePanel];
    panel.nameFieldStringValue=[([msg[@"layout"] isEqual:@"speech"]?[r[@"title"] stringByAppendingString:@" - Enhanced"]:r[@"title"]) stringByAppendingPathExtension:kind];
    panel.allowedContentTypes=@[[UTType typeWithFilenameExtension:kind]?:UTTypePlainText];
    [panel beginSheetModalForWindow:window completionHandler:^(NSModalResponse result){
        if(result!=NSModalResponseOK)return;
        NSError *error=nil;
        if(![text writeToURL:panel.URL atomically:YES encoding:NSUTF8StringEncoding error:&error])self->message=error.localizedDescription;
        else self->message=@"Transcript exported.";
        [self refresh];
    }];
}
- (BOOL)handle:(NSDictionary *)msg window:(NSWindow *)window {
    NSString *action=msg[@"action"];
    if(![action hasPrefix:@"lib."])return NO;
    message=@"";
    NSMutableDictionary *r=nil;
    for(NSMutableDictionary *item in records)if([item[@"id"] isEqual:msg[@"id"]]){r=item;break;}
    if([action isEqual:@"lib.settings"]){
        r=nil;
        if(msg[@"roomAuto"])[settings setBool:[msg[@"roomAuto"] boolValue] forKey:@"roomAuto"];
        if(msg[@"sortformer"])[settings setBool:[msg[@"sortformer"] boolValue] forKey:@"sortformer"];
        if(msg[@"roomCount"])[settings setInteger:MAX(0,MIN(8,[msg[@"roomCount"] integerValue])) forKey:@"roomCount"];
        if(msg[@"engine"] && [engines() containsObject:msg[@"engine"]])[settings setObject:msg[@"engine"] forKey:@"engine"];
        if(msg[@"callers"])[settings setInteger:MAX(0,MIN(8,[msg[@"callers"] integerValue])) forKey:@"callers"];
        if(msg[@"voices"])[settings setInteger:MAX(1,MIN(8,[msg[@"voices"] integerValue])) forKey:@"voiceCount"];
        if([@[@"auto",@"off",@"ask"] containsObject:msg[@"policy"]])[settings setObject:msg[@"policy"] forKey:@"transcribe"];
        if([@[@"auto",@"zh",@"en",@"fr",@"de",@"es",@"ja",@"ko",@"it",@"pt"] containsObject:msg[@"language"]])[settings setObject:msg[@"language"] forKey:@"language"];
    }else if([action isEqual:@"lib.defaultModel"]){
        [settings removeObjectForKey:@"modelURL"];[settings removeObjectForKey:@"model"];
    }else if([action isEqual:@"lib.import"] || [action isEqual:@"lib.model"]){
        BOOL model=[action isEqual:@"lib.model"];
        NSOpenPanel *panel=[NSOpenPanel openPanel];
        panel.allowedContentTypes=model?@[[UTType typeWithFilenameExtension:@"bin"]]:@[UTTypeAudio];
        [panel beginSheetModalForWindow:window completionHandler:^(NSModalResponse result){
            if(result!=NSModalResponseOK)return;
            NSURL *url=panel.URL;
            if(model){
                [self->settings setURL:url forKey:@"modelURL"];
                [self->settings setObject:url.lastPathComponent forKey:@"model"];
            }else{
                NSError *error=nil;double hz=0;int64_t frames=0;
                if(!GCReadAudioInfo(url,&hz,&frames,&error) || !frames || !hz ||
                   ![self create:url title:url.lastPathComponent.stringByDeletingPathExtension source:@"Import" start:0 end:frames/hz side:nil error:&error])
                    self->message=error.localizedDescription?:@"Could not read this audio file.";
            }
            [self refresh];
        }];
    }else if([action isEqual:@"lib.stop"]){[self stop];[self refresh];return YES;}
    else if(!r)return YES;
    else if([action isEqual:@"lib.read"]){
        NSArray *snapshot=r[@"lines"];
        if(!snapshot.count || snapshot==readingLines)return YES;
        BOOL restore=YES;
        NSURL *url=[self master:r];double base=[r[@"start"] doubleValue];
        readingLines=snapshot;readingRows=nil;sampleWaves=nil;
        dispatch_async(readingQueue,^{ @autoreleasepool {
            NSMutableDictionary *clips=[NSMutableDictionary dictionary],*waves=[NSMutableDictionary dictionary];
            for(NSDictionary *line in snapshot){
                NSString *key=line[@"speaker"];NSDictionary *prev=clips[key];
                NSInteger (^score)(NSDictionary *)=^NSInteger(NSDictionary *x){
                    return [x[@"end"] integerValue]-[x[@"start"] integerValue]-([x[@"check"] boolValue]?10000:0);
                };
                if(!prev || score(line)>score(prev))clips[key]=line;
            }
            for(NSString *key in clips){
                NSDictionary *line=clips[key];double t=[line[@"start"] doubleValue]/1000.;
                double span=MIN(6,[line[@"end"] doubleValue]/1000.-t);
                if(span>0)waves[key]=peaksFor(url,base+t,span);
            }
            NSArray *rows=conversationRows(snapshot,restore?NSBundle.mainBundle.resourcePath:@"");
            dispatch_async(dispatch_get_main_queue(),^{
                if(self->readingLines==snapshot){self->sampleWaves=waves;self->readingRows=rows;[self refresh];}
            });
        }});
        return YES;
    }
    else if([action isEqual:@"lib.exclude"])r[@"excludeVideo"]=@([msg[@"enabled"] boolValue]);
    else if([action isEqual:@"lib.play"]){
        if(audio && [playingID isEqual:r[@"id"]] && !msg[@"time"]){
            suspended=NO;[audio play];[self refresh];return YES;
        }
        [self stop];NSError *err=nil;
        playingFile=[[AVAudioFile alloc] initForReading:[self master:r] error:&err];
        offset=[r[@"start"] doubleValue];limit=offset+[r[@"duration"] doubleValue];
        if(msg[@"until"])limit=MIN(limit,offset+[msg[@"until"] doubleValue]);
        startPosition=MAX(offset,MIN(limit,offset+[msg[@"time"] doubleValue]));
        double hz=playingFile.processingFormat.sampleRate;
        int64_t first=llround(startPosition*hz),n=MIN(playingFile.length,llround(limit*hz))-first;
        if(!playingFile || n<=0 || n>UINT32_MAX){message=err.localizedDescription?:@"No playable audio here.";[self stop];[self refresh];return YES;}
        outputEngine=[AVAudioEngine new];audio=[AVAudioPlayerNode new];
        monitorGain=GCConnectMonitor(outputEngine,audio,playingFile.processingFormat,[settings floatForKey:@"monitorDB"]);
        if(![outputEngine startAndReturnError:&err]){message=err.localizedDescription;[self stop];[self refresh];return YES;}
        NSUInteger sequence=playbackToken;
        [audio scheduleSegment:playingFile startingFrame:first frameCount:(AVAudioFrameCount)n atTime:nil completionCallbackType:AVAudioPlayerNodeCompletionDataPlayedBack completionHandler:^(AVAudioPlayerNodeCompletionCallbackType type){
            dispatch_async(dispatch_get_main_queue(),^{if(sequence==self->playbackToken){[self stop];[self refresh];}});
        }];
        playingID=r[@"id"];[audio play];[self refresh];return YES;
    }else if([action isEqual:@"lib.pause"]){
        if([playingID isEqual:r[@"id"]]){pausedPosition=[self playhead];[audio pause];suspended=YES;}
        [self refresh];return YES;
    }else if([action isEqual:@"lib.assign"]){
        NSUInteger index=[msg[@"index"] unsignedIntegerValue];
        if(index<[r[@"lines"] count] && (r[@"speakers"][msg[@"key"]] || [msg[@"key"] isEqual:@"video"])){
            NSMutableArray *lines=[r[@"lines"] mutableCopy];
            NSMutableDictionary *line=[lines[index] mutableCopy];
            line[@"speaker"]=msg[@"key"];line[@"check"]=@NO;lines[index]=line;r[@"lines"]=lines;
        }
    }else if([action isEqual:@"lib.star"])r[@"star"]=@(![r[@"star"] boolValue]);
    else if([action isEqual:@"lib.transcribe"]){[r removeObjectForKey:@"ask"];[self transcribe:r];}
    else if([action isEqual:@"lib.retry"] && !jobs[r[@"id"]]){
        int n=[msg[@"count"] intValue];
        if(n<1 || n>8)return YES;
        NSError *error=nil;
        NSMutableDictionary *copy=[self create:[self master:r] title:[r[@"title"] stringByAppendingString:@" · New transcript"] source:r[@"source"] start:[r[@"start"] doubleValue] end:[r[@"start"] doubleValue]+[r[@"duration"] doubleValue] side:[self side:r] error:&error];
        if(copy){
            if([r[@"channelLabels"] boolValue])copy[@"speakers"]=r[@"speakers"];
            [self transcribe:copy requested:n];
        }else message=error.localizedDescription;
    }
    else if([action isEqual:@"lib.detect"]){
        int n=[msg[@"count"] intValue];
        if(n==1 && ![r[@"dual"] boolValue] && [r[@"lines"] count] && !jobs[r[@"id"]]){
            r[@"priorLabels"]=@{@"lines":r[@"lines"],@"keys":[r[@"lines"] valueForKey:@"speaker"],@"names":r[@"speakers"],@"count":r[@"requested"]?:@0,@"labeled":r[@"labeled"]?:@NO};
            NSMutableArray *one=[NSMutableArray array];
            for(NSDictionary *old in r[@"lines"]){
                NSMutableDictionary *l=[old mutableCopy];
                if(![l[@"speaker"] isEqual:@"video"]){l[@"speaker"]=@"voice1";l[@"check"]=@NO;}
                [one addObject:l];
            }
            r[@"lines"]=one;r[@"speakers"]=@{@"voice1":@"Speaker 1",@"mixed":@"Audio"};r[@"requested"]=@1;r[@"labeled"]=@YES;
            message=@"Combined as one speaker. Use Undo detection to restore previous labels.";
        }else if(n>=2 && n<=8 && [r[@"lines"] count])[self transcribe:r requested:n];
    }else if([action isEqual:@"lib.undoLabels"] && !jobs[r[@"id"]] && r[@"priorLabels"]){
        NSDictionary *prior=r[@"priorLabels"];
        NSArray *keys=prior[@"keys"];
        NSMutableArray *lines=[r[@"lines"] mutableCopy];
        if(keys.count==lines.count){
            for(NSUInteger i=0;i<lines.count;i++){
                NSMutableDictionary *line=[lines[i] mutableCopy];
                line[@"speaker"]=keys[i];if(prior[@"lines"])line[@"check"]=prior[@"lines"][i][@"check"]?:@NO;lines[i]=line;
            }
            r[@"lines"]=lines;r[@"speakers"]=prior[@"names"];r[@"requested"]=prior[@"count"];
            if([prior[@"labeled"] boolValue])r[@"labeled"]=@YES;else [r removeObjectForKey:@"labeled"];
            [r removeObjectForKey:@"priorLabels"];message=@"Previous speaker labels restored.";
        }
    }
    else if([action isEqual:@"lib.dismiss"])[r removeObjectForKey:@"ask"];
    else if([action isEqual:@"lib.text"]){
        NSInteger index=[msg[@"index"] integerValue];
        if(index>=0 && index<[r[@"lines"] count] && [msg[@"text"] isKindOfClass:NSString.class]){
            NSMutableArray *lines=[r[@"lines"] mutableCopy];
            NSMutableDictionary *line=[lines[index] mutableCopy];line[@"text"]=msg[@"text"];
            lines[index]=line;r[@"lines"]=lines;
        }
    }else if([action isEqual:@"lib.speaker"] && r[@"speakers"][msg[@"key"]] && [msg[@"text"] length]){
        NSMutableDictionary *names=[r[@"speakers"] mutableCopy];names[msg[@"key"]]=msg[@"text"];r[@"speakers"]=names;
    }else if([action isEqual:@"lib.exportText"]){[self handleTranscript:msg record:r window:window];[self refresh];return YES;}
    else if([action isEqual:@"lib.audio"] && !jobs[r[@"id"]]){
        NSSavePanel *panel=[NSSavePanel savePanel];
        NSString *kind=[msg[@"type"] isEqual:@"mp3"]?@"mp3":@"wav";
        panel.allowedContentTypes=@[[kind isEqual:@"wav"]?UTTypeWAV:UTTypeMP3];
        if([msg[@"layout"] isEqual:@"tracks"])panel.message=@"Creates a new “Name - Tracks” folder with source and microphone files.";
        panel.nameFieldStringValue=[([msg[@"layout"] isEqual:@"speech"]?[r[@"title"] stringByAppendingString:@" - Enhanced"]:r[@"title"]) stringByAppendingPathExtension:kind];
        [panel beginSheetModalForWindow:window completionHandler:^(NSModalResponse result){
            if(result!=NSModalResponseOK)return;
            if([panel.URL.URLByResolvingSymlinksInPath.path hasPrefix:self->root.URLByDeletingLastPathComponent.path]){
                self->message=@"Save outside the recovery folder.";[self refresh];return;
            }
                [self export:r destination:panel.URL format:kind bitrate:[self->settings integerForKey:@"bitrate"] app:[msg[@"app"] floatValue] mic:[msg[@"mic"] floatValue] layout:msg[@"layout"] completion:nil];
        }];
    }else if([action isEqual:@"lib.delete"] && !jobs[r[@"id"]]){
        NSAlert *alert=[NSAlert new];alert.messageText=@"Move this library recording and transcript to the Trash?";
        alert.informativeText=@"Your exported files stay in their original folders.";
        [alert addButtonWithTitle:@"Keep"];[alert addButtonWithTitle:@"Move to Trash"];
        if([alert runModal]==NSAlertSecondButtonReturn){
            [self stop];NSError *error=nil;
            if([files() trashItemAtURL:[self folder:r] resultingItemURL:nil error:&error])[records removeObject:r];
            else message=error.localizedDescription;
        }
        r=nil;
    }
    if(r)[self store:r];[self refresh];return YES;
}
@end
