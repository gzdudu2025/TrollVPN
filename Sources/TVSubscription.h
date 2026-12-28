#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface TVSubscription : NSObject

@property (nonatomic, copy, class, readonly, nullable) NSString *subscriptionURL;
@property (nonatomic, copy, class, readonly) NSArray<NSString *> *lines;
@property (nonatomic, copy, class, readonly) NSDictionary<NSString *, NSString *> *lineMap;
@property (nonatomic, copy, class, nullable) NSString *selectedLine;
@property (nonatomic, assign, class, getter=hasOnboarded) BOOL onboarded;

+ (void)setSubscriptionURL:(nullable NSString *)subscriptionURL;
+ (void)setLines:(NSArray<NSString *> *)lines;
+ (void)setLineMap:(NSDictionary<NSString *, NSString *> *)lineMap;
+ (void)fetchSubscription:(NSString *)URLString
               completion:(void (^)(NSArray<NSString *> * _Nullable lines, NSString * _Nullable errorMessage))completion;
+ (NSArray<NSString *> *)parseSubscriptionText:(NSString *)text;
+ (NSDictionary<NSString *, NSString *> *)parseSubscriptionMap:(NSString *)text;

@end

NS_ASSUME_NONNULL_END
