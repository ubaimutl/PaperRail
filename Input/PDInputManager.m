#import "PDInputManager.h"
#import "PDTilingEngine.h"
#import "PDSkyLight.h"
#import <os/log.h>
#import <Carbon/Carbon.h>
#import <mach/mach_time.h>

static const CGEventFlags kRelevantModMask =
    kCGEventFlagMaskCommand | kCGEventFlagMaskAlternate | kCGEventFlagMaskControl | kCGEventFlagMaskShift;

static double pd_input_now(void) {
    static mach_timebase_info_data_t tb = {0, 0};
    if (tb.denom == 0) mach_timebase_info(&tb);
    return (double)mach_absolute_time() * (double)tb.numer / (double)tb.denom / 1e9;
}

typedef struct {
    CGKeyCode keyCode;
    CGEventFlags modifiers;
    PDAction action;
} PDHotkeyBinding;

typedef struct {
    double dx;
    double timestamp;
} PDVelocitySample;

typedef NS_ENUM(NSInteger, PDDragState) {
    PDDragStateIdle = 0,
    PDDragStateTitleBarPending,
    PDDragStateStripDragging,
    PDDragStateRearranging,
    PDDragStateTileDragging,
    PDDragStateCancelled,
};

typedef NS_ENUM(NSInteger, PDGestureLock) {
    PDGestureLockNone = 0,
    PDGestureLockHorizontal,
    PDGestureLockVertical,
};

@implementation PDInputManager {
    PDConfig *_config;
    CFMachPortRef _eventTap;
    CFRunLoopSourceRef _runLoopSource;
    BOOL _isRunning;

    PDHotkeyBinding *_bindings;
    NSUInteger _bindingCount;
    uint8_t _pressedSideButtons;

    PDDragState _dragState;
    CGPoint _dragStartPoint;
    CGPoint _lastDragPoint;
    PDVelocitySample _velRing[8];
    int _velCount;
    int _velHead;

    NSMutableDictionary<id, NSValue *> *_activeTouches;
    BOOL _gestureActive;
    PDGestureLock _gestureLock;
    double _gestureAccumX;
    double _gestureAccumY;
    PDVelocitySample _gestVelRing[8];
    int _gestVelCount;
    int _gestVelHead;
}

+ (instancetype)shared {
    static PDInputManager *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[PDInputManager alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _activeTouches = [NSMutableDictionary dictionary];
    }
    return self;
}

- (void)dealloc {
    [self stop];
    if (_bindings) {
        free(_bindings);
        _bindings = NULL;
    }
}

- (BOOL)isRunning { return _isRunning; }

+ (CGEventFlags)cgFlagsForDragModifier:(PDDragModifier)mod {
    switch (mod) {
        case PDDragModifierNone:          return 0;
        case PDDragModifierOption:        return kCGEventFlagMaskAlternate;
        case PDDragModifierCommand:       return kCGEventFlagMaskCommand;
        case PDDragModifierControl:       return kCGEventFlagMaskControl;
        case PDDragModifierOptionCommand: return kCGEventFlagMaskAlternate | kCGEventFlagMaskCommand;
        case PDDragModifierOptionShift:   return kCGEventFlagMaskAlternate | kCGEventFlagMaskShift;
        case PDDragModifierCommandShift:  return kCGEventFlagMaskCommand | kCGEventFlagMaskShift;
        case PDDragModifierControlOption: return kCGEventFlagMaskControl | kCGEventFlagMaskAlternate;
    }
}

- (void)rebuildHotkeyTable {
    if (_bindings) {
        free(_bindings);
        _bindings = NULL;
        _bindingCount = 0;
    }
    NSDictionary<NSString *, NSDictionary *> *shortcuts = _config.shortcuts;
    NSUInteger cap = shortcuts.count + 2;
    _bindings = (PDHotkeyBinding *)calloc(cap, sizeof(PDHotkeyBinding));
    NSUInteger idx = 0;

    for (NSString *actionName in shortcuts) {
        NSDictionary *entry = shortcuts[actionName];
        if (![entry isKindOfClass:[NSDictionary class]]) continue;
        NSNumber *kc = entry[@"keyCode"];
        NSNumber *mods = entry[@"modifiers"];
        if (!kc || kc.integerValue < 0) continue;
        PDAction act = [PDConfig actionForName:actionName];
        if (act == PDActionNone) continue;

        _bindings[idx].keyCode = (CGKeyCode)kc.unsignedShortValue;
        _bindings[idx].modifiers = (CGEventFlags)(mods.unsignedLongLongValue & kRelevantModMask);
        _bindings[idx].action = act;
        idx++;
    }

    if (_config.f18Action != PDActionNone) {
        _bindings[idx].keyCode = kVK_F18;
        _bindings[idx].modifiers = 0;
        _bindings[idx].action = _config.f18Action;
        idx++;
    }
    if (_config.f19Action != PDActionNone) {
        _bindings[idx].keyCode = kVK_F19;
        _bindings[idx].modifiers = 0;
        _bindings[idx].action = _config.f19Action;
        idx++;
    }
    _bindingCount = idx;
}

