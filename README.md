# Codex Meter

**Mac 菜单栏看额度，iPhone 桌面看最近一次同步。**
A native macOS menu bar monitor for Codex usage, with optional Scriptable widgets for iPhone.

[下载 Mac 1.2.18 + Widget 1.9.24](https://github.com/aiboookaa-pixel/codex-meter/releases/tag/v1.2.18) · [手机设置](Scriptable/README.md) · [排障](docs/TROUBLESHOOTING.md) · [English](#english) · [MIT](LICENSE)

| macOS | iPhone |
| --- | --- |
| <img src="docs/mac.jpg" width="340" alt="Mac 额度面板"> | <img src="docs/widget.jpg" width="400" alt="桌面中号组件预览"> |

左图为原生面板测试截图，右图为组件模拟预览。两图均使用示例数据。独立开源项目，与 OpenAI 无隶属关系。

## 一眼看懂

- 菜单栏默认显示剩余比例。C 代表 5 小时，W 代表每周。切换到已用模式会显示“已用”。
- 点击查看进度条、下次重置和倒计时。用量达到 80% 和 95% 可分别提醒。自动规划按剩余额度与时间估算预算。
- 官方客户端提供赠送重置数据时显示次数和到期时间。提前恢复记录显示本机发现变化的时刻，实际用券时间可能更早。应用不会执行重置。
- Mac 监听额度事件，约每分钟再核对一次。网络中断时标记缓存。iPhone 从自己的 iCloud 读取快照，刷新时机由 iOS 决定。

## 安装与升级

1. 需要 macOS 13+，以及已登录、支持 App Server 和额度接口的 Codex 客户端或 CLI。先确认客户端可用。
2. 从上方发布页下载 CodexMeter-macOS.zip，用同页 SHA256SUMS 校验。解压后把 CodexMeter.app 拖入“应用程序”。升级前先退出旧版，替换原应用，避免启动两个副本。
3. 安装包为本地临时签名，未经 Apple 公证。若系统阻止打开，请先核实来源，或按下方说明自行构建。无需关闭系统安全防护。
4. 启动后查看菜单栏。找不到客户端时，进入设置选择含 Codex 的应用并重新连接。只用 Mac 可以到此为止。
5. 手机端可选。按[安装步骤](Scriptable/README.md)选择 Scriptable 文件夹并安装同名脚本。升级时保留组件参数，覆盖旧脚本并在手机运行一次。

## English

**C** shows the remaining five-hour quota and **W** the weekly quota. Click for reset times, usage, optional alerts and pacing estimates. Gift dates depend on the local client. Recovery times are observations. Codex Meter never triggers a reset.

Requires macOS 13+ and a signed-in Codex client or CLI supporting the local App Server. Download the universal ZIP from [Releases](https://github.com/aiboookaa-pixel/codex-meter/releases), verify its checksum, quit any previous copy, then move CodexMeter.app to Applications. The build is ad-hoc signed and not notarized. You may also build from source.

For iPhone, enable iCloud for Scriptable, run a script once, then choose the Scriptable folder in Mac settings. Copy Scriptable/CodexMeter.js there, run it on iPhone and assign it to a Scriptable widget. iOS controls redraw timing. No OpenAI sign-in is needed on the phone. The interface is primarily in Chinese.

## Build & test

Install Xcode and Node.js. Run from the repository root.

```sh
xcodebuild test -project CodexMeter.xcodeproj -scheme CodexMeter -destination 'platform=macOS'
node Scriptable/Tests/CodexMeter.test.cjs
bash scripts/build-release.sh
```

[数据格式](docs/DATA_CONTRACT.md) · [隐私](docs/PRIVACY.md) · [版本记录](CHANGELOG.md) · [贡献](CONTRIBUTING.md) · [安全](SECURITY.md)
