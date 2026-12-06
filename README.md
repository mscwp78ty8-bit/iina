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

> 所有改动提交在本仓库的 `custom-ui` 分支（最新提交 *feat: 进度条预览重排：时间标签移到进度条下方*），与上游 `develop` 分支存在差异，不是官方发布版本。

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

### 4.3 改动文件清单

| 文件 | 改动内容 |
| --- | --- |
| `iina/SidebarController.swift` | 停靠布局（`DockingLayout` / `dockingLayout` / `undockedFrame`）、窗口扩展与回收、宽度拖拽、移除点空白隐藏 |
| `iina/MainWindowController.swift` | 视频 inset 约束、窗口宽高比、OSD 约束、控制条透明与布局、窗口帧守卫、播放列表切换保持尺寸、标题栏双击缩放切换（应用层自维护 frame 状态，避开 `NSWindow.zoom(_:)` 的系统平铺注册）、`windowWillUseStandardFrame`、重复视频尺寸报告过滤与 geometry 优先、进度条预览（时间标签下方定位、缩略图间距减半） |
| `iina/TimePreviewView.swift` | 时间标签改为透明背景（`.transparent`）、内边距归零，使其能放进进度条下方的窄空间 |
| `iina/MainWindow.swift` | 事件分发前拦截标题栏双击，并吞掉配套的 `leftMouseUp`，避免 `NSThemeFrame` 向窗口管理器注册平铺 |
| `iina/Titlebar.swift` | 标题字体常量、隐藏文件图标、透明背景 |
| `iina/OSDView.swift` | OSD 字体与内边距、透明样式 |
| `iina/OSDMessage.swift` | 消息字体 |
| `iina/TranslucentView.swift` | 新增 `.transparent` 样式 |
| `iina/OSCBottomView.swift` / `iina/OSCFloatingView.swift` | 控制条背景强制透明 |
| `iina/PlayerCore.swift` | 切歌前保存播放进度；`shouldScrollPlaylistToPlayingEntry` 标记（点击切换清除、上/下一曲置位） |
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
- **跟随上游更新**：本项目基于上游某个提交，若上游升级 libmpv，需要重新执行 `other/parse_doc.rb` 生成 `MPVOption.swift`、`MPVCommand.swift`、`MPVProperty.swift`；合并上游时冲突主要集中在 `MainWindowController.swift`、`SidebarController.swift` 与 `SidebarPlaylistPane.swift`。

## 六、上游文档与许可证

- 贡献指南：[CONTRIBUTING.md](CONTRIBUTING.md)
- 官方插件列表：[plugins.json](plugins.json)，插件开发文档：https://docs.iina.io/
- 许可证：[GNU GPLv3](LICENSE)