#import "PDLuaBridge.h"
#import "PDTilingEngine.h"
#import <os/log.h>

#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"

static int pd_lua_perform(lua_State *L) {
    const char *name = luaL_checkstring(L, 1);
    if (name) {
        NSString *actionName = [NSString stringWithUTF8String:name];
        PDAction act = [PDConfig actionForName:actionName];
        if (act != PDActionNone) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [[PDTilingEngine shared] performAction:act];
            });
            lua_pushboolean(L, 1);
            return 1;
        }
    }
    lua_pushboolean(L, 0);
    return 1;
}

static int pd_lua_log(lua_State *L) {
    const char *msg = luaL_checkstring(L, 1);
    if (msg) {
        os_log_info(OS_LOG_DEFAULT, "PaperRail Lua: %{private}s", msg);
    }
    return 0;
}

@implementation PDLuaBridge

+ (instancetype)shared {
    static PDLuaBridge *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[PDLuaBridge alloc] init];
    });
    return instance;
}

- (void)applyPaperWMTableFromLuaState:(lua_State *)L tableIndex:(int)idx intoConfig:(PDConfig *)config importedList:(NSMutableArray<NSString *> *)imported {
    if (!lua_istable(L, idx)) return;
    int absIdx = lua_absindex(L, idx);

    lua_getfield(L, absIdx, "window_gap");
    if (lua_isnumber(L, -1)) {
        double g = lua_tonumber(L, -1);
        config.innerGap = g;
        config.outerGapTop = g;
        config.outerGapBottom = g;
        config.outerGapLeft = g;
        config.outerGapRight = g;
        [imported addObject:[NSString stringWithFormat:@"window_gap = %.0f", g]];
    } else if (lua_istable(L, -1)) {
        lua_getfield(L, -1, "top");    if (lua_isnumber(L, -1)) config.outerGapTop = lua_tonumber(L, -1);    lua_pop(L, 1);
        lua_getfield(L, -1, "bottom"); if (lua_isnumber(L, -1)) config.outerGapBottom = lua_tonumber(L, -1); lua_pop(L, 1);
        lua_getfield(L, -1, "left");   if (lua_isnumber(L, -1)) config.outerGapLeft = lua_tonumber(L, -1);   lua_pop(L, 1);
        lua_getfield(L, -1, "right");  if (lua_isnumber(L, -1)) config.outerGapRight = lua_tonumber(L, -1);  lua_pop(L, 1);
        config.innerGap = (config.outerGapLeft + config.outerGapRight) * 0.5;
        [imported addObject:[NSString stringWithFormat:@"window_gap = {t=%.0f, b=%.0f, l=%.0f, r=%.0f}",
                             config.outerGapTop, config.outerGapBottom, config.outerGapLeft, config.outerGapRight]];
    }
    lua_pop(L, 1);

    lua_getfield(L, absIdx, "default_width");
    if (lua_isnumber(L, -1)) {
        double w = lua_tonumber(L, -1);
        if (w >= 0.15 && w <= 1.0) {
            config.defaultWindowWidth = w;
            [imported addObject:[NSString stringWithFormat:@"default_width = %.2f", w]];
        }
    }
    lua_pop(L, 1);

    lua_getfield(L, absIdx, "window_ratios");
    if (lua_istable(L, -1)) {
        NSMutableArray<NSNumber *> *ratios = [NSMutableArray array];
        lua_Integer len = luaL_len(L, -1);
        for (lua_Integer i = 1; i <= len; i++) {
            lua_geti(L, -1, i);
            if (lua_isnumber(L, -1)) {
                double r = lua_tonumber(L, -1);
                if (r > 0.1 && r <= 1.0) [ratios addObject:@(r)];
            }
            lua_pop(L, 1);
        }
        if (ratios.count > 0) {
            config.widthPresets = [ratios copy];
            [imported addObject:[NSString stringWithFormat:@"window_ratios (%lu presets)", (unsigned long)ratios.count]];
        }
    }
    lua_pop(L, 1);

    lua_getfield(L, absIdx, "screen_margin");
    if (lua_isnumber(L, -1)) {
        config.edgeSpacing = fmax(1.0, lua_tonumber(L, -1));
        [imported addObject:[NSString stringWithFormat:@"screen_margin = %.0f", config.edgeSpacing]];
    }
    lua_pop(L, 1);

    lua_getfield(L, absIdx, "swipe_fingers");
    if (lua_isinteger(L, -1)) {
        NSInteger f = (NSInteger)lua_tointeger(L, -1);
        if (f == 0 || f == 3 || f == 4) {
            config.gestureFingers = f;
            [imported addObject:[NSString stringWithFormat:@"swipe_fingers = %ld", (long)f]];
        }
    }
    lua_pop(L, 1);

    lua_getfield(L, absIdx, "swipe_gain");
    if (lua_isnumber(L, -1)) {
        config.gestureSensitivity = fmax(0.2, fmin(4.0, lua_tonumber(L, -1)));
        [imported addObject:[NSString stringWithFormat:@"swipe_gain = %.2f", config.gestureSensitivity]];
    }
    lua_pop(L, 1);

    lua_getfield(L, absIdx, "infinite_loop_window");
    if (lua_isboolean(L, -1)) {
        config.infiniteLoop = lua_toboolean(L, -1) != 0;
        [imported addObject:[NSString stringWithFormat:@"infinite_loop_window = %@", config.infiniteLoop ? @"true" : @"false"]];
    }
    lua_pop(L, 1);
}

- (BOOL)loadUserLuaScriptAtPath:(NSString *)path intoConfig:(PDConfig *)config error:(NSError **)error {
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        return YES;
    }

    lua_State *L = luaL_newstate();
    if (!L) return NO;
    luaL_openlibs(L);

    lua_newtable(L);
    lua_pushcfunction(L, pd_lua_perform);
    lua_setfield(L, -2, "perform");
    lua_pushcfunction(L, pd_lua_log);
    lua_setfield(L, -2, "log");
    lua_newtable(L);
    lua_setfield(L, -2, "config");
    lua_setglobal(L, "paperrail");

    lua_newtable(L);
    lua_setglobal(L, "PaperWM");

    int status = luaL_dofile(L, path.UTF8String);
    if (status != LUA_OK) {
        const char *errStr = lua_tostring(L, -1);
        NSString *msg = errStr ? [NSString stringWithUTF8String:errStr] : @"Unknown Lua error";
        os_log_error(OS_LOG_DEFAULT, "PaperRail: Error loading PaperRail init.lua: %@", msg);
        if (error) {
            *error = [NSError errorWithDomain:@"dev.ubai.PaperRail.lua" code:status userInfo:@{ NSLocalizedDescriptionKey: msg }];
        }
        lua_close(L);
        return NO;
    }

    NSMutableArray<NSString *> *applied = [NSMutableArray array];
    lua_getglobal(L, "PaperWM");
    [self applyPaperWMTableFromLuaState:L tableIndex:-1 intoConfig:config importedList:applied];
    lua_pop(L, 1);

    lua_getglobal(L, "paperrail");
    if (lua_istable(L, -1)) {
        lua_getfield(L, -1, "config");
        [self applyPaperWMTableFromLuaState:L tableIndex:-1 intoConfig:config importedList:applied];
        lua_pop(L, 1);
    }
    lua_pop(L, 1);

    lua_close(L);
    return YES;
}

@end
