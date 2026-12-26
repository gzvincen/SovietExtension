# Intel (x86_64) 适配逆向指南

本文档记录 SovietExtension 防撤回 / 多开在 **Intel 芯片 Mac** 上的适配方法，以及已完成版本的
**x86_64 `wechat.dylib`** 静态地址和结构漂移。

## 已完成的部分（无需逆向）

| 项 | 状态 | 说明 |
|---|---|---|
| 插件编译为 universal (x86_64+arm64) | ✅ | 见 `Rely/build_framework.sh`，无需完整 Xcode |
| Intel 微信可加载插件 | ✅ | 实测注入 x86_64 微信进程，构造函数正常执行 |
| 阻止更新 (Anti-Update) | ✅ | 纯 Objective-C runtime hook，架构无关 |
| 苏维埃助手菜单 | ✅ | 纯 Cocoa，架构无关 |
| x86_64 补丁原语 | ✅ | `YMPatchX86ReturnYES` / `YMPatchX86AbsoluteJump` |
| x86_64 安全护栏 | ✅ | 地址未填时自动跳过补丁，**不会乱写、不崩溃** |
| **防撤回 (Anti-Revoke)** | ✅ | 4.1.10、4.1.12 / 269340 和 4.2.0 / 270348 已实测；其他适配版本的验证状态见下文 |
| **真·多开 (Multi-Open)** | ✅ / 部分 | 4.1.10 已适配；4.1.12 地址尚未确认，安全跳过 |

## 为什么不能直接复用 arm64 的地址

`RevokePatch.mm` 里防撤回/多开的原理是：用 IDA/Hopper 逆向出的**静态 VM 地址** + 运行时
ASLR slide 定位 `wechat.dylib` 内部函数，再写入机器码补丁。

- arm64 切片和 x86_64 切片虽然来自同一份源码，但**函数地址完全不同**。
- 补丁字节也不同：arm64 是 `mov w0,#1; ret`，x86_64 是 `mov eax,1; ret`（代码里已分别实现）。

所以每个新 build 都必须在 **x86_64 切片**上重新确认调用点和布局，不能只沿用旧地址。

## 4.1.12 / 269340 防撤回适配（2026-07-27）

当前 Intel 微信信息：

```text
CFBundleShortVersionString = 4.1.12
CFBundleVersion = 269340
```

从 universal `wechat.dylib` 切出的 x86_64 切片中，已定位新版
`CoReplaceOriginMessageByRevoke` 等价函数：

```text
函数入口：          0x3433c90
原消息查询 callsite：0x34346db
真实查询函数：      0x300cfe0
```

调用点反汇编：

```asm
34346bf: mov rdx, [rbp-0x670]
34346c6: mov rcx, [rdx+0x198]   ; svrId
34346cd: add rdx, 0x1b8         ; session std::string*
34346d4: lea rdi, [rbp-0x948]   ; outWrap
34346db: call 0x300cfe0
```

与 4.1.10 / 268853 相比，关键布局发生了以下漂移：

| 字段 | 4.1.10 | 4.1.12 |
|---|---:|---:|
| context 中的 `svrId` | `0x168` | `0x198` |
| session 参数 | `0x188` | `0x1b8` |
| 查询结果有效 / UI 替换标志 | `0x268` (616) | `0x270` (624) |
| 查询结果拷贝大小 | `0x270` | `0x278` |

新版标志偏移可由以下指令关系确认：查询前 `mov edx, 0x278`，结果位于
`[rbp-0x948]`，查询后判断 `cmp byte ptr [rbp-0x6d8], 1`，两者相差 `0x270`。

实现上，`RevokePatch.mm` 的 `YMRevokeX86CallsiteLayout` 按 profile 保存这些偏移。
wrapper 调用真实查询后立即清有效标志，从而保留原消息。

详细灰条也已静态确认：完整 XML 模板位于 `0x8a331c0`，有两个函数引用。其中
`0x43e41b0` 的入口调用约定是 `rsi=session std::string*`、`rdx=content std::string*`，
且会构造 type=10000 MessageWrap，因此它是新版 `insertPaySysMsgToSessionVA`。
MessageWrap 构造函数和 `SetMsgType` 交叉确认详细字段仍为：

```text
originTypeOffset          = 0x108
originCreateTimeMsOffset  = 0x100
originCreateTimeSecOffset = 0x114
originContentOffset       = 0x130
```

`SetMsgType` 会同时写 `+0x0c` 和 `+0x108`；灰条构造函数分别在 `+0x100`、`+0x114`、
`+0x130` 填入毫秒时间、秒时间和格式化后的 XML 内容。

安装后用普通文字消息完成实机撤回测试，日志确认完整链路：

```text
[X86Callsite] origin captured ... type=1 ... contentLen=7
[RevokeCallsite] insert detailed notice result=<non-zero>
```

原消息保留，包含消息类型、原文、撤回人和时间的自定义详细灰条成功插入。

安装补丁前还会校验 callsite 前 28 字节的四条参数准备指令、`svrId/session` 偏移以及
`E8` opcode。地址或结构不匹配时会拒绝写入，避免误 patch 其他调用。

## 4.1.13 / 269631 防撤回适配（2026-09-12）

当前 Intel 微信信息：

```text
CFBundleShortVersionString = 4.1.13
CFBundleVersion = 269631
wechat.dylib SHA-256 = 964f653977f7e6d00400804eb492e230528c8e8e0653db6300e9b913e49973a9
```

在 x86_64 切片中用 4.1.12 的四条参数准备指令作为结构指纹，全文件唯一命中新版
`CoReplaceOriginMessageByRevoke` 等价函数：

```text
函数入口：          0x373d590
原消息查询 callsite：0x373dfdb
真实查询函数：      0x3312a90
```

调用点反汇编：

```asm
373dfbf: mov rdx, [rbp-0x680]
373dfc6: mov rcx, [rdx+0x1c8]   ; svrId
373dfcd: add rdx, 0x1e8         ; session std::string*
373dfd4: lea rdi, [rbp-0x960]   ; outWrap
373dfdb: call 0x3312a90
```

