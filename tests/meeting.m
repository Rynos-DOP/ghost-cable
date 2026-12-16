// A packet fixture substitutes only the device. The recorder and writer are real.
#import "../src/GCCapture.m"
#include <assert.h>
static dispatch_queue_t packets;
static __weak GCMicrophone *input;
@implementation GCMicrophone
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
    assert(c.appliedDB>15 && c.appliedDB<=18);
    feed(.9,4800);assert([c finish:nil]);
    NSData *signal=[NSData dataWithContentsOfURL:boost];
    const float *samples=(const float *)((const char *)signal.bytes+44);
    assert(fabs(samples[47000*2]-.499)<.002);
    for(int i=0;i<244800;i++)assert(fabs(samples[i*2])<=.941);
    puts("PASS gain and auto level");
    puts("PASS microphone-only capture, pre-roll, pause, resume, exact samples, no system source");
}}
