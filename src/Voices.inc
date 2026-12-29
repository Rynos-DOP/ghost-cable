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

// A short guest or a clip playing in a long meeting needs review. Do not
// force those words onto a regular speaker. Explicit speaker counts bypass this.
static NSArray *sustainedTurns(NSArray *turns){
    NSMutableDictionary *time=[NSMutableDictionary dictionary];
    double total=0;
    for(NSArray *t in turns){
        double span=[t[1] doubleValue]-[t[0] doubleValue];
        total+=span;time[t[2]]=@([time[t[2]] doubleValue]+span);
    }
    double minimum=MIN(45000.,total*0.005);
    if(time.count<2 || minimum<3000.)return turns;
    NSMutableArray *filtered=[NSMutableArray arrayWithCapacity:turns.count];
    for(NSArray *t in turns){
        [filtered addObject:[time[t[2]] doubleValue]<minimum?@[t[0],t[1],@(-2)]:t];
    }
    return filtered;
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
        if([winner integerValue]==-2)winner=nil;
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
        if(scores.count>1){
            NSInteger covered=0;
            for(NSNumber *amount in scores.allValues)covered+=amount.integerValue;
            if(covered>end-start+40)copy[@"overlap"]=@YES;
        }
        copy[@"check"]=@(!winner || !best || scores.count>1 || (!word && end-start<600));
        [lines addObject:copy];
    }
    if(!keys.count)return NO;
    r[@"lines"]=lines;r[@"speakers"]=names;r[@"labeled"]=@YES;return YES;
}
