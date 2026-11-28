#import "PDFocusIndicator.h"
#import "PDSkyLight.h"
#import <QuartzCore/QuartzCore.h>

@interface PDOverlayWindow : NSWindow
@end

@implementation PDOverlayWindow
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

@implementation PDFocusIndicator {
    PDConfig *_config;
    PDOverlayWindow *_window;
    CAShapeLayer *_shapeLayer;
    CALayer *_outlineLayer;
    BOOL _visible;
    CGRect _lastCGFrame;
    NSRect _lastOverlayRect;
    CGWindowID _lastTargetWID;
    CGWindowID _radiusWindowID;
    CGWindowID _requestedRadiusWindowID;
    double _detectedRadius;
    BOOL _radiusLookupInFlight;
    uint64_t _configVersion;
    uint64_t _appliedConfigVersion;
}

+ (instancetype)shared {
    static PDFocusIndicator *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[PDFocusIndicator alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _config = [PDConfig defaultConfig];
        _configVersion = 1;
    }
    return self;
}

- (void)ensureWindow {
    if (_window) return;
    _window = [[PDOverlayWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100)
                                                 styleMask:NSWindowStyleMaskBorderless
                                                   backing:NSBackingStoreBuffered
                                                     defer:YES];
    _window.opaque = NO;
    _window.backgroundColor = [NSColor clearColor];
    _window.hasShadow = NO;
    _window.ignoresMouseEvents = YES;
    _window.releasedWhenClosed = NO;
    _window.level = NSNormalWindowLevel;
    _window.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                                 NSWindowCollectionBehaviorTransient |
                                 NSWindowCollectionBehaviorIgnoresCycle |
                                 NSWindowCollectionBehaviorFullScreenNone;

    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    content.wantsLayer = YES;
    content.layer.backgroundColor = [NSColor clearColor].CGColor;

    _shapeLayer = [CAShapeLayer layer];
    _shapeLayer.contentsScale = NSScreen.mainScreen.backingScaleFactor ?: 2.0;
    [content.layer addSublayer:_shapeLayer];

    _outlineLayer = [CALayer layer];
    _outlineLayer.backgroundColor = [NSColor clearColor].CGColor;
    _outlineLayer.cornerCurve = kCACornerCurveContinuous;
    _outlineLayer.hidden = YES;
    _outlineLayer.contentsScale = NSScreen.mainScreen.backingScaleFactor ?: 2.0;
    [content.layer addSublayer:_outlineLayer];

    _window.contentView = content;
    _appliedConfigVersion = 0;
}

- (void)releaseWindowResources {
    if (_window) {
        [_window orderOut:nil];
        _window.contentView = nil;
        _window = nil;
        _shapeLayer = nil;
        _outlineLayer = nil;
    }
    _visible = NO;
    _lastTargetWID = kCGNullWindowID;
    _requestedRadiusWindowID = kCGNullWindowID;
    _radiusWindowID = kCGNullWindowID;
    _lastCGFrame = CGRectZero;
    _lastOverlayRect = NSZeroRect;
    _appliedConfigVersion = 0;
}

- (void)applyConfig:(PDConfig *)config {
    if (_config.tilingEnabled == config.tilingEnabled &&
        _config.indicatorStyle == config.indicatorStyle &&
        _config.indicatorThickness == config.indicatorThickness &&
        _config.indicatorWidth == config.indicatorWidth &&
        _config.indicatorOffset == config.indicatorOffset &&
        _config.indicatorCornerRadius == config.indicatorCornerRadius &&
        _config.indicatorAutoCornerRadius == config.indicatorAutoCornerRadius &&
        _config.indicatorColorR == config.indicatorColorR &&
        _config.indicatorColorG == config.indicatorColorG &&
        _config.indicatorColorB == config.indicatorColorB &&
        _config.indicatorOpacity == config.indicatorOpacity) {
        return;
    }
    _config = [config copy];
    _configVersion++;
    if (_config.indicatorStyle == PDIndicatorStyleNone || !_config.tilingEnabled) {

        [self releaseWindowResources];
        return;
    }
    if (_visible && !CGRectIsEmpty(_lastCGFrame)) {
        [self updateVisible:YES cgFrame:_lastCGFrame targetWindowID:_lastTargetWID];
    }
}

- (void)hide {
    [self releaseWindowResources];
}

