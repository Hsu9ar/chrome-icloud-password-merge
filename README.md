# 密码合并助手

简体中文 | [English](README.en.md)

一个离线的 macOS 原生应用，用来比对 Google Chrome 和 Apple iCloud（“密码”App）的密码，去重、处理冲突，并生成可以导入“密码”App 的 CSV。

![密码冲突的左右对照界面](文档/图片/conflict.jpg)

*截图中均为虚构数据。*

## 它能做什么

- 导入 Chrome 和 Apple 密码 App 导出的 CSV，支持拖拽
- 自动分类：完全重复、Chrome 独有、iCloud 独有、密码冲突、内部重复、疑似同一账号
- 左右对照冲突，逐条选择保留 iCloud、采用 Chrome、两条均保留或暂不处理，可撤销
- 可选“选择后自动跳到下一个”，连续处理大量冲突
- 导出前核对数量、遗漏和重复，导出后回读校验
- 不能靠 CSV 完成的修改，会列成人工清单

**它不会猜测。** 应用不判断哪个密码更新，不自动合并 `www.` 或子域名，格式异常的行也不会被悄悄跳过，而是单独列出。

## 安全设计

- **系统级断网**：启用 App Sandbox，权限只有“读写用户主动选择的文件”，没有网络权限
- **只在内存中处理**：账号数据不写日志、缓存或数据库，退出即清除
- **默认隐藏密码**：点击才显示，不自动复制到剪贴板
- **不改动原始数据**：不访问钥匙串和浏览器数据库，拒绝覆盖导入的原始文件
- **没有第三方依赖**

构建后可以自己核查权限：

```bash
codesign -d --entitlements - 密码合并助手.app
```

细节和**无法保证的事项**见[安全审计说明](文档/3-安全审计说明.md)。

## 下载

不想自己构建的话，可以到 [Releases](https://github.com/Hsu9ar/chrome-icloud-password-merge/releases/latest) 下载 `PasswordMerge-1.1-arm64.zip`，里面有应用、使用指南和虚构测试数据。需要 Apple Silicon Mac 和 macOS 15 或更高版本。

应用没有 Apple 公证，第一次打开时 macOS 会拦下它：

1. 双击一次应用，看到提示后点“完成”，不要移到废纸篓。
2. 打开“系统设置 → 隐私与安全性”，在页面下方找到这个应用，点“仍要打开”。

只有从本项目的 Releases 页面下载，并且核对过下面的校验值时，才建议这样做。介意的话，请从源代码构建。

```bash
shasum -a 256 ~/Downloads/PasswordMerge-1.1-arm64.zip
```

结果应与 Release 页面上写的 SHA-256 一致。

## 构建

需要 Apple Silicon Mac、macOS 15 或更高版本，以及 Apple 命令行工具（`xcode-select --install`）。

```bash
git clone https://github.com/Hsu9ar/chrome-icloud-password-merge.git
```

```bash
cd chrome-icloud-password-merge && ./源代码/build.sh
```

脚本会运行全部测试，并在项目文件夹中生成 `密码合并助手.app`，双击即可打开。

如果只安装了命令行工具，需要 macOS 26 或更早版本的 SDK；macOS 27 SDK 的 SwiftUI 需要完整的 Xcode。

## 使用

1. 下载后，用浏览器打开[使用指南.html](使用指南.html)，按步骤操作。
2. 可以先用[虚构测试数据](虚构测试数据/)熟悉界面。
3. 处理真实密码前请断网，并且不要把 CSV 放在 iCloud Drive、Dropbox 等同步文件夹。
4. 完成后删除所有 CSV，并清空废纸篓。

## 已知限制

- Apple 导入 CSV 时[不会覆盖已有密码](https://support.apple.com/guide/passwords/mchl2f1a184c/mac)，所以“采用 Chrome”的账号需要手动修改
- 开发时没有把导出文件导入真实的“密码”App 验证，请先按指南用两个虚构账号试导入
- 通行密钥、“使用 Google / Apple 登录”、信用卡无法迁移
- 界面目前只有简体中文
- 应用没有 Apple 公证，首次打开需要手动允许

测试范围和没有测试的项目见[测试结果](文档/2-测试结果.md)。

## 说明

代码由 [Claude Code](https://claude.com/claude-code) 编写，没有经过第三方安全审计。处理真实密码前，请自行评估并保留原有密码的备份。

欢迎提交 Issue，但**请不要上传真实的密码、CSV 或含有账号信息的截图**。

本项目与 Google、Apple 无关。以 [MIT 许可证](LICENSE)发布。
