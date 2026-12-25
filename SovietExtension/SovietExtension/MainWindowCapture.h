#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

// 只在主线程管理微信自己的主窗口，不读取图像或键盘事件。
@interface YMMainWindowCapture : NSObject
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults;
- (BOOL)enabledForAccount:(nullable NSString *)account;
- (BOOL)setEnabled:(BOOL)enabled forAccount:(NSString *)account;
- (void)refresh;
@end

NS_ASSUME_NONNULL_END
