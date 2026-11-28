#import "PDTilingEngine.h"
#import "PDSkyLight.h"
#import <mach/mach_time.h>

static double pd_engine_now(void) {
    static mach_timebase_info_data_t tb = {0, 0};
    if (tb.denom == 0) mach_timebase_info(&tb);
    return (double)mach_absolute_time() * (double)tb.numer / (double)tb.denom / 1e9;
}

@implementation PDTilingEngine {
    PDConfig *_config;
    BOOL _isRunning;
    NSMutableDictionary<NSNumber *, PDStripSpace *> *_spaces;
    NSDictionary<NSNumber *, PDStripSpace *> *_savedSpaces;
    dispatch_group_t _pendingFrameRestore;
    BOOL _startAfterRestore;
    NSMutableSet<NSNumber *> *_floatingIDs;
    NSMutableDictionary<NSNumber *, PDManagedWindow *> *_scratchWindows;
    BOOL _scratchFocused;
    PDWindowWatcher *_watcher;
    PDDisplayLinkDriver *_displayLink;

    uint64_t _interactiveSpaceID;
    double _pendingInteractiveDeltaX;

    NSPanel *_tileDropPreview;
    BOOL _rearranging;
    uint64_t _rearrangeSpaceID;
    CGWindowID _rearrangeWindowID;
    CGWindowID _pendingNativeDragWindowID;
    BOOL _pointerDragActive;

    PDManagedWindow *_pendingFocusWindow;
    BOOL _pendingFocusWarpMouse;
    dispatch_block_t _pendingFocusTimer;
    dispatch_block_t _pendingSettleTimer;
    dispatch_block_t _pendingRaiseTimer1;
    dispatch_block_t _pendingRaiseTimer2;
    uint64_t _cachedActiveSpaceID;
    double _lastSettleTimestamp;
    double _suppressMouseFocusUntil;

    CGWindowID _hoverCandidateID;
    double _hoverStartTime;

}

+ (instancetype)shared {
    static PDTilingEngine *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[PDTilingEngine alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _config = [PDConfig defaultConfig];
        _spaces = [NSMutableDictionary dictionary];
        _floatingIDs = [NSMutableSet set];
        _scratchWindows = [NSMutableDictionary dictionary];
        _watcher = [[PDWindowWatcher alloc] init];
        _watcher.delegate = self;

        __weak typeof(self) weakSelf = self;
        _watcher.shouldDeferReconcile = ^BOOL{
            PDTilingEngine *s = weakSelf;
            if (!s) return NO;
            return s->_displayLink.isRunning || s->_interactiveSpaceID != 0 || s->_rearranging;
        };
        _displayLink = [[PDDisplayLinkDriver alloc] initWithTickBlock:^BOOL(double dt, double now) {
            return [weakSelf onAnimationTickDT:dt now:now];
        }];
        [PDAXWorker shared].onScrollBatchCommitted = ^{
            if (![[PDAXWorker shared] isScrollBatchInFlight]) {
                [weakSelf notifyFocusIndicator];
            }
        };
    }
    return self;
}

- (PDConfig *)config { return _config; }
- (BOOL)isRunning { return _isRunning; }
- (PDWindowWatcher *)watcher { return _watcher; }
- (PDDisplayLinkDriver *)displayLink { return _displayLink; }
- (BOOL)hasPendingFocusActivation { return _pendingFocusWindow != nil; }

- (uint64_t)fastActiveSpaceID {
    if (_cachedActiveSpaceID == 0) {
        _cachedActiveSpaceID = [[PDSkyLight shared] activeSpaceID];
    }
    return _cachedActiveSpaceID;
}

- (nullable PDStripSpace *)stripSpaceForID:(uint64_t)spaceID {
    return _spaces[@(spaceID)];
}

- (PDStripSpace *)spaceForID:(uint64_t)spaceID {
    PDStripSpace *sp = _spaces[@(spaceID)];
    if (!sp) {
        sp = [[PDStripSpace alloc] initWithSpaceID:spaceID];
        sp.focusMode = _config.defaultFocusMode;
        sp.cachedDisplay = [self displayForSpaceID:spaceID];
        _spaces[@(spaceID)] = sp;
    }
    return sp;
}

- (PDFocusMode)activeSpaceFocusMode {
    uint64_t sid = [[PDSkyLight shared] activeSpaceID];
    PDStripSpace *sp = _spaces[@(sid)];
    return sp ? sp.focusMode : _config.defaultFocusMode;
}

- (PDDisplayInfo *)displayForSpaceID:(uint64_t)spaceID {
    return [[PDSkyLight shared] displayInfoForSpaceID:spaceID] ?: [[PDSkyLight shared] primaryDisplay];
}

- (void)startWithConfig:(PDConfig *)config {
    _config = [config copy];
    if (!_config.tilingEnabled) {
        [self stop];
        return;
    }

    if (_pendingFrameRestore) {
        _startAfterRestore = YES;
        return;
    }

    if (_isRunning) {
        [self applyConfig:_config];
        return;
    }

    _isRunning = YES;
    [_spaces removeAllObjects];
    [[PDSkyLight shared] invalidateCache];
    _cachedActiveSpaceID = [[PDSkyLight shared] activeSpaceID];

    PDDisplayInfo *primary = [[PDSkyLight shared] primaryDisplay];
    [_displayLink configureAutoRefreshRate:_config.autoRefreshRate
                                  manualHz:_config.manualRefreshRate
                                forDisplay:primary];

    [_watcher startWithConfig:_config];

    for (NSNumber *sidNum in _spaces) {
        PDStripSpace *sp = _spaces[sidNum];
        PDDisplayInfo *disp = [self displayForSpaceID:sp.spaceID];
        if (!disp) continue;
        PDStripSpace *saved = _savedSpaces[sidNum];
        if (saved) [sp restoreLayoutFromSpace:saved display:disp config:_config];
        [sp recomputeStripGeometryWithConfig:_config snapDisplayX:YES];
        PDManagedWindow *fw = [_watcher currentlyFocusedWindow];
        double now = pd_engine_now();
        if (fw && [sp containsWindowID:fw.windowID]) {
            fw.lastFocusedTimestamp = now;
            [sp scrollToWindowID:fw.windowID mode:PDFramingModeEnsureVisible display:disp config:_config now:now animated:NO];
        } else {
            [sp reconcileViewportAfterLayoutWithDisplay:disp config:_config now:now animated:NO];
        }
        [sp commitLayoutToWorker:[PDAXWorker shared] display:disp config:_config forceResize:YES];
    }

    _savedSpaces = nil;

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(300 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
        if (!self->_isRunning) return;
        [self reconcileActiveSpaceAfterSettle];
    });

    [self notifyFocusIndicator];
    if (self.onStateChanged) self.onStateChanged(YES);
}

- (void)applyConfig:(PDConfig *)config {
    BOOL wasEnabled = _config.tilingEnabled;
    BOOL gapsChanged = (fabs(_config.innerGap - config.innerGap) > 0.01 ||
                        fabs(_config.outerGapTop - config.outerGapTop) > 0.01 ||
                        fabs(_config.outerGapBottom - config.outerGapBottom) > 0.01 ||
                        fabs(_config.outerGapLeft - config.outerGapLeft) > 0.01 ||
                        fabs(_config.outerGapRight - config.outerGapRight) > 0.01 ||
                        fabs(_config.edgeSpacing - config.edgeSpacing) > 0.01);
    BOOL focusModeChanged = (_config.defaultFocusMode != config.defaultFocusMode);
    BOOL autoCenterChanged = (_config.autoCenterNarrowStrip != config.autoCenterNarrowStrip);

    _config = [config copy];

    if (_pendingFrameRestore) {
        _startAfterRestore = _config.tilingEnabled;
        return;
    }

    if (!_config.tilingEnabled && _isRunning) {
        [self stop];
        return;
    }
    if (_config.tilingEnabled && !_isRunning && !wasEnabled) {
        [self startWithConfig:_config];
        return;
    }
    if (!_isRunning) return;

    [_watcher updateConfig:_config];

    BOOL removedNewlyExcluded = NO;
    for (NSNumber *sidNum in [_spaces.allKeys copy]) {
        PDStripSpace *sp = _spaces[sidNum];
        NSMutableArray<NSNumber *> *toRemove = [NSMutableArray array];
        for (PDStripColumn *col in sp.columns) {
            for (PDManagedWindow *w in col.windows) {
                if ([_watcher isExcludedBundleID:w.bundleID appName:w.appName]) {
                    [toRemove addObject:@(w.windowID)];
                }
            }
        }
        if (toRemove.count > 0) {
            removedNewlyExcluded = YES;
            for (NSNumber *widNum in toRemove) {
                [sp removeWindowID:(CGWindowID)widNum.unsignedIntValue];
            }
            PDDisplayInfo *d = [self displayForSpaceID:sp.spaceID];
            if (d) {
                [sp recomputeStripGeometryWithConfig:_config snapDisplayX:NO];
                [sp commitLayoutToWorker:[PDAXWorker shared] display:d config:_config forceResize:YES];
            }
        }
    }
    if (removedNewlyExcluded) {
        [self wakeDisplayLinkForSpaceID:[[PDSkyLight shared] activeSpaceID]];
        [self raiseFloatingWindowsOnActiveSpaceAfterDelay:0.05];
    }

    PDDisplayInfo *activeDisp = [self displayForSpaceID:[[PDSkyLight shared] activeSpaceID]];
    [_displayLink configureAutoRefreshRate:_config.autoRefreshRate
                                  manualHz:_config.manualRefreshRate
                                forDisplay:activeDisp];

    if (gapsChanged || focusModeChanged || autoCenterChanged) {
        double now = pd_engine_now();
        for (NSNumber *sidNum in _spaces) {
            PDStripSpace *sp = _spaces[sidNum];
            PDDisplayInfo *disp = [self displayForSpaceID:sp.spaceID];
            if (!disp) continue;
            if (gapsChanged) {
                [sp recomputeStripGeometryWithConfig:_config snapDisplayX:NO];
                [sp commitLayoutToWorker:[PDAXWorker shared] display:disp config:_config forceResize:YES];
            }
            if (focusModeChanged) {
                [sp setFocusMode:_config.defaultFocusMode display:disp config:_config now:now animated:YES];
            } else if (autoCenterChanged || gapsChanged) {
                [sp reconcileViewportAfterLayoutWithDisplay:disp config:_config now:now animated:YES];
            }
        }
        [self wakeDisplayLinkForSpaceID:[[PDSkyLight shared] activeSpaceID]];
    }
    [self notifyFocusIndicator];
    if (self.onBehaviorModeChanged) {
        self.onBehaviorModeChanged([self activeSpaceFocusMode], _config.placementMode);
    }
}

- (void)stop {
    _startAfterRestore = NO;
    if (!_isRunning) {
        if (self.onFocusIndicatorUpdate) self.onFocusIndicatorUpdate(NO, CGRectZero, kCGNullWindowID);
        return;
    }
    _isRunning = NO;
    [_displayLink stop];
    if (_pendingFocusTimer) {
        dispatch_block_cancel(_pendingFocusTimer);
        _pendingFocusTimer = nil;
    }
    if (_pendingSettleTimer) {
        dispatch_block_cancel(_pendingSettleTimer);
        _pendingSettleTimer = nil;
    }
    if (_pendingRaiseTimer1) {
        dispatch_block_cancel(_pendingRaiseTimer1);
        _pendingRaiseTimer1 = nil;
    }
    if (_pendingRaiseTimer2) {
        dispatch_block_cancel(_pendingRaiseTimer2);
        _pendingRaiseTimer2 = nil;
    }
    _pendingFocusWindow = nil;
    _scratchFocused = NO;
    _cachedActiveSpaceID = 0;
    _pendingNativeDragWindowID = kCGNullWindowID;
    _pointerDragActive = NO;
    [_watcher stop];
    _interactiveSpaceID = 0;
    _pendingInteractiveDeltaX = 0.0;
    [self cancelRearrange];

    _savedSpaces = [_spaces copy];
    NSMutableArray<PDManagedWindow *> *windows = [NSMutableArray array];
    for (PDStripSpace *space in _spaces.allValues) {
        for (PDStripColumn *column in space.columns) {
            [windows addObjectsFromArray:column.windows];
        }
    }
    [_spaces removeAllObjects];
    _pendingFrameRestore = [[PDAXWorker shared] restoreUntiledWindows:windows];
    dispatch_group_notify(_pendingFrameRestore, dispatch_get_main_queue(), ^{
        self->_pendingFrameRestore = nil;
        if (self->_startAfterRestore) {
            self->_startAfterRestore = NO;
            [self startWithConfig:self->_config];
        }
    });

    if (self.onFocusIndicatorUpdate) {
        self.onFocusIndicatorUpdate(NO, CGRectZero, kCGNullWindowID);
    }
    if (self.onStateChanged) self.onStateChanged(NO);
}

