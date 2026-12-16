#import <Foundation/Foundation.h>
#import "../src/Conversation.inc"
int main(void){ @autoreleasepool {
    NSArray *lines=@[
        @{@"speaker":@"a",@"start":@0,@"end":@900,@"text":@"hello my friend"},
        @{@"speaker":@"a",@"start":@950,@"end":@1800,@"text":@"how are you"},
        @{@"speaker":@"b",@"start":@1900,@"end":@2300,@"text":@"I am doing well"},
        @{@"speaker":@"b",@"start":@5400,@"end":@6100,@"text":@"thanks for asking"}];
    NSArray *rows=conversationRows(lines,@"vendor");
    assert(rows.count==3 && [rows[0][@"parts"] count]==2);
    assert([rows[1][@"index"] intValue]==2 && [rows[2][@"index"] intValue]==3);
    NSLog(@"%@",rows[0][@"text"]);assert(![rows[0][@"text"] isEqual:@"hello my friend how are you"]);
    assert([lines[0][@"text"] isEqual:@"hello my friend"]);
    assert([conversationRows(lines,@"missing")[0][@"text"] isEqual:@"hello my friend how are you"]);
    assert(conversationRows(@[],@"vendor").count==0);
} }
