#import "PDTypes.h"
#import <Carbon/Carbon.h>

@implementation PDConfig

+ (NSDictionary<NSString *, NSDictionary *> *)defaultShortcuts {

    const uint64_t optCmd      = kCGEventFlagMaskAlternate | kCGEventFlagMaskCommand;
    const uint64_t optCmdShift = optCmd | kCGEventFlagMaskShift;
    const uint64_t ctrlOptCmd  = kCGEventFlagMaskControl | optCmd;

    return @{
        @"focus_left":       @{ @"keyCode": @(kVK_LeftArrow),  @"modifiers": @(optCmd),      @"label": @"⌥⌘←" },
        @"focus_right":      @{ @"keyCode": @(kVK_RightArrow), @"modifiers": @(optCmd),      @"label": @"⌥⌘→" },
        @"focus_up":         @{ @"keyCode": @(kVK_UpArrow),    @"modifiers": @(optCmd),      @"label": @"⌥⌘↑" },
        @"focus_down":       @{ @"keyCode": @(kVK_DownArrow),  @"modifiers": @(optCmd),      @"label": @"⌥⌘↓" },
        @"focus_first":      @{ @"keyCode": @(kVK_Home),       @"modifiers": @(optCmd),      @"label": @"⌥⌘↖" },
        @"focus_last":       @{ @"keyCode": @(kVK_End),        @"modifiers": @(optCmd),      @"label": @"⌥⌘↘" },
        @"focus_previous_mru": @{ @"keyCode": @(kVK_Tab),      @"modifiers": @(optCmd),      @"label": @"⌥⌘⇥" },
        @"swap_left":        @{ @"keyCode": @(kVK_LeftArrow),  @"modifiers": @(optCmdShift), @"label": @"⇧⌥⌘←" },
        @"swap_right":       @{ @"keyCode": @(kVK_RightArrow), @"modifiers": @(optCmdShift), @"label": @"⇧⌥⌘→" },
        @"swap_up":          @{ @"keyCode": @(kVK_UpArrow),    @"modifiers": @(optCmdShift), @"label": @"⇧⌥⌘↑" },
        @"swap_down":        @{ @"keyCode": @(kVK_DownArrow),  @"modifiers": @(optCmdShift), @"label": @"⇧⌥⌘↓" },
        @"center_window":    @{ @"keyCode": @(kVK_ANSI_C),     @"modifiers": @(optCmd),      @"label": @"⌥⌘C" },
        @"switch_focus_mode":@{ @"keyCode": @(kVK_ANSI_C),     @"modifiers": @(optCmdShift), @"label": @"⇧⌥⌘C" },
        @"switch_open_position": @{ @"keyCode": @(kVK_ANSI_W), @"modifiers": @(optCmdShift), @"label": @"⇧⌥⌘W" },
        @"anchor_left":      @{ @"keyCode": @(kVK_ANSI_Comma), @"modifiers": @(ctrlOptCmd),  @"label": @"⌃⌥⌘," },
        @"anchor_right":     @{ @"keyCode": @(kVK_ANSI_Period),@"modifiers": @(ctrlOptCmd),  @"label": @"⌃⌥⌘." },
        @"full_width":       @{ @"keyCode": @(kVK_ANSI_F),     @"modifiers": @(optCmd),      @"label": @"⌥⌘F" },
        @"cycle_width":      @{ @"keyCode": @(kVK_ANSI_R),     @"modifiers": @(optCmd),      @"label": @"⌥⌘R" },
        @"reverse_cycle_width": @{ @"keyCode": @(kVK_ANSI_R),  @"modifiers": @(ctrlOptCmd),  @"label": @"⌃⌥⌘R" },
        @"increase_width":   @{ @"keyCode": @(kVK_ANSI_Equal), @"modifiers": @(optCmd),      @"label": @"⌥⌘=" },
        @"decrease_width":   @{ @"keyCode": @(kVK_ANSI_Minus), @"modifiers": @(optCmd),      @"label": @"⌥⌘-" },
        @"cycle_height":     @{ @"keyCode": @(kVK_ANSI_H),     @"modifiers": @(optCmdShift), @"label": @"⇧⌥⌘H" },
        @"reverse_cycle_height": @{ @"keyCode": @(kVK_ANSI_H), @"modifiers": @(ctrlOptCmd),  @"label": @"⌃⌥⌘H" },
        @"increase_height":  @{ @"keyCode": @(kVK_ANSI_Equal), @"modifiers": @(optCmdShift), @"label": @"⇧⌥⌘=" },
        @"decrease_height":  @{ @"keyCode": @(kVK_ANSI_Minus), @"modifiers": @(optCmdShift), @"label": @"⇧⌥⌘-" },
        @"slurp_in":         @{ @"keyCode": @(kVK_ANSI_I),     @"modifiers": @(optCmd),      @"label": @"⌥⌘I" },
        @"barf_out":         @{ @"keyCode": @(kVK_ANSI_O),     @"modifiers": @(optCmd),      @"label": @"⌥⌘O" },
        @"barf_out_active":  @{ @"keyCode": @(kVK_ANSI_O),     @"modifiers": @(optCmdShift), @"label": @"⇧⌥⌘O" },
        @"toggle_stack":     @{ @"keyCode": @(kVK_ANSI_S),     @"modifiers": @(optCmdShift), @"label": @"⇧⌥⌘S" },
        @"toggle_floating":  @{ @"keyCode": @(kVK_Escape),     @"modifiers": @(optCmdShift), @"label": @"⇧⌥⌘⎋" },
        @"toggle_scratch_window": @{ @"keyCode": @(kVK_Escape), @"modifiers": @(optCmd),     @"label": @"⌥⌘⎋" },
        @"toggle_scratch_layer":  @{ @"keyCode": @(kVK_Escape), @"modifiers": @(ctrlOptCmd), @"label": @"⌃⌥⌘⎋" },
        @"switch_space_l":   @{ @"keyCode": @(kVK_ANSI_Comma), @"modifiers": @(optCmd),      @"label": @"⌥⌘," },
        @"switch_space_r":   @{ @"keyCode": @(kVK_ANSI_Period),@"modifiers": @(optCmd),      @"label": @"⌥⌘." },
        @"switch_space_1":   @{ @"keyCode": @(kVK_ANSI_1),     @"modifiers": @(optCmd),      @"label": @"⌥⌘1" },
        @"switch_space_2":   @{ @"keyCode": @(kVK_ANSI_2),     @"modifiers": @(optCmd),      @"label": @"⌥⌘2" },
        @"switch_space_3":   @{ @"keyCode": @(kVK_ANSI_3),     @"modifiers": @(optCmd),      @"label": @"⌥⌘3" },
        @"switch_space_4":   @{ @"keyCode": @(kVK_ANSI_4),     @"modifiers": @(optCmd),      @"label": @"⌥⌘4" },
        @"switch_space_5":   @{ @"keyCode": @(kVK_ANSI_5),     @"modifiers": @(optCmd),      @"label": @"⌥⌘5" },
        @"switch_space_6":   @{ @"keyCode": @(kVK_ANSI_6),     @"modifiers": @(optCmd),      @"label": @"⌥⌘6" },
        @"move_window_1":    @{ @"keyCode": @(kVK_ANSI_1),     @"modifiers": @(optCmdShift), @"label": @"⇧⌥⌘1" },
        @"move_window_2":    @{ @"keyCode": @(kVK_ANSI_2),     @"modifiers": @(optCmdShift), @"label": @"⇧⌥⌘2" },
        @"move_window_3":    @{ @"keyCode": @(kVK_ANSI_3),     @"modifiers": @(optCmdShift), @"label": @"⇧⌥⌘3" },
        @"move_window_4":    @{ @"keyCode": @(kVK_ANSI_4),     @"modifiers": @(optCmdShift), @"label": @"⇧⌥⌘4" },
        @"retile_space":     @{ @"keyCode": @(kVK_ANSI_R),     @"modifiers": @(optCmdShift), @"label": @"⇧⌥⌘R" },
        @"toggle_tiling":    @{ @"keyCode": @(kVK_ANSI_P),     @"modifiers": @(optCmdShift), @"label": @"⇧⌥⌘P" },
    };
}

