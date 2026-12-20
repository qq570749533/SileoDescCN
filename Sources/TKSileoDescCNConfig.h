#pragma once

#import <Foundation/Foundation.h>

@interface TKSileoDescCNConfig : NSObject
+ (instancetype)tk_sileodesccn_shared;
- (BOOL)tk_sileodesccn_isEnabled;
- (id)tk_sileodesccn_valueForKey:(NSString *)key defaultValue:(id)defaultValue;
- (void)tk_sileodesccn_reload;
@end
