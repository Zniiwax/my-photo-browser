# macOS 摄影文件夹浏览器 v1

依据《macOS 摄影文件夹浏览器 v1 UI/UX 设计文档》实现的原生 SwiftUI App（macOS 14+，已在 macOS 26 / Xcode 16.2 上构建验证）。

![App 图标](Resources/AppIcon-preview.png)

## 运行

```bash
cd PhotoBrowser
./Scripts/build_app.sh          # 编译并生成 Dist/PhotoBrowser.app
open Dist/PhotoBrowser.app      # 启动
```

也可以直接指定文件夹启动：

```bash
open -a "$PWD/Dist/PhotoBrowser.app" --args /path/to/photos
```

## 测试

```bash
swift test                      # 核心逻辑：扫描 / 元数据 / 瀑布流 / 持久化
swift Scripts/GenerateFixtures.swift            # 生成验证用照片文件夹（默认到项目的 Fixtures/）
swift run PhotoBrowser --selftest Fixtures      # 无界面跑通扫描→元数据→缩略图→布局
```

> 测试样本默认生成在项目的 `Fixtures/`（已加入 `.gitignore`，不会提交）。
> 也可以指定别的位置：`swift Scripts/GenerateFixtures.swift ~/Desktop/PhotoBrowserFixtures`

### 诊断开关（可选）

| 启动参数 / 环境变量 | 作用 |
| --- | --- |
| `--selftest <文件夹>` | 无界面自检，打印扫描 / 元数据 / 缩略图 / 布局结果后退出 |
| `--debug-log <文件>` | 把关键事件写入日志文件 |
| `PB_APPEARANCE=dark` / `light` | 强制窗口外观，用于检查深色模式 |

## 已实测验证的行为

- 生成 32 张 JPG/PNG/HEIC + 1 个损坏 RAW + 1 个正常 MOV + 1 个损坏 MOV 的样本，
  扫描结果 33 张照片（含 RAW）· 2 个视频，损坏文件显示占位而不是崩掉。
- 瀑布流在 1320 宽时自动 5 列；窗口变窄自动减列，照片保持原始比例不裁剪。
- 查看器：点击进入、←/→ 切换、ESC 返回、滚轮/捏合缩放（适应窗口 ↔ 100%）、放大后拖动平移、底部控制条与「n / 总数」。
- 视频：AVKit 原生播放控件（播放/暂停、进度、时间、音量、全屏、画中画），空格切换播放。
- 持久化：最近文件夹、最后查看的照片、瀑布流滚动位置、窗口尺寸位置、排序与显示偏好。
- 浅色 / 深色模式（全部使用系统语义颜色与材质）。
- 删除：瀑布流悬停按钮 / 右键菜单 / ⌘A 全选后批量删 / 查看器 ⌫，全部走系统废纸篓，
  底部提示可撤销；同名 RAW + JPEG 默认成对删除（可在菜单里关掉）。

## 查看器（沉浸式浏览）

打开大图后是三栏结构：**左侧纵向缩略图列表 · 中间大图 · 右侧信息栏**。

- 左侧缩略图按当前顺序排列，当前项高亮，点一下即可切换，←/→ 浏览时自动跟随滚动。
- 右侧信息栏显示文件与拍摄信息（读不到的行自动省略）：
  - 顶部一行曝光摘要：`SONY ILCE-7M4 · FE 24-70mm F2.8 GM II · 24 mm（等效 36 mm） · f/2.8 · 1/500 s · ISO 125`
  - 文件：名称 / 格式 / 大小 / 尺寸 / 比例 / 拍摄时间
  - 相机：机型 / 镜头
  - 曝光：焦距（含等效） / 光圈 / 快门 / ISO / 曝光补偿 / 测光 / 白平衡 / 闪光灯
  - 位置：经纬度 / 海拔（有 GPS 才显示）
  - 视频：时长 / 帧率 / 编码 / 音轨
- 两个面板都可以一键收起：顶部按钮或 `I`（信息）/ `T`（缩略图），选择会被记住；
  窗口变窄时也会自动收起，优先保证大图面积。
- EXIF 是**按需读取**的：只在打开某一张时读取，并缓存最近若干张，
  不会为了 1 万张照片的库去解析全部元数据。

## 显示密度

照片墙支持三档密度（••• 菜单 → 显示密度，选择会记住）：

| 档位 | 最小列宽 | 间距 | 1440pt 宽窗口下的效果 |
| --- | --- | --- | --- |
| 紧凑 | 240 | 10 | 5 列 × 约 267pt |
| 标准（默认） | 300 | 14 | 4 列 × 约 333pt |
| 大图 | 380 | 18 | 3 列 × 约 447pt |

## 排序

••• 菜单 → 排序 / 顺序，两个选择都会记住：

| 排序 | 顺序 | 效果 |
| --- | --- | --- |
| 文件名（默认） | 升序（默认） | 保持扫描顺序：递归 + 自然排序，同目录的文件相邻，即按文件夹分组 |
| 文件名 | 降序 | 上面那份顺序的镜像（同目录内文件名倒序，目录之间也倒过来） |
| 拍摄时间 | 升序 | 旧 → 新；没有拍摄时间的排在前面 |
| 拍摄时间 | 降序 | 新 → 旧 |

> 「文件名降序」不是把整个库打散成全局 Z→A，而是把当前列表整体翻转——
> 这样来回切方向看到的是同一份列表的正反面，不会突然重新分组。
> 拍摄时间相同时在两个方向上都按文件名自然排序（IMG_2 排在 IMG_10 前面），
> 保证顺序稳定、可复现。

