#import "PDWindowWatcher.h"
#import "PDSkyLight.h"
#import <os/log.h>

extern AXError _AXUIElementGetWindow(AXUIElementRef element, CGWindowID *outWindowID) __attribute__((weak_import));

static CGWindowID pd_getWindowID(AXUIElementRef elem) {
    if (!elem || !_AXUIElementGetWindow) return kCGNullWindowID;
    CGWindowID wid = kCGNullWindowID;
    if (_AXUIElementGetWindow(elem, &wid) == kAXErrorSuccess) {
        return wid;
    }
    return kCGNullWindowID;
}

static NSString * _Nullable pd_copyStringAttr(AXUIElementRef elem, CFStringRef attr) {
    CFTypeRef val = NULL;
    if (AXUIElementCopyAttributeValue(elem, attr, &val) == kAXErrorSuccess && val) {
        if (CFGetTypeID(val) == CFStringGetTypeID()) {
            return (__bridge_transfer NSString *)val;
        }
        CFRelease(val);
    }
    return nil;
}

static BOOL pd_copyBoolAttr(AXUIElementRef elem, CFStringRef attr, BOOL fallback) {
    CFTypeRef val = NULL;
    if (AXUIElementCopyAttributeValue(elem, attr, &val) == kAXErrorSuccess && val) {
        BOOL result = fallback;
        if (CFGetTypeID(val) == CFBooleanGetTypeID()) {
            result = CFBooleanGetValue((CFBooleanRef)val);
        }
        CFRelease(val);
        return result;
    }
    return fallback;
}

@interface PDAppObserverBox : NSObject
@property (nonatomic, assign) pid_t pid;
@property (nonatomic, assign) AXObserverRef observer;
@property (nonatomic, assign) AXUIElementRef appElement;
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *appName;
@end

@implementation PDAppObserverBox
- (void)dealloc {
    if (_observer) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(_observer), kCFRunLoopCommonModes);
        CFRelease(_observer);
        _observer = NULL;
    }
    if (_appElement) {
        CFRelease(_appElement);
        _appElement = NULL;
    }
}
@end

@implementation PDWindowWatcher {
    PDConfig *_config;
    NSMutableDictionary<NSNumber *, PDManagedWindow *> *_windowsByID;
    NSMutableDictionary<NSNumber *, PDAppObserverBox *> *_appObservers;
    NSMutableDictionary<NSNumber *, NSNumber *> *_pidSystemBgCache;
    NSSet<NSString *> *_excludedSet;
    NSSet<NSNumber *> *_lastOnScreenWIDs;
    NSTimer *_reconcileTimer;
    dispatch_block_t _quickReconcileTimer;
    dispatch_queue_t _reconcileQueue;
    BOOL _reconcileInFlight;
    BOOL _isRunning;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _windowsByID = [NSMutableDictionary dictionary];
        _appObservers = [NSMutableDictionary dictionary];
        _pidSystemBgCache = [NSMutableDictionary dictionary];
        _excludedSet = [NSSet set];
        _lastOnScreenWIDs = [NSSet set];

        dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0);
        _reconcileQueue = dispatch_queue_create("dev.ubai.PaperRail.reconcile", attr);
    }
    return self;
}

- (BOOL)isSystemBackgroundPID:(pid_t)pid {
    NSNumber *key = @(pid);
    @synchronized (_pidSystemBgCache) {
        NSNumber *cached = _pidSystemBgCache[key];
        if (cached) return cached.boolValue;
    }
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    BOOL skip = (!app || app.terminated || app.isHidden);
    if (!skip) {
        NSString *bid = app.bundleIdentifier ?: @"";
        skip = ([bid isEqualToString:@"com.apple.dock"] ||
                [bid isEqualToString:@"com.apple.WindowManager"] ||
                [bid isEqualToString:@"com.apple.SystemUIServer"] ||
                [bid isEqualToString:@"com.apple.notificationcenterui"] ||
                [bid isEqualToString:@"com.apple.controlcenter"] ||
                [bid isEqualToString:@"com.apple.loginwindow"]);
    }

    if (app && !app.isHidden) {
        @synchronized (_pidSystemBgCache) {
            _pidSystemBgCache[key] = @(skip);
        }
    }
    return skip;
}

static inline BOOL pd_cfDictGetInt(CFDictionaryRef d, CFStringRef k, int *outVal) {
    CFTypeRef v = CFDictionaryGetValue(d, k);
    return v && CFGetTypeID(v) == CFNumberGetTypeID() && CFNumberGetValue((CFNumberRef)v, kCFNumberIntType, outVal);
}

static inline BOOL pd_cfDictGetDouble(CFDictionaryRef d, CFStringRef k, double *outVal) {
    CFTypeRef v = CFDictionaryGetValue(d, k);
    return v && CFGetTypeID(v) == CFNumberGetTypeID() && CFNumberGetValue((CFNumberRef)v, kCFNumberDoubleType, outVal);
}

- (void)dealloc {
    [self stop];
}

- (BOOL)isRunning {
    return _isRunning;
}

- (NSDictionary<NSNumber *, NSNumber *> *)queryOnScreenLayer0Windows {
    @autoreleasepool {
        NSMutableDictionary<NSNumber *, NSNumber *> *result = [NSMutableDictionary dictionaryWithCapacity:24];
        CFArrayRef list = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
                                                     kCGNullWindowID);
        if (!list) return result;

        pid_t myPID = getpid();
        CFIndex count = CFArrayGetCount(list);
        for (CFIndex i = 0; i < count; i++) {
            CFDictionaryRef d = (CFDictionaryRef)CFArrayGetValueAtIndex(list, i);
            int layer = -1;
            if (!pd_cfDictGetInt(d, kCGWindowLayer, &layer) || layer != 0) continue;
            double alpha = 0.0;
            if (!pd_cfDictGetDouble(d, kCGWindowAlpha, &alpha) || alpha <= 0.01) continue;
            int ownerPID = 0;
            if (!pd_cfDictGetInt(d, kCGWindowOwnerPID, &ownerPID) || ownerPID <= 0 || ownerPID == myPID) continue;

            CFDictionaryRef bDict = (CFDictionaryRef)CFDictionaryGetValue(d, kCGWindowBounds);
            CGRect bounds = CGRectZero;
            if (!bDict || !CGRectMakeWithDictionaryRepresentation(bDict, &bounds)) continue;
            if (bounds.size.width < 120.0 || bounds.size.height < 80.0) continue;

            int wid = 0;
            if (pd_cfDictGetInt(d, kCGWindowNumber, &wid) && wid > 0) {
                result[@((uint32_t)wid)] = @(ownerPID);
            }
        }
        CFRelease(list);
        return result;
    }
}

