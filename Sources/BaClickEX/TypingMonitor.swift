import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreText
import Foundation

/// Formats pressed keys, shortcuts, function keys, and modifier changes for
/// the typing pop-up while keeping Shift-only input showing just the typed glyph.
enum TypingKeyFilter {
    private static let specialKeySymbols: [UInt16: String] = [
        0x24: "⏎", // Return
        0x4C: "⏎", // Keypad Enter
        0x31: "␣", // Space
        0x33: "⌫", // Delete / Backspace
        0x75: "⌦", // Forward Delete
        0x30: "⇥", // Tab
        0x35: "⎋", // Escape
        0x7B: "←", // Left Arrow
        0x7C: "→", // Right Arrow
        0x7D: "↓", // Down Arrow
        0x7E: "↑", // Up Arrow
        0x73: "↖", // Home
        0x77: "↘", // End
        0x74: "⇞", // Page Up
        0x79: "⇟", // Page Down
        0x7A: "F1",
        0x78: "F2",
        0x63: "F3",
        0x76: "F4",
        0x60: "F5",
        0x61: "F6",
        0x62: "F7",
        0x64: "F8",
        0x65: "F9",
        0x6D: "F10",
        0x67: "F11",
        0x6F: "F12",
    ]

    static func specialKeySymbol(for keyCode: UInt16) -> String? {
        specialKeySymbols[keyCode]
    }

    static func modifierPrefix(for flags: NSEvent.ModifierFlags, includeShift: Bool) -> String {
        var result = ""
        if flags.contains(.control) { result.append("⌃") }
        if flags.contains(.option) { result.append("⌥") }
        if includeShift && flags.contains(.shift) { result.append("⇧") }
        if flags.contains(.command) { result.append("⌘") }
        return result
    }

    /// Returns newly pressed ⌃ / ⌥ / ⌘ symbols on `flagsChanged`; ignores Shift
    /// presses and modifier key releases.
    static func standaloneModifierText(
        previousFlags: NSEvent.ModifierFlags,
        currentFlags: NSEvent.ModifierFlags
    ) -> String? {
        let relevant: NSEvent.ModifierFlags = [.control, .option, .command]
        let added = currentFlags.intersection(relevant).subtracting(previousFlags.intersection(relevant))
        guard !added.isEmpty else { return nil }
        return modifierPrefix(for: added, includeShift: false)
    }

    private static func cleanPrintableChar(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        var cleaned = ""
        for scalar in raw.unicodeScalars {
            // Skip ASCII control chars, DEL, and macOS function-key private-use range.
            if scalar.value < 0x20 || scalar.value == 0x7F || (0xF700...0xF8FF).contains(scalar.value) {
                continue
            }
            cleaned.unicodeScalars.append(scalar)
        }
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let first = trimmed.first else {
            return nil
        }
        return String(first)
    }

    static func displayText(
        characters: String?,
        charactersIgnoringModifiers: String?,
        keyCode: UInt16,
        modifierFlags: NSEvent.ModifierFlags
    ) -> String? {
        let hasShortcutMod = !modifierFlags.intersection([.command, .control]).isEmpty
        if hasShortcutMod {
            let keyLabel = specialKeySymbol(for: keyCode)
                ?? cleanPrintableChar(charactersIgnoringModifiers)?.uppercased()
                ?? cleanPrintableChar(characters)?.uppercased()
            guard let keyLabel else { return nil }
            let prefix = modifierPrefix(for: modifierFlags, includeShift: modifierFlags.contains(.shift))
            return prefix + keyLabel
        }

        if let special = specialKeySymbol(for: keyCode) {
            let includeShift = modifierFlags.contains(.shift) && special != "␣"
            let prefix = modifierPrefix(for: modifierFlags, includeShift: includeShift)
            return prefix + special
        }

        if modifierFlags.contains(.option) {
            if let actual = cleanPrintableChar(characters) {
                return actual
            }
            if let base = cleanPrintableChar(charactersIgnoringModifiers)?.uppercased() {
                let prefix = modifierPrefix(for: modifierFlags, includeShift: modifierFlags.contains(.shift))
                return prefix + base
            }
            return nil
        }

        return cleanPrintableChar(characters)
    }
}

struct CaretAnchor: Equatable {
    let point: NSPoint
    let height: CGFloat
}

enum TypingAppKind: Equatable {
    case native
    case chromiumBrowser
    case electron
    case firefox
}

struct TypingCompatOptions: Equatable {
    var electronManualAX: Bool = FXSettings.defaultTypingCompatElectron
    var enhancedAXEnabled: Bool = FXSettings.defaultTypingEnhancedAXEnabled
    var enhancedAXApps: [DisabledApp] = FXSettings.defaultTypingEnhancedAXApps
}

enum AXActivationMode: Equatable {
    case none
    case manualOnly
    case enhancedOnly
}

/// Strict Accessibility caret resolver. Prefers false negatives over false
/// positives: if the focused UI element is not an editable text field or does
/// not provide valid on-screen caret bounds, returns nil silently.
enum CaretLocator {
    static let editableRoles: Set<String> = [
        "AXTextField",
        "AXTextArea",
        "AXSearchField",
        "AXComboBox"
    ]

    static let webEditableCandidateRoles: Set<String> = [
        "AXWebArea",
        "AXGroup",
        "AXStaticText"
    ]

    private static let firefoxBundleIDs: Set<String> = [
        "org.mozilla.firefox",
        "org.mozilla.firefoxdeveloperedition",
        "org.mozilla.nightly",
        "app.zen-browser.zen",
        "net.waterfox.waterfox",
        "io.gitlab.librewolf-community.librewolf"
    ]

    private static let chromiumBrowserBundleIDs: Set<String> = [
        "com.google.Chrome",
        "com.google.Chrome.canary",
        "com.google.Chrome.beta",
        "com.google.Chrome.dev",
        "com.microsoft.edgemac",
        "com.microsoft.edgemac.Beta",
        "com.microsoft.edgemac.Dev",
        "com.microsoft.edgemac.Canary",
        "company.thebrowser.Browser",
        "com.brave.Browser",
        "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera",
        "org.chromium.Chromium"
    ]

    private static let electronBundleIDs: Set<String> = [
        "com.google.antigravity",
        "com.anthropic.claudefordesktop",
        "com.openai.codex",
        "com.electron.lark",
        "com.bytedance.lark",
        "com.tencent.qq",
        "com.microsoft.VSCode",
        "com.microsoft.VSCodeInsiders",
        "com.tinyspeck.slackmacgap",
        "com.hnc.Discord",
        "md.obsidian",
        "notion.id",
        "com.linear",
        "dev.kiro.desktop",
        "com.amazon.kiro.crew",
        "ai.opencode.desktop",
        "com.anysphere.sand",
        "com.baidu.netdisk",
        "app.motrix.native",
        "org.upscayl.Upscayl",
        "com.electron.atrust",
        "com.ctrip.it.idesk",
        "com.chengxiaobang.desktop"
    ]

    private static let electronBundlePrefixes: [String] = [
        "com.todesktop.",
        "com.electron.",
        "com.larksuite."
    ]

    private static let electronFrameworkNames: Set<String> = [
        "Electron Framework.framework",
        "Lark Framework.framework",
        "QQNT.framework",
        "Codex Framework.framework"
    ]

    static func classifyApp(bundleID: String?, bundleURL: URL?) -> TypingAppKind {
        if let bundleID, !bundleID.isEmpty {
            if firefoxBundleIDs.contains(bundleID) {
                return .firefox
            }
            if chromiumBrowserBundleIDs.contains(bundleID) {
                return .chromiumBrowser
            }
            if electronBundleIDs.contains(bundleID)
                || electronBundlePrefixes.contains(where: { bundleID.hasPrefix($0) }) {
                return .electron
            }
        }
        if let bundleURL {
            let fm = FileManager.default
            if fm.fileExists(atPath: bundleURL.appendingPathComponent("Contents/MacOS/XUL").path)
                || fm.fileExists(atPath: bundleURL.appendingPathComponent("Contents/Frameworks/XUL.framework").path) {
                return .firefox
            }
            if fm.fileExists(atPath: bundleURL.appendingPathComponent("Contents/Resources/app.asar").path) {
                return .electron
            }
            let fwURL = bundleURL.appendingPathComponent("Contents/Frameworks", isDirectory: true)
            if let items = try? fm.contentsOfDirectory(atPath: fwURL.path) {
                for item in items {
                    if electronFrameworkNames.contains(item) {
                        return .electron
                    }
                    let lower = item.lowercased()
                    if lower.hasSuffix(".framework"),
                       (lower.contains("electron") || lower.contains("chromium") || lower.contains("cef")) {
                        return .electron
                    }
                }
            }
        }
        return .native
    }

    static func activationMode(
        kind: TypingAppKind,
        bundleID: String?,
        bundleURL: URL?,
        compat: TypingCompatOptions
    ) -> AXActivationMode {
        if compat.enhancedAXEnabled,
           DisabledAppMatcher.isBlocked(listed: compat.enhancedAXApps, running: [(bundleIdentifier: bundleID, path: bundleURL?.path)]) {
            return .enhancedOnly
        }
        if (kind == .electron || kind == .chromiumBrowser), compat.electronManualAX {
            return .manualOnly
        }
        return .none
    }

    struct AXActivationCache {
        static let retryCooldown: TimeInterval = 0.5
        static let enhancedVerifyInterval: TimeInterval = 3.0
        static let maxCachedEntries = 64

