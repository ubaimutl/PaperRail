#import "PDConflictDetector.h"
#import <Cocoa/Cocoa.h>
#import <sys/sysctl.h>

@implementation PDConflictInfo
@end

@implementation PDConflictDetector

+ (BOOL)hammerspoonConfigMentionsPaperWM {
    NSString *initPath = [NSHomeDirectory() stringByAppendingPathComponent:@".hammerspoon/init.lua"];
    NSString *contents = [NSString stringWithContentsOfFile:initPath encoding:NSUTF8StringEncoding error:nil];
    if (!contents) return NO;
    return [contents rangeOfString:@"PaperWM" options:NSCaseInsensitiveSearch].location != NSNotFound;
}

+ (NSArray<PDConflictInfo *> *)detectActiveConflicts {
    NSMutableArray<PDConflictInfo *> *conflicts = [NSMutableArray array];
    NSMutableSet<NSNumber *> *seenPids = [NSMutableSet set];

    for (NSRunningApplication *app in [[NSWorkspace sharedWorkspace] runningApplications]) {
        NSString *bid = app.bundleIdentifier ?: @"";
        NSString *name = app.localizedName ?: @"";
        if ([bid isEqualToString:@"org.hammerspoon.Hammerspoon"] || [name isEqualToString:@"Hammerspoon"]) {
            PDConflictInfo *info = [[PDConflictInfo alloc] init];
            info.name = @"Hammerspoon";
            info.pid = app.processIdentifier;
            info.detail = [self hammerspoonConfigMentionsPaperWM]
                ? @"Hammerspoon is running and ~/.hammerspoon/init.lua references PaperWM.spoon."
                : @"Hammerspoon is running and may manage window positions.";
            [conflicts addObject:info];
            [seenPids addObject:@(app.processIdentifier)];
        } else if ([bid isEqualToString:@"bobko.aerospace"] || [name isEqualToString:@"AeroSpace"]) {
            PDConflictInfo *info = [[PDConflictInfo alloc] init];
            info.name = @"AeroSpace";
            info.pid = app.processIdentifier;
            info.detail = @"AeroSpace tiling window manager is running.";
            [conflicts addObject:info];
            [seenPids addObject:@(app.processIdentifier)];
        } else if ([name.lowercaseString isEqualToString:@"amethyst"] || [bid containsString:@"Amethyst"]) {
            PDConflictInfo *info = [[PDConflictInfo alloc] init];
            info.name = @"Amethyst";
            info.pid = app.processIdentifier;
            info.detail = @"Amethyst tiling window manager is running.";
            [conflicts addObject:info];
            [seenPids addObject:@(app.processIdentifier)];
        }
    }

    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0 };
    size_t bufSize = 0;
    if (sysctl(mib, 4, NULL, &bufSize, NULL, 0) == 0 && bufSize > 0) {
        bufSize += bufSize / 8;
        struct kinfo_proc *procs = (struct kinfo_proc *)malloc(bufSize);
        if (procs) {
            if (sysctl(mib, 4, procs, &bufSize, NULL, 0) == 0) {
                size_t count = bufSize / sizeof(struct kinfo_proc);
                for (size_t i = 0; i < count; i++) {
                    pid_t pid = procs[i].kp_proc.p_pid;
                    if (pid <= 1 || [seenPids containsObject:@(pid)]) continue;
                    const char *comm = procs[i].kp_proc.p_comm;
                    if (strcmp(comm, "rift") == 0) {
                        PDConflictInfo *info = [[PDConflictInfo alloc] init];
                        info.name = @"Rift";
                        info.pid = pid;
                        info.detail = @"Rift tiling window manager daemon is running.";
                        [conflicts addObject:info];
                        [seenPids addObject:@(pid)];
                    } else if (strcmp(comm, "yabai") == 0) {
                        PDConflictInfo *info = [[PDConflictInfo alloc] init];
                        info.name = @"yabai";
                        info.pid = pid;
                        info.detail = @"yabai tiling window manager daemon is running.";
                        [conflicts addObject:info];
                        [seenPids addObject:@(pid)];
                    }
                }
            }
            free(procs);
        }
    }

    return [conflicts copy];
}

@end
