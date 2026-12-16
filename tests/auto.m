#import <Foundation/Foundation.h>
static NSURL *child(NSURL *url, NSString *name){return [url URLByAppendingPathComponent:name];}
#include "../src/Voices.inc"
int main(void){@autoreleasepool{
    NSArray *shortCall=@[@[@0,@5000,@0],@[@5000,@9000,@1]];
    assert([sustainedTurns(shortCall) isEqual:shortCall]);
    NSArray *turns=sustainedTurns(@[@[@0,@3600000,@0],@[@3600000,@3605000,@1]]);
    assert([turns[1][2] intValue]==-2);
    NSMutableDictionary *record=[@{@"speakers":@{},@"lines":@[
        @{@"speaker":@"mixed",@"start":@0,@"end":@900},
        @{@"speaker":@"mixed",@"start":@3600200,@"end":@3602000},
        @{@"speaker":@"mic",@"start":@3600200,@"end":@3602000}
    ]} mutableCopy];
    assert(labelVoices(record,turns));
    assert([record[@"lines"][1][@"speaker"] isEqual:@"mixed"]);
    assert([record[@"lines"][1][@"check"] boolValue]);
    assert([record[@"lines"][2][@"speaker"] isEqual:@"mic"]);
}}
