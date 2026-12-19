# Changelog

All notable changes to **BA Click EX** — the native macOS (Swift + Metal) version of the Blue Archive click effect + cursor trail.

---

## [Unreleased]

## [3.1.2] - 2026-12-19

### Added / 新增
- **紧凑合成区域（`overlayCompactRegionEnabled`，默认开启）**：
  - 叠加层 `NSPanel` 保持全屏固定不动，改为使用空根图层 + `CAMetalLayer` 子图层，仅在当前特效周围的小矩形内绘制与提交，大幅减少 WindowServer 整屏透明合成开销与显存占用（内建屏实测 `IOSurface` 从 `88.7M` 降至 `36.5M`）。
  - 引入粗粒度尺寸分桶（`256..3072pt`）、`96pt` 留白与 `2.5s` 缩回滞回，避免 `IOSurface` / Bloom 纹理频繁重分配抖动；同步收紧 Bloom 光晕留白半径。
  - 按需启用 `presentsWithTransaction`：静止帧保持无锁 `CAImageQueue` 快路径，仅几何/可见性变化帧在主线程原子提交 `frame`/`isHidden`/`present()`，并用代际号防止过期帧覆盖隐藏状态。
  - 空闲或隐藏时直接隐藏子图层并重置区域状态，省去多余空清屏 Pass 并消除唤醒闪旧帧；HUD 改从 `FrameMetrics` 线程安全读取 `drawableWidth`/`drawableHeight`。

### Changed / 增强
- **高负载与窗口拖拽保护可靠性**：
  - `WindowDragDetector` 探测队列提升至 `.userInitiated`，窗口层放宽至 `0..<100`，补充应用自身设置窗口的本地鼠标事件监听，支持漏掉 `leftMouseDown` 后的延迟建基线、连续限频探测，并用当前光标落点覆盖快拖过起点的场景。
  - `LoadProtectionController` 增加上升更快的非对称 EMA、`severeMultiplier` 收紧至 `2.2`、新增在途卡死帧检测（`recordInFlightStall`）；修复衰减期健康帧误续期 `severeStreak`/`gpuSevereStreak` 的问题。
  - `SystemGPUMonitor` 补充采集 `Tiler Utilization %`。

### Fixed / 修复
- **Firefox 多行网页输入框光标定位（如 Gemini 网页版）**：
  - 修正 `resolveRangeBasedCaret` 未校验相邻字符纵向对齐导致采信滞后字符边界的问题，并对 Firefox 优先使用实时 `nsCaret`。
  - 识别并归一化 Gecko 多行重排时向上异常拉长的光标矩形（保留准确底边 `maxY` 并按真实字符高度还原），解决约高 2 行与自适应尺寸异常放大问题。
  - 新增零轮询 `FirefoxCaretCache` 记录刚性垂直偏移与最近有效位置，消除连续输入中随机跳回高 2 行与极偶尔跳回输入框左上角的现象，并拦截 `AXValue` 短暂读空且 `location > 0` 时的误回退。

## [3.1.1] - 2026-12-18

### Fixed / 修复
- **真正消除空闲/停用与拖拽窗口时的 WindowServer 合成迟滞**：
  - **真隐藏全屏叠加层**：当特效关闭、应用进入禁用/电池省电、触发高负载暂停，或画面空闲超过 `0.5s` 无活动粒子时，不再只停留在透明空窗占位，而是主动执行 `orderOut(nil)` + `setIsVisible(false)`，使静态或闲置期间对 WindowServer 零合成负担。
  - **拖拽/调整任意窗口即刻让出叠加层（`highLoadHideOnWindowDrag`，默认开启）**：在「通用 → 性能与流畅度」新增可组合勾选开关。无需录屏或辅助功能额外权限，仅在按住左键并检测到所在窗口发生移动或缩放时，立即在拖拽期间撤下全屏透明叠加层（松手即自动恢复）；普通框选文本、滑动条或点击不受影响。
  - **修复高负载保护的端到端延迟盲区并接入全系统 GPU 占用感知**：
    - `Renderer.submitFrame` 改从分发入口开始计时，把 `CAMetalLayer.nextDrawable()` 等 WindowServer 背压等待也计入 `turnaroundMs`；
    - 新增 `SystemGPUMonitor`（通过 IOKit `IOAccelerator` `PerformanceStatistics` 读取 `Device/Renderer Utilization %`，默认仅在开启特效与高负载保护时按 `0.25s` 轻量采样），与延迟 EMA 共同驱动分层保护与自动恢复。

## [3.1.0] - 2026-12-18

### Changed / 渲染解耦与高负载防卡顿重构
- **彻底解耦叠加层渲染与 WindowServer / 窗口拖拽**：
  - 将 `commandBuffer.present(drawable)` 从编码提交前移入 `commandBuffer.addCompletedHandler`（GPU 写入完成后再提交显示），切断 WindowServer 在高负载下因等待未完成 `IOSurface` 围栏导致的“拖拽窗口跟着应用帧率步进”锁步现象。
  - 移除主线程 `MTKView.draw()`，改为原生三缓冲 `CAMetalLayer`（`maximumDrawableCount = 3`）+ 独立低优先级串行队列 `local.ba-click-ex.render` 异步驱动，主线程回调与设置窗口完全不触碰 Metal 编码或 `nextDrawable()`。
  - 优化 Compute Bloom 金字塔为仅针对当前粒子/尾迹活跃包围盒（ROI）的局部计算与带边界零采样，消除整屏全像素盲算与边缘旧帧串色。
  - 将 `ProcessInfo` 活动声明调整为 `.userInitiatedAllowingIdleSystemSleep`，并为 `TypingFontPreset` 字体解析增加线程锁以保证后台安全栅格化。
- **叠加层 4K 分辨率上限开关（`overlayCap4KEnabled`，默认开启）**：在「通用 → 性能与流畅度」新增开关，在 5K/6K/8K 等超高分辨率屏幕上默认按 4K 像素预算等比压缩叠加层绘制分辨率，大幅降低 WindowServer 合成带宽；手动关闭后始终按原生全分辨率绘制。
- **可组合多层高负载自动保护（`highLoadProtectionEnabled`，默认开启）**：以真实 GPU 帧完成延迟 EMA 与可调延迟阈值滑块（`10–60 ms`，默认 `20 ms`）为依据，提供 4 项可自由组合勾选的降级策略，负载回落后自动复原：
  - 轻度：临时关闭外发光（默认开启）
  - 轻/中度：降低绘制帧率（1/2 → 1/4 频，鼠标采样保持全速，默认开启）
  - 中度：暂停移动/按住伴随粒子（默认关闭）
  - 重度：短暂暂停叠加层渲染（`0.6–2.0 s` 试探自动恢复，默认开启）

## [3.0.2] - 2026-12-18

### Changed / 打字自适应统一缩放
- **「随光标大小自适应缩放」覆盖全部打字特效**：开启后，不仅按检测到的光标高度自适应缩放弹出字符字号（以及散射范围 / 单字符上浮距离），同时按同一自适应倍率同步缩放**打字圆盘**、**打字弧光**与**打字粒子**，且不影响鼠标点击特效。

## [3.0.1] - 2026-12-18

