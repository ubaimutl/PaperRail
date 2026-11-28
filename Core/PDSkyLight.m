#import "PDSkyLight.h"
#import <os/log.h>
#import <dlfcn.h>
#import <os/lock.h>
#import <CoreVideo/CoreVideo.h>

typedef int (*SLSMainConnectionID_fn)(void);
typedef CFArrayRef (*SLSCopyManagedDisplaySpaces_fn)(int cid);
typedef uint64_t (*SLSGetActiveSpace_fn)(int cid);
typedef int (*SLSSpaceGetType_fn)(int cid, uint64_t sid);
typedef CFArrayRef (*SLSCopySpacesForWindows_fn)(int cid, int selector, CFArrayRef window_list);
typedef void (*SLSMoveWindowsToManagedSpace_fn)(int cid, CFArrayRef window_list, uint64_t sid);
typedef CGError (*SLSSpaceSetCompatID_fn)(int cid, uint64_t sid, int workspace);
typedef CGError (*SLSSetWindowListWorkspace_fn)(int cid, uint32_t *window_list, int window_count, int workspace);

@implementation PDDisplayInfo
@end

@implementation PDSkyLight {
    os_unfair_lock _lock;
    void *_handle;
    int _cid;
    SLSMainConnectionID_fn _SLSMainConnectionID;
    SLSCopyManagedDisplaySpaces_fn _SLSCopyManagedDisplaySpaces;
    SLSGetActiveSpace_fn _SLSGetActiveSpace;
    SLSSpaceGetType_fn _SLSSpaceGetType;
    SLSCopySpacesForWindows_fn _SLSCopySpacesForWindows;
    SLSMoveWindowsToManagedSpace_fn _SLSMoveWindowsToManagedSpace;
    SLSSpaceSetCompatID_fn _SLSSpaceSetCompatID;
    SLSSetWindowListWorkspace_fn _SLSSetWindowListWorkspace;

    BOOL _isSonoma145OrNewer;
    NSArray<PDDisplayInfo *> *_cachedDisplays;
    CGFloat _cachedPrimaryScreenHeight;
    NSDictionary<NSNumber *, NSString *> *_cachedSpaceToDisplay;
    NSDictionary<NSString *, NSNumber *> *_cachedActiveSpaceByDisplay;
    NSArray<NSNumber *> *_cachedAllUserSpaces;
    NSDictionary<NSString *, NSArray<NSNumber *> *> *_cachedSpacesByDisplay;
    double _cacheTimestamp;
    uint64_t _cachedActiveSpaceID;
    double _activeSpaceCacheTimestamp;
}

+ (instancetype)shared {
    static PDSkyLight *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[PDSkyLight alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _lock = OS_UNFAIR_LOCK_INIT;
        NSOperatingSystemVersion v = [[NSProcessInfo processInfo] operatingSystemVersion];
        _isSonoma145OrNewer = (v.majorVersion > 14) || (v.majorVersion == 14 && v.minorVersion >= 5);

        _handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
        if (_handle) {
            _SLSMainConnectionID = (SLSMainConnectionID_fn)dlsym(_handle, "SLSMainConnectionID");
            _SLSCopyManagedDisplaySpaces = (SLSCopyManagedDisplaySpaces_fn)dlsym(_handle, "SLSCopyManagedDisplaySpaces");
            _SLSGetActiveSpace = (SLSGetActiveSpace_fn)dlsym(_handle, "SLSGetActiveSpace");
            _SLSSpaceGetType = (SLSSpaceGetType_fn)dlsym(_handle, "SLSSpaceGetType");
            _SLSCopySpacesForWindows = (SLSCopySpacesForWindows_fn)dlsym(_handle, "SLSCopySpacesForWindows");
            _SLSMoveWindowsToManagedSpace = (SLSMoveWindowsToManagedSpace_fn)dlsym(_handle, "SLSMoveWindowsToManagedSpace");
            _SLSSpaceSetCompatID = (SLSSpaceSetCompatID_fn)dlsym(_handle, "SLSSpaceSetCompatID");
            _SLSSetWindowListWorkspace = (SLSSetWindowListWorkspace_fn)dlsym(_handle, "SLSSetWindowListWorkspace");
            if (_SLSMainConnectionID) {
                _cid = _SLSMainConnectionID();
            }
        } else {
            os_log(OS_LOG_DEFAULT, "PaperRail: SkyLight.framework unavailable; falling back to single-space mode");
        }
    }
    return self;
}

- (BOOL)isAvailable {
    return _cid != 0 && _SLSCopyManagedDisplaySpaces != NULL && _SLSGetActiveSpace != NULL;
}

