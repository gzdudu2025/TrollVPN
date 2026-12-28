#import "TVVPNCore.h"

@interface TVVPNCore ()
@property (nonatomic, copy, readwrite, nullable) NSString *activeLine;
@property (nonatomic, assign, readwrite, getter=isRunning) BOOL running;
@end

@implementation TVVPNCore

+ (instancetype)shared {
    static TVVPNCore *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[TVVPNCore alloc] init];
    });
    return instance;
}

- (BOOL)startWithLineName:(NSString *)lineName error:(NSError **)error {
    self.activeLine = lineName;
    self.running = NO;
    NSString *message = @"代理内核待接入：下一阶段接入 Libbox（sing-box）运行时与 socket 流量接管";
    if (error != NULL) {
        *error = [NSError errorWithDomain:@"TrollVPN"
                                     code:1001
                                 userInfo:@{NSLocalizedDescriptionKey: message}];
    }
    NSLog(@"[TrollVPN] %@", message);
    return NO;
}

- (void)stop {
    self.running = NO;
    self.activeLine = nil;
    NSLog(@"[TrollVPN] stop requested (core stage pending)");
}

@end
