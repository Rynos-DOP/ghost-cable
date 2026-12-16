// Reuse the release's actual recorder and substitute only its microphone.
#define main fixture_main
#include <meeting.m>
#undef main
#import "Export.h"
#include <sys/resource.h>
static double seconds(void){return clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)*1e-9;}
static double cpu(void){return (double)clock()/CLOCKS_PER_SEC;}
static void logPhase(const char *phase,double wall,double work){
 struct rusage r;getrusage(RUSAGE_SELF,&r);
 printf("%s,%.6f,%.6f,%.2f\n",phase,seconds()-wall,cpu()-work,r.ru_maxrss/1048576.);
 fflush(stdout);
}
int main(int argc,char **argv){@autoreleasepool{
 assert(argc==3);
 int duration=atoi(argv[2]);assert(duration>0 && duration<=7200);
 NSURL *dir=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
 NSURL *wav=[dir URLByAppendingPathComponent:@"capture.wav"];
 GCCapture *c=[GCCapture new];c.microphoneUID=@"fixture";c.autoLevel=YES;
 NSMutableData *pcm=[NSMutableData dataWithLength:480*sizeof(float)];
 double wall=seconds(),work=cpu();
 assert([c startFile:wav source:@"meeting" error:nil]);
 for(int i=0;i<duration*100;i++){@autoreleasepool{
   float *p=pcm.mutableBytes;
   for(int j=0;j<480;j++){
     double t=(480*i+j)/48000.;
     p[j]=(.11+.08*sin(7*t))*(sin(2764.6*t)+.3*sin(4210*t));
   }
   dispatch_sync(packets,^{input.roomInput(pcm,48000);});
   if(i%10000==9999){[c pause];[c resume];}
 }}
 assert([c finish:nil]);assert(c.frames==(uint64_t)duration*48000);
 logPhase("capture",wall,work);
 if(duration>600)return 0;
 for(NSString *fmt in @[@"wav",@"mp3"]){
    wall=seconds();work=cpu();
    NSURL *out=[dir URLByAppendingPathComponent:[@"out." stringByAppendingString:fmt]];
    assert(GCExportTake(wav,out,0,duration,fmt,256,nil,nil,nil));
    logPhase(fmt.UTF8String,wall,work);
    double rate;int64_t frames;assert(GCReadAudioInfo(out,&rate,&frames,nil));
    assert(fabs(frames/rate-duration)<.1);
 }
 return 0;
}}
