#ifndef PDTypes_h
#define PDTypes_h

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, PDPlacementMode) {
    PDPlacementRightOfFocused = 0,
    PDPlacementLeftOfFocused  = 1,
    PDPlacementEndOfStrip     = 2,
    PDPlacementStartOfStrip   = 3,
    PDPlacementBelowFocused   = 4,
    PDPlacementAboveFocused   = 5,
};

typedef NS_ENUM(NSInteger, PDFocusMode) {
    PDFocusModeDefault = 0,
    PDFocusModeCenter  = 1,
    PDFocusModeEdge    = 2,
};

typedef NS_ENUM(NSInteger, PDIndicatorStyle) {
    PDIndicatorStyleNone          = 0,
    PDIndicatorStyleDot           = 1,
    PDIndicatorStylePill          = 2,
    PDIndicatorStyleTopEdge       = 3,
    PDIndicatorStyleRoundedOutline = 4,
};

typedef NS_ENUM(NSInteger, PDAnimationStyle) {
    PDAnimationStyleEaseOutCubic = 0,
    PDAnimationStyleEaseOutExpo  = 1,
    PDAnimationStyleSpring       = 2,
    PDAnimationStyleEaseInOut    = 3,
    PDAnimationStyleEaseOutBack  = 4,
    PDAnimationStyleLinear       = 5,
};

typedef NS_ENUM(NSInteger, PDDragModifier) {
    PDDragModifierNone          = 0,
    PDDragModifierOption        = 1,
    PDDragModifierCommand       = 2,
    PDDragModifierControl       = 3,
    PDDragModifierOptionCommand = 4,
    PDDragModifierOptionShift   = 5,
    PDDragModifierCommandShift  = 6,
    PDDragModifierControlOption = 7,
};

typedef NS_ENUM(NSInteger, PDAction) {
    PDActionNone = 0,
    PDActionFocusLeft,
    PDActionFocusRight,
    PDActionFocusUp,
    PDActionFocusDown,
    PDActionFocusFirst,
    PDActionFocusLast,
    PDActionSwapLeft,
    PDActionSwapRight,
    PDActionSwapUp,
    PDActionSwapDown,
    PDActionCenterWindow,
    PDActionAnchorLeft,
    PDActionAnchorRight,
    PDActionToggleFullWidth,
    PDActionCycleWidth,
    PDActionReverseCycleWidth,
    PDActionIncreaseWidth,
    PDActionDecreaseWidth,
    PDActionSlurpIn,
    PDActionBarfOut,
    PDActionBarfActive,
    PDActionToggleStack,
    PDActionToggleFloating,
    PDActionToggleScratchWindow,
    PDActionToggleScratchLayer,
    PDActionSwitchFocusMode,
    PDActionSwitchOpenPosition,
    PDActionCycleHeight,
    PDActionReverseCycleHeight,
    PDActionIncreaseHeight,
    PDActionDecreaseHeight,
    PDActionFocusPreviousMRU,
    PDActionFocusLinearNext,
    PDActionFocusLinearPrev,
    PDActionSwitchSpaceLeft,
    PDActionSwitchSpaceRight,
    PDActionSwitchSpace1,
    PDActionSwitchSpace2,
    PDActionSwitchSpace3,
    PDActionSwitchSpace4,
    PDActionSwitchSpace5,
    PDActionSwitchSpace6,
    PDActionSwitchSpace7,
    PDActionSwitchSpace8,
    PDActionSwitchSpace9,
    PDActionMoveWindowToSpace1,
    PDActionMoveWindowToSpace2,
    PDActionMoveWindowToSpace3,
    PDActionMoveWindowToSpace4,
    PDActionMoveWindowToSpace5,
    PDActionMoveWindowToSpace6,
    PDActionMoveWindowToSpace7,
    PDActionMoveWindowToSpace8,
    PDActionMoveWindowToSpace9,
    PDActionMoveWindowScreenLeft,
    PDActionMoveWindowScreenRight,
    PDActionRetileSpace,
    PDActionToggleTiling,
};

