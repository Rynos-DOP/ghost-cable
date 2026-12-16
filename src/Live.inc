// Snapshot committed meeting frames. A single background worker decodes rolling
// windows. No inference, file reads or waits occur on the microphone queue.
// Accessed only by the serial captions queue. No audio leaves the machine.
static NSTask *captionProcess;
static NSFileHandle *captionInput,*captionOutput;
static dispatch_queue_t captionQueue(void){
    static dispatch_once_t once;
    static dispatch_queue_t queue;
    dispatch_once(&once,^{queue=dispatch_queue_create("local.ghostcable.captions",DISPATCH_QUEUE_SERIAL);});
    return queue;
}
static void closeCaptions(void){
    [captionInput closeAndReturnError:nil];
    if(captionProcess.running)[captionProcess terminate];
    captionProcess=nil;captionInput=nil;captionOutput=nil;
}
static BOOL startCaptions(void){
    if(captionProcess.running)return YES;
    NSURL *tool=[NSBundle.mainBundle.executableURL.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"gc-captions"];
    if(![NSFileManager.defaultManager isExecutableFileAtPath:tool.path])return NO;
    NSTask *task=[NSTask new];task.executableURL=tool;
    NSPipe *in=[NSPipe pipe],*out=[NSPipe pipe];
    task.standardInput=in;task.standardOutput=out;task.standardError=NSFileHandle.fileHandleWithNullDevice;
    if(![task launchAndReturnError:nil])return NO;
    captionProcess=task;captionInput=in.fileHandleForWriting;captionOutput=out.fileHandleForReading;
    fcntl(captionInput.fileDescriptor,F_SETNOSIGPIPE,1);
    return YES;
}
static NSString *preview(NSMutableData *pcm,BOOL warmup){
    const float *src=pcm.bytes;
    NSUInteger count=pcm.length/24;
    uint32_t size=(uint32_t)count*4;
    NSMutableData *packet=[NSMutableData dataWithLength:size+4];
    memcpy(packet.mutableBytes,&size,4);
    float *dst=(float *)packet.mutableBytes+1,peak=0;
    for(NSUInteger i=0;i<count;i++){
        dst[i]=(src[6*i]+src[6*i+2]+src[6*i+4])/3;
        peak=fmaxf(peak,fabsf(dst[i]));
    }
    if(!warmup && peak<.001)return @"";
    NSTask *task=captionProcess;
    // A failed helper cannot hold the preview queue indefinitely.
    __block BOOL finished=NO;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,45*NSEC_PER_SEC),dispatch_get_global_queue(0,0),^{
        @synchronized(task){if(!finished && task.running)[task terminate];}
    });
    @try{
        if(![captionInput writeData:packet error:nil])return nil;
        NSMutableData *buffer=[NSMutableData data];
        while(buffer.length<65536){
            NSData *chunk=captionOutput.availableData;
            if(!chunk.length)return nil;
            [buffer appendData:chunk];
            if(((uint8_t *)buffer.bytes)[buffer.length-1]!='\n')continue;
            NSString *response=[[NSString alloc] initWithData:buffer encoding:NSUTF8StringEncoding];
            for(NSString *line in [response componentsSeparatedByString:@"\n"]){
                if(![line hasPrefix:@"{"])continue;
                NSDictionary *obj=[NSJSONSerialization JSONObjectWithData:[line dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
                if([obj[@"caption"] isKindOfClass:NSString.class])return obj[@"caption"];
            }
            [buffer setLength:0];
        }
    }@catch(NSException *exception){return nil;}
    @finally{@synchronized(task){finished=YES;}}
    return nil;
}
static void prepareCaptions(void){
    if(startCaptions() && !preview([NSMutableData dataWithLength:48000*8],YES))closeCaptions();
}
static NSString *roomCaption(NSURL *url,uint64_t start,uint64_t end){
    if(end<=start || end-start>48000*12)return nil;
    size_t n=end-start;
    NSMutableData *pcm=[NSMutableData dataWithLength:n*8];
    int fd=open(url.fileSystemRepresentation,O_RDONLY);
    if(fd<0)return nil;
    ssize_t got=pread(fd,pcm.mutableBytes,n*8,44+start*8);close(fd);
    if(got!=(ssize_t)n*8)return nil;
    if(startCaptions()){
        NSString *result=preview(pcm,NO);
        if(result)return result;
        closeCaptions();
    }
    NSURL *dir=[NSFileManager.defaultManager.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    if(![NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:NO attributes:@{NSFilePosixPermissions:@0700} error:nil])return nil;
    @try{
        NSURL *wave=[dir URLByAppendingPathComponent:@"live.wav"],*out=[dir URLByAppendingPathComponent:@"live.json"];
        AVAudioFormat *format=[[AVAudioFormat alloc] initStandardFormatWithSampleRate:48000 channels:1];
        AVAudioPCMBuffer *buf=[[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:(AVAudioFrameCount)n];
        buf.frameLength=(AVAudioFrameCount)n;
        float *dst=buf.floatChannelData[0];const float *src=pcm.bytes;
        float peak=0;
        for(size_t i=0;i<n;i++){dst[i]=src[2*i];peak=fmaxf(peak,fabsf(dst[i]));}
        if(peak<.001)return @"";
        @autoreleasepool {
            AVAudioFile *file=[[AVAudioFile alloc] initForWriting:wave settings:format.settings error:nil];
            if(![file writeFromBuffer:buf error:nil])return nil;
        }
        NSTask *task=[NSTask new];
        task.executableURL=[NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Ghost Cable/Engines13/fluidaudiocli"]];
        task.arguments=@[@"transcribe",wave.path,@"--model-version",@"v3",@"--output-json",out.path];
        task.standardOutput=task.standardError=NSFileHandle.fileHandleWithNullDevice;
        if(![task launchAndReturnError:nil])return nil;
        [task waitUntilExit];
        NSData *result=[NSData dataWithContentsOfURL:out];
        if(!result || task.terminationStatus)return nil;
        NSDictionary *json=[NSJSONSerialization JSONObjectWithData:result options:0 error:nil];
        return json[@"text"];
    }@finally{[NSFileManager.defaultManager removeItemAtURL:dir error:nil];}
}
