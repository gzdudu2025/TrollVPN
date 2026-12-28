#import "TVHelperProxy.h"
#import "Libbox.h"
#import <Foundation/Foundation.h>

static NSString *const kTVProxyTag = @"proxy";
static const int32_t kTVHelperLocalPort = 20808;

static NSData *TVB64(NSString *string) {
    NSString *v = [string stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    v = [v stringByReplacingOccurrencesOfString:@"-" withString:@"+"];
    v = [v stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
    while (v.length % 4 != 0) v = [v stringByAppendingString:@"="];
    return [[NSData alloc] initWithBase64EncodedString:v options:0];
}

static NSDictionary<NSString *, NSString *> *TVParseQuery(NSString *query) {
    NSMutableDictionary<NSString *, NSString *> *params = [NSMutableDictionary dictionary];
    for (NSString *item in [query componentsSeparatedByString:@"&"]) {
        NSArray<NSString *> *pair = [item componentsSeparatedByString:@"="];
        if (pair.count < 2) continue;
        NSString *key = pair.firstObject;
        NSString *raw = [item substringFromIndex:key.length + 1];
        NSString *decoded = [raw stringByRemovingPercentEncoding];
        params[key] = decoded.length > 0 ? decoded : raw;
    }
    return params;
}

static NSDictionary *TVOutboundFromURI(NSString *uri, NSError **error) {
    if (![uri hasPrefix:@"vmess://"]) {
        if (error) *error = [NSError errorWithDomain:@"TrollVPNHelper" code:2001 userInfo:@{NSLocalizedDescriptionKey: @"当前内核映射仅支持 VMess 线路"}];
        return nil;
    }
    NSString *body = [uri substringFromIndex:@"vmess://".length];
    NSRange queryRange = [body rangeOfString:@"?"];
    NSString *payload = queryRange.location == NSNotFound ? body : [body substringToIndex:queryRange.location];
    NSDictionary<NSString *, NSString *> *params = queryRange.location == NSNotFound ? @{} : TVParseQuery([body substringFromIndex:queryRange.location + 1]);
    NSData *data = TVB64(payload);
    NSString *plain = data != nil ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
    if (plain.length == 0) {
        id object = data != nil ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if ([object isKindOfClass:NSDictionary.class]) {
            NSDictionary *json = object;
            NSString *host = [json[@"add"] isKindOfClass:NSString.class] ? json[@"add"] : nil;
            NSString *uuid = [json[@"id"] isKindOfClass:NSString.class] ? json[@"id"] : nil;
            NSInteger port = [json[@"port"] respondsToSelector:@selector(integerValue)] ? [json[@"port"] integerValue] : 0;
            if (host.length == 0 || uuid.length == 0 || port <= 0) {
                if (error) *error = [NSError errorWithDomain:@"TrollVPNHelper" code:2002 userInfo:@{NSLocalizedDescriptionKey: @"VMess 线路字段解析遇阻"}];
                return nil;
            }
            NSMutableDictionary *outbound = [@{@"type":@"vmess", @"tag":kTVProxyTag, @"server":host, @"server_port":@(port), @"uuid":uuid, @"security":@"auto", @"alter_id":@(0)} mutableCopy];
            NSString *network = [json[@"net"] isKindOfClass:NSString.class] ? json[@"net"] : @"tcp";
            if ([network isEqualToString:@"ws"] || [network isEqualToString:@"websocket"]) {
                NSMutableDictionary *transport = [@{@"type":@"ws"} mutableCopy];
                if ([json[@"path"] isKindOfClass:NSString.class]) transport[@"path"] = json[@"path"];
                if ([json[@"host"] isKindOfClass:NSString.class] && [json[@"host"] length] > 0) transport[@"headers"] = @{@"Host": json[@"host"]};
                outbound[@"transport"] = transport;
            }
            NSString *tls = [json[@"tls"] isKindOfClass:NSString.class] ? json[@"tls"] : @"";
            if ([tls isEqualToString:@"tls"] || [tls boolValue]) {
                NSMutableDictionary *tlsConfig = [@{@"enabled":@YES, @"server_name": ([json[@"sni"] isKindOfClass:NSString.class] && [json[@"sni"] length] > 0 ? json[@"sni"] : host)} mutableCopy];
                outbound[@"tls"] = tlsConfig;
            }
            return outbound;
        }
        if (error) *error = [NSError errorWithDomain:@"TrollVPNHelper" code:2003 userInfo:@{NSLocalizedDescriptionKey: @"VMess 线路负载解码遇阻"}];
        return nil;
    }

    NSRange colon = [plain rangeOfString:@":"];
    NSRange at = [plain rangeOfString:@"@" options:NSBackwardsSearch];
    if (colon.location == NSNotFound || at.location == NSNotFound || at.location <= colon.location) {
        if (error) *error = [NSError errorWithDomain:@"TrollVPNHelper" code:2004 userInfo:@{NSLocalizedDescriptionKey: @"VMess 线路 authority 解析遇阻"}];
        return nil;
    }
    NSString *method = [plain substringToIndex:colon.location];
    NSString *uuid = [plain substringWithRange:NSMakeRange(colon.location + 1, at.location - colon.location - 1)];
    NSString *hostPort = [plain substringFromIndex:at.location + 1];
    NSString *host = nil; NSInteger port = 0;
    if ([hostPort hasPrefix:@"["]) {
        NSRange close = [hostPort rangeOfString:@"]:"];
        if (close.location == NSNotFound) {
            if (error) *error = [NSError errorWithDomain:@"TrollVPNHelper" code:2006 userInfo:@{NSLocalizedDescriptionKey: @"VMess IPv6 地址解析遇阻"}];
            return nil;
        }
        host = [hostPort substringWithRange:NSMakeRange(1, close.location - 1)];
        port = [[hostPort substringFromIndex:close.location + 2] integerValue];
    } else {
        NSRange lastColon = [hostPort rangeOfString:@":" options:NSBackwardsSearch];
        if (lastColon.location == NSNotFound) {
            if (error) *error = [NSError errorWithDomain:@"TrollVPNHelper" code:2007 userInfo:@{NSLocalizedDescriptionKey: @"VMess 端口字段解析遇阻"}];
            return nil;
        }
        host = [hostPort substringToIndex:lastColon.location];
        port = [[hostPort substringFromIndex:lastColon.location + 1] integerValue];
    }
    if (host.length == 0 || uuid.length == 0 || port <= 0) {
        if (error) *error = [NSError errorWithDomain:@"TrollVPNHelper" code:2005 userInfo:@{NSLocalizedDescriptionKey: @"VMess 线路地址字段解析遇阻"}];
        return nil;
    }
    NSMutableDictionary *outbound = [@{@"type":@"vmess", @"tag":kTVProxyTag, @"server":host, @"server_port":@(port), @"uuid":uuid, @"security":method.length > 0 ? method : @"auto", @"alter_id":@([params[@"alterId"] integerValue])} mutableCopy];
    NSString *obfs = params[@"obfs"].lowercaseString ?: @"";
    NSString *transportType = @"tcp";
    if ([obfs isEqualToString:@"websocket"] || [obfs isEqualToString:@"ws"]) transportType = @"ws";
    else if ([obfs isEqualToString:@"grpc"]) transportType = @"grpc";
    else if ([obfs isEqualToString:@"http"] || [obfs isEqualToString:@"h2"]) transportType = @"http";
    if (![transportType isEqualToString:@"tcp"]) {
        NSMutableDictionary *transport = [@{@"type":transportType} mutableCopy];
        NSString *path = params[@"path"];
        if (path.length > 0 && ![path hasPrefix:@"%"]) transport[@"path"] = path;
        else if (path.length > 0) transport[@"path"] = path.stringByRemovingPercentEncoding ?: @"/";
        NSString *obfsParam = params[@"obfsParam"];
        if (obfsParam.length > 0 && [transportType isEqualToString:@"ws"]) transport[@"headers"] = @{@"Host": obfsParam};
        if (obfsParam.length > 0 && [transportType isEqualToString:@"grpc"]) transport[@"service_name"] = obfsParam;
        outbound[@"transport"] = transport;
    }
    NSString *tlsValue = params[@"tls"].lowercaseString ?: @"";
    NSString *peer = params[@"peer"] ?: params[@"sni"];
    BOOL tlsEnabled = [tlsValue isEqualToString:@"1"] || [tlsValue isEqualToString:@"true"] || [params[@"security"] isEqualToString:@"tls"];
    if (!tlsEnabled && port == 443 && params[@"peer"].length > 0) tlsEnabled = YES;
    if (tlsEnabled) {
        NSMutableDictionary *tls = [@{@"enabled":@YES} mutableCopy];
        tls[@"server_name"] = peer.length > 0 ? peer : (params[@"obfsParam"].length > 0 ? params[@"obfsParam"] : host);
        outbound[@"tls"] = tls;
    }
    return outbound;
}

@interface TVEmptyInterfaceIterator : NSObject <LibboxNetworkInterfaceIterator>
@end
@implementation TVEmptyInterfaceIterator
- (BOOL)hasNext { return NO; }
- (LibboxNetworkInterface *)next { return nil; }
@end

@interface TVEmptyStringIterator : NSObject <LibboxStringIterator>
@end
@implementation TVEmptyStringIterator
- (BOOL)hasNext { return NO; }
- (int32_t)len { return 0; }
- (NSString *)next { return @""; }
@end

@interface TVHelperPlatformBridge : NSObject <LibboxPlatformInterface>
@end
@implementation TVHelperPlatformBridge
- (BOOL)autoDetectInterfaceControl:(int32_t)fd error:(NSError **)error { return NO; }
- (void)clearDNSCache {}
- (BOOL)closeDefaultInterfaceMonitor:(id<LibboxInterfaceUpdateListener>)listener error:(NSError **)error { return YES; }
- (LibboxConnectionOwner *)findConnectionOwner:(int32_t)ipProtocol sourceAddress:(NSString *)sourceAddress sourcePort:(int32_t)sourcePort destinationAddress:(NSString *)destinationAddress destinationPort:(int32_t)destinationPort error:(NSError **)error {
    if (error) *error = [NSError errorWithDomain:@"TrollVPNHelper" code:3005 userInfo:@{NSLocalizedDescriptionKey: @"连接归属查询在 helper 代理模式中停用"}];
    return nil;
}
- (id<LibboxNetworkInterfaceIterator>)getInterfaces:(NSError **)error { return [[TVEmptyInterfaceIterator alloc] init]; }
- (BOOL)includeAllNetworks { return NO; }
- (id<LibboxLocalDNSTransport>)localDNSTransport { return nil; }
- (BOOL)openTun:(id<LibboxTunOptions>)options ret0_:(int32_t *)ret0_ error:(NSError **)error {
    if (error) *error = [NSError errorWithDomain:@"TrollVPNHelper" code:3001 userInfo:@{NSLocalizedDescriptionKey: @"helper 采用 local mixed 入站"}];
    return NO;
}
- (LibboxWIFIState *)readWIFIState { return nil; }
- (BOOL)sendNotification:(LibboxNotification *)notification error:(NSError **)error { return NO; }
- (BOOL)startDefaultInterfaceMonitor:(id<LibboxInterfaceUpdateListener>)listener error:(NSError **)error { return YES; }
- (id<LibboxStringIterator>)systemCertificates { return [[TVEmptyStringIterator alloc] init]; }
- (BOOL)underNetworkExtension { return NO; }
- (BOOL)usePlatformAutoDetectInterfaceControl { return NO; }
- (BOOL)useProcFS { return NO; }
@end

@interface TVHelperCommandBridge : NSObject <LibboxCommandServerHandler>
@end
@implementation TVHelperCommandBridge
- (LibboxSystemProxyStatus *)getSystemProxyStatus:(NSError **)error { return nil; }
- (BOOL)serviceReload:(NSError **)error { return NO; }
- (BOOL)serviceStop:(NSError **)error { return YES; }
- (BOOL)setSystemProxyEnabled:(BOOL)enabled error:(NSError **)error { return NO; }
- (void)writeDebugMessage:(NSString *)message { if (message.length > 0) NSLog(@"[TrollVPNHelper][libbox] %@", message); }
@end

@interface TVHelperProxy ()
@property (nonatomic, strong, nullable) LibboxCommandServer *commandServer;
@property (nonatomic, strong, nullable) TVHelperPlatformBridge *platformBridge;
@property (nonatomic, strong, nullable) TVHelperCommandBridge *commandBridge;
@property (nonatomic, copy, readwrite, nullable) NSString *activeLine;
@property (nonatomic, assign, readwrite, getter=isRunning) BOOL running;
@property (nonatomic, assign, readwrite) int32_t localPort;
@end

@implementation TVHelperProxy
+ (instancetype)shared {
    static TVHelperProxy *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ instance = [[TVHelperProxy alloc] init]; });
    return instance;
}

