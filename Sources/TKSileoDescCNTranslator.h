#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 联网翻译管理器：进程内缓存 + 多端点依次降级，失败时回调 nil 保留原文。
@interface TKSileoDescCNTranslator : NSObject

+ (instancetype)tk_sileodesccn_shared;

/// 若缓存已有译文则同步返回；否则返回 nil 并发起异步请求。
- (nullable NSString *)tk_sileodesccn_cachedTranslationForText:(NSString *)text;

/// 异步翻译一段英文文本到简体中文。completion 在主线程回调；失败译文为 nil。
- (void)tk_sileodesccn_translateText:(NSString *)text
                          completion:(void (^)(NSString * _Nullable translation))completion;

@end

NS_ASSUME_NONNULL_END
