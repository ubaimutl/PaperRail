#import "PDAXWorker.h"
#import <Cocoa/Cocoa.h>
#import <Carbon/Carbon.h>
#import <dlfcn.h>
#import <os/lock.h>
#import <stdatomic.h>
#import <mach/mach_time.h>
#import <time.h>

typedef CGError (*SLPSSetFrontProcessWithOptions_fn)(const ProcessSerialNumber *psn, uint32_t wid, uint32_t mode);
typedef CGError (*SLPSPostEventRecordTo_fn)(const ProcessSerialNumber *psn, uint8_t *bytes);

static SLPSSetFrontProcessWithOptions_fn pd_slps_set_front(void) {
    static SLPSSetFrontProcessWithOptions_fn fn = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
        if (h) fn = (SLPSSetFrontProcessWithOptions_fn)dlsym(h, "_SLPSSetFrontProcessWithOptions");
    });
    return fn;
}

static SLPSPostEventRecordTo_fn pd_slps_post_event(void) {
    static SLPSPostEventRecordTo_fn fn = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
        if (h) fn = (SLPSPostEventRecordTo_fn)dlsym(h, "SLPSPostEventRecordTo");
    });
    return fn;
}

static BOOL pd_bringSingleWindowForward(pid_t pid, CGWindowID wid, BOOL makeKey) {
    SLPSSetFrontProcessWithOptions_fn setFront = pd_slps_set_front();
    if (!setFront || pid <= 0) return NO;

    ProcessSerialNumber psn;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    if (GetProcessForPID(pid, &psn) != noErr) return NO;
#pragma clang diagnostic pop

    CGError err = setFront(&psn, (uint32_t)wid, 0x200);
    if (err != kCGErrorSuccess) return NO;

    if (makeKey && wid != kCGNullWindowID) {
        SLPSPostEventRecordTo_fn postEvent = pd_slps_post_event();
        if (postEvent) {
            uint8_t bytes[0xf8] = {0};
            bytes[0x04] = 0xf8;
            bytes[0x08] = 0x01;
            bytes[0x3a] = 0x10;
            uint32_t w = (uint32_t)wid;
            memcpy(bytes + 0x3c, &w, sizeof(uint32_t));
            memset(bytes + 0x20, 0xff, 0x10);
            postEvent(&psn, bytes);
            bytes[0x08] = 0x02;
            postEvent(&psn, bytes);
        }
    }
    return YES;
}

static double pd_now_ms(void) {
    static mach_timebase_info_data_t tb = {0, 0};
    if (tb.denom == 0) mach_timebase_info(&tb);
    return (double)mach_absolute_time() * (double)tb.numer / (double)tb.denom / 1e6;
}

@implementation PDManagedWindow

- (instancetype)initWithWindowID:(CGWindowID)wid pid:(pid_t)pid axElement:(nullable AXUIElementRef)element {
    self = [super init];
    if (self) {
        _windowID = wid;
        _pid = pid;
        _bundleID = @"";
        _appName = @"";
        if (element) {
            _axElement = (AXUIElementRef)CFRetain(element);
            AXUIElementSetMessagingTimeout(_axElement, 0.25f);
        }
    }
    return self;
}

- (void)dealloc {
    if (_axElement) {
        CFRelease(_axElement);
        _axElement = NULL;
    }
}

@end

@implementation PDAXWorker {
    os_unfair_lock _lock;
    NSMutableDictionary<NSNumber *, dispatch_queue_t> *_pidQueues;

    NSMutableDictionary<NSNumber *, NSNumber *> *_pidEnhancedUI;

    NSMutableDictionary<NSNumber *, NSNumber *> *_pidLatencyEWMA;

    NSMutableSet<NSNumber *> *_suppressedEnhancedUIPIDs;

    _Atomic NSUInteger _scrollBatchesInFlight;
    dispatch_queue_t _scrollNotifyQueue;

    _Atomic uint64_t _positionWrites;
    _Atomic uint64_t _sizeWrites;
    _Atomic uint64_t _readCalls;
    _Atomic uint64_t _enhancedUICalls;
    _Atomic uint64_t _skippedRedundantWrites;
    _Atomic uint64_t _errorCount;
}

+ (instancetype)shared {
    static PDAXWorker *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[PDAXWorker alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _lock = OS_UNFAIR_LOCK_INIT;
        _pidQueues = [NSMutableDictionary dictionary];
        _pidEnhancedUI = [NSMutableDictionary dictionary];
        _pidLatencyEWMA = [NSMutableDictionary dictionary];
        _suppressedEnhancedUIPIDs = [NSMutableSet set];
        _scrollNotifyQueue = dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0);
        _messagingTimeoutSeconds = 0.25f;
    }
    return self;
}

