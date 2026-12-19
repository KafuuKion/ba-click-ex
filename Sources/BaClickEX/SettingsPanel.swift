import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Top-level categories in the Option A sidebar layout.
enum SettingsTab: String, CaseIterable, Identifiable, Hashable {
    case general
    case colors
    case click
    case trail
    case particles
    case typing

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .general: return "tabGeneral"
        case .colors: return "tabColors"
        case .click: return "tabClick"
        case .trail: return "tabTrail"
        case .particles: return "tabParticles"
        case .typing: return "tabTyping"
        }
    }

    var symbolName: String {
        switch self {
        case .general: return "gearshape"
        case .colors: return "paintpalette"
        case .click: return "cursorarrow.click"
        case .trail: return "scribble.variable"
        case .particles: return "sparkles"
        case .typing: return "keyboard"
        }
    }
}

/// Management panel using a native macOS NavigationSplitView sidebar layout
/// that adopts macOS 26/27 Liquid Glass styling automatically.
struct SettingsPanelView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var updates: UpdateManager
    @State private var selectedTab: SettingsTab = .general
    @State private var confirmReset = false
    @State private var axTrusted = TypingMonitor.isAccessibilityTrusted()

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            List(SettingsTab.allCases, selection: $selectedTab) { tab in
                HStack(spacing: 8) {
                    Label(L10n.t(tab.titleKey), systemImage: tab.symbolName)
                    Spacer(minLength: 0)
                    if tab == .typing && store.model.typingEffectEnabled && !axTrusted {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 7, height: 7)
                    }
                }
                .tag(tab)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 172, ideal: 184, max: 210)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                sidebarFooter
            }
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Form {
                tabContent(selectedTab)
            }
            .formStyle(.grouped)
            .id(selectedTab)
            .navigationTitle(L10n.t(selectedTab.titleKey))
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 620, idealWidth: 700, minHeight: 460, idealHeight: 560)
        .onAppear {
            refreshAccessibilityStatus(notifyIfGranted: false)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshAccessibilityStatus(notifyIfGranted: true)
        }
        .task(id: store.model.typingEffectEnabled && !axTrusted) {
            guard store.model.typingEffectEnabled && !axTrusted else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled else { break }
                if refreshAccessibilityStatus(notifyIfGranted: true) {
                    break
                }
            }
        }
        .confirmationDialog(
            L10n.t("resetConfirm"),
            isPresented: $confirmReset,
            titleVisibility: .visible
        ) {
            Button(L10n.t("resetToDefaults"), role: .destructive) {
                store.resetToDefaults()
            }
            Button(L10n.t("cancel"), role: .cancel) {}
        }
    }

    private var sidebarFooter: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            HStack(spacing: 8) {
                Text(L10n.t("enableEffects"))
                    .font(.caption)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Toggle("", isOn: store.binding(\.enabled))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.mini)
            }
            Text("v\(AppInfo.version)")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(10)
    }

    @ViewBuilder
    private func tabContent(_ tab: SettingsTab) -> some View {
        switch tab {
        case .general:
            generalTabContent
        case .colors:
            colorsTabContent
        case .click:
            clickTabContent
        case .trail:
            trailTabContent
        case .particles:
            particlesTabContent
        case .typing:
            typingTabContent
        }
    }

    @ViewBuilder
    private var generalTabContent: some View {
        Section(L10n.t("sectionGeneral")) {
            Picker(L10n.t("language"), selection: store.binding(\.language)) {
                Text("自动 / Auto").tag("auto")
                Text("中文").tag("zh")
                Text("English").tag("en")
                Text("日本語").tag("ja")
            }
            switchRow(L10n.t("enableEffects"), isOn: store.binding(\.enabled))
            switchRow(
                L10n.t("powerConnectedOnly"),
                isOn: store.binding(\.powerConnectedOnly),
                help: L10n.t("powerConnectedOnlyHelp")
            )
            switchRow(L10n.t("launchAtLogin"), isOn: $store.launchAtLogin)
            Picker(L10n.t("refreshRate"), selection: store.binding(\.refreshRate)) {
                Text("30").tag(30)
                Text("60").tag(60)
                Text("120").tag(120)
                Text("240").tag(240)
            }
        }

        Section(L10n.t("sectionPerformance")) {
            switchRow(
                L10n.t("overlayCap4K"),
                isOn: store.binding(\.overlayCap4KEnabled),
                help: L10n.t("overlayCap4KHelp")
            )
            switchRow(
                L10n.t("overlayCompactRegion"),
                isOn: store.binding(\.overlayCompactRegionEnabled),
                help: L10n.t("overlayCompactRegionHelp")
            )
            switchRow(
                L10n.t("highLoadProtection"),
                isOn: store.binding(\.highLoadProtectionEnabled),
                help: L10n.t("highLoadProtectionHelp")
            )
            if store.model.highLoadProtectionEnabled {
                slider(
                    L10n.t("highLoadThreshold"),
                    value: store.binding(\.highLoadThresholdMs),
                    range: FXSettings.highLoadThresholdMinMs...FXSettings.highLoadThresholdMaxMs,
                    decimals: 0
                )
                .help(L10n.t("highLoadThresholdHelp"))
                checkboxRow(
                    L10n.t("highLoadDisableBloom"),
                    isOn: store.binding(\.highLoadDisableBloom),
                    help: L10n.t("highLoadDisableBloomHelp")
                )
                checkboxRow(
                    L10n.t("highLoadThrottleFPS"),
                    isOn: store.binding(\.highLoadThrottleFPS),
                    help: L10n.t("highLoadThrottleFPSHelp")
                )
                checkboxRow(
                    L10n.t("highLoadReduceParticles"),
                    isOn: store.binding(\.highLoadReduceParticles),
                    help: L10n.t("highLoadReduceParticlesHelp")
                )
                checkboxRow(
                    L10n.t("highLoadPauseOverlay"),
                    isOn: store.binding(\.highLoadPauseOverlay),
                    help: L10n.t("highLoadPauseOverlayHelp")
                )
                checkboxRow(
                    L10n.t("highLoadHideOnWindowDrag"),
                    isOn: store.binding(\.highLoadHideOnWindowDrag),
                    help: L10n.t("highLoadHideOnWindowDragHelp")
                )
            }
        }

        Section {
            AppListDropEditor(
                apps: store.model.disabledApps,
                emptyText: L10n.t("disabledAppsEmpty"),
                dropText: L10n.t("disabledAppsDrop"),
                removeLabel: L10n.t("removeDisabledApp"),
                onRemove: { store.removeDisabledApp(id: $0) },
                onDropURLs: { store.addDisabledApps(from: $0) }
            )
        } header: {
            HStack {
                Text(L10n.t("disabledApps"))
                    .help(L10n.t("disabledAppsHelp"))
                Spacer()
                Button(L10n.t("addDisabledApp")) {
                    store.requestPickDisabledApps?()
                }
                .controlSize(.small)
            }
        }

        Section(L10n.t("sectionGeneralStats")) {
            switchRow(L10n.t("clickCountEnabled"), isOn: store.binding(\.clickCountEnabled))
            if store.model.clickCountEnabled {
                Text(String(format: L10n.t("clickCountLabel"), store.model.clickCount))
                    .foregroundStyle(.secondary)
            }
        }

        Section(L10n.t("sectionUpdates")) {
            switchRow(
                L10n.t("autoUpdateCheck"),
                isOn: store.binding(\.autoUpdateCheck),
                help: L10n.t("autoUpdateCheckHelp")
            )
            HStack(spacing: 8) {
                Button(action: { updates.checkForUpdates() }) {
                    Text(L10n.t("checkForUpdates")).frame(maxWidth: .infinity)
                }
                .disabled(updateBusy)
                Button(action: { updates.openRepository() }) {
                    Text(L10n.t("openGitHub")).frame(maxWidth: .infinity)
                }
            }
            HStack {
                statusText
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer()
                if updates.state == .updateAvailable {
                    Button(L10n.t("updateNow")) { updates.installUpdate() }
                        .controlSize(.small)
                }
            }
        }

        Section {
            HStack {
                Button(L10n.t("resetToDefaults")) { confirmReset = true }
                Spacer()
                Button(L10n.t("quit")) { NSApp.terminate(nil) }
            }
        }
    }

    @ViewBuilder
    private var colorsTabContent: some View {
        Section {
            if store.model.colorPresets.isEmpty {
                Text(L10n.t("colorPresetsEmpty"))
                    .foregroundStyle(.secondary)
            } else {
                let activeColors = ColorConfiguration.capture(from: store.model)
                ForEach(store.model.colorPresets) { preset in
                    ColorPresetRow(
                        preset: preset,
                        isCurrent: preset.colors == activeColors,
                        onApply: { store.applyColorPreset(id: preset.id) },
                        onUpdate: { store.updateColorPreset(id: preset.id) },
                        onRename: { store.renameColorPreset(id: preset.id, to: $0) },
                        onDelete: { store.removeColorPreset(id: preset.id) }
                    )
                }
            }
        } header: {
            HStack {
                Text(L10n.t("sectionColorPresets"))
                Spacer()
                Button(L10n.t("saveColorPreset")) {
                    store.saveCurrentColorPreset()
                }
                .controlSize(.small)
            }
        }

        Section {
            hsvOffsetSliders(
                hue: store.binding(\.globalHueOffset),
                saturation: store.binding(\.globalSaturationOffset),
                value: store.binding(\.globalValueOffset),
                hueRange: FXSettings.globalHueOffsetMin...FXSettings.globalHueOffsetMax,
                componentRange: FXSettings.globalColorComponentOffsetMin...FXSettings.globalColorComponentOffsetMax,
                helpKey: "globalColorOffsetHelp"
            )
        } header: {
            HStack {
                Text(L10n.t("sectionGlobalColorOffset"))
                Spacer()
                Button(L10n.t("resetOffset")) {
                    store.resetGlobalColorOffset()
                }
                .controlSize(.small)
                .disabled(
                    store.model.globalHueOffset == 0
                        && store.model.globalSaturationOffset == 0
                        && store.model.globalValueOffset == 0
                )
            }
        }

        Section {
            if store.model.themeAssets.isEmpty {
                Text(L10n.t("themeEmpty"))
                    .foregroundStyle(.secondary)
            }
        } header: {
            HStack {
                Text(L10n.t("themeSection"))
                Spacer()
                Button(L10n.t("importSVG")) {
                    store.requestImportThemes?()
                }
                .controlSize(.small)
            }
        }

        ForEach(store.model.themeAssets) { asset in
            themeCard(asset)
        }
    }

    @ViewBuilder
    private var clickTabContent: some View {
        Section(L10n.t("sectionClickEffect")) {
            slider(L10n.t("clickSize"), value: store.clickScaleBinding(), range: FXSettings.clickScaleMin...FXSettings.clickScaleMax)
            slider(
                L10n.t("clickBrightness"),
                value: store.binding(\.clickBrightness),
                range: FXSettings.clickBrightnessMin...FXSettings.clickBrightnessMax
            )
            .help(L10n.t("clickBrightnessHelp"))
            slider(
                L10n.t("clickGlowStrength"),
                value: store.binding(\.clickBloomStrength),
                range: FXSettings.clickBloomStrengthMin...FXSettings.clickBloomStrengthMax
            )
            .help(L10n.t("clickGlowStrengthHelp"))
            switchRow(L10n.t("holdParticlesEnabled"), isOn: store.binding(\.holdParticlesEnabled))
            if store.model.holdParticlesEnabled {
                slider(
                    L10n.t("holdParticlesRate"),
                    value: store.binding(\.holdParticlesRate),
                    range: FXSettings.holdParticlesRateMin...FXSettings.holdParticlesRateMax
                )
                .help(L10n.t("holdParticlesRateHelp"))
            }
            switchRow(L10n.t("rightClickEffect"), isOn: store.binding(\.rightClickEnabled))
            if store.model.rightClickEnabled {
                buttonColorBlock(
                    actionTitle: L10n.t("rightClickColorAction"),
                    config: \.rightClickColor
                )
            }
            switchRow(L10n.t("middleClickEffect"), isOn: store.binding(\.middleClickEnabled))
            if store.model.middleClickEnabled {
                buttonColorBlock(
                    actionTitle: L10n.t("middleClickColorAction"),
                    config: \.middleClickColor
                )
            }
        }

        Section(L10n.t("clickDiskSection")) {
            slider(L10n.t("clickDiskOpacity"), value: store.binding(\.clickDiskOpacity), range: 0...1.0)
            slider(
                L10n.t("partDuration"),
                value: store.binding(\.diskLifetimeMs),
                range: FXSettings.diskLifetimeMin...FXSettings.diskLifetimeMax,
                decimals: 0
            )
            colorModeControls(
                modeTitleKey: "diskColor",
                startTitleKey: "diskColor",
                endTitleKey: "diskColorEnd",
                mode: \.diskColorMode,
                start: \.diskColor,
                end: \.diskColorEnd,
                palette: \.diskPalette,
                hueSaturation: \.diskHueSaturation,
                hueValue: \.diskHueValue
            )
        }

        Section(L10n.t("clickRingSection")) {
            slider(L10n.t("clickRingOpacity"), value: store.binding(\.clickRingOpacity), range: 0...1.0)
            slider(
                L10n.t("clickRingIntensity"),
                value: store.binding(\.clickRingIntensity),
                range: FXSettings.ringIntensityMin...FXSettings.ringIntensityMax
            )
            .help(L10n.t("ringIntensityHelp"))
            slider(
                L10n.t("partDuration"),
                value: store.binding(\.ringLifetimeMs),
                range: FXSettings.ringLifetimeMin...FXSettings.ringLifetimeMax,
                decimals: 0
            )
            colorModeControls(
                modeTitleKey: "ringColor",
                startTitleKey: "ringColor",
                endTitleKey: "ringColorEnd",
                mode: \.ringColorMode,
                start: \.ringColor,
                end: \.ringColorEnd,
                palette: \.ringPalette,
                hueSaturation: \.ringHueSaturation,
                hueValue: \.ringHueValue
            )
        }
    }

    @ViewBuilder
    private var trailTabContent: some View {
        Section(L10n.t("sectionTrail")) {
            switchRow(
                L10n.t("trailOnlyWhenHolding"),
                isOn: store.trailOnlyWhenHoldingBinding(),
                help: L10n.t("trailOnlyWhenHoldingHelp")
            )
            switchRow(
                L10n.t("trailSmoothing"),
                isOn: store.binding(\.trailSmoothingEnabled),
                help: L10n.t("trailSmoothingHelp")
            )
            slider(L10n.t("trailThickness"), value: store.binding(\.trailScale), range: 0.5...5.0)
            slider(
                L10n.t("trailBrightness"),
                value: store.binding(\.trailBrightness),
                range: FXSettings.trailBrightnessMin...FXSettings.trailBrightnessMax
            )
            .help(L10n.t("trailBrightnessHelp"))
            colorModeControls(
                modeTitleKey: "trailColorMode",
                startTitleKey: "trailColor",
                endTitleKey: "trailColorEnd",
                mode: \.trailColorMode,
                start: \.trailColor,
                end: \.trailColorEnd,
                palette: \.trailPalette,
                hueSaturation: \.trailHueSaturation,
                hueValue: \.trailHueValue,
                hueStride: \.trailHueStride
            )
        }

        Section(L10n.t("sectionGlow")) {
            slider(
                L10n.t("trailGlow"),
                value: store.binding(\.trailBloomStrength),
                range: FXSettings.trailBloomStrengthMin...FXSettings.trailBloomStrengthMax
            )
            .help(L10n.t("trailGlowHelp"))
            slider(
                L10n.t("bloomDiffusion"),
                value: store.binding(\.bloomDiffusion),
                range: FXSettings.bloomDiffusionMin...FXSettings.bloomDiffusionMax,
                decimals: 1
            )
            .help(L10n.t("bloomDiffusionHelp"))
            slider(
                L10n.t("bloomStrength"),
                value: store.binding(\.bloomStrength),
                range: FXSettings.bloomStrengthMin...FXSettings.bloomStrengthMax
            )
            .help(L10n.t("bloomStrengthHelp"))
            colorModeControls(
                modeTitleKey: "glowColorSection",
                startTitleKey: "glowColor",
                endTitleKey: "glowColorEnd",
                mode: \.glowColorMode,
                start: \.glowColor,
                end: \.glowColorEnd,
                palette: \.glowPalette,
                hueSaturation: \.glowHueSaturation,
                hueValue: \.glowHueValue,
                hueStride: \.glowHueStride
            )
        }
        .help(L10n.t("glowColorHelp"))
    }

    @ViewBuilder
    private var particlesTabContent: some View {
        Section(L10n.t("sectionParticles")) {
            switchRow(
                L10n.t("shardsOnlyWhenHolding"),
                isOn: store.binding(\.shardsOnlyWhenHolding),
                help: L10n.t("shardsOnlyWhenHoldingHelp")
            )
            slider(
                L10n.t("clickParticleCount"),
                value: intSliderBinding(
                    \.clickParticleCount,
                    range: FXSettings.clickParticleCountMin...FXSettings.clickParticleCountMax
                ),
                range: Float(FXSettings.clickParticleCountMin)...Float(FXSettings.clickParticleCountMax),
                decimals: 0
            )
            slider(
                L10n.t("clickParticleCountJitter"),
                value: intSliderBinding(
                    \.clickParticleCountJitter,
                    range: 0...FXSettings.particleCountJitterMax
                ),
                range: 0...Float(FXSettings.particleCountJitterMax),
                decimals: 0
            )
            .help(L10n.t("countJitterHelp"))
            slider(L10n.t("triangleScale"), value: store.binding(\.triangleScale), range: FXSettings.triangleScaleMin...FXSettings.triangleScaleMax)
            slider(L10n.t("triangleOpacity"), value: store.binding(\.triangleOpacity), range: 0...1.0, decimals: 2)
            slider(
                L10n.t("partDuration"),
                value: store.binding(\.clickShardLifetimeMs),
                range: FXSettings.clickShardLifetimeMin...FXSettings.clickShardLifetimeMax,
                decimals: 0
            )
            slider(
                L10n.t("clickShardSpreadScale"),
                value: store.binding(\.clickShardSpreadScale),
                range: FXSettings.clickShardSpreadScaleMin...FXSettings.clickShardSpreadScaleMax
            )
            .help(L10n.t("clickShardSpreadScaleHelp"))
        }

        Section(L10n.t("sectionParticlesFlicker")) {
            flickerControls(
                toggleKey: "shardFlicker",
                toggleHelpKey: "shardFlickerHelp",
                durationKey: "shardFlickerDuration",
                durationHelpKey: "shardFlickerDurationHelp",
                frequencyKey: "shardFlickerFrequency",
                frequencyHelpKey: "shardFlickerFrequencyHelp",
                enabled: \.shardFlickerEnabled,
                duration: \.shardFlickerDuration,
                frequency: \.shardFlickerFrequency
            )
        }

        Section(L10n.t("sectionParticlesColor")) {
            colorModeControls(
                modeTitleKey: "particleColorMode",
                startTitleKey: "particleColor",
                endTitleKey: "particleColorEnd",
                mode: \.particleColorMode,
                start: \.particleColor,
                end: \.particleColorEnd,
                palette: \.particlePalette,
                hueSaturation: \.particleHueSaturation,
                hueValue: \.particleHueValue,
                solidRawValue: ParticleColorMode.single.rawValue
            )
        }
    }

    @ViewBuilder
    private var typingTabContent: some View {
        Section(L10n.t("sectionTypingEffect")) {
            switchRow(
                L10n.t("typingEffectEnabled"),
                isOn: typingEnabledBinding,
                help: L10n.t("typingEffectEnabledHelp")
            )
            if store.model.typingEffectEnabled {
                HStack(spacing: 8) {
                    Circle()
                        .fill(axTrusted ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)
                    Text(axTrusted ? L10n.t("typingPermissionGranted") : L10n.t("typingPermissionRequired"))
                        .font(.caption)
                        .foregroundStyle(axTrusted ? .secondary : .primary)
                    Spacer()
                    if !axTrusted {
                        Button(L10n.t("typingRequestPermission")) {
                            TypingMonitor.requestAccessibilityPermission()
                            if !refreshAccessibilityStatus(notifyIfGranted: true) {
                                TypingMonitor.openAccessibilitySettings()
                            }
                        }
                        .controlSize(.small)
                    }
                }
                if !axTrusted {
                    Text(L10n.t("typingPermissionStaleHint"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }

        if store.model.typingEffectEnabled {
            Section(L10n.t("sectionTypingCompat")) {
                switchRow(
                    L10n.t("typingCompatElectron"),
                    isOn: store.binding(\.typingCompatElectron),
                    help: L10n.t("typingCompatElectronHelp")
                )
                switchRow(
                    L10n.t("typingEnhancedAXEnabled"),
                    isOn: store.binding(\.typingEnhancedAXEnabled),
                    help: L10n.t("typingEnhancedAXEnabledHelp")
                )
                if store.model.typingEnhancedAXEnabled {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Text(L10n.t("typingEnhancedAXApps"))
                            Spacer()
                            Button(L10n.t("resetEnhancedAXApps")) {
                                store.resetTypingEnhancedAXApps()
                            }
                            .controlSize(.small)
                            Button(L10n.t("addEnhancedAXApp")) {
                                store.requestPickTypingEnhancedAXApps?()
                            }
                            .controlSize(.small)
                        }
                        AppListDropEditor(
                            apps: store.model.typingEnhancedAXApps,
                            emptyText: L10n.t("typingEnhancedAXAppsEmpty"),
                            dropText: L10n.t("typingEnhancedAXAppsDrop"),
                            removeLabel: L10n.t("removeDisabledApp"),
                            onRemove: { store.removeTypingEnhancedAXApp(id: $0) },
                            onDropURLs: { store.addTypingEnhancedAXApps(from: $0) }
                        )
                    }
                    .padding(.vertical, 4)
                }
            }

            Section(L10n.t("sectionTypingAppearance")) {
                Picker(L10n.t("typingPopMode"), selection: store.binding(\.typingPopMode)) {
                    Text(L10n.t("typingPopModeBurst")).tag(TypingPopMode.burst.rawValue)
                    Text(L10n.t("typingPopModeSingle")).tag(TypingPopMode.single.rawValue)
                }
                switchRow(L10n.t("typingParticlesEnabled"), isOn: store.binding(\.typingParticlesEnabled))
                if store.model.typingParticlesEnabled {
                    slider(
                        L10n.t("typingParticleCount"),
                        value: intSliderBinding(
                            \.typingParticleCount,
                            range: FXSettings.typingParticleCountMin...FXSettings.typingParticleCountMax
                        ),
                        range: Float(FXSettings.typingParticleCountMin)...Float(FXSettings.typingParticleCountMax),
                        decimals: 0
                    )
                    slider(
                        L10n.t("typingParticleCountJitter"),
                        value: intSliderBinding(
                            \.typingParticleCountJitter,
                            range: 0...FXSettings.particleCountJitterMax
                        ),
                        range: 0...Float(FXSettings.particleCountJitterMax),
                        decimals: 0
                    )
                    .help(L10n.t("countJitterHelp"))
                }
                Picker(L10n.t("typingFont"), selection: store.binding(\.typingFontName)) {
                    Text(L10n.t("typingFontSystem")).tag(TypingFontPreset.system.rawValue)
                    Text(L10n.t("typingFontMonospaced")).tag(TypingFontPreset.monospaced.rawValue)
                    Text(L10n.t("typingFontRounded")).tag(TypingFontPreset.rounded.rawValue)
                    Text(L10n.t("typingFontSerif")).tag(TypingFontPreset.serif.rawValue)
                    Divider()
                    ForEach(TypingFontPreset.availableFontFamilies, id: \.self) { family in
                        Text(family).tag(family)
                    }
                }
                Picker(L10n.t("typingFontStyle"), selection: store.binding(\.typingFontStyle)) {
                    Text(L10n.t("typingFontStyleRegular")).tag(TypingFontStyle.regular.rawValue)
                    Text(L10n.t("typingFontStyleBold")).tag(TypingFontStyle.bold.rawValue)
                    Text(L10n.t("typingFontStyleItalic")).tag(TypingFontStyle.italic.rawValue)
                    Text(L10n.t("typingFontStyleBoldItalic")).tag(TypingFontStyle.boldItalic.rawValue)
                }
                switchRow(
                    L10n.t("typingAutoFontSize"),
                    isOn: store.binding(\.typingAutoFontSizeEnabled),
                    help: L10n.t("typingAutoFontSizeHelp")
                )
                if store.model.typingAutoFontSizeEnabled {
                    slider(
                        L10n.t("typingAutoFontSizeScale"),
                        value: store.binding(\.typingAutoFontSizeScale),
                        range: FXSettings.typingAutoFontSizeScaleMin...FXSettings.typingAutoFontSizeScaleMax
                    )
                    .help(L10n.t("typingAutoFontSizeScaleHelp"))
                } else {
                    slider(
                        L10n.t("typingFontSize"),
                        value: store.binding(\.typingFontSize),
                        range: FXSettings.typingFontSizeMin...FXSettings.typingFontSizeMax,
                        decimals: 0
                    )
                }
                slider(
                    L10n.t("typingOpacity"),
                    value: store.binding(\.typingOpacity),
                    range: 0...1.0
                )
                slider(
                    L10n.t("typingDuration"),
                    value: store.binding(\.typingLifetimeMs),
                    range: FXSettings.typingLifetimeMin...FXSettings.typingLifetimeMax,
                    decimals: 0
                )
                if store.model.typingPopMode == TypingPopMode.burst.rawValue {
                    slider(
                        L10n.t("typingBurstCount"),
                        value: intSliderBinding(
                            \.typingBurstCount,
                            range: FXSettings.typingBurstCountMin...FXSettings.typingBurstCountMax
                        ),
                        range: Float(FXSettings.typingBurstCountMin)...Float(FXSettings.typingBurstCountMax),
                        decimals: 0
                    )
                    slider(
                        L10n.t("typingBurstCountJitter"),
                        value: intSliderBinding(
                            \.typingBurstCountJitter,
                            range: 0...FXSettings.typingBurstCountJitterMax
                        ),
                        range: 0...Float(FXSettings.typingBurstCountJitterMax),
                        decimals: 0
                    )
                    .help(L10n.t("countJitterHelp"))
                    slider(
                        L10n.t("typingSpreadScale"),
                        value: store.binding(\.typingSpreadScale),
                        range: FXSettings.clickShardSpreadScaleMin...FXSettings.clickShardSpreadScaleMax
                    )
                } else {
                    slider(
                        L10n.t("typingPopDistance"),
                        value: store.binding(\.typingPopDistance),
                        range: FXSettings.typingPopDistanceMin...FXSettings.typingPopDistanceMax,
                        decimals: 0
                    )
                }
                slider(
                    L10n.t("typingCaretOffsetY"),
                    value: store.binding(\.typingCaretOffsetY),
                    range: FXSettings.typingCaretOffsetYMin...FXSettings.typingCaretOffsetYMax
                )
                .help(L10n.t("typingCaretOffsetYHelp"))
                flickerControls(
                    toggleKey: "typingFlicker",
                    durationKey: "typingFlickerDuration",
                    frequencyKey: "typingFlickerFrequency",
                    enabled: \.typingFlickerEnabled,
                    duration: \.typingFlickerDuration,
                    frequency: \.typingFlickerFrequency
                )
                colorModeControls(
                    modeTitleKey: "typingColorMode",
                    startTitleKey: "typingColor",
                    endTitleKey: "typingColorEnd",
                    mode: \.typingColorMode,
                    start: \.typingColor,
                    end: \.typingColorEnd,
                    palette: \.typingPalette,
                    hueSaturation: \.typingHueSaturation,
                    hueValue: \.typingHueValue
                )
            }

            Section(L10n.t("sectionTypingExtras")) {
                switchRow(L10n.t("typingDiskEnabled"), isOn: store.binding(\.typingDiskEnabled))
                if store.model.typingDiskEnabled {
                    slider(
                        L10n.t("typingDiskScale"),
                        value: store.binding(\.typingDiskScale),
                        range: FXSettings.clickScaleMin...FXSettings.clickScaleMax
                    )
                    slider(
                        L10n.t("typingDiskOpacity"),
                        value: store.binding(\.typingDiskOpacity),
                        range: 0...1.0
                    )
                    slider(
                        L10n.t("typingDiskDuration"),
                        value: store.binding(\.typingDiskLifetimeMs),
                        range: FXSettings.diskLifetimeMin...FXSettings.diskLifetimeMax,
                        decimals: 0
                    )
                    colorModeControls(
                        modeTitleKey: "typingDiskColorMode",
                        startTitleKey: "typingDiskColor",
                        endTitleKey: "typingDiskColorEnd",
                        mode: \.typingDiskColorMode,
                        start: \.typingDiskColor,
                        end: \.typingDiskColorEnd,
                        palette: \.typingDiskPalette,
                        hueSaturation: \.typingDiskHueSaturation,
                        hueValue: \.typingDiskHueValue
                    )
                }
                switchRow(L10n.t("typingRingEnabled"), isOn: store.binding(\.typingRingEnabled))
                if store.model.typingRingEnabled {
                    slider(
                        L10n.t("typingRingScale"),
                        value: store.binding(\.typingRingScale),
                        range: FXSettings.clickScaleMin...FXSettings.clickScaleMax
                    )
                    slider(
                        L10n.t("typingRingOpacity"),
                        value: store.binding(\.typingRingOpacity),
                        range: 0...1.0
                    )
                    slider(
                        L10n.t("typingRingIntensity"),
                        value: store.binding(\.typingRingIntensity),
                        range: FXSettings.ringIntensityMin...FXSettings.ringIntensityMax
                    )
                    .help(L10n.t("ringIntensityHelp"))
                    slider(
                        L10n.t("typingRingDuration"),
                        value: store.binding(\.typingRingLifetimeMs),
                        range: FXSettings.ringLifetimeMin...FXSettings.ringLifetimeMax,
                        decimals: 0
                    )
                    colorModeControls(
                        modeTitleKey: "typingRingColorMode",
                        startTitleKey: "typingRingColor",
                        endTitleKey: "typingRingColorEnd",
                        mode: \.typingRingColorMode,
                        start: \.typingRingColor,
                        end: \.typingRingColorEnd,
                        palette: \.typingRingPalette,
                        hueSaturation: \.typingRingHueSaturation,
                        hueValue: \.typingRingHueValue
                    )
                }
            }

            Section(L10n.t("sectionTypingBackoff")) {
                switchRow(
                    L10n.t("typingFastBackoffEnabled"),
                    isOn: store.binding(\.typingFastBackoffEnabled),
                    help: L10n.t("typingFastBackoffEnabledHelp")
                )
                if store.model.typingFastBackoffEnabled {
                    slider(
                        L10n.t("typingFastBackoffSpeed"),
                        value: store.binding(\.typingFastBackoffSpeed),
                        range: FXSettings.typingFastBackoffSpeedMin...FXSettings.typingFastBackoffSpeedMax,
                        decimals: 1
                    )
                    .help(L10n.t("typingFastBackoffSpeedHelp"))
                    slider(
                        L10n.t("typingBackoffGlyphCountBias"),
                        value: store.binding(\.typingBackoffGlyphCountBias),
                        range: 0...1.0
                    )
                    .help(L10n.t("typingBackoffCountBiasHelp"))
                    slider(
                        L10n.t("typingBackoffParticleCountBias"),
                        value: store.binding(\.typingBackoffParticleCountBias),
                        range: 0...1.0
                    )
                    .help(L10n.t("typingBackoffCountBiasHelp"))
                    slider(
                        L10n.t("typingBackoffGlyphOpacityDrop"),
                        value: store.binding(\.typingBackoffGlyphOpacityDrop),
                        range: 0...1.0
                    )
                    .help(L10n.t("typingBackoffOpacityDropHelp"))
                    slider(
                        L10n.t("typingBackoffParticleOpacityDrop"),
                        value: store.binding(\.typingBackoffParticleOpacityDrop),
                        range: 0...1.0
                    )
                    .help(L10n.t("typingBackoffOpacityDropHelp"))
                    slider(
                        L10n.t("typingBackoffDiskOpacityDrop"),
                        value: store.binding(\.typingBackoffDiskOpacityDrop),
                        range: 0...1.0
                    )
                    .help(L10n.t("typingBackoffOpacityDropHelp"))
                    slider(
                        L10n.t("typingBackoffRingOpacityDrop"),
                        value: store.binding(\.typingBackoffRingOpacityDrop),
                        range: 0...1.0
                    )
                    .help(L10n.t("typingBackoffOpacityDropHelp"))
                }
            }
        }
    }

    private func intSliderBinding(
        _ keyPath: WritableKeyPath<FXSettings, Int>,
        range: ClosedRange<Int>
    ) -> Binding<Float> {
        Binding(
            get: { Float(store.model[keyPath: keyPath]) },
            set: { newValue in
                let rounded = Int(newValue.rounded())
                store.binding(keyPath).wrappedValue = min(max(rounded, range.lowerBound), range.upperBound)
            }
        )
    }

    private var typingEnabledBinding: Binding<Bool> {
        Binding(
            get: { store.model.typingEffectEnabled },
            set: { newValue in
                let wasOff = !store.model.typingEffectEnabled
                store.binding(\.typingEffectEnabled).wrappedValue = newValue
                axTrusted = TypingMonitor.isAccessibilityTrusted()
                if wasOff && newValue && !axTrusted {
                    TypingMonitor.requestAccessibilityPermission()
                    axTrusted = TypingMonitor.isAccessibilityTrusted()
                }
            }
        )
    }

    private var updateBusy: Bool {
        switch updates.state {
        case .checking, .downloading, .installing:
            return true
        default:
            return false
        }
    }

    @ViewBuilder
    private var statusText: some View {
        switch updates.state {
        case .idle:
            // Always show the running version when there's nothing to report.
            Text("v\(AppInfo.version)")
        case .checking:
            Text(L10n.t("checkingUpdates"))
        case .upToDate:
            Text(L10n.upToDateLabel(currentVersion: AppInfo.version))
        case .updateAvailable:
            Text("\(L10n.t("updateAvailable")) v\(updates.latestVersion ?? "")")
        case .downloading:
            Text("\(L10n.t("downloadingUpdate")) \(Int(updates.downloadProgress * 100))%")
        case .installing:
            Text(L10n.t("installingUpdate"))
        case .failed(let message):
            Text(message)
        }
    }

    @ViewBuilder
    private func switchRow(_ title: String, isOn: Binding<Bool>, help: String? = nil) -> some View {
        let row = HStack {
            Text(title)
            Spacer()
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.mini)
        }
        if let help {
            row.help(help)
        } else {
            row
        }
    }

    @ViewBuilder
    private func checkboxRow(_ title: String, isOn: Binding<Bool>, help: String? = nil) -> some View {
        let row = HStack {
            Toggle(title, isOn: isOn)
                .toggleStyle(.checkbox)
            Spacer()
        }
        if let help {
            row.help(help)
        } else {
            row
        }
    }

    private func themeCard(_ asset: ThemeAsset) -> some View {
        Section {
            slider(
                L10n.t("themeProbability"),
                value: store.themeBinding(asset.id, \.probability),
                range: ThemeAsset.probabilityMin...ThemeAsset.probabilityMax,
                decimals: 0
            )
            slider(
                L10n.t("themeSize"),
                value: store.themeBinding(asset.id, \.sizePercent),
                range: ThemeAsset.sizePercentMin...ThemeAsset.sizePercentMax,
                decimals: 0
            )
            slider(
                L10n.t("themeRotation"),
                value: store.themeBinding(asset.id, \.rotationDegrees),
                range: ThemeAsset.rotationMin...ThemeAsset.rotationMax,
                decimals: 0
            )
        } header: {
            HStack(spacing: 10) {
                Text(asset.displayName)
                    .lineLimit(1)
                Spacer()
                Toggle(isOn: store.themeBinding(asset.id, \.enabled)) {
                    EmptyView()
                }
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                Button(L10n.t("removeTheme")) {
                    store.removeThemeAsset(id: asset.id)
                }
                .controlSize(.small)
            }
        }
    }

    private func slider(
        _ title: String,
        value: Binding<Float>,
        range: ClosedRange<Float>,
        decimals: Int = 2
    ) -> some View {
        SliderWithNumber(title: title, value: value, range: range, decimals: decimals)
    }

    @discardableResult
    private func refreshAccessibilityStatus(notifyIfGranted: Bool) -> Bool {
        let trusted = TypingMonitor.isAccessibilityTrusted()
        let becameTrusted = trusted && !axTrusted
        axTrusted = trusted
        if notifyIfGranted && becameTrusted {
            store.onTypingPermissionGranted?()
        }
        return trusted
    }

    @ViewBuilder
    private func buttonColorBlock(
        actionTitle: String,
        config: WritableKeyPath<FXSettings, ClickButtonColorConfig>
    ) -> some View {
        let cfg = store.model[keyPath: config]
        Picker(actionTitle, selection: store.binding(config.appending(path: \.action))) {
            Text(L10n.t("clickButtonSameAsLeft")).tag(ClickButtonAction.sameAsLeft.rawValue)
            Text(L10n.t("clickButtonChangeColor")).tag(ClickButtonAction.customColor.rawValue)
        }
        if cfg.isCustomColor {
            colorModeControls(
                modeTitleKey: "clickColorMode",
                startTitleKey: "clickColor",
                endTitleKey: "clickColorEnd",
                mode: config.appending(path: \.colorMode),
                start: config.appending(path: \.color),
                end: config.appending(path: \.colorEnd),
                palette: config.appending(path: \.palette),
                hueSaturation: config.appending(path: \.hueSaturation),
                hueValue: config.appending(path: \.hueValue),
                includeOffset: true
            )
            if cfg.resolvedMode == .offset {
                hsvOffsetSliders(
                    hue: store.binding(config.appending(path: \.hueOffset)),
                    saturation: store.binding(config.appending(path: \.saturationOffset)),
                    value: store.binding(config.appending(path: \.valueOffset)),
                    hueRange: ClickButtonColorConfig.hueOffsetMin...ClickButtonColorConfig.hueOffsetMax,
                    componentRange: ClickButtonColorConfig.componentOffsetMin...ClickButtonColorConfig.componentOffsetMax,
                    helpKey: "colorOffsetHelp"
                )
                switchRow(
                    L10n.t("offsetApplyToParticles"),
                    isOn: store.binding(config.appending(path: \.offsetApplyToParticles)),
                    help: L10n.t("offsetApplyHelp")
                )
                switchRow(
                    L10n.t("offsetApplyToTrail"),
                    isOn: store.binding(config.appending(path: \.offsetApplyToTrail)),
                    help: L10n.t("offsetApplyHelp")
                )
            }
        }
    }

    @ViewBuilder
    private func hsvOffsetSliders(
        hue: Binding<Float>,
        saturation: Binding<Float>,
        value: Binding<Float>,
        hueRange: ClosedRange<Float>,
        componentRange: ClosedRange<Float>,
        helpKey: String
    ) -> some View {
        slider(L10n.t("hueOffset"), value: hue, range: hueRange, decimals: 0)
            .help(L10n.t(helpKey))
        slider(L10n.t("saturationOffset"), value: saturation, range: componentRange)
            .help(L10n.t(helpKey))
        slider(L10n.t("valueOffset"), value: value, range: componentRange)
            .help(L10n.t(helpKey))
    }

    @ViewBuilder
    private func flickerControls(
        toggleKey: String,
        toggleHelpKey: String? = nil,
        durationKey: String,
        durationHelpKey: String? = nil,
        frequencyKey: String,
        frequencyHelpKey: String? = nil,
        enabled: WritableKeyPath<FXSettings, Bool>,
        duration: WritableKeyPath<FXSettings, Float>,
        frequency: WritableKeyPath<FXSettings, Float>
    ) -> some View {
        switchRow(L10n.t(toggleKey), isOn: store.binding(enabled), help: toggleHelpKey.map { L10n.t($0) })
        if store.model[keyPath: enabled] {
            let durSlider = slider(
                L10n.t(durationKey),
                value: store.binding(duration),
                range: EffectColoring.flickerDurationMin...EffectColoring.flickerDurationMax
            )
            if let durationHelpKey { durSlider.help(L10n.t(durationHelpKey)) } else { durSlider }

            let freqSlider = slider(
                L10n.t(frequencyKey),
                value: store.binding(frequency),
                range: EffectColoring.flickerFrequencyMin...EffectColoring.flickerFrequencyMax,
                decimals: 0
            )
            if let frequencyHelpKey { freqSlider.help(L10n.t(frequencyHelpKey)) } else { freqSlider }
        }
    }

    @ViewBuilder
    private func colorModeControls(
        modeTitleKey: String,
        startTitleKey: String,
        endTitleKey: String,
        mode: WritableKeyPath<FXSettings, String>,
        start: WritableKeyPath<FXSettings, String>,
        end: WritableKeyPath<FXSettings, String>,
        palette: WritableKeyPath<FXSettings, [WeightedColor]>,
        hueSaturation: WritableKeyPath<FXSettings, Float>,
        hueValue: WritableKeyPath<FXSettings, Float>,
        hueStride: WritableKeyPath<FXSettings, Float>? = nil,
        solidRawValue: String = TrailColorMode.solid.rawValue,
        includeOffset: Bool = false
    ) -> some View {
        let activeMode = store.model[keyPath: mode]
        Picker(L10n.t(modeTitleKey), selection: store.binding(mode)) {
            Text(L10n.t("colorModeOriginal")).tag(TrailColorMode.original.rawValue)
            Text(L10n.t("colorModeSolid")).tag(solidRawValue)
            Text(L10n.t("colorModeGradient")).tag(TrailColorMode.gradient.rawValue)
            Text(L10n.t("colorModeRandom")).tag(TrailColorMode.random.rawValue)
            Text(L10n.t("colorModeRandomHue")).tag(TrailColorMode.randomHue.rawValue)
            if includeOffset {
                Text(L10n.t("colorModeOffset")).tag(ClickOverrideColorMode.offset.rawValue)
            }
        }
        if activeMode == solidRawValue || activeMode == TrailColorMode.gradient.rawValue {
            HexColorRow(title: L10n.t(startTitleKey), hex: store.hexStringBinding(start))
        }
        if activeMode == TrailColorMode.gradient.rawValue {
            HexColorRow(title: L10n.t(endTitleKey), hex: store.hexStringBinding(end))
        }
        if EffectColoring.isRandomMode(activeMode) {
            randomPaletteEditor(palette: palette, defaultHex: store.model[keyPath: start])
        }
        if EffectColoring.isRandomHueMode(activeMode) {
            slider(L10n.t("hueSaturation"), value: store.binding(hueSaturation), range: 0...1)
            slider(L10n.t("hueValue"), value: store.binding(hueValue), range: 0...1)
            if let hueStride {
                slider(
                    L10n.t("hueStride"),
                    value: store.binding(hueStride),
                    range: Float(EffectColoring.hueStrideMin)...Float(EffectColoring.hueStrideMax),
                    decimals: 0
                )
                .help(L10n.t("hueStrideHelp"))
            }
        }
    }

    @ViewBuilder
    private func randomPaletteEditor(
        palette: WritableKeyPath<FXSettings, [WeightedColor]>,
        defaultHex: String
    ) -> some View {
        if store.model[keyPath: palette].isEmpty {
            Text(L10n.t("colorRandomEmpty"))
                .font(.caption)
                .foregroundColor(.secondary)
        } else {
            ForEach(store.model[keyPath: palette]) { entry in
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        HexColorRow(
                            title: L10n.t("colorEntry"),
                            hex: store.paletteHexBinding(palette, id: entry.id)
                        )
                        Button(L10n.t("removePaletteColor")) {
                            store.removePaletteColor(palette, id: entry.id)
                        }
                        .controlSize(.mini)
                    }
                    slider(
                        L10n.t("themeProbability"),
                        value: store.paletteProbabilityBinding(palette, id: entry.id),
                        range: WeightedColor.probabilityMin...WeightedColor.probabilityMax,
                        decimals: 0
                    )
                }
            }
        }
        Button(L10n.t("addPaletteColor")) {
            store.addPaletteColor(palette, defaultHex: defaultHex)
        }
        .controlSize(.small)
    }
}

