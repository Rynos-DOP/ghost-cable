#import "GCCapture.h"
#import "GCMicrophone.h"
#import <CoreMedia/CoreMedia.h>
#import <AppKit/AppKit.h>
#import <CoreAudio/CoreAudio.h>
#import <CoreAudio/AudioHardwareTapping.h>
#import <CoreAudio/CATapDescription.h>
#import <libproc.h>
#import <fcntl.h>
#import <mach/mach_time.h>
#import <math.h>
#import <stdatomic.h>
#import <sys/stat.h>
#import <unistd.h>

static NSError *problem(NSString *text, NSInteger code) {
    return [NSError errorWithDomain:@"GhostCable.Capture" code:code
                            userInfo:@{NSLocalizedDescriptionKey:text}];
}
static BOOL failWith(NSError **out, NSError *err) {
    if (out) *out = err;
    return NO;
}
static NSError *ioError(NSString *action, int code) {
    return problem([NSString stringWithFormat:@"%@: %s", action, strerror(code)], code);
}
static NSError *halError(NSString *action, OSStatus code) {
    return problem([NSString stringWithFormat:@"%@ (Core Audio %d).", action, (int)code], code);
}
static AudioObjectPropertyAddress address(AudioObjectPropertySelector s) {
    return (AudioObjectPropertyAddress){s,kAudioObjectPropertyScopeGlobal,kAudioObjectPropertyElementMain};
}

#pragma mark - Source selection

static NSArray<NSNumber *> *objectList(AudioObjectID device, AudioObjectPropertyAddress a) {
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(device,&a,0,NULL,&size) || !size) return @[];
    NSMutableData *storage = [NSMutableData dataWithLength:size];
    if (AudioObjectGetPropertyData(device,&a,0,NULL,&size,storage.mutableBytes)) return @[];
    NSMutableArray *list = [NSMutableArray array];
    const AudioObjectID *ids = storage.bytes;
    for (NSUInteger i=0;i<size/sizeof(*ids);i++) [list addObject:@(ids[i])];
    return list;
}
static NSString *processBundleID(AudioObjectID obj) {
    CFStringRef result = NULL;
    AudioObjectPropertyAddress a = address(kAudioProcessPropertyBundleID);
    UInt32 size = sizeof(result);
    if (AudioObjectGetPropertyData(obj,&a,0,NULL,&size,&result)) return nil;
    return CFBridgingRelease(result);
}
// The outer app bundle groups Chromium helpers with their browser. WebKit's
// shared helper bundle cannot reliably identify its owning app on older macOS.
static NSBundle *ownerBundle(pid_t pid) {
    char path[PROC_PIDPATHINFO_MAXSIZE];
    if (pid <= 0 || proc_pidpath(pid,path,sizeof(path)) <= 0) return nil;
    NSString *full = [[NSFileManager defaultManager] stringWithFileSystemRepresentation:path length:strlen(path)];
    NSRange r = [full rangeOfString:@".app/" options:NSCaseInsensitiveSearch];
    if (r.location == NSNotFound) return nil;
    return [NSBundle bundleWithPath:[full substringToIndex:NSMaxRange(r)-1]];
}
static NSDictionary *sourceTable(void) {
    NSMutableDictionary *table = [NSMutableDictionary dictionary];
    NSString *own = NSBundle.mainBundle.bundleIdentifier;
    for (NSNumber *num in objectList(kAudioObjectSystemObject,address(kAudioHardwarePropertyProcessObjectList))) {
        AudioObjectID obj = num.unsignedIntValue;
        pid_t pid = 0; UInt32 size = sizeof(pid);
        AudioObjectPropertyAddress a = address(kAudioProcessPropertyPID);
        if (AudioObjectGetPropertyData(obj,&a,0,NULL,&size,&pid) || pid==getpid()) continue;
        NSBundle *owner = ownerBundle(pid);
        NSString *raw = processBundleID(obj);
        NSString *key = owner.bundleIdentifier ?: raw;
        if (!key.length || [key isEqual:own]) continue;
        NSString *label = [owner objectForInfoDictionaryKey:@"CFBundleDisplayName"]
            ?: [owner objectForInfoDictionaryKey:@"CFBundleName"]
            ?: [NSRunningApplication runningApplicationWithProcessIdentifier:pid].localizedName ?: key;
        if (!table[key]) table[key] = [@{@"id":key,@"name":label,
            @"objects":[NSMutableArray array],@"bundles":[NSMutableSet setWithObject:key]} mutableCopy];
        [table[key][@"objects"] addObject:num];
        if ([raw hasPrefix:[key stringByAppendingString:@"."]]) [table[key][@"bundles"] addObject:raw];
    }
    return table;
}

