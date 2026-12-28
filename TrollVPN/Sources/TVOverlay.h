#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface TVOverlay : NSObject

+ (instancetype)shared;
- (void)showLaunchPanel;

@end

NS_ASSUME_NONNULL_END
