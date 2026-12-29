#import <UIKit/UIKit.h>
#import "TKSileoDescCNConfig.h"
#import "TKSileoDescCNTranslator.h"
#import "TKSileoDescCNPrivate.h"

// 静态复用字符集：setText: 每帧触发，避免反复创建 NSCharacterSet。
static NSCharacterSet *tk_sileodesccn_wsNewlineSet;
static NSCharacterSet *tk_sileodesccn_wsSet;
static NSCharacterSet *tk_sileodesccn_letterSet;
static NSCharacterSet *tk_sileodesccn_lowerSet;
static NSCharacterSet *tk_sileodesccn_cjkSet;

static void tk_sileodesccn_initCharSets(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        tk_sileodesccn_wsNewlineSet = [NSCharacterSet whitespaceAndNewlineCharacterSet];
        tk_sileodesccn_wsSet = [NSCharacterSet whitespaceCharacterSet];
        tk_sileodesccn_letterSet = [NSCharacterSet letterCharacterSet];
        tk_sileodesccn_lowerSet = [NSCharacterSet lowercaseLetterCharacterSet];
        NSMutableCharacterSet *cjk = [NSMutableCharacterSet characterSetWithCharactersInString:@""];
        [cjk addCharactersInRange:NSMakeRange(0x4E00, 0x9FFF - 0x4E00 + 1)];
        tk_sileodesccn_cjkSet = cjk;
    });
}

/// 保守识别列表描述句：排除作者/版本行、纯标题、已译中文与无意义短词。
static BOOL tk_sileodesccn_isDescriptionCandidate(NSString *text) {
    if (!text) return NO;
    tk_sileodesccn_initCharSets();

    NSString *s = [text stringByTrimmingCharactersInSet:tk_sileodesccn_wsNewlineSet];
    if (s.length < 12) return NO;
    if ([s containsString:@"•"] || [s containsString:@"·"] || [s containsString:@"|"]) return NO;
    if ([s rangeOfCharacterFromSet:tk_sileodesccn_letterSet].location == NSNotFound) return NO;
    if ([s rangeOfCharacterFromSet:tk_sileodesccn_cjkSet].location != NSNotFound) return NO;

    NSArray<NSString *> *words = [s componentsSeparatedByCharactersInSet:tk_sileodesccn_wsSet];
    NSUInteger wordCount = 0;
    for (NSString *word in words) {
        if (word.length > 0) wordCount++;
    }
    if (wordCount < 2) return NO;

    // 描述句子含小写词；标题多为缩写、驼峰或连字符，不含普通小写短语。
    if ([s rangeOfCharacterFromSet:tk_sileodesccn_lowerSet].location == NSNotFound) return NO;
    return YES;
}

%hook UILabel

- (void)setText:(NSString *)text {
    %orig;

    if (![[TKSileoDescCNConfig tk_sileodesccn_shared] tk_sileodesccn_isEnabled]) {
        return;
    }

    NSString *source = self.text;
    if (!tk_sileodesccn_isDescriptionCandidate(source)) {
        return;
    }

    TKSileoDescCNTranslator *translator = [TKSileoDescCNTranslator tk_sileodesccn_shared];
    NSString *cached = [translator tk_sileodesccn_cachedTranslationForText:source];
    if (cached) {
        if (![cached isEqualToString:source]) {
            self.text = cached;
        }
        return;
    }

    __weak UILabel *weakLabel = self;
    [translator tk_sileodesccn_translateText:source completion:^(NSString * _Nullable translation) {
        if (!translation) return;
        UILabel *label = weakLabel;
        if (!label) return;
        // Cell 复用期间若文本已被换成别的内容，不回填，避免错配。
        if ([label.text isEqualToString:source]) {
            label.text = translation;
        }
    }];
}

%end

%ctor {
    @autoreleasepool {
        [TKSileoDescCNConfig tk_sileodesccn_shared];
        [TKSileoDescCNTranslator tk_sileodesccn_shared];
    }
}
