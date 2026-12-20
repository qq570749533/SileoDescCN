#import <UIKit/UIKit.h>
#import "TKSileoDescCNConfig.h"
#import "TKSileoDescCNTranslator.h"
#import "TKSileoDescCNPrivate.h"

static NSUInteger tk_sileodesccn_cjkCount(NSString *s) {
    NSUInteger count = 0;
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c >= 0x4E00 && c <= 0x9FFF) count++;
    }
    return count;
}

/// 保守识别列表描述句：排除作者/版本行、纯标题、已译中文与无意义短词。
static BOOL tk_sileodesccn_isDescriptionCandidate(NSString *text) {
    if (!text) return NO;
    NSString *s = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (s.length < 12) return NO;
    if ([s containsString:@"•"] || [s containsString:@"·"] || [s containsString:@"|"]) return NO;
    if ([s rangeOfCharacterFromSet:[NSCharacterSet letterCharacterSet]].location == NSNotFound) return NO;
    if (tk_sileodesccn_cjkCount(s) > 0) return NO;

    NSArray<NSString *> *words = [s componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSUInteger wordCount = 0;
    for (NSString *word in words) {
        if (word.length > 0) wordCount++;
    }
    if (wordCount < 2) return NO;

    // 描述句子含小写词；标题多为缩写、驼峰或连字符，不含普通小写短语。
    if ([s rangeOfCharacterFromSet:[NSCharacterSet lowercaseLetterCharacterSet]].location == NSNotFound) return NO;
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
