#import <Cocoa/Cocoa.h>
#import <AudioToolbox/AudioToolbox.h>
#import "Export.h"
#include <assert.h>

static AudioStreamBasicDescription stereo(double rate) {
    return (AudioStreamBasicDescription){.mSampleRate=rate,.mFormatID=kAudioFormatLinearPCM,
        .mFormatFlags=kAudioFormatFlagIsFloat|kAudioFormatFlagIsPacked,.mChannelsPerFrame=2,
        .mBytesPerPacket=8,.mBytesPerFrame=8,.mFramesPerPacket=1,.mBitsPerChannel=32};
}
static float sample(int i,int channel) { return .6*sin(2*M_PI*(channel?880:440)*i/96000.0); }
static void tone(NSURL *url) {
    AudioStreamBasicDescription f=stereo(96000);ExtAudioFileRef file;
    assert(!ExtAudioFileCreateWithURL((__bridge CFURLRef)url,kAudioFileWAVEType,&f,NULL,0,&file));
    float samples[960*2];AudioBufferList b={1,{{2,sizeof(samples),samples}}};
    for(int block=0;block<200;block++) {
        for(int i=0;i<960;i++)for(int c=0;c<2;c++)samples[i*2+c]=sample(block*960+i,c);
        assert(!ExtAudioFileWrite(file,960,&b));
    }
    assert(!ExtAudioFileDispose(file));
}
static void verifyAudio(NSURL *url,BOOL compressed) {
    ExtAudioFileRef file;assert(!ExtAudioFileOpenURL((__bridge CFURLRef)url,&file));
    double rate;int64_t frames;assert(GCReadAudioInfo(url,&rate,&frames,NULL));
    assert(rate==(compressed?48000:96000));
    if(!compressed)assert(frames==96000);
    AudioStreamBasicDescription f=stereo(rate);OSStatus status=ExtAudioFileSetProperty(file,kExtAudioFileProperty_ClientDataFormat,sizeof(f),&f);if(status){fprintf(stderr,"Apple could not open its audio decoder (OSStatus %d). Run this native decoder test with access to the macOS audio codec service.\n",(int)status);exit(1); }
    int offset=0,crossings[2]={0};float previous[2]={0};float samples[1024*2];
    for(;;) {
        UInt32 n=1024;AudioBufferList b={1,{{2,sizeof(samples),samples}}};
        assert(!ExtAudioFileRead(file,&n,&b));if(!n)break;
        for(int i=0;i<n;i++)for(int c=0;c<2;c++) {
            float x=samples[i*2+c];if(!compressed)assert(fabsf(x-sample(24017+offset+i,c))<1e-6);
            if(offset+i>rate*.15 && offset+i<=rate*.85 && previous[c]<=0 && x>0)crossings[c]++;
            previous[c]=x;
        }
        offset+=n;
    }
    assert(offset>=rate && offset<=rate*1.08);
    assert(abs(crossings[0]-308)<=1 && abs(crossings[1]-616)<=1);
    ExtAudioFileDispose(file);
}
int main(int argc,char **argv) {@autoreleasepool {
    assert(argc==2);NSURL *dir=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
    NSURL *src=[dir URLByAppendingPathComponent:@"tone.wav"], *out=[dir URLByAppendingPathComponent:@"output.wav"];
    NSProgress *progress=[NSProgress progressWithTotalUnitCount:0];
    tone(src);NSData *original=[NSData dataWithContentsOfURL:src];
    NSData *sentinel=[@"existing" dataUsingEncoding:NSUTF8StringEncoding];assert([sentinel writeToURL:out atomically:YES]);
    double start=24017/96000.;NSError *err=nil;
    __block int iterations=0;
    assert(!GCExportTake(src,out,start,start+1,@"wav",320,progress,^BOOL{ return ++iterations>5; },&err));
    assert(err.code==NSUserCancelledError && [[NSData dataWithContentsOfURL:out] isEqual:sentinel]);
    assert(!GCExportTake(src,out,2,1,@"wav",320,progress,nil,&err) && [[NSData dataWithContentsOfURL:out] isEqual:sentinel]);
    assert(GCExportTake(src,out,start,start+1,@"wav",320,progress,nil,&err));verifyAudio(out,NO);
    for(NSNumber *kbps in @[@192,@256,@320]) {
        NSURL *dst=[dir URLByAppendingPathComponent:@"output.mp3"];
        assert(GCExportTake(src,dst,start,start+1,@"mp3",kbps.integerValue,progress,nil,&err));
        NSData *encoded=[NSData dataWithContentsOfURL:dst];assert(encoded.length>4);const uint8_t *p=encoded.bytes;
        assert(p[0]==255 && (p[1]&0xfe)==0xfa && (p[3]>>6)!=3);
        int bitrateIndex=p[2]>>4;assert(bitrateIndex==(kbps.intValue==320?14:kbps.intValue==256?13:11));
        verifyAudio(dst,YES);
    }
    assert([[NSData dataWithContentsOfURL:src] isEqual:original]);
    puts("PASS native sample-exact stereo trim, atomic cancellation and replacement, MP3 192/256/320, 96 kHz → 48 kHz pitch and duration");
    return 0;
}}
