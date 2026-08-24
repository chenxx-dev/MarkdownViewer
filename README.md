# 墨阅 (MarkdownViewer)

> **墨色生香，阅见不凡。**
>
> 一款为 macOS 15+ 打造的原生 Markdown 编辑与实时预览应用。Swift 6.2 + SwiftUI，SPM 管理。


## 特性

- **默认纯预览**：打开即读；按 `⌘E` 进入双栏编辑（`NSTextView` + `WKWebView`），可切换左右 / 上下分栏。
- **标准 Markdown 内核**：基于 `swift-markdown` 的 CommonMark AST，支持 GFM 表格、任务列表、删除线、引用链接等扩展，并使用项目内安全 HTML 渲染器过滤危险链接和原始 HTML。
- **离线公式**：支持 `$...$`、`\(...\)`、`$$...$$`、`\[...\]` 以及 `math` / `latex` / `tex` 代码围栏；MathJax 与字体资源随应用打包，无需联网。
- **实时预览**：预览在 `WKWebView` 中渲染；编辑侧防抖约 **80ms** 后全量重解析，公式、Mermaid、代码高亮在预览层完成排版。
- **侧栏大纲**：`NavigationSplitView` 侧栏展示标题结构，点击可同步滚动预览中的对应位置。
- **样式**：支持同目录同名 `.css`、设置中的自定义 CSS，以及内置 `default.css`（浅色 / 深色跟随系统）。
- **本地文件访问**：当前正式包为非沙盒本地工具；预览只通过受控协议读取文档目录内的常见图片，拒绝绝对路径、目录穿越、符号链接越界和超过 8 MB 的资源。远程图片默认关闭，可在设置中显式开启。

## 系统要求

- macOS **15** 及以上
- Xcode / Swift 6.2 工具链（本地开发时）

## 安装（正式包）

1. 在 [Releases](https://github.com/chenxinxing/MarkdownViewer/releases) 下载最新的 `MarkdownViewer.app.zip`。
2. 解压后将 `MarkdownViewer.app` 拖入 **应用程序** 文件夹。
3. 若出现「无法验证开发者」，在 **系统设置 → 隐私与安全性** 中选择 **仍要打开**。

## 快捷键（与菜单一致）

| 快捷键 | 功能 |
|--------|------|
| `⌘O` | 打开文件 |
| `⌘S` | 保存 |
| `⌘⇧S` | 另存为 |
| `⌘E` | 切换编辑 / 预览模式 |
| `⌘\` | 编辑模式下切换分栏方向（横 / 竖） |
| `⌘B` / `⌘I` | 粗体 / 斜体 |
| `⌘K` | 插入链接 |

## 开发

Swift 包位于本目录（含 `Package.swift` 与 `Sources/`）。请在 **`MarkdownViewer` 目录下** 执行命令：

```bash
# 克隆仓库
git clone https://github.com/chenxinxing/MarkdownViewer.git
cd MarkdownViewer

# 调试编译并运行
swift build
swift run MarkdownViewer

# 解析器回归测试
swift test

# 可选：直接打开指定文件
swift run MarkdownViewer /path/to/file.md
```

Release 构建：

```bash
swift build -c release
```

本机验收依次执行 `swift test`、`swift build`、`swift build -c release` 和 `./package_app.sh`。

### 打包为 .app

在本目录执行：

```bash
./package_app.sh
```

脚本以 **release** 模式串行编译，在 `.build/package-staging` 中组装、校验并签名，全部成功后才替换现有 `MarkdownViewer.app`。Command Line Tools 环境会自动使用已安装的兼容 SDK；也可通过 `MARKDOWNVIEWER_SDK_PATH` 显式指定。

## 工程结构（摘要）

| 路径 | 说明 |
|------|------|
| `Sources/ViewModels/DocumentViewModel.swift` | 文档状态、解析调度、文件与 CSS 解析 |
| `Sources/Services/MarkdownParser.swift` | CommonMark/GFM AST、公式保护与安全 HTML 渲染 |
| `Sources/Services/LocalAssetService.swift` | 本地图片信任边界、大小检查与导出转换 |
| `Sources/Views/Preview/` | WKWebView 包装、HTML 模板、Coordinator、导出与资源协议 |
| `Sources/Views/Editor/EditorView.swift` | 编辑器（NSTextView） |
| `Sources/Resources/` | 内置 CSS、本地化、Mermaid 与离线 MathJax 资源 |
| `package_app.sh` | 打 release 包并 codesign |
| `Info.plist` / `MarkdownViewer.entitlements` | 包元数据与签名权限 |

## 许可证

项目许可证以仓库根目录的 **LICENSE** 为准；第三方组件及其许可证见 **THIRD_PARTY_NOTICES.md**，对应许可证文本随应用资源一并分发。
