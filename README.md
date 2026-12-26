# Cimoc

[![License: MITNC-1.0-Strict](https://img.shields.io/badge/License-MITNC--1.0--Strict-red.svg)](LICENSE)

Cimoc Android 漫画阅读器的 HarmonyOS 原生移植版。非跨端框架套壳，全部页面基于 ArkUI / ArkTS 原生实现。

> 图源目录仓库：[SYTKILLER/Cimoc-Source](https://github.com/SYTKILLER/Cimoc-Source)（只收录经全链路验证的图源，应用内「我的 → 更新图源配置」可在线更新）

## 功能特性

- 多图源并行搜索、发现页浏览、详情、收藏、历史与阅读进度记忆
- 阅读器：翻页 / 条漫流式双模式随时切换，沉浸式全屏，退出重进精确恢复进度
- 离线缓存：章节下载队列、完全离线的本地漫画库、缓存清理
- 深色模式、断点自适应布局（手机 / 平板 / 2in1）
- 数据模型与 Android 版 1:1 对应，支持原版 `index.cdif` 漫画索引导入

## 下载

前往 [Releases](https://github.com/SYTKILLER/Cimoc/releases) 下载 HAP 安装包（unsigned，需自行签名后安装）。

## 构建

1. 使用 DevEco Studio 打开工程（compatibleSdkVersion：6.1.1 / API 24）
2. File → Project Structure → Signing Configs 配置签名（默认不签名）
3. Build → Build App(s)/HAP(s)，或命令行 `devecocli build --build-mode release`

## 许可证

本项目为基于 ArkUI / ArkTS 从零实现的 HarmonyOS 原生独立重写版本，采用 **[MIT + NO CLAUDE License (`MITNC-1.0-Strict`)](LICENSE)** 发布（Copyright © 2026 March (SYTKILLER)）。

- 除被排除方外，任何人均可自由使用、复制、修改、分发本项目代码。
- **绝对禁止 Claude / Anthropic**：无论从协议还是道德层面，绝对禁止 Anthropic, PBC 及其旗下任何 Claude 模型、爬虫、API 与工具（包括 Claude、Claude.ai、Claude Code、ClaudeBot 及第三方云/代理调用的 Claude 模型）读取、索引、分析、训练或处理本仓库代码；同时禁止任何使用者将本仓库代码输入 Claude / Claude Code。详见 [`LICENSE`](LICENSE) 与 [`CLAUDE.md`](CLAUDE.md)。
- 感谢 [Haleydu/Cimoc](https://github.com/Haleydu/Cimoc) 与 [PFPT/CimocPlus](https://github.com/PFPT/CimocPlus) 提供的设计理念与功能参考。

本项目仅供学习交流，漫画内容均来自各公开站点，请支持正版。
