#import <Foundation/Foundation.h>

@interface Greeter : NSObject
@property (nonatomic, copy) NSString *name;
- (NSString *)greeting;
@end

@implementation Greeter
- (NSString *)greeting { return [NSString stringWithFormat:@"Hi %@", self.name]; }
@end
