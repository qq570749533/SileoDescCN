#import <UIKit/UIKit.h>
#import "TKSileoDescCNTranslator.h"
#import "TKSileoDescCNPrivate.h"

/// 保守识别列表描述句：排除作者/版本行、纯标题、已译中文与无意义短词。
/// 单遍扫描、无分配：长度快筛后逐字判定 CJK/分隔符/小写/词数。
static BOOL tk_sileodesccn_isDescriptionCandidate(NSString *text) {
    NSUInteger len = text.length;
    if (len < 12 || len > 500) return NO;
    BOOL hasLetter = NO, hasLower = NO, inWord = NO;
    NSUInteger wordCount = 0;
    for (NSUInteger i = 0; i < len; i++) {
        unichar c = [text characterAtIndex:i];
        if (c >= 0x4E00 && c <= 0x9FFF) return NO;              // 已译中文
        if (c == 0x2022 || c == 0x00B7 || c == '|') return NO;  // 作者/版本行分隔符
        if (c == ' ' || c == '\t' || c == '\n' || c == '\r') { inWord = NO; continue; }
        if (!inWord) { inWord = YES; wordCount++; }
        if (c >= 'a' && c <= 'z') { hasLetter = YES; hasLower = YES; }
        else if ((c >= 'A' && c <= 'Z') || c >= 0x00C0) hasLetter = YES;
    }
    return hasLetter && hasLower && wordCount >= 2;
}

static BOOL tk_sileodesccn_applying = NO;

%hook UILabel

- (void)setText:(NSString *)text {
    %orig;
    if (tk_sileodesccn_applying) return;  // 译文回填的重入，不再跑判定

    NSString *source = self.text;
    if (source.length < 12 || source.length > 500) return;

    // 缓存查询前置于候选判定：命中直接回填，未命中才付扫描成本
    TKSileoDescCNTranslator *translator = [TKSileoDescCNTranslator tk_sileodesccn_shared];
    NSString *cached = [translator tk_sileodesccn_cachedTranslationForText:source];
    if (cached) {
        if (![cached isEqualToString:source]) {
            tk_sileodesccn_applying = YES;
            self.text = cached;
            tk_sileodesccn_applying = NO;
        }
        return;
    }
    if (!tk_sileodesccn_isDescriptionCandidate(source)) {
        return;
    }

    __weak UILabel *weakLabel = self;
    [translator tk_sileodesccn_translateText:source completion:^(NSString * _Nullable translation) {
        if (!translation) return;
        UILabel *label = weakLabel;
        if (!label) return;
        // Cell 复用期间若文本已被换成别的内容，不回填，避免错配。
        if ([label.text isEqualToString:source]) {
            tk_sileodesccn_applying = YES;
            label.text = translation;
            tk_sileodesccn_applying = NO;
        }
    }];
}

%end

%ctor {
    @autoreleasepool {
        [TKSileoDescCNTranslator tk_sileodesccn_shared];
    }
}
