# Codex Meter Scriptable Widget

这个脚本只读取 Mac Codex Meter 写入 iCloud Drive 的只读额度快照，不登录 OpenAI，也不保存 Token、Cookie、账号或聊天内容。

## 从旧版升级

将 1.9.24 的 CodexMeter.js 覆盖到原目录，沿用原名与参数。在手机上运行一次。配合 Mac 1.2.18 使用，仍兼容 schema 1。

## 首次安装

1. 在 iPhone 安装 Scriptable。
2. 确认系统设置中已为 Scriptable 开启 iCloud。
3. 在 iPhone Scriptable 中至少创建并运行一次任意脚本，确保 Scriptable 的 iCloud Documents 已建立并同步到 Mac。
4. 在 Mac 打开 Codex Meter → 设置。
5. 开启“同步到 iPhone”。
6. 在系统文件夹选择器中选择“iCloud Drive / Scriptable”根目录。
7. 确认 Mac 成功生成 `Scriptable/CodexMeter/usage.json`。
8. 将完整的 `CodexMeter.js` 放入 Scriptable。可以在 Mac 的 Scriptable iCloud 文件夹中保存，也可以复制到 iPhone Scriptable 新脚本。
9. 在 iPhone Scriptable 中手动运行一次 `CodexMeter`，确认能够读取数据。
10. iPhone 长按桌面，或进入锁屏编辑界面。
11. 添加 Scriptable Widget。
12. 在 Widget 配置中选择 `CodexMeter` 脚本。

## 尺寸与点击

桌面小号和中号显示两种额度。锁屏矩形显示两种额度，圆形默认 5H，参数填 `weekly` 切换到每周。

点击会打开 Scriptable，重新读取 iCloud。需要自动返回桌面时，在 iPhone 快捷指令中新建「Codex Meter 返回桌面」，只添加「前往主屏幕」动作。长按桌面小号或中号组件 → 编辑小组件 → Parameter 填 `return-home`。首次运行按提示授权。清空参数恢复手动返回。

## 数据延迟

保持 Mac 应用运行并开启同步。手机点击只重读快照，无法唤醒 Mac 或强制 iOS 重绘。双栏按较早的更新时间判断新鲜度。赠送日期来自缓存、离线或超过 30 分钟未核对时会提示待确认。请勿分享真实 usage.json。
