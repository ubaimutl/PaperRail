#ifndef PDConfigStore_h
#define PDConfigStore_h

#import <Foundation/Foundation.h>
#import "PDTypes.h"

NS_ASSUME_NONNULL_BEGIN

@interface PDConfigStore : NSObject

+ (instancetype)shared;

@property (nonatomic, readonly) NSString *appSupportDirectory;
@property (nonatomic, readonly) NSString *configFilePath;
@property (nonatomic, readonly) NSString *luaInitFilePath;
@property (nonatomic, readonly) NSString *cacheDirectory;

- (PDConfig *)loadConfig;
- (BOOL)saveConfig:(PDConfig *)config;
- (BOOL)exportConfig:(PDConfig *)config toURL:(NSURL *)url error:(NSError **)error;
- (nullable PDConfig *)importConfigFromURL:(NSURL *)url error:(NSError **)error;
- (PDConfig *)resetToDefaults;

- (BOOL)isLaunchAtLoginEnabled;
- (BOOL)setLaunchAtLoginEnabled:(BOOL)enabled error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END

#endif
