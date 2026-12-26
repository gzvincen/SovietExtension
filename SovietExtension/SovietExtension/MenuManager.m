//
//  MenuManager.m
//  SovietExtension
//
//  Created by MustangYM on 2026/6/13.
//

#import "MenuManager.h"
#import "NSMenuItem+Action.h"
#import "NSMenu+Action.h"
#import "YMSwizzledHelper.h"
#import "AutoLogin.h"
#import "RevokeForward.h"
#import "MainWindowCapture.h"
#import "StickerFavorites.h"

// 运行时开/关表情抓取(定义在 RevokePatch.mm, 不需重启)。
extern void YMEmojiSetCaptureEnabled(BOOL enabled);

@interface MenuManager ()
// 持有"查看表情包信息源"项, 抓取关闭时置灰。
@property (nonatomic, strong) NSMenuItem *viewEmojiSourceItem;
@property (nonatomic, strong) YMMainWindowCapture *mainWindowCapture;
@end

@implementation MenuManager

#pragma mark - Singleton

+ (instancetype)shareInstance
{
    static MenuManager *share = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        share = [[self alloc] init];
    });
    return share;
}

#pragma mark - Menu Validation

// AppKit 调用此方法决定菜单项是否可用。覆盖 autoenablesItems 的默认行为。
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem
{
    SEL action = [menuItem action];
#if defined(__x86_64__)
    if (action == @selector(onExportStickers:)) {
        menuItem.title = [YMStickerFavorites menuTitle];
        return [YMStickerFavorites available];
    }
#endif
    if (action == @selector(onForwardRevoke:)) {
        menuItem.state = [YMRevokeForward enabled] ? NSControlStateValueOn : NSControlStateValueOff;
        return [YMRevokeForward available];
    }
    if (action == @selector(onMainWindowCapture:)) {
        NSString *account = YMVerifiedWeChatAccount();
        menuItem.state = [self.mainWindowCapture enabledForAccount:account] ? NSControlStateValueOn : NSControlStateValueOff;
        return account.length > 0;
    }
    if (action == @selector(onViewEmojiSource:)) {
        // 「查看表情包信息源」只有抓取开启时才可用
        return [[NSUserDefaults standardUserDefaults] boolForKey:kEmojiCapture];
    }
    return YES;  // 其他菜单项正常可用
}

#pragma mark - Public

