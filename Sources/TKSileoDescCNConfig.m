#import "TKSileoDescCNConfig.h"

@implementation TKSileoDescCNConfig

+ (instancetype)tk_sileodesccn_shared {
    static TKSileoDescCNConfig *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (BOOL)tk_sileodesccn_isEnabled {
    return YES;
}

@end
