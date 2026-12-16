// Deterministic device fixture: only HAL device acquisition/start are replaced.
// The real callback, queue, pre-roll, PCM writer, waveform and recovery run intact.
#define GC_CAPTURE_TESTING 1
#import "../src/GCCapture.m"
#import <AudioToolbox/AudioToolbox.h>
#include <assert.h>

@interface TestCapture : GCCapture
@property BOOL planar;
@end
@implementation TestCapture
- (BOOL)prepareDevice:(NSString *)source rate:(double *)rate planar:(BOOL *)planar error:(NSError **)err {
    *rate=8000;*planar=self.planar;return YES;
}
- (BOOL)enableIO:(NSError **)err {return YES;}
@end

// Fixed exactly-representable floats make layout errors easy to distinguish.
static NSMutableData *testSignal(size_t count,uint64_t offset) {
    NSMutableData *data=[NSMutableData dataWithLength:count*8];
    float *p=data.mutableBytes;
    for(size_t i=0;i<count;i++){
        p[2*i]=((int)((i+offset)%97)-31)/32.0f;
        p[2*i+1]=((int)((i+offset)%23)-17)/32.0f;
    }
    return data;
}

static void feed(TestCapture *capture,NSData *data,size_t block) {
    const float *p=data.bytes;
    struct {UInt32 number;AudioBuffer buffers[2];} list={0};
    list.number=capture.planar?2:1;
    NSMutableData *left=[NSMutableData dataWithLength:block*4],*right=[NSMutableData dataWithLength:block*4];
    for(size_t i=0;i<data.length/8;){
        size_t n=MIN(block,data.length/8-i);
        if(capture.planar){
            float *l=left.mutableBytes,*r=right.mutableBytes;
            for(size_t j=0;j<n;j++){l[j]=p[(i+j)*2];r[j]=p[(i+j)*2+1];}
            list.buffers[0]=(AudioBuffer){1,(UInt32)(n*4),l};list.buffers[1]=(AudioBuffer){1,(UInt32)(n*4),r};
        } else list.buffers[0]=(AudioBuffer){2,(UInt32)(n*8),(void *)(p+i*2)};
        [capture feedTestBuffer:(const AudioBufferList *)&list];
        i+=n;
    }
}

static void verifyPCM(NSURL *url,NSData *expected) {
    AudioFileID file=NULL;
    assert(AudioFileOpenURL((__bridge CFURLRef)url,kAudioFileReadPermission,0,&file)==noErr);
    AudioStreamBasicDescription desc={0};UInt32 size=sizeof(desc);
    assert(AudioFileGetProperty(file,kAudioFilePropertyDataFormat,&size,&desc)==noErr);
    assert(desc.mSampleRate==8000 && desc.mChannelsPerFrame==2 && desc.mBitsPerChannel==32);
    assert(desc.mFormatFlags&kAudioFormatFlagIsFloat);
    UInt64 bytes;size=sizeof(bytes);assert(AudioFileGetProperty(file,kAudioFilePropertyAudioDataByteCount,&size,&bytes)==noErr);
    assert(bytes==expected.length);
    NSMutableData *actual=[NSMutableData dataWithLength:bytes];size=(UInt32)bytes;
    assert(AudioFileReadBytes(file,false,0,&size,actual.mutableBytes)==noErr);
    assert([expected isEqual:actual]);AudioFileClose(file);
}

@interface GCMicrophone (Testing)
- (void)appendSamples:(NSData *)samples start:(double)start rate:(double)rate;
@end

static void verifyMixedCapture(BOOL planar) {
    // Two 16 kHz headset packets and a 48 kHz stereo tap share host time.
    // Include an early playback frame and a gap; both should have zero voice.
    GCMicrophone *voice=[GCMicrophone new];
    float packet[]={0.25f,0.5f,0.75f};
    NSData *bytes=[NSData dataWithBytes:packet length:sizeof(packet)];
    [voice appendSamples:bytes start:1 rate:16000];
    [voice appendSamples:bytes start:1+4./16000 rate:16000];
    float output[48]={0}, stereo[48]={0},left[24]={0},right[24]={0};
    double stamps[24]={0};
    for (int i=0;i<24;i++) {stereo[i*2]=left[i]=0.25f;stereo[i*2+1]=right[i]=-0.25f;}
    struct { UInt32 count; AudioBuffer buffers[2]; } input={planar?2:1};
    input.buffers[0]=planar?(AudioBuffer){1,sizeof(left),left}:(AudioBuffer){2,sizeof(stereo),stereo};
    input.buffers[1]=(AudioBuffer){1,sizeof(right),right};
    GCFifo fifo={.pairs=output,.capacity=24,.planar=planar,.rate=48000,.secondsPerTick=1./48000,.hostSeconds=stamps};
    AudioTimeStamp time={.mHostTime=47999,.mFlags=kAudioTimeStampHostTimeValid};
    receiveAudio(0,NULL,(AudioBufferList *)&input,&time,NULL,NULL,&fifo);
    assert(atomic_load(&fifo.writeIndex)==24 && !atomic_load(&fifo.error));
    [voice mixStereo:output times:stamps count:24];
    for (int i=0;i<24;i++) {
        int j=i-1;if(j>=12)j-=12;
        float expected=(j<0 || j>=9)?0:fminf(.75f,.25f+j/12.f);
        assert(fabs(output[i*2]-(.25f+expected)*.5f)<1e-5);
        assert(fabs(output[i*2+1]-(-.25f+expected)*.5f)<1e-5);
    }
}

