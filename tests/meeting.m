// A packet fixture substitutes only the device. The recorder and writer are real.
#import "../src/GCCapture.m"
#include <assert.h>
static dispatch_queue_t packets;
static __weak GCMicrophone *input;
static BOOL requestedStereo;
@implementation GCMicrophone
- (instancetype)initWithUID:(NSString *)uid queue:(dispatch_queue_t)queue stereo:(BOOL)stereo error:(NSError **)err {
    requestedStereo=stereo;
    return [self initWithUID:uid queue:queue error:err];
}
- (instancetype)initWithUID:(NSString *)uid queue:(dispatch_queue_t)queue error:(NSError **)err {
    if((self=[super init])){input=self;packets=queue;}return self;
}
+ (NSArray *)devices{return @[];}
- (BOOL)start:(NSError **)err{return YES;}
- (void)stop{}
- (NSError *)error{return nil;}
- (void)mixStereo:(float *)samples times:(const double *)times count:(size_t)n{abort();}
@end
static void feed(float level,int n){
    NSMutableData *d=[NSMutableData dataWithLength:n*sizeof(float)];
    for(int i=0;i<n;i++)((float *)d.mutableBytes)[i]=level;
    dispatch_sync(packets,^{input.roomInput(d,48000);});
}
int main(int argc,char **argv){@autoreleasepool{
    GCCapture *c=[GCCapture new];c.microphoneUID=@"fixture";
    NSURL *file=[NSURL fileURLWithPath:@(argv[1])];
    assert([c armSource:@"meeting" error:nil]);feed(.125,4800);
    assert([c startFile:file source:@"meeting" error:nil]);
    feed(.25,48000);assert(c.frames==52800);
    [c pause];feed(.875,500);assert(c.frames==52800);
    [c resume];feed(.5,24000);assert(c.segmentFrames==24000);
    assert([c finish:nil]);assert(c.frames==76800);
    assert(![NSFileManager.defaultManager fileExistsAtPath:[file URLByAppendingPathExtension:@"app"].path]);
    NSData *d=[NSData dataWithContentsOfURL:file];assert(d.length==44+76800*8);
    const float *f=(const float *)((const char *)d.bytes+44);
    for(int i=0;i<76800;i++)assert(f[2*i]==f[2*i+1] && f[2*i]==(i<4800?.125:i<52800?.25:.5));
    c.roomDB=6;
    NSURL *boost=[file URLByAppendingPathExtension:@"gain.wav"];
    assert([c startFile:boost source:@"meeting" error:nil]);
    feed(.25,48000);
    assert(fabs(c.appliedDB-6)<.05);
    c.autoLevel=YES;feed(.01,48000*4);
    assert(c.appliedDB>15 && c.appliedDB<=24);
    feed(.9,4800);assert([c finish:nil]);
    NSData *signal=[NSData dataWithContentsOfURL:boost];
    const float *samples=(const float *)((const char *)signal.bytes+44);
    assert(fabs(samples[47000*2]-.499)<.002);
    for(int i=0;i<244800;i++)assert(fabs(samples[i*2])<=.941);
    assert(!requestedStereo);
    c.stereoRoom=YES;
    NSURL *pair=[file URLByAppendingPathExtension:@"stereo.wav"];
    assert([c startFile:pair source:@"meeting" error:nil] && requestedStereo);
    NSMutableData *tones=[NSMutableData dataWithLength:48000*8];
    float *lr=tones.mutableBytes;
    for(int i=0;i<48000;i++){
        lr[2*i]=.25*sin(2*M_PI*440*i/48000.);
        lr[2*i+1]=.5*sin(2*M_PI*880*i/48000.);
    }
    dispatch_sync(packets,^{input.roomInput(tones,48000);});
    assert([c finish:nil] && c.frames==48000);
    NSData *wav=[NSData dataWithContentsOfURL:pair];
    assert(wav.length==44+tones.length && !memcmp((const char *)wav.bytes+44,lr,tones.length));
    puts("PASS stereo left and right preserved exactly at 48 kHz");
    puts("PASS gain and auto level");
    puts("PASS microphone-only capture, pre-roll, pause, resume, exact samples, no system source");
}}