- (void)requestCornerRadius {
    CGWindowID windowID = _requestedRadiusWindowID;
    if (!windowID || _radiusLookupInFlight || _radiusWindowID == windowID) return;
    _radiusLookupInFlight = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        double radius = [[PDSkyLight shared] cornerRadiusForWindowID:windowID];
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_radiusLookupInFlight = NO;
            if (self->_requestedRadiusWindowID == windowID) {
                self->_radiusWindowID = windowID;
                self->_detectedRadius = radius;
                if (self->_visible && self->_lastTargetWID == windowID && isfinite(radius)) {
                    self->_appliedConfigVersion = 0;
                    [self updateVisible:YES cgFrame:self->_lastCGFrame targetWindowID:windowID];
                }
            } else {
                [self requestCornerRadius];
            }
        });
    });
}

- (void)updateVisible:(BOOL)visible cgFrame:(CGRect)cgFrame targetWindowID:(CGWindowID)windowID {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self updateVisible:visible cgFrame:cgFrame targetWindowID:windowID];
        });
        return;
    }

    if (!visible || !_config.tilingEnabled || _config.indicatorStyle == PDIndicatorStyleNone ||
        cgFrame.size.width < 20.0 || cgFrame.size.height < 20.0) {
        if (_config.indicatorStyle == PDIndicatorStyleNone || !_config.tilingEnabled) {
            [self releaseWindowResources];
        } else if (_visible && _config.indicatorStyle == PDIndicatorStyleRoundedOutline) {
            [_window orderOut:nil];
            _visible = NO;
        } else if (_visible) {
            [self hide];
        }
        return;
    }

    CGRect roundedCG = CGRectMake(round(cgFrame.origin.x), round(cgFrame.origin.y),
                                  round(cgFrame.size.width), round(cgFrame.size.height));
    BOOL configMatches = (_appliedConfigVersion == _configVersion);
    BOOL widMatches = (_lastTargetWID == windowID);
    BOOL autoRadius = _config.indicatorStyle == PDIndicatorStyleRoundedOutline && _config.indicatorAutoCornerRadius;
    _requestedRadiusWindowID = autoRadius ? windowID : kCGNullWindowID;
    if (autoRadius) [self requestCornerRadius];

    if (_visible && _window && configMatches && widMatches &&
        fabs(roundedCG.origin.x - _lastCGFrame.origin.x) < 0.5 &&
        fabs(roundedCG.origin.y - _lastCGFrame.origin.y) < 0.5 &&
        fabs(roundedCG.size.width - _lastCGFrame.size.width) < 0.5 &&
        fabs(roundedCG.size.height - _lastCGFrame.size.height) < 0.5) {
        return;
    }

    if (_visible && _window && configMatches && (widMatches || !autoRadius) &&
        fabs(roundedCG.size.width - _lastCGFrame.size.width) < 0.5 &&
        fabs(roundedCG.size.height - _lastCGFrame.size.height) < 0.5) {
        double dx = roundedCG.origin.x - _lastCGFrame.origin.x;
        double dy = -(roundedCG.origin.y - _lastCGFrame.origin.y);
        NSPoint newOrigin = NSMakePoint(round(_lastOverlayRect.origin.x + dx),
                                        round(_lastOverlayRect.origin.y + dy));
        _lastCGFrame = roundedCG;
        if (!NSEqualPoints(_lastOverlayRect.origin, newOrigin)) {
            _lastOverlayRect.origin = newOrigin;
            [_window setFrameOrigin:newOrigin];
        }

        if (!widMatches) {
            _lastTargetWID = windowID;
            if (windowID != kCGNullWindowID) {
                [_window orderWindow:NSWindowAbove relativeTo:(NSInteger)windowID];
            } else {
                [_window orderFront:nil];
            }
        }
        return;
    }

    [self ensureWindow];
    BOOL wasHidden = !_visible;
    _visible = YES;
    _lastCGFrame = roundedCG;
    _lastTargetWID = windowID;
    _appliedConfigVersion = _configVersion;

    NSRect winAppKitFrame = [PDSkyLight appKitRectFromCGRect:roundedCG];
    PDIndicatorStyle style = _config.indicatorStyle;
    double thickness = fmax(1.0, fmin(16.0, _config.indicatorThickness));
    double indWidth  = fmax(4.0, fmin(320.0, _config.indicatorWidth));
    double offset    = _config.indicatorOffset;
    double radius    = fmax(0.0, _config.indicatorCornerRadius);
    if (autoRadius && _radiusWindowID == windowID && isfinite(_detectedRadius)) radius = _detectedRadius;

    NSColor *color = [NSColor colorWithSRGBRed:_config.indicatorColorR
                                         green:_config.indicatorColorG
                                          blue:_config.indicatorColorB
                                         alpha:fmax(0.05, fmin(1.0, _config.indicatorOpacity))];

    NSRect overlayRect = NSZeroRect;
    CGMutablePathRef path = NULL;
    BOOL isStroke = (style == PDIndicatorStyleRoundedOutline);

    switch (style) {
        case PDIndicatorStyleDot: {
            double d = fmax(4.0, fmin(28.0, thickness * 2.0));
            double pad = 2.0;
            double box = d + pad * 2.0;
            double cx = NSMidX(winAppKitFrame);
            double cy = NSMaxY(winAppKitFrame) + offset + d * 0.5;
            overlayRect = NSMakeRect(round(cx - box * 0.5), round(cy - box * 0.5), box, box);
            path = CGPathCreateMutable();
            CGPathAddEllipseInRect(path, NULL, CGRectMake(pad, pad, d, d));
            break;
        }
        case PDIndicatorStylePill: {
            double w = fmin(indWidth, winAppKitFrame.size.width * 0.6);
            double h = thickness;
            double pad = 2.0;
            double cx = NSMidX(winAppKitFrame);
            double y = NSMaxY(winAppKitFrame) + offset;
            overlayRect = NSMakeRect(round(cx - (w + pad * 2.0) * 0.5), round(y - pad), w + pad * 2.0, h + pad * 2.0);
            path = CGPathCreateMutable();
            CGPathAddRoundedRect(path, NULL, CGRectMake(pad, pad, w, h), h * 0.5, h * 0.5);
            break;
        }
        case PDIndicatorStyleTopEdge: {
            double inset = fmin(radius, winAppKitFrame.size.width * 0.15);
            double w = fmax(20.0, winAppKitFrame.size.width - inset * 2.0);
            double h = thickness;
            double pad = 2.0;
            double x = winAppKitFrame.origin.x + inset;
            double y = NSMaxY(winAppKitFrame) - h * 0.5 + offset * 0.25;
            overlayRect = NSMakeRect(round(x - pad), round(y - pad), w + pad * 2.0, h + pad * 2.0);
            path = CGPathCreateMutable();
            CGPathAddRoundedRect(path, NULL, CGRectMake(pad, pad, w, h), h * 0.5, h * 0.5);
            break;
        }
        case PDIndicatorStyleRoundedOutline: {
            double pad = ceil(thickness) + 2.0;
            overlayRect = NSInsetRect(winAppKitFrame, -pad, -pad);

            break;
        }
        case PDIndicatorStyleNone:
            break;
    }

    _lastOverlayRect = overlayRect;
    PDDisplayInfo *disp = [[PDSkyLight shared] displayInfoContainingCGPoint:CGPointMake(CGRectGetMidX(roundedCG), CGRectGetMidY(roundedCG))];
    double scale = (disp && disp.backingScale > 0) ? disp.backingScale : 2.0;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    [_window setFrame:overlayRect display:NO];
    _window.contentView.frame = NSMakeRect(0, 0, overlayRect.size.width, overlayRect.size.height);

    if (isStroke) {
        _shapeLayer.hidden = YES;
        _shapeLayer.path = NULL;

        double pad = ceil(thickness) + 2.0;
        CGRect outerRect = CGRectMake(pad - thickness,
                                      pad - thickness,
                                      winAppKitFrame.size.width + thickness * 2.0,
                                      winAppKitFrame.size.height + thickness * 2.0);
        double outerRadius = fmin(radius + thickness, fmin(outerRect.size.width, outerRect.size.height) * 0.5);
        _outlineLayer.hidden = NO;
        _outlineLayer.contentsScale = scale;
        _outlineLayer.frame = outerRect;
        _outlineLayer.cornerRadius = outerRadius;
        _outlineLayer.cornerCurve = kCACornerCurveContinuous;
        _outlineLayer.borderWidth = thickness;
        _outlineLayer.borderColor = color.CGColor;
    } else {
        _outlineLayer.hidden = YES;
        _shapeLayer.hidden = NO;
        _shapeLayer.frame = _window.contentView.bounds;
        _shapeLayer.contentsScale = scale;
        _shapeLayer.path = path;
        _shapeLayer.fillColor = color.CGColor;
        _shapeLayer.strokeColor = nil;
        _shapeLayer.lineWidth = 0.0;
    }

    [CATransaction commit];
    if (path) CGPathRelease(path);

    if (wasHidden || !widMatches) {
        if (windowID != kCGNullWindowID) {
            [_window orderWindow:NSWindowAbove relativeTo:(NSInteger)windowID];
        } else {
            [_window orderFront:nil];
        }
    }
}

@end
