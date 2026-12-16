#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
// This graph only drives the local output, never the saved samples.
static AVAudioUnitEQ *GCConnectMonitor(AVAudioEngine *engine,AVAudioPlayerNode *player,AVAudioFormat *format,float db){
    AVAudioUnitEQ *gain=[[AVAudioUnitEQ alloc] initWithNumberOfBands:1];
    gain.bands.firstObject.bypass=YES;
    gain.globalGain=db;
    AudioComponentDescription description={kAudioUnitType_Effect,kAudioUnitSubType_PeakLimiter,kAudioUnitManufacturer_Apple,0,0};
    AVAudioUnitEffect *limiter=[[AVAudioUnitEffect alloc] initWithAudioComponentDescription:description];
    [engine attachNode:player];[engine attachNode:gain];[engine attachNode:limiter];
    [engine connect:player to:gain format:format];
    [engine connect:gain to:limiter format:format];
    [engine connect:limiter to:engine.mainMixerNode format:format];
    return gain;
}