#pragma mark - Float32 WAV spool and recovery

typedef struct __attribute__((packed)) {
    char riff[4]; uint32_t riffBytes; char wave[4],fmt[4];
    uint32_t fmtBytes; uint16_t encoding,channels; uint32_t rate,byteRate;
    uint16_t align,bits; char data[4]; uint32_t dataBytes;
} GCWav;
_Static_assert(sizeof(GCWav)==44,"canonical WAV header");
// Both supported Mac architectures are little-endian.
static GCWav wavHeader(uint32_t rate,uint64_t frames) {
    return (GCWav){{'R','I','F','F'},(uint32_t)(36+frames*8),{'W','A','V','E'},{'f','m','t',' '},
        16,3,2,rate,rate*8,8,32,{'d','a','t','a'},(uint32_t)(frames*8)};
}
static BOOL validHeader(GCWav h) {
    return !memcmp(h.riff,"RIFF",4) && !memcmp(h.wave,"WAVE",4) && !memcmp(h.fmt,"fmt ",4) &&
        h.fmtBytes==16 && h.encoding==3 && h.channels==2 && h.align==8 && h.bits==32 &&
        h.rate>=8000 && h.rate<=768000 && !memcmp(h.data,"data",4);
}
static const uint64_t maxFrames=(UINT32_MAX-36ULL)/8;
static int writeAt(int fd,const void *ptr,size_t size,off_t pos) {
    const uint8_t *data=ptr;
    while (size) {
        ssize_t n=pwrite(fd,data,size,pos);
        if (n<0 && errno==EINTR) continue;
        if (n<=0) return n<0?errno:EIO;
        data+=n;pos+=n;size-=n;
    }
    return 0;
}
static BOOL readFileInfo(int fd,GCWav *h,uint64_t *frames,NSError **err) {
    struct stat st={0};
    if (fstat(fd,&st)<0) return failWith(err,ioError(@"Could not inspect the recording",errno));
    if (pread(fd,h,sizeof(*h),0)!=sizeof(*h) || !validHeader(*h) || st.st_size<44)
        return failWith(err,problem(@"The take does not have a Ghost Cable stereo WAV header.",1));
    *frames=MIN(maxFrames,(uint64_t)(st.st_size-44)/8);
    return YES;
}

#pragma mark - Real-time callback

typedef struct {
    float *pairs;
    size_t capacity;
    BOOL planar;
    double *hostSeconds;
    double secondsPerTick,rate;
    _Atomic(uint64_t) readIndex,writeIndex;
    _Atomic(int) error;
} GCFifo;

static OSStatus receiveAudio(AudioObjectID dev,const AudioTimeStamp *now,const AudioBufferList *in,
    const AudioTimeStamp *inTime,AudioBufferList *out,const AudioTimeStamp *outTime,void *context) {
    GCFifo *q=context;
    if (!in || !in->mNumberBuffers || atomic_load_explicit(&q->error,memory_order_relaxed)) return noErr;
    UInt32 count=q->planar?2:1, stride=q->planar?4:8;
    if (in->mNumberBuffers!=count) goto badFormat;
    UInt32 n=in->mBuffers[0].mDataByteSize/stride;
    if (!n) return noErr;
    for (UInt32 i=0;i<count;i++) {
        const AudioBuffer *b=&in->mBuffers[i];
        if (!b->mData || b->mNumberChannels!=(q->planar?1:2) || b->mDataByteSize!=(uint64_t)n*stride) goto badFormat;
    }
    uint64_t w=atomic_load_explicit(&q->writeIndex,memory_order_relaxed);
    uint64_t r=atomic_load_explicit(&q->readIndex,memory_order_acquire);
    if (n>q->capacity-(w-r)) { atomic_store(&q->error,ENOBUFS);return noErr; }
    size_t first=MIN(n,q->capacity-(w%q->capacity));
    const float *l=in->mBuffers[0].mData;
    if (q->hostSeconds) {
        if (!inTime || !(inTime->mFlags&kAudioTimeStampHostTimeValid)) goto badFormat;
        double start=(double)inTime->mHostTime*q->secondsPerTick;
        double scalar=(inTime->mFlags&kAudioTimeStampRateScalarValid) && inTime->mRateScalar>0
            ? inTime->mRateScalar : 1.0;
        double step=scalar/q->rate;
        for (UInt32 i=0;i<n;i++) q->hostSeconds[(w+i)%q->capacity]=start+i*step;
    }
    if (q->planar) {
        const float *rchan=in->mBuffers[1].mData;
        for(unsigned i=0;i<n;i++) {size_t j=(w+i)%q->capacity;q->pairs[j*2]=l[i];q->pairs[j*2+1]=rchan[i];}
    } else {
        memcpy(q->pairs+2*(w%q->capacity),l,first*8);
        if(first<n) memcpy(q->pairs,l+first*2,(n-first)*8);
    }
    atomic_store_explicit(&q->writeIndex,w+n,memory_order_release);
    return noErr;
badFormat:
    atomic_store(&q->error,EINVAL);return noErr;
}

