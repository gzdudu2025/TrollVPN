#import "TVSubscription.h"

static NSString *const kTVSubURLKey = @"TrollVPN.subscriptionURL";
static NSString *const kTVLinesKey = @"TrollVPN.lines";
static NSString *const kTVLineMapKey = @"TrollVPN.lineMap";
static NSString *const kTVSelectedLineKey = @"TrollVPN.selectedLine";
static NSString *const kTVOnboardedKey = @"TrollVPN.onboarded";

static NSString *TVTrim(NSString *string) {
    return [string stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static NSData *TVBase64Decode(NSString *string) {
    NSString *value = TVTrim(string ?: @"");
    if (value.length == 0) return nil;
    value = [value stringByReplacingOccurrencesOfString:@"-" withString:@"+"];
    value = [value stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
    NSRange padding = [value rangeOfString:@"="];
    if (padding.location != NSNotFound) value = [value substringToIndex:padding.location];
    while (value.length % 4 != 0) value = [value stringByAppendingString:@"="];
    return [[NSData alloc] initWithBase64EncodedString:value options:0];
}

static NSString *TVQueryValue(NSString *query, NSArray<NSString *> *keys) {
    for (NSString *item in [query componentsSeparatedByString:@"&"]) {
        NSArray<NSString *> *pair = [item componentsSeparatedByString:@"="];
        if (pair.count < 2) continue;
        NSString *key = pair.firstObject;
        if (![keys containsObject:key]) continue;
        NSString *rawValue = [item substringFromIndex:key.length + 1];
        NSString *decoded = [rawValue stringByRemovingPercentEncoding];
        NSString *name = TVTrim(decoded.length > 0 ? decoded : rawValue);
        if (name.length > 0) return name;
    }
    return nil;
}

static BOOL TVIsInformationalName(NSString *name) {
    NSArray<NSString *> *prefixes = @[@"剩余流量", @"套餐到期", @"过滤掉", @"到期时间", @"距离下次", @"官网", @"最新网址"];
    for (NSString *prefix in prefixes) {
        if ([name hasPrefix:prefix]) return YES;
    }
    return NO;
}

static NSString *TVNameFromNodeLine(NSString *line) {
    if ([line hasPrefix:@"vmess://"]) {
        NSRange queryRange = [line rangeOfString:@"?"];
        if (queryRange.location != NSNotFound) {
            NSString *query = [line substringFromIndex:queryRange.location + 1];
            NSString *remark = TVQueryValue(query, @[@"remark", @"remarks"]);
            if (remark.length > 0) return remark;
        }
        NSString *encoded = [line substringFromIndex:@"vmess://".length];
        if (queryRange.location != NSNotFound) encoded = [encoded substringToIndex:queryRange.location - @"vmess://".length];
        NSData *data = TVBase64Decode(encoded);
        if (data != nil) {
            id object = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([object isKindOfClass:NSDictionary.class]) {
                id name = ((NSDictionary *)object)[@"ps"];
                if ([name isKindOfClass:NSString.class] && [name length] > 0) return TVTrim(name);
            }
        }
    }

    NSRange hashRange = [line rangeOfString:@"#" options:NSBackwardsSearch];
    if (hashRange.location != NSNotFound) {
        NSString *fragment = [line substringFromIndex:hashRange.location + 1];
        NSString *decoded = [fragment stringByRemovingPercentEncoding];
        NSString *name = TVTrim(decoded.length > 0 ? decoded : fragment);
        if (name.length > 0) return name;
    }

    if ([line containsString:@"://"]) {
        NSURLComponents *components = [NSURLComponents componentsWithString:line];
        if (components.host.length > 0) return components.host;
        NSArray<NSString *> *parts = [line componentsSeparatedByString:@"://"];
        return parts.firstObject.length > 0 ? parts.firstObject : nil;
    }

    static NSRegularExpression *nameExpression;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        nameExpression = [NSRegularExpression regularExpressionWithPattern:@"^\\s*(?:-\\s*)?name\\s*:\\s*[\"']?([^\"'\\n]+)[\"']?\\s*$"
                                                                    options:0
                                                                      error:nil];
    });
    NSTextCheckingResult *match = [nameExpression firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];
    if (match != nil && match.numberOfRanges > 1) {
        NSString *name = TVTrim([line substringWithRange:[match rangeAtIndex:1]]);
        if (name.length > 0) return name;
    }
    return nil;
}

@implementation TVSubscription

+ (NSString *)subscriptionURL {
    return [[NSUserDefaults standardUserDefaults] stringForKey:kTVSubURLKey];
}

+ (void)setSubscriptionURL:(NSString *)subscriptionURL {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if (subscriptionURL.length > 0) {
        [defaults setObject:subscriptionURL forKey:kTVSubURLKey];
    } else {
        [defaults removeObjectForKey:kTVSubURLKey];
    }
    [defaults synchronize];
}

+ (NSArray<NSString *> *)lines {
    NSArray *lines = [[NSUserDefaults standardUserDefaults] arrayForKey:kTVLinesKey];
    return [lines isKindOfClass:NSArray.class] ? lines : @[];
}

+ (void)setLines:(NSArray<NSString *> *)lines {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setObject:lines ?: @[] forKey:kTVLinesKey];
    [defaults synchronize];
}

