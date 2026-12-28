#import "TVVPNCore.h"
#import "TVSubscription.h"
#import "Libbox.h"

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

static NSString *const kTVProxyTag = @"proxy";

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

static BOOL TVParseHostPort(NSString *hostPort, NSString **outHost, NSInteger *outPort) {
    if (hostPort.length == 0) return NO;
    NSString *host = nil;
    NSInteger port = 0;
    if ([hostPort hasPrefix:@"["]) {
        NSRange close = [hostPort rangeOfString:@"]:"];
        if (close.location == NSNotFound) return NO;
        host = [hostPort substringWithRange:NSMakeRange(1, close.location - 1)];
        port = [[hostPort substringFromIndex:close.location + 2] integerValue];
    } else {
        NSRange colon = [hostPort rangeOfString:@":" options:NSBackwardsSearch];
        if (colon.location == NSNotFound) return NO;
        host = [hostPort substringToIndex:colon.location];
        port = [[hostPort substringFromIndex:colon.location + 1] integerValue];
    }
    host = host.stringByRemovingPercentEncoding ?: host;
    if (host.length == 0 || port <= 0 || port > 65535) return NO;
    if (outHost) *outHost = host;
    if (outPort) *outPort = port;
    return YES;
}

static NSDictionary *TVHysteria2OutboundFromURI(NSString *uri, NSError **error) {
    NSString *body = nil;
    if ([uri hasPrefix:@"hysteria2://"]) body = [uri substringFromIndex:@"hysteria2://".length];
    else if ([uri hasPrefix:@"hy2://"]) body = [uri substringFromIndex:@"hy2://".length];
    if (body == nil) return nil;

    NSRange hashRange = [body rangeOfString:@"#"];
    if (hashRange.location != NSNotFound) body = [body substringToIndex:hashRange.location];
    NSString *query = nil;
    NSRange queryRange = [body rangeOfString:@"?"];
    if (queryRange.location != NSNotFound) {
        query = [body substringFromIndex:queryRange.location + 1];
        body = [body substringToIndex:queryRange.location];
    }
    NSRange atRange = [body rangeOfString:@"@" options:NSBackwardsSearch];
    if (atRange.location == NSNotFound) {
        if (error) *error = [NSError errorWithDomain:@"TrollVPN" code:2101 userInfo:@{NSLocalizedDescriptionKey: @"Hysteria2 线路缺少密码段"}];
        return nil;
    }
    NSString *rawPassword = [body substringToIndex:atRange.location];
    NSString *password = rawPassword.stringByRemovingPercentEncoding ?: rawPassword;
    NSString *hostPort = [body substringFromIndex:atRange.location + 1];
    NSString *host = nil;
    NSInteger port = 0;
    if (password.length == 0 || !TVParseHostPort(hostPort, &host, &port)) {
        if (error) *error = [NSError errorWithDomain:@"TrollVPN" code:2102 userInfo:@{NSLocalizedDescriptionKey: @"Hysteria2 线路缺少完整的服务器、端口或密码"}];
        return nil;
    }

    NSDictionary<NSString *, NSString *> *params = query.length > 0 ? TVParseQuery(query) : @{};
    NSMutableDictionary<NSString *, NSString *> *low = [NSMutableDictionary dictionary];
    for (NSString *key in params) low[key.lowercaseString] = params[key];
    NSString *sni = low[@"sni"].length > 0 ? low[@"sni"] : low[@"peer"];
    NSString *insecureRaw = (low[@"insecure"] ?: low[@"allowinsecure"] ?: low[@"allow_insecure"] ?: @"").lowercaseString;
    BOOL insecure = [insecureRaw isEqualToString:@"1"] || [insecureRaw isEqualToString:@"true"] || [insecureRaw isEqualToString:@"yes"];

    NSMutableDictionary *outbound = [@{
        @"type": @"hysteria2",
        @"tag": kTVProxyTag,
        @"server": host,
        @"server_port": @(port),
        @"password": password,
    } mutableCopy];
    NSMutableDictionary *tls = [@{
        @"enabled": @YES,
        @"server_name": sni.length > 0 ? sni : host,
        @"alpn": @[@"h3"],
    } mutableCopy];
    if (insecure) tls[@"insecure"] = @YES;
    outbound[@"tls"] = tls;

    NSString *obfs = low[@"obfs"];
    if (obfs.length > 0 && ![[obfs lowercaseString] isEqualToString:@"none"]) {
        NSString *obfsPassword = low[@"obfs-password"] ?: low[@"obfs_password"] ?: @"";
        outbound[@"obfs"] = @{@"type": [obfs lowercaseString], @"password": obfsPassword};
    }
    NSInteger upMbps = [(low[@"upmbps"] ?: low[@"up"] ?: @"0") integerValue];
    NSInteger downMbps = [(low[@"downmbps"] ?: low[@"down"] ?: @"0") integerValue];
    if (upMbps > 0) outbound[@"up_mbps"] = @(upMbps);
    if (downMbps > 0) outbound[@"down_mbps"] = @(downMbps);
    NSString *mport = low[@"mport"];
    if (mport.length > 0) {
        NSMutableArray<NSString *> *ranges = [NSMutableArray array];
        for (NSString *part in [mport componentsSeparatedByString:@","]) {
            NSString *converted = [part stringByReplacingOccurrencesOfString:@"-" withString:@":"];
            if (converted.length > 0) [ranges addObject:converted];
        }
        if (ranges.count > 0) outbound[@"server_ports"] = ranges;
    }
    return outbound;
}

