#define GHOST_CABLE_TESTING 1
#define main production_main
#import "../src/main.m"
#undef main
@interface TestHost:Recorder
@end
@implementation TestHost
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    [super applicationDidFinishLaunching:n];
    [self performSelector:@selector(checkUI) withObject:nil afterDelay:2];
    [self performSelector:@selector(timeout) withObject:nil afterDelay:200];
}
- (void)timeout {NSLog(@"FAIL timeout %@",library.status);exit(1);}
- (void)snap:(NSString *)file then:(void (^)(void))next {
    [web takeSnapshotWithConfiguration:nil completionHandler:^(NSImage *im,NSError *err){
        assert(im);
        NSBitmapImageRep *bmp=[NSBitmapImageRep imageRepWithData:im.TIFFRepresentation];
        [[bmp representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[self->store.path stringByAppendingPathComponent:file] atomically:YES];next();
    }];
}
- (void)js:(NSString *)s next:(SEL)next {
 [web evaluateJavaScript:s completionHandler:^(id x,NSError *e){
 NSLog(@"JS %@ %@",x,e);assert(!e && [x boolValue]);[self performSelector:next withObject:nil afterDelay:0.55];}];
}
- (void)checkUI{
 assert(uiReady);
 [self js:@"meetingTab.click();micDB.value=6;micDB.oninput({target:micDB});true" next:@selector(room)];
}
- (void)room{
 [self snap:@"room.png" then:^{
 [self js:@"state.sourceID==='meeting' && state.remaining>0 && state.micDB===6" next:@selector(run)];
 }];
}
- (void)run{
 [library handle:@{@"action":@"lib.settings",@"engine":@"Whisper",@"roomAuto":@YES,@"roomCount":@2,@"language":@"auto"} window:window];
 NSURL *src=[NSURL fileURLWithPath:@(getenv("QA_INPUT"))];
 [library save:src to:[store URLByAppendingPathComponent:@"room.wav"] title:@"Test meeting" source:@"Meeting" from:0 end:47.8 format:@"wav" bitrate:320 layout:@"mixed" completion:^(BOOL ok,NSString *msg){
 NSLog(@"export %@",msg);assert(ok);[self performSelector:@selector(done) withObject:nil afterDelay:.6];}];
}
- (void)done{
 if(library.busy){[self performSelector:@selector(done) withObject:nil afterDelay:.6];return;}
 NSLog(@"%@ %@",library.status,library.items.firstObject[@"engine"]);assert([library.items.firstObject[@"lines"] count]>0);
 [self js:@"libTab.click();openText.click();true" next:@selector(review)];
}
- (void)review{
 [self js:@"editView.click();document.querySelectorAll('.sample').length>=2" next:@selector(screenshot)];
}
- (void)screenshot{
 [self snap:@"review.png" then:^{
 [self js:@"let s=document.querySelector('.voiceLabel');s.value='video';s.onchange();true" next:@selector(video)];}];
}
- (void)video{
 assert([library.items.firstObject[@"lines"][0][@"speaker"] isEqual:@"video"]);
 NSString *item=library.items.firstObject[@"id"];
 [library handle:@{@"action":@"lib.detect",@"count":@1,@"id":item} window:window];
 assert([library.items.firstObject[@"requested"] intValue]==1);
 assert([library.items.firstObject[@"lines"][0][@"speaker"] isEqual:@"video"]);
 [library handle:@{@"action":@"lib.undoLabels",@"id":item} window:window];
 assert([library.items.firstObject[@"requested"] intValue]==2);
 GCLibrary *reload=[[GCLibrary alloc] initWithFolder:[store URLByAppendingPathComponent:@"Library"]];
 assert([reload.items.firstObject[@"id"] isEqual:item]);
 assert([reload.items.firstObject[@"lines"] isEqual:library.items.firstObject[@"lines"]]);
 [library handle:@{@"action":@"lib.read",@"id":item} window:window];
 [self performSelector:@selector(waitForReading) withObject:nil afterDelay:.3];
}
- (void)waitForReading{
 if(![library.items.firstObject[@"conversation"] count]){
    [self performSelector:_cmd withObject:nil afterDelay:.2];return;
 }
 NSLog(@"PASS reload, room, transcription, review, video and conversation");[NSApp terminate:nil];
}
@end
int main(void){@autoreleasepool{
    assert(getenv("GHOST_CABLE_TEST_STORE") && [NSBundle.mainBundle.bundleIdentifier hasSuffix:@"bridge-test"]);
    [NSApplication sharedApplication];NSApp.activationPolicy=NSApplicationActivationPolicyRegular;
    __attribute__((objc_precise_lifetime)) TestHost *d=[TestHost new];NSApp.delegate=d;[NSApp run];return 0;
}}