- (void)rebuildExcludedSet {

    NSMutableSet<NSString *> *set = [NSMutableSet setWithObjects:
        @"dev.ubai.PaperRail",
        @"com.apple.Spotlight",
        @"com.apple.notificationcenterui",
        @"com.apple.dock",
        @"com.apple.SystemUIServer",
        @"com.apple.controlcenter",
        @"com.apple.WindowManager",
        @"com.apple.loginwindow",
        @"com.apple.SecurityAgent",
        @"SecurityAgent",
        @"com.apple.universalaccessAuthWarn",
        @"universalAccessAuthWarn",
        @"com.apple.CoreServicesUIAgent",
        @"CoreServicesUIAgent",
        @"com.apple.UserNotificationCenter",
        @"UserNotificationCenter",
        @"com.apple.LocalAuthentication.UIAgent",
        @"com.apple.CoreAuthUI",
        @"CoreAuthUI",
        @"com.apple.authorizationhost",
        @"com.apple.AppSSOAgent",
        @"com.apple.KeychainCircleNotification",
        @"com.apple.appkit.xpc.openAndSavePanelService",
        @"Open and Save Panel Service",
        @"com.apple.quicklook.QuickLookUIService",
        @"com.apple.screencaptureui",
        @"com.apple.AutoFill",
        @"AutoFill",
        @"com.apple.SoftwareUpdateNotificationManager",
        @"com.apple.DiskImageMounter",
        @"com.apple.installer",
        nil];
    for (NSString *entry in _config.excludedApps) {
        if (entry.length > 0) {
            [set addObject:entry];
            [set addObject:entry.lowercaseString];
        }
    }
    _excludedSet = [set copy];
}

- (BOOL)isExcludedBundleID:(NSString *)bundleID appName:(NSString *)appName {
    if (bundleID.length > 0 && ([_excludedSet containsObject:bundleID] || [_excludedSet containsObject:bundleID.lowercaseString])) {
        return YES;
    }
    if (appName.length > 0 && ([_excludedSet containsObject:appName] || [_excludedSet containsObject:appName.lowercaseString])) {
        return YES;
    }
    return NO;
}

- (BOOL)isUserExcludedApp:(NSRunningApplication *)app {
    if (!app || app.terminated || app.isHidden) return NO;

    if (app.activationPolicy == NSApplicationActivationPolicyProhibited) return NO;
    if (app.processIdentifier == getpid()) return NO;
    NSString *bid = app.bundleIdentifier ?: @"";
    NSString *name = app.localizedName ?: @"";
    for (NSString *entry in _config.excludedApps) {
        if (entry.length == 0) continue;
        if ([entry isEqualToString:@"dev.ubai.PaperRail"]) continue;
        if ([bid caseInsensitiveCompare:entry] == NSOrderedSame ||
            [name caseInsensitiveCompare:entry] == NSOrderedSame) {
            return YES;
        }
    }
    return NO;
}

- (NSArray<NSDictionary *> *)buriedOverlayTargetsWithFloatingIDs:(NSSet<NSNumber *> *)floatingIDs
                                                tiledWindowIDs:(NSSet<NSNumber *> *)tiledIDs
                                                focusedWindowID:(CGWindowID)focusedWID {
    if (!_isRunning || tiledIDs.count == 0) return @[];
    (void)floatingIDs;

    CFArrayRef list = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
                                                 kCGNullWindowID);
    if (!list) return @[];

    NSMutableArray<NSDictionary *> *buried = [NSMutableArray array];
    NSMutableSet<NSNumber *> *seenPIDs = [NSMutableSet set];
    BOOL seenNonFocusedTiledWindow = NO;
    pid_t myPID = getpid();

    for (NSDictionary *d in (__bridge NSArray *)list) {
        int layer = [d[(__bridge NSString *)kCGWindowLayer] intValue];
        if (layer != 0) continue;
        double alpha = [d[(__bridge NSString *)kCGWindowAlpha] doubleValue];
        if (alpha <= 0.01) continue;
        pid_t pid = [d[(__bridge NSString *)kCGWindowOwnerPID] intValue];
        if (pid <= 0 || pid == myPID) continue;
        NSNumber *widNum = d[(__bridge NSString *)kCGWindowNumber];
        if (!widNum) continue;
        CGWindowID wid = (CGWindowID)widNum.unsignedIntValue;

        CGRect bounds = CGRectZero;
        CFDictionaryRef bDict = (__bridge CFDictionaryRef)d[(__bridge NSString *)kCGWindowBounds];
        if (!bDict || !CGRectMakeWithDictionaryRepresentation(bDict, &bounds)) continue;
        if (bounds.size.width < 80.0 || bounds.size.height < 60.0) continue;

        BOOL isOverlay = ![tiledIDs containsObject:widNum];
        if (isOverlay) {
            if (!seenNonFocusedTiledWindow || [seenPIDs containsObject:@(pid)]) continue;
            if ([self isSystemBackgroundPID:pid]) continue;
            [seenPIDs addObject:@(pid)];
            [buried addObject:@{ @"pid": @(pid), @"wid": widNum }];
        } else if (wid != focusedWID) {
            seenNonFocusedTiledWindow = YES;
        }
    }
    CFRelease(list);
    return buried;
}

