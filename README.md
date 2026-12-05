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

> 本目录中的功能改动均为**本地工作区改动**（未提交），与上游 `develop` 分支存在差异，不是官方发布版本。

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
| 13 | **新增构建脚本** | `build.sh`、`install.sh`、`run.sh`，一条命令完成构建与安装 | 仓库根目录 |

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

### 4.3 改动文件清单

| 文件 | 改动内容 |
| --- | --- |
| `iina/SidebarController.swift` | 停靠布局（`DockingLayout` / `dockingLayout` / `undockedFrame`）、窗口扩展与回收、宽度拖拽、移除点空白隐藏 |
| `iina/MainWindowController.swift` | 视频 inset 约束、窗口宽高比、OSD 约束、控制条透明与布局、窗口帧守卫、播放列表切换保持尺寸 |
| `iina/Titlebar.swift` | 标题字体常量、隐藏文件图标、透明背景 |
| `iina/OSDView.swift` | OSD 字体与内边距、透明样式 |
| `iina/OSDMessage.swift` | 消息字体 |
| `iina/TranslucentView.swift` | 新增 `.transparent` 样式 |
| `iina/OSCBottomView.swift` / `iina/OSCFloatingView.swift` | 控制条背景强制透明 |
| `iina/PlayerCore.swift` | 切歌前保存播放进度 |
| `iina/PlayerWindowController.swift` | 播放/暂停图标缩放 |
| `iina/Extensions.swift` | `NSImage.oscGlyph(_:)` 辅助方法 |
| `iina/SideBar.swift` | 移除 macOS 27 tabs role |
| `iina/SidebarPlaylistPane.swift` | 面板小控件 60% 不透明度 |
| `iina/Preference.swift` | 播放列表默认右侧 |
| `iina/Assets.xcassets/Colors/*` | 进度条 / 音量条轨道透明度 |
| `iina/Assets.xcassets/AppIcon*.appiconset` | 新增图标集 |
| `Configs/*.xcconfig` | 图标资源名、OpenInIINA Debug bundle id |
| `build.sh` / `install.sh` / `run.sh` | 新增构建与安装脚本 |

## 五、已知限制

- **停靠侧边栏时拖拽窗口**：视频区域按黑边居中显示，比例会随窗口高度轻微变化（预留宽度是固定值，属于预期行为）。
- **全屏状态**：全屏时不启用停靠布局，侧边栏行为与上游一致。
- **跟随上游更新**：本项目基于上游某个提交，若上游升级 libmpv，需要重新执行 `other/parse_doc.rb` 生成 `MPVOption.swift`、`MPVCommand.swift`、`MPVProperty.swift`；合并上游时冲突主要集中在 `MainWindowController.swift` 与 `SidebarController.swift`。

## 六、上游文档与许可证

- 贡献指南：[CONTRIBUTING.md](CONTRIBUTING.md)
- 官方插件列表：[plugins.json](plugins.json)，插件开发文档：https://docs.iina.io/
- 许可证：[GNU GPLv3](LICENSE)