# Orbit Quota

A native macOS menu bar app for Antigravity, Codex and Grok Build quotas. Built with SwiftUI and AppKit for Apple Silicon.

在菜单栏查看剩余额度、距离重置的时间和最近 30 天的本机记录。支持中文界面、浅色与深色模式。只需安装你使用的服务对应的官方 CLI。

<img src="docs/preview.png" alt="使用虚构账号演示当前额度、上次记录和重置倒计时" width="386">

## 从源码构建

需要 Apple Silicon Mac、macOS 14 或更新版本，以及近期的 Xcode 命令行工具。构建使用系统框架，无需下载第三方依赖。

```sh
git clone https://github.com/BossXuInChina/orbit-quota.git
cd orbit-quota
./build.sh
open "build/Orbit Quota.app"
```

应用使用本地临时签名，未经 Apple 公证。启动后在菜单栏点击图标，Dock 中没有窗口。需要常驻时，把应用复制到“应用程序”，再到 macOS 的“登录项”中添加。

## 配置服务

| 标签页 | 需要安装并登录 | 显示内容 |
| --- | --- | --- |
| Antigravity | `agy` | 当前关注账号的 5 小时与周额度，其他账号显示上次记录 |
| ChatGPT | Codex CLI 或内含 codex 的 Codex 桌面端 | Codex 订阅限额，不含普通聊天次数或 API 余额 |
| Grok Bot | `~/.local/bin/grok`，支持 `usage --json` 和 `whoami --format json` | Grok Build 当前账号的套餐周额度 |

1. 使用 Antigravity 时，在设置中添加 1 至 3 个邮箱。只用其他服务可直接返回主页，选择标签页并刷新。
2. 默认手动刷新。可以在设置中选择每 15、30 或 60 分钟刷新。将鼠标停在额度条上可查看具体重置时间。过期的记录显示待确认，直至下次查询成功。
3. 点击账号查看历史。在设置底部可以退出应用。

Antigravity 支持在 `~/.local/bin`、`/opt/homebrew/bin` 或 `/usr/local/bin` 中查找 agy。点击“切换账号”会通过 Safari 启动官方授权，可能影响共用该 CLI 的应用。Orbit Quota 不会自动切换账号。

## 本地数据与隐私

应用使用官方 CLI 已有的登录状态，CLI 会访问相应服务。Orbit Quota 不上传额度历史。邮箱和设置保存在 macOS 用户偏好域 `app.orbitquota.trial`，历史位于 `~/Library/Application Support/OrbitQuotaTrial/quota.sqlite`，未额外加密。可在设置中清除历史。提交问题时请遮挡个人信息。

## 开发与测试

在 Mac 上运行 `./test.sh` 执行离线测试，覆盖额度解析、倒计时、登录流程和面板渲染。测试截图写入 `build/`，上图由测试账号生成。

## 许可

项目源码按 [MIT 许可证](LICENSE) 发布。Orbit Quota 是独立项目，与各服务商无隶属关系。第三方名称和商标归各自权利人所有。
