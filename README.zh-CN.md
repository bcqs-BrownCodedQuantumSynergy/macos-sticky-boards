<p align="center">
  <img src="docs/assets/hero-banner.svg" alt="Sticky Boards for macOS：本地优先的悬浮多板块待办、7 套职业模板与 371 天热力图" width="100%">
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-13%2B-2E664A?style=flat-square&amp;logo=apple&amp;logoColor=white" alt="macOS 13+">
  <img src="https://img.shields.io/badge/Swift-5.9%2B-F05138?style=flat-square&amp;logo=swift&amp;logoColor=white" alt="Swift 5.9+">
  <img src="https://img.shields.io/badge/Zero%20Dependencies-3C8C63?style=flat-square" alt="零第三方依赖">
  <img src="https://img.shields.io/badge/License-MIT-1A3D2B?style=flat-square" alt="MIT 协议">
  <img src="https://img.shields.io/github/stars/bcqs-BrownCodedQuantumSynergy/macos-sticky-boards?style=flat-square&amp;color=C27D1A&amp;label=GitHub%20Stars" alt="GitHub Stars">
</p>

<p align="center">
  <a href="README.md">English</a> | <strong>简体中文</strong>
</p>

零第三方依赖、本地优先的 macOS 原生悬浮多板块待办框架，基于 SwiftUI、AppKit、CoreText 与 EventKit 构建。

<table>
  <tr>
    <td width="360" valign="top" align="center">
      <img src="docs/assets/preview-main.png" alt="Sticky Boards 主窗口：三列悬浮待办板块与 371 天完成热力图" width="340">
    </td>
    <td valign="top">
      <ul>
        <li><strong>莫奈磨砂悬浮画布</strong>：菜单栏常驻、始终置顶的半透明窗口，映衬莫奈公有领域画作。</li>
        <li><strong>三板块同屏 + 一年热力图</strong>：三列待办同时可见，底部展示 371 天完成热力图。</li>
        <li><strong>零第三方依赖</strong>：纯 Swift Package Manager 构建，不使用 Electron、npm 或任何第三方包。</li>
        <li><strong>本地优先 JSON</strong>：原子写入、<code>0600</code> 权限；首次启动完全离线。</li>
        <li><strong>原生富文本排版</strong>：CoreText 中英光学配对，支持 <code>⌘B</code>、<code>⌘I</code> 行内加粗斜体与 Markdown 序列化。</li>
      </ul>
    </td>
  </tr>
</table>

## 7 套职业模板与自由定制

在板块设置中点选即可一键切换三块板的名称与配色。每套模板使用独立的三色配色，任意板块都可改名、换色、隐藏，或导出为可分享的 JSON 模板。

<p align="center">
  <img src="docs/assets/templates-gallery.svg" alt="7 套内置职业模板与自定义 JSON 模板总览" width="100%">
</p>

<details>
<summary><strong>查看板块设置中的模板选择面板</strong></summary>
<br>
<p align="center">
  <img src="docs/assets/preview-templates.png" alt="板块设置中的职业模板选择面板与配色预览" width="420">
</p>
</details>

- 7 套内置模板：通用效率、高校教师、程序员、硕博学生、产品经理、独立创作者、运营管理。
- 7 种配色：紫、蓝、绿、琥珀、珊瑚、青墨、岩灰。
- 独立 JSON 模板见 [templates/README.md](templates/README.md)，`templates/en/` 与 `templates/zh-CN/` 下共提供 14 份可直接导入的文件。

## 为什么选择原生 SwiftUI / AppKit？

| 能力 | Sticky Boards | 常见 Electron 待办应用 |
| --- | --- | --- |
| 依赖 | 零第三方 Swift 包，仅使用 SwiftPM | 内置 Chromium，npm 依赖树庞大 |
| 体积与资源 | 原生 SwiftUI / AppKit 系统框架，不打包浏览器内核 | 随应用分发 Electron 运行时与浏览器引擎 |
| 离线与隐私 | 默认完全离线，本地 JSON 使用 `0600` 权限，开启前不发网络请求 | 常需账号登录与云端同步，遥测较常见 |
| 多板块与热力图 | 三板块同屏 + 371 天 NSView 完成热力图 | 多为单列表或网页仪表盘 |
| 日历同步 | 可选 EventKit 双向同步任意可写 macOS 日历 | 仅云端同步或付费集成 |

## 可选日历与后端适配器

- **默认零网络**：未开启适配器前不发任何网络请求。
- **EventKit macOS 日历同步**：在日历面板勾选启用后，任选一个可写的 macOS 日历（iCloud、Google、Outlook 或本机）双向同步。
- **自定义后端**：实现 [RemoteSyncAdapter.swift](Sources/StickyCore/RemoteSyncAdapter.swift) 中的 `RemoteTaskSyncAdapter` 协议即可接入自有服务。

> **实验性预览：BYOK LLM 智能粘贴**
> 位于 `feat/llm-inbox` 分支，尚未合入 `main`（v0.2.0）。自带 API Key 保存在 macOS 钥匙串；粘贴内容解析为候选任务，保存前必须人工确认。

## 快速上手

需要 macOS 13 或更高版本，并安装 Xcode Command Line Tools（Swift 5.9+）。

```bash
git clone https://github.com/bcqs-BrownCodedQuantumSynergy/macos-sticky-boards.git
cd macos-sticky-boards

# 直接运行本地优先应用
swift run OutputSticky
```

打包独立 `.app` 应用（默认临时签名）：

```bash
./scripts/build.sh
open "dist.noindex/Sticky Boards.app"
```

通过环境变量自定义应用名、Bundle ID 与签名身份：

```bash
STICKY_APP_NAME="工作便签" \
STICKY_BUNDLE_ID="com.example.sticky" \
STICKY_SIGN_IDENTITY="Apple Development: Your Name" \
./scripts/build.sh
```

## 自动化验证

```bash
./scripts/check.sh
```

依次执行 49 组 `StickyCoreChecks`、8 进程单实例锁竞争、无界面 AppKit / CoreText 检查（`OutputSticky --check-local`），以及全部模板 JSON 的结构校验。

## 架构与私人定制分叉

<p align="center">
  <img src="docs/assets/architecture.svg" alt="模块化架构：StickyCore 纯 Swift 核心库、OutputSticky 原生 macOS 外壳与可选适配器" width="100%">
</p>

`StickyCore` 保持纯 Swift 且不引入 AppKit 或 SwiftUI，`OutputSticky` 负责原生 macOS 外壳。私人分叉只需修改 [AppProfile.swift](Sources/OutputSticky/AppProfile.swift) 中的应用名、Bundle ID、Application Support 目录、默认板块与同步模式，无需改动共享核心模块；凭据与服务端配置请留在源码目录之外。

<p align="center">
  <sub>默认磨砂背景采用莫奈 1882 年公有领域画作《Cliff Walk at Pourville》，详见<a href="Resources/ArtworkCredits.md">画作说明</a>。<br>
  本项目以 <a href="LICENSE">MIT 协议</a>开源。如果 Sticky Boards 对你的桌面有帮助，欢迎<a href="https://github.com/bcqs-BrownCodedQuantumSynergy/macos-sticky-boards">前往 GitHub 点个 Star</a>。</sub>
</p>
