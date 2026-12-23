// Objective-C in an object file: classes, categories, protocols, literals, blocks, exceptions
#import <Foundation/Foundation.h>

@protocol Speaker <NSObject>
- (NSString *)speak:(int)times;
@end

@interface Animal : NSObject <Speaker> {
    int legs;
}
@property (copy) NSString *name;
- (int)legs;
+ (instancetype)animalWithName:(NSString *)n;
@end

@implementation Animal
@synthesize name;
+ (instancetype)animalWithName:(NSString *)n {
    Animal *a = [self new];
    a.name = n;
    a->legs = 4;
    return a;
}
- (int)legs { return legs; }
- (NSString *)speak:(int)times { return [NSString stringWithFormat:@"%@ x%d", name, times]; }
@end

@interface NSString (Twice)
- (NSString *)twice;
@end
@implementation NSString (Twice)
- (NSString *)twice { return [self stringByAppendingString:self]; }
@end

int main(void) {
    @autoreleasepool {
        Animal *a = [Animal animalWithName:@"cat"];
        printf("%s %d\n", [[a speak:3] UTF8String], [a legs]);
        printf("%s\n", [[@"ab" twice] UTF8String]);
        __block int s = 0;
        [@[@1, @2, @3] enumerateObjectsUsingBlock:^(id o, NSUInteger i, BOOL *stop) { s += [o intValue]; }];
        printf("%d %d\n", s, [a conformsToProtocol:@protocol(Speaker)]);
        @try {
            [@[] objectAtIndex:5];
        } @catch (NSException *e) {
            printf("caught %s\n", [[e name] UTF8String]);
        }
    }
    return 12;
}