4.1.13 的关键布局继续漂移：

| 字段 | 4.1.12 | 4.1.13 |
|---|---:|---:|
| context 中的 `svrId` | `0x198` | `0x1c8` |
| session 参数 | `0x1b8` | `0x1e8` |
| 查询结果有效 / UI 替换标志 | `0x270` (624) | `0x278` (632) |
| 查询结果拷贝大小 | `0x278` | `0x280` |

新版函数在查询前以 `mov edx, 0x280` 拷贝结果模板，查询后检查
`cmp byte ptr [rbp-0x6e8], 1`；结果对象位于 `[rbp-0x960]`，因此有效标志偏移为
`0x278`。MessageWrap 的既有 type/time/content 字段仍是 `0x108/0x100/0x114/0x130`，
新增空间位于结构尾部。

详细灰条插入函数为 `0x476e1c0`。其入口分别保存 `rsi=session`、`rdx=content`，随后
构造大小为 `0x278`、type=10000 的 MessageWrap，并引用位于 `0x8f08150` 的完整 XML
模板。这与 4.1.12 的调用约定和字段写入方式一致。

以上地址和布局已由当前安装包的 x86_64 静态指令交叉验证。插件安装后，运行日志确认
profile 精确匹配、callsite 指纹校验通过，并将原查询函数 `slide+0x3312a90` 记录为 wrapper
的回调目标；微信进程保持正常运行。仍需用真实撤回消息完成端到端验证，重点检查日志中的
`[X86Callsite] preserved origin`、`origin captured` 和 `insert detailed notice result`。

## 4.1.15 / 270102 防撤回适配（2026-09-29）

当前 Intel 微信信息：

```text
CFBundleShortVersionString = 4.1.15
CFBundleVersion = 270102
wechat.dylib universal SHA-256 = d89434bb90b65991aa35a32e6b48a5825b0b1906e7142b12387c32fd76996b94
wechat.dylib x86_64 SHA-256 = f836cc18cae12b4bc272e1383d452a0195b8b72a383174c716c77cbd560cd75d
```

用四条参数准备指令扫描 x86_64 切片，全文仍唯一命中撤回原消息查询路径：

```text
原消息查询 callsite：0x394bdab
真实查询函数：      0x35210f0
```

```asm
394bd8f: mov rdx, [rbp-0x680]
394bd96: mov rcx, [rdx+0x1c8]   ; svrId
394bd9d: add rdx, 0x1e8         ; session std::string*
394bda4: lea rdi, [rbp-0x960]   ; outWrap
394bdab: call 0x35210f0
```

该函数查询前仍拷贝 `0x280` 字节模板，查询后比较 `[rbp-0x6e8]`，因此
`resultHasValueOffset=0x278`。`svrId/session` 偏移仍为 `0x1c8/0x1e8`，已有
type/time/content 字段仍为 `0x108/0x100/0x114/0x130`。

详细灰条插入函数为 `0x49a44c0`。入口保存 `rsi=session`、`rdx=content`，
构造 `0x278` 字节 MessageWrap，设置 `type=10000`，并使用
`<sysmsg type="%s"><content><![CDATA[%s]]></content></sysmsg>` 模板生成本地系统消息。
与 4.1.13 调用约定和对象布局一致。

以上地址和布局已静态交叉验证。安装后运行日志进一步确认 profile 精确匹配、
callsite 指纹通过并成功改写调用目标。仍需用真实撤回消息验证原消息保留和详细灰条。

## 4.1.15 / 270135 防撤回适配（2026-10-19）

当前 Intel 微信信息：

```text
CFBundleShortVersionString = 4.1.15
CFBundleVersion = 270135
wechat.dylib universal SHA-256 = 5f5a81c4d8b000dec1c7203738fc4dba75ce752b55874fc1b6b5869f9dfb1027
wechat.dylib x86_64 SHA-256 = cd8ce72380872b29379a65aab492bc7d28344cca29dbc306af2c829a6584e9b9
```

四条参数准备指令在 x86_64 切片中仍然只有一处匹配：

```text
原消息查询 callsite：0x3a8b96b
真实查询函数：      0x3660ec0
```

```asm
3a8b94f: mov rdx, [rbp-0x680]
3a8b956: mov rcx, [rdx+0x1c8]   ; svrId
3a8b95d: add rdx, 0x1e8         ; session std::string*
3a8b964: lea rdi, [rbp-0x960]   ; outWrap
3a8b96b: call 0x3660ec0
```

查询前仍拷贝 `0x280` 字节模板，查询后比较 `[rbp-0x6e8]`；因此对象大小、
有效标志和已有消息字段布局与 build 270102 完全一致。

详细灰条插入函数漂移到 `0x4b0b880`。其入口仍保存 `rsi=session`、
`rdx=content`，构造 `0x278` 字节 MessageWrap，设置 `type=10000`，并引用完整
`<sysmsg type="%s"><content><![CDATA[%s]]></content></sysmsg>` 模板。

以上地址和布局已静态交叉验证。安装后运行日志确认 profile 精确匹配、
callsite 指纹通过并成功改写调用目标。仍需用真实撤回消息完成端到端验证。

## 4.2.0 / 270348 防撤回适配（2026-11-02）

```text
CFBundleShortVersionString = 4.2.0
CFBundleVersion = 270348
wechat.dylib universal SHA-256 = 8180e3d032ca7e5e5136a17d117370143aae562686d37eec26af8215b3970cc2
wechat.dylib x86_64 SHA-256 = 7bac2a0d38b18607957e7058664449f3798e8dd95acd600860c9053c9aceb445
```

四条参数准备指令在 x86_64 切片中唯一匹配，所在撤回处理函数入口为 `0x3bb66a0`：