### Fixed / 修复
- **修复 Codex 等应用在 BA Click EX 之后启动时打字光标固定在输入框左下角的问题**：
  - `CaretLocator.activateAccessibilityIfNeeded` 新增可测试的 `AXActivationCache`，开启 `AXEnhancedUserInterface` 后立即通过属性回读校验是否真正生效，不再把冷启动尚未就绪时的无效调用永久缓存；并在未生效时按 `0.5s` 冷却自动重试、在切窗或每 `3s` 自动复检，同时保留 `AXManualAccessibility`（Electron）以 `.success` 返回码为准、带冷却重试的激活逻辑。
  - 为 `markerStepCaret` 增加 `isMarkerWithinEditable` 与 `isCaretRect(_:withinEditableFrame:)` 约束，防止 `AXBoundsForTextMarkerRange` 尚未就绪或遇到空段落时前后跨 marker 步进越出当前输入框落到下方工具栏控件上。

## [3.0.0] - 2026-12-18

### Changed / 全面更名与标识迁移
- **应用与仓库正式更名为 BA Click EX（`ba-click-ex`）**：
  - 统一 `CFBundleDisplayName` / `CFBundleName` 为 `BA Click EX`、`CFBundleIdentifier` 为 `local.ba-click-ex`、可执行文件为 `BaClickEX`、`.app` 产物为 `BA Click EX.app`、DMG 产物为 `BA-Click-EX-<version>-<arch>.dmg`（卷名 `BA Click EX`）。
  - 源码目录重命名为 `Sources/BaClickEX/`；`AppInfo.swift`、`UpdateManager.swift`、`SingleInstance.swift`、`DisabledApps.swift`、`SettingsStore.swift`、`TypingMonitor.swift`、`SettingsPanel.swift`、`AppDelegate.swift`、`L10n.swift`、`build.sh`、`test.sh` 等全面切换至 `KafuuKion/ba-click-ex` 与 `BA_CLICK_EX_*` 环境变量。
  - 配置、单实例锁与更新日志路径切换为 `~/Library/Application Support/BA Click EX/`（`settings.json` / `ba-click-ex.lock` / `themes/`）与 `~/Library/Logs/BA Click EX/update.log`，并移除源码内旧版 `ba-click-mac` 兼容路径代码。
  - **全新轻量扁平自适应图标**：全新设计「破晓尖弧」轻量扁平随机色相应用图标，通过 `actool` 编译 `Assets.car` + `AppIcon.icns` 原生支持 macOS 浅色/深色外观自适应，并同步更新菜单栏模板图标与 README 顶栏图标展示。
  - **升级提示**：由于 `CFBundleIdentifier` 变更为 `local.ba-click-ex`，升级后需在 **系统设置 → 隐私与安全性 → 辅助功能** 中重新授予一次权限。

## [2.5.0] - 2026-12-18

### Added / 新增
- **弧光不透明度与强度控制**：在「点击效果 → 点击弧光」与「打字特效 → 联动点击效果」分别新增弧光不透明度（`clickRingOpacity` / `typingRingOpacity`）与弧光能量/辉光强度（`clickRingIntensity` / `typingRingIntensity`）。
- **随光标大小自适应字号**：在「打字特效」新增「随光标大小自适应字号」（`typingAutoFontSizeEnabled`）与自适应缩放比例滑块（`typingAutoFontSizeScale`，`1.00` 保持 14pt 文本约 17pt 光标下的 24pt 观感），未获取到光标高度时平滑回退手动字号。
- **弹出数量与随机范围（`±n`）**：弹出字符数新增随机浮动（`typingBurstCountJitter`）；「同时弹出三角粒子」改名为「同时弹出粒子特效」，并为「粒子特效」与「打字特效」各自新增独立的粒子数量与 `±n` 随机浮动（`clickParticleCount` / `clickParticleCountJitter`、`typingParticleCount` / `typingParticleCountJitter`）。
- **高速打字退避（`FastTypingBackoff`）**：当近 1 秒内的按键速率超过触发阈值（`typingFastBackoffSpeed`，键/秒）时，可独立将字符/粒子的 `±n` 随机采样分布向更小值倾斜，并独立降低字符、粒子、圆盘与弧光的不透明度，缓解快速连打视觉叠加。
- **README 动图预览**：新增 [render-demos.swift](tools/render-demos.swift) 离屏 Metal 渲染管线，生成 3 组合成暗色虚拟界面的 `960×540` 30fps 动态 WebP 预览图嵌入 [README.md](README.md)。

### Changed / 架构精简与优化
- **全仓代码与构建审计**：移除 15 个废弃或冗余文件（`__deprecated/`、`docs/`、`PROJECT.md`、`build-app.sh`、`run.sh`、`Resources/icon.png`、`tools/svg2png.*`、`tools/update-homebrew-tap.sh` 等）；将 `DebugLog`、`ResourceLocator`、`InstanceActivation`、`TransparentMTKView` 并入主模块；移除未使用的 `MetalPerformanceShaders` 链接；`build.sh` 仅打包 7 个必需运行时资源；通过 `ColorConfiguration`、`@dynamicMemberLookup`、统一 `colorModeControls`、合并 `L10n.entries`、精简 `ParticleSystem`/`Renderer`/`Shaders`/`AppDelegate`/`TypingMonitor`/`ScreenshotMode` 共净精简约 2,900+ 行代码。

### Fixed / 修复
- 修复 `Renderer.applySettings` 原先在更新 `settings` 前对比 bloom 参数、导致面板调节即时判断失效的问题。
- 修复 `clickDiskOpacity` / `typingDiskOpacity` 为 `0` 时仍进入 HDR bloom pass 残留淡光晕的问题，以及零不透明度弧光仍发射 bloom 的问题。
- 修复全屏隐藏状态下开启 `showInFullscreen`、Spaces 切换 `recover()` 时序及单屏缩放 `updateOverlayGeometry()` 就地调整分支不可达等 3 处悬浮层显示状态边缘问题。

## [2.4.0] - 2026-12-18

