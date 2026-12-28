#import "TVVPNCore.h"
#import "TVSubscription.h"

#import "PPPAVRelay.h"
#import "PPPCrashGuard.h"
#import "PPPProxyEngine.h"
#import "PPPRuntimeConfig.h"
#import "PPPSettings.h"
#import "PPPSocketHook.h"

#import <UIKit/UIKit.h>
#import <sys/socket.h>
#import <netdb.h>
#import <fcntl.h>
#import <sys/select.h>
#import <errno.h>
#import <unistd.h>

static NSString *const kTVHelperBase = @"http://127.0.0.1:18999";
static const int32_t kTVLocalProxyPort = 20808;

@interface TVVPNCore ()
@property (nonatomic, assign) NSUInteger operationGeneration;
@property (nonatomic, copy, readwrite, nullable) NSString *activeLine;
@property (nonatomic, assign, readwrite, getter=isRunning) BOOL running;
@property (nonatomic, assign, readwrite, getter=isConnecting) BOOL connecting;
@property (nonatomic, copy, readwrite, nullable) NSString *lastError;
@property (nonatomic, copy) NSString *proxyURI;
@property (nonatomic, assign) int32_t helperPort;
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

+ (void)prepareRuntime {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        @try {
            PPPCrashGuardInstall();
            [[PPPSettings shared] reload];
            [PPPProxyEngine install];
            [PPPSocketHook install];
            PPPAVRelayInstall();
            NSLog(@"[TrollVPN] PerAppProxy hooks installed");
        } @catch (NSException *exception) {
            NSLog(@"[TrollVPN] hook install exception: %@", exception);
        }
    });
}

- (instancetype)init {
    self = [super init];
    if (self) {
        [TVVPNCore prepareRuntime];
    }
    return self;
}

- (NSURLSession *)plainSessionWithTimeout:(NSTimeInterval)timeout {
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.timeoutIntervalForRequest = timeout;
    cfg.timeoutIntervalForResource = timeout + 2.0;
    return [NSURLSession sessionWithConfiguration:cfg];
}

- (void)setProxyCaptureEnabled:(BOOL)enabled {
    PPPSettings *settings = [PPPSettings shared];
    if (enabled) {
        PPPProxyProfile *profile = [PPPProxyProfile blank];
        profile.identifier = @"trollvpn-helper";
        profile.type = PPPProxyTypeSOCKS5;
        profile.host = @"127.0.0.1";
        profile.port = self.helperPort > 0 ? self.helperPort : kTVLocalProxyPort;
        settings.profiles = [NSMutableArray arrayWithObject:profile];
        settings.activeIndex = 0;
        settings.enabled = YES;
        settings.socketHookEnabled = YES;
        settings.blockQUIC = YES;
        settings.videoRelayEnabled = NO;
        settings.verboseLogging = NO;
    } else {
        settings.enabled = NO;
        settings.socketHookEnabled = NO;
    }
    [settings publish];
    PPPSocketHookInvalidateCache();
}

- (void)checkHelperHealth:(void (^)(BOOL healthy))completion {
    NSURL *url = [NSURL URLWithString:[kTVHelperBase stringByAppendingString:@"/health"]];
    [[[self plainSessionWithTimeout:1.0] dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger code = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(error == nil && code == 200); });
    }] resume];
}

- (void)ensureHelperWithGeneration:(NSUInteger)generation completion:(void (^)(BOOL ready))completion {
    [self checkHelperHealth:^(BOOL healthy) {
        if (generation != self.operationGeneration) return;
        if (healthy) { if (completion) completion(YES); return; }
        NSURL *wake = [NSURL URLWithString:@"trollvpnhelper://start"];
        dispatch_async(dispatch_get_main_queue(), ^{
            [UIApplication.sharedApplication openURL:wake options:@{} completionHandler:^(BOOL success) {
                NSLog(@"[TrollVPN] wake helper openURL success=%d", success ? 1 : 0);
            }];
        });
        [self pollHelperWithGeneration:generation attempt:0 completion:completion];
    }];
}

