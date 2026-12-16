// Only explicit foreground actions count. A launched but idle app sends nothing.
- (void)activityPreference:(id)sender {
    NSAlert *prompt=[NSAlert new];
    prompt.messageText=@"Help count active Ghost Cable installations?";
    prompt.informativeText=@"Optional. On use, Ghost Cable sends a random installation ID to Cloudflare at most once per day after a successful check-in. A hash expires after 30 days without activity. No audio, transcripts, names or hardware IDs are sent. Cloudflare handles the connection and sees your IP. You can change this in Ghost Cable → Anonymous activity…";
    [prompt addButtonWithTitle:@"No thanks"];
    [prompt addButtonWithTitle:@"Allow"];
    BOOL allow=[prompt runModal]==NSAlertSecondButtonReturn;
    [prefs setBool:allow forKey:@"activityOptIn"];
    if(!allow)[activityTask cancel];
    if(allow)[self noteActivity];
}
- (void)noteActivity {
#ifndef GHOST_CABLE_TESTING
    if(![prefs boolForKey:@"activityOptIn"] || activityTask)return;
    double now=NSDate.date.timeIntervalSince1970;
    if(now-[prefs doubleForKey:@"lastActivePing"]<86400 || now-lastAttempt<3600)return;
    lastAttempt=now;
    NSString *token=[prefs stringForKey:@"activityToken"];
    if(!token){token=NSUUID.UUID.UUIDString;[prefs setObject:token forKey:@"activityToken"];}
    NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://ghost-cable.pages.dev/active"]];
    request.HTTPMethod=@"POST";request.HTTPBody=[token dataUsingEncoding:NSASCIIStringEncoding];
    request.timeoutInterval=12;request.HTTPShouldHandleCookies=NO;
    NSURLSessionConfiguration *config=NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.HTTPAdditionalHeaders=@{@"User-Agent":@"GhostCable"};
    NSURLSession *session=[NSURLSession sessionWithConfiguration:config];
    activityTask=[session dataTaskWithRequest:request completionHandler:^(NSData *data,NSURLResponse *response,NSError *error){
        dispatch_async(dispatch_get_main_queue(),^{
            if(!error && [(NSHTTPURLResponse *)response statusCode]==204)
                [self->prefs setDouble:NSDate.date.timeIntervalSince1970 forKey:@"lastActivePing"];
            self->activityTask=nil;
        });
    }];
    [activityTask resume];[session finishTasksAndInvalidate];
#endif
}
- (BOOL)updateSafe:(NSError **)error {
    if(!library.busy && !player && !library.playing && !panel &&
        ([mode isEqual:@"ready"] || ([mode isEqual:@"stopped"] && saved)))return YES;
    if(error)*error=[NSError errorWithDomain:@"GhostCable" code:15 userInfo:@{NSLocalizedDescriptionKey:@"Finish recording, saving or playback before updating."}];
    return NO;
}
- (BOOL)updater:(SPUUpdater *)u mayPerformUpdateCheck:(SPUUpdateCheck)kind error:(NSError **)error {
    return [self updateSafe:error];
}
- (BOOL)updater:(SPUUpdater *)u shouldProceedWithUpdate:(SUAppcastItem *)item updateCheck:(SPUUpdateCheck)kind error:(NSError **)error {
    return [self updateSafe:error];
}
- (void)toggleChecks:(NSMenuItem *)item {
    updates.updater.automaticallyChecksForUpdates=!updates.updater.automaticallyChecksForUpdates;
    item.state=updates.updater.automaticallyChecksForUpdates?NSControlStateValueOn:NSControlStateValueOff;
}