+ (instancetype)defaultConfig {
    PDConfig *c = [[PDConfig alloc] init];
    c.tilingEnabled = YES;
    c.launchAtLogin = NO;
    c.defaultWindowWidth = 0.0;
    c.maximizeWidthPercent = 1.0;
    c.widthPresets = @[@(0.382), @(0.5), @(0.618), @(0.8), @(1.0)];
    c.heightPresets = @[@(0.382), @(0.5), @(0.618)];
    c.placementMode = PDPlacementRightOfFocused;
    c.defaultFocusMode = PDFocusModeDefault;
    c.autoCenterNarrowStrip = YES;
    c.focusFollowsMouse = NO;
    c.mouseFollowsFocus = NO;
    c.infiniteLoop = NO;
    c.excludedApps = @[
        @"com.apple.systempreferences",
        @"com.apple.ActivityMonitor",
        @"com.apple.calculator",
        @"com.apple.archiveutility",
        @"dev.ubai.PaperRail",
    ];

    c.innerGap = 10.0;
    c.outerGapTop = 10.0;
    c.outerGapBottom = 10.0;
    c.outerGapLeft = 10.0;
    c.outerGapRight = 10.0;
    c.edgeSpacing = 4.0;

    c.indicatorStyle = PDIndicatorStylePill;
    c.indicatorColorR = 0.24;
    c.indicatorColorG = 0.58;
    c.indicatorColorB = 1.0;
    c.indicatorOpacity = 0.90;
    c.indicatorWidth = 44.0;
    c.indicatorThickness = 4.0;
    c.indicatorOffset = 4.0;
    c.indicatorCornerRadius = 10.0;
    c.indicatorAutoCornerRadius = YES;

    c.animationsEnabled = YES;
    c.animationDuration = 0.25;
    c.animationSpeed = 1.0;
    c.autoRefreshRate = YES;
    c.manualRefreshRate = 100;
    c.animationStyle = PDAnimationStyleEaseOutCubic;

    c.springStiffness = 440.0;
    c.springDamping = 42.0;
    c.reducedMotion = NO;
    c.deferFocusActivation = YES;

    c.titleBarDragEnabled = YES;
    c.dragModifier = PDDragModifierOptionCommand;
    c.rearrangeModifier = PDDragModifierOptionShift;
    c.gestureFingers = 3;
    c.gestureSensitivity = 1.25;
    c.gestureMomentum = YES;
    c.naturalScrolling = YES;

    c.shortcuts = [self defaultShortcuts];
    c.f18Action = PDActionFocusLeft;
    c.f19Action = PDActionFocusRight;
    c.mouseButton4Action = PDActionNone;
    c.mouseButton5Action = PDActionNone;
    return c;
}