private struct AppListDropEditor: View {
    let apps: [DisabledApp]
    let emptyText: String
    let dropText: String
    let removeLabel: String
    let onRemove: (String) -> Void
    let onDropURLs: ([URL]) -> Void

    @State private var dropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if apps.isEmpty {
                Text(emptyText)
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                ForEach(apps) { app in
                    HStack(spacing: 8) {
                        Image(nsImage: Self.appIcon(for: app))
                            .resizable()
                            .frame(width: 16, height: 16)
                        Text(app.displayName)
                            .lineLimit(1)
                        if !app.bundleIdentifier.isEmpty {
                            Text(app.bundleIdentifier)
                                .font(.caption2)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        Button(removeLabel) {
                            onRemove(app.id)
                        }
                        .controlSize(.mini)
                    }
                }
            }
            Text(dropText)
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(dropTargeted ? Color.accentColor : Color.secondary.opacity(0.35), lineWidth: dropTargeted ? 2 : 1)
        )
        .onDrop(of: [.fileURL, .application], isTargeted: $dropTargeted, perform: ingestDrop)
    }

    private static func appIcon(for app: DisabledApp) -> NSImage {
        let resolvedURL: URL? = {
            if !app.bundleIdentifier.isEmpty,
               let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleIdentifier) {
                return url
            }
            if !app.path.isEmpty, FileManager.default.fileExists(atPath: app.path) {
                return URL(fileURLWithPath: app.path)
            }
            return nil
        }()
        if let resolvedURL {
            return NSWorkspace.shared.icon(forFile: resolvedURL.path)
        }
        return NSImage(systemSymbolName: "app", accessibilityDescription: nil) ?? NSImage()
    }

    private func ingestDrop(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers {
            if provider.canLoadObject(ofClass: URL.self) {
                accepted = true
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async {
                        onDropURLs([url])
                    }
                }
                continue
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                accepted = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    guard let url = DisabledAppResolver.url(fromDropItem: item) else { return }
                    DispatchQueue.main.async {
                        onDropURLs([url])
                    }
                }
            }
        }
        return accepted
    }
}