- (void)raiseBuriedNonTiledWindowsWithTiledIDs:(NSSet<NSNumber *> *)tiledIDs {
    if (!_isRunning || tiledIDs.count == 0) return;

    NSSet<NSNumber *> *tiledCopy = [tiledIDs copy];
    dispatch_async(_reconcileQueue, ^{
        @autoreleasepool {
        CFArrayRef list = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
                                                     kCGNullWindowID);
        if (!list) return;

        NSMutableDictionary<NSNumber *, NSMutableSet<NSNumber *> *> *buriedByPID = [NSMutableDictionary dictionary];
        NSMutableArray<NSNumber *> *orderedPIDs = [NSMutableArray array];
        BOOL seenTiledWindow = NO;
        pid_t myPID = getpid();

        CFIndex count = CFArrayGetCount(list);
        for (CFIndex i = 0; i < count; i++) {
            CFDictionaryRef d = (CFDictionaryRef)CFArrayGetValueAtIndex(list, i);
            int layer = -1;
            if (!pd_cfDictGetInt(d, kCGWindowLayer, &layer) || layer != 0) continue;
            double alpha = 0.0;
            if (!pd_cfDictGetDouble(d, kCGWindowAlpha, &alpha) || alpha <= 0.01) continue;
            int pid = 0;
            if (!pd_cfDictGetInt(d, kCGWindowOwnerPID, &pid) || pid <= 0 || pid == myPID) continue;
            int wid = 0;
            if (!pd_cfDictGetInt(d, kCGWindowNumber, &wid) || wid <= 0) continue;
            NSNumber *widNum = @((uint32_t)wid);

            if ([tiledCopy containsObject:widNum]) {
                seenTiledWindow = YES;
            } else if (seenTiledWindow) {
                CFDictionaryRef bDict = (CFDictionaryRef)CFDictionaryGetValue(d, kCGWindowBounds);
                CGRect bounds = CGRectZero;
                if (!bDict || !CGRectMakeWithDictionaryRepresentation(bDict, &bounds)) continue;
                if (bounds.size.width < 80.0 || bounds.size.height < 50.0) continue;

                if ([self isSystemBackgroundPID:pid]) continue;
                NSMutableSet<NSNumber *> *wids = buriedByPID[@(pid)];
                if (!wids) {
                    wids = [NSMutableSet set];
                    buriedByPID[@(pid)] = wids;
                    [orderedPIDs addObject:@(pid)];
                }
                [wids addObject:widNum];
            }
        }
        CFRelease(list);

        if (orderedPIDs.count == 0) return;

        for (NSInteger pIdx = (NSInteger)orderedPIDs.count - 1; pIdx >= 0; pIdx--) {
            NSNumber *pidNum = orderedPIDs[pIdx];
            pid_t pid = (pid_t)pidNum.intValue;
            NSSet<NSNumber *> *targetWIDs = buriedByPID[pidNum];

            AXUIElementRef appElem = AXUIElementCreateApplication(pid);
            if (!appElem) continue;
            AXUIElementSetMessagingTimeout(appElem, 0.12f);

            BOOL raisedAny = NO;
            CFArrayRef winsRef = NULL;
            if (AXUIElementCopyAttributeValues(appElem, kAXWindowsAttribute, 0, 32, &winsRef) == kAXErrorSuccess && winsRef) {
                CFIndex wcount = CFArrayGetCount(winsRef);
                for (CFIndex i = wcount - 1; i >= 0; i--) {
                    AXUIElementRef wElem = (AXUIElementRef)CFArrayGetValueAtIndex(winsRef, i);
                    CGWindowID wID = pd_getWindowID(wElem);
                    if (wID != kCGNullWindowID && [targetWIDs containsObject:@(wID)]) {
                        AXUIElementPerformAction(wElem, kAXRaiseAction);
                        raisedAny = YES;
                    }
                }
                CFRelease(winsRef);
            }

            if (!raisedAny) {
                CFTypeRef fw = NULL;
                if (AXUIElementCopyAttributeValue(appElem, kAXFocusedWindowAttribute, &fw) == kAXErrorSuccess && fw) {
                    CGWindowID wID = pd_getWindowID((AXUIElementRef)fw);
                    if (wID != kCGNullWindowID && [targetWIDs containsObject:@(wID)]) {
                        AXUIElementPerformAction((AXUIElementRef)fw, kAXRaiseAction);
                    }
                    CFRelease(fw);
                }
            }
            CFRelease(appElem);
        }
        }
    });
}

- (void)updateConfig:(PDConfig *)config {
    _config = [config copy];
    [self rebuildExcludedSet];
}

- (void)startWithConfig:(PDConfig *)config {
    if (_isRunning) {
        [self updateConfig:config];
        return;
    }
    _config = [config copy];
    [self rebuildExcludedSet];
    _isRunning = YES;

    NSNotificationCenter *wsNC = [[NSWorkspace sharedWorkspace] notificationCenter];
    [wsNC addObserver:self selector:@selector(onAppLaunched:) name:NSWorkspaceDidLaunchApplicationNotification object:nil];
    [wsNC addObserver:self selector:@selector(onAppTerminated:) name:NSWorkspaceDidTerminateApplicationNotification object:nil];
    [wsNC addObserver:self selector:@selector(onAppActivated:) name:NSWorkspaceDidActivateApplicationNotification object:nil];
    [wsNC addObserver:self selector:@selector(onAppHidden:) name:NSWorkspaceDidHideApplicationNotification object:nil];
    [wsNC addObserver:self selector:@selector(onAppUnhidden:) name:NSWorkspaceDidUnhideApplicationNotification object:nil];
    [wsNC addObserver:self selector:@selector(onActiveSpaceChanged:) name:NSWorkspaceActiveSpaceDidChangeNotification object:nil];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onScreensChanged:)
                                                 name:NSApplicationDidChangeScreenParametersNotification
                                               object:nil];

    [self scanAllWindows];

    __weak typeof(self) weakSelf = self;
    _reconcileTimer = [NSTimer scheduledTimerWithTimeInterval:5.0 repeats:YES block:^(NSTimer * _Nonnull t) {
        (void)t;
        [weakSelf reconcileWithWindowServerAsync];
    }];
    _reconcileTimer.tolerance = 2.0;
}

