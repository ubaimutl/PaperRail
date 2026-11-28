#ifndef PDConflictDetector_h
#define PDConflictDetector_h

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PDConflictInfo : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *detail;
@property (nonatomic, assign) pid_t pid;
@end

@interface PDConflictDetector : NSObject

+ (NSArray<PDConflictInfo *> *)detectActiveConflicts;

+ (BOOL)hammerspoonConfigMentionsPaperWM;

@end

NS_ASSUME_NONNULL_END

#endif
