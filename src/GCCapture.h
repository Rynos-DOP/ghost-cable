#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Control methods run on the main thread. Samples are delivered and persisted off it.
@interface GCCapture : NSObject
+ (NSArray<NSDictionary *> *)sources;
+ (NSArray<NSDictionary *> *)microphones;
@property(nonatomic, copy) NSString *microphoneUID;
@property(atomic) float roomDB;
@property(atomic) BOOL stereoRoom;
@property(atomic) BOOL autoLevel;
@property(atomic) float appliedDB;
- (BOOL)armSource:(NSString *)sourceID error:(NSError **)error;
- (void)disarm;
- (BOOL)startFile:(NSURL *)url source:(NSString *)sourceID error:(NSError **)error;
- (void)pause;
- (void)resume;
- (BOOL)finish:(NSError **)error;
@property(nonatomic, readonly) uint64_t frames, segmentFrames;
@property(nonatomic, readonly) double sampleRate, leftLevel, rightLevel;
@property(nonatomic, readonly) BOOL hasSignal;
@property(nonatomic, readonly, nullable) NSError *error;
// Envelope values are unscaled absolute sample peaks, in chronological order.
// start/end are seconds on the recorded timeline, excluding pauses.
- (NSDictionary *)waveform;
+ (nullable NSDictionary *)overviewAtURL:(NSURL *)url error:(NSError **)error;
+ (BOOL)recoverWAVAtURL:(NSURL *)url error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
