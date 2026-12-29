#import <AVFoundation/AVFoundation.h>

// The delegate and mixer share the recorder's serial writer queue. Device
// selection and session start/stop run on the main thread.
@interface GCMicrophone : NSObject
@property(nonatomic,readonly) BOOL stereoInput;
+ (NSArray<NSDictionary *> *)devices;
- (instancetype)initWithUID:(NSString *)uid queue:(dispatch_queue_t)queue stereo:(BOOL)stereo error:(NSError **)error;
- (instancetype)initWithUID:(NSString *)uid queue:(dispatch_queue_t)queue error:(NSError **)error;
- (BOOL)start:(NSError **)error;
- (void)stop;
- (NSError *)error;
- (void)mixStereo:(float *)samples times:(const double *)times count:(size_t)count;
@property(nonatomic,copy) void (^roomInput)(NSData *,double);
@end
