import Foundation

public enum ByteFormatting {
    public static func memory(_ bytes: UInt64) -> String {
        let kibibyte = 1_024.0
        let mebibyte = kibibyte * kibibyte
        let gibibyte = mebibyte * kibibyte
        let value = Double(bytes)

        switch value {
        case 0..<kibibyte:
            return "\(bytes) B"
        case kibibyte..<mebibyte:
            return String(format: "%.1f KiB", value / kibibyte)
        case mebibyte..<gibibyte:
            return String(format: "%.1f MiB", value / mebibyte)
        default:
            return String(format: "%.1f GiB", value / gibibyte)
        }
    }
}
