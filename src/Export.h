#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
BOOL GCReadAudioInfo(NSURL *url, double *rate, int64_t *frames, NSError **error);
// Selection is in seconds. The source is always kept, including on cancellation or export failure.
BOOL GCExportTake(NSURL *source, NSURL *destination, double inTime, double outTime,
                  NSString *format, NSInteger bitrate, NSProgress * _Nullable progress,
                  BOOL (^ _Nullable cancelled)(void), NSError **error);
NS_ASSUME_NONNULL_END
