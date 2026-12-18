import Foundation

/// Minimal in-app i18n (no bundle resources needed with the raw-swiftc build).
/// Resolves the UI language from `language` (.system follows macOS: zh* ->
/// Chinese, ja -> Japanese, everything else -> English); the panel's language
/// selector persists an explicit override in settings.json.
enum L10n {
    enum Language: String, CaseIterable {
        case system = "auto"
        case zh = "zh"
        case en = "en"
        case ja = "ja"
    }

    /// Active override; .system until the app applies the settings value.
    static var language: Language = .system

    /// Detect system language (Chinese variants => zh, Japanese => ja,
    /// otherwise en).
    static let isChinese: Bool = {
        let code = Locale.current.language.languageCode?.identifier ?? "en"
        return code.hasPrefix("zh")
    }()

    /// The language actually used for rendering strings.
    static func resolved() -> Language {
        switch language {
        case .system:
            let code = Locale.current.language.languageCode?.identifier ?? "en"
            if code.hasPrefix("zh") { return .zh }
            if code == "ja" { return .ja }
            return .en
        case let explicit:
            return explicit
        }
    }

    /// Keyed strings: Chinese + English for every user-facing string.
    static let strings: [String: (zh: String, en: String)] = [
        // Panel title
        "panelTitle": ("BA Click 设置", "BA Click Settings"),

        // Toggles
        "enableEffects": ("启用效果", "Enable Effects"),
        "launchAtLogin": ("开机自启", "Launch at Login"),
        "trailAlwaysVisible": ("始终显示尾迹", "Always Show Trail"),
        "trailHelp": (
            "关闭后，仅在按下鼠标按钮并拖动时才有尾迹",
            "When off, the trail only appears while holding a mouse button and dragging"
        ),
        "rightClickEffect": ("右键点击效果", "Right-Click Effect"),
        "middleClickEffect": ("中键点击效果", "Middle-Click Effect"),
        "powerConnectedOnly": ("仅接通电源时启用", "Only When Plugged In"),
        "powerConnectedOnlyHelp": (
            "使用电池时自动关闭全部特效，把消耗降到最低",
            "Pause all effects while on battery power to keep the drain near zero"
        ),

        // Sliders
        "trailThickness": ("尾迹粗细", "Trail Thickness"),
        "trailGlow": ("尾迹外发光强度", "Trail Glow Intensity"),
        "clickSize": ("点击效果大小", "Click Effect Size"),
        "clickBrightness": ("点击高光强度", "Click Highlight Intensity"),
        // 不透明度: higher value = more opaque (matches the 0...1 slider logic).
        "clickDiskOpacity": ("点击圆盘不透明度", "Click Disk Opacity"),
        "triangleScale": ("粒子大小", "Particle Size"),
        "triangleOpacity": ("粒子不透明度", "Particle Opacity"),
        "shardFlicker": ("粒子闪烁", "Particle Sparkle"),
        "shardFlickerHelp": (
            "关闭后粒子只淡入淡出，不再按原动画闪烁",
            "When off, particles fade smoothly instead of flickering"
        ),
        "shardFlickerDuration": ("闪烁持续时间", "Sparkle Duration"),
        "shardFlickerDurationHelp": (
            "占粒子寿命的比例，原版约0.57",
            "Fraction of the particle lifetime. Original is about 0.57"
        ),
        "shardFlickerFrequency": ("闪烁频率", "Sparkle Frequency"),
        "shardFlickerFrequencyHelp": (
            "一次寿命里闪多少次，原版是3",
            "Dips per lifetime. Original is 3"
        ),
        "trailColorSection": ("尾迹颜色", "Trail Color"),
        "trailColorMode": ("尾迹颜色方式", "Trail Color Mode"),
        "trailColor": ("尾迹颜色", "Trail Color"),
        "trailColorEnd": ("尾迹末端颜色", "Trail Tail Color"),
        "glowColorSection": ("外发光颜色", "Glow Color"),
        "glowColor": ("外发光", "Glow"),
        "glowColorEnd": ("外发光外圈", "Glow Outer"),
        "glowColorHelp": (
            "和尾迹条带分开，只改bloom叠回时的颜色",
            "Separate from the trail ribbon. Tints the bloom overlay only"
        ),
        "clickDiskSection": ("点击圆盘", "Click Disk"),
        "clickRingSection": ("点击弧光", "Click Ring"),
        "partDuration": ("持续时间", "Duration"),
        "diskColor": ("圆盘颜色", "Disk Color"),
        "diskColorEnd": ("圆盘末端颜色", "Disk End Color"),
        "ringColor": ("弧光颜色", "Ring Color"),
        "ringColorEnd": ("弧光末端颜色", "Ring End Color"),
        "particleColorSection": ("粒子颜色", "Particle Color"),
        "particleColorMode": ("粒子颜色方式", "Particle Color Mode"),
        "particleColor": ("粒子颜色", "Particle Color"),
        "particleColorEnd": ("粒子末端颜色", "Particle End Color"),
        "colorModeOriginal": ("默认", "Original"),
        "colorModeSolid": ("单色", "Solid"),
        "colorModeGradient": ("渐变", "Gradient"),
        "colorModeRandom": ("颜色随机", "Random"),
        "colorModeRandomHue": ("随机色相", "Random Hue"),
        "hueSaturation": ("饱和度", "Saturation"),
        "hueValue": ("明度", "Brightness"),
        "hueStride": ("变色间隔", "Hue Change Interval"),
        "hueStrideHelp": (
            "每隔多少个采样点改一次颜色，越大越平缓",
            "Sample points between hue changes. Higher is smoother"
        ),
        "colorEntry": ("颜色", "Color"),
        "colorRandomEmpty": ("未添加颜色时使用默认", "No colors added: using the original"),
        "addPaletteColor": ("添加颜色", "Add Color"),
        "removePaletteColor": ("删除", "Delete"),
        "colorHex": ("十六进制", "Hex"),
        "themeSection": ("主题粒子", "Particle Theme"),
        "importSVG": ("导入SVG", "Import SVG"),
        "themeEmpty": ("未导入SVG时使用默认粒子", "No SVGs imported: using the default particle"),
        "themeProbability": ("出现概率", "Probability"),
        "themeSize": ("尺寸", "Size"),
        "themeRotation": ("旋转", "Rotation"),
        "removeTheme": ("移除", "Remove"),
        "refreshRate": ("效果刷新率", "Refresh Rate"),

        // Menu bar
        "openPanel": ("打开管理面板", "Open Management Panel"),
        "quit": ("退出 BA Click", "Quit BA Click"),
        "disableEffects": ("停用特效", "Disable Effects"),

        // Panel: reset to defaults
        "resetToDefaults": ("恢复默认设置", "Reset to Defaults"),
        "resetConfirm": ("确定要把全部特效参数恢复为默认值吗?", "Reset ALL effect settings to their defaults?"),
        "cancel": ("取消", "Cancel"),

        // Updates + GitHub
        "checkForUpdates": ("检查更新", "Check for Updates"),
        "openGitHub": ("GitHub 仓库", "GitHub Repo"),
        "checkingUpdates": ("正在检查更新…", "Checking for updates…"),
        "upToDate": ("%@ 已是最新版本", "%@ — You're up to date"),
        "updateAvailable": ("发现新版本", "Update available"),
        "autoUpdateCheck": ("自动检测更新", "Check for Updates Automatically"),
        "autoUpdateCheckHelp": (
            "每次启动软件和打开面板时检查一次",
            "Checks once at launch and each time the panel opens"
        ),
        "updateNow": ("立即更新", "Update Now"),
        "downloadingUpdate": ("正在下载更新", "Downloading update"),
        "installingUpdate": ("正在更新，即将重启…", "Updating, restarting…"),
        "updateCheckFailed": ("检查更新失败", "Update check failed"),
        "updateNotPossible": ("无法自动更新，已打开 GitHub Releases", "Auto-update unavailable — opened GitHub Releases"),
        "updateDownloadFailed": ("更新下载失败，已打开 GitHub Releases", "Download failed — opened GitHub Releases"),
        "updateMountFailed": ("更新安装失败，已打开 GitHub Releases", "Install failed — opened GitHub Releases"),
        "homebrewUpdate": (
            "本副本由 Homebrew 安装，请在终端运行 brew upgrade --cask ba-click",
            "Installed via Homebrew — run `brew upgrade --cask ba-click` in Terminal"
        ),
        "clickCountEnabled": ("点击统计", "Click Statistics"),
        "clickCountLabel": ("已点击 %d 次", "Clicked %d times"),
        "language": ("语言", "Language"),
        "disabledApps": ("在以下应用运行时禁用", "Disable While These Apps Are Running"),
        "disabledAppsHelp": (
            "列表中任一应用正在运行时，暂停全部特效",
            "Pause all effects while any listed app is running"
        ),
        "addDisabledApp": ("添加应用", "Add App"),
        "removeDisabledApp": ("移除", "Remove"),
        "disabledAppsEmpty": ("未添加应用", "No apps listed"),
        "disabledAppsDrop": ("把.app拖到这里", "Drop a .app here"),
        "sectionGeneral": ("通用", "General"),
        "sectionAppearance": ("外观", "Appearance"),
        "sectionClickEffect": ("点击效果", "Click Effect"),
        "sectionTrail": ("尾迹", "Trail"),
        "sectionGlow": ("外发光", "Glow"),
        "sectionParticles": ("粒子", "Particles"),
        "sectionUpdates": ("更新", "Updates"),
        "trailOnlyWhenHolding": ("尾迹仅在按住时出现", "Show Trail Only While Holding"),
        "trailOnlyWhenHoldingHelp": (
            "开启后，仅在按住鼠标按键并拖动时显示尾迹",
            "When on, the trail only appears while holding a mouse button and dragging"
        ),
        "shardsOnlyWhenHolding": ("粒子特效仅在按住时出现", "Show Particles Only While Holding"),
        "shardsOnlyWhenHoldingHelp": (
            "开启后，移动鼠标产生的伴随粒子仅在按住鼠标按键时出现",
            "When on, movement particles only spawn while holding a mouse button"
        ),
        "holdParticlesEnabled": ("按住时持续出现粒子特效", "Continuous Particles While Holding"),
        "holdParticlesRate": ("按住时粒子特效倍率", "Hold Particle Rate"),
        "holdParticlesRateHelp": (
            "1.00 参照伴随尾迹出现的粒子量，范围 0–5",
            "1.00 matches trail-accompanied particle density (range 0–5)"
        ),
        "rightClickColorAction": ("右键颜色", "Right-Click Color"),
        "middleClickColorAction": ("中键颜色", "Middle-Click Color"),
        "clickButtonSameAsLeft": ("同左键", "Same as Left Click"),
        "clickButtonChangeColor": ("更改颜色", "Change Color"),
        "clickColorMode": ("颜色方式", "Color Mode"),
        "clickColor": ("点击颜色", "Click Color"),
        "clickColorEnd": ("点击末端颜色", "Click End Color"),
        "colorModeOffset": ("偏移", "Offset"),
        "hueOffset": ("色相偏移", "Hue Offset"),
        "saturationOffset": ("饱和度偏移", "Saturation Offset"),
        "valueOffset": ("明度偏移", "Brightness Offset"),
        "colorOffsetHelp": (
            "在左键颜色基础上叠加色相/饱和度/明度偏移，多个偏移同时生效",
            "Applies hue, saturation, and brightness offsets on top of left-click colors; all offsets combine"
        ),
        "clickBrightnessHelp": (
            "提升点击圆盘、弧光与粒子本体的高光曝光（1.00 为原版，越高越明亮泛白）",
            "Boosts core highlight exposure of click disk, rings, and particles (1.00 is original; higher washes brighter)"
        ),
        "clickGlowStrength": ("点击外发光强度", "Click Glow Intensity"),
        "clickGlowStrengthHelp": (
            "控制点击圆盘与弧光向周围散出的光晕强弱（0 为无外发光）",
            "Controls the outer bloom halo emitted by click disk and rings (0 disables click glow)"
        ),
        "trailGlowHelp": (
            "控制尾迹向周围散出的光晕强弱，不影响尾迹本体颜色（0 为无外发光）",
            "Controls the outer bloom halo emitted by the trail without altering the trail core (0 disables trail glow)"
        ),
        "bloomDiffusion": ("外发光扩散范围", "Glow Spread Radius"),
        "bloomDiffusionHelp": (
            "控制外发光光晕向外弥散的半径大小",
            "Controls how far the outer glow halo diffuses outward"
        ),
        "bloomStrength": ("全局外发光倍率", "Overall Glow Strength"),
        "bloomStrengthHelp": (
            "同时缩放尾迹与点击外发光的整体叠加强度（0 为关闭全部外发光）",
            "Scales the combined outer glow intensity for both trail and clicks (0 turns off all glow)"
        ),
        "clickShardSpreadScale": ("点击扩散幅度", "Click Spread Range"),
        "clickShardSpreadScaleHelp": (
            "控制点击时粒子从初始位置向外扩散的终点距离倍率（1.00 为原版）",
            "Multiplier for how far outward click particles travel from their spawn radius (1.00 is original)"
        ),
        "trailBrightness": ("尾迹高光强度", "Trail Highlight Intensity"),
        "trailBrightnessHelp": (
            "提升尾迹本体的高光曝光（1.00 为原版，越高越明亮泛白）",
            "Boosts core highlight exposure of the trail (1.00 is original; higher washes brighter)"
        ),
        "offsetApplyToParticles": ("同时应用到粒子特效", "Also Apply to Particles"),
        "offsetApplyToTrail": ("同时应用到尾迹", "Also Apply to Trail"),
        "offsetApplyHelp": (
            "在按住该按键的整个持续期间生效；切换按键时尾迹会在相邻采样点间渐变过渡",
            "Applies continuously while holding this button; trail color blends smoothly between adjacent samples on switch"
        ),
        "sectionGlobalColorOffset": ("全局颜色偏移", "Global Color Offset"),
        "globalColorOffsetHelp": (
            "在不修改原有颜色配置的前提下，对全部特效叠加色相、饱和度与明度偏移",
            "Shifts hue, saturation, and brightness across all effects without modifying your configured base colors"
        ),
        "resetOffset": ("重置", "Reset"),
        "sectionColorPresets": ("颜色预设", "Color Presets"),
        "saveColorPreset": ("保存当前颜色", "Save Current"),
        "colorPresetsEmpty": ("尚未保存颜色预设", "No color presets saved"),
        "applyColorPreset": ("应用", "Apply"),
        "updateColorPreset": ("更新", "Update"),
        "colorPresetNamePrompt": ("预设名称", "Preset Name"),
        "trailSmoothing": ("尾迹平滑", "Smooth Trail Curves"),
        "trailSmoothingHelp": (
            "使用低开销曲线插值平滑尾迹转折，画圆和快速转弯时更顺滑",
            "Smooths trail corners with low-cost curve interpolation for cleaner arcs and circles"
        ),
        "sectionTypingEffect": ("打字特效", "Typing Effect"),
        "typingEffectEnabled": ("启用打字按键弹出", "Keystroke Character Pop-up"),
        "typingEffectEnabledHelp": (
            "仅在识别到有效文本框光标位置时弹出输入字符、快捷键组合（如 ⌘C/⌘A）与功能键（如 ⏎/␣/⌫）；密码框及非文本界面自动静默忽略（需开启辅助功能权限）",
            "Pops typed characters, shortcuts (e.g. ⌘C/⌘A), and function keys (⏎/␣/⌫) at the active text caret; silently skips password fields and non-text UI (requires Accessibility permission)"
        ),
        "typingPermissionGranted": ("辅助功能权限已授予", "Accessibility access granted"),
        "typingPermissionRequired": ("需要「辅助功能」权限以定位输入框光标", "Accessibility permission required for caret position"),
        "typingPermissionStaleHint": (
            "若系统设置中已打开但仍未生效，请先将该项移除（−）或关闭后再重新开启，以刷新应用签名授权",
            "If already enabled in System Settings, toggle it off/on (or remove with − and re-add) to refresh the app signature"
        ),
        "tabGeneral": ("通用", "General"),
        "tabColors": ("配色与主题", "Colors & Themes"),
        "tabClick": ("点击效果", "Click Effect"),
        "tabTrail": ("尾迹与辉光", "Trail & Glow"),
        "tabParticles": ("粒子特效", "Particles"),
        "tabTyping": ("打字特效", "Typing Effect"),
        "sectionGeneralStats": ("统计", "Statistics"),
        "sectionParticlesFlicker": ("闪烁", "Sparkle"),
        "sectionParticlesColor": ("颜色", "Color"),
        "sectionTypingCompat": ("应用兼容", "App Compatibility"),
        "sectionTypingAppearance": ("样式与动画", "Style & Animation"),
        "sectionTypingExtras": ("联动点击效果", "Linked Click Effects"),
        "typingRequestPermission": ("授权", "Grant Access"),
        "typingCompatElectron": ("轻量兼容 Electron / Chromium 应用", "Lightweight Electron / Chromium AX"),
        "typingCompatElectronHelp": (
            "为 Antigravity、QQ、Claude、VS Code 等自动启用轻量 AXManualAccessibility（不影响窗口拖拽与系统性能）",
            "Enables lightweight AXManualAccessibility for Antigravity, QQ, Claude, VS Code, etc. without enabling full enhanced AX"
        ),
        "typingEnhancedAXEnabled": ("增强兼容指定应用（AXEnhancedUserInterface）", "Enhanced Compatibility List (AXEnhancedUserInterface)"),
        "typingEnhancedAXEnabledHelp": (
            "为列表中的应用开启增强辅助功能树以定位网页与非标准编辑器光标；如影响窗口管理可关闭或从列表中移除",
            "Enables the full enhanced accessibility tree for listed apps so web and custom editors expose caret coordinates"
        ),
        "typingEnhancedAXApps": ("增强兼容应用列表", "Enhanced Compatibility Apps"),
        "typingEnhancedAXAppsEmpty": ("列表为空", "No apps listed"),
        "typingEnhancedAXAppsDrop": ("把 .app 拖到这里，或点击右侧「添加应用」", "Drop a .app here or click Add App"),
        "addEnhancedAXApp": ("添加应用", "Add App"),
        "resetEnhancedAXApps": ("恢复默认列表", "Restore Defaults"),
        "typingParticlesEnabled": ("同时弹出三角粒子", "Also Emit Triangle Particles"),
        "typingPopMode": ("弹出形式", "Pop Style"),
        "typingPopModeBurst": ("粒子散射（多字符）", "Shard Burst (Multi)"),
        "typingPopModeSingle": ("单字符上浮", "Single Pop-up"),
        "typingBurstCount": ("弹出字符数", "Burst Count"),
        "typingSpreadScale": ("字符扩散幅度", "Character Spread"),
        "typingFlicker": ("弹出字符闪烁", "Character Flicker"),
        "typingFlickerDuration": ("字符闪烁持续", "Character Flicker Duration"),
        "typingFlickerFrequency": ("字符闪烁频率", "Character Flicker Frequency"),
        "typingDiskEnabled": ("弹出点击圆盘", "Keystroke Disk"),
        "typingDiskScale": ("打字圆盘大小", "Keystroke Disk Size"),
        "typingDiskOpacity": ("打字圆盘不透明度", "Keystroke Disk Opacity"),
        "typingDiskDuration": ("打字圆盘时长", "Keystroke Disk Duration"),
        "typingDiskColorMode": ("打字圆盘颜色模式", "Keystroke Disk Color Mode"),
        "typingDiskColor": ("打字圆盘颜色", "Keystroke Disk Color"),
        "typingDiskColorEnd": ("打字圆盘末端颜色", "Keystroke Disk End Color"),
        "typingRingEnabled": ("弹出点击弧光", "Keystroke Rings"),
        "typingRingScale": ("打字弧光大小", "Keystroke Ring Size"),
        "typingRingDuration": ("打字弧光时长", "Keystroke Ring Duration"),
        "typingRingColorMode": ("打字弧光颜色模式", "Keystroke Ring Color Mode"),
        "typingRingColor": ("打字弧光颜色", "Keystroke Ring Color"),
        "typingRingColorEnd": ("打字弧光末端颜色", "Keystroke Ring End Color"),
        "typingCaretOffsetY": ("光标垂直偏移", "Caret Vertical Offset"),
        "typingCaretOffsetYHelp": (
            "按当前输入框光标高度的比例微调弹出中心（0.00 居中对齐光标，负值向下、正值向上）",
            "Vertical spawn offset as a multiple of the active caret height (0.00 centers on the caret; negative lowers, positive raises)"
        ),
        "typingFont": ("字体", "Font"),
        "typingFontSystem": ("系统默认", "System Default"),
        "typingFontMonospaced": ("系统等宽", "System Monospaced"),
        "typingFontRounded": ("系统圆体", "System Rounded"),
        "typingFontSerif": ("系统衬线", "System Serif"),
        "typingFontStyle": ("字形样式", "Font Style"),
        "typingFontStyleRegular": ("常规", "Regular"),
        "typingFontStyleBold": ("粗体", "Bold"),
        "typingFontStyleItalic": ("斜体", "Italic"),
        "typingFontStyleBoldItalic": ("粗斜体", "Bold Italic"),
        "typingFontSize": ("字体大小", "Font Size"),
        "typingOpacity": ("不透明度", "Opacity"),
        "typingDuration": ("持续时间", "Duration"),
        "typingPopDistance": ("弹出距离", "Pop Distance"),
        "typingColorMode": ("字符颜色方式", "Character Color Mode"),
        "typingColor": ("字符颜色", "Character Color"),
        "typingColorEnd": ("字符末端颜色", "Character End Color"),
    ]

