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
            axTrusted = TypingMonitor.isAccessibilityTrusted()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            let trusted = TypingMonitor.isAccessibilityTrusted()
            let becameTrusted = trusted && !axTrusted
            axTrusted = trusted
            if becameTrusted {
                store.onTypingPermissionGranted?()
            }
        }
        .task(id: store.model.typingEffectEnabled && !axTrusted) {
            guard store.model.typingEffectEnabled && !axTrusted else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled else { break }
                let trusted = TypingMonitor.isAccessibilityTrusted()
                if trusted != axTrusted {
                    axTrusted = trusted
                    if trusted {
                        store.onTypingPermissionGranted?()
                        break
                    }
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
            slider(
                L10n.t("hueOffset"),
                value: store.binding(\.globalHueOffset),
                range: FXSettings.globalHueOffsetMin...FXSettings.globalHueOffsetMax,
                decimals: 0
            )
            .help(L10n.t("globalColorOffsetHelp"))
            slider(
                L10n.t("saturationOffset"),
                value: store.binding(\.globalSaturationOffset),
                range: FXSettings.globalColorComponentOffsetMin...FXSettings.globalColorComponentOffsetMax
            )
            .help(L10n.t("globalColorOffsetHelp"))
            slider(
                L10n.t("valueOffset"),
                value: store.binding(\.globalValueOffset),
                range: FXSettings.globalColorComponentOffsetMin...FXSettings.globalColorComponentOffsetMax
            )
            .help(L10n.t("globalColorOffsetHelp"))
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
            colorModePicker(title: L10n.t("diskColor"), mode: store.binding(\.diskColorMode))
            colorModeExtras(
                mode: store.model.diskColorMode,
                startTitle: L10n.t("diskColor"),
                endTitle: L10n.t("diskColorEnd"),
                start: store.hexStringBinding(\.diskColor),
                end: store.hexStringBinding(\.diskColorEnd),
                palette: \.diskPalette,
                defaultHex: store.model.diskColor,
                hueSaturation: store.binding(\.diskHueSaturation),
                hueValue: store.binding(\.diskHueValue)
            )
        }

        Section(L10n.t("clickRingSection")) {
            slider(
                L10n.t("partDuration"),
                value: store.binding(\.ringLifetimeMs),
                range: FXSettings.ringLifetimeMin...FXSettings.ringLifetimeMax,
                decimals: 0
            )
            colorModePicker(title: L10n.t("ringColor"), mode: store.binding(\.ringColorMode))
            colorModeExtras(
                mode: store.model.ringColorMode,
                startTitle: L10n.t("ringColor"),
                endTitle: L10n.t("ringColorEnd"),
                start: store.hexStringBinding(\.ringColor),
                end: store.hexStringBinding(\.ringColorEnd),
                palette: \.ringPalette,
                defaultHex: store.model.ringColor,
                hueSaturation: store.binding(\.ringHueSaturation),
                hueValue: store.binding(\.ringHueValue)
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
            colorModePicker(title: L10n.t("trailColorMode"), mode: store.binding(\.trailColorMode))
            colorModeExtras(
                mode: store.model.trailColorMode,
                startTitle: L10n.t("trailColor"),
                endTitle: L10n.t("trailColorEnd"),
                start: store.hexStringBinding(\.trailColor),
                end: store.hexStringBinding(\.trailColorEnd),
                palette: \.trailPalette,
                defaultHex: store.model.trailColor,
                hueSaturation: store.binding(\.trailHueSaturation),
                hueValue: store.binding(\.trailHueValue),
                hueStride: store.binding(\.trailHueStride)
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
            colorModePicker(title: L10n.t("glowColorSection"), mode: store.binding(\.glowColorMode))
            colorModeExtras(
                mode: store.model.glowColorMode,
                startTitle: L10n.t("glowColor"),
                endTitle: L10n.t("glowColorEnd"),
                start: store.hexStringBinding(\.glowColor),
                end: store.hexStringBinding(\.glowColorEnd),
                palette: \.glowPalette,
                defaultHex: store.model.glowColor,
                hueSaturation: store.binding(\.glowHueSaturation),
                hueValue: store.binding(\.glowHueValue),
                hueStride: store.binding(\.glowHueStride)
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
            switchRow(
                L10n.t("shardFlicker"),
                isOn: store.binding(\.shardFlickerEnabled),
                help: L10n.t("shardFlickerHelp")
            )
            if store.model.shardFlickerEnabled {
                slider(
                    L10n.t("shardFlickerDuration"),
                    value: store.binding(\.shardFlickerDuration),
                    range: EffectColoring.flickerDurationMin...EffectColoring.flickerDurationMax
                )
                .help(L10n.t("shardFlickerDurationHelp"))
                slider(
                    L10n.t("shardFlickerFrequency"),
                    value: store.binding(\.shardFlickerFrequency),
                    range: EffectColoring.flickerFrequencyMin...EffectColoring.flickerFrequencyMax,
                    decimals: 0
                )
                .help(L10n.t("shardFlickerFrequencyHelp"))
            }
        }

        Section(L10n.t("sectionParticlesColor")) {
            Picker(L10n.t("particleColorMode"), selection: store.binding(\.particleColorMode)) {
                Text(L10n.t("colorModeOriginal")).tag(ParticleColorMode.original.rawValue)
                Text(L10n.t("colorModeSolid")).tag(ParticleColorMode.single.rawValue)
                Text(L10n.t("colorModeGradient")).tag(ParticleColorMode.gradient.rawValue)
                Text(L10n.t("colorModeRandom")).tag(ParticleColorMode.random.rawValue)
                Text(L10n.t("colorModeRandomHue")).tag(ParticleColorMode.randomHue.rawValue)
            }
            if store.model.particleColorMode == ParticleColorMode.single.rawValue
                || store.model.particleColorMode == ParticleColorMode.gradient.rawValue {
                HexColorRow(title: L10n.t("particleColor"), hex: store.hexStringBinding(\.particleColor))
            }
            if store.model.particleColorMode == ParticleColorMode.gradient.rawValue {
                HexColorRow(title: L10n.t("particleColorEnd"), hex: store.hexStringBinding(\.particleColorEnd))
            }
            if EffectColoring.isRandomMode(store.model.particleColorMode) {
                randomPaletteEditor(palette: \.particlePalette, defaultHex: store.model.particleColor)
            }
            if EffectColoring.isRandomHueMode(store.model.particleColorMode) {
                hueSliders(
                    saturation: store.binding(\.particleHueSaturation),
                    value: store.binding(\.particleHueValue)
                )
            }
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
                            axTrusted = TypingMonitor.isAccessibilityTrusted()
                            if axTrusted {
                                store.onTypingPermissionGranted?()
                            } else {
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
                slider(
                    L10n.t("typingFontSize"),
                    value: store.binding(\.typingFontSize),
                    range: FXSettings.typingFontSizeMin...FXSettings.typingFontSizeMax,
                    decimals: 0
                )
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
                switchRow(L10n.t("typingFlicker"), isOn: store.binding(\.typingFlickerEnabled))
                if store.model.typingFlickerEnabled {
                    slider(
                        L10n.t("typingFlickerDuration"),
                        value: store.binding(\.typingFlickerDuration),
                        range: EffectColoring.flickerDurationMin...EffectColoring.flickerDurationMax
                    )
                    slider(
                        L10n.t("typingFlickerFrequency"),
                        value: store.binding(\.typingFlickerFrequency),
                        range: EffectColoring.flickerFrequencyMin...EffectColoring.flickerFrequencyMax,
                        decimals: 0
                    )
                }
                colorModePicker(title: L10n.t("typingColorMode"), mode: store.binding(\.typingColorMode))
                colorModeExtras(
                    mode: store.model.typingColorMode,
                    startTitle: L10n.t("typingColor"),
                    endTitle: L10n.t("typingColorEnd"),
                    start: store.hexStringBinding(\.typingColor),
                    end: store.hexStringBinding(\.typingColorEnd),
                    palette: \.typingPalette,
                    defaultHex: store.model.typingColor,
                    hueSaturation: store.binding(\.typingHueSaturation),
                    hueValue: store.binding(\.typingHueValue)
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
                    colorModePicker(title: L10n.t("typingDiskColorMode"), mode: store.binding(\.typingDiskColorMode))
                    colorModeExtras(
                        mode: store.model.typingDiskColorMode,
                        startTitle: L10n.t("typingDiskColor"),
                        endTitle: L10n.t("typingDiskColorEnd"),
                        start: store.hexStringBinding(\.typingDiskColor),
                        end: store.hexStringBinding(\.typingDiskColorEnd),
                        palette: \.typingDiskPalette,
                        defaultHex: store.model.typingDiskColor,
                        hueSaturation: store.binding(\.typingDiskHueSaturation),
                        hueValue: store.binding(\.typingDiskHueValue)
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
                        L10n.t("typingRingDuration"),
                        value: store.binding(\.typingRingLifetimeMs),
                        range: FXSettings.ringLifetimeMin...FXSettings.ringLifetimeMax,
                        decimals: 0
                    )
                    colorModePicker(title: L10n.t("typingRingColorMode"), mode: store.binding(\.typingRingColorMode))
                    colorModeExtras(
                        mode: store.model.typingRingColorMode,
                        startTitle: L10n.t("typingRingColor"),
                        endTitle: L10n.t("typingRingColorEnd"),
                        start: store.hexStringBinding(\.typingRingColor),
                        end: store.hexStringBinding(\.typingRingColorEnd),
                        palette: \.typingRingPalette,
                        defaultHex: store.model.typingRingColor,
                        hueSaturation: store.binding(\.typingRingHueSaturation),
                        hueValue: store.binding(\.typingRingHueValue)
                    )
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
            Picker(L10n.t("clickColorMode"), selection: store.binding(config.appending(path: \.colorMode))) {
                Text(L10n.t("colorModeOriginal")).tag(ClickOverrideColorMode.original.rawValue)
                Text(L10n.t("colorModeSolid")).tag(ClickOverrideColorMode.solid.rawValue)
                Text(L10n.t("colorModeGradient")).tag(ClickOverrideColorMode.gradient.rawValue)
                Text(L10n.t("colorModeRandom")).tag(ClickOverrideColorMode.random.rawValue)
                Text(L10n.t("colorModeRandomHue")).tag(ClickOverrideColorMode.randomHue.rawValue)
                Text(L10n.t("colorModeOffset")).tag(ClickOverrideColorMode.offset.rawValue)
            }
            if cfg.resolvedMode == .solid || cfg.resolvedMode == .gradient {
                HexColorRow(
                    title: L10n.t("clickColor"),
                    hex: store.hexStringBinding(config.appending(path: \.color))
                )
            }
            if cfg.resolvedMode == .gradient {
                HexColorRow(
                    title: L10n.t("clickColorEnd"),
                    hex: store.hexStringBinding(config.appending(path: \.colorEnd))
                )
            }
            if cfg.resolvedMode == .random {
                randomPaletteEditor(
                    palette: config.appending(path: \.palette),
                    defaultHex: cfg.color
                )
            }
            if cfg.resolvedMode == .randomHue {
                hueSliders(
                    saturation: store.binding(config.appending(path: \.hueSaturation)),
                    value: store.binding(config.appending(path: \.hueValue))
                )
            }
            if cfg.resolvedMode == .offset {
                slider(
                    L10n.t("hueOffset"),
                    value: store.binding(config.appending(path: \.hueOffset)),
                    range: ClickButtonColorConfig.hueOffsetMin...ClickButtonColorConfig.hueOffsetMax,
                    decimals: 0
                )
                .help(L10n.t("colorOffsetHelp"))
                slider(
                    L10n.t("saturationOffset"),
                    value: store.binding(config.appending(path: \.saturationOffset)),
                    range: ClickButtonColorConfig.componentOffsetMin...ClickButtonColorConfig.componentOffsetMax
                )
                .help(L10n.t("colorOffsetHelp"))
                slider(
                    L10n.t("valueOffset"),
                    value: store.binding(config.appending(path: \.valueOffset)),
                    range: ClickButtonColorConfig.componentOffsetMin...ClickButtonColorConfig.componentOffsetMax
                )
                .help(L10n.t("colorOffsetHelp"))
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

    private func colorModePicker(title: String, mode: Binding<String>) -> some View {
        Picker(title, selection: mode) {
            Text(L10n.t("colorModeOriginal")).tag(TrailColorMode.original.rawValue)
            Text(L10n.t("colorModeSolid")).tag(TrailColorMode.solid.rawValue)
            Text(L10n.t("colorModeGradient")).tag(TrailColorMode.gradient.rawValue)
            Text(L10n.t("colorModeRandom")).tag(TrailColorMode.random.rawValue)
            Text(L10n.t("colorModeRandomHue")).tag(TrailColorMode.randomHue.rawValue)
        }
    }

    @ViewBuilder
    private func colorModeExtras(
        mode: String,
        startTitle: String,
        endTitle: String,
        start: Binding<String>,
        end: Binding<String>,
        palette: WritableKeyPath<FXSettings, [WeightedColor]>,
        defaultHex: String,
        hueSaturation: Binding<Float>? = nil,
        hueValue: Binding<Float>? = nil,
        hueStride: Binding<Float>? = nil
    ) -> some View {
        if mode == TrailColorMode.solid.rawValue {
            HexColorRow(title: startTitle, hex: start)
        }
        if mode == TrailColorMode.gradient.rawValue {
            HexColorRow(title: startTitle, hex: start)
            HexColorRow(title: endTitle, hex: end)
        }
        if EffectColoring.isRandomMode(mode) {
            randomPaletteEditor(palette: palette, defaultHex: defaultHex)
        }
        if EffectColoring.isRandomHueMode(mode) {
            hueSliders(saturation: hueSaturation, value: hueValue, stride: hueStride)
        }
    }

    @ViewBuilder
    private func hueSliders(
        saturation: Binding<Float>?,
        value: Binding<Float>?,
        stride: Binding<Float>? = nil
    ) -> some View {
        if let saturation {
            slider(L10n.t("hueSaturation"), value: saturation, range: 0...1)
        }
        if let value {
            slider(L10n.t("hueValue"), value: value, range: 0...1)
        }
        if let stride {
            slider(
                L10n.t("hueStride"),
                value: stride,
                range: Float(EffectColoring.hueStrideMin)...Float(EffectColoring.hueStrideMax),
                decimals: 0
            )
            .help(L10n.t("hueStrideHelp"))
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

/// Shared columns so every slider row lines up: label, track, value.
enum SliderRowLayout {
    static let titleWidth: CGFloat = 128
    /// Narrower than BalloonSpace's 96 because this panel is ~440pt.
    /// Wide enough for "1000" / "0.67" inside the system field chrome.
    static let fieldWidth: CGFloat = 64
}

/// Title, slider, and a system `TextField` on one row. Grouped Form
/// extracts a bare `Slider`; the HStack keeps the three pieces together.
/// The field is the BalloonSpace pattern: default SwiftUI `TextField`,
/// width only, no custom capsule and no `NSViewRepresentable`.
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
            CompactNumericField(value: $value, range: range, decimals: decimals)
        }
        .listRowInsets(EdgeInsets(top: 6, leading: 20, bottom: 6, trailing: 20))
    }
}

private struct CompactNumericField: View {
    @Binding var value: Float
    var range: ClosedRange<Float>
    var decimals: Int

    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $draft)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .frame(width: SliderRowLayout.fieldWidth)
            .focused($focused)
            .onSubmit(commit)
            .onChange(of: focused) { _, on in
                if !on { commit() }
            }
            .onAppear { show(value) }
            .onChange(of: value) { _, v in
                if !focused { show(v) }
            }
    }

    private func show(_ v: Float) {
        draft = Self.format(v, decimals: decimals)
    }

    private func commit() {
        let raw = draft
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        if let parsed = Float(raw) {
            value = min(max(parsed, range.lowerBound), range.upperBound)
        }
        show(value)
    }

    static func format(_ v: Float, decimals: Int) -> String {
        let clean = abs(v) < 0.0005 ? 0 : v
        return String(format: "%.\(decimals)f", clean)
    }
}

/// Accessory apps do not surface SwiftUI `ColorPicker`'s panel. `NSColorWell`
/// plus a brief `.regular` activation policy opens the system color panel.
private struct HexColorRow: View {
    let title: String
    @Binding var hex: String
    @State private var draft = ""
    @FocusState private var hexFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .lineLimit(1)
            Spacer()
            ColorWellView(hex: $hex)
                .frame(width: 44, height: 24)
            TextField("", text: $draft, prompt: Text("#RRGGBB"))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .font(.system(.body, design: .monospaced))
                .frame(width: 82)
                .focused($hexFocused)
                .onSubmit { commitHex() }
                .onChange(of: hexFocused) { _, on in
                    if !on { commitHex() }
                }
                .onChange(of: hex) { _, v in
                    if !hexFocused { draft = ColorHex.normalize(v) ?? v }
                }
                .onAppear { draft = ColorHex.normalize(hex) ?? hex }
        }
        .listRowInsets(EdgeInsets(top: 6, leading: 20, bottom: 6, trailing: 20))
    }

    private func commitHex() {
        if let normalized = ColorHex.normalize(draft) {
            hex = normalized
            draft = normalized
        } else {
            draft = ColorHex.normalize(hex) ?? hex
        }
    }
}

private struct ColorPresetRow: View {
    let preset: ColorPreset
    let isCurrent: Bool
    let onApply: () -> Void
    let onUpdate: () -> Void
    let onRename: (String) -> Void
    let onDelete: () -> Void

    @State private var nameDraft = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isCurrent ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isCurrent ? Color.accentColor : Color.secondary.opacity(0.45))
                .imageScale(.small)
            TextField("", text: $nameDraft, prompt: Text(L10n.t("colorPresetNamePrompt")))
                .labelsHidden()
                .textFieldStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .leading)
                .focused($nameFocused)
                .onSubmit { commitName() }
                .onChange(of: nameFocused) { _, focused in
                    if !focused { commitName() }
                }
                .onAppear { nameDraft = preset.name }
                .onChange(of: preset.name) { _, newName in
                    if !nameFocused { nameDraft = newName }
                }
            Button(L10n.t("applyColorPreset"), action: onApply)
                .controlSize(.small)
            Button(L10n.t("updateColorPreset"), action: onUpdate)
                .controlSize(.small)
            Button(L10n.t("removePaletteColor"), action: onDelete)
                .controlSize(.small)
        }
    }

    private func commitName() {
        let trimmed = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            nameDraft = preset.name
            return
        }
        nameDraft = trimmed
        onRename(trimmed)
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

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if SettingsPanelHotkey.isCloseCommand(event) {
            performClose(nil)
            return true
        }
        if let action = SettingsPanelHotkey.editAction(for: event), dispatchEditAction(action) {
            return true
        }
        return super.performKeyEquivalent(with: event)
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
        let toolbar = NSToolbar(identifier: "BaClickSettingsToolbar")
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
            if SettingsPanelHotkey.isCloseCommand(event) {
                panel.performClose(nil)
                return nil
            }
            if let action = SettingsPanelHotkey.editAction(for: event),
               panel.dispatchEditAction(action) {
                return nil
            }
            return event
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

    /// File picker only. Does not call `NSApp.activate`, so global mouse
    /// monitoring keeps running. The settings panel may become key.
    private func pickDisabledApps() {
        pickApplications(message: L10n.t("addDisabledApp")) { [weak self] urls in
            self?.store.addDisabledApps(from: urls)
        }
    }

    private func pickTypingEnhancedAXApps() {
        pickApplications(message: L10n.t("addEnhancedAXApp")) { [weak self] urls in
            self?.store.addTypingEnhancedAXApps(from: urls)
        }
    }

    private func pickApplications(message: String, completion: @escaping ([URL]) -> Void) {
        let open = NSOpenPanel()
        open.canChooseFiles = true
        open.canChooseDirectories = false
        open.allowsMultipleSelection = true
        open.allowedContentTypes = [.application]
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

    /// File picker only. Does not call `NSApp.activate`, so global mouse
    /// monitoring keeps running. The settings panel may become key.
    private func importThemeFiles() {
        let open = NSOpenPanel()
        open.canChooseFiles = true
        open.canChooseDirectories = false
        open.allowsMultipleSelection = true
        if let svg = UTType(filenameExtension: "svg") {
            open.allowedContentTypes = [svg]
        }
        open.message = L10n.t("importSVG")
        let handler: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK else { return }
            self?.store.addThemeAssets(from: open.urls)
        }
        if let panel {
            open.beginSheetModal(for: panel, completionHandler: handler)
        } else {
            open.begin(completionHandler: handler)
        }
    }
}
