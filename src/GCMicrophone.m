#import "GCMicrophone.h"
#import <CoreMedia/CoreMedia.h>
#import <stdatomic.h>
#import <mach/mach_time.h>

static NSError *micError(NSString *reason) {
    return [NSError errorWithDomain:@"GhostCable.Microphone" code:1
                           userInfo:@{NSLocalizedDescriptionKey:reason}];
}

@interface GCVoicePacket : NSObject
@property(nonatomic) double start,rate;
@property(nonatomic, strong) NSData *samples;
@end
@implementation GCVoicePacket
@end

@interface GCMicrophone () <AVCaptureAudioDataOutputSampleBufferDelegate>
@end

@implementation GCMicrophone {
    AVCaptureSession *_session;
    AVCaptureDevice *_device;
    dispatch_queue_t _queue;
    dispatch_semaphore_t _firstPacket;
    NSMutableArray<GCVoicePacket *> *_packets;
    _Atomic(uint64_t) _lastArrival;
    _Atomic(bool) _awaitingFirst;
    BOOL _running;
}

+ (NSArray<NSDictionary *> *)devices {
    AVCaptureDeviceDiscoverySession *discovery=[AVCaptureDeviceDiscoverySession
        discoverySessionWithDeviceTypes:@[AVCaptureDeviceTypeMicrophone, AVCaptureDeviceTypeExternal]
        mediaType:AVMediaTypeAudio position:AVCaptureDevicePositionUnspecified];
    NSMutableArray *items=[NSMutableArray array];
    for (AVCaptureDevice *device in discovery.devices)
        [items addObject:@{@"id":device.uniqueID,@"name":device.localizedName}];
    return items;
}

- (instancetype)initWithUID:(NSString *)uid queue:(dispatch_queue_t)queue error:(NSError **)error {
    return [self initWithUID:uid queue:queue stereo:NO error:error];
}
- (instancetype)initWithUID:(NSString *)uid queue:(dispatch_queue_t)queue stereo:(BOOL)stereo error:(NSError **)error {
    if (!(self=[super init])) return nil;
    _stereoInput=stereo;_queue=queue;
    _packets=[NSMutableArray array];
    _device=[AVCaptureDevice deviceWithUniqueID:uid];
    if (!_device) {
        if (error) *error=micError(@"The selected microphone is unavailable. Reconnect it or select it again.");
        return nil;
    }
    if(stereo){
        const AudioStreamBasicDescription *desc=CMAudioFormatDescriptionGetStreamBasicDescription(_device.activeFormat.formatDescription);
        if(!desc || desc->mChannelsPerFrame!=2){
            if(error)*error=micError(@"Stereo requires a two-channel microphone. Select Mono or connect a stereo receiver.");
            return nil;
        }
    }
    AVCaptureDeviceInput *input=[AVCaptureDeviceInput deviceInputWithDevice:_device error:error];
    if (!input) return nil;
    _session=[AVCaptureSession new];
    AVCaptureAudioDataOutput *output=[AVCaptureAudioDataOutput new];
    if (![_session canAddInput:input]) {
        if (error) *error=micError(@"macOS could not open this microphone.");
        return nil;
    }
    [_session addInput:input];
    if (![_session canAddOutput:output]) {
        if (error) *error=micError(@"macOS could not connect the microphone output.");
        return nil;
    }
    [_session addOutput:output];
    // AVFoundation decodes hardware PCM and resamples Bluetooth/HFP audio.
    // Pick a single known representation independently of playback's rate.
    output.audioSettings=@{AVFormatIDKey:@(kAudioFormatLinearPCM),AVSampleRateKey:@48000,
        AVNumberOfChannelsKey:@(stereo?2:1),AVLinearPCMBitDepthKey:@32,AVLinearPCMIsFloatKey:@YES,
        AVLinearPCMIsBigEndianKey:@NO,AVLinearPCMIsNonInterleaved:@NO};
    [output setSampleBufferDelegate:self queue:queue];
    return self;
}

- (BOOL)start:(NSError **)error {
    if (_running) return YES;
    dispatch_sync(_queue,^{ [self->_packets removeAllObjects]; });
    _firstPacket=dispatch_semaphore_create(0);
    atomic_store(&_awaitingFirst,true);
    [_session startRunning];
    _running=_session.running;
    if (_running && dispatch_semaphore_wait(_firstPacket,dispatch_time(DISPATCH_TIME_NOW,4*NSEC_PER_SEC))==0)
        return YES;
    [self stop];
    if (error) *error=micError(@"The selected microphone did not deliver audio. Check Microphone permission and reconnect the device.");
    return NO;
}