        var manualConfirmedPIDs: Set<pid_t> = []
        var manualLastAttemptAt: [pid_t: TimeInterval] = [:]
        var enhancedConfirmedPIDs: Set<pid_t> = []
        var enhancedLastAttemptAt: [pid_t: TimeInterval] = [:]
        var enhancedLastVerifyAt: [pid_t: TimeInterval] = [:]

        mutating func pruneIfNeeded() {
            if manualConfirmedPIDs.count >= Self.maxCachedEntries { manualConfirmedPIDs.removeAll() }
            if manualLastAttemptAt.count >= Self.maxCachedEntries { manualLastAttemptAt.removeAll() }
            if enhancedConfirmedPIDs.count >= Self.maxCachedEntries { enhancedConfirmedPIDs.removeAll() }
            if enhancedLastAttemptAt.count >= Self.maxCachedEntries { enhancedLastAttemptAt.removeAll() }
            if enhancedLastVerifyAt.count >= Self.maxCachedEntries { enhancedLastVerifyAt.removeAll() }
        }

        func shouldCheckEnhanced(pid: pid_t, forceVerify: Bool, now: TimeInterval) -> Bool {
            if enhancedConfirmedPIDs.contains(pid) {
                return forceVerify || (now - (enhancedLastVerifyAt[pid] ?? -.infinity)) >= Self.enhancedVerifyInterval
            }
            return forceVerify || (now - (enhancedLastAttemptAt[pid] ?? -.infinity)) >= Self.retryCooldown
        }

        mutating func recordEnhancedResult(pid: pid_t, enabled: Bool, now: TimeInterval) {
            pruneIfNeeded()
            if enabled {
                enhancedConfirmedPIDs.insert(pid)
                enhancedLastVerifyAt[pid] = now
                enhancedLastAttemptAt.removeValue(forKey: pid)
            } else {
                enhancedConfirmedPIDs.remove(pid)
                enhancedLastVerifyAt.removeValue(forKey: pid)
                enhancedLastAttemptAt[pid] = now
            }
        }

        @discardableResult
        mutating func clearEnhanced(pid: pid_t) -> Bool {
            let hadConfirmed = enhancedConfirmedPIDs.remove(pid) != nil
            let hadAttempt = enhancedLastAttemptAt.removeValue(forKey: pid) != nil
            let hadVerify = enhancedLastVerifyAt.removeValue(forKey: pid) != nil
            return hadConfirmed || hadAttempt || hadVerify
        }

        func shouldAttemptManual(pid: pid_t, forceVerify: Bool, now: TimeInterval) -> Bool {
            if manualConfirmedPIDs.contains(pid) {
                return false
            }
            return forceVerify || (now - (manualLastAttemptAt[pid] ?? -.infinity)) >= Self.retryCooldown
        }

        mutating func recordManualResult(pid: pid_t, succeeded: Bool, now: TimeInterval) {
            pruneIfNeeded()
            if succeeded {
                manualConfirmedPIDs.insert(pid)
                manualLastAttemptAt.removeValue(forKey: pid)
            } else {
                manualLastAttemptAt[pid] = now
            }
        }
    }

