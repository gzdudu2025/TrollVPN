#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Stage boundary for the embedded proxy core. Stage B replaces this
// implementation with the Libbox (sing-box) runtime and the traffic hooks.
@interface TVVPNCore : NSObject

@property (nonatomic, copy, readonly, nullable) NSString *activeLine;
@property (nonatomic, assign, readonly, getter=isRunning) BOOL running;

+ (instancetype)shared;
- (BOOL)startWithLineName:(NSString *)lineName error:(NSError **)error;
- (void)stop;

@end

NS_ASSUME_NONNULL_END