+ (void)setupLibboxOnce {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        @try {
            LibboxSetupOptions *options = [[LibboxSetupOptions alloc] init];
            NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
            NSString *base = [caches stringByAppendingPathComponent:@"TrollVPNHelper"];
            [[NSFileManager defaultManager] createDirectoryAtPath:base withIntermediateDirectories:YES attributes:nil error:nil];
            options.basePath = base;
            options.workingPath = base;
            options.tempPath = NSTemporaryDirectory();
            options.logMaxLines = 200;
            options.debug = NO;
            NSError *error = nil;
            int32_t commandPort = 0;
            if (!LibboxAvailablePort(20809, &commandPort, &error)) commandPort = 20809;
            options.commandServerListenPort = commandPort;
            options.commandServerSecret = @"trollvpn-helper-local";
            BOOL ok = LibboxSetup(options, &error);
            NSLog(@"[TrollVPNHelper] LibboxSetup ok=%d version=%@ error=%@", ok, LibboxVersion(), error);
        } @catch (NSException *exception) {
            NSLog(@"[TrollVPNHelper] setup exception=%@", exception);
        }
    });
}

- (BOOL)startWithLineName:(NSString *)lineName uri:(NSString *)uri error:(NSError **)error {
    if (self.running) [self stop];
    NSError *parseError = nil;
    NSDictionary *outbound = TVOutboundFromURI(uri, &parseError);
    if (outbound == nil) {
        NSString *message = parseError.localizedDescription ?: @"VMess 线路字段解析遇阻";
        if (error) *error = parseError ?: [NSError errorWithDomain:@"TrollVPNHelper" code:4000 userInfo:@{NSLocalizedDescriptionKey: message}];
        return NO;
    }
    [self.class setupLibboxOnce];
    NSDictionary *config = @{
        @"log": @{@"level":@"info", @"timestamp":@YES},
        @"dns": @{@"servers": @[@{@"type":@"udp", @"tag":@"dns-local", @"server":@"223.5.5.5"}]},
        @"inbounds": @[@{@"type":@"mixed", @"tag":@"mixed-in", @"listen":@"127.0.0.1", @"listen_port":@(kTVHelperLocalPort)}],
        @"outbounds": @[outbound],
        @"route": @{@"final":kTVProxyTag, @"auto_detect_interface":@NO, @"default_domain_resolver":@"dns-local"},
    };
    NSError *jsonError = nil;
    NSData *configData = [NSJSONSerialization dataWithJSONObject:config options:0 error:&jsonError];
    if (configData == nil) {
        if (error) *error = jsonError;
        return NO;
    }
    NSString *configString = [[NSString alloc] initWithData:configData encoding:NSUTF8StringEncoding];
    @try {
        self.platformBridge = [[TVHelperPlatformBridge alloc] init];
        self.commandBridge = [[TVHelperCommandBridge alloc] init];
        NSError *libError = nil;
        self.commandServer = LibboxNewCommandServer(self.commandBridge, self.platformBridge, &libError);
        if (self.commandServer == nil) {
            if (error) *error = libError ?: [NSError errorWithDomain:@"TrollVPNHelper" code:4001 userInfo:@{NSLocalizedDescriptionKey: @"Libbox 服务初始化遇阻"}];
            return NO;
        }
        NSError *startError = nil;
        if (![self.commandServer start:&startError]) {
            if (error) *error = startError;
            [self.commandServer close]; self.commandServer = nil;
            return NO;
        }
        LibboxOverrideOptions *overrides = [[LibboxOverrideOptions alloc] init];
        overrides.autoRedirect = NO;
        overrides.includePackage = [[TVEmptyStringIterator alloc] init];
        overrides.excludePackage = [[TVEmptyStringIterator alloc] init];
        NSError *reloadError = nil;
        if (![self.commandServer startOrReloadService:configString options:overrides error:&reloadError]) {
            if (error) *error = reloadError;
            [self.commandServer close]; self.commandServer = nil;
            return NO;
        }
    } @catch (NSException *exception) {
        if (error) *error = [NSError errorWithDomain:@"TrollVPNHelper" code:4002 userInfo:@{NSLocalizedDescriptionKey: exception.reason ?: exception.name}];
        if (self.commandServer != nil) { [self.commandServer close]; self.commandServer = nil; }
        return NO;
    }
    self.activeLine = lineName;
    self.running = YES;
    self.localPort = kTVHelperLocalPort;
    NSLog(@"[TrollVPNHelper] started line=%@ local-port=%d", lineName, kTVHelperLocalPort);
    return YES;
}

- (void)stop {
    @try {
        if (self.commandServer != nil) {
            NSError *error = nil;
            [self.commandServer closeService:&error];
            [self.commandServer close];
            NSLog(@"[TrollVPNHelper] Libbox closeService error=%@", error);
        }
    } @catch (NSException *exception) {
        NSLog(@"[TrollVPNHelper] stop exception=%@", exception);
    }
    self.commandServer = nil;
    self.running = NO;
    self.activeLine = nil;
    self.localPort = 0;
    NSLog(@"[TrollVPNHelper] stopped");
}
@end
