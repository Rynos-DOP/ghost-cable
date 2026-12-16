#import <NaturalLanguage/NaturalLanguage.h>
#import "../vendor/c-api.h"

// Add marks only at matching word boundaries. Never accept rewritten words.
static NSArray *readableParts(NSArray *parts,const SherpaOnnxOnlinePunctuation *model){
    NSString *raw=[parts componentsJoinedByString:@" "];
    if(!model || !raw.length || raw.length>1500)return parts;
    // Let the model see clean sentence boundaries. Preserve every original token.
    NSMutableString *prompt=[raw mutableCopy];
    NSRegularExpression *endMarks=[NSRegularExpression regularExpressionWithPattern:@"[.!?,]+(?=\\s|$)" options:0 error:nil];
    [endMarks replaceMatchesInString:prompt options:0 range:NSMakeRange(0,prompt.length) withTemplate:@""];
    const char *result=SherpaOnnxOnlinePunctuationAddPunct(model,prompt.UTF8String);
    if(!result)return parts;
    NSString *guess=[NSString stringWithUTF8String:result];
    SherpaOnnxOnlinePunctuationFreeText(result);
    NSCharacterSet *marks=[NSCharacterSet characterSetWithCharactersInString:@".,?!"];
    NSCharacterSet *space=NSCharacterSet.whitespaceAndNewlineCharacterSet;
    NSArray *(^tokens)(NSString *)=^NSArray *(NSString *s){
        return [[s componentsSeparatedByCharactersInSet:space] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]];
    };
    NSArray *pred=tokens(guess);
    NSMutableArray *out=[NSMutableArray array];
    NSUInteger j=0;
    NSSet *continuations=[NSSet setWithArray:@[@"the",@"a",@"an",@"did",@"does",@"do",@"can",@"will",@"is",@"are",@"was",@"were",@"would",@"could",@"should",@"have",@"has",@"i",@"we",@"you",@"he",@"she",@"they",@"it",@"to",@"of",@"my",@"your",@"this",@"that",@"and",@"or",@"with",@"our",@"for"]];
    BOOL cap=YES;
    for(NSString *part in parts){
        NSMutableArray *words=[NSMutableArray array];
        for(NSString *word in tokens(part)){
            if(j>=pred.count)return parts;
            NSString *w=pred[j++],*base=[word stringByTrimmingCharactersInSet:marks];
            if(![[w stringByTrimmingCharactersInSet:marks].lowercaseString isEqual:base.lowercaseString])return parts;
            NSString *s=word;
            if(cap && s.length && [s characterAtIndex:0]>='a' && [s characterAtIndex:0]<='z')
                s=[[[s substringToIndex:1] uppercaseString] stringByAppendingString:[s substringFromIndex:1]];
            if(![continuations containsObject:base.lowercaseString] && [base isEqual:word] && w.length && [marks characterIsMember:[w characterAtIndex:w.length-1]] &&
               ![word hasSuffix:@":"] && ![word hasSuffix:@";"])
                s=[s stringByAppendingString:[w substringFromIndex:w.length-1]];
            cap=[s hasSuffix:@"."]||[s hasSuffix:@"?"]||[s hasSuffix:@"!"];
            [words addObject:s];
        }
        [out addObject:[words componentsJoinedByString:@" "]];
    }
    if(j!=pred.count)return parts;
    NSString *last=out.lastObject;
    if([last hasSuffix:@","])last=[last substringToIndex:last.length-1];
    if(last.length && [NSCharacterSet.alphanumericCharacterSet characterIsMember:[last characterAtIndex:last.length-1]])
        out[out.count-1]=[last stringByAppendingString:@"."];
    return out;
}
static NSArray *conversationRows(NSArray *lines,NSString *dir){
    NSString *sample=[[lines valueForKey:@"text"] componentsJoinedByString:@" "];
    const SherpaOnnxOnlinePunctuation *model=NULL;
    if(dir.length && [[NLLanguageRecognizer dominantLanguageForString:sample] isEqual:NLLanguageEnglish]){
        SherpaOnnxOnlinePunctuationConfig cfg={0};
        NSString *path=[dir stringByAppendingPathComponent:@"edge.onnx"],*vocab=[dir stringByAppendingPathComponent:@"edge.txt"];
        cfg.model.cnn_bilstm=path.UTF8String;cfg.model.bpe_vocab=vocab.UTF8String;cfg.model.num_threads=1;
        if([NSFileManager.defaultManager fileExistsAtPath:path] && [NSFileManager.defaultManager fileExistsAtPath:vocab])
            model=SherpaOnnxCreateOnlinePunctuation(&cfg);
    }
    NSMutableArray *rows=[NSMutableArray array];
    for(NSUInteger i=0;i<lines.count;){
        NSDictionary *first=lines[i];
        BOOL check=NO; NSUInteger begin=i,len=0;
        NSMutableArray *parts=[NSMutableArray array];
        do{
            check|=[lines[i][@"check"] boolValue];NSString *text=lines[i][@"text"];
            [parts addObject:text];len+=text.length;i++;
            if(i==lines.count || len>=520)break;
            BOOL sentence=[text hasSuffix:@"."]||[text hasSuffix:@"?"]||[text hasSuffix:@"!"];
            NSInteger pause=[lines[i][@"start"] integerValue]-[lines[i-1][@"end"] integerValue];
            NSInteger span=[lines[i-1][@"end"] integerValue]-[first[@"start"] integerValue];
            if((sentence && (len>=295 || span>=24000 || (pause>=1250 && len>=110))) ||
               (pause>=2400 && len>=80))break;
        }while([lines[i][@"speaker"] isEqual:first[@"speaker"]] &&
            [lines[i][@"start"] integerValue]-[lines[i-1][@"end"] integerValue]<3000);
        NSArray *display=readableParts(parts,model);
        [rows addObject:@{@"check":@(check),@"index":@(begin),@"start":first[@"start"],@"end":lines[i-1][@"end"],@"speaker":first[@"speaker"],@"parts":display,@"text":[display componentsJoinedByString:@" "]}];
    }
    if(model)SherpaOnnxDestroyOnlinePunctuation(model);
    return rows;
}