- (void)scheduleQuickReconcile {
    if (!_isRunning) return;
    if (_quickReconcileTimer) {
        dispatch_block_cancel(_quickReconcileTimer);
        _quickReconcileTimer = nil;
    }
    __weak typeof(self) weakSelf = self;
    dispatch_block_t block = dispatch_block_create(0, ^{
        PDWindowWatcher *strong = weakSelf;
        if (!strong || !strong->_isRunning) return;
        strong->_quickReconcileTimer = nil;
        if (strong->_reconcileInFlight || (strong.shouldDeferReconcile && strong.shouldDeferReconcile())) {
            [strong scheduleQuickReconcile];
            return;
        }
        [strong reconcileWithWindowServerAsync];
    });
    _quickReconcileTimer = block;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(700 * NSEC_PER_MSEC)), dispatch_get_main_queue(), block);
}

- (void)stop {
    if (!_isRunning) return;
    _isRunning = NO;

    [_reconcileTimer invalidate];
    _reconcileTimer = nil;
    if (_quickReconcileTimer) {
        dispatch_block_cancel(_quickReconcileTimer);
        _quickReconcileTimer = nil;
    }

    [[[NSWorkspace sharedWorkspace] notificationCenter] removeObserver:self];
    [[NSNotificationCenter defaultCenter] removeObserver:self];

    [_appObservers removeAllObjects];
    [_windowsByID removeAllObjects];
    @synchronized (_pidSystemBgCache) {
        [_pidSystemBgCache removeAllObjects];
    }
    _lastOnScreenWIDs = [NSSet set];
}

- (void)reconcileWithWindowServerAsync {
    if (!_isRunning || _reconcileInFlight || !AXIsProcessTrusted()) return;
    if (self.shouldDeferReconcile && self.shouldDeferReconcile()) return;

    _reconcileInFlight = YES;
    NSSet<NSNumber *> *prevWIDs = _lastOnScreenWIDs;
    __weak typeof(self) weakSelf = self;

    dispatch_async(_reconcileQueue, ^{
        PDWindowWatcher *strong = weakSelf;
        if (!strong) return;
        NSDictionary<NSNumber *, NSNumber *> *onScreenMap = [strong queryOnScreenLayer0Windows];
        NSSet<NSNumber *> *currentWIDs = [NSSet setWithArray:onScreenMap.allKeys];

        if ([currentWIDs isEqualToSet:prevWIDs]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                strong->_reconcileInFlight = NO;
            });
            return;
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            strong->_reconcileInFlight = NO;
            if (!strong->_isRunning) return;
            [strong applyOnScreenMap:onScreenMap currentWIDs:currentWIDs];
        });
    });
}

- (void)reconcileWithWindowServer {
    if (!_isRunning || !AXIsProcessTrusted()) return;
    NSDictionary<NSNumber *, NSNumber *> *onScreenMap = [self queryOnScreenLayer0Windows];
    NSSet<NSNumber *> *currentWIDs = [NSSet setWithArray:onScreenMap.allKeys];
    if ([currentWIDs isEqualToSet:_lastOnScreenWIDs]) return;
    [self applyOnScreenMap:onScreenMap currentWIDs:currentWIDs];
}

- (void)applyOnScreenMap:(NSDictionary<NSNumber *, NSNumber *> *)onScreenMap currentWIDs:(NSSet<NSNumber *> *)currentWIDs {
    _lastOnScreenWIDs = currentWIDs;

    uint64_t activeSID = [[PDSkyLight shared] activeSpaceID];
    NSArray<NSNumber *> *trackedKeys = [_windowsByID.allKeys copy];
    for (NSNumber *widNum in trackedKeys) {
        if ([currentWIDs containsObject:widNum]) continue;
        NSArray<NSNumber *> *spaces = [[PDSkyLight shared] spaceIDsForWindowID:(CGWindowID)widNum.unsignedIntValue];
        BOOL onActiveSpace = (spaces.count == 0) || [spaces containsObject:@(activeSID)];
        if (onActiveSpace && ![self untrackWindowIfFullScreen:_windowsByID[widNum]]) {
            [_windowsByID removeObjectForKey:widNum];
            [self.delegate watcherDidDestroyWindowID:(CGWindowID)widNum.unsignedIntValue];
        }
    }

    NSMutableSet<NSNumber *> *pidsToScan = [NSMutableSet set];
    for (NSNumber *widNum in onScreenMap) {
        if (_windowsByID[widNum] == nil) {
            [pidsToScan addObject:onScreenMap[widNum]];
        }
    }
    for (NSNumber *pidNum in pidsToScan) {
        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:(pid_t)pidNum.intValue];
        if (app) {
            [self scanWindowsForApp:app onScreenWIDs:currentWIDs notifyExisting:NO];
        }
    }
}

static void pd_ax_callback(AXObserverRef observer, AXUIElementRef element, CFStringRef notification, void *refcon) {
    (void)observer;
    PDWindowWatcher *watcher = (__bridge PDWindowWatcher *)refcon;
    if (!watcher || !watcher.isRunning) return;
    [watcher handleAXNotification:(__bridge NSString *)notification forElement:element];
}

