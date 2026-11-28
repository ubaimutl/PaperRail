#ifndef PDSkyLight_h
#define PDSkyLight_h

#import <Cocoa/Cocoa.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

@interface PDDisplayInfo : NSObject
@property (nonatomic, assign) CGDirectDisplayID displayID;
@property (nonatomic, copy) NSString *uuid;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) CGRect cgFrame;
@property (nonatomic, assign) CGRect cgVisibleFrame;
@property (nonatomic, assign) double backingScale;
@property (nonatomic, assign) double refreshRate;
@property (nonatomic, assign) BOOL hasLeftNeighbor;
@property (nonatomic, assign) BOOL hasRightNeighbor;
@property (nonatomic, strong, nullable) NSScreen *screen;
@end

@interface PDSkyLight : NSObject

+ (instancetype)shared;

@property (nonatomic, readonly) BOOL isAvailable;

- (uint64_t)activeSpaceID;

- (uint64_t)activeSpaceIDForDisplayUUID:(NSString *)uuid;

- (NSArray<NSNumber *> *)allUserSpaceIDs;

- (NSArray<NSNumber *> *)userSpaceIDsForDisplayUUID:(NSString *)uuid;

- (NSDictionary<NSNumber *, NSValue *> *)windowBoundsForWindowIDs:(NSArray<NSNumber *> *)windowIDs;

- (NSArray<NSNumber *> *)spaceIDsForWindowID:(CGWindowID)wid;

- (BOOL)isUserSpace:(uint64_t)spaceID;
- (double)cornerRadiusForWindowID:(CGWindowID)windowID;
- (BOOL)isFullScreenSpace:(uint64_t)spaceID;
- (uint64_t)adjacentSpaceTo:(uint64_t)spaceID offset:(NSInteger)offset;

- (nullable NSString *)displayUUIDForSpaceID:(uint64_t)spaceID;

- (BOOL)moveWindowID:(CGWindowID)wid toSpaceID:(uint64_t)spaceID;

- (void)invalidateCache;

- (NSArray<PDDisplayInfo *> *)displays;
- (nullable PDDisplayInfo *)displayInfoForUUID:(NSString *)uuid;
- (nullable PDDisplayInfo *)displayInfoForSpaceID:(uint64_t)spaceID;
- (nullable PDDisplayInfo *)displayInfoContainingCGPoint:(CGPoint)pt;
- (nullable PDDisplayInfo *)primaryDisplay;

+ (CGRect)cgRectFromAppKitRect:(NSRect)appKitRect;

+ (NSRect)appKitRectFromCGRect:(CGRect)cgRect;

@end

NS_ASSUME_NONNULL_END

#endif
