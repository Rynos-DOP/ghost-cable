#import <Cocoa/Cocoa.h>
#import <AVFoundation/AVFoundation.h>

@interface GCLibrary : NSObject
- (NSArray *)availableEngines;
@property(nonatomic,copy) void (^changed)(void);
@property(nonatomic,readonly) BOOL busy;
@property(nonatomic,readonly) BOOL playing;
@property(nonatomic,readonly) NSDictionary *status;
@property(nonatomic,readonly) NSArray *items;
@property(nonatomic,readonly) NSString *policy;
@property(nonatomic,readonly) NSString *language;
@property(nonatomic,readonly) NSString *model;
- (instancetype)initWithFolder:(NSURL *)directory;
- (void)stop;
- (void)setMonitorDB:(float)db;
- (BOOL)handle:(NSDictionary *)message window:(NSWindow *)window;
- (BOOL)save:(NSURL *)url to:(NSURL *)dest title:(NSString *)title source:(NSString *)label
        from:(double)start end:(double)end format:(NSString *)format bitrate:(NSInteger)kbps layout:(NSString *)layout
        completion:(void (^)(BOOL,NSString *))completion;
@end
