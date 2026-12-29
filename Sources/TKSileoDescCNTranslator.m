#import "TKSileoDescCNTranslator.h"

@interface TKSileoDescCNTranslator ()
@property (nonatomic, strong) NSCache<NSString *, NSString *> *cache;
@property (nonatomic, strong) NSMutableSet<NSString *> *inFlight;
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
        _inFlight = [NSMutableSet set];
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
    if (text.length == 0) {
        if (completion) completion(nil);
        return;
    }
    NSString *cached = [self.cache objectForKey:text];
    if (cached) {
        if (completion) completion(cached);
        return;
    }

    __block BOOL already = NO;
    dispatch_sync(self.queue, ^{
        if ([self.inFlight containsObject:text]) {
            already = YES;
        } else {
            [self.inFlight addObject:text];
        }
    });
    if (already) {
        // 同一文本请求进行中，稍后由已发起的请求回填；这里不重复入队。
        if (completion) completion(nil);
        return;
    }

    [self tk_sileodesccn_tryEndpointsForText:text attempts:0 completion:^(NSString * _Nullable result) {
        dispatch_async(self.queue, ^{
            [self.inFlight removeObject:text];
        });
        if (result) {
            [self.cache setObject:result forKey:text];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(result);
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
    // URLQueryAllowedCharacterSet 放行 & = +，文本里的这些字符会截断/改写查询参数
    // （+ 还会被服务端解成空格）。查询值只放行 RFC 3986 unreserved，其余全转义。
    static NSCharacterSet *queryValueAllowed;
    static dispatch_once_t queryOnce;
    dispatch_once(&queryOnce, ^{
        queryValueAllowed = [NSCharacterSet characterSetWithCharactersInString:
            @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"];
    });
    NSString *encoded = [text stringByAddingPercentEncodingWithAllowedCharacters:queryValueAllowed];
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