static NSDictionary *TVOutboundFromURI(NSString *uri, NSError **error) {
    if ([uri hasPrefix:@"hysteria2://"] || [uri hasPrefix:@"hy2://"]) {
        return TVHysteria2OutboundFromURI(uri, error);
    }
    if (![uri hasPrefix:@"vmess://"]) {
        if (error) *error = [NSError errorWithDomain:@"TrollVPN" code:2001 userInfo:@{NSLocalizedDescriptionKey: @"当前内核映射支持 VMess 与 Hysteria2 线路"}];
        return nil;
    }
    NSString *body = [uri substringFromIndex:@"vmess://".length];
    NSRange queryRange = [body rangeOfString:@"?"];
    NSString *payload = queryRange.location == NSNotFound ? body : [body substringToIndex:queryRange.location];
    NSDictionary<NSString *, NSString *> *params = queryRange.location == NSNotFound ? @{} : TVParseQuery([body substringFromIndex:queryRange.location + 1]);

    NSData *data = TVB64(payload);
    NSString *plain = data != nil ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
    if (plain.length == 0) {
        // Standard vmess://base64(JSON) fallback.
        id object = data != nil ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if ([object isKindOfClass:NSDictionary.class]) {
            NSDictionary *json = object;
            NSString *host = [json[@"add"] isKindOfClass:NSString.class] ? json[@"add"] : nil;
            NSString *uuid = [json[@"id"] isKindOfClass:NSString.class] ? json[@"id"] : nil;
            NSInteger port = [json[@"port"] respondsToSelector:@selector(integerValue)] ? [json[@"port"] integerValue] : 0;
            if (host.length == 0 || uuid.length == 0 || port <= 0) {
                if (error) *error = [NSError errorWithDomain:@"TrollVPN" code:2002 userInfo:@{NSLocalizedDescriptionKey: @"VMess 线路字段解析遇阻"}];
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
        if (error) *error = [NSError errorWithDomain:@"TrollVPN" code:2003 userInfo:@{NSLocalizedDescriptionKey: @"VMess 线路负载解码遇阻"}];
        return nil;
    }

    // Shadowrocket legacy format: base64("method:uuid@host:port")?alterId=..&obfs=websocket&obfsParam=..&path=..&tls=1&peer=..
    NSRange colon = [plain rangeOfString:@":"];
    NSRange at = [plain rangeOfString:@"@" options:NSBackwardsSearch];
    if (colon.location == NSNotFound || at.location == NSNotFound || at.location <= colon.location) {
        if (error) *error = [NSError errorWithDomain:@"TrollVPN" code:2004 userInfo:@{NSLocalizedDescriptionKey: @"VMess 线路 authority 解析遇阻"}];
        return nil;
    }
    NSString *method = [plain substringToIndex:colon.location];
    NSString *uuid = [plain substringWithRange:NSMakeRange(colon.location + 1, at.location - colon.location - 1)];
    NSString *hostPort = [plain substringFromIndex:at.location + 1];
    NSString *host = nil;
    NSInteger port = 0;
    if ([hostPort hasPrefix:@"["]) {
        NSRange close = [hostPort rangeOfString:@"]:"];
        if (close.location == NSNotFound) return nil;
        host = [hostPort substringWithRange:NSMakeRange(1, close.location - 1)];
        port = [[hostPort substringFromIndex:close.location + 2] integerValue];
    } else {
        NSRange lastColon = [hostPort rangeOfString:@":" options:NSBackwardsSearch];
        if (lastColon.location == NSNotFound) return nil;
        host = [hostPort substringToIndex:lastColon.location];
        port = [[hostPort substringFromIndex:lastColon.location + 1] integerValue];
    }
    if (host.length == 0 || uuid.length == 0 || port <= 0) {
        if (error) *error = [NSError errorWithDomain:@"TrollVPN" code:2005 userInfo:@{NSLocalizedDescriptionKey: @"VMess 线路地址字段解析遇阻"}];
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

#pragma mark - Libbox platform bridge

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

@interface TVPlatformBridge : NSObject <LibboxPlatformInterface>
@end
@implementation TVPlatformBridge
- (BOOL)autoDetectInterfaceControl:(int32_t)fd error:(NSError **)error { return NO; }
- (void)clearDNSCache {}
- (BOOL)closeDefaultInterfaceMonitor:(id<LibboxInterfaceUpdateListener>)listener error:(NSError **)error { return YES; }
- (LibboxConnectionOwner *)findConnectionOwner:(int32_t)ipProtocol sourceAddress:(NSString *)sourceAddress sourcePort:(int32_t)sourcePort destinationAddress:(NSString *)destinationAddress destinationPort:(int32_t)destinationPort error:(NSError **)error {
    if (error) *error = [NSError errorWithDomain:@"TrollVPN" code:3005 userInfo:@{NSLocalizedDescriptionKey: @"连接归属查询在进程内代理模式中停用"}];
    return nil;
}
- (id<LibboxNetworkInterfaceIterator>)getInterfaces:(NSError **)error { return [[TVEmptyInterfaceIterator alloc] init]; }
- (BOOL)includeAllNetworks { return NO; }
- (id<LibboxLocalDNSTransport>)localDNSTransport { return nil; }
- (BOOL)openTun:(id<LibboxTunOptions>)options ret0_:(int32_t *)ret0_ error:(NSError **)error {
    if (error) *error = [NSError errorWithDomain:@"TrollVPN" code:3001 userInfo:@{NSLocalizedDescriptionKey: @"进程内代理模式采用 local SOCKS5 入站"}];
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

@interface TVCommandBridge : NSObject <LibboxCommandServerHandler>
@end
@implementation TVCommandBridge
- (LibboxSystemProxyStatus *)getSystemProxyStatus:(NSError **)error { return nil; }
- (BOOL)serviceReload:(NSError **)error { return NO; }
- (BOOL)serviceStop:(NSError **)error { return YES; }
- (BOOL)setSystemProxyEnabled:(BOOL)enabled error:(NSError **)error { return NO; }
- (void)writeDebugMessage:(NSString *)message {
    if (message.length > 0) NSLog(@"[TrollVPN][libbox] %@", message);
}
@end

@interface TVVPNCore ()
@property (nonatomic, strong) LibboxCommandServer *commandServer;
@property (nonatomic, strong) TVPlatformBridge *platformBridge;
@property (nonatomic, strong) TVCommandBridge *commandBridge;
@property (nonatomic, strong) NSString *proxyConfig;
@property (nonatomic, copy, readwrite, nullable) NSString *activeLine;
@property (nonatomic, assign, readwrite, getter=isRunning) BOOL running;
@property (nonatomic, copy, readwrite, nullable) NSString *lastError;
@property (nonatomic, assign) int32_t localPort;
@property (nonatomic, assign, readwrite, getter=isConnecting) BOOL connecting;
@property (nonatomic, assign) NSUInteger operationGeneration;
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

+ (void)setupLibboxOnce {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        LibboxSetupOptions *options = [[LibboxSetupOptions alloc] init];
        NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
        NSString *base = [caches stringByAppendingPathComponent:@"TrollVPN"];
        [[NSFileManager defaultManager] createDirectoryAtPath:base withIntermediateDirectories:YES attributes:nil error:nil];
        options.basePath = base;
        options.workingPath = base;
        options.tempPath = NSTemporaryDirectory();
        options.logMaxLines = 200;
        options.debug = NO;
        NSError *error = nil;
        int32_t commandPort = 0;
        if (!LibboxAvailablePort(20807, &commandPort, &error)) commandPort = 20807;
        options.commandServerListenPort = commandPort;
        options.commandServerSecret = @"trollvpn-local";
        BOOL ok = LibboxSetup(options, &error);
        NSLog(@"[TrollVPN] LibboxSetup ok=%d version=%@ error=%@", ok, LibboxVersion(), error);
    });
}

- (BOOL)startWithLineName:(NSString *)lineName error:(NSError **)error {
    if (self.running) [self stop];
    NSDictionary<NSString *, NSString *> *rawMap = [TVSubscription lineMap];
    NSString *rawURI = rawMap[lineName];
    if (rawURI.length == 0) {
        NSString *msg = @"该线路的原始节点 URI 缺席，请在导入面板重新导入订阅";
        self.lastError = msg;
        if (error) *error = [NSError errorWithDomain:@"TrollVPN" code:1002 userInfo:@{NSLocalizedDescriptionKey: msg}];
        return NO;
    }
    NSError *parseError = nil;
    NSDictionary *outbound = TVOutboundFromURI(rawURI, &parseError);
    if (outbound == nil) {
        NSString *message = parseError.localizedDescription ?: @"VMess 线路字段解析遇阻";
        self.lastError = message;
        if (error) *error = parseError ?: [NSError errorWithDomain:@"TrollVPN" code:2000 userInfo:@{NSLocalizedDescriptionKey: message}];
        return NO;
    }

    [self.class setupLibboxOnce];
    int32_t port = 0;
    NSError *libError = nil;
    if (!LibboxAvailablePort(20808, &port, &libError)) {
        self.lastError = libError.localizedDescription ?: @"本地代理端口分配遇阻";
        if (error) *error = libError ?: [NSError errorWithDomain:@"TrollVPN" code:3002 userInfo:@{NSLocalizedDescriptionKey:self.lastError}];
        return NO;
    }

    NSDictionary *config = @{
        @"log": @{@"level":@"info", @"timestamp":@YES},
        @"dns": @{@"servers": @[@{@"type":@"udp", @"tag":@"dns-local", @"server":@"223.5.5.5"}]},
        @"inbounds": @[@{@"type":@"mixed", @"tag":@"mixed-in", @"listen":@"127.0.0.1", @"listen_port":@(port)}],
        @"outbounds": @[outbound],
        @"route": @{@"final":kTVProxyTag, @"auto_detect_interface":@NO, @"default_domain_resolver":@"dns-local"},
    };
    NSData *configData = [NSJSONSerialization dataWithJSONObject:config options:0 error:&libError];
    if (configData == nil) {
        self.lastError = libError.localizedDescription ?: @"sing-box 配置生成遇阻";
        if (error) *error = libError;
        return NO;
    }
    NSString *configString = [[NSString alloc] initWithData:configData encoding:NSUTF8StringEncoding];
    NSLog(@"[TrollVPN] starting Libbox port=%d line=%@ outbound=%@", port, lineName, outbound);
    self.proxyConfig = configString;

    @try {
        self.platformBridge = [[TVPlatformBridge alloc] init];
        self.commandBridge = [[TVCommandBridge alloc] init];
        self.commandServer = LibboxNewCommandServer(self.commandBridge, self.platformBridge, &libError);
        if (self.commandServer == nil) {
            self.lastError = libError.localizedDescription ?: @"Libbox 服务初始化遇阻";
            if (error) *error = [NSError errorWithDomain:@"TrollVPN" code:3003 userInfo:@{NSLocalizedDescriptionKey:self.lastError}];
            return NO;
        }
        NSError *startError = nil;
        BOOL started = [self.commandServer start:&startError];
        NSLog(@"[TrollVPN] command server start=%d error=%@", started, startError);
        if (!started) {
            self.lastError = startError.localizedDescription ?: @"Libbox 服务启动遇阻";
            if (error) *error = startError;
            [self.commandServer close];
            self.commandServer = nil;
            return NO;
        }
        NSError *reloadError = nil;
        LibboxOverrideOptions *overrides = [[LibboxOverrideOptions alloc] init];
        overrides.autoRedirect = NO;
        overrides.includePackage = [[TVEmptyStringIterator alloc] init];
        overrides.excludePackage = [[TVEmptyStringIterator alloc] init];
        BOOL loaded = [self.commandServer startOrReloadService:configString options:overrides error:&reloadError];
        NSLog(@"[TrollVPN] startOrReloadService=%d error=%@", loaded, reloadError);
        if (!loaded) {
            self.lastError = reloadError.localizedDescription ?: @"sing-box 配置加载遇阻";
            if (error) *error = reloadError;
            [self.commandServer close];
            self.commandServer = nil;
            return NO;
        }
    } @catch (NSException *exception) {
        self.lastError = exception.reason ?: exception.name;
        if (self.commandServer != nil) {
            [self.commandServer close];
            self.commandServer = nil;
        }
        if (error) *error = [NSError errorWithDomain:@"TrollVPN" code:3004 userInfo:@{NSLocalizedDescriptionKey:self.lastError}];
        return NO;
    }

    // Point PerAppProxy's in-process capture layer at our loopback mixed port.
    PPPSettings *settings = [PPPSettings shared];
    PPPProxyProfile *profile = [PPPProxyProfile blank];
    profile.identifier = @"trollvpn-local";
    profile.type = PPPProxyTypeSOCKS5;
    profile.host = @"127.0.0.1";
    profile.port = port;
    profile.username = @"";
    profile.password = @"";
    settings.profiles = [NSMutableArray arrayWithObject:profile];
    settings.activeIndex = 0;
    settings.enabled = YES;
    settings.socketHookEnabled = YES;
    settings.blockQUIC = YES;
    settings.videoRelayEnabled = NO;
    settings.verboseLogging = NO;
    [settings publish];
    PPPSocketHookInvalidateCache();

    self.activeLine = lineName;
    self.running = YES;
    self.localPort = port;
    self.lastError = nil;
    NSLog(@"[TrollVPN] started line=%@ local-port=%d", lineName, port);
    return YES;
}

- (void)stop {
    PPPSettings *settings = [PPPSettings shared];
    settings.enabled = NO;
    settings.socketHookEnabled = NO;
    [settings publish];
    PPPSocketHookInvalidateCache();
    @try {
        if (self.commandServer != nil) {
            NSError *error = nil;
            [self.commandServer closeService:&error];
            [self.commandServer close];
            NSLog(@"[TrollVPN] Libbox closeService error=%@", error);
        }
    } @catch (NSException *exception) {
        NSLog(@"[TrollVPN] stop exception=%@", exception);
    }
    self.commandServer = nil;
    self.running = NO;
    self.activeLine = nil;
    self.localPort = 0;
    self.connecting = NO;
    self.operationGeneration += 1;
    NSLog(@"[TrollVPN] stopped");
}

- (void)connectLine:(NSString *)lineName completion:(void (^)(BOOL, NSString *))completion {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.connecting) {
            if (completion) completion(NO, @"正在连接中，请稍候");
            return;
        }
        NSError *error = nil;
        BOOL started = [self startWithLineName:lineName error:&error];
        if (!started) {
            self.connecting = NO;
            if (completion) completion(NO, error.localizedDescription ?: @"内核启动遇阻");
            return;
        }
        self.connecting = YES;
        NSUInteger generation = ++self.operationGeneration;
        int32_t port = self.localPort;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (generation != self.operationGeneration) return;
            NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
            cfg.timeoutIntervalForRequest = 8.0;
            cfg.timeoutIntervalForResource = 10.0;
            cfg.connectionProxyDictionary = @{
                @"HTTPEnable": @YES, @"HTTPProxy": @"127.0.0.1", @"HTTPPort": @(port),
                @"HTTPSEnable": @YES, @"HTTPSProxy": @"127.0.0.1", @"HTTPSPort": @(port),
            };
            NSURLSession *session = [NSURLSession sessionWithConfiguration:cfg];
            NSURL *url = [NSURL URLWithString:@"http://www.gstatic.com/generate_204"];
            [[session dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *reqError) {
                NSInteger code = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
                BOOL ok = reqError == nil && (code == 204 || code == 200);
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (generation != self.operationGeneration) return;
                    self.connecting = NO;
                    if (ok) {
                        if (completion) completion(YES, @"连接成功");
                    } else {
                        [self stop];
                        NSString *message = reqError.localizedDescription ?: [NSString stringWithFormat:@"线路不可用（HTTP %ld）", (long)code];
                        self.lastError = message;
                        if (completion) completion(NO, message);
                    }
                });
            }] resume];
        });
    });
}