- (void)afterWindowFrameRestore:(dispatch_block_t)completion {
    if (_pendingFrameRestore) {
        dispatch_group_notify(_pendingFrameRestore, dispatch_get_main_queue(), completion);
    } else {
        dispatch_async(dispatch_get_main_queue(), completion);
    }
}

- (void)restart {
    PDConfig *cfg = [_config copy];
    cfg.tilingEnabled = YES;
    [self stop];
    [self startWithConfig:cfg];
}

- (void)wakeDisplayLinkForSpaceID:(uint64_t)spaceID {
    if (!_isRunning) return;
    if (_pendingSettleTimer) {
        dispatch_block_cancel(_pendingSettleTimer);
        _pendingSettleTimer = nil;
    }
    PDDisplayInfo *disp = [self displayForSpaceID:spaceID];
    BOOL wasRunning = _displayLink.isRunning;
    [_displayLink ensureRunningOnDisplay:disp];
    if (!wasRunning && _config.indicatorStyle == PDIndicatorStyleRoundedOutline) [self notifyFocusIndicator];
}

- (void)scheduleSettleReconciliation {
    if (_pendingSettleTimer) {
        dispatch_block_cancel(_pendingSettleTimer);
        _pendingSettleTimer = nil;
    }
    __weak typeof(self) weakSelf = self;
    dispatch_block_t block = dispatch_block_create(0, ^{
        PDTilingEngine *strong = weakSelf;
        if (!strong || !strong->_isRunning) return;
        strong->_pendingSettleTimer = nil;
        if (strong->_displayLink.isRunning || strong->_interactiveSpaceID != 0 || strong->_rearranging) return;
        CGWindowID pendingID = strong->_pendingNativeDragWindowID;
        strong->_pendingNativeDragWindowID = kCGNullWindowID;
        if (pendingID != kCGNullWindowID) {
            PDManagedWindow *focused = [strong->_watcher currentlyFocusedWindow];
            if (focused.windowID == pendingID) [strong finishNativeDragForWindow:focused];
        }
        if (!strong->_displayLink.isRunning && !strong->_pointerDragActive) {
            [strong reconcileActiveSpaceAfterSettle];
            [strong notifyFocusIndicator];
        }
    });
    _pendingSettleTimer = block;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(220 * NSEC_PER_MSEC)), dispatch_get_main_queue(), block);
}

- (void)reconcileActiveSpaceAfterSettle {
    uint64_t activeSID = [self fastActiveSpaceID];
    PDStripSpace *sp = _spaces[@(activeSID)];
    PDDisplayInfo *disp = sp.cachedDisplay ?: [self displayForSpaceID:activeSID];
    if (!sp || !disp || sp.columns.count == 0) return;

    double prevSettle = _lastSettleTimestamp;
    _lastSettleTimestamp = CFAbsoluteTimeGetCurrent();

    [self raiseFloatingWindowsOnActiveSpaceAfterDelay:0.04];
    CGRect canvas = [PDStripSpace canvasForDisplay:disp config:_config];
    NSMutableArray<PDManagedWindow *> *candidates = [NSMutableArray array];
    NSMutableArray<NSNumber *> *windowIDs = [NSMutableArray array];
    for (PDStripColumn *col in sp.columns) {
        double logicalX = canvas.origin.x + (col.displayStripX - sp.viewportX);
        BOOL isOnScreen = (logicalX + col.width > disp.cgFrame.origin.x - 40.0) &&
                          (logicalX < CGRectGetMaxX(disp.cgFrame) + 40.0);
        if (!isOnScreen) continue;

        for (NSInteger r = 0; r < (NSInteger)col.windows.count; r++) {
            PDManagedWindow *win = col.windows[r];

            if (prevSettle > 0.0 && win.lastSelfMoveTimestamp < prevSettle &&
                win.windowID != sp.focusedWindowID) continue;
            [candidates addObject:win];
            [windowIDs addObject:@(win.windowID)];
        }
    }

    NSDictionary<NSNumber *, NSValue *> *bounds = [[PDSkyLight shared] windowBoundsForWindowIDs:windowIDs];
    for (PDManagedWindow *win in candidates) {
        CGRect expected = CGRectZero;
        if (![sp currentScreenFrameForWindowID:win.windowID display:disp config:_config outFrame:&expected]) continue;
        NSValue *actual = bounds[@(win.windowID)];
        if (actual) {
            CGRect frame = actual.rectValue;
            if (CGRectEqualToRect(frame, expected) ||
                (win.hasAppliedFrame && CGRectEqualToRect(frame, win.lastAppliedFrame) &&
                 CGPointEqualToPoint(frame.origin, expected.origin) &&
                 frame.size.width == expected.size.width && frame.size.height <= expected.size.height + 0.5)) continue;
        }

        __weak typeof(self) weakSelf = self;
        [[PDAXWorker shared] verifyAndReconcileWindow:win expectedFrame:expected completion:^(BOOL widthConstrained, double actualWidth) {
            PDTilingEngine *strongSelf = weakSelf;
            if (!strongSelf || !strongSelf->_isRunning) return;
            if (!strongSelf->_displayLink.isRunning) [strongSelf notifyFocusIndicator];
            if (!widthConstrained) return;
            PDStripSpace *curSp = strongSelf->_spaces[@(activeSID)];
            PDDisplayInfo *curDisp = curSp.cachedDisplay ?: [strongSelf displayForSpaceID:activeSID];
            if (!curSp || !curDisp) return;
            NSInteger cIdx = -1;
            if ([curSp windowWithID:win.windowID outCol:&cIdx outRow:nil] && cIdx >= 0) {
                CGRect cCanvas = [PDStripSpace canvasForDisplay:curDisp config:strongSelf->_config];
                double clampedW = fmin(cCanvas.size.width, actualWidth);
                if (fabs(curSp.columns[cIdx].width - clampedW) > 4.0) {
                    curSp.columns[cIdx].width = clampedW;
                    [curSp recomputeStripGeometryWithConfig:strongSelf->_config snapDisplayX:NO];
                    [strongSelf wakeDisplayLinkForSpaceID:activeSID];
                }
            }
        }];
    }
}

- (BOOL)onAnimationTickDT:(double)dt now:(double)now {
    if (!_isRunning) return NO;

    PDAXWorker *worker = [PDAXWorker shared];

    if ([worker isScrollBatchInFlight]) return YES;

    BOOL anyAnimating = NO;

    if (_interactiveSpaceID != 0 && fabs(_pendingInteractiveDeltaX) > 0.01) {
        PDStripSpace *isp = _spaces[@(_interactiveSpaceID)];
        PDDisplayInfo *disp = isp.cachedDisplay ?: [self displayForSpaceID:_interactiveSpaceID];
        if (isp && disp) {
            isp.cachedDisplay = disp;
            [isp applyInteractiveDeltaX:_pendingInteractiveDeltaX display:disp config:_config];
        }
        _pendingInteractiveDeltaX = 0.0;
    }

    for (NSNumber *sidNum in _spaces) {
        PDStripSpace *sp = _spaces[sidNum];
        if (sp.columns.count == 0) continue;

        if (![sp hasActiveMotion]) continue;

        PDDisplayInfo *disp = sp.cachedDisplay ?: [self displayForSpaceID:sp.spaceID];
        if (!disp) continue;
        sp.cachedDisplay = disp;

        BOOL moving = [sp stepAnimationWithDT:dt now:now display:disp config:_config];

        [sp commitLayoutToWorker:worker display:disp config:_config forceResize:NO];
        if (moving) anyAnimating = YES;
    }

    if ([worker isScrollBatchInFlight]) return YES;
    [self notifyFocusIndicator];

    if (!anyAnimating) {
        [self flushDeferredFocusActivation];
        [self scheduleSettleReconciliation];
    }

    return anyAnimating;
}

- (void)notifyFocusIndicator {
    if (!self.onFocusIndicatorUpdate) return;
    BOOL hideOutline = _config.indicatorStyle == PDIndicatorStyleRoundedOutline &&
        (_pointerDragActive || _displayLink.isRunning || _interactiveSpaceID != 0 || _rearranging);
    if (!_isRunning || _scratchFocused || hideOutline || _config.indicatorStyle == PDIndicatorStyleNone) {
        self.onFocusIndicatorUpdate(NO, CGRectZero, kCGNullWindowID);
        return;
    }
    if ([[PDAXWorker shared] isScrollBatchInFlight]) return;
    uint64_t activeSID = [self fastActiveSpaceID];
    PDStripSpace *sp = _spaces[@(activeSID)];
    if (!sp || sp.focusedWindowID == kCGNullWindowID) {
        self.onFocusIndicatorUpdate(NO, CGRectZero, kCGNullWindowID);
        return;
    }
    PDDisplayInfo *disp = sp.cachedDisplay ?: [self displayForSpaceID:activeSID];
    if (disp) sp.cachedDisplay = disp;
    CGRect frame = CGRectZero;
    if (disp && [sp currentScreenFrameForWindowID:sp.focusedWindowID display:disp config:_config outFrame:&frame]) {
        if (_config.indicatorStyle == PDIndicatorStyleRoundedOutline) {
            PDManagedWindow *focused = [sp windowWithID:sp.focusedWindowID outCol:nil outRow:nil];
            if (focused.hasAppliedFrame) {
                CGRect applied = focused.lastAppliedFrame;
                if (fabs(applied.origin.x - frame.origin.x) <= 1.0 &&
                    fabs(applied.origin.y - frame.origin.y) <= 1.0 &&
                    applied.size.width >= 20.0 && applied.size.height >= 20.0) frame = applied;
            }
        }
        self.onFocusIndicatorUpdate(YES, frame, sp.focusedWindowID);
    } else {
        self.onFocusIndicatorUpdate(NO, CGRectZero, kCGNullWindowID);
    }
}

- (NSSet<NSNumber *> *)tiledWindowIDsOnActiveSpace {
    uint64_t sid = [[PDSkyLight shared] activeSpaceID];
    PDStripSpace *sp = _spaces[@(sid)];
    NSMutableSet<NSNumber *> *ids = [NSMutableSet set];
    for (PDStripColumn *col in sp.columns) {
        for (PDManagedWindow *w in col.windows) {
            [ids addObject:@(w.windowID)];
        }
    }
    return ids;
}

- (NSArray<NSDictionary *> *)buriedOverlayTargetsBeforeFocusing:(CGWindowID)targetWID {
    return [_watcher buriedOverlayTargetsWithFloatingIDs:_floatingIDs
                                         tiledWindowIDs:[self tiledWindowIDsOnActiveSpace]
                                        focusedWindowID:targetWID];
}

- (void)scheduleActivationForWindow:(PDManagedWindow *)win warpMouse:(BOOL)warpMouse {
    if (!win) return;
    _pendingFocusWindow = win;
    _pendingFocusWarpMouse = warpMouse;

    if (_pendingFocusTimer) {
        dispatch_block_cancel(_pendingFocusTimer);
        _pendingFocusTimer = nil;
    }

    if (!_config.deferFocusActivation || !_config.animationsEnabled || _config.reducedMotion) {
        [self flushDeferredFocusActivation];
        return;
    }

    __weak typeof(self) weakSelf = self;
    dispatch_block_t block = dispatch_block_create(0, ^{
        PDTilingEngine *strong = weakSelf;
        if (!strong) return;
        strong->_pendingFocusTimer = nil;
        if (!strong->_displayLink.isRunning) {
            [strong flushDeferredFocusActivation];
        }
    });
    _pendingFocusTimer = block;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(55 * NSEC_PER_MSEC)), dispatch_get_main_queue(), block);
}