typedef enum {Idle,Armed,Recording,Paused} GCMode;
typedef struct {float l,r;} Peak;
enum {binsPerSec=40, timelineBins=binsPerSec*16};

@implementation GCCapture {
    GCFifo _q;
    dispatch_queue_t _writer;
    dispatch_source_t _timer;
    // Fields through _fault are only accessed on the serial writer queue.
    GCMode _mode;
    int _fd, _appFD;
    NSMutableData *_preApp;
    const float *_original;
    double _rate;
    uint64_t _frames,_sectionBase,_lastSignal,_lastCheckpoint;
    size_t _preCapacity;
    float *_pre;
    uint64_t _armedFrames;
    Peak _recent[timelineBins],_meter;
    uint64_t _meterBucket,_lastIn;
    NSError *_fault;
    // Device lifecycle/selected source are main-thread only.
    NSString *_source;
    AudioObjectID _tap,_device;
    GCMicrophone *_microphone;
    AudioDeviceIOProcID _proc;
    BOOL _running;
}
+ (NSArray<NSDictionary *> *)microphones {
    return [GCMicrophone devices];
}
+ (NSArray<NSDictionary *> *)sources {
    NSMutableArray *items=[NSMutableArray array];
    for (NSDictionary *item in sourceTable().allValues)
        [items addObject:@{@"id":item[@"id"],@"name":item[@"name"]}];
    [items sortUsingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){
        NSComparisonResult order=[a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
        return order==NSOrderedSame ? [a[@"id"] compare:b[@"id"]] : order;
    }];
    [items insertObject:@{@"id":@"system",@"name":@"Mac output"} atIndex:0];
    return items;
}
- (instancetype)init {
    if ((self=[super init])) {_fd=-1;_appFD=-1;_writer=dispatch_queue_create("local.ghostcable.stereowriter",DISPATCH_QUEUE_SERIAL);}
    return self;
}
- (void)dealloc {
    [self tearDownDevice];
    if (_timer) dispatch_source_cancel(_timer);
    // A writer handler strongifies self, so deallocation may occur on its queue.
    if (_fd>=0) {GCWav h=wavHeader((uint32_t)_rate,_frames);writeAt(_fd,&h,sizeof(h),0);close(_fd);}
    if(_appFD>=0)close(_appFD);
    free(_q.pairs);free(_q.hostSeconds);free(_pre);
}
- (void)tearDownDevice {
    [_microphone stop];
    if(_running && _proc) AudioDeviceStop(_device,_proc);
    if(_proc) AudioDeviceDestroyIOProcID(_device,_proc);
    if(_device) AudioHardwareDestroyAggregateDevice(_device);
    if(_tap) AudioHardwareDestroyProcessTap(_tap);
    _running=NO;_proc=NULL;_device=_tap=0;_microphone=nil;_source=nil;
}
- (void)haltIO {
    if(_running && _proc) AudioDeviceStop(_device,_proc);
    _running=NO;
    [_microphone stop];
}
- (BOOL)enableIO:(NSError **)err {
    if (_microphone && ![_microphone start:err]) return NO;
    if([_source isEqual:@"meeting"])return YES;
    OSStatus status=AudioDeviceStart(_device,_proc);
    if(status) return failWith(err,halError(@"Could not start the system audio tap. Check System Audio Recording access in Privacy & Security",status));
    _running=YES;return YES;
}
- (BOOL)prepareDevice:(NSString *)source rate:(double *)rate planar:(BOOL *)planar error:(NSError **)err {
    if (self.microphoneUID.length) {
        _microphone=[[GCMicrophone alloc] initWithUID:self.microphoneUID queue:_writer error:err];
        // Let the headset enter its input profile before negotiating playback.
        if (!_microphone || ![_microphone start:err]) return NO;
    }
    CATapDescription *tap;
    if([source isEqual:@"system"]) {
        tap=[[CATapDescription alloc] initStereoGlobalTapButExcludeProcesses:@[]];
    } else {
        NSDictionary *entry=sourceTable()[source];
        if (!entry) return failWith(err,problem(@"This app is no longer connected to Mac audio. Play sound in the app and choose it again.",2));
        tap=[[CATapDescription alloc] initStereoMixdownOfProcesses:entry[@"objects"]];
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 260000
        if (@available(macOS 26.0,*)) {
            tap.bundleIDs=[entry[@"bundles"] allObjects];
            tap.processRestoreEnabled=YES;
        }
#endif
    }
    tap.name=@"Ghost Cable";tap.privateTap=YES;tap.muteBehavior=CATapUnmuted;
    OSStatus status=AudioHardwareCreateProcessTap(tap,&_tap);
    if (status) return failWith(err,halError(@"Could not create the system audio tap",status));
    NSDictionary *desc=@{@kAudioAggregateDeviceNameKey:@"Ghost Cable",
        @kAudioAggregateDeviceUIDKey:NSUUID.UUID.UUIDString,@kAudioAggregateDeviceIsPrivateKey:@YES,
        @kAudioAggregateDeviceTapListKey:@[@{@kAudioSubTapUIDKey:tap.UUID.UUIDString}],
        @kAudioAggregateDeviceTapAutoStartKey:@NO};
    status=AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)desc,&_device);
    if(status) return failWith(err,halError(@"Could not attach the system audio tap",status));
    AudioObjectPropertyAddress a={kAudioDevicePropertyStreams,kAudioObjectPropertyScopeInput,kAudioObjectPropertyElementMain};
    NSArray *streams=objectList(_device,a);
    if(streams.count!=1) return failWith(err,problem(@"Core Audio could not attach all selected input streams.",3));
    AudioStreamBasicDescription format={0};
    UInt32 size=sizeof(format);a=address(kAudioStreamPropertyVirtualFormat);
    status=AudioObjectGetPropertyData([streams.lastObject unsignedIntValue],&a,0,NULL,&size,&format);
    BOOL planarInput=(format.mFormatFlags & kAudioFormatFlagIsNonInterleaved)!=0;
    if(status || format.mFormatID!=kAudioFormatLinearPCM || !(format.mFormatFlags&kAudioFormatFlagIsFloat) ||
       (format.mFormatFlags&kAudioFormatFlagIsBigEndian) || format.mBitsPerChannel!=32 || format.mChannelsPerFrame!=2 ||
       format.mBytesPerFrame!=(planarInput?4:8) || !isfinite(format.mSampleRate) || format.mSampleRate<8000 ||
       format.mSampleRate>768000 || trunc(format.mSampleRate)!=format.mSampleRate)
        return failWith(err,problem(@"Core Audio supplied an unsupported stereo sample format.",4));
    *rate=format.mSampleRate;*planar=planarInput;
    status=AudioDeviceCreateIOProcID(_device,receiveAudio,&_q,&_proc);
    return status ? failWith(err,halError(@"Could not connect to Mac audio",status)) : YES;
}