- (void)stop {
    if (_running) [_session stopRunning];
    _running=NO;
}

- (NSError *)error {
    if (!_running) return nil;
    if (!_device.connected || !_session.running)
        return micError(@"The microphone disconnected. Your captured audio is available to save.");
    uint64_t last=atomic_load(&_lastArrival);
    if (last && mach_absolute_time()-last>CMClockConvertHostTimeToSystemUnits(CMTimeMake(3,1)))
        return micError(@"The microphone stopped delivering audio. Your captured audio is available to save.");
    return nil;
}

- (void)captureOutput:(AVCaptureOutput *)output didOutputSampleBuffer:(CMSampleBufferRef)buffer
       fromConnection:(AVCaptureConnection *)connection {
    const AudioStreamBasicDescription *format=CMAudioFormatDescriptionGetStreamBasicDescription(CMSampleBufferGetFormatDescription(buffer));
    CMBlockBufferRef block=CMSampleBufferGetDataBuffer(buffer);
    CMClockRef clock=_session.synchronizationClock;
    if (!block || !clock || !format || format->mFormatID!=kAudioFormatLinearPCM ||
        !(format->mFormatFlags&kAudioFormatFlagIsFloat) || format->mChannelsPerFrame!=(_stereoInput?2:1) ||
        format->mBytesPerFrame!=(_stereoInput?8:4) || format->mSampleRate<=0) return;
    CMTime host=CMSyncConvertTime(CMSampleBufferGetPresentationTimeStamp(buffer),clock,CMClockGetHostTimeClock());
    size_t bytes=CMBlockBufferGetDataLength(block);
    if (!CMTIME_IS_NUMERIC(host) || !bytes || bytes%format->mBytesPerFrame) return;
    NSMutableData *samples=[NSMutableData dataWithLength:bytes];
    if (CMBlockBufferCopyDataBytes(block,0,bytes,samples.mutableBytes)!=noErr) return;
    [self appendSamples:samples start:CMTimeGetSeconds(host) rate:format->mSampleRate];
    atomic_store(&_lastArrival,mach_absolute_time());
    if (atomic_exchange(&_awaitingFirst,false)) dispatch_semaphore_signal(_firstPacket);
}

// Packet timestamps are converted to the host clock on every delivery, so
// independent USB/Bluetooth clocks cannot accumulate an unbounded offset.
- (void)appendSamples:(NSData *)samples start:(double)start rate:(double)rate {
    if (_roomInput){ _roomInput(samples,rate);return; }
    GCVoicePacket *packet=[GCVoicePacket new];
    packet.samples=samples;packet.start=start;packet.rate=rate;
    if (!_packets) _packets=[NSMutableArray array];
    while (_packets.count && _packets.firstObject.start<start-3) [_packets removeObjectAtIndex:0];
    [_packets addObject:packet];
}

- (void)mixStereo:(float *)samples times:(const double *)times count:(size_t)count {
    NSUInteger index=0;
    GCVoicePacket *packet=_packets.firstObject;
    const float *voiceSamples=packet.samples.bytes;
    NSUInteger frames=packet.samples.length/sizeof(float);
    double start=packet.start,rate=packet.rate;
    double next=_packets.count>1 ? _packets[1].start : INFINITY;
    for (size_t i=0;i<count;i++) {
        double time=times[i];
        // Times have travelled through two clock/time representations. A
        // nanosecond guard keeps exact block boundaries on the right sample.
        while (time+1e-9>=next && index+1<_packets.count) {
            packet=_packets[++index];
            voiceSamples=packet.samples.bytes;
            frames=packet.samples.length/sizeof(float);
            start=packet.start;rate=packet.rate;
            next=index+1<_packets.count ? _packets[index+1].start : INFINITY;
        }
        float voice=0;
        double pos=(time-start+1e-9)*rate;
        if (pos>=0 && pos<frames) {
            NSUInteger j=(NSUInteger)pos;
            voice=voiceSamples[j]+(voiceSamples[MIN(j+1,frames-1)]-voiceSamples[j])*(float)(pos-j);
        }
        samples[2*i]=0.5f*(samples[2*i]+voice);
        samples[2*i+1]=0.5f*(samples[2*i+1]+voice);
    }
    if (index) [_packets removeObjectsInRange:NSMakeRange(0,index)];
}
@end
