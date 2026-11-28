#ifndef PDTilingEngine_h
#define PDTilingEngine_h

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import "PDTypes.h"
#import "PDStripSpace.h"
#import "PDWindowWatcher.h"
#import "PDDisplayLinkDriver.h"

NS_ASSUME_NONNULL_BEGIN

typedef void (^PDFocusIndicatorUpdateBlock)(BOOL visible, CGRect cgFrame, CGWindowID windowID);
typedef void (^PDEngineStateChangedBlock)(BOOL running);
typedef void (^PDBehaviorModeChangedBlock)(PDFocusMode focusMode, PDPlacementMode placementMode);

@interface PDTilingEngine : NSObject <PDWindowWatcherDelegate>

+ (instancetype)shared;

@property (nonatomic, strong, readonly) PDConfig *config;
@property (nonatomic, readonly) BOOL isRunning;
@property (nonatomic, strong, readonly) PDWindowWatcher *watcher;
@property (nonatomic, strong, readonly) PDDisplayLinkDriver *displayLink;

@property (nonatomic, copy, nullable) PDFocusIndicatorUpdateBlock onFocusIndicatorUpdate;
@property (nonatomic, copy, nullable) PDEngineStateChangedBlock onStateChanged;
@property (nonatomic, copy, nullable) PDBehaviorModeChangedBlock onBehaviorModeChanged;

- (PDFocusMode)activeSpaceFocusMode;

- (void)startWithConfig:(PDConfig *)config;
- (void)applyConfig:(PDConfig *)config;
- (void)stop;

- (void)afterWindowFrameRestore:(dispatch_block_t)completion;
- (void)restart;

- (void)performAction:(PDAction)action;
- (void)performFunctionKeyAction:(PDAction)action;

- (BOOL)beginInteractiveScrollAtPoint:(CGPoint)cgPoint;
- (void)updateInteractiveScrollDeltaX:(double)dx;
- (void)endInteractiveScrollWithVelocityX:(double)vx;

- (BOOL)beginRearrangeAtPoint:(CGPoint)cgPoint;
- (void)updateRearrangeToPoint:(CGPoint)cgPoint;
- (void)updateTileDropAtPoint:(CGPoint)point commit:(BOOL)commit;
- (void)cancelRearrange;
- (void)endRearrange;

- (void)handleMouseMovedToCGPoint:(CGPoint)cgPoint;

- (void)handleNativeMouseUpAtCGPoint:(CGPoint)cgPoint;
- (void)setPointerDragActive:(BOOL)active;

@property (nonatomic, readonly) BOOL hasPendingFocusActivation;

- (void)flushDeferredFocusActivation;

- (void)retileActiveSpace;

- (nullable PDManagedWindow *)tiledWindowAtCGPoint:(CGPoint)cgPoint;

- (nullable PDStripSpace *)stripSpaceForID:(uint64_t)spaceID;

@end

NS_ASSUME_NONNULL_END

#endif
