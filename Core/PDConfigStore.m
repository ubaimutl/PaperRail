#import "PDConfigStore.h"
#import <os/log.h>
#import <ServiceManagement/ServiceManagement.h>

@implementation PDConfigStore

+ (instancetype)shared {
    static PDConfigStore *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[PDConfigStore alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        NSString *home = NSHomeDirectory();
        _appSupportDirectory = [home stringByAppendingPathComponent:@"Library/Application Support/PaperRail"];
        _configFilePath = [_appSupportDirectory stringByAppendingPathComponent:@"config.json"];
        _luaInitFilePath = [_appSupportDirectory stringByAppendingPathComponent:@"init.lua"];
        _cacheDirectory = [home stringByAppendingPathComponent:@"Library/Caches/PaperRail"];

        NSFileManager *fm = [NSFileManager defaultManager];
        [fm createDirectoryAtPath:_appSupportDirectory withIntermediateDirectories:YES attributes:nil error:nil];
        [fm createDirectoryAtPath:_cacheDirectory withIntermediateDirectories:YES attributes:nil error:nil];
    }
    return self;
}

- (PDConfig *)loadConfig {
    NSData *data = [NSData dataWithContentsOfFile:_configFilePath];
    if (!data) {
        PDConfig *def = [PDConfig defaultConfig];
        def.launchAtLogin = [self isLaunchAtLoginEnabled];
        [self saveConfig:def];
        return def;
    }
    NSError *err = nil;
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:&err];
    if (err || ![obj isKindOfClass:[NSDictionary class]]) {
        os_log(OS_LOG_DEFAULT, "PaperRail: Invalid config.json (%@); using defaults", err.localizedDescription);
        return [PDConfig defaultConfig];
    }
    PDConfig *cfg = [PDConfig fromDictionary:obj];
    cfg.launchAtLogin = [self isLaunchAtLoginEnabled];
    return cfg;
}

- (BOOL)saveConfig:(PDConfig *)config {
    NSError *err = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:[config toDictionary]
                                                   options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys
                                                     error:&err];
    if (!data || err) {
        os_log_error(OS_LOG_DEFAULT, "PaperRail: Failed to serialize config: %@", err.localizedDescription);
        return NO;
    }
    return [data writeToFile:_configFilePath atomically:YES];
}

- (BOOL)exportConfig:(PDConfig *)config toURL:(NSURL *)url error:(NSError **)error {
    NSData *data = [NSJSONSerialization dataWithJSONObject:[config toDictionary]
                                                   options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys
                                                     error:error];
    if (!data) return NO;
    return [data writeToURL:url options:NSDataWritingAtomic error:error];
}

- (nullable PDConfig *)importConfigFromURL:(NSURL *)url error:(NSError **)error {
    NSData *data = [NSData dataWithContentsOfURL:url options:0 error:error];
    if (!data) return nil;
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:error];
    if (![obj isKindOfClass:[NSDictionary class]]) return nil;
    return [PDConfig fromDictionary:obj];
}

- (PDConfig *)resetToDefaults {
    PDConfig *def = [PDConfig defaultConfig];
    [self saveConfig:def];
    return def;
}

- (BOOL)isLaunchAtLoginEnabled {
    if (@available(macOS 13.0, *)) {
        return [SMAppService mainAppService].status == SMAppServiceStatusEnabled;
    }
    return NO;
}

- (BOOL)setLaunchAtLoginEnabled:(BOOL)enabled error:(NSError **)error {
    if (@available(macOS 13.0, *)) {
        SMAppService *service = [SMAppService mainAppService];
        if (enabled) {
            return [service registerAndReturnError:error];
        } else {
            return [service unregisterAndReturnError:error];
        }
    }
    return NO;
}

@end
