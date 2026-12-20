#import "TKSileoDescCNConfig.h"
#import "TKSileoDescCNPreferences.h"

@interface TKSileoDescCNConfig ()
@property (atomic, copy) NSDictionary *snapshot;
@property (nonatomic, strong) dispatch_queue_t reloadQueue;
@end

static void tk_sileodesccn_preferencesDidChange(CFNotificationCenterRef center, void *observer,
                                          CFStringRef name, const void *object, CFDictionaryRef info) {
    TKSileoDescCNConfig *config = (__bridge TKSileoDescCNConfig *)observer;
    dispatch_async(config.reloadQueue, ^{
        [config tk_sileodesccn_reload];
    });
}

@implementation TKSileoDescCNConfig

+ (instancetype)tk_sileodesccn_shared {
    static TKSileoDescCNConfig *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _reloadQueue = dispatch_queue_create("com.tk.sileodesccn.preferences", DISPATCH_QUEUE_SERIAL);
        [self tk_sileodesccn_reload];
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
            (__bridge const void *)self, tk_sileodesccn_preferencesDidChange,
            (__bridge CFStringRef)TKSileoDescCNPreferencesChanged, NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately);
        // Close the window between the first read and observer registration.
        dispatch_async(_reloadQueue, ^{ [self tk_sileodesccn_reload]; });
    }
    return self;
}

- (void)tk_sileodesccn_reload {
    self.snapshot = tk_sileodesccn_readPreferences();
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:TKSileoDescCNPreferencesChanged object:self];
    });
}

- (id)tk_sileodesccn_valueForKey:(NSString *)key defaultValue:(id)defaultValue {
    return self.snapshot[key] ?: defaultValue;
}

- (BOOL)tk_sileodesccn_isEnabled {
    id value = [self tk_sileodesccn_valueForKey:@"enabled" defaultValue:@(YES)];
    return [value isKindOfClass:[NSNumber class]] ? [value boolValue] : YES;
}

- (void)dealloc {
    CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                            (__bridge const void *)self);
}

@end
