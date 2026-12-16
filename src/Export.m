#import "Export.h"
#import <AudioToolbox/AudioToolbox.h>
#import <fcntl.h>
#import <unistd.h>
typedef int (^GCReadBlock)(float *,int);
static int readSamples(void *context,float *pcm,int count){
    return ((__bridge GCReadBlock)context)(pcm,count);
}
extern bool gc_pcm(int64_t,void *,int (*)(void *,float *,int));
extern int gc_mp3(int,int,int,int64_t,void *,int (*)(void *,float *,int));
#import <math.h>
#import <errno.h>

static BOOL fail(NSError **error, NSString *message, NSInteger status) {
    if (error) *error = [NSError errorWithDomain:@"GhostCable.Export" code:status
                                        userInfo:@{NSLocalizedDescriptionKey:message}];
    return NO;
}

static BOOL check(OSStatus code, NSString *operation, NSError **error) {
    return !code || fail(error, [NSString stringWithFormat:@"%@ (Core Audio %d).", operation, (int)code], code);
}

static BOOL info(ExtAudioFileRef file, AudioStreamBasicDescription *format, SInt64 *frames, NSError **error) {
    UInt32 n = sizeof(*format);
    if (!check(ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileDataFormat, &n, format), @"Could not read audio format", error)) return NO;
    n = sizeof(*frames);
    return check(ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileLengthFrames, &n, frames), @"Could not read audio length", error);
}

BOOL GCReadAudioInfo(NSURL *url, double *rate, int64_t *frames, NSError **error) {
    ExtAudioFileRef file = NULL;
    if (!check(ExtAudioFileOpenURL((__bridge CFURLRef)url, &file), @"Could not open recording", error)) return NO;
    AudioStreamBasicDescription fmt = {0};
    BOOL ok = info(file, &fmt, frames, error);
    ExtAudioFileDispose(file);
    if (ok) *rate = fmt.mSampleRate;
    return ok;
}

static AudioStreamBasicDescription floatStereo(double rate) {
    return (AudioStreamBasicDescription){.mSampleRate=rate, .mFormatID=kAudioFormatLinearPCM,
        .mFormatFlags=kAudioFormatFlagIsFloat|kAudioFormatFlagIsPacked|kAudioFormatFlagsNativeEndian,
        .mBytesPerPacket=8, .mFramesPerPacket=1, .mBytesPerFrame=8, .mChannelsPerFrame=2, .mBitsPerChannel=32};
}

// Clip before converting sample rate so samples outside the handles never reach the converter.
static BOOL writePCM(NSURL *source, NSURL *output, SInt64 first, SInt64 count, double rate, BOOL mono, NSProgress *progress,
                     BOOL (^cancelled)(void), NSError **error) {
    ExtAudioFileRef inFile=NULL, outFile=NULL;
    AudioStreamBasicDescription fmt=floatStereo(rate);
    BOOL ok=check(ExtAudioFileOpenURL((__bridge CFURLRef)source,&inFile), @"Could not open recording", error);
    if (ok) ok=check(ExtAudioFileSetProperty(inFile,kExtAudioFileProperty_ClientDataFormat,sizeof(fmt),&fmt),@"Could not prepare recording",error);
    if (ok) ok=check(ExtAudioFileSeek(inFile,first),@"Could not seek to trim start",error);
    AudioStreamBasicDescription dst=fmt;
    if(mono){dst.mChannelsPerFrame=1;dst.mBytesPerPacket=dst.mBytesPerFrame=4;}
    if (ok) ok=check(ExtAudioFileCreateWithURL((__bridge CFURLRef)output,kAudioFileWAVEType,&dst,NULL,0,&outFile),@"Could not create WAV",error);
    if (ok) ok=check(ExtAudioFileSetProperty(outFile,kExtAudioFileProperty_ClientDataFormat,sizeof(fmt),&fmt),@"Could not prepare WAV output",error);
    progress.totalUnitCount=count;
    if(ok){
        __block NSError *transferError=nil;
        GCReadBlock transfer=^int(float *samples,int requested){@autoreleasepool{
            if(cancelled && cancelled()){fail(&transferError,@"Export canceled.",NSUserCancelledError);return -1;}
            UInt32 n=requested;
            AudioBufferList b={.mNumberBuffers=1,.mBuffers={{2,n*8,samples}}};
            if(!check(ExtAudioFileRead(inFile,&n,&b),@"Could not read recording",&transferError) || !n)return -1;
            if(!check(ExtAudioFileWrite(outFile,n,&b),@"Could not write WAV",&transferError))return -1;
            progress.completedUnitCount+=n;
            return (int)n;
        }};
        ok=gc_pcm(count,(__bridge void *)transfer,readSamples);
        if(!ok && transferError){if(error)*error=transferError;}
        else if(!ok)fail(error,@"Audio file ended before the selected region.",-1);
    }
    if (inFile) ExtAudioFileDispose(inFile);
    if (outFile) { OSStatus rc=ExtAudioFileDispose(outFile); if(ok) ok=check(rc,@"Could not finalize WAV",error); }
    return ok;
}

