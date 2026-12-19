import Foundation
import AppKit
import simd
import Darwin
import CoreGraphics
import Metal

// Minimal assertion harness (kept dependency-free to match the project's
// raw-swiftc build style). Run via ./test.sh.

var passed = 0
var failures = 0

func expect(_ condition: Bool, _ name: String, file: String = #file, line: Int = #line) {
    if condition {
        passed += 1
    } else {
        failures += 1
        print("FAIL: \(name) (\(file):\(line))")
    }
}

func approx(_ a: Float, _ b: Float, _ eps: Float = 1e-4) -> Bool {
    abs(a - b) <= eps
}

// MARK: - BAEval keyframe evaluation

func testBAEval() {
    let linear: [[Float]] = [[0, 0], [0.5, 1], [1, 2]]
    expect(approx(BAEval.number(linear, 0.25), 0.5), "number: midpoint lerp")
    expect(BAEval.number(linear, 0) == 0, "number: at start")
    expect(BAEval.number(linear, 1) == 2, "number: at end")
    expect(BAEval.number(linear, 2) == 2, "number: clamps high")
    expect(BAEval.number(linear, -1) == 0, "number: clamps low")

    let smooth: [[Float]] = [[0, 0], [1, 10]]
    // smoothstep(0.25) = 3t^2-2t^3 = 0.15625 -> lerp(0,10,0.15625) = 1.5625
    expect(approx(BAEval.smoothNumber(smooth, 0.25), 1.5625), "smoothNumber: smoothstep")

    let hermite: [[Float]] = [[0, 0, 0, 0], [1, 10, 0, 0]]
    expect(approx(BAEval.hermite(hermite, 0.5), 5), "hermite: zero-slope midpoint")

    let color: [[Float]] = [[0, 255, 255, 255], [1, 0, 0, 0]]
    let c = BAEval.color(color, 0.5)
    expect(approx(c.x, 127.5) && approx(c.y, 127.5) && approx(c.z, 127.5), "color: midpoint lerp")
}

// MARK: - ParticleSystem simulation

func testParticleSystem() {
    let ps = ParticleSystem()
    ps.setViewportHeight(1080) // scale = 1

    expect(!ps.hasActiveParticles(), "empty system inactive")
    expect(!ps.hasVisibleContent(), "empty system has no visible content")

    ps.addClick(at: SIMD2(100, 100))
    expect(ps.bursts.isEmpty, "click not processed until update")
    expect(ps.hasActiveParticles(), "queued click keeps system active before update")
    expect(ps.hasVisibleContent(), "queued click counts as visible content before update")
    ps.update(now: 1000.0) // now is in seconds (CACurrentMediaTime style)
    expect(ps.bursts.count == 1, "click processed on update")
    expect(ps.bursts[0].ageMs == 0, "burst starts at age 0")
    expect(ps.shards.count == BAEffect.shards.clickCount, "click spawns shards")
    expect(ps.hasActiveParticles(), "system active after click")
    expect(
        ps.shards.allSatisfy { $0.lifetimeMs >= 590 && $0.lifetimeMs <= 710 },
        "default click shard lifetime stays near 650ms"
    )

    ps.update(now: 1000.016)
    let age = ps.bursts[0].ageMs
    expect(age >= 15.9 && age <= 16.1, "burst advances ~16ms per frame")

    // Bursts must be removed after rings lifetime (600ms); feed small steps so
    // the 33ms clamp is never hit (matches real 60fps behavior).
    for i in 2...40 {
        ps.update(now: 1000.0 + Double(i) * 0.016)
    }
    expect(ps.bursts.isEmpty, "bursts removed after rings lifetime")

    let psLife = ParticleSystem()
    psLife.setViewportHeight(1080)
    psLife.settings.diskLifetimeMs = 80
    psLife.settings.ringLifetimeMs = 80
    psLife.settings.clickShardLifetimeMs = 200
    psLife.addClick(at: SIMD2(8, 8))
    psLife.update(now: 3000)
    expect(
        psLife.shards.allSatisfy { $0.lifetimeMs >= 170 && $0.lifetimeMs <= 230 },
        "click shard lifetime follows the setting"
    )
    for i in 1...8 {
        psLife.update(now: 3000.0 + Double(i) * 0.016)
    }
    expect(psLife.bursts.isEmpty, "custom disk/ring lifetime expires the burst")

    // Trail min-distance dedup (deterministic; no clock dependency).
    let ps2 = ParticleSystem()
    ps2.setViewportHeight(1080)
    let minTrail = BAEffect.trail.minVertexDistance
    expect(ParticleSystem.trailFillCount(distance: minTrail, minDistance: minTrail) == 1, "fill count is 1 at min distance")
    expect(ParticleSystem.trailFillCount(distance: minTrail * 10, minDistance: minTrail) == 10, "fill count follows min distance")
    expect(
        ParticleSystem.trailFillCount(distance: minTrail * 200, minDistance: minTrail) == ParticleSystem.maxTrailFillSteps,
        "fill count caps so one flick cannot explode the ribbon"
    )
    expect(ParticleSystem.trailFillCount(distance: minTrail * 0.5, minDistance: minTrail) == 1, "sub-min movement emits 1 live point")
    expect(ParticleSystem.trailFillCount(distance: 0, minDistance: minTrail) == 0, "zero movement emits no duplicate point")
    ps2.addTrailPoint(at: SIMD2(0, 0))
    ps2.addTrailPoint(at: SIMD2(0, 0))
    expect(ps2.trail.count == 1, "identical trail points deduped")
    expect(ps2.hasActiveParticles(), "single trail point keeps system active until expiry")
    expect(!ps2.hasVisibleContent(), "single trail point emits no ribbon vertices")
    ps2.addTrailPoint(at: SIMD2(0, 100))
    expect(ps2.hasVisibleContent(), "two+ trail points have visible content")
    let filled = 1 + ParticleSystem.trailFillCount(distance: 100, minDistance: minTrail)
    expect(ps2.trail.count == filled, "fast jump fills intermediate trail points")
    expect(approx(ps2.trail.last!.position.y, 100), "fill ends at the new sample")
    var yMonotone = true
    for i in 1..<ps2.trail.count {
        if ps2.trail[i].position.y + 0.001 < ps2.trail[i - 1].position.y {
            yMonotone = false
        }
    }
    expect(yMonotone, "fill points stay on the sampled segment")

    // clear() drops bursts, shards and trail immediately.
    let ps3 = ParticleSystem()
    ps3.setViewportHeight(1080)
    ps3.addClick(at: SIMD2(50, 50))
    ps3.addTrailPoint(at: SIMD2(10, 10))
    ps3.addTrailPoint(at: SIMD2(20, 10))
    ps3.update(now: 1000)
    expect(ps3.hasActiveParticles(), "system active before clear")
    ps3.clear()
    expect(ps3.bursts.isEmpty && ps3.shards.isEmpty && ps3.trail.isEmpty, "clear empties everything")
    expect(!ps3.hasActiveParticles(), "inactive after clear")

    // Clicks queued while the overlay is intentionally off screen must be
    // dropped, not replayed as a burst when the overlay comes back.
    let ps4 = ParticleSystem()
    ps4.setViewportHeight(1080)
    ps4.addClick(at: SIMD2(30, 30))
    expect(ps4.pendingClicks.count == 1, "click queued before update")
    ps4.clear()
    expect(ps4.pendingClicks.isEmpty, "clear drops queued clicks")
    ps4.update(now: 1000)
    expect(ps4.bursts.isEmpty, "queued click does not replay after clear")

    let base = ParticleSystem.shardDrawSize(spawnedSize: 10, progress: 0.5, triangleScale: 1.0)
    let doubled = ParticleSystem.shardDrawSize(spawnedSize: 10, progress: 0.5, triangleScale: 2.0)
    expect(approx(doubled, base * 2), "triangleScale 2 doubles shard draw size")
    expect(approx(ParticleSystem.shardDrawSize(spawnedSize: 10, progress: 0.5, triangleScale: 0), 0), "triangleScale 0 hides shards")

    let red = WeightedColor(hex: "#FF0000", probability: 25)
    let green = WeightedColor(hex: "#00FF00", probability: 75)
    let blue = WeightedColor(hex: "#0000FF", probability: 100)
    let psColor = ParticleSystem()
    psColor.setViewportHeight(1080)
    psColor.settings.diskColorMode = TrailColorMode.random.rawValue
    psColor.settings.ringColorMode = TrailColorMode.random.rawValue
    psColor.settings.glowColorMode = TrailColorMode.random.rawValue
    psColor.settings.particleColorMode = ParticleColorMode.random.rawValue
    psColor.settings.diskPalette = [red]
    psColor.settings.ringPalette = [green]
    psColor.settings.glowPalette = [blue]
    psColor.settings.particlePalette = [red]
    psColor.colorRoll = { 0.1 }
    psColor.addClick(at: SIMD2(4, 4))
    psColor.update(now: 5000)
    expect(psColor.bursts[0].diskTint != nil && approx(psColor.bursts[0].diskTint!.x, 255), "disk random tint is independent")
    expect(psColor.bursts[0].ringTint != nil && approx(psColor.bursts[0].ringTint!.y, 255), "ring random tint is independent")
    expect(psColor.glowTint != nil && approx(psColor.glowTint!.z, 255), "glow random tint is independent")
    expect(psColor.shards.allSatisfy { $0.tint != nil && approx($0.tint!.x, 255) }, "particle random tint is independent")

    let psTrail = ParticleSystem()
    psTrail.setViewportHeight(1080)
    psTrail.settings.trailColorMode = TrailColorMode.random.rawValue
    psTrail.settings.glowColorMode = TrailColorMode.random.rawValue
    psTrail.settings.trailPalette = [red, green]
    psTrail.settings.glowPalette = [red, green]
    psTrail.colorRoll = { 0.1 }
    psTrail.addTrailPoint(at: SIMD2(0, 0))
    expect(psTrail.trail[0].tint != nil && approx(psTrail.trail[0].tint!.x, 255), "first trail point picks by weight")
    expect(psTrail.trail[0].glowTint != nil && approx(psTrail.trail[0].glowTint!.x, 255), "first trail point also samples glow")
    expect(psTrail.glowTint != nil && approx(psTrail.glowTint!.x, 255), "stroke start keeps the first glow sample")
    psTrail.colorRoll = { 0.9 }
    psTrail.addTrailPoint(at: SIMD2(0, 80))
    let trailEnd = psTrail.trail.last!
    expect(trailEnd.tint != nil && approx(trailEnd.tint!.y, 255), "later trail points can pick another color")
    expect(trailEnd.glowTint != nil && approx(trailEnd.glowTint!.y, 255), "later glow samples are independent per point")
    let trailMid = psTrail.trail[psTrail.trail.count / 2]
    expect(
        trailMid.tint != nil && trailMid.tint!.x > 1 && trailMid.tint!.y > 1,
        "fast-jump fill lerps palette colors between mouse samples"
    )
    expect(psTrail.glowTint != nil && approx(psTrail.glowTint!.x, 255), "held glow tint stays the stroke-start sample")
    psTrail.clear()
    expect(psTrail.glowTint == nil, "clear drops the held glow tint")
    psTrail.addTrailPoint(at: SIMD2(10, 10))
    expect(psTrail.glowTint != nil && approx(psTrail.glowTint!.y, 255), "a new trail stroke samples glow again")

    let psHue = ParticleSystem()
    psHue.setViewportHeight(1080)
    psHue.settings.trailColorMode = TrailColorMode.randomHue.rawValue
    psHue.settings.glowColorMode = TrailColorMode.randomHue.rawValue
    psHue.settings.diskColorMode = TrailColorMode.randomHue.rawValue
    psHue.settings.ringColorMode = TrailColorMode.randomHue.rawValue
    psHue.settings.trailHueStride = 1
    psHue.settings.glowHueStride = 1
    psHue.settings.trailHueSaturation = 0.72
    psHue.settings.trailHueValue = 1
    psHue.settings.glowHueSaturation = 0.72
    psHue.settings.glowHueValue = 1
    psHue.colorRoll = { 0 }
    psHue.addTrailPoint(at: SIMD2(0, 0))
    psHue.colorRoll = { 0.5 }
    psHue.addTrailPoint(at: SIMD2(0, 80))
    expect(psHue.trail[0].tint != nil && approx(psHue.trail[0].tint!.x, 255, 1), "randomHue trail starts near red")
    expect(psHue.trail.last!.glowTint != nil && approx(psHue.trail.last!.glowTint!.z, 255, 1), "randomHue glow can land on a distant hue")
    psHue.addClick(at: SIMD2(3, 3))
    psHue.update(now: 8000)
    expect(psHue.bursts[0].diskTint != nil, "disk randomHue tints the click")
    expect(psHue.bursts[0].ringTint != nil, "ring randomHue tints the click")
    expect(psHue.bursts[0].glowTint != nil, "click also samples a glow hue")

    var hueRolls: [Float] = [0, 0.5, 0, 0.5]
    let psSmooth = ParticleSystem()
    psSmooth.setViewportHeight(1080)
    psSmooth.settings.trailColorMode = TrailColorMode.randomHue.rawValue
    psSmooth.settings.glowColorMode = TrailColorMode.randomHue.rawValue
    psSmooth.settings.trailHueStride = 8
    psSmooth.settings.glowHueStride = 8
    psSmooth.settings.trailHueSaturation = 0.72
    psSmooth.settings.trailHueValue = 1
    psSmooth.settings.glowHueSaturation = 0.72
    psSmooth.settings.glowHueValue = 1
    psSmooth.colorRoll = {
        hueRolls.isEmpty ? 0 : hueRolls.removeFirst()
    }
    psSmooth.addTrailPoint(at: SIMD2(0, 0))
    psSmooth.addTrailPoint(at: SIMD2(0, 80))
    let h0 = EffectColoring.hsv(of: psSmooth.trail[0].tint!).h
    let h1 = EffectColoring.hsv(of: psSmooth.trail.last!.tint!).h
    expect(approx(h0, 0, 0.02), "smoothed trail starts at the first hue")
    expect(
        abs(EffectColoring.shortestHueDelta(h0, h1)) < 0.1,
        "default hue stride keeps nearby trail samples close"
    )
    expect(
        abs(EffectColoring.shortestHueDelta(h0, h1)) < 0.1,
        "fill-in points do not consume hue stride"
    )
    let g0 = EffectColoring.hsv(of: psSmooth.trail[0].glowTint!).h
    let g1 = EffectColoring.hsv(of: psSmooth.trail.last!.glowTint!).h
    expect(
        abs(EffectColoring.shortestHueDelta(g0, g1)) < 0.1,
        "default hue stride keeps nearby glow samples close"
    )

    let psSoft = ParticleSystem()
    psSoft.setViewportHeight(1080)
    psSoft.settings.trailColorMode = TrailColorMode.randomHue.rawValue
    psSoft.settings.trailHueStride = 1
    psSoft.colorRoll = { 0 }
    psSoft.addTrailPoint(at: SIMD2(0, 0))
    expect(
        psSoft.trail[0].tint != nil
            && approx(psSoft.trail[0].tint!.x, 255, 1)
            && psSoft.trail[0].tint!.y > 200,
        "default randomHue is bright but low saturation"
    )
}

// MARK: - SettingsStore reset to defaults

func testSettingsResetToDefaults() {
    let store = SettingsStore()
    store.model.trailScale = 4.0
    store.model.refreshRate = 240
    store.model.enabled = false
    store.model.powerConnectedOnly = true
    store.model.clickCount = 42
    store.resetToDefaults()
    expect(store.model.trailScale == 2.2, "reset: trailScale back to default")
    expect(store.model.refreshRate == 60, "reset: refreshRate back to default")
    expect(store.model.enabled == true, "reset: enabled back to default")
    expect(store.model.powerConnectedOnly == false, "reset: powerConnectedOnly back to default")
    expect(store.model.clickCount == 42, "reset: statistics survive the reset")
    store.model.themeAssets = [
        ThemeAsset(id: "keep-me", storedName: "keep-me.svg", displayName: "keep")
    ]
    store.resetToDefaults()
    expect(store.model.themeAssets.count == 1 && store.model.themeAssets[0].id == "keep-me", "reset: imported themes survive")
    store.model.disabledApps = [
        DisabledApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari", path: "/Applications/Safari.app")
    ]
    store.resetToDefaults()
    expect(store.model.disabledApps.count == 1 && store.model.disabledApps[0].bundleIdentifier == "com.apple.Safari", "reset: disabled-app list survives")
}

// MARK: - Trail anchor staleness (cross-display shard storm)

func testTrailAnchorStale() {
    let ps = ParticleSystem()
    ps.setViewportHeight(1080)
    ps.addTrailPoint(at: SIMD2(100, 100))
    // Simulate the cursor being fed to another display for a while.
    Thread.sleep(forTimeInterval: ParticleSystem.trailAnchorTimeout + 0.05)
    ps.addTrailPoint(at: SIMD2(1500, 900))
    expect(ps.shards.isEmpty, "stale anchor: no shard storm after a long gap")
    // A fresh, recent segment still spawns shards as before.
    ps.addTrailPoint(at: SIMD2(700, 900))
    expect(!ps.shards.isEmpty, "fresh segment still spawns trail shards")
}

// MARK: - SettingsStore

func testSliderRowLayout() {
    expect(SliderRowLayout.titleWidth == 128, "slider label column is a fixed width")
    expect(SliderRowLayout.fieldWidth == 64, "value field fits system TextField chrome")
    expect(SliderRowLayout.fieldWidth < SliderRowLayout.titleWidth, "value field is narrower than the label")
}

func testSettingsPanelCloseHotkey() {
    func key(_ chars: String, _ flags: NSEvent.ModifierFlags) -> NSEvent? {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: flags,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: chars,
            charactersIgnoringModifiers: chars.lowercased(),
            isARepeat: false,
            keyCode: 13
        )
    }
    if let cmdW = key("w", .command) {
        expect(SettingsPanelHotkey.isCloseCommand(cmdW), "⌘W closes the settings panel")
    }
    if let cmdShiftW = key("w", [.command, .shift]) {
        expect(!SettingsPanelHotkey.isCloseCommand(cmdShiftW), "⌘⇧W is not close")
    }
    if let optCmdW = key("w", [.command, .option]) {
        expect(!SettingsPanelHotkey.isCloseCommand(optCmdW), "⌥⌘W is not close")
    }
    if let cmdO = key("o", .command) {
        expect(!SettingsPanelHotkey.isCloseCommand(cmdO), "⌘O is not close")
    }
    if let plainW = key("w", []) {
        expect(!SettingsPanelHotkey.isCloseCommand(plainW), "W alone is not close")
    }
    if let cmdA = key("a", .command) {
        expect(SettingsPanelHotkey.editAction(for: cmdA) == .selectAll, "⌘A maps to selectAll")
    }
    if let cmdC = key("c", .command) {
        expect(SettingsPanelHotkey.editAction(for: cmdC) == .copy, "⌘C maps to copy")
    }
    if let cmdX = key("x", .command) {
        expect(SettingsPanelHotkey.editAction(for: cmdX) == .cut, "⌘X maps to cut")
    }
    if let cmdV = key("v", .command) {
        expect(SettingsPanelHotkey.editAction(for: cmdV) == .paste, "⌘V maps to paste")
    }
    if let cmdZ = key("z", .command) {
        expect(SettingsPanelHotkey.editAction(for: cmdZ) == .undo, "⌘Z maps to undo")
    }
    if let shiftCmdZ = key("z", [.command, .shift]) {
        expect(SettingsPanelHotkey.editAction(for: shiftCmdZ) == .redo, "⇧⌘Z maps to redo")
    }
    if let plainA = key("a", []) {
        expect(SettingsPanelHotkey.editAction(for: plainA) == nil, "plain A is not an edit shortcut")
    }
    if let optCmdA = key("a", [.command, .option]) {
        expect(SettingsPanelHotkey.editAction(for: optCmdA) == nil, "⌥⌘A is not selectAll")
    }
    if let shiftCmdA = key("a", [.command, .shift]) {
        expect(SettingsPanelHotkey.editAction(for: shiftCmdA) == nil, "⇧⌘A is not selectAll")
    }
    if let cmdB = key("b", .command) {
        expect(SettingsPanelHotkey.editAction(for: cmdB) == nil, "⌘B is not mapped")
    }
}