## 删除（移到废纸篓）

删除**只做「移到废纸篓」**，不做任何不可恢复的永久删除 —— 随时可以在访达里找回来。

三个入口：

- **瀑布流**：鼠标悬停在缩略图右上角出现垃圾桶按钮；或直接右键 → 移到废纸篓。
- **批量**：⌘ 点击加选 / 减选，⇧ 点击按当前顺序连选，⌘A 全选。选中后顶栏出现
  「已选 N 项 · 移到废纸篓 · 取消」。
- **查看器**：顶栏垃圾桶按钮，或按 ⌫ / ⌘⌫。删掉当前这张会自动落到后面一张，
  后面没有了就往回退；整批删光则自动退出查看器。

删完底部会弹一条提示，**带「撤销」**：撤销就是把文件从废纸篓挪回原位、
按原来的下标插回列表。原文件夹已被删除或原路径已被同名文件占用时会失败并提示。

### RAW / JPEG 成对删除（默认开启）

同一张照片同时留 RAW 和 JPEG（iPhone 的 ProRAW 则是 HEIC + DNG）时，
删掉其中一张会剩个「半边」，所以默认把同名的 RAW 和位图一起删。
**只有该组确实同时存在 RAW 和位图时才会配对**，单独的 JPEG 不会被牵连。

在 ••• 菜单或「显示」菜单里可以关掉：**RAW / JPEG 成对删除**。

> 删除与撤销都不写用户的照片目录，只改动文件本身的位置（原处 ↔ 废纸篓）。

> 说明：视频播放使用 AppKit 的 `AVPlayerView`。SwiftUI 的 `VideoPlayer` 在
> SPM 打包的 App 中会因 `_AVKit_SwiftUI` 类型元数据问题直接崩溃，因此未采用。

## App 图标

```bash
swift Scripts/GenerateIcon.swift            # 生成 AppIcon.icns（macOS 26 风格：不透明方图，系统自己套圆角）
iconutil -c icns Resources/AppIcon.iconset -o Resources/AppIcon.icns
swift Scripts/GenerateIcon.swift --classic  # 传统 macOS 14/15 风格（自带圆角与阴影）
```

图标是矢量绘制的，改颜色或构图只要改脚本里的常量再跑一次即可，不需要设计工具。

> 为什么默认是「不透明方图」：macOS 26 会给每个 App 图标统一套用外形与阴影，
> 如果图标自己带圆角和透明边距，系统会把图形当成内容再放进一层灰色底板里，看起来像套了两层。

## 已实现的 v1 清单

| 文档要求 | 实现位置 |
| --- | --- |
| 拖拽文件夹 / 原生选择文件夹 | `RootView.onDrop`、`AppState.chooseFolder`（NSOpenPanel） |
| 递归扫描子目录 | `MediaScanner`（自然排序、跳过隐藏文件与 App 包、不跟随符号链接） |
| JPG / PNG / HEIC / RAW / 视频 | `SupportedFormats`、`MediaMetadataReader`（ImageIO + AVFoundation） |
| Masonry 瀑布流、保持原始比例不裁剪 | `MasonryLayoutEngine` + `GalleryView`（每列一条 LazyVStack） |
| Hover 轻量信息、RAW / 视频标识与时长 | `PhotoCell`、`VideoBadge` |
| 沉浸式查看器：缩放 / 平移 / 上一张下一张 / ESC | `ViewerView`、`ZoomableImageView`、`ViewerKeyMonitor` |
| 视频播放 / 暂停 / 进度 / 音量 | `VideoStageView`（AVKit `VideoPlayer` 原生控件） |
| 记忆最近文件夹、最后查看的照片、滚动位置 | `AppPersistence` + `AppState` |
| 删除（移到废纸篓）+ 撤销 | `TrashService`、`MediaPairing`、`ViewerAdvance` + `AppState` |
| 错误文件不阻塞图库 | 扫描按文件容错，缩略图失败显示占位 |
| 浅色 / 深色模式、SF Symbols、系统窗口 | SwiftUI 语义色 + `WindowConfigurator` |
| 不自建持久化缩略图缓存 | 仅 QuickLook + ImageIO + 内存缓存（`ThumbnailProvider`） |

## 结构

```
Sources/PhotoBrowserCore   # 纯逻辑：扫描、元数据、缩略图、瀑布流、持久化（可单测）
Sources/PhotoBrowser       # SwiftUI 界面：状态、照片墙、查看器、菜单
Tests/PhotoBrowserCoreTests
```

## 许可证

MIT，详见 [LICENSE](LICENSE)。

## 快捷键

| 键 | 行为 |
| --- | --- |
| ⌘O | 选择文件夹 |
| ⌘R | 重新扫描 |
| ⌘A | 全选瀑布流里的照片 |
| ⌘⌫ | 把选中项 / 当前大图移到废纸篓 |
| ESC | 退出查看器 |
| ← / → | 上一张 / 下一张 |
| 空格 | 视频播放 / 暂停 |
| I | 显示 / 隐藏右侧信息栏 |
| T | 显示 / 隐藏左侧缩略图列表 |
| ⌫ | 把当前大图移到废纸篓 |
| + / − | 放大 / 缩小 |
| 0 / 1 | 适应窗口 / 100% |
| F | 全屏 |
| 滚轮 / 双指捏合 | 缩放 |
| 触控板横向滑动 | 上一张 / 下一张 |
