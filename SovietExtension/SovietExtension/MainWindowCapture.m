#import "MainWindowCapture.h"
#import "RevokeForward.h"
#import <CoreGraphics/CoreGraphics.h>
#include <unistd.h>

static NSString *const YMCaptureAccounts = @"kMainWindowCapture.SOVIET";
static void *YMSharingContext = &YMSharingContext;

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

// 新窗口必须有主窗口标识。已确认的同一窗口可能暂时隐藏、最小化或改变标题。
static NSWindow *YMChatMainWindow(NSWindow *tracked) {
    NSWindow *found = nil;
    for (NSWindow *window in NSApp.windows) {
        NSSize size = window.frame.size;
        if (size.width <= 420 || size.height <= 380 || window.isSheet || window.parentWindow) continue;
        if (window != tracked && (window.isMiniaturized || !window.isVisible)) continue;
        NSDictionary *info = YMWindowInfo(window);
        if (!info || [info[(__bridge NSString *)kCGWindowLayer] integerValue] != 0) continue;
        if (window != tracked && ![window.frameAutosaveName isEqualToString:@"mainWindow"] &&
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
    __weak NSWindow *_tracked;
    NSString *_account;
    BOOL _restoreNone;
    BOOL _writing;
    BOOL _resetAfterWake;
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
    NSWindow *window = _tracked;
    _tracked = nil;
    _account = nil;
    [window removeObserver:self forKeyPath:@"sharingType" context:YMSharingContext];
    if (_restoreNone && window && [YMSharing(window) isEqual:@(kCGWindowSharingReadOnly)]) {
        window.sharingType = NSWindowSharingNone;
    }
    _restoreNone = NO;
    _resetAfterWake = NO;
}

- (BOOL)applyToWindow:(NSWindow *)window account:(NSString *)account reassert:(BOOL)reassert {
    if (!_tracked || _tracked != window || ![_account isEqualToString:account]) {
        [self restore];
        if (!window) return NO;
        _account = [account copy];
        _tracked = window;
        [window addObserver:self forKeyPath:@"sharingType" options:0 context:YMSharingContext];
        reassert = YES;
    }
    NSNumber *state = YMSharing(window);
    if (!state) return NO;
    if (window.sharingType == NSWindowSharingNone || [state isEqual:@(kCGWindowSharingNone)]) {
        _restoreNone = YES;
    } else if (!reassert && !_resetAfterWake && [state isEqual:@(kCGWindowSharingReadOnly)]) {
        return YES;
    }
    // 唤醒后即使窗口服务器仍返回只读标志，也要把设置重新提交给 AppKit。
    _writing = YES;
    @try {
        // 显示器重连后，同值赋值可能直接返回。仅在这类事件后重建一次共享状态。
        // 正常激活和定时检查不来回切换，避免影响正在进行的截图。
        if (_resetAfterWake && window.sharingType == NSWindowSharingReadOnly &&
            [state isEqual:@(kCGWindowSharingReadOnly)]) {
            window.sharingType = NSWindowSharingNone;
        }
        window.sharingType = NSWindowSharingReadOnly;
        _resetAfterWake = NO;
    } @finally {
        _writing = NO;
    }
    return window.sharingType == NSWindowSharingReadOnly &&
           [YMSharing(window) isEqual:@(kCGWindowSharingReadOnly)];
}

- (void)refreshReasserting:(BOOL)reassert {
    if (_writing || !_timer) return;
    NSString *account = YMVerifiedWeChatAccount();
    if (![self enabledForAccount:account]) {
        [self restore];
        return;
    }
    if (![_account isEqualToString:account]) [self restore];
    NSWindow *window = YMChatMainWindow(_tracked);
    if (window) {
        [self applyToWindow:window account:account reassert:reassert];
    } else {
        [self restore];
    }
}

- (void)refresh {
    [self refreshReasserting:NO];
}

- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object
                         change:(NSDictionary *)change context:(void *)context {
    if (context != YMSharingContext) {
        [super observeValueForKeyPath:path ofObject:object change:change context:context];
        return;
    }
    if (_writing || object != _tracked) return;
    // 区分微信主动恢复可读与插件的写入，关闭开关时尊重微信的最后一次选择。
    _restoreNone = _tracked.sharingType == NSWindowSharingNone;
    if (_restoreNone) [self refresh];
}

- (void)windowChanged:(NSNotification *)note {
    if ([note.name isEqualToString:NSWindowWillCloseNotification]) {
        if (note.object == _tracked) [self restore];
        return;
    }
    [self refreshReasserting:YES];
}

- (void)displayChanged:(NSNotification *)note {
    [self refreshReasserting:YES];
    // 屏幕唤醒通知可能先于显示配置恢复。合并同一轮通知，待显示配置稳定再检查一次。
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(afterDisplayChange) object:nil];
    [self performSelector:@selector(afterDisplayChange) withObject:nil afterDelay:0.6
                  inModes:@[NSRunLoopCommonModes]];
}

- (void)afterDisplayChange {
    _resetAfterWake = _tracked != nil;
    [self refreshReasserting:YES];
}

- (void)updateMonitoring {
    if (![_defaults dictionaryForKey:YMCaptureAccounts].count) {
        [_timer invalidate];
        _timer = nil;
        [NSNotificationCenter.defaultCenter removeObserver:self];
        [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
        [NSObject cancelPreviousPerformRequestsWithTarget:self];
        [self restore];
        return;
    }
    if (_timer) return;

    // 定时器仅兜底处理延迟登录、账号变化及丢失的窗口通知。
    __weak typeof(self) weakSelf = self;
    _timer = [NSTimer timerWithTimeInterval:2 repeats:YES block:^(__unused NSTimer *timer) {
        [weakSelf refresh];
    }];
    _timer.tolerance = 0.3;
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
    for (NSString *name in @[NSWindowDidBecomeMainNotification, NSApplicationDidBecomeActiveNotification,
                             NSWindowDidDeminiaturizeNotification, NSApplicationDidUnhideNotification,
                             NSWindowWillCloseNotification]) {
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(windowChanged:)
                                                  name:name object:nil];
    }
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(displayChanged:)
                                              name:NSApplicationDidChangeScreenParametersNotification object:nil];
    for (NSString *name in @[NSWorkspaceDidWakeNotification, NSWorkspaceScreensDidWakeNotification,
                             NSWorkspaceSessionDidBecomeActiveNotification]) {
        [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(displayChanged:)
                                                              name:name object:nil];
    }
    [self refresh];
}

- (BOOL)setEnabled:(BOOL)enabled forAccount:(NSString *)account {
    if (!account.length || ![account isEqualToString:YMVerifiedWeChatAccount()]) return NO;
    if (enabled && ![self applyToWindow:YMChatMainWindow(nil) account:account reassert:YES]) {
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
