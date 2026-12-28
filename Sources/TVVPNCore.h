#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface TVVPNCore : NSObject

@property (nonatomic, copy, readonly, nullable) NSString *activeLine;
@property (nonatomic, assign, readonly, getter=isRunning) BOOL running;
@property (nonatomic, copy, readonly, nullable) NSString *lastError;

+ (instancetype)shared;
+ (void)prepareRuntime;
- (BOOL)startWithLineName:(NSString *)lineName error:(NSError **)error;
- (void)stop;

@end

NS_ASSUME_NONNULL_END