- (id)copyWithZone:(NSZone *)zone {

    PDConfig *c = [[[self class] allocWithZone:zone] init];
    c.tilingEnabled = self.tilingEnabled;
    c.launchAtLogin = self.launchAtLogin;
    c.defaultWindowWidth = self.defaultWindowWidth;
    c.maximizeWidthPercent = self.maximizeWidthPercent;
    c.widthPresets = [self.widthPresets copyWithZone:zone];
    c.heightPresets = [self.heightPresets copyWithZone:zone];
    c.placementMode = self.placementMode;
    c.defaultFocusMode = self.defaultFocusMode;
    c.autoCenterNarrowStrip = self.autoCenterNarrowStrip;
    c.focusFollowsMouse = self.focusFollowsMouse;
    c.mouseFollowsFocus = self.mouseFollowsFocus;
    c.infiniteLoop = self.infiniteLoop;
    c.excludedApps = [self.excludedApps copyWithZone:zone];

    c.innerGap = self.innerGap;
    c.outerGapTop = self.outerGapTop;
    c.outerGapBottom = self.outerGapBottom;
    c.outerGapLeft = self.outerGapLeft;
    c.outerGapRight = self.outerGapRight;
    c.edgeSpacing = self.edgeSpacing;
    c.indicatorStyle = self.indicatorStyle;
    c.indicatorColorR = self.indicatorColorR;
    c.indicatorColorG = self.indicatorColorG;
    c.indicatorColorB = self.indicatorColorB;
    c.indicatorOpacity = self.indicatorOpacity;
    c.indicatorWidth = self.indicatorWidth;
    c.indicatorThickness = self.indicatorThickness;
    c.indicatorOffset = self.indicatorOffset;
    c.indicatorCornerRadius = self.indicatorCornerRadius;
    c.indicatorAutoCornerRadius = self.indicatorAutoCornerRadius;

    c.animationsEnabled = self.animationsEnabled;
    c.animationDuration = self.animationDuration;
    c.animationSpeed = self.animationSpeed;
    c.autoRefreshRate = self.autoRefreshRate;
    c.manualRefreshRate = self.manualRefreshRate;
    c.animationStyle = self.animationStyle;
    c.springStiffness = self.springStiffness;
    c.springDamping = self.springDamping;
    c.reducedMotion = self.reducedMotion;
    c.deferFocusActivation = self.deferFocusActivation;

    c.titleBarDragEnabled = self.titleBarDragEnabled;
    c.dragModifier = self.dragModifier;
    c.rearrangeModifier = self.rearrangeModifier;
    c.gestureFingers = self.gestureFingers;
    c.gestureSensitivity = self.gestureSensitivity;
    c.gestureMomentum = self.gestureMomentum;
    c.naturalScrolling = self.naturalScrolling;

    c.shortcuts = [self.shortcuts copyWithZone:zone];
    c.f18Action = self.f18Action;
    c.f19Action = self.f19Action;
    c.mouseButton4Action = self.mouseButton4Action;
    c.mouseButton5Action = self.mouseButton5Action;
    return c;
}

