#ifndef PDAXWorker_h
#define PDAXWorker_h

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ApplicationServices/ApplicationServices.h>

NS_ASSUME_NONNULL_BEGIN

@interface PDManagedWindow : NSObject
@property (nonatomic, assign) CGWindowID windowID;
@property (nonatomic, assign) pid_t pid;
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *appName;
@property (nonatomic, assign, nullable) AXUIElementRef axElement;

@property (nonatomic, assign) CGRect cachedFrame;
@property (nonatomic, assign) CGRect lastAppliedFrame;
@property (nonatomic, assign) CGRect untiledFrame;
@property (nonatomic, assign) BOOL hasAppliedFrame;
@property (nonatomic, assign) double lastSelfMoveTimestamp;

@property (nonatomic, assign) CGPoint pendingPosition;
@property (nonatomic, assign) CGSize pendingSize;
@property (nonatomic, assign) BOOL hasPendingPosition;
@property (nonatomic, assign) BOOL hasPendingSize;
@property (nonatomic, assign) BOOL dispatchInFlight;

@property (nonatomic, assign) BOOL isFloating;
@property (nonatomic, assign) BOOL isMinimized;
@property (nonatomic, assign) BOOL isFullScreen;
@property (nonatomic, assign) double savedWidthBeforeFullWidth;
@property (nonatomic, assign) double lastFocusedTimestamp;
@property (nonatomic, assign) CGRect scratchFrame;
@property (nonatomic, assign) BOOL hasScratchFrame;
@property (nonatomic, assign) double lastVisibleScreenX;
@property (nonatomic, assign) BOOL hasLastVisibleScreenX;

- (instancetype)initWithWindowID:(CGWindowID)wid pid:(pid_t)pid axElement:(nullable AXUIElementRef)element;
@end

@protocol PDAXBackend <NSObject>
- (BOOL)setPosition:(CGPoint)pos forWindow:(PDManagedWindow *)window;
- (BOOL)setSize:(CGSize)size forWindow:(PDManagedWindow *)window toggleEnhancedUI:(BOOL)toggleEnhancedUI;
- (BOOL)focusWindow:(PDManagedWindow *)window activateApp:(BOOL)activateApp;
- (BOOL)raiseWindow:(PDManagedWindow *)window;
- (CGRect)readFrameForWindow:(PDManagedWindow *)window valid:(BOOL *)outValid;
@end

@interface PDAXWorker : NSObject <PDAXBackend>

+ (instancetype)shared;

@property (nonatomic, weak, nullable) id<PDAXBackend> backendOverride;

@property (nonatomic, assign) BOOL synchronousForTesting;

@property (nonatomic, assign) float messagingTimeoutSeconds;

- (void)beginStripMotionForPIDs:(NSSet<NSNumber *> *)pids;
- (void)endStripMotion;

- (BOOL)isScrollBatchInFlight;

- (void)commitSynchronizedPositions:(PDManagedWindow * __unsafe_unretained const _Nonnull * _Nonnull)windows
                          positions:(const CGPoint *)positions
                              count:(NSUInteger)count;

@property (nonatomic, copy, nullable) dispatch_block_t onScrollBatchCommitted;

- (void)recordSkippedRedundantWrites:(uint64_t)count;

- (double)estimatedLatencyMsForPID:(pid_t)pid;

- (void)enqueuePosition:(CGPoint)pos forWindow:(PDManagedWindow *)window;

- (void)enqueuePosition:(CGPoint)pos forWindow:(PDManagedWindow *)window force:(BOOL)force;

- (void)enqueueFrame:(CGRect)frame forWindow:(PDManagedWindow *)window;

- (dispatch_group_t)restoreUntiledWindows:(NSArray<PDManagedWindow *> *)windows;

- (void)verifyAndReconcileWindow:(PDManagedWindow *)window
                   expectedFrame:(CGRect)expectedFrame
                      completion:(nullable void (^)(BOOL widthConstrained, double actualWidth))completion;

- (void)focusWindowAsync:(PDManagedWindow *)window activateApp:(BOOL)activateApp completion:(nullable void (^)(double latencyMs))completion;

- (void)focusWindowAsync:(PDManagedWindow *)window
             activateApp:(BOOL)activateApp
        liftFirstTargets:(nullable NSArray<NSDictionary *> *)liftTargets
              completion:(nullable void (^)(double latencyMs))completion;

- (void)raiseWindowAsync:(PDManagedWindow *)window;

- (void)setMinimized:(BOOL)minimized forWindow:(PDManagedWindow *)window completion:(nullable void (^)(BOOL ok))completion;

- (BOOL)isWindowMinimizedSync:(PDManagedWindow *)window alive:(nullable BOOL *)outAlive;

- (CGRect)readFrameSync:(PDManagedWindow *)window valid:(BOOL *)outValid;

- (void)cleanupForPID:(pid_t)pid;

@property (nonatomic, readonly) uint64_t positionWrites;
@property (nonatomic, readonly) uint64_t sizeWrites;
@property (nonatomic, readonly) uint64_t readCalls;
@property (nonatomic, readonly) uint64_t enhancedUICalls;
@property (nonatomic, readonly) uint64_t skippedRedundantWrites;
@property (nonatomic, readonly) uint64_t errorCount;
- (void)resetTelemetry;

@end

NS_ASSUME_NONNULL_END

#endif