- (void)initAssistantMenuItems
{
    NSMenuItem *antiUpdateMenu = [self ym_toggleMenuItemWithTitle:@"阻止更新"
                                                              key:kAntiUpdate
                                                           action:@selector(onAntiUpdate:)];
    
    NSMenuItem *antiRevokeMenu = [self ym_toggleMenuItemWithTitle:@"消息防撤回"
                                                              key:kAntiRevoke
                                                           action:@selector(onAntiRevoke:)];
    NSMenuItem *forwardRevokeMenu = [NSMenuItem menuItemWithTitle:@"将撤回消息发给自己"
                                                          action:@selector(onForwardRevoke:)
                                                          target:self
                                                   keyEquivalent:@""
                                                           state:NO];
    forwardRevokeMenu.toolTip = @"开启消息防撤回并登录后，可将撤回信息发到当前账号的本人对话。";
    
    NSMenuItem *exitChatroomMenu = [self ym_toggleMenuItemWithTitle:@"退群监控"
                                                                key:kExitChatroom
                                                             action:@selector(onExitChatroom:)];
    
    NSMenuItem *useSystemWebMenu = [self ym_toggleMenuItemWithTitle:@"使用系统浏览器(实验)"
                                                                key:kUseSystemWeb
                                                             action:@selector(onUseSystemWeb:)];

    NSMenuItem *autoLoginMenu = [self ym_toggleMenuItemWithTitle:@"自动登陆"
                                                             key:kAutoLogin
                                                          action:@selector(onAutoLogin:)];

#if defined(__x86_64__)
    self.mainWindowCapture = [[YMMainWindowCapture alloc] initWithDefaults:NSUserDefaults.standardUserDefaults];
    NSMenuItem *captureMenu = [NSMenuItem menuItemWithTitle:@"允许主窗口截图和共享"
                                                     action:@selector(onMainWindowCapture:)
                                                     target:self keyEquivalent:@"" state:NO];
    captureMenu.toolTip = @"按账号保存。开启后，其他应用截图、录屏、投屏或共享屏幕时可看到微信主窗口。";
    NSMenuItem *favoritesMenu = [NSMenuItem menuItemWithTitle:[YMStickerFavorites menuTitle]
                                                       action:@selector(onExportStickers:)
                                                       target:self keyEquivalent:@"" state:NO];
    favoritesMenu.toolTip = @"将当前账号爱心页中的表情按顺序保存到新文件夹，不发送消息。";
#endif

    BOOL captureOn = [[NSUserDefaults standardUserDefaults] boolForKey:kEmojiCapture];

    NSMenuItem *emojiCaptureMenu = [self ym_toggleMenuItemWithTitle:@"抓取表情包信息源"
                                                                key:kEmojiCapture
                                                             action:@selector(onToggleEmojiCapture:)];

    NSMenuItem *viewEmojiSourceMenu = [NSMenuItem menuItemWithTitle:@"查看表情包信息源"
                                                            action:@selector(onViewEmojiSource:)
                                                            target:self
                                                     keyEquivalent:@""
                                                             state:NO];
    viewEmojiSourceMenu.enabled = captureOn;   // 抓取关闭时置灰不可点
    self.viewEmojiSourceItem = viewEmojiSourceMenu;

    NSMenuItem *newWeChatMenu = [NSMenuItem menuItemWithTitle:@"多开"
                                                       action:@selector(onNewWeChat:)
                                                       target:self
                                                keyEquivalent:@""
                                                        state:NO];
    
    NSString *version = [NSString stringWithFormat:@"当前版本 %@", kCurrentVersion];
    NSMenuItem *currentVersionMenu = [NSMenuItem menuItemWithTitle:version
                                                            action:nil
                                                            target:self
                                                     keyEquivalent:@""
                                                             state:NO];
    currentVersionMenu.enabled = NO;
    
    NSMenu *subMenu = [[NSMenu alloc] initWithTitle:@"苏维埃助手"];
    [subMenu addItems:@[
        antiUpdateMenu,
        antiRevokeMenu,
        forwardRevokeMenu,
        exitChatroomMenu,
        useSystemWebMenu,
        autoLoginMenu,
#if defined(__x86_64__)
        captureMenu,
        favoritesMenu,
#endif
        emojiCaptureMenu,
        viewEmojiSourceMenu,
        newWeChatMenu,
        currentVersionMenu
    ]];
    
    NSMenuItem *menuItem = [[NSMenuItem alloc] init];
    menuItem.title = @"苏维埃助手";
    menuItem.target = self;
    menuItem.enabled = YES;
    menuItem.submenu = subMenu;
    
    [[[NSApplication sharedApplication] mainMenu] addItem:menuItem];
}

#pragma mark - Menu Actions

#if defined(__x86_64__)
- (void)onExportStickers:(NSMenuItem *)item
{
    [YMStickerFavorites exportOrCancel];
}
#endif

- (void)onAntiUpdate:(NSMenuItem *)item
{
    [self ym_confirmToggleMenuItem:item
                   userDefaultsKey:kAntiUpdate
                   informativeText:@"非必要情况千万不要关闭`禁止更新`,否则微信自动更新导致插件失效"];
}

- (void)onAntiRevoke:(NSMenuItem *)item
{
    [self ym_confirmToggleMenuItem:item
                   userDefaultsKey:kAntiRevoke
                   informativeText:@"重启微信生效"];
}

- (void)onForwardRevoke:(NSMenuItem *)item
{
    [YMRevokeForward setEnabled:![YMRevokeForward enabled]];
    item.state = [YMRevokeForward enabled] ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)onMainWindowCapture:(NSMenuItem *)item
{
    NSString *account = YMVerifiedWeChatAccount();
    if (!account.length) return;
    BOOL enable = ![self.mainWindowCapture enabledForAccount:account];
    if (enable) {
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"允许主窗口截图和共享？";
        alert.informativeText = @"其他应用截图、录屏、投屏或共享屏幕时也能看到微信主窗口。仅对当前账号生效，可随时在此关闭。";
        [alert addButtonWithTitle:@"取消"];
        [alert addButtonWithTitle:@"允许"];
        if (alert.runModal != NSAlertSecondButtonReturn) return;
    }
    if (![self.mainWindowCapture setEnabled:enable forAccount:account]) {
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"未能更改主窗口截图设置";
        alert.informativeText = @"请确认登录账号并显示微信主窗口后重试。";
        [alert runModal];
    }
    [self validateMenuItem:item];
}

- (void)onExitChatroom:(NSMenuItem *)item
{
    [self ym_showUnsupported];
}

- (void)onUseSystemWeb:(NSMenuItem *)item
{
    [self ym_showUnsupported];
}