    static func activateAccessibilityIfNeeded(
        pid: pid_t,
        kind: TypingAppKind,
        bundleID: String?,
        bundleURL: URL?,
        compat: TypingCompatOptions,
        cache: inout AXActivationCache,
        forceVerify: Bool = false,
        now: TimeInterval = CACurrentMediaTime()
    ) {
        guard AXIsProcessTrusted() else { return }
        let mode = activationMode(kind: kind, bundleID: bundleID, bundleURL: bundleURL, compat: compat)
        if mode != .enhancedOnly, cache.clearEnhanced(pid: pid) {
            let appEl = AXUIElementCreateApplication(pid)
            AXUIElementSetAttributeValue(appEl, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse)
        }
        switch mode {
        case .none:
            return
        case .manualOnly:
            guard cache.shouldAttemptManual(pid: pid, forceVerify: forceVerify, now: now) else { return }
            let appEl = AXUIElementCreateApplication(pid)
            let err = AXUIElementSetAttributeValue(appEl, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            cache.recordManualResult(pid: pid, succeeded: err == .success, now: now)
        case .enhancedOnly:
            guard cache.shouldCheckEnhanced(pid: pid, forceVerify: forceVerify, now: now) else { return }
            let appEl = AXUIElementCreateApplication(pid)
            if boolAttribute(appEl, "AXEnhancedUserInterface" as CFString) == true {
                cache.recordEnhancedResult(pid: pid, enabled: true, now: now)
                return
            }
            let err = AXUIElementSetAttributeValue(appEl, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            let readback = boolAttribute(appEl, "AXEnhancedUserInterface" as CFString)
            let active = (readback == true) || (readback == nil && err == .success)
            cache.recordEnhancedResult(pid: pid, enabled: active, now: now)
        }
    }

    static func isEditableElement(
        role: String?,
        subrole: String?,
        enabled: Bool?,
        editable: Bool?,
        valueSettable: Bool,
        hasSelectedTextRange: Bool,
        selectedTextSettable: Bool = false,
        hasTextMarkerRange: Bool = false
    ) -> Bool {
        if role == "AXSecureTextField" || subrole == "AXSecureTextField" {
            return false
        }
        if enabled == false {
            return false
        }
        guard hasSelectedTextRange || hasTextMarkerRange, let role else {
            return false
        }
        if editableRoles.contains(role) {
            return true
        }
        if webEditableCandidateRoles.contains(role), (editable == true || valueSettable || selectedTextSettable) {
            return true
        }
        return false
    }

    enum CaretHorizontalEdge: Equatable {
        case leading
        case center
        case trailing
    }

    private static func isFiniteRect(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite
            && rect.origin.y.isFinite
            && rect.size.width.isFinite
            && rect.size.height.isFinite
    }

    private static func validatedOnScreenAnchor(
        axX: CGFloat,
        axCenterY: CGFloat,
        height: CGFloat,
        primaryScreenHeight: CGFloat,
        screenFrames: [NSRect]
    ) -> CaretAnchor? {
        guard axX.isFinite,
              axCenterY.isFinite,
              primaryScreenHeight.isFinite,
              primaryScreenHeight > 0 else {
            return nil
        }
        let point = NSPoint(x: axX, y: primaryScreenHeight - axCenterY)
        guard screenFrames.contains(where: { $0.insetBy(dx: -8, dy: -8).contains(point) }) else {
            return nil
        }
        return CaretAnchor(point: point, height: height)
    }

    private static func measuredPrefixWidth(
        text: String?,
        utf16Location: Int,
        maxChars: Int,
        rejectNewlines: Bool = false,
        stripZeroWidth: Bool = false,
        font: NSFont
    ) -> CGFloat? {
        guard let text, !text.isEmpty, utf16Location > 0 else { return 0 }
        let utf16 = text.utf16
        let targetCount = min(utf16Location, min(utf16.count, maxChars))
        guard targetCount > 0 else { return 0 }
        let endIdx = utf16.index(utf16.startIndex, offsetBy: targetCount)
        var prefix = String(utf16[..<endIdx]) ?? ""
        if rejectNewlines && (prefix.contains("\n") || prefix.contains("\r")) {
            return nil
        }
        if stripZeroWidth {
            prefix = prefix
                .replacingOccurrences(of: "\u{200B}", with: "")
                .replacingOccurrences(of: "\u{FEFF}", with: "")
        }
        guard !prefix.isEmpty else { return 0 }
        let attr = NSAttributedString(string: prefix, attributes: [.font: font])
        let line = CTLineCreateWithAttributedString(attr)
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    static func appKitPoint(
        fromAXRect axRect: CGRect,
        primaryScreenHeight: CGFloat,
        edge: CaretHorizontalEdge
    ) -> NSPoint {
        let x: CGFloat
        switch edge {
        case .leading: x = axRect.minX
        case .center: x = axRect.midX
        case .trailing: x = axRect.maxX
        }
        return NSPoint(x: x, y: primaryScreenHeight - axRect.midY)
    }

    static func validatedCaret(
        fromAXRect axRect: CGRect,
        primaryScreenHeight: CGFloat,
        screenFrames: [NSRect],
        edge: CaretHorizontalEdge = .center
    ) -> CaretAnchor? {
        guard isFiniteRect(axRect),
              axRect != .zero,
              axRect.height >= 4,
              axRect.height <= 200,
              axRect.width >= 0,
              axRect.width <= 200 else {
            return nil
        }
        let point = appKitPoint(fromAXRect: axRect, primaryScreenHeight: primaryScreenHeight, edge: edge)
        return validatedOnScreenAnchor(
            axX: point.x,
            axCenterY: axRect.midY,
            height: axRect.height,
            primaryScreenHeight: primaryScreenHeight,
            screenFrames: screenFrames
        )
    }

    /// AppKit's `NSTextView.accessibilityFrame(for:)` returns a rect shifted
    /// UP by `1.0 * height` in AX top-left coordinates when `range.length == 0`.
    /// Calibrates zero-length caret rects against non-zero `length == 1` probes
    /// or the enclosing element's `AXFrame` top edge so empty lines and empty
    /// TextEdit fields match Electron/browser caret alignment.
    static func normalizedZeroLengthAXRect(
        _ zeroRect: CGRect,
        elementAXFrame: CGRect?,
        probeZeroRect: CGRect? = nil,
        probeCharRect: CGRect? = nil
    ) -> CGRect {
        guard zeroRect != .zero,
              isFiniteRect(zeroRect),
              zeroRect.height >= 4,
              zeroRect.height <= 200 else {
            return zeroRect
        }

        // Signal 1: Paired probe calibration on a character range in the same control.
        if let pZero = probeZeroRect,
           let pChar = probeCharRect,
           pZero.height >= 4,
           pChar.height >= 4,
           abs(pChar.height - pZero.height) <= 4 {
            let dy = pChar.minY - pZero.minY
            if abs(dy - pZero.height) <= 3 {
                return zeroRect.offsetBy(dx: 0, dy: zeroRect.height)
            }
            if abs(dy) <= 3 {
                return zeroRect
            }
        }

        // Signal 2: Top-edge frame check for empty fields or all-newline buffers.
        if let frame = elementAXFrame, frame != .zero {
            let zeroAboveTop = zeroRect.minY < frame.minY - 2
                && (zeroRect.minY + zeroRect.height) >= frame.minY - 2
                && (zeroRect.minY + zeroRect.height * 2) <= frame.maxY + 6
            let probeAboveTop = probeZeroRect.map {
                $0.height >= 4 && $0.minY < frame.minY - 2 && ($0.minY + $0.height) >= frame.minY - 2
            } ?? false
            if zeroAboveTop || probeAboveTop {
                return zeroRect.offsetBy(dx: 0, dy: zeroRect.height)
            }
        }

        return zeroRect
    }

    /// Firefox/Gecko can return a thin caret rect (`width <= 4`) whose `maxY`
    /// tracks the real live caret baseline while `minY` is stretched far upward
    /// (e.g. `height = 115.5` vs actual glyph `height = 21.5`). Re-anchors the
    /// caret rect to its bottom edge `maxY` using the character height.
    static func normalizedStretchedCaretRect(
        _ caretRect: CGRect,
        referenceCharHeight: CGFloat?
    ) -> CGRect {
        guard isFiniteRect(caretRect),
              caretRect.width <= 4,
              let refH = referenceCharHeight,
              refH.isFinite,
              refH >= 4,
              refH <= 120,
              caretRect.height > refH * 1.6 else {
            return caretRect
        }
        return CGRect(
            x: caretRect.minX,
            y: caretRect.maxY - refH,
            width: caretRect.width,
            height: refH
        )
    }

    private static func referenceCharRect(on element: AXUIElement, near location: Int) -> CGRect? {
        var seen: Set<Int> = []
        let candidates = [location > 0 ? location - 1 : nil, location, location + 1, 0].compactMap { $0 }
        for idx in candidates where seen.insert(idx).inserted {
            if let rect = boundsForRange(element, CFRange(location: idx, length: 1)),
               rect.width > 0,
               rect.width <= 200,
               rect.height >= 4,
               rect.height <= 120 {
                return rect
            }
        }
        return nil
    }

    private static func markerReferenceCharRect(
        target: AXUIElement,
        startMarker: CFTypeRef?,
        owner: AXUIElement?,
        mapWebRect: (CGRect) -> CGRect
    ) -> CGRect? {
        if let startMarker {
            for (attr, forward) in [
                ("AXPreviousTextMarkerForTextMarker" as CFString, false),
                ("AXNextTextMarkerForTextMarker" as CFString, true)
            ] {
                if let step = parameterizedAttribute(target, attr, startMarker),
                   let stepRange = forward
                    ? makeMarkerRange(from: startMarker, to: step, on: target)
                    : makeMarkerRange(from: step, to: startMarker, on: target),
                   let raw = boundsForTextMarkerRange(target, stepRange) {
                    let mapped = mapWebRect(raw)
                    if mapped.width > 0, mapped.width <= 200, mapped.height >= 4, mapped.height <= 120 {
                        return mapped
                    }
                }
            }
        }
        if let owner, let frame = frameAttribute(owner).map(mapWebRect),
           frame.height >= 4, frame.height <= 36 {
            return frame
        }
        return nil
    }

    static func isNeighborCharRectVerticallyCompatible(
        charRect: CGRect,
        zeroRect: CGRect,
        allowAppKitShift: Bool
    ) -> Bool {
        let dy = charRect.minY - zeroRect.minY
        let sameLine = abs(dy) <= max(6, zeroRect.height * 0.35)
        if sameLine { return true }
        guard allowAppKitShift else { return false }
        return abs(dy - zeroRect.height) <= max(4, zeroRect.height * 0.25)
            && abs(charRect.height - zeroRect.height) <= max(4, zeroRect.height * 0.25)
    }

    static func isZoomedFramePair(source: CGRect, target: CGRect) -> Bool {
        guard source.width >= 32,
              source.height >= 32,
              target.width >= 32,
              target.height >= 32 else {
            return false
        }
        let sx = target.width / source.width
        let sy = target.height / source.height
        let scale = (sx + sy) * 0.5
        guard scale >= 0.5,
              scale <= 3.0,
              abs(sx - sy) <= 0.04 * max(sx, sy),
              abs(scale - 1.0) >= 0.03 else {
            return false
        }
        return abs(source.minX * scale - target.minX) <= max(24, target.width * 0.03)
            && abs(source.minY * scale - target.minY) <= max(24, target.height * 0.03)
    }

    /// Maps zoomed `AXWebArea` bounds (such as Feishu/Electron at non-100% zoom)
    /// into true screen points using the enclosing `AXScrollArea` viewport frame.
    static func mapWebAreaRectToScreen(
        _ rect: CGRect,
        webAreaFrame: CGRect?,
        scrollAreaFrame: CGRect?
    ) -> CGRect {
        guard let web = webAreaFrame,
              let scroll = scrollAreaFrame,
              isZoomedFramePair(source: web, target: scroll) else {
            return rect
        }

        let sx = scroll.width / web.width
        let sy = scroll.height / web.height

        return CGRect(
            x: scroll.minX + (rect.minX - web.minX) * sx,
            y: scroll.minY + (rect.minY - web.minY) * sy,
            width: rect.width * sx,
            height: rect.height * sy
        )
    }

    /// Fallback for empty Chromium/Gecko textboxes where `AXBoundsForTextMarkerRange`
    /// returns `(x, y, 0, 0)` without a non-zero height.
    static func validatedZeroHeightMarkerCaret(
        origin: CGPoint,
        elementAXFrame: CGRect?,
        primaryScreenHeight: CGFloat,
        screenFrames: [NSRect]
    ) -> CaretAnchor? {
        guard let frame = elementAXFrame,
              frame != .zero,
              frame.width >= 4,
              frame.height >= 8,
              frame.insetBy(dx: -4, dy: -4).contains(origin) else {
            return nil
        }
        let synthesizedHeight = min(max(frame.height * 0.65, 14), 24)
        return validatedOnScreenAnchor(
            axX: origin.x,
            axCenterY: origin.y + synthesizedHeight * 0.5,
            height: synthesizedHeight,
            primaryScreenHeight: primaryScreenHeight,
            screenFrames: screenFrames
        )
    }

    /// Fallback for empty rich-text paragraphs (e.g. Antigravity / Lexical /
    /// ProseMirror) where a collapsed `start..start` TextMarker returns the
    /// single-line empty block rect `(caretX, lineTopY, blockWidth, lineHeight)`.
    static func validatedSingleLineBlockCaret(
        fromAXRect axRect: CGRect,
        elementAXFrame: CGRect?,
        primaryScreenHeight: CGFloat,
        screenFrames: [NSRect]
    ) -> CaretAnchor? {
        guard isFiniteRect(axRect),
              axRect.width > 200,
              axRect.height >= 4,
              axRect.height <= 48,
              let frame = elementAXFrame,
              frame != .zero,
              frame.insetBy(dx: -8, dy: -8).contains(CGPoint(x: axRect.minX, y: axRect.midY)) else {
            return nil
        }
        return validatedOnScreenAnchor(
            axX: axRect.minX,
            axCenterY: axRect.midY,
            height: axRect.height,
            primaryScreenHeight: primaryScreenHeight,
            screenFrames: screenFrames
        )
    }

    /// Fallback for single-line AXTextField / AXSearchField / AXComboBox controls
    /// (such as Chrome's Omnibox) that expose `AXFrame` and `AXSelectedTextRange`
    /// but return zero rects from `AXBoundsForRange`.
    static func estimatedSingleLineFieldCaret(
        text: String?,
        caretUTF16Location: Int,
        elementAXFrame: CGRect?,
        font: NSFont? = nil,
        primaryScreenHeight: CGFloat,
        screenFrames: [NSRect]
    ) -> CaretAnchor? {
        guard caretUTF16Location >= 0,
              let frame = elementAXFrame,
              isFiniteRect(frame),
              frame != .zero,
              frame.width >= 20,
              frame.height >= 12,
              frame.height <= 48 else {
            return nil
        }
        let resolvedFont = font ?? NSFont.systemFont(
            ofSize: min(max(frame.height * 0.58, 13), 15),
            weight: .medium
        )
        let prefixWidth = measuredPrefixWidth(
            text: text,
            utf16Location: caretUTF16Location,
            maxChars: 256,
            font: resolvedFont
        ) ?? 0
        let leadingPadding = min(max(frame.height * 0.25, 6), 12)
        let clampedX = min(
            max(frame.minX + leadingPadding + prefixWidth, frame.minX + leadingPadding),
            frame.maxX - leadingPadding
        )
        return validatedOnScreenAnchor(
            axX: clampedX,
            axCenterY: frame.midY,
            height: min(max(frame.height * 0.72, 14), 24),
            primaryScreenHeight: primaryScreenHeight,
            screenFrames: screenFrames
        )
    }

    /// Fallback for empty or short first-line `AXTextArea` boxes (such as QQ)
    /// when `AXSelectedTextMarkerRange` bleeds into an adjacent toolbar item or
    /// returns the full container rect for the first few characters.
    static func estimatedFirstLineTextAreaCaret(
        text: String?,
        caretUTF16Location: Int,
        elementAXFrame: CGRect?,
        primaryScreenHeight: CGFloat,
        screenFrames: [NSRect]
    ) -> CaretAnchor? {
        guard caretUTF16Location >= 0,
              let frame = elementAXFrame,
              isFiniteRect(frame),
              frame != .zero,
              frame.width >= 20,
              frame.height >= 16 else {
            return nil
        }
        if let text, !text.isEmpty, caretUTF16Location > 64 {
            return nil
        }
        guard let prefixWidth = measuredPrefixWidth(
            text: text,
            utf16Location: caretUTF16Location,
            maxChars: 64,
            rejectNewlines: true,
            stripZeroWidth: true,
            font: NSFont.systemFont(ofSize: 14)
        ) else {
            return nil
        }
        let leadingPadding: CGFloat = 20
        let maxX = (text?.isEmpty != false || caretUTF16Location == 0) ? (frame.maxX - 4) : (frame.maxX - 8)
        let x = min(max(frame.minX + leadingPadding + prefixWidth, frame.minX + leadingPadding), maxX)
        return validatedOnScreenAnchor(
            axX: x,
            axCenterY: min(frame.minY + 14, frame.midY),
            height: min(max(frame.height * 0.5, 14), 18),
            primaryScreenHeight: primaryScreenHeight,
            screenFrames: screenFrames
        )
    }

    /// Shifts `anchor.point` vertically in proportion to the active caret height
    /// (`offsetMultiplier = -0.5` moves down by half the caret height in AppKit coordinates).
    static func applyVerticalOffset(to anchor: CaretAnchor, offsetMultiplier: Float) -> NSPoint {
        NSPoint(
            x: anchor.point.x,
            y: anchor.point.y + anchor.height * CGFloat(offsetMultiplier)
        )
    }

    struct CachedZoomFrames {
        var pid: pid_t = 0
        var timestamp: TimeInterval = 0
        var pair: (source: CGRect, target: CGRect)?
    }

    /// Lightweight per-session cache for Firefox/Gecko multi-line editors where
    /// cached character bounds can lag behind layout reflows by a rigid vertical
    /// offset relative to the live `nsCaret` rect. Zero polling, O(1).
    struct FirefoxCaretCache {
        static let maxAge: TimeInterval = 3.0

        var pid: pid_t = 0
        var timestamp: TimeInterval = 0
        var offsetY: CGFloat = 0
        var lastLiveRect: CGRect = .zero
        var lastLocation: Int = 0

        mutating func recordLive(
            pid: pid_t,
            liveRect: CGRect,
            staleCharMinY: CGFloat?,
            location: Int,
            now: TimeInterval
        ) {
            let sameSession = self.pid == pid && (now - timestamp) < Self.maxAge
            self.pid = pid
            self.timestamp = now
            self.lastLiveRect = liveRect
            self.lastLocation = location
            if let staleY = staleCharMinY {
                let delta = liveRect.minY - staleY
                if abs(delta) >= 6 && abs(delta) <= 240 {
                    offsetY = delta
                } else if abs(delta) < 6 {
                    offsetY = 0
                }
            } else if !sameSession {
                offsetY = 0
            }
        }

        func adjustedFallbackRect(_ rect: CGRect, pid: pid_t, now: TimeInterval) -> CGRect {
            guard self.pid == pid,
                  (now - timestamp) < Self.maxAge,
                  abs(offsetY) >= 6,
                  lastLiveRect != .zero else {
                return rect
            }
            let sameBandTolerance = max(8, lastLiveRect.height * 0.4)
            if abs(rect.minY - lastLiveRect.minY) <= sameBandTolerance {
                return rect
            }
            let shifted = rect.offsetBy(dx: 0, dy: offsetY)
            let wrapTolerance = max(48, lastLiveRect.height * 2.2)
            guard abs(shifted.minY - lastLiveRect.minY) <= wrapTolerance else {
                return rect
            }
            return shifted
        }

        func isTransientStaleZeroJump(
            _ rect: CGRect,
            pid: pid_t,
            location: Int,
            now: TimeInterval
        ) -> Bool {
            guard self.pid == pid,
                  (now - timestamp) < 1.5,
                  abs(offsetY) >= 16,
                  lastLiveRect != .zero,
                  abs(location - lastLocation) <= 3 else {
                return false
            }
            return abs(rect.minY - lastLiveRect.minY) > 12
                && abs((rect.minY + offsetY) - lastLiveRect.minY) <= 12
        }

        func shouldRejectTopLeftGlitch(
            candidateAXRect: CGRect,
            editableFrame: CGRect?,
            pid: pid_t,
            location: Int?,
            now: TimeInterval
        ) -> Bool {
            guard self.pid == pid,
                  (now - timestamp) < 0.6,
                  lastLiveRect != .zero,
                  location.map({ $0 > 0 }) ?? false,
                  let frame = editableFrame,
                  isFiniteRect(frame),
                  frame != .zero else {
                return false
            }
            let nearTopLeft = abs(candidateAXRect.minX - frame.minX) <= 28
                && abs(candidateAXRect.minY - frame.minY) <= 28
            let lastWasFar = (lastLiveRect.minX - frame.minX) > 40
                || abs(lastLiveRect.minY - frame.minY) > 36
            return nearTopLeft && lastWasFar
        }
    }

    static func isCaretRect(_ rect: CGRect, withinEditableFrame editableFrame: CGRect?) -> Bool {
        guard let editableFrame,
              isFiniteRect(editableFrame),
              editableFrame != .zero else {
            return true
        }
        guard isFiniteRect(rect) else { return false }
        let expanded = editableFrame.insetBy(dx: -12, dy: -12)
        return expanded.contains(CGPoint(x: rect.midX, y: rect.midY))
    }

    static func queryCaret(
        pid: pid_t,
        kind: TypingAppKind,
        bundleID: String?,
        bundleURL: URL?,
        compat: TypingCompatOptions,
        primaryScreenHeight: CGFloat,
        screenFrames: [NSRect],
        axActivationCache: inout AXActivationCache,
        cachedZoomFrames: inout CachedZoomFrames,
        firefoxCaretCache: inout FirefoxCaretCache
    ) -> CaretAnchor? {
        guard AXIsProcessTrusted(),
              !IsSecureEventInputEnabled() else {
            return nil
        }

        let now = CACurrentMediaTime()

        activateAccessibilityIfNeeded(
            pid: pid,
            kind: kind,
            bundleID: bundleID,
            bundleURL: bundleURL,
            compat: compat,
            cache: &axActivationCache,
            forceVerify: false
        )

        let appElement = AXUIElementCreateApplication(pid)
        guard let focused = focusedElement(for: appElement) else {
            return nil
        }

        let selectedRange = rangeAttribute(focused, kAXSelectedTextRangeAttribute as CFString)

        // Fast path for native AppKit/SwiftUI controls: skip marker & zoom hierarchy
        // IPCs completely when focused is directly editable and returns valid range bounds.
        if kind == .native, let range = selectedRange {
            let direct = isElementDirectlyEditable(focused, hasRangeOrMarker: true)
            if direct.isSecure { return nil }
            if direct.editable,
               let anchor = resolveRangeBasedCaret(
                   focused: focused,
                   editableEl: focused,
                   pid: pid,
                   kind: kind,
                   range: range,
                   now: now,
                   primaryScreenHeight: primaryScreenHeight,
                   screenFrames: screenFrames,
                   mapWebRect: { $0 },
                   firefoxCaretCache: &firefoxCaretCache
               ) {
                return anchor
            }
        }

        let markerInfo = findMarkerTarget(startingAt: focused)
        let markerTarget = markerInfo?.element
        let selectedMarkerRange = markerInfo?.markerRange

        guard let resolved = resolveEditableElement(
            focused: focused,
            markerTarget: markerTarget,
            selectedMarkerRange: selectedMarkerRange,
            hasRangeOrMarker: selectedRange != nil || selectedMarkerRange != nil
        ) else {
            return nil
        }
        let editableEl = resolved.element

        let zoomFrames: (source: CGRect, target: CGRect)?
        if kind != .native || markerTarget != nil {
            let now = CACurrentMediaTime()
            if cachedZoomFrames.pid == pid && (now - cachedZoomFrames.timestamp) < 0.4 {
                zoomFrames = cachedZoomFrames.pair
            } else {
                let resolvedZoom = findZoomTransformFrames(startingAt: markerTarget ?? focused)
                cachedZoomFrames = CachedZoomFrames(pid: pid, timestamp: now, pair: resolvedZoom)
                zoomFrames = resolvedZoom
            }
        } else {
            zoomFrames = nil
        }

        let mapWebRect: (CGRect) -> CGRect = { rect in
            mapWebAreaRectToScreen(
                rect,
                webAreaFrame: zoomFrames?.source,
                scrollAreaFrame: zoomFrames?.target
            )
        }

        // 1) Range-based bounds (native Cocoa / SwiftUI / AppKit controls).
        if let range = selectedRange,
           let anchor = resolveRangeBasedCaret(
               focused: focused,
               editableEl: editableEl,
               pid: pid,
               kind: kind,
               range: range,
               now: now,
               primaryScreenHeight: primaryScreenHeight,
               screenFrames: screenFrames,
               mapWebRect: mapWebRect,
               firefoxCaretCache: &firefoxCaretCache
           ) {
            return anchor
        }

        // 2) TextMarker-based bounds (Chrome, Electron, Firefox, WebKit).
        if let target = markerTarget, let mr = selectedMarkerRange {
            let start = resolved.startMarker ?? startMarker(of: mr, on: target)
            let markerValid = resolved.walkedUpFromOwner || (start.map {
                isMarkerOwnerValid(startMarker: $0, preResolvedOwner: resolved.owner, on: target, editableEl: editableEl)
            } ?? true)

            if markerValid {
                let rawMarkerRect = boundsForTextMarkerRange(target, mr).map(mapWebRect)
                if var rect = rawMarkerRect {
                    if kind == .firefox, rect.height >= 4 {
                        let loc = max(0, selectedRange?.location ?? 0)
                        if rect.width <= 4 && rect.height > 36 {
                            let refRect = markerReferenceCharRect(
                                target: target,
                                startMarker: start,
                                owner: resolved.owner,
                                mapWebRect: mapWebRect
                            )
                            rect = normalizedStretchedCaretRect(rect, referenceCharHeight: refRect?.height)
                            if let anchor = validatedCaret(
                                fromAXRect: rect,
                                primaryScreenHeight: primaryScreenHeight,
                                screenFrames: screenFrames
                            ) {
                                firefoxCaretCache.recordLive(
                                    pid: pid,
                                    liveRect: rect,
                                    staleCharMinY: refRect?.minY,
                                    location: loc,
                                    now: now
                                )
                                return anchor
                            }
                        } else if rect.width < 0.9 || firefoxCaretCache.isTransientStaleZeroJump(rect, pid: pid, location: loc, now: now) {
                            rect = firefoxCaretCache.adjustedFallbackRect(rect, pid: pid, now: now)
                            if let anchor = validatedCaret(
                                fromAXRect: rect,
                                primaryScreenHeight: primaryScreenHeight,
                                screenFrames: screenFrames
                            ) {
                                return anchor
                            }
                        } else {
                            let refY: CGFloat?
                            if firefoxCaretCache.pid == pid && abs(firefoxCaretCache.offsetY) >= 6 {
                                refY = markerReferenceCharRect(
                                    target: target,
                                    startMarker: start,
                                    owner: resolved.owner,
                                    mapWebRect: mapWebRect
                                )?.minY
                            } else {
                                refY = nil
                            }
                            if let anchor = validatedCaret(
                                fromAXRect: rect,
                                primaryScreenHeight: primaryScreenHeight,
                                screenFrames: screenFrames
                            ) {
                                firefoxCaretCache.recordLive(
                                    pid: pid,
                                    liveRect: rect,
                                    staleCharMinY: refY,
                                    location: loc,
                                    now: now
                                )
                                return anchor
                            }
                        }
                    } else if let anchor = validatedCaret(
                        fromAXRect: rect,
                        primaryScreenHeight: primaryScreenHeight,
                        screenFrames: screenFrames
                    ) {
                        return anchor
                    }
                }

                var collapsedMappedRect: CGRect?
                if let startMarker = start {
                    // Collapsed start marker (handles multi-character selection during ⌘A/⌘C/⌫).
                    if let collapsed = makeMarkerRange(from: startMarker, to: startMarker, on: target),
                       let rect = boundsForTextMarkerRange(target, collapsed) {
                        let mapped = mapWebRect(rect)
                        collapsedMappedRect = mapped
                        let adjusted = kind == .firefox
                            ? firefoxCaretCache.adjustedFallbackRect(mapped, pid: pid, now: now)
                            : mapped
                        if let anchor = validatedCaret(
                            fromAXRect: adjusted,
                            primaryScreenHeight: primaryScreenHeight,
                            screenFrames: screenFrames
                        ) {
                            return anchor
                        }
                    }

                    let mappedEditableFrame = attributeWithFallback(primary: editableEl, fallback: focused, read: frameAttribute).map(mapWebRect)

                    // Walk up to 2 prev/next markers (skips zero-width \u{200B} sentinels in Feishu/ProseMirror),
                    // confined to editableEl so stepping never escapes to sibling toolbar controls.
                    if let anchor = markerStepCaret(
                        target: target,
                        editableEl: editableEl,
                        editableFrame: mappedEditableFrame,
                        startMarker: startMarker,
                        pid: pid,
                        kind: kind,
                        now: now,
                        forward: false,
                        edge: .trailing,
                        primaryScreenHeight: primaryScreenHeight,
                        screenFrames: screenFrames,
                        mapWebRect: mapWebRect,
                        firefoxCaretCache: firefoxCaretCache
                    ) ?? markerStepCaret(
                        target: target,
                        editableEl: editableEl,
                        editableFrame: mappedEditableFrame,
                        startMarker: startMarker,
                        pid: pid,
                        kind: kind,
                        now: now,
                        forward: true,
                        edge: .leading,
                        primaryScreenHeight: primaryScreenHeight,
                        screenFrames: screenFrames,
                        mapWebRect: mapWebRect,
                        firefoxCaretCache: firefoxCaretCache
                    ) {
                        return anchor
                    }

                    // Empty input box fallback: Chromium/Gecko often returns (x, y, 0, 0).
                    if let mappedRect = rawMarkerRect, mappedRect.height < 4 {
                        if let anchor = validatedZeroHeightMarkerCaret(
                            origin: mappedRect.origin,
                            elementAXFrame: mappedEditableFrame,
                            primaryScreenHeight: primaryScreenHeight,
                            screenFrames: screenFrames
                        ) {
                            if kind == .firefox,
                               firefoxCaretCache.shouldRejectTopLeftGlitch(
                                   candidateAXRect: CGRect(origin: mappedRect.origin, size: CGSize(width: 1, height: anchor.height)),
                                   editableFrame: mappedEditableFrame,
                                   pid: pid,
                                   location: selectedRange?.location,
                                   now: now
                               ),
                               let cached = validatedCaret(
                                   fromAXRect: firefoxCaretCache.lastLiveRect,
                                   primaryScreenHeight: primaryScreenHeight,
                                   screenFrames: screenFrames
                               ) {
                                return cached
                            }
                            return anchor
                        }
                    }

                    // Empty rich-text block fallback (Antigravity / Lexical / ProseMirror):
                    // collapsed marker returns the full-row single-line rect (width > 200).
                    if let blockRect = collapsedMappedRect,
                       blockRect.width > 200,
                       blockRect.height >= 4,
                       blockRect.height <= 48 {
                        if let anchor = validatedSingleLineBlockCaret(
                            fromAXRect: blockRect,
                            elementAXFrame: mappedEditableFrame,
                            primaryScreenHeight: primaryScreenHeight,
                            screenFrames: screenFrames
                        ) {
                            if kind == .firefox,
                               firefoxCaretCache.shouldRejectTopLeftGlitch(
                                   candidateAXRect: CGRect(x: blockRect.minX, y: blockRect.minY, width: 1, height: blockRect.height),
                                   editableFrame: mappedEditableFrame,
                                   pid: pid,
                                   location: selectedRange?.location,
                                   now: now
                               ),
                               let cached = validatedCaret(
                                   fromAXRect: firefoxCaretCache.lastLiveRect,
                                   primaryScreenHeight: primaryScreenHeight,
                                   screenFrames: screenFrames
                               ) {
                                return cached
                            }
                            return anchor
                        }
                    }
                } else if let mappedRect = rawMarkerRect, mappedRect.height < 4 {
                    let mappedEditableFrame = attributeWithFallback(primary: editableEl, fallback: focused, read: frameAttribute).map(mapWebRect)
                    if let anchor = validatedZeroHeightMarkerCaret(
                        origin: mappedRect.origin,
                        elementAXFrame: mappedEditableFrame,
                        primaryScreenHeight: primaryScreenHeight,
                        screenFrames: screenFrames
                    ) {
                        if kind == .firefox,
                           firefoxCaretCache.shouldRejectTopLeftGlitch(
                               candidateAXRect: CGRect(origin: mappedRect.origin, size: CGSize(width: 1, height: anchor.height)),
                               editableFrame: mappedEditableFrame,
                               pid: pid,
                               location: selectedRange?.location,
                               now: now
                           ),
                           let cached = validatedCaret(
                               fromAXRect: firefoxCaretCache.lastLiveRect,
                               primaryScreenHeight: primaryScreenHeight,
                               screenFrames: screenFrames
                           ) {
                            return cached
                        }
                        return anchor
                    }
                }
            }
        }

        // 3) Single-line AXTextField & empty/first-line AXTextArea fallbacks (Chrome Omnibox, QQ composer).
        let role = resolved.role ?? attributeWithFallback(primary: editableEl, fallback: focused) {
            stringAttribute($0, kAXRoleAttribute as CFString)
        }
        if let range = selectedRange,
           role == "AXTextField" || role == "AXSearchField" || role == "AXComboBox" {
            let loc = max(0, range.location)
            let text = attributeWithFallback(primary: editableEl, fallback: focused) { stringAttribute($0, kAXValueAttribute as CFString) }
            let font = attributeWithFallback(primary: editableEl, fallback: focused) { fontAttribute($0, at: loc) }
            let frame = attributeWithFallback(primary: editableEl, fallback: focused, read: frameAttribute).map(mapWebRect)
            if let anchor = estimatedSingleLineFieldCaret(
                text: text,
                caretUTF16Location: loc,
                elementAXFrame: frame,
                font: font,
                primaryScreenHeight: primaryScreenHeight,
                screenFrames: screenFrames
            ) {
                return anchor
            }
        } else if role == "AXTextArea" {
            let rawText = attributeWithFallback(primary: editableEl, fallback: focused) {
                stringAttribute($0, kAXValueAttribute as CFString)
            } ?? ""
            let placeholder = attributeWithFallback(primary: editableEl, fallback: focused) {
                stringAttribute($0, kAXPlaceholderValueAttribute as CFString)
            }
            let ignorable = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{200B}\u{FEFF}"))
            let isPlaceholderOrEmpty = (placeholder != nil && rawText == placeholder)
                || rawText.trimmingCharacters(in: ignorable).isEmpty
            // Guard against transient empty AXValue reads mid-DOM-swap when the
            // caret location is clearly past the start of the input.
            if isPlaceholderOrEmpty, let range = selectedRange, range.location > 0 {
                if kind == .firefox,
                   firefoxCaretCache.pid == pid,
                   (now - firefoxCaretCache.timestamp) < 0.6,
                   firefoxCaretCache.lastLiveRect != .zero,
                   let cached = validatedCaret(
                       fromAXRect: firefoxCaretCache.lastLiveRect,
                       primaryScreenHeight: primaryScreenHeight,
                       screenFrames: screenFrames
                   ) {
                    return cached
                }
                return nil
            }
            let loc = isPlaceholderOrEmpty ? 0 : max(0, selectedRange?.location ?? 0)
            if isPlaceholderOrEmpty || (selectedRange != nil && loc <= 64) {
                let frame = attributeWithFallback(primary: editableEl, fallback: focused, read: frameAttribute).map(mapWebRect)
                if let anchor = estimatedFirstLineTextAreaCaret(
                    text: isPlaceholderOrEmpty ? nil : rawText,
                    caretUTF16Location: loc,
                    elementAXFrame: frame,
                    primaryScreenHeight: primaryScreenHeight,
                    screenFrames: screenFrames
                ) {
                    if kind == .firefox {
                        let candidateAX = CGRect(
                            x: anchor.point.x,
                            y: (primaryScreenHeight - anchor.point.y) - anchor.height * 0.5,
                            width: 1,
                            height: anchor.height
                        )
                        if firefoxCaretCache.shouldRejectTopLeftGlitch(
                            candidateAXRect: candidateAX,
                            editableFrame: frame,
                            pid: pid,
                            location: selectedRange?.location,
                            now: now
                        ),
                        let cached = validatedCaret(
                            fromAXRect: firefoxCaretCache.lastLiveRect,
                            primaryScreenHeight: primaryScreenHeight,
                            screenFrames: screenFrames
                        ) {
                            return cached
                        }
                    }
                    return anchor
                }
            }
        }

        return nil
    }

    private static func attributeWithFallback<T>(
        primary: AXUIElement,
        fallback: AXUIElement,
        read: (AXUIElement) -> T?
    ) -> T? {
        if let value = read(primary) { return value }
        guard !CFEqual(primary, fallback) else { return nil }
        return read(fallback)
    }

    private static func isMarkerWithinEditable(
        _ marker: CFTypeRef,
        on target: AXUIElement,
        editableEl: AXUIElement
    ) -> Bool {
        guard let ownerRef = parameterizedAttribute(target, "AXUIElementForTextMarker" as CFString, marker) else {
            return true
        }
        var current: AXUIElement? = (ownerRef as! AXUIElement)
        for _ in 0..<8 {
            guard let el = current else { break }
            if CFEqual(el, editableEl) {
                return true
            }
            let role = stringAttribute(el, kAXRoleAttribute as CFString)
            if role == "AXToolbar"
                || role == "AXButton"
                || role == "AXPopUpButton"
                || role == "AXMenuBar"
                || role == "AXTabGroup"
                || role == "AXWebArea"
                || role == "AXWindow" {
                return false
            }
            current = parentElement(of: el)
        }
        return false
    }

    private static func markerStepCaret(
        target: AXUIElement,
        editableEl: AXUIElement,
        editableFrame: CGRect?,
        startMarker: CFTypeRef,
        pid: pid_t,
        kind: TypingAppKind,
        now: TimeInterval,
        forward: Bool,
        edge: CaretHorizontalEdge,
        primaryScreenHeight: CGFloat,
        screenFrames: [NSRect],
        mapWebRect: (CGRect) -> CGRect,
        firefoxCaretCache: FirefoxCaretCache
    ) -> CaretAnchor? {
        let attr = (forward ? "AXNextTextMarkerForTextMarker" : "AXPreviousTextMarkerForTextMarker") as CFString
        var cursor: CFTypeRef? = parameterizedAttribute(target, attr, startMarker)
        for _ in 0..<2 {
            guard let stepMarker = cursor else { break }
            guard isMarkerWithinEditable(stepMarker, on: target, editableEl: editableEl) else {
                break
            }
            let range = forward
                ? makeMarkerRange(from: startMarker, to: stepMarker, on: target)
                : makeMarkerRange(from: stepMarker, to: startMarker, on: target)
            if let range,
               let rect = boundsForTextMarkerRange(target, range) {
                let mapped = mapWebRect(rect)
                if isCaretRect(mapped, withinEditableFrame: editableFrame) {
                    let adjusted = kind == .firefox
                        ? firefoxCaretCache.adjustedFallbackRect(mapped, pid: pid, now: now)
                        : mapped
                    if let anchor = validatedCaret(
                        fromAXRect: adjusted,
                        primaryScreenHeight: primaryScreenHeight,
                        screenFrames: screenFrames,
                        edge: edge
                    ) {
                        return anchor
                    }
                }
            }
            cursor = parameterizedAttribute(target, attr, stepMarker)
        }
        return nil
    }

    private static func resolveRangeBasedCaret(
        focused: AXUIElement,
        editableEl: AXUIElement,
        pid: pid_t,
        kind: TypingAppKind,
        range: CFRange,
        now: TimeInterval,
        primaryScreenHeight: CGFloat,
        screenFrames: [NSRect],
        mapWebRect: (CGRect) -> CGRect,
        firefoxCaretCache: inout FirefoxCaretCache
    ) -> CaretAnchor? {
        let loc = max(0, range.location)
        let zeroRect = boundsForRange(focused, CFRange(location: loc, length: 0))

        // On Firefox/Gecko, `AXBoundsForRange(loc, 0)` exposes the live `nsCaret`
        // bottom edge directly, while adjacent character bounds can lag behind
        // layout shifts. Occasionally Gecko stretches `minY` far upward
        // (e.g. `height = 115.5` vs `21.5`), so re-anchor to `maxY` when needed,
        // and cache the rigid vertical offset to correct transient fallbacks.
        if kind == .firefox, var zRect = zeroRect, zRect.height >= 4 {
            if zRect.width <= 4 && zRect.height > 36 {
                let refRect = referenceCharRect(on: focused, near: loc)
                zRect = normalizedStretchedCaretRect(zRect, referenceCharHeight: refRect?.height)
                let mappedZ = mapWebRect(zRect)
                let mappedRefY = refRect.map(mapWebRect)?.minY
                if let anchor = validatedCaret(
                    fromAXRect: mappedZ,
                    primaryScreenHeight: primaryScreenHeight,
                    screenFrames: screenFrames
                ) {
                    firefoxCaretCache.recordLive(
                        pid: pid,
                        liveRect: mappedZ,
                        staleCharMinY: mappedRefY,
                        location: loc,
                        now: now
                    )
                    return anchor
                }
            } else {
                var mappedZ = mapWebRect(zRect)
                if zRect.width < 0.9 || firefoxCaretCache.isTransientStaleZeroJump(mappedZ, pid: pid, location: loc, now: now) {
                    mappedZ = firefoxCaretCache.adjustedFallbackRect(mappedZ, pid: pid, now: now)
                    if let anchor = validatedCaret(
                        fromAXRect: mappedZ,
                        primaryScreenHeight: primaryScreenHeight,
                        screenFrames: screenFrames
                    ) {
                        return anchor
                    }
                } else {
                    var mappedRefY: CGFloat?
                    let trackingOffset = firefoxCaretCache.pid == pid && abs(firefoxCaretCache.offsetY) >= 6
                    if trackingOffset {
                        mappedRefY = referenceCharRect(on: focused, near: loc).map(mapWebRect)?.minY
                    } else {
                        let editableFrame = attributeWithFallback(primary: editableEl, fallback: focused, read: frameAttribute).map(mapWebRect)
                        if !isCaretRect(mappedZ, withinEditableFrame: editableFrame) {
                            mappedRefY = referenceCharRect(on: focused, near: loc).map(mapWebRect)?.minY
                        }
                    }
                    if let anchor = validatedCaret(
                        fromAXRect: mappedZ,
                        primaryScreenHeight: primaryScreenHeight,
                        screenFrames: screenFrames
                    ) {
                        firefoxCaretCache.recordLive(
                            pid: pid,
                            liveRect: mappedZ,
                            staleCharMinY: mappedRefY,
                            location: loc,
                            now: now
                        )
                        return anchor
                    }
                }
            }
        }

        func neighborAnchor(at charLoc: Int, edge: CaretHorizontalEdge, adjacentZeroX: (CGRect) -> CGFloat) -> CaretAnchor? {
            guard let charRect = boundsForRange(focused, CFRange(location: charLoc, length: 1)),
                  charRect.width > 0,
                  charRect.width <= 200,
                  charRect.height >= 4 else {
                return nil
            }
            if let zRect = zeroRect, zRect.height >= 4 {
                guard abs(adjacentZeroX(charRect) - zRect.minX) <= 6,
                      isNeighborCharRectVerticallyCompatible(
                          charRect: charRect,
                          zeroRect: zRect,
                          allowAppKitShift: kind == .native
                      ) else {
                    return nil
                }
            }
            let mapped = mapWebRect(charRect)
            let adjusted = kind == .firefox
                ? firefoxCaretCache.adjustedFallbackRect(mapped, pid: pid, now: now)
                : mapped
            return validatedCaret(
                fromAXRect: adjusted,
                primaryScreenHeight: primaryScreenHeight,
                screenFrames: screenFrames,
                edge: edge
            )
        }

        if loc > 0, let anchor = neighborAnchor(at: loc - 1, edge: .trailing, adjacentZeroX: \.maxX) {
            return anchor
        }
        if let anchor = neighborAnchor(at: loc, edge: .leading, adjacentZeroX: \.minX) {
            return anchor
        }

        if let zRect = zeroRect, zRect.height >= 4 {
            let elementFrame = attributeWithFallback(primary: focused, fallback: editableEl, read: frameAttribute)
            var probeZeroRect: CGRect?
            var probeCharRect: CGRect?
            let probeLocations = [loc >= 2 ? loc - 2 : nil, 0].compactMap { $0 }
            for probeLoc in probeLocations {
                if let charRect = boundsForRange(focused, CFRange(location: probeLoc, length: 1)),
                   charRect.width > 0,
                   charRect.width <= 200,
                   charRect.height >= 4 {
                    probeCharRect = charRect
                    probeZeroRect = (probeLoc == loc)
                        ? zRect
                        : boundsForRange(focused, CFRange(location: probeLoc, length: 0))
                    break
                }
            }
            if probeZeroRect == nil, loc > 0 {
                probeZeroRect = boundsForRange(focused, CFRange(location: 0, length: 0))
            }
            let calibrated = normalizedZeroLengthAXRect(
                zRect,
                elementAXFrame: elementFrame,
                probeZeroRect: probeZeroRect,
                probeCharRect: probeCharRect
            )
            if let anchor = validatedCaret(
                fromAXRect: mapWebRect(calibrated),
                primaryScreenHeight: primaryScreenHeight,
                screenFrames: screenFrames
            ) {
                return anchor
            }
        }
        return nil
    }

    private static func isElementDirectlyEditable(
        _ element: AXUIElement,
        hasRangeOrMarker: Bool
    ) -> (editable: Bool, isSecure: Bool, role: String?) {
        let role = stringAttribute(element, kAXRoleAttribute as CFString)
        let subrole = stringAttribute(element, kAXSubroleAttribute as CFString)
        if role == "AXSecureTextField" || subrole == "AXSecureTextField" {
            return (false, true, role)
        }
        guard hasRangeOrMarker,
              let role,
              editableRoles.contains(role) || webEditableCandidateRoles.contains(role) else {
            return (false, false, role)
        }
        let enabled = boolAttribute(element, kAXEnabledAttribute as CFString)
        let editable = boolAttribute(element, "AXEditable" as CFString)
        let valueSettable = isAttributeSettable(element, kAXValueAttribute as CFString)
        let selectedTextSettable = isAttributeSettable(element, kAXSelectedTextAttribute as CFString)
        let ok = isEditableElement(
            role: role,
            subrole: subrole,
            enabled: enabled,
            editable: editable,
            valueSettable: valueSettable,
            hasSelectedTextRange: hasRangeOrMarker,
            selectedTextSettable: selectedTextSettable,
            hasTextMarkerRange: hasRangeOrMarker
        )
        return (ok, false, role)
    }

    private static func resolveEditableElement(
        focused: AXUIElement,
        markerTarget: AXUIElement?,
        selectedMarkerRange: CFTypeRef?,
        hasRangeOrMarker: Bool
    ) -> (element: AXUIElement, role: String?, startMarker: CFTypeRef?, owner: AXUIElement?, walkedUpFromOwner: Bool)? {
        let direct = isElementDirectlyEditable(focused, hasRangeOrMarker: hasRangeOrMarker)
        if direct.isSecure { return nil }
        if direct.editable {
            return (focused, direct.role, nil, nil, false)
        }

        // On Chromium/Firefox/Feishu, focus may sit on AXWebArea while the caret's marker
        // belongs to an editable child node (AXTextField / AXTextArea / AXGroup).
        guard let target = markerTarget,
              let mr = selectedMarkerRange,
              let start = startMarker(of: mr, on: target),
              let ownerRef = parameterizedAttribute(target, "AXUIElementForTextMarker" as CFString, start) else {
            return nil
        }

        let owner = ownerRef as! AXUIElement
        var current: AXUIElement? = owner
        var firstEditable: (element: AXUIElement, role: String?)?
        for _ in 0..<4 {
            guard let el = current else { break }
            let check = isElementDirectlyEditable(el, hasRangeOrMarker: true)
            if check.isSecure { return nil }
            if check.editable {
                if firstEditable == nil {
                    firstEditable = (el, check.role)
                }
                if check.role != "AXStaticText" && check.role != "AXGroup" {
                    return (el, check.role, start, owner, true)
                }
            }
            if check.role == "AXWebArea" || check.role == "AXWindow" { break }
            current = parentElement(of: el)
        }
        guard let firstEditable else { return nil }
        return (firstEditable.element, firstEditable.role, start, owner, true)
    }

    private static func isMarkerOwnerValid(
        startMarker: CFTypeRef,
        preResolvedOwner: AXUIElement?,
        on target: AXUIElement,
        editableEl: AXUIElement
    ) -> Bool {
        let owner: AXUIElement
        if let preResolvedOwner {
            owner = preResolvedOwner
        } else if let ownerRef = parameterizedAttribute(target, "AXUIElementForTextMarker" as CFString, startMarker) {
            owner = ownerRef as! AXUIElement
        } else {
            return true
        }
        var current: AXUIElement? = owner
        for _ in 0..<6 {
            guard let el = current else { break }
            if CFEqual(el, editableEl) {
                return true
            }
            let role = stringAttribute(el, kAXRoleAttribute as CFString)
            if role == "AXToolbar" || role == "AXButton" || role == "AXMenuBar" || role == "AXTabGroup" {
                return false
            }
            if role == "AXWebArea" || role == "AXWindow" {
                break
            }
            current = parentElement(of: el)
        }
        return isElementDirectlyEditable(owner, hasRangeOrMarker: true).editable
    }

    private static func findZoomTransformFrames(startingAt element: AXUIElement) -> (source: CGRect, target: CGRect)? {
        var current: AXUIElement? = element
        for _ in 0..<48 {
            guard let el = current else { break }
            let role = stringAttribute(el, kAXRoleAttribute as CFString)
            if role == "AXWindow" {
                return nil
            }
            guard let parent = parentElement(of: el) else { break }
            let parentRole = stringAttribute(parent, kAXRoleAttribute as CFString)
            if role == "AXWebArea", parentRole == "AXScrollArea",
               let webFrame = frameAttribute(el),
               let scrollFrame = frameAttribute(parent),
               isZoomedFramePair(source: webFrame, target: scrollFrame) {
                return (webFrame, scrollFrame)
            }
            if parentRole == "AXWindow" {
                if let childFrame = frameAttribute(el),
                   let winFrame = frameAttribute(parent),
                   isZoomedFramePair(source: childFrame, target: winFrame) {
                    return (childFrame, winFrame)
                }
                return nil
            }
            current = parent
        }
        return nil
    }

    private static func findMarkerTarget(startingAt element: AXUIElement) -> (element: AXUIElement, markerRange: CFTypeRef)? {
        var current: AXUIElement? = element
        for _ in 0..<6 {
            guard let el = current else { break }
            if let mr = attributeValue(el, "AXSelectedTextMarkerRange" as CFString) {
                return (el, mr)
            }
            let role = stringAttribute(el, kAXRoleAttribute as CFString)
            if role == "AXWebArea" || role == "AXWindow" || role == "AXApplication" {
                return nil
            }
            current = parentElement(of: el)
        }
        return nil
    }

    private static func parentElement(of element: AXUIElement) -> AXUIElement? {
        attributeValue(element, kAXParentAttribute as CFString).map { $0 as! AXUIElement }
    }

    private static func attributeValue(_ element: AXUIElement, _ attribute: CFString) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else { return nil }
        return value
    }

    private static func isAttributeSettable(_ element: AXUIElement, _ attribute: CFString) -> Bool {
        var settable = DarwinBoolean(false)
        let status = AXUIElementIsAttributeSettable(element, attribute, &settable)
        return status == .success && settable.boolValue
    }

    private static func parameterizedAttribute(
        _ element: AXUIElement,
        _ attribute: CFString,
        _ parameter: CFTypeRef
    ) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, attribute, parameter, &result) == .success else {
            return nil
        }
        return result
    }

