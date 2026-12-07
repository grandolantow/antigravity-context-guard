# Antigravity Context Guard（防 403 上下文守卫插件）

[English](README.md) | [简体中文](README.zh-CN.md)

一款面向 [Antigravity](https://antigravity.google) 的原生插件（生命周期 Hook + 配套 Skill），用于防止长对话触碰企业代理的单次 HTTP POST 上传体积上限（例如 **1 MB 拦截返回 `403 Forbidden`**）。

当对话体积越过代理上限时，甚至连 `/compact` 本身都可能因为请求体过大而被拦截。**Context Guard** 在每轮调用前后实时估算真实请求体大小，按阶段推送进度提示与 Windows 桌面弹窗，并在 **780 KB** 自动刹车——预留充足余量，确保 `/compact` 总能顺利完成。

---

## 核心特性

- **精准估算真实请求体（`guard_common.ps1`）**
  - 仅统计最近一次 `/compact`（`CHECKPOINT`）之后的活跃上下文，支持多轮压缩自动清零重算。
  - 综合计入基础系统/工具 Schema 开销、JSON 转义膨胀、单步封装开销、推理模型隐藏思考 Token 以及媒体附件体积。
  - 经过多轮压缩仍保持毫秒级解析速度（实测 10 次压缩约 0.5 秒）。
- **四级高可见度提示与自动刹车（`context_lock.ps1`）**
  - **250 KB（`🔵`）**：轻量进度条提示（0 Token 消耗）。
  - **500 KB（`🟡`）**：过半进度条提示（0 Token 消耗）。
  - **680 KB（`🟠`）**：醒目橙色横幅 + 一次性黄色 `> [!WARNING]` 警告卡片 + **Windows 右下角桌面弹窗**。
  - **780 KB（`🔴`）**：自动**硬刹车暂停**（`terminationBehavior: "terminate"`）+ 常驻 Windows 弹窗（20 秒防刷屏冷却），同时自动放行 `/compact` 命令。
- **大媒体文件拦截与红线读锁（`file_guard.ps1`）**
  - 拦截直接读取超过 **250 KB** 的图片/PDF/音视频等媒体文件，避免单个文件直接打爆 1 MB 额度。
  - 上下文达到 **780 KB** 红线后自动锁定 `read_file` / `view_file`。
- **零外部依赖（Windows 原生）**
  - 纯 Windows PowerShell 5.1 + 系统原生 WinRT `ToastNotificationManager`，无需安装 Python 或 Node.js。
- **附带配套 Skill（`skills/context-guard/SKILL.md`）**
  - 可直接在对话中让 Antigravity 查询当前上下文余量、修改阈值配置或运行自检测试。

---

## 环境要求

- **操作系统**：Windows 10 / Windows 11（自带 Windows PowerShell 5.1+）
- **客户端**：支持 `plugins/` 与 `hooks.json` 的 Google Antigravity

---

## 安装方式

### 方式一：直接克隆到 Antigravity 全局插件目录（推荐）

```powershell
git clone https://github.com/grandolantow/antigravity-context-guard.git "$env:USERPROFILE\.gemini\config\plugins\antigravity-context-guard"
```

### 方式二：使用安装脚本

```powershell
git clone https://github.com/grandolantow/antigravity-context-guard.git
cd antigravity-context-guard
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install.ps1
```

安装完成后 Antigravity 会自动发现并启用该插件（无需重启），随时可在 **Customizations → Plugins** 页面一键开关。

---

## 自定义配置

默认参数开箱适配 **1 MB（1024 KB）** 代理上传上限。如需自定义，可在插件根目录（或 `$env:PLUGIN_DATA\config.json`）将 `config.example.json` 复制为 `config.json` 并按需修改：

```json
{
  "proxyLimitKB": 1024,
  "redlineKB": 780,
  "warnKB": 680,
  "milestonesKB": [250, 500, 680],
  "mediaLimitKB": 250,
  "enableToast": true,
  "enableModelWarningCard": true,
  "toastCooldownSeconds": 20,
  "language": "zh"
}
```

| 配置项 | 默认值 | 说明 |
| :--- | :--- | :--- |
| `proxyLimitKB` | `1024` | 企业代理单次 HTTP POST 体积上限（KB）。 |
| `redlineKB` | `780` | 自动硬刹车红线（KB），为 `/compact` 留出安全余量。 |
| `warnKB` | `680` | 橙色预警、桌面弹窗及模型警告卡片的触发线（KB）。 |
| `milestonesKB` | `[250, 500, 680]` | 每轮压缩周期内各阶段进度提醒阈值（KB）。 |
| `mediaLimitKB` | `250` | 允许 `read_file` / `view_file` 直接读取的媒体文件体积上限（KB）。 |
| `enableToast` | `true` | 是否在预警和刹车时弹出 Windows 桌面通知。 |
| `enableModelWarningCard` | `true` | 是否在 `warnKB` 时让模型输出一次黄色 `> [!WARNING]` 卡片；设为 `false` 可全程 0 Token 消耗。 |
| `toastCooldownSeconds` | `20` | 连续触发硬刹车时桌面弹窗的最小冷却间隔（秒）。 |
| `language` | `"zh"` | 提示文案语言：`"zh"`（中文）或 `"en"`（英文）。 |

---

## 自检与测试

运行内置自动化测试脚本，验证 UTF-8 BOM 编码、四级阈值提醒、硬刹车、`/compact` 放行、大媒体拦截及 `config.json` 覆盖：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\test_hooks.ps1
```

---

## 目录结构

```text
antigravity-context-guard/
├── plugin.json                  # Antigravity 插件清单
├── hooks.json                   # 生命周期 Hook 注册配置（file-guard + context-lock）
├── config.example.json          # 可选用户配置模板
├── assets/
│   └── logo.svg                 # 插件图标
├── hooks/
│   ├── guard_common.ps1         # 日志解析、请求体估算与配置读取
│   ├── file_guard.ps1           # PreToolUse 大媒体拦截与红线读锁
│   ├── context_lock.ps1         # PreInvocation/PostInvocation 分级提醒与自动刹车
│   └── notify_toast.ps1         # Windows 原生 WinRT 桌面弹窗脚本
├── skills/
│   └── context-guard/
│       └── SKILL.md             # 配套 Skill（对话内查余量、调参数、跑自检）
└── scripts/
    ├── install.ps1              # Windows 一键安装/升级脚本
    └── test_hooks.ps1           # 自动化自检脚本
```

> **Windows PowerShell 5.1 提示**：`hooks/` 下的所有 `.ps1` 文件均采用 **UTF-8 with BOM（`EF BB BF`）** 保存，避免中文与 Emoji 乱码。二次开发时请保留 BOM。

---

## 开源协议

[MIT](LICENSE)
