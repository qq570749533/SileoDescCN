#import "TKSileoDescCNTranslator.h"

// 并发上限：同时最多 4 条端点链在飞，排队上限 32，超出丢弃最旧排队请求
// （回调 nil 保留原文，不写负缓存）。失败负缓存 5 分钟，避免同一失败文案
// 每次出现都重发 3 个第三方端点；过期后允许重试（网络恢复自愈）。
static const NSUInteger kTKMaxConcurrent = 4;
static const NSUInteger kTKMaxPending = 32;
static const NSTimeInterval kTKNegativeTTL = 300.0;

@interface TKSileoDescCNTranslator ()
@property (nonatomic, strong) NSCache<NSString *, NSString *> *cache;
@property (nonatomic, strong) NSCache<NSString *, NSDate *> *negativeCache;
/// text -> 等待该文本结果的全部 completion（同文案多 cell 合并，不再丢弃后到者）
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray *> *inFlight;
/// 排队等待并发槽位的 text（FIFO）
@property (nonatomic, strong) NSMutableArray<NSString *> *pending;
@property (nonatomic, assign) NSUInteger activeCount;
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
        _negativeCache = [[NSCache alloc] init];
        _negativeCache.countLimit = 500;
        _inFlight = [NSMutableDictionary dictionary];
        _pending = [NSMutableArray array];
        _activeCount = 0;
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

- (BOOL)tk_sileodesccn_isNegativelyCached:(NSString *)text {
    NSDate *until = [self.negativeCache objectForKey:text];
    if (!until) return NO;
    if ([until timeIntervalSinceNow] > 0) return YES;
    [self.negativeCache removeObjectForKey:text];
    return NO;
}

- (void)tk_sileodesccn_translateText:(NSString *)text
                          completion:(void (^)(NSString * _Nullable))completion {
    if (text.length == 0) {
        if (completion) completion(nil);
        return;
    }
    NSString *cached = [self.cache objectForKey:text];
    if (cached) {
        if (completion) completion(cached);
        return;
    }
    if ([self tk_sileodesccn_isNegativelyCached:text]) {
        if (completion) completion(nil);
        return;
    }

    __block BOOL shouldStart = NO;
    __block NSArray *droppedCompletions = nil;
    dispatch_sync(self.queue, ^{
        NSMutableArray *waiters = self.inFlight[text];
        if (waiters) {
            // 同一文本已在飞/排队：合并 completion，完成后一并回调。
            if (completion) [waiters addObject:[completion copy]];
            return;
        }
        waiters = [NSMutableArray array];
        if (completion) [waiters addObject:[completion copy]];
        self.inFlight[text] = waiters;
        if (self.activeCount < kTKMaxConcurrent) {
            self.activeCount++;
            shouldStart = YES;
        } else {
            [self.pending addObject:text];
            if (self.pending.count > kTKMaxPending) {
                NSString *oldest = self.pending.firstObject;
                [self.pending removeObjectAtIndex:0];
                droppedCompletions = self.inFlight[oldest];
                [self.inFlight removeObjectForKey:oldest];
            }
        }
    });
    if (droppedCompletions) {
        dispatch_async(dispatch_get_main_queue(), ^{
            for (void (^cb)(NSString * _Nullable) in droppedCompletions) cb(nil);
        });
    }
    if (shouldStart) [self tk_sileodesccn_startText:text];
}

/// 调用方已占用一个并发槽位（activeCount 已计入）。
- (void)tk_sileodesccn_startText:(NSString *)text {
    [self tk_sileodesccn_tryEndpointsForText:text attempts:0 completion:^(NSString * _Nullable result) {
        if (result) {
            [self.cache setObject:result forKey:text];
        } else {
            [self.negativeCache setObject:[NSDate dateWithTimeIntervalSinceNow:kTKNegativeTTL]
                                   forKey:text];
        }
        __block NSArray *waiters = nil;
        __block NSString *next = nil;
        dispatch_sync(self.queue, ^{
            waiters = self.inFlight[text];
            [self.inFlight removeObjectForKey:text];
            if (self.pending.count > 0) {
                next = self.pending.firstObject;
                [self.pending removeObjectAtIndex:0];
                // 槽位直接转交 next，activeCount 不变。
            } else if (self.activeCount > 0) {
                self.activeCount--;
            }
        });
        dispatch_async(dispatch_get_main_queue(), ^{
            for (void (^cb)(NSString * _Nullable) in waiters) cb(result);
        });
        if (next) [self tk_sileodesccn_startText:next];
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
    static NSCharacterSet *querySet;
    static dispatch_once_t queryOnce;
    dispatch_once(&queryOnce, ^{
        NSMutableCharacterSet *set = [[NSCharacterSet URLQueryAllowedCharacterSet] mutableCopy];
        [set removeCharactersInString:@"&=+"];
        querySet = [set copy];
    });
    NSString *encoded = [text stringByAddingPercentEncodingWithAllowedCharacters:querySet];
    NSMutableArray<NSURL *> *urls = [NSMutableArray array];
    for (NSString *template in templates) {
        NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:template, encoded]];
        if (url) [urls addObject:url];
    }
    return urls;
}

- (nullable NSString *)tk_sileodesccn_parseData:(NSData *)data endpointIndex:(NSUInteger)index source:(NSString *)source {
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
        NSString *text = response[@"translatedText"];
        if (![text isKindOfClass:[NSString class]]) return nil;
        if ([text hasPrefix:@"MYMEMORY WARNING"]) return nil;
        return [self tk_sileodesccn_sanitized:text forSource:source];
    } else {
        // Yandex: { "code": 200, "text": [ "译文" ] }
        if (![json isKindOfClass:[NSDictionary class]]) return nil;
        NSArray<NSString *> *texts = json[@"text"];
        if (![texts isKindOfClass:[NSArray class]]) return nil;
        return [self tk_sileodesccn_sanitized:[texts componentsJoinedByString:@" "] forSource:source];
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