- (void)recordSkippedRedundantWrites:(uint64_t)count {
    _skippedRedundantWrites += count;
}

+ (double)initialLatencyPriorForBundleID:(NSString *)bundleID appName:(NSString *)appName {
    NSString *s = (bundleID.length > 0) ? bundleID.lowercaseString : (appName.lowercaseString ?: @"");

    if ([s containsString:@"electron"] || [s containsString:@"antigravity"] ||
        [s containsString:@"vscode"] || [s containsString:@"code"] ||
        [s containsString:@"chrome"] || [s containsString:@"chromium"] ||
        [s containsString:@"firefox"] || [s containsString:@"safari"] ||
        [s containsString:@"brave"] || [s containsString:@"arc"] ||
        [s containsString:@"slack"] || [s containsString:@"discord"] ||
        [s containsString:@"spotify"] || [s containsString:@"chatgpt"] ||
        [s containsString:@"notion"] || [s containsString:@"obsidian"]) {
        return 4.5;
    }

    return 0.8;
}

- (double)estimatedLatencyMsForPID:(pid_t)pid {
    os_unfair_lock_lock(&_lock);
    NSNumber *v = _pidLatencyEWMA[@(pid)];
    os_unfair_lock_unlock(&_lock);
    return v ? v.doubleValue : 1.0;
}

- (double)estimatedLatencyMsForPID:(pid_t)pid bundleID:(NSString *)bundleID appName:(NSString *)appName {
    NSNumber *key = @(pid);
    os_unfair_lock_lock(&_lock);
    NSNumber *v = _pidLatencyEWMA[key];
    os_unfair_lock_unlock(&_lock);
    if (v) return v.doubleValue;
    return [PDAXWorker initialLatencyPriorForBundleID:bundleID appName:appName];
}

- (void)recordLatencyMs:(double)ms forPID:(pid_t)pid {
    double clamped = fmax(0.05, fmin(40.0, ms));
    NSNumber *pidKey = @(pid);
    os_unfair_lock_lock(&_lock);
    NSNumber *prevPID = _pidLatencyEWMA[pidKey];

    double nextPID = prevPID ? (prevPID.doubleValue * 0.65 + clamped * 0.35) : clamped;
    _pidLatencyEWMA[pidKey] = @(nextPID);
    os_unfair_lock_unlock(&_lock);
}

- (uint64_t)positionWrites { return _positionWrites; }
- (uint64_t)sizeWrites { return _sizeWrites; }
- (uint64_t)readCalls { return _readCalls; }
- (uint64_t)enhancedUICalls { return _enhancedUICalls; }
- (uint64_t)skippedRedundantWrites { return _skippedRedundantWrites; }
- (uint64_t)errorCount { return _errorCount; }

- (void)resetTelemetry {
    _positionWrites = 0;
    _sizeWrites = 0;
    _readCalls = 0;
    _enhancedUICalls = 0;
    _skippedRedundantWrites = 0;
    _errorCount = 0;
    os_unfair_lock_lock(&_lock);
    [_pidLatencyEWMA removeAllObjects];
    os_unfair_lock_unlock(&_lock);
}

- (dispatch_queue_t)queueForPID:(pid_t)pid {
    NSNumber *key = @(pid);
    os_unfair_lock_lock(&_lock);
    dispatch_queue_t q = _pidQueues[key];
    if (!q) {
        char label[64];
        snprintf(label, sizeof(label), "dev.ubai.PaperRail.ax.pid.%d", (int)pid);
        dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0);
        q = dispatch_queue_create(label, attr);
        _pidQueues[key] = q;
    }
    os_unfair_lock_unlock(&_lock);
    return q;
}

- (void)cleanupForPID:(pid_t)pid {
    NSNumber *key = @(pid);
    os_unfair_lock_lock(&_lock);
    [_pidQueues removeObjectForKey:key];
    [_pidEnhancedUI removeObjectForKey:key];
    [_pidLatencyEWMA removeObjectForKey:key];
    [_suppressedEnhancedUIPIDs removeObject:key];
    os_unfair_lock_unlock(&_lock);
}

- (id<PDAXBackend>)activeBackend {
    return self.backendOverride ?: self;
}

- (BOOL)isEnhancedUISuppressedForPID:(pid_t)pid {
    os_unfair_lock_lock(&_lock);
    BOOL suppressed = [_suppressedEnhancedUIPIDs containsObject:@(pid)];
    os_unfair_lock_unlock(&_lock);
    return suppressed;
}

- (void)beginStripMotionForPIDs:(NSSet<NSNumber *> *)pids {

    (void)pids;
}

- (void)endStripMotion {

}