### Added / 新增
- **打字按键字符弹出特效（`typingEffectEnabled`，默认关闭）**：新增「打字特效」分组。开启并授予辅助功能权限后，打字时实时在当前文本框光标位置弹出按键字符、组合键与功能键（支持 `⌘`/`⌃`/`⌥` 修饰键、`⌘C`/`⌘A`/`⇧⌘Z` 等快捷键、`⏎`/`␣`/`⌫`/`⇥`/方向键等编辑键及 `⌥` 特殊符号，按住 `⇧` 仍仅显示实际输入字符），并在无有效文本框、密码框或非文本界面（如游戏、画布、网页快捷键）时静默忽略。支持自定义：
  - **两种弹出形式**：默认「粒子散射（多字符）」，字符直接以三角粒子相同的扩散物理、时间轴与色彩曲线多个弹出；也可切换为「单字符上浮」模式；
  - **独立联动开关**：同时弹出三角粒子（默认关闭）、弹出点击圆盘（默认关闭，支持独立大小/不透明度/时长/完整颜色方案）、弹出点击弧光（默认关闭，支持独立大小/时长/完整颜色方案）；
  - **弹出字符闪烁**：独立开关控制字符闪烁及闪烁持续时间与频率（默认与三角粒子一致）；
  - **Chrome / 飞书 / QQ / Codex / Firefox 等应用光标兼容**：自动识别 Electron/Chromium 应用并默认开启轻量 `AXManualAccessibility`；同时提供可配置的「增强兼容应用列表（`AXEnhancedUserInterface`）」（默认包含 Google Chrome、Firefox、Lark/飞书、ChatGPT/Codex，支持拖入/选择自定义 `.app` 或恢复默认），修复 Blink/Gecko `AXTextMarkerRange` 标记解析与缩放窗口/窗格（如飞书主聊天框与编辑已发消息窗格）的 `AXWebArea`/`AXWindow` 屏幕坐标映射，校准原生 AppKit `NSTextView` 零长度 `AXBoundsForRange` 垂直偏移，修复 QQ 空输入框光标逸出与起始左偏，并微调 Chrome 地址栏等单行 `AXTextField` 光标位置估算；
  - **macOS 26/27 Liquid Glass 左侧栏导航设置面板**：采用原生 SwiftUI `NavigationSplitView` + `.listStyle(.sidebar)` + 紧凑统一工具栏（`.unifiedCompact`）重排「通用」「配色与主题」「点击效果」「尾迹与辉光」「粒子特效」「打字特效」6 个设置页面，移除旧版手动标题栏模糊与玻璃反射容器，轻量稳定并自动适配 macOS 26/27 Liquid Glass 视觉风格；
  - **打字、切换应用与渲染性能优化**：切窗/切应用不再触发全屏遮罩 `setFrame(display: true)` 与无条件置顶重排，并将 `CAMetalLayer.maximumDrawableCount` 设为 `2`（配合线程安全 `isFrameInFlight`）减少高负载下的合成排队迟滞；原生文本控件跳过冗余标记树/缩放框架 AX IPC 并缓存 0.4s 缩放变换；`GlyphTextureCache` 升级为 O(1) tick LRU 并复用灰度色彩空间；非打字帧跳过字符批次遍历与纹理滞留；
  - **字体与排版**：系统默认 / 等宽 / 圆体 / 衬线及已安装字体族，常规 / 粗体 / 斜体 / 粗斜体，字体大小、不透明度、持续时间、弹出字符数/扩散幅度或上浮距离，以及按光标高度比例微调的光标垂直偏移（默认 `0.00`）；
  - **完整字符颜色方案**：原版（同三角粒子白闪至 `#5FC5FF`） / 单色 / 渐变 / 随机 / 随机色相，支持全局颜色偏移与颜色预设保存/切换。

## [2.3.1] - 2026-12-18

### Fixed / 修复
- **规范化配置与锁文件存储路径**：将配置持久化路径从家目录 `~/.ba-click-mac-settings.json`、单实例锁文件从 `~/.ba-click-mac.lock` 迁移至符合 macOS 规范的 `~/Library/Application Support/BA Click/`（`settings.json` 与 `ba-click-mac.lock`），并在启动时自动迁移、清理旧版家目录残留文件。

## [2.3.0] - 2026-12-11

### Added / 新增
- **尾迹曲线平滑**（`trailSmoothingEnabled`，默认开启）：在「尾迹」分组新增「尾迹平滑」开关，使用低开销向心 Catmull-Rom 曲线与自适应分段，消除画圈与快速转弯时的折线硬角，同时保持 0 头部延迟与每帧零堆分配。

## [2.2.1] - 2026-12-11

### Fixed / 修复
- **跨分辨率逻辑比例一致**：修复不同分辨率 HiDPI 显示器（如 `3840×2160 HiDPI` 与 `1920×1080 HiDPI`）下特效物理渲染尺寸不随逻辑缩放比例变化的问题，粒子、圆盘、弧光、尾迹与 Bloom 扩散半径统一以逻辑点尺寸渲染。

## [2.2.0] - 2026-12-11

### Added / 新增
- **颜色预设**（`colorPresets`）：新增「颜色预设」分组，保存全部颜色配置（尾迹/外发光/圆盘/弧光/粒子/右键中键配色与全局颜色偏移）；支持自定义改名（默认为数字编号）、更新、删除与切换应用，切换预设仅更新颜色而不改动尺寸、时长、开关或刷新率等其他设置项。

## [2.1.0] - 2026-12-11

### Added / 新增
- **全局颜色偏移**（`globalHueOffset` / `globalSaturationOffset` / `globalValueOffset`）：在不修改当前已选颜色配置的前提下，为全部特效叠加全局色相（`-180...180`）、饱和度（`-1...1`）与明度（`-1...1`）偏移，支持一键重置。

## [2.0.1] - 2026-12-11

### Fixed / 修复
- **斜向路径外发光锯齿**：HDR 辉光场景纹理改为 2× 逻辑分辨率过采样，并将 Bloom 降采样/预过滤与升采样/叠回分别升级为 Jimenez 13-tap 滤波器与 9-tap tent 滤波器并柔和亮度阈值过渡，显著消除 `1°–30°` 与 `60°–89°`（尤以 `15°` 附近最明显）斜向外发光的锯齿与闪烁。
- **低速移动连续尾迹**：以刷新率为准保留每次微移的实时鼠标点并补充起始前点衔接及法线窗口平滑，解决鼠标极慢移动时尾迹逐点跳变或完全不生成的问题。

## [2.0.0] - 2026-12-09

### Performance / 架构级性能与内存重构
- **按需全局鼠标唤醒与监听瘦身**：将 `MouseMonitor` 拆分为常驻点击监听与动态移动/拖拽唤醒（`MotionWakeMode`），渲染循环启动后立即卸载系统级 `mouseMoved`/拖拽监听，消除持续移动鼠标时的 WindowServer Mach IPC 与 SkyLight 事件解包开销；同时移除 `ScreenshotUIMonitor` 的全局 `.keyDown` 监听。
- **Metal 渲染管线重构**：
  - 将 Bloom 金字塔的 9+ 个图形 RenderPass 与 Blit Pass 合入单个 Metal Compute Encoder（`prefilter_kernel` / `downsample_kernel` / `upsample_kernel` + `memoryBarrier`）。
  - 点击弧光改用解析极坐标单四边形着色器，每条弧光仅提交 6 个顶点（替代原 4608 个顶点）。
  - `TexturedVertex` 从 64 字节压缩至 32 字节（移除恒为 `1` 的 `coverageFactor`）；HDR Bloom 纹理采用 `.rg11b10Float`（支持设备上显存与带宽减半）及逻辑点半分辨率按需延迟分配；无发光需求时跳过 Bloom，最终叠加仅绘制粒子包围盒扩边区域；`srgbToLinear` 改为查表 LUT。
- **进程扫描、热路径与面板惰性化**：`ScreenshotUIMonitor` 改用 `proc_listallpids` + 生成代号 PID 增量缓存（含受保护系统/root PID 一次性重试缓存）取代每 50ms 拉取 `sysctl(KERN_PROC_ALL)`；`AppDelegate` 缓存值类型 `FXSettings` 快照消除每帧 `@Published` 动态派发；修复空闲恢复误触发 Bloom 降分辨率抖动；`SettingsPanelController` 改为首次打开设置时延迟创建窗口与 SwiftUI 视图树。
- **实测表现**（Apple M5 双屏 5K/Retina）：空闲 CPU 降至 `0.0%–1.1%`，持续移动/点击拖尾时 CPU 从 `20%–30%` 降至约 `5%`（`2.4%–9.6%`）；待机物理内存约 `18.8M`（双屏激活后约 `398M`，较优化前 `~623M` 显著下降）。

