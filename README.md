<img src="Artwork/AppIcon.png" alt="水月主题的明日方舟键位助手图标" width="128" height="128">

# 明日方舟键位助手

为 Apple 芯片 Mac 上运行的 iOS 版《明日方舟》提供键位映射。助手常驻菜单栏，游戏位于前台时才注册快捷键。每次按键触发一次游戏内点击。

## 下载与安装

从 [Releases](https://github.com/doublehorse2000/arknights-keyboard-helper/releases/latest) 下载 `ArknightsKeys-…-macos-arm64.zip`，解压后把「明日方舟键位助手.app」移到「应用程序」。发布版适用于 Apple 芯片 Mac 和 macOS 14 或更新版本。

发布版使用临时签名，未经过 Apple 公证。核对下载来源后，可按 Apple 的说明批准首次打开。 [Apple 支持](https://support.apple.com/zh-cn/102445)

点击菜单栏的水母图标，打开「键位设置」即可找到两个权限入口。开启「辅助功能」以发送鼠标点击，开启「屏幕录制」以识别游戏按钮和显示取点预览。如果 macOS 提示退出并重新打开助手，选择该选项。常驻助手可从菜单栏暂停或退出，也可以在设置中开启「登录时启动」。

## 从源码构建

需要 Apple 芯片 Mac、macOS 14 或更新版本，以及带 macOS 14 SDK 或更新 SDK 的 Xcode 命令行工具。游戏默认从 `/Applications/Arknights.app` 打开。

```sh
./build.sh
open 'dist/明日方舟键位助手.app'
```

可以把生成的 `.app` 移到「应用程序」后再开启权限，也可以用 `./build.sh '/path/to/明日方舟键位助手.app'` 指定一个新的输出位置。重新构建后，macOS 可能要求再次授权临时签名的应用。

## 发布新版本

从要发布的提交创建并推送 `vX.Y.Z` 标签。GitHub Actions 会用标签版本构建 `.app`，校验压缩包中的签名和架构，再将 ZIP 和 `SHA256SUMS.txt` 上传到对应的 GitHub Release。

已有标签可在 **Actions → Release macOS app → Run workflow** 中重新触发，选择 `main` 并填入标签。

## 默认键位

| 按键 | 操作 |
| --- | --- |
| `Esc` | 菜单返回，战斗暂停或继续，处理显示「点击画面以继续」的结算提示 |
| `Space` | 切换战斗倍速 |
| `Q` | 撤退当前选中的已部署干员 |
| `E` | 释放当前选中干员已就绪的技能 |

打开「键位设置 → 智能键位」可以修改或清除预设。智能键位依赖当前画面中可识别的按钮，游戏更新或界面比例变化可能影响识别。

## 自定义点位

1. 在游戏里打开要配置的画面，再进入「键位设置 → 自定义点位」。
2. 点击「添加点位」，在游戏预览里点击目标按钮。游戏画面变化后可点击「刷新游戏画面」。
3. 录入按键并选择场景。「战斗」也适用于选中干员时，该键有单独的「选中干员」点位时优先用后者。与智能键位重复时，匹配当前场景的自定义点位优先。

自定义点位按游戏窗口比例保存。键位保存在 `~/Library/Application Support/Arknights Keys/bindings.json`。游戏窗口画面用于本地识别和预览，存放在内存中。

## 目录

- `Sources/` 存放 Swift 源码，包括菜单栏应用、设置界面、键位配置和画面识别。
- `Resources/` 存放识别用的游戏按钮小图。游戏名称与界面素材归各自权利人所有。
- `build.sh` 构建并临时签名本地 macOS 应用。