static CGEventRef pd_event_tap_callback(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *refcon) {
    (void)proxy;
    PDInputManager *mgr = (__bridge PDInputManager *)refcon;
    return [mgr handleCGEvent:event type:type];
}

- (CGEventMask)desiredEventMask {
    CGEventMask mask = CGEventMaskBit(kCGEventKeyDown) |
                       CGEventMaskBit(kCGEventLeftMouseDown) |
                       CGEventMaskBit(kCGEventLeftMouseDragged) |
                       CGEventMaskBit(kCGEventLeftMouseUp) |
                       CGEventMaskBit(kCGEventOtherMouseDown) |
                       CGEventMaskBit(kCGEventOtherMouseDragged) |
                       CGEventMaskBit(kCGEventOtherMouseUp);
    if (_config.gestureFingers >= 3) {
        mask |= (1ULL << 29);
    }
    if (_config.focusFollowsMouse) {
        mask |= CGEventMaskBit(kCGEventMouseMoved);
    }
    return mask;
}

- (void)startWithConfig:(PDConfig *)config {
    _config = [config copy];
    [self rebuildHotkeyTable];

    if (_isRunning) {
        [self stop];
    }

    if (!AXIsProcessTrusted()) {
        os_log(OS_LOG_DEFAULT, "PaperRail: Cannot create CGEventTap without Accessibility permission");
        return;
    }

    CGEventMask mask = [self desiredEventMask];
    _eventTap = CGEventTapCreate(kCGHIDEventTap,
                                 kCGHeadInsertEventTap,
                                 kCGEventTapOptionDefault,
                                 mask,
                                 pd_event_tap_callback,
                                 (__bridge void *)self);
    if (!_eventTap) {
        os_log_error(OS_LOG_DEFAULT, "PaperRail: Failed to create CGEventTap (check Accessibility / Input Monitoring permissions)");
        return;
    }

    _runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, _eventTap, 0);
    CFRunLoopAddSource(CFRunLoopGetMain(), _runLoopSource, kCFRunLoopCommonModes);
    CGEventTapEnable(_eventTap, true);
    _isRunning = YES;
}

- (void)updateConfig:(PDConfig *)config {
    BOOL maskChanged = (_config == nil) ||
                       ((_config.gestureFingers >= 3) != (config.gestureFingers >= 3)) ||
                       (_config.focusFollowsMouse != config.focusFollowsMouse);
    _config = [config copy];
    [self rebuildHotkeyTable];
    if (_isRunning && maskChanged) {
        [self startWithConfig:_config];
    }
}

- (void)stop {
    if (_dragState == PDDragStateRearranging || _dragState == PDDragStateTileDragging) {
        [[PDTilingEngine shared] cancelRearrange];
        [[PDTilingEngine shared] setPointerDragActive:NO];
    }
    if (_eventTap) {
        CGEventTapEnable(_eventTap, false);
        if (_runLoopSource) {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), _runLoopSource, kCFRunLoopCommonModes);
            CFRelease(_runLoopSource);
            _runLoopSource = NULL;
        }
        CFRelease(_eventTap);
        _eventTap = NULL;
    }
    _isRunning = NO;
    _pressedSideButtons = 0;
    _dragState = PDDragStateIdle;
    _gestureActive = NO;
    [_activeTouches removeAllObjects];
}

static void push_velocity(PDVelocitySample *ring, int *count, int *head, double dx, double now) {
    ring[*head].dx = dx;
    ring[*head].timestamp = now;
    *head = (*head + 1) % 8;
    if (*count < 8) (*count)++;
}