- (BOOL)attachObserverForApp:(NSRunningApplication *)app {
    if (!app || app.terminated) return NO;
    if (app.activationPolicy != NSApplicationActivationPolicyRegular) return NO;
    pid_t pid = app.processIdentifier;
    if (pid <= 0 || pid == getpid()) return NO;
    if (_appObservers[@(pid)] != nil) return YES;

    NSString *bid = app.bundleIdentifier ?: @"";
    NSString *name = app.localizedName ?: @"";
    if ([self isExcludedBundleID:bid appName:name]) return NO;

    AXObserverRef observer = NULL;
    if (AXObserverCreate(pid, pd_ax_callback, &observer) != kAXErrorSuccess || !observer) {
        return NO;
    }

    AXUIElementRef appElem = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(appElem, 0.25f);

    NSArray<NSString *> *notifications = @[
        (__bridge NSString *)kAXWindowCreatedNotification,
        (__bridge NSString *)kAXFocusedWindowChangedNotification,
        (__bridge NSString *)kAXMainWindowChangedNotification,
        (__bridge NSString *)kAXWindowMovedNotification,
        (__bridge NSString *)kAXWindowResizedNotification,
        (__bridge NSString *)kAXWindowMiniaturizedNotification,
        (__bridge NSString *)kAXWindowDeminiaturizedNotification,
    ];

    for (NSString *notif in notifications) {
        AXObserverAddNotification(observer, appElem, (__bridge CFStringRef)notif, (__bridge void *)self);
    }

    CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), kCFRunLoopCommonModes);

    PDAppObserverBox *box = [[PDAppObserverBox alloc] init];
    box.pid = pid;
    box.observer = observer;
    box.appElement = appElem;
    box.bundleID = bid;
    box.appName = name;
    _appObservers[@(pid)] = box;
    return YES;
}

- (BOOL)isManageableWindowElement:(AXUIElementRef)winElem
                         windowID:(CGWindowID)wid
                     onScreenWIDs:(nullable NSSet<NSNumber *> *)onScreenWIDs
                         bundleID:(NSString *)bid
                         outFrame:(CGRect *)outFrame {
    if (!winElem || wid == kCGNullWindowID) return NO;

    if (onScreenWIDs != nil && ![onScreenWIDs containsObject:@(wid)]) {
        return NO;
    }

    AXUIElementSetMessagingTimeout(winElem, 0.25f);

    NSString *role = pd_copyStringAttr(winElem, kAXRoleAttribute);
    if (![role isEqualToString:(__bridge NSString *)kAXWindowRole]) return NO;

    NSString *subrole = pd_copyStringAttr(winElem, kAXSubroleAttribute);
    if (![subrole isEqualToString:(__bridge NSString *)kAXStandardWindowSubrole]) return NO;

    if (pd_copyBoolAttr(winElem, kAXMinimizedAttribute, NO)) return NO;
    if (pd_copyBoolAttr(winElem, CFSTR("AXFullScreen"), NO)) return NO;

    if (pd_copyBoolAttr(winElem, kAXModalAttribute, NO)) return NO;

    Boolean sizeSettable = false;
    if (AXUIElementIsAttributeSettable(winElem, kAXSizeAttribute, &sizeSettable) == kAXErrorSuccess && !sizeSettable) {
        return NO;
    }

    AXUIElementRef zoomBtn = NULL;
    if (AXUIElementCopyAttributeValue(winElem, kAXZoomButtonAttribute, (CFTypeRef *)&zoomBtn) != kAXErrorSuccess || !zoomBtn) {
        return NO;
    }
    BOOL zoomEnabled = pd_copyBoolAttr(zoomBtn, kAXEnabledAttribute, NO);
    CFRelease(zoomBtn);
    if (!zoomEnabled) return NO;

    CGPoint pt = CGPointZero;
    CGSize sz = CGSizeZero;
    CFTypeRef posRef = NULL, szRef = NULL;
    BOOL okPos = (AXUIElementCopyAttributeValue(winElem, kAXPositionAttribute, &posRef) == kAXErrorSuccess && posRef);
    if (okPos) { okPos = AXValueGetValue(posRef, kAXValueCGPointType, &pt); CFRelease(posRef); }
    BOOL okSz = (AXUIElementCopyAttributeValue(winElem, kAXSizeAttribute, &szRef) == kAXErrorSuccess && szRef);
    if (okSz) { okSz = AXValueGetValue(szRef, kAXValueCGSizeType, &sz); CFRelease(szRef); }

    if (!okPos || !okSz) return NO;
    if (sz.width < 120.0 || sz.height < 80.0) return NO;
    (void)bid;

    if (outFrame) *outFrame = CGRectMake(pt.x, pt.y, sz.width, sz.height);
    return YES;
}

- (BOOL)untrackWindowIfFullScreen:(nullable PDManagedWindow *)window {
    if (!window.axElement || !pd_copyBoolAttr(window.axElement, CFSTR("AXFullScreen"), NO)) return NO;
    [_windowsByID removeObjectForKey:@(window.windowID)];
    [self.delegate watcherDidEnterFullScreenWithWindowID:window.windowID];
    return YES;
}

- (nullable PDManagedWindow *)registerWindowElement:(AXUIElementRef)winElem
                                             forApp:(NSRunningApplication *)app
                                       onScreenWIDs:(nullable NSSet<NSNumber *> *)onScreenWIDs
                                              isNew:(nullable BOOL *)outIsNew {
    if (outIsNew) *outIsNew = NO;
    if (!winElem || !app) return nil;
    NSString *bid = app.bundleIdentifier ?: @"";
    NSString *name = app.localizedName ?: @"";
    if ([self isExcludedBundleID:bid appName:name]) return nil;

    CGWindowID wid = pd_getWindowID(winElem);
    if (wid == kCGNullWindowID) return nil;

    PDManagedWindow *existing = _windowsByID[@(wid)];
    if (existing) return [self untrackWindowIfFullScreen:existing] ? nil : existing;

    NSSet<NSNumber *> *visibleSet = onScreenWIDs;
    if (!visibleSet) {
        visibleSet = [NSSet setWithArray:[self queryOnScreenLayer0Windows].allKeys];
    }

    CGRect frame = CGRectZero;
    if (![self isManageableWindowElement:winElem windowID:wid onScreenWIDs:visibleSet bundleID:bid outFrame:&frame]) {
        return nil;
    }

    PDManagedWindow *win = [[PDManagedWindow alloc] initWithWindowID:wid pid:app.processIdentifier axElement:winElem];
    win.bundleID = bid;
    win.appName = name;
    win.cachedFrame = frame;
    _windowsByID[@(wid)] = win;

    PDAppObserverBox *box = _appObservers[@(app.processIdentifier)];
    if (box && box.observer) {
        AXObserverAddNotification(box.observer, winElem, kAXUIElementDestroyedNotification, (__bridge void *)self);
        AXObserverAddNotification(box.observer, winElem, kAXWindowMiniaturizedNotification, (__bridge void *)self);
        AXObserverAddNotification(box.observer, winElem, kAXWindowDeminiaturizedNotification, (__bridge void *)self);
    }

    if (outIsNew) *outIsNew = YES;
    return win;
}