enum SliderRowLayout {
    static let titleWidth: CGFloat = 128
    static let fieldWidth: CGFloat = 64
}

private struct CommitTextField: View {
    let prompt: String
    let displayValue: String
    let commit: (String) -> String

    @State private var draft = ""
    @FocusState private var focused: Bool

    init(prompt: String = "", displayValue: String, commit: @escaping (String) -> String) {
        self.prompt = prompt
        self.displayValue = displayValue
        self.commit = commit
    }

    var body: some View {
        TextField("", text: $draft, prompt: prompt.isEmpty ? nil : Text(prompt))
            .labelsHidden()
            .focused($focused)
            .onSubmit { draft = commit(draft) }
            .onChange(of: focused) { _, on in
                if !on { draft = commit(draft) }
            }
            .onAppear { draft = displayValue }
            .onChange(of: displayValue) { _, newValue in
                if !focused { draft = newValue }
            }
    }
}

/// Title, slider, and a system `TextField` on one row.
private struct SliderWithNumber: View {
    let title: String
    @Binding var value: Float
    let range: ClosedRange<Float>
    var decimals: Int = 2

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(width: SliderRowLayout.titleWidth, alignment: .leading)
            Slider(value: $value, in: range)
                .controlSize(.small)
                .labelsHidden()
            CommitTextField(displayValue: Self.format(value, decimals: decimals)) { draft in
                let raw = draft
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: ",", with: ".")
                if let parsed = Float(raw) {
                    value = min(max(parsed, range.lowerBound), range.upperBound)
                }
                return Self.format(value, decimals: decimals)
            }
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .frame(width: SliderRowLayout.fieldWidth)
        }
        .listRowInsets(EdgeInsets(top: 6, leading: 20, bottom: 6, trailing: 20))
    }

    private static func format(_ v: Float, decimals: Int) -> String {
        let clean = abs(v) < 0.0005 ? 0 : v
        return String(format: "%.\(decimals)f", clean)
    }
}

