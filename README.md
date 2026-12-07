<p align="center">
<img height="200" src="https://iina.io/img/icon.png">
</p>

<h1 align="center">IINA（个人定制版）</h1>

<p align="center">基于 IINA 官方 <code>develop</code> 分支的本地定制构建，重点重做了窗口视觉与侧边栏交互。</p>

---

## 一、代码来源与版本

| 项目 | 内容 |
| --- | --- |
| 上游仓库 | https://github.com/iina/iina |
| 拉取分支 | `upstream-develop`（跟踪上游 `develop`） |
| 基线提交 | `faaf6750de24d195dae54a32c6da97e2bfad44`（2026-12-02，*Add AudioBoost to community plugins (#6686)*） |
| 基线 tag | `v1.5.1-41-gfaaf6750`（即 `v1.5.1` 之后第 41 个提交） |
| 版本号 | `MARKETING_VERSION = 1.5.2`，`CURRENT_PROJECT_VERSION = 183` |
| 实际验证环境 | macOS 15.8.1 (24H32) + Xcode 26.3 + Apple Silicon (arm64) |

> 所有改动提交在本仓库的 `custom-ui` 分支（最新提交 *fix: 区分程序触发的窗口动画与真实边框拖拽，修复标题栏双击缩放后位置偏移*），与上游 `develop` 分支存在差异，不是官方发布版本。

## 二、编译前的准备

### 1. mpv 及依赖库（必须）

仓库不包含二进制依赖。`deps/lib` 下需要有 48 个 dylib（libmpv、FFmpeg、libass、libplacebo 等）。如果 `deps/lib` 为空，先下载预编译库：

```console
./other/download_libs.sh
```

可选参数：

- `--arch universal|arm64|x86_64`：默认下载通用二进制
- `--version <VERSION>`：下载指定版本的依赖，例如 `--version 1.5.2`
- `--parallel <N>`：并发下载数（默认 5）

脚本会把已有的 `deps/lib` 移到废纸篓，再创建全新的目录。

### 2. yt-dlp（在线播放 / 下载需要）

`deps/executable/youtube-dl` 必须存在。也可以手动链接本机安装的 yt-dlp：

```console
mkdir -p deps/executable
ln -s "$(which yt-dlp)" deps/executable/youtube-dl
```

### 3. Swift Package 依赖（首次构建自动下载）

工程依赖 `grmustache.swift`、`just`、`promisekit`、`sparkle`，首次构建时由 Xcode 自动 resolve，**需要联网**。已解析的版本记录在 `iina.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`。

### 4. App 图标资源（本目录已补齐）

上游 checkout 中没有工程所引用的图标集，本目录新增了 `AppIcon.appiconset`、`AppIconBeta.appiconset`、`AppIconDebug.appiconset`、`AppIconNightly.appiconset`，并把 `Configs/*.xcconfig` 中的 `ASSETCATALOG_COMPILER_APPICON_NAME` 改为对应的 `AppIcon` / `AppIconBeta` / `AppIconDebug` / `AppIconNightly`，否则会因找不到 AppIcon 而构建失败。

### 5. 签名

`Configs/Deployment.xcconfig` 中 `CODE_SIGN_IDENTITY = "-"`（ad-hoc 签名），Debug 构建会关闭 Hardened Runtime，因此**不需要 Apple 开发者账号**即可编译运行。

## 三、编译与运行

### 方式一：Xcode

打开 `iina.xcodeproj`，scheme 选择 `iina`，配置选择 `Debug`，`⌘B` 构建 / `⌘R` 运行。建议使用最新版 Xcode（本目录在 Xcode 26.3 上验证）。

### 方式二：命令行构建

```console
./build.sh
```

等价于：

```console
xcodebuild -project iina.xcodeproj -scheme iina -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath build build
```

产物在 `build/Build/Products/Debug/IINA.app`。

> 工程自带 `Install to /Applications` 构建阶段，构建成功后会自动把 App 安装（覆盖）到 `/Applications/IINA.app`。

### 方式三：构建 + 安装 + 启动

```console
./run.sh          # 构建 → 结束旧进程 → ditto 安装到 /Applications/IINA.app → 注册 LaunchServices → 启动
./run.sh <file>   # 构建并带文件启动
./install.sh      # 只构建 + 安装，不启动
```

> `run.sh` 每次都会先执行 `build.sh` 做增量编译，再安装运行，避免把 `build/` 里遗留的旧产物当成最新版本安装。

### 清理

```console
xcodebuild -project iina.xcodeproj -scheme iina clean
rm -rf build
```

## 四、相对上游的改动

### 4.1 新增 / 改造的功能

| # | 功能 | 说明 | 主要文件 |
| --- | --- | --- | --- |
| 1 | **停靠式侧边栏** | 展开侧边栏时窗口变宽（而不是覆盖视频），视频容器按侧边栏宽度预留左右 inset；收起时窗口缩回、inset 归零；屏幕宽度不够时以屏幕可视宽度为上限 | `SidebarController.swift`、`MainWindowController.swift` |
| 2 | **播放列表默认从右侧展开** | 默认值 `sidebarPlaylistDisplayAtLeading` 由 `true` 改为 `false` | `Preference.swift` |
| 3 | **侧边栏宽度可拖拽并记忆** | 拖拽侧边栏边缘调整宽度（上限为窗口宽度的 80%），松开后写入 `leadingSidebarWidth` / `trailingSidebarWidth`；拖拽过程中窗口与视频 inset 同步变化 | `SidebarController.swift` |
| 4 | **只有工具栏按钮能隐藏侧边栏** | 移除了「点击窗口空白处自动隐藏侧边栏」的逻辑，现在仅点击工具栏的侧边栏按钮才会收起 | `SidebarController.swift` |
| 5 | **控制条与标题栏全透明** | `TranslucentView` 新增 `.transparent` 样式（无模糊、纯透明）；底部/浮动控制条强制透明背景；标题栏 `titlebarAppearsTransparent` | `TranslucentView.swift`、`OSCBottomView.swift`、`OSCFloatingView.swift`、`MainWindowController.swift` |
| 6 | **控制条元素不透明度** | 播放控制图标 40%、时间标签 40%、工具栏图标 80%、播放列表面板小控件 60%；音量区域隐藏 | `MainWindowController.swift`、`SidebarPlaylistPane.swift` |
| 7 | **进度条 / 音量条可透出画面** | 左右轨道改用自定义绘制的半透明色：`MainSliderBarLeft` alpha 0.12、`MainSliderBarRight` alpha 0.06，音量条同步调整，避免轨道遮挡后方视频 | `Assets.xcassets/Colors/MainSliderBar*.colorset`、`VolumeSliderBar*.colorset` |
| 8 | **标题栏文件名样式** | 去掉文件名前的文件图标、标题字体改为 11pt 常规字重、标题栏透明无下边框 | `Titlebar.swift` |
| 9 | **OSD 位置与样式** | OSD 紧贴左上角三个窗口按钮下方（顶部间距 -8pt、左侧 0pt），字体与标题一致（11pt 常规字重），背景透明 | `MainWindowController.swift`、`OSDView.swift`、`OSDMessage.swift` |
| 10 | **切换播放列表条目保持窗口尺寸** | 切换条目时不再重新应用窗口尺寸规则；同时切换前保存上一个条目的播放进度，切回时从原位置继续 | `MainWindowController.swift`、`PlayerCore.swift` |
| 11 | **播放/暂停按钮视觉统一** | PDF 图标按 16pt 缩放，与控制条其它 SF Symbol 图标大小一致 | `Extensions.swift`、`PlayerWindowController.swift` |
| 12 | **移除 macOS 27 的 tabs role** | 去掉 `NSSegmentedControl.role = .tabs` 的兼容分支 | `SideBar.swift` |
| 13 | **新增构建脚本** | `build.sh`、`install.sh`、`run.sh`，一条命令完成构建与安装；`run.sh` 每次先增量编译再安装运行 | 仓库根目录 |
| 14 | **播放列表缩略图** | 用 FFmpeg 抽帧生成缩略图：默认定位到视频 10% 处（下限 5 秒，跳过片头），该处若为黑场则改取 50% 处，每次最多扫描 120 帧跳过纯黑帧；跳过封面流与时间轴缩略图流；按 2 倍缩略图宽度解码后居中裁剪为 16:9 填满单元格；内存 `NSCache`（上限 200 张）＋磁盘缓存；串行 utility 队列解码，同一路径的并发请求合并为一次解码，失败路径会被记住避免重复解码 | `FFmpegController.h/.m`、`SidebarPlaylistPane.swift` |
| 15 | **播放列表行布局放大** | 行高 `60/52` → `80/69`，缩略图 `135×76`（紧凑模式 `116×65`）；文件名 12pt，行高三等分，每行文字在自己的三分之一带内垂直居中，整体左上对齐；时长 9pt 显示在缩略图底部 | `SidebarPlaylistPane.swift` |
| 16 | **当前播放条目高亮** | 缩略图中央叠加白色向右三角标识；播放行背景绘制半透明 accent 色（alpha 0.16）圆角矩形，与其它条目明显区分；时长浮层底色改为透明，改用文字阴影保证在明亮画面上可读 | `SidebarPlaylistPane.swift` |
| 17 | **播放列表滚动策略区分** | 点击列表条目切换视频：列表保持原位不滚动；键盘上/下一曲切换：当前播放条目滚动到可视区域中央（`PlayerCore.shouldScrollPlaylistToPlayingEntry` 标记 → `scrollPlayingEntryToCenterIfNeeded()`）；打开播放列表侧边栏时，若当前播放条目不在可视区域（例如从欢迎窗口/历史记录继续播放长列表中的条目）则自动滚入并居中，侧边栏尚未布局时请求会挂起并在 `layout()` 中重试 | `PlayerCore.swift`、`SidebarPlaylistPane.swift` |
| 18 | **侧边栏标签栏压缩** | 标签图标 7pt（紧凑 6pt，原 14/13）、标签栏高度 26pt（紧凑 24pt，原 48/52 与 64）、标签文字 9pt（紧凑 8pt）、关闭按钮 18pt（紧凑 14pt，原 36/28），让列表更贴近窗口顶部 | `SideBar.swift` |
| 19 | **播放列表侧边栏宽度范围** | `widthRange` 由 `150...300` 调整为 `200...360`，配合更大的缩略图列 | `PlaylistViewController.swift` |
| 20 | **进度条预览重排** | 拖动进度条时的时间标签从进度条**上方**改到**下方**显示（底部控制栏场景居中于控制栏底边留白，空间不足时回退到上方），背景改为纯透明、内边距归零（高度 22 → 14）；缩略图与进度条的间距由原来的 32pt（时间标签 22pt + 上下各 5pt）两次减半到 8pt，缩略图定位改用进度条 `bounds` 而非 `frame`；缩略图落到进度条下方时紧贴时间标签 2pt | `TimePreviewView.swift`、`MainWindowController.swift` |
| 21 | **Control + 边框拖拽裁剪视频** | 按住 Control 拖动窗口四条边框时画面不再被拉伸：被拖的那条边向内移动、遮住画面的一部分，其它三条边原地不动；向内最多拉到普通最小窗口尺寸的一半（约 143×60）；松开 Control 后裁剪状态保持，之后（无论是否再按 Control）向外拉边框会逐步露出被遮住的画面，画面完整后自动结束裁剪。切换视频、进入全屏、双击标题栏缩放时自动清除裁剪 | `MainWindow.swift`、`MainWindowController.swift` |
| 22 | **普通拖拽只改变被拖方向** | 拖动单条边框时只改变该方向的尺寸，另一方向保持当前值，不再像上游那样联动改变对边；按住 Shift 仍按视频宽高比等比缩放；拖拽开始时记录被抓取的边框与窗口原点，AppKit 挪动窗口原点后由应用层还原，未拖动的边因此保持原位；四角拖拽仍按视频宽高比缩放。程序自己发起的窗口动画（全屏切换、标题栏缩放）不会被误判为拖拽，不参与原点还原 | `MainWindowController.swift` |
| 23 | **停靠侧边栏时的窗口最小尺寸** | 停靠侧边栏时最小宽度改为「侧边栏宽度 + 202pt」，避免窗口被缩得比侧边栏还窄、把视频区压成一条；收起侧边栏后恢复 285×120。202pt 来自浮动控制栏 required 级最小宽度 200pt 加左右各 1pt 内缩 | `MainWindowController.swift`、`SidebarController.swift` |
| 24 | **按视频尺寸计算窗口时计入侧边栏宽度** | 打开视频时按视频尺寸算出的窗口 frame 会加上侧边栏预留宽度，并在必要时按视频宽高比缩小以留在屏幕内；`window-scale` 与「缩放到视频大小」同样把侧边栏宽度排除在视频区之外 | `MainWindowController.swift` |

### 4.2 修复的问题

1. **展开侧边栏后拖拽窗口左上角必崩（EXC_BREAKPOINT / SIGTRAP）**

   崩溃栈全部位于 AppKit：

   ```
   -[NSThemeFrame mouseDown:]
     → -[NSWindow(NSWindowResizing) _resizeWithEvent:]
       → -[NSWindow _setFrameCommon:display:fromServer:]
         → -[NSWindow _adjustNeedsDisplayRegionForNewFrame:]   ← trap
   ```

   根因：为了让停靠侧边栏只改变窗口宽度，原先在展开时执行了 `window.aspectRatio = .zero`；当窗口宽高比被置 0、同时 IINA 又在不断重建窗口 frame（视频容器约束、侧边栏 inset 约束）时，用户一旦拖拽窗口进入 live resize，AppKit 内部重算脏区域就会命中断言。

   修复：不再把宽高比置零，而是设置一个非零宽高比 =「视频宽高比 + 侧边栏预留宽度」，收起侧边栏后再恢复纯视频宽高比。

   - 新增 `lockWindowAspectRatioForSidebar(dockedFrame:)`、`windowAspectRatio(includingSidebarsFor:height:)`
   - `setWindowAspectRatio` 统一把侧边栏预留宽度折算进宽高比
   - 已在真实进程中用模拟鼠标拖拽窗口左上角做多轮回归（展开 / 拖拽 / 收起 / 再展开 / 切视频 / 再拖拽），无崩溃、无约束冲突

2. **非法或重复的 `setFrame` 打断 AppKit 动画**

   `handleVideoSizeChange` 增加守卫：帧为 NaN / 零尺寸 / 小于最小窗口尺寸时直接忽略；帧与当前帧相同时跳过 `setFrame`，避免打断 AppKit 正在进行的动画。

3. **收起侧边栏时修改窗口 frame 触发 AppKit 断言**

   收起动画期间不再改动窗口帧；等滑出动画结束后再归还 inset、收缩窗口，宽高比恢复延迟到下一个 runloop。

4. **切换播放列表条目丢失播放进度**

   `playFileInPlaylist` 与上/下一曲逻辑在切歌前调用 `savePlaybackPosition()`，避免 mpv 不写 watch later 配置、切回时从头播放。

5. **「额外 mpv 选项」占位行导致每次启动弹出错误**

   在「设置 → 高级 → 额外 mpv 选项」点击「+」新增一行时，`addOptionAction` 会立刻把占位行 `name = value` 写入 UserDefaults；若用户没有接着编辑它，下次启动 mpv 就会尝试设置一个不存在的选项，返回 `-5`，并弹出「无法设置选项 --name=value（返回值 -5）。请在“设置-高级”中检查您的额外 mpv 选项」。

   修复：`saveToUserDefaults()` 在落盘前过滤掉仍含有占位内容（键为 `name` 或值为 `value`）的行，占位行只有被真正填写后才会被应用；同时清理了本机 UserDefaults 中已残留的占位配置。

6. **双击标题栏无法在「当前窗口」与「最大化」之间切换**

   双击标题栏原先依赖 AppKit 内置的标题栏双击缩放（受系统「双击窗口标题栏」偏好控制），而 IINA 窗口强制了视频宽高比（`NSWindow.aspectRatio`）。AppKit 计算的标准 frame 不考虑该约束，窗口实际落点与标准 frame 不一致，于是第二次双击时 AppKit 认为窗口还没有缩放，只播放系统提示音，无法还原成原来的大小。

   修复：

   - `MainWindow.sendEvent(_:)` 在事件分发前拦截标题栏双击，交给 `MainWindowController.handleTitlebarDoubleClick(_:)` 处理，并按系统偏好分别执行「最小化 / 不处理 / 缩放」（系统设置为「缩放」或「填充」时都交给 IINA 自己的按比例最大化逻辑）；
   - `toggleWindowZoom()` 自行记录「当前 frame」与「按视频宽高比撑满屏幕的 frame」，在两者之间切换，不再依赖 AppKit 的标准 frame；
   - 实现 `windowWillUseStandardFrame(_:defaultFrame:)`，让绿色缩放按钮等系统缩放路径也使用按比例的最大化尺寸。

   双击判定会排除标题栏上的按钮以及左上角红黄绿三个窗口按钮；标题文字区域与标题栏空白区域均按标题栏处理。标题栏拖动、视频区域双击全屏等原有行为不受影响。

   在此基础上还修复了「窗口拖到屏幕左上角后，第二次双击标题栏先缩小一下、随后又被自动最大化」的问题：

   macOS 15 (Sequoia) 的窗口管理器会把「刚好铺满屏幕」的窗口注册为平铺（tiled / fill）窗口。当系统「桌面与程序坞 → 连按窗口标题栏以」设置为「填充」时（`AppleActionOnDoubleClick = Fill`），`NSThemeFrame` 会在标题栏第二次点击的 `mouseUp` 阶段直接向 WindowManager 发送填充请求（`_resizeFromWindowManagerWithTargetGeometry:`），把应用层刚恢复的 frame 覆盖掉；只有窗口吸附在屏幕边缘、已被纳入平铺管理时才稳定复现。

   修复：

   - `MainWindow.sendEvent(_:)` 除了拦截标题栏双击的 `leftMouseDown`，还用 `swallowedTitlebarDoubleClick` 标记把紧随其后的 `leftMouseUp` 一并吞掉，使 `NSThemeFrame` 没有机会向 WindowManager 注册平铺状态；
   - `toggleWindowZoom()` 明确不使用 `NSWindow.zoom(_:)`（系统 zoom 会把铺满屏幕的几何注册成平铺窗口），窗口 frame 始终由应用层维护。

   已用模拟拖拽 + 双击的自动化脚本回归：窗口位于屏幕中间、边缘、左上角时，双击标题栏均可在初始窗口与最大化之间稳定来回切换，1.5 秒后复查 frame 无变化，系统日志中不再出现 IINA 的 `Add Tiled` 记录。

7. **打开视频后窗口自动撑满屏幕边缘**

   mpv 在打开文件期间会对同一个视频报告多次尺寸（例如先 `1280x720`、随后 `1280x719`）。`handleVideoSizeChange` 每次都会重新执行「调整窗口以适应视频大小」的规则，于是第二次报告把已经按设定尺寸/初始位置摆好的窗口再撑到屏幕边缘；同时「调整窗口以适应视频大小 = 适应屏幕」分支还会调用 `centeredResize(to:)` 直接放大到屏幕尺寸。

   修复：

   - 新增 `lastSizedFileURL` / `lastSizedVideoSize`，同一文件且宽高与上次相差 ≤ 1pt 的重复尺寸报告直接忽略（`Ignored insignificant video size change`），窗口关闭时清空记录；
   - mpv `geometry` 指定的初始窗口尺寸/位置优先于「调整窗口以适应视频大小」：打开期间的每一次尺寸报告都重新套用 geometry，避免第一次按 geometry 定位、后续报告又按「适应屏幕」规则放大。

   已在真实进程中打开 720p / 1080p 视频回归：窗口按设定尺寸打开后不再被撑到屏幕边缘，日志中出现 `Ignored insignificant video size change` 而不再出现第二次 `Resized window`。

8. **裁剪之后再次拖拽边框崩溃（EXC_BREAKPOINT / SIGTRAP）**

   崩溃栈位于 AppKit：

   ```
   -[NSThemeFrame mouseDown:]
     → -[NSWindow(NSWindowResizing) _resizeWithEvent:]
       → -[NSWindow _setFrameCommon:display:fromServer:]
         → -[NSWindow _adjustNeedsDisplayRegionForNewFrame:]   ← trap
   ```

   根因：裁剪期间为了能单向拖拽把窗口宽高比置为 `aspectRatio = .zero`，而 AppKit 在宽高比为 0 时再拖边框，内部重算脏区域会命中断言；此外原先在拖拽循环过程中就置零宽高比，同样会触发。

   修复：置零宽高比的同时把 `resizeIncrements` 设为 1×1（与停靠侧边栏的零比例变通一致），并把置零时机移到拖拽循环结束之后，避免在 AppKit 正在 resize 窗口时改宽高比。

   回归：裁剪到 143 宽 / 60 高后再普通拖拽向外拉，窗口正常放大，不再崩溃。

9. **切换视频后画面仍带着上一个视频的裁剪**

   裁剪改写的 `video-scale` / `video-align` / `video-pan` 会被 mpv 写进 watch later 文件；同一窗口换片、或重新打开被裁剪过的视频时，这些值会在文件加载阶段被恢复，新画面因此被放大、偏移。

   修复：新增 `resetCropForNewFile()`，在 `fileLoaded()` 与 `handleVideoSizeChange` 开头清空裁剪状态，并把 mpv 属性与默认值比较，发现残留就写回默认值（scale = 1、align / pan = 0）；watch later 文件随后只会保存非默认值，被污染的文件打开一次即可自愈。

10. **双击全屏 / 双击标题栏缩放后窗口位置偏移**

   现象：双击视频画面进入全屏时，窗口先被挪到屏幕角落再放大；退出全屏、或双击标题栏还原窗口大小时，尺寸正确但位置跑到了左下角。放大后四周留空白的视频（如 4:3）表现正常，放大后铺满屏幕宽度的视频（如 16:9）必现。

   根因：为「普通拖拽只改变被拖方向」记录拖拽锚点（`liveResizeAnchorFrame`）的 `windowWillStartLiveResize`，也会被 AppKit 为动画版 `setFrame` 触发——全屏切换与标题栏缩放的动画都会发出该通知。原先只用鼠标按键是否按下作判据：全屏动画期间鼠标没按下，本可排除；但双击标题栏时鼠标一直按着，且指针恰好靠近窗口上边缘，`borderEdges` 返回 `.top`，动画于是被当成拖拽，`windowDidResize` 每一帧都把窗口原点钉回动画起点。铺满屏幕宽度的窗口已被窗口管理器纳入平铺管理，应用层设置的原点不会被覆写，还原后便停在左下角。

   修复：

   - 新增 `isAnimatingWindowFrame` 标志，`toggleWindowZoom()` 统一改用 `setFrameAnimated(_:animate:)` 设置 frame（`setFrame(_:display:animate:)` 同步执行，动画期间标志一直有效）；
   - `windowWillStartLiveResize` 的判据改为 `!isAnimatingWindowFrame && NSEvent.pressedMouseButtons != 0`，程序发起的动画不再记录拖拽锚点，真实边框拖拽不受影响。

   回归：4:3 与 16:9 视频下，双击画面进出全屏、双击标题栏往返缩放（含连续多轮、全屏往返后再缩放）均精确回到进入前的位置，边框拖拽仍只改变被拖方向。

### 4.3 视频裁剪（Control + 边框拖拽）

#### 需求

常规拖动窗口边框时，画面会跟着窗口一起缩放（窗口锁定视频宽高比）。这里新增一种「取景器」式交互：按住 Control 拖动任意一条边框，画面尺寸与位置都不变，窗口只是遮住画面的一部分。

| 操作 | 期望行为 |
| --- | --- |
| Control + 向内拖动某条边框 | 被拖的那条边向内移动并遮住画面；画面本身不缩放、不位移，其它三条边与画面均保持不动 |
| 继续向内拖 | 直到窗口缩到普通最小尺寸的一半（`AppData.mainWindowMinSize` 285×120 的一半，约 143×60）为止，画面始终不再缩小 |
| 向外拖（是否按 Control 都一样） | 与普通单边拖拽完全一致：被拖的边向外移动，逐步露出之前被遮住的画面 |
| 画面重新完整显示 | 自动结束裁剪，恢复「画面随窗口缩放」的常规行为 |
| 松开 Control / 松开鼠标 | 裁剪状态保持，之后随时可以向外拉恢复 |

#### 实现细节

1. 裁剪状态（`MainWindowController`）：
   - `cropLockedWidth`：裁剪期间画面锁定的宽度，`nil` 表示未裁剪；
   - `cropOffsetLeft` / `cropOffsetBottom`：画面相对视频区域左/下边的偏移，保持不变即可让画面在屏幕上原地不动；
   - `cropZoomFactor`：mpv 因 zoom / panscan 把画面放大到「适配尺寸」之上的倍数；
   - `cropViewInset`：窗口 frame 与视频容器的差（标题栏 + 控制栏预留）。`windowDidResize` 里视频容器还没重新布局，只能用 `window.frame - cropViewInset` 估算新尺寸；
   - `cropSavedMPVSettings`：裁剪前 mpv 的 align / scale / pan / recenter 原值，用于结束裁剪时还原。
2. 事件拦截：`MainWindow.sendEvent` 先交给 `startControlCropDrag(for:)`，命中 Control + 边框按下后由 `dragCropBorder(edges:)` 自己驱动拖拽——用 `NSApp.nextEvent(matching:inMode:.eventTracking,dequeue:)` 消费拖动/松开事件，逐帧 `window.setFrame`，只移动被拖的那条边，对边固定，并夹在最小窗口尺寸内。
3. 锁定基准：`beginCroppingVideo()` 中由 `pinPictureAtDisplayedRect(in:fit:)` 读取 mpv 的 `osd-dimensions/w|h|ml|mr|mt|mb`（mpv 实际绘制画面时使用的矩形，已包含 zoom / panscan 的影响），换算到窗口坐标系下的画面宽度与偏移作为锁定基准；同时解锁窗口宽高比（`window.aspectRatio = .zero`），否则拖一条边会带着对边一起动。
4. 逐帧应用（`applyCroppingToVideo()`）：
   - `scale = 锁定宽度 / (适配宽度 × cropZoomFactor)`，X/Y 使用同一系数，保证画面不被拉伸；
   - `alignmentAndPan(offset:freeSpace:pictureSize:)` 把偏移映射成 mpv 的 `video-align-x/y`（-1 = 画面起点贴窗口起点，0 = 居中，1 = 画面终点贴窗口起点）；
   - 超出窗口范围的偏移（画面远大于窗口、或画面被拖到窗口外）改用 `video-pan-x/y` 表达，因为 align 本身无法把画面移出窗口；
   - 垂直方向取反（AppKit 自下而上，mpv 自上而下）；
   - 关闭 `video-recenter`，否则 mpv 会把有富余空间的那个轴重新居中，破坏「画面不动」；
   - 设置完成后 `videoView.videoLayer.update(force: true)` 强制同步重绘一帧。
5. 窗口回调：`windowDidResize` 用窗口原点位移反推 `cropOffsetLeft/Bottom`；`windowWillResize` 在裁剪状态下只保证最小尺寸、不再强制视频宽高比；`windowDidEndLiveResize` 结束时调用 `finishCroppingVideoIfNeeded()`，窗口已能显示整幅画面就清除裁剪。
6. 自动清除：`clearCroppingVideo()` 在切换视频（`handleVideoSizeChange`）、进入全屏（`windowWillEnterFullScreen`）、双击标题栏缩放（`toggleWindowZoom`）时调用，还原保存的 mpv 参数与窗口宽高比。
7. 最小尺寸减半（`windowMinSize`）：裁剪且没有停靠侧边栏时，`window.minSize` 改为普通最小值的一半（宽 285/2 ≈ 143，高 120/2 − 10 = 50 的 frame，屏幕上约 143×60；减 10 是为了抵消 AppKit 给 `minSize` 追加的标题栏高度）。同时 `updateWindowMinSizeForSidebars()` 把浮动控制栏的 required 级最小宽度（200pt）和 OSD / 附加信息 / 缓冲指示器的 required 级垂直约束临时降为低优先级，否则 Auto Layout 会在拖拽结束后把窗口撑回这些视图所需的尺寸；`clearCroppingVideo()` 结束后全部恢复。

#### 难点

1. **Control + 点击会被提前转成右键事件**。只把事件改写成左键再交给 `NSThemeFrame` 的话，右键菜单与「松开鼠标后窗口继续跟着指针走」都可能出现，所以改为完全自己驱动拖拽循环（`dragCropBorder`）。
2. **mpv 对齐参数的真实语义**。`video-align-x/y` 是 -1~1 的线性映射（-1 把画面起点对齐窗口起点，1 把画面终点对齐窗口起点），不是「富余空间按比例分配」；且 align 无法把画面移出窗口，画面悬停在窗口外必须叠加 `video-pan-x/y`。这些结论对照 mpv 源码 `video/out/aspect.c` 中的 `src_dst_split_scaling` 确认。
3. **坐标系翻转**。AppKit 原点在左下、mpv 原点在左上，垂直方向的 align / pan 都要取反，否则上下拖拽方向会相反。
4. **`video-recenter` 干扰**。窗口尺寸变化时 mpv 会自动居中画面，裁剪期间必须临时关闭并在结束时还原原值。
5. **窗口宽高比约束**。IINA 窗口设置了 `aspectRatio`，拖一条边会联动对边；裁剪期间必须置零，结束后再按视频宽高比恢复。零比例还必须搭配 1×1 的 `resizeIncrements`，否则 AppKit 在下一次边框拖拽时会断言崩溃。
6. **画面尺寸基准**。只用「按窗口算出的适配尺寸」作基准时，若用户先缩放（`Alt + =`）过画面再裁剪，画面会跳一下；改用 `osd-dimensions` 得到的真实矩形作基准后，裁剪开始瞬间的 scale 恰好是 1，画面完全不动。
7. **resize 期间容器尺寸滞后**。`windowDidResize` 里 `videoViewContainer.frame` 还是旧值，因此用 `window.frame - cropViewInset` 估算新尺寸。
8. **拖拽期间的重绘抖动**。沿用 live resize 的机制（`videoLayer.inLiveResize = true` 让 OpenGL 层异步绘制），并在写入 mpv 参数后 `update(force: true)` 同步重绘，避免画面滞后或闪烁。
9. **Auto Layout 会把窗口撑回去**。`window.minSize` 只是拖拽逻辑自己施加的下限，`setFrame` 不受它限制；真正把窗口撑回原尺寸的是 required 级约束——浮动控制栏最小宽度 200pt、覆盖视图的固定高度加上标题栏与控制栏的固定高度。裁剪要缩到一半，必须同时放宽这些约束，并在裁剪结束后恢复。

### 4.4 改动文件清单

| 文件 | 改动内容 |
| --- | --- |
| `iina/SidebarController.swift` | 停靠布局（`DockingLayout` / `dockingLayout` / `undockedFrame`）、窗口扩展与回收、宽度拖拽、移除点空白隐藏；收起侧边栏时同步恢复窗口最小尺寸 |
| `iina/MainWindowController.swift` | 视频 inset 约束、窗口宽高比、OSD 约束、控制条透明与布局、窗口帧守卫、播放列表切换保持尺寸、标题栏双击缩放切换（应用层自维护 frame 状态，避开 `NSWindow.zoom(_:)` 的系统平铺注册）、`windowWillUseStandardFrame`、重复视频尺寸报告过滤与 geometry 优先、进度条预览（时间标签下方定位、缩略图间距减半）；单边拖拽只改变被拖方向（`liveResizeEdges` / `liveResizeAnchorFrame`）；停靠侧边栏的窗口最小尺寸（`dockedWindowMinSize`）与按视频尺寸计算窗口时计入侧边栏宽度（`frameIncludingDockedSidebars`）；新增 Control + 边框拖拽裁剪（`startControlCropDrag` / `dragCropBorder`、`pinPictureAtDisplayedRect` 画面锁定基准、align/pan 换算、裁剪状态保存与自动清除、裁剪期间最小尺寸减半与约束降级）；`resetCropForNewFile()` 清除上一次裁剪残留的 mpv 变换 |
| `iina/TimePreviewView.swift` | 时间标签改为透明背景（`.transparent`）、内边距归零，使其能放进进度条下方的窄空间 |
| `iina/MainWindow.swift` | 事件分发前拦截标题栏双击，并吞掉配套的 `leftMouseUp`，避免 `NSThemeFrame` 向窗口管理器注册平铺；Control + 边框按下时交给 `startControlCropDrag` 接管为裁剪拖拽，不弹出右键菜单 |
| `iina/Titlebar.swift` | 标题字体常量、隐藏文件图标、透明背景 |
| `iina/OSDView.swift` | OSD 字体与内边距、透明样式 |
| `iina/OSDMessage.swift` | 消息字体 |
| `iina/TranslucentView.swift` | 新增 `.transparent` 样式 |
| `iina/OSCBottomView.swift` / `iina/OSCFloatingView.swift` | 控制条背景强制透明；浮动控制栏最小宽度约束改为可降级（`setMinimumWidthRelaxed`），裁剪期间允许窗口比控制栏更窄 |
| `iina/PlayerCore.swift` | 切歌前保存播放进度；`shouldScrollPlaylistToPlayingEntry` 标记（点击切换清除、上/下一曲置位）；`fileLoaded()` 时清除上一次裁剪留下的画面变换 |
| `iina/PlayerWindowController.swift` | 播放/暂停图标缩放 |
| `iina/Extensions.swift` | `NSImage.oscGlyph(_:)` 辅助方法；`NSRect.isNearlyEqual(to:tolerance:)` |
| `iina/FFmpegController.h` / `.m` | 新增 `generateThumbnail(forFile:atTime:thumbWidth:)` 单帧抽帧接口（RGBA 缩放、黑帧检测、按目标宽度等比缩放） |
| `iina/SideBar.swift` | 标签栏高度 / 图标 / 字号压缩、关闭按钮尺寸；移除 macOS 27 tabs role |
| `iina/SidebarPlaylistPane.swift` | 缩略图列与 `PlaylistThumbnailCellView`、`PlaylistThumbnailProvider`（内存＋磁盘缓存）、`PlaylistRowView` 播放行高亮、行高三等分与字号、播放条目居中滚动、面板小控件 60% 不透明度 |
| `iina/PlaylistViewController.swift` | `widthRange` 调整为 `200...360` |
| `iina/SettingsPageAdvanced.swift` | `MPVOptionsEditor.saveToUserDefaults()` 过滤未填写的占位行，避免启动时弹出额外选项错误 |
| `iina/Preference.swift` | 播放列表默认右侧 |
| `iina/Assets.xcassets/Colors/*` | 进度条 / 音量条轨道透明度 |
| `iina/Assets.xcassets/AppIcon*.appiconset` | 新增图标集 |
| `Configs/*.xcconfig` | 图标资源名、OpenInIINA Debug bundle id |
| `build.sh` / `install.sh` / `run.sh` | 新增构建与安装脚本 |

## 五、已知限制

- **停靠侧边栏时拖拽窗口**：视频区域按黑边居中显示，比例会随窗口高度轻微变化（预留宽度是固定值，属于预期行为）。
- **全屏状态**：全屏时不启用停靠布局，侧边栏行为与上游一致。
- **时间标签位置**：底部控制栏（`oscPosition = 底部`）时，进度条下方可用空间只有控制栏的底边留白（默认 16pt），时间标签在其中居中，因此距窗口底边很近；当章节标题让标签变成两行、或紧凑 UI 的留白更小时，标签会自动回到进度条上方，避免被窗口底边裁切。
- **播放列表缩略图为异步生成**：首次打开长列表时，尚未生成缩略图的条目会先显示灰色占位，随后逐个填充。解码在串行的 utility 队列上完成，不阻塞 UI，但视频数量很多时首屏仍需要一点时间。
- **缩略图缓存**：磁盘缓存位于 `~/Library/Caches/` 下 IINA 的缩略图缓存目录的 `playlist-v4` 子目录（`Utility.thumbnailCacheURL`）。缓存文件名包含视频大小与修改时间，视频被替换后会重新生成；清理应用缓存即可全部重建。
- **缩略图取帧位置**：默认取视频 10% 处（至少 5 秒），若该处全为黑场则退回到 50% 处；片头很长或整体极暗的视频可能取到代表性较弱的画面。
- **视频裁剪只影响显示**：裁剪通过 `video-scale` / `video-align` / `video-pan` 实现，不修改视频文件，也不写入设置；切换视频、进入全屏、双击标题栏缩放时自动清除，画面恢复原样。
- **裁剪期间窗口比例自由**：裁剪状态下窗口宽高比约束被解除，可以拖成任意比例；清除裁剪后重新锁定为视频宽高比。
- **裁剪的最小尺寸是一半**：裁剪状态下窗口最小尺寸为普通最小值的一半（约 143×60），裁剪结束或清除后恢复 285×120；停靠侧边栏时不减半，窗口始终不能比侧边栏更窄。
- **普通拖拽只改变被拖方向**：拖单条边框只改变该方向尺寸，按住 Shift 才按视频宽高比等比缩放；四角拖拽仍按视频宽高比缩放。这是与上游不同的行为。
- **Control + 边框拖拽由应用层接管**：不经过 AppKit 的 live resize，因此不会触发系统的贴边 / 分屏吸附，也无法用这种方式拖动窗口本身（只能拖边框）；四角仍按 AppKit 默认的双向缩放，不参与裁剪。
- **跟随上游更新**：本项目基于上游某个提交，若上游升级 libmpv，需要重新执行 `other/parse_doc.rb` 生成 `MPVOption.swift`、`MPVCommand.swift`、`MPVProperty.swift`；合并上游时冲突主要集中在 `MainWindowController.swift`、`SidebarController.swift` 与 `SidebarPlaylistPane.swift`。

## 六、上游文档与许可证

- 贡献指南：[CONTRIBUTING.md](CONTRIBUTING.md)
- 官方插件列表：[plugins.json](plugins.json)，插件开发文档：https://docs.iina.io/
- 许可证：[GNU GPLv3](LICENSE)