#import <Sparkle/Sparkle.h>
#import <Cocoa/Cocoa.h>
#import <AVFoundation/AVFoundation.h>
#import <WebKit/WebKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <sys/file.h>
#import <fcntl.h>
#import <unistd.h>
#import "GCCapture.h"
#import "Export.h"
#import "Library.h"
#import "Monitor.h"
#include "Live.inc"

static BOOL oneOf(NSString *value, NSArray<NSString *> *options) { return [options containsObject:value]; }
static NSString *defaultName(void) {
    NSDateFormatter *date=[NSDateFormatter new]; date.dateFormat=@"yyyy-MM-dd HH.mm.ss";
    return [@"Ghost Cable " stringByAppendingString:[date stringFromDate:NSDate.date]];
}
static BOOL validNumber(id obj) { return [obj isKindOfClass:NSNumber.class] && isfinite([obj doubleValue]); }
static NSString *stem(NSString *name) {
    return oneOf(name.pathExtension.lowercaseString,@[@"mp3",@"wav"])?name.stringByDeletingPathExtension:name;
}

@interface Recorder : NSObject <NSApplicationDelegate,NSWindowDelegate,WKScriptMessageHandler,WKNavigationDelegate,SPUUpdaterDelegate> {
    SPUStandardUpdaterController *updates;
    NSURLSessionDataTask *activityTask;
    double lastAttempt;
    NSWindow *window;
    WKWebView *web;
    NSURL *indexURL,*store,*draft,*metadata;
    int lockFD;
    BOOL locked,uiReady,evalBusy,pendingPush,needsWave,saved,shuttingDown,openingTrim;
    NSTimer *timer;
    GCCapture *capture;
    NSString *mode,*notice,*sourceID,*format,*name;
    NSArray *sources,*microphones;
    NSTimeInterval diskChecked;
    double availableBytes;
    BOOL requestingMicrophone;
    NSInteger bitrate;
    double rate,total,segment,inTime,outTime;
    NSDictionary *overview;
    NSUInteger takeGeneration,playGeneration;
    AVAudioEngine *engine;
    AVAudioUnitEQ *trimGain;
    BOOL captionBusy,liveEnabled,liveAvailable;
    uint64_t captionEnd;
    BOOL warmCaptions,loadingCaptions;
    NSUInteger liveGeneration;
    NSString *caption;
    AVAudioPlayerNode *player;
    AVAudioFile *playFile;
    double playFrom;
    NSSavePanel *panel;
    NSString *exportLayout;
    NSPopUpButton *formatPopup,*bitratePopup;
    NSTextField *bitrateLabel;
    GCLibrary *library;
    BOOL libraryDirty;
    NSUserDefaults *prefs;
    NSError *startupError;
}
@end

@implementation Recorder
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    prefs=NSUserDefaults.standardUserDefaults;
    [prefs registerDefaults:@{@"format":@"wav",@"bitrate":@320,@"source":@"system"}];
    format=[[prefs stringForKey:@"format"] isEqualToString:@"mp3"]?@"mp3":@"wav";
    bitrate=[prefs integerForKey:@"bitrate"]; if(![@[@192,@256,@320] containsObject:@(bitrate)])bitrate=320;
    sourceID=[prefs stringForKey:@"source"]?:@"system"; mode=@"ready"; notice=@""; name=defaultName(); rate=48000;
    capture=[GCCapture new];
    capture.roomDB=[prefs floatForKey:@"roomDB"];
    capture.autoLevel=[prefs boolForKey:@"autoLevel"];
    capture.microphoneUID=[prefs stringForKey:@"microphoneUID"]?:@"";
    NSURL *base=[[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask] firstObject];
    store=[base URLByAppendingPathComponent:@"Ghost Cable/Takes" isDirectory:YES];
#ifdef GHOST_CABLE_TESTING
    NSString *isolated=NSProcessInfo.processInfo.environment[@"GHOST_CABLE_TEST_STORE"];
    if (isolated.isAbsolutePath) store=[NSURL fileURLWithPath:isolated isDirectory:YES];