// 暂未支持的功能：点击只弹提示，不切换状态、不重启。
- (void)ym_showUnsupported
{
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"提示";
    alert.informativeText = @"暂时不支持此功能";
    [alert addButtonWithTitle:@"好的"];
    [alert runModal];
}

- (void)onNewWeChat:(NSMenuItem *)item
{
    [self executeShellCommand:@"open -n /Applications/WeChat.app"];
}

// 自动登陆即时生效，无需重启微信。
- (void)onAutoLogin:(NSMenuItem *)item
{
    BOOL enabled = item.state != NSControlStateValueOn;
    [self ym_setMenuItem:item enabled:enabled userDefaultsKey:kAutoLogin];
    [YMAutoLogin setEnabled:enabled];
}

// 抓取表情包开关：进程内扫描即时开/关，无需重启微信。
- (void)onToggleEmojiCapture:(NSMenuItem *)item
{
    BOOL enabled = item.state != NSControlStateValueOn;
    [self ym_setMenuItem:item enabled:enabled userDefaultsKey:kEmojiCapture];
    YMEmojiSetCaptureEnabled(enabled);
    self.viewEmojiSourceItem.enabled = enabled;   // 关闭时置灰"查看"项
}

// 打开滚动 HTML 查看器（浏览器，每 3 秒自动刷新）。
- (void)onViewEmojiSource:(NSMenuItem *)item
{
    if (![[NSUserDefaults standardUserDefaults] boolForKey:kEmojiCapture]) {
        return;   // 抓取关闭时不可用
    }
    NSString *path = @"/tmp/wechat_emoji_source.html";
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        [@"<!doctype html><meta charset=utf-8><meta http-equiv=refresh content=3>"
         @"<body style='font-family:-apple-system;padding:30px;color:#666'>"
         @"暂无表情包信息源。开启「表情包信息源」并重启微信后，收到表情包消息时会自动出现。"
         @"</body>"
            writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    [self executeShellCommand:[NSString stringWithFormat:@"open '%@'", path]];
}

#pragma mark - Menu Helpers

- (NSMenuItem *)ym_toggleMenuItemWithTitle:(NSString *)title
                                       key:(NSString *)key
                                    action:(SEL)action
{
    BOOL enabled = [[NSUserDefaults standardUserDefaults] boolForKey:key];
    
    return [NSMenuItem menuItemWithTitle:title
                                  action:action
                                  target:self
                           keyEquivalent:@""
                                   state:enabled];
}

- (void)ym_confirmToggleMenuItem:(NSMenuItem *)item
                 userDefaultsKey:(NSString *)key
                 informativeText:(NSString *)informativeText
{
    BOOL enabled = item.state != NSControlStateValueOn;
    
    NSAlert *alert = [NSAlert alertWithMessageText:@"警告"
                                     defaultButton:@"取消"
                                   alternateButton:@"确定重启"
                                       otherButton:nil
                         informativeTextWithFormat:@"%@", informativeText];
    
    NSUInteger action = [alert runModal];
    if (action != NSAlertAlternateReturn) {
        return;
    }
    
    [self ym_setMenuItem:item enabled:enabled userDefaultsKey:key];
    [self ym_restartWeChatAfterDelay:0.5];
}

- (void)ym_setMenuItem:(NSMenuItem *)item
               enabled:(BOOL)enabled
       userDefaultsKey:(NSString *)key
{
    item.state = enabled ? NSControlStateValueOn : NSControlStateValueOff;
    
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setBool:enabled forKey:key];
    [defaults synchronize];
}

#pragma mark - WeChat

- (void)ym_restartWeChatAfterDelay:(NSTimeInterval)delay
{
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self restartWeChat];
    });
}

- (void)restartWeChat
{
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSString *cmd = @"killall WeChat; sleep 0.5; open /Applications/WeChat.app";
        [self executeShellCommand:cmd];
    });
}

#pragma mark - Shell

- (NSString *)executeShellCommand:(NSString *)cmd
{
    if (cmd.length == 0) {
        return @"";
    }
    
    NSTask *task = [[NSTask alloc] init];
    task.launchPath = @"/bin/bash";
    task.arguments = @[@"-c", cmd];
    
    NSPipe *pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    task.standardError = pipe;
    
    NSFileHandle *fileHandle = [pipe fileHandleForReading];
    
    @try {
        [task launch];
    } @catch (NSException *exception) {
        return exception.reason ?: @"";
    }
    
    NSData *data = [fileHandle readDataToEndOfFile];
    [task waitUntilExit];
    
    NSString *result = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    return result ?: @"";
}

@end