- (BOOL)isScrollBatchInFlight {
    return _scrollBatchesInFlight > 0;
}

- (void)applyScrollPosition:(CGPoint)pos toWindow:(PDManagedWindow *)window backend:(id<PDAXBackend>)backend {
    if (![backend setPosition:pos forWindow:window]) return;

    os_unfair_lock_lock(&_lock);
    CGRect frame = window.hasAppliedFrame ? window.lastAppliedFrame : window.cachedFrame;
    frame.origin = pos;
    window.lastAppliedFrame = frame;
    window.cachedFrame = frame;
    window.hasAppliedFrame = YES;
    window.lastSelfMoveTimestamp = CFAbsoluteTimeGetCurrent();
    os_unfair_lock_unlock(&_lock);
}

- (void)finishScrollBatch {
    if (atomic_fetch_sub(&_scrollBatchesInFlight, 1) == 1) {
        dispatch_block_t callback = self.onScrollBatchCommitted;
        if (callback) dispatch_async(dispatch_get_main_queue(), callback);
    }
}

- (void)commitSynchronizedPositions:(PDManagedWindow * __unsafe_unretained const _Nonnull * _Nonnull)windows
                          positions:(const CGPoint *)positions
                              count:(NSUInteger)count {
    if (count == 0) return;

    typedef struct {
        __unsafe_unretained PDManagedWindow *win;
        CGPoint pos;
        pid_t pid;
    } PDDirtyItem;

    typedef struct {
        pid_t pid;
        double estLatencyMs;
        NSUInteger firstItemIndex;
        NSUInteger itemCount;
    } PDPIDGroup;

    PDDirtyItem stackItems[64];
    PDDirtyItem *items = (count <= 64) ? stackItems : (PDDirtyItem *)malloc(sizeof(PDDirtyItem) * count);
    NSUInteger dirtyCount = 0;
    uint64_t skipped = 0;

    PDPIDGroup stackGroups[64];
    PDPIDGroup *groups = (count <= 64) ? stackGroups : (PDPIDGroup *)malloc(sizeof(PDPIDGroup) * count);
    NSUInteger pidCount = 0;

    double now = CFAbsoluteTimeGetCurrent();
    double sumDeltaX = 0.0;

    os_unfair_lock_lock(&_lock);
    for (NSUInteger i = 0; i < count; i++) {
        PDManagedWindow *win = windows[i];
        CGPoint rounded = CGPointMake(round(positions[i].x), round(positions[i].y));

        if (win.hasAppliedFrame &&
            fabs(win.lastAppliedFrame.origin.x - rounded.x) < 0.5 &&
            fabs(win.lastAppliedFrame.origin.y - rounded.y) < 0.5) {
            skipped++;
            continue;
        }
        double dx = win.hasAppliedFrame ? (rounded.x - win.lastAppliedFrame.origin.x) : 0.0;
        sumDeltaX += dx;
        win.lastSelfMoveTimestamp = now;
        pid_t pid = win.pid;
        items[dirtyCount].win = win;
        items[dirtyCount].pos = rounded;
        items[dirtyCount].pid = pid;
        dirtyCount++;

        NSInteger gIdx = -1;
        for (NSUInteger p = 0; p < pidCount; p++) {
            if (groups[p].pid == pid) { gIdx = (NSInteger)p; break; }
        }
        if (gIdx < 0) {
            NSNumber *latNum = _pidLatencyEWMA[@(pid)];
            double estLat = latNum ? latNum.doubleValue
                                   : [PDAXWorker initialLatencyPriorForBundleID:win.bundleID appName:win.appName];
            groups[pidCount].pid = pid;
            groups[pidCount].estLatencyMs = estLat;
            groups[pidCount].firstItemIndex = dirtyCount - 1;
            groups[pidCount].itemCount = 1;
            pidCount++;
        } else {
            groups[gIdx].itemCount++;
        }
    }
    os_unfair_lock_unlock(&_lock);

    if (skipped > 0) _skippedRedundantWrites += skipped;

    if (dirtyCount == 0) {
        if (items != stackItems) free(items);
        if (groups != stackGroups) free(groups);
        return;
    }

    BOOL movingLeft = (sumDeltaX < 0.0);

    id<PDAXBackend> backend = [self activeBackend];

    if (self.synchronousForTesting) {
        for (NSUInteger i = 0; i < dirtyCount; i++) {
            PDManagedWindow *win = items[i].win;
            CGPoint pos = items[i].pos;
            if ([backend setPosition:pos forWindow:win]) {
                CGRect frame = win.hasAppliedFrame ? win.lastAppliedFrame : win.cachedFrame;
                frame.origin = pos;
                win.lastAppliedFrame = frame;
                win.cachedFrame = frame;
                win.hasAppliedFrame = YES;
            }
        }
        if (items != stackItems) free(items);
        if (groups != stackGroups) free(groups);
        return;
    }

    void (^ (^makePIDRunner)(PDPIDGroup))(void) = ^(PDPIDGroup app) {
        pid_t pid = app.pid;
        NSUInteger n = app.itemCount;
        if (n == 1) {
            PDManagedWindow *window = items[app.firstItemIndex].win;
            CGPoint pos = items[app.firstItemIndex].pos;
            return ^{
                double t0 = pd_now_ms();
                [self applyScrollPosition:pos toWindow:window backend:backend];
                [self recordLatencyMs:pd_now_ms() - t0 forPID:pid];
            };
        }

        NSMutableArray<PDManagedWindow *> *batchWins = [NSMutableArray arrayWithCapacity:n];
        CGPoint *batchPos = (CGPoint *)malloc(sizeof(CGPoint) * n);

        NSUInteger localIdxStack[32];
        NSUInteger *localIdx = (n <= 32) ? localIdxStack : (NSUInteger *)malloc(sizeof(NSUInteger) * n);
        NSUInteger k = 0;
        for (NSUInteger i = 0; i < dirtyCount; i++) {
            if (items[i].pid == pid) localIdx[k++] = i;
        }
        for (NSUInteger a = 1; a < k; a++) {
            NSUInteger keyIdx = localIdx[a];
            double keyX = items[keyIdx].pos.x;
            NSInteger b = (NSInteger)a - 1;
            while (b >= 0) {
                double bx = items[localIdx[b]].pos.x;
                BOOL swapNeeded = movingLeft ? (bx < keyX) : (bx > keyX);
                if (!swapNeeded) break;
                localIdx[b + 1] = localIdx[b];
                b--;
            }
            localIdx[b + 1] = keyIdx;
        }
        for (NSUInteger a = 0; a < k; a++) {
            NSUInteger idx = localIdx[a];
            [batchWins addObject:items[idx].win];
            batchPos[a] = items[idx].pos;
        }
        if (localIdx != localIdxStack) free(localIdx);

        return ^void(void) {
            double t0 = pd_now_ms();
            for (NSUInteger i = 0; i < k; i++) {
                PDManagedWindow *win = batchWins[i];
                [self applyScrollPosition:batchPos[i] toWindow:win backend:backend];
            }
            free(batchPos);

            double perWinMs = (k > 0) ? ((pd_now_ms() - t0) / (double)k) : (pd_now_ms() - t0);
            [self recordLatencyMs:perWinMs forPID:pid];
        };
    };

    if (pidCount == 1) {
        dispatch_block_t runner = makePIDRunner(groups[0]);
        dispatch_queue_t queue = [self queueForPID:groups[0].pid];
        _scrollBatchesInFlight++;
        dispatch_async(queue, ^{
            runner();
            [self finishScrollBatch];
        });
        if (items != stackItems) free(items);
        if (groups != stackGroups) free(groups);
        return;
    }

    double longestMs = 0.0;
    for (NSUInteger p = 0; p < pidCount; p++) {
        longestMs = fmax(longestMs, groups[p].estLatencyMs * groups[p].itemCount);
    }

    _scrollBatchesInFlight++;
    dispatch_group_t group = dispatch_group_create();
    double startMs = pd_now_ms();
    for (NSUInteger p = 0; p < pidCount; p++) {
        PDPIDGroup app = groups[p];
        void (^runner)(void) = makePIDRunner(app);
        dispatch_queue_t queue = [self queueForPID:app.pid];

        double delayMs = fmin(8.0, longestMs - app.estLatencyMs * app.itemCount);
        if (delayMs < 0.5) {
            dispatch_group_async(group, queue, runner);
        } else {

            dispatch_group_async(group, queue, ^{
                double waitMs = startMs + delayMs - pd_now_ms();
                if (waitMs > 0) {
                    struct timespec delay = { .tv_nsec = (long)(waitMs * NSEC_PER_MSEC) };
                    nanosleep(&delay, NULL);
                }
                runner();
            });
        }
    }

    dispatch_group_notify(group, _scrollNotifyQueue, ^{
        [self finishScrollBatch];
    });

    if (items != stackItems) free(items);
    if (groups != stackGroups) free(groups);
}