    private static func unpackAXRect(_ value: CFTypeRef?) -> CGRect? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        return AXValueGetValue(value as! AXValue, .cgRect, &rect) ? rect : nil
    }

    private static func unpackAXRange(_ value: CFTypeRef?) -> CFRange? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        return AXValueGetValue(value as! AXValue, .cfRange, &range) ? range : nil
    }

    private static func axValue(for range: CFRange) -> AXValue? {
        var mutable = CFRange(location: max(0, range.location), length: max(0, range.length))
        return AXValueCreate(.cfRange, &mutable)
    }

    private static func frameAttribute(_ element: AXUIElement) -> CGRect? {
        unpackAXRect(attributeValue(element, "AXFrame" as CFString))
    }

    private static func startMarker(of markerRangeRef: CFTypeRef, on element: AXUIElement) -> CFTypeRef? {
        if CFGetTypeID(markerRangeRef) == AXTextMarkerRangeGetTypeID() {
            return AXTextMarkerRangeCopyStartMarker(markerRangeRef as! AXTextMarkerRange)
        }
        return parameterizedAttribute(element, "AXStartTextMarkerForTextMarkerRange" as CFString, markerRangeRef)
    }

    private static func makeMarkerRange(from start: CFTypeRef, to end: CFTypeRef, on element: AXUIElement) -> CFTypeRef? {
        if CFGetTypeID(start) == AXTextMarkerGetTypeID(),
           CFGetTypeID(end) == AXTextMarkerGetTypeID() {
            return AXTextMarkerRangeCreate(kCFAllocatorDefault, start as! AXTextMarker, end as! AXTextMarker)
        }
        return parameterizedAttribute(
            element,
            "AXTextMarkerRangeForUnorderedTextMarkers" as CFString,
            [start, end] as CFArray
        )
    }

    private static func fontAttribute(_ element: AXUIElement, at location: Int) -> NSFont? {
        guard let rangeValue = axValue(for: CFRange(location: location, length: 1)),
              let attrRef = parameterizedAttribute(element, kAXAttributedStringForRangeParameterizedAttribute as CFString, rangeValue),
              let attrString = attrRef as? NSAttributedString,
              attrString.length > 0 else {
            return nil
        }
        return attrString.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
    }

    private static func boundsForTextMarkerRange(_ element: AXUIElement, _ markerRange: CFTypeRef) -> CGRect? {
        unpackAXRect(parameterizedAttribute(element, "AXBoundsForTextMarkerRange" as CFString, markerRange))
    }

    private static func focusedElement(for appElement: AXUIElement) -> AXUIElement? {
        if let value = attributeValue(appElement, kAXFocusedUIElementAttribute as CFString) {
            return (value as! AXUIElement)
        }
        let systemWide = AXUIElementCreateSystemWide()
        return attributeValue(systemWide, kAXFocusedUIElementAttribute as CFString).map { $0 as! AXUIElement }
    }

    private static func stringAttribute(_ element: AXUIElement, _ attribute: CFString) -> String? {
        attributeValue(element, attribute) as? String
    }

    private static func boolAttribute(_ element: AXUIElement, _ attribute: CFString) -> Bool? {
        (attributeValue(element, attribute) as? NSNumber)?.boolValue
    }

    private static func rangeAttribute(_ element: AXUIElement, _ attribute: CFString) -> CFRange? {
        unpackAXRange(attributeValue(element, attribute))
    }

    private static func boundsForRange(_ element: AXUIElement, _ range: CFRange) -> CGRect? {
        var mutable = range
        guard let rangeValue = AXValueCreate(.cfRange, &mutable) else { return nil }
        return unpackAXRect(parameterizedAttribute(element, kAXBoundsForRangeParameterizedAttribute as CFString, rangeValue))
    }
}