- (void)cancelPendingFocusActivation {
    if (_pendingFocusTimer) {
        dispatch_block_cancel(_pendingFocusTimer);
        _pendingFocusTimer = nil;
    }
    _pendingFocusWindow = nil;
}

- (void)flushDeferredFocusActivation {
    PDManagedWindow *target = _pendingFocusWindow;
    if (!target) return;
    BOOL warpMouse = _pendingFocusWarpMouse;
    [self cancelPendingFocusActivation];
    PDSkyLight *skyLight = [PDSkyLight shared];
    if (![skyLight isUserSpace:[skyLight activeSpaceID]]) return;
    NSArray<NSDictionary *> *liftTargets = [self buriedOverlayTargetsBeforeFocusing:target.windowID];
    [[PDAXWorker shared] focusWindowAsync:target activateApp:YES liftFirstTargets:liftTargets completion:^(__unused double latencyMs) {
        [self raiseFloatingWindowsOnActiveSpaceAfterDelay:0.04];
        [self raiseFloatingWindowsOnActiveSpaceAfterDelay:0.13];
    }];

    if (warpMouse && _config.mouseFollowsFocus) {
        uint64_t sid = [[PDSkyLight shared] activeSpaceID];
        PDStripSpace *sp = _spaces[@(sid)];
        PDDisplayInfo *disp = [self displayForSpaceID:sid];
        CGRect frame = target.cachedFrame;
        if (sp && disp) {
            [sp currentScreenFrameForWindowID:target.windowID display:disp config:_config outFrame:&frame];
        }
        CGPoint center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
        _suppressMouseFocusUntil = pd_engine_now() + 0.25;
        CGWarpMouseCursorPosition(center);
        CGAssociateMouseAndMouseCursorPosition(true);
    }
}

- (void)raiseFloatingWindowsOnActiveSpaceAfterDelay:(double)delaySec {
    if (!_isRunning) return;

    BOOL isSecondaryPass = (delaySec >= 0.09);
    if (isSecondaryPass) {
        if (_pendingRaiseTimer2) {
            dispatch_block_cancel(_pendingRaiseTimer2);
            _pendingRaiseTimer2 = nil;
        }
    } else {
        if (_pendingRaiseTimer1) {
            dispatch_block_cancel(_pendingRaiseTimer1);
            _pendingRaiseTimer1 = nil;
        }
    }
    __weak typeof(self) weakSelf = self;
    dispatch_block_t block = dispatch_block_create(0, ^{
        PDTilingEngine *strong = weakSelf;
        if (!strong || !strong->_isRunning) return;
        if (isSecondaryPass) {
            strong->_pendingRaiseTimer2 = nil;
        } else {
            strong->_pendingRaiseTimer1 = nil;
        }
        PDSkyLight *skyLight = [PDSkyLight shared];
        if (![skyLight isUserSpace:[skyLight activeSpaceID]]) return;
        NSSet<NSNumber *> *tiledIDs = [strong tiledWindowIDsOnActiveSpace];
        if (tiledIDs.count == 0) return;
        [strong->_watcher raiseBuriedNonTiledWindowsWithTiledIDs:tiledIDs];
    });
    if (delaySec <= 0.0) {
        block();
    } else {
        if (isSecondaryPass) {
            _pendingRaiseTimer2 = block;
        } else {
            _pendingRaiseTimer1 = block;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delaySec * NSEC_PER_SEC)), dispatch_get_main_queue(), block);
    }
}

- (nullable PDStripSpace *)activeSpaceWithFocusedCol:(NSInteger *)outCol row:(NSInteger *)outRow window:(PDManagedWindow * __autoreleasing *)outWin {
    uint64_t sid = [[PDSkyLight shared] activeSpaceID];
    PDStripSpace *sp = _spaces[@(sid)];
    if (!sp || sp.columns.count == 0) return nil;

    CGWindowID fid = sp.focusedWindowID;
    NSInteger col = -1, row = -1;
    PDManagedWindow *w = (fid != kCGNullWindowID) ? [sp windowWithID:fid outCol:&col outRow:&row] : nil;
    if (!w) {
        PDManagedWindow *sysFocused = [_watcher currentlyFocusedWindow];
        if (sysFocused) {
            w = [sp windowWithID:sysFocused.windowID outCol:&col outRow:&row];
        }
    }
    if (!w) {
        PDDisplayInfo *disp = [self displayForSpaceID:sid];
        w = disp ? [sp bestVisibleWindowForDisplay:disp config:_config] : sp.columns[0].windows[0];
        if (w) [sp windowWithID:w.windowID outCol:&col outRow:&row];
    }
    if (outCol) *outCol = col;
    if (outRow) *outRow = row;
    if (outWin) *outWin = w;
    return sp;
}

- (void)performAction:(PDAction)action {
    if (action == PDActionNone) return;
    if (action == PDActionToggleTiling) {
        PDConfig *next = [_config copy];
        next.tilingEnabled = !_isRunning;
        [self applyConfig:next];
        return;
    }
    if (!_isRunning) return;

    switch (action) {
        case PDActionFocusLeft:       [self focusDirection:PDDirectionLeft includeFullScreenSpaces:NO]; break;
        case PDActionFocusRight:      [self focusDirection:PDDirectionRight includeFullScreenSpaces:NO]; break;
        case PDActionFocusUp:         [self focusDirection:PDDirectionUp includeFullScreenSpaces:NO]; break;
        case PDActionFocusDown:       [self focusDirection:PDDirectionDown includeFullScreenSpaces:NO]; break;
        case PDActionFocusFirst:      [self focusEdgeColumn:YES]; break;
        case PDActionFocusLast:       [self focusEdgeColumn:NO]; break;
        case PDActionFocusPreviousMRU:[self focusPreviousMRU]; break;
        case PDActionFocusLinearNext: [self focusLinearStep:1]; break;
        case PDActionFocusLinearPrev: [self focusLinearStep:-1]; break;
        case PDActionSwapLeft:        [self swapDirection:PDDirectionLeft]; break;
        case PDActionSwapRight:       [self swapDirection:PDDirectionRight]; break;
        case PDActionSwapUp:          [self swapDirection:PDDirectionUp]; break;
        case PDActionSwapDown:        [self swapDirection:PDDirectionDown]; break;
        case PDActionCenterWindow:    [self frameFocusedWindowWithMode:PDFramingModeCenter]; break;
        case PDActionSwitchFocusMode: [self switchFocusMode]; break;
        case PDActionSwitchOpenPosition: [self switchOpenWindowPosition]; break;
        case PDActionAnchorLeft:      [self frameFocusedWindowWithMode:PDFramingModeAnchorLeft]; break;
        case PDActionAnchorRight:     [self frameFocusedWindowWithMode:PDFramingModeAnchorRight]; break;
        case PDActionToggleFullWidth: [self toggleFullWidth]; break;
        case PDActionCycleWidth:      [self cycleWidthForward:YES]; break;
        case PDActionReverseCycleWidth: [self cycleWidthForward:NO]; break;
        case PDActionIncreaseWidth:   [self adjustWidthByFraction:0.10]; break;
        case PDActionDecreaseWidth:   [self adjustWidthByFraction:-0.10]; break;
        case PDActionCycleHeight:     [self cycleHeightForward:YES]; break;
        case PDActionReverseCycleHeight: [self cycleHeightForward:NO]; break;
        case PDActionIncreaseHeight:  [self adjustHeightByFraction:0.10]; break;
        case PDActionDecreaseHeight:  [self adjustHeightByFraction:-0.10]; break;
        case PDActionSlurpIn:         [self slurpWindow]; break;
        case PDActionBarfOut:         [self barfWindow]; break;
        case PDActionBarfActive:      [self barfActiveWindow]; break;
        case PDActionToggleStack:     [self toggleStack]; break;
        case PDActionToggleFloating:  [self toggleFloatingFocused]; break;
        case PDActionToggleScratchWindow: [self toggleScratchWindow]; break;
        case PDActionToggleScratchLayer:  [self toggleScratchLayer]; break;
        case PDActionRetileSpace:     [self retileActiveSpace]; break;
        case PDActionSwitchSpaceLeft: [self switchSpaceOffset:-1]; break;
        case PDActionSwitchSpaceRight:[self switchSpaceOffset:1]; break;
        case PDActionSwitchSpace1: case PDActionSwitchSpace2: case PDActionSwitchSpace3:
        case PDActionSwitchSpace4: case PDActionSwitchSpace5: case PDActionSwitchSpace6:
        case PDActionSwitchSpace7: case PDActionSwitchSpace8: case PDActionSwitchSpace9:
            [self switchToSpaceNumber:(action - PDActionSwitchSpace1 + 1)];
            break;
        case PDActionMoveWindowToSpace1: case PDActionMoveWindowToSpace2: case PDActionMoveWindowToSpace3:
        case PDActionMoveWindowToSpace4: case PDActionMoveWindowToSpace5: case PDActionMoveWindowToSpace6:
        case PDActionMoveWindowToSpace7: case PDActionMoveWindowToSpace8: case PDActionMoveWindowToSpace9:
            [self moveFocusedWindowToSpaceNumber:(action - PDActionMoveWindowToSpace1 + 1)];
            break;
        case PDActionMoveWindowScreenLeft:  [self moveFocusedWindowToScreenDirection:PDDirectionLeft]; break;
        case PDActionMoveWindowScreenRight: [self moveFocusedWindowToScreenDirection:PDDirectionRight]; break;
        default: break;
    }
}

- (void)performFunctionKeyAction:(PDAction)action {
    if (_isRunning && (action == PDActionFocusLeft || action == PDActionFocusRight)) {
        PDDirection direction = action == PDActionFocusLeft ? PDDirectionLeft : PDDirectionRight;
        [self focusDirection:direction includeFullScreenSpaces:YES];
    } else {
        [self performAction:action];
    }
}

- (BOOL)switchAdjacentSpaceInDirection:(PDDirection)direction requireFullScreen:(BOOL)requireFullScreen {
    PDSkyLight *skyLight = [PDSkyLight shared];
    NSInteger offset = direction == PDDirectionLeft ? -1 : 1;
    uint64_t destination = [skyLight adjacentSpaceTo:[skyLight activeSpaceID] offset:offset];
    if (!destination || (requireFullScreen && ![skyLight isFullScreenSpace:destination])) return NO;

    CFPropertyListRef preferences = CFPreferencesCopyAppValue(CFSTR("AppleSymbolicHotKeys"), CFSTR("com.apple.symbolichotkeys"));
    NSDictionary *hotKeys = CFBridgingRelease(preferences);
    NSDictionary *shortcut = hotKeys[offset < 0 ? @"79" : @"81"];
    NSArray *parameters = shortcut[@"value"][@"parameters"];
    CGKeyCode arrow = offset < 0 ? 123 : 124;
    CGEventFlags keyboardModifiers = kCGEventFlagMaskCommand | kCGEventFlagMaskAlternate |
                                    kCGEventFlagMaskShift | kCGEventFlagMaskControl;
    CGEventFlags flags = kCGEventFlagMaskControl | kCGEventFlagMaskSecondaryFn;
    if (parameters.count >= 3) {
        if ([parameters[1] unsignedShortValue] != arrow) return NO;
        flags = [parameters[2] unsignedLongLongValue];
    }
    if ((shortcut[@"enabled"] && ![shortcut[@"enabled"] boolValue]) ||
        (flags & keyboardModifiers) != kCGEventFlagMaskControl) return NO;

    [self cancelPendingFocusActivation];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_isRunning) [self postSpaceShortcutKeyCode:arrow flags:flags];
    });
    return YES;
}

