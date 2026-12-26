# WeChat 显示／隐藏窗口快捷键闪动诊断

诊断日期：2026-10-25。环境：Intel x86_64、macOS 26.7.1、WeChat 4.1.15 / build 270135。

## 结论

`Visibility scope = All Windows` 时，微信的原生窗口恢复代码先执行两轮隐藏操作，之后才
关闭自动窗口动画。隐藏动画可能在窗口重新显示后继续执行，表现为窗口闪动。

用户确认前台和后台唤出均会闪动，切换为 `Chat Windows Only` 后不再闪动。已在插件中
实现并安装修复：保留 `All Windows`，在批量恢复前关闭窗口动画，完成后恢复原值。
当前 build 的前后台唤出、最小化恢复和多个窗口恢复均已通过实机验证。

## 本机证据

- `showOrHideMainWindowShortcut` 配置为 `keyCode=1`、`modifierFlags=1179648`，对应 `⌘⇧S`。
- 修复前插件没有注册该快捷键或实现 `Visibility scope`。自动登录的窗口操作只在启动后的有限
  重试期执行；诊断时微信进程已经运行超过四天。
- 只发送一次按下、一次松开，无自动连发，即可复现。外部窗口观察器捕获到主窗口透明度从
  接近正常逐步降到 `0.00`，随后直接恢复为 `1.00`；最终窗口仍显示。
- 从 Finder 唤出和微信位于前台时均观察到上述窗口切换现象。

当前 x86_64 切片 SHA-256：

```text
cd8ce72380872b29379a65aab492bc7d28344cca29dbc306af2c829a6584e9b9
```

原生函数入口 `0x2361A00` 的日志名称为 `ShowMainWindow`，日志文件名可从字符串初始化
逻辑解出 `platform_nscocoa_window.mm`。关键调用顺序如下：

| 静态 VA | 操作 |
| --- | --- |
| `0x2362E2B` | 第一轮其他窗口 `orderOut:` |
| `0x2362E5C` | 第一轮主窗口 `orderOut:` |
| `0x2362E99` | `NSApplication activateIgnoringOtherApps:YES` |
| `0x2362EE8` | 第二轮其他窗口 `orderOut:` |
| `0x2362F03` | 第二轮主窗口 `orderOut:` |
| `0x2362F6D` | 恢复其他窗口前设置 `animationBehavior=2`，即 `NSWindowAnimationBehaviorNone` |
| `0x2363002` | 恢复主窗口前设置 `animationBehavior=2` |
| `0x236306B` | 非最小化主窗口 `makeKeyAndOrderFront:` |
| `0x2363294` | 恢复主窗口原有 `animationBehavior` |
| `0x23632A6` | 主窗口 `orderFront:` |

因此，微信已有关闭显示动画的处理，但它发生在前两轮 `orderOut:` 之后，未覆盖已经启动
的隐藏动画。这里不需要假设快捷键被注册了两遍。

## 独立复现实验

独立 Cocoa 程序按上述顺序操作一个 `NSWindow`，未加载微信插件。两组仅改变关闭动画的时机：

| 时机 | 观察结果 |
| --- | --- |
| 两次 `orderOut:` 之后才设置 `.none` | 透明度 `1.00 → 0.82 → … → 0.00 → 1.00`，复现闪动 |
| 第一次 `orderOut:` 之前设置 `.none` | 操作前后透明度保持 `1.00`，未出现淡出过程 |

这些结果支持“隐藏与显示动画重叠”的原因解释，以及提前关闭动画的修复方向。

临时诊断工具和日志位于 `/tmp/wechat-window-trace.swift`、`/tmp/wechat-animation-repro.swift`、
`/tmp/wechat-270135-show-hide-trace.log`、`/tmp/wechat-animation-after.log` 和
`/tmp/wechat-animation-before.log`。窗口观察日志只包含窗口编号、位置、透明度和显示状态，
不记录聊天内容。

## 解决方式

1. 当前可用的设置方案：`Settings → Shortcut Keys → Visibility scope → Chat Windows Only`。
   保留原来的 `⌘⇧S`；该快捷键只控制聊天窗口，其他功能窗口不随它一起切换。
