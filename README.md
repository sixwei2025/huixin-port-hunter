<div align="center">

<img src="assets/showcase/hero-banner.jpg" width="100%" alt="汇芯进程猎手 · 三色 AI 端口与孤儿进程卫士" />

# 汇芯进程猎手 · 三色 AI 端口与孤儿进程卫士

### `huixin-port-hunter` — 磁盘清理姐妹篇，红黄绿三色一键清扫 AI 幽灵进程与遗忘端口

![Agent Skills Specification](https://img.shields.io/badge/Agent_Skills-Specification-C8102E?style=flat-square)
![Runtime](https://img.shields.io/badge/macOS_13+-Native_Swift_AppKit-18181B?style=flat-square)
![Guard](https://img.shields.io/badge/Three--Color_Guard-SIGTERM_First-B45309?style=flat-square)
![License](https://img.shields.io/badge/License-MIT-059669?style=flat-square)

> **版本**：`v1.0.0`（2026-12-26） ｜ **更新日志**：[CHANGELOG.md](CHANGELOG.md) ｜ **开源协议**：[MIT License](LICENSE) ｜ **灵感致谢**：[NOTICE.md](NOTICE.md)
>
> 🔴 **作者：袁六伟 · 台州汇芯**｜一人 AI 公司创业者，学员 7000+，客户 100+，覆盖近 20 个行业，得到 / 华为分享老师  
> 📮 更多 AI 工具实测与自动化实战，关注 **公众号 / 视频号：袁六伟**

[痛点对比](#一痛点对比清硬盘--清进程双剑合璧) · [新手一键安装](#新手安装把链接发给-ai) · [三色安全体系](#二红黄绿三色安全分级与沙盒演练) · [四步清扫架构](#三四步安全扫描与优雅释放流水线) · [关于作者与生态矩阵](#五关于作者与汇芯开源矩阵)

</div>

---

## 新手安装：把链接发给 AI

不用背 `lsof` 和 `kill` 命令！打开 **Antigravity、WorkBuddy、Codex、Claude Code** 或其他支持读取仓库并执行本地命令的 AI 智能体，直接复制下面这段话发到对话框：

```text
帮我安装这个仓库里的技能：
https://github.com/sixwei2025/huixin-port-hunter
```

安装完成后，你可以直接问 AI：「**这个技能怎么用？帮我把 5432 端口提前加进绿灯保护白名单。**」

> 说明：安装技能协议与本地编译桌面菜单栏应用 `~/Applications/HuixinPortHunter.app` 会依次自动完成（需 macOS 13+ 及系统自带 Swift 工具链）。

### 开发者命令行安装

```bash
# 方式 A：通过 skills CLI 安装技能协议
npx skills add sixwei2025/huixin-port-hunter

# 方式 B：克隆仓库并一键编译启动汇芯进程猎手
git clone https://github.com/sixwei2025/huixin-port-hunter.git
cd huixin-port-hunter
bash scripts/build_and_install.sh
```

---

## 一、痛点对比：清硬盘 + 清进程双剑合璧

用 AI 写完代码、跑完自动化录屏，Mac 经常莫名其妙风扇狂转、内存吃紧，或者起个新项目就报 `Address already in use`。罪魁祸首往往是后台藏着一堆忘关的 Vite/Node 服务和僵尸无头浏览器。**汇芯进程猎手**与 [`huixin-disk-cleaner`](https://github.com/sixwei2025/huixin-disk-cleaner)（汇芯磁盘清理）沿用同一套红黄绿三色安全体系，让普通人也能一眼看懂、放心清理。

<img src="assets/showcase/comparison-card.jpg" width="100%" alt="传统端口排查与汇芯进程猎手对比" />

| 核心维度 | 终端手敲 `lsof` / `kill -9` | 汇芯进程猎手（`huixin-port-hunter`） |
| :--- | :--- | :--- |
| **定位项目归属** | 满屏 `node`、`python` 分不清谁是谁，极易误杀 | 自动反查真实项目文件夹路径，点一下访达直达源码目录 |
| **无头浏览器僵尸** | `lsof` 根本查不到没开端口的 Playwright 僵尸进程 | 专项抓取 `--headless` / `playwright` / `rod` 残留并标红 |
| **防误杀保护** | 错敲一个 PID 就把微信、代理或 AI IDE 端掉 | 系统核心与自定义白名单锁死绿灯，绝不纳入一键清理 |
| **退出方式** | 动辄暴力 `kill -9` 可能导致本地数据库损坏 | 优先 `SIGTERM` 优雅停止，即时播报累计释放内存 MB |

---

## 二、红黄绿三色安全分级与沙盒演练

<img src="assets/showcase/ui-showcase.jpg" width="100%" alt="汇芯进程猎手三色分级展示" />

---

## 三、四步安全扫描与优雅释放流水线

<img src="assets/showcase/pipeline-architecture.jpg" width="100%" alt="汇芯进程猎手四步架构图" />

| 步骤 | 模块 | 核心动作 | 自动安全校验 |
| :---: | :--- | :--- | :--- |
| **01** | 端口 + 孤儿双扫描 | 批量调用 `lsof -iTCP -sTCP:LISTEN` 与 `ps`，同步反查项目 `cwd` 目录、内存 MB 与运行时长 | 单次批扫描，静默常驻 CPU `< 0.2%` |
| **02** | 三色分级引擎 | 自动区分红灯幽灵残留、黄灯本地开发服务、绿灯系统与白名单核心进程 | 绿灯保护项禁用一键清理按钮 |
| **03** | 优雅终止与交互直达 | 一键清理红灯全部幽灵，黄灯卡片支持浏览器预览、访达定位、加锁保护与优雅停止 | 默认优先 `SIGTERM`，不删任何磁盘文件 |
| **04** | 内存释放账单与沙盒 | 实时统计本次累计清理项数与释放内存 MB；顶部小烧瓶一键启动无害 `:19888` 测试靶标 | 白名单持久化至本地 JSON 随时可改 |

---

## 四、目录结构、白名单与诚实边界

```text
huixin-port-hunter/
├── README.md                              # 项目详情页（含新手 AI 直装指南）
├── SKILL.md                               # Agent Skills 规范技能协议
├── LICENSE                                # MIT 开源协议
├── NOTICE.md                              # 致谢与灵感原作者声明
├── CHANGELOG.md                           # 版本变更记录
├── whitelist.example.json                 # 自定义绿灯白名单模板
├── assets/
│   ├── AppIcon.icns                       # 定制 Retina 应用图标
│   └── showcase/                          # 1600px 高清视觉展示素材
├── scripts/
│   ├── build_and_install.sh               # 一键编译并安装至 ~/Applications/
│   └── uninstall.sh                       # 一键干净卸载脚本
└── src/
    └── HuixinPortHunter.swift             # 纯原生 Swift / SwiftUI 完整源码
```

- **自定义白名单**：点击面板中任意服务的小锁图标即可加锁/解锁，持久化保存于 `~/.config/huixin-port-hunter/whitelist.json`（格式见 [whitelist.example.json](whitelist.example.json)）。
- **诚实边界**：仅清理当前用户权限下可操作的进程，不申请 `sudo` 提权、不触碰系统根进程，也不删除任何磁盘文件（硬盘清理请配合使用 [`huixin-disk-cleaner`](https://github.com/sixwei2025/huixin-disk-cleaner)）。

### 致谢与致敬

本项目全部代码均由我们独立从零编写并以 **MIT License** 开源。在「轻量原生菜单栏端口管理与 SIGTERM 优雅退出」的产品理念上，真诚致敬 [**PortKiller**](https://github.com/gupsammy/PortKiller)（`gupsammy`）。详见 [NOTICE.md](NOTICE.md)。

---

## 五、关于作者与汇芯开源矩阵

我是 **袁六伟**，台州汇芯创始人，得到 / 华为分享老师，多家企业的 AI 落地顾问；累计带出实战学员 **7000+**，服务企业商单客户 **100+**（覆盖近 **20** 个行业）。欢迎关注 **微信公众号 / 视频号：袁六伟**。

| 开源仓库 | 核心定位 | 协议 |
| :--- | :--- | :---: |
| [`huixin-port-hunter`](https://github.com/sixwei2025/huixin-port-hunter) | **汇芯进程猎手**：红黄绿三色 AI 幽灵进程与遗忘端口清理卫士（本仓库） | MIT |
| [`huixin-disk-cleaner`](https://github.com/sixwei2025/huixin-disk-cleaner) | **汇芯磁盘清理**：面向 AI 与视频创作者的三色分级硬盘治理工具（姐妹篇） | MIT |
| [`huixin-agent-notch`](https://github.com/sixwei2025/huixin-agent-notch) | **汇芯灵动岛**：MacBook 物理刘海多 AI 智能体实时监工条 | MIT |
| [`huixin-voice-ink`](https://github.com/sixwei2025/huixin-voice-ink) | **汇芯口述**：按住说话离线 AI 语音听写 + 自动去口癖与热词纠偏 | MIT |
| [`huixin-desk-studio`](https://github.com/sixwei2025/huixin-desk-studio) | **汇芯桌面工坊**：一键桌面分类归档 + 晨曦山海壁纸与落日专注球 | MIT |
| [`huixin-skills-manager`](https://github.com/sixwei2025/huixin-skills-manager) | **汇芯技能管家**：本地多平台 Agent Skills 统一管理与同步中枢 | MIT |
| [`local-video-hub`](https://github.com/sixwei2025/local-video-hub) | **本地短视频中心**：多 AI 员工交片归档与选题查重管理台 | MIT |