```asm
3bb70cf: mov rdx, [rbp-0x680]
3bb70d6: mov rcx, [rdx+0x1c8]   ; svrId
3bb70dd: add rdx, 0x1e8         ; session std::string*
3bb70e4: lea rdi, [rbp-0x960]   ; outWrap
3bb70eb: call 0x378d470        ; lookup
```

查询前 `0x3bb7089` 仍以 `edx=0x280` 复制结果模板，查询后 `0x3bb7180` 比较
`[rbp-0x6e8]`，因此结果标志仍为 `outWrap+0x278`，上一版的 `svrId/session`
与有效标志布局不变。

详细灰条函数为 `0x4c59f90`，入口保存 `rsi=session`、`rdx=content`，构造
`0x278` 字节的 MessageWrap 并设置 `type=10000`，引用 `0x9583100` 的完整
sysmsg/CDATA XML 模板。`SetMsgType(0x561cdc0)` 同时写入 `+0x0c` 和 `+0x108`；
灰条函数的时间和内容写入位置确认 ms/sec/content 仍为 `0x100/0x114/0x130`。

All Windows 动画修复同步适配：原生恢复函数为 `0x140a280`，前 20 字节仍是
完整的位置无关指令，但栈大小从 `0x308` 变为 `0x318`。首次主窗口 `orderOut:`
参数准备位置为入口 `+0xfe4`，关闭动画的参数准备位置为 `+0x1173`。
第二参数仍为 chatWindowsOnly，按 `0x200` 标志筛选窗口。这三个校验字段改为按 profile
保存，保留 4.1.15 / 270135 的原有参数。

安装后运行日志确认 profile 精确匹配、防撤回指纹通过并成功改写查询调用点，
窗口动画修复也已通过指纹并安装。微信已正常登录，防撤回开关开启、整包签名检查通过，
签名后 entitlements 与注入前完全一致。

用另一个账号发送普通文字后撤回，用户已确认原文保留、灰条正常。日志同时记录
`preserved origin`、`origin captured type=1 contentLen=7` 和非零的
`insert detailed notice result`，本版已通过真实撤回的端到端验证。
本次运行日志：`/tmp/wechat-4.2.0-270348-runtime.log`。

## 4.2.0 / 270353 防撤回适配（2026-11-09）

```text
CFBundleShortVersionString = 4.2.0
CFBundleVersion = 270353
wechat.dylib universal SHA-256 = d61eab4f61523936f84e3c98f57395edb15e45d3cd4291adb363e44e63375c98
wechat.dylib x86_64 SHA-256 = c2fd436ebc20774e92ff60d7f687c07f706357333e739eef31b381ad5222db50
```

更新后主程序已不再加载插件，需要重新注入。x86_64 切片中的撤回查询指纹唯一匹配，
所在函数入口为 `0x3bb9720`：

```asm
3bba14f: mov rdx, [rbp-0x680]
3bba156: mov rcx, [rdx+0x1c8]   ; svrId
3bba15d: add rdx, 0x1e8         ; session std::string*
3bba164: lea rdi, [rbp-0x960]   ; outWrap
3bba16b: call 0x37904f0        ; lookup
```

查询前 `0x3bba109` 以 `edx=0x280` 复制模板，查询后 `0x3bba200` 比较
`[rbp-0x6e8]`；结果标志仍为 `outWrap+0x278`。
详细灰条函数漂移到 `0x4c5d2c0`，入口仍保存 `rsi=session`、`rdx=content`，
复制 `0x278` 字节并设置 type=10000，引用 `0x9587050` 的完整 sysmsg/CDATA 模板。
`SetMsgType(0x56200e0)` 的写入以及灰条函数的时间、内容位置确认
type/ms/sec/content 仍为 `0x108/0x100/0x114/0x130`。

窗口批量恢复入口漂移到 `0x140c840`，20 字节序言及 `+0xfe4` 的 orderOut 参数、
`+0x1173` 的关闭动画参数指纹均匹配；栈大小仍为 `0x318`。
第二参数仍通过 `0x200` 标志筛选聊天窗口，因此同步保留 All Windows 闪动修复。

已编译 universal framework 并重新注入。微信启动日志确认精确匹配本 build，
`[X86Callsite] install success` 和 `[WindowVisibility] installed` 均已出现。
微信已正常登录，防撤回开关保持开启。整包签名检查通过，安装前后 entitlements
完全一致，原始沙盒权限保留；安装的插件二进制与本次编译产物一致。
干净主程序备份位于 `~/Library/Application Support/SovietExtension/backups/WeChat.backup.4.2.0.270353`。

All Windows 后台唤出已实测，日志确认进入无隐藏动画的恢复路径；主窗口透明度
保持 `1.000`，356 次采样未见中间透明度。

用户已确认真实撤回测试正常。运行日志同时记录一次 `preserved origin`、
`origin captured type=1 contentLen=7` 以及非零的 `insert detailed notice result`，
确认原文保留和详细灰条插入路径均已执行，本 build 的防撤回已通过端到端验证。
运行日志：`/tmp/wechat-4.2.0-270353-runtime.log`；窗口采样：
`/tmp/wechat-4.2.0-270353.xBUWQW/window-background.log`。

## 4.2.1 / 270604 防撤回适配（2026-12-03）

`wechat.dylib` 的 universal SHA-256 为 `99bc904a37bd49f01f09a3086d8eb62185ebaaa8147721239fb00f555c2d0e51`，
x86_64 切片为 `eb61a486be3987a1f63be905ed1a690e848f5a2d6a3288d0dc9012b78300ce67`。

撤回函数 `0x311c090` 在 `0x311c7fa` 调用原消息查询 `0x2d8b970`。四条参数准备指令在此切片中唯一匹配。
svrId 和 session 仍位于上下文的 `+0x1c8` 和 `+0x1e8`。结果缓冲区从 `rbp-0x928` 开始，
长度为 `0x268`。查询函数在成功和失败分支分别将 `+0x260` 写为 1 和 0，调用方在
`0x311c88f` 检查同一字节（`rbp-0x6c8`）。270353 的标志偏移 `0x278` 已超出新版缓冲区。

