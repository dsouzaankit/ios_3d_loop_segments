import Foundation

/// How much iPhone storage exports keep free, and whether they may delete old exports to do so.
enum ExportStorageSettings {
    static let targetFreeGBKey = "export_target_free_gb"
    static let autoClearKey = "export_auto_clear_oldest"

    static let defaultTargetFreeGB = 5
    static let targetFreeGBRange = 1 ... 200

    static func clampedTargetFreeGB(_ value: Int) -> Int {
        min(max(value, targetFreeGBRange.lowerBound), targetFreeGBRange.upperBound)
    }

    static var targetFreeGB: Int {
        get {
            guard UserDefaults.standard.object(forKey: targetFreeGBKey) != nil else { return defaultTargetFreeGB }
            return clampedTargetFreeGB(UserDefaults.standard.integer(forKey: targetFreeGBKey))
        }
        set { UserDefaults.standard.set(clampedTargetFreeGB(newValue), forKey: targetFreeGBKey) }
    }

    static var targetFreeBytes: Int64 { Int64(targetFreeGB) * 1024 * 1024 * 1024 }

    /// Default `true` when the key has never been set.
    static var isAutoClearEnabled: Bool {
        get {
            guard UserDefaults.standard.object(forKey: autoClearKey) != nil else { return true }
            return UserDefaults.standard.bool(forKey: autoClearKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: autoClearKey) }
    }
}