static double compute_velocity(PDVelocitySample *ring, int count, int head, double now) {
    if (count < 2) return 0.0;
    double sumDX = 0.0;
    double oldest = now;
    int used = 0;
    for (int i = 0; i < count; i++) {
        int idx = (head - 1 - i + 8) % 8;
        if (now - ring[idx].timestamp > 0.08) break;
        sumDX += ring[idx].dx;
        if (ring[idx].timestamp < oldest) oldest = ring[idx].timestamp;
        used++;
    }
    double span = now - oldest;
    if (used < 1 || span < 0.004) return 0.0;
    double v = sumDX / span;

    if (v > 8000.0) v = 8000.0;
    if (v < -8000.0) v = -8000.0;
    return v;
}

- (CGEventRef)handleCGEvent:(CGEventRef)event type:(CGEventType)type {
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        if (_dragState == PDDragStateRearranging || _dragState == PDDragStateTileDragging) {
            [[PDTilingEngine shared] cancelRearrange];
            [[PDTilingEngine shared] setPointerDragActive:NO];
            _dragState = PDDragStateIdle;
        }
        if (_eventTap) CGEventTapEnable(_eventTap, true);
        return event;
    }

    if (type == kCGEventKeyDown) {
        if (_dragState == PDDragStateTileDragging &&
            CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode) == 53) {
            [[PDTilingEngine shared] cancelRearrange];
            [[PDTilingEngine shared] setPointerDragActive:NO];
            _dragState = PDDragStateCancelled;
            return NULL;
        }
        return [self handleKeyDown:event];
    }

    if (type == kCGEventOtherMouseDown || type == kCGEventOtherMouseDragged || type == kCGEventOtherMouseUp) {
        return [self handleSideButton:event type:type];
    }

    PDTilingEngine *engine = [PDTilingEngine shared];
    if (!engine.isRunning) {
        return event;
    }

    if (type == kCGEventMouseMoved) {
        CGPoint loc = CGEventGetLocation(event);
        [engine handleMouseMovedToCGPoint:loc];
        return event;
    }

    if (type == kCGEventLeftMouseDown || type == kCGEventLeftMouseDragged || type == kCGEventLeftMouseUp) {
        return [self handleMouseEvent:event type:type];
    }

    if ((uint32_t)type == 29) {
        return [self handleGestureEvent:event];
    }

    return event;
}

- (CGEventRef)handleSideButton:(CGEventRef)event type:(CGEventType)type {
    int64_t button = CGEventGetIntegerValueField(event, kCGMouseEventButtonNumber);
    if (button != 3 && button != 4) return event;

    uint8_t mask = (uint8_t)(1U << (button - 3));
    if (_pressedSideButtons & mask) {
        if (type == kCGEventOtherMouseUp) _pressedSideButtons &= (uint8_t)~mask;
        return NULL;
    }
    if (type != kCGEventOtherMouseDown || self.recordingShortcut) return event;

    PDAction action = button == 3 ? _config.mouseButton4Action : _config.mouseButton5Action;
    PDTilingEngine *engine = [PDTilingEngine shared];
    if (action == PDActionNone || (action != PDActionToggleTiling && !engine.isRunning)) return event;

    _pressedSideButtons |= mask;
    [engine performAction:action];
    return NULL;
}

- (CGEventRef)handleKeyDown:(CGEventRef)event {
    if (self.recordingShortcut || CGEventGetIntegerValueField(event, kCGEventSourceUnixProcessID) == getpid()) return event;

    CGKeyCode keyCode = (CGKeyCode)CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
    CGEventFlags flags = CGEventGetFlags(event) & kRelevantModMask;

    for (NSUInteger i = 0; i < _bindingCount; i++) {
        if (_bindings[i].keyCode == keyCode && _bindings[i].modifiers == flags) {
            PDAction action = _bindings[i].action;

            if (action == PDActionToggleTiling || [PDTilingEngine shared].isRunning) {
                PDTilingEngine *engine = [PDTilingEngine shared];
                if (flags == 0 && (keyCode == kVK_F18 || keyCode == kVK_F19)) {
                    [engine performFunctionKeyAction:action];
                } else {
                    [engine performAction:action];
                }
                return NULL;
            }
        }
    }

    PDTilingEngine *engine = [PDTilingEngine shared];
    if (engine.hasPendingFocusActivation) {
        [engine flushDeferredFocusActivation];
    }
    return event;
}