详细灰条函数 `0x4088a20` 的第二、三参数分别为会话和内容。它构造大小为 `0x260`
的 MessageWrap，通过 `0x4831080` 将消息设为类型 10000，使用 `0x7432f30` 的 sysmsg CDATA 模板。
以对象起点 `rbp-0x3d0` 为基准，核对类型设置函数以及正文、秒时间、毫秒时间的写入指令，
得到类型 `+0xf0`、正文 `+0x118`、秒 `+0xfc`、毫秒 `+0xe8`。

All Windows 窗口恢复函数位于 `0x1287260`。本版 20 字节序言中的栈大小为 `0x308`，
`orderOut:` 和 `setAnimationBehavior:` 参数准备指令位于 `+0xcb5` 和 `+0xe38`。
两处调用均改用 rbx 保存 selector，按 build 选择并检查完整的指令指纹。

安装后运行日志确认已匹配 270604，防撤回与窗口动画补丁均已加载。安装器通过了整包签名校验，
主程序的沙盒 entitlements 与更新后的原版逐项一致。实测私聊撤回时已执行原消息保留和灰条插入，
本人对话的文字转发已确认可用。

### 4.2.1 / 270604 转发到本人对话

转发只在防撤回已加载、版本和 Intel 切片 UUID 匹配、当前账号单独开启时工作。
原消息查询成功后，在调用栈内复制撤回提示、会话、原文、类型、时间及原消息收发方，
不跨线程持有原查询结果。撤回提示来自撤回上下文的 `replacemsg`，群消息的原发送者
另列。管理员代撤时保留完整提示。

群聊说明保留群 ID。去重后在主线程调用 `YMWeChatGroupName`，按当前会话查询微信联系人缓存。
系统通知可能因静音、聊天在前台或已读而不存在，不能作为唯一来源。270604 的
`0x437A8D0` 接收 `const std::string &` 和 `bool`，返回 `std::string`。
参照 `0x282D7D1` 和 `0x282D813`，先查原名，必要时再查含备注的显示名。
查找联系人用 `0x4168790`，生成名称用 `0x437A590`。排除 `0x497A520`、`0x4999420`
和 `0x4968460` 返回的本地化占位文本。更新客户端时重新核对以上入口和指纹。
查询未命中或指纹不匹配时，取同一会话最近的有效通知标题。无通知或超过一秒仍发送带群 ID 的说明。

实机用登录账号查询已知群，群名与预期一致。在微信进程中模拟本人和他人的群消息撤回，
本机生成的两条说明均包含正确群名和群 ID。安装正式版后，真实群撤回触发
`submitted group=1 title=1`，本人对话中已确认收到的说明同时显示正确群名和群 ID。

收件人取自微信当前登录账号。回到主线程后逐段核对登录账号和开关，
将文字说明交给微信本身的快捷回复处理器。会话、发送者、通知标题和消息内容都不能设置收件人。
使用当前账号、会话和服务器消息 ID 在内存中去重，最多保留 512 条记录。
在新版本没有核对账号来源和快捷回复入口前，应让 `forward` 为空。

原生转发的类型选择集中在 `YMRevokeUsesNativeForward`。270604 的消息处理器包括图片（3）、
语音（34）、名片（42/66/67）、视频（43）、表情（47）、位置（48）和应用消息（49）。
旧版小视频（62）也交给微信尝试处理。普通文字随说明发送一次。

文件、音乐、链接、小程序、视频号、聊天记录、笔记及引用等共用 type 49。
转发时从原生副本读取类型和子类型，XML 仅用于生成说明。转账、红包和访问申请只发说明。
卡片标题或描述缺失时仍可提交原生对象。不要把下载地址、资源密钥或嵌套 XML 拼入说明。

原生转发由 `RevokeMedia.mm` 处理。在原查询结果仍有效时，
用微信的构造和复制函数生成独立的转发对象，临时快照在当前调用栈内释放。仅在 Intel
270604 的 UUID 和各入口指纹都匹配时启用。文字说明提交后，再次检查当前账号和开关，
只向空的收件人字段写入该账号，将单条转发任务交给微信调度。同一事件的说明和媒体共用去重记录。
媒体不可用时保留文字说明。更新微信时需重新验证对象布局、收件人字段和任务回调。

在仓库根目录运行以下离线测试。测试进程使用模拟账号和通知代理，不发出真实消息。

```sh
test_dir="$(mktemp -d)"
clang -fobjc-arc -fblocks -framework Foundation -framework UserNotifications \
    -I SovietExtension/SovietExtension SovietExtension/SovietExtension/RevokeForward.m \
    SovietExtension/Tests/RevokeForwardTests.m -o "$test_dir/forward-tests" &&
    "$test_dir/forward-tests"
```

在 Intel Mac 上，还可用模拟转发对象检查快照释放、重复提交、账号切换及收件人限制。

```sh
test_dir="$(mktemp -d)"
src=SovietExtension/SovietExtension
clang -fobjc-arc -fblocks -I "$src" -c "$src/RevokeForward.m" -o "$test_dir/fwd.o" &&
clang++ -std=c++20 -stdlib=libc++ -isystem "$(xcrun --show-sdk-path)/usr/include/c++/v1" \
    -fobjc-arc -fblocks -I "$src" -framework Foundation -framework UserNotifications \
    SovietExtension/Tests/RevokeMediaTests.mm "$test_dir/fwd.o" -o "$test_dir/media-tests" &&
    "$test_dir/media-tests"
```

本机私聊实测中，每条撤回的图片、自定义表情均触发一次原消息保留、灰条插入、说明提交
和媒体任务完成回调。手机微信本人对话已确认收到图片和自定义表情。
日志中 `submitted` 表示文字已交给快捷回复处理器，`queued=1` 表示媒体任务已提交，
`media accepted` 表示微信的任务完成回调已执行，均无法证明手机已收到。
真实验收时，用另一个账号分别在私聊和群聊发送样例并撤回。除检查原会话的消息和灰条、
本人对话的撤回说明及群信息外，还要在手机上试听语音、播放视频、下载附件并打开分享卡片。
每条媒体应只收到一次。测试时无需将聊天数据写入仓库。

