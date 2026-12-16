#import "Export.h"
#import <AudioToolbox/AudioToolbox.h>
extern void *gc_encoder(int rate, int bitrate);
extern int gc_encode(void *encoder, const float *input, int frames, const unsigned char **output);
extern void gc_close(void *encoder);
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
    float samples[4096*2];
    progress.totalUnitCount=count;
    while (ok && count>0) {
        if (cancelled && cancelled()) { ok=fail(error,@"Export canceled.",NSUserCancelledError); break; }
        UInt32 n=(UInt32)MIN((SInt64)4096,count);
        AudioBufferList b={.mNumberBuffers=1,.mBuffers={{2,n*8,samples}}};
        ok=check(ExtAudioFileRead(inFile,&n,&b),@"Could not read recording",error);
        if (ok && !n) ok=fail(error,@"Audio file ended before the selected region.",-1);
        if (ok) ok=check(ExtAudioFileWrite(outFile,n,&b),@"Could not write WAV",error);
        count-=n;
        progress.completedUnitCount+=n;
    }
    if (inFile) ExtAudioFileDispose(inFile);
    if (outFile) { OSStatus rc=ExtAudioFileDispose(outFile); if(ok) ok=check(rc,@"Could not finalize WAV",error); }
    return ok;
}

static BOOL encodeBlock(void *encoder, const float *pcm, int count, FILE *fp, NSError **error) {
    const unsigned char *data=NULL;
    int bytes=gc_encode(encoder,pcm,count,&data);
    if(bytes<0) return fail(error,@"LAME could not encode the audio.",bytes);
    if(fwrite(data,1,bytes,fp)!=(size_t)bytes) return fail(error,@"Could not write MP3.",errno);
    return YES;
}

static BOOL writeMP3(NSURL *source, NSURL *output, SInt64 first, SInt64 count, double sourceRate,
                     int rate, NSInteger kbps, NSProgress *progress, BOOL (^cancelled)(void), NSError **error) {
    ExtAudioFileRef input=NULL;
    if (!check(ExtAudioFileOpenURL((__bridge CFURLRef)source,&input),@"Could not open recording",error)) return NO;
    AudioStreamBasicDescription fmt=floatStereo(rate);
    BOOL ok=check(ExtAudioFileSetProperty(input,kExtAudioFileProperty_ClientDataFormat,sizeof(fmt),&fmt),@"Could not prepare MP3 sample rate",error);
    if (ok && first) ok=check(ExtAudioFileSeek(input,first),@"Could not seek to trim start",error);
    FILE *fp=ok?fopen(output.fileSystemRepresentation,"wb"):NULL;
    if (ok && !fp) ok=fail(error,@"Could not create MP3 file.",errno);
    float samples[4096*2];
    void *encoder=ok?gc_encoder(rate,(int)kbps):NULL;
    if (ok && !encoder) ok=fail(error,@"Could not start native LAME.",-1);
    SInt64 remaining=llround((double)count*rate/sourceRate);
    progress.totalUnitCount=remaining;
    while (ok && remaining>0) { @autoreleasepool {
        if (cancelled && cancelled()) { ok=fail(error,@"Export canceled.",NSUserCancelledError); break; }
        UInt32 n=(UInt32)MIN((SInt64)4096,remaining);
        AudioBufferList b={.mNumberBuffers=1,.mBuffers={{2,n*8,samples}}};
        ok=check(ExtAudioFileRead(input,&n,&b),@"Could not read MP3 input",error);
        if (!ok) break;
        if (!n) { if (remaining>1) ok=fail(error,@"Audio file ended before the selected MP3 region.",-1); break; }
        ok=encodeBlock(encoder,samples,n,fp,error);
        remaining-=n;
        progress.completedUnitCount+=n;
    } }
    if (ok) ok=encodeBlock(encoder,NULL,0,fp,error);
    gc_close(encoder);
    ExtAudioFileDispose(input);
    if (fp && fclose(fp)!=0 && ok) ok=fail(error,@"Could not finalize MP3.",errno);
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