- (void)invalidateCache {
    os_unfair_lock_lock(&_lock);
    _cachedDisplays = nil;
    _cachedPrimaryScreenHeight = 0;
    _cachedSpaceToDisplay = nil;
    _cachedActiveSpaceByDisplay = nil;
    _cachedAllUserSpaces = nil;
    _cachedSpacesByDisplay = nil;
    _cacheTimestamp = 0;
    _cachedActiveSpaceID = 0;
    _activeSpaceCacheTimestamp = 0;
    os_unfair_lock_unlock(&_lock);
}

+ (CGFloat)primaryScreenHeight {
    PDSkyLight *sl = [PDSkyLight shared];
    os_unfair_lock_lock(&sl->_lock);
    CGFloat h = sl->_cachedPrimaryScreenHeight;
    os_unfair_lock_unlock(&sl->_lock);
    if (h > 0) return h;

    NSArray<NSScreen *> *screens = [NSScreen screens];
    if (screens.count == 0) return 0;
    h = screens[0].frame.size.height;
    os_unfair_lock_lock(&sl->_lock);
    sl->_cachedPrimaryScreenHeight = h;
    os_unfair_lock_unlock(&sl->_lock);
    return h;
}

+ (CGRect)cgRectFromAppKitRect:(NSRect)r {
    CGFloat primaryH = [self primaryScreenHeight];
    return CGRectMake(r.origin.x, primaryH - (r.origin.y + r.size.height), r.size.width, r.size.height);
}

+ (NSRect)appKitRectFromCGRect:(CGRect)r {
    CGFloat primaryH = [self primaryScreenHeight];
    return NSMakeRect(r.origin.x, primaryH - (r.origin.y + r.size.height), r.size.width, r.size.height);
}

static double detectDisplayRefreshRate(NSScreen *screen, CGDirectDisplayID did) {
    CGDisplayModeRef mode = CGDisplayCopyDisplayMode(did);
    double modeHz = 0.0;
    if (mode) {
        modeHz = CGDisplayModeGetRefreshRate(mode);
        CGDisplayModeRelease(mode);
    }
    if (modeHz >= 24.0 && modeHz <= 480.0) {
        return modeHz;
    }

    if (@available(macOS 12.0, *)) {
        NSInteger maxFPS = screen.maximumFramesPerSecond;
        if (maxFPS >= 24 && maxFPS <= 480) {
            return (double)maxFPS;
        }
    }

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    CVDisplayLinkRef dl = NULL;
    if (CVDisplayLinkCreateWithCGDisplay(did, &dl) == kCVReturnSuccess && dl) {
        CVTime t = CVDisplayLinkGetNominalOutputVideoRefreshPeriod(dl);
        CVDisplayLinkRelease(dl);
        if (!(t.flags & kCVTimeIsIndefinite) && t.timeValue > 0) {
            double hz = (double)t.timeScale / (double)t.timeValue;
            if (hz >= 24.0 && hz <= 480.0) {
                return hz;
            }
        }
    }
#pragma clang diagnostic pop

    return 60.0;
}