+ (BOOL)hostPortForURI:(NSString *)uri host:(NSString **)outHost port:(NSInteger *)outPort {
    if ([uri hasPrefix:@"hysteria2://"] || [uri hasPrefix:@"hy2://"]) {
        NSString *body = [uri hasPrefix:@"hysteria2://"] ? [uri substringFromIndex:@"hysteria2://".length] : [uri substringFromIndex:@"hy2://".length];
        NSRange hash = [body rangeOfString:@"#"];
        if (hash.location != NSNotFound) body = [body substringToIndex:hash.location];
        NSRange q = [body rangeOfString:@"?"];
        if (q.location != NSNotFound) body = [body substringToIndex:q.location];
        NSRange at = [body rangeOfString:@"@" options:NSBackwardsSearch];
        if (at.location == NSNotFound) return NO;
        return TVParseHostPort([body substringFromIndex:at.location + 1], outHost, outPort);
    }
    if (![uri hasPrefix:@"vmess://"]) return NO;
    NSString *body = [uri substringFromIndex:8];
    NSRange q = [body rangeOfString:@"?"];
    NSString *payload = q.location == NSNotFound ? body : [body substringToIndex:q.location];
    NSString *plain = nil;
    NSData *data = TVB64(payload);
    if (data != nil) plain = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (plain.length == 0) return NO;
    NSRange colon = [plain rangeOfString:@":"];
    NSRange at = [plain rangeOfString:@"@" options:NSBackwardsSearch];
    if (colon.location == NSNotFound || at.location == NSNotFound) return NO;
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
    BOOL isHysteria2 = [raw hasPrefix:@"hysteria2://"] || [raw hasPrefix:@"hy2://"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL reachable = NO;
        NSString *host = nil; NSInteger port = 0;
        if (raw.length > 0 && [self hostPortForURI:raw host:&host port:&port]) {
            struct addrinfo hints = {0}; hints.ai_family = AF_UNSPEC; hints.ai_socktype = isHysteria2 ? SOCK_DGRAM : SOCK_STREAM;
            struct addrinfo *res = NULL;
            if (getaddrinfo(host.UTF8String, [@(port) stringValue].UTF8String, &hints, &res) == 0 && res != NULL) {
                if (isHysteria2) {
                    // Hysteria2 is QUIC/UDP: a TCP connect probe would always show red.
                    // Mark reachable on DNS resolution; the connect button performs the real proxy test.
                    reachable = YES;
                } else {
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
                }
                freeaddrinfo(res);
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(reachable); });
    });
}

@end