- (void)startPump {
    if(_timer) return;
    _timer=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,_writer);
    dispatch_source_set_timer(_timer,dispatch_time(DISPATCH_TIME_NOW,0),10*NSEC_PER_MSEC,2*NSEC_PER_MSEC);
    __weak GCCapture *weakSelf=self;
    dispatch_source_set_event_handler(_timer,^{ [weakSelf drainFIFO]; });
    dispatch_resume(_timer);
}
- (void)stopPump {
    if(_timer){dispatch_source_cancel(_timer);_timer=nil;}
    dispatch_sync(_writer,^{ [self drainFIFOFlushing:YES]; });
}
- (void)clearTake {
    _frames=0;_sectionBase=0;_lastSignal=0;_lastCheckpoint=0;
    _meter=(Peak){0};_meterBucket=0;memset(_recent,0,sizeof(_recent));
}
- (BOOL)prepare:(NSString *)source error:(NSError **)err {
    if([source isEqual:@"meeting"]){
        if(!self.microphoneUID.length)return failWith(err,problem(@"Choose a meeting microphone first.",10));
        _microphone=[[GCMicrophone alloc] initWithUID:self.microphoneUID queue:_writer error:err];
        if(!_microphone)return NO;
        _source=[source copy];
        // The recovery file keeps our standard interleaved layout. No app tap or side file.
        dispatch_sync(_writer,^{self->_rate=48000;self->_fault=nil;[self clearTake];});
        __weak GCCapture *weak=self;
        __block float smooth=1;
        __block float automatic=1;
        __block double quiet=0;
        _microphone.roomInput=^(NSData *data,double hz){
            GCCapture *owner=weak;
            if(!owner || (owner->_mode!=Recording && owner->_mode!=Armed))return;
            if(hz!=48000){owner->_fault=problem(@"Unexpected meeting microphone rate.",11);return;}
            owner->_lastIn=mach_absolute_time();
            const float *mono=data.bytes;
            float pairs[4096];
            BOOL autoLevel=owner.autoLevel;
            float requested=powf(10,owner.roomDB/20.f);
            for(size_t i=0,n=data.length/sizeof(float);i<n;){
                size_t count=MIN(n-i,2048);
                // Follow speech slowly, avoid lifting silence, and catch loud peaks.
                float peak=0,energy=0;
                for(size_t j=0;j<count;j++){
                    float x=mono[i+j];peak=fmaxf(peak,fabsf(x));energy+=x*x;
                }
                float rms=sqrtf(energy/count);
                if(autoLevel){
                    quiet=rms>.003?0:quiet+count/hz;
                    float target=quiet>.65?1:(rms>.003?fminf(7.94f,fmaxf(.4f,.095f/rms)):automatic);
                    automatic+=(target-automatic)*(1-expf(-(float)count/(float)(hz*(target<automatic?.14:1.1))));
                    requested=automatic;
                }else automatic=1;
                float ceiling=(autoLevel||requested>1)?.94f/fmaxf(peak,.00001f):1;
                smooth=fminf(smooth,ceiling);
                float next=fminf(requested,ceiling);
                float step=(next-smooth)/count;
                for(size_t j=0;j<count;j++){
                    smooth+=step;pairs[2*j]=pairs[2*j+1]=mono[i+j]*smooth;
                }
                smooth=next;
                owner.appliedDB=20*log10f(smooth);
                [owner storeFrames:pairs count:count];i+=count;
            }
        };
        return YES;
    }
    double rate=0;BOOL planar=NO;
    if(![self prepareDevice:source rate:&rate planar:&planar error:err]) { [self tearDownDevice];return NO; }
    _q.planar=planar;_q.capacity=(size_t)ceil(rate*2);
    free(_q.pairs);_q.pairs=calloc(_q.capacity,2*sizeof(float));
    free(_q.hostSeconds);
    _q.hostSeconds=_microphone ? calloc(_q.capacity,sizeof(double)) : NULL;
    mach_timebase_info_data_t tb;mach_timebase_info(&tb);
    _q.secondsPerTick=(double)tb.numer/tb.denom*1e-9;
    _q.rate=rate;
    if(!_q.pairs || (_microphone && !_q.hostSeconds)){[self tearDownDevice];return failWith(err,ioError(@"Could not allocate capture buffer",ENOMEM));}
    atomic_store(&_q.readIndex,0);atomic_store(&_q.writeIndex,0);atomic_store(&_q.error,0);
    dispatch_sync(_writer,^{ self->_rate=rate;self->_fault=nil;[self clearTake]; });
    _source=[source copy];return YES;
}
// Called outside Core Audio's real-time thread. The disk writer analyzes exactly
// the same samples it retained, so the waveform timeline cannot diverge on pause.
- (void)storeFrames:(const float *)pairs count:(size_t)n {
    if(!n || _fault)return;
    if (_mode==Armed) {
        _meter=(Peak){0};
        for (size_t i=0;i<n;i++) {
            _meter.l=fmaxf(_meter.l,fabsf(pairs[2*i]));
            _meter.r=fmaxf(_meter.r,fabsf(pairs[2*i+1]));
        }
        if(n>=_preCapacity){if(_original)_original+=(n-_preCapacity)*2;pairs+=(n-_preCapacity)*2;_armedFrames+=n-_preCapacity;n=_preCapacity;}
        size_t pos=_armedFrames%_preCapacity,first=MIN(n,_preCapacity-pos);
        memcpy(_pre+pos*2,pairs,first*8);
        if(first<n)memcpy(_pre,pairs+first*2,(n-first)*8);
        if (_original) {
            if (!_preApp) _preApp=[NSMutableData dataWithLength:_preCapacity*8];
            float *buffer=_preApp.mutableBytes;
            memcpy(buffer+2*pos,_original,first*8);
            if(first<n)memcpy(buffer,_original+2*first,(n-first)*8);
        }
        _armedFrames+=n;return;
    }
    if(_mode!=Recording)return;
    size_t accepted=MIN((uint64_t)n,maxFrames-_frames);
    int code=writeAt(_fd,pairs,accepted*8,44+(off_t)_frames*8);
    if(code){_fault=ioError(@"Could not write recording",code);return;}
    if(_original && _appFD>=0) {
        int trackError=writeAt(_appFD,_original,accepted*8,44+(off_t)_frames*8);
        if(trackError) _fault=ioError(@"Could not write the separate playback track",trackError);
    }
    for(size_t j=0;j<accepted;) {
        uint64_t index=_frames+j,bucket=index*binsPerSec/(uint64_t)_rate;
        uint64_t next=((bucket+1)*(uint64_t)_rate+binsPerSec-1)/binsPerSec;
        size_t span=MIN(accepted-j,next-index);
        Peak p={0};
        for(size_t k=j;k<j+span;k++) {
            if(_original) {
                p.l=fmaxf(p.l,fmaxf(fabsf(_original[2*k]),fabsf(_original[2*k+1])));
                p.r=fmaxf(p.r,fabsf(2*pairs[2*k]-_original[2*k]));
            } else {
                p.l=fmaxf(p.l,fabsf(pairs[2*k]));
                p.r=fmaxf(p.r,fabsf(pairs[2*k+1]));
            }
        }
        Peak *recent=&_recent[bucket%timelineBins];
        if(index==(bucket*(uint64_t)_rate+binsPerSec-1)/binsPerSec)*recent=(Peak){0};
        recent->l=fmaxf(recent->l,p.l);recent->r=fmaxf(recent->r,p.r);
        uint64_t meterWindow=bucket/4;
        if(meterWindow!=_meterBucket){_meterBucket=meterWindow;_meter=(Peak){0};}
        _meter.l=fmaxf(_meter.l,p.l);_meter.r=fmaxf(_meter.r,p.r);
        if(p.l>1e-8f || p.r>1e-8f) _lastSignal=index+span;
        j+=span;
    }
    _frames+=accepted;
    if(accepted!=n){_fault=problem(@"The WAV reached its 4 GB size limit. The captured audio is available to save.",EFBIG);return;}
    if(_frames-_lastCheckpoint>=(uint64_t)_rate) {
        GCWav h=wavHeader((uint32_t)_rate,_frames);
        code=writeAt(_fd,&h,sizeof(h),0);
        if(code)_fault=ioError(@"Could not checkpoint the WAV header",code);
        _lastCheckpoint=_frames;
    }
}
- (void)drainFIFO { [self drainFIFOFlushing:NO]; }
- (void)drainFIFOFlushing:(BOOL)flush {
    if([_source isEqual:@"meeting"] || !_q.pairs || (_mode!=Recording && _mode!=Armed))return;
    uint64_t r=atomic_load_explicit(&_q.readIndex,memory_order_relaxed);
    uint64_t w=atomic_load_explicit(&_q.writeIndex,memory_order_acquire);
    // Allow delayed Bluetooth microphone packets to reach the writer before
    // committing matching playback. Pause/stop drain the complete tail.
    if (_microphone && !flush) {
        uint64_t delay=(uint64_t)ceil(_rate*0.35);
        w=(w-r>delay) ? w-delay : r;
    }
    if(r!=w) {
        _lastIn=mach_absolute_time();
        while(r<w){
            size_t pos=r%_q.capacity,span=MIN(w-r,_q.capacity-pos);
            NSData * __attribute__((objc_precise_lifetime)) original=nil;
            if (_microphone) {
                original=[NSData dataWithBytes:_q.pairs+2*pos length:span*8];
                _original=original.bytes;
            }
            if (_microphone) [_microphone mixStereo:_q.pairs+2*pos times:_q.hostSeconds+pos count:span];
            [self storeFrames:_q.pairs+pos*2 count:span];
            _original=NULL;
            r+=span;atomic_store_explicit(&_q.readIndex,r,memory_order_release);
        }
    }
    int code=atomic_load(&_q.error);
    if(code && !_fault) _fault=(code==ENOBUFS)
        ? problem(@"Audio arrived faster than it could be written. The captured audio is available to save.",code)
        : problem(@"Core Audio changed the input buffer format. The captured audio is available to save.",code);
}
- (BOOL)armSource:(NSString *)sourceID error:(NSError **)err {
    if(_mode==Recording||_mode==Paused)return failWith(err,problem(@"Finish the current take before arming pre-roll.",5));
    if(_mode==Armed && [_source isEqual:sourceID] && !self.error)return YES;
    [self disarm];
    if(![self prepare:sourceID error:err])return NO;
    _preCapacity=(size_t)ceil(_rate*5);
    _pre=calloc(_preCapacity,8);
    if(!_pre){[self tearDownDevice];return failWith(err,ioError(@"Could not allocate pre-roll",ENOMEM));}
    dispatch_sync(_writer,^{self->_armedFrames=0;self->_mode=Armed;self->_lastIn=mach_absolute_time();});
    [self startPump];
    if(![self enableIO:err]){[self disarm];return NO;}
    return YES;
}
- (void)disarm {
    if(_mode!=Armed)return;
    [self haltIO];[self stopPump];
    dispatch_sync(_writer,^{self->_mode=Idle;self->_meter=(Peak){0};self->_armedFrames=0;self->_preApp=nil;free(self->_pre);self->_pre=NULL;});
    [self tearDownDevice];
}
- (BOOL)startFile:(NSURL *)url source:(NSString *)sourceID error:(NSError **)err {
    if(_mode==Recording||_mode==Paused)return failWith(err,problem(@"A take is already open.",6));
    if(_mode==Armed && (![_source isEqual:sourceID] || self.error)) [self disarm];
    BOOL wasArmed=_mode==Armed;
    if(!wasArmed && ![self prepare:sourceID error:err])return NO;
    int fd=open(url.fileSystemRepresentation,O_RDWR|O_CREAT|O_EXCL|O_CLOEXEC,0600);
    if(fd<0){int e=errno;if(!wasArmed)[self tearDownDevice];return failWith(err,ioError(@"Could not create the temporary take",e));}
    GCWav h=wavHeader((uint32_t)_rate,0);
    int e=writeAt(fd,&h,sizeof(h),0);
    if(e){close(fd);unlink(url.fileSystemRepresentation);if(!wasArmed)[self tearDownDevice];return failWith(err,ioError(@"Could not create the WAV header",e));}
    if(_microphone && ![_source isEqual:@"meeting"]) {
        NSURL *side=[url URLByAppendingPathExtension:@"app"];
        _appFD=open(side.fileSystemRepresentation,O_CREAT|O_TRUNC|O_RDWR|O_NOFOLLOW,0600);
        int problemCode=_appFD<0 ? errno : writeAt(_appFD,&h,44,0);
        if(problemCode) {
            if(_appFD>=0)close(_appFD);
            _appFD=-1;close(fd);unlink(url.fileSystemRepresentation);
            if(!wasArmed)[self tearDownDevice];
            return failWith(err,ioError(@"Could not open playback track",problemCode));
        }
    }
    dispatch_sync(_writer,^{
        if(wasArmed)[self drainFIFO];
        self->_fd=fd; [self clearTake];self->_mode=Recording;self->_lastIn=mach_absolute_time();
        if(wasArmed){
            size_t count=MIN(self->_armedFrames,self->_preCapacity);
            size_t pos=(self->_armedFrames-count)%self->_preCapacity;
            size_t first=MIN(count,self->_preCapacity-pos);
            if(self->_preApp)self->_original=(const float *)self->_preApp.bytes+pos*2;
            [self storeFrames:self->_pre+pos*2 count:first];
            self->_original=self->_preApp.bytes;
            if(first<count)[self storeFrames:self->_pre count:count-first];
            self->_original=NULL;self->_preApp=nil;
            free(self->_pre);self->_pre=NULL;self->_armedFrames=0;
        }
    });
    [self startPump];
    if(!wasArmed && ![self enableIO:err]){
        [self finish:NULL];unlink(url.fileSystemRepresentation);return NO;
    }
    return YES;
}
- (void)pause {
    if(_mode!=Recording)return;
    [self haltIO];
    dispatch_sync(_writer,^{[self drainFIFOFlushing:YES];self->_mode=Paused;self->_meter=(Peak){0};});
}
- (void)resume {
    if(_mode!=Paused || self.error)return;
    dispatch_sync(_writer,^{
        self->_sectionBase=self->_frames;self->_lastIn=mach_absolute_time();self->_mode=Recording;
    });
    NSError *err=nil;
    if(![self enableIO:&err]) dispatch_sync(_writer,^{self->_fault=err;self->_mode=Paused;});
}
- (BOOL)finish:(NSError **)err {
    if(_mode==Armed){[self disarm];return YES;}
    if(_mode!=Recording && _mode!=Paused) return YES;
    [self haltIO];[self stopPump];
    __block NSError *fault=nil;
    dispatch_sync(_writer,^{
        GCWav h=wavHeader((uint32_t)self->_rate,self->_frames);
        int code=writeAt(self->_fd,&h,sizeof(h),0);
        if(!code && ftruncate(self->_fd,(off_t)(44+self->_frames*8)))code=errno;
        if(!code && fsync(self->_fd))code=errno;
        if(close(self->_fd) && !code)code=errno;
        if(self->_appFD>=0) {
            int trackError=writeAt(self->_appFD,&h,44,0);
            if(fsync(self->_appFD) && !trackError)trackError=errno;
            close(self->_appFD);self->_appFD=-1;
            if(!code)code=trackError;
        }
        self->_fd=-1;self->_mode=Idle;self->_meter=(Peak){0};
        if(code && !self->_fault)self->_fault=ioError(@"Could not finalize the WAV",code);
        fault=self->_fault;
    });
    [self tearDownDevice];
    return fault ? failWith(err,fault) : YES;
}
- (uint64_t)frames {__block uint64_t n;dispatch_sync(_writer,^{n=self->_frames;});return n;}
- (uint64_t)segmentFrames {__block uint64_t n;dispatch_sync(_writer,^{n=self->_frames-self->_sectionBase;});return n;}
- (double)sampleRate {return _rate;}
- (BOOL)inputIsRecent {
    if (!_lastIn) return NO;
    mach_timebase_info_data_t tb;mach_timebase_info(&tb);
    return (double)(mach_absolute_time()-_lastIn)*tb.numer/tb.denom < 300000000.;
}
- (double)leftLevel {__block float p;dispatch_sync(_writer,^{p=[self inputIsRecent] ? self->_meter.l : 0;});return p;}
- (double)rightLevel {__block float p;dispatch_sync(_writer,^{p=[self inputIsRecent] ? self->_meter.r : 0;});return p;}
- (BOOL)hasSignal {
    __block BOOL has;dispatch_sync(_writer,^{has=self->_lastSignal!=0;});return has;
}
- (NSError *)error {
    NSError *micFault=_microphone.error;
    if (micFault) return micFault;
    __block NSError *fault;dispatch_sync(_writer,^{fault=self->_fault;});return fault;
}
- (NSDictionary *)waveform {
    __block NSDictionary *snapshot;
    dispatch_sync(_writer,^{
        uint64_t after=self->_frames ? (self->_frames-1)*binsPerSec/(uint64_t)self->_rate+1 : 0;
        uint64_t first=after>timelineBins?after-timelineBins:0;
        NSMutableArray *l=[NSMutableArray array],*r=[NSMutableArray array];
        for(uint64_t b=first;b<after;b++){Peak p=self->_recent[b%timelineBins];[l addObject:@(p.l)];[r addObject:@(p.r)];}
        snapshot=@{@"start":@((double)first/binsPerSec),@"end":@(self->_rate ? self->_frames/self->_rate:0),@"left":l,@"right":r};
    });
    return snapshot;
}
+ (BOOL)recoverWAVAtURL:(NSURL *)url error:(NSError **)err {
    int fd=open(url.fileSystemRepresentation,O_RDWR|O_CLOEXEC|O_NOFOLLOW);
    if(fd<0)return failWith(err,ioError(@"Could not open the interrupted take",errno));
    GCWav h;uint64_t frames=0;BOOL ok=readFileInfo(fd,&h,&frames,err);
    if(ok){
        h=wavHeader(h.rate,frames);
        int code=writeAt(fd,&h,sizeof(h),0);
        if(!code && ftruncate(fd,44+(off_t)frames*8))code=errno;
        if(!code && fsync(fd))code=errno;
        if(code)ok=failWith(err,ioError(@"Could not repair the recording header",code));
    }
    close(fd);return ok;
}
+ (NSDictionary *)overviewAtURL:(NSURL *)url error:(NSError **)err {
    int fd=open(url.fileSystemRepresentation,O_RDONLY|O_CLOEXEC|O_NOFOLLOW);
    if(fd<0){failWith(err,ioError(@"Could not open the take",errno));return nil;}
    GCWav h;uint64_t count=0;
    if(!readFileInfo(fd,&h,&count,err)){close(fd);return nil;}
    const uint64_t bins=MIN(1024ULL,count);
    Peak peaks[1024]={0};float buf[8192];
    for(uint64_t i=0;i<count;) {
        size_t n=MIN(4096ULL,count-i);
        ssize_t read=pread(fd,buf,n*8,44+(off_t)i*8);
        if(read<0 && errno==EINTR)continue;
        if(read!=(ssize_t)(n*8)){int code=read<0?errno:EIO;close(fd);failWith(err,ioError(@"Could not read the waveform",code));return nil;}
        for(size_t j=0;j<n;j++){
            Peak *p=&peaks[(i+j)*bins/count];
            p->l=fmaxf(p->l,fabsf(buf[j*2]));p->r=fmaxf(p->r,fabsf(buf[j*2+1]));
        }
        i+=n;
    }
    close(fd);
    NSMutableArray *l=[NSMutableArray array],*r=[NSMutableArray array];
    for(size_t i=0;i<bins;i++){[l addObject:@(peaks[i].l)];[r addObject:@(peaks[i].r)];}
    return @{@"start":@0,@"end":@((double)count/h.rate),@"frames":@(count),@"sampleRate":@(h.rate),@"left":l,@"right":r};
}
#if GC_CAPTURE_TESTING
- (void)feedTestBuffer:(const AudioBufferList *)abl {
    // Fake device callback hook is compiled only into the standalone test binary.
    if (_mode==Recording || _mode==Armed) receiveAudio(0,NULL,abl,NULL,NULL,NULL,&_q);
    dispatch_sync(_writer,^{[self drainFIFO];});
}
#endif
@end