#endif
    NSError *err=nil;
    if (![NSFileManager.defaultManager createDirectoryAtURL:store withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:&err]) { [self fatal:err.localizedDescription]; return; }
    lockFD=open([[store URLByAppendingPathComponent:@".lock"] fileSystemRepresentation],O_CREAT|O_RDWR,0600);
    if (lockFD<0 || flock(lockFD,LOCK_EX|LOCK_NB)!=0) {
        if(lockFD>=0)close(lockFD);
        [self fatal:@"Another copy of Ghost Cable is using this take folder. Quit that copy before opening this one."]; return;
    }
    locked=YES;
    draft=[store URLByAppendingPathComponent:@"take.wav"];
    metadata=[store URLByAppendingPathComponent:@"take.plist"];
    NSBundle *bundle=NSBundle.mainBundle;
    indexURL=[bundle URLForResource:@"index" withExtension:@"html" subdirectory:@"ui"];
    if(!indexURL){[self fatal:@"Missing interface."];return;}
    library=[[GCLibrary alloc] initWithFolder:[store URLByAppendingPathComponent:@"Library"]];
    liveAvailable=[[library availableEngines] containsObject:@"Parakeet"];
    liveEnabled=liveAvailable && (![prefs objectForKey:@"liveEnabled"] || [prefs boolForKey:@"liveEnabled"]);
    __weak Recorder *weakSelf=self;
    library.changed=^{[weakSelf libraryUpdate];};
    [self loadSources];
    [self restoreTake];
    [self installMenus];
    WKWebViewConfiguration *config=[WKWebViewConfiguration new];
    config.websiteDataStore=WKWebsiteDataStore.nonPersistentDataStore;
    [config.userContentController addScriptMessageHandler:self name:@"ghost"];
    web=[[WKWebView alloc] initWithFrame:NSZeroRect configuration:config];
    web.navigationDelegate=self;
    window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1080,736)
                   styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskResizable
                     backing:NSBackingStoreBuffered defer:NO];
    window.title=@"Ghost Cable";window.releasedWhenClosed=NO;window.delegate=self;
    window.contentMinSize=NSMakeSize(810,620);
    window.contentView=web;
    [window center]; [window makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES];
    [self loadUI];
    timer=[NSTimer scheduledTimerWithTimeInterval:0.095 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
}
- (void)fatal:(NSString *)message {
    NSAlert *a=[NSAlert new];a.messageText=@"Ghost Cable could not open";a.informativeText=message;
    [a runModal]; [NSApp terminate:nil];
}
#include "Distribution.inc"
- (void)installMenus {
    NSMenu *bar=[NSMenu new];NSMenuItem *app=[NSMenuItem new];[bar addItem:app];app.submenu=[NSMenu new];
    [app.submenu addItemWithTitle:@"About Ghost Cable" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
#ifndef GHOST_CABLE_TESTING
    updates=[[SPUStandardUpdaterController alloc] initWithStartingUpdater:YES updaterDelegate:self userDriverDelegate:nil];
    [app.submenu addItemWithTitle:@"Check for Updates…" action:@selector(checkForUpdates:) keyEquivalent:@""].target=updates;
    NSMenuItem *automatic=[app.submenu addItemWithTitle:@"Check Automatically" action:@selector(toggleChecks:) keyEquivalent:@""];
    automatic.target=self;automatic.state=updates.updater.automaticallyChecksForUpdates?1:0;
    [app.submenu addItemWithTitle:@"Anonymous activity…" action:@selector(activityPreference:) keyEquivalent:@""].target=self;
    if(![prefs objectForKey:@"activityOptIn"])dispatch_async(dispatch_get_main_queue(),^{[self activityPreference:nil];});
#endif
    [app.submenu addItem:NSMenuItem.separatorItem];
    [app.submenu addItemWithTitle:@"Quit Ghost Cable" action:@selector(terminate:) keyEquivalent:@"q"];
    NSMenuItem *edit=[NSMenuItem new];edit.title=@"Edit";edit.submenu=[[NSMenu alloc] initWithTitle:@"Edit"];[bar addItem:edit];
    [edit.submenu addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
    [edit.submenu addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [edit.submenu addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [edit.submenu addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    NSApp.mainMenu=bar;
}
- (void)loadUI {
    uiReady=NO; pendingPush=NO;evalBusy=NO;needsWave=YES;
    [web loadFileURL:indexURL allowingReadAccessToURL:indexURL.URLByDeletingLastPathComponent];
}
- (void)webView:(WKWebView *)view decidePolicyForNavigationAction:(WKNavigationAction *)action decisionHandler:(void (^)(WKNavigationActionPolicy))reply {
    BOOL allowed=action.targetFrame.isMainFrame && [action.request.URL.URLByStandardizingPath.path isEqual:indexURL.URLByStandardizingPath.path] && action.request.URL.isFileURL;
    reply(allowed?WKNavigationActionPolicyAllow:WKNavigationActionPolicyCancel);
}
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)view { if(!shuttingDown)[self loadUI]; }
- (void)loadSources {
    microphones=[GCCapture microphones];
    if([sourceID isEqual:@"meeting"] && !capture.microphoneUID.length){
        NSString *uid=[prefs stringForKey:@"roomMic"];
        if(![[microphones valueForKey:@"id"] containsObject:uid?:@""])uid=[AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeAudio].uniqueID;
        capture.microphoneUID=uid?:@"";
        if([mode isEqual:@"ready"])capture.stereoRoom=uid.length && [prefs boolForKey:[@"stereoMic." stringByAppendingString:uid]];
    }
    sources=[GCCapture sources]?:@[]; BOOL hasSystem=NO;
    for(NSDictionary *s in sources) if([s[@"id"] isEqual:@"system"])hasSystem=YES;
    if (!hasSystem) sources=[@[@{@"id":@"system",@"name":@"Mac output"}] arrayByAddingObjectsFromArray:sources];
}
- (BOOL)sourceValid { if([sourceID isEqual:@"meeting"])return [[microphones valueForKey:@"id"] containsObject:capture.microphoneUID]; for(NSDictionary *s in sources) if([s[@"id"] isEqual:sourceID])return YES;return NO; }
- (BOOL)capturing { return [mode isEqual:@"recording"] || [mode isEqual:@"paused"]; }
- (BOOL)takeAvailable { return oneOf(mode,@[@"stopped",@"trim"]); }
- (void)libraryUpdate {
    libraryDirty=YES;
    [self push];
}
- (void)push {
    if (!uiReady||shuttingDown) return;
    if (evalBusy){pendingPush=YES;return;}
    BOOL live=[self capturing];BOOL armed=[mode isEqual:@"armed"];
    if (live) {
        rate=capture.sampleRate>0?capture.sampleRate:rate;total=capture.frames/rate;segment=capture.segmentFrames/rate;
    }
    double pos=playFrom;
    if (player) {
        AVAudioTime *render=player.lastRenderTime;
        AVAudioTime *p=render?[player playerTimeForNodeTime:render]:nil;
        if(p && p.sampleRate>0) pos=MIN(outTime,playFrom+p.sampleTime/p.sampleRate);
    }
    NSMutableDictionary *s=[@{@"mode":mode,@"total":@(total),@"segment":@(segment),@"rate":@(rate),
       @"levelL":@((armed||[mode isEqual:@"recording"])?capture.leftLevel:0),@"levelR":@((armed||[mode isEqual:@"recording"])?capture.rightLevel:0),
       @"inTime":@(inTime),@"outTime":@(outTime),@"previewing":@(player!=nil),@"previewTime":@(pos),
       @"version":[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"]?:@"",
       @"build":[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"]?:@"",
       @"format":format,@"bitrate":@(bitrate),@"sourceID":sourceID,@"sources":sources,@"microphones":microphones,@"microphoneUID":capture.microphoneUID,@"sourceValid":@([self sourceValid]),
       @"choosingLocation":@(panel!=nil),@"preRoll":@(armed),@"notice":notice?:@"",@"filename":[stem(name) stringByAppendingPathExtension:format],@"saved":@(saved)
       } mutableCopy];
    BOOL room=[sourceID isEqual:@"meeting"];
    [s addEntriesFromDictionary:@{@"stereoRoom":@(room && capture.stereoRoom),@"micDB":@(capture.roomDB),@"autoLevel":@(capture.autoLevel),
      @"appliedDB":@(capture.appliedDB),@"monitorDB":@([prefs floatForKey:@"monitorDB"]),
      @"loadingCaptions":@(loadingCaptions),@"liveAvailable":@(liveAvailable),@"liveEnabled":@(liveEnabled),@"caption":caption?:@""}];
    NSTimeInterval now=NSDate.timeIntervalSinceReferenceDate;
    if(now-diskChecked>3){
        diskChecked=now;
        NSNumber *free=[NSFileManager.defaultManager attributesOfFileSystemForPath:store.path error:nil][NSFileSystemFreeSize];
        availableBytes=free?free.doubleValue:-1;
    }
    double hz=room?48000:MAX(1,armed?capture.sampleRate:rate);
    double used=live?total:0, tracks=(!room && capture.microphoneUID.length)?2:1;
    // Allow for recovery, a non-cloned library copy, and export staging.
    double budget=(availableBytes-1073741824.)/(8*hz);
    double disk=(budget-used*(tracks+2))/(2*tracks+2);
    double wav=floor((UINT32_MAX-36.)/8)/hz-used;
    s[@"remaining"]=@(availableBytes<0?-1:floor(MAX(0,MIN(wav,disk))));
    s[@"limitReason"]=disk<wav?@"disk":@"WAV";
    s[@"libraryStatus"]=library.status;
    if(libraryDirty){
        s[@"records"]=library.items;
        s[@"engine"]=[prefs stringForKey:@"engine"]?:@"Whisper";
        s[@"roomAuto"]=@([prefs boolForKey:@"roomAuto"]);
        s[@"roomCount"]=@([prefs integerForKey:@"roomCount"]);
        s[@"sortformer"]=@([prefs boolForKey:@"sortformer"]);s[@"engines"]=[library availableEngines];
        s[@"callers"]=@([prefs integerForKey:@"callers"]);s[@"voices"]=[NSUserDefaults.standardUserDefaults objectForKey:@"voiceCount"]?:@2;s[@"policy"]=library.policy;s[@"language"]=library.language;s[@"model"]=library.model;
        libraryDirty=NO;
    }
    if (live || armed) { NSDictionary *w=[capture waveform]; if (w) s[@"wave"]=w; }
    else if (needsWave) s[@"wave"]=overview?:@{@"start":@0,@"end":@0,@"left":@[],@"right":@[]};
    needsWave=NO;evalBusy=YES;
    [web callAsyncJavaScript:@"if (window.ghostUpdate) window.ghostUpdate(state)" arguments:@{@"state":s} inFrame:nil
             inContentWorld:WKContentWorld.pageWorld completionHandler:^(id unused,NSError *err){
        self->evalBusy=NO; if(self->pendingPush) {self->pendingPush=NO;[self push];}
    }];
}
- (void)resetCaption {liveGeneration++;caption=nil;captionEnd=0;}
- (void)tick:(NSTimer *)unused {
    BOOL warm=liveEnabled && [sourceID isEqual:@"meeting"] && oneOf(mode,@[@"ready",@"armed",@"recording",@"paused"]);
    if(warm!=warmCaptions){
        warmCaptions=warm;
        loadingCaptions=warm;
        dispatch_async(captionQueue(),^{
            if(warm)prepareCaptions();else closeCaptions();
            dispatch_async(dispatch_get_main_queue(),^{
                if(self->shuttingDown || self->warmCaptions!=warm)return;
                self->loadingCaptions=NO;[self push];
            });
        });
    }
    if(liveEnabled && !captionBusy && [mode isEqual:@"recording"] && [sourceID isEqual:@"meeting"] && capture.frames>=captionEnd+48000){
        uint64_t end=capture.frames,start=end>6*48000?end-6*48000:0;
        captionEnd=end;captionBusy=YES;
        NSUInteger gen=liveGeneration;NSURL *input=draft;
        dispatch_async(captionQueue(),^{@autoreleasepool{
            NSString *text=roomCaption(input,start,end);
            dispatch_async(dispatch_get_main_queue(),^{
                self->captionBusy=NO;
                if(gen!=self->liveGeneration || self->shuttingDown || ![self capturing])return;
                if(!text)self->liveEnabled=NO;
                self->caption=text?:@"Preview unavailable. Recording continues.";
                [self push];
            });
        }});
    }
    if ([self capturing] && capture.error) {
        NSString *message=capture.error.localizedDescription;[self finishTake:NO];notice=message;[self push];return;
    }
    if ([mode isEqual:@"armed"] && capture.error) {
        NSString *message=capture.error.localizedDescription;[capture disarm];mode=@"ready";notice=message;[self push];return;
    }
    if ([self capturing]||[mode isEqual:@"armed"]||player||library.playing||NSDate.timeIntervalSinceReferenceDate-diskChecked>3) [self push];
}
- (void)persist {
    if(!locked || ![NSFileManager.defaultManager fileExistsAtPath:draft.path])return;
    [@{@"name":name,@"segment":@(segment),@"in":@(inTime),@"out":@(outTime),@"saved":@(saved),@"source":sourceID,@"stereoRoom":@(capture.stereoRoom)}
        writeToURL:metadata atomically:YES];
}
- (void)restoreTake {
    if (![NSFileManager.defaultManager fileExistsAtPath:draft.path]) return;
    NSError *err=nil;double sr=0;int64_t frames=0;
    if (![GCCapture recoverWAVAtURL:draft error:&err] || !GCReadAudioInfo(draft,&sr,&frames,&err) || !frames) {
        // Keep unrecognized or damaged bytes for manual recovery; a new take gets a clean path.
        NSURL *quarantine=[store URLByAppendingPathComponent:[NSString stringWithFormat:@"Interrupted %@.wav",NSUUID.UUID.UUIDString]];
        if (![NSFileManager.defaultManager moveItemAtURL:draft toURL:quarantine error:&err])
            startupError=err;
        notice=[NSString stringWithFormat:@"An interrupted take could not be opened. Check %@.",store.path];
        return;
    }
    NSDictionary *m=[NSDictionary dictionaryWithContentsOfURL:metadata];
    if([m[@"source"] isEqual:@"meeting"]){sourceID=@"meeting";capture.stereoRoom=[m[@"stereoRoom"] boolValue];capture.microphoneUID=[prefs stringForKey:@"roomMic"]?:@"";}
    rate=sr;total=frames/sr;segment=MIN(total,MAX(0,[m[@"segment"] doubleValue]));
    inTime=MAX(0,MIN(total,[m[@"in"] doubleValue]));outTime=MIN(total,[m[@"out"] doubleValue]);
    if(outTime<=inTime){inTime=0;outTime=total;}
    saved=[m[@"saved"] boolValue]; NSString *oldName=m[@"name"];if(oldName.length)name=oldName;
    mode=@"stopped";notice=saved?@"Previous take ready.":@"Recovered your unfinished take.";
    [self loadOverview];
}
- (void)loadOverview {
    NSUInteger generation=++takeGeneration;NSURL *audio=draft;needsWave=YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        NSError *err=nil;NSDictionary *w=[GCCapture overviewAtURL:audio error:&err];
        dispatch_async(dispatch_get_main_queue(),^{
            if(generation!=self->takeGeneration || self->shuttingDown)return;
            self->overview=w;self->needsWave=YES;
            if(!w && err)self->notice=err.localizedDescription;
            [self push];
        });
    });
}
- (BOOL)microphoneReadyForArm:(BOOL)arming {
    if (!capture.microphoneUID.length) return YES;
    AVAuthorizationStatus status=[AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
    if (status==AVAuthorizationStatusAuthorized) return YES;
    if (status==AVAuthorizationStatusNotDetermined && !requestingMicrophone) {
        requestingMicrophone=YES;
        NSString *requested=capture.microphoneUID;
        [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL allowed){
            dispatch_async(dispatch_get_main_queue(),^{
                self->requestingMicrophone=NO;
                if (self->shuttingDown || ![self->capture.microphoneUID isEqual:requested]) return;
                if (!allowed) { self->notice=@"Allow Ghost Cable in Privacy & Security → Microphone."; [self push]; }
                else if (arming) [self configureArm:YES];
                else [self startRecording];
            });
        }];
    } else if (!requestingMicrophone) {
        notice=@"Allow Ghost Cable in Privacy & Security → Microphone, or set Microphone to Off.";
        [self push];
    }
    return NO;
}
- (void)startRecording {
    if ([mode isEqual:@"paused"]) {[capture resume];mode=@"recording";notice=@"";[self push];return;}
    if (!oneOf(mode,@[@"armed",@"ready"]))return;
    if(startupError){notice=startupError.localizedDescription;[self push];return;}
    [self loadSources];if(![self sourceValid]){notice=[sourceID isEqual:@"meeting"]?@"Choose a connected microphone.":@"Choose an app that is currently running, or select Mac output.";[self push];return;}
    NSError *err=nil;
    if ([NSFileManager.defaultManager fileExistsAtPath:draft.path]) {notice=@"An existing take must be saved or discarded first.";[self push];return;}
    if(![self microphoneReadyForArm:NO])return;
    [NSFileManager.defaultManager removeItemAtURL:[draft URLByAppendingPathExtension:@"app"] error:nil];
    if(![capture startFile:draft source:sourceID error:&err]) {
        [capture disarm];mode=@"ready";notice=err.localizedDescription?:@"Could not start recording.";
        // A setup error may leave an empty provisional header.
        NSDictionary *attrs=[NSFileManager.defaultManager attributesOfItemAtPath:draft.path error:nil];
        if(attrs && [attrs[NSFileSize] unsignedLongLongValue]<=44)[NSFileManager.defaultManager removeItemAtURL:draft error:nil];
        [self push];return;
    }
    [self noteActivity];[self resetCaption];name=defaultName();saved=NO;overview=nil;notice=@"";mode=@"recording";rate=capture.sampleRate;
    total=segment=inTime=outTime=0;[self persist];[self push];
}
- (void)finishTake:(BOOL)showSheet {
    if (![self capturing])return;
    rate=capture.sampleRate>0?capture.sampleRate:rate;
    NSError *err=nil;BOOL ok=[capture finish:&err];
    segment=capture.segmentFrames/rate;
    double actual=rate;int64_t frames=0;
    BOOL readable=GCReadAudioInfo(draft,&actual,&frames,nil);
    if(readable && actual>0)rate=actual;
    total=readable?frames/rate:capture.frames/rate;
    segment=MIN(total,segment);inTime=0;outTime=total;
    if(total<=0 && readable) {
        [NSFileManager.defaultManager removeItemAtURL:draft error:nil];[NSFileManager.defaultManager removeItemAtURL:metadata error:nil];
        mode=@"ready";notice=err.localizedDescription?:@"No audio frames arrived. Check system audio recording access in Privacy & Security.";
        [self push];return;
    }
    mode=@"stopped";notice=!ok?err.localizedDescription:(!capture.hasSignal?@"This take contains silence. Check the source and system audio permission.":@"");
    [self persist];[self loadOverview];[self push];
    if(showSheet && total>0 && !shuttingDown)[self showSave];
}
- (void)discardTake {
    if (![self takeAvailable])return;
    if(!saved) {
        NSAlert *a=[NSAlert new];a.messageText=@"Discard this unsaved take?";a.informativeText=@"Starting a new take will remove this recording.";
        [a addButtonWithTitle:@"Keep take"];[a addButtonWithTitle:@"Discard and start new"];
        if([a runModal]!=NSAlertSecondButtonReturn)return;
    }
    [self stopPlayback];NSError *err=nil;
    if([NSFileManager.defaultManager fileExistsAtPath:draft.path] && ![NSFileManager.defaultManager removeItemAtURL:draft error:&err]){notice=err.localizedDescription;[self push];return;}
    [NSFileManager.defaultManager removeItemAtURL:[draft URLByAppendingPathExtension:@"app"] error:nil];
    [NSFileManager.defaultManager removeItemAtURL:metadata error:nil];++takeGeneration;
    overview=nil;needsWave=YES;mode=@"ready";total=segment=inTime=outTime=0;notice=@"";saved=NO;[self resetCaption];name=defaultName();[self push];
}
- (void)configureArm:(BOOL)enabled {
    if(!oneOf(mode,@[@"ready",@"armed"]))return;
    if(!enabled) { [capture disarm];mode=@"ready";notice=@"";needsWave=YES;[self push];return; }
    if(![self sourceValid]){notice=@"Choose an available audio source first.";[self push];return;}
    NSError *err=nil;
    [library stop];
    if(![self microphoneReadyForArm:YES])return;
    if ([capture armSource:sourceID error:&err]) {mode=@"armed";notice=@"Five-second pre-roll armed.";}
    else {mode=@"ready";notice=err.localizedDescription?:@"Could not arm pre-roll.";}
    [self push];
}
- (void)userContentController:(WKUserContentController *)controller didReceiveScriptMessage:(WKScriptMessage *)m {
    if(m.webView!=web || !m.frameInfo.isMainFrame || ![m.frameInfo.request.URL.URLByStandardizingPath.path isEqual:indexURL.URLByStandardizingPath.path] || ![m.body isKindOfClass:NSDictionary.class])return;
    NSDictionary *msg=m.body;NSString *a=msg[@"action"];
    if(![a isKindOfClass:NSString.class])return;
    if([a isEqual:@"ready"]){uiReady=YES;needsWave=YES;libraryDirty=YES;[self push];return;}
    if (!uiReady || shuttingDown)return;
    if([@[@"record",@"lib.play",@"lib.transcribe",@"lib.import",@"lib.detect",@"lib.retry",@"save"] containsObject:a])[self noteActivity];
    if([a isEqual:@"levels"]){
        if(msg[@"micDB"]){capture.roomDB=MAX(-12,MIN(18,[msg[@"micDB"] floatValue]));[prefs setFloat:capture.roomDB forKey:@"roomDB"];}
        if(msg[@"autoLevel"]){capture.autoLevel=[msg[@"autoLevel"] boolValue];[prefs setBool:capture.autoLevel forKey:@"autoLevel"];}
        if(msg[@"monitorDB"]){
            float db=MAX(-30,MIN(18,[msg[@"monitorDB"] floatValue]));
            [prefs setFloat:db forKey:@"monitorDB"];[library setMonitorDB:db];trimGain.globalGain=db;
        }
        if(msg[@"liveEnabled"]){[self resetCaption];liveEnabled=liveAvailable && [msg[@"liveEnabled"] boolValue];[prefs setBool:liveEnabled forKey:@"liveEnabled"];}
        [self push];return;
    }
    if([a isEqual:@"lib.play"]){
        if([self capturing] || [mode isEqual:@"armed"])return;
        [self stopPlayback];
    }
    if([library handle:msg window:window])return;
    if([a isEqual:@"record"]){[library stop];[self startRecording];return;}
    if([a isEqual:@"pause"] && [mode isEqual:@"recording"]){[capture pause];mode=@"paused";notice=@"";[self push];return;}
    if([a isEqual:@"stop"]){[self finishTake:YES];return;}
    if([a isEqual:@"newTake"]){[self discardTake];return;}
    if([a isEqual:@"sources"]){[self loadSources];[self push];return;}
    if([a isEqual:@"stereoRoom"] && [sourceID isEqual:@"meeting"] && [mode isEqual:@"ready"]){
        capture.stereoRoom=[msg[@"enabled"] boolValue];
        if(capture.microphoneUID.length)[prefs setBool:capture.stereoRoom forKey:[@"stereoMic." stringByAppendingString:capture.microphoneUID]];
        notice=@"";[self push];return;
    }
    if([a isEqual:@"room"] && oneOf(mode,@[@"ready",@"armed"])){
        if([mode isEqual:@"armed"]){[capture disarm];mode=@"ready";}
        BOOL enter=[msg[@"enabled"] boolValue];
        sourceID=enter?@"meeting":([prefs stringForKey:@"source"]?:@"system");
        capture.microphoneUID=enter?@"":([prefs stringForKey:@"microphoneUID"]?:@"");
        rate=48000;notice=@"";needsWave=YES;[self loadSources];[self push];return;
    }
    if ([a isEqual:@"microphone"] && [mode isEqual:@"ready"] && [msg[@"uid"] isKindOfClass:NSString.class]) {
        NSString *uid=msg[@"uid"];
        if (uid.length && ![[microphones valueForKey:@"id"] containsObject:uid]) return;
        capture.microphoneUID=uid;
        if([sourceID isEqual:@"meeting"])capture.stereoRoom=[prefs boolForKey:[@"stereoMic." stringByAppendingString:uid]];
        [prefs setObject:uid forKey:([sourceID isEqual:@"meeting"]?@"roomMic":@"microphoneUID")];
        notice=@"";
        [self push];return;
    }
    if([a isEqual:@"source"] && oneOf(mode,@[@"ready",@"armed"]) && [msg[@"sourceID"] isKindOfClass:NSString.class]){
        [self loadSources];NSString *choice=msg[@"sourceID"];BOOL exists=NO;
        for (NSDictionary *item in sources) if([item[@"id"] isEqual:choice])exists=YES;
        if(!exists)return;
        BOOL wasArmed=[mode isEqual:@"armed"];if(wasArmed){[capture disarm];mode=@"ready";}
        sourceID=choice;[prefs setObject:choice forKey:@"source"];notice=@"";
        if(wasArmed)[self configureArm:YES];else [self push];return;
    }
    if([a isEqual:@"arm"] && validNumber(msg[@"enabled"])){[self configureArm:[msg[@"enabled"] boolValue]];return;}
    if([a isEqual:@"prefs"] && ![mode isEqual:@"saving"]){
        if([msg[@"format"] isKindOfClass:NSString.class] && oneOf(msg[@"format"],@[@"mp3",@"wav"])) format=msg[@"format"];
        if([@[@192,@256,@320] containsObject:msg[@"bitrate"]]) bitrate=[msg[@"bitrate"] integerValue];
        [self savePreferences];[self push];return;
    }
    if([a isEqual:@"range"] && [mode isEqual:@"trim"] && validNumber(msg[@"inTime"]) && validNumber(msg[@"outTime"])){
        double lo=[msg[@"inTime"] doubleValue],hi=[msg[@"outTime"] doubleValue];
        if(lo>=0 && hi<=total+1e-6 && hi-lo>=1.0/rate){[self stopPlayback];inTime=lo;outTime=MIN(total,hi);[self persist];}
        [self push];return;
    }
    if([a isEqual:@"trim"] && [self takeAvailable]){mode=@"trim";needsWave=YES;[self push];return;}
    if([a isEqual:@"preview"] && [mode isEqual:@"trim"]){[self playSelection];return;}
    if([a isEqual:@"stopPreview"]){[self stopPlayback];[self push];return;}
    if([a isEqual:@"save"] && [self takeAvailable]){[self showSave];return;}
}
- (void)savePreferences {[prefs setObject:format forKey:@"format"];[prefs setInteger:bitrate forKey:@"bitrate"];}
- (void)stopPlayback {
    ++playGeneration;[player stop];[engine stop];player=nil;trimGain=nil;engine=nil;playFile=nil;playFrom=inTime;
}
- (void)playSelection {
    [self stopPlayback];
    NSError *err=nil;playFile=[[AVAudioFile alloc] initForReading:draft error:&err];
    if(!playFile){notice=err.localizedDescription;[self push];return;}
    double sr=playFile.processingFormat.sampleRate;AVAudioFramePosition first=llround(inTime*sr);
    AVAudioFramePosition n=MIN(playFile.length,llround(outTime*sr))-first;
    if(n<=0 || n>UINT32_MAX){notice=@"Choose a playable range.";[self stopPlayback];[self push];return;}
    engine=[AVAudioEngine new];player=[AVAudioPlayerNode new];
    trimGain=GCConnectMonitor(engine,player,playFile.processingFormat,[prefs floatForKey:@"monitorDB"]);
    if (![engine startAndReturnError:&err]){notice=err.localizedDescription;[self stopPlayback];[self push];return;}
    playFrom=inTime;NSUInteger gen=playGeneration;
    [player scheduleSegment:playFile startingFrame:first frameCount:(AVAudioFrameCount)n atTime:nil completionCallbackType:AVAudioPlayerNodeCompletionDataPlayedBack completionHandler:^(AVAudioPlayerNodeCompletionCallbackType type){
        dispatch_async(dispatch_get_main_queue(),^{if(self->playGeneration==gen){[self stopPlayback];[self push];}});
    }];
    [player play];[self push];
}
- (void)showSave {
    if(panel||![self takeAvailable]||outTime<=inTime)return;
    [self stopPlayback];openingTrim=NO;
    panel=[NSSavePanel savePanel];panel.canCreateDirectories=YES;panel.extensionHidden=NO;
    panel.title=@"Save recording";panel.prompt=@"Save";panel.allowedContentTypes=@[[format isEqual:@"mp3"]?UTTypeMP3:UTTypeWAV];
    NSURL *directory=[prefs URLForKey:@"outputDirectory"]?:[NSFileManager.defaultManager URLsForDirectory:NSMusicDirectory inDomains:NSUserDomainMask].firstObject;
    panel.directoryURL=directory;panel.nameFieldStringValue=[stem(name) stringByAppendingPathExtension:format];
    NSView *accessory=[[NSView alloc] initWithFrame:NSMakeRect(0,0,410,85)];
    NSTextField *label=[NSTextField labelWithString:@"Format"];label.frame=NSMakeRect(12,52,55,20);[accessory addSubview:label];
    formatPopup=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(70,48,116,26) pullsDown:NO];[formatPopup addItemsWithTitles:@[@"WAV",@"MP3"]];
    [formatPopup selectItemAtIndex:[format isEqual:@"mp3"]?1:0];formatPopup.target=self;formatPopup.action=@selector(changePanelFormat:);[accessory addSubview:formatPopup];
    bitrateLabel=[NSTextField labelWithString:@"Bitrate"];bitrateLabel.frame=NSMakeRect(201,52,47,20);[accessory addSubview:bitrateLabel];
    bitratePopup=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(247,48,137,26) pullsDown:NO];
    [bitratePopup addItemsWithTitles:@[@"192 kbps",@"256 kbps",@"320 kbps"]];[bitratePopup selectItemAtIndex:[@[@192,@256,@320] indexOfObject:@(bitrate)]];
    bitratePopup.target=self;bitratePopup.action=@selector(changePanelFormat:);[accessory addSubview:bitratePopup];
    bitrateLabel.hidden=bitratePopup.hidden=![format isEqual:@"mp3"];
    NSButton *trim=[NSButton buttonWithTitle:@"Preview & trim…" target:self action:@selector(trimFromPanel:)];
    trim.frame=NSMakeRect(8,6,145,30);[accessory addSubview:trim];
    BOOL dual=[NSFileManager.defaultManager fileExistsAtPath:[draft URLByAppendingPathExtension:@"app"].path];
    NSPopUpButton *routing=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(158,7,246,28) pullsDown:NO];
    if(dual){
        [routing addItemsWithTitles:@[@"Split stereo · Source L / Mic R",@"Mixed · Both together",@"Multitrack · New Tracks folder"]];
        [accessory addSubview:routing];
    }
    panel.accessoryView=accessory;[self push];
    [panel beginSheetModalForWindow:window completionHandler:^(NSModalResponse response){
        self->exportLayout=dual?@[@"split",@"mixed",@"tracks"][routing.indexOfSelectedItem]:@"mixed";
        NSURL *destination=self->panel.URL;NSString *entered=self->panel.nameFieldStringValue;
        if(entered.length)self->name=stem(entered);
        self->panel=nil;self->formatPopup=nil;self->bitratePopup=nil;self->bitrateLabel=nil;
        if(self->openingTrim){self->openingTrim=NO;self->mode=@"trim";self->needsWave=YES;[self persist];[self push];return;}
        if(response!=NSModalResponseOK||!destination){[self persist];[self push];return;}
        [self->prefs setURL:destination.URLByDeletingLastPathComponent forKey:@"outputDirectory"];
        [self exportTo:destination];
    }];
}
- (void)trimFromPanel:(id)sender {openingTrim=YES;[panel cancel:nil];}
- (void)changePanelFormat:(id)sender {
    NSString *fileStem=stem(panel.nameFieldStringValue);format=formatPopup.indexOfSelectedItem==1?@"mp3":@"wav";
    bitrate=[@[@192,@256,@320][bitratePopup.indexOfSelectedItem] integerValue];[self savePreferences];
    panel.allowedContentTypes=@[[format isEqual:@"mp3"]?UTTypeMP3:UTTypeWAV];
    panel.nameFieldStringValue=[fileStem stringByAppendingPathExtension:format];bitrateLabel.hidden=bitratePopup.hidden=![format isEqual:@"mp3"];[self push];
}
- (void)exportTo:(NSURL *)destination {
    if ([destination.URLByResolvingSymlinksInPath.path hasPrefix:[store.URLByResolvingSymlinksInPath.path stringByAppendingString:@"/"]]) {
        notice=@"Choose a destination outside Ghost Cable’s recovery folder.";[self push];return;
    }
    NSString *label=[sourceID isEqual:@"meeting"]?(capture.stereoRoom?@"Meeting · Stereo":@"Meeting"):sourceID;
    for(NSDictionary *item in sources)if([item[@"id"] isEqual:sourceID])label=item[@"name"];
    NSUInteger generation=takeGeneration;
    name=stem(destination.lastPathComponent);
    BOOL queued=[library save:draft to:destination title:name source:label from:inTime end:outTime
                        format:format bitrate:bitrate layout:exportLayout completion:^(BOOL ok,NSString *result){
        if(generation==self->takeGeneration){
            self->notice=result;
            [self persist];[self push];
        }
    }];
    if(queued){
        saved=YES;mode=@"stopped";notice=@"Kept in Library. You can start a new take.";
        [self persist];[self push];
    }
}
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)app {
    if(library.busy){notice=@"A background job is running. You can quit after it finishes.";[self push];NSBeep();return NSTerminateCancel;}
    return NSTerminateNow;
}
- (BOOL)windowShouldClose:(NSWindow *)sender {
    if(library.busy){notice=@"A background job is running. You can close the window after it finishes.";[self push];NSBeep();return NO;}
    return YES;
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender{return YES;}
- (void)applicationWillTerminate:(NSNotification *)notification {
    shuttingDown=YES;[timer invalidate];[self stopPlayback];
    if([self capturing])[self finishTake:NO]; else [capture disarm];
    if(locked){[self persist];flock(lockFD,LOCK_UN);close(lockFD);locked=NO;}
}
@end

int main(int argc,const char **argv) {
    @autoreleasepool {
        [NSApplication sharedApplication]; NSApp.activationPolicy=NSApplicationActivationPolicyRegular;
        __attribute__((objc_precise_lifetime)) Recorder *delegate=[Recorder new]; NSApp.delegate=delegate; [NSApp run];
    }
    return 0;
}
