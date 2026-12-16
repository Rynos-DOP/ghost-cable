// Only timestamps and recording-local cluster numbers cross the helper boundary.
static NSArray *voiceTurns(NSURL *input,int count,void (^report)(double)){
    NSBundle *b=NSBundle.mainBundle;
    NSTask *task=[NSTask new];
    task.executableURL=child(b.executableURL.URLByDeletingLastPathComponent,@"voices");
    task.arguments=@[input.path,child(b.resourceURL,@"segments.onnx").path,child(b.resourceURL,@"speaker.onnx").path,@(count).stringValue];
    NSPipe *pipe=[NSPipe pipe];task.standardOutput=pipe;
    if(![task launchAndReturnError:nil])return @[];
    NSMutableArray *turns=[NSMutableArray array];
    FILE *stream=fdopen(dup(pipe.fileHandleForReading.fileDescriptor),"r");
    if(!stream){[task terminate];return @[];}
    char buf[128];int a,z,k,last=0;
    while(fgets(buf,sizeof buf,stream)){
        if(sscanf(buf,"p %d",&a)==1 && a>last){last=a;report(a/100.);}
        else if(sscanf(buf,"s %d %d %d",&a,&z,&k)==3)[turns addObject:@[@(a),@(z),@(k)]];
    }
    fclose(stream);[task waitUntilExit];
    return task.terminationStatus?@[]:turns;
}

// Preserve edits, assigning the voice with the most speech in each passage.
static BOOL labelVoices(NSMutableDictionary *r,NSArray *turns){
    NSMutableDictionary *keys=[NSMutableDictionary dictionary],*names=[r[@"speakers"] mutableCopy];
    for(NSString *k in names.allKeys)if([k hasPrefix:@"voice"])[names removeObjectForKey:k];
    NSMutableArray *lines=[NSMutableArray array];
    NSUInteger cursor=0;
    for(NSDictionary *line in r[@"lines"]){
        if([line[@"speaker"] isEqual:@"mic"] || [line[@"speaker"] isEqual:@"video"]){[lines addObject:line];continue;}
        NSInteger start=[line[@"start"] integerValue],end=[line[@"end"] integerValue],best=0;
        NSMutableDictionary *scores=[NSMutableDictionary dictionary];
        NSNumber *winner=nil;
        BOOL word=line[@"join"]!=nil;
        if(word)end=MIN(end,start+170);
        while(cursor<turns.count && [turns[cursor][1] integerValue]<start-650)cursor++;
        NSInteger distance=651;
        NSNumber *nearest=nil;
        for(NSUInteger j=cursor;j<turns.count;j++){
            NSArray *turn=turns[j];
            if([turn[0] integerValue]>end+650)break;
            NSInteger gap=MAX([turn[0] integerValue]-end,start-[turn[1] integerValue]);
            if(gap<distance){nearest=turn[2];distance=gap;}
            if([turn[0] integerValue]>=end)continue;
            NSInteger overlap=MIN(end,[turn[1] integerValue])-MAX(start,[turn[0] integerValue]);
            if(overlap<=0)continue;
            NSNumber *key=turn[2];NSInteger score=[scores[key] integerValue]+overlap;
            scores[key]=@(score);
            if(score>best){winner=key;best=score;}
        }
        if(!winner && word)winner=nearest;
        NSMutableDictionary *copy=[line mutableCopy];
        copy[@"speaker"]=[r[@"dual"] boolValue]?@"app":@"mixed";
        if(winner){
            if(!keys[winner]){
                NSNumber *n=@(keys.count+1);
                keys[winner]=[NSString stringWithFormat:@"voice%@",n];
                names[keys[winner]]=[NSString stringWithFormat:([r[@"dual"] boolValue]?@"Caller %@":@"Speaker %@"),n];
            }
            copy[@"speaker"]=keys[winner];
        }
        copy[@"check"]=@(!winner || !best || scores.count>1 || (!word && end-start<600));
        [lines addObject:copy];
    }
    if(!keys.count)return NO;
    r[@"lines"]=lines;r[@"speakers"]=names;r[@"labeled"]=@YES;return YES;
}
