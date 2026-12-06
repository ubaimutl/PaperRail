#import <Foundation/Foundation.h>
#import <mach/mach_time.h>
#import <unistd.h>
#import <os/lock.h>
#import "../Core/PDTypes.h"
#import "../Core/PDSkyLight.h"
#import "../Core/PDAXWorker.h"
#import "../Engine/PDStripSpace.h"

static double bench_now_ms(void) {
    static mach_timebase_info_data_t tb = {0, 0};
    if (tb.denom == 0) mach_timebase_info(&tb);
    return (double)mach_absolute_time() * (double)tb.numer / (double)tb.denom / 1e6;
}

@interface MockAXBackend : NSObject <PDAXBackend>
@property (nonatomic, assign) uint64_t setPosCalls;
@property (nonatomic, assign) uint64_t setSizeCalls;
@property (nonatomic, assign) uint64_t enhUICalls;
@property (nonatomic, assign) uint64_t readCalls;
@property (nonatomic, assign) uint64_t focusCalls;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSValue *> *liveFrames;
- (void)reset;
@end

@implementation MockAXBackend
- (instancetype)init {
    self = [super init];
    if (self) _liveFrames = [NSMutableDictionary dictionary];
    return self;
}
- (void)reset {
    _setPosCalls = 0;
    _setSizeCalls = 0;
    _enhUICalls = 0;
    _readCalls = 0;
    _focusCalls = 0;
}
- (BOOL)setPosition:(CGPoint)pos forWindow:(PDManagedWindow *)window {
    _setPosCalls++;
    NSValue *v = _liveFrames[@(window.windowID)];
    CGRect f = v ? v.rectValue : window.cachedFrame;
    f.origin = pos;
    _liveFrames[@(window.windowID)] = [NSValue valueWithRect:f];
    return YES;
}
- (BOOL)setSize:(CGSize)size forWindow:(PDManagedWindow *)window toggleEnhancedUI:(BOOL)toggleEnhancedUI {
    _setSizeCalls++;
    if (toggleEnhancedUI) _enhUICalls += 2;
    NSValue *v = _liveFrames[@(window.windowID)];
    CGRect f = v ? v.rectValue : window.cachedFrame;
    f.size = size;
    _liveFrames[@(window.windowID)] = [NSValue valueWithRect:f];
    return YES;
}
- (BOOL)focusWindow:(PDManagedWindow *)window activateApp:(BOOL)activateApp {
    (void)window; (void)activateApp;
    _focusCalls++;
    return YES;
}
- (BOOL)raiseWindow:(PDManagedWindow *)window {
    (void)window;
    return YES;
}
- (CGRect)readFrameForWindow:(PDManagedWindow *)window valid:(BOOL *)outValid {
    _readCalls += 2;
    if (outValid) *outValid = YES;
    NSValue *v = _liveFrames[@(window.windowID)];
    return v ? v.rectValue : window.cachedFrame;
}
@end

@interface LatencySkewBackend : NSObject <PDAXBackend>
@property (nonatomic, strong) NSDictionary<NSNumber *, NSNumber *> *delayUsByPID;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSNumber *> *finishMsByPID;
@property (nonatomic, assign) os_unfair_lock lock;
@property (nonatomic, strong) dispatch_semaphore_t firstMoveGate;
@end

@implementation LatencySkewBackend
- (instancetype)init {
    self = [super init];
    if (self) {
        _lock = OS_UNFAIR_LOCK_INIT;
        _finishMsByPID = [NSMutableDictionary dictionary];
    }
    return self;
}
- (BOOL)setPosition:(CGPoint)pos forWindow:(PDManagedWindow *)window {
    (void)pos;
    if (self.firstMoveGate && window.windowID == 6001) {
        dispatch_semaphore_wait(self.firstMoveGate, DISPATCH_TIME_FOREVER);
    }
    useconds_t delayUs = (useconds_t)[_delayUsByPID[@(window.pid)] unsignedIntValue];
    if (delayUs > 0) usleep(delayUs);
    double fin = bench_now_ms();
    os_unfair_lock_lock(&_lock);
    _finishMsByPID[@(window.pid)] = @(fin);
    os_unfair_lock_unlock(&_lock);
    return YES;
}
- (BOOL)setSize:(CGSize)size forWindow:(PDManagedWindow *)window toggleEnhancedUI:(BOOL)toggleEnhancedUI {
    (void)size; (void)window; (void)toggleEnhancedUI; return YES;
}
- (BOOL)focusWindow:(PDManagedWindow *)window activateApp:(BOOL)activateApp {
    (void)window; (void)activateApp; return YES;
}
- (BOOL)raiseWindow:(PDManagedWindow *)window { (void)window; return YES; }
- (CGRect)readFrameForWindow:(PDManagedWindow *)window valid:(BOOL *)outValid {
    if (outValid) *outValid = YES; return window.cachedFrame;
}
@end

static PDDisplayInfo *makeUltrawideDisplay(BOOL leftNeighbor, BOOL rightNeighbor) {
    PDDisplayInfo *d = [[PDDisplayInfo alloc] init];
    d.displayID = 1;
    d.uuid = @"TEST-ULTRAWIDE-100HZ";
    d.name = @"Ultrawide 3440x1440";
    d.cgFrame = CGRectMake(0, 0, 3440, 1440);
    d.cgVisibleFrame = CGRectMake(0, 25, 3440, 1415);
    d.backingScale = 1.0;
    d.refreshRate = 100.0;
    d.hasLeftNeighbor = leftNeighbor;
    d.hasRightNeighbor = rightNeighbor;
    return d;
}

static int verifyContinuity(PDStripSpace *sp, MockAXBackend *backend, PDDisplayInfo *disp, PDConfig *cfg, double *outMaxGapErr) {
    CGRect canvas = [PDStripSpace canvasForDisplay:disp config:cfg];
    int violations = 0;
    double maxErr = 0.0;
    for (NSInteger c = 0; c + 1 < (NSInteger)sp.columns.count; c++) {
        PDStripColumn *a = sp.columns[c];
        PDStripColumn *b = sp.columns[c + 1];
        PDManagedWindow *wa = a.windows.firstObject;
        PDManagedWindow *wb = b.windows.firstObject;
        CGRect fa = backend.liveFrames[@(wa.windowID)].rectValue;
        CGRect fb = backend.liveFrames[@(wb.windowID)].rectValue;

        BOOL aUnclamped = (fa.origin.x > disp.cgFrame.origin.x + cfg.edgeSpacing - a.width + 2.0) &&
                          (fa.origin.x < CGRectGetMaxX(disp.cgFrame) - cfg.edgeSpacing - 2.0);
        BOOL bUnclamped = (fb.origin.x > disp.cgFrame.origin.x + cfg.edgeSpacing - b.width + 2.0) &&
                          (fb.origin.x < CGRectGetMaxX(disp.cgFrame) - cfg.edgeSpacing - 2.0);
        if (aUnclamped && bUnclamped) {
            double actualGap = fb.origin.x - (fa.origin.x + fa.size.width);
            double err = fabs(actualGap - cfg.innerGap);
            if (err > maxErr) maxErr = err;
            if (err > 1.5) violations++;
        }
        (void)canvas;
    }
    if (outMaxGapErr) *outMaxGapErr = maxErr;
    return violations;
}

