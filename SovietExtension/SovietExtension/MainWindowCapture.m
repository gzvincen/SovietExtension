#import "MainWindowCapture.h"
#import "RevokeForward.h"
#import <CoreGraphics/CoreGraphics.h>
#include <unistd.h>

static NSString *const YMCaptureAccounts = @"kMainWindowCapture.SOVIET";

// 只查询本进程已持有的 NSWindow。Core Graphics 的数组元素是原始窗口编号。
static NSDictionary *YMWindowInfo(NSWindow *window) {
    NSInteger number = window.windowNumber;
    if (number <= 0 || number > UINT32_MAX) return nil;
    const void *value = (const void *)(uintptr_t)number;
    CFArrayRef ids = CFArrayCreate(NULL, &value, 1, NULL);
    if (!ids) return nil;
    NSArray *list = CFBridgingRelease(CGWindowListCreateDescriptionFromArray(ids));
    CFRelease(ids);
    NSDictionary *info = list.firstObject;
    if ([info[(__bridge NSString *)kCGWindowOwnerPID] intValue] != getpid() ||
        [info[(__bridge NSString *)kCGWindowNumber] integerValue] != number) return nil;
    return info;
}

static BOOL YMAppTitle(NSString *title) {
    return [title isEqualToString:@"Weixin"] || [title isEqualToString:@"WeChat"] ||
           [title isEqualToString:@"微信"];
}

// 登录窗口也使用应用标题。排除小窗口、子窗口和浮层。不要依赖 Qt 的私有窗口类名。
static NSWindow *YMChatMainWindow(void) {
    NSWindow *found = nil;
    for (NSWindow *window in NSApp.windows) {
        NSSize size = window.frame.size;
        if (size.width <= 420 || size.height <= 380 || window.isMiniaturized ||
            window.isSheet || window.parentWindow || !window.isVisible) continue;
        NSDictionary *info = YMWindowInfo(window);
        if (!info || [info[(__bridge NSString *)kCGWindowLayer] integerValue] != 0) continue;
        if (![window.frameAutosaveName isEqualToString:@"mainWindow"] &&
            !YMAppTitle(window.title) && !YMAppTitle(info[(__bridge NSString *)kCGWindowName])) continue;
        if (found) return nil;
        found = window;
    }
    return found;
}

static NSNumber *YMSharing(NSWindow *window) {
    return YMWindowInfo(window)[(__bridge NSString *)kCGWindowSharingState];
}

@implementation YMMainWindowCapture {
    NSUserDefaults *_defaults;
    __weak NSWindow *_modified;
    NSTimer *_timer;
}

- (instancetype)initWithDefaults:(NSUserDefaults *)defaults {
    if ((self = [super init])) {
        _defaults = defaults;
        [self updateMonitoring];
    }
    return self;
}

- (BOOL)enabledForAccount:(NSString *)account {
    return account.length && [[_defaults dictionaryForKey:YMCaptureAccounts][account] boolValue];
}

- (void)restore {
    NSWindow *window = _modified;
    _modified = nil;
    if (window && [YMSharing(window) isEqual:@(kCGWindowSharingReadOnly)]) {
        window.sharingType = NSWindowSharingNone;
    }
}

- (BOOL)applyToWindow:(NSWindow *)window {
    if (_modified != window) [self restore];
    if (!window) return NO;
    NSNumber *state = YMSharing(window);
    if ([state isEqual:@(kCGWindowSharingReadOnly)]) return YES;
    if (![state isEqual:@(kCGWindowSharingNone)]) return NO;
    window.sharingType = NSWindowSharingReadOnly;
    _modified = window;
    // 窗口服务器的实际共享状态决定截图结果，不能只看 AppKit 属性。
    return [YMSharing(window) isEqual:@(kCGWindowSharingReadOnly)];
}

- (void)refresh {
    NSWindow *window = YMChatMainWindow();
    if (window && [self enabledForAccount:YMVerifiedWeChatAccount()]) {
        [self applyToWindow:window];
    } else {
        [self restore];
    }
}

- (void)windowChanged:(NSNotification *)note {
    if (_timer) [self refresh];
}

- (void)updateMonitoring {
    if (![_defaults dictionaryForKey:YMCaptureAccounts].count) {
        [_timer invalidate];
        _timer = nil;
        [NSNotificationCenter.defaultCenter removeObserver:self];
        [self restore];
        return;
    }
    if (_timer) return;

    // 微信可能在登录完成后异步重设同一窗口的共享状态，不一定产生窗口切换通知。
    __weak typeof(self) weakSelf = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:2 repeats:YES block:^(__unused NSTimer *timer) {
        [weakSelf refresh];
    }];
    _timer.tolerance = 0.3;
    for (NSString *name in @[NSWindowDidBecomeMainNotification, NSApplicationDidBecomeActiveNotification,
                             NSWindowDidDeminiaturizeNotification]) {
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(windowChanged:)
                                                  name:name object:nil];
    }
    [self refresh];
}

- (BOOL)setEnabled:(BOOL)enabled forAccount:(NSString *)account {
    if (!account.length || ![account isEqualToString:YMVerifiedWeChatAccount()]) return NO;
    if (enabled && ![self applyToWindow:YMChatMainWindow()]) {
        [self restore];
        return NO;
    }
    NSMutableDictionary *accounts = [[_defaults dictionaryForKey:YMCaptureAccounts] mutableCopy]
                                    ?: [NSMutableDictionary dictionary];
    if (enabled) accounts[account] = @YES;
    else {
        [accounts removeObjectForKey:account];
        [self restore];
    }
    if (accounts.count) [_defaults setObject:accounts forKey:YMCaptureAccounts];
    else [_defaults removeObjectForKey:YMCaptureAccounts];
    [self updateMonitoring];
    return YES;
}

- (void)dealloc {
    [_timer invalidate];
    [self restore];
}
@end