- (void)rebuildDisplayCacheIfNeeded {
    os_unfair_lock_lock(&_lock);
    BOOL hasCache = (_cachedDisplays != nil);
    os_unfair_lock_unlock(&_lock);
    if (hasCache) return;

    NSArray<NSScreen *> *screens = [NSScreen screens];
    CGFloat primaryH = (screens.count > 0) ? screens[0].frame.size.height : 0;
    NSMutableArray<PDDisplayInfo *> *list = [NSMutableArray arrayWithCapacity:screens.count];
    for (NSScreen *s in screens) {
        CGDirectDisplayID did = [s.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
        CFUUIDRef uuidRef = CGDisplayCreateUUIDFromDisplayID(did);
        NSString *uuid = @"MAIN";
        if (uuidRef) {
            CFStringRef str = CFUUIDCreateString(NULL, uuidRef);
            if (str) {
                uuid = (__bridge_transfer NSString *)str;
            }
            CFRelease(uuidRef);
        }
        PDDisplayInfo *info = [[PDDisplayInfo alloc] init];
        info.displayID = did;
        info.uuid = uuid;
        info.name = s.localizedName ?: @"Display";
        NSRect sf = s.frame;
        NSRect vf = s.visibleFrame;
        info.cgFrame = CGRectMake(sf.origin.x, primaryH - (sf.origin.y + sf.size.height), sf.size.width, sf.size.height);
        info.cgVisibleFrame = CGRectMake(vf.origin.x, primaryH - (vf.origin.y + vf.size.height), vf.size.width, vf.size.height);
        info.backingScale = s.backingScaleFactor > 0 ? s.backingScaleFactor : 1.0;
        info.refreshRate = detectDisplayRefreshRate(s, did);
        info.screen = s;
        [list addObject:info];
    }

    for (PDDisplayInfo *a in list) {
        for (PDDisplayInfo *b in list) {
            if (a == b) continue;
            BOOL verticalOverlap = (CGRectGetMaxY(a.cgFrame) > CGRectGetMinY(b.cgFrame) + 10) &&
                                   (CGRectGetMinY(a.cgFrame) < CGRectGetMaxY(b.cgFrame) - 10);
            if (!verticalOverlap) continue;
            if (fabs(CGRectGetMaxX(b.cgFrame) - CGRectGetMinX(a.cgFrame)) < 20.0) {
                a.hasLeftNeighbor = YES;
            }
            if (fabs(CGRectGetMinX(b.cgFrame) - CGRectGetMaxX(a.cgFrame)) < 20.0) {
                a.hasRightNeighbor = YES;
            }
        }
    }

    os_unfair_lock_lock(&_lock);
    _cachedDisplays = [list copy];
    _cachedPrimaryScreenHeight = primaryH;
    os_unfair_lock_unlock(&_lock);
}

- (void)rebuildSpacesCacheIfNeeded {
    double now = CFAbsoluteTimeGetCurrent();
    os_unfair_lock_lock(&_lock);

    BOOL fresh = (_cachedSpaceToDisplay != nil && (now - _cacheTimestamp) < 10.0);
    os_unfair_lock_unlock(&_lock);
    if (fresh) return;

    PDDisplayInfo *primary = [self primaryDisplay];
    NSMutableDictionary<NSNumber *, NSString *> *s2d = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSNumber *> *activeByD = [NSMutableDictionary dictionary];
    NSMutableArray<NSNumber *> *allUser = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSArray<NSNumber *> *> *byDisplay = [NSMutableDictionary dictionary];

    if (self.isAvailable) {
        CFArrayRef managed = _SLSCopyManagedDisplaySpaces(_cid);
        if (managed) {
            NSArray *displays = (__bridge NSArray *)managed;
            for (NSDictionary *entry in displays) {
                NSString *uuid = entry[@"Display Identifier"];
                if (!uuid) continue;
                if ([uuid isEqualToString:@"Main"] && primary) {
                    uuid = primary.uuid;
                }
                NSDictionary *currentSpace = entry[@"Current Space"];
                NSNumber *curID = currentSpace[@"ManagedSpaceID"];
                if (curID) {
                    activeByD[uuid] = curID;
                }
                NSMutableArray<NSNumber *> *dispSpaces = [NSMutableArray array];
                NSArray *spaces = entry[@"Spaces"];
                for (NSDictionary *sp in spaces) {
                    NSNumber *sid = sp[@"ManagedSpaceID"];
                    NSNumber *type = sp[@"type"];
                    if (!sid) continue;
                    s2d[sid] = uuid;
                    if (type == nil || type.intValue == 0) {
                        [dispSpaces addObject:sid];
                        [allUser addObject:sid];
                    }
                }
                byDisplay[uuid] = [dispSpaces copy];
            }
            CFRelease(managed);
        }
    }

    if (allUser.count == 0) {
        NSString *uuid = primary ? primary.uuid : @"MAIN";
        s2d[@(1)] = uuid;
        activeByD[uuid] = @(1);
        [allUser addObject:@(1)];
        byDisplay[uuid] = @[@(1)];
    }

    os_unfair_lock_lock(&_lock);
    _cachedSpaceToDisplay = [s2d copy];
    _cachedActiveSpaceByDisplay = [activeByD copy];
    _cachedAllUserSpaces = [allUser copy];
    _cachedSpacesByDisplay = [byDisplay copy];
    _cacheTimestamp = now;
    os_unfair_lock_unlock(&_lock);
}

- (uint64_t)activeSpaceID {
    double now = CFAbsoluteTimeGetCurrent();
    os_unfair_lock_lock(&_lock);
    if (_cachedActiveSpaceID != 0 && (now - _activeSpaceCacheTimestamp) < 0.25) {
        uint64_t cached = _cachedActiveSpaceID;
        os_unfair_lock_unlock(&_lock);
        return cached;
    }
    os_unfair_lock_unlock(&_lock);

    uint64_t sid = 1;
    if (_cid != 0 && _SLSGetActiveSpace != NULL) {
        uint64_t queried = _SLSGetActiveSpace(_cid);
        if (queried != 0) sid = queried;
    }
    os_unfair_lock_lock(&_lock);
    _cachedActiveSpaceID = sid;
    _activeSpaceCacheTimestamp = now;
    os_unfair_lock_unlock(&_lock);
    return sid;
}

- (uint64_t)activeSpaceIDForDisplayUUID:(NSString *)uuid {
    [self rebuildSpacesCacheIfNeeded];
    os_unfair_lock_lock(&_lock);
    NSNumber *sid = _cachedActiveSpaceByDisplay[uuid];
    os_unfair_lock_unlock(&_lock);
    return sid ? sid.unsignedLongLongValue : [self activeSpaceID];
}

- (NSArray<NSNumber *> *)allUserSpaceIDs {
    [self rebuildSpacesCacheIfNeeded];
    os_unfair_lock_lock(&_lock);
    NSArray<NSNumber *> *res = _cachedAllUserSpaces ?: @[@(1)];
    os_unfair_lock_unlock(&_lock);
    return res;
}

- (NSArray<NSNumber *> *)userSpaceIDsForDisplayUUID:(NSString *)uuid {
    [self rebuildSpacesCacheIfNeeded];
    os_unfair_lock_lock(&_lock);
    NSArray<NSNumber *> *res = _cachedSpacesByDisplay[uuid] ?: @[];
    os_unfair_lock_unlock(&_lock);
    return res;
}

- (NSDictionary<NSNumber *, NSValue *> *)windowBoundsForWindowIDs:(NSArray<NSNumber *> *)windowIDs {
    if (windowIDs.count == 0) return @{};

    CFMutableArrayRef ids = CFArrayCreateMutable(kCFAllocatorDefault, (CFIndex)windowIDs.count, NULL);
    if (!ids) return @{};
    for (NSNumber *windowID in windowIDs) {
        CFArrayAppendValue(ids, (const void *)(uintptr_t)windowID.unsignedIntValue);
    }
    NSArray<NSDictionary *> *details = CFBridgingRelease(CGWindowListCreateDescriptionFromArray(ids));
    CFRelease(ids);
    NSMutableDictionary<NSNumber *, NSValue *> *bounds = [NSMutableDictionary dictionaryWithCapacity:details.count];
    for (NSDictionary *window in details) {
        NSNumber *wid = window[(__bridge NSString *)kCGWindowNumber];
        NSDictionary *windowBounds = window[(__bridge NSString *)kCGWindowBounds];
        CGRect frame;
        if (wid && windowBounds && CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)windowBounds, &frame)) {
            bounds[wid] = [NSValue valueWithRect:frame];
        }
    }
    return bounds;
}

