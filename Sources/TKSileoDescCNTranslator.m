#import "TKSileoDescCNTranslator.h"

@interface TKSileoDescCNTranslator ()
@property (nonatomic, strong) NSCache<NSString *, NSString *> *cache;
// text -> 等待者 completion 数组（同文案多 cell 共用一次请求）
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray *> *inFlight;
// 并发上限外排队的文本（FIFO）
@property (nonatomic, strong) NSMutableArray<NSString *> *pending;
@property (nonatomic, assign) NSUInteger activeCount;
// 负缓存：text -> 失败过期时间，三端点全失败后 10 分钟内不再重发
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDate *> *negativeCache;
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, strong) NSURLSession *session;
@end

@implementation TKSileoDescCNTranslator

+ (instancetype)tk_sileodesccn_shared {
    static TKSileoDescCNTranslator *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _cache = [[NSCache alloc] init];
        _cache.countLimit = 500;
        _inFlight = [NSMutableDictionary dictionary];
        _pending = [NSMutableArray array];
        _negativeCache = [NSMutableDictionary dictionary];
        _queue = dispatch_queue_create("com.tk.sileodesccn.translate", DISPATCH_QUEUE_SERIAL);
        NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        config.timeoutIntervalForRequest = 8.0;
        config.timeoutIntervalForResource = 10.0;
        _session = [NSURLSession sessionWithConfiguration:config];
    }
    return self;
}

- (nullable NSString *)tk_sileodesccn_cachedTranslationForText:(NSString *)text {
    if (text.length == 0) return nil;
    return [self.cache objectForKey:text];
}

- (void)tk_sileodesccn_translateText:(NSString *)text
                          completion:(void (^)(NSString * _Nullable))completion {
    // 超长描述整段进 GET URL 既慢又易被端点拒绝，直接保留原文
    if (text.length == 0 || text.length > 500) {
        if (completion) completion(nil);
        return;
    }
    NSString *cached = [self.cache objectForKey:text];
    if (cached) {
        if (completion) completion(cached);
        return;
    }

    __block BOOL shouldStart = NO;
    __block BOOL negativeHit = NO;
    dispatch_sync(self.queue, ^{
        NSDate *expiry = self.negativeCache[text];
        if (expiry) {
            if (expiry.timeIntervalSinceNow > 0) { negativeHit = YES; return; }
            [self.negativeCache removeObjectForKey:text];
        }
        NSMutableArray *waiters = self.inFlight[text];
        if (waiters) {
            if (completion) [waiters addObject:[completion copy]];
            return;
        }
        waiters = [NSMutableArray array];
        if (completion) [waiters addObject:[completion copy]];
        self.inFlight[text] = waiters;
        // 并发上限 3：列表快滚时其余文本排队，不再每条起一条请求链
        if (self.activeCount < 3) {
            self.activeCount++;
            shouldStart = YES;
        } else {
            [self.pending addObject:text];
        }
    });
    if (negativeHit) {
        if (completion) completion(nil);
        return;
    }
    if (shouldStart) [self tk_sileodesccn_startText:text];
}

- (void)tk_sileodesccn_startText:(NSString *)text {
    [self tk_sileodesccn_tryEndpointsForText:text attempts:0 completion:^(NSString * _Nullable result) {
        __block NSArray *waiters = nil;
        __block NSMutableArray<NSString *> *toStart = [NSMutableArray array];
        dispatch_sync(self.queue, ^{
            waiters = self.inFlight[text];
            [self.inFlight removeObjectForKey:text];
            if (self.activeCount > 0) self.activeCount--;
            if (result) {
                [self.negativeCache removeObjectForKey:text];
            } else {
                if (self.negativeCache.count > 500) [self.negativeCache removeAllObjects];
                self.negativeCache[text] = [NSDate dateWithTimeIntervalSinceNow:600];
            }
            while (self.activeCount < 3 && self.pending.count > 0) {
                NSString *next = self.pending.firstObject;
                [self.pending removeObjectAtIndex:0];
                if (!self.inFlight[next]) continue;
                self.activeCount++;
                [toStart addObject:next];
            }
        });
        if (result) [self.cache setObject:result forKey:text];
        for (NSString *next in toStart) [self tk_sileodesccn_startText:next];
        dispatch_async(dispatch_get_main_queue(), ^{
            for (void (^waiter)(NSString * _Nullable) in waiters) waiter(result);
        });
    }];
}

// MARK: - Endpoints