+ (NSDictionary<NSString *, NSString *> *)lineMap {
    NSDictionary *map = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kTVLineMapKey];
    return [map isKindOfClass:NSDictionary.class] ? map : @{};
}

+ (void)setLineMap:(NSDictionary<NSString *, NSString *> *)lineMap {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setObject:lineMap ?: @{} forKey:kTVLineMapKey];
    [defaults synchronize];
}

+ (NSString *)selectedLine {
    return [[NSUserDefaults standardUserDefaults] stringForKey:kTVSelectedLineKey];
}

+ (void)setSelectedLine:(NSString *)selectedLine {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if (selectedLine.length > 0) {
        [defaults setObject:selectedLine forKey:kTVSelectedLineKey];
    } else {
        [defaults removeObjectForKey:kTVSelectedLineKey];
    }
    [defaults synchronize];
}

+ (BOOL)hasOnboarded {
    return [[NSUserDefaults standardUserDefaults] boolForKey:kTVOnboardedKey];
}

+ (void)setOnboarded:(BOOL)onboarded {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setBool:onboarded forKey:kTVOnboardedKey];
    [defaults synchronize];
}

+ (NSArray<NSString *> *)parseSubscriptionText:(NSString *)text {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];

    if (text.length == 0) return names;
    [text enumerateLinesUsingBlock:^(NSString * _Nonnull rawLine, BOOL * _Nonnull stop) {
        NSString *line = TVTrim(rawLine);
        if (line.length == 0) return;
        NSString *name = TVNameFromNodeLine(line);
        if (name.length > 0 && !TVIsInformationalName(name) && ![seen containsObject:name]) {
            [seen addObject:name];
            [names addObject:name];
        }
    }];
    return names;
}

+ (NSDictionary<NSString *, NSString *> *)parseSubscriptionMap:(NSString *)text {
    NSMutableDictionary<NSString *, NSString *> *map = [NSMutableDictionary dictionary];
    if (text.length == 0) return map;
    [text enumerateLinesUsingBlock:^(NSString * _Nonnull rawLine, BOOL * _Nonnull stop) {
        NSString *line = TVTrim(rawLine);
        if (line.length == 0) return;
        NSString *name = TVNameFromNodeLine(line);
        if (name.length > 0 && !TVIsInformationalName(name) && map[name] == nil) {
            map[name] = line;
        }
    }];
    return map;
}

+ (void)fetchSubscription:(NSString *)URLString completion:(void (^)(NSArray<NSString *> *, NSString *))completion {
    NSString *rawInput = TVTrim(URLString ?: @"");
    if ([rawInput hasPrefix:@"hysteria2://"] || [rawInput hasPrefix:@"hy2://"] || [rawInput hasPrefix:@"vmess://"]) {
        NSArray<NSString *> *lines = [self parseSubscriptionText:rawInput];
        if (lines.count > 0) [self setLineMap:[self parseSubscriptionMap:rawInput]];
        NSString *message = lines.count > 0 ? nil : @"单节点链接解析遇阻";
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(lines, message); });
        return;
    }
    NSURL *URL = [NSURL URLWithString:rawInput];
    if (URL == nil || !([URL.scheme.lowercaseString isEqualToString:@"https"] || [URL.scheme.lowercaseString isEqualToString:@"http"])) {
        if (completion) completion(nil, @"请输入完整的 https 订阅地址");
        return;
    }

    NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    configuration.timeoutIntervalForRequest = 15.0;
    configuration.timeoutIntervalForResource = 20.0;
    configuration.HTTPAdditionalHeaders = @{
        @"User-Agent": @"Shadowrocket/2.2.99 CFNetwork/1496 Darwin/23.5.0",
        @"Accept": @"*/*",
    };
    NSURLSession *session = [NSURLSession sessionWithConfiguration:configuration];

    [[session dataTaskWithURL:URL completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        NSArray<NSString *> *lines = nil;
        NSString *message = nil;

        if (error != nil) {
            message = [NSString stringWithFormat:@"订阅拉取遇阻：%@", error.localizedDescription];
        } else if (data.length == 0) {
            message = @"订阅内容为空";
        } else {
            NSString *body = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            NSString *decodedText = nil;
            if (body != nil) {
                NSString *trimmed = TVTrim(body);
                BOOL looksPlain = [trimmed containsString:@"://"] || [trimmed containsString:@"proxies:"] || [trimmed containsString:@"name:"];
                if (!looksPlain) {
                    NSData *decoded = TVBase64Decode(trimmed);
                    if (decoded != nil) decodedText = [[NSString alloc] initWithData:decoded encoding:NSUTF8StringEncoding];
                } else {
                    decodedText = trimmed;
                }
                if (decodedText == nil) decodedText = trimmed;
            }
            lines = [self parseSubscriptionText:decodedText ?: @""];
            if (lines.count > 0) {
                [self setLineMap:[self parseSubscriptionMap:decodedText ?: @""]];
            }
            if (lines.count == 0) {
                message = @"解析到 0 条线路，请检查订阅地址或节点格式";
            }
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(lines, message);
        });
    }] resume];
}

@end