2. 保留 `All Windows` 的插件修复已安装。实现见 `RevokePatch.mm` 的
   `YMInstallWindowVisibilityFixWithSlide`、`YMShowMainWindowWithoutFlicker` 和
   `YMWindowAnimationScope`。

## 已安装补丁的范围与验证

- 只为 `4.1.15 / 270135 x86_64` profile 填入 `showMainWindowVA=0x2361A00`。
- 安装前验证 20 字节完整、位置无关的函数序言，以及第一次主窗口 `orderOut:` 和
  `setAnimationBehavior:NSWindowAnimationBehaviorNone` 的参数准备指令。验证失败时跳过。
- 用单个入口 hook 和跳板调用原来的 `ShowMainWindow(QWidget *, bool chatWindowsOnly)`。
  第二参数为 `false` 时才开启修复；`true` 的聊天窗口范围直接调用原函数。
- 通过 C++ 作用域对象保存每个窗口的动画设置，在原函数调用前设置 `.none`，退出后恢复。
  原有窗口选择、层级、焦点和最小化恢复流程仍由微信执行。
- 安装与防撤回开关独立；当前运行日志同时确认窗口修复和防撤回 hook 安装成功。

实机观察结果：

| 场景 | 结果 |
| --- | --- |
| 从 Finder 唤出已经可见的微信 | 主窗口透明度保持 `1.00`，无淡出后恢复 |
| 微信处于前台、窗口隐藏后再唤出 | 从无可见窗口直接恢复为透明度 `1.00` |
| 主窗口最小化后唤出 | 成功取消最小化；保留正常 Dock 动画，透明度保持 `1.00` |
| 主窗口和设置窗口同时打开，从后台唤出 | 两个窗口透明度均保持 `1.00`，最终均可见 |
| 两个窗口一起隐藏，再一起恢复 | 隐藏后无可见窗口；恢复后两个窗口均可见且透明度为 `1.00` |
| 完整 App 签名及插件一致性 | `codesign --deep --strict` 通过，安装二进制与构建产物一致 |

正常隐藏仍可观察到单次淡出，这也验证了补丁退出后恢复了原有动画设置。

运行日志：`/tmp/wechat-window-fix-runtime.log`。窗口观测日志分别为
`/tmp/wechat-window-fix-background.log`、`/tmp/wechat-window-fix-foreground.log`、
`/tmp/wechat-window-fix-minimized.log`、`/tmp/wechat-window-fix-multiple-windows.log` 和
`/tmp/wechat-window-fix-restore-all.log`。

修复前插件和主程序原有权限的备份保存在
`~/Library/Application Support/SovietExtension/backups/window-visibility.DNm8bI/`。

