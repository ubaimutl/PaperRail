#import "PDDisplayLinkDriver.h"
#import <CoreVideo/CoreVideo.h>
#import <mach/mach_time.h>

static double pd_mono_seconds(void) {
    static mach_timebase_info_data_t tb = {0, 0};
    if (tb.denom == 0) mach_timebase_info(&tb);
    return (double)mach_absolute_time() * (double)tb.numer / (double)tb.denom / 1e9;
}

@implementation PDDisplayLinkDriver {
    PDDisplayLinkTickBlock _tickBlock;
    CADisplayLink *_caLink;
    CGDirectDisplayID _boundDisplayID;
    BOOL _autoRefreshRate;
    NSInteger _manualHz;
    dispatch_block_t _idleTeardownTimer;

    double _lastTickTime;
    double _lastFrameTimeMs;
    double _avgFrameTimeMs;
    double _peakFrameTimeMs;
    double _actualFPS;
    uint64_t _totalFramesRendered;
}

- (instancetype)initWithTickBlock:(PDDisplayLinkTickBlock)tickBlock {
    self = [super init];
    if (self) {
        _tickBlock = [tickBlock copy];
        _autoRefreshRate = YES;
        _manualHz = 100;
        _detectedRefreshRate = 60.0;
        _effectiveRefreshRate = 60.0;
    }
    return self;
}

- (void)dealloc {
    [self stop];
}

- (BOOL)isRunning {
    return _caLink != nil && !_caLink.paused;
}

- (void)resetTelemetry {
    _lastFrameTimeMs = 0;
    _avgFrameTimeMs = 0;
    _peakFrameTimeMs = 0;
    _actualFPS = 0;
    _totalFramesRendered = 0;
}

- (void)configureAutoRefreshRate:(BOOL)autoRate manualHz:(NSInteger)manualHz forDisplay:(nullable PDDisplayInfo *)display {
    _autoRefreshRate = autoRate;
    _manualHz = MAX(30, MIN(240, manualHz));
    if (display) {
        _detectedRefreshRate = display.refreshRate > 0 ? display.refreshRate : 60.0;
    }
    _effectiveRefreshRate = _autoRefreshRate ? _detectedRefreshRate : (double)_manualHz;

    if (_caLink) {
        [self applyFrameRateRangeToLink:_caLink];
    }
}

- (void)applyFrameRateRangeToLink:(CADisplayLink *)link {
    if (@available(macOS 14.0, *)) {
        if (_autoRefreshRate) {
            float target = (float)fmax(60.0, _detectedRefreshRate);
            link.preferredFrameRateRange = CAFrameRateRangeMake(target, target, target);
        } else {
            float hz = (float)_manualHz;
            link.preferredFrameRateRange = CAFrameRateRangeMake(hz, hz, hz);
        }
    }
}

- (void)cancelIdleTeardown {
    if (_idleTeardownTimer) {
        dispatch_block_cancel(_idleTeardownTimer);
        _idleTeardownTimer = nil;
    }
}

- (void)pauseForIdle {
    if (_caLink && !_caLink.paused) {

        _caLink.paused = YES;
    }
    [self cancelIdleTeardown];
    __weak typeof(self) weakSelf = self;
    dispatch_block_t teardown = dispatch_block_create(0, ^{
        PDDisplayLinkDriver *strong = weakSelf;
        if (!strong) return;
        strong->_idleTeardownTimer = nil;

        if (strong->_caLink && strong->_caLink.paused) {
            [strong->_caLink invalidate];
            strong->_caLink = nil;
            strong->_boundDisplayID = 0;
        }
    });
    _idleTeardownTimer = teardown;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6 * NSEC_PER_SEC)), dispatch_get_main_queue(), teardown);
}

- (void)ensureRunningOnDisplay:(nullable PDDisplayInfo *)display {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self ensureRunningOnDisplay:display];
        });
        return;
    }

    [self cancelIdleTeardown];

    PDDisplayInfo *targetDisplay = display ?: [[PDSkyLight shared] primaryDisplay];
    if (targetDisplay) {
        _detectedRefreshRate = targetDisplay.refreshRate > 0 ? targetDisplay.refreshRate : 60.0;
        _effectiveRefreshRate = _autoRefreshRate ? _detectedRefreshRate : (double)_manualHz;
    }

    CGDirectDisplayID targetID = targetDisplay ? targetDisplay.displayID : 0;
    if (_caLink && _boundDisplayID != targetID) {
        [_caLink invalidate];
        _caLink = nil;
    }

    if (!_caLink) {
        NSScreen *screen = targetDisplay.screen ?: [NSScreen mainScreen];
        if (!screen) return;
        if (@available(macOS 14.0, *)) {
            _caLink = [screen displayLinkWithTarget:self selector:@selector(onDisplayLinkTick:)];
            [self applyFrameRateRangeToLink:_caLink];
            [_caLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
            _boundDisplayID = targetID;
            _lastTickTime = pd_mono_seconds();
        }
    } else if (_caLink.paused) {
        _lastTickTime = pd_mono_seconds();
        _caLink.paused = NO;
    }
}

- (void)stop {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self stop];
        });
        return;
    }
    [self cancelIdleTeardown];
    if (_caLink) {
        [_caLink invalidate];
        _caLink = nil;
        _boundDisplayID = 0;
    }
}

- (void)onDisplayLinkTick:(CADisplayLink *)link {
    (void)link;
    @autoreleasepool {
        double startSec = pd_mono_seconds();
        double dt = (_lastTickTime > 0.0) ? (startSec - _lastTickTime) : (1.0 / fmax(60.0, _effectiveRefreshRate));
        _lastTickTime = startSec;

        if (dt > 0.0005 && dt < 0.25) {
            double instFPS = 1.0 / dt;
            _actualFPS = (_actualFPS > 0.0) ? (_actualFPS * 0.85 + instFPS * 0.15) : instFPS;
        }

        BOOL keepGoing = NO;
        if (_tickBlock) {
            keepGoing = _tickBlock(dt, startSec);
        }

        double workMs = (pd_mono_seconds() - startSec) * 1000.0;
        _lastFrameTimeMs = workMs;
        _avgFrameTimeMs = (_totalFramesRendered == 0) ? workMs : (_avgFrameTimeMs * 0.9 + workMs * 0.1);
        if (workMs > _peakFrameTimeMs) _peakFrameTimeMs = workMs;
        _totalFramesRendered++;

        if (!keepGoing) {

            [self pauseForIdle];
        }
    }
}

@end