typedef NS_ENUM(NSInteger, PDDirection) {
    PDDirectionLeft  = -1,
    PDDirectionRight =  1,
    PDDirectionUp    = -2,
    PDDirectionDown  =  2,
};

@interface PDConfig : NSObject <NSCopying>

@property (nonatomic, assign) BOOL tilingEnabled;
@property (nonatomic, assign) BOOL launchAtLogin;
@property (nonatomic, assign) double defaultWindowWidth;
@property (nonatomic, assign) double maximizeWidthPercent;
@property (nonatomic, copy) NSArray<NSNumber *> *widthPresets;
@property (nonatomic, copy) NSArray<NSNumber *> *heightPresets;
@property (nonatomic, assign) PDPlacementMode placementMode;
@property (nonatomic, assign) PDFocusMode defaultFocusMode;
@property (nonatomic, assign) BOOL autoCenterNarrowStrip;
@property (nonatomic, assign) BOOL focusFollowsMouse;
@property (nonatomic, assign) BOOL mouseFollowsFocus;
@property (nonatomic, assign) BOOL infiniteLoop;
@property (nonatomic, copy) NSArray<NSString *> *excludedApps;

@property (nonatomic, assign) double innerGap;
@property (nonatomic, assign) double outerGapTop;
@property (nonatomic, assign) double outerGapBottom;
@property (nonatomic, assign) double outerGapLeft;
@property (nonatomic, assign) double outerGapRight;
@property (nonatomic, assign) double edgeSpacing;
@property (nonatomic, assign) PDIndicatorStyle indicatorStyle;
@property (nonatomic, assign) double indicatorColorR;
@property (nonatomic, assign) double indicatorColorG;
@property (nonatomic, assign) double indicatorColorB;
@property (nonatomic, assign) double indicatorOpacity;
@property (nonatomic, assign) double indicatorWidth;
@property (nonatomic, assign) double indicatorThickness;
@property (nonatomic, assign) double indicatorOffset;
@property (nonatomic, assign) double indicatorCornerRadius;
@property (nonatomic, assign) BOOL indicatorAutoCornerRadius;

@property (nonatomic, assign) BOOL animationsEnabled;
@property (nonatomic, assign) double animationDuration;
@property (nonatomic, assign) double animationSpeed;
@property (nonatomic, assign) BOOL autoRefreshRate;
@property (nonatomic, assign) NSInteger manualRefreshRate;
@property (nonatomic, assign) PDAnimationStyle animationStyle;
@property (nonatomic, assign) double springStiffness;
@property (nonatomic, assign) double springDamping;
@property (nonatomic, assign) BOOL reducedMotion;
@property (nonatomic, assign) BOOL deferFocusActivation;

@property (nonatomic, assign) BOOL titleBarDragEnabled;
@property (nonatomic, assign) PDDragModifier dragModifier;
@property (nonatomic, assign) PDDragModifier rearrangeModifier;
@property (nonatomic, assign) NSInteger gestureFingers;
@property (nonatomic, assign) double gestureSensitivity;
@property (nonatomic, assign) BOOL gestureMomentum;
@property (nonatomic, assign) BOOL naturalScrolling;

@property (nonatomic, copy) NSDictionary<NSString *, NSDictionary *> *shortcuts;
@property (nonatomic, assign) PDAction f18Action;
@property (nonatomic, assign) PDAction f19Action;
@property (nonatomic, assign) PDAction mouseButton4Action;
@property (nonatomic, assign) PDAction mouseButton5Action;

+ (instancetype)defaultConfig;
- (NSDictionary<NSString *, id> *)toDictionary;
+ (instancetype)fromDictionary:(NSDictionary<NSString *, id> *)dict;
+ (NSString *)actionNameForAction:(PDAction)action;
+ (PDAction)actionForName:(NSString *)name;
+ (NSString *)displayTitleForAction:(PDAction)action;

@end

NS_ASSUME_NONNULL_END

#endif