- (NSDictionary<NSString *, id> *)toDictionary {
    return @{
        @"tilingEnabled": @(self.tilingEnabled),
        @"launchAtLogin": @(self.launchAtLogin),
        @"defaultWindowWidth": @(self.defaultWindowWidth),
        @"maximizeWidthPercent": @(self.maximizeWidthPercent),
        @"widthPresets": self.widthPresets ?: @[@(0.382), @(0.5), @(0.618), @(1.0)],
        @"heightPresets": self.heightPresets ?: @[@(0.382), @(0.5), @(0.618)],
        @"placementMode": @(self.placementMode),
        @"defaultFocusMode": @(self.defaultFocusMode),
        @"autoCenterNarrowStrip": @(self.autoCenterNarrowStrip),
        @"focusFollowsMouse": @(self.focusFollowsMouse),
        @"mouseFollowsFocus": @(self.mouseFollowsFocus),
        @"infiniteLoop": @(self.infiniteLoop),
        @"excludedApps": self.excludedApps ?: @[],

        @"innerGap": @(self.innerGap),
        @"outerGapTop": @(self.outerGapTop),
        @"outerGapBottom": @(self.outerGapBottom),
        @"outerGapLeft": @(self.outerGapLeft),
        @"outerGapRight": @(self.outerGapRight),
        @"edgeSpacing": @(self.edgeSpacing),
        @"indicatorStyle": @(self.indicatorStyle),
        @"indicatorColorR": @(self.indicatorColorR),
        @"indicatorColorG": @(self.indicatorColorG),
        @"indicatorColorB": @(self.indicatorColorB),
        @"indicatorOpacity": @(self.indicatorOpacity),
        @"indicatorWidth": @(self.indicatorWidth),
        @"indicatorThickness": @(self.indicatorThickness),
        @"indicatorOffset": @(self.indicatorOffset),
        @"indicatorCornerRadius": @(self.indicatorCornerRadius),
        @"indicatorAutoCornerRadius": @(self.indicatorAutoCornerRadius),

        @"animationsEnabled": @(self.animationsEnabled),
        @"animationDuration": @(self.animationDuration),
        @"animationSpeed": @(self.animationSpeed),
        @"autoRefreshRate": @(self.autoRefreshRate),
        @"manualRefreshRate": @(self.manualRefreshRate),
        @"animationStyle": @(self.animationStyle),
        @"springStiffness": @(self.springStiffness),
        @"springDamping": @(self.springDamping),
        @"reducedMotion": @(self.reducedMotion),
        @"deferFocusActivation": @(self.deferFocusActivation),

        @"titleBarDragEnabled": @(self.titleBarDragEnabled),
        @"dragModifier": @(self.dragModifier),
        @"rearrangeModifier": @(self.rearrangeModifier),
        @"gestureFingers": @(self.gestureFingers),
        @"gestureSensitivity": @(self.gestureSensitivity),
        @"gestureMomentum": @(self.gestureMomentum),
        @"naturalScrolling": @(self.naturalScrolling),

        @"shortcuts": self.shortcuts ?: @{},
        @"f18Action": [PDConfig actionNameForAction:self.f18Action],
        @"f19Action": [PDConfig actionNameForAction:self.f19Action],
        @"mouseButton4Action": [PDConfig actionNameForAction:self.mouseButton4Action],
        @"mouseButton5Action": [PDConfig actionNameForAction:self.mouseButton5Action],
    };
}