/// Accessory apps do not surface SwiftUI `ColorPicker`'s panel. `NSColorWell`
/// plus a brief `.regular` activation policy opens the system color panel.
private struct HexColorRow: View {
    let title: String
    @Binding var hex: String

    var body: some View {
        let formatted = ColorHex.normalize(hex) ?? hex
        HStack(spacing: 8) {
            Text(title)
                .lineLimit(1)
            Spacer()
            ColorWellView(hex: $hex)
                .frame(width: 44, height: 24)
            CommitTextField(prompt: "#RRGGBB", displayValue: formatted) { draft in
                guard let normalized = ColorHex.normalize(draft) else { return formatted }
                hex = normalized
                return normalized
            }
            .multilineTextAlignment(.trailing)
            .font(.system(.body, design: .monospaced))
            .frame(width: 82)
        }
        .listRowInsets(EdgeInsets(top: 6, leading: 20, bottom: 6, trailing: 20))
    }
}

private struct ColorPresetRow: View {
    let preset: ColorPreset
    let isCurrent: Bool
    let onApply: () -> Void
    let onUpdate: () -> Void
    let onRename: (String) -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isCurrent ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isCurrent ? Color.accentColor : Color.secondary.opacity(0.45))
                .imageScale(.small)
            CommitTextField(prompt: L10n.t("colorPresetNamePrompt"), displayValue: preset.name) { draft in
                let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return preset.name }
                onRename(trimmed)
                return trimmed
            }
            .textFieldStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(L10n.t("applyColorPreset"), action: onApply)
                .controlSize(.small)
            Button(L10n.t("updateColorPreset"), action: onUpdate)
                .controlSize(.small)
            Button(L10n.t("removePaletteColor"), action: onDelete)
                .controlSize(.small)
        }
    }
}

