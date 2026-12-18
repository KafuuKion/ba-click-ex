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

    static func matchesEnhancedAXList(
        bundleID: String?,
        bundleURL: URL?,
        list: [DisabledApp]
    ) -> Bool {
        DisabledAppMatcher.isBlocked(
            listed: list,
            running: [(bundleIdentifier: bundleID, path: bundleURL?.path)]
        )
    }

    static func activationMode(
        kind: TypingAppKind,
        bundleID: String?,
        bundleURL: URL?,
        compat: TypingCompatOptions
    ) -> AXActivationMode {
        if compat.enhancedAXEnabled,
           matchesEnhancedAXList(bundleID: bundleID, bundleURL: bundleURL, list: compat.enhancedAXApps) {
            return .enhancedOnly
        }
        if (kind == .electron || kind == .chromiumBrowser), compat.electronManualAX {
            return .manualOnly
        }
        return .none
    }

    static func isChromiumOrElectron(bundleID: String?) -> Bool {
        let kind = classifyApp(bundleID: bundleID, bundleURL: nil)
        return kind == .chromiumBrowser || kind == .electron
    }

    static func activateAccessibilityIfNeeded(
        pid: pid_t,
        kind: TypingAppKind,
        bundleID: String?,
        bundleURL: URL?,
        compat: TypingCompatOptions,
        manualPIDs: inout Set<pid_t>,
        enhancedPIDs: inout Set<pid_t>
    ) {
        guard AXIsProcessTrusted() else { return }
        let mode = activationMode(kind: kind, bundleID: bundleID, bundleURL: bundleURL, compat: compat)
        if mode != .enhancedOnly, enhancedPIDs.remove(pid) != nil {
            let appEl = AXUIElementCreateApplication(pid)
            AXUIElementSetAttributeValue(appEl, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse)
        }
        switch mode {
        case .none:
            return
        case .manualOnly:
            guard !manualPIDs.contains(pid) else { return }
            let appEl = AXUIElementCreateApplication(pid)
            AXUIElementSetAttributeValue(appEl, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            if manualPIDs.count >= 64 { manualPIDs.removeAll() }
            manualPIDs.insert(pid)
        case .enhancedOnly:
            guard !enhancedPIDs.contains(pid) else { return }
            let appEl = AXUIElementCreateApplication(pid)
            AXUIElementSetAttributeValue(appEl, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            if enhancedPIDs.count >= 64 { enhancedPIDs.removeAll() }
            enhancedPIDs.insert(pid)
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
        let y = primaryScreenHeight - axRect.midY
        return NSPoint(x: x, y: y)
    }

    static func appKitPoint(
        fromAXRect axRect: CGRect,
        primaryScreenHeight: CGFloat,
        useTrailingEdge: Bool = false
    ) -> NSPoint {
        appKitPoint(
            fromAXRect: axRect,
            primaryScreenHeight: primaryScreenHeight,
            edge: useTrailingEdge ? .trailing : .center
        )
    }

    static func validatedCaret(
        fromAXRect axRect: CGRect,
        primaryScreenHeight: CGFloat,
        screenFrames: [NSRect],
        edge: CaretHorizontalEdge
    ) -> CaretAnchor? {
        guard axRect.origin.x.isFinite,
              axRect.origin.y.isFinite,
              axRect.size.width.isFinite,
              axRect.size.height.isFinite,
              primaryScreenHeight.isFinite,
              primaryScreenHeight > 0 else {
            return nil
        }
        guard axRect != .zero,
              axRect.height >= 4,
              axRect.height <= 200,
              axRect.width >= 0,
              axRect.width <= 200 else {
            return nil
        }
        let point = appKitPoint(
            fromAXRect: axRect,
            primaryScreenHeight: primaryScreenHeight,
            edge: edge
        )
        guard screenFrames.contains(where: { $0.insetBy(dx: -8, dy: -8).contains(point) }) else {
            return nil
        }
        return CaretAnchor(point: point, height: axRect.height)
    }

    static func validatedCaret(
        fromAXRect axRect: CGRect,
        primaryScreenHeight: CGFloat,
        screenFrames: [NSRect],
        useTrailingEdge: Bool = false
    ) -> CaretAnchor? {
        validatedCaret(
            fromAXRect: axRect,
            primaryScreenHeight: primaryScreenHeight,
            screenFrames: screenFrames,
            edge: useTrailingEdge ? .trailing : .center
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
              zeroRect.origin.x.isFinite,
              zeroRect.origin.y.isFinite,
              zeroRect.size.width.isFinite,
              zeroRect.size.height.isFinite,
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
                return CGRect(
                    x: zeroRect.minX,
                    y: zeroRect.minY + zeroRect.height,
                    width: zeroRect.width,
                    height: zeroRect.height
                )
            }
            if abs(dy) <= 3 {
                return zeroRect
            }
        }

        // Signal 2: Top-edge frame check for empty fields or all-newline buffers.
        if let frame = elementAXFrame, frame != .zero {
            if zeroRect.minY < frame.minY - 2,
               (zeroRect.minY + zeroRect.height) >= frame.minY - 2,
               (zeroRect.minY + zeroRect.height * 2) <= frame.maxY + 6 {
                return CGRect(
                    x: zeroRect.minX,
                    y: zeroRect.minY + zeroRect.height,
                    width: zeroRect.width,
                    height: zeroRect.height
                )
            }
            if let pZero = probeZeroRect,
               pZero.height >= 4,
               pZero.minY < frame.minY - 2,
               (pZero.minY + pZero.height) >= frame.minY - 2 {
                return CGRect(
                    x: zeroRect.minX,
                    y: zeroRect.minY + zeroRect.height,
                    width: zeroRect.width,
                    height: zeroRect.height
                )
            }
        }

        return zeroRect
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
        // Guard against unzoomed inset sub-frames where origin is not scaled.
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
        guard origin.x.isFinite,
              origin.y.isFinite,
              primaryScreenHeight.isFinite,
              primaryScreenHeight > 0,
              let frame = elementAXFrame,
              frame != .zero,
              frame.width >= 4,
              frame.height >= 8 else {
            return nil
        }
        guard frame.insetBy(dx: -4, dy: -4).contains(origin) else {
            return nil
        }
        let synthesizedHeight = min(max(frame.height * 0.65, 14), 24)
        let centerY = origin.y + synthesizedHeight * 0.5
        let point = NSPoint(x: origin.x, y: primaryScreenHeight - centerY)
        guard screenFrames.contains(where: { $0.insetBy(dx: -8, dy: -8).contains(point) }) else {
            return nil
        }
        return CaretAnchor(point: point, height: synthesizedHeight)
    }

    /// Fallback for empty rich-text paragraphs (e.g. Antigravity / Lexical /
    /// ProseMirror) where a collapsed `start..start` TextMarker returns the
    /// single-line empty block rect `(caretX, lineTopY, blockWidth, lineHeight)`
    /// with `width > 200` and single-line height (`4...48pt`).
    static func validatedSingleLineBlockCaret(
        fromAXRect axRect: CGRect,
        elementAXFrame: CGRect?,
        primaryScreenHeight: CGFloat,
        screenFrames: [NSRect]
    ) -> CaretAnchor? {
        guard axRect.origin.x.isFinite,
              axRect.origin.y.isFinite,
              axRect.size.width.isFinite,
              axRect.size.height.isFinite,
              primaryScreenHeight.isFinite,
              primaryScreenHeight > 0,
              axRect.width > 200,
              axRect.height >= 4,
              axRect.height <= 48,
              let frame = elementAXFrame,
              frame != .zero,
              frame.insetBy(dx: -8, dy: -8).contains(CGPoint(x: axRect.minX, y: axRect.midY)) else {
            return nil
        }
        let point = NSPoint(x: axRect.minX, y: primaryScreenHeight - axRect.midY)
        guard screenFrames.contains(where: { $0.insetBy(dx: -8, dy: -8).contains(point) }) else {
            return nil
        }
        return CaretAnchor(point: point, height: axRect.height)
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
        guard primaryScreenHeight.isFinite,
              primaryScreenHeight > 0,
              caretUTF16Location >= 0,
              let frame = elementAXFrame,
              frame.origin.x.isFinite,
              frame.origin.y.isFinite,
              frame.size.width.isFinite,
              frame.size.height.isFinite,
              frame != .zero,
              frame.width >= 20,
              frame.height >= 12,
              frame.height <= 48 else {
            return nil
        }

        let leadingPadding = min(max(frame.height * 0.25, 6), 12)
        var prefixWidth: CGFloat = 0
        if let text, !text.isEmpty, caretUTF16Location > 0 {
            let utf16 = text.utf16
            let targetCount = min(caretUTF16Location, min(utf16.count, 256))
            if targetCount > 0 {
                let endIdx = utf16.index(utf16.startIndex, offsetBy: targetCount)
                let prefix = String(utf16[..<endIdx]) ?? ""
                if !prefix.isEmpty {
                    let resolvedFont = font ?? NSFont.systemFont(
                        ofSize: min(max(frame.height * 0.58, 13), 15),
                        weight: .medium
                    )
                    let attr = NSAttributedString(string: prefix, attributes: [.font: resolvedFont])
                    let line = CTLineCreateWithAttributedString(attr)
                    prefixWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
                }
            }
        }

        let clampedX = min(
            max(frame.minX + leadingPadding + prefixWidth, frame.minX + leadingPadding),
            frame.maxX - leadingPadding
        )
        let caretHeight = min(max(frame.height * 0.72, 14), 24)
        let point = NSPoint(x: clampedX, y: primaryScreenHeight - frame.midY)
        guard screenFrames.contains(where: { $0.insetBy(dx: -8, dy: -8).contains(point) }) else {
            return nil
        }
        return CaretAnchor(point: point, height: caretHeight)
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
        guard primaryScreenHeight.isFinite,
              primaryScreenHeight > 0,
              caretUTF16Location >= 0,
              let frame = elementAXFrame,
              frame.origin.x.isFinite,
              frame.origin.y.isFinite,
              frame.size.width.isFinite,
              frame.size.height.isFinite,
              frame != .zero,
              frame.width >= 20,
              frame.height >= 16 else {
            return nil
        }

        let leadingPadding: CGFloat = 20
        let x: CGFloat
        if let text, !text.isEmpty, caretUTF16Location > 0 {
            guard caretUTF16Location <= 64 else { return nil }
            let utf16 = text.utf16
            let targetCount = min(caretUTF16Location, utf16.count)
            let endIdx = utf16.index(utf16.startIndex, offsetBy: targetCount)
            let rawPrefix = String(utf16[..<endIdx]) ?? ""
            if rawPrefix.contains("\n") || rawPrefix.contains("\r") {
                return nil
            }
            let prefix = rawPrefix
                .replacingOccurrences(of: "\u{200B}", with: "")
                .replacingOccurrences(of: "\u{FEFF}", with: "")
            var prefixWidth: CGFloat = 0
            if !prefix.isEmpty {
                let font = NSFont.systemFont(ofSize: 14)
                let attr = NSAttributedString(string: prefix, attributes: [.font: font])
                let line = CTLineCreateWithAttributedString(attr)
                prefixWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            }
            x = min(max(frame.minX + leadingPadding + prefixWidth, frame.minX + leadingPadding), frame.maxX - 8)
        } else {
            x = min(frame.minX + leadingPadding, frame.maxX - 4)
        }

        let caretHeight = min(max(frame.height * 0.5, 14), 18)
        let centerY = min(frame.minY + 14, frame.midY)
        let point = NSPoint(x: x, y: primaryScreenHeight - centerY)
        guard screenFrames.contains(where: { $0.insetBy(dx: -8, dy: -8).contains(point) }) else {
            return nil
        }
        return CaretAnchor(point: point, height: caretHeight)
    }

    /// Fallback for empty multi-line Electron/Chromium `AXTextArea` boxes (such as QQ)
    /// when `AXSelectedTextMarkerRange` bleeds into an adjacent non-text toolbar item.
    static func estimatedEmptyTextAreaCaret(
        elementAXFrame: CGRect?,
        primaryScreenHeight: CGFloat,
        screenFrames: [NSRect]
    ) -> CaretAnchor? {
        estimatedFirstLineTextAreaCaret(
            text: nil,
            caretUTF16Location: 0,
            elementAXFrame: elementAXFrame,
            primaryScreenHeight: primaryScreenHeight,
            screenFrames: screenFrames
        )
    }

    static func validatedCaretPoint(
        fromAXRect axRect: CGRect,
        primaryScreenHeight: CGFloat,
        screenFrames: [NSRect],
        useTrailingEdge: Bool = false
    ) -> NSPoint? {
        validatedCaret(
            fromAXRect: axRect,
            primaryScreenHeight: primaryScreenHeight,
            screenFrames: screenFrames,
            useTrailingEdge: useTrailingEdge
        )?.point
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

    static func queryCaret(
        pid: pid_t,
        kind: TypingAppKind,
        bundleID: String?,
        bundleURL: URL?,
        compat: TypingCompatOptions,
        primaryScreenHeight: CGFloat,
        screenFrames: [NSRect],
        axManualEnabledPIDs: inout Set<pid_t>,
        axEnhancedEnabledPIDs: inout Set<pid_t>,
        cachedZoomFrames: inout CachedZoomFrames
    ) -> CaretAnchor? {
        guard AXIsProcessTrusted(),
              !IsSecureEventInputEnabled() else {
            return nil
        }

        activateAccessibilityIfNeeded(
            pid: pid,
            kind: kind,
            bundleID: bundleID,
            bundleURL: bundleURL,
            compat: compat,
            manualPIDs: &axManualEnabledPIDs,
            enhancedPIDs: &axEnhancedEnabledPIDs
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
                   range: range,
                   primaryScreenHeight: primaryScreenHeight,
                   screenFrames: screenFrames,
                   mapWebRect: { $0 }
               ) {
                return anchor
            }
        }

        let markerInfo = findMarkerTarget(startingAt: focused)
        let markerTarget = markerInfo?.element
        let selectedMarkerRange = markerInfo?.markerRange

        let editableEl = resolveEditableElement(
            focused: focused,
            markerTarget: markerTarget,
            selectedMarkerRange: selectedMarkerRange,
            hasRangeOrMarker: selectedRange != nil || selectedMarkerRange != nil
        )
        guard let editableEl else {
            return nil
        }

        let zoomFrames: (source: CGRect, target: CGRect)?
        if kind != .native || markerTarget != nil {
            let now = CACurrentMediaTime()
            if cachedZoomFrames.pid == pid && (now - cachedZoomFrames.timestamp) < 0.4 {
                zoomFrames = cachedZoomFrames.pair
            } else {
                let resolved = findZoomTransformFrames(startingAt: markerTarget ?? focused)
                cachedZoomFrames = CachedZoomFrames(pid: pid, timestamp: now, pair: resolved)
                zoomFrames = resolved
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
               range: range,
               primaryScreenHeight: primaryScreenHeight,
               screenFrames: screenFrames,
               mapWebRect: mapWebRect
           ) {
            return anchor
        }

        // 2) TextMarker-based bounds (Chrome, Electron, Firefox, WebKit).
        if let target = markerTarget, let mr = selectedMarkerRange {
            let start = startMarker(of: mr, on: target)
            let markerValid = start.map {
                isMarkerOwnerValid(startMarker: $0, on: target, editableEl: editableEl)
            } ?? true

            if markerValid {
                if let rect = boundsForTextMarkerRange(target, mr),
                   let anchor = validatedCaret(
                       fromAXRect: mapWebRect(rect),
                       primaryScreenHeight: primaryScreenHeight,
                       screenFrames: screenFrames,
                       edge: .center
                   ) {
                    return anchor
                }

                var collapsedMappedRect: CGRect?
                if let startMarker = start {
                    // Collapsed start marker (handles multi-character selection during ⌘A/⌘C/⌫).
                    if let collapsed = makeMarkerRange(from: startMarker, to: startMarker, on: target),
                       let rect = boundsForTextMarkerRange(target, collapsed) {
                        let mapped = mapWebRect(rect)
                        collapsedMappedRect = mapped
                        if let anchor = validatedCaret(
                            fromAXRect: mapped,
                            primaryScreenHeight: primaryScreenHeight,
                            screenFrames: screenFrames,
                            edge: .center
                        ) {
                            return anchor
                        }
                    }

                    // Walk up to 2 previous markers (skips zero-width \u{200B} sentinels in Feishu/ProseMirror).
                    var prevCursor: CFTypeRef? = parameterizedAttribute(target, "AXPreviousTextMarkerForTextMarker" as CFString, startMarker)
                    for _ in 0..<2 {
                        guard let prevMarker = prevCursor else { break }
                        if let prevRange = makeMarkerRange(from: prevMarker, to: startMarker, on: target),
                           let rect = boundsForTextMarkerRange(target, prevRange),
                           let anchor = validatedCaret(
                               fromAXRect: mapWebRect(rect),
                               primaryScreenHeight: primaryScreenHeight,
                               screenFrames: screenFrames,
                               edge: .trailing
                           ) {
                            return anchor
                        }
                        prevCursor = parameterizedAttribute(target, "AXPreviousTextMarkerForTextMarker" as CFString, prevMarker)
                    }

                    // Walk up to 2 next markers -> leading edge.
                    var nextCursor: CFTypeRef? = parameterizedAttribute(target, "AXNextTextMarkerForTextMarker" as CFString, startMarker)
                    for _ in 0..<2 {
                        guard let nextMarker = nextCursor else { break }
                        if let nextRange = makeMarkerRange(from: startMarker, to: nextMarker, on: target),
                           let rect = boundsForTextMarkerRange(target, nextRange),
                           let anchor = validatedCaret(
                               fromAXRect: mapWebRect(rect),
                               primaryScreenHeight: primaryScreenHeight,
                               screenFrames: screenFrames,
                               edge: .leading
                           ) {
                            return anchor
                        }
                        nextCursor = parameterizedAttribute(target, "AXNextTextMarkerForTextMarker" as CFString, nextMarker)
                    }
                }

                // Empty input box fallback: Chromium/Gecko often returns (x, y, 0, 0).
                if let rect = boundsForTextMarkerRange(target, mr) {
                    let mappedRect = mapWebRect(rect)
                    if mappedRect.height < 4 {
                        let frame = frameAttribute(editableEl) ?? frameAttribute(focused)
                        let mappedFrame = frame.map(mapWebRect)
                        if let anchor = validatedZeroHeightMarkerCaret(
                            origin: mappedRect.origin,
                            elementAXFrame: mappedFrame,
                            primaryScreenHeight: primaryScreenHeight,
                            screenFrames: screenFrames
                        ) {
                            return anchor
                        }
                    }
                }

                // Empty rich-text block fallback (Antigravity / Lexical / ProseMirror):
                // collapsed marker returns the full-row single-line rect (width > 200).
                if let blockRect = collapsedMappedRect,
                   blockRect.width > 200,
                   blockRect.height >= 4,
                   blockRect.height <= 48 {
                    let frame = frameAttribute(editableEl) ?? frameAttribute(focused)
                    let mappedFrame = frame.map(mapWebRect)
                    if let anchor = validatedSingleLineBlockCaret(
                        fromAXRect: blockRect,
                        elementAXFrame: mappedFrame,
                        primaryScreenHeight: primaryScreenHeight,
                        screenFrames: screenFrames
                    ) {
                        return anchor
                    }
                }
            }
        }

        // 3) Single-line AXTextField & empty/first-line AXTextArea fallbacks (Chrome Omnibox, QQ composer).
        let role = stringAttribute(editableEl, kAXRoleAttribute as CFString)
            ?? stringAttribute(focused, kAXRoleAttribute as CFString)
        if let range = selectedRange,
           role == "AXTextField" || role == "AXSearchField" || role == "AXComboBox" {
            let loc = max(0, range.location)
            let text = stringAttribute(editableEl, kAXValueAttribute as CFString)
                ?? stringAttribute(focused, kAXValueAttribute as CFString)
            let font = fontAttribute(editableEl, at: loc) ?? fontAttribute(focused, at: loc)
            let frame = (frameAttribute(editableEl) ?? frameAttribute(focused)).map(mapWebRect)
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
            let rawText = stringAttribute(editableEl, kAXValueAttribute as CFString)
                ?? stringAttribute(focused, kAXValueAttribute as CFString)
                ?? ""
            let placeholder = stringAttribute(editableEl, kAXPlaceholderValueAttribute as CFString)
                ?? stringAttribute(focused, kAXPlaceholderValueAttribute as CFString)
            let ignorable = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{200B}\u{FEFF}"))
            let isPlaceholderOrEmpty = (placeholder != nil && rawText == placeholder)
                || rawText.trimmingCharacters(in: ignorable).isEmpty
            let loc = isPlaceholderOrEmpty ? 0 : max(0, selectedRange?.location ?? 0)
            if isPlaceholderOrEmpty || (selectedRange != nil && loc <= 64) {
                let frame = (frameAttribute(editableEl) ?? frameAttribute(focused)).map(mapWebRect)
                if let anchor = estimatedFirstLineTextAreaCaret(
                    text: isPlaceholderOrEmpty ? nil : rawText,
                    caretUTF16Location: loc,
                    elementAXFrame: frame,
                    primaryScreenHeight: primaryScreenHeight,
                    screenFrames: screenFrames
                ) {
                    return anchor
                }
            }
        }

        return nil
    }

    private static func resolveRangeBasedCaret(
        focused: AXUIElement,
        editableEl: AXUIElement,
        range: CFRange,
        primaryScreenHeight: CGFloat,
        screenFrames: [NSRect],
        mapWebRect: (CGRect) -> CGRect
    ) -> CaretAnchor? {
        let loc = max(0, range.location)
        let zeroRect = boundsForRange(focused, CFRange(location: loc, length: 0))

        if loc > 0,
           let prevRect = boundsForRange(focused, CFRange(location: loc - 1, length: 1)),
           prevRect.width > 0,
           prevRect.width <= 200,
           prevRect.height >= 4,
           zeroRect == nil || zeroRect!.height < 4 || abs(prevRect.maxX - zeroRect!.minX) <= 6,
           let anchor = validatedCaret(
               fromAXRect: mapWebRect(prevRect),
               primaryScreenHeight: primaryScreenHeight,
               screenFrames: screenFrames,
               edge: .trailing
           ) {
            return anchor
        }

        if let nextRect = boundsForRange(focused, CFRange(location: loc, length: 1)),
           nextRect.width > 0,
           nextRect.width <= 200,
           nextRect.height >= 4,
           zeroRect == nil || zeroRect!.height < 4 || abs(nextRect.minX - zeroRect!.minX) <= 6,
           let anchor = validatedCaret(
               fromAXRect: mapWebRect(nextRect),
               primaryScreenHeight: primaryScreenHeight,
               screenFrames: screenFrames,
               edge: .leading
           ) {
            return anchor
        }

        if let zRect = zeroRect, zRect.height >= 4 {
            let elementFrame = frameAttribute(focused) ?? frameAttribute(editableEl)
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
                screenFrames: screenFrames,
                edge: .center
            ) {
                return anchor
            }
        }
        return nil
    }

    private static func isElementDirectlyEditable(
        _ element: AXUIElement,
        hasRangeOrMarker: Bool
    ) -> (editable: Bool, isSecure: Bool) {
        let role = stringAttribute(element, kAXRoleAttribute as CFString)
        let subrole = stringAttribute(element, kAXSubroleAttribute as CFString)
        if role == "AXSecureTextField" || subrole == "AXSecureTextField" {
            return (false, true)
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
        return (ok, false)
    }

    private static func resolveEditableElement(
        focused: AXUIElement,
        markerTarget: AXUIElement?,
        selectedMarkerRange: CFTypeRef?,
        hasRangeOrMarker: Bool
    ) -> AXUIElement? {
        let direct = isElementDirectlyEditable(focused, hasRangeOrMarker: hasRangeOrMarker)
        if direct.isSecure { return nil }
        if direct.editable { return focused }

        // On Chromium/Firefox/Feishu, focus may sit on AXWebArea while the caret's marker
        // belongs to an editable child node (AXTextField / AXTextArea / AXGroup).
        guard let target = markerTarget,
              let mr = selectedMarkerRange,
              let start = startMarker(of: mr, on: target),
              let ownerRef = parameterizedAttribute(target, "AXUIElementForTextMarker" as CFString, start) else {
            return nil
        }

        var current: AXUIElement? = (ownerRef as! AXUIElement)
        var firstEditable: AXUIElement?
        for _ in 0..<4 {
            guard let el = current else { break }
            let check = isElementDirectlyEditable(el, hasRangeOrMarker: true)
            if check.isSecure { return nil }
            if check.editable {
                if firstEditable == nil {
                    firstEditable = el
                }
                let role = stringAttribute(el, kAXRoleAttribute as CFString)
                if role != "AXStaticText" && role != "AXGroup" {
                    return el
                }
            }
            let role = stringAttribute(el, kAXRoleAttribute as CFString)
            if role == "AXWebArea" || role == "AXWindow" { break }
            current = parentElement(of: el)
        }
        return firstEditable
    }

    private static func isMarkerOwnerValid(
        startMarker: CFTypeRef,
        on target: AXUIElement,
        editableEl: AXUIElement
    ) -> Bool {
        guard let ownerRef = parameterizedAttribute(target, "AXUIElementForTextMarker" as CFString, startMarker) else {
            return true
        }
        let owner = ownerRef as! AXUIElement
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
        guard let parentRef = attributeValue(element, kAXParentAttribute as CFString) else {
            return nil
        }
        return (parentRef as! AXUIElement)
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

    private static func frameAttribute(_ element: AXUIElement) -> CGRect? {
        guard let axBounds = attributeValue(element, "AXFrame" as CFString),
              CFGetTypeID(axBounds) == AXValueGetTypeID() else {
            return nil
        }
        var rect = CGRect.zero
        if AXValueGetValue(axBounds as! AXValue, .cgRect, &rect) {
            return rect
        }
        return nil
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

    private static func startMarker(of markerRangeRef: CFTypeRef, on element: AXUIElement) -> CFTypeRef? {
        if CFGetTypeID(markerRangeRef) == AXTextMarkerRangeGetTypeID() {
            return AXTextMarkerRangeCopyStartMarker(markerRangeRef as! AXTextMarkerRange)
        }
        return parameterizedAttribute(element, "AXStartTextMarkerForTextMarkerRange" as CFString, markerRangeRef)
    }

    private static func endMarker(of markerRangeRef: CFTypeRef, on element: AXUIElement) -> CFTypeRef? {
        if CFGetTypeID(markerRangeRef) == AXTextMarkerRangeGetTypeID() {
            return AXTextMarkerRangeCopyEndMarker(markerRangeRef as! AXTextMarkerRange)
        }
        return parameterizedAttribute(element, "AXEndTextMarkerForTextMarkerRange" as CFString, markerRangeRef)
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
        var mutableRange = CFRange(location: max(0, location), length: 1)
        guard let rangeValue = AXValueCreate(.cfRange, &mutableRange),
              let attrRef = parameterizedAttribute(element, kAXAttributedStringForRangeParameterizedAttribute as CFString, rangeValue),
              let attrString = attrRef as? NSAttributedString,
              attrString.length > 0 else {
            return nil
        }
        return attrString.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
    }

    private static func boundsForTextMarkerRange(_ element: AXUIElement, _ markerRange: CFTypeRef) -> CGRect? {
        guard let axBounds = parameterizedAttribute(element, "AXBoundsForTextMarkerRange" as CFString, markerRange),
              CFGetTypeID(axBounds) == AXValueGetTypeID() else {
            return nil
        }
        var rect = CGRect.zero
        if AXValueGetValue(axBounds as! AXValue, .cgRect, &rect) {
            return rect
        }
        return nil
    }

    private static func focusedElement(for appElement: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &value)
        if status == .success, let value {
            return (value as! AXUIElement)
        }
        let systemWide = AXUIElementCreateSystemWide()
        var sysValue: CFTypeRef?
        if AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &sysValue) == .success,
           let sysValue {
            return (sysValue as! AXUIElement)
        }
        return nil
    }

    private static func stringAttribute(_ element: AXUIElement, _ attribute: CFString) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else { return nil }
        return value as? String
    }

    private static func boolAttribute(_ element: AXUIElement, _ attribute: CFString) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else { return nil }
        if let number = value as? NSNumber {
            return number.boolValue
        }
        return nil
    }

    private static func rangeAttribute(_ element: AXUIElement, _ attribute: CFString) -> CFRange? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let axValue = value,
              CFGetTypeID(axValue) == AXValueGetTypeID() else {
            return nil
        }
        var range = CFRange()
        if AXValueGetValue(axValue as! AXValue, .cfRange, &range) {
            return range
        }
        return nil
    }

    private static func boundsForRange(_ element: AXUIElement, _ range: CFRange) -> CGRect? {
        var mutableRange = range
        guard let rangeValue = AXValueCreate(.cfRange, &mutableRange) else { return nil }
        var boundsRef: CFTypeRef?
        let status = AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            rangeValue,
            &boundsRef
        )
        guard status == .success,
              let axBounds = boundsRef,
              CFGetTypeID(axBounds) == AXValueGetTypeID() else {
            return nil
        }
        var rect = CGRect.zero
        if AXValueGetValue(axBounds as! AXValue, .cgRect, &rect) {
            return rect
        }
        return nil
    }
}

/// Observes global keyDown events only when typing effects are enabled,
/// resolves caret bounds off the main thread, and drops requests on slow/non-text UI.
final class TypingMonitor {
    var onKeystroke: ((CaretAnchor, String) -> Void)?
    var compatOptions = TypingCompatOptions()

    private var keyMonitor: Any?
    private let axQueue = DispatchQueue(label: "local.ba-click-mac.caret", qos: .userInteractive)
    private var axManualEnabledPIDs: Set<pid_t> = []
    private var axEnhancedEnabledPIDs: Set<pid_t> = []
    private var appKindByPID: [pid_t: TypingAppKind] = [:]
    private var cachedZoomFrames = CaretLocator.CachedZoomFrames()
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
                manualPIDs: &self.axManualEnabledPIDs,
                enhancedPIDs: &self.axEnhancedEnabledPIDs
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
                axManualEnabledPIDs: &self.axManualEnabledPIDs,
                axEnhancedEnabledPIDs: &self.axEnhancedEnabledPIDs,
                cachedZoomFrames: &self.cachedZoomFrames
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