### Changed / 变更
- **移除「点击扩散速率」并解耦持续时间与扩散幅度**：删除与「持续时间」存在自由度冲突的 `clickShardSpeedScale`（旧配置文件中的该字段自动兼容忽略）；「点击扩散幅度」固定为相对于默认行程的终点距离倍率，「持续时间」同时控制点击粒子向外扩散速度与消失时间。

## [1.8.2] - 2026-12-09

### Fixed / 修复
- **点击扩散幅度不再改变粒子初始位置**：调大「点击扩散幅度」（`clickShardSpreadScale`）时，点击粒子仍固定从默认半径位置出现，该倍率仅缩放向外飞散的终点距离。

### Changed / 变更
- **外发光滑块范围调整**：「点击外发光强度」范围调整为 `0–0.5`；「尾迹外发光强度」范围调整为 `0–5`。

### Added / 新增
- **尾迹高光强度**（`trailBrightness`）：在「尾迹」分组新增「尾迹高光强度」（`1.00–3.00`，默认 `1.00`），与点击高光强度保持一致的本体高光逻辑，不与外发光互相乘算。
- **右键/中键偏移作用域开关**：在右键/中键颜色的「偏移」模式下各自新增「同时应用到粒子特效」与「同时应用到尾迹」开关（默认关闭）；在按键按住持续期间持续生效，切换按键时尾迹不断线并在相邻采样点之间进行渐变过渡。

## [1.8.1] - 2026-12-09

1.8.0的版本内体验与控制项完善：

### Fixed / 修复
- **文本框编辑快捷键失效**：为设置面板补充本地按键监听、窗口 `performKeyEquivalent` 与后台编辑菜单支持，数值框和颜色 Hex 输入框均可正常使用 `⌘A`、`⌘C`、`⌘X`、`⌘V`、`⌘Z`、`⇧⌘Z`。
- **颜色输入框样式统一与行高恢复**：移除触发 SwiftUI 分组表单换行标签的「十六进制」前置标题与独立圆角边框，改用与滑块数值框一致的紧凑无边框样式与行内间距，并保留 `#RRGGBB` 占位提示。

### Changed / 变更
- **开关尺寸缩小**：设置项与主题粒子卡片的开关改用 `.mini` 尺寸，保持标签字体不变，视觉更协调。
- **拆分并重命名「亮度 / 辉光」控制项**：
  - 将「点击效果亮度」更名为**点击高光强度**（仅调节圆盘/弧光/粒子本体的高光曝光，范围 `1.00–3.00`），并把**点击外发光强度**（`0.00–4.00`）拆分出来与之解耦，不再互相叠加乘算。
  - 将「尾迹辉光亮度」更名为**尾迹外发光强度**，并在「外发光」分组拆出原本隐藏的**外发光扩散范围**（`bloomDiffusion`）与**全局外发光倍率**（`bloomStrength`）。

### Added / 新增
- **点击粒子扩散速率与扩散幅度**：在「粒子」分组新增**点击扩散速率**（`clickShardSpeedScale`，`0–4`）与**点击扩散幅度**（`clickShardSpreadScale`，`0–4`）滑块，速率加倍时通过剩余行程上限保证不超出设定扩散范围，尾迹/按住粒子不受影响。

## [1.8.0] - 2026-12-08

功能分组重排与点击/按住/粒子新特性：

### Added / 新增
- **点击效果分组**：新增「点击效果」分组，包含：
  - **按住时持续出现粒子特效**：开关（默认关闭）与**按住时粒子特效倍率**滑块（默认 `1.00`，范围 `0–5`，`1.00` 参照伴随尾迹的粒子密度）。
  - **右键/中键点击颜色**：各自支持单选「同左键」（默认）或「更改颜色」（默认 / 单色 / 渐变 / 颜色随机 / 随机色相 / **偏移**）；其中「偏移」可在左键颜色基础上叠加色相（`-180...180`）、饱和度（`-1...1`）和明度（`-1...1`）偏移，多项可共存生效。
- **仅在按住时出现开关**：尾迹新增「尾迹仅在按住时出现」（默认关闭，与 `trailAlwaysVisible` 兼容映射）；粒子新增「粒子特效仅在按住时出现」（默认关闭，可独立控制移动伴随粒子）。

### Changed / 变更
- **设置面板按功能分块重排**：移除独立的「外观」分组，将其中的刷新率、点击大小/亮度、圆盘不透明度、尾迹粗细、尾迹辉光亮度、粒子大小/不透明度与闪烁设置各自归位到「通用」「点击效果」「点击圆盘」「尾迹」「外发光」「粒子」对应分组中。

## [1.7.9] - 2026-12-08

1.7.8的版本内性能修复：显著降低静置和绘制时的 CPU 占用，不降低采样率、不改变视觉效果。

### Performance / 优化
- **ScreenshotUIMonitor**：将 50 Hz 全进程 `proc_listpids` + ~800 次 `proc_name` 系统调用、`NSRunningApplication.runningApplications(withBundleIdentifier:)`、`CGWindowListCopyWindowInfo` 全量字典桥接和逐窗口 LaunchServices XPC，改为复用缓冲区的单次 `sysctl(KERN_PROC_ALL)` 扫描与自适应轮询（静置 20 Hz、快捷键/截图 UI 出现时切回 50 Hz）；无截图进程/热键时直接跳过 WindowServer 与 LaunchServices 查询；`isScreenshotUIActive` 先过滤可见性与层级（`layer > 24`）及进程名再按 PID 查询并缓存 `bundleIdentifier`。
- **禁用列表检查**：`AppDelegate.listedAppsAreRunning()` 在禁用列表为空时立即返回 `false`，不再每 0.5 秒同步枚举并映射全部运行中应用的 `bundleIdentifier`；有列表时先按 bundle ID 精确查询；`statusTimer` 仅每 5 秒作一次兜底检查（仍保留应用启动/退出通知的即时刷新）。
- **编译器优化与渲染路径复用**：`build.sh` 全构建模式启用 `swiftc -O`；`Renderer` 预解析颜色配置与 SVG 主题元数据、复用每帧顶点/拖尾切片缓冲与 2 槽 Metal 顶点暂存缓冲、减少环与精灵顶点构建的临时数组和重复三角函数计算，bloom 离屏纹理改用 `.private` 存储；`AppDelegate` 缓存屏幕坐标数组，避免每 tick 分配。
- **静置空帧循环消除**：开启「始终显示鼠标拖尾」且鼠标静止时，不再在单点过期后反复重种并每秒提交 60 次空白 Metal 帧；单点拖尾不触发无效绘制，`CADisplayLink` 在静止后彻底停转。

## [1.7.8] - 2026-12-07

1.7.7的版本内修复：标题栏保留整窗玻璃，内容从红绿灯下方开始排；数值改成系统TextField；设置面板支持⌘W关闭；急弯拖尾斜接限位。

### Fixed / 修复
- **标题栏内容重叠**：`additionalSafeAreaInsets`挡不住Grouped Form滚到红绿灯底下。玻璃仍铺满整窗（含透明标题栏），Hosting只占`contentLayoutRect`，滚动也不会叠上去。
- **数值框出框未对齐**：丢掉自绘胶囊和`NSViewRepresentable`。滑块行按BalloonSpace：标题、Slider、系统`TextField`同一HStack，输入框只定宽度，垂直对齐交给系统控件。
- **设置面板不能⌘W关闭**：辅助程序没有File菜单。面板在自己是key window时把⌘W当成关闭。
- **拖尾偶发断线**：急转弯斜接过长会自交成洞。斜接长度上限为2。