- (void)scanWindowsForApp:(NSRunningApplication *)app
             onScreenWIDs:(nullable NSSet<NSNumber *> *)onScreenWIDs
           notifyExisting:(BOOL)notifyExisting {
    if (!app || app.terminated || app.isHidden) return;
    if (app.activationPolicy != NSApplicationActivationPolicyRegular) return;
    if (app.processIdentifier == getpid()) return;

    NSString *bid = app.bundleIdentifier ?: @"";
    NSString *name = app.localizedName ?: @"";
    if ([self isExcludedBundleID:bid appName:name]) return;

    [self attachObserverForApp:app];

    NSSet<NSNumber *> *visibleSet = onScreenWIDs ?: [NSSet setWithArray:[self queryOnScreenLayer0Windows].allKeys];

    AXUIElementRef appElem = AXUIElementCreateApplication(app.processIdentifier);
    if (!appElem) return;
    AXUIElementSetMessagingTimeout(appElem, 0.25f);

    CFArrayRef winsRef = NULL;
    if (AXUIElementCopyAttributeValues(appElem, kAXWindowsAttribute, 0, 64, &winsRef) == kAXErrorSuccess && winsRef) {
        CFIndex count = CFArrayGetCount(winsRef);
        for (CFIndex i = 0; i < count; i++) {
            AXUIElementRef wElem = (AXUIElementRef)CFArrayGetValueAtIndex(winsRef, i);
            BOOL isNew = NO;
            PDManagedWindow *win = [self registerWindowElement:wElem forApp:app onScreenWIDs:visibleSet isNew:&isNew];
            if (win && (isNew || notifyExisting)) {
                NSArray<NSNumber *> *spaces = [[PDSkyLight shared] spaceIDsForWindowID:win.windowID];
                uint64_t sid = spaces.count > 0 ? spaces[0].unsignedLongLongValue : [[PDSkyLight shared] activeSpaceID];
                [self.delegate watcherDidDiscoverWindow:win onSpaceID:sid];
            }
        }
        CFRelease(winsRef);
    }
    CFRelease(appElem);
}

- (void)scanAllWindows {
    if (!AXIsProcessTrusted()) {
        os_log(OS_LOG_DEFAULT, "PaperRail: Accessibility permission not granted yet; skipping window scan");
        return;
    }

    NSDictionary<NSNumber *, NSNumber *> *onScreenMap = [self queryOnScreenLayer0Windows];
    NSSet<NSNumber *> *visibleSet = [NSSet setWithArray:onScreenMap.allKeys];
    _lastOnScreenWIDs = visibleSet;

    NSArray<NSRunningApplication *> *apps = [[NSWorkspace sharedWorkspace] runningApplications];
    for (NSRunningApplication *app in apps) {
        if (app.activationPolicy != NSApplicationActivationPolicyRegular) continue;
        if (app.isHidden || app.processIdentifier == getpid()) continue;
        NSString *bid = app.bundleIdentifier ?: @"";
        NSString *name = app.localizedName ?: @"";
        if ([self isExcludedBundleID:bid appName:name]) continue;

        [self scanWindowsForApp:app onScreenWIDs:visibleSet notifyExisting:YES];
    }

    uint64_t activeSID = [[PDSkyLight shared] activeSpaceID];
    NSArray<NSNumber *> *tracked = [_windowsByID.allKeys copy];
    for (NSNumber *widNum in tracked) {
        if ([visibleSet containsObject:widNum]) continue;
        NSArray<NSNumber *> *spaces = [[PDSkyLight shared] spaceIDsForWindowID:(CGWindowID)widNum.unsignedIntValue];
        BOOL onActiveSpace = (spaces.count == 0) || [spaces containsObject:@(activeSID)];
        if (onActiveSpace && ![self untrackWindowIfFullScreen:_windowsByID[widNum]]) {
            [_windowsByID removeObjectForKey:widNum];
            [self.delegate watcherDidDestroyWindowID:(CGWindowID)widNum.unsignedIntValue];
        }
    }
}

- (void)attemptRegisterCreatedElement:(AXUIElementRef)element pid:(pid_t)pid attempt:(int)attempt {
    if (!_isRunning || !element) return;
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (!app || app.terminated) return;

    BOOL isNew = NO;
    PDManagedWindow *win = [self registerWindowElement:element forApp:app onScreenWIDs:nil isNew:&isNew];
    if (win) {
        NSArray<NSNumber *> *spaces = [[PDSkyLight shared] spaceIDsForWindowID:win.windowID];
        uint64_t sid = spaces.count > 0 ? spaces[0].unsignedLongLongValue : [[PDSkyLight shared] activeSpaceID];
        [self.delegate watcherDidDiscoverWindow:win onSpaceID:sid];
        return;
    }

    static const double delays[3] = { 0.08, 0.25, 0.60 };
    if (attempt < 3) {
        CFRetain(element);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delays[attempt] * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self attemptRegisterCreatedElement:element pid:pid attempt:(attempt + 1)];
            CFRelease(element);
        });
    } else {
        [self reconcileWithWindowServer];
    }
}