- (void)pollHelperWithGeneration:(NSUInteger)generation attempt:(NSInteger)attempt completion:(void (^)(BOOL))completion {
    if (generation != self.operationGeneration) return;
    if (attempt >= 30) { if (completion) completion(NO); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (generation != self.operationGeneration) return;
        [self checkHelperHealth:^(BOOL healthy) {
            if (generation != self.operationGeneration) return;
            if (healthy) { if (completion) completion(YES); }
            else [self pollHelperWithGeneration:generation attempt:attempt + 1 completion:completion];
        }];
    });
}

- (void)connectLine:(NSString *)lineName completion:(void (^)(BOOL, NSString *))completion {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.connecting) {
            if (completion) completion(NO, @"正在连接中，请稍候");
            return;
        }
        NSDictionary<NSString *, NSString *> *map = [TVSubscription lineMap];
        NSString *rawURI = map[lineName];
        if (rawURI.length == 0) {
            self.lastError = @"该线路的原始节点 URI 缺席，请在导入面板重新导入订阅";
            if (completion) completion(NO, self.lastError);
            return;
        }
        self.connecting = YES;
        self.lastError = nil;
        self.proxyURI = rawURI;
        NSUInteger generation = ++self.operationGeneration;

        // Make sure any previous helper service is stopped before a fresh start.
        [self setProxyCaptureEnabled:NO];
        [self postHelperPath:@"/stop" body:nil completion:^(BOOL stopped) {
            if (generation != self.operationGeneration) return;
            [self ensureHelperWithGeneration:generation completion:^(BOOL ready) {
                if (generation != self.operationGeneration) return;
                if (!ready) {
                    self.connecting = NO;
                    self.lastError = @"TrollVPN Helper 未运行；请确认已用巨魔安装并打开过一次 Helper";
                    if (completion) completion(NO, self.lastError);
                    return;
                }
                NSDictionary *payload = @{@"line":lineName, @"uri":rawURI};
                [self postHelperPath:@"/start" body:payload completion:^(BOOL started) {
                    if (generation != self.operationGeneration) return;
                    if (!started) {
                        self.connecting = NO;
                        self.lastError = @"Helper 启动 sing-box 遇阻";
                        if (completion) completion(NO, self.lastError);
                        return;
                    }
                    self.helperPort = kTVLocalProxyPort;
                    [self setProxyCaptureEnabled:YES];
                    self.activeLine = lineName;
                    self.running = YES;
                    // Verify through the helper's local mixed port.
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        if (generation != self.operationGeneration) return;
                        [self verifyProxyWithGeneration:generation completion:completion];
                    });
                }];
            }];
        }];
    });
}

- (void)postHelperPath:(NSString *)path body:(NSDictionary *)body completion:(void (^)(BOOL ok))completion {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:[kTVHelperBase stringByAppendingString:path]]];
    request.HTTPMethod = @"POST";
    request.timeoutInterval = 15.0;
    if (body != nil) {
        request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
        [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    }
    [[[self plainSessionWithTimeout:15.0] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger code = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        BOOL ok = error == nil && code == 200;
        if (ok && data.length > 0) {
            id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([json isKindOfClass:NSDictionary.class] && [json[@"ok"] isKindOfClass:NSNumber.class]) ok = [json[@"ok"] boolValue];
        }
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(ok); });
    }] resume];
}

- (void)verifyProxyWithGeneration:(NSUInteger)generation completion:(void (^)(BOOL, NSString *))completion {
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.timeoutIntervalForRequest = 8.0;
    cfg.timeoutIntervalForResource = 10.0;
    cfg.connectionProxyDictionary = @{
        @"HTTPEnable": @YES, @"HTTPProxy": @"127.0.0.1", @"HTTPPort": @(self.helperPort),
        @"HTTPSEnable": @YES, @"HTTPSProxy": @"127.0.0.1", @"HTTPSPort": @(self.helperPort),
    };
    NSURL *url = [NSURL URLWithString:@"http://www.gstatic.com/generate_204"];
    [[[NSURLSession sessionWithConfiguration:cfg] dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger code = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        BOOL ok = error == nil && (code == 204 || code == 200);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (generation != self.operationGeneration) return;
            self.connecting = NO;
            if (ok) {
                if (completion) completion(YES, @"连接成功");
            } else {
                NSString *message = error.localizedDescription ?: [NSString stringWithFormat:@"线路不可用（HTTP %ld）", (long)code];
                [self stop];
                self.lastError = message;
                if (completion) completion(NO, message);
            }
        });
    }] resume];
}