### 4.2.1 / 270604 右键保存自定义表情

聊天区的右键菜单由 Qt `XMenu` 构建，AppKit 的 `NSMenu` 拿不到消息对象。
`ChatMenu::populateSticker` 只接入独立表情控制器的菜单构建方法。先执行原方法，然后追加
「保存表情到本地…」。安装前验证版本、切片 UUID、方法指纹、默认样式与原虚表槽。

| 270604 Intel 位置 | 用途 |
| --- | --- |
| `0x7E814E8 + 0x1C8` | 表情菜单方法槽，原指针为 `0x65BDD0` |
| `0x1F52470` | XMenu 添加动作，参数包括 Qt 5 字符串、libc++ 回调和默认样式 |
| 控制器 `+0x128`、`+0x338`、`+0x4E0` | 消息类型 47、消息详情、渲染表情信息 |
| `0x65A0C7`、`0x41F9F10` | 聊天视图获取当前账号的表情服务 |
| `0x3AD66D0`、`0x3B0D8A0` | 创建原生表情加载请求并提交回调 |
| `0x3B0E000` | 微信在自己的协程内取缓存，未命中时请求加载 |
| `0x4752C30` | 微信调用 MultiMediaDyn 的 WXGF 图片转换流程 |

**不能在 GCD 队列或主线程直接调用同步缓存读取函数。** 两次实机崩溃都经过
`0x29F9870 → 0x4593440 → 0x63CBC70 → 0x63BD610`。末段检查当前线程的协程上下文，
缺失时会调用 `abort()`，C++ 异常处理无法捕获。切换到另一个普通线程也无法解决。

右键时保留选中表情信息的弱引用，并复制 `cdnurl` 和 `externurl`，不保留聊天窗口或消息控制器。
点击保存后由 `StickerLoader.h` 从主线程提交与聊天视图相同的异步任务。回调复制原始字节，
再回主线程处理保存。原生结果与 12 秒超时只接受一次，防止延迟回调重复弹窗。
部分表情返回以 `wxgf` 开头的微信专用数据，不能直接交给 ImageIO。核对转换代码和导入桩指纹后，
用微信自身的 `wxam_dec_getWXGFInfo_5` 检查尺寸和帧数，再用 `wxam_dec_wxam2pic_5`
转换。MultiMediaDyn v5 的 32 字节选项结构中，首字段 0 只导出首帧 JPEG，
多帧 WXGF 必须将该字段设为 3 才能输出 GIF。用 ImageIO 核实 GIF 格式、完整性及
帧数是否与源数据一致。返回 -206 表示缓冲区太小，在 32 MiB 上限内使用相同选项
按需重试一次。原生 GIF 等标准图片不转码。
若加载失败、超时或格式不支持，才用临时会话请求允许的 HTTPS 地址，
对重定向重新检查域名。部分历史表情没有地址或不支持 HTTPS，不能只依赖下载。
用 ImageIO 判断格式并原样保存文件，不用缩略图替代。日志不记录 ID、资源地址或保存路径。

在仓库根目录运行离线测试，使用模拟网络响应和临时文件，无需登录微信。

```sh
test_dir="$(mktemp -d)"
clang -std=gnu17 -fobjc-arc -fblocks -Wno-deprecated-declarations \
    -I SovietExtension/SovietExtension -framework Foundation -framework AppKit \
    -framework ImageIO -framework CoreGraphics SovietExtension/Tests/StickerSaveTests.m \
    -o "$test_dir/sticker-tests" && "$test_dir/sticker-tests"
clang++ -std=c++20 -stdlib=libc++ -isystem "$(xcrun --show-sdk-path)/usr/include/c++/v1" \
    -fobjc-arc -fblocks -I SovietExtension/SovietExtension -framework Foundation -framework ImageIO \
    SovietExtension/Tests/StickerLoaderTests.mm -o "$test_dir/sticker-loader-tests" && \
    "$test_dir/sticker-loader-tests"
```

模拟服务无法验证微信的协程环境。实机验收需从聊天中的独立表情右键打开菜单，点击保存，
在系统面板写入文件并解码检查内容，再重复操作并取消。确认进程未更换、没有新崩溃报告，
并且在超时后没有第二个面板。普通图片、文字菜单不应增加表情保存操作。

270604 实机回归已对同一条 WXGF 静态表情执行「保存 → 取消 → 再保存」。
两次导出均为可解码的 JPEG，逐字节一致。取消未写入文件，微信进程保持不变。
离线测试确认标准双帧 GIF 的字节保持不变。用微信自带的 MultiMediaDyn 转换 4 帧
WXGF 测试样本，输出 GIF 的帧时长依次为 80、100、160、240 毫秒，与输入一致。
实机对同一条动态 WXGF 做前后对照，旧版只导出首帧 JPEG，修复后导出 32 帧 GIF。
逐帧解码确认各帧画面不同，每帧 100 毫秒，整段 3.2 秒，无限循环。

### 4.2.1 / 270604 右键导出语音

`ChatMenu::populateVoice` 在原生菜单中加入「保存语音到本地…」和「复制语音文件」。
语音和表情分别检查控制器和加载接口的指纹。菜单仅持有所选语音模型的弱引用。
点击后复用微信播放器的数据源，不调用播放、转文字或消息发送入口。

| 270604 Intel 位置 | 用途 |
| --- | --- |
| `0x7E90C00 + 0x1C8` | 语音菜单入口 `0x716400`，先将模型指针减去 0x10 再进入 `0x716130` |
| 菜单模型 `+0x20`、`+0x120`、`+0x128`、`+0x588` | 模型弱引用、消息、类型 34、已加载的语音数据 |
| `0x718E40`、`0x719B90` | 聊天视图加载语音及读取缓存的调用依据 |
| `0x3D17F10`、`0xE7800` | 按选中消息创建并订阅异步语音读取任务 |
| `0x3CF6600`、`0x32241E0` | 播放器解码流程、微信 Opus 采样率探测 |
| `0x42DB140`、`0x42DAD80` | 微信 Opus、SILK 解码为单声道 16 位 PCM |