int main(int argc,char **argv) {
 @autoreleasepool {
    assert(argc==3);
    NSURL *url=[NSURL fileURLWithPath:@(argv[1])];
    NSURL *url2=[url URLByAppendingPathExtension:@"rolling.wav"];
    NSURL *url3=[url URLByAppendingPathExtension:@"error.wav"];
    BOOL planar=!strcmp(argv[2],"planar");
    verifyMixedCapture(planar);
    TestCapture *cap=[TestCapture new];cap.planar=planar;
    NSError *err=nil;
    assert([cap startFile:url source:@"system" error:&err]);
    NSMutableData *first=testSignal(8601,0),*last=testSignal(4811,11000);
    feed(cap,first,381);
    assert(cap.frames==8601 && cap.segmentFrames==8601 && cap.hasSignal && cap.leftLevel>1 && cap.rightLevel<1 && cap.error==nil);
    [cap pause];assert(cap.leftLevel==0 && cap.rightLevel==0);
    feed(cap,testSignal(3200,8601),145);
    assert(cap.frames==8601 && cap.segmentFrames==8601);
    [cap resume];assert(cap.segmentFrames==0);
    feed(cap,last,213);
    assert(cap.frames==13412 && cap.segmentFrames==4811);
    assert([cap finish:&err] && cap.hasSignal);
    [first appendData:last];verifyPCM(url,first);
    NSDictionary *overview=[GCCapture overviewAtURL:url error:&err];
    assert([overview[@"frames"] unsignedLongLongValue]==13412 && [overview[@"left"] count]==1024);
    assert([overview[@"left"][0] floatValue]!=[overview[@"right"][0] floatValue]);
    // Existing takes cannot be silently overwritten.
    assert(![cap startFile:url source:@"system" error:&err] && err.code==EEXIST);
    verifyPCM(url,first);
    assert([cap armSource:@"system" error:&err]);
    NSMutableData *pre=testSignal(50000,100),*after=testSignal(120000,50100);
    feed(cap,pre,997);assert(cap.frames==0 && cap.leftLevel>1 && cap.rightLevel>0);
    assert([cap startFile:url2 source:@"system" error:&err]);
    assert(cap.frames==40000 && cap.segmentFrames==40000);
    feed(cap,after,1201);
    NSDictionary *w=cap.waveform;
    assert(cap.frames==160000 && fabs([w[@"end"] doubleValue]-20)<1e-9);
    assert(fabs([w[@"start"] doubleValue]-4)<1e-9 && [w[@"left"] count]==640);
    assert([cap finish:&err]);
    NSMutableData *expected=[[pre subdataWithRange:NSMakeRange(10000*8,40000*8)] mutableCopy];
    [expected appendData:after];verifyPCM(url2,expected);
    // Simulated abrupt exit: stale header length plus one partial stereo frame.
    int fd=open(url2.fileSystemRepresentation,O_RDWR);
    GCWav empty=wavHeader(8000,0);assert(writeAt(fd,&empty,44,0)==0);
    assert(writeAt(fd,"abc",3,44+expected.length)==0);close(fd);
    assert([GCCapture recoverWAVAtURL:url2 error:&err]);verifyPCM(url2,expected);
    // Arming on A then actually recording B must not leak A's buffer.
    assert([cap armSource:@"A" error:&err]);feed(cap,testSignal(4000,0),891);
    assert([cap startFile:url3 source:@"B" error:&err] && cap.frames==0);
    feed(cap,last,388);
    feed(cap,testSignal(16001,0),16001);assert(cap.error.code==ENOBUFS);
    assert(![cap finish:&err] && err.code==ENOBUFS);verifyPCM(url3,last);
    puts("PASS: timestamped 16 kHz mic with 48 kHz tap, real PCM writer, stereo float headroom, pause/resume, five-second pre-roll, source isolation, meters, envelopes, overflow preservation, recovery");
 }
 return 0;
}