- (void)focusDirection:(PDDirection)dir includeFullScreenSpaces:(BOOL)includeFullScreen {
    PDSkyLight *skyLight = [PDSkyLight shared];
    if (includeFullScreen && [skyLight isFullScreenSpace:[skyLight activeSpaceID]]) {
        [self switchAdjacentSpaceInDirection:dir requireFullScreen:NO];
        return;
    }

    NSInteger col = -1, row = -1;
    PDManagedWindow *cur = nil;
    PDStripSpace *sp = [self activeSpaceWithFocusedCol:&col row:&row window:&cur];
    if (!sp || !cur || col < 0) {
        if (includeFullScreen) [self switchAdjacentSpaceInDirection:dir requireFullScreen:YES];
        return;
    }

    PDDisplayInfo *disp = [self displayForSpaceID:sp.spaceID];
    if (!disp) return;

    PDManagedWindow *target = nil;
    NSInteger numCols = (NSInteger)sp.columns.count;

    if (dir == PDDirectionLeft || dir == PDDirectionRight) {
        NSInteger nextCol = col + (dir == PDDirectionRight ? 1 : -1);
        if (nextCol < 0 || nextCol >= numCols) {
            if (includeFullScreen && [self switchAdjacentSpaceInDirection:dir requireFullScreen:YES]) return;
            if (_config.infiniteLoop && numCols > 1) {
                nextCol = (nextCol < 0) ? (numCols - 1) : 0;
            } else {

                [sp scrollToWindowID:cur.windowID mode:PDFramingModeEnsureVisible display:disp config:_config now:pd_engine_now() animated:YES];
                [self wakeDisplayLinkForSpaceID:sp.spaceID];
                return;
            }
        }
        PDStripColumn *tc = sp.columns[nextCol];

        target = [sp mostRecentlyFocusedWindowInColumn:tc];
    } else {
        PDStripColumn *c = sp.columns[col];
        NSInteger nextRow = row + (dir == PDDirectionDown ? 1 : -1);
        if (nextRow < 0 || nextRow >= (NSInteger)c.windows.count) {
            if (_config.infiniteLoop && c.windows.count > 1) {
                nextRow = (nextRow < 0) ? ((NSInteger)c.windows.count - 1) : 0;
            } else {
                return;
            }
        }
        target = c.windows[nextRow];
    }

    if (!target) return;
    _scratchFocused = NO;
    double now = pd_engine_now();
    target.lastFocusedTimestamp = now;
    _suppressMouseFocusUntil = now + 0.35;
    [sp scrollToWindowID:target.windowID mode:PDFramingModeEnsureVisible display:disp config:_config now:now animated:YES];

    [self wakeDisplayLinkForSpaceID:sp.spaceID];
    [self notifyFocusIndicator];
    [self scheduleActivationForWindow:target warpMouse:YES];
}

- (void)focusEdgeColumn:(BOOL)first {
    uint64_t sid = [[PDSkyLight shared] activeSpaceID];
    PDStripSpace *sp = _spaces[@(sid)];
    if (!sp || sp.columns.count == 0) return;
    PDStripColumn *col = first ? sp.columns.firstObject : sp.columns.lastObject;
    PDManagedWindow *target = [sp mostRecentlyFocusedWindowInColumn:col];
    PDDisplayInfo *disp = [self displayForSpaceID:sid];
    if (!target || !disp) return;

    _scratchFocused = NO;
    double now = pd_engine_now();
    target.lastFocusedTimestamp = now;
    [sp scrollToWindowID:target.windowID mode:PDFramingModeEnsureVisible display:disp config:_config now:now animated:YES];
    [self wakeDisplayLinkForSpaceID:sid];
    [self notifyFocusIndicator];
    [self scheduleActivationForWindow:target warpMouse:YES];
}

- (void)focusPreviousMRU {
    uint64_t sid = [[PDSkyLight shared] activeSpaceID];
    PDStripSpace *sp = _spaces[@(sid)];
    PDDisplayInfo *disp = [self displayForSpaceID:sid];
    if (!sp || !disp || sp.columns.count == 0) return;

    PDManagedWindow *best = nil;
    for (PDStripColumn *col in sp.columns) {
        for (PDManagedWindow *w in col.windows) {
            if (w.windowID == sp.focusedWindowID) continue;
            if (!best || w.lastFocusedTimestamp > best.lastFocusedTimestamp) {
                best = w;
            }
        }
    }
    if (!best) return;

    _scratchFocused = NO;
    double now = pd_engine_now();
    best.lastFocusedTimestamp = now;
    _suppressMouseFocusUntil = now + 0.35;
    [sp scrollToWindowID:best.windowID mode:PDFramingModeEnsureVisible display:disp config:_config now:now animated:YES];
    [self wakeDisplayLinkForSpaceID:sid];
    [self notifyFocusIndicator];
    [self scheduleActivationForWindow:best warpMouse:YES];
}

- (void)focusLinearStep:(NSInteger)dir {
    NSInteger colIdx = -1, rowIdx = -1;
    PDManagedWindow *cur = nil;
    PDStripSpace *sp = [self activeSpaceWithFocusedCol:&colIdx row:&rowIdx window:&cur];
    if (!sp || !cur || colIdx < 0) return;
    PDDisplayInfo *disp = [self displayForSpaceID:sp.spaceID];
    if (!disp) return;

    PDStripColumn *col = sp.columns[colIdx];
    NSInteger nextRow = rowIdx + dir;
    NSInteger nextCol = colIdx;
    if (nextRow < 0 || nextRow >= (NSInteger)col.windows.count) {
        nextCol += dir;
        if (nextCol < 0 || nextCol >= (NSInteger)sp.columns.count) {
            if (_config.infiniteLoop && sp.columns.count > 0) {
                nextCol = (nextCol < 0) ? ((NSInteger)sp.columns.count - 1) : 0;
            } else {
                return;
            }
        }
        PDStripColumn *tc = sp.columns[nextCol];
        nextRow = (dir > 0) ? 0 : MAX(0, (NSInteger)tc.windows.count - 1);
    }
    PDManagedWindow *target = sp.columns[nextCol].windows[nextRow];
    if (!target) return;

    _scratchFocused = NO;
    double now = pd_engine_now();
    target.lastFocusedTimestamp = now;
    _suppressMouseFocusUntil = now + 0.35;
    [sp scrollToWindowID:target.windowID mode:PDFramingModeEnsureVisible display:disp config:_config now:now animated:YES];
    [self wakeDisplayLinkForSpaceID:sp.spaceID];
    [self notifyFocusIndicator];
    [self scheduleActivationForWindow:target warpMouse:YES];
}

- (void)switchFocusMode {
    uint64_t sid = [[PDSkyLight shared] activeSpaceID];
    PDStripSpace *sp = _spaces[@(sid)];
    PDDisplayInfo *disp = [self displayForSpaceID:sid];
    if (!sp || !disp) return;

    PDFocusMode nextMode = (PDFocusMode)(((NSInteger)sp.focusMode + 1) % 3);
    [sp setFocusMode:nextMode display:disp config:_config now:pd_engine_now() animated:YES];
    [self wakeDisplayLinkForSpaceID:sid];
    [self notifyFocusIndicator];
    if (self.onBehaviorModeChanged) {
        self.onBehaviorModeChanged(nextMode, _config.placementMode);
    }
}

- (void)switchOpenWindowPosition {

    static const PDPlacementMode cycleOrder[6] = {
        PDPlacementRightOfFocused,
        PDPlacementLeftOfFocused,
        PDPlacementBelowFocused,
        PDPlacementAboveFocused,
        PDPlacementStartOfStrip,
        PDPlacementEndOfStrip,
    };
    NSInteger idx = 0;
    for (NSInteger i = 0; i < 6; i++) {
        if (cycleOrder[i] == _config.placementMode) {
            idx = (i + 1) % 6;
            break;
        }
    }
    _config.placementMode = cycleOrder[idx];
    if (self.onBehaviorModeChanged) {
        self.onBehaviorModeChanged([self activeSpaceFocusMode], _config.placementMode);
    }
}

- (void)swapDirection:(PDDirection)dir {
    PDManagedWindow *cur = nil;
    PDStripSpace *sp = [self activeSpaceWithFocusedCol:nil row:nil window:&cur];
    if (!sp || !cur) return;
    PDDisplayInfo *disp = [self displayForSpaceID:sp.spaceID];
    if (!disp || ![sp reorderWindowID:cur.windowID direction:dir config:_config]) return;

    [sp scrollToWindowID:cur.windowID mode:PDFramingModeEnsureVisible display:disp config:_config now:pd_engine_now() animated:YES];
    [self wakeDisplayLinkForSpaceID:sp.spaceID];
    [self notifyFocusIndicator];
}

- (void)frameFocusedWindowWithMode:(PDFramingMode)mode {

    PDManagedWindow *sysFocused = [_watcher currentlyFocusedWindow];
    if (mode == PDFramingModeCenter && sysFocused && [_floatingIDs containsObject:@(sysFocused.windowID)]) {
        uint64_t sid = [[PDSkyLight shared] activeSpaceID];
        PDDisplayInfo *disp = [self displayForSpaceID:sid];
        if (disp) {
            BOOL valid = NO;
            CGRect f = [[PDAXWorker shared] readFrameSync:sysFocused valid:&valid];
            if (!valid) f = sysFocused.cachedFrame;
            CGRect canvas = [PDStripSpace canvasForDisplay:disp config:_config];
            CGPoint centeredPos = CGPointMake(round(canvas.origin.x + (canvas.size.width - f.size.width) * 0.5),
                                              round(fmax(canvas.origin.y, canvas.origin.y + (canvas.size.height - f.size.height) * 0.5)));
            [[PDAXWorker shared] enqueuePosition:centeredPos forWindow:sysFocused force:YES];
            sysFocused.scratchFrame = CGRectMake(centeredPos.x, centeredPos.y, f.size.width, f.size.height);
            sysFocused.hasScratchFrame = YES;
        }
        return;
    }

    NSInteger col = -1, row = -1;
    PDManagedWindow *cur = nil;
    PDStripSpace *sp = [self activeSpaceWithFocusedCol:&col row:&row window:&cur];
    if (!sp || !cur) return;
    PDDisplayInfo *disp = [self displayForSpaceID:sp.spaceID];
    if (!disp) return;

    [sp scrollToWindowID:cur.windowID mode:mode display:disp config:_config now:pd_engine_now() animated:YES];
    [self wakeDisplayLinkForSpaceID:sp.spaceID];
    [self notifyFocusIndicator];
}

- (void)toggleFullWidth {
    NSInteger colIdx = -1;
    PDManagedWindow *cur = nil;
    PDStripSpace *sp = [self activeSpaceWithFocusedCol:&colIdx row:nil window:&cur];
    if (!sp || !cur || colIdx < 0) return;
    PDDisplayInfo *disp = [self displayForSpaceID:sp.spaceID];
    if (!disp) return;

    [self raiseFloatingWindowsOnActiveSpaceAfterDelay:0.04];
    CGRect canvas = [PDStripSpace canvasForDisplay:disp config:_config];
    double maxPct = fmax(0.5, fmin(1.0, _config.maximizeWidthPercent));
    double maxWidth = round(canvas.size.width * maxPct);
    PDStripColumn *col = sp.columns[colIdx];
    if (cur.savedWidthBeforeFullWidth > 100.0 && fabs(col.width - maxWidth) < 16.0) {
        col.width = cur.savedWidthBeforeFullWidth;
        cur.savedWidthBeforeFullWidth = 0;
    } else {
        cur.savedWidthBeforeFullWidth = col.width;
        col.width = maxWidth;
    }

    [sp recomputeStripGeometryWithConfig:_config snapDisplayX:NO];
    [sp scrollToWindowID:cur.windowID mode:PDFramingModeEnsureVisible display:disp config:_config now:pd_engine_now() animated:YES];
    [sp commitLayoutToWorker:[PDAXWorker shared] display:disp config:_config forceResize:YES];
    [self wakeDisplayLinkForSpaceID:sp.spaceID];
}

