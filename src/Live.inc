// Snapshot committed meeting frames. A single background worker decodes rolling
// windows. No inference, file reads or waits occur on the microphone queue.
static NSString *roomCaption(NSURL *url,uint64_t start,uint64_t end){
    if(end<=start || end-start>48000*12)return nil;
    size_t n=end-start;
    NSMutableData *pcm=[NSMutableData dataWithLength:n*8];
    int fd=open(url.fileSystemRepresentation,O_RDONLY);
    if(fd<0)return nil;
    ssize_t got=pread(fd,pcm.mutableBytes,n*8,44+start*8);close(fd);
    if(got!=(ssize_t)n*8)return nil;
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