static BOOL writeMP3(NSURL *source, NSURL *output, SInt64 first, SInt64 count, double sourceRate,
                     int rate, NSInteger kbps, NSProgress *progress, BOOL (^cancelled)(void), NSError **error) {
    ExtAudioFileRef input=NULL;
    if (!check(ExtAudioFileOpenURL((__bridge CFURLRef)source,&input),@"Could not open recording",error)) return NO;
    AudioStreamBasicDescription fmt=floatStereo(rate);
    BOOL ok=check(ExtAudioFileSetProperty(input,kExtAudioFileProperty_ClientDataFormat,sizeof(fmt),&fmt),@"Could not prepare MP3 sample rate",error);
    if (ok && first) ok=check(ExtAudioFileSeek(input,first),@"Could not seek to trim start",error);
    int fd=ok?open(output.fileSystemRepresentation,O_CREAT|O_EXCL|O_WRONLY|O_CLOEXEC,0600):-1;
    if(ok && fd<0)ok=fail(error,@"Could not create MP3 file.",errno);
    if(ok){
        int64_t total=llround((double)count*rate/sourceRate);
        progress.totalUnitCount=total;
        __block NSError *readError=nil;
        GCReadBlock reader=^int(float *samples,int requested){@autoreleasepool{
            if(cancelled && cancelled()){fail(&readError,@"Export canceled.",NSUserCancelledError);return -1;}
            UInt32 n=requested;
            AudioBufferList b={.mNumberBuffers=1,.mBuffers={{2,n*8,samples}}};
            if(!check(ExtAudioFileRead(input,&n,&b),@"Could not read MP3 input",&readError))return -1;
            progress.completedUnitCount+=n;
            return (int)n;
        }};
        int rc=gc_mp3(fd,rate,(int)kbps,total,(__bridge void *)reader,readSamples);
        if(rc){ok=NO;if(readError){if(error)*error=readError;}
            else fail(error,rc==-3?@"Audio ended before the selected region.":@"Could not encode or write MP3.",rc);}
    }
    ExtAudioFileDispose(input);
    return ok;
}

BOOL GCExportTake(NSURL *source, NSURL *destination, double inTime, double outTime, NSString *format,
                  NSInteger bitrate, NSProgress *progress, BOOL (^cancelled)(void), NSError **error) {
    double rate=0; SInt64 frames=0;
    if (!isfinite(inTime)||!isfinite(outTime)||outTime<=inTime||inTime<0) return fail(error,@"Choose a nonempty trim range.",-1);
    if (!GCReadAudioInfo(source,&rate,&frames,error)) return NO;
    SInt64 first=llround(fmin((double)frames,inTime*rate));
    SInt64 end=llround(fmin((double)frames,outTime*rate));
    if (end<=first) return fail(error,@"The selected range is empty.",-1);
    BOOL mp3=[format isEqualToString:@"mp3"];
    BOOL mono=[format isEqual:@"roomWav"];
    if (!mp3 && !mono && ![format isEqualToString:@"wav"]) return fail(error,@"Unsupported export format.",-1);
    if (mp3 && bitrate!=192 && bitrate!=256 && bitrate!=320) return fail(error,@"Unsupported MP3 bitrate.",-1);
    if ([source.URLByStandardizingPath isEqual:destination.URLByStandardizingPath]) return fail(error,@"Choose a destination outside the take file.",-1);
    NSURL *folder=[[destination URLByDeletingLastPathComponent] URLByAppendingPathComponent:[@".ghost-cable-" stringByAppendingString:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSFileManager *fm=NSFileManager.defaultManager;
    if (![fm createDirectoryAtURL:folder withIntermediateDirectories:NO attributes:@{NSFilePosixPermissions:@0700} error:error]) return NO;
    NSURL *output=[folder URLByAppendingPathComponent:mp3?@"export.mp3":@"export.wav"];
    BOOL ok=YES;
    if (mp3) {
        int target=(rate==44100||rate==32000)?(int)rate:48000;
        if (rate!=target && (first!=0 || end!=frames)) {
            NSURL *clip=[folder URLByAppendingPathComponent:@"selection.wav"];
            ok=writePCM(source,clip,first,end-first,rate,mono,progress,cancelled,error);
            if (ok) {source=clip;end-=first;first=0;}
        }
        if (ok) ok=writeMP3(source,output,first,end-first,rate,target,bitrate,progress,cancelled,error);
    } else ok=writePCM(source,output,first,end-first,rate,mono,progress,cancelled,error);
    if (ok && cancelled && cancelled()) ok=fail(error,@"Export canceled.",NSUserCancelledError);
    if (ok && rename(output.fileSystemRepresentation,destination.fileSystemRepresentation)!=0)
        ok=fail(error,[NSString stringWithFormat:@"Could not save %@ (%s).",destination.lastPathComponent,strerror(errno)],errno);
    [fm removeItemAtURL:folder error:nil];
    return ok;
}