- (void)cycleWidthForward:(BOOL)forward {
    NSInteger colIdx = -1;
    PDManagedWindow *cur = nil;
    PDStripSpace *sp = [self activeSpaceWithFocusedCol:&colIdx row:nil window:&cur];
    if (!sp || !cur || colIdx < 0) return;
    PDDisplayInfo *disp = [self displayForSpaceID:sp.spaceID];
    if (!disp) return;

    [self raiseFloatingWindowsOnActiveSpaceAfterDelay:0.04];
    CGRect canvas = [PDStripSpace canvasForDisplay:disp config:_config];
    PDStripColumn *col = sp.columns[colIdx];
    NSArray<NSNumber *> *presets = _config.widthPresets.count > 0 ? _config.widthPresets : @[@(0.3333), @(0.5), @(0.6667), @(1.0)];
    NSArray<NSNumber *> *sorted = [presets sortedArrayUsingSelector:@selector(compare:)];

    double gap = _config.innerGap;
    double curW = col.width;
    double chosenW = round(sorted.firstObject.doubleValue * (canvas.size.width + gap) - gap);

    if (forward) {
        for (NSNumber *r in sorted) {
            double w = round(fmin(canvas.size.width, r.doubleValue * (canvas.size.width + gap) - gap));
            if (w > curW + 14.0) {
                chosenW = w;
                break;
            }
        }
    } else {
        chosenW = round(fmin(canvas.size.width, sorted.lastObject.doubleValue * (canvas.size.width + gap) - gap));
        for (NSInteger i = (NSInteger)sorted.count - 1; i >= 0; i--) {
            double w = round(fmin(canvas.size.width, sorted[i].doubleValue * (canvas.size.width + gap) - gap));
            if (w < curW - 14.0) {
                chosenW = w;
                break;
            }
        }
    }

    col.width = fmax(220.0, fmin(canvas.size.width, chosenW));
    [sp recomputeStripGeometryWithConfig:_config snapDisplayX:NO];
    [sp scrollToWindowID:cur.windowID mode:PDFramingModeEnsureVisible display:disp config:_config now:pd_engine_now() animated:YES];
    [sp commitLayoutToWorker:[PDAXWorker shared] display:disp config:_config forceResize:YES];
    [self wakeDisplayLinkForSpaceID:sp.spaceID];
}

- (void)adjustWidthByFraction:(double)fraction {
    NSInteger colIdx = -1;
    PDManagedWindow *cur = nil;
    PDStripSpace *sp = [self activeSpaceWithFocusedCol:&colIdx row:nil window:&cur];
    if (!sp || !cur || colIdx < 0) return;
    PDDisplayInfo *disp = [self displayForSpaceID:sp.spaceID];
    if (!disp) return;

    [self raiseFloatingWindowsOnActiveSpaceAfterDelay:0.04];
    CGRect canvas = [PDStripSpace canvasForDisplay:disp config:_config];
    PDStripColumn *col = sp.columns[colIdx];
    col.width = round(fmax(240.0, fmin(canvas.size.width, col.width + canvas.size.width * fraction)));
    [sp recomputeStripGeometryWithConfig:_config snapDisplayX:NO];
    [sp scrollToWindowID:cur.windowID mode:PDFramingModeEnsureVisible display:disp config:_config now:pd_engine_now() animated:YES];
    [sp commitLayoutToWorker:[PDAXWorker shared] display:disp config:_config forceResize:YES];
    [self wakeDisplayLinkForSpaceID:sp.spaceID];
}

- (void)cycleHeightForward:(BOOL)forward {
    NSInteger colIdx = -1, rowIdx = -1;
    PDManagedWindow *cur = nil;
    PDStripSpace *sp = [self activeSpaceWithFocusedCol:&colIdx row:&rowIdx window:&cur];
    if (!sp || !cur || colIdx < 0 || rowIdx < 0) return;
    PDStripColumn *col = sp.columns[colIdx];
    if (col.windows.count <= 1 || col.isStacked) return;
    PDDisplayInfo *disp = [self displayForSpaceID:sp.spaceID];
    if (!disp) return;

    NSArray<NSNumber *> *presets = _config.heightPresets.count > 0 ? _config.heightPresets : @[@(0.382), @(0.5), @(0.618)];
    NSArray<NSNumber *> *sorted = [presets sortedArrayUsingSelector:@selector(compare:)];
    double curShare = [col heightShareForRow:rowIdx];
    double chosen = sorted.firstObject.doubleValue;

    if (forward) {
        for (NSNumber *r in sorted) {
            if (r.doubleValue > curShare + 0.025) {
                chosen = r.doubleValue;
                break;
            }
        }
    } else {
        chosen = sorted.lastObject.doubleValue;
        for (NSInteger i = (NSInteger)sorted.count - 1; i >= 0; i--) {
            if (sorted[i].doubleValue < curShare - 0.025) {
                chosen = sorted[i].doubleValue;
                break;
            }
        }
    }

    [col setHeightShare:chosen forRow:rowIdx];
    [sp commitLayoutToWorker:[PDAXWorker shared] display:disp config:_config forceResize:YES];
    [self notifyFocusIndicator];
}

- (void)adjustHeightByFraction:(double)fraction {
    NSInteger colIdx = -1, rowIdx = -1;
    PDManagedWindow *cur = nil;
    PDStripSpace *sp = [self activeSpaceWithFocusedCol:&colIdx row:&rowIdx window:&cur];
    if (!sp || !cur || colIdx < 0 || rowIdx < 0) return;
    PDStripColumn *col = sp.columns[colIdx];
    if (col.windows.count <= 1 || col.isStacked) return;
    PDDisplayInfo *disp = [self displayForSpaceID:sp.spaceID];
    if (!disp) return;

    double nextShare = [col heightShareForRow:rowIdx] + fraction;
    [col setHeightShare:nextShare forRow:rowIdx];
    [sp commitLayoutToWorker:[PDAXWorker shared] display:disp config:_config forceResize:YES];
    [self notifyFocusIndicator];
}

- (void)slurpWindow {

    NSInteger colIdx = -1, rowIdx = -1;
    PDManagedWindow *cur = nil;
    PDStripSpace *sp = [self activeSpaceWithFocusedCol:&colIdx row:&rowIdx window:&cur];
    if (!sp || !cur || colIdx < 0 || sp.columns.count < 2) return;
    PDDisplayInfo *disp = [self displayForSpaceID:sp.spaceID];
    if (!disp) return;

    BOOL preferLeft = (_config.placementMode == PDPlacementLeftOfFocused || _config.placementMode == PDPlacementStartOfStrip);
    NSInteger fromIdx = preferLeft ? (colIdx - 1) : (colIdx + 1);

    if (fromIdx < 0 || fromIdx >= (NSInteger)sp.columns.count) {
        fromIdx = preferLeft ? (colIdx + 1) : (colIdx - 1);
    }
    if (fromIdx < 0 || fromIdx >= (NSInteger)sp.columns.count || fromIdx == colIdx) return;

    PDStripColumn *fromCol = sp.columns[fromIdx];
    PDStripColumn *toCol = sp.columns[colIdx];
    PDManagedWindow *slurped = fromCol.windows.firstObject;
    if (!slurped) return;

    [fromCol.windows removeObjectAtIndex:0];
    if (fromCol.rowWeights.count > 0) [fromCol.rowWeights removeObjectAtIndex:0];
    if (fromCol.windows.count == 0) {
        [sp.columns removeObjectAtIndex:fromIdx];
    } else {
        [fromCol ensureRowWeightsMatchWindowCount];
    }

    [toCol.windows addObject:slurped];
    [toCol resetEqualRowWeights];
    if (toCol.isStacked) {
        toCol.needsStackRaise = YES;
    }

    [sp recomputeStripGeometryWithConfig:_config snapDisplayX:NO];
    [sp reconcileViewportAfterLayoutWithDisplay:disp config:_config now:pd_engine_now() animated:YES];
    [sp commitLayoutToWorker:[PDAXWorker shared] display:disp config:_config forceResize:YES];
    [self wakeDisplayLinkForSpaceID:sp.spaceID];
    [self notifyFocusIndicator];
}

- (void)barfWindowExpelActive:(BOOL)expelActive {

    NSInteger colIdx = -1, rowIdx = -1;
    PDManagedWindow *cur = nil;
    PDStripSpace *sp = [self activeSpaceWithFocusedCol:&colIdx row:&rowIdx window:&cur];
    if (!sp || !cur || colIdx < 0) return;
    PDStripColumn *src = sp.columns[colIdx];
    if (src.windows.count <= 1) return;
    PDDisplayInfo *disp = [self displayForSpaceID:sp.spaceID];
    if (!disp) return;

    NSInteger expelIdx = expelActive ? rowIdx : ((NSInteger)src.windows.count - 1);
    if (expelIdx < 0 || expelIdx >= (NSInteger)src.windows.count) return;
    PDManagedWindow *expelled = src.windows[expelIdx];
    BOOL insertLeft = (_config.placementMode == PDPlacementLeftOfFocused || _config.placementMode == PDPlacementStartOfStrip);
    if (![sp detachWindowID:expelled.windowID atColumnBoundary:colIdx + (insertLeft ? 0 : 1)]) return;

    [sp recomputeStripGeometryWithConfig:_config snapDisplayX:NO];
    [sp scrollToWindowID:cur.windowID mode:PDFramingModeEnsureVisible display:disp config:_config now:pd_engine_now() animated:YES];
    [sp commitLayoutToWorker:[PDAXWorker shared] display:disp config:_config forceResize:YES];
    [self wakeDisplayLinkForSpaceID:sp.spaceID];
    [self notifyFocusIndicator];
}

- (void)barfWindow {
    [self barfWindowExpelActive:NO];
}

- (void)barfActiveWindow {
    [self barfWindowExpelActive:YES];
}

- (void)toggleStack {
    NSInteger colIdx = -1, rowIdx = -1;
    PDManagedWindow *cur = nil;
    PDStripSpace *sp = [self activeSpaceWithFocusedCol:&colIdx row:&rowIdx window:&cur];
    if (!sp || !cur || colIdx < 0) return;
    PDDisplayInfo *disp = [self displayForSpaceID:sp.spaceID];
    if (!disp) return;

    PDStripColumn *col = sp.columns[colIdx];
    col.isStacked = !col.isStacked;
    col.activeRow = rowIdx;
    col.needsStackRaise = col.isStacked;
    [sp commitLayoutToWorker:[PDAXWorker shared] display:disp config:_config forceResize:YES];
}

- (NSArray<PDManagedWindow *> *)scratchWindowsInMRUOrder {
    NSMutableArray<PDManagedWindow *> *list = [NSMutableArray array];
    for (NSNumber *widKey in _scratchWindows) {
        PDManagedWindow *w = _scratchWindows[widKey];
        BOOL alive = NO;
        BOOL minimized = [[PDAXWorker shared] isWindowMinimizedSync:w alive:&alive];
        if (alive) {
            w.isMinimized = minimized;
            [list addObject:w];
        }
    }
    [list sortUsingComparator:^NSComparisonResult(PDManagedWindow *a, PDManagedWindow *b) {
        if (a.lastFocusedTimestamp > b.lastFocusedTimestamp) return NSOrderedAscending;
        if (a.lastFocusedTimestamp < b.lastFocusedTimestamp) return NSOrderedDescending;
        return NSOrderedSame;
    }];
    return list;
}

