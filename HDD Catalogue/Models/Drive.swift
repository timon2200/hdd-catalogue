import Foundation
import SwiftData
import SwiftUI

enum DriveHardwareBrand: String, CaseIterable, Codable {
    case seagate
    case samsung
    case sandisk
    case lacie
    case crucial
    case kingston
    case westernDigital
    case toshiba
    case gTech
    case owc
    case nas
    case generic
}

@Model
final class Drive {
    @Attribute(.unique) var id: UUID
    var name: String
    var volumePath: String
    var serialNumber: String
    var totalCapacityBytes: Int64
    var availableCapacityBytes: Int64
    var lastScanned: Date?
    var driveType: String // "HDD", "SSD", "USB", "Unknown"
    var isConnected: Bool
    
    // Hardware & Location Metadata
    var hardwareModel: String?
    var busType: String?
    var location: String?
    var lastConnectedDate: Date?
    
    @Relationship(deleteRule: .nullify, inverse: \Project.drive)
    var projects: [Project] = []
    
    init(
        name: String,
        volumePath: String,
        serialNumber: String = "",
        totalCapacityBytes: Int64 = 0,
        availableCapacityBytes: Int64 = 0,
        driveType: String = "Unknown",
        isConnected: Bool = true,
        hardwareModel: String? = nil,
        busType: String? = nil,
        location: String? = nil,
        lastConnectedDate: Date? = nil
    ) {
        self.id = UUID()
        self.name = name
        self.volumePath = volumePath
        self.serialNumber = serialNumber
        self.totalCapacityBytes = totalCapacityBytes
        self.availableCapacityBytes = availableCapacityBytes
        self.driveType = driveType
        self.isConnected = isConnected
        self.hardwareModel = hardwareModel
        self.busType = busType
        self.location = location
        self.lastConnectedDate = lastConnectedDate ?? (isConnected ? Date() : nil)
    }
    
    var usedCapacityBytes: Int64 {
        max(0, totalCapacityBytes - availableCapacityBytes)
    }
    
    var formattedCapacity: String {
        ByteCountFormatter.string(fromByteCount: totalCapacityBytes, countStyle: .file)
    }
    
    var formattedAvailable: String {
        ByteCountFormatter.string(fromByteCount: availableCapacityBytes, countStyle: .file)
    }
    
    var formattedUsed: String {
        ByteCountFormatter.string(fromByteCount: usedCapacityBytes, countStyle: .file)
    }
    
    var usagePercentage: Double {
        guard totalCapacityBytes > 0 else { return 0 }
        return Double(usedCapacityBytes) / Double(totalCapacityBytes)
    }
    
    var formattedUsagePercentage: String {
        "\(Int(round(usagePercentage * 100)))%"
    }
    
    var freePercentage: Double {
        guard totalCapacityBytes > 0 else { return 0 }
        return Double(availableCapacityBytes) / Double(totalCapacityBytes)
    }
    
    var isLowSpace: Bool {
        usagePercentage >= 0.9
    }
    
    var totalProjectSize: Int64 {
        projects.reduce(Int64(0)) { $0 + $1.sizeBytes }
    }
    
    var formattedTotalProjectSize: String {
        ByteCountFormatter.string(fromByteCount: totalProjectSize, countStyle: .file)
    }
    
    var isNAS: Bool {
        driveType == "NAS"
    }
    
    var isSSD: Bool {
        if driveType == "SSD" || driveType == "NVMe" {
            return true
        }
        if driveType == "HDD" || driveType == "NAS" {
            return false
        }
        let lower = "\(name) \(hardwareModel ?? "") \(busType ?? "")".lowercased()
        return lower.contains("ssd") || lower.contains("nvme") || lower.contains("solid state") ||
               lower.contains("t7 shield") || lower.contains("samsung t7") || lower.contains("samsung t5") || lower.contains("samsung t9") ||
               lower.contains("sandisk extreme") || lower.contains("crucial x") || lower.contains("kingston xs") ||
               lower.contains("firecuda") || lower.contains("sn850") || lower.contains("980 pro") || lower.contains("990 pro") ||
               lower.contains("870 evo")
    }
    