- (void)enqueuePosition:(CGPoint)pos forWindow:(PDManagedWindow *)window {
    [self enqueuePosition:pos forWindow:window force:NO];
}

- (void)enqueuePosition:(CGPoint)pos forWindow:(PDManagedWindow *)window force:(BOOL)force {
    CGPoint rounded = CGPointMake(round(pos.x), round(pos.y));
    BOOL shouldDispatch = NO;

    os_unfair_lock_lock(&_lock);

    if (!force && window.hasAppliedFrame && !window.hasPendingPosition && !window.hasPendingSize) {
        if (fabs(window.lastAppliedFrame.origin.x - rounded.x) < 0.5 &&
            fabs(window.lastAppliedFrame.origin.y - rounded.y) < 0.5) {
            os_unfair_lock_unlock(&_lock);
            _skippedRedundantWrites++;
            return;
        }
    }
    window.pendingPosition = rounded;
    window.hasPendingPosition = YES;
    window.lastSelfMoveTimestamp = CFAbsoluteTimeGetCurrent();
    if (!window.dispatchInFlight) {
        window.dispatchInFlight = YES;
        shouldDispatch = YES;
    }
    os_unfair_lock_unlock(&_lock);

    if (shouldDispatch) {
        [self scheduleDrainForWindow:window];
    }
}