    /// Japanese strings; a key missing here falls back to English. Kept
    /// separate from `strings` so the zh/en table and its tests stay put.
    static let ja: [String: String] = [
        "panelTitle": "BA Click 設定",
        "enableEffects": "エフェクトを有効にする",
        "disableEffects": "エフェクトを無効にする",
        "launchAtLogin": "ログイン時に起動",
        "upToDate": "%@ は最新です",
        "updateAvailable": "新しいバージョンがあります",
        "autoUpdateCheck": "アップデートを自動確認",
        "autoUpdateCheckHelp": "起動時とパネルを開いたときに確認します",
        "updateNow": "今すぐアップデート",
        "downloadingUpdate": "アップデートをダウンロード中",
        "installingUpdate": "アップデート中、まもなく再起動…",
        "updateCheckFailed": "アップデートの確認に失敗しました",
        "updateNotPossible": "自動更新できませんでした。GitHub Releases を開きました",
        "updateDownloadFailed": "ダウンロードに失敗しました。GitHub Releases を開きました",
        "updateMountFailed": "インストールに失敗しました。GitHub Releases を開きました",
        "homebrewUpdate": "Homebrewでインストールされているため、ターミナルで brew upgrade --cask ba-click を実行してください",
        "trailAlwaysVisible": "トレイルを常に表示",
        "trailHelp": "オフにすると、マウスボタンを押しながらドラッグしたときだけ表示されます",
        "rightClickEffect": "右クリックエフェクト",
        "middleClickEffect": "中クリックエフェクト",
        "powerConnectedOnly": "電源接続時のみ有効",
        "powerConnectedOnlyHelp": "バッテリー駆動中はエフェクトを一時停止し、消費を最小限に抑えます",
        "resetToDefaults": "デフォルトに戻す",
        "resetConfirm": "すべてのエフェクト設定をデフォルトに戻しますか?",
        "cancel": "キャンセル",
        "trailThickness": "トレイルの太さ",
        "trailGlow": "トレイル外発光強度",
        "clickSize": "クリックエフェクトのサイズ",
        "clickBrightness": "クリックハイライト強度",
        "clickDiskOpacity": "中心円の不透明度",
        "triangleScale": "パーティクルのサイズ",
        "triangleOpacity": "パーティクルの不透明度",
        "shardFlicker": "パーティクル点滅",
        "shardFlickerHelp": "オフにすると点滅せずにフェードします",
        "shardFlickerDuration": "点滅の長さ",
        "shardFlickerDurationHelp": "寿命に対する割合。既定は約0.57",
        "shardFlickerFrequency": "点滅の回数",
        "shardFlickerFrequencyHelp": "1回の寿命で何回暗くなるか。既定は3",
        "trailColorSection": "トレイルの色",
        "trailColorMode": "トレイルの色の指定",
        "trailColor": "トレイルカラー",
        "trailColorEnd": "トレイル末端の色",
        "glowColorSection": "外発光の色",
        "glowColor": "外発光",
        "glowColorEnd": "外発光の外側",
        "glowColorHelp": "トレイル本体とは別に、ブルームの色だけを変えます",
        "clickDiskSection": "クリック円",
        "clickRingSection": "クリックリング",
        "partDuration": "持続時間",
        "diskColor": "円の色",
        "diskColorEnd": "円の終端色",
        "ringColor": "リングの色",
        "ringColorEnd": "リングの終端色",
        "particleColorSection": "パーティクルの色",
        "particleColorMode": "パーティクルの色の指定",
        "particleColor": "パーティクルカラー",
        "particleColorEnd": "パーティクル終端色",
        "colorModeOriginal": "既定",
        "colorModeSolid": "単色",
        "colorModeGradient": "グラデーション",
        "colorModeRandom": "色のランダム",
        "colorModeRandomHue": "ランダム色相",
        "hueSaturation": "彩度",
        "hueValue": "明るさ",
        "hueStride": "色相の間隔",
        "hueStrideHelp": "何サンプルごとに色相を変えるか。大きいほどなだらか",
        "colorEntry": "色",
        "colorRandomEmpty": "色未追加時は既定色を使います",
        "addPaletteColor": "色を追加",
        "removePaletteColor": "色を削除",
        "colorHex": "16進数",
        "themeSection": "パーティクルテーマ",
        "importSVG": "SVGを読み込む",
        "themeEmpty": "SVG未読み込み時は既定のパーティクルを使います",
        "themeProbability": "出現確率",
        "themeSize": "サイズ",
        "themeRotation": "回転",
        "removeTheme": "削除",
        "refreshRate": "リフレッシュレート",
        "checkForUpdates": "アップデートを確認",
        "checkingUpdates": "アップデートを確認中…",
        "openGitHub": "GitHub リポジトリ",
        "openPanel": "管理パネルを開く",
        "quit": "BA Click を終了",
        "clickCountEnabled": "クリック統計",
        "clickCountLabel": "%d 回クリック",
        "language": "言語",
        "disabledApps": "次のアプリ実行中は無効",
        "disabledAppsHelp": "リスト内のいずれかのアプリが起動している間、エフェクトを停止します",
        "addDisabledApp": "アプリを追加",
        "removeDisabledApp": "アプリを外す",
        "disabledAppsEmpty": "アプリは未追加です",
        "disabledAppsDrop": ".appをここにドロップ",
        "sectionGeneral": "一般",
        "sectionAppearance": "外観",
        "sectionClickEffect": "クリックエフェクト",
        "sectionTrail": "トレイル",
        "sectionGlow": "外発光",
        "sectionParticles": "パーティクル",
        "sectionUpdates": "更新情報",
        "trailOnlyWhenHolding": "長押し中のみトレイルを表示",
        "trailOnlyWhenHoldingHelp": "オンにすると、マウスボタンを押しながらドラッグしたときだけ表示されます",
        "shardsOnlyWhenHolding": "長押し中のみパーティクルを表示",
        "shardsOnlyWhenHoldingHelp": "オンにすると、移動時のパーティクルはマウスボタンを押している間だけ表示されます",
        "holdParticlesEnabled": "長押し中にパーティクルを連続表示",
        "holdParticlesRate": "長押しパーティクル倍率",
        "holdParticlesRateHelp": "1.00でトレイルに伴うパーティクル量と同等（範囲 0–5）",
        "rightClickColorAction": "右クリックの色",
        "middleClickColorAction": "中クリックの色",
        "clickButtonSameAsLeft": "左クリックと同じ",
        "clickButtonChangeColor": "色を変更",
        "clickColorMode": "色の指定",
        "clickColor": "クリックカラー",
        "clickColorEnd": "クリック終端色",
        "colorModeOffset": "オフセット",
        "hueOffset": "色相オフセット",
        "saturationOffset": "彩度オフセット",
        "valueOffset": "明度オフセット",
        "colorOffsetHelp": "左クリックの色に色相・彩度・明度のオフセットを重ねます（複数併用可）",
        "clickBrightnessHelp": "クリック円・リング・パーティクル本体のハイライト露光を上げます（1.00が既定、高いほど白く光ります）",
        "clickGlowStrength": "クリック外発光強度",
        "clickGlowStrengthHelp": "クリック円とリングから広がる外発光の強さ（0で外発光なし）",
        "trailGlowHelp": "トレイル本体を変えず、周囲に広がる外発光の強さだけを調整します（0で外発光なし）",
        "bloomDiffusion": "外発光の広がり",
        "bloomDiffusionHelp": "外発光の光輪が周囲へ広がる範囲を調整します",
        "bloomStrength": "全体外発光倍率",
        "bloomStrengthHelp": "トレイルとクリック双方の外発光をまとめて調整します（0で全体オフ）",
        "clickShardSpreadScale": "クリック拡散範囲",
        "clickShardSpreadScaleHelp": "クリック粒子の初期位置を変えず、外へ広がる到達距離の倍率を調整します（1.00が既定）",
        "trailBrightness": "トレイルハイライト強度",
        "trailBrightnessHelp": "トレイル本体のハイライト露光を上げます（1.00が既定、高いほど白く光ります）",
        "offsetApplyToParticles": "パーティクルにも適用",
        "offsetApplyToTrail": "トレイルにも適用",
        "offsetApplyHelp": "このボタンを押している間ずっと適用されます。切替時のトレイルは隣接サンプル間で滑らかに遷移します",
        "sectionGlobalColorOffset": "グローバル色オフセット",
        "globalColorOffsetHelp": "元の色設定を変えずに、全エフェクトへ色相・彩度・明度のオフセットを重ねます",
        "resetOffset": "リセット",
        "sectionColorPresets": "カラープリセット",
        "saveColorPreset": "現在の色を保存",
        "colorPresetsEmpty": "カラープリセットはありません",
        "applyColorPreset": "適用",
        "updateColorPreset": "更新",
        "colorPresetNamePrompt": "プリセット名",
        "trailSmoothing": "トレイル曲線スムージング",
        "trailSmoothingHelp": "低負荷な曲線補間でトレイルの角を滑らかにし、円やカーブを自然に表示します",
        "sectionTypingEffect": "タイピングエフェクト",
        "typingEffectEnabled": "入力文字ポップアップ",
        "typingEffectEnabledHelp": "有効なテキスト入力欄のカーソル位置でのみ文字・ショートカット（⌘C/⌘A）・機能キー（⏎/␣/⌫）を表示します。パスワード欄や非テキスト画面では自動的に無効化されます（アクセシビリティ権限が必要）",
        "typingPermissionGranted": "アクセシビリティ権限は許可されています",
        "typingPermissionRequired": "カーソル位置取得のためアクセシビリティ権限が必要です",
        "typingPermissionStaleHint": "システム設定で既にオンになっているのに有効にならない場合は、一度オフ／削除（−）してから再度オンにして署名を更新してください",
        "tabGeneral": "一般",
        "tabColors": "配色とテーマ",
        "tabClick": "クリック",
        "tabTrail": "トレイル・発光",
        "tabParticles": "パーティクル",
        "tabTyping": "タイピング",
        "sectionGeneralStats": "統計",
        "sectionParticlesFlicker": "点滅",
        "sectionParticlesColor": "カラー",
        "sectionTypingCompat": "アプリ互換",
        "sectionTypingAppearance": "スタイルとアニメーション",
        "sectionTypingExtras": "連動エフェクト",
        "typingRequestPermission": "権限を許可",
        "typingCompatElectron": "Electron / Chromium 軽量互換",
        "typingCompatElectronHelp": "Antigravity、QQ、Claude、VS Code などに軽量の AXManualAccessibility を有効にします",
        "typingEnhancedAXEnabled": "指定アプリ拡張互換（AXEnhancedUserInterface）",
        "typingEnhancedAXEnabledHelp": "リスト内のアプリで拡張アクセシビリティツリーを有効にし、Web や独自エディタでもカーソル位置を取得できるようにします",
        "typingEnhancedAXApps": "拡張互換アプリ一覧",
        "typingEnhancedAXAppsEmpty": "アプリは未追加です",
        "typingEnhancedAXAppsDrop": ".app をここにドロップ、または「アプリを追加」をクリック",
        "addEnhancedAXApp": "アプリを追加",
        "resetEnhancedAXApps": "既定に戻す",
        "typingParticlesEnabled": "三角パーティクルも同時表示",
        "typingPopMode": "ポップ形式",
        "typingPopModeBurst": "パーティクル飛散（複数）",
        "typingPopModeSingle": "単一文字ポップ",
        "typingBurstCount": "飛散文字数",
        "typingSpreadScale": "文字拡散範囲",
        "typingFlicker": "文字の点滅",
        "typingFlickerDuration": "点滅の持続時間",
        "typingFlickerFrequency": "点滅回数",
        "typingDiskEnabled": "入力クリック円を表示",
        "typingDiskScale": "入力ディスクサイズ",
        "typingDiskOpacity": "入力ディスク不透明度",
        "typingDiskDuration": "入力ディスク時間",
        "typingDiskColorMode": "入力ディスクカラー方式",
        "typingDiskColor": "入力ディスクカラー",
        "typingDiskColorEnd": "入力ディスク終端カラー",
        "typingRingEnabled": "入力リングを表示",
        "typingRingScale": "入力リングサイズ",
        "typingRingDuration": "入力リング時間",
        "typingRingColorMode": "入力リングカラー方式",
        "typingRingColor": "入力リングカラー",
        "typingRingColorEnd": "入力リング終端カラー",
        "typingCaretOffsetY": "カーソル縦オフセット",
        "typingCaretOffsetYHelp": "現在のカーソル高さに対する倍率で出現中心を上下調整します（0.00でカーソル中央、負値で下へ）",
        "typingFont": "フォント",
        "typingFontSystem": "システム標準",
        "typingFontMonospaced": "システム等幅",
        "typingFontRounded": "システム丸ゴシック",
        "typingFontSerif": "システム明朝",
        "typingFontStyle": "フォントスタイル",
        "typingFontStyleRegular": "標準",
        "typingFontStyleBold": "太字",
        "typingFontStyleItalic": "斜体",
        "typingFontStyleBoldItalic": "太字・斜体",
        "typingFontSize": "フォントサイズ",
        "typingOpacity": "不透明度",
        "typingDuration": "持続時間",
        "typingPopDistance": "ポップ距離",
        "typingColorMode": "文字カラー方式",
        "typingColor": "文字カラー",
        "typingColorEnd": "文字終端カラー",
    ]

    /// Localized string for `key` in the resolved language.
    static func t(_ key: String) -> String {
        guard let pair = strings[key] else { return key }
        switch resolved() {
        case .zh: return pair.zh
        case .ja: return ja[key] ?? pair.en
        case .system, .en: return pair.en
        }
    }

    /// "v0.2.2 已是最新版本" — the "upToDate" entry is a "%@" template; the
    /// RUNNING version is substituted here (a beta/dev build is "up to date"
    /// while newer than the release feed, and the label must reflect what is
    /// actually running, not the release feed).
    static func upToDateLabel(currentVersion: String) -> String {
        t("upToDate").replacingOccurrences(
            of: "%@",
            with: "v\(currentVersion)"
        )
    }
}