    /// Detects hardware brand for iconography and enclosure styling without fragile substring false positives
    var hardwareBrand: DriveHardwareBrand {
        if isNAS { return .nas }
        
        let modelLower = (hardwareModel ?? "").lowercased()
        let nameLower = name.lowercased()
        
        // 1. Hardware model checks (direct match from hardware inspector)
        if modelLower.contains("seagate") { return .seagate }
        if modelLower.contains("samsung") { return .samsung }
        if modelLower.contains("sandisk") { return .sandisk }
        if modelLower.contains("lacie") { return .lacie }
        if modelLower.contains("crucial") || modelLower.contains("micron") { return .crucial }
        if modelLower.contains("kingston") { return .kingston }
        if modelLower.contains("wd") || modelLower.contains("western digital") || modelLower.contains("passport") || modelLower.contains("my book") || modelLower.contains("elements") { return .westernDigital }
        if modelLower.contains("toshiba") || modelLower.contains("canvio") { return .toshiba }
        if modelLower.contains("g-raid") || modelLower.contains("g-tech") || modelLower.contains("g-drive") || modelLower.contains("glyph") { return .gTech }
        if modelLower.contains("owc") || modelLower.contains("thunderbay") || modelLower.contains("envoy") { return .owc }
        if modelLower.contains("ugreen") || modelLower.contains("synology") || modelLower.contains("qnap") || modelLower.contains("truenas") || modelLower.contains("asustor") { return .nas }
        
        // 2. Drive name brand keywords
        if nameLower.contains("seagate") || nameLower.contains("barracuda") || nameLower.contains("firecuda") || nameLower.contains("ironwolf") || nameLower.contains("expansion") {
            return .seagate
        }
        if nameLower.contains("samsung") || nameLower.contains("t7 shield") || nameLower.contains("samsung t") || nameLower.contains("870 evo") || nameLower.contains("980 pro") || nameLower.contains("990 pro") {
            return .samsung
        }
        if nameLower.contains("sandisk") || nameLower.contains("extreme pro") || (nameLower.contains("extreme") && isSSD) {
            return .sandisk
        }
        if nameLower.contains("lacie") || nameLower.contains("rugged") || nameLower.contains("d2 pro") {
            return .lacie
        }
        if nameLower.contains("crucial") || nameLower.contains("x9 pro") || nameLower.contains("x8") || nameLower.contains("x6") || nameLower.contains("x10") {
            return .crucial
        }
        if nameLower.contains("kingston") || nameLower.contains("xs1000") || nameLower.contains("xs2000") || nameLower.contains("fury") {
            return .kingston
        }
        if nameLower.contains("my passport") || nameLower.contains("my book") || nameLower.contains("wd elements") || nameLower.contains("wd black") || nameLower.contains("wd red") || nameLower.contains("wd blue") || nameLower.hasPrefix("wd ") || nameLower.hasPrefix("wd_") {
            return .westernDigital
        }
        if nameLower.contains("toshiba") || nameLower.contains("canvio") {
            return .toshiba
        }
        if nameLower.contains("g-raid") || nameLower.contains("g-tech") || nameLower.contains("g-drive") || nameLower.contains("glyph") {
            return .gTech
        }
        if nameLower.contains("owc") || nameLower.contains("thunderbay") || nameLower.contains("envoy") {
            return .owc
        }
        if nameLower.contains("synology") || nameLower.contains("qnap") || nameLower.contains("ugreen") || nameLower.contains("truenas") {
            return .nas
        }
        
        return .generic
    }
    
    /// Hardware subtitle (e.g., "T7 Shield • USB 3.2" or "UGREEN NASync • SMB")
    var hardwareSubtitle: String {
        if let model = hardwareModel, !model.isEmpty, let bus = busType, !bus.isEmpty {
            return "\(model) • \(bus)"
        } else if let model = hardwareModel, !model.isEmpty {
            return isNAS ? "\(model) • SMB" : model
        } else if let bus = busType, !bus.isEmpty {
            return isNAS ? "NAS • \(bus)" : bus
        } else {
            return isNAS ? "NAS Share • SMB" : "\(driveType) Drive"
        }
    }
    
    /// Offline capacity and project count subtitle (handles NAS shared pool edge case)
    var offlineSubtitle: String {
        if isNAS {
            if projects.isEmpty {
                return "0 B · 0 proj (NAS)"
            } else {
                return "\(formattedTotalProjectSize) · \(projects.count) proj (NAS)"
            }
        } else {
            return "\(formattedCapacity) · \(projects.count) proj (offline)"
        }
    }
    
    private static let lastConnectedFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "dd.MM."
        return formatter
    }()
    
    /// Formatted last connected date string (e.g. "Zadnje: 14.09.")
    var formattedLastConnected: String {
        guard let date = lastConnectedDate else {
            if let scanned = lastScanned {
                return "Last: \(Self.lastConnectedFormatter.string(from: scanned))"
            }
            return "Last: --.--."
        }
        return "Last: \(Self.lastConnectedFormatter.string(from: date))"
    }
    
    /// Dynamic bar color based on usage percentage matching design mockup:
    /// Green (<75%), Orange (75-90%), Red (>90%)
    var usageBarColor: Color {
        if usagePercentage >= 0.90 {
            return Color(red: 1.0, green: 0.25, blue: 0.25)
        } else if usagePercentage >= 0.75 {
            return Color(red: 1.0, green: 0.58, blue: 0.1)
        } else if usagePercentage >= 0.65 {
            return Color(red: 0.15, green: 0.70, blue: 0.75) // Vibrant teal/cyan
        } else {
            return Color(red: 0.22, green: 0.85, blue: 0.35) // Vibrant bright green
        }
    }
}