- (void)toggleFloatingFocused {

    PDManagedWindow *cur = [_watcher currentlyFocusedWindow];
    if (!cur) return;
    uint64_t sid = [[PDSkyLight shared] activeSpaceID];
    PDStripSpace *sp = [self spaceForID:sid];
    PDDisplayInfo *disp = [self displayForSpaceID:sid];
    if (!disp) return;

    NSNumber *key = @(cur.windowID);
    double now = pd_engine_now();
    if ([_floatingIDs containsObject:key]) {

        BOOL valid = NO;
        CGRect curFrame = [[PDAXWorker shared] readFrameSync:cur valid:&valid];
        if (valid && curFrame.size.width >= 120.0 && curFrame.size.height >= 80.0) {
            cur.scratchFrame = curFrame;
            cur.hasScratchFrame = YES;
        }
        [_floatingIDs removeObject:key];
        [_scratchWindows removeObjectForKey:key];
        cur.isFloating = NO;
        cur.isMinimized = NO;
        _scratchFocused = NO;
        cur.lastFocusedTimestamp = now;

        [sp insertWindow:cur config:_config display:disp];
        [sp scrollToWindowID:cur.windowID mode:PDFramingModeEnsureVisible display:disp config:_config now:now animated:YES];
        [sp commitLayoutToWorker:[PDAXWorker shared] display:disp config:_config forceResize:YES];
        [self wakeDisplayLinkForSpaceID:sid];
    } else {

        CGRect currentVisual = cur.cachedFrame;
        [sp currentScreenFrameForWindowID:cur.windowID display:disp config:_config outFrame:&currentVisual];

        [_floatingIDs addObject:key];
        _scratchWindows[key] = cur;
        cur.isFloating = YES;
        cur.isMinimized = NO;
        cur.lastFocusedTimestamp = now;
        _scratchFocused = YES;

        CGRect targetFrame = CGRectZero;
        if (cur.hasScratchFrame && CGRectContainsPoint(disp.cgFrame, CGPointMake(CGRectGetMidX(cur.scratchFrame), CGRectGetMidY(cur.scratchFrame)))) {
            targetFrame = cur.scratchFrame;
        } else {
            double vDisplacement = 30.0;
            double hInset = 20.0;
            double newW = fmax(260.0, currentVisual.size.width - hInset * 2.0);
            double newH = fmax(180.0, fmin(currentVisual.size.height - vDisplacement, floor(currentVisual.size.height * 0.90)));
            targetFrame = CGRectMake(round(currentVisual.origin.x + hInset),
                                     round(currentVisual.origin.y + vDisplacement),
                                     round(newW),
                                     round(newH));
        }

        PDManagedWindow *next = [sp removeWindowID:cur.windowID];
        [sp recomputeStripGeometryWithConfig:_config snapDisplayX:NO];
        if (next) {
            [sp scrollToWindowID:next.windowID mode:PDFramingModeEnsureVisible display:disp config:_config now:now animated:YES];
        } else {
            [sp reconcileViewportAfterLayoutWithDisplay:disp config:_config now:now animated:YES];
        }
        [sp commitLayoutToWorker:[PDAXWorker shared] display:disp config:_config forceResize:YES];
        [self wakeDisplayLinkForSpaceID:sid];

        cur.hasAppliedFrame = NO;
        [[PDAXWorker shared] enqueueFrame:targetFrame forWindow:cur];
        [[PDAXWorker shared] focusWindowAsync:cur activateApp:YES completion:nil];
        [self raiseFloatingWindowsOnActiveSpaceAfterDelay:0.04];
        [self raiseFloatingWindowsOnActiveSpaceAfterDelay:0.13];
    }
    [self notifyFocusIndicator];
}

- (void)hideScratchWindows:(NSArray<PDManagedWindow *> *)windows {
    for (PDManagedWindow *w in windows) {
        if (!w.isMinimized) {
            [[PDAXWorker shared] setMinimized:YES forWindow:w completion:nil];
        }
    }
    _scratchFocused = NO;

    PDManagedWindow *tiled = nil;
    PDStripSpace *sp = [self activeSpaceWithFocusedCol:nil row:nil window:&tiled];
    if (sp && tiled) {
        tiled.lastFocusedTimestamp = pd_engine_now();
        [self scheduleActivationForWindow:tiled warpMouse:NO];
    }
    [self notifyFocusIndicator];
}

- (void)showScratchWindows:(NSArray<PDManagedWindow *> *)windows topOnly:(BOOL)topOnly {
    if (windows.count == 0) return;
    NSArray<PDManagedWindow *> *toShow = topOnly ? @[windows.firstObject] : windows;
    for (PDManagedWindow *w in [toShow reverseObjectEnumerator]) {
        if (w.isMinimized) {
            [[PDAXWorker shared] setMinimized:NO forWindow:w completion:nil];
        }
        [[PDAXWorker shared] raiseWindowAsync:w];
    }
    PDManagedWindow *top = toShow.firstObject;
    top.lastFocusedTimestamp = pd_engine_now();
    _scratchFocused = YES;
    [[PDAXWorker shared] focusWindowAsync:top activateApp:YES completion:nil];
    [self raiseFloatingWindowsOnActiveSpaceAfterDelay:0.06];
    [self notifyFocusIndicator];
}

- (void)toggleScratchWindow {

    NSArray<PDManagedWindow *> *scratches = [self scratchWindowsInMRUOrder];
    if (scratches.count == 0) return;
    PDManagedWindow *cur = [_watcher currentlyFocusedWindow];
    if (cur && [_floatingIDs containsObject:@(cur.windowID)]) {
        [self hideScratchWindows:scratches];
    } else {
        [self showScratchWindows:scratches topOnly:YES];
    }
}

- (void)toggleScratchLayer {

    NSArray<PDManagedWindow *> *scratches = [self scratchWindowsInMRUOrder];
    if (scratches.count == 0) return;
    BOOL anyVisible = NO;
    for (PDManagedWindow *w in scratches) {
        if (!w.isMinimized) { anyVisible = YES; break; }
    }
    if (anyVisible) {
        [self hideScratchWindows:scratches];
    } else {
        [self showScratchWindows:scratches topOnly:NO];
    }
}

- (void)retileActiveSpace {
    [_watcher scanAllWindows];
    uint64_t sid = [[PDSkyLight shared] activeSpaceID];
    PDStripSpace *sp = _spaces[@(sid)];
    PDDisplayInfo *disp = [self displayForSpaceID:sid];
    if (!sp || !disp) return;
    [sp recomputeStripGeometryWithConfig:_config snapDisplayX:NO];
    [sp commitLayoutToWorker:[PDAXWorker shared] display:disp config:_config forceResize:YES];
    [self wakeDisplayLinkForSpaceID:sid];
}

- (void)postSpaceShortcutKeyCode:(CGKeyCode)keyCode {
    [self postSpaceShortcutKeyCode:keyCode flags:kCGEventFlagMaskControl];
}

- (void)postSpaceShortcutKeyCode:(CGKeyCode)keyCode flags:(CGEventFlags)flags {
    CGEventSourceRef src = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    if (!src) return;
    CGEventRef down = CGEventCreateKeyboardEvent(src, keyCode, true);
    CGEventRef up   = CGEventCreateKeyboardEvent(src, keyCode, false);
    if (down && up) {
        CGEventSetFlags(down, flags);
        CGEventSetFlags(up, flags);
        CGEventPost(kCGHIDEventTap, down);
        CGEventPost(kCGHIDEventTap, up);
    }
    if (down) CFRelease(down);
    if (up) CFRelease(up);
    CFRelease(src);
}

- (void)switchSpaceOffset:(NSInteger)offset {

    [self postSpaceShortcutKeyCode:(offset < 0 ? 123 : 124)];
}

- (void)switchToSpaceNumber:(NSInteger)oneBasedIndex {
    static const CGKeyCode numKeys[9] = { 18, 19, 20, 21, 23, 22, 26, 28, 25 };
    if (oneBasedIndex < 1 || oneBasedIndex > 9) return;
    [self postSpaceShortcutKeyCode:numKeys[oneBasedIndex - 1]];
}

- (void)moveFocusedWindowToSpaceNumber:(NSInteger)oneBasedIndex {
    NSArray<NSNumber *> *allSpaces = [[PDSkyLight shared] allUserSpaceIDs];
    if (oneBasedIndex < 1 || oneBasedIndex > (NSInteger)allSpaces.count) return;

    PDManagedWindow *cur = nil;
    PDStripSpace *oldSp = [self activeSpaceWithFocusedCol:nil row:nil window:&cur];
    if (!oldSp || !cur) return;

    uint64_t dstSpaceID = allSpaces[oneBasedIndex - 1].unsignedLongLongValue;
    if (dstSpaceID == oldSp.spaceID) return;

    if ([[PDSkyLight shared] moveWindowID:cur.windowID toSpaceID:dstSpaceID]) {
        PDDisplayInfo *oldDisp = [self displayForSpaceID:oldSp.spaceID];
        PDDisplayInfo *newDisp = [self displayForSpaceID:dstSpaceID];
        [oldSp removeWindowID:cur.windowID];
        [oldSp recomputeStripGeometryWithConfig:_config snapDisplayX:NO];
        if (oldDisp) {
            [oldSp commitLayoutToWorker:[PDAXWorker shared] display:oldDisp config:_config forceResize:YES];
        }
        PDStripSpace *newSp = [self spaceForID:dstSpaceID];
        if (newDisp) {
            [newSp insertWindow:cur config:_config display:newDisp];
            [newSp scrollToWindowID:cur.windowID mode:PDFramingModeEnsureVisible display:newDisp config:_config now:pd_engine_now() animated:NO];
            [newSp commitLayoutToWorker:[PDAXWorker shared] display:newDisp config:_config forceResize:YES];
        }
        [self switchToSpaceNumber:oneBasedIndex];
    }
}

- (void)moveFocusedWindowToScreenDirection:(PDDirection)dir {
    NSArray<PDDisplayInfo *> *displays = [[PDSkyLight shared] displays];
    if (displays.count < 2) return;

    PDManagedWindow *cur = nil;
    PDStripSpace *oldSp = [self activeSpaceWithFocusedCol:nil row:nil window:&cur];
    if (!oldSp || !cur) return;
    PDDisplayInfo *curDisp = [self displayForSpaceID:oldSp.spaceID];
    if (!curDisp) return;

    PDDisplayInfo *bestDisp = nil;
    double bestDist = HUGE_VAL;
    for (PDDisplayInfo *d in displays) {
        if (d.displayID == curDisp.displayID) continue;
        double dx = CGRectGetMidX(d.cgFrame) - CGRectGetMidX(curDisp.cgFrame);
        if ((dir == PDDirectionRight && dx > 10.0) || (dir == PDDirectionLeft && dx < -10.0)) {
            if (fabs(dx) < bestDist) {
                bestDist = fabs(dx);
                bestDisp = d;
            }
        }
    }
    if (!bestDisp) return;

    uint64_t dstSID = [[PDSkyLight shared] activeSpaceIDForDisplayUUID:bestDisp.uuid];
    [oldSp removeWindowID:cur.windowID];
    [oldSp recomputeStripGeometryWithConfig:_config snapDisplayX:NO];
    [oldSp commitLayoutToWorker:[PDAXWorker shared] display:curDisp config:_config forceResize:YES];

    PDStripSpace *dstSp = [self spaceForID:dstSID];
    [dstSp insertWindow:cur config:_config display:bestDisp];
    [dstSp scrollToWindowID:cur.windowID mode:PDFramingModeEnsureVisible display:bestDisp config:_config now:pd_engine_now() animated:NO];
    [dstSp commitLayoutToWorker:[PDAXWorker shared] display:bestDisp config:_config forceResize:YES];
    [self wakeDisplayLinkForSpaceID:oldSp.spaceID];
}

- (nullable PDManagedWindow *)tiledWindowAtCGPoint:(CGPoint)cgPoint {
    if (!_isRunning) return nil;
    PDDisplayInfo *disp = [[PDSkyLight shared] displayInfoContainingCGPoint:cgPoint];
    if (!disp) return nil;
    uint64_t sid = [[PDSkyLight shared] activeSpaceIDForDisplayUUID:disp.uuid];
    PDStripSpace *sp = _spaces[@(sid)];
    if (!sp) return nil;
    return [sp windowAtCGPoint:cgPoint display:disp config:_config];
}

- (BOOL)beginInteractiveScrollAtPoint:(CGPoint)cgPoint {
    if (!_isRunning) return NO;
    PDDisplayInfo *disp = [[PDSkyLight shared] displayInfoContainingCGPoint:cgPoint];
    if (!disp) return NO;
    uint64_t sid = [[PDSkyLight shared] activeSpaceIDForDisplayUUID:disp.uuid];
    PDStripSpace *sp = _spaces[@(sid)];
    if (!sp || sp.columns.count == 0) return NO;

    _interactiveSpaceID = sid;
    _pendingInteractiveDeltaX = 0.0;
    [sp beginInteractiveScroll];
    [self wakeDisplayLinkForSpaceID:sid];
    return YES;
}

- (void)updateInteractiveScrollDeltaX:(double)dx {
    if (!_isRunning || _interactiveSpaceID == 0) return;
    _pendingInteractiveDeltaX += dx;
    [self wakeDisplayLinkForSpaceID:_interactiveSpaceID];
}

