#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface TVHelperHTTP : NSObject
+ (instancetype)shared;
- (BOOL)startOnPort:(uint16_t)port;
@end

NS_ASSUME_NONNULL_END