- (void)handleAXNotification:(NSString *)notif forElement:(AXUIElementRef)element {
    if (!element) return;

    pid_t pid = 0;
    AXUIElementGetPid(element, &pid);
    if (pid == getpid()) return;

    if ([notif isEqualToString:(__bridge NSString *)kAXUIElementDestroyedNotification]) {
        CGWindowID wid = pd_getWindowID(element);
        if (wid != kCGNullWindowID && _windowsByID[@(wid)]) {
            [_windowsByID removeObjectForKey:@(wid)];
            [self.delegate watcherDidDestroyWindowID:wid];
        } else {

            [self reconcileWithWindowServer];
            [self scheduleQuickReconcile];
        }
        return;
    }

    if ([notif isEqualToString:(__bridge NSString *)kAXWindowMiniaturizedNotification]) {
        CGWindowID wid = pd_getWindowID(element);
        if (wid != kCGNullWindowID && _windowsByID[@(wid)]) {
            [_windowsByID removeObjectForKey:@(wid)];
            [self.delegate watcherDidDestroyWindowID:wid];
        } else {
            [self scheduleQuickReconcile];
        }
        return;
    }

    if ([notif isEqualToString:(__bridge NSString *)kAXWindowCreatedNotification] ||
        [notif isEqualToString:(__bridge NSString *)kAXWindowDeminiaturizedNotification]) {
        [self attemptRegisterCreatedElement:element pid:pid attempt:0];
        return;
    }

    if ([notif isEqualToString:(__bridge NSString *)kAXFocusedWindowChangedNotification] ||
        [notif isEqualToString:(__bridge NSString *)kAXMainWindowChangedNotification]) {
        AXUIElementRef winElem = element;
        BOOL releaseWin = NO;
        NSString *role = pd_copyStringAttr(element, kAXRoleAttribute);
        if ([role isEqualToString:(__bridge NSString *)kAXApplicationRole]) {
            CFTypeRef fw = NULL;
            if (AXUIElementCopyAttributeValue(element, kAXFocusedWindowAttribute, &fw) == kAXErrorSuccess && fw) {
                winElem = (AXUIElementRef)fw;
                releaseWin = YES;
            } else {
                return;
            }
        }
        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        BOOL isNew = NO;
        PDManagedWindow *win = [self registerWindowElement:winElem forApp:app onScreenWIDs:nil isNew:&isNew];
        if (!win && app) {
            [self attemptRegisterCreatedElement:winElem pid:pid attempt:0];
        }
        if (releaseWin) CFRelease(winElem);
        if (win) {
            NSArray<NSNumber *> *spaces = [[PDSkyLight shared] spaceIDsForWindowID:win.windowID];
            uint64_t sid = spaces.count > 0 ? spaces[0].unsignedLongLongValue : [[PDSkyLight shared] activeSpaceID];
            if (isNew) {
                [self.delegate watcherDidDiscoverWindow:win onSpaceID:sid];
            } else {
                [self.delegate watcherDidFocusWindow:win onSpaceID:sid];
            }
        }
        return;
    }

    if ([notif isEqualToString:(__bridge NSString *)kAXWindowMovedNotification] ||
        [notif isEqualToString:(__bridge NSString *)kAXWindowResizedNotification]) {
        CGWindowID wid = pd_getWindowID(element);
        PDManagedWindow *win = (wid != kCGNullWindowID) ? _windowsByID[@(wid)] : nil;
        if (!win) {
            NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
            BOOL isNew = NO;
            PDManagedWindow *discovered = [self registerWindowElement:element forApp:app onScreenWIDs:nil isNew:&isNew];
            if (discovered && isNew) {
                NSArray<NSNumber *> *spaces = [[PDSkyLight shared] spaceIDsForWindowID:discovered.windowID];
                uint64_t sid = spaces.count > 0 ? spaces[0].unsignedLongLongValue : [[PDSkyLight shared] activeSpaceID];
                [self.delegate watcherDidDiscoverWindow:discovered onSpaceID:sid];
            }
            return;
        }

        BOOL resized = [notif isEqualToString:(__bridge NSString *)kAXWindowResizedNotification];
        if (!resized && CFAbsoluteTimeGetCurrent() - win.lastSelfMoveTimestamp < 0.22) return;
        if ([self untrackWindowIfFullScreen:win]) return;
        if (resized && CFAbsoluteTimeGetCurrent() - win.lastSelfMoveTimestamp < 0.22) return;

        BOOL valid = NO;
        CGRect newFrame = [[PDAXWorker shared] readFrameSync:win valid:&valid];
        if (valid) {
            if (win.hasAppliedFrame &&
                fabs(newFrame.origin.x - win.lastAppliedFrame.origin.x) < 2.0 &&
                fabs(newFrame.origin.y - win.lastAppliedFrame.origin.y) < 2.0 &&
                fabs(newFrame.size.width - win.lastAppliedFrame.size.width) < 2.0 &&
                fabs(newFrame.size.height - win.lastAppliedFrame.size.height) < 2.0) {
                return;
            }
            win.cachedFrame = newFrame;
            win.lastAppliedFrame = newFrame;
            win.hasAppliedFrame = YES;
            [self.delegate watcherDidUserMoveOrResizeWindow:win newFrame:newFrame];
        }
    }
}

- (void)scheduleInitialScanForLaunchedApp:(NSRunningApplication *)app {
    static const double delays[4] = { 0.25, 0.75, 1.60, 3.00 };
    for (int i = 0; i < 4; i++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delays[i] * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (!self->_isRunning || app.terminated) return;
            [self scanWindowsForApp:app onScreenWIDs:nil notifyExisting:NO];
        });
    }
}

- (void)onAppLaunched:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (!app || app.processIdentifier == getpid()) return;
    [self scheduleInitialScanForLaunchedApp:app];
}

- (void)onAppTerminated:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (!app) return;
    pid_t pid = app.processIdentifier;
    [_appObservers removeObjectForKey:@(pid)];
    @synchronized (_pidSystemBgCache) {
        [_pidSystemBgCache removeObjectForKey:@(pid)];
    }

    NSMutableArray<NSNumber *> *dead = [NSMutableArray array];
    for (NSNumber *widKey in _windowsByID) {
        if (_windowsByID[widKey].pid == pid) {
            [dead addObject:widKey];
        }
    }
    for (NSNumber *widKey in dead) {
        [_windowsByID removeObjectForKey:widKey];
        [self.delegate watcherDidDestroyWindowID:(CGWindowID)widKey.unsignedIntValue];
    }
    [[PDAXWorker shared] cleanupForPID:pid];
    [self.delegate watcherDidTerminatePID:pid];
}