- (CGEventRef)handleMouseEvent:(CGEventRef)event type:(CGEventType)type {
    PDTilingEngine *engine = [PDTilingEngine shared];
    CGPoint loc = CGEventGetLocation(event);
    CGEventFlags flags = CGEventGetFlags(event) & kRelevantModMask;

    CGEventFlags rearrangeFlags = [PDInputManager cgFlagsForDragModifier:_config.rearrangeModifier];
    CGEventFlags tileModifier = (rearrangeFlags & kCGEventFlagMaskControl) ? kCGEventFlagMaskShift : kCGEventFlagMaskControl;
    BOOL tileDrop = (flags & tileModifier) != 0;

    if (type == kCGEventLeftMouseDown) {
        if (_dragState == PDDragStateRearranging || _dragState == PDDragStateTileDragging) [engine cancelRearrange];
        _dragState = PDDragStateIdle;
        _dragStartPoint = loc;
        _lastDragPoint = loc;
        _velCount = 0;
        _velHead = 0;
        [engine setPointerDragActive:NO];

        CGEventFlags dragFlags = [PDInputManager cgFlagsForDragModifier:_config.dragModifier];

        if (rearrangeFlags != 0 && (flags == rearrangeFlags || (flags == (rearrangeFlags | tileModifier) && flags != dragFlags))) {
            if ([engine beginRearrangeAtPoint:loc]) {
                _dragState = flags == rearrangeFlags ? PDDragStateRearranging : PDDragStateTileDragging;
                _dragStartPoint = loc;
                _lastDragPoint = loc;
                return NULL;
            }
        }

        if (dragFlags != 0 && flags == dragFlags) {
            if ([engine beginInteractiveScrollAtPoint:loc]) {
                _dragState = PDDragStateStripDragging;
                _dragStartPoint = loc;
                _lastDragPoint = loc;
                return NULL;
            }
        }

        if (_config.titleBarDragEnabled && flags == 0) {
            PDManagedWindow *win = [engine tiledWindowAtCGPoint:loc];
            if (win && [engine.watcher isPointInDraggableTitleBar:loc ofWindow:win]) {
                _dragState = PDDragStateTitleBarPending;
                _dragStartPoint = loc;
                _lastDragPoint = loc;

                return event;
            }
        }
        return event;
    }

    if (type == kCGEventLeftMouseDragged) {
        if (_dragState == PDDragStateCancelled) return NULL;
        [engine setPointerDragActive:YES];
        if (_dragState == PDDragStateIdle) return event;

        double now = pd_input_now();
        double dx = loc.x - _lastDragPoint.x;
        _lastDragPoint = loc;

        if (_dragState == PDDragStateTitleBarPending) {
            double totalDX = fabs(loc.x - _dragStartPoint.x);
            double totalDY = fabs(loc.y - _dragStartPoint.y);
            if (totalDY > 10.0 && totalDY > totalDX) {

                _dragState = PDDragStateIdle;
                return event;
            }
            if (totalDX >= 7.0 && totalDX > totalDY * 1.15) {
                if ([engine beginInteractiveScrollAtPoint:_dragStartPoint]) {
                    _dragState = PDDragStateStripDragging;
                    double initialDelta = loc.x - _dragStartPoint.x;
                    push_velocity(_velRing, &_velCount, &_velHead, initialDelta, now);
                    [engine updateInteractiveScrollDeltaX:initialDelta];
                    return NULL;
                } else {
                    _dragState = PDDragStateIdle;
                }
            }
            return event;
        }

        if (_dragState == PDDragStateStripDragging) {
            push_velocity(_velRing, &_velCount, &_velHead, dx, now);
            [engine updateInteractiveScrollDeltaX:dx];
            return NULL;
        }

        if (_dragState == PDDragStateRearranging && tileDrop) _dragState = PDDragStateTileDragging;
        if (_dragState == PDDragStateTileDragging) {
            [engine updateTileDropAtPoint:loc commit:NO];
            return NULL;
        }
        if (_dragState == PDDragStateRearranging) {
            [engine updateRearrangeToPoint:loc];
            return NULL;
        }
    }

    if (type == kCGEventLeftMouseUp) {
        if (_dragState == PDDragStateCancelled) {
            _dragState = PDDragStateIdle;
            return NULL;
        }
        if (_dragState == PDDragStateStripDragging) {
            double vx = compute_velocity(_velRing, _velCount, _velHead, pd_input_now());
            [engine setPointerDragActive:NO];
            [engine endInteractiveScrollWithVelocityX:vx];
            _dragState = PDDragStateIdle;
            return NULL;
        }
        if (_dragState == PDDragStateRearranging || _dragState == PDDragStateTileDragging) {
            [engine setPointerDragActive:NO];
            if (_dragState == PDDragStateTileDragging || tileDrop) {
                if (hypot(loc.x - _dragStartPoint.x, loc.y - _dragStartPoint.y) > 3.0) {
                    [engine updateTileDropAtPoint:loc commit:YES];
                }
                [engine cancelRearrange];
            } else {
                if (loc.x != _lastDragPoint.x) [engine updateRearrangeToPoint:loc];
                [engine endRearrange];
            }
            _dragState = PDDragStateIdle;
            return NULL;
        }
        BOOL wasNativeDragOrResize = (fabs(loc.x - _dragStartPoint.x) > 3.0 || fabs(loc.y - _dragStartPoint.y) > 3.0);
        _dragState = PDDragStateIdle;

        if (wasNativeDragOrResize) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 35 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                [engine handleNativeMouseUpAtCGPoint:loc];
                [engine setPointerDragActive:NO];
            });
        } else {
            [engine setPointerDragActive:NO];
        }
    }

    return event;
}

