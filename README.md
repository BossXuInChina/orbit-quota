# Orbit Quota

A native macOS menu bar app for Antigravity, Codex and Grok Build quotas, with a local usage dashboard. Built with SwiftUI and AppKit for Apple Silicon.

**1.10.8** 在同一个菜单栏弹窗里查看订阅剩余额度、重置时间、最近 30 天的额度记录和本机请求统计。点击顶部图表展开用量面板，点「收起」返回。两个视图共用磨砂背景，支持深浅模式、减少动态效果和降低透明度。

<img src="docs/preview.png" alt="使用虚构账号演示额度卡片和可选的 Agy Sync 联动" width="386">

## 从源码构建

需要 Apple Silicon Mac、macOS 14 或更新版本、近期的 Xcode 命令行工具以及可用的 `/usr/bin/python3`。macOS 26 和相应 SDK 支持玻璃折射，较早系统使用磨砂背景。构建无需下载第三方库。

```sh
git clone https://github.com/BossXuInChina/orbit-quota.git
cd orbit-quota
./build.sh
open "build/Orbit Quota.app"
```

应用使用本地临时签名，未经 Apple 公证。启动后在菜单栏点击图标，Dock 中没有窗口。需要常驻时，把应用复制到“应用程序”，再到 macOS 的“登录项”中添加。

## 配置服务

只需安装你使用的服务对应的 CLI。首次使用默认手动刷新额度。右上角的刷新按钮会同时查询已配置的账号，设置中可选每 15、30 或 60 分钟自动刷新。点卡片查看历史，将鼠标移到额度条上可查看具体重置时间。

| 标签页 | 配置 | 显示内容 |
| --- | --- | --- |
| Antigravity | 在设置中添加 1 至 3 个邮箱，使用官方 agy 登录 | 已连接账号的 5 小时与周额度 |
| ChatGPT | Codex CLI 或内含 codex 的桌面端，使用 ChatGPT 登录 | 主账号及可选 Plus 账号的 Codex 限额、重置次数和额外点数 |
| Grok Bot | 已登录的 `~/.local/bin/grok`，支持 `usage --json` 和 `whoami --format json` | Grok Build 当前账号的套餐周额度 |

- **Antigravity** 支持在 `~/.local/bin`、`/opt/homebrew/bin` 或 `/usr/local/bin` 查找 agy。「连接账号」通过 Safari 授权并核对邮箱，使用独立的 CLI 主目录。「桌面端登录」会改变共享 CLI 登录，验证成功后会尝试重启已运行的 Antigravity，请先保存工作。
- **Codex** 默认使用 `~/.codex`。已在 `~/.codex-plus` 单独登录的 Plus 账号会获得独立卡片和历史。普通聊天次数和 API 余额不计入 Codex 额度。
- **可选 T3 Code 联动** 需要另行配置兼容的 Agy Sync 助手。仓库不安装助手，也不创建或修改 T3 的提供商配置。检测到 `~/.local/lib/orbit-agy-sync/select_t3.py` 后，应用可读取本机 T3 的 Agy Sync 显示名称，并按用户选择调用助手切换新任务的账号。助手需支持公开版的账号目录，已运行的任务不会自动迁移。没有助手也可以查询额度和用量。
- **CLI 更新** 在设置里按工具检查版本，确认后才执行更新。更新器支持 `~/.local/bin` 下的 agy 和 grok，以及用 npm 安装到 `~/.homebrew` 前缀的 Codex。其他安装方式请使用原包管理器。更新前请先结束相关 CLI 任务。

## 用量统计与隐私

运行期间，应用会在启动时和此后约每分钟增量读取本机已有的 Codex、Antigravity、WorkBuddy 和 DSH 会话日志，包括已配置的 Plus、T3 和独立 agy 目录。DSH 压缩日志需要 zstd。即使额度设为手动刷新，本地采集仍会运行。无需 CC Switch，也无需代理。Grok 目前仅支持查询周额度。

用量面板可按日期、应用、供应商、模型、时间段和状态筛选。请求数、Token、缓存、延迟和费用来自本机记录，可能与多人共用的订阅额度不同。费率为本地参考值，未定价的请求不计入费用，缺失的状态码不推断为成功。

- 额度查询、登录和版本检查会访问对应服务。本地采集器不上传日志，不保存对话正文，使用哈希标识来源和请求。
- 公开版沿用偏好域 `app.orbitquota.trial` 和目录 `~/Library/Application Support/OrbitQuotaTrial/`。邮箱和设置保存在用户偏好中，`quota.sqlite` 存额度历史，`usage.sqlite` 存本地用量和增量采集位置，均未额外加密。独立 agy 目录可能包含登录信息，请勿分享数据目录。
- 设置里的「清除额度历史」只影响额度记录。若需删除本机用量索引，请先退出应用，再移除该目录下的 `usage.sqlite` 及其同名 WAL、SHM 文件。保留原始 CLI 日志时，下次启动可重新建立索引。

## 开发与测试

在 Mac 上运行 `./test.sh` 执行离线检查，覆盖额度解析、身份核对、动效曲线、面板渲染、用量统计、日志去重和 CLI 更新逻辑。测试截图写入 `build/`，上图由虚构账号生成。

## 许可

项目源码按 [MIT 许可证](LICENSE) 发布。Orbit Quota 是独立项目，与各服务商无隶属关系。第三方名称和商标归各自权利人所有。
