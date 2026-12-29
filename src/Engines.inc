// Optional large local engines are installed once, outside the signed application.
static NSURL *engineRoot(void){
    return child([files() URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject,@"Ghost Cable/Engines13");
}
static NSArray *engines(void){
    NSMutableArray *names=[NSMutableArray arrayWithObject:@"Whisper"];
    NSURL *base=engineRoot();
    if([files() fileExistsAtPath:child(base,@"turbo.bin").path])[names addObject:@"Turbo"];
    if(![files() isExecutableFileAtPath:child(base,@"qenv/bin/python").path])return names;
    if([files() isExecutableFileAtPath:child(base,@"fluid19").path] && [files() fileExistsAtPath:child(base,@"nemotron.ready").path])[names addObject:@"Nemotron"];
    NSString *models=child(base.URLByDeletingLastPathComponent.URLByDeletingLastPathComponent,@"FluidAudio/Models/parakeet-tdt-0.6b-v3").path;
    if([files() isExecutableFileAtPath:child(base,@"fluidaudiocli").path] && [files() fileExistsAtPath:[models stringByAppendingPathComponent:@"Encoder.mlmodelc/weights/weight.bin"]])[names addObject:@"Parakeet"];
    if([files() fileExistsAtPath:child(base,@"qmodel/model.safetensors").path] && [files() fileExistsAtPath:child(base,@"qalign/model.safetensors").path])[names addObject:@"Qwen"];
    return names;
}
static NSArray *externalWords(NSString *engine,NSURL *input,NSString *language,NSString *speaker,void (^progress)(double),NSError **error){
    NSURL *out=child(input.URLByDeletingLastPathComponent,@"words.json");
    [files() removeItemAtURL:out error:nil];
    NSTask *task=[NSTask new];
    task.executableURL=child(engineRoot(),@"qenv/bin/python");
    task.arguments=@[@"-I",child(NSBundle.mainBundle.resourceURL,@"speech.py").path,engine,input.path,language,speaker,out.path];
    NSPipe *pipe=[NSPipe pipe];task.standardOutput=pipe;task.standardError=NSFileHandle.fileHandleWithNullDevice;
    if(![task launchAndReturnError:error])return nil;
    FILE *stream=fdopen(dup(pipe.fileHandleForReading.fileDescriptor),"r");
    if(stream){
        char line[256];int p;
        while(fgets(line,sizeof line,stream))if(sscanf(line,"p %d",&p)==1)progress(p/1000.);
        fclose(stream);
    }
    [task waitUntilExit];
    if(task.terminationStatus){*error=issue([engine stringByAppendingString:@" failed. Check local model files or retry with Whisper."]);return nil;}
    NSData *d=[NSData dataWithContentsOfURL:out options:0 error:error];
    return d?[NSJSONSerialization JSONObjectWithData:d options:0 error:error]:nil;
}

// Enable the optional detector only after its local model passed a fixture test.
static NSArray *sortformerTurns(NSURL *input,int count){
    NSURL *root=engineRoot(),*model=child(root,@"sortformer.ready");
    if(![files() fileExistsAtPath:model.path])return nil;
    NSURL *out=child(input.URLByDeletingLastPathComponent,@"turns.json");
    NSTask *t=[NSTask new];t.executableURL=child(root,@"fluid19");
    t.arguments=@[@"sortformer",input.path,@"--output",out.path];
    t.standardOutput=t.standardError=NSFileHandle.fileHandleWithNullDevice;
    if(![t launchAndReturnError:nil])return nil;
    [t waitUntilExit];if(t.terminationStatus)return nil;
    NSData *data=[NSData dataWithContentsOfURL:out];if(!data)return nil;
    NSArray *segments=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil][@"segments"];
    NSMutableArray *turns=[NSMutableArray array];NSMutableSet *ids=[NSMutableSet set];
    for(NSDictionary *s in segments){
        [ids addObject:s[@"speakerIndex"]];
        [turns addObject:@[@(llround([s[@"startTimeSeconds"] doubleValue]*1000)),@(llround([s[@"endTimeSeconds"] doubleValue]*1000)),s[@"speakerIndex"]]];
    }
    // With a specified count, keep sub-second outliers for review instead of
    // forcing a whole second detection pass or giving them a regular name.
    if(count>0 && ids.count>count){
        NSMutableDictionary *ms=[NSMutableDictionary dictionary];
        for(NSArray *t in turns)ms[t[2]]=@([ms[t[2]] integerValue]+[t[1] integerValue]-[t[0] integerValue]);
        NSMutableSet *shortIDs=[NSMutableSet set];
        for(NSNumber *key in ids)if([ms[key] integerValue]<1000)[shortIDs addObject:key];
        if(ids.count-shortIDs.count!=count)return nil;
        for(NSUInteger j=0;j<turns.count;j++){
            NSArray *t=turns[j];
            if([shortIDs containsObject:t[2]])turns[j]=@[t[0],t[1],@(-2)];
        }
    }else if(count>0 && ids.count<count)return nil;
    [turns sortUsingComparator:^NSComparisonResult(NSArray *a,NSArray *b){return [a[0] compare:b[0]];}];
    return turns;
}
