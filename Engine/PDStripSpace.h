#ifndef PDStripSpace_h
#define PDStripSpace_h

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import "PDTypes.h"
#import "PDAXWorker.h"
#import "PDSkyLight.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, PDFramingMode) {
    PDFramingModeEnsureVisible = 0,
    PDFramingModeCenter        = 1,
    PDFramingModeAnchorLeft    = 2,
    PDFramingModeAnchorRight   = 3,
    PDFramingModePreservePosition = 4,
};

@interface PDStripColumn : NSObject
@property (nonatomic, strong) NSMutableArray<PDManagedWindow *> *windows;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *rowWeights;
@property (nonatomic, assign) double width;
@property (nonatomic, assign) double stripX;
@property (nonatomic, assign) double displayStripX;
@property (nonatomic, assign) double stripVelocityX;
@property (nonatomic, assign) double easeStartStripX;
@property (nonatomic, assign) double easeStartTime;
@property (nonatomic, assign) double easeDuration;
@property (nonatomic, assign) BOOL hasInitializedDisplayX;
@property (nonatomic, assign) BOOL isStacked;
@property (nonatomic, assign) NSInteger activeRow;
@property (nonatomic, assign) BOOL needsStackRaise;
@property (nonatomic, assign) BOOL needsResize;

- (void)ensureRowWeightsMatchWindowCount;
- (void)resetEqualRowWeights;
- (void)setHeightShare:(double)fraction forRow:(NSInteger)row;
- (double)heightShareForRow:(NSInteger)row;
@end

@interface PDStripSpace : NSObject

@property (nonatomic, assign) uint64_t spaceID;
@property (nonatomic, strong, nullable) PDDisplayInfo *cachedDisplay;
@property (nonatomic, strong) NSMutableArray<PDStripColumn *> *columns;
@property (nonatomic, assign) PDFocusMode focusMode;
@property (nonatomic, assign) BOOL hasCustomFocusMode;
@property (nonatomic, assign) double unfocusEdgeHint;

@property (nonatomic, assign) double viewportX;
@property (nonatomic, assign) double targetViewportX;
@property (nonatomic, assign) double viewportVelocity;
@property (nonatomic, assign) BOOL hasInitializedViewport;

@property (nonatomic, assign) double easeStartViewportX;
@property (nonatomic, assign) double easeStartTime;
@property (nonatomic, assign) double easeDuration;

@property (nonatomic, assign) BOOL interactiveActive;
@property (nonatomic, assign) BOOL momentumCoasting;
@property (nonatomic, assign) double interactiveStartViewportX;

@property (nonatomic, assign) CGWindowID focusedWindowID;

- (instancetype)initWithSpaceID:(uint64_t)spaceID;

+ (CGRect)canvasForDisplay:(PDDisplayInfo *)display config:(PDConfig *)config;

- (nullable PDManagedWindow *)windowWithID:(CGWindowID)wid outCol:(nullable NSInteger *)outCol outRow:(nullable NSInteger *)outRow;
- (BOOL)containsWindowID:(CGWindowID)wid;
- (NSInteger)totalWindowCount;

- (void)insertWindow:(PDManagedWindow *)win config:(PDConfig *)config display:(PDDisplayInfo *)display;
- (nullable PDManagedWindow *)removeWindowID:(CGWindowID)wid;
- (void)recomputeStripGeometryWithConfig:(PDConfig *)config snapDisplayX:(BOOL)snap;

- (void)restoreLayoutFromSpace:(PDStripSpace *)savedSpace display:(PDDisplayInfo *)display config:(PDConfig *)config;

- (BOOL)detachWindowID:(CGWindowID)wid atColumnBoundary:(NSInteger)boundary;
- (BOOL)resizeRowOfWindowID:(CGWindowID)wid fromFrame:(CGRect)expected toFrame:(CGRect)actual availableHeight:(double)height;
- (BOOL)tileWindowID:(CGWindowID)wid besideRowOfWindowID:(CGWindowID)targetID below:(BOOL)below;

- (BOOL)reorderWindowID:(CGWindowID)windowID direction:(PDDirection)direction config:(PDConfig *)config;

- (void)scrollToWindowID:(CGWindowID)wid
                    mode:(PDFramingMode)mode
                 display:(PDDisplayInfo *)display
                  config:(PDConfig *)config
                     now:(double)now
                animated:(BOOL)animated;

- (void)beginInteractiveScroll;
- (void)applyInteractiveDeltaX:(double)dx display:(PDDisplayInfo *)display config:(PDConfig *)config;
- (nullable PDManagedWindow *)endInteractiveScrollWithVelocity:(double)vx
                                                      display:(PDDisplayInfo *)display
                                                       config:(PDConfig *)config
                                                          now:(double)now;

- (BOOL)stepAnimationWithDT:(double)dt now:(double)now display:(PDDisplayInfo *)display config:(PDConfig *)config;

- (BOOL)hasActiveMotion;

- (void)commitLayoutToWorker:(PDAXWorker *)worker
                     display:(PDDisplayInfo *)display
                      config:(PDConfig *)config
                 forceResize:(BOOL)forceResize;

- (BOOL)currentScreenFrameForWindowID:(CGWindowID)wid
                              display:(PDDisplayInfo *)display
                               config:(PDConfig *)config
                             outFrame:(CGRect *)outFrame;

- (nullable PDManagedWindow *)windowAtCGPoint:(CGPoint)pt display:(PDDisplayInfo *)display config:(PDConfig *)config;

- (nullable PDManagedWindow *)bestVisibleWindowForDisplay:(PDDisplayInfo *)display config:(PDConfig *)config;

- (nullable PDManagedWindow *)mostRecentlyFocusedWindowInColumn:(PDStripColumn *)col;

- (nullable PDManagedWindow *)findTargetWindowForViewportX:(double)projViewportX
                                               movingRight:(BOOL)movingRight
                                                   display:(PDDisplayInfo *)display
                                                    config:(PDConfig *)config;

- (void)setFocusMode:(PDFocusMode)mode
             display:(PDDisplayInfo *)display
              config:(PDConfig *)config
                 now:(double)now
            animated:(BOOL)animated;

- (void)reconcileViewportAfterLayoutWithDisplay:(PDDisplayInfo *)display
                                         config:(PDConfig *)config
                                            now:(double)now
                                       animated:(BOOL)animated;

@end

NS_ASSUME_NONNULL_END

#endif
