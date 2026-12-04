# Sticky Boards macOS 多板块桌面便签框架

基于原生 SwiftUI、AppKit、CoreText、EventKit 构建的零第三方依赖 macOS 桌面待办基础框架。默认纯本地运行，开箱即用，同步功能全部按需开启。

[English README](README.md) · [贡献指南](CONTRIBUTING.md) · [MIT 协议](LICENSE)

## 核心特性

- **零依赖原生架构**，纯 SwiftPM 管理，不封装 Electron，不引入第三方包；支持菜单栏常驻（`LSUIElement`）、窗口置顶、跨桌面显示、POSIX 文件锁单实例保护。
- **职业模板一键切换**，内置 7 套常见职业预设（通用效率、高校教师、程序员、硕博学生、产品经理、独立创作者、运营管理），在「职业模板 · 板块设置」中点选即可预览三板块名称、配色，支持导入导出标准 JSON 模板（见 [templates/README.md](templates/README.md)），也可逐项自由改名、换色、按需隐藏板块（至少保留一个可见）。
- **本地优先存储**，所有待办以 `0600` 权限原子写入本机 Application Support 目录，损坏文件原样保留不覆盖；支持子待办独立完成日统计、分组内拖拽排序。
- **精细富文本排版**，锁定字号的局部加粗斜体编辑（`⌘B`、`⌘I`），轻量 Markdown 序列化；默认采用思源宋体（回退系统华文宋体）搭配 `Latin Modern Roman`（`1.08×` 光学比例），渲染层自动加入 `0.25em` 中英数字视觉留白。
- **可选同步扩展位**，首次启动完全离线，不发起网络请求；需要日历联动时，在日历面板勾选启用即可下拉任选本机 macOS 日历中的可写日历（iCloud、Google、Outlook、本机日历）；需要云端同步时，可实现 [RemoteSyncAdapter.swift](Sources/StickyCore/RemoteSyncAdapter.swift) 中的 `RemoteTaskSyncAdapter` 协议接入自定义后端。
- **自带 API 智能提取（`feat/llm-inbox` 测试版）**，点击顶部星标按钮或菜单栏 `⌘L` 打开智能提取面板，直接粘贴短信、邮件、会议通知，大模型自动解析事项标题、具体日期、归属板块、主题建议、需准备事项清单；支持用户自配 DeepSeek、OpenAI、Google Gemini、Anthropic Claude、OpenRouter、本机 Ollama、自定义 OpenAI 兼容接口，API Key 仅托管于 macOS 钥匙串，所有提取项须经人工核对勾选才会写入便签。

## 快速上手

需要 macOS 13 或更高版本，安装 Xcode Command Line Tools（Swift 5.9+）。

```bash
git clone https://github.com/bcqs-BrownCodedQuantumSynergy/macos-sticky-boards.git
cd macos-sticky-boards

# 直接以纯本地模式运行
swift run OutputSticky
```

打包独立 `.app` 应用（默认临时签名，无需配置证书）：

```bash
./scripts/build.sh
open "dist.noindex/Sticky Boards.app"
```

通过环境变量自定义应用名、Bundle ID、签名身份：

```bash
STICKY_APP_NAME="工作便签" \
STICKY_BUNDLE_ID="com.example.sticky" \
STICKY_SIGN_IDENTITY="Apple Development: Your Name" \
./scripts/build.sh
```

## 自动化测试

```bash
./scripts/check.sh
```

验收脚本自动执行：

- 50 组 `StickyCoreChecks` 纯 Swift 核心检查（任务持久化、子待办统计、三向合并、职业模板往返、自定义板块配置、可选日历设置、富文本解析、LLM 配置校验、结构化提取解析）。
- 8 进程并发单实例锁竞争验收（[check-single-instance.py](scripts/check-single-instance.py)）。
- 原生界面引擎检查（`OutputSticky --check-local`），验证原生日历热力图 371 格命中、辅助功能操作、字体字重、中英自动留白、职业模板切换、纯本地任务读写闭环。
- 本机 Mock LLM 端到端集成验收（[check-llm-mock.py](scripts/check-llm-mock.py)），验证 OpenAI 兼容自动降级重试、Anthropic 原生协议、主题项目创建、准备清单子待办持久化。
- `templates/` 下 14 份中英文职业模板 JSON 结构校验。

## 私人定制分叉方式

在个人私有分叉中，只需调整 [AppProfile.swift](Sources/OutputSticky/AppProfile.swift) 里的应用名、Bundle ID、本机数据目录名、默认板块名称、同步模式，其余个人账号、远端连接配置一律放在本机 Application Support 目录，不写入源码，便于持续拉取上游框架更新。