- (void)enqueueFrame:(CGRect)frame forWindow:(PDManagedWindow *)window {
    CGRect rounded = CGRectMake(round(frame.origin.x), round(frame.origin.y),
                                round(MAX(50.0, frame.size.width)), round(MAX(50.0, frame.size.height)));
    BOOL shouldDispatch = NO;

    os_unfair_lock_lock(&_lock);
    BOOL posChanged = !window.hasAppliedFrame ||
                      fabs(window.lastAppliedFrame.origin.x - rounded.origin.x) >= 0.5 ||
                      fabs(window.lastAppliedFrame.origin.y - rounded.origin.y) >= 0.5;
    BOOL sizeChanged = !window.hasAppliedFrame ||
                       fabs(window.lastAppliedFrame.size.width - rounded.size.width) >= 1.0 ||
                       fabs(window.lastAppliedFrame.size.height - rounded.size.height) >= 1.0;

    if (!posChanged && !sizeChanged && !window.hasPendingPosition && !window.hasPendingSize) {
        os_unfair_lock_unlock(&_lock);
        _skippedRedundantWrites++;
        return;
    }

    if (posChanged) {
        window.pendingPosition = rounded.origin;
        window.hasPendingPosition = YES;
    }
    if (sizeChanged) {
        window.pendingSize = rounded.size;
        window.hasPendingSize = YES;
    }
    window.lastSelfMoveTimestamp = CFAbsoluteTimeGetCurrent();
    if (!window.dispatchInFlight) {
        window.dispatchInFlight = YES;
        shouldDispatch = YES;
    }
    os_unfair_lock_unlock(&_lock);

    if (shouldDispatch) {
        [self scheduleDrainForWindow:window];
    }
}

- (void)scheduleDrainForWindow:(PDManagedWindow *)window {
    void (^drainBlock)(void) = ^{
        id<PDAXBackend> backend = [self activeBackend];
        while (YES) {
            CGPoint pos = CGPointZero;
            CGSize sz = CGSizeZero;
            BOOL doPos = NO;
            BOOL doSize = NO;

            os_unfair_lock_lock(&self->_lock);
            doPos = window.hasPendingPosition;
            doSize = window.hasPendingSize;
            if (!doPos && !doSize) {
                window.dispatchInFlight = NO;
                os_unfair_lock_unlock(&self->_lock);
                return;
            }
            pos = window.pendingPosition;
            sz = window.pendingSize;
            window.hasPendingPosition = NO;
            window.hasPendingSize = NO;
            os_unfair_lock_unlock(&self->_lock);

            BOOL sizeOK = YES;
            BOOL posOK = YES;

            if (doSize && doPos) {

                BOOL toggleEnh = ![self isEnhancedUISuppressedForPID:window.pid];
                sizeOK = [backend setSize:sz forWindow:window toggleEnhancedUI:toggleEnh];
                posOK  = [backend setPosition:pos forWindow:window];
                if (posOK) {
                    sizeOK = [backend setSize:sz forWindow:window toggleEnhancedUI:toggleEnh];
                }
            } else if (doSize) {
                BOOL toggleEnh = ![self isEnhancedUISuppressedForPID:window.pid];
                sizeOK = [backend setSize:sz forWindow:window toggleEnhancedUI:toggleEnh];
            } else if (doPos) {

                posOK = [backend setPosition:pos forWindow:window];
            }

            os_unfair_lock_lock(&self->_lock);
            CGRect f = window.hasAppliedFrame ? window.lastAppliedFrame : window.cachedFrame;
            if (doPos && posOK) f.origin = pos;
            if (doSize && sizeOK) f.size = sz;
            window.lastAppliedFrame = f;
            window.cachedFrame = f;
            if ((doPos && posOK) || (doSize && sizeOK)) {
                window.hasAppliedFrame = YES;
            }
            window.lastSelfMoveTimestamp = CFAbsoluteTimeGetCurrent();
            os_unfair_lock_unlock(&self->_lock);
        }
    };

    if (self.synchronousForTesting) {
        drainBlock();
    } else {
        dispatch_async([self queueForPID:window.pid], drainBlock);
    }
}

