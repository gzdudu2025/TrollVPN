#import "TVHelperHTTP.h"
#import "TVHelperProxy.h"
#import <arpa/inet.h>
#import <netinet/in.h>
#import <sys/socket.h>
#import <sys/time.h>
#import <unistd.h>
#import <errno.h>
#import <string.h>

@interface TVHelperHTTP ()
@property (nonatomic, assign) int listenFD;
@property (nonatomic, assign) uint16_t port;
@end

@implementation TVHelperHTTP

+ (instancetype)shared {
    static TVHelperHTTP *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ instance = [[TVHelperHTTP alloc] init]; });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) { _listenFD = -1; }
    return self;
}

static void TVSendHTTP(int fd, int status, NSString *jsonBody) {
    NSData *body = [jsonBody dataUsingEncoding:NSUTF8StringEncoding] ?: [NSData data];
    NSString *reason = status == 200 ? @"OK" : (status == 404 ? @"Not Found" : @"Bad Request");
    NSString *header = [NSString stringWithFormat:@"HTTP/1.1 %d %@\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: %lu\r\nConnection: close\r\n\r\n", status, reason, (unsigned long)body.length];
    NSMutableData *response = [[header dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
    [response appendData:body];
    const uint8_t *bytes = response.bytes;
    NSUInteger remaining = response.length;
    while (remaining > 0) {
        ssize_t written = send(fd, bytes, remaining, 0);
        if (written <= 0) break;
        bytes += written; remaining -= (NSUInteger)written;
    }
    close(fd);
}

static NSString *TVJSONString(id object) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:object options:0 error:nil];
    return data != nil ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : @"{\"ok\":false}";
}

- (void)handleClient:(int)clientFD {
    struct timeval tv = { .tv_sec = 5, .tv_usec = 0 };
    setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    NSMutableData *buffer = [NSMutableData data];
    NSData *marker = [@"\r\n\r\n" dataUsingEncoding:NSUTF8StringEncoding];
    NSRange headerRange = NSMakeRange(NSNotFound, 0);
    uint8_t chunk[4096];
    while (headerRange.location == NSNotFound && buffer.length < 1024 * 1024) {
        ssize_t n = recv(clientFD, chunk, sizeof(chunk), 0);
        if (n <= 0) break;
        [buffer appendBytes:chunk length:(NSUInteger)n];
        headerRange = [buffer rangeOfData:marker options:0 range:NSMakeRange(0, buffer.length)];
    }
    if (headerRange.location == NSNotFound) { TVSendHTTP(clientFD, 400, @"{\"ok\":false,\"error\":\"bad request\"}"); return; }
    NSData *headerData = [buffer subdataWithRange:NSMakeRange(0, headerRange.location)];
    NSString *header = [[NSString alloc] initWithData:headerData encoding:NSUTF8StringEncoding];
    NSArray<NSString *> *lines = [header componentsSeparatedByString:@"\r\n"];
    NSArray<NSString *> *requestLine = [lines.firstObject componentsSeparatedByString:@" "];
    if (requestLine.count < 2) { TVSendHTTP(clientFD, 400, @"{\"ok\":false,\"error\":\"bad request\"}"); return; }
    NSString *method = requestLine[0];
    NSString *path = requestLine[1];
    NSUInteger contentLength = 0;
    for (NSString *line in lines) {
        if ([line.lowercaseString hasPrefix:@"content-length:"]) {
            contentLength = (NSUInteger)[[line substringFromIndex:15] integerValue];
        }
    }
    if (contentLength > 1024 * 1024) { TVSendHTTP(clientFD, 400, @"{\"ok\":false,\"error\":\"body too large\"}"); return; }
    NSUInteger bodyStart = headerRange.location + headerRange.length;
    while (buffer.length < bodyStart + contentLength) {
        ssize_t n = recv(clientFD, chunk, sizeof(chunk), 0);
        if (n <= 0) break;
        [buffer appendBytes:chunk length:(NSUInteger)n];
    }
    NSData *body = buffer.length >= bodyStart ? [buffer subdataWithRange:NSMakeRange(bodyStart, MIN(contentLength, buffer.length - bodyStart))] : [NSData data];

    if ([method isEqualToString:@"GET"] && [path isEqualToString:@"/health"]) {
        TVHelperProxy *proxy = [TVHelperProxy shared];
        NSString *json = TVJSONString(@{@"ok":@YES, @"running":@(proxy.isRunning), @"line":proxy.activeLine ?: @"", @"port":@(proxy.localPort)});
        TVSendHTTP(clientFD, 200, json);
        return;
    }
    if ([method isEqualToString:@"POST"] && [path isEqualToString:@"/stop"]) {
        dispatch_sync(dispatch_get_main_queue(), ^{ [[TVHelperProxy shared] stop]; });
        TVSendHTTP(clientFD, 200, @"{\"ok\":true}");
        return;
    }
    if ([method isEqualToString:@"POST"] && [path isEqualToString:@"/start"]) {
        id object = [NSJSONSerialization JSONObjectWithData:body options:0 error:nil];
        NSDictionary *dict = [object isKindOfClass:NSDictionary.class] ? object : nil;
        NSString *line = [dict[@"line"] isKindOfClass:NSString.class] ? dict[@"line"] : nil;
        NSString *uri = [dict[@"uri"] isKindOfClass:NSString.class] ? dict[@"uri"] : nil;
        if (![line isKindOfClass:NSString.class] || ![uri isKindOfClass:NSString.class] || line.length == 0 || uri.length == 0) {
            TVSendHTTP(clientFD, 400, @"{\"ok\":false,\"error\":\"line/uri missing\"}");
            return;
        }
        __block BOOL ok = NO; __block NSString *message = @"";
        dispatch_sync(dispatch_get_main_queue(), ^{
            NSError *error = nil;
            ok = [[TVHelperProxy shared] startWithLineName:line uri:uri error:&error];
            if (!ok) message = error.localizedDescription ?: @"start failed";
        });
        NSString *json = TVJSONString(@{@"ok":@(ok), @"message":message, @"port":@(ok ? 20808 : 0)});
        TVSendHTTP(clientFD, ok ? 200 : 500, json);
        return;
    }
    TVSendHTTP(clientFD, 404, @"{\"ok\":false,\"error\":\"not found\"}");
}

- (BOOL)startOnPort:(uint16_t)port {
    if (self.listenFD >= 0) return YES;
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) { NSLog(@"[TrollVPNHelper] socket error=%d", errno); return NO; }
    int yes = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(port);
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0 || listen(fd, 16) != 0) {
        NSLog(@"[TrollVPNHelper] bind/listen port=%u error=%d", port, errno);
        close(fd);
        return NO;
    }
    self.listenFD = fd;
    self.port = port;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        while (1) {
            int client = accept(fd, NULL, NULL);
            if (client < 0) {
                if (errno == EINTR) continue;
                break;
            }
            @autoreleasepool { [self handleClient:client]; }
        }
    });
    NSLog(@"[TrollVPNHelper] HTTP server listening on 127.0.0.1:%u", port);
    return YES;
}
@end