- (void)stop {
    self.operationGeneration += 1;
    self.connecting = NO;
    self.running = NO;
    self.activeLine = nil;
    [self setProxyCaptureEnabled:NO];
    [self postHelperPath:@"/stop" body:nil completion:nil];
    NSLog(@"[TrollVPN] stopped client-side; helper stop requested");
}

+ (BOOL)hostPortForURI:(NSString *)uri host:(NSString **)outHost port:(NSInteger *)outPort {
    if (![uri hasPrefix:@"vmess://"]) return NO;
    NSString *body = [uri substringFromIndex:8];
    NSRange q = [body rangeOfString:@"?"];
    NSString *payload = q.location == NSNotFound ? body : [body substringToIndex:q.location];
    NSString *v = [payload stringByReplacingOccurrencesOfString:@"-" withString:@"+"];
    v = [v stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
    while (v.length % 4 != 0) v = [v stringByAppendingString:@"="];
    NSData *data = [[NSData alloc] initWithBase64EncodedString:v options:0];
    NSString *plain = data != nil ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
    if (plain.length == 0) return NO;
    NSRange at = [plain rangeOfString:@"@" options:NSBackwardsSearch];
    if (at.location == NSNotFound) return NO;
    NSString *hostPort = [plain substringFromIndex:at.location + 1];
    NSString *host = nil; NSInteger port = 0;
    if ([hostPort hasPrefix:@"["]) {
        NSRange close = [hostPort rangeOfString:@"]:"];
        if (close.location == NSNotFound) return NO;
        host = [hostPort substringWithRange:NSMakeRange(1, close.location - 1)];
        port = [[hostPort substringFromIndex:close.location + 2] integerValue];
    } else {
        NSRange c = [hostPort rangeOfString:@":" options:NSBackwardsSearch];
        if (c.location == NSNotFound) return NO;
        host = [hostPort substringToIndex:c.location];
        port = [[hostPort substringFromIndex:c.location + 1] integerValue];
    }
    if (host.length == 0 || port <= 0) return NO;
    if (outHost) *outHost = host; if (outPort) *outPort = port;
    return YES;
}

+ (void)probeLineNamed:(NSString *)lineName completion:(void (^)(BOOL))completion {
    NSDictionary<NSString *, NSString *> *map = [TVSubscription lineMap];
    NSString *raw = map[lineName];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL reachable = NO; NSString *host = nil; NSInteger port = 0;
        if (raw.length > 0 && [self hostPortForURI:raw host:&host port:&port]) {
            struct addrinfo hints = {0}; hints.ai_family = AF_UNSPEC; hints.ai_socktype = SOCK_STREAM;
            struct addrinfo *res = NULL;
            if (getaddrinfo(host.UTF8String, [@(port) stringValue].UTF8String, &hints, &res) == 0 && res != NULL) {
                int fd = socket(res->ai_family, res->ai_socktype, res->ai_protocol);
                if (fd >= 0) {
                    int flags = fcntl(fd, F_GETFL, 0); fcntl(fd, F_SETFL, flags | O_NONBLOCK);
                    int rc = connect(fd, res->ai_addr, res->ai_addrlen);
                    if (rc == 0) reachable = YES;
                    else if (errno == EINPROGRESS) {
                        fd_set wfds; FD_ZERO(&wfds); FD_SET(fd, &wfds);
                        struct timeval tv = { .tv_sec = 3, .tv_usec = 0 };
                        if (select(fd + 1, NULL, &wfds, NULL, &tv) > 0) {
                            int soerr = 0; socklen_t len = sizeof(soerr);
                            if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &soerr, &len) == 0 && soerr == 0) reachable = YES;
                        }
                    }
                    close(fd);
                }
                freeaddrinfo(res);
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(reachable); });
    });
}

@end
