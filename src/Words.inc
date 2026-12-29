// whisper.cpp DTW anchors use 10 ms units. Keep punctuation and subwords
// attached to their word. Custom models can use the regular token offsets.
static NSArray *timedWords(NSArray *segments,NSString *speaker,NSInteger duration){
    NSMutableArray *words=[NSMutableArray array];
    NSCharacterSet *space=NSCharacterSet.whitespaceAndNewlineCharacterSet;
    for(NSDictionary *segment in segments){
        for(NSDictionary *token in segment[@"tokens"]){
            NSString *raw=token[@"text"];
            if([raw hasPrefix:@"[_"])continue;
            NSString *word=[raw stringByTrimmingCharactersInSet:space];
            if(!word.length)continue;
            NSMutableDictionary *prev=words.lastObject;
            unichar first=[word characterAtIndex:0];
            BOOL separateScript=(first>=0x3040 && first<=0x9fff)||(first>=0xac00 && first<=0xd7af);
            if(prev && !separateScript && [raw isEqual:word]){
                prev[@"text"]=[prev[@"text"] stringByAppendingString:word];continue;
            }
            NSInteger dtw=[token[@"t_dtw"] integerValue];
            NSInteger anchor=token[@"t_dtw"] && dtw>=0?dtw*10:[token[@"offsets"][@"from"] integerValue];
            NSInteger start=MAX([prev[@"start"] integerValue]+(prev?1:0),anchor-110);
            if(start>=duration)start=MAX(0,duration-1);
            if(prev)prev[@"end"]=@(MIN(start,[prev[@"start"] integerValue]+850));
            [words addObject:[@{@"text":word,@"speaker":speaker,@"start":@(start),@"end":@(MIN(duration,start+500)),@"join":@([raw isEqual:word])} mutableCopy]];
        }
    }
    return words;
}

// Consolidate only after assigning each source word, before interleaving mic speech.
static NSArray *passages(NSArray *words){
    NSMutableArray *out=[NSMutableArray array];
    for(NSDictionary *word in words){
        NSMutableDictionary *prev=out.lastObject;
        NSString *text=prev[@"text"];
        NSInteger delta=[word[@"start"] integerValue]-[prev[@"end"] integerValue];
        if(prev && [prev[@"speaker"] isEqual:word[@"speaker"]] && delta<(text.length<26?1100:760) &&
           text.length+[word[@"text"] length]<124 && [word[@"end"] integerValue]-[prev[@"start"] integerValue]<10500 &&
           ![text hasSuffix:@"?"] && ![text hasSuffix:@"."] && ![text hasSuffix:@"!"]){
            prev[@"text"]=[text stringByAppendingFormat:@"%@%@",[word[@"join"] boolValue]?@"":@" ",word[@"text"]];
            if([word[@"overlap"] boolValue])prev[@"overlap"]=@YES;
            if([word[@"check"] boolValue])prev[@"check"]=@YES;
            prev[@"end"]=word[@"end"];
        }else {NSMutableDictionary *row=[word mutableCopy];[row removeObjectForKey:@"join"];[out addObject:row];}
    }
    for(NSMutableDictionary *row in out)if([row[@"speaker"] hasPrefix:@"voice"] && [row[@"end"] integerValue]-[row[@"start"] integerValue]<600)row[@"check"]=@YES;
    return out;
}