## [1.7.7] - 2026-12-07

1.7.6的版本内修复：启动CPU占满。标题栏改为系统材料加渐变遮罩，不再逐像素`variableBlur`。

### Fixed / 修复
- **启动即占满CPU、看不到特效**：设置面板在启动时就会创建。上一版在`updateLayer`里反复给backdrop写`variableBlur`，等于每帧重算，一核占满，主线程卡死。改为系统`headerView`材料加渐变`maskImage`，只在高度变化时更新一次。

## [1.7.6] - 2026-12-07

1.7.5的版本内修复：滑块数值改用系统输入框、标题栏渐进模糊、拖尾尾端不再断成点。

### Fixed / 修复
- **数值出框**：不再用plain `TextField`加自绘22pt胶囊。Grouped Form会把SwiftUI输入框撑到整行高，文字贴底或溢出。改为系统small圆角`NSTextField`，由控件自己决定高度。
- **标题栏简单重叠**：标题栏区域改为窗内渐进模糊（红绿灯一带最强，向下半径收到0），不再用一块硬边玻璃条盖住正文。
- **拖尾断线**：补点和切片后尾端仍会收成亚像素细针，光栅化后看起来像断点。尾端宽度保底1pt，寿命改走透明度。

## [1.7.5] - 2026-12-07

1.7.4的版本内修复：标题栏下留白、设置窗口点击聚焦、滑块数值垂直居中。

### Fixed / 修复
- **标题栏下方留白**：去掉叠在窗口安全区之上的第二层标题栏 inset，并收掉Grouped Form滚动区顶部边距。
- **点击窗口空白无法聚焦**：关掉`becomesKeyOnlyIfNeeded`；点到Form空白或卡片也会把面板设为key，不必先点到具体配置项。
- **数值框仍下对齐**：不用圆角bezel的`TextField`（它按文字基线贴底）。改成plain输入加自绘圆角底，和滑块同一行高、垂直居中。

## [1.7.4] - 2026-12-07

1.7.3的版本内修复：设置窗口标题栏和主体连成一块，滑块数值框垂直居中。

### Fixed / 修复
- **标题栏和主体割裂**：窗口改用透明标题栏加`fullSizeContentView`，玻璃铺满整窗，去掉标题栏分隔线和主体单独圆角。
- **滑块数值框下对齐**：圆角输入框按文字基线排会贴底。改成在固定高度的盒子里居中，和滑块同一垂直中线。

## [1.7.3] - 2026-12-07

1.7.2的版本内修复：快移尾迹尾端散点，系统窗口截图仍命中叠层，滑块行距与数值对齐。

### Fixed / 修复
- **快移尾迹散成单点**：鼠标一帧跳很远时，在采样点之间按最小间距补点，并对过长条带再切片。尾端变细时仍是连续细条，不会收成一串点。
- **系统窗口截图仍选中叠层**：`orderOut`对选择器是异步的，叠层会在103层再待几百毫秒。改为在`screencapture`进程出现时（以及截图快捷键、`screencaptureui`刚启动的短窗口）立刻把叠层降到桌面层，再移出窗口栈。Space/屏幕/前台应用通知在截图期间不再把叠层抢回来。截图UI关掉后仍按窗口而不是进程生命周期恢复，避免多等约5秒。
- **滑块行距和数值对齐**：滑块行改成固定三列（标题、轨道、数值），行高收紧，数值框与滑块同一基线。Grouped Form不再把滑块拆成标题在上、数值掉队的系统设置样式。

## [1.7.2] - 2026-12-07

1.7.1的版本内修复：尾迹断点、随机色相默认值、变色间隔上限、设置面板布局。

### Fixed / 修复
- **尾迹断点**：折角处用法线斜接，相邻段共用同一条边；随机色相细分后不再裂开。非随机色相的偶发缝隙同样被接上。

### Changed / 变更
- **随机色相默认**：饱和度`0.15`，明度`1.00`。
- **变色间隔**：上限从`48`扩到`1000`。
- **设置窗口**：改用系统标题栏（不再空出第一行），分组Form，开关右对齐，导入的SVG各自成卡片。窗口用普通层级，不再浮在其他应用之上。

## [1.7.1] - 2026-12-07

1.7.0的版本内迭代：随机色相可调饱和度与明度；尾迹和外发光默认沿采样点缓变。

### Changed / 变更
- **随机色相饱和度/明度**：尾迹、外发光、圆盘、弧光、粒子各自可调。默认饱和度`0.40`、明度`0.90`（原先写死`0.72`/`1.0`，观感过跳）。
- **尾迹/外发光变色间隔**：随机色相每隔多少个采样点改一次目标色相，中间点按色相圆弧插值。默认`8`，范围`1`至`48`。设为`1`即恢复每个采样点独立抽色。

## [1.7.0] - 2026-12-07

fork上的第七组功能：弧光、圆盘、外发光、尾迹也可选随机色相；尾迹和外发光在相邻采样点之间用渐变连接。

### 新增 / Added
- **随机色相**：尾迹、外发光、点击圆盘、点击弧光与粒子一样可选。每次点击或每个尾迹路径点独立抽一个色相。
- **采样点之间的渐变**：尾迹条带、外发光沿尾迹的相邻采样点用渐变连接。随机色相走色相圆弧（红到青不会插成灰）；颜色随机走RGB插值。

## [1.6.0] - 2026-12-07

fork上的第六组功能：颜色随机。每个需要颜色的部位可预设多种颜色并分配概率。

### 新增 / Added
- **颜色随机**：尾迹、外发光、点击圆盘、点击弧光、粒子各自独立配置。每种颜色有出现概率（0至100，抽样时按权重归一化）。未添加颜色或权重全为0时回退默认色。
- 旧的粒子「颜色集」（等权hex列表，mode=`palette`）仍能读入，并升级为带概率的颜色随机。

## [1.5.0] - 2026-12-07

fork上的第五组功能：尾迹和外发光分开配色，粒子闪烁可调，点击各部分可调颜色、渐变和持续时间。

### 新增 / Added
- **外发光颜色**：和尾迹条带分开，可设默认/单色/渐变（内圈到外圈）。只改bloom叠回时的染色。
- **粒子闪烁持续时间和频率**：开着闪烁时，持续是占寿命的比例（原版约0.57），频率是一次寿命里闪多少次（原版3）。
- **点击圆盘、弧光、粒子**：各自可改默认/单色/渐变，以及持续时间（毫秒）。粒子另保留颜色集和随机色相。

## [1.4.0] - 2026-12-07

fork上的第四组功能：按应用禁用、颜色选择器和滑块数值输入；同时修浅色底粒子发脏、尾迹发成深蓝、更新地址指向上游的问题。覆盖层已在layer 103，强制置顶对Dock/菜单栏没有额外作用，已删除。

### 新增 / Added
- **在以下应用运行时禁用**：设置里可添加`.app`（系统文件选择或拖拽）。列表中任一应用正在运行时暂停全部特效。
- **颜色选择**：单击色块打开系统颜色选择器，并可直接输入`#RGB` / `#RRGGBB`。
- **滑块数值**：每个滑块旁可输入具体数值，超出范围会夹到上下限。

