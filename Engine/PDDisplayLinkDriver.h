#ifndef PDDisplayLinkDriver_h
#define PDDisplayLinkDriver_h

#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import "PDSkyLight.h"

NS_ASSUME_NONNULL_BEGIN

typedef BOOL (^PDDisplayLinkTickBlock)(double dt, double now);

@interface PDDisplayLinkDriver : NSObject

@property (nonatomic, readonly) BOOL isRunning;
@property (nonatomic, readonly) double detectedRefreshRate;
@property (nonatomic, readonly) double effectiveRefreshRate;

@property (nonatomic, readonly) double lastFrameTimeMs;
@property (nonatomic, readonly) double avgFrameTimeMs;
@property (nonatomic, readonly) double peakFrameTimeMs;
@property (nonatomic, readonly) double actualFPS;
@property (nonatomic, readonly) uint64_t totalFramesRendered;

- (instancetype)initWithTickBlock:(PDDisplayLinkTickBlock)tickBlock;

- (void)configureAutoRefreshRate:(BOOL)autoRate manualHz:(NSInteger)manualHz forDisplay:(nullable PDDisplayInfo *)display;

- (void)ensureRunningOnDisplay:(nullable PDDisplayInfo *)display;

- (void)stop;

- (void)resetTelemetry;

@end

NS_ASSUME_NONNULL_END

#endif