未命中缓存时，微信的异步服务在提交前复制消息。主线程只接收首个结果、错误或 12 秒超时，
后台解码后回到主线程处理面板或剪贴板。SILK 按 16 kHz 导出，Opus 以头部的采样率为准。
WAV 长度按实际采样数填写。拒绝超过 2 MiB 的输入、未知格式、空音频、半个采样和超过 65 秒的输出。

保存使用系统面板。复制会在微信临时目录创建权限为 0700 的独立子目录，将 WAV 的文件 URL
写入本机剪贴板。若等待期间剪贴板已更改则放弃复制。微信持续运行时一小时后清理临时副本。
用户自行选择聊天、粘贴和确认发送，收件人收到音频附件。此功能独立于撤回转发和本人账号开关。

在 Intel Mac 上运行以下测试，使用合成采样、模拟服务和独立剪贴板。测试包含一次真实计时的超时。

```sh
test_dir="$(mktemp -d)"
clang++ -std=c++20 -stdlib=libc++ -isystem "$(xcrun --show-sdk-path)/usr/include/c++/v1" \
    -fobjc-arc -fblocks -Wno-deprecated-declarations -I SovietExtension/SovietExtension \
    -framework Foundation -framework AppKit SovietExtension/Tests/VoiceSaveTests.mm \
    -o "$test_dir/voice-tests" && "$test_dir/voice-tests"
```

270604 实机验证中，右键复制与系统面板保存的 WAV 字节一致。系统音频工具和 FFmpeg
均识别出 16 kHz 单声道 PCM，完整解码成功。再次保存并取消后没有生成第二个文件，
微信进程保持不变。已复测同一聊天中表情的图片保存面板。未向联系人发送测试消息。

### 4.2.1 / 270604 右键转发单条语音

普通单条消息菜单在 `0x5CB1F0` 进行可转发性检查，默认不为类型 34 添加转发项。
语音模型仍有单条转发方法。插件只在语音菜单中追加「转发语音…」，沿用微信原有的
联系人选择和确认流程。此操作不生成 WAV，也不调用防撤回的本人转发接口。

`VoiceForward.h` 核对入口指纹和语音模型虚表，在生成菜单和点击时检查消息状态、
场景和窗口是否有效。参照普通菜单回调 `0x5E6560`，保留模型弱引用和微信窗口上下文。
点击后调用虚表 `+0x1E8` 的 `0x5CF250`，由微信复制选中的消息并显示 `0x18410F0`
的选择窗口。插件不写入收件人，取消时不会另行提交任务。

在 Intel Mac 上执行以下离线测试，模拟消息释放、消息切换、窗口关闭、受限场景和非主线程。

```sh
test_dir="$(mktemp -d)"
clang++ -std=c++20 -stdlib=libc++ -isystem "$(xcrun --show-sdk-path)/usr/include/c++/v1" \
    -fobjc-arc -fblocks -Wno-deprecated-declarations -I SovietExtension/SovietExtension \
    -framework Foundation SovietExtension/Tests/VoiceForwardTests.mm \
    -o "$test_dir/voice-picker-tests" && "$test_dir/voice-picker-tests"
```

实机右键语音后已打开微信的 Send To 对话框，初始没有勾选联系人，发送按钮禁用。
取消后可再次打开，微信进程保持不变。没有向其他账号发送测试消息，尚未验证接收和播放。

## 4.2.2 / 270861 防撤回适配（2026-12-25）

本节的地址均为 `wechat.dylib` 的 x86_64 静态地址。对应的切片 UUID 为
`4C4C4434-5555-3144-A134-9A2175F26E76`。

| 文件 | SHA-256 |
| --- | --- |
| universal | `7d4b2651828eaa3334ab6d59bb81034c99533e51efb32fedc7bdf5b2ebfb8286` |
| x86_64 | `48b1da75ff2b1476ef0288cc4f9f457cbec412132f530eaaffb96f39f3ed7ebb` |

### 原消息与灰条

撤回函数 `0x37B2EB0` 在 `0x37B361A` 调用原消息查询 `0x3411110`。调用前的参数准备指令
在切片中唯一匹配。结合 `0x510CC50` 的解析逻辑，核对上下文内的 svrId、replacemsg、
session 仍分别位于 `+0x1C8`、`+0x1D0`、`+0x1E8`。安装前还会从 call 指令重新计算目标地址，
与当前版本的 `lookupVA` 比对。

结果缓冲区从 `rbp-0x940` 开始，调用方在 `0x37B36AF` 检查 `[rbp-0x6D8]`，两者相差
`0x268`。查询函数的成功和失败分支分别在 `0x34114A4` 和 `0x34115DA` 写入该标志。
270604 的 `+0x260` 在新版中仍属于 MessageWrap 对象，不能清零。

通过 `0x7F37740` 的 sysmsg CDATA 模板和类型 10000 定位灰条入口 `0x48AD180`。
类型设置指令 `0x50AC701` 和构造时的字段写入确认类型 `+0xF0`、毫秒 `+0xE8`、
秒 `+0xFC`、正文 `+0x118`。收发双方和群成员字段分别为 `+0x18`、`+0x30`、`+0x48`。

### 本人转发与群名

`WeChatIntel.h` 分别保留 270604 和 270861 的地址、指令指纹和偏移。
按版本选择表后，先核对切片 UUID 和账号服务，再按功能校验入口。
当前账号取自 `0x4AFD550` 返回的服务及其虚表 `+0x28`。
`MMNotificationService` 的回复方法 `0x21E60E0` 读取 chatname 和 userText。
群名查询函数为 `0x4BB8F50`，参照 `0x2EA3F51` 和 `0x2EA3F93` 先查原名，再尝试含备注的名称。
未命中时保留同一会话的通知标题回退逻辑。

