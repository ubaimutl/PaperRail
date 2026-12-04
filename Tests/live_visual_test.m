#import <Cocoa/Cocoa.h>
#import <mach/mach.h>
#import <mach/mach_time.h>
#import "../Core/PDTypes.h"
#import "../Core/PDSkyLight.h"
#import "../Core/PDAXWorker.h"
#import "../Engine/PDStripSpace.h"
#import "../Engine/PDDisplayLinkDriver.h"
#import "../Overlay/PDFocusIndicator.h"

static double vt_now_sec(void) {
    static mach_timebase_info_data_t tb = {0, 0};
    if (tb.denom == 0) mach_timebase_info(&tb);
    return (double)mach_absolute_time() * (double)tb.numer / (double)tb.denom / 1e9;
}

static double vt_cpu_sec(void) {
    struct task_thread_times_info ti;
    mach_msg_type_number_t count = TASK_THREAD_TIMES_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_THREAD_TIMES_INFO, (task_info_t)&ti, &count) == KERN_SUCCESS) {
        return (double)ti.user_time.seconds + (double)ti.user_time.microseconds / 1e6 +
               (double)ti.system_time.seconds + (double)ti.system_time.microseconds / 1e6;
    }
    return 0.0;
}

static double vt_rss_mb(void) {
    struct mach_task_basic_info bi;
    mach_msg_type_number_t count = MACH_TASK_BASIC_INFO_COUNT;
    if (task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&bi, &count) == KERN_SUCCESS) {
        return (double)bi.resident_size / (1024.0 * 1024.0);
    }
    return 0.0;
}

@interface LiveNSWindowBackend : NSObject <PDAXBackend>
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSWindow *> *windowsByID;
@end

