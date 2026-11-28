#ifndef PDWindowWatcher_h
#define PDWindowWatcher_h

#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
#import "PDAXWorker.h"
#import "PDTypes.h"

NS_ASSUME_NONNULL_BEGIN

@protocol PDWindowWatcherDelegate <NSObject>
- (void)watcherDidDiscoverWindow:(PDManagedWindow *)window onSpaceID:(uint64_t)spaceID;
- (void)watcherDidFocusWindow:(PDManagedWindow *)window onSpaceID:(uint64_t)spaceID;
- (void)watcherDidDestroyWindowID:(CGWindowID)windowID;
- (void)watcherDidEnterFullScreenWithWindowID:(CGWindowID)windowID;
- (void)watcherDidUserMoveOrResizeWindow:(PDManagedWindow *)window newFrame:(CGRect)frame;
- (void)watcherDidChangeActiveSpace:(uint64_t)spaceID;
- (void)watcherDidChangeScreens;
- (void)watcherDidTerminatePID:(pid_t)pid;
@end

@interface PDWindowWatcher : NSObject

@property (nonatomic, weak, nullable) id<PDWindowWatcherDelegate> delegate;
@property (nonatomic, readonly) BOOL isRunning;

@property (nonatomic, copy, nullable) BOOL (^shouldDeferReconcile)(void);

- (void)startWithConfig:(PDConfig *)config;
- (void)updateConfig:(PDConfig *)config;
- (void)stop;

- (void)scanAllWindows;

- (nullable PDManagedWindow *)windowForID:(CGWindowID)wid;
- (NSArray<PDManagedWindow *> *)allTrackedWindows;
- (nullable PDManagedWindow *)currentlyFocusedWindow;

- (BOOL)isExcludedBundleID:(NSString *)bundleID appName:(NSString *)appName;

- (void)raiseBuriedNonTiledWindowsWithTiledIDs:(NSSet<NSNumber *> *)tiledIDs;

- (NSArray<NSDictionary *> *)buriedOverlayTargetsWithFloatingIDs:(NSSet<NSNumber *> *)floatingIDs
                                                tiledWindowIDs:(NSSet<NSNumber *> *)tiledIDs
                                                focusedWindowID:(CGWindowID)focusedWID;

- (BOOL)isPointInDraggableTitleBar:(CGPoint)pt ofWindow:(PDManagedWindow *)window;

@end

NS_ASSUME_NONNULL_END

#endif