- (void)endInteractiveScrollWithVelocityX:(double)vx {
    if (!_isRunning || _interactiveSpaceID == 0) return;
    uint64_t sid = _interactiveSpaceID;
    _interactiveSpaceID = 0;

    PDStripSpace *sp = _spaces[@(sid)];
    PDDisplayInfo *disp = [self displayForSpaceID:sid];
    if (!sp || !disp) return;

    if (fabs(_pendingInteractiveDeltaX) > 0.01) {
        [sp applyInteractiveDeltaX:_pendingInteractiveDeltaX display:disp config:_config];
        _pendingInteractiveDeltaX = 0.0;
    }

    PDManagedWindow *chosen = [sp endInteractiveScrollWithVelocity:vx display:disp config:_config now:pd_engine_now()];
    [self wakeDisplayLinkForSpaceID:sid];
    if (chosen) {
        _scratchFocused = NO;
        chosen.lastFocusedTimestamp = pd_engine_now();
        [self scheduleActivationForWindow:chosen warpMouse:NO];
    }
    [self notifyFocusIndicator];
}

- (BOOL)beginRearrangeAtPoint:(CGPoint)cgPoint {
    if (!_isRunning) return NO;
    PDDisplayInfo *disp = [[PDSkyLight shared] displayInfoContainingCGPoint:cgPoint];
    if (!disp) return NO;
    uint64_t sid = [[PDSkyLight shared] activeSpaceIDForDisplayUUID:disp.uuid];
    PDStripSpace *sp = _spaces[@(sid)];
    if (!sp) return NO;
    PDManagedWindow *win = [sp windowAtCGPoint:cgPoint display:disp config:_config];
    if (!win) return NO;

    _rearranging = YES;
    _rearrangeSpaceID = sid;
    _rearrangeWindowID = win.windowID;
    return YES;
}

- (void)updateTileDropAtPoint:(CGPoint)point commit:(BOOL)commit {
    if (!_rearranging || !_isRunning) return;
    PDStripSpace *space = _spaces[@(_rearrangeSpaceID)];
    PDDisplayInfo *display = space.cachedDisplay ?: [self displayForSpaceID:_rearrangeSpaceID];
    CGRect canvas = display ? [PDStripSpace canvasForDisplay:display config:_config] : CGRectZero;
    if (!display || !CGRectContainsPoint(display.cgVisibleFrame, point) ||
        [[PDSkyLight shared] activeSpaceIDForDisplayUUID:display.uuid] != space.spaceID) {
        [_tileDropPreview orderOut:nil];
        return;
    }

    NSInteger sourceIndex;
    PDManagedWindow *moved = [space windowWithID:_rearrangeWindowID outCol:&sourceIndex outRow:nil];
    if (!moved) {
        [_tileDropPreview orderOut:nil];
        return;
    }

    double halfGap = fmax(0.0, _config.innerGap) / 2.0;
    NSInteger boundary = -1;
    double distance = INFINITY;
    CGRect marker = CGRectZero;
    // Hit-test logical columns so windows parked at the screen edge cannot become targets.
    for (NSInteger i = 0; i <= (NSInteger)space.columns.count; i++) {
        PDStripColumn *column = i < (NSInteger)space.columns.count ? space.columns[i] : space.columns.lastObject;
        double x = round(canvas.origin.x + column.displayStripX) - round(space.viewportX);
        x += i == (NSInteger)space.columns.count ? column.width + halfGap : -halfGap;
        double delta = fabs(point.x - x);
        if (delta <= halfGap + 24 && delta < distance) {
            boundary = i;
            distance = delta;
            double visibleX = fmin(CGRectGetMaxX(display.cgVisibleFrame) - 4, fmax(CGRectGetMinX(display.cgVisibleFrame) + 4, x));
            marker = CGRectMake(visibleX - 3, canvas.origin.y, 6, canvas.size.height);
        }
    }

    PDManagedWindow *target = nil;
    BOOL below = NO;
    if (boundary < 0) {
        target = [space windowAtCGPoint:point display:display config:_config];
        if (!target && halfGap > 0) {
            // The gap belongs to the insertion boundary between its neighboring rows.
            CGPoint probe = CGPointMake(point.x, point.y - halfGap - 1);
            target = [space windowAtCGPoint:probe display:display config:_config];
            if (!target || target == moved) {
                probe.y = point.y + halfGap + 1;
                target = [space windowAtCGPoint:probe display:display config:_config];
            }
        }
        CGRect frame;
        if (target && target != moved &&
            [space currentScreenFrameForWindowID:target.windowID display:display config:_config outFrame:&frame]) {
            below = point.y >= CGRectGetMidY(frame);
            double y = below ? CGRectGetMaxY(frame) - 6 : CGRectGetMinY(frame);
            marker = CGRectMake(frame.origin.x, y, frame.size.width, 6);
        }
    } else if (space.columns[sourceIndex].windows.count == 1 &&
               (boundary == sourceIndex || boundary == sourceIndex + 1)) {
        marker = CGRectZero;
    }
    marker = CGRectIntersection(marker, display.cgVisibleFrame);
    if (CGRectIsEmpty(marker)) {
        [_tileDropPreview orderOut:nil];
        return;
    }

    if (commit) {
        BOOL changed = boundary >= 0
            ? [space detachWindowID:moved.windowID atColumnBoundary:boundary]
            : [space tileWindowID:moved.windowID besideRowOfWindowID:target.windowID below:below];
        if (changed) {
            [space recomputeStripGeometryWithConfig:_config snapDisplayX:NO];
            double now = pd_engine_now();
            moved.lastFocusedTimestamp = now;
            _scratchFocused = NO;
            [space scrollToWindowID:moved.windowID mode:PDFramingModeEnsureVisible display:display config:_config now:now animated:YES];
            [self wakeDisplayLinkForSpaceID:space.spaceID];
            [self scheduleActivationForWindow:moved warpMouse:NO];
        }
        return;
    }
    if (!_tileDropPreview) {
        _tileDropPreview = [[NSPanel alloc] initWithContentRect:NSZeroRect
            styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
            backing:NSBackingStoreBuffered defer:YES];
        _tileDropPreview.ignoresMouseEvents = YES;
        _tileDropPreview.opaque = NO;
        _tileDropPreview.hasShadow = NO;
        _tileDropPreview.level = NSFloatingWindowLevel;
        _tileDropPreview.backgroundColor = [NSColor.controlAccentColor colorWithAlphaComponent:0.85];
        _tileDropPreview.collectionBehavior = NSWindowCollectionBehaviorTransient | NSWindowCollectionBehaviorIgnoresCycle;
    }
    NSRect rect = [PDSkyLight appKitRectFromCGRect:marker];
    if (!NSEqualRects(rect, _tileDropPreview.frame)) [_tileDropPreview setFrame:rect display:YES];
    if (!_tileDropPreview.visible) [_tileDropPreview orderFrontRegardless];
}

- (void)cancelRearrange {
    [_tileDropPreview orderOut:nil];
    _rearranging = NO;
    _rearrangeSpaceID = 0;
    _rearrangeWindowID = kCGNullWindowID;
}

- (void)updateRearrangeToPoint:(CGPoint)cgPoint {
    if (_tileDropPreview.visible) [_tileDropPreview orderOut:nil];
    if (!_rearranging || !_isRunning) return;
    PDStripSpace *sp = _spaces[@(_rearrangeSpaceID)];
    PDDisplayInfo *disp = [self displayForSpaceID:_rearrangeSpaceID];
    if (!sp || !disp) return;

    NSInteger curCol = -1;
    if (![sp windowWithID:_rearrangeWindowID outCol:&curCol outRow:nil] || curCol < 0) return;

    CGRect canvas = [PDStripSpace canvasForDisplay:disp config:_config];
    double pointerStripX = (cgPoint.x - canvas.origin.x) + sp.viewportX;

    NSInteger targetCol = 0;
    for (NSInteger c = 1; c < (NSInteger)sp.columns.count; c++) {
        PDStripColumn *previous = sp.columns[c - 1];
        double boundary = (previous.stripX + previous.width + sp.columns[c].stripX) * 0.5;
        if (pointerStripX < boundary) break;
        targetCol = c;
    }
    if (targetCol != curCol) {
        PDStripColumn *moved = sp.columns[curCol];
        [sp.columns removeObjectAtIndex:curCol];
        [sp.columns insertObject:moved atIndex:targetCol];
        [sp recomputeStripGeometryWithConfig:_config snapDisplayX:NO];
        [self wakeDisplayLinkForSpaceID:_rearrangeSpaceID];
    }
}

- (void)endRearrange {
    if (!_rearranging) return;
    uint64_t sid = _rearrangeSpaceID;
    CGWindowID wid = _rearrangeWindowID;
    [self cancelRearrange];

    PDStripSpace *sp = _spaces[@(sid)];
    PDDisplayInfo *disp = [self displayForSpaceID:sid];
    if (sp && disp && wid != kCGNullWindowID) {
        [sp scrollToWindowID:wid mode:PDFramingModeEnsureVisible display:disp config:_config now:pd_engine_now() animated:YES];
        [self wakeDisplayLinkForSpaceID:sid];
    }
}

- (void)handleMouseMovedToCGPoint:(CGPoint)cgPoint {
    if (!_isRunning || !_config.focusFollowsMouse) return;
    if (_displayLink.isRunning || _interactiveSpaceID != 0 || _rearranging) return;

    double now = pd_engine_now();
    if (now < _suppressMouseFocusUntil) return;

    PDManagedWindow *win = [self tiledWindowAtCGPoint:cgPoint];
    if (!win) {
        _hoverCandidateID = kCGNullWindowID;
        return;
    }

    uint64_t sid = [[PDSkyLight shared] activeSpaceID];
    PDStripSpace *sp = _spaces[@(sid)];
    if (!sp || sp.focusedWindowID == win.windowID) return;

    if (_hoverCandidateID != win.windowID) {
        _hoverCandidateID = win.windowID;
        _hoverStartTime = now;
        return;
    }
    if (now - _hoverStartTime >= 0.045) {
        _hoverCandidateID = kCGNullWindowID;
        _scratchFocused = NO;
        win.lastFocusedTimestamp = now;
        sp.focusedWindowID = win.windowID;
        [self notifyFocusIndicator];
        [self scheduleActivationForWindow:win warpMouse:NO];
    }
}

- (void)watcherDidDiscoverWindow:(PDManagedWindow *)window onSpaceID:(uint64_t)spaceID {
    if (!_isRunning) return;
    if ([_floatingIDs containsObject:@(window.windowID)]) {

        window.isFloating = YES;
        window.isMinimized = NO;
        _scratchWindows[@(window.windowID)] = window;
        [self raiseFloatingWindowsOnActiveSpaceAfterDelay:0.04];
        return;
    }
    if (![[PDSkyLight shared] isUserSpace:spaceID]) return;

    PDStripSpace *sp = [self spaceForID:spaceID];
    if ([sp containsWindowID:window.windowID]) return;
    PDDisplayInfo *disp = [self displayForSpaceID:spaceID];
    if (!disp) return;

    double now = pd_engine_now();
    window.lastFocusedTimestamp = now;
    _scratchFocused = NO;

    NSInteger prevColCount = (NSInteger)sp.columns.count;
    [sp insertWindow:window config:_config display:disp];
    NSInteger colIdx = -1;
    if ([sp windowWithID:window.windowID outCol:&colIdx outRow:nil] && colIdx >= 0) {
        PDStripColumn *col = sp.columns[colIdx];
        col.needsResize = YES;
        if ((NSInteger)sp.columns.count > prevColCount && !CGRectIsEmpty(window.cachedFrame)) {

            CGRect canvas = [PDStripSpace canvasForDisplay:disp config:_config];
            double nativeX = window.cachedFrame.origin.x - canvas.origin.x;
            col.displayStripX = sp.viewportX + fmax(0.0, fmin(canvas.size.width - col.width, nativeX));
        }
    }
    [sp scrollToWindowID:window.windowID mode:PDFramingModePreservePosition display:disp config:_config now:now animated:YES];
    [self wakeDisplayLinkForSpaceID:spaceID];
    [self notifyFocusIndicator];
    [self raiseFloatingWindowsOnActiveSpaceAfterDelay:0.04];
}

