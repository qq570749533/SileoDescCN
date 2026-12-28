#import <UIKit/UIKit.h>
#import <stdlib.h>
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
/// 快筛前置：长度 <12 直接放行（不 trim 分配）；纯 ASCII 文案单遍扫描判定
/// （trim 后长度/字母/小写/分隔符/词数），不分配裁剪串与词数组；
/// 含非 ASCII（中文/•/· 等）才走原字符集逻辑，语义不变。
static BOOL tk_sileodesccn_isDescriptionCandidate(NSString *text) {
    if (!text || text.length < 12) return NO;

    NSUInteger len = text.length;
    unichar stackBuf[256];
    unichar *buf = len <= 256 ? stackBuf : (unichar *)malloc(len * sizeof(unichar));
    if (!buf) return NO;
    [text getCharacters:buf range:NSMakeRange(0, len)];
    BOOL ascii = YES, hasLetter = NO, hasLower = NO, hasBar = NO;
    NSUInteger first = 0, last = len;
    for (NSUInteger i = 0; i < len; i++) {
        unichar c = buf[i];
        if (c > 127) { ascii = NO; break; }
        if ((c >= 'a' && c <= 'z')) { hasLetter = YES; hasLower = YES; }
        else if (c >= 'A' && c <= 'Z') hasLetter = YES;
        else if (c == '|') hasBar = YES;
    }
    if (ascii) {
        // trim（whitespaceAndNewline 的 ASCII 部分）范围；词数只在 trim 后范围内计，
        // 与原实现先 trim 再分词一致（首尾换行不算一个词）。
        while (first < len && (buf[first] == ' ' || (buf[first] >= '\t' && buf[first] <= '\r'))) first++;
        while (last > first && (buf[last - 1] == ' ' || (buf[last - 1] >= '\t' && buf[last - 1] <= '\r'))) last--;
        NSUInteger words = 0;
        BOOL inWord = NO;
        for (NSUInteger i = first; i < last; i++) {
            // 词分隔 = whitespaceCharacterSet 的 ASCII 部分（空格/制表符）
            if (buf[i] == ' ' || buf[i] == '\t') inWord = NO;
            else if (!inWord) { inWord = YES; words++; }
        }
        if (buf != stackBuf) free(buf);
        return (last - first) >= 12 && !hasBar && hasLetter && hasLower && words >= 2;
    }
    if (buf != stackBuf) free(buf);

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
