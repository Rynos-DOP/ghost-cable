#import <Cocoa/Cocoa.h>
#import <AVFoundation/AVFoundation.h>
#include <assert.h>
#include "../src/Words.inc"
#include "../src/Stereo.inc"
int main(void){@autoreleasepool{
    float x[8192]={0};
    for(int i=0;i<4096;i++){
        x[2*i]=sinf(.033f*i)+sinf(.067f*i);
        x[2*i+1]=i<145?0:.24f*x[2*(i-145)];
    }
    GCWindow a=measurePair(x,4096,48000);
    assert(a.bleed==2 && a.lag==145 && fabsf(a.scale-.24f)<1e-4);
    for(int i=0;i<4096;i++)x[2*i+1]=.18f*sinf(.115f*i);
    assert(!measurePair(x,4096,48000).bleed);
    NSDictionary *l=@{@"speaker":@"voice1",@"start":@0,@"end":@205,@"text":@"yes"};
    NSMutableDictionary *r=[l mutableCopy];r[@"speaker"]=@"voice2";
    GCWindow w[]={a,a,a};NSData *stats=[NSData dataWithBytes:w length:sizeof(w)];
    assert(mergePair(@[l],@[r],stats).count==1);
    r[@"text"]=@"no";assert(mergePair(@[l],@[r],stats).count==2);
    for(int j=0;j<3;j++)w[j]=(GCWindow){.l=.1,.r=.08};
    r[@"text"]=@"yes";
    NSArray *both=mergePair(@[l],@[r],[NSData dataWithBytes:w length:sizeof(w)]);
    assert(both.count==2 && [both[0][@"overlap"] boolValue] && [both[1][@"check"] boolValue]);
    puts("PASS delayed bleed, distinct quiet speech, duplicate rejection, simultaneous replies");
}}