转发快照构造函数 `0x50B0C00` 在 `0x50B0C17` 指定的写入长度从 `0x310` 增至 `0x330`。
两版共享按较大值分配、16 字节对齐的缓冲区，各自使用微信的构造、赋值和析构函数。
新版对象在 `0xA19D80` 创建，`0x5128630` 赋值到对象 `+0xE8`，`0x5129820` 析构快照。
校验类型 `+0xF0`、子类型 `+0xF4` 后，主线程再次确认当前账号和开关，
只向空的收件人字段 `+0x90` 写入该账号。提交和订阅分别为 `0x450FAE0` 和 `0x1D4A8C0`。

### 菜单与验证

表情、语音菜单均使用各自虚表的 `+0x1C8` 槽位。表情虚表 `0x8A55DD0` 指向
`0x705F10`，表情数据偏移为 `+0x500`。语音虚表 `0x8A65948` 指向 `0x7BF6A0`，
语音缓存偏移为 `+0x5A8`，`+0x1E8` 的转发选择窗口入口为 `0x677B60`。

All Windows 窗口恢复入口为 `0x14CBEB0`，栈大小仍是 `0x308`。
`orderOut:` 和 `setAnimationBehavior:` 的参数准备指令分别移至 `+0xCA5` 和 `+0xE28`。
三处指纹均匹配，运行日志确认已进入关闭隐藏动画的批量恢复路径。

在项目根目录执行以下命令，只读检查本版原消息查询、有效标志、45 处指纹、菜单槽位和快照大小。

```sh
test_dir="$(mktemp -d)"
lipo /Applications/WeChat.app/Contents/Resources/wechat.dylib -thin x86_64 -output "$test_dir/wx"
clang++ -std=c++20 -stdlib=libc++ -isystem "$(xcrun --show-sdk-path)/usr/include/c++/v1" \
    -fobjc-arc -fblocks -I SovietExtension/SovietExtension -framework Foundation \
    SovietExtension/Tests/WeChatIntelTests.mm -o "$test_dir/image-tests" &&
    "$test_dir/image-tests" "$test_dir/wx"
```

安装后已核对主程序与插件签名，主程序沙盒权限与原版相同。真实群聊文字和表情撤回均
触发 `+0x268` 标志清除和详细灰条插入，两次本人说明均包含群名，表情转发任务已被微信接受。

### 4.2.2 / 270861 导出收藏表情

爱心页的数据源是 `EmoticonDataStore` 中的 `xWechat-Fav-Emoticon`。
微信可能在登录时已经加载列表，后来注册的订阅者会错过首次通知。导出时直接使用网格的取数方法，
不依赖新通知，不扫描聊天缓存，不触发转发。列表和原图加载分别校验，其他版本不启用此入口。

| Intel 地址 | 作用 |
| --- | --- |
| `0x1157120`、`0x1156DC0` | 当前表情界面服务、爱心页常量 |
| `0x11590A0`、`0x114F7B0` | 从该服务按页名查询有序列表 |
| `0x1151080`、`0x117B761` | 对照爱心页构建及网格取数逻辑，核对包装对象与原图模型 |
| `0x116ACC0` | 收藏表情预览，沿用与聊天表情相同的原图加载入口 |
| `0x252100` | 释放本次取得的 Qt 列表 |

只在爱心页返回的条目中，按预览支持的模型核对 `EmoticonDataInfo`、`EmoticonMd5Info`、
`EmoticonMsgInfo`、`EmoticonSearchInfo`。只校验单条聊天消息的 `EmoticonMsgInfo` 会拒绝收藏页中的其他类型。

在主线程复制 `EmoticonWrap` 中的原图模型，核对类型后释放列表。每次只向微信请求一张，
在后台校验格式并保存。原图服务与 WXGF 转换沿用 `StickerLoader.h`。超时回调和重复回调按请求序号丢弃。
退出登录、切换账号或停止时不再发起下一次请求。仅记录数量，文件名只含序号和扩展名。

在仓库根目录运行模拟测试，另用上方的 `WeChatIntelTests` 核对当前微信切片。

```bash
test_dir=$(mktemp -d)
src=SovietExtension/SovietExtension
clang -fobjc-arc -fblocks -Wno-deprecated-declarations -I "$src" \
    -c "$src/StickerSave.m" -o "$test_dir/save.o" &&
clang++ -std=c++20 -stdlib=libc++ -isystem "$(xcrun --show-sdk-path)/usr/include/c++/v1" \
    -fobjc-arc -fblocks -I "$src" -framework AppKit -framework Foundation -framework ImageIO \
    "$test_dir/save.o" SovietExtension/Tests/StickerFavoritesTests.mm -o "$test_dir/fav-tests" &&
    "$test_dir/fav-tests"
```

实机验收时对照爱心页顺序，检查文件数、失败清单、动图帧数和文件能否逐帧解码。

## 需要逆向填入的字段

文件：`SovietExtension/RevokePatch.mm`，`#elif defined(__x86_64__)` 分支下对应版本的 profile。
4.1.10 已完成全部关键地址；适配新版本时按功能逐项确认，未知字段保持为 `0`：

| 字段 | arm64(4.1.10) 参考 | 含义 / 逆向线索 |
|---|---|---|
| `hookPointerVA` | `0x2846E84` | 含义由 `hookMode` 决定；`YMRevokeHookModeX86Callsite` 下填写原消息查询 `call` 指令的 VA |
| `revokeX86Callsite` | N/A | x86 callsite 的 `svrId/session/result flag` 偏移；详细灰条字段未确认时可单独留 0 |
| `rawMessageTemplateVA` | `0x7A7AD88` | 撤回 MessageWrap 模板数据（被 memcpy 616 字节） |
| `messageWrapFromRawVA` | `0x482F54C` | 由 raw 构造 MessageWrap 的函数 |
| `messageWrapDestructVA` | `0x2123AC0` | MessageWrap 析构函数 |
| `insertPaySysMsgToSessionVA` | `0x38EBBFC` | 插入本地 type=10000 系统消息的函数 |
| `YMMultiOpenTryPreventMultiInstanceVA` | `0x1C4EA8` | 防多开判断函数（patch 成返回 YES） |