### Changed / 变更
- **检查更新和GitHub仓库**指向`KafuuKion/ba-click-mac`，不再指向上游`HarryHello/ba-click-mac`。
- **删除强制置顶**：覆盖层已常驻layer 103，高于Dock和菜单栏；该开关只剩锁屏等私有API路径，与截图隐藏也容易打架，已去掉。旧`settings.json`里的`forceTopmost`会被忽略。

### Fixed / 修复
- **浅色底粒子发脏**：粒子窗口片元恢复原版渲染，去掉把近白像素收成中灰的tint。
- **尾迹默认色偏深蓝**：尾迹窗口片元同样去掉该tint；外发光仍用src-over，但混色回到原版青蓝`(0.6, 0.9, 1.0)`。

## [1.3.0] - 2026-12-07

fork上的第三组新功能：配色、粒子校准，以及窗口截图与白底可见性修复。

### 新增 / Added
- **尾迹和粒子配色**：尾迹可改单色或头尾渐变；粒子可改单色、颜色集或随机色相。默认仍用原版BA色。
- **禁用粒子闪烁**：面板开关，关闭后粒子只淡入淡出。
- **SVG校准**：每个导入的SVG可调旋转和尺寸。光栅化时翻转Y，导入不再默认倒着。
- 设置里「三角粒子」改称「粒子」。设置面板改为可滚动、可缩放，导入多项后列表不再被窗口裁切。

### Fixed / 修复
- **系统窗口截图仍命中叠层**：窗口选择器模式的截图UI常常不在layer 1498以上，且进程bundle id经常拿不到。改为识别screencaptureui/Screenshot的可见窗口（layer高于残留的24），进程已启动但还没有窗口时也先隐藏叠层。
- **白底上看不见特效**：alpha 0加色会把浅色桌面洗成白。外发光改回带alpha的src-over，并用偏亮的青色；窗口上的圆盘/弧光/粒子/尾迹把近白像素收成中明度同色相，允许轻微压暗，避免脏蓝雾。

## [1.2.0] - 2026-12-07

fork上的第二组新功能（需求第5至8项）。

### 新增 / Added
- **点击效果更小的下限**：面板「点击效果大小」滑杆下限从`0.4`改为`0.08`（原下限的20%），上限仍为`1.6`。该滑杆仍同时放缩圆盘、弧光和碎片。
- **全局三角粒子大小**：新增`triangleScale`（默认`1.0`，滑杆`0...4`），只放缩碎片/三角的绘制尺寸，不改圆盘和弧光；后续SVG主题的尺寸百分比以它为100%基准。
- **SVG主题粒子**：设置面板可导入多个SVG，按权重替换三角碎片（不是叠加）。每项可启用/禁用、概率0%至100%、尺寸0%至1000%（相对全局三角粒子大小）。全部禁用或没有可用SVG时回退三角。文件存在用户的Application Support目录，不进git。

### Fixed / 修复
- **尾迹外发光不再压暗浅色背景**：bloom叠回窗口时只加RGB、不增加窗口alpha，让WindowServer按加色合成外发光，而不是src-over一层深蓝。不引入屏幕录制，也不增加渲染pass。

## [1.1.1] - 2026-12-06

1.1.0之后的版本内修复。

### Changed / 变更
- **覆盖层层级提高**：为避免被Snipaste当成截图目标，覆盖层从`.floating`（3）改为window level 103。副作用是特效会显示在菜单栏和Dock之上。临时升层经实测不可行：Snipaste会缓存Snipper打开时的窗口列表。

### Fixed / 修复
- **截图UI退出后恢复慢**：不再按`com.apple.screencaptureui`进程生命周期判断，改为检测屏幕上的layer-1499截图UI窗口；shield消失后约60 ms恢复覆盖层，不再多等约5秒。
- **截图UI隐藏期间的点击集中回放**：覆盖层隐藏时清空 bursts / shards / trail / pendingClicks，并通过输入闸门忽略隐藏期间的点击；恢复后不会把积压的点击逐帧补播出来。
- **日文更新状态重复 v**：日文词条`upToDate`自带`v`，与`upToDateLabel`的拼接叠加成`vv1.0.0`；改为与中英文一致的`%@`模板。

## [1.1.0] - 2026-12-06

fork上的第一组新功能（需求第1、2项）。

### 新增 / Added
- **重复启动呼出设置面板**：应用已在运行时再次打开`.app`、执行`open`或启动命令行二进制，第二个进程会通过跨进程通知让已运行实例把设置面板带到前面，然后退出；不会叠加第二个覆盖层，也不会产生第二份鼠标监听和设置写入。
- **截图与录屏排除**：覆盖层窗口设置`sharingType = .none`，区域截图、全屏截图和录屏不再包含点击特效与拖尾；系统自带截图UI运行时覆盖层临时让出窗口栈，`⌘⇧4`加空格的窗口选择器可以选到下方真实应用窗口，不再出现「无法存储截图」。
- **Snipaste窗口识别**：覆盖层改用Snipaste 2.11.3检测器会跳过的window level 103，Snipaste的窗口选择器不再选中全屏覆盖层，而是选中下方真实应用窗口。

## [1.0.0] - 2026-10-12

首个正式稳定版：功能面与性能栈趋于成熟，并新增 Homebrew 安装渠道。