- (void)watcherDidFocusWindow:(PDManagedWindow *)window onSpaceID:(uint64_t)spaceID {
    if (!_isRunning) return;
    double now = pd_engine_now();
    window.lastFocusedTimestamp = now;

    if ([_floatingIDs containsObject:@(window.windowID)]) {

        _scratchFocused = YES;
        _scratchWindows[@(window.windowID)] = window;
        [self notifyFocusIndicator];
        return;
    }
    if (![[PDSkyLight shared] isUserSpace:spaceID]) return;

    _scratchFocused = NO;
    PDStripSpace *sp = [self spaceForID:spaceID];
    if (![sp containsWindowID:window.windowID]) {
        [self watcherDidDiscoverWindow:window onSpaceID:spaceID];
        return;
    }
    if (sp.focusedWindowID == window.windowID) {
        [self notifyFocusIndicator];
        [self raiseFloatingWindowsOnActiveSpaceAfterDelay:0.04];
        [self raiseFloatingWindowsOnActiveSpaceAfterDelay:0.13];
        return;
    }

    if (_interactiveSpaceID == spaceID) return;

    PDDisplayInfo *disp = [self displayForSpaceID:spaceID];
    if (!disp) return;
    [sp scrollToWindowID:window.windowID mode:PDFramingModeEnsureVisible display:disp config:_config now:now animated:YES];
    [self wakeDisplayLinkForSpaceID:spaceID];
    [self notifyFocusIndicator];

    [self raiseFloatingWindowsOnActiveSpaceAfterDelay:0.04];
    [self raiseFloatingWindowsOnActiveSpaceAfterDelay:0.13];
}

- (void)watcherDidDestroyWindowID:(CGWindowID)windowID {
    [self removeWindowID:windowID activateNeighbor:YES];
}

- (void)watcherDidEnterFullScreenWithWindowID:(CGWindowID)windowID {
    [self cancelPendingFocusActivation];
    [self removeWindowID:windowID activateNeighbor:NO];
}

- (void)removeWindowID:(CGWindowID)windowID activateNeighbor:(BOOL)activateNeighbor {
    NSNumber *key = @(windowID);
    PDManagedWindow *scratchWin = _scratchWindows[key];
    if (scratchWin) {
        BOOL alive = NO;
        BOOL minimized = [[PDAXWorker shared] isWindowMinimizedSync:scratchWin alive:&alive];
        if (alive && minimized) {

            scratchWin.isMinimized = YES;
            return;
        }
        [_scratchWindows removeObjectForKey:key];
    }
    [_floatingIDs removeObject:key];
    if (!_isRunning) return;

    for (NSNumber *sidNum in _spaces) {
        PDStripSpace *sp = _spaces[sidNum];
        NSInteger colIdx = -1;
        if (![sp windowWithID:windowID outCol:&colIdx outRow:nil]) continue;

        BOOL wasFocused = (sp.focusedWindowID == windowID);
        PDStripColumn *removedFrom = sp.columns[colIdx];
        PDManagedWindow *neighbor = [sp removeWindowID:windowID];
        if (_pendingFocusWindow.windowID == windowID) _pendingFocusWindow = nil;
        removedFrom.needsResize = YES;

        double now = pd_engine_now();
        PDDisplayInfo *disp = [self displayForSpaceID:sp.spaceID];
        if (disp) {
            [sp recomputeStripGeometryWithConfig:_config snapDisplayX:NO];
            if (sp.focusedWindowID != kCGNullWindowID) {
                [sp scrollToWindowID:sp.focusedWindowID mode:PDFramingModePreservePosition
                             display:disp config:_config now:now animated:YES];
            } else {
                [sp reconcileViewportAfterLayoutWithDisplay:disp config:_config now:now animated:YES];
            }
            if (activateNeighbor && wasFocused && neighbor && sp.spaceID == [self fastActiveSpaceID]) {
                neighbor.lastFocusedTimestamp = now;
                [self scheduleActivationForWindow:neighbor warpMouse:NO];
            }
            [self wakeDisplayLinkForSpaceID:sp.spaceID];
        }
        [self notifyFocusIndicator];
        break;
    }
}

- (void)setPointerDragActive:(BOOL)active {
    if (_pointerDragActive == active) return;
    _pointerDragActive = active;
    if (_config.indicatorStyle != PDIndicatorStyleRoundedOutline) return;
    if (active) [self notifyFocusIndicator];
    else if (!_displayLink.isRunning) [self scheduleSettleReconciliation];
}

- (void)handleNativeMouseUpAtCGPoint:(CGPoint)cgPoint {
    (void)cgPoint;
    if (!_isRunning) return;

    PDManagedWindow *win = [_watcher currentlyFocusedWindow];
    if (!win || [_floatingIDs containsObject:@(win.windowID)]) return;
    if (_displayLink.isRunning || _interactiveSpaceID != 0 || _rearranging) {
        _pendingNativeDragWindowID = win.windowID;
        return;
    }

    [self finishNativeDragForWindow:win];
}

- (void)finishNativeDragForWindow:(PDManagedWindow *)win {
    uint64_t sid = [[PDSkyLight shared] activeSpaceID];
    PDStripSpace *sp = _spaces[@(sid)];
    PDDisplayInfo *disp = [self displayForSpaceID:sid];
    if (!sp || !disp) return;

    NSInteger colIdx = -1;
    if (![sp windowWithID:win.windowID outCol:&colIdx outRow:nil] || colIdx < 0) return;

    BOOL valid = NO;
    CGRect actual = [[PDAXWorker shared] readFrameSync:win valid:&valid];
    if (!valid) return;

    PDStripColumn *column = sp.columns[colIdx];
    CGRect canvas = [PDStripSpace canvasForDisplay:disp config:_config];
    double availableHeight = canvas.size.height - fmax(0.0, _config.innerGap) * (column.windows.count - 1);
    CGRect expected;
    if ([sp currentScreenFrameForWindowID:win.windowID display:disp config:_config outFrame:&expected] &&
        [sp resizeRowOfWindowID:win.windowID fromFrame:expected toFrame:actual availableHeight:availableHeight]) {
        if (fabs(actual.size.width - column.width) >= 4.0) {
            column.width = round(fmax(50.0, fmin(canvas.size.width, actual.size.width)));
            [sp recomputeStripGeometryWithConfig:_config snapDisplayX:NO];
        }
        [self wakeDisplayLinkForSpaceID:sid];
        return;
    }

    [self enforceStripConstraintsForWindow:win actualFrame:actual inSpace:sp colIdx:colIdx display:disp immediate:YES];
    if (!_displayLink.isRunning) [self scheduleSettleReconciliation];
}

- (void)enforceStripConstraintsForWindow:(PDManagedWindow *)window
                             actualFrame:(CGRect)frame
                                 inSpace:(PDStripSpace *)sp
                                  colIdx:(NSInteger)colIdx
                                 display:(PDDisplayInfo *)disp
                               immediate:(BOOL)immediate {
    [self raiseFloatingWindowsOnActiveSpaceAfterDelay:0.04];
    CGRect canvas = [PDStripSpace canvasForDisplay:disp config:_config];
    PDStripColumn *col = sp.columns[colIdx];
    CGRect expected = CGRectZero;
    if (![sp currentScreenFrameForWindowID:window.windowID display:disp config:_config outFrame:&expected]) return;

    BOOL widthChanged = fabs(frame.size.width - col.width) >= 4.0;

    BOOL tileHeightExceeded = frame.size.height > expected.size.height + 0.5;
    BOOL heightExceeded = tileHeightExceeded ||
                          (frame.origin.y < canvas.origin.y - 1.0) ||
                          (CGRectGetMaxY(frame) > CGRectGetMaxY(canvas) + 1.0);
    BOOL posEscaped = (fabs(frame.origin.x - expected.origin.x) > 3.0) ||
                      (fabs(frame.origin.y - expected.origin.y) > 3.0);

    if (widthChanged) {
        double clampedW = round(fmax(50.0, fmin(canvas.size.width, frame.size.width)));
        col.width = clampedW;
        [sp recomputeStripGeometryWithConfig:_config snapDisplayX:NO];
        [sp scrollToWindowID:window.windowID mode:PDFramingModeEnsureVisible display:disp config:_config now:pd_engine_now() animated:YES];

        window.hasAppliedFrame = NO;
        [sp commitLayoutToWorker:[PDAXWorker shared] display:disp config:_config forceResize:YES];
        [self wakeDisplayLinkForSpaceID:sp.spaceID];
    } else if (tileHeightExceeded) {
        [[PDAXWorker shared] verifyAndReconcileWindow:window expectedFrame:expected completion:nil];
    } else if (heightExceeded) {
        window.hasAppliedFrame = NO;
        [[PDAXWorker shared] enqueueFrame:expected forWindow:window];
    } else if (posEscaped && immediate) {

        window.hasAppliedFrame = NO;
        [[PDAXWorker shared] enqueuePosition:expected.origin forWindow:window force:YES];
    }
    [self notifyFocusIndicator];
}

- (void)watcherDidUserMoveOrResizeWindow:(PDManagedWindow *)window newFrame:(CGRect)frame {
    if (!_isRunning || [_floatingIDs containsObject:@(window.windowID)]) return;
    BOOL mouseDown = CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft);
    if (mouseDown || _pointerDragActive) return;
    if (_displayLink.isRunning || _interactiveSpaceID != 0 || _rearranging) {
        _pendingNativeDragWindowID = window.windowID;
        return;
    }

    for (NSNumber *sidNum in _spaces) {
        PDStripSpace *sp = _spaces[sidNum];
        NSInteger colIdx = -1;
        if (![sp windowWithID:window.windowID outCol:&colIdx outRow:nil] || colIdx < 0) continue;

        PDDisplayInfo *disp = [self displayForSpaceID:sp.spaceID];
        if (!disp) break;

        [self enforceStripConstraintsForWindow:window actualFrame:frame inSpace:sp colIdx:colIdx display:disp immediate:!mouseDown];
        break;
    }
}

- (void)watcherDidChangeActiveSpace:(uint64_t)spaceID {
    if (!_isRunning) return;
    _cachedActiveSpaceID = spaceID;
    if (![[PDSkyLight shared] isUserSpace:spaceID]) [self cancelPendingFocusActivation];
    PDDisplayInfo *disp = [self displayForSpaceID:spaceID];
    PDStripSpace *sp = _spaces[@(spaceID)];
    if (sp && disp) sp.cachedDisplay = disp;
    [_displayLink configureAutoRefreshRate:_config.autoRefreshRate
                                  manualHz:_config.manualRefreshRate
                                forDisplay:disp];
    [self notifyFocusIndicator];
}

- (void)watcherDidChangeScreens {
    if (!_isRunning) return;
    _cachedActiveSpaceID = [[PDSkyLight shared] activeSpaceID];
    PDDisplayInfo *disp = [self displayForSpaceID:_cachedActiveSpaceID];
    [_displayLink configureAutoRefreshRate:_config.autoRefreshRate
                                  manualHz:_config.manualRefreshRate
                                forDisplay:disp];
    for (NSNumber *sidNum in _spaces) {
        PDStripSpace *sp = _spaces[sidNum];
        PDDisplayInfo *d = [self displayForSpaceID:sp.spaceID];
        sp.cachedDisplay = d;
        if (!d) continue;
        [sp recomputeStripGeometryWithConfig:_config snapDisplayX:YES];
        [sp commitLayoutToWorker:[PDAXWorker shared] display:d config:_config forceResize:YES];
    }
    [self notifyFocusIndicator];
}

- (void)watcherDidTerminatePID:(pid_t)pid {
    NSMutableArray<NSNumber *> *deadScratch = [NSMutableArray array];
    for (NSNumber *widKey in _scratchWindows) {
        if (_scratchWindows[widKey].pid == pid) {
            [deadScratch addObject:widKey];
        }
    }
    for (NSNumber *widKey in deadScratch) {
        [_scratchWindows removeObjectForKey:widKey];
        [_floatingIDs removeObject:widKey];
    }
}

@end