- (dispatch_group_t)restoreUntiledWindows:(NSArray<PDManagedWindow *> *)windows {
    dispatch_group_t group = dispatch_group_create();
    id<PDAXBackend> backend = [self activeBackend];
    for (PDManagedWindow *window in windows) {
        CGRect target = window.untiledFrame;
        if (CGRectIsEmpty(target) || (!window.axElement && backend == self)) continue;
        dispatch_block_t restore = ^{
            BOOL valid = NO;
            CGRect frame = [backend readFrameForWindow:window valid:&valid];
            if (!valid || CGRectEqualToRect(frame, target)) return;
            BOOL sizeChanged = !CGSizeEqualToSize(frame.size, target.size);
            if (sizeChanged) [backend setSize:target.size forWindow:window toggleEnhancedUI:YES];
            if (sizeChanged || !CGPointEqualToPoint(frame.origin, target.origin)) {
                if ([backend setPosition:target.origin forWindow:window] && sizeChanged) {
                    [backend setSize:target.size forWindow:window toggleEnhancedUI:YES];
                }
            }
        };
        if (self.synchronousForTesting) {
            restore();
        } else {
            dispatch_group_async(group, [self queueForPID:window.pid], restore);
        }
    }
    return group;
}

- (void)verifyAndReconcileWindow:(PDManagedWindow *)window
                   expectedFrame:(CGRect)expectedFrame
                      completion:(nullable void (^)(BOOL, double))completion {
    if (self.backendOverride != nil || !window.axElement) return;

    double requestedAfterMove = window.lastSelfMoveTimestamp;
    dispatch_async([self queueForPID:window.pid], ^{
        if (window.lastSelfMoveTimestamp != requestedAfterMove ||
            CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft)) return;
        CFTypeRef fullScreen = NULL;
        AXUIElementCopyAttributeValue(window.axElement, CFSTR("AXFullScreen"), &fullScreen);
        BOOL isFullScreen = fullScreen && CFEqual(fullScreen, kCFBooleanTrue);
        if (fullScreen) CFRelease(fullScreen);
        if (isFullScreen) return;

        BOOL valid = NO;
        CGRect actual = [self readFrameForWindow:window valid:&valid];
        if (!valid) return;

        BOOL posDrifted = fabs(actual.origin.x - expectedFrame.origin.x) > 3.0 ||
                          fabs(actual.origin.y - expectedFrame.origin.y) > 3.0;

        double maxHeight = expectedFrame.size.height + 0.5;
        BOOL heightExceeded = actual.size.height > maxHeight;
        BOOL widthDiffers   = (fabs(actual.size.width - expectedFrame.size.width) > 2.0);

        BOOL heightDiffers = fabs(actual.size.height - expectedFrame.size.height) > 0.5;
        if (!posDrifted && !heightDiffers && !widthDiffers) return;

        if (window.lastSelfMoveTimestamp != requestedAfterMove) return;
        CGRect after = actual;
        BOOL validAfter = YES;
        if (heightExceeded || posDrifted) {
            if (heightExceeded) {
                [self setSize:expectedFrame.size forWindow:window toggleEnhancedUI:YES];
            }
            [self setPosition:expectedFrame.origin forWindow:window];
            after = [self readFrameForWindow:window valid:&validAfter];

            for (double inset = 2.0; validAfter && after.size.height > maxHeight && inset <= 64.0; inset *= 2.0) {
                CGSize candidate = CGSizeMake(expectedFrame.size.width, expectedFrame.size.height - inset);
                if (candidate.height <= 0.0 || ![self setSize:candidate forWindow:window toggleEnhancedUI:YES]) break;
                after = [self readFrameForWindow:window valid:&validAfter];
            }
            if (validAfter && !CGPointEqualToPoint(after.origin, expectedFrame.origin)) {
                if ([self setPosition:expectedFrame.origin forWindow:window]) after.origin = expectedFrame.origin;
            }
        }

        if (validAfter) {
            os_unfair_lock_lock(&self->_lock);
            if (window.lastSelfMoveTimestamp != requestedAfterMove) {
                os_unfair_lock_unlock(&self->_lock);
                return;
            }
            window.lastAppliedFrame = after;
            window.cachedFrame = after;
            window.hasAppliedFrame = YES;
            window.lastSelfMoveTimestamp = CFAbsoluteTimeGetCurrent();
            os_unfair_lock_unlock(&self->_lock);

            if (completion) {
                BOOL widthConstrained = fabs(after.size.width - expectedFrame.size.width) > 2.0;
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(widthConstrained, after.size.width);
                });
            }
        }
    });
}