private struct ColorWellView: NSViewRepresentable {
    @Binding var hex: String

    func makeCoordinator() -> Coordinator {
        Coordinator(hex: $hex)
    }

    func makeNSView(context: Context) -> ActivatingColorWell {
        let well = ActivatingColorWell()
        well.isBordered = true
        well.color = ColorHex.nsColor(hex)
        well.target = context.coordinator
        well.action = #selector(Coordinator.changed(_:))
        return well
    }

    func updateNSView(_ nsView: ActivatingColorWell, context: Context) {
        context.coordinator.hex = $hex
        guard !nsView.isActive else { return }
        let next = ColorHex.nsColor(hex)
        if ColorHex.string(fromNS: nsView.color) != ColorHex.string(fromNS: next) {
            nsView.color = next
        }
    }

    final class Coordinator: NSObject {
        var hex: Binding<String>
        init(hex: Binding<String>) { self.hex = hex }

        @objc func changed(_ sender: NSColorWell) {
            hex.wrappedValue = ColorHex.string(fromNS: sender.color)
        }
    }
}

private final class ActivatingColorWell: NSColorWell {
    private var didPromotePolicy = false

    override func activate(_ exclusive: Bool) {
        if NSApp.activationPolicy() == .accessory {
            NSApp.setActivationPolicy(.regular)
            didPromotePolicy = true
        }
        NSApp.activate(ignoringOtherApps: true)
        super.activate(exclusive)
        let panel = NSColorPanel.shared
        panel.showsAlpha = false
        panel.orderFront(nil)
    }