Apple 对 `animationBehavior` 的说明明确指出，该属性控制 `orderFront(_:)` 和
`orderOut(_:)` 的自动动画，`.none` 可以关闭动画：
[NSWindow.animationBehavior](https://developer.apple.com/documentation/appkit/nswindow/animationbehavior-swift.property)。

## 4.2.0 / 270348 同步适配（2026-11-02）

原生批量恢复函数漂移到 `0x140A280`，同样仍先执行两轮 `orderOut:` 再禁用动画。
两个参数仍为窗口 widget 和 `chatWindowsOnly`；第二参数保存在 `[rbp-0x238]`，
在枚举窗口时通过 `0x200` 标志筛选聊天窗口。

| 校验项 | 4.1.15 / 270135 | 4.2.0 / 270348 |
| --- | --- | --- |
| 函数入口 | `0x2361A00` | `0x140A280` |
| 20 字节序言中的栈大小 | `0x308` | `0x318` |
| 首次主窗口 orderOut 参数准备偏移 | `+0x1454` | `+0xFE4` |
| 关闭主窗口动画参数准备偏移 | `+0x15F7` | `+0x1173` |

已将这三个校验参数改为 profile 字段，新旧版本均保留三处指令指纹校验。
新版运行日志已确认指纹通过且 hook 安装成功。
已实测前后台唤出，恢复路径中主窗口透明度保持 `1.000`，无淡出再恢复现象。
验证日志：`/tmp/wechat-42-window-foreground.log` 和
`/tmp/wechat-42-window-background-recheck.log`。

## 4.2.0 / 270353 同步适配（2026-11-09）

原生批量恢复入口漂移到 `0x140C840`。栈大小 `0x318`、首次主窗口 orderOut 参数
准备偏移 `+0xFE4`、关闭动画参数准备偏移 `+0x1173` 均与 270348 相同，三处指纹匹配。
第二参数仍保存于 `[rbp-0x238]`，通过 `0x200` 标志筛选聊天窗口。
仅新增精确 build 的 profile，继续复用已验证的动画作用域实现。
安装后日志确认三处指纹通过、hook 安装成功。将微信置于 Finder 后，按 `⌘⇧S`
唤出，运行日志确认进入 All Windows 的无隐藏动画恢复路径。
主窗口从后台切到前台时透明度保持 `1.000`，356 次采样中未出现中间透明度。
运行日志：`/tmp/wechat-4.2.0-270353-runtime.log`；采样日志：
`/tmp/wechat-4.2.0-270353.xBUWQW/window-background.log`。

## 4.2.2 / 270861 按 F1 截图时主窗口消失

这个现象可以通过主窗口透明度和共享状态区分。按 ⌘⇧S 触发的显示动画会改变透明度。
在 Snipaste 预览中缺少微信时，主窗口仍在屏幕上，透明度为 1，窗口服务器的
`kCGWindowSharingState` 为 `kCGWindowSharingNone`。设置窗口仍是只读共享。

「允许主窗口截图和共享」由 `MainWindowCapture.m` 管理。它检查当前账号和微信进程
持有的窗口，按窗口编号读取共享状态。未登录、窗口无法唯一识别或账号未开启时，
不会放开新的窗口。只有插件改过的窗口才需要在关闭开关时恢复。

微信可能在显示主窗口之后异步修改共享状态。初版在激活、切换主窗口和解除最小化时复查，
并用两秒定时器检查延迟变化。第一次实机重启后观察到同一窗口约 0.9 秒后恢复只读共享，
当时连续三次 F1 预览都能看到主窗口。

### 同一进程运行一晚后复发（2026-12-26）

复发时微信进程、主窗口编号、插件和账号开关均未改变。主窗口始终在屏幕上，透明度为 1，
即使共享状态为只读，Snipaste 预览仍缺少微信。手动关开旧版开关也未能恢复。
**验收必须检查实际截图预览**，仅凭窗口列表中的只读标志无法判定截图成功。
期间系统发生过多次睡眠和唤醒，尚未确认哪一次事件触发了复发。

用独立空白窗口复现了另外几个问题。旧版在客户端重设共享属性 200 毫秒后仍处于不共享状态，
隐藏后立即唤出和临时修改标题也可能让插件撤销刚做的设置。

新版只观察已确认的微信主窗口的 `sharingType`。微信主动改写时同步复查账号和窗口，
保留同一窗口在临时隐藏、最小化或改标题期间的身份。换号、关闭窗口或关闭开关时解除观察。
两秒定时器仍用于补查延迟登录、账号变化和遗漏的通知。

系统唤醒、屏幕唤醒、用户会话恢复或显示器配置变化时，助手会重新提交共享属性。
连续通知合并后再等 0.6 秒，为当前主窗口重建一次只读共享状态。正常定时检查不会反复切换。
测试使用系统通知和模拟窗口验证刷新逻辑，没有主动让用户的 Mac 睡眠。

安装新版并重新登录后，实机用 Snipaste 验证了直接按 F1 和隐藏后唤出微信再按 F1 两种场景。
用户确认两种预览都能看到微信主窗口。隔夜睡眠后的持续效果仍需观察。

在项目根目录可用以下命令运行回归测试。测试在独立偏好域内使用空白窗口，
覆盖登录、换号、主窗口重建、多个候选窗口、即时重置、隐藏后唤出、显示器变化和关闭开关后的原值恢复。

```sh
test_dir="$(mktemp -d)"
clang -std=gnu17 -fobjc-arc -fblocks -I SovietExtension/SovietExtension \
    -framework Cocoa -framework CoreGraphics \
    SovietExtension/SovietExtension/MainWindowCapture.m SovietExtension/Tests/MainWindowCaptureTests.m \
    -o "$test_dir/main-window-tests" && "$test_dir/main-window-tests"
```