int main(void) {
    @autoreleasepool {
        printf("=== PaperRail Native Engine Verification & Benchmark ===\n");
        PDAXWorker *worker = [PDAXWorker shared];
        MockAXBackend *backend = [[MockAXBackend alloc] init];
        worker.backendOverride = backend;
        worker.synchronousForTesting = YES;

        PDDisplayInfo *disp = makeUltrawideDisplay(NO, NO);
        PDConfig *cfg = [PDConfig defaultConfig];
        cfg.innerGap = 10.0;
        cfg.defaultWindowWidth = 1100.0 / 3420.0;
        cfg.animationStyle = PDAnimationStyleSpring;
        cfg.animationsEnabled = YES;

        int totalFailures = 0;
        int counts[] = { 2, 5, 10, 20 };

        for (int ci = 0; ci < 4; ci++) {
            int n = counts[ci];
            [backend reset];
            [worker resetTelemetry];
            [backend.liveFrames removeAllObjects];

            PDStripSpace *sp = [[PDStripSpace alloc] initWithSpaceID:1];
            NSMutableArray<PDManagedWindow *> *wins = [NSMutableArray array];
            for (int i = 0; i < n; i++) {
                PDManagedWindow *w = [[PDManagedWindow alloc] initWithWindowID:(CGWindowID)(1001 + i) pid:(pid_t)(2000 + i) axElement:NULL];
                w.appName = [NSString stringWithFormat:@"App%d", i + 1];
                w.cachedFrame = CGRectMake(i * 900.0, 25.0, 1100.0, 1395.0);
                [wins addObject:w];
                [sp insertWindow:w config:cfg display:disp];
            }
            [sp recomputeStripGeometryWithConfig:cfg snapDisplayX:YES];
            [sp commitLayoutToWorker:worker display:disp config:cfg forceResize:YES];

            [backend reset];
            [worker resetTelemetry];
            double simTime = 10.0;
            double t0 = bench_now_ms();

            if (n >= 5) {

                for (int step = 1; step <= 4; step++) {
                    [sp scrollToWindowID:wins[step].windowID mode:PDFramingModeEnsureVisible display:disp config:cfg now:simTime animated:YES];
                    for (int f = 0; f < 3; f++) {
                        simTime += 0.010;
                        [sp stepAnimationWithDT:0.010 now:simTime display:disp config:cfg];
                        [sp commitLayoutToWorker:worker display:disp config:cfg forceResize:NO];
                    }
                }
            } else {
                [sp scrollToWindowID:wins[1].windowID mode:PDFramingModeCenter display:disp config:cfg now:simTime animated:YES];
            }

            int navFrames = 0;
            int gapViolations = 0;
            double maxGapErr = 0.0;
            while (navFrames < 120) {
                simTime += 0.010;
                BOOL moving = [sp stepAnimationWithDT:0.010 now:simTime display:disp config:cfg];
                [sp commitLayoutToWorker:worker display:disp config:cfg forceResize:NO];
                navFrames++;
                double frameErr = 0;
                gapViolations += verifyContinuity(sp, backend, disp, cfg, &frameErr);
                if (frameErr > maxGapErr) maxGapErr = frameErr;
                if (!moving) break;
            }
            double navCPUms = bench_now_ms() - t0;
            uint64_t navAX = backend.setPosCalls + backend.setSizeCalls + backend.enhUICalls + backend.readCalls;
            double axPerFrame = navFrames > 0 ? (double)navAX / (double)navFrames : 0.0;

            uint64_t navSetPos = backend.setPosCalls;
            uint64_t navSetSize = backend.setSizeCalls;
            uint64_t navEnhUI = backend.enhUICalls;
            uint64_t navSkipped = worker.skippedRedundantWrites;

            [backend reset];
            [worker resetTelemetry];
            double t1 = bench_now_ms();
            [sp beginInteractiveScroll];
            for (int ev = 0; ev < 60; ev++) {
                simTime += 0.010;
                [sp applyInteractiveDeltaX:-34.0 display:disp config:cfg];
                [sp commitLayoutToWorker:worker display:disp config:cfg forceResize:NO];
                double frameErr = 0;
                gapViolations += verifyContinuity(sp, backend, disp, cfg, &frameErr);
                if (frameErr > maxGapErr) maxGapErr = frameErr;
            }
            [sp endInteractiveScrollWithVelocity:-1200.0 display:disp config:cfg now:simTime];
            int settleFrames = 0;
            while (settleFrames < 120) {
                simTime += 0.010;
                BOOL moving = [sp stepAnimationWithDT:0.010 now:simTime display:disp config:cfg];
                [sp commitLayoutToWorker:worker display:disp config:cfg forceResize:NO];
                settleFrames++;
                double frameErr = 0;
                gapViolations += verifyContinuity(sp, backend, disp, cfg, &frameErr);
                if (frameErr > maxGapErr) maxGapErr = frameErr;
                if (!moving) break;
            }
            double swipeCPUms = bench_now_ms() - t1;
            uint64_t swipeAX = backend.setPosCalls + backend.setSizeCalls + backend.enhUICalls + backend.readCalls;

            if (navSetSize != 0 || navEnhUI != 0 || gapViolations != 0) {
                totalFailures++;
            }

            printf("N=%2d | SCROLL(100Hz): frames=%2d AX_total=%4llu (AX/frame=%4.1f setPos=%3llu setSize=%llu enhUI=%llu skipped=%4llu) cpu=%.2fms | SWIPE(60ev+settle): AX_total=%4llu skipped=%4llu cpu=%.2fms | gapViol=%d (maxErr=%.1fpx)\n",
                   n, navFrames, navAX, axPerFrame, navSetPos, navSetSize, navEnhUI, navSkipped, navCPUms,
                   swipeAX, worker.skippedRedundantWrites, swipeCPUms, gapViolations, maxGapErr);
        }

        printf("\n=== Refresh-Rate Independence Verification (60 / 100 / 120 / 144 Hz) ===\n");
        double rates[] = { 60.0, 100.0, 120.0, 144.0 };
        for (int r = 0; r < 4; r++) {
            double hz = rates[r];
            double dt = 1.0 / hz;
            PDStripSpace *sp = [[PDStripSpace alloc] initWithSpaceID:2];
            for (int i = 0; i < 6; i++) {
                PDManagedWindow *w = [[PDManagedWindow alloc] initWithWindowID:(CGWindowID)(2000 + i) pid:3000 axElement:NULL];
                w.cachedFrame = CGRectMake(0, 25, 1100, 1395);
                [sp insertWindow:w config:cfg display:disp];
            }
            [sp recomputeStripGeometryWithConfig:cfg snapDisplayX:YES];
            double t = 0.0;
            [sp scrollToWindowID:2005 mode:PDFramingModeEnsureVisible display:disp config:cfg now:t animated:YES];
            int frames = 0;
            while (frames < 500) {
                t += dt;
                BOOL moving = [sp stepAnimationWithDT:dt now:t display:disp config:cfg];
                frames++;
                if (!moving) break;
            }
            double err = fabs(sp.viewportX - sp.targetViewportX);
            BOOL ok = (err < 0.5 && t > 0.15 && t < 0.90);
            if (!ok) totalFailures++;
            printf("  %3.0f Hz: settled in %3d frames (%.3fs), targetErr=%.4fpx [%s]\n",
                   hz, frames, t, err, ok ? "PASS" : "FAIL");
        }

        printf("\n=== Critically Damped Spring Zero-Overshoot Verification ===\n");
        {
            PDStripSpace *sp = [[PDStripSpace alloc] initWithSpaceID:9];
            for (int i = 0; i < 4; i++) {
                PDManagedWindow *w = [[PDManagedWindow alloc] initWithWindowID:(CGWindowID)(9000 + i) pid:(pid_t)(9000 + i) axElement:NULL];
                w.cachedFrame = CGRectMake(0, 25, 1100, 1395);
                [sp insertWindow:w config:cfg display:disp];
            }
            [sp recomputeStripGeometryWithConfig:cfg snapDisplayX:YES];
            double t = 0.0;
            [sp scrollToWindowID:9003 mode:PDFramingModeEnsureVisible display:disp config:cfg now:t animated:YES];
            double target = sp.targetViewportX;
            double maxOvershoot = 0.0;
            int reversals = 0;
            double prevX = sp.viewportX;
            for (int f = 0; f < 150; f++) {
                t += 0.010;
                BOOL moving = [sp stepAnimationWithDT:0.010 now:t display:disp config:cfg];
                if (sp.viewportX > target + 0.5) {
                    double over = sp.viewportX - target;
                    if (over > maxOvershoot) maxOvershoot = over;
                }
                if (sp.viewportX < prevX - 0.1) reversals++;
                prevX = sp.viewportX;
                if (!moving) break;
            }
            BOOL ok = (maxOvershoot <= 0.5 && reversals == 0);
            if (!ok) totalFailures++;
            printf("  target=%.1f maxOvershoot=%.3fpx reversals=%d [%s]\n",
                   target, maxOvershoot, reversals, ok ? "PASS" : "FAIL");
        }

        printf("\n=== Rapid Shortcut Retargeting Verification ===\n");
        {
            PDConfig *navConfig = [cfg copy];
            navConfig.animationStyle = PDAnimationStyleEaseOutCubic;
            navConfig.animationDuration = 0.6;
            navConfig.innerGap = 10.5;
            PDStripSpace *sp = [[PDStripSpace alloc] initWithSpaceID:9];
            NSArray<NSNumber *> *windowIDs = @[@9100, @9101, @9102, @9103, @9104, @9105];
            for (NSNumber *windowID in windowIDs) {
                PDManagedWindow *win = [[PDManagedWindow alloc] initWithWindowID:windowID.unsignedIntValue
                                                                            pid:9100 axElement:NULL];
                [sp insertWindow:win config:navConfig display:disp];
            }
            [sp recomputeStripGeometryWithConfig:navConfig snapDisplayX:YES];
            [sp commitLayoutToWorker:worker display:disp config:navConfig forceResize:YES];

            double time = 10.0;
            const double dt = 1.0 / 60.0;
            [sp scrollToWindowID:9105 mode:PDFramingModeEnsureVisible display:disp config:navConfig now:time animated:YES];
            double target = sp.targetViewportX;
            BOOL targetStayedSame = YES;
            for (int frame = 1; frame <= 37; frame++) {
                time += dt;
                [sp stepAnimationWithDT:dt now:time display:disp config:navConfig];
                if (frame % 3 == 0) {
                    CGWindowID wid = frame % 2 == 0 ? 9105 : 9104;
                    [sp scrollToWindowID:wid mode:PDFramingModeEnsureVisible display:disp config:navConfig now:time animated:YES];
                    targetStayedSame &= (sp.targetViewportX == target);
                }
            }
            BOOL sameTargetOK = targetStayedSame && fabs(sp.viewportX - target) < 0.5;
            if (!sameTargetOK) totalFailures++;
            printf("  Repeated focus changes at one viewport destination keep the original duration: [%s]\n",
                   sameTargetOK ? "PASS" : "FAIL");

            [sp scrollToWindowID:9100 mode:PDFramingModeCenter display:disp config:navConfig now:time animated:NO];
            [sp scrollToWindowID:9102 mode:PDFramingModeCenter display:disp config:navConfig now:time animated:YES];
            double previousX = 0.0;
            for (int frame = 0; frame < 5; frame++) {
                previousX = sp.viewportX;
                time += dt;
                [sp stepAnimationWithDT:dt now:time display:disp config:navConfig];
            }
            double oldStep = sp.viewportX - previousX;
            [sp scrollToWindowID:9105 mode:PDFramingModeCenter display:disp config:navConfig now:time animated:YES];
            previousX = sp.viewportX;
            time += dt;
            [sp stepAnimationWithDT:dt now:time display:disp config:navConfig];
            double newStep = sp.viewportX - previousX;
            BOOL velocityOK = oldStep > 0 && fabs(newStep - oldStep) < oldStep * 0.15;
            [sp scrollToWindowID:9100 mode:PDFramingModeCenter display:disp config:navConfig now:time animated:YES];
            previousX = sp.viewportX;
            time += dt;
            [sp stepAnimationWithDT:dt now:time display:disp config:navConfig];
            velocityOK &= sp.viewportX < previousX;
            if (!velocityOK) totalFailures++;
            printf("  Mid-motion retarget preserves speed (%.1f -> %.1f pt/frame) and reverses cleanly: [%s]\n",
                   oldStep, newStep, velocityOK ? "PASS" : "FAIL");

            [sp scrollToWindowID:9100 mode:PDFramingModeCenter display:disp config:navConfig now:time animated:NO];
            BOOL snapQueued = [sp hasActiveMotion];
            [sp commitLayoutToWorker:worker display:disp config:navConfig forceResize:NO];
            BOOL snapOK = snapQueued && ![sp hasActiveMotion];
            if (!snapOK) totalFailures++;
            printf("  Non-animated viewport snap queues one position commit: [%s]\n", snapOK ? "PASS" : "FAIL");

            double gap = 0.0;
            BOOL gapOK = YES;
            for (int frame = 0; frame < 8; frame++) {
                sp.viewportX = -100.0 - 0.125 * frame;
                [sp commitLayoutToWorker:worker display:disp config:navConfig forceResize:NO];
                CGRect first = backend.liveFrames[@9100].rectValue;
                CGRect second = backend.liveFrames[@9101].rectValue;
                double observed = second.origin.x - CGRectGetMaxX(first);
                if (frame == 0) gap = observed;
                gapOK &= (observed == gap && fabs(observed - navConfig.innerGap) <= 0.5);
            }
            if (!gapOK) totalFailures++;
            printf("  Adjacent windows keep the same gap across fractional scroll steps: [%s]\n",
                   gapOK ? "PASS" : "FAIL");
        }

        printf("\n=== PaperWM.spoon Style Edge and Lifecycle Verification ===\n");
        {
            PDConfig *edgeConfig = [cfg copy];
            edgeConfig.animationStyle = PDAnimationStyleEaseOutCubic;
            edgeConfig.placementMode = PDPlacementEndOfStrip;
            edgeConfig.gestureMomentum = NO;
            CGRect canvas = [PDStripSpace canvasForDisplay:disp config:edgeConfig];
            for (int count = 1; count <= 5; count += 4) {
                PDStripSpace *space = [[PDStripSpace alloc] initWithSpaceID:9];
                for (int i = 0; i < count; i++) {
                    PDManagedWindow *win = [[PDManagedWindow alloc] initWithWindowID:9200 + i pid:9200 axElement:NULL];
                    [space insertWindow:win config:edgeConfig display:disp];
                }
                [space recomputeStripGeometryWithConfig:edgeConfig snapDisplayX:YES];
                BOOL edgesOK = YES;
                for (int direction = -1; direction <= 1; direction += 2) {
                    [space beginInteractiveScroll];
                    [space applyInteractiveDeltaX:direction * 3.0 * canvas.size.width display:disp config:edgeConfig];
                    double release = space.viewportX;
                    CGWindowID expectedID = direction < 0 ? 9200 + count - 1 : 9200;
                    PDManagedWindow *selected = [space endInteractiveScrollWithVelocity:0 display:disp config:edgeConfig now:0.0];
                    CGRect frame = CGRectZero;
                    [space currentScreenFrameForWindowID:expectedID display:disp config:edgeConfig outFrame:&frame];
                    double edgeError = direction < 0
                        ? fabs(CGRectGetMinX(frame) - CGRectGetMinX(canvas))
                        : fabs(CGRectGetMaxX(frame) - CGRectGetMaxX(canvas));
                    edgesOK &= selected.windowID == expectedID && edgeError <= 1.0 &&
                               fabs(space.targetViewportX - release) <= 1.0;
                }
                if (!edgesOK) totalFailures++;
                printf("  First column reaches the right and last reaches the left (%d windows): [%s]\n",
                       count, edgesOK ? "PASS" : "FAIL");
            }

            PDStripSpace *space = [[PDStripSpace alloc] initWithSpaceID:9];
            for (int i = 0; i < 5; i++) {
                PDManagedWindow *win = [[PDManagedWindow alloc] initWithWindowID:9250 + i pid:9250 axElement:NULL];
                [space insertWindow:win config:edgeConfig display:disp];
            }
            [space recomputeStripGeometryWithConfig:edgeConfig snapDisplayX:YES];
            [space scrollToWindowID:9252 mode:PDFramingModeCenter display:disp config:edgeConfig now:0 animated:NO];
            CGRect before = CGRectZero;
            [space currentScreenFrameForWindowID:9252 display:disp config:edgeConfig outFrame:&before];
            [space removeWindowID:9250];
            [space recomputeStripGeometryWithConfig:edgeConfig snapDisplayX:NO];
            [space scrollToWindowID:space.focusedWindowID mode:PDFramingModePreservePosition
                            display:disp config:edgeConfig now:0 animated:YES];
            BOOL anchorOK = space.focusedWindowID == 9252;
            for (int frame = 1; frame <= 45; frame++) {
                [space stepAnimationWithDT:1.0/60.0 now:frame/60.0 display:disp config:edgeConfig];
                CGRect current = CGRectZero;
                [space currentScreenFrameForWindowID:9252 display:disp config:edgeConfig outFrame:&current];
                anchorOK &= fabs(current.origin.x - before.origin.x) <= 1.0;
            }
            if (!anchorOK) totalFailures++;
            printf("  Closing a background column keeps the focused window anchored throughout: [%s]\n",
                   anchorOK ? "PASS" : "FAIL");

            PDManagedWindow *opened = [[PDManagedWindow alloc] initWithWindowID:9255 pid:9250 axElement:NULL];
            [space insertWindow:opened config:edgeConfig display:disp];
            PDStripColumn *opening = space.columns.lastObject;
            opening.displayStripX = space.viewportX + 500;
            opening.needsResize = YES;
            [space scrollToWindowID:opened.windowID mode:PDFramingModePreservePosition
                            display:disp config:edgeConfig now:1.0 animated:YES];
            [space commitLayoutToWorker:worker display:disp config:edgeConfig forceResize:NO];
            BOOL openingOK = opened.hasAppliedFrame && !opening.needsResize;
            for (int frame = 1; frame <= 45; frame++) {
                [space stepAnimationWithDT:1.0/60.0 now:1.0 + frame/60.0 display:disp config:edgeConfig];
                CGRect current = CGRectZero;
                [space currentScreenFrameForWindowID:opened.windowID display:disp config:edgeConfig outFrame:&current];
                openingOK &= fabs(current.origin.x - canvas.origin.x - 500) <= 1.0;
            }
            if (!openingOK) totalFailures++;
            printf("  New column starts at its opening position and keeps it while the strip reflows: [%s]\n",
                   openingOK ? "PASS" : "FAIL");
        }

        printf("\n=== Automatic Sizing, Reordering and Untiling ===\n");
        {
            PDConfig *automatic = [PDConfig defaultConfig];
            automatic.placementMode = PDPlacementEndOfStrip;
            automatic.animationsEnabled = NO;
            PDStripSpace *space = [[PDStripSpace alloc] initWithSpaceID:9];
            PDManagedWindow *narrow = [[PDManagedWindow alloc] initWithWindowID:9300 pid:9300 axElement:NULL];
            PDManagedWindow *wide = [[PDManagedWindow alloc] initWithWindowID:9301 pid:9300 axElement:NULL];
            CGRect narrowNative = CGRectMake(50, 90, 630, 400);
            CGRect wideNative = CGRectMake(280, 110, 1080, 770);
            narrow.cachedFrame = narrowNative;
            wide.cachedFrame = wideNative;
            [space insertWindow:narrow config:automatic display:disp];
            [space insertWindow:wide config:automatic display:disp];
            BOOL autoOK = automatic.defaultWindowWidth == 0 &&
                          space.columns[0].width == 630 && space.columns[1].width == 1080;
            if (!autoOK) totalFailures++;
            printf("  Automatic width uses each app frame: [%s]\n", autoOK ? "PASS" : "FAIL");

            BOOL reordered = [space reorderWindowID:wide.windowID direction:PDDirectionLeft config:automatic];
            space.columns[0].width = 1240;
            [space recomputeStripGeometryWithConfig:automatic snapDisplayX:YES];
            [space commitLayoutToWorker:worker display:disp config:automatic forceResize:YES];
            BOOL reorderOK = reordered && space.columns[0].windows.firstObject == wide &&
                             space.columns[1].windows.firstObject == narrow && space.columns[1].width == 630;
            if (!reorderOK) totalFailures++;
            printf("  Horizontal reorder carries widths with columns: [%s]\n", reorderOK ? "PASS" : "FAIL");

            worker.synchronousForTesting = NO;
            PDManagedWindow * __unsafe_unretained queued[] = { wide };
            CGPoint pending[] = { CGPointMake(600, 200) };
            [worker commitSynchronizedPositions:queued positions:pending count:1];
            dispatch_group_t restoration = [worker restoreUntiledWindows:@[narrow, wide]];
            BOOL restored = dispatch_group_wait(restoration, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC)) == 0 &&
                            CGRectEqualToRect(backend.liveFrames[@9300].rectValue, narrowNative) &&
                            CGRectEqualToRect(backend.liveFrames[@9301].rectValue, wideNative);
            worker.synchronousForTesting = YES;
            if (!restored) totalFailures++;
            printf("  Untiling restores original width, height and position: [%s]\n", restored ? "PASS" : "FAIL");

            PDStripSpace *resumed = [[PDStripSpace alloc] initWithSpaceID:9];
            PDManagedWindow *liveNarrow = [[PDManagedWindow alloc] initWithWindowID:9300 pid:9300 axElement:NULL];
            PDManagedWindow *liveWide = [[PDManagedWindow alloc] initWithWindowID:9301 pid:9300 axElement:NULL];
            liveNarrow.cachedFrame = CGRectMake(50, 90, 750, 400);
            liveWide.cachedFrame = wideNative;
            [resumed insertWindow:liveNarrow config:automatic display:disp];
            [resumed insertWindow:liveWide config:automatic display:disp];
            [resumed restoreLayoutFromSpace:space display:disp config:automatic];
            BOOL resumeOK = resumed.columns[0].windows.firstObject == liveWide &&
                            resumed.columns[0].width == 1240 && resumed.columns[1].width == 750;
            if (!resumeOK) totalFailures++;
            printf("  Re-enable remembers width and order and honors a resize while disabled: [%s]\n",
                   resumeOK ? "PASS" : "FAIL");

            automatic.placementMode = PDPlacementBelowFocused;
            resumed.focusedWindowID = liveNarrow.windowID;
            PDManagedWindow *split = [[PDManagedWindow alloc] initWithWindowID:9302 pid:9300 axElement:NULL];
            [resumed insertWindow:split config:automatic display:disp];
            [resumed.columns[1] setHeightShare:0.65 forRow:0];
            BOOL splitOK = [resumed reorderWindowID:liveNarrow.windowID direction:PDDirectionDown config:automatic] &&
                           resumed.columns[1].windows[1] == liveNarrow &&
                           fabs([resumed.columns[1] heightShareForRow:1] - 0.65) < 0.005;
            if (!splitOK) totalFailures++;
            printf("  Vertical reorder keeps each window's height share: [%s]\n", splitOK ? "PASS" : "FAIL");

            BOOL tiled = [resumed tileWindowID:liveWide.windowID besideRowOfWindowID:split.windowID below:NO];
            PDStripColumn *joined = resumed.columns.firstObject;
            BOOL tileOK = tiled && resumed.columns.count == 1 &&
                [joined.windows isEqualToArray:@[liveWide, split, liveNarrow]] &&
                fabs([joined heightShareForRow:2] - 0.65) < 0.005 && joined.needsResize;
            tileOK &= [resumed tileWindowID:liveWide.windowID besideRowOfWindowID:liveNarrow.windowID below:YES];
            tileOK &= [joined.windows isEqualToArray:@[split, liveNarrow, liveWide]];
            if (!tileOK) totalFailures++;
            printf("  Tile drop splits the target row and supports same-column drops: [%s]\n", tileOK ? "PASS" : "FAIL");

            CGRect expected = CGRectMake(0, 0, 750, 280);
            CGRect resized = CGRectMake(0, 0, 750, 380);
            double untouchedShare = [joined heightShareForRow:2];
            BOOL resizeOK = [resumed resizeRowOfWindowID:split.windowID fromFrame:expected
                                                toFrame:resized availableHeight:1600] &&
                            fabs([joined heightShareForRow:0] - 380.0 / 1600.0) < 0.005 &&
                            fabs([joined heightShareForRow:2] - untouchedShare) < 0.005;
            if (!resizeOK) totalFailures++;
            printf("  Native height resize transfers height to the neighboring row: [%s]\n", resizeOK ? "PASS" : "FAIL");

            BOOL detachOK = [resumed detachWindowID:liveNarrow.windowID atColumnBoundary:0] &&
                            resumed.columns.count == 2 &&
                            [resumed.columns[0].windows isEqualToArray:@[liveNarrow]] &&
                            resumed.columns[0].width == joined.width &&
                            [joined.windows isEqualToArray:@[split, liveWide]] &&
                            resumed.focusedWindowID == liveNarrow.windowID &&
                            ![resumed detachWindowID:liveNarrow.windowID atColumnBoundary:1] &&
                            [resumed detachWindowID:liveNarrow.windowID atColumnBoundary:2] &&
                            resumed.columns.lastObject.windows.firstObject == liveNarrow;
            if (!detachOK) totalFailures++;
            printf("  Column drop detaches a row and moves a standalone column: [%s]\n", detachOK ? "PASS" : "FAIL");
        }

        printf("\n=== Smooth New-Window Opening Animation Verification ===\n");
        {
            [backend reset];
            [backend.liveFrames removeAllObjects];
            PDStripSpace *sp = [[PDStripSpace alloc] initWithSpaceID:10];
            for (int i = 0; i < 2; i++) {
                PDManagedWindow *w = [[PDManagedWindow alloc] initWithWindowID:(CGWindowID)(9500 + i) pid:(pid_t)(9500 + i) axElement:NULL];
                w.cachedFrame = CGRectMake(0, 25, 1100, 1395);
                [sp insertWindow:w config:cfg display:disp];
            }
            [sp recomputeStripGeometryWithConfig:cfg snapDisplayX:YES];
            [sp commitLayoutToWorker:worker display:disp config:cfg forceResize:YES];

            sp.focusedWindowID = 9500;
            PDManagedWindow *wNew = [[PDManagedWindow alloc] initWithWindowID:9502 pid:9502 axElement:NULL];
            wNew.cachedFrame = CGRectMake(500, 200, 800, 600);
            [sp insertWindow:wNew config:cfg display:disp];
            double t = 0.0;
            [sp scrollToWindowID:9502 mode:PDFramingModeEnsureVisible display:disp config:cfg now:t animated:YES];
            int openFrames = 0;
            while (openFrames < 120) {
                t += 0.010;
                BOOL moving = [sp stepAnimationWithDT:0.010 now:t display:disp config:cfg];
                [sp commitLayoutToWorker:worker display:disp config:cfg forceResize:NO];
                openFrames++;
                if (!moving) break;
            }
            double finalErr = 0.0;
            int finalViol = verifyContinuity(sp, backend, disp, cfg, &finalErr);
            BOOL ok = (openFrames > 5 && finalViol == 0 && finalErr <= 1.0);
            if (!ok) totalFailures++;
            printf("  Opened window animated in %d frames, finalGapViol=%d (err=%.1fpx) [%s]\n",
                   openFrames, finalViol, finalErr, ok ? "PASS" : "FAIL");
        }

        printf("\n=== Multi-Monitor Edge Clamping Verification ===\n");
        PDDisplayInfo *rightDisp = makeUltrawideDisplay(YES, NO);
        PDStripSpace *msp = [[PDStripSpace alloc] initWithSpaceID:3];
        for (int i = 0; i < 4; i++) {
            PDManagedWindow *w = [[PDManagedWindow alloc] initWithWindowID:(CGWindowID)(3000 + i) pid:4000 axElement:NULL];
            w.cachedFrame = CGRectMake(0, 25, 1100, 1395);
            [msp insertWindow:w config:cfg display:rightDisp];
        }
        [msp recomputeStripGeometryWithConfig:cfg snapDisplayX:YES];
        [msp scrollToWindowID:3003 mode:PDFramingModeEnsureVisible display:rightDisp config:cfg now:0 animated:NO];
        [backend.liveFrames removeAllObjects];
        [msp commitLayoutToWorker:worker display:rightDisp config:cfg forceResize:YES];
        CGRect f0 = backend.liveFrames[@(3000)].rectValue;
        BOOL noLeftBleed = (f0.origin.x >= rightDisp.cgFrame.origin.x);
        if (!noLeftBleed) totalFailures++;
        printf("  Left-neighbor clamped window x=%.1f >= displayLeft=%.1f [%s]\n",
               f0.origin.x, rightDisp.cgFrame.origin.x, noLeftBleed ? "PASS" : "FAIL");

        printf("\n=== Strip Centering and Window Placement ===\n");
        {
            PDConfig *gcfg = [PDConfig defaultConfig];
            gcfg.innerGap = 10.0;
            gcfg.defaultWindowWidth = 0.5;
            gcfg.autoCenterNarrowStrip = YES;
            CGRect canvas = [PDStripSpace canvasForDisplay:disp config:gcfg];

            PDStripSpace *gsp = [[PDStripSpace alloc] initWithSpaceID:20];
            PDManagedWindow *w1 = [[PDManagedWindow alloc] initWithWindowID:8001 pid:8001 axElement:NULL];
            w1.lastFocusedTimestamp = 1.0;
            [gsp insertWindow:w1 config:gcfg display:disp];
            CGRect f1 = CGRectZero;
            [gsp currentScreenFrameForWindowID:8001 display:disp config:gcfg outFrame:&f1];
            double midErr1 = fabs(CGRectGetMidX(f1) - CGRectGetMidX(canvas));
            BOOL singleCentered = (midErr1 <= 1.5);

            gsp.focusedWindowID = 8001;
            PDManagedWindow *w2 = [[PDManagedWindow alloc] initWithWindowID:8002 pid:8002 axElement:NULL];
            w2.lastFocusedTimestamp = 2.0;
            [gsp insertWindow:w2 config:gcfg display:disp];
            [gsp scrollToWindowID:8002 mode:PDFramingModeEnsureVisible display:disp config:gcfg now:0 animated:NO];
            BOOL twoSideBySide = (gsp.columns.count == 2 &&
                                  gsp.columns[0].windows[0].windowID == 8001 &&
                                  gsp.columns[1].windows[0].windowID == 8002 &&
                                  fabs(gsp.viewportX) <= 1.5);

            PDManagedWindow *afterClose = [gsp removeWindowID:8002];
            [gsp recomputeStripGeometryWithConfig:gcfg snapDisplayX:YES];
            [gsp scrollToWindowID:afterClose.windowID mode:PDFramingModeEnsureVisible display:disp config:gcfg now:0 animated:NO];
            [gsp currentScreenFrameForWindowID:8001 display:disp config:gcfg outFrame:&f1];
            BOOL reCentered = (afterClose.windowID == 8001 && fabs(CGRectGetMidX(f1) - CGRectGetMidX(canvas)) <= 1.5);
            BOOL centerOK = singleCentered && twoSideBySide && reCentered;
            if (!centerOK) totalFailures++;
            printf("  Auto-Center Single/Narrow Strip (single=%.1fpx, pair=%d, reCenter=%d): [%s]\n",
                   midErr1, twoSideBySide, reCentered, centerOK ? "PASS" : "FAIL");

            PDStripSpace *psp = [[PDStripSpace alloc] initWithSpaceID:21];
            PDManagedWindow *pa = [[PDManagedWindow alloc] initWithWindowID:8101 pid:8101 axElement:NULL];
            PDManagedWindow *pb = [[PDManagedWindow alloc] initWithWindowID:8102 pid:8102 axElement:NULL];
            PDManagedWindow *pc = [[PDManagedWindow alloc] initWithWindowID:8103 pid:8103 axElement:NULL];
            PDManagedWindow *pd = [[PDManagedWindow alloc] initWithWindowID:8104 pid:8104 axElement:NULL];
            PDManagedWindow *pe = [[PDManagedWindow alloc] initWithWindowID:8105 pid:8105 axElement:NULL];
            gcfg.placementMode = PDPlacementRightOfFocused;
            [psp insertWindow:pa config:gcfg display:disp]; psp.focusedWindowID = 8101;
            [psp insertWindow:pb config:gcfg display:disp];
            gcfg.placementMode = PDPlacementLeftOfFocused;
            psp.focusedWindowID = 8102;
            [psp insertWindow:pc config:gcfg display:disp];
            gcfg.placementMode = PDPlacementStartOfStrip;
            [psp insertWindow:pd config:gcfg display:disp];
            gcfg.placementMode = PDPlacementBelowFocused;
            psp.focusedWindowID = 8101;
            [psp insertWindow:pe config:gcfg display:disp];
            BOOL placementOK = (psp.columns.count == 4 &&
                                psp.columns[0].windows[0].windowID == 8104 &&
                                psp.columns[1].windows.count == 2 &&
                                psp.columns[1].windows[0].windowID == 8101 &&
                                psp.columns[1].windows[1].windowID == 8105 &&
                                psp.columns[2].windows[0].windowID == 8103 &&
                                psp.columns[3].windows[0].windowID == 8102);
            if (!placementOK) totalFailures++;
            printf("  New Window Placement (Right/Left/Start/Below-Stack): [%s]\n", placementOK ? "PASS" : "FAIL");

            [psp.columns[1] setHeightShare:0.618 forRow:0];
            CGRect fTop = CGRectZero, fBot = CGRectZero;
            [psp currentScreenFrameForWindowID:8101 display:disp config:gcfg outFrame:&fTop];
            [psp currentScreenFrameForWindowID:8105 display:disp config:gcfg outFrame:&fBot];
            double splitGapErr = fabs((fBot.origin.y - CGRectGetMaxY(fTop)) - gcfg.innerGap);
            double topRatio = fTop.size.height / (canvas.size.height - gcfg.innerGap);
            BOOL splitOK = (splitGapErr <= 1.5 && fabs(topRatio - 0.618) < 0.02 &&
                            fabs(CGRectGetMaxY(fBot) - CGRectGetMaxY(canvas)) <= 1.5);
            [psp commitLayoutToWorker:worker display:disp config:gcfg forceResize:YES];
            double splitNavStart = bench_now_ms() / 1000.0;
            [psp scrollToWindowID:8105 mode:PDFramingModeCenter display:disp config:gcfg now:splitNavStart animated:YES];
            for (int tick = 1; tick <= 60; tick++) {
                [psp stepAnimationWithDT:0.01 now:splitNavStart + tick * 0.01 display:disp config:gcfg];
                [psp commitLayoutToWorker:worker display:disp config:gcfg forceResize:NO];
                CGRect actualTop = pa.lastAppliedFrame;
                CGRect actualBottom = pe.lastAppliedFrame;
                splitOK = splitOK && pa.hasAppliedFrame && pe.hasAppliedFrame &&
                          actualTop.size.height == fTop.size.height &&
                          actualBottom.origin.y == fBot.origin.y && actualBottom.size.height == fBot.size.height;
            }
            if (!splitOK) totalFailures++;
            printf("  Vertical Split Ratio During Scroll (top=%.3f, gapErr=%.1fpx): [%s]\n",
                   topRatio, splitGapErr, splitOK ? "PASS" : "FAIL");

            PDStripSpace *msp2 = [[PDStripSpace alloc] initWithSpaceID:22];
            gcfg.placementMode = PDPlacementEndOfStrip;
            PDManagedWindow *m1 = [[PDManagedWindow alloc] initWithWindowID:8201 pid:8201 axElement:NULL]; m1.lastFocusedTimestamp = 1.0;
            PDManagedWindow *m2 = [[PDManagedWindow alloc] initWithWindowID:8202 pid:8202 axElement:NULL]; m2.lastFocusedTimestamp = 10.0;
            PDManagedWindow *m3 = [[PDManagedWindow alloc] initWithWindowID:8203 pid:8203 axElement:NULL]; m3.lastFocusedTimestamp = 8.0;
            [msp2 insertWindow:m1 config:gcfg display:disp];
            [msp2 insertWindow:m2 config:gcfg display:disp];
            [msp2 insertWindow:m3 config:gcfg display:disp];
            msp2.focusedWindowID = 8202;
            PDManagedWindow *mruPick = [msp2 removeWindowID:8202];
            BOOL mruOK = (mruPick && mruPick.windowID == 8203);
            if (!mruOK) totalFailures++;
            printf("  MRU Neighbor Focus on Window Close (picked=%u, expected=8203): [%s]\n",
                   mruPick ? mruPick.windowID : 0, mruOK ? "PASS" : "FAIL");

            PDStripSpace *fsp = [[PDStripSpace alloc] initWithSpaceID:23];
            gcfg.placementMode = PDPlacementEndOfStrip;
            for (int i = 0; i < 4; i++) {
                PDManagedWindow *fw = [[PDManagedWindow alloc] initWithWindowID:(CGWindowID)(8300 + i) pid:8300 axElement:NULL];
                [fsp insertWindow:fw config:gcfg display:disp];
            }
            [fsp recomputeStripGeometryWithConfig:gcfg snapDisplayX:YES];
            fsp.focusedWindowID = 8300;
            [fsp setFocusMode:PDFocusModeCenter display:disp config:gcfg now:0 animated:NO];
            CGRect fc0 = CGRectZero;
            [fsp currentScreenFrameForWindowID:8300 display:disp config:gcfg outFrame:&fc0];
            BOOL centerModeFirstOK = (fabs(CGRectGetMidX(fc0) - CGRectGetMidX(canvas)) <= 1.5);
            [fsp scrollToWindowID:8303 mode:PDFramingModeEnsureVisible display:disp config:gcfg now:0 animated:NO];
            CGRect fc3 = CGRectZero;
            [fsp currentScreenFrameForWindowID:8303 display:disp config:gcfg outFrame:&fc3];
            BOOL centerModeLastOK = (fabs(CGRectGetMidX(fc3) - CGRectGetMidX(canvas)) <= 1.5);

            [fsp setFocusMode:PDFocusModeEdge display:disp config:gcfg now:0 animated:NO];
            [fsp currentScreenFrameForWindowID:8303 display:disp config:gcfg outFrame:&fc3];
            BOOL edgeModeLastOK = (fabs(CGRectGetMaxX(fc3) - CGRectGetMaxX(canvas)) <= 1.5);
            BOOL focusModesOK = centerModeFirstOK && centerModeLastOK && edgeModeLastOK;
            if (!focusModesOK) totalFailures++;
            printf("  GNOME Focus Modes (CenterFirst=%d, CenterLast=%d, EdgeLast=%d): [%s]\n",
                   centerModeFirstOK, centerModeLastOK, edgeModeLastOK, focusModesOK ? "PASS" : "FAIL");

            [fsp setFocusMode:PDFocusModeDefault display:disp config:gcfg now:0 animated:NO];
            [fsp scrollToWindowID:8300 mode:PDFramingModeAnchorLeft display:disp config:gcfg now:0 animated:NO];
            [fsp beginInteractiveScroll];

            [fsp applyInteractiveDeltaX:-(fsp.columns[0].width * 1.6) display:disp config:gcfg];
            BOOL livePreviewUpdated = (fsp.focusedWindowID != 8300);
            PDManagedWindow *swipeTarget = [fsp endInteractiveScrollWithVelocity:-300.0 display:disp config:gcfg now:0.1];
            BOOL swipeOK = livePreviewUpdated && swipeTarget != nil && swipeTarget.windowID >= 8302;
            if (!swipeOK) totalFailures++;
            printf("  GNOME Swipe Live Preview & Target Picker (live=%d, target=%u): [%s]\n",
                   livePreviewUpdated, swipeTarget ? swipeTarget.windowID : 0, swipeOK ? "PASS" : "FAIL");
        }

        printf("\n=== Animation Curve Distinctness Verification (All 6 Curves) ===\n");
        {
            PDAnimationStyle styles[6] = {
                PDAnimationStyleLinear,
                PDAnimationStyleEaseInOut,
                PDAnimationStyleEaseOutCubic,
                PDAnimationStyleEaseOutExpo,
                PDAnimationStyleEaseOutBack,
                PDAnimationStyleSpring,
            };
            const char *names[6] = { "Linear", "EaseInOut", "EaseOutCubic", "EaseOutExpo", "EaseOutBack", "Spring" };
            double progressAtQuarter[6] = {0};
            double maxProgress[6] = {0};
            BOOL curvesOK = YES;

            for (int s = 0; s < 6; s++) {
                PDConfig *acfg = [PDConfig defaultConfig];
                acfg.animationStyle = styles[s];
                acfg.animationDuration = 0.40;
                acfg.animationSpeed = 1.0;
                acfg.reducedMotion = NO;
                acfg.animationsEnabled = YES;
                acfg.defaultWindowWidth = 0.5;
                acfg.autoCenterNarrowStrip = NO;

                PDStripSpace *asp = [[PDStripSpace alloc] initWithSpaceID:(uint64_t)(30 + s)];
                for (int i = 0; i < 4; i++) {
                    PDManagedWindow *w = [[PDManagedWindow alloc] initWithWindowID:(CGWindowID)(9700 + i) pid:9700 axElement:NULL];
                    [asp insertWindow:w config:acfg display:disp];
                }
                [asp recomputeStripGeometryWithConfig:acfg snapDisplayX:YES];
                [asp scrollToWindowID:9703 mode:PDFramingModeEnsureVisible display:disp config:acfg now:0.0 animated:YES];
                double target = asp.targetViewportX;
                double t = 0.0;
                double maxP = 0.0;
                for (int f = 0; f < 200; f++) {
                    t += 0.010;
                    BOOL moving = [asp stepAnimationWithDT:0.010 now:t display:disp config:acfg];
                    double p = (target > 0) ? (asp.viewportX / target) : 0.0;
                    if (p > maxP) maxP = p;
                    if (f == 9) progressAtQuarter[s] = p;
                    if (!moving) break;
                }
                maxProgress[s] = maxP;
                double err = fabs(asp.viewportX - target);
                BOOL ok = (err < 0.5);
                if (!ok) curvesOK = NO;
                printf("  %-13s: p@25%%=%.3f  maxP=%.3f  finalErr=%.3fpx [%s]\n",
                       names[s], progressAtQuarter[s], maxP, err, ok ? "PASS" : "FAIL");
            }

            BOOL distinct = (progressAtQuarter[1] < progressAtQuarter[0] - 0.05) &&
                            (progressAtQuarter[0] < progressAtQuarter[2] - 0.20) &&
                            (progressAtQuarter[2] < progressAtQuarter[3] - 0.15) &&
                            (maxProgress[4] > 1.03);
            if (!curvesOK || !distinct) totalFailures++;
            printf("  Curve Separation Check (InOut < Linear < Cubic < Expo, Back overshoot): [%s]\n",
                   (curvesOK && distinct) ? "PASS" : "FAIL");
        }

        printf("\n=== Latency-Aligned Lockstep Commit Skew Verification (Real Async GCD) ===\n");
        {
            LatencySkewBackend *skewBackend = [[LatencySkewBackend alloc] init];
            skewBackend.delayUsByPID = @{
                @(5001): @(6000),
                @(5002): @(3500),
                @(5003): @(400),
                @(5004): @(600),
            };
            worker.backendOverride = skewBackend;
            worker.synchronousForTesting = NO;
            [worker resetTelemetry];

            PDManagedWindow *wElec = [[PDManagedWindow alloc] initWithWindowID:6001 pid:5001 axElement:NULL];
            wElec.bundleID = @"com.google.antigravity"; wElec.appName = @"Antigravity";
            wElec.lastAppliedFrame = CGRectMake(10, 35, 1100, 1300); wElec.hasAppliedFrame = YES;

            PDManagedWindow *wSaf = [[PDManagedWindow alloc] initWithWindowID:6002 pid:5002 axElement:NULL];
            wSaf.bundleID = @"com.apple.Safari"; wSaf.appName = @"Safari";
            wSaf.lastAppliedFrame = CGRectMake(1120, 35, 1100, 1300); wSaf.hasAppliedFrame = YES;

            PDManagedWindow *wTerm = [[PDManagedWindow alloc] initWithWindowID:6003 pid:5003 axElement:NULL];
            wTerm.bundleID = @"com.apple.Terminal"; wTerm.appName = @"Terminal";
            wTerm.lastAppliedFrame = CGRectMake(2230, 35, 1100, 1300); wTerm.hasAppliedFrame = YES;

            PDManagedWindow *wFind = [[PDManagedWindow alloc] initWithWindowID:6004 pid:5004 axElement:NULL];
            wFind.bundleID = @"com.apple.finder"; wFind.appName = @"Finder";
            wFind.lastAppliedFrame = CGRectMake(3340, 35, 1100, 1300); wFind.hasAppliedFrame = YES;

            PDManagedWindow * __unsafe_unretained batchWins[4] = { wElec, wSaf, wTerm, wFind };
            double measuredSpreadMs = 0.0;
            BOOL allBatchesFinished = YES;
            for (int frame = 1; frame <= 6; frame++) {
                [skewBackend.finishMsByPID removeAllObjects];
                CGPoint pts[4] = {
                    CGPointMake(10 - frame * 60, 35),
                    CGPointMake(1120 - frame * 60, 35),
                    CGPointMake(2230 - frame * 60, 35),
                    CGPointMake(3340 - frame * 60, 35),
                };
                [worker commitSynchronizedPositions:batchWins positions:pts count:4];

                int guard = 0;
                while ([worker isScrollBatchInFlight] && guard++ < 500) {
                    usleep(500);
                }
                if ([worker isScrollBatchInFlight]) {
                    fprintf(stderr, "Timed out waiting for the four-app batch.\n");
                    return 1;
                }
                allBatchesFinished &= skewBackend.finishMsByPID.count == 4;
                double minT = HUGE_VAL, maxT = 0.0;
                for (NSNumber *tNum in skewBackend.finishMsByPID.allValues) {
                    double tv = tNum.doubleValue;
                    if (tv < minT) minT = tv;
                    if (tv > maxT) maxT = tv;
                }
                double spread = (maxT > minT) ? (maxT - minT) : 0.0;
                if (frame >= 3) measuredSpreadMs += spread / 4.0;
            }

            BOOL reportOnly = [[[NSProcessInfo processInfo] environment][@"PAPERRAIL_REPORT_TIMING"] isEqualToString:@"1"];
            BOOL skewOK = measuredSpreadMs > 0.0 && measuredSpreadMs < 2.5;
            if (!allBatchesFinished || (!reportOnly && !skewOK)) totalFailures++;
            const char *result = !allBatchesFinished ? "FAIL: missing writes" :
                (reportOnly ? "timing only" : (skewOK ? "PASS" : "FAIL"));
            printf("  4-App Arrival Spread: avg=%.2fms [%s]\n", measuredSpreadMs, result);

            dispatch_semaphore_t moveGate = dispatch_semaphore_create(0);
            skewBackend.firstMoveGate = moveGate;
            PDManagedWindow * __unsafe_unretained slowBatch[] = { wElec, wTerm };
            CGPoint slowPositions[] = { CGPointMake(-400, 35), CGPointMake(1820, 35) };
            [worker commitSynchronizedPositions:slowBatch positions:slowPositions count:2];
            usleep(65000);
            BOOL waitedForSlowApp = [worker isScrollBatchInFlight];
            dispatch_semaphore_signal(moveGate);
            for (int attempt = 0; attempt < 500 && [worker isScrollBatchInFlight]; attempt++) {
                usleep(1000);
            }
            BOOL slowBatchOK = waitedForSlowApp && ![worker isScrollBatchInFlight];
            if (!slowBatchOK) totalFailures++;
            printf("  Slow AX batch remains in flight until every app finishes: [%s]\n",
                   slowBatchOK ? "PASS" : "FAIL");

            PDManagedWindow *otherTerminal = [[PDManagedWindow alloc] initWithWindowID:6005
                                                                                  pid:wTerm.pid
                                                                            axElement:NULL];
            PDManagedWindow * __unsafe_unretained sameAppBatch[] = { wTerm, otherTerminal };
            CGPoint sameAppPositions[] = { CGPointMake(1650, 35), CGPointMake(2760, 35) };
            [worker commitSynchronizedPositions:sameAppBatch positions:sameAppPositions count:2];
            for (int attempt = 0; attempt < 500 && [worker isScrollBatchInFlight]; attempt++) {
                usleep(1000);
            }
            BOOL sameAppOK = ![worker isScrollBatchInFlight] &&
                             CGPointEqualToPoint(wTerm.lastAppliedFrame.origin, sameAppPositions[0]) &&
                             CGPointEqualToPoint(otherTerminal.lastAppliedFrame.origin, sameAppPositions[1]);
            if (!sameAppOK) totalFailures++;
            printf("  Single-app batch commits both windows and releases the frame barrier: [%s]\n",
                   sameAppOK ? "PASS" : "FAIL");
            worker.synchronousForTesting = YES;
            worker.backendOverride = backend;
        }

        printf("\n=== Summary: %s (%d failures) ===\n", totalFailures == 0 ? "ALL CHECKS PASSED" : "FAILURES DETECTED", totalFailures);
        return totalFailures == 0 ? 0 : 1;
    }
}