+ (instancetype)fromDictionary:(NSDictionary<NSString *, id> *)d {
    PDConfig *c = [self defaultConfig];
    if (![d isKindOfClass:[NSDictionary class]]) return c;

    #define LOAD_BOOL(k, prop) if (d[k] != nil) c.prop = [d[k] boolValue]
    #define LOAD_DBL(k, prop)  if (d[k] != nil) c.prop = [d[k] doubleValue]
    #define LOAD_INT(k, prop)  if (d[k] != nil) c.prop = [d[k] integerValue]

    LOAD_BOOL(@"tilingEnabled", tilingEnabled);
    LOAD_BOOL(@"launchAtLogin", launchAtLogin);
    LOAD_DBL(@"defaultWindowWidth", defaultWindowWidth);
    LOAD_DBL(@"maximizeWidthPercent", maximizeWidthPercent);
    if ([d[@"widthPresets"] isKindOfClass:[NSArray class]] && [d[@"widthPresets"] count] > 0) {
        c.widthPresets = d[@"widthPresets"];
    }
    if ([d[@"heightPresets"] isKindOfClass:[NSArray class]] && [d[@"heightPresets"] count] > 0) {
        c.heightPresets = d[@"heightPresets"];
    }
    LOAD_INT(@"placementMode", placementMode);
    LOAD_INT(@"defaultFocusMode", defaultFocusMode);
    LOAD_BOOL(@"autoCenterNarrowStrip", autoCenterNarrowStrip);
    LOAD_BOOL(@"focusFollowsMouse", focusFollowsMouse);
    LOAD_BOOL(@"mouseFollowsFocus", mouseFollowsFocus);
    LOAD_BOOL(@"infiniteLoop", infiniteLoop);
    if ([d[@"excludedApps"] isKindOfClass:[NSArray class]]) {
        c.excludedApps = d[@"excludedApps"];
    }

    LOAD_DBL(@"innerGap", innerGap);
    LOAD_DBL(@"outerGapTop", outerGapTop);
    LOAD_DBL(@"outerGapBottom", outerGapBottom);
    LOAD_DBL(@"outerGapLeft", outerGapLeft);
    LOAD_DBL(@"outerGapRight", outerGapRight);
    LOAD_DBL(@"edgeSpacing", edgeSpacing);
    LOAD_INT(@"indicatorStyle", indicatorStyle);
    LOAD_DBL(@"indicatorColorR", indicatorColorR);
    LOAD_DBL(@"indicatorColorG", indicatorColorG);
    LOAD_DBL(@"indicatorColorB", indicatorColorB);
    LOAD_DBL(@"indicatorOpacity", indicatorOpacity);
    LOAD_DBL(@"indicatorWidth", indicatorWidth);
    LOAD_DBL(@"indicatorThickness", indicatorThickness);
    LOAD_DBL(@"indicatorOffset", indicatorOffset);
    LOAD_DBL(@"indicatorCornerRadius", indicatorCornerRadius);
    LOAD_BOOL(@"indicatorAutoCornerRadius", indicatorAutoCornerRadius);

    LOAD_BOOL(@"animationsEnabled", animationsEnabled);
    LOAD_DBL(@"animationDuration", animationDuration);
    LOAD_DBL(@"animationSpeed", animationSpeed);
    LOAD_BOOL(@"autoRefreshRate", autoRefreshRate);
    LOAD_INT(@"manualRefreshRate", manualRefreshRate);
    LOAD_INT(@"animationStyle", animationStyle);
    LOAD_DBL(@"springStiffness", springStiffness);
    LOAD_DBL(@"springDamping", springDamping);
    LOAD_BOOL(@"reducedMotion", reducedMotion);
    LOAD_BOOL(@"deferFocusActivation", deferFocusActivation);

    LOAD_BOOL(@"titleBarDragEnabled", titleBarDragEnabled);
    LOAD_INT(@"dragModifier", dragModifier);
    LOAD_INT(@"rearrangeModifier", rearrangeModifier);
    LOAD_INT(@"gestureFingers", gestureFingers);
    LOAD_DBL(@"gestureSensitivity", gestureSensitivity);
    LOAD_BOOL(@"gestureMomentum", gestureMomentum);
    LOAD_BOOL(@"naturalScrolling", naturalScrolling);

    if ([d[@"shortcuts"] isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *merged = [[self defaultShortcuts] mutableCopy];
        [merged addEntriesFromDictionary:d[@"shortcuts"]];
        c.shortcuts = [merged copy];
    }
    if ([d[@"f18Action"] isKindOfClass:[NSString class]]) {
        c.f18Action = [self actionForName:d[@"f18Action"]];
    }
    if ([d[@"f19Action"] isKindOfClass:[NSString class]]) {
        c.f19Action = [self actionForName:d[@"f19Action"]];
    }
    if ([d[@"mouseButton4Action"] isKindOfClass:[NSString class]]) {
        c.mouseButton4Action = [self actionForName:d[@"mouseButton4Action"]];
    }
    if ([d[@"mouseButton5Action"] isKindOfClass:[NSString class]]) {
        c.mouseButton5Action = [self actionForName:d[@"mouseButton5Action"]];
    }

    #undef LOAD_BOOL
    #undef LOAD_DBL
    #undef LOAD_INT
    return c;
}

+ (NSDictionary<NSString *, NSNumber *> *)nameToActionMap {
    static NSDictionary<NSString *, NSNumber *> *map = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        map = @{
            @"none":                 @(PDActionNone),
            @"focus_left":           @(PDActionFocusLeft),
            @"focus_right":          @(PDActionFocusRight),
            @"focus_up":             @(PDActionFocusUp),
            @"focus_down":           @(PDActionFocusDown),
            @"focus_first":          @(PDActionFocusFirst),
            @"focus_last":           @(PDActionFocusLast),
            @"swap_left":            @(PDActionSwapLeft),
            @"swap_right":           @(PDActionSwapRight),
            @"swap_up":              @(PDActionSwapUp),
            @"swap_down":            @(PDActionSwapDown),
            @"center_window":        @(PDActionCenterWindow),
            @"anchor_left":          @(PDActionAnchorLeft),
            @"anchor_right":         @(PDActionAnchorRight),
            @"full_width":           @(PDActionToggleFullWidth),
            @"cycle_width":          @(PDActionCycleWidth),
            @"reverse_cycle_width":  @(PDActionReverseCycleWidth),
            @"increase_width":       @(PDActionIncreaseWidth),
            @"decrease_width":       @(PDActionDecreaseWidth),
            @"slurp_in":             @(PDActionSlurpIn),
            @"barf_out":             @(PDActionBarfOut),
            @"barf_out_active":      @(PDActionBarfActive),
            @"toggle_stack":         @(PDActionToggleStack),
            @"toggle_floating":      @(PDActionToggleFloating),
            @"toggle_scratch_window":@(PDActionToggleScratchWindow),
            @"toggle_scratch_layer": @(PDActionToggleScratchLayer),
            @"switch_focus_mode":    @(PDActionSwitchFocusMode),
            @"switch_open_position": @(PDActionSwitchOpenPosition),
            @"cycle_height":         @(PDActionCycleHeight),
            @"reverse_cycle_height": @(PDActionReverseCycleHeight),
            @"increase_height":      @(PDActionIncreaseHeight),
            @"decrease_height":      @(PDActionDecreaseHeight),
            @"focus_previous_mru":   @(PDActionFocusPreviousMRU),
            @"focus_linear_next":    @(PDActionFocusLinearNext),
            @"focus_linear_prev":    @(PDActionFocusLinearPrev),
            @"switch_space_l":       @(PDActionSwitchSpaceLeft),
            @"switch_space_r":       @(PDActionSwitchSpaceRight),
            @"switch_space_1":       @(PDActionSwitchSpace1),
            @"switch_space_2":       @(PDActionSwitchSpace2),
            @"switch_space_3":       @(PDActionSwitchSpace3),
            @"switch_space_4":       @(PDActionSwitchSpace4),
            @"switch_space_5":       @(PDActionSwitchSpace5),
            @"switch_space_6":       @(PDActionSwitchSpace6),
            @"switch_space_7":       @(PDActionSwitchSpace7),
            @"switch_space_8":       @(PDActionSwitchSpace8),
            @"switch_space_9":       @(PDActionSwitchSpace9),
            @"move_window_1":        @(PDActionMoveWindowToSpace1),
            @"move_window_2":        @(PDActionMoveWindowToSpace2),
            @"move_window_3":        @(PDActionMoveWindowToSpace3),
            @"move_window_4":        @(PDActionMoveWindowToSpace4),
            @"move_window_5":        @(PDActionMoveWindowToSpace5),
            @"move_window_6":        @(PDActionMoveWindowToSpace6),
            @"move_window_7":        @(PDActionMoveWindowToSpace7),
            @"move_window_8":        @(PDActionMoveWindowToSpace8),
            @"move_window_9":        @(PDActionMoveWindowToSpace9),
            @"move_window_l":        @(PDActionMoveWindowScreenLeft),
            @"move_window_r":        @(PDActionMoveWindowScreenRight),
            @"retile_space":         @(PDActionRetileSpace),
            @"toggle_tiling":        @(PDActionToggleTiling),
        };
    });
    return map;
}