    override func deactivate() {
        super.deactivate()
        restoreAccessoryPolicy()
    }

    private func restoreAccessoryPolicy() {
        guard didPromotePolicy else { return }
        didPromotePolicy = false
        NSApp.setActivationPolicy(.accessory)
    }
}

enum SettingsPanelEditAction: Equatable {
    case selectAll
    case copy
    case cut
    case paste
    case undo
    case redo

    var selector: Selector {
        switch self {
        case .selectAll: return #selector(NSText.selectAll(_:))
        case .copy: return #selector(NSText.copy(_:))
        case .cut: return #selector(NSText.cut(_:))
        case .paste: return #selector(NSText.paste(_:))
        case .undo: return Selector(("undo:"))
        case .redo: return Selector(("redo:"))
        }
    }
}

/// ⌘W closes the settings panel, and standard Edit shortcuts work inside
/// numeric/hex text fields even though accessory apps lack a visible menu bar.
enum SettingsPanelHotkey {
    static func isCloseCommand(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        guard event.charactersIgnoringModifiers?.lowercased() == "w" else { return false }
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        return mods == .command
    }

    static func editAction(for event: NSEvent) -> SettingsPanelEditAction? {
        guard event.type == .keyDown else { return nil }
        guard let key = event.charactersIgnoringModifiers?.lowercased() else { return nil }
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if mods == .command {
            switch key {
            case "a": return .selectAll
            case "c": return .copy
            case "x": return .cut
            case "v": return .paste
            case "z": return .undo
            default: return nil
            }
        }
        if mods == [.command, .shift], key == "z" {
            return .redo
        }
        return nil
    }
}

