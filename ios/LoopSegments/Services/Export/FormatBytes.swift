import Foundation

/// `1.2 GB`, `345 MB` or `678 B`, for logs and storage messages. `SegmentExporter.formatBytes` shows GB with
/// two decimals.
func formatBytes(_ bytes: Int64) -> String {
    if bytes >= 1024 * 1024 * 1024 {
        return String(format: "%.1f GB", Double(bytes) / 1_073_741_824.0)
    }
    if bytes >= 1024 * 1024 {
        return String(format: "%.0f MB", Double(bytes) / 1_048_576.0)
    }
    return "\(bytes) B"
}