### 新增 / Added
- **Homebrew 安装支持**：新建官方 tap（[HarryHello/homebrew-tap](https://github.com/HarryHello/homebrew-tap)），`brew install --cask harryhello/tap/ba-click` 一条命令安装、`brew upgrade` 升级。应用内「立即更新」检测到 Homebrew 安装（Caskroom 路径）时不再就地替换——/Applications 里是指向版本化 Caskroom 目录的符号链接，就地替换会打乱 brew 的版本管理——改为三语提示改用 `brew upgrade --cask ba-click`（ja 词条由完整性测试覆盖）。发版脚本 `tools/update-homebrew-tap.sh` 在每次发布后自动更新 Cask 的版本号与双架构 sha256；新增安装检测单元测试。

### Fixed / 修复
- **强制置顶在系统休眠后失效**：SkyLight Space 的窗口归属是会话级状态，休眠唤醒 / WindowServer 重置后覆盖层窗口会静默掉回普通层级。现在 housekeeping 周期（0.5s）校验覆盖层的 CGWindowLayer，一旦掉出高级别（< 300）自动重新委托进 SkyLight Space——不再需要到面板里重新开关一次。
- **移除文档中从未实现的热重载承诺**：README 自建仓起宣称"每 0.5s 热重载外部编辑的 settings.json"，全历史验证从未实现——面板已是实时调参 + 持久化的唯一入口，该承诺属建仓前文件配置时代的设计残留。文档改为如实描述（配置文件启动时读取；面板实时调参并持久化）。清理遗留的 `regen-app-icon.sh`（已被 `build-icon.sh` 取代）。

## [0.3.3] - 2026-09-17

### 新增 / Added
- **强制置顶（实验性）**：新增面板开关，参考 Lakr233/SkyLightWindow 的思路（私有 SkyLight 框架：创建"锁屏级"专属 Space 并将覆盖层窗口移入）。开启后特效显示在一切元素之上——Dock、菜单栏、右键菜单、第三方启动器，甚至锁屏。关闭时通过整体重建覆盖层窗口回到常规层级；显示器热插拔重建的新窗口自动补委托。私有 API 均有守卫，不可用时保持普通层级。默认关闭。

### Fixed / 修复
- **「恢复默认设置」保留点击统计**：计数是统计资料而非设置参数，重置参数不再清零。

### 优化 / Performance
- DMG 安装窗口图标位置微调（y=145），背景生成脚本 `tools/make-dmg-background.sh` 入库。

## [0.3.2] - 2026-09-12

### Fixed / 修复
- **语言切换慢一拍**：语言设置此前经由异步 onChange 同步到 L10n，SwiftUI 重渲染早于同步完成——面板总是渲染成上一次选择的语言。现在写入设置时同步切换 L10n。
- **点击效果亮度为 0 时光环变黑**：亮度此前直接乘进可见颜色（0 = 黑色 × 不透明度残留）。现在可见路径的亮度下限钳制为 1——0~1 区间只淡出发光（环保持普通蓝色），>1 照常增亮；HDR/辉光路径照常归零（0 = 无辉光）。圆盘与碎片同样修正。
- **停用特效时残留最后一帧**：空屏跳过优化会把"擦除帧"也跳掉——`clear()` 清的是模拟状态，屏幕上的最后一帧需要再画一次全空帧才会消失，而清空后恰好命中跳过条件，残影就永远留在屏幕上。现在跟踪屏幕脏标记：内容消失后强制补一帧全空绘制，再进入闲置停止。

### 新增 / Added
- **日文本地化 + 面板语言选择器**：新增日本語界面（39 个词条全覆盖，完整性由单元测试保证），面板顶部新增语言选择器（自动 / 中文 / English / 日本語），设置持久化，菜单栏标签同步切换。
- **点击统计**：面板新增开关（默认关），开启后统计点击特效触发次数并持久化（含左/右/中键），统计数显示在开关下方。
- **面板「恢复默认设置」**：一键把全部特效参数恢复为调校默认值（带确认对话框；开机自启是系统状态，不受影响）。
- **菜单栏快捷开关**：菜单栏图标菜单新增「启用/停用特效」，不打开面板即可一键切换，标签随状态自动更新。

### 优化 / Performance
- **DMG 安装窗口排版**：构建时通过 Finder 排版安装镜像——640×360 窗口、128px 大图标、应用与 Applications 居中并排（成熟发行版样式），并使用 room_night 背景图（已压缩为 1280×720 JPEG，仅增重约 0.4MB）。首次构建需允许“终端控制 Finder”，拒绝时回退默认布局。
- **降级只作用于辉光，核心特效永远原生分辨率**：GPU 压力下（画面陈旧度 EMA 持续超 100ms 或 pacer 降级），bloom/场景纹理从原生的 0.5× 降到 0.25×——纯模糊内容的分辨率减半不可感知；而尾迹/圆盘/弧光/碎片直接绘制在原生分辨率 drawable 上，本身永不降分辨率（此前整体降 drawable 正是锯齿的来源）。判定、backing scale、每 tick 校验等修正保留。

## [0.3.1] - 2026-09-11

### 优化 / Performance
- **诊断 HUD 增加 drawAge**（距上次实际绘制的毫秒数）：这才是"画面陈旧度"的正确指标——采样永远新鲜，屏幕只取决于最后一次绘制；同时修复光标停止或位于其他屏幕时显示 n/a 的问题。
- **修复看门狗误判引发的周期性卡顿**：旧看门狗把"超过 0.5 秒没画过"当作停滞，但多显示器下副屏空闲本来就是故意不画——结果它每 0.5 秒强制重建渲染循环并无条件重画所有屏幕（含空屏完整 bloom），GPU 饱和时每次都可能卡住数百毫秒。现在停滞判据改为"tick 循环沉默"，强制重绘也遵守空屏/在途跳过守卫。
- **诊断 HUD 增强**（`BA_SHOW_HUD=1`）：新增 tick/秒、实际绘制/秒、三类跳过计数、降级标志与**采样年龄**（最新轨迹点距现在的毫秒数），用于区分"采样停滞"与"系统合成延迟"。
- **绘制不再阻塞采样（关键修复）**：`view.currentDrawable` 在 GPU 饱和、可绘制缓冲耗尽时会阻塞主线程最长约 1 秒（CAMetalLayer 等待上限），期间采样完全冻结——这正是"轨迹延迟半秒到一秒"的根源。现在渲染器跟踪在途帧，上一帧未完成就直接跳帧，主线程永不被冻结：GPU 忙不过来的代价从"轨迹冻结"变成"丢帧"。
- **自适应隔帧绘制**（DrawPacer）：GPU 被其他应用挤占、tick 实测持续超预算时，自动降为隔帧绘制（**采样永远全频**，轨迹头部持续贴合光标），负载恢复后自动回全速。降级/恢复阈值分离 + EMA 平滑，不会在临界点抖动。

### Fixed / 修复
- **跨屏返回时触发"碎片风暴"**：每个显示器的粒子系统各自记录光标锚点，光标离开又回来时，首次采样会用"上次离开的位置 → 当前位置"的巨大位移一次性生成最多 200 个碎片（位置还是错的，沿一条垃圾线分布），来回穿屏让多块屏长期满负荷。现在锚点超过 0.3 秒（尾迹生命周期）即视为过期，重新进入时只重置锚点、不再生成碎片。

---
## [0.3.0] - 2026-09-10

### 优化 / Performance
- **渲染帧只绘制有活动粒子的显示器**：多显示器下每帧原来对所有屏幕跑完整的场景+bloom 管线，现在空屏幕整条管线跳过——双屏日常使用 GPU 开销约减半，视觉零差异。
- 「检查更新」的"已是最新版本"现在显示**当前运行版本号**（测试版此前会显示成线上发布版号，如 `v0.2.2`）。

### 新增 / Added
- **多显示器支持**（#2，原作者 [@cjhgit](https://github.com/cjhgit)，在其方案基础上移植到当前架构）：每个物理显示器一个透明覆盖层，点击与尾迹按光标所在显示器路由——特效不再只出现在主屏幕。显示器热插拔/分辨率布局变化自动重建或改尺寸；全屏检测按"任一屏被前台窗口覆盖"判断。

---

## [0.2.2] - 2026-09-09

### Fixed / 修复
- **版本比较支持预发布后缀**：`normalizeVersion` 此前把 `0.2.2-beta1` 的最后一段整体丢弃，导致测试版被解析成 `0.2` 而误报"发现新版本"。现在按 semver 语义比较：`0.2.2-beta1 > 0.2.1`（核心版本更新）但 `0.2.2-beta1 < 0.2.2`（预发布低于对应正式版）。
- **开关"开机自启"会当场拉起第二个实例**：旧实现的 `launchctl bootstrap` 会立即运行 `RunAtLoad` 任务（第二个 BA Click 出现），关闭开关时的 `bootout` 又把它杀掉。捆绑版（正常安装）已改用 **SMAppService**——注册进 系统设置 → 通用 → 登录项，与系统里的开关状态同步，注册绝不当场启动；裸二进制（run.sh 开发用）回退的 LaunchAgent 改为"禁用 → 注册 → 启用"休眠注册，同样不会当场启动。旧版（≤0.2.1）的 LaunchAgent 注册会在下次切换开关时自动迁移/清理。
- **新增单实例保护**（`flock` 锁，`~/.ba-click-mac.lock`）：无论重复打开 .app 还是 run.sh 与已装版并存，第二个实例立即自动退出——不再出现两层特效叠加、设置写入竞争。

---

## [0.2.1] - 2026-09-09

### 新增 / Added
- **仅接通电源时启用**：新开关（默认关）。开启后使用电池时自动暂停全部特效（IOKit 电源源监测，插回电源立即恢复）；没有电池的台式机视为始终接通电源，此开关无副作用。把电池消耗降到最低。
- **自动检测更新**：新开关（默认开）。开启后每次启动软件（延迟 3 秒）和每次打开管理面板时各检查一次更新；60 秒节流，避免频繁开关面板刷爆 GitHub API。自动检查是静默的——离线/失败不会弹"检查失败"，手动点"检查更新"不受影响且始终实时检查。
- **面板常显版本号**：更新状态栏在没有消息时始终显示当前版本（如 `v0.2.1`）；检查后显示 `v0.2.1 已是最新版本` / `发现新版本 vX.Y.Z`。

### Changed / 变更
- **自更新签名校验**：更新助手在替换应用前，先校验下载包签名是否满足当前应用的设计需求（identifier + 证书哈希锁定），不一致（如被代理投递的篡改包）则拒绝替换并跳转 Releases。
- **原子替换 + 回滚**：助手改为先把新应用复制到暂存目录、再改名交换；任一步失败自动回滚旧应用，不会再出现"复制失败、应用消失"。
- 删除 macOS 13 的 Timer 渲染回退死代码（部署目标已是 macOS 14）。

### 工程 / Engineering
- 新增 `PowerMonitor.swift`（IOKit 电源源 + 变更通知）。
- 新增单元测试：更新助手脚本的安全不变量（签名校验、原子交换 + 回滚、禁止先删后拷）、GitHub 代理 URL 构造（原先藏在联网门控后，现在常跑）、自动检查节流、0.2.1 新设置项的解码与回环。
- `build.sh --release` 空签名参数数组在 bash 3.2 `set -u` 下的崩溃已修复（发布管线恢复可用）。

---

## [0.2.0] - 2026-08-20

### 新增 / Added
- **右键 & 中键点击效果**：现在右键（按钮 2）和中键（按钮 3）也会触发点击特效；面板新增「右键点击效果」「中键点击效果」两个开关，可独立关闭。拖拽尾迹同样支持右键/中键（关闭「始终显示尾迹」时，按住任意按钮拖动都会出现尾迹）。
- **版本更新检测**：面板新增「检查更新」按钮，查询 GitHub Releases 最新版本并与当前版本对比；有更新时可一键自动更新（下载对应架构 DMG → 挂载 → 替换应用 → 自动重启），无法自动更新（裸二进制运行 / 应用目录不可写 / 下载或挂载失败）时自动跳转 GitHub Releases 页面手动下载。
- **跳转 GitHub 仓库**：「GitHub 仓库」按钮与「检查更新」同一行，一键打开仓库主页。

### 工程 / Engineering
- `AppInfo.swift` 集中管理版本号与 GitHub 链接；`UpdateManager.swift` 实现检查 / 下载 / 自动更新（更新日志写入 `~/Library/Logs/BA Click/update.log`）。
- 新增设置项测试与版本比较单元测试。
- 修复 `build.sh --release` 在未设置 `BA_CLICK_P12` 时空签名参数数组触发 bash 3.2 `set -u` 报错（`SIGN_ARGS[@]: unbound variable`），发布管线恢复可用。

---

## [0.1.1] - 2026-08-20

### Changed / 变更
- **New app icon**: authored in the modern Icon Composer (`icons/icon.icon`, macOS 26+ format) — BA triangle finders + click-effect arcs on a glass layer. Full-bleed square, macOS applies its own squircle mask. Regenerated via `tools/build-icon.sh` (uses the bundled `ictool` CLI).

### Fixed / 修复
- Unit tests are now hermetic: `test.sh` runs with an isolated `HOME` so `FXSettings.load()` can't pick up the user's real `~/.ba-click-mac-settings.json` and break the "invalid JSON falls back to defaults" test.

### Engineering / 工程
- `tools/build-icon.sh` added; README documents the Icon Composer workflow.

---

## [0.1.0] - 2026-08-20

Initial release of the native Swift + Metal build.

### 核心功能 / Core
- **1:1 复刻原版特效**：点击圆环 + 三角粒子 + 光标尾迹，使用原版 BA 纹理与曲线（Metal 渲染）。
- **全屏 / 桌面双场景覆盖**：单个持久 NSPanel（`fullScreenAuxiliary`），自动跟随进入全屏 Space —— QQ、Chrome B站 全屏下特效依然在最上层。
- **无 Dock 图标**（`.accessory`），菜单栏常驻图标，点击弹出菜单：打开管理面板 / 退出。
- **原生 Liquid Glass 管理面板**（macOS 26+ 自动使用 `NSGlassEffectView`，旧系统回退 `NSVisualEffectView`），界面语言自动跟随系统（中文 / English）。
- **开机自启**（LaunchAgent），设置本地持久化（`settings.json`）。

### 管理面板设置项 / Settings
| 设置 | 说明 |
|---|---|
| 效果开关 | 一键开关全部特效 |
| 开机自启 | 登录时自动启动 |
| 始终显示尾迹 | 关 = 仅左键拖拽时显示尾迹 |
| 尾迹粗细 / 尾迹辉光亮度 | 尾迹外观 |
| 点击效果大小 / 点击效果亮度 | 统一圆盘 / 圆环 / 碎片大小与亮度 |
| 点击圆盘不透明度 / 三角粒子不透明度 | 分项透明度 |
| 效果刷新率 | 24–240 fps（vsync 对齐） |

### 渲染 / Rendering
- **CADisplayLink vsync 渲染循环**（macOS 14+，13 回退 Timer），**逐帧采样鼠标位置** —— 尾迹平滑连续、无折线、无卡顿。
- 真实 **bloom**（半分辨率 `rgba16Float` 金字塔 + 高斯扩散），HDR 发光尾迹。
- **空闲自动停止渲染**（无特效时零 GPU 占用）。
- **看门狗自动重建渲染循环** —— 切换 Space 后特效不再"假死"。

### 修复 / Fixes
- 显示器分辨率/排列变化后特效坐标漂移 → `ScreenGeometry` 统一坐标并随显示变化刷新。
- 面板交互式玻璃导致的整机卡顿 → 关闭 `effectIsInteractive`。
- 菜单栏"打开管理面板"文案不再因关闭面板而残留为"关闭管理面板"。
- 全屏开关关闭时彻底停止全屏背后的渲染（省电）。

### 工程 / Engineering
- 单一构建入口 `build.sh`（二进制 / `.app` / `--release` 签名 DMG），删除废弃的 `Package.swift`。
- **87 项自动化测试**（特效数据、粒子系统、设置持久化、本地化、设置存储）。
- 新增设置项的 6 步 runbook 写入 README。
- **双架构发布**：`BA-Click-0.1.0-arm64.dmg`（Apple Silicon）+ `BA-Click-0.1.0-x64.dmg`（Intel）。
  - 使用自签名证书 `BA Click Mac Signing` 签名。
  - ⚠️ 自签名证书**无法公证**（notarization），首次启动会出现"未受信任的开发者"提示：**右键 → 打开**即可运行。
