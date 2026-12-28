#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface TVHelperProxy : NSObject
@property (nonatomic, copy, readonly, nullable) NSString *activeLine;
@property (nonatomic, assign, readonly, getter=isRunning) BOOL running;
@property (nonatomic, assign, readonly) int32_t localPort;

+ (instancetype)shared;
- (BOOL)startWithLineName:(NSString *)lineName uri:(NSString *)uri error:(NSError **)error;
- (void)stop;
@end

NS_ASSUME_NONNULL_END
