import Darwin
import Foundation

/// One instance at a time, via an exclusive `flock` on a lock file. The
/// kernel releases the lock when the process dies, so a crashed run can
/// never leave a stale lock behind. Without this, a second instance (open
/// the .app twice, or run.sh next to the installed app) would stack another
/// global mouse monitor + overlay on top of the first: double-drawn effects
/// and racing settings writes.
enum SingleInstance {
    /// Lock file in `~/Library/Application Support/BA Click/ba-click-mac.lock`.
    static var defaultLockURL: URL {
        FXSettings.appSupportDirectory().appendingPathComponent("ba-click-mac.lock")
    }

    /// Legacy lock file from versions prior to 2.3.1 (`~/.ba-click-mac.lock`).
    static var legacyLockURL: URL {
        let envHome = ProcessInfo.processInfo.environment["HOME"]
        let homeURL: URL
        if let envHome, !envHome.isEmpty {
            homeURL = URL(fileURLWithPath: envHome)
        } else {
            homeURL = FileManager.default.homeDirectoryForCurrentUser
        }
        return homeURL.appendingPathComponent(".ba-click-mac.lock")
    }

    /// Descriptors holding our locks; keeping them open holds the lock.
    private static var heldDescriptors: [Int32] = []

    /// Try to become the single instance. Returns false when the lock is
    /// already held (the caller should exit). Acquiring the same path twice
    /// — even within one process — fails, since flock is per open file
    /// description; that is what the unit test relies on.
    @discardableResult
    static func acquire(
        lockURL: URL = SingleInstance.defaultLockURL,
        legacyLockURL: URL? = nil
    ) -> Bool {
        let resolvedLegacy = legacyLockURL ?? (lockURL == defaultLockURL ? Self.legacyLockURL : nil)
        if let legacy = resolvedLegacy,
           FileManager.default.fileExists(atPath: legacy.path) {
            let legacyFd = open(legacy.path, O_RDWR)
            if legacyFd >= 0 {
                if flock(legacyFd, LOCK_EX | LOCK_NB) != 0 {
                    close(legacyFd)
                    return false
                }
                close(legacyFd)
                try? FileManager.default.removeItem(at: legacy)
            }
        }
        try? FileManager.default.createDirectory(
            at: lockURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let fd = open(lockURL.path, O_CREAT | O_RDWR, 0o644)
        guard fd >= 0 else {
            // Can't verify (unwritable HOME etc.) — prefer running.
            return true
        }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            return false
        }
        heldDescriptors.append(fd)
        return true
    }
}

/// Cross-process request to open the settings panel from a second launch.
enum InstanceActivation {
    static let showSettingsNotification = Notification.Name("local.ba-click-mac.show-settings")

    static func requestShowSettings() {
        DistributedNotificationCenter.default().postNotificationName(
            showSettingsNotification,
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
    }
}