- (CGEventRef)handleGestureEvent:(CGEventRef)cgEvent {
    NSInteger reqFingers = _config.gestureFingers;
    if (reqFingers < 3) return cgEvent;

    NSEvent *nsEvent = [NSEvent eventWithCGEvent:cgEvent];
    if (!nsEvent) return cgEvent;

    NSSet<NSTouch *> *touches = [nsEvent touchesMatchingPhase:NSTouchPhaseTouching inView:nil];
    NSInteger count = (NSInteger)touches.count;

    if (count != reqFingers) {
        if (_gestureActive) {
            if (_gestureLock == PDGestureLockHorizontal) {
                double vx = compute_velocity(_gestVelRing, _gestVelCount, _gestVelHead, pd_input_now());
                [[PDTilingEngine shared] endInteractiveScrollWithVelocityX:vx];
            }
            _gestureActive = NO;
            _gestureLock = PDGestureLockNone;
            [_activeTouches removeAllObjects];
        }
        return cgEvent;
    }

    if (!_gestureActive) {
        [_activeTouches removeAllObjects];
        for (NSTouch *t in touches) {
            _activeTouches[t.identity] = [NSValue valueWithPoint:t.normalizedPosition];
        }
        _gestureActive = YES;
        _gestureLock = PDGestureLockNone;
        _gestureAccumX = 0.0;
        _gestureAccumY = 0.0;
        _gestVelCount = 0;
        _gestVelHead = 0;
        return cgEvent;
    }

    double sumDX = 0.0, sumDY = 0.0;
    int matched = 0;
    for (NSTouch *t in touches) {
        NSValue *prevVal = _activeTouches[t.identity];
        if (prevVal) {
            NSPoint prev = prevVal.pointValue;
            sumDX += (t.normalizedPosition.x - prev.x);
            sumDY += (t.normalizedPosition.y - prev.y);
            matched++;
        }
        _activeTouches[t.identity] = [NSValue valueWithPoint:t.normalizedPosition];
    }

    if (matched < reqFingers) return cgEvent;

    double avgDX = sumDX / (double)matched;
    double avgDY = sumDY / (double)matched;
    _gestureAccumX += avgDX;
    _gestureAccumY += avgDY;

    if (_gestureLock == PDGestureLockNone) {
        double absX = fabs(_gestureAccumX);
        double absY = fabs(_gestureAccumY);
        if (absX > 0.012 || absY > 0.012) {
            if (absX > absY * 1.15) {
                _gestureLock = PDGestureLockHorizontal;
                CGPoint cursor = CGEventGetLocation(cgEvent);
                if (![[PDTilingEngine shared] beginInteractiveScrollAtPoint:cursor]) {
                    _gestureLock = PDGestureLockVertical;
                    return cgEvent;
                }
            } else {

                _gestureLock = PDGestureLockVertical;
                return cgEvent;
            }
        } else {
            return cgEvent;
        }
    }

    if (_gestureLock == PDGestureLockHorizontal) {
        CGPoint cursor = CGEventGetLocation(cgEvent);
        PDDisplayInfo *disp = [[PDSkyLight shared] displayInfoContainingCGPoint:cursor];
        double screenW = disp ? disp.cgFrame.size.width : 1920.0;
        double dirSign = _config.naturalScrolling ? 1.0 : -1.0;
        double pixelDX = avgDX * screenW * _config.gestureSensitivity * dirSign;

        push_velocity(_gestVelRing, &_gestVelCount, &_gestVelHead, pixelDX, pd_input_now());
        [[PDTilingEngine shared] updateInteractiveScrollDeltaX:pixelDX];
        return NULL;
    }

    return cgEvent;
}

@end
