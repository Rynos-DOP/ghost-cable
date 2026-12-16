// Optional large local engines are installed once, outside the signed application.
static NSURL *engineRoot(void){
    return child([files() URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject,@"Ghost Cable/Engines13");
}
static NSArray *engines(void){
    NSMutableArray *names=[NSMutableArray arrayWithObject:@"Whisper"];
    NSURL *base=engineRoot();
    if(![files() isExecutableFileAtPath:child(base,@"qenv/bin/python").path])return names;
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