+ (PDAction)actionForName:(NSString *)name {
    NSNumber *n = [self nameToActionMap][name];
    return n ? (PDAction)n.integerValue : PDActionNone;
}

+ (NSString *)actionNameForAction:(PDAction)action {
    NSDictionary<NSString *, NSNumber *> *map = [self nameToActionMap];
    for (NSString *key in map) {
        if (map[key].integerValue == action) return key;
    }
    return @"none";
}

+ (NSString *)displayTitleForAction:(PDAction)action {
    switch (action) {
        case PDActionNone:                  return @"Disabled";
        case PDActionFocusLeft:             return @"Focus Left";
        case PDActionFocusRight:            return @"Focus Right";
        case PDActionFocusUp:               return @"Focus Up";
        case PDActionFocusDown:             return @"Focus Down";
        case PDActionFocusFirst:            return @"Focus First Window";
        case PDActionFocusLast:             return @"Focus Last Window";
        case PDActionSwapLeft:              return @"Move Window Left";
        case PDActionSwapRight:             return @"Move Window Right";
        case PDActionSwapUp:                return @"Move Window Up";
        case PDActionSwapDown:              return @"Move Window Down";
        case PDActionCenterWindow:          return @"Center Window";
        case PDActionAnchorLeft:            return @"Align Window Left";
        case PDActionAnchorRight:           return @"Align Window Right";
        case PDActionToggleFullWidth:       return @"Toggle Full Width";
        case PDActionCycleWidth:            return @"Cycle Window Width";
        case PDActionReverseCycleWidth:     return @"Reverse Cycle Width";
        case PDActionIncreaseWidth:         return @"Increase Width";
        case PDActionDecreaseWidth:         return @"Decrease Width";
        case PDActionSlurpIn:               return @"Slurp Neighbor into Column";
        case PDActionBarfOut:               return @"Barf Bottom Window Out";
        case PDActionBarfActive:            return @"Barf Active Window Out";
        case PDActionToggleStack:           return @"Toggle Accordion Stack";
        case PDActionToggleFloating:        return @"Attach / Detach Scratch Window";
        case PDActionToggleScratchWindow:   return @"Toggle Recent Scratch Window";
        case PDActionToggleScratchLayer:    return @"Show / Hide All Scratch Windows";
        case PDActionSwitchFocusMode:       return @"Switch Focus Mode (Default / Center / Edge)";
        case PDActionSwitchOpenPosition:    return @"Switch New Window Open Position";
        case PDActionCycleHeight:           return @"Cycle Split Window Height";
        case PDActionReverseCycleHeight:    return @"Reverse Cycle Split Height";
        case PDActionIncreaseHeight:        return @"Increase Split Window Height";
        case PDActionDecreaseHeight:        return @"Decrease Split Window Height";
        case PDActionFocusPreviousMRU:      return @"Switch to Previously Focused Window";
        case PDActionFocusLinearNext:       return @"Focus Next Window (Linear)";
        case PDActionFocusLinearPrev:       return @"Focus Previous Window (Linear)";
        case PDActionSwitchSpaceLeft:       return @"Previous Space";
        case PDActionSwitchSpaceRight:      return @"Next Space";
        case PDActionSwitchSpace1:          return @"Switch to Space 1";
        case PDActionSwitchSpace2:          return @"Switch to Space 2";
        case PDActionSwitchSpace3:          return @"Switch to Space 3";
        case PDActionSwitchSpace4:          return @"Switch to Space 4";
        case PDActionSwitchSpace5:          return @"Switch to Space 5";
        case PDActionSwitchSpace6:          return @"Switch to Space 6";
        case PDActionSwitchSpace7:          return @"Switch to Space 7";
        case PDActionSwitchSpace8:          return @"Switch to Space 8";
        case PDActionSwitchSpace9:          return @"Switch to Space 9";
        case PDActionMoveWindowToSpace1:    return @"Move Window to Space 1";
        case PDActionMoveWindowToSpace2:    return @"Move Window to Space 2";
        case PDActionMoveWindowToSpace3:    return @"Move Window to Space 3";
        case PDActionMoveWindowToSpace4:    return @"Move Window to Space 4";
        case PDActionMoveWindowToSpace5:    return @"Move Window to Space 5";
        case PDActionMoveWindowToSpace6:    return @"Move Window to Space 6";
        case PDActionMoveWindowToSpace7:    return @"Move Window to Space 7";
        case PDActionMoveWindowToSpace8:    return @"Move Window to Space 8";
        case PDActionMoveWindowToSpace9:    return @"Move Window to Space 9";
        case PDActionMoveWindowScreenLeft:  return @"Move Window to Left Display";
        case PDActionMoveWindowScreenRight: return @"Move Window to Right Display";
        case PDActionRetileSpace:           return @"Retile Current Space";
        case PDActionToggleTiling:          return @"Toggle Tiling On/Off";
    }
}

@end
