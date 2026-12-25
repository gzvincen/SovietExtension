// 使用本进程的空白窗口和独立偏好域，不启动微信，不采集图像。
#import "MainWindowCapture.h"
#import "RevokeForward.h"
#include <assert.h>

static NSString *current;
NSString *YMVerifiedWeChatAccount(void) { return current; }

static NSWindow *fixture(Class cls, NSString *title, CGFloat width, CGFloat height) {
    NSWindow *window = [[cls alloc] initWithContentRect:NSMakeRect(-4000, -4000, width, height)
                                               styleMask:NSWindowStyleMaskBorderless
                                                 backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window.title = title;
    window.sharingType = NSWindowSharingNone;
    [window orderBack:nil];
    return window;
}

// 单独通过窗口列表确认 WindowServer 的状态，不使用生产代码中的读取函数。
static void check(NSWindow *window, CGWindowSharingType state) {
    NSArray *list = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionAll, kCGNullWindowID));
    for (NSDictionary *entry in list) {
        if ([entry[(__bridge NSString *)kCGWindowNumber] integerValue] == window.windowNumber) {
            NSNumber *actual = entry[(__bridge NSString *)kCGWindowSharingState];
            assert(actual && actual.unsignedIntValue == state);
            return;
        }
    }
    assert(!"Test window unavailable");
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        NSString *suite = [@"test.capture." stringByAppendingString:NSUUID.UUID.UUIDString];
        NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
        YMMainWindowCapture *controller = [[YMMainWindowCapture alloc] initWithDefaults:defaults];
        NSWindow *login = fixture(NSWindow.class, @"Weixin", 280, 380);
        NSWindow *settings = fixture(NSWindow.class, @"Settings", 640, 560);
        NSWindow *other = fixture(NSWindow.class, @"Document", 800, 700);
        assert(![controller setEnabled:YES forAccount:@"first"]);
        current = @"first";
        assert(![controller setEnabled:YES forAccount:current]);
        // Qt 主窗口可以由不同的 AppKit 窗口类型承载。
        NSWindow *main = fixture(NSPanel.class, @"Weixin", 1081, 788);
        check(main, kCGWindowSharingNone);
        assert(![controller enabledForAccount:current]);
        assert(![controller setEnabled:YES forAccount:@"second"]);
        assert([controller setEnabled:YES forAccount:current]);
        check(main, kCGWindowSharingReadOnly);
        for (NSWindow *window in @[login, settings, other]) check(window, kCGWindowSharingNone);

        // 客户端在登录后异步更新同一窗口。无切换通知时也应恢复用户的选择。
        main.sharingType = NSWindowSharingNone;
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:2.8]];
        check(main, kCGWindowSharingReadOnly);
        current = @"second";
        [controller refresh];
        check(main, kCGWindowSharingNone);
        assert(![controller enabledForAccount:current]);
        current = @"first";
        [controller refresh];
        check(main, kCGWindowSharingReadOnly);
        current = nil;
        [controller refresh];
        check(main, kCGWindowSharingNone);

        current = @"first";
        controller = nil;
        controller = [[YMMainWindowCapture alloc] initWithDefaults:defaults];
        check(main, kCGWindowSharingReadOnly);
        NSWindow *second = fixture(NSWindow.class, @"微信", 800, 700);
        [controller refresh];
        check(main, kCGWindowSharingNone);
        check(second, kCGWindowSharingNone);
        [main close];
        [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidBecomeMainNotification object:second];
        check(second, kCGWindowSharingReadOnly);
        assert([controller setEnabled:NO forAccount:current]);
        check(second, kCGWindowSharingNone);

        // 原本可截图的窗口在关闭插件开关时应保留原值。
        second.sharingType = NSWindowSharingReadOnly;
        assert([controller setEnabled:YES forAccount:current]);
        assert([controller setEnabled:NO forAccount:current]);
        check(second, kCGWindowSharingReadOnly);
        for (NSWindow *window in @[login, settings, other, second]) [window close];
        [defaults removePersistentDomainForName:suite];
        puts("MainWindowCaptureTests passed");
    }
}