- (NSArray<NSNumber *> *)spaceIDsForWindowID:(CGWindowID)wid {
    if (_cid != 0 && _SLSCopySpacesForWindows != NULL && wid != kCGNullWindowID) {
        NSArray *wins = @[@(wid)];
        CFArrayRef spaces = _SLSCopySpacesForWindows(_cid, 0x7, (__bridge CFArrayRef)wins);
        if (spaces) {
            NSArray<NSNumber *> *result = [(__bridge NSArray *)spaces copy];
            CFRelease(spaces);
            if (result.count > 0) return result;
        }
    }
    return @[@([self activeSpaceID])];
}

- (double)cornerRadiusForWindowID:(CGWindowID)windowID {
    if (!_cid || !_handle || windowID == kCGNullWindowID) return NAN;
    CFTypeRef (*queryWindows)(int, CFArrayRef, uint32_t) = dlsym(_handle, "SLSWindowQueryWindows");
    CFTypeRef (*copyIterator)(CFTypeRef) = dlsym(_handle, "SLSWindowQueryResultCopyWindows");
    bool (*advanceIterator)(CFTypeRef) = dlsym(_handle, "SLSWindowIteratorAdvance");
    CFArrayRef (*copyCornerRadii)(CFTypeRef) = dlsym(_handle, "SLSWindowIteratorGetCornerRadii");
    if (!queryWindows || !copyIterator || !advanceIterator || !copyCornerRadii) return NAN;

    NSArray *ids = @[@(windowID)];
    CFTypeRef query = queryWindows(_cid, (__bridge CFArrayRef)ids, 0);
    if (!query) return NAN;
    CFTypeRef iterator = copyIterator(query);
    NSArray *radii = iterator && advanceIterator(iterator) ? CFBridgingRelease(copyCornerRadii(iterator)) : nil;
    if (iterator) CFRelease(iterator);
    CFRelease(query);

    NSNumber *firstRadius = radii.firstObject;
    if (![firstRadius isKindOfClass:NSNumber.class]) return NAN;
    double radius = firstRadius.doubleValue;
    return radius >= 0.0 && radius <= 128.0 ? radius : NAN;
}