- (void)focusWindowAsync:(PDManagedWindow *)window activateApp:(BOOL)activateApp completion:(nullable void (^)(double))completion {
    [self focusWindowAsync:window activateApp:activateApp liftFirstTargets:nil completion:completion];
}

- (void)focusWindowAsync:(PDManagedWindow *)window
             activateApp:(BOOL)activateApp
        liftFirstTargets:(nullable NSArray<NSDictionary *> *)liftTargets
              completion:(nullable void (^)(double))completion {
    void (^block)(void) = ^{
        double t0 = pd_now_ms();

        if (liftTargets.count > 0 && self.backendOverride == nil) {
            for (NSDictionary *entry in liftTargets) {
                pid_t epid = (pid_t)[entry[@"pid"] intValue];
                CGWindowID ewid = (CGWindowID)[entry[@"wid"] unsignedIntValue];
                if (epid > 0 && epid != window.pid) {
                    pd_bringSingleWindowForward(epid, ewid, NO);
                }
            }
        }
        [[self activeBackend] focusWindow:window activateApp:activateApp];
        double dt = pd_now_ms() - t0;
        if (completion) {
            if (self.synchronousForTesting) {
                completion(dt);
            } else {
                dispatch_async(dispatch_get_main_queue(), ^{ completion(dt); });
            }
        }
    };

    if (self.synchronousForTesting) {
        block();
    } else {
        dispatch_async([self queueForPID:window.pid], block);
    }
}

- (void)raiseWindowAsync:(PDManagedWindow *)window {
    void (^block)(void) = ^{
        [[self activeBackend] raiseWindow:window];
    };
    if (self.synchronousForTesting) {
        block();
    } else {
        dispatch_async([self queueForPID:window.pid], block);
    }
}

- (void)setMinimized:(BOOL)minimized forWindow:(PDManagedWindow *)window completion:(nullable void (^)(BOOL))completion {
    if (!window) {
        if (completion) completion(NO);
        return;
    }
    void (^block)(void) = ^{
        BOOL ok = NO;
        if (self.backendOverride != nil) {
            window.isMinimized = minimized;
            ok = YES;
        } else if (window.axElement) {
            CFBooleanRef val = minimized ? kCFBooleanTrue : kCFBooleanFalse;
            AXError err = AXUIElementSetAttributeValue(window.axElement, kAXMinimizedAttribute, val);
            ok = (err == kAXErrorSuccess);
            if (ok) {
                window.isMinimized = minimized;
            }
        }
        if (completion) {
            if (self.synchronousForTesting) {
                completion(ok);
            } else {
                dispatch_async(dispatch_get_main_queue(), ^{ completion(ok); });
            }
        }
    };
    if (self.synchronousForTesting) {
        block();
    } else {
        dispatch_async([self queueForPID:window.pid], block);
    }
}

- (BOOL)isWindowMinimizedSync:(PDManagedWindow *)window alive:(nullable BOOL *)outAlive {
    if (!window) {
        if (outAlive) *outAlive = NO;
        return NO;
    }
    if (self.backendOverride != nil) {
        if (outAlive) *outAlive = YES;
        return window.isMinimized;
    }
    if (!window.axElement) {
        if (outAlive) *outAlive = NO;
        return NO;
    }
    CFTypeRef ref = NULL;
    AXError err = AXUIElementCopyAttributeValue(window.axElement, kAXMinimizedAttribute, &ref);
    if (err != kAXErrorSuccess || !ref) {
        if (outAlive) *outAlive = NO;
        return NO;
    }
    BOOL minimized = (CFGetTypeID(ref) == CFBooleanGetTypeID()) && CFBooleanGetValue((CFBooleanRef)ref);
    CFRelease(ref);
    if (outAlive) *outAlive = YES;
    return minimized;
}

- (CGRect)readFrameSync:(PDManagedWindow *)window valid:(BOOL *)outValid {
    return [[self activeBackend] readFrameForWindow:window valid:outValid];
}

- (BOOL)setPosition:(CGPoint)pos forWindow:(PDManagedWindow *)window {
    _positionWrites++;
    if (!window.axElement) return NO;
    AXValueRef val = AXValueCreate(kAXValueCGPointType, &pos);
    if (!val) return NO;
    AXError err = AXUIElementSetAttributeValue(window.axElement, kAXPositionAttribute, val);
    CFRelease(val);
    if (err != kAXErrorSuccess) {
        _errorCount++;
        return NO;
    }
    return YES;
}