> 不要假定新版 `layout` 与旧版或 arm64 相同。4.1.12 已证明结果标志和 context 字段均有漂移；
> 未确认的详细提示字段应保持为 `0`，让核心防撤回独立工作。

## 逆向方法（命令行已验证可行）

### 1. 切出 x86_64 切片
```bash
lipo /Applications/WeChat.app/Contents/Resources/wechat.dylib -thin x86_64 -output /tmp/wx_x86
lipo /Applications/WeChat.app/Contents/Resources/wechat.dylib -thin arm64  -output /tmp/wx_arm
```
两个切片的 `__TEXT` 段都是 `vmaddr=0, fileoff=0`，所以**静态 VA == 文件偏移**（__TEXT 内）。

### 2. 用已知 arm64 地址提取「字符串锚点」
先反汇编 arm64 的目标函数，看它引用了哪些字符串常量：
```bash
# 按地址范围反汇编（objdump 支持 --start/--stop-address）
objdump -d --start-address=0x38EBBFC --stop-address=0x38EC400 /tmp/wx_arm
```
找到形如 `adrp xN, <page>` + `add xN, #<off>` 指向的常量地址，再读出内容：
```bash
dd if=/tmp/wx_arm bs=1 skip=$((0x<常量VA>)) count=32 2>/dev/null | xxd
```
> 已确认的锚点示例：`insertPaySysMsg` 相关函数会构造字符串 **`native_applet`**（13 字节，arm64 位于 `0x898c586`）。

### 3. 在 x86_64 切片里反向定位
- 字符串本身在 `__cstring`，两个切片内容相同、地址不同。
- 用 `otool -tV /tmp/wx_x86` 反汇编（量大，建议配合 `grep` 找 `## "字符串"` 注释），
  或对 x86_64 做全量反汇编建立「字符串 → 引用它的函数」索引。
- 用同一锚点字符串确定 x86_64 函数后，函数入口 VA 即所需地址。

### 4. 数据模板（rawMessageTemplate）
- 若该模板是纯只读常量，可用 arm64 的 616 字节在 x86_64 里做字节匹配定位。
- ⚠️ 实测 arm64 的 `0x7861730` 区域是高熵且含重复，**可能内嵌切片相关指针**，
  直接字节匹配未必成立，需在反汇编器里确认其引用点。

### 5. 验证（务必先验证再写真机）
- 填好地址后 `sh Rely/build_framework.sh` 重新编译。
- 用 `lldb` attach 到一份**测试用**微信，确认补丁点的反汇编是预期的函数序言（function prologue），
  机器码长度足够容纳 12 字节 inline jump，且不会切断后续被跳转进来的指令。
- 确认 `insertPaySysMsgToSession`、`messageWrapFromRaw` 等调用约定（x86_64 参数走
  `rdi/rsi/rdx/rcx/r8/r9`，C++ `this` 在 `rdi`）与函数签名一致。

## 实测进展与结论（2026-06-21，CLI 逆向）

已用命令行做了完整尝试，结论是**这部分必须上反汇编器**，原因有据可查：

1. ✅ `LC_FUNCTION_STARTS` 方法可靠：
   ```bash
   objdump --macho --function-starts /tmp/wx_x86 > /tmp/fs_x86.txt   # 34.5 万个函数入口
   ```
   5 个已知 arm64 地址（hook 目标 / messageWrapFromRaw / messageWrapDestruct /
   insertPaySysMsg / multiOpen）全部确认是函数入口，dylib 与 build 268853 匹配。

2. ✅ 已生成可复用的索引（约 1GB，放 /tmp，仅用 grep 查询）：
   ```bash
   otool -tV /tmp/wx_x86 > /tmp/dis_x86.txt
   otool -tV /tmp/wx_arm > /tmp/dis_arm.txt
   grep -nE 'literal pool for:|Objc message:' /tmp/dis_x86.txt > /tmp/xref_x86.txt
   ```

3. ❌ **关键障碍**：把已知 arm64 目标函数的函数体逐一检查后发现——
   - 防撤回链 4 个函数（hook 目标 0x2846E84、messageWrapFromRaw 0x482F54C、
     messageWrapDestruct 0x2123AC0、insertPaySysMsg 0x38EBBFC）**函数体内 0 个字符串引用**，
     没有任何可用于跨架构匹配的字符串锚点。
   - 多开函数 0x1C4EA8 引用 ObjC class/selector，但 `otool -tV` 解析为
     `Objc class ref: bad class ref` 和通用 `_objc_msgSend`，拿不到可锚定的名字。

   ⇒ 这些函数只能靠**调用图结构 + ObjC 元数据解析 + 反编译**来跨架构匹配，
     即 IDA/Hopper（+ BinDiff/Diaphora 做 arm64↔x86_64 函数比对）。grep/otool 无法可靠完成。

### 建议的最终路线（反汇编器）
1. IDA/Hopper 分别加载 arm64、x86_64 两个切片。
2. 在 arm64 切片用本仓库已知地址定位 6 个目标函数，重命名。
3. 用 BinDiff/Diaphora 对两切片做函数比对，自动得到 x86_64 对应函数入口。
4. 人工复核（尤其 hook 目标的函数序言要能容纳 12 字节 inline jump）。
5. 填入 `RevokePatch.mm` 的 x86_64 profile，`build_framework.sh` 重建，**先在 WeChat.app 副本上验证**。

## 风险提示
- 写错地址 / patch 点 → 微信崩溃或行为异常。请勿在唯一主力微信上直接试错。
- 建议拷贝一份 `WeChat.app` 到别处或用测试账号验证通过后，再安装到日常微信。