- (BOOL)isUserSpace:(uint64_t)spaceID {
    if (_cid != 0 && _SLSSpaceGetType != NULL) {
        return _SLSSpaceGetType(_cid, spaceID) == 0;
    }
    return YES;
}

- (BOOL)isFullScreenSpace:(uint64_t)spaceID {
    return _cid != 0 && _SLSSpaceGetType && _SLSSpaceGetType(_cid, spaceID) == 4;
}

- (uint64_t)adjacentSpaceTo:(uint64_t)spaceID offset:(NSInteger)offset {
    if (!self.isAvailable) return 0;
    CFArrayRef managed = _SLSCopyManagedDisplaySpaces(_cid);
    if (!managed) return 0;
    NSArray<NSDictionary *> *displays = CFBridgingRelease(managed);
    for (NSDictionary *display in displays) {
        NSMutableArray<NSNumber *> *ordered = [NSMutableArray array];
        for (NSDictionary *space in display[@"Spaces"]) {
            NSNumber *sid = space[@"ManagedSpaceID"];
            NSInteger type = [space[@"type"] integerValue];
            if (sid && (type == 0 || type == 4)) [ordered addObject:sid];
        }
        NSUInteger index = [ordered indexOfObject:@(spaceID)];
        if (index == NSNotFound) continue;
        NSInteger next = (NSInteger)index + offset;
        return next >= 0 && next < (NSInteger)ordered.count ? ordered[next].unsignedLongLongValue : 0;
    }
    return 0;
}

- (nullable NSString *)displayUUIDForSpaceID:(uint64_t)spaceID {
    [self rebuildSpacesCacheIfNeeded];
    os_unfair_lock_lock(&_lock);
    NSString *uuid = _cachedSpaceToDisplay[@(spaceID)];
    os_unfair_lock_unlock(&_lock);
    if (!uuid) {
        PDDisplayInfo *primary = [self primaryDisplay];
        return primary.uuid;
    }
    return uuid;
}

- (BOOL)moveWindowID:(CGWindowID)wid toSpaceID:(uint64_t)spaceID {
    if (!self.isAvailable || wid == kCGNullWindowID) return NO;
    if (![self isUserSpace:spaceID]) return NO;
    if (_isSonoma145OrNewer && _SLSSpaceSetCompatID && _SLSSetWindowListWorkspace) {
        uint32_t w = (uint32_t)wid;
        _SLSSpaceSetCompatID(_cid, spaceID, 0x79616265);
        CGError err = _SLSSetWindowListWorkspace(_cid, &w, 1, 0x79616265);
        _SLSSpaceSetCompatID(_cid, spaceID, 0x0);
        return err == kCGErrorSuccess;
    } else if (_SLSMoveWindowsToManagedSpace) {
        NSArray *wins = @[@(wid)];
        _SLSMoveWindowsToManagedSpace(_cid, (__bridge CFArrayRef)wins, spaceID);
        return YES;
    }
    return NO;
}

- (NSArray<PDDisplayInfo *> *)displays {
    [self rebuildDisplayCacheIfNeeded];
    os_unfair_lock_lock(&_lock);
    NSArray<PDDisplayInfo *> *res = _cachedDisplays ?: @[];
    os_unfair_lock_unlock(&_lock);
    return res;
}

- (nullable PDDisplayInfo *)primaryDisplay {
    NSArray<PDDisplayInfo *> *list = [self displays];
    return list.count > 0 ? list[0] : nil;
}

- (nullable PDDisplayInfo *)displayInfoForUUID:(NSString *)uuid {
    for (PDDisplayInfo *info in [self displays]) {
        if ([info.uuid isEqualToString:uuid]) return info;
    }
    return [self primaryDisplay];
}

- (nullable PDDisplayInfo *)displayInfoForSpaceID:(uint64_t)spaceID {
    NSString *uuid = [self displayUUIDForSpaceID:spaceID];
    return uuid ? [self displayInfoForUUID:uuid] : [self primaryDisplay];
}

- (nullable PDDisplayInfo *)displayInfoContainingCGPoint:(CGPoint)pt {
    for (PDDisplayInfo *info in [self displays]) {
        if (CGRectContainsPoint(info.cgFrame, pt)) return info;
    }
    return [self primaryDisplay];
}

@end
