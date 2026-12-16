// The Rust process manager emits progress and time ranges, never voice prints.
typedef void (^GCTurnBlock)(int,int,int);
static void emitTurn(void *ctx,int a,int b,int k){((__bridge GCTurnBlock)ctx)(a,b,k);}
extern bool gc_turns(const char *,const char *,const char *,const char *,int,void *,void (*)(void *,int,int,int));
static NSArray *voiceTurns(NSURL *input,int count,void (^report)(double)){
    NSBundle *b=NSBundle.mainBundle;
    NSURL *tool=child(b.executableURL.URLByDeletingLastPathComponent,@"voices");
    NSMutableArray *turns=[NSMutableArray array];
    GCTurnBlock receive=^(int a,int z,int k){
        if(z<0)report(a/100.);
        else [turns addObject:@[@(a),@(z),@(k)]];
    };
    BOOL ok=gc_turns(tool.fileSystemRepresentation,input.fileSystemRepresentation,
        child(b.resourceURL,@"segments.onnx").fileSystemRepresentation,
        child(b.resourceURL,@"speaker.onnx").fileSystemRepresentation,count,(__bridge void *)receive,emitTurn);
    return ok?turns:@[];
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