@implementation LiveNSWindowBackend
- (instancetype)init {
    self = [super init];
    if (self) _windowsByID = [NSMutableDictionary dictionary];
    return self;
}
- (BOOL)setPosition:(CGPoint)pos forWindow:(PDManagedWindow *)window {
    NSWindow *nw = _windowsByID[@(window.windowID)];
    if (!nw) return NO;
    CGRect cg = CGRectMake(pos.x, pos.y, nw.frame.size.width, nw.frame.size.height);
    NSRect appKit = [PDSkyLight appKitRectFromCGRect:cg];
    [nw setFrameOrigin:appKit.origin];
    return YES;
}
- (BOOL)setSize:(CGSize)size forWindow:(PDManagedWindow *)window toggleEnhancedUI:(BOOL)toggleEnhancedUI {
    (void)toggleEnhancedUI;
    NSWindow *nw = _windowsByID[@(window.windowID)];
    if (!nw) return NO;
    CGRect curCG = [PDSkyLight cgRectFromAppKitRect:nw.frame];
    curCG.size = size;
    [nw setFrame:[PDSkyLight appKitRectFromCGRect:curCG] display:NO];
    return YES;
}
- (BOOL)focusWindow:(PDManagedWindow *)window activateApp:(BOOL)activateApp {
    (void)window; (void)activateApp;
    return YES;
}
- (BOOL)raiseWindow:(PDManagedWindow *)window {
    NSWindow *nw = _windowsByID[@(window.windowID)];
    [nw orderFront:nil];
    return YES;
}
- (CGRect)readFrameForWindow:(PDManagedWindow *)window valid:(BOOL *)outValid {
    NSWindow *nw = _windowsByID[@(window.windowID)];
    if (!nw) { if (outValid) *outValid = NO; return CGRectZero; }
    if (outValid) *outValid = YES;
    return [PDSkyLight cgRectFromAppKitRect:nw.frame];
}
@end

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];

        PDDisplayInfo *disp = [[PDSkyLight shared] primaryDisplay];
        if (!disp) {
            printf("No display available for live visual test\n");
            return 1;
        }
        printf("=== PaperRail Live AppKit + CADisplayLink Visual & Resource Test ===\n");
        printf("Display: %s (%.0fx%.0f @ %.1f Hz, scale=%.1f)\n",
               disp.name.UTF8String, disp.cgFrame.size.width, disp.cgFrame.size.height, disp.refreshRate, disp.backingScale);

        NSMutableArray<NSWindow *> *probes = [NSMutableArray array];
        NSMutableArray<NSNumber *> *probeIDs = [NSMutableArray array];
        for (NSInteger i = 0; i < 2; i++) {
            NSRect frame = NSMakeRect(NSMinX(disp.screen.visibleFrame) + 60 + i * 120,
                                      NSMinY(disp.screen.visibleFrame) + 60, 110, 75);
            NSWindow *probe = [[NSWindow alloc] initWithContentRect:frame
                                                         styleMask:NSWindowStyleMaskBorderless
                                                           backing:NSBackingStoreBuffered defer:NO];
            probe.releasedWhenClosed = NO;
            [probe orderFront:nil];
            [probes addObject:probe];
            [probeIDs addObject:@(probe.windowNumber)];
        }

        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
        [probeIDs addObject:@(UINT32_MAX)];
        NSDictionary<NSNumber *, NSValue *> *windowBounds = [[PDSkyLight shared] windowBoundsForWindowIDs:probeIDs];
        BOOL boundsOK = windowBounds.count == probes.count;
        for (NSWindow *probe in probes) {
            NSValue *bounds = windowBounds[@(probe.windowNumber)];
            if (!bounds || !CGRectEqualToRect(bounds.rectValue, [PDSkyLight cgRectFromAppKitRect:probe.frame])) {
                boundsOK = NO;
            }
            [probe close];
        }
        printf("WindowServer batch geometry (two live windows, one invalid ID): [%s]\n", boundsOK ? "PASS" : "FAIL");
        if (!boundsOK) return 1;

        LiveNSWindowBackend *backend = [[LiveNSWindowBackend alloc] init];
        PDAXWorker *worker = [PDAXWorker shared];
        worker.backendOverride = backend;
        worker.synchronousForTesting = YES;

        PDConfig *cfg = [PDConfig defaultConfig];
        cfg.innerGap = 12.0;
        cfg.defaultWindowWidth = 0.35;
        cfg.animationStyle = PDAnimationStyleSpring;
        cfg.indicatorStyle = PDIndicatorStylePill;

        NSWindow *untileProbe = [[NSWindow alloc] initWithContentRect:NSMakeRect(70, 105, 320, 210)
                                                           styleMask:NSWindowStyleMaskBorderless
                                                             backing:NSBackingStoreBuffered defer:NO];
        untileProbe.releasedWhenClosed = NO;
        CGWindowID untileID = (CGWindowID)untileProbe.windowNumber;
        PDManagedWindow *untile = [[PDManagedWindow alloc] initWithWindowID:untileID pid:getpid() axElement:NULL];
        untile.cachedFrame = [PDSkyLight cgRectFromAppKitRect:untileProbe.frame];
        backend.windowsByID[@(untileID)] = untileProbe;
        PDStripSpace *untileSpace = [[PDStripSpace alloc] initWithSpaceID:1];
        [untileSpace insertWindow:untile config:cfg display:disp];
        [untileSpace commitLayoutToWorker:worker display:disp config:cfg forceResize:YES];
        [worker restoreUntiledWindows:@[untile]];
        BOOL untileOK = CGRectEqualToRect(untile.untiledFrame, [PDSkyLight cgRectFromAppKitRect:untileProbe.frame]);
        [untileProbe close];
        printf("Original frame restored on a live AppKit window: [%s]\n", untileOK ? "PASS" : "FAIL");
        if (!untileOK) return 1;

        int counts[] = { 2, 5, 10, 20 };
        for (int ci = 0; ci < 4; ci++) {
            int n = counts[ci];
            [backend.windowsByID removeAllObjects];
            [worker resetTelemetry];

            PDStripSpace *sp = [[PDStripSpace alloc] initWithSpaceID:1];
            NSMutableArray<PDManagedWindow *> *mWins = [NSMutableArray array];
            for (int i = 0; i < n; i++) {
                NSWindow *nw = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 800, 700)
                                                           styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                             backing:NSBackingStoreBuffered
                                                               defer:NO];
                nw.releasedWhenClosed = NO;
                CGWindowID wid = (CGWindowID)(5000 + i);
                backend.windowsByID[@(wid)] = nw;
                PDManagedWindow *mw = [[PDManagedWindow alloc] initWithWindowID:wid pid:getpid() axElement:NULL];
                mw.cachedFrame = CGRectMake(i * 600, 40, 800, 700);
                [mWins addObject:mw];
                [sp insertWindow:mw config:cfg display:disp];
            }
            [sp recomputeStripGeometryWithConfig:cfg snapDisplayX:YES];
            [sp commitLayoutToWorker:worker display:disp config:cfg forceResize:YES];

            __block BOOL done = NO;
            __block int gapViolations = 0;
            __block int stepIdx = 1;
            __block double lastInterrupt = vt_now_sec();

            PDDisplayLinkDriver *driver = [[PDDisplayLinkDriver alloc] initWithTickBlock:^BOOL(double dt, double now) {

                if (stepIdx < MIN(n, 4) && (now - lastInterrupt) >= 0.09) {
                    lastInterrupt = now;
                    [sp scrollToWindowID:mWins[stepIdx].windowID mode:PDFramingModeEnsureVisible display:disp config:cfg now:now animated:YES];
                    stepIdx++;
                }
                BOOL moving = [sp stepAnimationWithDT:dt now:now display:disp config:cfg];
                [sp commitLayoutToWorker:worker display:disp config:cfg forceResize:NO];

                CGRect ff = CGRectZero;
                if ([sp currentScreenFrameForWindowID:sp.focusedWindowID display:disp config:cfg outFrame:&ff]) {
                    [[PDFocusIndicator shared] updateVisible:YES cgFrame:ff targetWindowID:kCGNullWindowID];
                }

                for (NSInteger c = 0; c + 1 < (NSInteger)sp.columns.count; c++) {
                    NSWindow *wa = backend.windowsByID[@(sp.columns[c].windows[0].windowID)];
                    NSWindow *wb = backend.windowsByID[@(sp.columns[c + 1].windows[0].windowID)];
                    CGRect fa = [PDSkyLight cgRectFromAppKitRect:wa.frame];
                    CGRect fb = [PDSkyLight cgRectFromAppKitRect:wb.frame];
                    BOOL aIn = (fa.origin.x > disp.cgFrame.origin.x + 20 && CGRectGetMaxX(fa) < CGRectGetMaxX(disp.cgFrame) - 20);
                    BOOL bIn = (fb.origin.x > disp.cgFrame.origin.x + 20 && CGRectGetMaxX(fb) < CGRectGetMaxX(disp.cgFrame) - 20);
                    if (aIn && bIn) {
                        double gap = fb.origin.x - CGRectGetMaxX(fa);
                        if (fabs(gap - cfg.innerGap) > 2.0) gapViolations++;
                    }
                }
                if (!moving && stepIdx >= MIN(n, 4)) {
                    done = YES;
                    return NO;
                }
                return YES;
            }];
            [driver configureAutoRefreshRate:YES manualHz:100 forDisplay:disp];

            double cpu0 = vt_cpu_sec();
            double wall0 = vt_now_sec();
            [sp scrollToWindowID:mWins[MIN(1, n - 1)].windowID mode:PDFramingModeCenter display:disp config:cfg now:wall0 animated:YES];
            [driver ensureRunningOnDisplay:disp];

            while (!done && (vt_now_sec() - wall0) < 2.5) {
                [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
            }
            double activeWall = vt_now_sec() - wall0;
            double activeCPUPct = (activeWall > 0.01) ? ((vt_cpu_sec() - cpu0) / activeWall) * 100.0 : 0.0;
            BOOL stoppedWhenIdle = !driver.isRunning;

            double idleCPU0 = vt_cpu_sec();
            double idleWall0 = vt_now_sec();
            while ((vt_now_sec() - idleWall0) < 0.5) {
                [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
            }
            double idleCPUPct = ((vt_cpu_sec() - idleCPU0) / (vt_now_sec() - idleWall0)) * 100.0;
            double rss = vt_rss_mb();

            printf("N=%2d | frames=%3llu FPS=%.1f avgFrame=%.2fms peak=%.2fms | activeCPU=%4.1f%% idleCPU=%4.2f%% (dlStopped=%s) | RSS=%.1fMB | gapViol=%d\n",
                   n, driver.totalFramesRendered, driver.actualFPS, driver.avgFrameTimeMs, driver.peakFrameTimeMs,
                   activeCPUPct, idleCPUPct, stoppedWhenIdle ? "YES" : "NO", rss, gapViolations);

            [[PDFocusIndicator shared] hide];
            for (NSWindow *nw in backend.windowsByID.allValues) [nw close];
        }
        return 0;
    }
}