- (void)onAppActivated:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (!app || app.processIdentifier == getpid()) return;
    pid_t pid = app.processIdentifier;

    BOOL hadObserver = (_appObservers[@(pid)] != nil);
    if (!hadObserver) {
        [self scanWindowsForApp:app onScreenWIDs:nil notifyExisting:NO];
    }

    AXUIElementRef appElem = AXUIElementCreateApplication(pid);
    if (!appElem) return;
    AXUIElementSetMessagingTimeout(appElem, 0.25f);
    CFTypeRef fw = NULL;
    BOOL foundExisting = NO;
    if (AXUIElementCopyAttributeValue(appElem, kAXFocusedWindowAttribute, &fw) == kAXErrorSuccess && fw) {
        CGWindowID wid = pd_getWindowID((AXUIElementRef)fw);
        PDManagedWindow *existing = (wid != kCGNullWindowID) ? _windowsByID[@(wid)] : nil;
        foundExisting = (existing != nil);
        BOOL isNew = NO;
        PDManagedWindow *win = [self registerWindowElement:(AXUIElementRef)fw forApp:app onScreenWIDs:nil isNew:&isNew];
        CFRelease(fw);
        if (win) {
            NSArray<NSNumber *> *spaces = [[PDSkyLight shared] spaceIDsForWindowID:win.windowID];
            uint64_t sid = spaces.count > 0 ? spaces[0].unsignedLongLongValue : [[PDSkyLight shared] activeSpaceID];
            if (isNew) {
                [self.delegate watcherDidDiscoverWindow:win onSpaceID:sid];
            } else {
                [self.delegate watcherDidFocusWindow:win onSpaceID:sid];
            }
        }
    }
    CFRelease(appElem);
    if (!hadObserver || !foundExisting) {
        [self scheduleQuickReconcile];
    }
}

- (void)onAppHidden:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (!app) return;
    pid_t pid = app.processIdentifier;
    NSMutableArray<NSNumber *> *hidden = [NSMutableArray array];
    for (NSNumber *widKey in _windowsByID) {
        if (_windowsByID[widKey].pid == pid) [hidden addObject:widKey];
    }
    for (NSNumber *widKey in hidden) {
        [_windowsByID removeObjectForKey:widKey];
        [self.delegate watcherDidDestroyWindowID:(CGWindowID)widKey.unsignedIntValue];
    }
}

- (void)onAppUnhidden:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (!app) return;
    [self scanWindowsForApp:app onScreenWIDs:nil notifyExisting:NO];
    [self scheduleQuickReconcile];
}

- (void)onActiveSpaceChanged:(NSNotification *)note {
    (void)note;
    [[PDSkyLight shared] invalidateCache];
    uint64_t sid = [[PDSkyLight shared] activeSpaceID];
    [self scanAllWindows];
    [self.delegate watcherDidChangeActiveSpace:sid];
}

- (void)onScreensChanged:(NSNotification *)note {
    (void)note;
    [[PDSkyLight shared] invalidateCache];
    [self.delegate watcherDidChangeScreens];
}

- (nullable PDManagedWindow *)windowForID:(CGWindowID)wid {
    return _windowsByID[@(wid)];
}

- (NSArray<PDManagedWindow *> *)allTrackedWindows {
    return [_windowsByID.allValues copy];
}

- (nullable PDManagedWindow *)currentlyFocusedWindow {
    NSRunningApplication *front = [[NSWorkspace sharedWorkspace] frontmostApplication];
    if (!front || front.processIdentifier == getpid()) return nil;
    AXUIElementRef appElem = AXUIElementCreateApplication(front.processIdentifier);
    if (!appElem) return nil;
    AXUIElementSetMessagingTimeout(appElem, 0.25f);
    CFTypeRef fw = NULL;
    PDManagedWindow *result = nil;
    if (AXUIElementCopyAttributeValue(appElem, kAXFocusedWindowAttribute, &fw) == kAXErrorSuccess && fw) {
        result = [self registerWindowElement:(AXUIElementRef)fw forApp:front onScreenWIDs:nil isNew:nil];
        CFRelease(fw);
    }
    CFRelease(appElem);
    return result;
}

- (BOOL)isPointInDraggableTitleBar:(CGPoint)pt ofWindow:(PDManagedWindow *)window {
    if (!window) return NO;
    CGRect frame = window.cachedFrame;
    if (!CGRectContainsPoint(frame, pt)) return NO;

    double relY = pt.y - frame.origin.y;
    double relX = pt.x - frame.origin.x;

    if (relY < 0.0 || relY > 38.0) return NO;
    if (relX < 78.0) return NO;

    if (window.axElement) {
        AXUIElementRef appElem = AXUIElementCreateApplication(window.pid);
        if (appElem) {
            AXUIElementSetMessagingTimeout(appElem, 0.04f);
            AXUIElementRef hit = NULL;
            if (AXUIElementCopyElementAtPosition(appElem, (float)pt.x, (float)pt.y, &hit) == kAXErrorSuccess && hit) {
                NSString *role = pd_copyStringAttr(hit, kAXRoleAttribute) ?: @"";
                CFRelease(hit);
                CFRelease(appElem);
                if ([role isEqualToString:@"AXButton"] ||
                    [role isEqualToString:@"AXRadioButton"] ||
                    [role isEqualToString:@"AXTabButton"] ||
                    [role isEqualToString:@"AXTextField"] ||
                    [role isEqualToString:@"AXComboBox"] ||
                    [role isEqualToString:@"AXPopUpButton"] ||
                    [role isEqualToString:@"AXMenuButton"] ||
                    [role isEqualToString:@"AXCheckBox"] ||
                    [role isEqualToString:@"AXLink"] ||
                    [role isEqualToString:@"AXWebArea"]) {
                    return NO;
                }
                return YES;
            }
            CFRelease(appElem);
        }
    }
    return YES;
}

@end