func testSettingsStore() {
    let tmp = FileManager.default.temporaryDirectory
        .appendingPathComponent("baclick-ex-store-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    let oldCwd = FileManager.default.currentDirectoryPath
    defer {
        FileManager.default.changeCurrentDirectoryPath(oldCwd)
        try? FileManager.default.removeItem(at: tmp)
    }
    FileManager.default.changeCurrentDirectoryPath(tmp.path)

    let store = SettingsStore()

    // binding writes through to the model.
    store.binding(\.trailScale).wrappedValue = 5.5
    expect(store.model.trailScale == 5.5, "binding updates model")

    // clickScaleBinding writes disk/ring/shard together.
    store.clickScaleBinding().wrappedValue = 1.25
    expect(store.model.diskScale == 1.25, "clickScale sets diskScale")
    expect(store.model.ringScale == 1.25, "clickScale sets ringScale")
    expect(store.model.shardScale == 1.25, "clickScale sets shardScale")

    // Requirement 5: slider min is 20% of the previous 0.4 floor; max stays 1.6.
    expect(approx(FXSettings.clickScaleMinPrevious, 0.4), "previous clickScale min is 0.4")
    expect(approx(FXSettings.clickScaleMin, 0.08), "clickScale min is 20% of 0.4")
    expect(approx(FXSettings.clickScaleMin, FXSettings.clickScaleMinPrevious * 0.2), "clickScale min = 20% of previous min")
    expect(approx(FXSettings.clickScaleMax, 1.6), "clickScale max unchanged")
    store.clickScaleBinding().wrappedValue = FXSettings.clickScaleMin
    expect(approx(store.model.diskScale, 0.08), "clickScale accepts the new minimum")
    expect(approx(store.model.ringScale, 0.08), "clickScale min applies to rings")
    expect(approx(store.model.shardScale, 0.08), "clickScale min applies to shards")

    store.model.triangleScale = 2.0
    store.clickScaleBinding().wrappedValue = 1.0
    expect(approx(store.model.triangleScale, 2.0), "clickScale does not overwrite triangleScale")
    store.binding(\.triangleScale).wrappedValue = 1.5
    expect(approx(store.model.triangleScale, 1.5), "triangleScale binding writes through")

    store.addPaletteColor(\.trailPalette, defaultHex: "#FF0000")
    expect(store.model.trailPalette.count == 1, "addPaletteColor appends")
    expect(store.model.trailPalette[0].hex == "#FF0000", "addPaletteColor uses the given hex")
    let trailColorId = store.model.trailPalette[0].id
    store.paletteHexBinding(\.trailPalette, id: trailColorId).wrappedValue = "#00FF00"
    expect(store.model.trailPalette[0].hex == "#00FF00", "palette hex binding writes through")
    store.paletteProbabilityBinding(\.trailPalette, id: trailColorId).wrappedValue = 40
    expect(approx(store.model.trailPalette[0].probability, 40), "palette probability writes through")
    store.paletteProbabilityBinding(\.trailPalette, id: trailColorId).wrappedValue = 200
    expect(approx(store.model.trailPalette[0].probability, 100), "palette probability clamps to 100")
    store.addPaletteColor(\.glowPalette, defaultHex: "#0000FF")
    expect(store.model.glowPalette.count == 1 && store.model.trailPalette.count == 1, "each part has its own palette")
    store.removePaletteColor(\.trailPalette, id: trailColorId)
    expect(store.model.trailPalette.isEmpty, "removePaletteColor drops the entry")
    expect(store.model.glowPalette.count == 1, "removing one palette leaves the others")

    // persist writes JSON to the cwd settings.json (persistURL picks it).
    try? "{}".write(to: tmp.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
    store.persist()
    guard let data = try? Data(contentsOf: tmp.appendingPathComponent("settings.json")),
          let roundtrip = try? JSONDecoder().decode(FXSettings.self, from: data) else {
        expect(false, "persist wrote readable JSON")
        return
    }
    expect(roundtrip.trailScale == 5.5, "persisted trailScale round-trips")
}

// MARK: - L10n

func testL10n() {
    expect(L10n.entries.isEmpty == false, "L10n has entries")
    for (key, entry) in L10n.entries {
        expect(!entry.zh.isEmpty, "L10n zh non-empty: \(key)")
        expect(!entry.en.isEmpty, "L10n en non-empty: \(key)")
    }
    expect(!L10n.t("quit").isEmpty, "L10n.t returns non-empty")
    // The two variants must actually differ (real translation, not a no-op).
    for (key, entry) in L10n.entries where key != "panelTitle" {
        expect(entry.zh != entry.en, "L10n zh/en differ: \(key)")
    }
}

// MARK: - UpdateManager version parsing (pure functions)

func testVersionCompare() {
    expect(UpdateManager.normalizeVersion("v1.2.3") == [1, 2, 3], "normalize: strips leading v")
    expect(UpdateManager.normalizeVersion("1.2.3") == [1, 2, 3], "normalize: plain version")
    expect(UpdateManager.normalizeVersion("v0.1.1") == [0, 1, 1], "normalize: 0.x version")
    expect(UpdateManager.normalizeVersion("  V2.0 ") == [2, 0], "normalize: trims + uppercase V")

    expect(UpdateManager.compare([1, 0, 0], [1, 0, 0]) == 0, "compare: equal")
    expect(UpdateManager.compare([1, 0, 0], [1, 0, 1]) == -1, "compare: older")
    expect(UpdateManager.compare([2, 0, 0], [1, 9, 9]) == 1, "compare: newer")
    expect(UpdateManager.compare([1, 2], [1, 2, 0]) == 0, "compare: missing components are zero")
    expect(UpdateManager.compare([1, 2], [1, 2, 1]) == -1, "compare: shorter is older")

    // Pre-release suffixes (semver-ish): newer core wins, own release wins.
    expect(UpdateManager.compare("0.2.2-beta1", "0.2.1") == 1, "compare: beta above older release")
    expect(UpdateManager.compare("0.2.2-beta1", "0.2.2") == -1, "compare: beta below its own release")
    expect(UpdateManager.compare("0.2.2", "0.2.2-beta1") == 1, "compare: release above its beta")
    expect(UpdateManager.compare("1.0.0-alpha", "1.0.0-alpha") == 0, "compare: identical betas equal")
    expect(UpdateManager.compare("v0.2.1", "0.2.2-beta1") == -1, "compare: tag with v-prefix handled")
    expect(UpdateManager.normalizeVersion("0.2.2-beta1") == [0, 2, 2], "normalize: core keeps suffix-segment")
}

func testAppInfoVersion() {
    expect(AppInfo.fallbackVersion == "3.1.2", "fallbackVersion is the current fork release")
    expect(UpdateManager.normalizeVersion(AppInfo.fallbackVersion) == [3, 1, 2], "fallbackVersion is three-part")
    expect(UpdateManager.compare(AppInfo.fallbackVersion, "3.1.1") == 1, "3.1.2 is after 3.1.1")
    expect(UpdateManager.compare(AppInfo.fallbackVersion, "3.1.0") == 1, "3.1.2 is after 3.1.0")
    expect(UpdateManager.compare(AppInfo.fallbackVersion, "3.0.2") == 1, "3.1.2 is after 3.0.2")
    expect(UpdateManager.compare(AppInfo.fallbackVersion, "3.0.1") == 1, "3.1.2 is after 3.0.1")
    expect(UpdateManager.compare(AppInfo.fallbackVersion, "2.5.0") == 1, "3.1.2 is after 2.5.0")
    expect(UpdateManager.compare(AppInfo.fallbackVersion, "1.0.0") == 1, "3.1.2 is after upstream 1.0.0")
    expect(AppInfo.repoURL.absoluteString.contains("KafuuKion/ba-click-ex"), "repo URL is this fork")
    expect(AppInfo.releasesURL.absoluteString.contains("KafuuKion/ba-click-ex"), "releases URL is this fork")
    expect(AppInfo.latestReleaseAPI.absoluteString.contains("KafuuKion/ba-click-ex"), "latest-release API is this fork")
    expect(!AppInfo.repoURL.absoluteString.contains("HarryHello"), "repo URL does not point at upstream")
}

// MARK: - L10n Japanese + language override

func testL10nJapanese() {
    // Every key must have a Japanese translation distinct from English.
    for (key, entry) in L10n.entries {
        expect(!entry.ja.isEmpty, "L10n ja non-empty: \(key)")
        expect(entry.ja != entry.en, "L10n ja differs from en: \(key)")
    }
    // Explicit overrides dispatch correctly (system default untouched).
    L10n.language = .ja
    expect(L10n.t("quit").hasSuffix("終了"), "L10n: ja override resolves")
    L10n.language = .en
    expect(L10n.t("quit") == "Quit BA Click EX", "L10n: en override resolves")
    L10n.language = .zh
    expect(L10n.t("quit") == "退出 BA Click EX", "L10n: zh override resolves")
    L10n.language = .system
}

// MARK: - GitHub proxy URL construction (pure)

func testProxyURLs() {
    for prefix in GitHubProxy.api {
        expect(
            URL(string: prefix + AppInfo.latestReleaseAPI.absoluteString) != nil,
            "proxy API URL builds: \(prefix)"
        )
        expect(prefix.hasSuffix("/"), "proxy API prefix ends with /: \(prefix)")
    }
    for prefix in GitHubProxy.download {
        expect(
            URL(string: prefix + "https://github.com/x/y/releases/download/v1/a.dmg") != nil,
            "proxy download URL builds: \(prefix)"
        )
        expect(prefix.hasSuffix("/"), "proxy download prefix ends with /: \(prefix)")
    }
}

// MARK: - Update helper script safety invariants (pure)

/// The helper script replaces the running app, so its safety behavior is
/// release-critical: pin the invariants here (it runs detached after the app
/// quits, where nothing else guards it).
func testUpdateHelperScript() {
    let script = UpdateManager.helperScriptText()

    expect(script.hasPrefix("#!/bin/bash"), "helper: shebang")

    // Signature gate: only replace the app with a build signed by the same
    // certificate (designated requirement = identifier + pinned cert hash).
    expect(script.contains("designated => "), "helper: extracts running app's requirement")
    expect(script.contains("codesign --verify --strict -R="), "helper: verifies new app against requirement")
    expect(script.contains("-z \"$REQ\""), "helper: refuses when no requirement can be extracted")

    // Atomic swap with rollback: stage a copy first, rename-swap, restore the
    // old app if the swap fails. The old delete-then-copy must stay gone.
    expect(script.contains(".ba-click-ex-update-stage"), "helper: stages the new app beside the old one")
    expect(script.contains(".ba-click-ex-update-old"), "helper: keeps the old app until the swap succeeds")
    expect(script.contains("mv \"$OLD\" \"$CURRENT_APP\""), "helper: rolls back on failed swap")
    expect(!script.contains("rm -rf \"$CURRENT_APP\""), "helper: never deletes the running app up front")

    // Args are positional; $1..$7 must stay in sync with spawnDetached.
    expect(script.contains("APP_PID=\"$1\""), "helper: reads pid argument")
    expect(script.contains("SELF=\"$7\""), "helper: reads self-path argument")
    expect(script.contains("KafuuKion/ba-click-ex"), "helper: fallback Releases page is this fork")
    expect(!script.contains("HarryHello/ba-click-mac"), "helper: fallback Releases page is not upstream")
}

// MARK: - DrawPacer adaptive pacing

func testDrawPacer() {
    let budget = 1.0 / 240.0

    // Healthy pacing: ticks exactly on budget -> always draws, no degrade.
    var pacer = DrawPacer()
    var t = 0.0
    for _ in 0..<60 {
        t += budget
        expect(pacer.shouldDraw(at: t, budget: budget), "pacer: healthy ticks always draw")
    }
    expect(!pacer.degraded, "pacer: healthy pacing never degrades")

    // Sustained 4x-over-budget ticks -> degrade to every-second-tick draws.
    t = 0
    pacer = DrawPacer()
    var sawSkip = false
    for _ in 0..<40 {
        t += budget * 4
        if !pacer.shouldDraw(at: t, budget: budget) { sawSkip = true }
    }
    expect(sawSkip, "pacer: sustained over-budget ticks skip draws")
    expect(pacer.degraded, "pacer: degrades under sustained contention")

    // Contention ends (ticks back to budget): degraded mode alternates
    // draw/skip at first, then 3 good draw deltas restore full rate, which
    // then holds — regardless of the parity when recovery happened.
    var recovered = false
    var allDrewAfterRecovery = true
    for _ in 0..<40 {
        t += budget
        let drew = pacer.shouldDraw(at: t, budget: budget)
        if !pacer.degraded { recovered = true }
        if recovered { allDrewAfterRecovery = allDrewAfterRecovery && drew }
    }
    expect(recovered, "pacer: recovers once contention stops")
    expect(allDrewAfterRecovery, "pacer: stays full rate after recovery")

    // A huge tick gap (idle stop / sleep) is a restart, not contention:
    // the EMA resets so no false degrade follows.
    pacer = DrawPacer()
    t = 0
    for _ in 0..<30 {
        t += budget * 4
        _ = pacer.shouldDraw(at: t, budget: budget)
    }
    expect(pacer.degraded, "pacer: degraded before the restart gap")
    t += 1.0
    _ = pacer.shouldDraw(at: t, budget: budget)
    t += budget
    _ = pacer.shouldDraw(at: t, budget: budget)
    expect(abs(pacer.ema - budget) < 1e-9, "pacer: EMA reset by the restart gap")
}

// MARK: - ScreenGeometry routing (multi-display)

func testScreenGeometryRouting() {
    // Two 1920x1080 displays side by side; the left one is "main" (origin 0),
    // so the right display's global frame starts at x=1920.
    let left = NSRect(x: 0, y: 0, width: 1920, height: 1080)
    let right = NSRect(x: 1920, y: 0, width: 1920, height: 1080)
    let frames = [left, right]

    expect(ScreenGeometry.frameIndex(for: NSPoint(x: 100, y: 100), in: frames) == 0, "routing: point on left display")
    expect(ScreenGeometry.frameIndex(for: NSPoint(x: 2000, y: 500), in: frames) == 1, "routing: point on right display")
    // Edges are inclusive, so a point exactly on a shared edge belongs to
    // the first containing frame — imperceptible either way.
    expect(ScreenGeometry.frameIndex(for: NSPoint(x: 1920, y: 0), in: frames) == 0, "routing: shared edge belongs to the first containing frame")
    // No frame contains the point -> nearest display wins.
    expect(ScreenGeometry.frameIndex(for: NSPoint(x: 3900, y: 500), in: frames) == 1, "routing: nearest display on miss (right)")
    expect(ScreenGeometry.frameIndex(for: NSPoint(x: -50, y: 500), in: frames) == 0, "routing: nearest display on miss (left)")
    expect(ScreenGeometry.frameIndex(for: NSPoint(x: 1, y: 1), in: []) == nil, "routing: no screens at all")

    // Local conversion subtracts the display origin — under the old
    // single-overlay math, secondary-display clicks stayed offset by the
    // main screen's frame.
    let local = ScreenGeometry.convert(NSPoint(x: 2000, y: 500), in: right)
    expect(local.x == 80 && local.y == 500, "routing: local point subtracts the display origin")
}

// MARK: - SingleInstance lock (filesystem)

func testSingleInstanceLock() {
    expect(
        SingleInstance.defaultLockURL.path.hasSuffix("/Library/Application Support/BA Click EX/ba-click-ex.lock"),
        "defaultLockURL lives in Application Support"
    )

    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("baclick-ex-tests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let lock = dir.appendingPathComponent("instance.lock")

    expect(SingleInstance.acquire(lockURL: lock), "first acquire wins the lock")
    expect(!SingleInstance.acquire(lockURL: lock), "second acquire on the same lock is refused")
    expect(
        SingleInstance.acquire(lockURL: dir.appendingPathComponent("other.lock")),
        "a different lock file is independent"
    )

    // Creates missing parent directories automatically.
    let nestedLock = dir.appendingPathComponent("nested/app-support/ba-click-ex.lock")
    expect(SingleInstance.acquire(lockURL: nestedLock), "acquire creates missing parent directories")
    expect(FileManager.default.fileExists(atPath: nestedLock.path), "nested lock file created")
}

func testSettingsStorage() {
    let fm = FileManager.default
    let tmp = fm.temporaryDirectory
        .appendingPathComponent("baclick-ex-storage-\(UUID().uuidString)")
    try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    let oldCwd = fm.currentDirectoryPath
    let standardURL = FXSettings.defaultSettingsURL()
    let appSupportDir = FXSettings.appSupportDirectory()

    defer {
        fm.changeCurrentDirectoryPath(oldCwd)
        try? fm.removeItem(at: tmp)
        try? fm.removeItem(at: standardURL)
    }

    fm.changeCurrentDirectoryPath(tmp.path)
    try? fm.removeItem(at: standardURL)

    expect(
        standardURL.path.hasSuffix("/Library/Application Support/BA Click EX/settings.json"),
        "defaultSettingsURL uses standard Application Support path"
    )
    expect(
        FXSettings.persistURL() == standardURL,
        "persistURL targets Application Support"
    )

    // 1. FXSettings.load() writes defaults to Application Support when absent.
    let initial = FXSettings.load()
    expect(approx(initial.trailScale, FXSettings().trailScale), "load returns defaults when absent")
    expect(fm.fileExists(atPath: standardURL.path), "load writes default settings into Application Support")

    // 2. Existing standard settings.json is loaded and never clobbered.
    try? #"{"trailScale": 3.1}"#.write(to: standardURL, atomically: true, encoding: .utf8)
    let kept = FXSettings.load()
    expect(approx(kept.trailScale, 3.1), "existing standard settings.json loads cleanly")
    if let data = try? Data(contentsOf: standardURL),
       let decoded = try? JSONDecoder().decode(FXSettings.self, from: data) {
        expect(approx(decoded.trailScale, 3.1), "standard settings.json is not overwritten")
    } else {
        expect(false, "standard settings.json remains readable")
    }

    // 3. SettingsStore.persist() creates the BA Click EX directory when absent.
    try? fm.removeItem(at: appSupportDir)
    let store = SettingsStore()
    store.model.trailScale = 6.4
    store.persist()
    expect(fm.fileExists(atPath: standardURL.path), "persist creates Application Support settings.json")
    if let data = try? Data(contentsOf: standardURL),
       let roundtrip = try? JSONDecoder().decode(FXSettings.self, from: data) {
        expect(approx(roundtrip.trailScale, 6.4), "persisted Application Support JSON round-trips")
    } else {
        expect(false, "persisted Application Support JSON is decodable")
    }
}

// MARK: - Screenshot UI activity (pure)

func testScreenshotUIMonitor() {
    func window(
        pid: Int,
        layer: Int,
        onscreen: Bool = true,
        alpha: Double = 1,
        owner: String? = nil
    ) -> [String: Any] {
        var w: [String: Any] = [
            kCGWindowOwnerPID as String: pid,
            kCGWindowLayer as String: layer,
            kCGWindowIsOnscreen as String: onscreen,
            kCGWindowAlpha as String: alpha
        ]
        if let owner { w[kCGWindowOwnerName as String] = owner }
        return w
    }

    let uiPID: Int = 200
    let bundleIDs: [pid_t: String] = [pid_t(uiPID): ScreenshotUIMonitor.screencaptureUIBundleID]
    let resolver: (pid_t) -> String? = { bundleIDs[$0] }

    // The short-lived `screencapture` CLI shield appears before the UI agent.
    // A leftover shield after a crashed agent must not keep the overlays
    // hidden on its own. The CLI *process* is the early-hide signal instead.
    expect(
        !ScreenshotUIMonitor.isScreenshotUIActive(
            in: [window(pid: 100, layer: 1499, owner: "screencapture")],
            uiProcessRunning: false,
            bundleIDForPID: { _ in nil }
        ),
        "screenshot UI: leftover CLI shield without a live process is ignored"
    )
    expect(
        ScreenshotUIMonitor.isScreenshotUIActive(
            in: [],
            uiProcessRunning: false,
            cliProcessRunning: true,
            bundleIDForPID: { _ in nil }
        ),
        "screenshot UI: CLI process hides overlays before any capture window"
    )
    expect(
        ScreenshotUIMonitor.isScreenshotUIActive(
            in: [],
            uiProcessRunning: true,
            uiProcessRecentlyStarted: true,
            bundleIDForPID: { _ in nil }
        ),
        "screenshot UI: UI agent startup grace hides overlays before its window"
    )

    // The CLI shield plus a running UI agent is the early-start signal: the
    // agent's own toolbar appears about half a second later.
    expect(
        ScreenshotUIMonitor.isScreenshotUIActive(
            in: [window(pid: 100, layer: 1499, owner: "screencapture")],
            uiProcessRunning: true,
            bundleIDForPID: { _ in nil }
        ),
        "screenshot UI: CLI shield counts while the agent is running"
    )

    // The UI agent's toolbar / picker window.
    expect(
        ScreenshotUIMonitor.isScreenshotUIActive(
            in: [window(pid: uiPID, layer: 1499)],
            uiProcessRunning: true,
            bundleIDForPID: resolver
        ),
        "screenshot UI: agent high-level window is active"
    )
    expect(
        ScreenshotUIMonitor.isScreenshotUIActive(
            in: [window(pid: uiPID, layer: 1499)],
            uiProcessRunning: false,
            bundleIDForPID: resolver
        ),
        "screenshot UI: agent window counts without the process fallback"
    )

    // Window-picker chrome often sits well below layer 1498. Any capture
    // window above the lingering layer-24 leftover must hide the overlays.
    expect(
        ScreenshotUIMonitor.isScreenshotUIActive(
            in: [window(pid: uiPID, layer: 1000)],
            uiProcessRunning: true,
            bundleIDForPID: resolver
        ),
        "screenshot UI: capture window above linger layer is active"
    )
    expect(
        ScreenshotUIMonitor.isScreenshotUIActive(
            in: [window(pid: 400, layer: 101, owner: "screencaptureui")],
            uiProcessRunning: true,
            bundleIDForPID: { _ in nil }
        ),
        "screenshot UI: owner name matches without a bundle id"
    )
    expect(
        !ScreenshotUIMonitor.isScreenshotUIActive(
            in: [window(pid: 500, layer: 0, owner: "Finder")],
            uiProcessRunning: true,
            bundleIDForPID: { _ in nil }
        ),
        "screenshot UI: leftover UI process without a capture window is not enough"
    )
    expect(
        ScreenshotUIMonitor.isCaptureOwner(name: "屏幕快照", bundleID: nil),
        "screenshot UI: Chinese Screenshot owner name matches"
    )
    expect(
        ScreenshotUIMonitor.isCaptureOwner(name: "截屏", bundleID: nil),
        "screenshot UI: Chinese 截屏 owner name matches"
    )
    expect(
        ScreenshotUIMonitor.isScreenshotUIActive(
            in: [window(pid: 600, layer: 100, owner: "屏幕快照")],
            uiProcessRunning: false,
            bundleIDForPID: { _ in nil }
        ),
        "screenshot UI: Chinese-named capture window is active"
    )

    // Regression: after the UI closes the agent keeps a layer-24 window on
    // screen for seconds. That must not keep the overlays hidden.
    expect(
        !ScreenshotUIMonitor.isScreenshotUIActive(
            in: [window(pid: uiPID, layer: 24)],
            uiProcessRunning: true,
            bundleIDForPID: resolver
        ),
        "screenshot UI: lingering layer-24 window is not active"
    )

    expect(
        !ScreenshotUIMonitor.isScreenshotUIActive(
            in: [window(pid: uiPID, layer: 1499, onscreen: false)],
            uiProcessRunning: true,
            bundleIDForPID: resolver
        ),
        "screenshot UI: off-screen window is not active"
    )
    expect(
        !ScreenshotUIMonitor.isScreenshotUIActive(
            in: [window(pid: uiPID, layer: 1499, alpha: 0)],
            uiProcessRunning: true,
            bundleIDForPID: resolver
        ),
        "screenshot UI: invisible window is not active"
    )
    expect(
        !ScreenshotUIMonitor.isScreenshotUIActive(
            in: [window(pid: 300, layer: 1499, owner: "Other")],
            uiProcessRunning: true,
            bundleIDForPID: resolver
        ),
        "screenshot UI: unrelated high-layer window is not active"
    )

    // Snipaste 2.11.3's window detector skips layers >= 103; the overlay must
    // sit at or above that cutoff, yet below the built-in picker's 1499 shield.
    expect(
        AppDelegate.overlayWindowLevel.rawValue >= 103,
        "overlay level clears Snipaste's window-detection cutoff"
    )
    expect(
        AppDelegate.overlayWindowLevel.rawValue < 1000,
        "overlay level stays below the system capture shield"
    )
    expect(
        AppDelegate.overlayHiddenForCaptureLevel.rawValue < 0,
        "capture-hide level sits behind normal app windows"
    )
    expect(
        AppDelegate.overlayHiddenForCaptureLevel.rawValue < AppDelegate.overlayWindowLevel.rawValue,
        "capture-hide level is below the live overlay"
    )

    var bundleLookups = 0
    expect(
        !ScreenshotUIMonitor.isScreenshotUIActive(
            in: [
                window(pid: 500, layer: 24, owner: "Finder"),
                window(pid: 501, layer: 1499, onscreen: false, owner: "Other"),
                window(pid: 502, layer: 1499, alpha: 0, owner: "Other")
            ],
            uiProcessRunning: true,
            bundleIDForPID: { _ in
                bundleLookups += 1
                return nil
            }
        ),
        "screenshot UI: filtered low-layer/offscreen/alpha-0 windows skip bundle lookup"
    )
    expect(bundleLookups == 0, "screenshot UI: 0 bundle lookups for filtered windows")

    var nameMatchedLookups = 0
    expect(
        ScreenshotUIMonitor.isScreenshotUIActive(
            in: [
                window(pid: 600, layer: 100, owner: "screencaptureui"),
                window(pid: 601, layer: 100, owner: "屏幕快照")
            ],
            uiProcessRunning: true,
            bundleIDForPID: { _ in
                nameMatchedLookups += 1
                return nil
            }
        ),
        "screenshot UI: name-matched capture windows are active"
    )
    expect(nameMatchedLookups == 0, "screenshot UI: 0 bundle lookups for name-matched capture windows")
}

// MARK: - Up-to-date label formatting (pure)

func testUpToDateLabel() {
    // The label must show the RUNNING version: a beta build (newer than the
    // release feed) previously displayed the feed's older release number.
    let label = L10n.upToDateLabel(currentVersion: "0.3.0-beta1")
    expect(label.contains("v0.3.0-beta1"), "up-to-date label shows the running version")
    expect(!label.contains("vv"), "up-to-date label has exactly one 'v' prefix")
}

// MARK: - Automatic update check throttling (pure)

func testAutoCheckThrottle() {
    let now = Date()
    expect(UpdateManager.isAutoCheckDue(lastCheck: nil, now: now), "auto check: first check always due")
    expect(
        !UpdateManager.isAutoCheckDue(lastCheck: now.addingTimeInterval(-10), now: now),
        "auto check: throttled within the window"
    )
    expect(
        UpdateManager.isAutoCheckDue(lastCheck: now.addingTimeInterval(-61), now: now),
        "auto check: due again after the window"
    )
    // A custom (shorter) throttle must be honored.
    expect(
        UpdateManager.isAutoCheckDue(lastCheck: now.addingTimeInterval(-10), now: now, throttle: 5),
        "auto check: honors a custom throttle"
    )
}

// MARK: - Homebrew install detection (pure)

func testHomebrewInstallDetection() {
    // Cask installs live in the versioned Caskroom, symlinked into
    // /Applications — self-update must be refused for those paths.
    expect(
        UpdateManager.isHomebrewInstall(
            bundlePath: "/opt/homebrew/Caskroom/ba-click-ex/1.0.0/BA Click EX.app"
        ),
        "homebrew: Apple Silicon Caskroom path detected"
    )
    expect(
        UpdateManager.isHomebrewInstall(
            bundlePath: "/usr/local/Caskroom/ba-click-ex/1.0.0/BA Click EX.app"
        ),
        "homebrew: Intel Caskroom path detected"
    )
    expect(
        !UpdateManager.isHomebrewInstall(bundlePath: "/Applications/BA Click EX.app"),
        "homebrew: plain /Applications install not detected"
    )
    expect(
        !UpdateManager.isHomebrewInstall(bundlePath: "/tmp/build/BA Click EX.app"),
        "homebrew: dev bundle location not detected"
    )
}

// MARK: - Update check (live network; opt-in via BA_TEST_NETWORK=1)

/// Exercises the real GitHub latest-release API + proxy fallback. Skipped
/// unless BA_TEST_NETWORK is set (unauthenticated API is rate-limited to 60/hr).
func testUpdateCheckLive() {
    guard getenv("BA_TEST_NETWORK") != nil else { return }

    // Full checkForUpdates() flow: direct, then proxies.
    let manager = UpdateManager()
    manager.checkForUpdates()
    let deadline = Date().addingTimeInterval(20)
    while manager.state == .checking && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
    expect(
        manager.state == .upToDate || manager.state == .updateAvailable,
        "live update check resolves (state=\(manager.state))"
    )

    // Live-verify the primary proxy forwards the latest-release API JSON.
    guard let proxyURL = URL(string: GitHubProxy.api[0] + AppInfo.latestReleaseAPI.absoluteString) else { return }
    var request = URLRequest(url: proxyURL)
    request.timeoutInterval = 15
    let semaphore = DispatchSemaphore(value: 0)
    var proxyOK = false
    URLSession.shared.dataTask(with: request) { data, _, _ in
        if let data,
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           object["tag_name"] as? String != nil {
            proxyOK = true
        }
        semaphore.signal()
    }.resume()
    _ = semaphore.wait(timeout: .now() + 20)
    expect(proxyOK, "gh-proxy.org forwards the latest-release API")
}

// MARK: - FXSettings defaults + loading

func testFXSettings() {
    let defaults = FXSettings()
    expect(defaults.trailScale == 2.2, "default trailScale = 2.2 (tuned best)")
    expect(defaults.diskScale == 0.8, "default diskScale = 0.8")
    expect(defaults.clickBloomStrength == 0.1, "default clickBloomStrength = 0.1")
    expect(defaults.trailBloomStrength == 3.5, "default trailBloomStrength = 3.5")
    expect(defaults.showInFullscreen == true, "default showInFullscreen = true")
    expect(defaults.enabled == true, "default enabled = true")
    expect(defaults.trailAlwaysVisible == true, "default trailAlwaysVisible = true")
    expect(defaults.rightClickEnabled == true, "default rightClickEnabled = true")
    expect(defaults.middleClickEnabled == true, "default middleClickEnabled = true")
    expect(defaults.powerConnectedOnly == false, "default powerConnectedOnly = false (effects on battery)")
    expect(defaults.autoUpdateCheck == true, "default autoUpdateCheck = true")
    expect(defaults.clickBrightness == 1.0, "default clickBrightness = 1.0")
    expect(defaults.trailBrightness == 1.0, "default trailBrightness = 1.0")
    expect(FXSettings.clickBloomStrengthMax == 0.5, "clickBloomStrengthMax = 0.5")
    expect(FXSettings.trailBloomStrengthMax == 5.0, "trailBloomStrengthMax = 5.0")
    expect(defaults.clickDiskOpacity == 1.0, "default clickDiskOpacity = 1.0")
    expect(defaults.triangleOpacity == 1.0, "default triangleOpacity = 1.0")
    expect(defaults.triangleScale == 1.0, "default triangleScale = 1.0")
    expect(defaults.shardFlickerEnabled == true, "default shardFlickerEnabled = true")
    expect(defaults.trailColorMode == TrailColorMode.original.rawValue, "default trail color is original")
    expect(defaults.particleColorMode == ParticleColorMode.original.rawValue, "default particle color is original")
    expect(approx(defaults.trailHueSaturation, 0.15), "default randomHue saturation is 0.15")
    expect(approx(defaults.trailHueValue, 1.00), "default randomHue value is 1.00")
    expect(approx(defaults.trailHueStride, 8), "default trail hue stride is 8")
    expect(approx(defaults.glowHueStride, 8), "default glow hue stride is 8")
    expect(approx(defaults.particleHueSaturation, 0.15), "particle randomHue uses the same default saturation")
    expect(approx(FXSettings.triangleScaleMin, 0), "triangleScale min is 0")
    expect(approx(FXSettings.triangleScaleMax, 4.0), "triangleScale max is 4")
    expect(defaults.refreshRate == 60, "default refreshRate = 60")

    let tmp = FileManager.default.temporaryDirectory
        .appendingPathComponent("baclick-ex-tests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    let oldCwd = FileManager.default.currentDirectoryPath
    defer {
        FileManager.default.changeCurrentDirectoryPath(oldCwd)
        try? FileManager.default.removeItem(at: tmp)
    }
    FileManager.default.changeCurrentDirectoryPath(tmp.path)
    let settingsURL = tmp.appendingPathComponent("settings.json")

    // Valid settings override defaults; unset keys keep defaults.
    try? "{\"trailScale\": 9.9, \"diskScale\": 0.5}".write(to: settingsURL, atomically: true, encoding: .utf8)
    let loaded = FXSettings.load()
    expect(loaded.trailScale == 9.9, "valid settings override trailScale")
    expect(loaded.diskScale == 0.5, "valid settings override diskScale")
    expect(loaded.bloomStrength == 1.7, "unset keys keep defaults")

    // Unknown keys are tolerated (ignored) without breaking decode.
    try? "{\"trailScale\": 3.0, \"bloomStrength\": 2.0, \"bogusKey\": 123}".write(to: settingsURL, atomically: true, encoding: .utf8)
    let loaded2 = FXSettings.load()
    expect(loaded2.trailScale == 3.0, "unknown keys tolerated")
    expect(loaded2.bloomStrength == 2.0, "known keys still decode with unknown present")

    // Invalid JSON falls back to defaults.
    try? "{not json".write(to: settingsURL, atomically: true, encoding: .utf8)
    let loaded3 = FXSettings.load()
    expect(loaded3.trailScale == 2.2, "invalid JSON falls back to defaults")

    // 0.2.1 toggles decode from a minimal file and round-trip through encode.
    let fragment = Data(#"{"powerConnectedOnly": true, "autoUpdateCheck": false}"#.utf8)
    let decoded = try! JSONDecoder().decode(FXSettings.self, from: fragment)
    expect(decoded.powerConnectedOnly == true, "powerConnectedOnly decodes")
    expect(decoded.autoUpdateCheck == false, "autoUpdateCheck decodes")
    expect(decoded.enabled == true, "absent toggles keep defaults")
    let roundtrip = try! JSONDecoder().decode(
        FXSettings.self,
        from: try! JSONEncoder().encode(decoded)
    )
    expect(
        roundtrip.powerConnectedOnly == true && roundtrip.autoUpdateCheck == false,
        "new toggles round-trip through encode/decode"
    )

    // 0.3.2: language + click statistics fields. forceTopmost is a dropped
    // legacy key and must not break decode or be written back.
    let fragment2 = Data(#"{"language": "ja", "clickCountEnabled": true, "clickCount": 42, "forceTopmost": true}"#.utf8)
    let decoded2 = try! JSONDecoder().decode(FXSettings.self, from: fragment2)
    expect(decoded2.language == "ja", "language decodes")
    expect(decoded2.clickCountEnabled == true, "clickCountEnabled decodes")
    expect(decoded2.clickCount == 42, "clickCount decodes")
    expect(decoded2.disabledApps.isEmpty, "absent disabledApps keeps default empty list")
    let encoded2 = String(data: try! JSONEncoder().encode(decoded2), encoding: .utf8)!
    expect(!encoded2.contains("forceTopmost"), "legacy forceTopmost is not written back")
    let roundtrip2 = try! JSONDecoder().decode(
        FXSettings.self,
        from: try! JSONEncoder().encode(decoded2)
    )
    expect(
        roundtrip2.language == "ja" && roundtrip2.clickCount == 42,
        "language + click count round-trip"
    )

    let fragment3 = Data(#"{"triangleScale": 2.5}"#.utf8)
    let decoded3 = try! JSONDecoder().decode(FXSettings.self, from: fragment3)
    expect(approx(decoded3.triangleScale, 2.5), "triangleScale decodes")
    expect(decoded3.diskScale == 0.8, "triangleScale file keeps click-size defaults")
    let roundtrip3 = try! JSONDecoder().decode(
        FXSettings.self,
        from: try! JSONEncoder().encode(decoded3)
    )
    expect(approx(roundtrip3.triangleScale, 2.5), "triangleScale round-trips")

    let fragment4 = Data(#"{"themeAssets":[{"id":"a1","storedName":"a1.svg","displayName":"star","enabled":false,"probability":25,"sizePercent":250}]}"#.utf8)
    let decoded4 = try! JSONDecoder().decode(FXSettings.self, from: fragment4)
    expect(decoded4.themeAssets.count == 1, "themeAssets decodes")
    expect(decoded4.themeAssets[0].id == "a1", "themeAsset id")
    expect(decoded4.themeAssets[0].enabled == false, "themeAsset enabled")
    expect(approx(decoded4.themeAssets[0].probability, 25), "themeAsset probability")
    expect(approx(decoded4.themeAssets[0].sizePercent, 250), "themeAsset sizePercent")
    expect(approx(decoded4.themeAssets[0].rotationDegrees, 0), "themeAsset rotation default 0")

    let fragment5 = Data("{\"shardFlickerEnabled\":false,\"trailColorMode\":\"gradient\",\"trailColor\":\"#FF00AA\",\"trailColorEnd\":\"#00FF00\",\"particleColorMode\":\"palette\",\"particleColor\":\"#112233\",\"particlePalette\":[\"#AABBCC\"]}".utf8)
    let decoded5 = try! JSONDecoder().decode(FXSettings.self, from: fragment5)
    expect(decoded5.shardFlickerEnabled == false, "shardFlickerEnabled decodes")
    expect(decoded5.trailColorMode == "gradient", "trailColorMode decodes")
    expect(decoded5.trailColor == "#FF00AA", "trailColor decodes")
    expect(decoded5.particleColorMode == ParticleColorMode.random.rawValue, "legacy palette mode becomes random")
    expect(decoded5.particlePalette.count == 1, "legacy particlePalette string array decodes")
    expect(decoded5.particlePalette[0].hex == "#AABBCC", "legacy palette hex is kept")
    expect(approx(decoded5.particlePalette[0].probability, 100), "legacy palette weight defaults to 100")
    let roundtrip5 = try! JSONDecoder().decode(FXSettings.self, from: try! JSONEncoder().encode(decoded5))
    expect(roundtrip5.trailColorEnd == "#00FF00", "trail colors round-trip")
    expect(roundtrip5.particleColorMode == "random", "palette mode round-trips as random")
    expect(roundtrip5.particlePalette[0].hex == "#AABBCC", "legacy palette hex round-trips")

    let fragmentPalettes = Data("{\"trailColorMode\":\"random\",\"trailPalette\":[{\"hex\":\"#FF0000\",\"probability\":25},{\"hex\":\"#00FF00\",\"probability\":75}],\"glowColorMode\":\"random\",\"glowPalette\":[{\"hex\":\"#0000FF\",\"probability\":100}],\"diskPalette\":[{\"hex\":\"#112233\",\"probability\":40}],\"ringPalette\":[{\"hex\":\"#445566\",\"probability\":60}]}".utf8)
    let decodedPalettes = try! JSONDecoder().decode(FXSettings.self, from: fragmentPalettes)
    expect(decodedPalettes.trailColorMode == TrailColorMode.random.rawValue, "trail random mode decodes")
    expect(decodedPalettes.trailPalette.count == 2, "trailPalette decodes")
    expect(approx(decodedPalettes.trailPalette[0].probability, 25), "trailPalette weight")
    expect(decodedPalettes.glowPalette[0].hex == "#0000FF", "glowPalette hex")
    expect(decodedPalettes.diskPalette[0].hex == "#112233", "diskPalette hex")
    expect(decodedPalettes.ringPalette[0].hex == "#445566", "ringPalette hex")
    let roundtripPalettes = try! JSONDecoder().decode(FXSettings.self, from: try! JSONEncoder().encode(decodedPalettes))
    expect(approx(roundtripPalettes.trailPalette[1].probability, 75), "trailPalette round-trips")

    let fragmentParts = Data("{\"glowColorMode\":\"gradient\",\"glowColor\":\"#112233\",\"diskLifetimeMs\":120,\"ringLifetimeMs\":900,\"clickShardLifetimeMs\":400,\"shardFlickerDuration\":0.4,\"shardFlickerFrequency\":8,\"particleColorMode\":\"gradient\",\"particleColorEnd\":\"#ABCDEF\",\"diskColorMode\":\"solid\",\"diskColor\":\"#FF0000\"}".utf8)
    let decodedParts = try! JSONDecoder().decode(FXSettings.self, from: fragmentParts)
    expect(decodedParts.glowColorMode == "gradient", "glowColorMode decodes")
    expect(approx(decodedParts.diskLifetimeMs, 120), "diskLifetimeMs decodes")
    expect(approx(decodedParts.ringLifetimeMs, 900), "ringLifetimeMs decodes")
    expect(approx(decodedParts.clickShardLifetimeMs, 400), "clickShardLifetimeMs decodes")
    expect(approx(decodedParts.shardFlickerFrequency, 8), "shardFlickerFrequency decodes")
    expect(decodedParts.particleColorMode == "gradient", "particle gradient mode decodes")
    expect(decodedParts.diskColor == "#FF0000", "diskColor decodes")
    let roundtripParts = try! JSONDecoder().decode(FXSettings.self, from: try! JSONEncoder().encode(decodedParts))
    expect(roundtripParts.glowColor == "#112233", "glow colors round-trip")
    expect(roundtripParts.particleColorEnd == "#ABCDEF", "particleColorEnd round-trips")
    expect(approx(decodedParts.trailHueSaturation, 0.15), "absent hue saturation keeps default")
    expect(approx(decodedParts.trailHueStride, 8), "absent hue stride keeps default")

    let fragmentHue = Data("{\"trailHueSaturation\":0.2,\"trailHueValue\":0.6,\"trailHueStride\":12,\"glowHueStride\":3,\"particleHueSaturation\":0.22}".utf8)
    let decodedHue = try! JSONDecoder().decode(FXSettings.self, from: fragmentHue)
    expect(approx(decodedHue.trailHueSaturation, 0.2), "trailHueSaturation decodes")
    expect(approx(decodedHue.trailHueValue, 0.6), "trailHueValue decodes")
    expect(approx(decodedHue.trailHueStride, 12), "trailHueStride decodes")
    expect(approx(decodedHue.glowHueStride, 3), "glowHueStride decodes")
    expect(approx(decodedHue.particleHueSaturation, 0.22), "particleHueSaturation decodes")
    expect(approx(decodedHue.glowHueSaturation, 0.15), "unset glow saturation keeps default")
    let roundtripHue = try! JSONDecoder().decode(FXSettings.self, from: try! JSONEncoder().encode(decodedHue))
    expect(approx(roundtripHue.trailHueStride, 12), "hue stride round-trips")

    let fragmentApps = Data(#"{"disabledApps":[{"bundleIdentifier":"com.apple.Safari","displayName":"Safari","path":"/Applications/Safari.app"}]}"#.utf8)
    let decodedApps = try! JSONDecoder().decode(FXSettings.self, from: fragmentApps)
    expect(decodedApps.disabledApps.count == 1, "disabledApps decodes")
    expect(decodedApps.disabledApps[0].bundleIdentifier == "com.apple.Safari", "disabledApp bundle id")
    expect(decodedApps.disabledApps[0].id == "com.apple.Safari", "disabledApp id is bundle id")

    let rotated = Data(#"{"themeAssets":[{"id":"r1","storedName":"r1.svg","displayName":"star","rotationDegrees":180}]}"#.utf8)
    let decodedRot = try! JSONDecoder().decode(FXSettings.self, from: rotated)
    expect(approx(decodedRot.themeAssets[0].rotationDegrees, 180), "theme rotation decodes")
    let roundtrip4 = try! JSONDecoder().decode(
        FXSettings.self,
        from: try! JSONEncoder().encode(decoded4)
    )
    expect(roundtrip4.themeAssets[0].displayName == "star", "themeAssets round-trip")
    expect(FXSettings().themeAssets.isEmpty, "default themeAssets is empty")

    // persistURL prefers an existing cwd settings.json. (Build the expected URL
    // the same way persistURL does — the cwd is /private/var/... while the
    // temp dir URL is /var/..., so a direct string comparison would differ.)
    try? "{}".write(to: settingsURL, atomically: true, encoding: .utf8)
    let expectedCwdURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("settings.json")
    expect(FXSettings.persistURL() == expectedCwdURL, "persistURL prefers existing cwd file")
}

func testThemeSampler() {
    let a = ThemeAsset(id: "a", storedName: "a.svg", displayName: "a", enabled: true, probability: 25, sizePercent: 250)
    let b = ThemeAsset(id: "b", storedName: "b.svg", displayName: "b", enabled: true, probability: 75, sizePercent: 100)
    let off = ThemeAsset(id: "off", storedName: "off.svg", displayName: "off", enabled: false, probability: 100, sizePercent: 100)
    let zero = ThemeAsset(id: "zero", storedName: "zero.svg", displayName: "zero", enabled: true, probability: 0, sizePercent: 50)

    expect(ThemeSampler.pickId(assets: [], roll: 0.5) == nil, "empty list falls back")
    expect(ThemeSampler.pickId(assets: [off, zero], roll: 0.1) == nil, "disabled and zero-weight fall back")
    expect(ThemeSampler.pickId(assets: [a, b], roll: 0) == "a", "roll 0 picks first weight")
    expect(ThemeSampler.pickId(assets: [a, b], roll: 0.2) == "a", "roll inside first weight")
    expect(ThemeSampler.pickId(assets: [a, b], roll: 0.3) == "b", "roll into second weight")
    expect(ThemeSampler.pickId(assets: [off, a, b], roll: 0.2) == "a", "disabled assets are skipped")
}

func testThemeLibraryAndSpawn() {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ba-themes-\(UUID().uuidString)")
    ThemeLibrary.directoryOverride = tmp
    defer {
        ThemeLibrary.directoryOverride = nil
        try? FileManager.default.removeItem(at: tmp)
    }

    let svg = tmp.appendingPathComponent("dot.svg")
    try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    let svgText = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\"><rect width=\"16\" height=\"16\" fill=\"#ff0000\"/></svg>"
    try? svgText.write(to: svg, atomically: true, encoding: .utf8)

    let added = ThemeLibrary.importSVGs(from: [svg, tmp.appendingPathComponent("nope.png")])
    expect(added.count == 1, "only SVG files import")
    expect(FileManager.default.fileExists(atPath: ThemeLibrary.fileURL(for: added[0]).path), "copied into themes dir")
    expect(SVGRasterizer.cgImage(url: ThemeLibrary.fileURL(for: added[0])) != nil, "SVG rasterizes to a bitmap")

    let oldCwd = FileManager.default.currentDirectoryPath
    FileManager.default.changeCurrentDirectoryPath(tmp.path)
    defer { FileManager.default.changeCurrentDirectoryPath(oldCwd) }
    let store = SettingsStore()
    store.addThemeAssets(from: [svg])
    expect(store.model.themeAssets.count >= 1, "store appends imported assets")
    let importedId = store.model.themeAssets[0].id
    store.themeBinding(importedId, \.probability).wrappedValue = 40
    expect(approx(store.model.themeAssets[0].probability, 40), "theme probability writes through")
    store.themeBinding(importedId, \.sizePercent).wrappedValue = 300
    expect(approx(store.model.themeAssets[0].sizePercent, 300), "theme size writes through")
    store.themeBinding(importedId, \.enabled).wrappedValue = false
    expect(store.model.themeAssets[0].enabled == false, "theme enabled writes through")
    store.themeBinding(importedId, \.rotationDegrees).wrappedValue = 90
    expect(approx(store.model.themeAssets[0].rotationDegrees, 90), "theme rotation writes through")

    let ps = ParticleSystem()
    ps.setViewportHeight(1080)
    ps.settings.themeAssets = [
        ThemeAsset(id: "star", storedName: "star.svg", displayName: "star", enabled: true, probability: 100, sizePercent: 100)
    ]
    ps.themePickRoll = { 0.1 }
    ps.addClick(at: SIMD2(10, 10))
    ps.update(now: 1000)
    expect(ps.shards.allSatisfy { $0.themeId == "star" }, "enabled SVG replaces triangle shards")

    ps.clear()
    ps.settings.themeAssets[0].enabled = false
    ps.addClick(at: SIMD2(10, 10))
    ps.update(now: 2000)
    expect(ps.shards.allSatisfy { $0.themeId == nil }, "all disabled falls back to triangle")

    store.removeThemeAsset(id: importedId)
    expect(store.model.themeAssets.allSatisfy { $0.id != importedId }, "remove drops the asset")
}

func testBloomCompositeVisibleOnWhite() {
    let n = SIMD3<Float>(0.15, 0.25, 0.55)
    let coverage: Float = 0.4
    let white = SIMD3<Float>(repeating: 1)
    let black = SIMD3<Float>(repeating: 0)

    let halo = BloomComposite.haloOverlay(normalizedEnergy: n, coverage: coverage)
    expect(halo.w > 0.2, "bloom halo writes visible alpha")

    let onWhite = BloomComposite.over(desktop: white, overlay: halo)
    let whiteLum = onWhite.x * 0.2126 + onWhite.y * 0.7152 + onWhite.z * 0.0722
    expect(onWhite.z > onWhite.x + 0.02, "halo on white keeps a cyan tint")
    expect(whiteLum > 0.7, "halo on white does not collapse to a muddy dark sheet")
    expect(whiteLum < 0.99, "halo on white is not washed out to white")

    let onBlack = BloomComposite.over(desktop: black, overlay: halo)
    expect(onBlack.z > 0.05, "halo still visible on black")
    expect(onBlack.z > onBlack.x, "halo on black stays cyan, not navy")

    expect(ShaderSource.source.contains("float4(n * a, a)"), "bloom_add_fragment uses src-over alpha")
    expect(ShaderSource.source.contains("mix(n, tint, bloomTintMix)"), "bloom tint mix is a shader uniform")
    expect(approx(EffectColoring.bloomTintMix(mode: "original"), 0.45), "original glow keeps mix 0.45")
    expect(approx(EffectColoring.bloomTintMix(mode: "randomHue"), 0), "sampled glow keeps HDR scene colors")
    expect(ShaderSource.source.contains("bloomInner"), "bloom inner tint is a shader uniform")
    expect(!ShaderSource.source.contains("desktopVisibleTint"), "window fragments keep original rendering")

    let redInner = SIMD3<Float>(1, 0.1, 0.1)
    let redHalo = BloomComposite.haloOverlay(normalizedEnergy: n, coverage: coverage, inner: redInner, outer: redInner)
    let redOnBlack = BloomComposite.over(desktop: black, overlay: redHalo)
    expect(redOnBlack.x > redOnBlack.z, "custom glow tint reaches the overlay")
}

func testEffectColoring() {
    expect(ColorHex.parse("#FF0000") == SIMD3(1, 0, 0), "parse red")
    expect(ColorHex.string(SIMD3(0, 1, 0)) == "#00FF00", "format green")
    expect(ColorHex.bytes255("#00A0FF").z == 255, "trail default blue is 255")
    expect(ColorHex.normalize("#0af") == "#00AAFF", "normalize 3-digit hex")
    expect(ColorHex.normalize("00a0ff") == "#00A0FF", "normalize 6-digit without hash")
    expect(ColorHex.normalize("not-a-color") == nil, "normalize rejects junk")
    expect(ColorHex.parse("#0AF") == ColorHex.parse("#00AAFF"), "3-digit parse matches expanded")

    expect(EffectColoring.shardTint(mode: "original", colorHex: "#FF0000", palette: [], roll: 0.2) == nil, "original mode has no tint")
    let single = EffectColoring.shardTint(mode: "single", colorHex: "#FF0000", palette: [], roll: 0.2)
    expect(single != nil && approx(single!.x, 255), "single mode uses the picked color")
    let green = [WeightedColor(hex: "#00FF00", probability: 100)]
    let fromSet = EffectColoring.shardTint(mode: "palette", colorHex: "#000000", palette: green, roll: 0.1)
    expect(fromSet != nil && approx(fromSet!.y, 255), "legacy palette mode picks a set color")
    let fromRandom = EffectColoring.shardTint(mode: "random", colorHex: "#000000", palette: green, roll: 0.1)
    expect(fromRandom != nil && approx(fromRandom!.y, 255), "random mode picks a set color")
    expect(EffectColoring.shardTint(mode: "random", colorHex: "#FF0000", palette: [], roll: 0.1) == nil, "empty palette falls back")

    expect(EffectColoring.shardAlpha(progress: 0.4, flicker: true) < 0.5, "original flicker dips")
    expect(EffectColoring.shardAlpha(progress: 0.4, flicker: false) > 0.5, "steady fade stays opaque at mid-life")
    expect(
        EffectColoring.shardAlpha(progress: 0.4, flicker: true, duration: 0.565, frequency: 1) > 0.5,
        "frequency 1 has not dipped yet at progress 0.4"
    )
    expect(
        EffectColoring.shardAlpha(progress: 0.15, flicker: true, duration: 0.2, frequency: 3) == 1,
        "short sparkle window still holds the intro"
    )

    let glow = EffectColoring.bloomTints(mode: "original", startHex: "#FF0000", endHex: "#00FF00")
    expect(approx(glow.inner.x, 0.6) && approx(glow.inner.z, 1), "original glow tint is cyan")
    let glowSolid = EffectColoring.bloomTints(mode: "solid", startHex: "#FF0000", endHex: "#00FF00")
    expect(approx(glowSolid.inner.x, 1) && approx(glowSolid.outer.x, 1), "solid glow uses start for inner and outer")

    let mixed = [
        WeightedColor(hex: "#FF0000", probability: 25),
        WeightedColor(hex: "#00FF00", probability: 75)
    ]
    expect(WeightedColorSampler.pickHex([], roll: 0.5) == nil, "empty weighted list falls back")
    expect(
        WeightedColorSampler.pickHex([WeightedColor(hex: "#FF0000", probability: 0)], roll: 0.1) == nil,
        "zero-weight entries are skipped"
    )
    expect(WeightedColorSampler.pickHex(mixed, roll: 0) == "#FF0000", "roll 0 picks first weight")
    expect(WeightedColorSampler.pickHex(mixed, roll: 0.2) == "#FF0000", "roll inside first weight")
    expect(WeightedColorSampler.pickHex(mixed, roll: 0.3) == "#00FF00", "roll into second weight")
    expect(EffectColoring.isRandomMode("random"), "random is a random mode")
    expect(EffectColoring.isRandomMode("palette"), "legacy palette is a random mode")
    expect(!EffectColoring.isRandomMode("solid"), "solid is not a random mode")
    let picked = EffectColoring.pickedTint(mode: "random", palette: mixed, roll: 0.3)
    expect(picked != nil && approx(picked!.y, 255), "pickedTint uses the weighted hex")
    expect(EffectColoring.pickedTint(mode: "solid", palette: mixed, roll: 0.3) == nil, "pickedTint ignores non-random modes")
    expect(EffectColoring.isRandomHueMode("randomHue"), "randomHue is recognized")
    expect(EffectColoring.isSampledMode("randomHue"), "randomHue is a sampled mode")
    expect(EffectColoring.isSampledMode("random"), "weighted random is a sampled mode")
    let hueRed = EffectColoring.pickedTint(mode: "randomHue", palette: [], roll: 0, saturation: 0.72, value: 1)
    expect(hueRed != nil && approx(hueRed!.x, 255, 1), "randomHue roll 0 is red at full sat")
    let hueCyan = EffectColoring.hsvBytes(h: 0.499, s: 0.72, v: 1)
    let rgbMid = (hueRed! + hueCyan) * 0.5
    expect(
        approx(rgbMid.x, rgbMid.y, 20) && approx(rgbMid.y, rgbMid.z, 20),
        "RGB lerp of opposite hues collapses toward gray"
    )
    let hueMid = EffectColoring.lerpHueBytes(hueRed!, hueCyan, t: 0.5)
    expect(hueMid.y > hueMid.x + 40 && hueMid.y > hueMid.z + 40, "hue lerp of red→cyan stays saturated")
    expect(EffectColoring.hueGradientSteps(hueRed!, hueCyan) >= 8, "opposite hues subdivide the trail segment")
    expect(EffectColoring.hueGradientSteps(hueRed!, hueRed!) == 1, "identical hues stay one quad")
    let softRed = EffectColoring.pickedTint(mode: "randomHue", palette: [], roll: 0)
    expect(softRed != nil && approx(softRed!.x, 255, 1), "default randomHue value is full")
    expect(approx(softRed!.y, 216.75, 1), "default randomHue s=0.15 v=1.00")
    let dim = EffectColoring.pickedTint(mode: "randomHue", palette: [], roll: 0, saturation: 0.2, value: 0.5)
    expect(dim != nil && approx(dim!.x, 127.5, 1), "pickedTint honors saturation and value")

    var stride = HueStrideState(stride: 4)
    var rolls: [Float] = [0, 0.4]
    let take = { () -> Float in
        rolls.isEmpty ? 0 : rolls.removeFirst()
    }
    let s0 = stride.nextHue(roll: take)
    let s1 = stride.nextHue(roll: take)
    let s2 = stride.nextHue(roll: take)
    expect(approx(s0, 0), "hue stride starts at the first roll")
    expect(approx(s1, 0.1, 0.001), "hue stride lerps 1/4 of the way")
    expect(approx(s2, 0.2, 0.001), "hue stride lerps 2/4 of the way")
    var jump = HueStrideState(stride: 1)
    expect(approx(jump.nextHue(roll: { 0 }), 0), "stride 1 first point uses the roll")
    expect(approx(jump.nextHue(roll: { 0.5 }), 0.5), "stride 1 can jump to a distant hue")
    expect(HueStrideState.clampedStride(0) == 1, "hue stride min is 1")
    expect(HueStrideState.clampedStride(99) == 99, "hue stride 99 stays in range")
    expect(HueStrideState.clampedStride(2000) == 1000, "hue stride max is 1000")
    expect(approx(EffectColoring.wrapHue(1.1), 0.1, 0.0001), "wrapHue folds past 1")

    let straight = TrailRibbonGeometry.miterOffset(incoming: SIMD2(1, 0), outgoing: SIMD2(1, 0))
    expect(approx(straight.x, 0) && approx(straight.y, 1), "straight miter is the side normal")
    let turn = TrailRibbonGeometry.miterOffset(incoming: SIMD2(1, 0), outgoing: SIMD2(0, 1))
    expect(approx(simd_length(turn), 1.4142135, 0.01), "90-degree miter keeps ribbon width")
    let hairpin = TrailRibbonGeometry.miterOffset(incoming: SIMD2(1, 0), outgoing: SIMD2(-1, 0.2))
    expect(
        simd_length(hairpin) <= TrailRibbonGeometry.miterLimit + 0.01,
        "sharp turn clamps the miter so the ribbon does not invert"
    )
    expect(TrailRibbonGeometry.sliceCount(length: 12, hueSteps: 1, halfWidth: 6) == 1, "short segment stays one step")
    expect(TrailRibbonGeometry.sliceCount(length: 200, hueSteps: 1, halfWidth: 6) > 8, "long segment is subdivided")
    expect(TrailRibbonGeometry.sliceCount(length: 20, hueSteps: 8, halfWidth: 6) == 8, "hue steps still win on a short segment")
    expect(
        approx(TrailRibbonGeometry.scaledHalfWidth(ageFade: 1, halfWidth: 2.7), 2.7),
        "full-age ribbon keeps its designed width"
    )
    expect(
        TrailRibbonGeometry.scaledHalfWidth(ageFade: 0.05, halfWidth: 2.7) >= TrailRibbonGeometry.minHalfWidth - 0.001,
        "dying tail stays at least 1pt wide so it does not rasterize as dots"
    )
    expect(
        TrailRibbonGeometry.scaledHalfWidth(ageFade: 0, halfWidth: 2.7) == 0,
        "expired points have no width"
    )
}

func testDisabledApps() {
    let safari = DisabledApp(
        bundleIdentifier: "com.apple.Safari",
        displayName: "Safari",
        path: "/Applications/Safari.app"
    )
    expect(
        !DisabledAppMatcher.isBlocked(
            listed: [],
            running: [(bundleIdentifier: "com.apple.Safari", path: nil)]
        ),
        "empty list never blocks"
    )
    expect(
        DisabledAppMatcher.isBlocked(
            listed: [safari],
            running: [(bundleIdentifier: "com.apple.Safari", path: nil)]
        ),
        "bundle id match blocks"
    )
    expect(
        !DisabledAppMatcher.isBlocked(
            listed: [safari],
            running: [(bundleIdentifier: "com.apple.finder", path: nil)]
        ),
        "other bundle does not block"
    )
    expect(
        DisabledAppMatcher.isBlocked(
            listed: [safari],
            running: [(bundleIdentifier: nil, path: "/Applications/Safari.app")]
        ),
        "path match blocks when bundle id is missing"
    )

    let dropData = URL(fileURLWithPath: "/Applications/Safari.app").dataRepresentation
    let dropped = DisabledAppResolver.url(fromDropItem: dropData)
    expect(dropped?.path.hasSuffix("Safari.app") == true, "drop item Data becomes a file URL")

    let candidates = [
        URL(fileURLWithPath: "/Applications/Safari.app"),
        URL(fileURLWithPath: "/System/Applications/Calculator.app"),
        URL(fileURLWithPath: "/System/Cryptexes/App/System/Applications/Calculator.app")
    ]
    if let url = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
        let app = DisabledAppResolver.from(url: url)
        expect(app != nil, "resolver reads a real .app")
        expect(!(app?.bundleIdentifier.isEmpty ?? true), "resolver gets a bundle id")
        expect(app?.displayName.isEmpty == false, "resolver gets a display name")
    }
    expect(
        DisabledAppResolver.from(url: URL(fileURLWithPath: "/tmp/not-an-app.txt")) == nil,
        "non-app drop is ignored"
    )
}

func testClickButtonColorAndHoldFeatures() {
    // 1. FXSettings defaults, partial decode, clamping, and round-trip.
    let defaults = FXSettings()
    expect(!defaults.holdParticlesEnabled, "default holdParticlesEnabled = false")
    expect(approx(defaults.holdParticlesRate, 1.0), "default holdParticlesRate = 1.0")
    expect(!defaults.shardsOnlyWhenHolding, "default shardsOnlyWhenHolding = false")
    expect(defaults.rightClickColor.action == ClickButtonAction.sameAsLeft.rawValue, "default right click sameAsLeft")
    expect(defaults.middleClickColor.action == ClickButtonAction.sameAsLeft.rawValue, "default middle click sameAsLeft")
    expect(!defaults.rightClickColor.offsetApplyToParticles, "default offsetApplyToParticles = false")
    expect(!defaults.rightClickColor.offsetApplyToTrail, "default offsetApplyToTrail = false")

    let fragment = Data(#"""
    {
      "holdParticlesEnabled": true,
      "holdParticlesRate": 8.5,
      "shardsOnlyWhenHolding": true,
      "trailBrightness": 2.4,
      "rightClickColor": {
        "action": "customColor",
        "colorMode": "offset",
        "hueOffset": 210,
        "saturationOffset": -1.5,
        "valueOffset": 0.4,
        "offsetApplyToParticles": true,
        "offsetApplyToTrail": true
      },
      "middleClickColor": {
        "action": "customColor",
        "colorMode": "solid",
        "color": "#ff8800"
      }
    }
    """#.utf8)
    let decoded = try! JSONDecoder().decode(FXSettings.self, from: fragment)
    expect(decoded.holdParticlesEnabled, "holdParticlesEnabled decodes")
    expect(approx(decoded.holdParticlesRate, 5.0), "holdParticlesRate clamps to max 5.0")
    expect(decoded.shardsOnlyWhenHolding, "shardsOnlyWhenHolding decodes")
    expect(approx(decoded.trailBrightness, 2.4), "trailBrightness decodes")
    expect(decoded.rightClickColor.isCustomColor, "rightClickColor customColor decodes")
    expect(decoded.rightClickColor.resolvedMode == .offset, "rightClickColor offset mode decodes")
    expect(approx(decoded.rightClickColor.hueOffset, 180), "hueOffset clamps to 180")
    expect(approx(decoded.rightClickColor.saturationOffset, -1), "saturationOffset clamps to -1")
    expect(approx(decoded.rightClickColor.valueOffset, 0.4), "valueOffset decodes")
    expect(decoded.rightClickColor.offsetApplyToParticles, "offsetApplyToParticles decodes")
    expect(decoded.rightClickColor.offsetApplyToTrail, "offsetApplyToTrail decodes")
    expect(decoded.middleClickColor.color == "#FF8800", "middleClickColor normalizes hex")
    let roundtrip = try! JSONDecoder().decode(FXSettings.self, from: try! JSONEncoder().encode(decoded))
    expect(approx(roundtrip.trailBrightness, 2.4), "trailBrightness round-trips")
    expect(roundtrip.rightClickColor == decoded.rightClickColor, "rightClickColor round-trips")
    expect(roundtrip.middleClickColor == decoded.middleClickColor, "middleClickColor round-trips")

    // 2. HSV offset math (identity, hue wrap, saturation/value clamp, coexistence).
    let baseRed = SIMD3<Float>(255, 0, 0)
    expect(EffectColoring.applyHSVOffset(baseRed, hueDegrees: 0, saturationDelta: 0, valueDelta: 0) == baseRed, "zero HSV offset is identity")
    let shiftedBlue = EffectColoring.applyHSVOffset(baseRed, hueDegrees: -120, saturationDelta: 0, valueDelta: 0)
    expect(shiftedBlue.z > 250 && shiftedBlue.x < 5 && shiftedBlue.y < 5, "hue -120 wraps red to blue")
    let coexisted = EffectColoring.applyHSVOffset(SIMD3<Float>(200, 100, 100), hueDegrees: 120, saturationDelta: -0.25, valueDelta: 0.5)
    let coexistedHSV = EffectColoring.hsv(of: coexisted)
    expect(approx(coexistedHSV.h, 1.0 / 3.0, 0.02), "coexisting hue offset shifts red toward green")
    expect(approx(coexistedHSV.s, 0.25, 0.02), "coexisting saturation offset adjusts saturation")
    expect(approx(coexistedHSV.v, 1.0, 0.02), "coexisting value offset clamps to 1.0")

    // 3. Renderer button color resolution.
    let leftColor = SIMD3<Float>(255, 0, 0)
    let original = SIMD3<Float>(0, 160, 255)
    let sameCache = Renderer.ButtonColorCache.from(ClickButtonColorConfig(action: ClickButtonAction.sameAsLeft.rawValue))
    expect(
        Renderer.resolveButtonColor(button: .right, progress: 0.5, original: original, leftColor: leftColor, sampledTint: nil, cache: sameCache) == leftColor,
        "sameAsLeft returns leftColor"
    )
    let solidCache = Renderer.ButtonColorCache.from(ClickButtonColorConfig(action: ClickButtonAction.customColor.rawValue, colorMode: ClickOverrideColorMode.solid.rawValue, color: "#00FF00"))
    expect(
        Renderer.resolveButtonColor(button: .right, progress: 0.5, original: original, leftColor: leftColor, sampledTint: nil, cache: solidCache) == SIMD3<Float>(0, 255, 0),
        "custom solid overrides right click"
    )
    let gradCache = Renderer.ButtonColorCache.from(ClickButtonColorConfig(action: ClickButtonAction.customColor.rawValue, colorMode: ClickOverrideColorMode.gradient.rawValue, color: "#000000", colorEnd: "#FFFFFF"))
    let midGrad = Renderer.resolveButtonColor(button: .middle, progress: 0.5, original: original, leftColor: leftColor, sampledTint: nil, cache: gradCache)
    expect(approx(midGrad.x, 127.5, 0.1) && approx(midGrad.y, 127.5, 0.1), "custom gradient interpolates")
    let offsetCache = Renderer.ButtonColorCache.from(ClickButtonColorConfig(action: ClickButtonAction.customColor.rawValue, colorMode: ClickOverrideColorMode.offset.rawValue, hueOffset: 120))
    let offsetResolved = Renderer.resolveButtonColor(button: .right, progress: 0.5, original: original, leftColor: leftColor, sampledTint: nil, cache: offsetCache)
    expect(offsetResolved.y > 250 && offsetResolved.x < 5, "offset mode shifts leftColor")
    let offsetParticleOff = Renderer.resolveButtonColor(button: .right, progress: 0.5, original: original, leftColor: leftColor, sampledTint: nil, cache: offsetCache, isParticle: true)
    expect(offsetParticleOff == leftColor, "offset mode skips particles when offsetApplyToParticles is false")
    let offsetAllCache = Renderer.ButtonColorCache.from(
        ClickButtonColorConfig(
            action: ClickButtonAction.customColor.rawValue,
            colorMode: ClickOverrideColorMode.offset.rawValue,
            hueOffset: 120,
            offsetApplyToParticles: true,
            offsetApplyToTrail: true
        )
    )
    let offsetParticleOn = Renderer.resolveButtonColor(button: .right, progress: 0.5, original: original, leftColor: leftColor, sampledTint: nil, cache: offsetAllCache, isParticle: true)
    expect(offsetParticleOn.y > 250 && offsetParticleOn.x < 5, "offset mode applies to particles when offsetApplyToParticles is true")
    expect(
        Renderer.resolveTrailButtonColor(button: .right, baseBytes: leftColor, cache: offsetCache) == leftColor,
        "offset mode skips trail when offsetApplyToTrail is false"
    )
    let offsetTrailOn = Renderer.resolveTrailButtonColor(button: .right, baseBytes: leftColor, cache: offsetAllCache)
    expect(offsetTrailOn.y > 250 && offsetTrailOn.x < 5, "offset mode shifts trail when offsetApplyToTrail is true")

    // Trail button recording and continuous transition across button switch.
    let psTrailBtn = ParticleSystem()
    psTrailBtn.setViewportHeight(1080)
    psTrailBtn.addPointerSample(at: SIMD2(0, 0), emitTrail: true, emitShards: false, button: .left)
    psTrailBtn.addPointerSample(at: SIMD2(120, 0), emitTrail: true, emitShards: false, button: .right)
    expect(psTrailBtn.trail.first?.button == .left, "initial trail point records left button")
    expect(psTrailBtn.trail.last?.button == .right, "switched trail point records right button")
    expect(psTrailBtn.trail.count > 2, "multi-step jump stays in one continuous trail array")
    expect(
        psTrailBtn.trail[1].transitionFromButton == .left,
        "intermediate fill vertex records transitionFromButton for smooth blend"
    )

    // 4. ParticleSystem.addPointerSample 4 combinations of (emitTrail, emitShards).
    func runSampleCombo(emitTrail: Bool, emitShards: Bool) -> (trail: Int, shards: Int) {
        let p = ParticleSystem()
        p.setViewportHeight(1080)
        p.addPointerSample(at: SIMD2(0, 0), emitTrail: emitTrail, emitShards: emitShards)
        p.addPointerSample(at: SIMD2(300, 0), emitTrail: emitTrail, emitShards: emitShards)
        return (p.trail.count, p.shards.count)
    }
    let comboTT = runSampleCombo(emitTrail: true, emitShards: true)
    expect(comboTT.trail > 1 && comboTT.shards > 0, "emitTrail=true, emitShards=true emits both")
    let comboTF = runSampleCombo(emitTrail: true, emitShards: false)
    expect(comboTF.trail > 1 && comboTF.shards == 0, "emitTrail=true, emitShards=false emits trail only")
    let comboFT = runSampleCombo(emitTrail: false, emitShards: true)
    expect(comboFT.trail == 0 && comboFT.shards > 0, "emitTrail=false, emitShards=true emits shards only")
    let comboFF = runSampleCombo(emitTrail: false, emitShards: false)
    expect(comboFF.trail == 0 && comboFF.shards == 0, "emitTrail=false, emitShards=false emits neither")

    // 5. ParticleSystem.updateHoldShards (disabled, rate 0, rate 1, rate 5, maxCount cap, resetHoldState).
    let psHold = ParticleSystem()
    psHold.setViewportHeight(1080)
    psHold.settings.holdParticlesEnabled = false
    psHold.updateHoldShards(at: SIMD2(100, 100), button: .left, now: 1.0)
    psHold.updateHoldShards(at: SIMD2(100, 100), button: .left, now: 1.5)
    expect(psHold.shards.isEmpty, "hold shards disabled emits nothing")

    psHold.settings.holdParticlesEnabled = true
    psHold.settings.holdParticlesRate = 0
    psHold.updateHoldShards(at: SIMD2(100, 100), button: .left, now: 2.0)
    psHold.updateHoldShards(at: SIMD2(100, 100), button: .left, now: 2.1)
    expect(psHold.shards.isEmpty, "hold shards rate=0 emits nothing")

    psHold.settings.holdParticlesRate = 1.0
    psHold.updateHoldShards(at: SIMD2(100, 100), button: .left, now: 3.0)
    expect(psHold.shards.isEmpty, "first hold sample primes timer without burst")
    for step in 1...16 {
        psHold.updateHoldShards(at: SIMD2(100, 100), button: .left, now: 3.0 + Double(step) * 0.0625)
    }
    expect(psHold.shards.count == 12, "rate 1.0 emits 12 shards over 1.0s")

    let psFast = ParticleSystem()
    psFast.setViewportHeight(1080)
    psFast.settings.holdParticlesEnabled = true
    psFast.settings.holdParticlesRate = 5.0
    psFast.updateHoldShards(at: SIMD2(50, 50), button: .right, now: 10.0)
    for step in 1...50 {
        psFast.updateHoldShards(at: SIMD2(50, 50), button: .right, now: 10.0 + Double(step) * 0.1)
    }
    expect(psFast.shards.count == BAEffect.shards.maxCount, "hold shards cap at BAEffect.shards.maxCount")
    expect(psFast.shards.allSatisfy { $0.button == .right }, "hold shards preserve button")
    psFast.resetHoldState()
    psFast.shards.removeAll()
    psFast.updateHoldShards(at: SIMD2(50, 50), button: .left, now: 20.0)
    expect(psFast.shards.isEmpty, "resetHoldState clears accumulator and primes cleanly")

    // 6. addClick(at:button:) propagates button and custom color sampling.
    let psBtn = ParticleSystem()
    psBtn.setViewportHeight(1080)
    psBtn.colorRoll = { 0.25 }
    psBtn.settings.rightClickColor = ClickButtonColorConfig(
        action: ClickButtonAction.customColor.rawValue,
        colorMode: ClickOverrideColorMode.random.rawValue,
        palette: [WeightedColor(hex: "#123456", probability: 100)]
    )
    psBtn.settings.middleClickColor = ClickButtonColorConfig(
        action: ClickButtonAction.customColor.rawValue,
        colorMode: ClickOverrideColorMode.offset.rawValue,
        hueOffset: 90
    )
    psBtn.settings.particleColorMode = ParticleColorMode.single.rawValue
    psBtn.settings.particleColor = "#FF0000"
    psBtn.addClick(at: SIMD2(10, 10), button: .right)
    psBtn.addClick(at: SIMD2(20, 20), button: .middle)
    psBtn.update(now: 100)
    expect(psBtn.bursts.count == 2, "both right and middle bursts spawned")
    expect(psBtn.bursts[0].button == .right && psBtn.bursts[0].diskTint == ColorHex.bytes255("#123456"), "right click custom random samples custom palette")
    expect(psBtn.bursts[1].button == .middle, "middle click preserves button")
    expect(psBtn.shards.last?.button == .middle && psBtn.shards.last?.tint == ColorHex.bytes255("#FF0000"), "offset mode keeps left-click base tint for renderer offset")

    // 7. SettingsStore.trailOnlyWhenHoldingBinding() inverts trailAlwaysVisible.
    let store = SettingsStore()
    let prev = store.model.trailAlwaysVisible
    expect(store.trailOnlyWhenHoldingBinding().wrappedValue == !prev, "trailOnlyWhenHoldingBinding reads inverse")
    store.trailOnlyWhenHoldingBinding().wrappedValue = true
    expect(store.model.trailAlwaysVisible == false, "setting trailOnlyWhenHolding=true sets trailAlwaysVisible=false")
    store.trailOnlyWhenHoldingBinding().wrappedValue = false
    expect(store.model.trailAlwaysVisible == true, "setting trailOnlyWhenHolding=false sets trailAlwaysVisible=true")
}

func testClickShardSpreadAndLifetime() {
    let defaults = FXSettings()
    expect(approx(defaults.clickShardSpreadScale, 1.0), "default clickShardSpreadScale = 1.0")

    let clampedJSON = Data(#"{"clickShardSpreadScale":-1.5}"#.utf8)
    let decoded = try! JSONDecoder().decode(FXSettings.self, from: clampedJSON)
    expect(approx(decoded.clickShardSpreadScale, 0.0), "clickShardSpreadScale clamps to min 0")

    let clampedMaxJSON = Data(#"{"clickShardSpreadScale":9.0}"#.utf8)
    let decodedMax = try! JSONDecoder().decode(FXSettings.self, from: clampedMaxJSON)
    expect(approx(decodedMax.clickShardSpreadScale, 4.0), "clickShardSpreadScale clamps to max 4")

    let roundtrip = try! JSONDecoder().decode(FXSettings.self, from: try! JSONEncoder().encode(decodedMax))
    expect(approx(roundtrip.clickShardSpreadScale, 4.0), "spread round-trip")

    let legacyJSON = Data(#"{"clickShardSpeedScale":2.5,"clickShardSpreadScale":2.0}"#.utf8)
    let legacyDecoded = try! JSONDecoder().decode(FXSettings.self, from: legacyJSON)
    expect(approx(legacyDecoded.clickShardSpreadScale, 2.0), "legacy JSON containing clickShardSpeedScale decodes cleanly")

    let origin = SIMD2<Float>(500, 500)
    let defaultRadius = BAEffect.shards.clickRadius
    let referenceLifetimeSec = Float(FXSettings.defaultClickShardLifetimeMs / 1000)

    // spread = 0 keeps click shards at default spawn radius and prevents outward travel.
    let psZeroSpread = ParticleSystem()
    psZeroSpread.setViewportHeight(1080)
    psZeroSpread.settings.shardScale = 1.0
    psZeroSpread.settings.clickShardSpreadScale = 0
    psZeroSpread.addClick(at: origin)
    psZeroSpread.update(now: 100.0)
    expect(
        psZeroSpread.shards.allSatisfy { approx(simd_distance($0.position, origin), defaultRadius, 0.05) },
        "spread=0 spawns at default clickRadius"
    )
    for step in 1...10 {
        psZeroSpread.update(now: 100.0 + Double(step) * 0.016)
    }
    expect(
        psZeroSpread.shards.allSatisfy { approx(simd_distance($0.position, origin), defaultRadius, 0.05) },
        "spread=0 keeps click shards at initial radius without outward travel"
    )

    // spread = 3 spawns at default radius and reaches a further endpoint than spread = 1.
    let psWideSpread = ParticleSystem()
    psWideSpread.setViewportHeight(1080)
    psWideSpread.settings.shardScale = 1.0
    psWideSpread.settings.clickShardSpreadScale = 3.0
    psWideSpread.addClick(at: origin)
    psWideSpread.update(now: 100.0)
    expect(
        psWideSpread.shards.allSatisfy { approx(simd_distance($0.position, origin), defaultRadius, 0.05) },
        "spread=3 spawns at default clickRadius"
    )
    for step in 1...20 {
        psWideSpread.update(now: 100.0 + Double(step) * 0.016)
    }
    let minExpectedWideDistance = defaultRadius + BAEffect.shards.clickSpeedMin * 3.0 * Float(20 * 0.016) * 0.85
    expect(
        psWideSpread.shards.allSatisfy { simd_distance($0.position, origin) >= minExpectedWideDistance },
        "spread=3 scales outward endpoint distance"
    )

    // Orthogonal clickShardLifetimeMs & clickShardSpreadScale:
    // Short lifetime (200ms) moves faster to cover the same spread=1 travel distance,
    // expires around ~200ms, while long lifetime (1300ms) moves slower and travels the same total distance.
    let psShortLife = ParticleSystem()
    psShortLife.setViewportHeight(1080)
    psShortLife.settings.shardScale = 1.0
    psShortLife.settings.clickShardSpreadScale = 1.0
    psShortLife.settings.clickShardLifetimeMs = 200
    psShortLife.addClick(at: origin)
    psShortLife.update(now: 200.0)

    let psLongLife = ParticleSystem()
    psLongLife.setViewportHeight(1080)
    psLongLife.settings.shardScale = 1.0
    psLongLife.settings.clickShardSpreadScale = 1.0
    psLongLife.settings.clickShardLifetimeMs = 1300
    psLongLife.addClick(at: origin)
    psLongLife.update(now: 200.0)

    let shortAvgSpeed = psShortLife.shards.map { simd_length($0.velocity) }.reduce(0, +) / Float(psShortLife.shards.count)
    let longAvgSpeed = psLongLife.shards.map { simd_length($0.velocity) }.reduce(0, +) / Float(psLongLife.shards.count)
    expect(shortAvgSpeed > longAvgSpeed * 4.0, "shorter clickShardLifetimeMs increases outward speed for the same spread")

    let minTravel = BAEffect.shards.clickSpeedMin * referenceLifetimeSec - 0.1
    let maxTravel = BAEffect.shards.clickSpeedMax * referenceLifetimeSec + 0.1
    expect(
        psShortLife.shards.allSatisfy {
            let total = simd_length($0.velocity) * Float($0.lifetimeMs / 1000)
            return total >= minTravel && total <= maxTravel
        },
        "200ms click shards travel the default spread distance over their lifetime"
    )
    expect(
        psLongLife.shards.allSatisfy {
            let total = simd_length($0.velocity) * Float($0.lifetimeMs / 1000)
            return total >= minTravel && total <= maxTravel
        },
        "1300ms click shards travel the same default spread distance over their lifetime"
    )

    for step in 1...16 {
        let t = 200.0 + Double(step) * 0.016
        psShortLife.update(now: t)
        psLongLife.update(now: t)
    }
    expect(psShortLife.shards.isEmpty, "200ms click shards expire by 256ms")
    expect(!psLongLife.shards.isEmpty, "1300ms click shards remain alive at 256ms")

    // Trail shards are unaffected by click spread controls.
    let psTrail = ParticleSystem()
    psTrail.setViewportHeight(1080)
    psTrail.settings.clickShardSpreadScale = 0
    psTrail.addPointerSample(at: SIMD2(0, 0), emitTrail: true, emitShards: true)
    psTrail.addPointerSample(at: SIMD2(300, 0), emitTrail: true, emitShards: true)
    expect(!psTrail.shards.isEmpty, "trail shards spawn even when click spread = 0")
}

func testPerformanceRefactorPipelinesAndMonitors() {
    expect(MemoryLayout<TexturedVertex>.stride == 32, "TexturedVertex stride compacted to 32 bytes")

    // PID-diffing capture process scan (two back-to-back scans exercise cache warm-up + reuse).
    let scMonitor = ScreenshotUIMonitor()
    let scan1 = scMonitor.scanCaptureProcesses()
    let scan2 = scMonitor.scanCaptureProcesses()
    expect(scan1.cliRunning == scan2.cliRunning && scan1.uiRunning == scan2.uiRunning, "scanCaptureProcesses returns consistent state across cached passes")

    // MouseMonitor motion wake transitions.
    let mouseMonitor = MouseMonitor()
    expect(mouseMonitor.currentMotionWakeMode == .off, "MouseMonitor starts with motionWakeMode = .off")
    mouseMonitor.start(motionWakeMode: .moveAndDrag)
    expect(mouseMonitor.currentMotionWakeMode == .moveAndDrag, "MouseMonitor transitions to .moveAndDrag")
    mouseMonitor.setMotionWakeMode(.dragOnly)
    expect(mouseMonitor.currentMotionWakeMode == .dragOnly, "MouseMonitor transitions to .dragOnly")
    mouseMonitor.setMotionWakeMode(.off)
    expect(mouseMonitor.currentMotionWakeMode == .off, "MouseMonitor transitions to .off")
    mouseMonitor.stop()

    // Lazy SettingsPanelController construction does not show or crash.
    let lazyPanel = SettingsPanelController(store: SettingsStore(), updateManager: UpdateManager())
    expect(!lazyPanel.isVisible, "lazy SettingsPanelController stays hidden until show()")

    // Metal shader & compute bloom pipelines compile cleanly on the live GPU.
    if let device = MTLCreateSystemDefaultDevice() {
        let library = try? device.makeLibrary(source: ShaderSource.source, options: nil)
        expect(library != nil, "Metal ShaderSource compiles cleanly")
        if let library {
            let fnNames = [
                "textured_vertex", "ring_vertex", "bloom_quad_vertex",
                "disk_fragment", "ring_fragment", "triangle_fragment",
                "svg_fragment", "glyph_fragment", "trail_fragment", "trail_scene_fragment",
                "disk_scene_fragment", "ring_scene_fragment", "bloom_add_fragment",
                "prefilter_kernel", "downsample_kernel", "upsample_kernel"
            ]
            for name in fnNames {
                expect(library.makeFunction(name: name) != nil, "Metal function \(name) present")
            }
            for kernel in ["prefilter_kernel", "downsample_kernel", "upsample_kernel"] {
                if let fn = library.makeFunction(name: kernel) {
                    let pso = try? device.makeComputePipelineState(function: fn)
                    expect(pso != nil, "Compute pipeline \(kernel) compiles")
                }
            }
            if let rv = library.makeFunction(name: "ring_vertex"),
               let rf = library.makeFunction(name: "ring_fragment"),
               let rsf = library.makeFunction(name: "ring_scene_fragment"),
               let bqv = library.makeFunction(name: "bloom_quad_vertex"),
               let baf = library.makeFunction(name: "bloom_add_fragment") {
                let d1 = MTLRenderPipelineDescriptor()
                d1.vertexFunction = rv
                d1.fragmentFunction = rf
                d1.colorAttachments[0].pixelFormat = .bgra8Unorm
                expect((try? device.makeRenderPipelineState(descriptor: d1)) != nil, "Analytic ring window pipeline compiles")

                let d2 = MTLRenderPipelineDescriptor()
                d2.vertexFunction = rv
                d2.fragmentFunction = rsf
                d2.colorAttachments[0].pixelFormat = .rg11b10Float
                expect((try? device.makeRenderPipelineState(descriptor: d2)) != nil, "Analytic ring rg11b10Float scene pipeline compiles")

                let d3 = MTLRenderPipelineDescriptor()
                d3.vertexFunction = bqv
                d3.fragmentFunction = baf
                d3.colorAttachments[0].pixelFormat = .bgra8Unorm
                expect((try? device.makeRenderPipelineState(descriptor: d3)) != nil, "Bounded bloom_add pipeline compiles")
            }
        }
    }
}

func testSlowTrailGeneration() {
    let psSlow = ParticleSystem()
    psSlow.setViewportHeight(1080)
    psSlow.addPointerSample(at: SIMD2(10, 10), emitTrail: true, emitShards: false)
    for i in 1...10 {
        psSlow.addPointerSample(at: SIMD2(10 + Float(i) * 0.5, 10), emitTrail: true, emitShards: false)
    }
    expect(psSlow.trail.count == 11, "slow 0.5pt steps append on every tick instead of stalling")
    expect(approx(psSlow.trail.last!.position.x, 15.0), "slow trail head tracks live cursor")

    let psSeed = ParticleSystem()
    psSeed.setViewportHeight(1080)
    psSeed.addPointerSample(
        at: SIMD2(100.5, 200),
        emitTrail: true,
        emitShards: false,
        seedFrom: SIMD2(100, 200),
        seedTime: 1.0
    )
    expect(psSeed.trail.count == 2, "seedFrom emits a 2-point visible segment on first slow move")
    expect(psSeed.hasVisibleContent(), "slow seeded trail is immediately visible")
}

func testGlobalColorOffset() {
    let defaults = FXSettings()
    expect(defaults.globalHueOffset == 0, "default globalHueOffset is 0")
    expect(defaults.globalSaturationOffset == 0, "default globalSaturationOffset is 0")
    expect(defaults.globalValueOffset == 0, "default globalValueOffset is 0")

    let json = """
    {"globalHueOffset": 999, "globalSaturationOffset": -5, "globalValueOffset": 0.4}
    """.data(using: .utf8)!
    let decoded = try? JSONDecoder().decode(FXSettings.self, from: json)
    expect(decoded != nil, "global offset decodes from JSON")
    if let decoded {
        expect(approx(decoded.globalHueOffset, 180), "globalHueOffset clamps to +180")
        expect(approx(decoded.globalSaturationOffset, -1), "globalSaturationOffset clamps to -1")
        expect(approx(decoded.globalValueOffset, 0.4), "globalValueOffset keeps valid fraction")
    }

    let base = SIMD3<Float>(255, 0, 0)
    let identity = Renderer.applyGlobalColorOffset(base, hueOffset: 0, saturationOffset: 0, valueOffset: 0)
    expect(identity == base, "zero global offset leaves color untouched")

    let shifted = Renderer.applyGlobalColorOffset(base, hueOffset: 120, saturationOffset: 0, valueOffset: 0)
    expect(approx(shifted.y, 255, 1) && shifted.x < 1 && shifted.z < 1, "+120deg global hue shifts red to green")

    let store = SettingsStore()
    store.model.globalHueOffset = 45
    store.model.globalSaturationOffset = 0.25
    store.model.globalValueOffset = -0.3
    store.resetGlobalColorOffset()
    expect(store.model.globalHueOffset == 0 && store.model.globalSaturationOffset == 0 && store.model.globalValueOffset == 0, "resetGlobalColorOffset zeroes all three channels")
}

func testColorPresets() {
    let store = SettingsStore()
    store.model.colorPresets = []

    // Mutate every color group including global offset and button overrides.
    store.model.trailColorMode = TrailColorMode.solid.rawValue
    store.model.trailColor = "#FF1122"
    store.model.trailColorEnd = "#1122FF"
    store.model.trailPalette = [WeightedColor(hex: "#AA0000", probability: 50)]
    store.model.trailHueSaturation = 0.42
    store.model.trailHueValue = 0.88
    store.model.trailHueStride = 14
    store.model.glowColorMode = TrailColorMode.gradient.rawValue
    store.model.glowColor = "#22CCAA"
    store.model.glowColorEnd = "#001155"
    store.model.glowPalette = [WeightedColor(hex: "#00AA00", probability: 80)]
    store.model.glowHueSaturation = 0.31
    store.model.glowHueValue = 0.77
    store.model.glowHueStride = 12
    store.model.diskColorMode = TrailColorMode.solid.rawValue
    store.model.diskColor = "#ABCDEF"
    store.model.diskColorEnd = "#123456"
    store.model.diskPalette = [WeightedColor(hex: "#334455", probability: 40)]
    store.model.diskHueSaturation = 0.5
    store.model.diskHueValue = 0.9
    store.model.ringColorMode = TrailColorMode.gradient.rawValue
    store.model.ringColor = "#FEDCBA"
    store.model.ringColorEnd = "#654321"
    store.model.ringPalette = [WeightedColor(hex: "#778899", probability: 60)]
    store.model.ringHueSaturation = 0.25
    store.model.ringHueValue = 0.95
    store.model.particleColorMode = ParticleColorMode.single.rawValue
    store.model.particleColor = "#44BBFF"
    store.model.particleColorEnd = "#112233"
    store.model.particlePalette = [WeightedColor(hex: "#998877", probability: 90)]
    store.model.particleHueSaturation = 0.35
    store.model.particleHueValue = 0.85
    store.model.rightClickColor = ClickButtonColorConfig(
        action: ClickButtonAction.customColor.rawValue,
        colorMode: ClickOverrideColorMode.offset.rawValue,
        hueOffset: 60,
        saturationOffset: 0.2,
        valueOffset: -0.1,
        offsetApplyToParticles: true,
        offsetApplyToTrail: true
    )
    store.model.middleClickColor = ClickButtonColorConfig(
        action: ClickButtonAction.customColor.rawValue,
        colorMode: ClickOverrideColorMode.solid.rawValue,
        color: "#FFAA00"
    )
    store.model.globalHueOffset = -75
    store.model.globalSaturationOffset = 0.15
    store.model.globalValueOffset = -0.2

    let preset1 = store.saveCurrentColorPreset()
    expect(preset1.name == "1", "first default color preset name is 1")
    let preset2 = store.saveCurrentColorPreset()
    expect(preset2.name == "2", "second default color preset name is 2")

    // Rename, including blank rejection and next-number calculation.
    store.renameColorPreset(id: preset1.id, to: "Sakura")
    expect(store.model.colorPresets[0].name == "Sakura", "preset renamed to Sakura")
    store.renameColorPreset(id: preset1.id, to: "   ")
    expect(store.model.colorPresets[0].name == "Sakura", "blank rename is ignored")
    let preset3 = store.saveCurrentColorPreset()
    expect(preset3.name == "1", "next preset reuses lowest unused positive integer name")

    // Mutate BOTH color settings AND non-color settings before applying preset1.
    store.model.trailColor = "#000000"
    store.model.globalHueOffset = 120
    store.model.diskScale = 1.45
    store.model.trailScale = 3.6
    store.model.refreshRate = 120
    store.model.clickBloomStrength = 0.42
    store.model.trailAlwaysVisible = false
    store.model.holdParticlesEnabled = true
    store.model.shardFlickerEnabled = false
    store.model.diskLifetimeMs = 450

    store.applyColorPreset(id: preset1.id)
    expect(store.model.trailColor == "#FF1122", "applying preset restores trailColor")
    expect(approx(store.model.globalHueOffset, -75), "applying preset restores globalHueOffset")
    expect(store.model.rightClickColor.offsetApplyToTrail == true, "applying preset restores rightClickColor")
    expect(store.model.middleClickColor.color == "#FFAA00", "applying preset restores middleClickColor")
    expect(approx(store.model.diskScale, 1.45), "applying preset does not alter diskScale")
    expect(approx(store.model.trailScale, 3.6), "applying preset does not alter trailScale")
    expect(store.model.refreshRate == 120, "applying preset does not alter refreshRate")
    expect(approx(store.model.clickBloomStrength, 0.42), "applying preset does not alter clickBloomStrength")
    expect(store.model.trailAlwaysVisible == false, "applying preset does not alter trailAlwaysVisible")
    expect(store.model.holdParticlesEnabled == true, "applying preset does not alter holdParticlesEnabled")
    expect(store.model.shardFlickerEnabled == false, "applying preset does not alter shardFlickerEnabled")
    expect(approx(store.model.diskLifetimeMs, 450), "applying preset does not alter diskLifetimeMs")

    // Updating preset overwrites its stored colors with current active colors.
    store.model.globalHueOffset = 90
    store.updateColorPreset(id: preset2.id)
    expect(approx(store.model.colorPresets[1].colors.globalHueOffset, 90), "updateColorPreset saves current colors")

    // JSON round-trip and resetToDefaults preservation.
    let encoded = try? JSONEncoder().encode(store.model)
    let decoded = encoded.flatMap { try? JSONDecoder().decode(FXSettings.self, from: $0) }
    expect(decoded?.colorPresets.count == 3, "colorPresets survive JSON round-trip")
    expect(decoded?.colorPresets.first?.name == "Sakura", "preset name survives JSON round-trip")

    store.resetToDefaults()
    expect(store.model.colorPresets.count == 3, "resetToDefaults preserves saved color presets")
    expect(store.model.globalHueOffset == 0 && store.model.trailColor == FXSettings.defaultTrailColor, "resetToDefaults resets active colors")

    store.removeColorPreset(id: preset2.id)
    expect(store.model.colorPresets.count == 2, "removeColorPreset removes target preset")
}

func testLogicalPointScaling() {
    func spawnMetrics(viewportHeight: CGFloat) -> (shardDist: Float, shardSize: Float, ringRadius: Float) {
        let ps = ParticleSystem()
        ps.settings.ringScale = 1.0
        ps.setViewportHeight(viewportHeight)
        ps.addClick(at: SIMD2(0, 0))
        ps.update(now: 1.0)
        ps.update(now: 1.016)
        let shardDist = ps.shards.map { simd_length($0.position) }.max() ?? 0
        let shardSize = ps.shards.first?.size ?? 0
        let ringRadius = ps.bursts.first?.rings.first?.radius ?? 0
        return (shardDist, shardSize, ringRadius)
    }

    let m1080 = spawnMetrics(viewportHeight: 1080)
    let m2160 = spawnMetrics(viewportHeight: 2160)
    // Both 1080pt and 2160pt logical displays use 1:1 logical point sizing, so
    // physical rendered size follows macOS Display Settings logical scale.
    expect(approx(m2160.shardSize, m1080.shardSize, 30), "shard size stays in logical points across display resolutions")
    expect(approx(m2160.shardDist, m1080.shardDist, 30), "shard spread stays in logical points across display resolutions")
    expect(approx(m2160.ringRadius, m1080.ringRadius, 30), "ring radius stays in logical points across display resolutions")
    // Verify the ratio is ~1x logical (NOT 2x = locked to physical height).
    expect(m2160.ringRadius <= BAEffect.rings.radiusMax + 1 && m2160.ringRadius >= BAEffect.rings.radiusMin - 1, "2160pt ring radius stays uninflated in logical points")
}

func testTrailCurveSmoothing() {
    let defaults = FXSettings()
    expect(defaults.trailSmoothingEnabled == true, "trailSmoothingEnabled defaults to true")

    let json = "{\"trailSmoothingEnabled\": false}".data(using: .utf8)!
    let decoded = try? JSONDecoder().decode(FXSettings.self, from: json)
    expect(decoded?.trailSmoothingEnabled == false, "trailSmoothingEnabled decodes from JSON")

    // Collinear line stays exact.
    let l0 = SIMD2<Float>(0, 0)
    let l1 = SIMD2<Float>(20, 10)
    let l2 = SIMD2<Float>(40, 20)
    let l3 = SIMD2<Float>(60, 30)
    let midLine = TrailCurveSmoother.evalCentripetalCatmullRom(p0: l0, p1: l1, p2: l2, p3: l3, u: 0.5)
    expect(approx(midLine.x, 30, 0.01) && approx(midLine.y, 15, 0.01), "centripetal Catmull-Rom reproduces straight lines linearly")
    expect(TrailCurveSmoother.adaptiveSubdivisions(p0: l0, p1: l1, p2: l2, p3: l3) == 1, "straight line needs only 1 subdivision")

    // Endpoints are interpolated exactly.
    let c0 = SIMD2<Float>(0, 0)
    let c1 = SIMD2<Float>(40, 0)
    let c2 = SIMD2<Float>(40, 40)
    let c3 = SIMD2<Float>(0, 40)
    let startPt = TrailCurveSmoother.evalCentripetalCatmullRom(p0: c0, p1: c1, p2: c2, p3: c3, u: 0)
    let endPt = TrailCurveSmoother.evalCentripetalCatmullRom(p0: c0, p1: c1, p2: c2, p3: c3, u: 1)
    expect(approx(startPt.x, c1.x) && approx(startPt.y, c1.y), "curve passes through p1 at u=0")
    expect(approx(endPt.x, c2.x) && approx(endPt.y, c2.y), "curve passes through p2 at u=1")

    // Turning arc bends smoothly outward (+x > 40) without loops.
    let arcMid = TrailCurveSmoother.evalCentripetalCatmullRom(p0: c0, p1: c1, p2: c2, p3: c3, u: 0.5)
    expect(arcMid.x > 40 && approx(arcMid.y, 20, 0.1), "turning arc bends smoothly outward around circle corner")
    expect(TrailCurveSmoother.adaptiveSubdivisions(p0: c0, p1: c1, p2: c2, p3: c3) >= 2, "curved corner triggers multi-step subdivision")
}

func testTypingKeyFilter() {
    // Plain & Shift-only typed characters show only the actual character.
    expect(TypingKeyFilter.displayText(characters: "a", charactersIgnoringModifiers: "a", keyCode: 0x00, modifierFlags: []) == "a", "plain letter passes")
    expect(TypingKeyFilter.displayText(characters: "A", charactersIgnoringModifiers: "a", keyCode: 0x00, modifierFlags: [.shift]) == "A", "shifted letter shows only uppercase glyph without ⇧")
    expect(TypingKeyFilter.displayText(characters: "!", charactersIgnoringModifiers: "1", keyCode: 0x12, modifierFlags: [.shift]) == "!", "shifted symbol shows only '!' without ⇧")

    // Standalone modifier presses (⌘ / ⌃ / ⌥) pop on key-down, silent on release and on Shift.
    expect(TypingKeyFilter.standaloneModifierText(previousFlags: [], currentFlags: [.command]) == "⌘", "Cmd press emits ⌘")
    expect(TypingKeyFilter.standaloneModifierText(previousFlags: [.command], currentFlags: []) == nil, "Cmd release is silent")
    expect(TypingKeyFilter.standaloneModifierText(previousFlags: [], currentFlags: [.control]) == "⌃", "Ctrl press emits ⌃")
    expect(TypingKeyFilter.standaloneModifierText(previousFlags: [], currentFlags: [.option]) == "⌥", "Option press emits ⌥")
    expect(TypingKeyFilter.standaloneModifierText(previousFlags: [], currentFlags: [.shift]) == nil, "Shift press alone does not emit ⇧")
    expect(TypingKeyFilter.standaloneModifierText(previousFlags: [.shift], currentFlags: [.shift, .command]) == "⌘", "adding Cmd while holding Shift emits ⌘")

    // Shortcuts & control chords.
    expect(TypingKeyFilter.displayText(characters: "c", charactersIgnoringModifiers: "c", keyCode: 0x08, modifierFlags: [.command]) == "⌘C", "Cmd+C formats as ⌘C")
    expect(TypingKeyFilter.displayText(characters: "a", charactersIgnoringModifiers: "a", keyCode: 0x00, modifierFlags: [.command]) == "⌘A", "Cmd+A formats as ⌘A")
    expect(TypingKeyFilter.displayText(characters: "z", charactersIgnoringModifiers: "Z", keyCode: 0x06, modifierFlags: [.command, .shift]) == "⇧⌘Z", "Shift+Cmd+Z formats as ⇧⌘Z")
    expect(TypingKeyFilter.displayText(characters: "\u{03}", charactersIgnoringModifiers: "c", keyCode: 0x08, modifierFlags: [.control]) == "⌃C", "Ctrl+C control char resolves via charactersIgnoringModifiers")
    expect(TypingKeyFilter.displayText(characters: "\u{01}", charactersIgnoringModifiers: "a", keyCode: 0x00, modifierFlags: [.control]) == "⌃A", "Ctrl+A formats as ⌃A")
    expect(TypingKeyFilter.displayText(characters: "\u{7F}", charactersIgnoringModifiers: "\u{7F}", keyCode: 0x33, modifierFlags: [.command]) == "⌘⌫", "Cmd+Backspace formats as ⌘⌫")
    expect(TypingKeyFilter.displayText(characters: "\r", charactersIgnoringModifiers: "\r", keyCode: 0x24, modifierFlags: [.command]) == "⌘⏎", "Cmd+Return formats as ⌘⏎")

    // Function & whitespace keys.
    expect(TypingKeyFilter.displayText(characters: "\r", charactersIgnoringModifiers: "\r", keyCode: 0x24, modifierFlags: []) == "⏎", "Return formats as ⏎")
    expect(TypingKeyFilter.displayText(characters: " ", charactersIgnoringModifiers: " ", keyCode: 0x31, modifierFlags: []) == "␣", "Space formats as ␣")
    expect(TypingKeyFilter.displayText(characters: " ", charactersIgnoringModifiers: " ", keyCode: 0x31, modifierFlags: [.shift]) == "␣", "Shift+Space stays clean ␣")
    expect(TypingKeyFilter.displayText(characters: "\u{7F}", charactersIgnoringModifiers: "\u{7F}", keyCode: 0x33, modifierFlags: [.option]) == "⌥⌫", "Option+Backspace formats as ⌥⌫")
    expect(TypingKeyFilter.displayText(characters: "\r", charactersIgnoringModifiers: "\r", keyCode: 0x24, modifierFlags: [.shift]) == "⇧⏎", "Shift+Return formats as ⇧⏎")
    let f5 = String(UnicodeScalar(0xF708)!)
    expect(TypingKeyFilter.displayText(characters: f5, charactersIgnoringModifiers: f5, keyCode: 0x60, modifierFlags: [.function]) == "F5", "F5 with .function flag formats as F5")
    expect(TypingKeyFilter.displayText(characters: "", charactersIgnoringModifiers: "", keyCode: 0x7B, modifierFlags: [.function]) == "←", "Left arrow formats as ←")

    // Option-typed special characters vs dead-key fallback.
    expect(TypingKeyFilter.displayText(characters: "©", charactersIgnoringModifiers: "g", keyCode: 0x05, modifierFlags: [.option]) == "©", "Option+G shows actual symbol ©")
    expect(TypingKeyFilter.displayText(characters: "—", charactersIgnoringModifiers: "_", keyCode: 0x1B, modifierFlags: [.option, .shift]) == "—", "Shift+Option+- shows actual em-dash —")
    expect(TypingKeyFilter.displayText(characters: "", charactersIgnoringModifiers: "e", keyCode: 0x0E, modifierFlags: [.option]) == "⌥E", "Option dead key falls back to ⌥E")
    expect(TypingKeyFilter.displayText(characters: nil, charactersIgnoringModifiers: nil, keyCode: 0xFF, modifierFlags: []) == nil, "unknown empty key ignored")
}

func testCaretLocatorValidation() {
    let screens = [NSRect(x: 0, y: 0, width: 1920, height: 1080)]
    expect(
        CaretLocator.isEditableElement(
            role: "AXTextField", subrole: nil, enabled: true, editable: nil,
            valueSettable: true, hasSelectedTextRange: true
        ),
        "AXTextField with selection range is editable"
    )
    expect(
        !CaretLocator.isEditableElement(
            role: "AXSecureTextField", subrole: "AXSecureTextField", enabled: true, editable: true,
            valueSettable: true, hasSelectedTextRange: true
        ),
        "AXSecureTextField is always excluded"
    )
    expect(
        !CaretLocator.isEditableElement(
            role: "AXTextField", subrole: nil, enabled: true, editable: true,
            valueSettable: true, hasSelectedTextRange: false
        ),
        "missing AXSelectedTextRange is rejected"
    )
    expect(
        !CaretLocator.isEditableElement(
            role: "AXWebArea", subrole: nil, enabled: true, editable: false,
            valueSettable: false, hasSelectedTextRange: true
        ),
        "non-editable AXWebArea is rejected"
    )
    expect(
        CaretLocator.isEditableElement(
            role: "AXGroup", subrole: nil, enabled: true, editable: true,
            valueSettable: false, hasSelectedTextRange: true
        ),
        "editable web AXGroup is accepted"
    )
    expect(CaretLocator.classifyApp(bundleID: "com.google.Chrome", bundleURL: nil) == .chromiumBrowser, "Chrome classified as chromiumBrowser")
    expect(CaretLocator.classifyApp(bundleID: "org.mozilla.firefox", bundleURL: nil) == .firefox, "Firefox classified as firefox")
    expect(CaretLocator.classifyApp(bundleID: "com.google.antigravity", bundleURL: nil) == .electron, "Antigravity classified as electron")
    expect(CaretLocator.classifyApp(bundleID: "com.anthropic.claudefordesktop", bundleURL: nil) == .electron, "Claude Desktop classified as electron")
    expect(CaretLocator.classifyApp(bundleID: "com.openai.codex", bundleURL: nil) == .electron, "Codex classified as electron")
    expect(CaretLocator.classifyApp(bundleID: "com.electron.lark", bundleURL: nil) == .electron, "Lark classified as electron")
    expect(CaretLocator.classifyApp(bundleID: "com.tencent.qq", bundleURL: nil) == .electron, "QQ classified as electron")
    expect(CaretLocator.classifyApp(bundleID: "com.tencent.xinWeChat", bundleURL: nil) == .native, "WeChat classified as native")
    expect(CaretLocator.classifyApp(bundleID: "com.apple.TextEdit", bundleURL: nil) == .native, "TextEdit classified as native")

    do {
        let tmpRoot = FileManager.default.temporaryDirectory.appendingPathComponent("ba-click-ex-bundle-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let electronApp = tmpRoot.appendingPathComponent("ElectronProbe.app")
        let frameworkDir = electronApp.appendingPathComponent("Contents/Frameworks/Electron Framework.framework")
        try FileManager.default.createDirectory(at: frameworkDir, withIntermediateDirectories: true)
        expect(
            CaretLocator.classifyApp(bundleID: "com.example.unknown-electron", bundleURL: electronApp) == .electron,
            "Bundle inspection detects Electron Framework.framework"
        )

        let asarApp = tmpRoot.appendingPathComponent("AsarProbe.app")
        let resourcesDir = asarApp.appendingPathComponent("Contents/Resources")
        try FileManager.default.createDirectory(at: resourcesDir, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: resourcesDir.appendingPathComponent("app.asar").path, contents: Data())
        expect(
            CaretLocator.classifyApp(bundleID: "com.example.unknown-asar", bundleURL: asarApp) == .electron,
            "Bundle inspection detects Resources/app.asar"
        )
    } catch {
        expect(false, "Temporary bundle classification test failed: \(error)")
    }

    let defaultCompat = TypingCompatOptions()
    expect(
        CaretLocator.activationMode(kind: .native, bundleID: "com.apple.TextEdit", bundleURL: nil, compat: defaultCompat) == .none,
        "native app needs no special AX activation"
    )
    expect(
        CaretLocator.activationMode(kind: .native, bundleID: "com.tencent.xinWeChat", bundleURL: nil, compat: defaultCompat) == .none,
        "WeChat remains native/.none"
    )
    expect(
        CaretLocator.activationMode(kind: .chromiumBrowser, bundleID: "com.google.Chrome", bundleURL: nil, compat: defaultCompat) == .enhancedOnly,
        "Chrome uses enhancedOnly by default"
    )
    expect(
        CaretLocator.activationMode(kind: .firefox, bundleID: "org.mozilla.firefox", bundleURL: nil, compat: defaultCompat) == .enhancedOnly,
        "Firefox uses enhancedOnly by default"
    )
    expect(
        CaretLocator.activationMode(kind: .electron, bundleID: "com.electron.lark", bundleURL: nil, compat: defaultCompat) == .enhancedOnly,
        "Lark uses enhancedOnly by default"
    )
    expect(
        CaretLocator.activationMode(kind: .electron, bundleID: "com.openai.codex", bundleURL: nil, compat: defaultCompat) == .enhancedOnly,
        "Codex uses enhancedOnly by default"
    )
    expect(
        CaretLocator.activationMode(kind: .electron, bundleID: "com.google.antigravity", bundleURL: nil, compat: defaultCompat) == .manualOnly,
        "Antigravity uses lightweight manualOnly"
    )
    expect(
        CaretLocator.activationMode(kind: .electron, bundleID: "com.tencent.qq", bundleURL: nil, compat: defaultCompat) == .manualOnly,
        "QQ uses lightweight manualOnly"
    )
    expect(
        CaretLocator.activationMode(kind: .electron, bundleID: "com.microsoft.VSCode", bundleURL: nil, compat: defaultCompat) == .manualOnly,
        "VS Code uses lightweight manualOnly"
    )
    expect(
        CaretLocator.activationMode(kind: .electron, bundleID: "com.anthropic.claudefordesktop", bundleURL: nil, compat: defaultCompat) == .manualOnly,
        "Claude Desktop uses lightweight manualOnly"
    )

    let customEnhanced = [DisabledApp(bundleIdentifier: "com.apple.TextEdit", displayName: "TextEdit", path: "/System/Applications/TextEdit.app")]
    expect(
        CaretLocator.activationMode(
            kind: .native,
            bundleID: "com.apple.TextEdit",
            bundleURL: nil,
            compat: TypingCompatOptions(electronManualAX: true, enhancedAXEnabled: true, enhancedAXApps: customEnhanced)
        ) == .enhancedOnly,
        "user-added app triggers enhancedOnly"
    )

    let noEnhanced = TypingCompatOptions(electronManualAX: true, enhancedAXEnabled: false, enhancedAXApps: FXSettings.defaultTypingEnhancedAXApps)
    expect(
        CaretLocator.activationMode(kind: .chromiumBrowser, bundleID: "com.google.Chrome", bundleURL: nil, compat: noEnhanced) == .manualOnly,
        "Chrome falls back to manualOnly when enhanced list is disabled"
    )
    expect(
        CaretLocator.activationMode(kind: .electron, bundleID: "com.electron.lark", bundleURL: nil, compat: noEnhanced) == .manualOnly,
        "Lark falls back to manualOnly when enhanced list is disabled"
    )
    expect(
        CaretLocator.activationMode(kind: .firefox, bundleID: "org.mozilla.firefox", bundleURL: nil, compat: noEnhanced) == .none,
        "Firefox returns .none when enhanced list is disabled"
    )
    expect(
        CaretLocator.activationMode(
            kind: .electron,
            bundleID: "com.google.antigravity",
            bundleURL: nil,
            compat: TypingCompatOptions(electronManualAX: false, enhancedAXEnabled: false, enhancedAXApps: [])
        ) == .none,
        "Antigravity respects electronManualAX disabled"
    )

    expect(
        CaretLocator.isEditableElement(
            role: "AXGroup", subrole: nil, enabled: true, editable: true,
            valueSettable: false, hasSelectedTextRange: false,
            selectedTextSettable: true, hasTextMarkerRange: true
        ),
        "web/Electron AXGroup with TextMarkerRange and selectedTextSettable is editable"
    )
    expect(
        !CaretLocator.isEditableElement(
            role: "AXSecureTextField", subrole: nil, enabled: true, editable: true,
            valueSettable: true, hasSelectedTextRange: true,
            selectedTextSettable: true, hasTextMarkerRange: true
        ),
        "AXSecureTextField stays rejected even with TextMarkerRange"
    )

    let validRect = CGRect(x: 200, y: 100, width: 2, height: 20)
    if let anchor = CaretLocator.validatedCaret(fromAXRect: validRect, primaryScreenHeight: 1080, screenFrames: screens) {
        expect(abs(anchor.point.x - 201) < 0.01 && abs(anchor.point.y - 970) < 0.01, "AX top-left rect flips cleanly to AppKit bottom-left")
        expect(abs(anchor.height - 20) < 0.01, "CaretAnchor preserves AX caret height")
        let adjusted = CaretLocator.applyVerticalOffset(to: anchor, offsetMultiplier: -0.5)
        expect(abs(adjusted.x - 201) < 0.01 && abs(adjusted.y - 960) < 0.01, "vertical offset -0.5 lowers by half caret height in AppKit coords")
    } else {
        expect(false, "valid caret rect should resolve")
    }

    let trailingRect = CGRect(x: 200, y: 100, width: 12, height: 20)
    if let trailing = CaretLocator.validatedCaret(
        fromAXRect: trailingRect, primaryScreenHeight: 1080, screenFrames: screens, edge: .trailing
    ) {
        expect(abs(trailing.point.x - 212) < 0.01, "trailing-edge fallback uses maxX")
    } else {
        expect(false, "trailing rect should resolve")
    }

    expect(
        CaretLocator.validatedCaret(fromAXRect: .zero, primaryScreenHeight: 1080, screenFrames: screens) == nil,
        "zero rect rejected"
    )
    expect(
        CaretLocator.validatedCaret(fromAXRect: CGRect(x: -500, y: -500, width: 2, height: 18), primaryScreenHeight: 1080, screenFrames: screens) == nil,
        "off-screen hidden proxy textarea rejected"
    )
    expect(
        CaretLocator.validatedCaret(fromAXRect: CGRect(x: 100, y: 100, width: 500, height: 300), primaryScreenHeight: 1080, screenFrames: screens) == nil,
        "oversized container rect rejected"
    )

    if let emptyAnchor = CaretLocator.validatedZeroHeightMarkerCaret(
        origin: CGPoint(x: 320, y: 200),
        elementAXFrame: CGRect(x: 300, y: 185, width: 400, height: 32),
        primaryScreenHeight: 1080,
        screenFrames: screens
    ) {
        let expectedHeight = 32.0 * 0.65
        let expectedY = 1080.0 - (200.0 + expectedHeight * 0.5)
        expect(abs(emptyAnchor.point.x - 320) < 0.01 && abs(emptyAnchor.point.y - expectedY) < 0.01, "zero-height marker caret resolves to AppKit coordinates")
        expect(abs(emptyAnchor.height - expectedHeight) < 0.01, "zero-height marker caret derives sane fallback height")
    } else {
        expect(false, "valid zero-height marker caret inside element frame should resolve")
    }
    expect(
        CaretLocator.validatedZeroHeightMarkerCaret(
            origin: CGPoint(x: 900, y: 200),
            elementAXFrame: CGRect(x: 300, y: 185, width: 400, height: 32),
            primaryScreenHeight: 1080,
            screenFrames: screens
        ) == nil,
        "zero-height marker caret outside element frame rejected"
    )
    expect(
        CaretLocator.validatedZeroHeightMarkerCaret(
            origin: CGPoint(x: 320, y: 200),
            elementAXFrame: .zero,
            primaryScreenHeight: 1080,
            screenFrames: screens
        ) == nil,
        "zero-height marker caret without element frame rejected"
    )

    let omniboxFrame = CGRect(x: 200, y: 100, width: 500, height: 24)
    if let emptyOmnibox = CaretLocator.estimatedSingleLineFieldCaret(
        text: "",
        caretUTF16Location: 0,
        elementAXFrame: omniboxFrame,
        primaryScreenHeight: 1080,
        screenFrames: screens
    ),
       let typedOmnibox = CaretLocator.estimatedSingleLineFieldCaret(
        text: "https://example.com/search",
        caretUTF16Location: 19,
        elementAXFrame: omniboxFrame,
        primaryScreenHeight: 1080,
        screenFrames: screens
       ) {
        expect(emptyOmnibox.point.x > omniboxFrame.minX && emptyOmnibox.point.x < omniboxFrame.minX + 20, "empty single-line field starts near leading padding")
        expect(abs(emptyOmnibox.point.y - (1080 - omniboxFrame.midY)) < 0.01, "single-line field flips vertically around frame midY")
        expect(typedOmnibox.point.x > emptyOmnibox.point.x + 40, "non-empty prefix advances estimated caret X")
    } else {
        expect(false, "valid single-line field caret should resolve")
    }
    if let clampedLong = CaretLocator.estimatedSingleLineFieldCaret(
        text: String(repeating: "a", count: 300),
        caretUTF16Location: 300,
        elementAXFrame: omniboxFrame,
        primaryScreenHeight: 1080,
        screenFrames: screens
    ) {
        expect(clampedLong.point.x <= omniboxFrame.maxX - 5, "very long single-line text clamps within field maxX")
    } else {
        expect(false, "clamped long single-line field caret should still resolve")
    }
    expect(
        CaretLocator.estimatedSingleLineFieldCaret(
            text: "hello",
            caretUTF16Location: 5,
            elementAXFrame: CGRect(x: 200, y: 100, width: 500, height: 120),
            primaryScreenHeight: 1080,
            screenFrames: screens
        ) == nil,
        "multi-line tall element rejected by single-line field estimator"
    )
    expect(
        CaretLocator.estimatedSingleLineFieldCaret(
            text: "hello",
            caretUTF16Location: 5,
            elementAXFrame: CGRect(x: -1000, y: -1000, width: 500, height: 24),
            primaryScreenHeight: 1080,
            screenFrames: screens
        ) == nil,
        "off-screen single-line field rejected"
    )

    // Leading-edge AX caret resolution
    let leadingRect = CGRect(x: 200, y: 100, width: 12, height: 20)
    if let leadingAnchor = CaretLocator.validatedCaret(
        fromAXRect: leadingRect, primaryScreenHeight: 1080, screenFrames: screens, edge: .leading
    ) {
        expect(abs(leadingAnchor.point.x - 200) < 0.01, "leading-edge anchor uses minX")
    } else {
        expect(false, "leading-edge rect should resolve")
    }

    // AppKit zero-length AXBoundsForRange vertical calibration
    let shiftedByProbe = CaretLocator.normalizedZeroLengthAXRect(
        CGRect(x: 205, y: 1508, width: 0, height: 18),
        elementAXFrame: CGRect(x: 200, y: 1490, width: 400, height: 200),
        probeZeroRect: CGRect(x: 205, y: 1490, width: 0, height: 18),
        probeCharRect: CGRect(x: 205, y: 1508, width: 11, height: 18)
    )
    expect(abs(shiftedByProbe.minY - 1526) < 0.01, "Signal 1 shifts AppKit zero-length rect down by height")

    let unshiftedByProbe = CaretLocator.normalizedZeroLengthAXRect(
        CGRect(x: 205, y: 1508, width: 0, height: 18),
        elementAXFrame: CGRect(x: 200, y: 1490, width: 400, height: 200),
        probeZeroRect: CGRect(x: 205, y: 1508, width: 0, height: 18),
        probeCharRect: CGRect(x: 205, y: 1508, width: 11, height: 18)
    )
    expect(abs(unshiftedByProbe.minY - 1508) < 0.01, "Signal 1 keeps accurate non-AppKit zero-length rect unchanged")

    let emptyTextEditShifted = CaretLocator.normalizedZeroLengthAXRect(
        CGRect(x: 1341, y: 798, width: 0, height: 19),
        elementAXFrame: CGRect(x: 1331, y: 817, width: 847, height: 491)
    )
    expect(abs(emptyTextEditShifted.minY - 817) < 0.01, "Signal 2 shifts empty TextEdit rect above frame.minY down by height")

    let emptyNormalField = CaretLocator.normalizedZeroLengthAXRect(
        CGRect(x: 1341, y: 817, width: 0, height: 19),
        elementAXFrame: CGRect(x: 1331, y: 817, width: 847, height: 491)
    )
    expect(abs(emptyNormalField.minY - 817) < 0.01, "Signal 2 keeps already-inside empty rect unchanged")

    let newlineBufferShifted = CaretLocator.normalizedZeroLengthAXRect(
        CGRect(x: 1341, y: 836, width: 0, height: 19),
        elementAXFrame: CGRect(x: 1331, y: 817, width: 847, height: 491),
        probeZeroRect: CGRect(x: 1341, y: 798, width: 0, height: 19),
        probeCharRect: nil
    )
    expect(abs(newlineBufferShifted.minY - 855) < 0.01, "Signal 2 shifts all-newline line 2+ using probeZeroRect above frame.minY")

    // Vertical compatibility guard: reject stale Firefox neighbor character bounds
    // whose X lines up with the live caret but whose Y lags behind by ~2.5 lines.
    let ffZero = CGRect(x: 778, y: 621.5, width: 1, height: 21.5)
    let ffStalePrev = CGRect(x: 769.5, y: 559.5, width: 8.5, height: 21.5)
    expect(!CaretLocator.isNeighborCharRectVerticallyCompatible(charRect: ffStalePrev, zeroRect: ffZero, allowAppKitShift: false),
           "rejects stale Firefox Gemini neighbor char rect (allowAppKitShift=false)")
    expect(!CaretLocator.isNeighborCharRectVerticallyCompatible(charRect: ffStalePrev, zeroRect: ffZero, allowAppKitShift: true),
           "rejects stale Firefox Gemini neighbor char rect (allowAppKitShift=true)")
    expect(CaretLocator.isNeighborCharRectVerticallyCompatible(charRect: CGRect(x: 769.5, y: 621.5, width: 8.5, height: 21.5), zeroRect: ffZero, allowAppKitShift: false),
           "accepts same-line neighbor char rect (dy=0)")
    expect(CaretLocator.isNeighborCharRectVerticallyCompatible(charRect: CGRect(x: 769.5, y: 624.5, width: 8.5, height: 21.5), zeroRect: ffZero, allowAppKitShift: false),
           "accepts same-line neighbor char rect (dy=3)")
    let appKitZero = CGRect(x: 200, y: 100, width: 0, height: 20)
    let appKitChar = CGRect(x: 192, y: 120, width: 8, height: 20)
    expect(CaretLocator.isNeighborCharRectVerticallyCompatible(charRect: appKitChar, zeroRect: appKitZero, allowAppKitShift: true),
           "accepts AppKit 1-line-up shifted neighbor char rect when allowed")
    expect(!CaretLocator.isNeighborCharRectVerticallyCompatible(charRect: appKitChar, zeroRect: appKitZero, allowAppKitShift: false),
           "rejects AppKit 1-line-up shifted neighbor char rect for non-native apps")
    expect(!CaretLocator.isNeighborCharRectVerticallyCompatible(charRect: CGRect(x: 192, y: 162, width: 8, height: 20), zeroRect: appKitZero, allowAppKitShift: true),
           "rejects large downward mismatch even with allowAppKitShift=true")

    // Stretched Firefox/Gecko caret normalization: keep live bottom edge (maxY)
    // and shrink height back to the real glyph height (fixes both ~2-line Y lift
    // and 5x oversized adaptive scaling).
    let ffStretchedLine2 = CaretLocator.normalizedStretchedCaretRect(
        CGRect(x: 809.5, y: 527.5, width: 1, height: 115.5),
        referenceCharHeight: 21.5
    )
    expect(abs(ffStretchedLine2.minX - 809.5) < 0.01
        && abs(ffStretchedLine2.minY - 621.5) < 0.01
        && abs(ffStretchedLine2.maxY - 643.0) < 0.01
        && abs(ffStretchedLine2.midY - 632.25) < 0.01
        && abs(ffStretchedLine2.height - 21.5) < 0.01,
           "normalizes stretched Firefox line 2 caret to live bottom edge and 21.5pt height")

    let ffStretchedLine1 = CaretLocator.normalizedStretchedCaretRect(
        CGRect(x: 1008, y: 503.5, width: 1, height: 115.5),
        referenceCharHeight: 21.5
    )
    expect(abs(ffStretchedLine1.minY - 597.5) < 0.01
        && abs(ffStretchedLine1.maxY - 619.0) < 0.01
        && abs(ffStretchedLine2.maxY - ffStretchedLine1.maxY - 24.0) < 0.01,
           "normalizes stretched Firefox line 1 caret exactly 1 line pitch (24pt) above line 2")

    let genuineLarge = CaretLocator.normalizedStretchedCaretRect(
        CGRect(x: 200, y: 300, width: 1, height: 60),
        referenceCharHeight: 60
    )
    expect(abs(genuineLarge.height - 60) < 0.01 && abs(genuineLarge.minY - 300) < 0.01,
           "leaves genuine 60pt caret untouched")

    let normalCaret = CaretLocator.normalizedStretchedCaretRect(
        CGRect(x: 778, y: 621.5, width: 1, height: 21.5),
        referenceCharHeight: 21.5
    )
    expect(normalCaret == CGRect(x: 778, y: 621.5, width: 1, height: 21.5),
           "leaves normal 21.5pt caret untouched")

    let wideRect = CaretLocator.normalizedStretchedCaretRect(
        CGRect(x: 200, y: 300, width: 12, height: 115.5),
        referenceCharHeight: 21.5
    )
    expect(wideRect == CGRect(x: 200, y: 300, width: 12, height: 115.5),
           "leaves wide non-caret rect untouched")

    // FirefoxCaretCache: rigid vertical offset & transient glitch suppression
    var ffCache = CaretLocator.FirefoxCaretCache()
    ffCache.recordLive(
        pid: 4242,
        liveRect: CGRect(x: 809.5, y: 621.5, width: 1, height: 21.5),
        staleCharMinY: 571.5,
        location: 47,
        now: 100.0
    )
    expect(abs(ffCache.offsetY - 50.0) < 0.01, "FirefoxCaretCache learns rigid +50pt offset")

    let shiftedLine2 = ffCache.adjustedFallbackRect(
        CGRect(x: 818, y: 571.5, width: 8.5, height: 21.5),
        pid: 4242,
        now: 100.1
    )
    expect(abs(shiftedLine2.minY - 621.5) < 0.01, "shifts stale Line 2 neighbor down to live caret Y")

    let shiftedLine1 = ffCache.adjustedFallbackRect(
        CGRect(x: 1002, y: 547.5, width: 6, height: 21.5),
        pid: 4242,
        now: 100.2
    )
    expect(abs(shiftedLine1.minY - 597.5) < 0.01, "shifts wrapped Line 1 neighbor by same rigid offset")

    let unrelatedBox = CGRect(x: 300, y: 200, width: 8, height: 21.5)
    expect(ffCache.adjustedFallbackRect(unrelatedBox, pid: 4242, now: 100.2) == unrelatedBox,
           "does not shift unrelated input box outside wrap tolerance")
    expect(ffCache.adjustedFallbackRect(CGRect(x: 818, y: 571.5, width: 8.5, height: 21.5), pid: 4242, now: 103.5).minY == 571.5,
           "does not shift after maxAge (3.0s) expires")
    expect(ffCache.adjustedFallbackRect(CGRect(x: 818, y: 571.5, width: 8.5, height: 21.5), pid: 9999, now: 100.1).minY == 571.5,
           "does not shift for a different PID")

    expect(ffCache.isTransientStaleZeroJump(CGRect(x: 818, y: 571.5, width: 1, height: 21.5), pid: 4242, location: 48, now: 100.1),
           "detects transient stale jump while typing at adjacent location")
    expect(!ffCache.isTransientStaleZeroJump(CGRect(x: 650, y: 571.5, width: 1, height: 21.5), pid: 4242, location: 5, now: 100.1),
           "allows genuine jump when cursor location moved far")

    let boxFrame = CGRect(x: 624.5, y: 546, width: 612, height: 48)
    expect(ffCache.shouldRejectTopLeftGlitch(
        candidateAXRect: CGRect(x: 624.5, y: 546, width: 1, height: 21.5),
        editableFrame: boxFrame,
        pid: 4242,
        location: 47,
        now: 100.2
    ), "rejects transient jump to input box top-left when loc > 0")
    expect(!ffCache.shouldRejectTopLeftGlitch(
        candidateAXRect: CGRect(x: 624.5, y: 546, width: 1, height: 21.5),
        editableFrame: boxFrame,
        pid: 4242,
        location: 0,
        now: 100.2
    ), "allows top-left when loc == 0 (legitimate Cmd+A / start of box)")

    // Zoomed AXWebArea -> AXScrollArea screen-coordinate mapping (Feishu 110% zoom live probe values)
    let feishuWeb = CGRect(x: 1460, y: 563, width: 954, height: 882)
    let feishuScroll = CGRect(x: 1608, y: 620, width: 1048, height: 969)
    let feishuMapped = CaretLocator.mapWebAreaRectToScreen(
        CGRect(x: 1493, y: 1391, width: 0, height: 17),
        webAreaFrame: feishuWeb,
        scrollAreaFrame: feishuScroll
    )
    expect(abs(feishuMapped.minX - 1644.25) < 0.5 && abs(feishuMapped.minY - 1529.67) < 0.5 && abs(feishuMapped.height - 18.68) < 0.2,
           "Feishu zoomed AXWebArea caret maps cleanly to AXScrollArea screen coordinates")

    let chromeRect = CGRect(x: 750, y: 950, width: 0, height: 18)
    let chromeWeb = CGRect(x: 430, y: 830, width: 1475, height: 987)
    expect(
        CaretLocator.mapWebAreaRectToScreen(chromeRect, webAreaFrame: chromeWeb, scrollAreaFrame: chromeWeb) == chromeRect,
        "100%-zoom AXWebArea == AXScrollArea stays unchanged"
    )
    let scrolledWeb = CGRect(x: 430, y: 830, width: 1475, height: 4000)
    let scrolledViewport = CGRect(x: 430, y: 830, width: 1475, height: 900)
    expect(
        CaretLocator.mapWebAreaRectToScreen(chromeRect, webAreaFrame: scrolledWeb, scrollAreaFrame: scrolledViewport) == chromeRect,
        "Non-isotropic scrolled AXWebArea stays unchanged"
    )
    let insetWeb = CGRect(x: 200, y: 180, width: 800, height: 640)
    let insetScroll = CGRect(x: 100, y: 100, width: 1000, height: 800)
    expect(
        CaretLocator.mapWebAreaRectToScreen(chromeRect, webAreaFrame: insetWeb, scrollAreaFrame: insetScroll) == chromeRect,
        "100%-zoom inset sub-frame fails origin guard and stays unchanged"
    )

    // Feishu edit-sent-message container childOfWindow -> AXWindow zoom pair (live probe values)
    let feishuWinChild = CGRect(x: 1468, y: 320, width: 1470, height: 892)
    let feishuWindow = CGRect(x: 1615, y: 352, width: 1617, height: 981)
    let editMapped = CaretLocator.mapWebAreaRectToScreen(
        CGRect(x: 2012, y: 760, width: 0, height: 17),
        webAreaFrame: feishuWinChild,
        scrollAreaFrame: feishuWindow
    )
    expect(
        CaretLocator.isZoomedFramePair(source: feishuWinChild, target: feishuWindow)
            && abs(editMapped.minX - 2213.4) < 0.5
            && abs(editMapped.minY - 835.9) < 0.5,
        "Feishu edit-message AXWindow zoom pair maps coordinates cleanly to screen points"
    )

    // QQ empty AXTextArea fallback
    let wideScreens = [NSRect(x: 0, y: 0, width: 3360, height: 1890)]
    if let qqAnchor = CaretLocator.estimatedFirstLineTextAreaCaret(
        text: nil,
        caretUTF16Location: 0,
        elementAXFrame: CGRect(x: 2769, y: 1420, width: 580, height: 137),
        primaryScreenHeight: 1890,
        screenFrames: wideScreens
    ) {
        expect(abs(qqAnchor.point.x - 2789) < 0.01 && abs(qqAnchor.point.y - (1890 - 1434)) < 0.01,
               "empty AXTextArea fallback anchors at leading top-line padding instead of toolbar clock")
        expect(abs(qqAnchor.height - 18) < 0.01, "empty AXTextArea fallback derives 18pt line height")
    } else {
        expect(false, "valid QQ empty AXTextArea should resolve")
    }
    expect(
        CaretLocator.estimatedFirstLineTextAreaCaret(
            text: nil,
            caretUTF16Location: 0,
            elementAXFrame: CGRect(x: 2769, y: 1420, width: 10, height: 10),
            primaryScreenHeight: 1890,
            screenFrames: wideScreens
        ) == nil,
        "tiny container rejected by empty AXTextArea estimator"
    )
    expect(
        CaretLocator.estimatedFirstLineTextAreaCaret(
            text: nil,
            caretUTF16Location: 0,
            elementAXFrame: CGRect(x: -500, y: -500, width: 580, height: 137),
            primaryScreenHeight: 1890,
            screenFrames: wideScreens
        ) == nil,
        "off-screen empty AXTextArea rejected"
    )

    if let qqShort = CaretLocator.estimatedFirstLineTextAreaCaret(
        text: "abc",
        caretUTF16Location: 3,
        elementAXFrame: CGRect(x: 2769, y: 1420, width: 580, height: 137),
        primaryScreenHeight: 1890,
        screenFrames: wideScreens
    ) {
        expect(qqShort.point.x > 2789 + 10, "QQ short 1-3 char fallback advances X past empty padding")
    } else {
        expect(false, "QQ 1-3 char first-line fallback should resolve")
    }
    expect(
        CaretLocator.estimatedFirstLineTextAreaCaret(
            text: "hi\nabc",
            caretUTF16Location: 6,
            elementAXFrame: CGRect(x: 2769, y: 1420, width: 580, height: 137),
            primaryScreenHeight: 1890,
            screenFrames: wideScreens
        ) == nil,
        "multi-line text rejected by first-line AXTextArea fallback"
    )

    // Antigravity empty rich-text paragraph block fallback (live probe values)
    let agFrame = CGRect(x: 2127, y: 1745, width: 758, height: 40)
    if let agBlock = CaretLocator.validatedSingleLineBlockCaret(
        fromAXRect: CGRect(x: 2135, y: 1753, width: 742, height: 24),
        elementAXFrame: agFrame,
        primaryScreenHeight: 1890,
        screenFrames: wideScreens
    ) {
        expect(abs(agBlock.point.x - 2135) < 0.01 && abs(agBlock.point.y - (1890 - 1765)) < 0.01,
               "single-line rich block anchors at leading X and vertical midY")
        expect(abs(agBlock.height - 24) < 0.01, "single-line rich block preserves line height")
    } else {
        expect(false, "valid Antigravity single-line block should resolve")
    }
    expect(
        CaretLocator.validatedSingleLineBlockCaret(
            fromAXRect: CGRect(x: 2769, y: 1394, width: 580, height: 163),
            elementAXFrame: CGRect(x: 2769, y: 1420, width: 580, height: 137),
            primaryScreenHeight: 1890,
            screenFrames: wideScreens
        ) == nil,
        "tall multi-line container rect rejected by single-line block fallback"
    )
    expect(
        CaretLocator.validatedSingleLineBlockCaret(
            fromAXRect: CGRect(x: 100, y: 1753, width: 742, height: 24),
            elementAXFrame: agFrame,
            primaryScreenHeight: 1890,
            screenFrames: wideScreens
        ) == nil,
        "single-line block outside elementAXFrame rejected"
    )

    // AXActivationCache: verify cold-start retry, periodic re-verify, and manual activation caching
    var axCache = CaretLocator.AXActivationCache()
    expect(
        axCache.shouldCheckEnhanced(pid: 100, forceVerify: false, now: 1.0),
        "fresh PID checks AXEnhancedUserInterface"
    )
    axCache.recordEnhancedResult(pid: 100, enabled: false, now: 1.0)
    expect(
        !axCache.enhancedConfirmedPIDs.contains(100),
        "failed enhanced readback does not confirm PID"
    )
    expect(
        !axCache.shouldCheckEnhanced(pid: 100, forceVerify: false, now: 1.2),
        "failed enhanced activation respects retry cooldown"
    )
    expect(
        axCache.shouldCheckEnhanced(pid: 100, forceVerify: true, now: 1.2),
        "forceVerify bypasses retry cooldown on app activation"
    )
    expect(
        axCache.shouldCheckEnhanced(pid: 100, forceVerify: false, now: 1.6),
        "failed enhanced activation retries after cooldown"
    )
    axCache.recordEnhancedResult(pid: 100, enabled: true, now: 1.6)
    expect(
        axCache.enhancedConfirmedPIDs.contains(100),
        "successful enhanced readback confirms PID"
    )
    expect(
        !axCache.shouldCheckEnhanced(pid: 100, forceVerify: false, now: 2.0),
        "confirmed PID skips enhanced re-check within verify interval"
    )
    expect(
        axCache.shouldCheckEnhanced(pid: 100, forceVerify: true, now: 2.0),
        "forceVerify re-checks confirmed PID on app activation"
    )
    expect(
        axCache.shouldCheckEnhanced(pid: 100, forceVerify: false, now: 5.0),
        "confirmed PID re-verifies after enhancedVerifyInterval"
    )
    axCache.recordEnhancedResult(pid: 100, enabled: false, now: 5.0)
    expect(
        !axCache.enhancedConfirmedPIDs.contains(100),
        "confirmed PID drops confirmation if readback turns false"
    )
    expect(
        axCache.clearEnhanced(pid: 100) && !axCache.clearEnhanced(pid: 100),
        "clearEnhanced clears tracked state and returns presence"
    )

    expect(
        axCache.shouldAttemptManual(pid: 200, forceVerify: false, now: 1.0),
        "fresh PID attempts AXManualAccessibility"
    )
    axCache.recordManualResult(pid: 200, succeeded: false, now: 1.0)
    expect(
        !axCache.manualConfirmedPIDs.contains(200)
            && !axCache.shouldAttemptManual(pid: 200, forceVerify: false, now: 1.2)
            && axCache.shouldAttemptManual(pid: 200, forceVerify: false, now: 1.6),
        "failed manual activation retries after cooldown without permanent caching"
    )
    axCache.recordManualResult(pid: 200, succeeded: true, now: 1.6)
    expect(
        axCache.manualConfirmedPIDs.contains(200)
            && !axCache.shouldAttemptManual(pid: 200, forceVerify: true, now: 2.0),
        "succeeded manual activation caches PID"
    )

    // CaretLocator.isCaretRect(_:withinEditableFrame:): keeps stepped markers inside Codex AXTextArea
    let codexTextAreaFrame = CGRect(x: 506, y: 997, width: 713, height: 40)
    expect(
        CaretLocator.isCaretRect(CGRect(x: 580, y: 1008, width: 2, height: 18), withinEditableFrame: codexTextAreaFrame),
        "caret rect inside Codex AXTextArea is accepted"
    )
    expect(
        !CaretLocator.isCaretRect(CGRect(x: 502, y: 1045, width: 29, height: 28), withinEditableFrame: codexTextAreaFrame),
        "sibling composer '+' button below AXTextArea is rejected"
    )
    expect(
        !CaretLocator.isCaretRect(CGRect(x: 539, y: 1052, width: 79, height: 15), withinEditableFrame: codexTextAreaFrame),
        "sibling composer toolbar label below AXTextArea is rejected"
    )
    expect(
        !CaretLocator.isCaretRect(CGRect(x: 42, y: 221, width: 0, height: 0), withinEditableFrame: codexTextAreaFrame),
        "window-origin zero rect outside AXTextArea is rejected"
    )
    expect(
        CaretLocator.isCaretRect(CGRect(x: 580, y: 1008, width: 2, height: 18), withinEditableFrame: nil)
            && CaretLocator.isCaretRect(CGRect(x: 580, y: 1008, width: 2, height: 18), withinEditableFrame: .zero),
        "missing or zero editableFrame falls back gracefully"
    )

    // Sidebar tabs sanity check
    expect(SettingsTab.allCases.count == 6, "Option A sidebar has 6 top-level categories")
    expect(
        SettingsTab.allCases.allSatisfy { L10n.t($0.titleKey) != $0.titleKey },
        "All sidebar tab L10n titleKeys resolve"
    )
}

func testTypingParticleSystem() {
    let ps = ParticleSystem()
    expect(ps.settings.typingPopMode == TypingPopMode.burst.rawValue, "ParticleSystem defaults to burst pop mode")
    expect(ps.settings.typingParticlesEnabled == false, "ParticleSystem defaults to characters only without triangle co-spawn")

    // Default burst mode: spawns 4 outward-moving character particles matching click shards.
    ps.addKeystroke(at: SIMD2(300, 400), text: "K")
    expect(ps.pendingKeys.count == 1 && ps.hasVisibleContent(), "queued keystroke makes particle system active")
    ps.update(now: 100.0)
    expect(ps.keyGlyphs.count == FXSettings.defaultTypingBurstCount, "burst mode spawns multiple character particles")
    expect(ps.shards.isEmpty, "default typing does not emit triangle shards unless enabled")
    expect(ps.bursts.isEmpty, "disk and rings suppressed by default")

    let beforeMove = ps.keyGlyphs.map(\.position)
    ps.update(now: 100.03)
    let movedOutward = zip(beforeMove, ps.keyGlyphs.map(\.position)).allSatisfy { a, b in
        simd_distance(a, b) > 0.01
    }
    expect(movedOutward, "burst character particles fly outward over time")

    // Optional triangle shard co-spawn + optional typing disk & rings.
    ps.settings.typingParticlesEnabled = true
    ps.settings.typingDiskEnabled = true
    ps.settings.typingRingEnabled = true
    ps.settings.typingRingScale = 1.4
    ps.settings.typingDiskLifetimeMs = 250
    ps.settings.typingRingLifetimeMs = 700
    ps.addKeystroke(at: SIMD2(320, 420), text: "A")
    ps.update(now: 100.06)
    expect(ps.shards.count == BAEffect.shards.clickCount, "co-spawn emits triangle shards alongside characters")
    expect(ps.bursts.count == 1 && ps.bursts[0].isTyping && ps.bursts[0].showDisk && ps.bursts[0].showRings, "optional typing disk and rings spawn when enabled")

    // Single pop-up mode remains available as an option.
    ps.clear()
    ps.settings.typingPopMode = TypingPopMode.single.rawValue
    ps.settings.typingParticlesEnabled = false
    ps.settings.typingDiskEnabled = false
    ps.settings.typingRingEnabled = false
    ps.settings.typingPopDistance = 40
    ps.addKeystroke(at: SIMD2(300, 400), text: "S")
    ps.update(now: 100.10)
    expect(ps.keyGlyphs.count == 1 && ps.keyGlyphs[0].mode == .single, "single mode spawns 1 upward character")
    ps.update(now: 100.13)
    expect(ps.keyGlyphs[0].currentPosition.y > 400, "single mode rises upward in AppKit coordinates")

    ps.clear()
    expect(!ps.hasActiveParticles() && ps.keyGlyphs.isEmpty && ps.pendingKeys.isEmpty, "clear drops keyGlyphs and pendingKeys")
}

func testTypingSettingsAndColorPresets() {
    let defaults = FXSettings()
    expect(defaults.typingEffectEnabled == false, "typingEffectEnabled defaults to false")
    expect(defaults.typingPopMode == TypingPopMode.burst.rawValue, "typingPopMode defaults to burst")
    expect(defaults.typingParticlesEnabled == false, "typingParticlesEnabled defaults to false")
    expect(defaults.typingDiskEnabled == false, "typingDiskEnabled defaults to false")
    expect(defaults.typingRingEnabled == false, "typingRingEnabled defaults to false")
    expect(defaults.typingBurstCount == BAEffect.shards.clickCount, "typingBurstCount matches clickCount (4)")
    expect(approx(defaults.typingSpreadScale, defaults.clickShardSpreadScale), "typingSpreadScale matches click spread default")
    expect(defaults.typingFlickerEnabled == defaults.shardFlickerEnabled, "typingFlickerEnabled matches shard flicker default")
    expect(approx(defaults.typingOpacity, defaults.triangleOpacity), "typingOpacity matches default triangleOpacity (1.0)")
    expect(approx(defaults.typingLifetimeMs, defaults.clickShardLifetimeMs), "typingLifetimeMs matches default clickShardLifetimeMs (650)")
    expect(approx(defaults.typingCaretOffsetY, 0.0), "typingCaretOffsetY defaults to 0.0")
    expect(approx(defaults.typingDiskScale, defaults.diskScale), "typingDiskScale defaults to diskScale")
    expect(approx(defaults.typingRingScale, defaults.ringScale), "typingRingScale defaults to ringScale")
    expect(defaults.typingFontName.isEmpty, "typingFontName defaults to system font")
    expect(defaults.typingFontStyle == TypingFontStyle.bold.rawValue, "typingFontStyle defaults to bold")
    expect(defaults.typingCompatElectron == true, "typingCompatElectron defaults to true")
    expect(defaults.typingEnhancedAXEnabled == true, "typingEnhancedAXEnabled defaults to true")
    expect(
        Set(defaults.typingEnhancedAXApps.map(\.bundleIdentifier)) == Set([
            "com.google.Chrome",
            "org.mozilla.firefox",
            "com.electron.lark",
            "com.openai.codex"
        ]),
        "typingEnhancedAXApps pre-populates Chrome, Firefox, Lark, and Codex"
    )

    let fragment = Data(##"{"typingEffectEnabled":true,"typingPopMode":"single","typingBurstCount":99,"typingFlickerEnabled":false,"typingCaretOffsetY":-5.0,"typingFontSize":200,"typingOpacity":2.0,"typingColor":"#123456","typingColorMode":"solid","typingDiskColor":"#FF00AA","typingDiskColorMode":"solid","typingRingColor":"#00FFAA","typingRingColorMode":"solid","typingDiskScale":5.0,"typingRingScale":0.01,"typingCompatChromium":false,"typingCompatElectron":false,"typingCompatFirefox":true,"typingEnhancedAXEnabled":false,"typingEnhancedAXApps":[{"bundleIdentifier":"com.custom.app","displayName":"CustomApp","path":"/Applications/CustomApp.app"}]}"##.utf8)
    let decoded = try! JSONDecoder().decode(FXSettings.self, from: fragment)
    expect(decoded.typingEffectEnabled == true && decoded.typingPopMode == TypingPopMode.single.rawValue, "typing mode decodes")
    expect(decoded.typingCompatElectron == false && decoded.typingEnhancedAXEnabled == false, "typing compat toggles decode and ignore legacy keys")
    expect(decoded.typingEnhancedAXApps.count == 1 && decoded.typingEnhancedAXApps[0].bundleIdentifier == "com.custom.app", "typingEnhancedAXApps decodes custom list")

    do {
        let tmpAppRoot = FileManager.default.temporaryDirectory.appendingPathComponent("ba-click-ex-enhanced-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpAppRoot) }
        let fakeApp = tmpAppRoot.appendingPathComponent("ProbeEditor.app")
        let contentsDir = fakeApp.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contentsDir, withIntermediateDirectories: true)
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>CFBundleIdentifier</key><string>com.example.probeeditor</string>
            <key>CFBundleName</key><string>ProbeEditor</string>
        </dict>
        </plist>
        """
        try plist.data(using: .utf8)?.write(to: contentsDir.appendingPathComponent("Info.plist"))

        let store = SettingsStore()
        let initialCount = store.model.typingEnhancedAXApps.count
        store.addTypingEnhancedAXApps(from: [fakeApp])
        expect(
            store.model.typingEnhancedAXApps.count == initialCount + 1
                && store.model.typingEnhancedAXApps.contains(where: { $0.bundleIdentifier == "com.example.probeeditor" }),
            "SettingsStore adds user-chosen app to typingEnhancedAXApps"
        )
        store.removeTypingEnhancedAXApp(id: "com.example.probeeditor")
        expect(
            !store.model.typingEnhancedAXApps.contains(where: { $0.bundleIdentifier == "com.example.probeeditor" }),
            "SettingsStore removes app from typingEnhancedAXApps"
        )
        store.removeTypingEnhancedAXApp(id: "com.google.Chrome")
        store.resetTypingEnhancedAXApps()
        expect(
            store.model.typingEnhancedAXApps == FXSettings.defaultTypingEnhancedAXApps,
            "SettingsStore resetTypingEnhancedAXApps restores default list"
        )
    } catch {
        expect(false, "typingEnhancedAXApps store test failed: \(error)")
    }
    expect(decoded.typingBurstCount == FXSettings.typingBurstCountMax, "typingBurstCount clamps to max")
    expect(decoded.typingFlickerEnabled == false, "typingFlickerEnabled decodes")
    expect(approx(decoded.typingCaretOffsetY, FXSettings.typingCaretOffsetYMin), "typingCaretOffsetY clamps to min")
    expect(approx(decoded.typingFontSize, FXSettings.typingFontSizeMax), "typingFontSize clamps to max")
    expect(approx(decoded.typingOpacity, 1.0), "typingOpacity clamps to 1.0")
    expect(approx(decoded.typingDiskScale, FXSettings.clickScaleMax), "typingDiskScale clamps to max")
    expect(approx(decoded.typingRingScale, FXSettings.clickScaleMin), "typingRingScale clamps to min")
    expect(decoded.typingColor == "#123456" && decoded.typingColorMode == "solid", "typing color fields decode")
    expect(decoded.typingDiskColor == "#FF00AA" && decoded.typingRingColor == "#00FFAA", "typing disk/ring colors decode")

    var config = ColorConfiguration.capture(from: decoded)
    expect(config.typingColor == "#123456" && config.typingDiskColor == "#FF00AA" && config.typingRingColor == "#00FFAA", "ColorConfiguration captures typing & typing disk/ring colors")
    config.typingColor = "#ABCDEF"
    config.typingDiskColor = "#112233"
    config.typingRingColor = "#445566"
    var target = FXSettings()
    target.typingFontSize = 48
    target.typingDiskScale = 1.3
    config.apply(to: &target)
    expect(target.typingColor == "#ABCDEF" && target.typingDiskColor == "#112233" && target.typingRingColor == "#445566", "ColorConfiguration applies typing & typing disk/ring colors")
    expect(approx(target.typingFontSize, 48) && approx(target.typingDiskScale, 1.3), "ColorConfiguration preserves non-color typing settings")
}

func testGlyphTextureCache() {
    let mask = GlyphTextureCache.rasterizeMask(
        text: "T",
        fontName: TypingFontPreset.system.rawValue,
        style: .bold,
        fontSize: 36,
        backingScale: 2
    )
    expect(mask != nil, "CoreText rasterizes glyph mask")
    if let mask {
        expect(mask.width > 8 && mask.height > 8, "rasterized glyph has non-trivial dimensions")
        let halfH = mask.height / 2
        var topSum = 0
        var bottomSum = 0
        for y in 0..<halfH {
            for x in 0..<mask.width {
                topSum += Int(mask.pixels[y * mask.width + x])
            }
        }
        for y in halfH..<mask.height {
            for x in 0..<mask.width {
                bottomSum += Int(mask.pixels[y * mask.width + x])
            }
        }
        expect(topSum > bottomSum, "upright glyph 'T' has heavier coverage in top rows (row 0 = v=0 = top)")
    }

    for sym in ["⌘", "⌃", "⌥", "⌘C", "⏎", "␣", "©"] {
        let symMask = GlyphTextureCache.rasterizeMask(
            text: sym,
            fontName: TypingFontPreset.system.rawValue,
            style: .bold,
            fontSize: 24,
            backingScale: 2
        )
        let hasInk = symMask?.pixels.contains(where: { $0 > 0 }) ?? false
        expect(hasInk, "symbol '\(sym)' rasterizes with non-zero ink")
    }
    if let single = GlyphTextureCache.rasterizeMask(text: "A", fontName: "", style: .bold, fontSize: 24, backingScale: 2),
       let combo = GlyphTextureCache.rasterizeMask(text: "⌘C", fontName: "", style: .bold, fontSize: 24, backingScale: 2) {
        expect(combo.width > single.width, "shortcut combo '⌘C' rasterizes wider than single character")
    }

    if let device = MTLCreateSystemDefaultDevice() {
        let cache = GlyphTextureCache(device: device, maxEntries: 3)
        let g1 = cache.glyph(for: "A", fontName: "", style: .bold, fontSize: 24, backingScale: 2)
        expect(g1 != nil && cache.count == 1, "cache creates Metal R8 texture")
        let _ = cache.glyph(for: "B", fontName: "", style: .bold, fontSize: 24, backingScale: 2)
        let _ = cache.glyph(for: "C", fontName: "", style: .bold, fontSize: 24, backingScale: 2)
        // Touch "A" so "B" becomes the least-recently-used entry before inserting "D".
        let g1Hit = cache.glyph(for: "A", fontName: "", style: .bold, fontSize: 24, backingScale: 2)
        let _ = cache.glyph(for: "D", fontName: "", style: .bold, fontSize: 24, backingScale: 2)
        let aRetained = cache.glyph(for: "A", fontName: "", style: .bold, fontSize: 24, backingScale: 2)
        expect(cache.count == 3, "LRU cache stays bounded at maxEntries")
        expect(g1Hit?.texture === g1?.texture && aRetained?.texture === g1?.texture, "O(1) LRU touch keeps accessed entry cached while evicting oldest")
    }
}

func testRingControlsCountJitterAutoFontAndBackoff() {
    let defaults = FXSettings()
    expect(approx(defaults.clickRingOpacity, 1.0) && approx(defaults.clickRingIntensity, 1.0), "click ring defaults preserved")
    expect(approx(defaults.typingRingOpacity, 1.0) && approx(defaults.typingRingIntensity, 1.0), "typing ring defaults preserved")
    expect(defaults.clickParticleCount == BAEffect.shards.clickCount && defaults.clickParticleCountJitter == 0, "click particle count defaults preserved")
    expect(defaults.typingParticleCount == BAEffect.shards.clickCount && defaults.typingParticleCountJitter == 0, "typing particle count defaults preserved")
    expect(defaults.typingBurstCountJitter == 0, "typing burst jitter default is 0")
    expect(!defaults.typingAutoFontSizeEnabled && approx(defaults.typingAutoFontSizeScale, 1.0), "auto font size disabled by default at 1.0x")
    expect(!defaults.typingFastBackoffEnabled && approx(defaults.typingFastBackoffSpeed, 6.0), "fast-typing backoff disabled by default at 6 keys/s")

    let json = """
    {
        "clickRingOpacity": 2.5,
        "clickRingIntensity": 9.9,
        "clickParticleCount": 99,
        "clickParticleCountJitter": 50,
        "typingAutoFontSizeEnabled": true,
        "typingAutoFontSizeScale": 9.0,
        "typingBurstCountJitter": 99,
        "typingParticleCount": 0,
        "typingParticleCountJitter": 3,
        "typingRingOpacity": -1.0,
        "typingRingIntensity": -0.5,
        "typingFastBackoffEnabled": true,
        "typingFastBackoffSpeed": 0.1,
        "typingBackoffGlyphCountBias": 2.0,
        "typingBackoffParticleCountBias": -1.0,
        "typingBackoffGlyphOpacityDrop": 0.4,
        "typingBackoffParticleOpacityDrop": 0.6,
        "typingBackoffDiskOpacityDrop": 0.3,
        "typingBackoffRingOpacityDrop": 0.8
    }
    """
    do {
        let decoded = try JSONDecoder().decode(FXSettings.self, from: Data(json.utf8))
        expect(approx(decoded.clickRingOpacity, 1.0), "clickRingOpacity clamps to 1.0")
        expect(approx(decoded.clickRingIntensity, FXSettings.ringIntensityMax), "clickRingIntensity clamps to max")
        expect(decoded.clickParticleCount == FXSettings.clickParticleCountMax, "clickParticleCount clamps to max")
        expect(decoded.clickParticleCountJitter == FXSettings.particleCountJitterMax, "clickParticleCountJitter clamps to max")
        expect(decoded.typingAutoFontSizeEnabled, "typingAutoFontSizeEnabled decodes")
        expect(approx(decoded.typingAutoFontSizeScale, FXSettings.typingAutoFontSizeScaleMax), "typingAutoFontSizeScale clamps to max")
        expect(decoded.typingBurstCountJitter == FXSettings.typingBurstCountJitterMax, "typingBurstCountJitter clamps to max")
        expect(decoded.typingParticleCount == FXSettings.typingParticleCountMin, "typingParticleCount clamps to min")
        expect(decoded.typingParticleCountJitter == 3, "typingParticleCountJitter decodes")
        expect(approx(decoded.typingRingOpacity, 0.0), "typingRingOpacity clamps to 0.0")
        expect(approx(decoded.typingRingIntensity, 0.0), "typingRingIntensity clamps to 0.0")
        expect(decoded.typingFastBackoffEnabled, "typingFastBackoffEnabled decodes")
        expect(approx(decoded.typingFastBackoffSpeed, FXSettings.typingFastBackoffSpeedMin), "typingFastBackoffSpeed clamps to min")
        expect(approx(decoded.typingBackoffGlyphCountBias, 1.0), "glyph count bias clamps to 1.0")
        expect(approx(decoded.typingBackoffParticleCountBias, 0.0), "particle count bias clamps to 0.0")

        let reEncoded = try JSONEncoder().encode(decoded)
        let roundTrip = try JSONDecoder().decode(FXSettings.self, from: reEncoded)
        expect(roundTrip.typingAutoFontSizeEnabled && roundTrip.typingParticleCountJitter == 3, "new settings round-trip through JSON")
    } catch {
        expect(false, "new settings JSON decode failed: \(error)")
    }

    // Legacy JSON without any of the new keys keeps defaults.
    if let legacy = try? JSONDecoder().decode(FXSettings.self, from: Data("{\"diskScale\": 0.5}".utf8)) {
        expect(
            approx(legacy.clickRingOpacity, 1.0)
                && legacy.clickParticleCount == BAEffect.shards.clickCount
                && !legacy.typingFastBackoffEnabled,
            "legacy JSON gets default new settings"
        )
    } else {
        expect(false, "legacy JSON decode failed")
    }

    // FastTypingBackoff pure math checks.
    expect(approx(FastTypingBackoff.pressure(keysPerSecond: 6, threshold: 6), 0), "at threshold pressure is 0")
    expect(approx(FastTypingBackoff.pressure(keysPerSecond: 9, threshold: 6), 0.5), "1.5x threshold yields 0.5 pressure")
    expect(approx(FastTypingBackoff.pressure(keysPerSecond: 20, threshold: 6), 1.0), ">=2x threshold clamps pressure to 1.0")

    let midNeutral = FastTypingBackoff.sampleCount(base: 6, jitter: 4, downBias: 0, roll: 0.5)
    let midBiased = FastTypingBackoff.sampleCount(base: 6, jitter: 4, downBias: 1.0, roll: 0.5)
    expect(midNeutral == 6 && midBiased < midNeutral, "downward bias skews median roll below base count (\(midBiased) < \(midNeutral))")
    expect(FastTypingBackoff.sampleCount(base: 5, jitter: 0, downBias: 1.0, roll: 0.0) == 5, "zero jitter stays exact even under full bias")
    expect(FastTypingBackoff.sampleCount(base: 2, jitter: 5, downBias: 0, roll: 0.0) == 0, "lower bound clamps at 0")

    expect(approx(FastTypingBackoff.opacityMultiplier(maxDrop: 0.6, pressure: 0.5), 0.7), "opacity multiplier scales linearly with drop * pressure")

    let auto14pt = FastTypingBackoff.resolvedTypingFontSize(autoEnabled: true, manualSize: 18, autoScale: 1.0, caretHeight: 17)
    let autoLarge = FastTypingBackoff.resolvedTypingFontSize(autoEnabled: true, manualSize: 18, autoScale: 1.0, caretHeight: 34)
    let autoMissing = FastTypingBackoff.resolvedTypingFontSize(autoEnabled: true, manualSize: 18, autoScale: 1.0, caretHeight: 0)
    expect(approx(auto14pt, 24.0), "14pt text (~17pt caret) at 1.00 auto scale matches default 24pt")
    expect(approx(autoLarge, 48.0), "2x caret height doubles adaptive font size")
    expect(approx(autoMissing, 18.0), "missing caret height falls back to manual size")

    expect(approx(FastTypingBackoff.resolvedTypingAdaptiveScale(autoEnabled: false, autoScale: 1.5, caretHeight: 34), 1.0), "disabled adaptive scale returns 1.0")
    expect(approx(FastTypingBackoff.resolvedTypingAdaptiveScale(autoEnabled: true, autoScale: 1.5, caretHeight: 0), 1.0), "missing caret height returns 1.0 adaptive scale")
    expect(approx(FastTypingBackoff.resolvedTypingAdaptiveScale(autoEnabled: true, autoScale: 1.0, caretHeight: 17), 1.0), "17pt caret at 1.0 autoScale gives 1.0 adaptive scale")
    expect(approx(FastTypingBackoff.resolvedTypingAdaptiveScale(autoEnabled: true, autoScale: 1.0, caretHeight: 34), 2.0), "34pt caret at 1.0 autoScale gives 2.0 adaptive scale")
    expect(approx(FastTypingBackoff.resolvedTypingAdaptiveScale(autoEnabled: true, autoScale: 1.5, caretHeight: 17), 1.5), "17pt caret at 1.5 autoScale gives 1.5 adaptive scale")
    expect(
        approx(FastTypingBackoff.resolvedTypingAdaptiveScale(autoEnabled: true, autoScale: 0.3, caretHeight: 2), FXSettings.typingAutoFontSizeMin / FXSettings.defaultTypingFontSize),
        "adaptive scale clamps to minimum ratio"
    )
    expect(
        approx(FastTypingBackoff.resolvedTypingAdaptiveScale(autoEnabled: true, autoScale: 3.0, caretHeight: 200), FXSettings.typingAutoFontSizeMax / FXSettings.defaultTypingFontSize),
        "adaptive scale clamps to maximum ratio"
    )

    // ParticleSystem integration: click jitter, typing jitter + auto font size + backoff.
    let ps = ParticleSystem()
    ps.settings.clickParticleCount = 4
    ps.settings.clickParticleCountJitter = 2
    ps.countRoll = { 0.99 } // upper bound -> 4 + 2 = 6
    ps.addClick(at: SIMD2(100, 100))
    ps.update(now: 1.0)
    expect(ps.shards.count == 6, "click particle count respects base + jitter upper bound")

    ps.clear()
    ps.settings.typingBurstCount = 4
    ps.settings.typingBurstCountJitter = 2
    ps.settings.typingParticlesEnabled = true
    ps.settings.typingParticleCount = 6
    ps.settings.typingParticleCountJitter = 2
    ps.settings.typingDiskEnabled = true
    ps.settings.typingRingEnabled = true
    ps.settings.typingAutoFontSizeEnabled = true
    ps.settings.typingAutoFontSizeScale = 1.5
    ps.settings.typingFastBackoffEnabled = true
    ps.settings.typingFastBackoffSpeed = 2.0
    ps.settings.typingBackoffGlyphCountBias = 1.0
    ps.settings.typingBackoffParticleCountBias = 1.0
    ps.settings.typingBackoffGlyphOpacityDrop = 0.5
    ps.settings.typingBackoffParticleOpacityDrop = 0.4
    ps.settings.typingBackoffDiskOpacityDrop = 0.3
    ps.settings.typingBackoffRingOpacityDrop = 0.2
    ps.countRoll = { 0.5 }

    // 4 rapid keystrokes inside 0.1s against threshold 2/s -> full pressure (1.0) on 4th keystroke.
    for i in 0..<4 {
        ps.addKeystroke(at: SIMD2(200, 200), text: "A", caretHeight: 17, now: 10.0 + Double(i) * 0.02)
    }
    ps.update(now: 10.06)
    expect(ps.keyGlyphs.last?.fontSize.map { approx($0, 36.0) } ?? false, "KeyGlyphParticle stores auto-scaled font size (24 * 1.5 = 36pt)")
    expect(approx(ps.keyGlyphs.last?.opacityMultiplier ?? -1, 0.5), "fast typing lowers glyph opacity multiplier")
    expect(approx(ps.shards.last?.opacityMultiplier ?? -1, 0.6), "fast typing lowers particle opacity multiplier")
    expect(approx(ps.bursts.last?.diskOpacityMultiplier ?? -1, 0.7), "fast typing lowers typing disk opacity multiplier")
    expect(approx(ps.bursts.last?.ringOpacityMultiplier ?? -1, 0.8), "fast typing lowers typing ring opacity multiplier")
    let biasedGlyphsLastKey = ps.keyGlyphs.suffix(6).count
    expect(biasedGlyphsLastKey > 0, "key glyphs emitted under backoff")

    // Unified adaptive scaling across typing disk, rings, particles, single pop distance, and mouse isolation.
    let psAdapt = ParticleSystem()
    psAdapt.settings.typingAutoFontSizeEnabled = true
    psAdapt.settings.typingAutoFontSizeScale = 1.0
    psAdapt.settings.typingDiskEnabled = true
    psAdapt.settings.typingRingEnabled = true
    psAdapt.settings.typingRingScale = 0.8
    psAdapt.settings.typingParticlesEnabled = true
    psAdapt.settings.typingParticleCount = 4
    psAdapt.settings.typingPopMode = TypingPopMode.burst.rawValue
    psAdapt.settings.typingBurstCount = 1

    psAdapt.addKeystroke(at: SIMD2(200, 200), text: "A", caretHeight: 17, now: 20.0)
    psAdapt.update(now: 20.0)
    expect(approx(psAdapt.bursts.last?.diskScaleMultiplier ?? 0, 1.0), "17pt caret gives 1.0 typing diskScaleMultiplier")
    let minRing1x = BAEffect.rings.radiusMin * psAdapt.settings.typingRingScale
    let maxRing1x = BAEffect.rings.radiusMax * psAdapt.settings.typingRingScale
    expect(
        psAdapt.bursts.last?.rings.allSatisfy { $0.radius >= minRing1x - 0.01 && $0.radius <= maxRing1x + 0.01 } ?? false,
        "17pt caret keeps typing rings at 1.0x range"
    )
    let minShard1x = BAEffect.shards.sizeMin * psAdapt.settings.shardScale
    let maxShard1x = BAEffect.shards.sizeMax * psAdapt.settings.shardScale
    expect(
        psAdapt.shards.allSatisfy { $0.size >= minShard1x - 0.01 && $0.size <= maxShard1x + 0.01 },
        "17pt caret keeps typing shards at 1.0x range"
    )

    psAdapt.clear()
    psAdapt.addKeystroke(at: SIMD2(200, 200), text: "B", caretHeight: 34, now: 21.0)
    psAdapt.update(now: 21.0)
    expect(approx(psAdapt.bursts.last?.diskScaleMultiplier ?? 0, 2.0), "34pt caret doubles typing diskScaleMultiplier to 2.0")
    expect(
        psAdapt.bursts.last?.rings.allSatisfy { $0.radius >= minRing1x * 2 - 0.01 && $0.radius <= maxRing1x * 2 + 0.01 } ?? false,
        "34pt caret doubles typing ring radii"
    )
    expect(
        psAdapt.shards.allSatisfy { $0.size >= minShard1x * 2 - 0.01 && $0.size <= maxShard1x * 2 + 0.01 },
        "34pt caret doubles typing particle sizes"
    )

    // Single pop mode doubles vertical pop distance at 2x caret height.
    psAdapt.clear()
    psAdapt.settings.typingPopMode = TypingPopMode.single.rawValue
    psAdapt.settings.typingPopDistance = 40
    psAdapt.addKeystroke(at: SIMD2(200, 200), text: "S", caretHeight: 17, now: 22.0)
    psAdapt.update(now: 22.0)
    let pop1x = psAdapt.keyGlyphs.last?.offsetVector.y ?? 0
    psAdapt.addKeystroke(at: SIMD2(200, 200), text: "L", caretHeight: 34, now: 22.1)
    psAdapt.update(now: 22.1)
    let pop2x = psAdapt.keyGlyphs.last?.offsetVector.y ?? 0
    expect(approx(pop1x, 40) && approx(pop2x, 80), "single mode pop distance doubles at 2x caret height")

    // Mouse clicks stay completely unaffected by typing adaptive scale.
    psAdapt.clear()
    psAdapt.settings.ringScale = 0.8
    psAdapt.settings.clickParticleCount = 4
    psAdapt.addClick(at: SIMD2(300, 300))
    psAdapt.update(now: 23.0)
    let minClickRing = BAEffect.rings.radiusMin * psAdapt.settings.ringScale
    let maxClickRing = BAEffect.rings.radiusMax * psAdapt.settings.ringScale
    expect(approx(psAdapt.bursts.last?.diskScaleMultiplier ?? 0, 1.0), "mouse click keeps diskScaleMultiplier at 1.0")
    expect(
        psAdapt.bursts.last?.rings.allSatisfy { $0.radius >= minClickRing - 0.01 && $0.radius <= maxClickRing + 0.01 } ?? false,
        "mouse click keeps ring radii at 1.0x"
    )
    expect(
        psAdapt.shards.allSatisfy { $0.size >= minShard1x - 0.01 && $0.size <= maxShard1x + 0.01 },
        "mouse click keeps shard sizes at 1.0x"
    )

    // Headless Metal Renderer smoke test for ring opacity = 0 vs visible ring + typing glyph.
    if let device = MTLCreateSystemDefaultDevice(),
       let renderer = Renderer(device: device, colorPixelFormat: .bgra8Unorm, boundsSize: CGSize(width: 128, height: 128), backingScale: 1.0) {
        let texDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 128, height: 128, mipmapped: false)
        texDesc.usage = [.renderTarget, .shaderRead]
        texDesc.storageMode = .shared
        if let targetTex = device.makeTexture(descriptor: texDesc) {
            func maxAlpha() -> UInt8 {
                var bytes = [UInt8](repeating: 0, count: 128 * 128 * 4)
                targetTex.getBytes(&bytes, bytesPerRow: 128 * 4, from: MTLRegionMake2D(0, 0, 128, 128), mipmapLevel: 0)
                var m: UInt8 = 0
                for i in stride(from: 3, to: bytes.count, by: 4) {
                    if bytes[i] > m { m = bytes[i] }
                }
                return m
            }

            var s = FXSettings()
            s.clickDiskOpacity = 0
            s.clickParticleCount = 0
            s.clickRingOpacity = 0
            s.clickBloomStrength = 0.2
            s.trailAlwaysVisible = false
            renderer.applySettings(s)
            renderer.particleSystem.addClick(at: SIMD2(64, 64))
            renderer.renderOffscreen(to: targetTex, now: 100.0)
            renderer.renderOffscreen(to: targetTex, now: 100.06)
            expect(maxAlpha() == 0, "zero ring opacity produces zero pixels & zero ring bloom")

            s.clickRingOpacity = 1.0
            s.clickRingIntensity = 1.5
            renderer.applySettings(s)
            renderer.particleSystem.addClick(at: SIMD2(64, 64))
            renderer.particleSystem.addKeystroke(at: SIMD2(64, 64), text: "K", caretHeight: 24, now: 101.0)
            renderer.renderOffscreen(to: targetTex, now: 101.0)
            renderer.renderOffscreen(to: targetTex, now: 101.05)
            expect(maxAlpha() > 10, "offscreen Metal renderer draws ring & key glyph cleanly")
        }
    }
}

// MARK: - Render decoupling, 4K cap, ROI bloom, and composable load protection

func testRenderDecouplingAndLoadProtection() {
    // 1) 4K overlay resolution cap vs native uncapped rendering
    let r1080 = Renderer.resolvedDrawableSize(boundsSize: CGSize(width: 1920, height: 1080), backingScale: 2.0, cap4K: true)
    expect(r1080 == CGSize(width: 3840, height: 2160), "4K@2x native (3840x2160) fits 4K pixel budget without downscale")

    let rMBP16 = Renderer.resolvedDrawableSize(boundsSize: CGSize(width: 1728, height: 1117), backingScale: 2.0, cap4K: true)
    expect(rMBP16 == CGSize(width: 3456, height: 2234), "MBP 16\" (3456x2234) stays under 4K pixel budget")

    let r4K1x = Renderer.resolvedDrawableSize(boundsSize: CGSize(width: 3840, height: 2160), backingScale: 1.0, cap4K: true)
    expect(r4K1x == CGSize(width: 3840, height: 2160), "4K@1x stays 3840x2160")

    let r5KCapped = Renderer.resolvedDrawableSize(boundsSize: CGSize(width: 2560, height: 1440), backingScale: 2.0, cap4K: true)
    expect(r5KCapped == CGSize(width: 3840, height: 2160), "5K (5120x2880) caps proportionally to 3840x2160")

    let r6KCapped = Renderer.resolvedDrawableSize(boundsSize: CGSize(width: 3008, height: 1692), backingScale: 2.0, cap4K: true)
    expect(r6KCapped.width * r6KCapped.height <= Renderer.max4KPixelBudget + 8192, "6K caps near 4K pixel budget")

    let r8KCapped = Renderer.resolvedDrawableSize(boundsSize: CGSize(width: 3840, height: 2160), backingScale: 2.0, cap4K: true)
    expect(r8KCapped == CGSize(width: 3840, height: 2160), "8K (7680x4320) caps proportionally to 3840x2160")

    let rPortrait8K = Renderer.resolvedDrawableSize(boundsSize: CGSize(width: 2160, height: 3840), backingScale: 2.0, cap4K: true)
    expect(rPortrait8K == CGSize(width: 2160, height: 3840), "portrait 8K caps proportionally to 2160x3840")

    let r8KUncapped = Renderer.resolvedDrawableSize(boundsSize: CGSize(width: 3840, height: 2160), backingScale: 2.0, cap4K: false)
    expect(r8KUncapped == CGSize(width: 7680, height: 4320), "cap4K=false preserves full native 7680x4320")

    // 2) Bloom ROI geometry & Y-flip
    let levelSizes = [(width: 1920, height: 1080), (width: 960, height: 540), (width: 480, height: 270)]
    let topROIs = Renderer.computeBloomROIs(
        minPt: SIMD2(100, 2000),
        maxPt: SIMD2(300, 2160),
        viewportSize: SIMD2(3840, 2160),
        levelSizes: levelSizes
    )
    expect(topROIs.count == 3, "computeBloomROIs returns one ROI per mip level")
    expect(topROIs[0].minY == 0 && topROIs[0].maxY < 600, "top-of-screen viewport Y maps to minY=0 in top-down Metal texture")
    expect(topROIs[0].width < levelSizes[0].width && topROIs[0].height < levelSizes[0].height, "small emitter produces tight ROI smaller than full screen")
    let bottomROIs = Renderer.computeBloomROIs(
        minPt: SIMD2(100, 0),
        maxPt: SIMD2(300, 120),
        viewportSize: SIMD2(3840, 2160),
        levelSizes: levelSizes
    )
    expect(bottomROIs[0].maxY == levelSizes[0].height && bottomROIs[0].minY > 500, "bottom-of-screen viewport Y maps to maxY=texHeight")
    let uv = topROIs[0].validUV
    expect(uv.x >= 0 && uv.z <= 1 && uv.y == 0 && uv.w < 1, "validUV strictly stays within written ROI texels")
    let clampedROI = Renderer.computeBloomROIs(
        minPt: SIMD2(0, 0),
        maxPt: SIMD2(3840, 2160),
        viewportSize: SIMD2(3840, 2160),
        levelSizes: levelSizes
    )
    expect(clampedROI[0].minX == 0 && clampedROI[0].maxX == 1920 && clampedROI[0].minY == 0 && clampedROI[0].maxY == 1080, "full-screen ROI clamps cleanly")

    // 3) Composable LoadProtectionController escalation, policy toggles, pause backoff, and recovery
    var lp = LoadProtectionController()
    var offPolicy = LoadProtectionPolicy()
    offPolicy.enabled = false
    for i in 0..<10 {
        lp.recordFrameCompletion(turnaroundMs: 250, at: 10.0 + Double(i) * 0.05, policy: offPolicy)
    }
    let offDecision = lp.decision(at: 10.6, pacerDegraded: true, policy: offPolicy)
    expect(offDecision == .normal, "disabled high-load protection never degrades even at 250ms")

    // Escalation with all defaults on (threshold = 20ms)
    lp.reset()
    let defaultPolicy = LoadProtectionPolicy()
    var t = 100.0
    for _ in 0..<6 {
        t += 0.03
        lp.recordFrameCompletion(turnaroundMs: 24, at: t, policy: defaultPolicy)
    }
    let mild = lp.decision(at: t, pacerDegraded: false, policy: defaultPolicy)
    expect(mild.level == 1 && mild.skipBloom && mild.drawIntervalMultiplier == 2 && !mild.reduceParticles && !mild.pauseRendering, "24ms sustained reaches mild level 1")

    for _ in 0..<8 {
        t += 0.05
        lp.recordFrameCompletion(turnaroundMs: 36, at: t, policy: defaultPolicy)
    }
    let moderate = lp.decision(at: t, pacerDegraded: false, policy: defaultPolicy)
    expect(moderate.level == 2 && moderate.skipBloom && moderate.drawIntervalMultiplier >= 2 && !moderate.pauseRendering, "36ms sustained reaches moderate level 2")

    // Uncheck throttleFPS and pauseOverlay, check reduceParticles -> composable matrix
    var customPolicy = defaultPolicy
    customPolicy.throttleFPS = false
    customPolicy.pauseOverlay = false
    customPolicy.reduceParticles = true
    let composed = lp.decision(at: t, pacerDegraded: false, policy: customPolicy)
    expect(composed.skipBloom && composed.reduceParticles && composed.drawIntervalMultiplier == 1 && !composed.pauseRendering, "checkboxes compose independently at level 2")

    // Severe spike triggers pause with backoff
    t += 0.05
    lp.recordFrameCompletion(turnaroundMs: 120, at: t, policy: defaultPolicy)
    let paused = lp.decision(at: t + 0.1, pacerDegraded: false, policy: defaultPolicy)
    expect(paused.pauseRendering && paused.level == 3, "severe GPU spike triggers temporary overlay pause")
    let unpausedProbe = lp.decision(at: t + LoadProtectionController.initialPauseDuration + 0.05, pacerDegraded: false, policy: defaultPolicy)
    expect(!unpausedProbe.pauseRendering, "overlay auto-probes again after pause window expires")

    // Recovery after healthy frames (< threshold * 0.65 = 13ms)
    var rt = t + 0.7
    for _ in 0..<25 {
        rt += 0.016
        lp.recordFrameCompletion(turnaroundMs: 2.0, at: rt, policy: defaultPolicy)
    }
    let recovered = lp.decision(at: rt, pacerDegraded: false, policy: defaultPolicy)
    expect(recovered == .normal, "healthy 2ms frames recover back to level 0")

    // Idle reset gap clears stale pressure
    lp.recordFrameCompletion(turnaroundMs: 35, at: rt + 2.0, policy: defaultPolicy)
    expect(lp.level <= 2, "idle reset gap starts fresh EMA")
    let staleIdleDecision = lp.decision(at: rt + 4.0, pacerDegraded: false, policy: defaultPolicy)
    expect(staleIdleDecision.level == 0 && !staleIdleDecision.skipBloom, "stale pressure clears after idle gap")

    // Draw throttling cadence
    var throttledLP = LoadProtectionController()
    for i in 0..<6 {
        throttledLP.recordFrameCompletion(turnaroundMs: 24, at: 200.0 + Double(i) * 0.02, policy: defaultPolicy)
    }
    let budget = 1.0 / 60.0
    let s1 = throttledLP.shouldSubmitDraw(at: 201.0, budget: budget, pacerDegraded: false, policy: defaultPolicy)
    let s2 = throttledLP.shouldSubmitDraw(at: 201.0 + budget, budget: budget, pacerDegraded: false, policy: defaultPolicy)
    let s3 = throttledLP.shouldSubmitDraw(at: 201.0 + budget * 2.0, budget: budget, pacerDegraded: false, policy: defaultPolicy)
    expect(s1.shouldDraw && !s2.shouldDraw && s3.shouldDraw, "drawIntervalMultiplier=2 halves submit rate")

    // 4) FXSettings persistence & threshold clamping for new fields
    let defaults = FXSettings()
    expect(defaults.overlayCap4KEnabled == true, "overlayCap4KEnabled defaults to true")
    expect(defaults.highLoadProtectionEnabled == true, "highLoadProtectionEnabled defaults to true")
    expect(approx(defaults.highLoadThresholdMs, 20.0), "highLoadThresholdMs defaults to 20ms")
    expect(defaults.highLoadDisableBloom == true, "highLoadDisableBloom defaults to true")
    expect(defaults.highLoadThrottleFPS == true, "highLoadThrottleFPS defaults to true")
    expect(defaults.highLoadReduceParticles == false, "highLoadReduceParticles defaults to false")
    expect(defaults.highLoadPauseOverlay == true, "highLoadPauseOverlay defaults to true")
    expect(defaults.highLoadHideOnWindowDrag == true, "highLoadHideOnWindowDrag defaults to true")

    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("baclick-lp-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let fileURL = tmp.appendingPathComponent("settings.json")
    var customSettings = FXSettings()
    customSettings.overlayCap4KEnabled = false
    customSettings.highLoadProtectionEnabled = true
    customSettings.highLoadThresholdMs = 999
    customSettings.highLoadDisableBloom = false
    customSettings.highLoadReduceParticles = true
    customSettings.highLoadThrottleFPS = false
    customSettings.highLoadPauseOverlay = false
    customSettings.highLoadHideOnWindowDrag = false
    try? FXSettings.write(customSettings, to: fileURL)
    if let data = try? Data(contentsOf: fileURL),
       let decoded = try? JSONDecoder().decode(FXSettings.self, from: data) {
        expect(decoded.overlayCap4KEnabled == false, "round-trip overlayCap4KEnabled=false")
        expect(approx(decoded.highLoadThresholdMs, FXSettings.highLoadThresholdMaxMs), "clamps highLoadThresholdMs to max 60")
        expect(decoded.highLoadDisableBloom == false && decoded.highLoadReduceParticles == true, "round-trip composable toggles")
        expect(decoded.highLoadThrottleFPS == false && decoded.highLoadPauseOverlay == false, "round-trip throttle/pause toggles")
        expect(decoded.highLoadHideOnWindowDrag == false, "round-trip highLoadHideOnWindowDrag=false")
    } else {
        expect(false, "new high-load settings JSON round-trip succeeded")
    }

    // 5) SystemGPUMonitor parser + system GPU hysteresis
    expect(SystemGPUMonitor.parseUtilizationPercent(from: ["Device Utilization %": 62, "Renderer Utilization %": 89]) == 89, "SystemGPUMonitor takes max of device/renderer utilization")
    expect(SystemGPUMonitor.parseUtilizationPercent(from: ["Device Utilization %": 135]) == 100, "SystemGPUMonitor clamps above 100")
    expect(SystemGPUMonitor.parseUtilizationPercent(from: [:]) == nil, "SystemGPUMonitor returns nil when keys absent")

    var gpuLP = LoadProtectionController()
    gpuLP.recordSystemGPUUtilization(90, at: 10.0, policy: offPolicy)
    expect(gpuLP.decision(at: 10.0, pacerDegraded: false, policy: offPolicy) == .normal, "disabled policy ignores system GPU utilization")

    gpuLP.reset()
    var gt = 50.0
    for _ in 0..<8 {
        gt += 0.25
        gpuLP.recordSystemGPUUtilization(78, at: gt, policy: defaultPolicy)
    }
    let gpuMod = gpuLP.decision(at: gt, pacerDegraded: false, policy: defaultPolicy)
    expect(gpuMod.level >= 2 && gpuMod.skipBloom && !gpuMod.pauseRendering, "78% sustained GPU reaches level 2 without pausing")

    for _ in 0..<6 {
        gt += 0.25
        gpuLP.recordSystemGPUUtilization(92, at: gt, policy: defaultPolicy)
    }
    let gpuSev = gpuLP.decision(at: gt, pacerDegraded: false, policy: defaultPolicy)
    expect(gpuSev.level == 3 && gpuSev.pauseRendering, "92% sustained GPU reaches level 3 and pauses overlay")

    for _ in 0..<10 {
        gt += 0.25
        gpuLP.recordSystemGPUUtilization(25, at: gt, policy: defaultPolicy)
    }
    let gpuRec = gpuLP.decision(at: gt + 1.0, pacerDegraded: false, policy: defaultPolicy)
    expect(gpuRec == .normal, "25% healthy GPU recovers back to level 0")

    // 6) WindowDragDetector pure geometry predicates
    let cgPt = WindowDragDetector.toCGPoint(NSPoint(x: 200, y: 900), primaryScreenHeight: 1080)
    expect(approx(Float(cgPt.x), 200) && approx(Float(cgPt.y), 180), "toCGPoint flips Y relative to primaryScreenHeight")

    let winBefore: [UInt32: CGRect] = [
        10: CGRect(x: 100, y: 100, width: 600, height: 400),
        20: CGRect(x: 900, y: 100, width: 400, height: 400),
    ]
    let winMoved: [UInt32: CGRect] = [
        10: CGRect(x: 112, y: 100, width: 600, height: 400),
        20: CGRect(x: 900, y: 100, width: 400, height: 400),
    ]
    let winResized: [UInt32: CGRect] = [
        10: CGRect(x: 100, y: 100, width: 615, height: 400),
        20: CGRect(x: 900, y: 100, width: 400, height: 400),
    ]
    let unrelatedMoved: [UInt32: CGRect] = [
        10: CGRect(x: 100, y: 100, width: 600, height: 400),
        20: CGRect(x: 950, y: 140, width: 400, height: 400),
    ]
    expect(
        WindowDragDetector.hasWindowMovedOrResized(startPointCG: CGPoint(x: 250, y: 115), before: winBefore, after: winMoved),
        "detects titlebar window move"
    )
    expect(
        WindowDragDetector.hasWindowMovedOrResized(startPointCG: CGPoint(x: 704, y: 250), before: winBefore, after: winResized),
        "detects window resize near edge within edgeMargin"
    )
    expect(
        !WindowDragDetector.hasWindowMovedOrResized(startPointCG: CGPoint(x: 250, y: 250), before: winBefore, after: winBefore),
        "does not trigger during text selection / slider drag inside stationary window"
    )
    expect(
        !WindowDragDetector.hasWindowMovedOrResized(startPointCG: CGPoint(x: 250, y: 250), before: winBefore, after: unrelatedMoved),
        "ignores unrelated background window movement"
    )

    // 7) Headless Metal ROI bloom + skipBloom smoke test
    if let device = MTLCreateSystemDefaultDevice(),
       let renderer = Renderer(device: device, colorPixelFormat: .bgra8Unorm, boundsSize: CGSize(width: 256, height: 256), backingScale: 1.0) {
        let texDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 256, height: 256, mipmapped: false)
        texDesc.usage = [.renderTarget, .shaderRead]
        texDesc.storageMode = .shared
        if let targetTex = device.makeTexture(descriptor: texDesc) {
            func maxAlpha() -> UInt8 {
                var bytes = [UInt8](repeating: 0, count: 256 * 256 * 4)
                targetTex.getBytes(&bytes, bytesPerRow: 256 * 4, from: MTLRegionMake2D(0, 0, 256, 256), mipmapLevel: 0)
                var m: UInt8 = 0
                for i in stride(from: 3, to: bytes.count, by: 4) {
                    if bytes[i] > m { m = bytes[i] }
                }
                return m
            }
            var s = FXSettings()
            s.trailAlwaysVisible = false
            renderer.applySettings(s)
            renderer.particleSystem.addClick(at: SIMD2(40, 220))
            renderer.renderOffscreen(to: targetTex, now: 10.0, skipBloom: false)
            renderer.renderOffscreen(to: targetTex, now: 10.05, skipBloom: false)
            expect(maxAlpha() > 10, "ROI-bounded compute bloom renders visible output")

            renderer.renderOffscreen(to: targetTex, now: 10.08, skipBloom: true)
            expect(maxAlpha() > 10, "skipBloom=true still renders visible core particles")
        }
    }
}

testBAEval()
testParticleSystem()
testThemeSampler()
testThemeLibraryAndSpawn()
testBloomCompositeVisibleOnWhite()
testEffectColoring()
testDisabledApps()
testTrailAnchorStale()
testFXSettings()
testL10n()
testL10nJapanese()
testSliderRowLayout()
testSettingsPanelCloseHotkey()
testSettingsStore()
testSettingsResetToDefaults()
testVersionCompare()

func testCompactOverlayRegion() {
    let screen = SIMD2<Float>(3840, 2160)
    var planner = OverlayRegionPlanner()

    // Legacy mode: always the full display.
    let full = planner.plan(contentMin: SIMD2(100, 100), contentMax: SIMD2(200, 200), screenSize: screen, compact: false, now: 0)
    expect(full == OverlayRegion.full(screen), "compact=false keeps full-screen region")

    planner.reset()
    // A click burst near the middle: small, grid-snapped region that covers it.
    let lo = SIMD2<Float>(1800, 1000), hi = SIMD2<Float>(2000, 1150)
    let r1 = planner.plan(contentMin: lo, contentMax: hi, screenSize: screen, compact: true, now: 0)
    expect(r1.contains(min: lo, max: hi), "compact region covers content")
    expect(r1.area < full.area * 0.1, "compact region is far smaller than the display")
    expect(OverlayRegionPlanner.sizeBuckets.contains(r1.width)
        && OverlayRegionPlanner.sizeBuckets.contains(r1.height), "region size snaps to coarse bucket")
    expect(r1.width >= (hi.x - lo.x) + 2 * OverlayRegionPlanner.slack - 0.5, "region keeps slack around content")
    expect(OverlayRegionPlanner.shrinkDelay >= 2.5, "shrink delay prevents IOSurface thrashing")

    // Small motion inside the slack: region is sticky (no relocation).
    let r2 = planner.plan(contentMin: lo + SIMD2(40, -30), contentMax: hi + SIMD2(40, -30), screenSize: screen, compact: true, now: 0.016)
    expect(r2 == r1, "small motion keeps the same region")

    // Content moves away but still fits the current size: slide only (same drawable size).
    let far = SIMD2<Float>(600, 300)
    let r3 = planner.plan(contentMin: lo + far, contentMax: hi + far, screenSize: screen, compact: true, now: 0.032)
    expect(r3.width == r1.width && r3.height == r1.height, "moving content slides region without resizing")
    expect(r3.contains(min: lo + far, max: hi + far), "slid region covers moved content")

    // Content grows (long trail): region grows to cover it.
    let bigLo = SIMD2<Float>(500, 400), bigHi = SIMD2<Float>(2600, 1500)
    let r4 = planner.plan(contentMin: bigLo, contentMax: bigHi, screenSize: screen, compact: true, now: 0.05)
    expect(r4.contains(min: bigLo, max: bigHi), "grown region covers long trail")
    expect(r4.fits(in: screen), "grown region stays on screen")

    // Content shrinks back: oversized region persists through shrinkDelay (2.5s), then shrinks.
    let r5 = planner.plan(contentMin: lo, contentMax: hi, screenSize: screen, compact: true, now: 0.1)
    expect(r5 == r4, "oversized region is kept during shrink delay")
    let r5b = planner.plan(contentMin: lo, contentMax: hi, screenSize: screen, compact: true, now: 1.5)
    expect(r5b == r4, "oversized region stays sticky before 2.5s delay elapses")
    let r6 = planner.plan(contentMin: lo, contentMax: hi, screenSize: screen, compact: true, now: 0.1 + OverlayRegionPlanner.shrinkDelay + 0.01)
    expect(r6.area < r4.area && r6.contains(min: lo, max: hi), "oversized region shrinks after delay")

    // Empty frame keeps (clears) the current region.
    let r7 = planner.plan(contentMin: nil, contentMax: nil, screenSize: screen, compact: true, now: 1.0)
    expect(r7 == r6, "empty frame clears the currently presented region")

    // Edge content: clamped inside the display and still covering content.
    let edgeLo = SIMD2<Float>(-50, 2100), edgeHi = SIMD2<Float>(60, 2200)
    let r8 = planner.plan(contentMin: edgeLo, contentMax: edgeHi, screenSize: screen, compact: true, now: 2.0)
    expect(r8.fits(in: screen) && r8.x == 0 && r8.maxY <= 2160.5, "edge region clamped to display")
    expect(r8.contains(min: SIMD2(0, 2100), max: SIMD2(60, 2160)), "edge region covers on-screen part")

    // Screen shrink invalidates an off-screen region.
    let small = SIMD2<Float>(1440, 900)
    let r9 = planner.plan(contentMin: SIMD2(100, 100), contentMax: SIMD2(150, 150), screenSize: small, compact: true, now: 3.0)
    expect(r9.fits(in: small), "region revalidated after display change")

    // Pixel size follows the effective scale.
    let px = OverlayRegion(x: 0, y: 0, width: 512, height: 256).pixelSize(scale: 2)
    expect(px.width == 1024 && px.height == 512, "region pixel size uses effective scale")
    let vp = OverlayRegion(x: 64, y: 128, width: 512, height: 256).viewport
    expect(vp == SIMD4<Float>(64, 128, 512, 256), "viewport uniform = origin + size")

    // Settings default + round-trip.
    expect(FXSettings().overlayCompactRegionEnabled == true, "overlayCompactRegionEnabled defaults to true")
    var custom = FXSettings()
    custom.overlayCompactRegionEnabled = false
    if let data = try? JSONEncoder().encode(custom),
       let decoded = try? JSONDecoder().decode(FXSettings.self, from: data) {
        expect(decoded.overlayCompactRegionEnabled == false, "round-trip overlayCompactRegionEnabled=false")
    } else {
        expect(false, "overlayCompactRegionEnabled JSON round-trip succeeded")
    }
    if let legacy = try? JSONDecoder().decode(FXSettings.self, from: Data("{}".utf8)) {
        expect(legacy.overlayCompactRegionEnabled == true, "legacy settings without key default to compact region")
    }

    // Window-drag probe schedule: early checkpoints, then rate-limited continuous probes.
    expect(WindowDragDetector.shouldProbe(distanceFromStart: 4, lastProbedDistance: 0, distanceFromLastProbe: 4, sinceLastProbe: .infinity, probeCount: 0),
           "first probe at 4pt")
    expect(!WindowDragDetector.shouldProbe(distanceFromStart: 10, lastProbedDistance: 4, distanceFromLastProbe: 6, sinceLastProbe: 0.2, probeCount: 1),
           "waits for next early checkpoint")
    expect(WindowDragDetector.shouldProbe(distanceFromStart: 200, lastProbedDistance: 60, distanceFromLastProbe: 20, sinceLastProbe: 0.1, probeCount: 5),
           "keeps probing after 48pt (late drags)")
    expect(!WindowDragDetector.shouldProbe(distanceFromStart: 200, lastProbedDistance: 60, distanceFromLastProbe: 20, sinceLastProbe: 0.02, probeCount: 5),
           "continuous probes are rate-limited")
    expect(!WindowDragDetector.shouldProbe(distanceFromStart: 200, lastProbedDistance: 60, distanceFromLastProbe: 20, sinceLastProbe: 1, probeCount: WindowDragDetector.maxProbesPerPress),
           "probe count is capped per press")

    // Delayed-baseline recovery: window already moved past startPointCG, cursor sits inside afterRect.
    let delayedBefore: [UInt32: CGRect] = [
        42: CGRect(x: 400, y: 200, width: 500, height: 300),
        99: CGRect(x: 1100, y: 200, width: 400, height: 300),
    ]
    let delayedAfter: [UInt32: CGRect] = [
        42: CGRect(x: 460, y: 200, width: 500, height: 300),
        99: CGRect(x: 1180, y: 240, width: 400, height: 300),
    ]
    expect(
        WindowDragDetector.hasWindowMovedOrResized(
            startPointCG: CGPoint(x: 350, y: 220),
            currentPointCG: CGPoint(x: 480, y: 220),
            before: delayedBefore,
            after: delayedAfter
        ),
        "delayed baseline detects window when currentPointCG lands inside afterRect"
    )
    expect(
        !WindowDragDetector.hasWindowMovedOrResized(
            startPointCG: CGPoint(x: 100, y: 100),
            currentPointCG: CGPoint(x: 150, y: 150),
            before: delayedBefore,
            after: delayedAfter
        ),
        "delayed baseline still ignores unrelated window movement"
    )

    // SystemGPUMonitor reads Tiler Utilization %.
    expect(
        SystemGPUMonitor.parseUtilizationPercent(from: ["Device Utilization %": 30, "Tiler Utilization %": 82]) == 82,
        "SystemGPUMonitor reads Tiler Utilization %"
    )

    // LoadProtectionController: recordInFlightStall immediately pauses at level 3.
    var stallLP = LoadProtectionController()
    let defaultPolicy = LoadProtectionPolicy()
    stallLP.recordInFlightStall(elapsedMs: 65.0, at: 500.0, policy: defaultPolicy)
    let stallDecision = stallLP.decision(at: 500.05, pacerDegraded: false, policy: defaultPolicy)
    expect(stallDecision.level == 3 && stallDecision.pauseRendering, "in-flight stall immediately pauses overlay at level 3")

    // Asymmetric EMA rises faster on spikes than it decays on drops.
    var emaLP = LoadProtectionController()
    emaLP.recordFrameCompletion(turnaroundMs: 10.0, at: 10.0, policy: defaultPolicy)
    emaLP.recordFrameCompletion(turnaroundMs: 50.0, at: 10.05, policy: defaultPolicy)
    let afterRise = emaLP.gpuTurnaroundEMA
    expect(afterRise > 28.0, "asymmetric EMA rises faster on spikes (got \(afterRise))")
    emaLP.recordFrameCompletion(turnaroundMs: 10.0, at: 10.10, policy: defaultPolicy)
    let dropDelta = afterRise - emaLP.gpuTurnaroundEMA
    let riseDelta = afterRise - 10.0
    expect(dropDelta < riseDelta, "asymmetric EMA decays more gently than it rises")
}

testAppInfoVersion()
testProxyURLs()
testDrawPacer()
testScreenGeometryRouting()
testScreenshotUIMonitor()
testSingleInstanceLock()
testSettingsStorage()
testClickButtonColorAndHoldFeatures()
testClickShardSpreadAndLifetime()
testPerformanceRefactorPipelinesAndMonitors()
testRenderDecouplingAndLoadProtection()
testCompactOverlayRegion()
testSlowTrailGeneration()
testGlobalColorOffset()
testColorPresets()
testLogicalPointScaling()
testTrailCurveSmoothing()
testTypingKeyFilter()
testCaretLocatorValidation()
testTypingParticleSystem()
testTypingSettingsAndColorPresets()
testGlyphTextureCache()
testRingControlsCountJitterAutoFontAndBackoff()
testUpToDateLabel()
testAutoCheckThrottle()
testHomebrewInstallDetection()
testUpdateHelperScript()
testUpdateCheckLive()

print("passed: \(passed), failed: \(failures)")
if failures > 0 {
    exit(1)
}