/// Observes global keyDown events only when typing effects are enabled,
/// resolves caret bounds off the main thread, and drops requests on slow/non-text UI.
final class TypingMonitor {
    var onKeystroke: ((CaretAnchor, String) -> Void)?
    var compatOptions = TypingCompatOptions()

    private var keyMonitor: Any?
    private let axQueue = DispatchQueue(label: "local.ba-click-ex.caret", qos: .userInteractive)
    private var axActivationCache = CaretLocator.AXActivationCache()
    private var appKindByPID: [pid_t: TypingAppKind] = [:]
    private var cachedZoomFrames = CaretLocator.CachedZoomFrames()
    private var firefoxCaretCache = CaretLocator.FirefoxCaretCache()
    private let lock = NSLock()
    private var inFlightCount = 0
    private var lastKnownTrusted = AXIsProcessTrusted()
    private var previousModifierFlags: NSEvent.ModifierFlags = []
    private(set) var isRunning = false

    static func isAccessibilityTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    @discardableResult
    static func requestAccessibilityPermission() -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    func start() {
        guard keyMonitor == nil else { return }
        lastKnownTrusted = AXIsProcessTrusted()
        previousModifierFlags = NSEvent.modifierFlags
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            switch event.type {
            case .keyDown:
                self?.handleKeyDown(event)
            case .flagsChanged:
                self?.handleFlagsChanged(event)
            default:
                break
            }
        }
        isRunning = keyMonitor != nil
    }

    func stop() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        previousModifierFlags = []
        isRunning = false
    }

    /// Re-registers the global keyDown monitor so newly granted Accessibility
    /// / ListenEvent permission takes effect without restarting the app.
    func restart() {
        stop()
        start()
    }

    func refreshPermissionIfNeeded() {
        guard isRunning else { return }
        let trusted = AXIsProcessTrusted()
        if trusted && !lastKnownTrusted {
            restart()
        } else {
            lastKnownTrusted = trusted
        }
    }

    /// Pre-warms Accessibility on newly activated Chromium / Electron / Firefox
    /// windows (when enabled by compat switches) so the first keystroke already has
    /// caret nodes ready.
    func prepareFrontmostApp() {
        guard isRunning, AXIsProcessTrusted(),
              let frontApp = NSWorkspace.shared.frontmostApplication else { return }
        let pid = frontApp.processIdentifier
        let bundleID = frontApp.bundleIdentifier
        let bundleURL = frontApp.bundleURL
        let compat = compatOptions
        axQueue.async { [weak self] in
            guard let self else { return }
            let kind = self.resolvedAppKind(pid: pid, bundleID: bundleID, bundleURL: bundleURL)
            CaretLocator.activateAccessibilityIfNeeded(
                pid: pid,
                kind: kind,
                bundleID: bundleID,
                bundleURL: bundleURL,
                compat: compat,
                cache: &self.axActivationCache,
                forceVerify: true
            )
        }
    }

    private func resolvedAppKind(pid: pid_t, bundleID: String?, bundleURL: URL?) -> TypingAppKind {
        if let cached = appKindByPID[pid] {
            return cached
        }
        let kind = CaretLocator.classifyApp(bundleID: bundleID, bundleURL: bundleURL)
        if appKindByPID.count >= 64 {
            appKindByPID.removeAll()
        }
        appKindByPID[pid] = kind
        return kind
    }

    deinit {
        stop()
    }

    private func handleKeyDown(_ event: NSEvent) {
        guard let text = TypingKeyFilter.displayText(
            characters: event.characters,
            charactersIgnoringModifiers: event.charactersIgnoringModifiers,
            keyCode: event.keyCode,
            modifierFlags: event.modifierFlags
        ) else {
            return
        }
        emitIfCaretFocused(text: text)
    }

    private func handleFlagsChanged(_ event: NSEvent) {
        let current = event.modifierFlags
        let text = TypingKeyFilter.standaloneModifierText(
            previousFlags: previousModifierFlags,
            currentFlags: current
        )
        previousModifierFlags = current
        guard let text else { return }
        emitIfCaretFocused(text: text)
    }

    private func emitIfCaretFocused(text: String) {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled() else { return }
        guard let frontApp = NSWorkspace.shared.frontmostApplication else { return }
        let pid = frontApp.processIdentifier
        let bundleID = frontApp.bundleIdentifier
        let bundleURL = frontApp.bundleURL
        let compat = compatOptions
        let screenFrames = NSScreen.screens.map(\.frame)
        let primaryScreenHeight = screenFrames.first(where: { $0.origin == .zero })?.height
            ?? NSScreen.main?.frame.height
            ?? 0
        guard primaryScreenHeight > 0 else { return }

        lock.lock()
        guard inFlightCount < 2 else {
            lock.unlock()
            return
        }
        inFlightCount += 1
        lock.unlock()

        axQueue.async { [weak self] in
            guard let self else { return }
            let kind = self.resolvedAppKind(pid: pid, bundleID: bundleID, bundleURL: bundleURL)
            let anchor = CaretLocator.queryCaret(
                pid: pid,
                kind: kind,
                bundleID: bundleID,
                bundleURL: bundleURL,
                compat: compat,
                primaryScreenHeight: primaryScreenHeight,
                screenFrames: screenFrames,
                axActivationCache: &self.axActivationCache,
                cachedZoomFrames: &self.cachedZoomFrames,
                firefoxCaretCache: &self.firefoxCaretCache
            )
            self.lock.lock()
            self.inFlightCount = max(0, self.inFlightCount - 1)
            self.lock.unlock()

            guard let anchor else { return }
            DispatchQueue.main.async { [weak self] in
                self?.onKeystroke?(anchor, text)
            }
        }
    }
}
