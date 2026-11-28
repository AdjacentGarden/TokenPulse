# TokenPulse

一个跨平台的本地 AI Token 用量与配额监控小工具，支持 macOS 菜单栏（SwiftUI）和 Windows 系统托盘（Electron），也附带命令行输出和本地网页模式。

平时同时用 Antigravity、Codex CLI、Claude Code、Trae CLI 这几个工具时，各自的用量记录分散在不同目录里，不方便直观查看当天消耗、实时速率和套餐余量，所以做了这个工具统一汇总。

welcome for PR!

## 主要功能

- 自动增量扫描本地会话日志，不需要配置代理，也不拦截客户端请求
- 按 Plan 套餐（支持自定义预算周期和缓存读折算权重）与 Token 类型（输入、输出、缓存读、缓存写、思考）分别统计
- 内置 25 个常见 AI 工具和模型厂商的品牌图标，自动适配浅色与深色主题
- 统计近 5 分钟滚动 TPS、所选时段活跃均速与峰值 TPS，以及近 15 分钟活跃会话数
- 可选接入 OpenRouter、DeepSeek、OpenAI Admin、Anthropic Admin 的官方余额与用量接口
- 支持切换 5 小时 / 今日 / 7 天 / 30 天 / 全部时间范围，支持全量（含缓存读）与净消耗口径切换及 CSV 导出

## 支持的数据源

本地日志（只读扫描）：

| 工具 | 默认日志路径 | 说明 |
| --- | --- | --- |
| Antigravity | `~/.gemini/antigravity/brain` | 解析对话 transcript |
| Codex CLI | `~/.codex/sessions` | 同时扫描 `archived_sessions` 和 `~/.codex-*`，同步日志中的 `rate_limits` 配额与积分 |
| Claude Code | `~/.claude/projects` | 包含子代理会话，按 `message.id` 去重 |
| Trae CLI | `~/.trae/cli` | 扫描 `sessions` 与 `archived_sessions` |
| Gemini CLI | `~/.gemini/tmp` | 支持 `.json` 和 `.jsonl` 会话记录 |

云端 API（在设置页手动填入自己的 Key 后启用）：OpenRouter、DeepSeek、OpenAI Admin API、Anthropic Admin API。

## 快速开始

### macOS

需要 macOS 14+ 和 Swift 6（Xcode 16+）。

```bash
# 编译并打包菜单栏应用
./scripts/build_app.sh
open build/TokenPulse.app

# 生成 DMG 安装镜像（输出到 build/）
./scripts/build_dmg.sh

# 运行测试
swift test

# 命令行查看统计
./build/tokenpulse-cli --range today
```

### Windows

Windows 版本在 `windows/` 目录下，需要 Node.js 20+。

```powershell
cd windows
npm install

# 启动系统托盘应用
npm start

# 打包安装包（NSIS 安装向导 + 单文件便携版，输出到 windows/dist/）
.\scripts\build-win.ps1
```

也可以直接双击 `windows\build-win.bat` 完成打包。如果不想安装桌面端，可以直接运行本地网页或命令行模式：

```bash
cd windows
npm run web                 # 默认监听 http://127.0.0.1:17654
npm run cli -- --range today
npm test
```

## 目录结构

```text
TokenPulse/
├── Package.swift
├── Sources/
│   ├── TokenPulseCore/     # 日志解析、配额引擎、API 拉取、配置存储
│   ├── TokenPulseApp/      # macOS SwiftUI 菜单栏界面
│   └── TokenPulseCLI/      # macOS 命令行工具
├── Tests/                  # Swift 单元测试
├── scripts/                # macOS .app / .dmg 打包脚本
├── windows/                # Windows Electron 托盘版、Web 版、CLI 与测试
└── .github/workflows/      # Windows 自动构建 workflow
```

## 本地配置与缓存路径

- macOS：`~/Library/Application Support/TokenPulse/`（`config.json`、`parse_cache_v6.json`）
- Windows：`%APPDATA%\TokenPulse\`（`config.json`、`parse_cache_win_v1.json`）

日志解析与统计都在本地完成，除非你在设置里主动配置了云端 API Key，否则不会向外发起网络请求。

## License

MIT