/// Non-activating panel that still becomes key on a click in empty chrome,
/// not only when a control is hit. `becomesKeyOnlyIfNeeded` is what made
/// the settings window ignore clicks in the title-bar gap and card padding.
private final class SettingsKeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func dispatchEditAction(_ action: SettingsPanelEditAction) -> Bool {
        guard let text = firstResponder as? NSText else { return false }
        if tryToPerform(action.selector, with: nil) {
            return true
        }
        if let textView = text as? NSTextView, let undoManager = textView.undoManager {
            switch action {
            case .undo:
                if undoManager.canUndo { undoManager.undo() }
                return true
            case .redo:
                if undoManager.canRedo { undoManager.redo() }
                return true
            default:
                break
            }
        }
        return NSApp.sendAction(action.selector, to: text, from: self)
    }

    func handleHotkey(_ event: NSEvent) -> Bool {
        if SettingsPanelHotkey.isCloseCommand(event) {
            performClose(nil)
            return true
        }
        if let action = SettingsPanelHotkey.editAction(for: event), dispatchEditAction(action) {
            return true
        }
        return false
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        handleHotkey(event) || super.performKeyEquivalent(with: event)
    }
}

/// Any mouse-down on the SwiftUI tree makes the panel key. Empty Form
/// padding otherwise never asks for key status.
private final class KeyHostingView<Content: View>: NSHostingView<Content> {
    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        super.mouseDown(with: event)
    }
}