- (BOOL)setSize:(CGSize)size forWindow:(PDManagedWindow *)window toggleEnhancedUI:(BOOL)toggleEnhancedUI {
    _sizeWrites++;
    if (!window.axElement) return NO;

    AXUIElementRef appRef = NULL;
    BOOL needRestoreEnhancedUI = NO;

    if (toggleEnhancedUI) {
        NSNumber *pidKey = @(window.pid);
        os_unfair_lock_lock(&_lock);
        NSNumber *cached = _pidEnhancedUI[pidKey];
        os_unfair_lock_unlock(&_lock);

        if (cached == nil || cached.boolValue) {
            appRef = AXUIElementCreateApplication(window.pid);
            if (appRef) {
                AXUIElementSetMessagingTimeout(appRef, self.messagingTimeoutSeconds);
                if (cached == nil) {
                    CFBooleanRef enh = NULL;
                    _enhancedUICalls++;
                    BOOL hasEnh = NO;
                    if (AXUIElementCopyAttributeValue(appRef, CFSTR("AXEnhancedUserInterface"), (CFTypeRef *)&enh) == kAXErrorSuccess && enh) {
                        hasEnh = CFBooleanGetValue(enh);
                        CFRelease(enh);
                    }
                    os_unfair_lock_lock(&_lock);
                    _pidEnhancedUI[pidKey] = @(hasEnh);
                    os_unfair_lock_unlock(&_lock);
                    needRestoreEnhancedUI = hasEnh;
                } else {
                    needRestoreEnhancedUI = YES;
                }
                if (needRestoreEnhancedUI) {
                    _enhancedUICalls++;
                    AXUIElementSetAttributeValue(appRef, CFSTR("AXEnhancedUserInterface"), kCFBooleanFalse);
                }
            }
        }
    }

    AXValueRef val = AXValueCreate(kAXValueCGSizeType, &size);
    AXError err = kAXErrorFailure;
    if (val) {
        err = AXUIElementSetAttributeValue(window.axElement, kAXSizeAttribute, val);
        CFRelease(val);
    }

    if (needRestoreEnhancedUI && appRef) {
        _enhancedUICalls++;
        AXUIElementSetAttributeValue(appRef, CFSTR("AXEnhancedUserInterface"), kCFBooleanTrue);
    }
    if (appRef) CFRelease(appRef);

    if (err != kAXErrorSuccess) {
        _errorCount++;
        return NO;
    }
    return YES;
}

- (BOOL)focusWindow:(PDManagedWindow *)window activateApp:(BOOL)activateApp {
    if (!window.axElement) return NO;
    AXUIElementSetAttributeValue(window.axElement, kAXMainAttribute, kCFBooleanTrue);
    AXUIElementPerformAction(window.axElement, kAXRaiseAction);
    if (activateApp) {

        if (!pd_bringSingleWindowForward(window.pid, window.windowID, YES)) {
            NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:window.pid];
            if (app && !app.isActive) {
                if (@available(macOS 14.0, *)) {
                    [app activateWithOptions:0];
                } else {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
                    [app activateWithOptions:NSApplicationActivateIgnoringOtherApps];
#pragma clang diagnostic pop
                }
            }
        }
    }
    return YES;
}

- (BOOL)raiseWindow:(PDManagedWindow *)window {
    if (!window.axElement) return NO;
    return AXUIElementPerformAction(window.axElement, kAXRaiseAction) == kAXErrorSuccess;
}

- (CGRect)readFrameForWindow:(PDManagedWindow *)window valid:(BOOL *)outValid {
    if (outValid) *outValid = NO;
    if (!window.axElement) return CGRectZero;

    _readCalls += 2;
    CGPoint pt = CGPointZero;
    CGSize sz = CGSizeZero;
    CFTypeRef posRef = NULL;
    CFTypeRef szRef = NULL;
    BOOL okPos = NO, okSz = NO;

    if (AXUIElementCopyAttributeValue(window.axElement, kAXPositionAttribute, &posRef) == kAXErrorSuccess && posRef) {
        okPos = AXValueGetValue(posRef, kAXValueCGPointType, &pt);
        CFRelease(posRef);
    }
    if (AXUIElementCopyAttributeValue(window.axElement, kAXSizeAttribute, &szRef) == kAXErrorSuccess && szRef) {
        okSz = AXValueGetValue(szRef, kAXValueCGSizeType, &sz);
        CFRelease(szRef);
    }
    if (okPos && okSz) {
        if (outValid) *outValid = YES;
        return CGRectMake(pt.x, pt.y, sz.width, sz.height);
    }
    return window.cachedFrame;
}

@end
