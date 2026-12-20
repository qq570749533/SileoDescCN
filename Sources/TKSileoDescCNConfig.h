#pragma once

#import <Foundation/Foundation.h>

/// 运行开关。当前无设置面板，默认启用；预留后续面板扩展。
@interface TKSileoDescCNConfig : NSObject

+ (instancetype)tk_sileodesccn_shared;
- (BOOL)tk_sileodesccn_isEnabled;

@end
