#ifndef PDLuaBridge_h
#define PDLuaBridge_h

#import <Foundation/Foundation.h>
#import "PDTypes.h"

NS_ASSUME_NONNULL_BEGIN

@interface PDLuaBridge : NSObject

+ (instancetype)shared;

- (BOOL)loadUserLuaScriptAtPath:(NSString *)path intoConfig:(PDConfig *)config error:(NSError **)error;


@end

NS_ASSUME_NONNULL_END

#endif
