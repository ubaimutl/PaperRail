#ifndef PDFocusIndicator_h
#define PDFocusIndicator_h

#import <Cocoa/Cocoa.h>
#import <CoreGraphics/CoreGraphics.h>
#import "PDTypes.h"

NS_ASSUME_NONNULL_BEGIN

@interface PDFocusIndicator : NSObject

+ (instancetype)shared;

- (void)applyConfig:(PDConfig *)config;
- (void)updateVisible:(BOOL)visible cgFrame:(CGRect)cgFrame targetWindowID:(CGWindowID)windowID;
- (void)hide;

@end

NS_ASSUME_NONNULL_END

#endif