- (void)tk_sileodesccn_tryEndpointsForText:(NSString *)text
                                  attempts:(NSUInteger)index
                                completion:(void (^)(NSString * _Nullable))completion {
    NSArray<NSURL *> *endpoints = [self tk_sileodesccn_endpointsForText:text];
    if (index >= endpoints.count) {
        completion(nil);
        return;
    }
    NSURL *url = endpoints[index];
    NSURLSessionDataTask *task = [self.session dataTaskWithURL:url
                                             completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSString *translation = nil;
        NSHTTPURLResponse *http = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
        BOOL statusOk = (http == nil) || (http.statusCode >= 200 && http.statusCode < 300);
        if (data.length > 0 && !error && statusOk) {
            translation = [self tk_sileodesccn_parseData:data endpointIndex:index source:text];
        }
        if (translation.length > 0) {
            completion(translation);
        } else {
            [self tk_sileodesccn_tryEndpointsForText:text attempts:index + 1 completion:completion];
        }
    }];
    [task resume];
}

- (NSArray<NSURL *> *)tk_sileodesccn_endpointsForText:(NSString *)text {
    static NSArray<NSString *> *templates;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        templates = @[
            @"https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=zh-CN&dt=t&q=%@",
            @"https://api.mymemory.translated.net/get?q=%@&langpair=en|zh-CN",
            @"https://translate.yandex.net/api/v1/tr.json/translate?srv=android&lang=en-zh&text=%@"
        ];
    });
    // URLQueryAllowedCharacterSet 不转义 & = +，描述含 & 会截断 q 参数、含 + 变空格
    static NSCharacterSet *strictQuerySet;
    static dispatch_once_t setOnce;
    dispatch_once(&setOnce, ^{
        NSMutableCharacterSet *set = [[NSCharacterSet URLQueryAllowedCharacterSet] mutableCopy];
        [set removeCharactersInString:@"&=+"];
        strictQuerySet = [set copy];
    });
    NSString *encoded = [text stringByAddingPercentEncodingWithAllowedCharacters:strictQuerySet];
    NSMutableArray<NSURL *> *urls = [NSMutableArray array];
    for (NSString *template in templates) {
        NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:template, encoded]];
        if (url) [urls addObject:url];
    }
    return urls;
}

- (nullable NSString *)tk_sileodesccn_parseData:(NSData *)data endpointIndex:(NSUInteger)index source:(NSString *)source {
    if (data.length == 0 || data.length > 256 * 1024) return nil;
    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (index == 0) {
        // Google gtx: [[[ "译文", "原文", ... ], ...], ...]
        if (![json isKindOfClass:[NSArray class]]) return nil;
        NSArray *segments = [json firstObject];
        if (![segments isKindOfClass:[NSArray class]]) return nil;
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        for (NSArray *segment in segments) {
            if ([segment isKindOfClass:[NSArray class]] && [segment.firstObject isKindOfClass:[NSString class]]) {
                [parts addObject:segment.firstObject];
            }
        }
        return [self tk_sileodesccn_sanitized:[parts componentsJoinedByString:@" "] forSource:source];
    } else if (index == 1) {
        // MyMemory: { "responseData": { "translatedText": "..." }, "responseStatus": 200 }
        if (![json isKindOfClass:[NSDictionary class]]) return nil;
        NSDictionary *response = json[@"responseData"];
        if (![response isKindOfClass:[NSDictionary class]]) return nil;
        id status = json[@"responseStatus"];
        if ([status respondsToSelector:@selector(intValue)] && [status intValue] != 200) return nil;
        NSString *text = response[@"translatedText"];
        if (![text isKindOfClass:[NSString class]]) return nil;
        if ([text hasPrefix:@"MYMEMORY WARNING"]) return nil;
        return [self tk_sileodesccn_sanitized:text forSource:source];
    } else {
        // Yandex: { "code": 200, "text": [ "译文" ] }
        if (![json isKindOfClass:[NSDictionary class]]) return nil;
        NSArray *texts = json[@"text"];
        if (![texts isKindOfClass:[NSArray class]]) return nil;
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        for (id part in texts) {
            if (![part isKindOfClass:[NSString class]]) return nil;
            [parts addObject:part];
        }
        return [self tk_sileodesccn_sanitized:[parts componentsJoinedByString:@" "] forSource:source];
    }
}

- (nullable NSString *)tk_sileodesccn_sanitized:(NSString *)translation forSource:(NSString *)source {
    NSString *trimmed = [translation stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) return nil;
    // 译文与原文相同（纯专有名词/缩写）不回填，避免把原文又写一遍。
    if (source.length > 0 && [trimmed localizedCaseInsensitiveCompare:source] == NSOrderedSame) return nil;
    return trimmed;
}

@end