/// Hosts the SwiftUI panel in a standard full-size-content titled NSPanel using
/// SwiftUI's native `NavigationSplitView` so macOS 26/27 renders Liquid Glass
/// chrome without manual titlebar or glass wrappers. The panel stays at normal
/// window level and is non-activating so the global mouse monitor stays live.
final class SettingsPanelController: NSObject {
    private static let defaultPanelWidth: CGFloat = 700
    private static let defaultPanelHeight: CGFloat = 560

    private let store: SettingsStore
    private let updates: UpdateManager
    private var panel: NSPanel?
    private var closeKeyMonitor: Any?

    init(store: SettingsStore, updateManager: UpdateManager) {
        self.store = store
        self.updates = updateManager
        super.init()
        store.requestImportThemes = { [weak self] in
            self?.importThemeFiles()
        }
        store.requestPickDisabledApps = { [weak self] in
            self?.pickDisabledApps()
        }
        store.requestPickTypingEnhancedAXApps = { [weak self] in
            self?.pickTypingEnhancedAXApps()
        }
    }

    deinit {
        if let closeKeyMonitor {
            NSEvent.removeMonitor(closeKeyMonitor)
        }
    }

    private func ensurePanel() -> NSPanel {
        if let panel {
            return panel
        }
        let hosting = KeyHostingView(rootView: SettingsPanelView(store: store, updates: updates))
        hosting.sizingOptions = []
        let size = NSSize(width: Self.defaultPanelWidth, height: Self.defaultPanelHeight)
        let contentRect = NSRect(x: 0, y: 0, width: size.width, height: size.height)
        hosting.frame = contentRect
        hosting.autoresizingMask = [.width, .height]

        let panel = SettingsKeyPanel(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        let toolbar = NSToolbar(identifier: "BaClickEXSettingsToolbar")
        panel.toolbar = toolbar
        panel.toolbarStyle = .unifiedCompact
        panel.titleVisibility = .visible
        panel.titlebarSeparatorStyle = .none
        panel.title = L10n.t("panelTitle")
        panel.isMovableByWindowBackground = false
        panel.hasShadow = true
        panel.isFloatingPanel = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.hidesOnDeactivate = false
        panel.level = .normal
        panel.collectionBehavior = [.moveToActiveSpace]
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 620, height: 460)
        panel.contentView = hosting
        self.panel = panel

        // Local monitor: a non-activating accessory panel does not always
        // see ⌘W or Edit shortcuts through performKeyEquivalent. Only consume
        // them while this panel is the key window, so overlays never intercept.
        closeKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak panel] event in
            guard let panel, panel.isKeyWindow else {
                return event
            }
            return panel.handleHotkey(event) ? nil : event
        }
        return panel
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    func show() {
        let panel = ensurePanel()
        // Place just below the menu bar, near the top-right (where the status
        // item lives), clamped onto the active screen.
        let screen = panel.screen ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            let size = panel.frame.size
            panel.setFrameTopLeftPoint(NSPoint(
                x: max(frame.minX + 8, frame.maxX - size.width - 8),
                y: frame.maxY - 8
            ))
        }
        if panel.isMiniaturized {
            panel.deminiaturize(nil)
        }
        // orderFrontRegardless (instead of makeKeyAndOrderFront) also brings
        // the panel forward when the app is in the background, e.g. when a
        // second launch asks it to show the panel. The panel is non-activating,
        // so this does not steal focus from the app the user is working in.
        panel.orderFrontRegardless()
        panel.makeKey()
        // Auto update check on open (throttled + silent inside UpdateManager).
        if store.model.autoUpdateCheck {
            updates.autoCheckIfDue()
        }
    }

    func close() {
        panel?.orderOut(nil)
    }

    private func pickDisabledApps() {
        presentOpenPanel(allowedTypes: [.application], message: L10n.t("addDisabledApp")) { [weak self] urls in
            self?.store.addDisabledApps(from: urls)
        }
    }

    private func pickTypingEnhancedAXApps() {
        presentOpenPanel(allowedTypes: [.application], message: L10n.t("addEnhancedAXApp")) { [weak self] urls in
            self?.store.addTypingEnhancedAXApps(from: urls)
        }
    }

    private func importThemeFiles() {
        let types = UTType(filenameExtension: "svg").map { [$0] } ?? []
        presentOpenPanel(allowedTypes: types, message: L10n.t("importSVG")) { [weak self] urls in
            self?.store.addThemeAssets(from: urls)
        }
    }

    private func presentOpenPanel(
        allowedTypes: [UTType],
        message: String,
        completion: @escaping ([URL]) -> Void
    ) {
        let open = NSOpenPanel()
        open.canChooseFiles = true
        open.canChooseDirectories = false
        open.allowsMultipleSelection = true
        if !allowedTypes.isEmpty {
            open.allowedContentTypes = allowedTypes
        }
        open.treatsFilePackagesAsDirectories = false
        open.message = message
        let handler: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK else { return }
            completion(open.urls)
        }
        if let panel {
            open.beginSheetModal(for: panel, completionHandler: handler)
        } else {
            open.begin(completionHandler: handler)
        }
    }
}
