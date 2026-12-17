# ⚠️ 警告 / WARNING

## 🔴 仅限 Intel (x86_64) 测试
本分支**只在 Intel Mac 上测试过**，Apple Silicon (M1/M2/M3/M4) **未测试**。

## 🔴 微信版本限制
防撤回目前适配 Intel 微信 4.1.10.53（build 268853）、4.1.12（build 269340）、
4.1.13（build 269631）、4.1.15（build 270102/270135）、4.2.0（build 270348/270353）和 4.2.1（build 270604）；
其他版本不保证可用。

## 🔴 分支说明
**必须使用 `feat/intel-x86_64-support` 分支**，不要使用 `master` 分支。

## 🔴 不可用功能
以下功能在本分支中**不可用**（点击会提示"暂时不支持此功能"）：
- ❌ 退群监控
- ❌ 使用系统浏览器

## All Windows 快捷键唤出闪动修复

Intel 微信 4.1.15（build 270135）、4.2.0（build 270348/270353）和 4.2.1（build 270604）已加入窗口动画修复，
可保留设置中的 `Visibility scope →
All Windows`。补丁在批量恢复前关闭动画，完成后恢复原值；前后台唤出、最小化和多个窗口
恢复已在 4.1.15 验证；4.2.0 的 build 270348 已验证前后台唤出，build 270353 已验证后台唤出。详细依据见
[窗口快捷键闪动诊断](SovietExtension/Rely/WeChat_窗口快捷键闪动诊断.md)。

## 🔴 风险声明
**所有功能仅在我的个人电脑上测试过**，不保证在其他设备上稳定。  
**谨慎安装**，使用风险自担。建议先在备用账号/环境测试。

## macOS 反复询问“访问其他 App 的数据”

插件注入后必须重新签名 `WeChat.app`，修改后的应用不再具有腾讯原始签名身份。新版 macOS
会把它读取原微信数据容器视为访问其他 App 的数据。选择 **Allow** 授予的是范围较窄的
App Data 权限，不是完全磁盘访问；选择 **Don’t Allow** 后微信无法读取原账号数据。

安装器会从干净备份中提取微信原始沙盒 entitlements，再对注入后的主程序签名。这样
`WeChatAppEx` 子进程可以继承正确的沙盒上下文，macOS 26 不会把每次新建的子进程都当成
新的 App Data 请求。

不授予完全磁盘访问权限时，安装后若首次启动出现提示，选择一次 **Allow** 即可继续使用。
重新安装插件、微信自更新或再次签名后可能需要重新选择一次 **Allow**；不要在每次启动时
运行安装器或重签名脚本。

如果同一份 App 在没有更新或重签名的情况下仍每次询问，可以先退出微信，执行
`tccutil reset SystemPolicyAppData com.tencent.xinWeChat`，再启动并 Allow 一次。完全磁盘访问
权限只是绕过这类代码身份变化的备用方案，并非防撤回功能的必需权限。企业受管设备还可由
MDM 下发仅含 `SystemPolicyAppData` 的 PPPC 策略；Apple 不允许用户手动安装这种策略。

---

## 🙏 致谢 / Credits

本项目基于原作者 **MustangYM** 的作品 [SovietExtension](https://github.com/MustangYM/SovietExtension) 进行修改。

**感谢原作者的开源贡献！**

本项目的目的是使该插件在 **Intel (x86_64)** 架构上可用。  
安装、卸载、功能说明等请参考原作者的 README：  
👉 https://github.com/MustangYM/SovietExtension

---

## 📝 说明 / Disclaimer

本项目仅为个人兴趣爱好，基于学习目的对原代码进行修改，使其支持 Intel 架构。

**如果原作者或版权方认为本项目侵犯了您的权益，请告知，我会立即下架并删除相关代码。**

---
