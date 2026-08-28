#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface KTHDylibItem : NSObject
@property(nonatomic, copy) NSString *name;
@property(nonatomic, copy) NSString *dylibName;
@property(nonatomic, copy) NSString *detail;
@property(nonatomic, copy) NSString *path;
@property(nonatomic, copy, nullable) NSString *iconPath;
@property(nonatomic, assign) BOOL available;
@property(nonatomic, assign) BOOL enabled;
@end

@interface KiraTweakHub : NSObject
+ (instancetype)sharedHub;
- (void)bootstrap;
- (void)showPanel;
- (void)rescan;
- (NSArray<KTHDylibItem *> *)items;
- (void)setPendingEnabled:(BOOL)enabled forItem:(KTHDylibItem *)item;
- (void)applyAndRequestRestart:(void (^)(BOOL success, NSString * _Nullable message))completion;
@end

NS_ASSUME_NONNULL_END
