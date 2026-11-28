#ifndef PDInputManager_h
#define PDInputManager_h

#import <Cocoa/Cocoa.h>
#import <CoreGraphics/CoreGraphics.h>
#import "PDTypes.h"

NS_ASSUME_NONNULL_BEGIN

@interface PDInputManager : NSObject

+ (instancetype)shared;

@property (nonatomic, readonly) BOOL isRunning;

@property (nonatomic, assign) BOOL recordingShortcut;

- (void)startWithConfig:(PDConfig *)config;
- (void)updateConfig:(PDConfig *)config;
- (void)stop;

+ (CGEventFlags)cgFlagsForDragModifier:(PDDragModifier)mod;

@end

NS_ASSUME_NONNULL_END

#endif
