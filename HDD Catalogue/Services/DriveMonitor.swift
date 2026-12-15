import Foundation
import SwiftData
import AppKit
import Combine
import DiskArbitration
import IOKit
import IOKit.storage

/// Detailed hardware inspection result for a disk volume
struct DiskHardwareDetails: Sendable {
    var vendor: String?
    var model: String?
    var fullDisplayName: String
    var driveType: String // "HDD", "SSD", "USB", "NAS"
    var busType: String // "USB 3.0", "USB 3.2", "Thunderbolt 3", "SMB", etc.
    var serialNumber: String?
    var isSolidState: Bool
    var isExcludedVolume: Bool = false
}

/// Monitors external and network drive mount/unmount events and maintains drive state.
@Observable @MainActor
final class DriveMonitor {
    /// Minimum capacity for local external drives (60 GB decimal) — filters out small USB flash sticks & installers.
    nonisolated static let minimumArchiveDriveBytes: Int64 = 60_000_000_000
    
    var connectedDrives: [URL] = []
    var isScanning: Bool = false
    
    private var mountObserver: NSObjectProtocol?
    private var unmountObserver: NSObjectProtocol?
    private var modelContext: ModelContext?
    private var scanEngine: ScanEngine?
    private var onDriveMounted: ((Drive) -> Void)?
    private var isMonitoring = false
    
    init() {
        refreshConnectedDrives()
    }
    
    /// Start monitoring with a model context for persistence.
    func startMonitoring(
        modelContext: ModelContext,
        scanEngine: ScanEngine,
        onDriveMounted: @escaping (Drive) -> Void
    ) {
        // Prevent duplicate monitoring setup
        guard !isMonitoring else { return }
        isMonitoring = true
        
        self.modelContext = modelContext
        self.scanEngine = scanEngine
        self.onDriveMounted = onDriveMounted
        
        // Purge any erroneously saved internal system drives, disk images, SD cards, small USB sticks, and orphan projects
        cleanupInvalidAndSystemDrives()
        
        // Mark all existing drives as disconnected initially
        markAllDrivesDisconnected()
        
        // Check what's currently mounted and migrate existing drives if needed
        refreshConnectedDrives()
        migrateExistingDrives()
        syncConnectedDrives()
        
        // Listen for mount events
        mountObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didMountNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self,
                  let url = notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
            let path = url.path
            let name = url.lastPathComponent
            Task { @MainActor in
                self.handleMount(volumeURL: url, volumePath: path, volumeName: name)
            }
        }
        
        // Listen for unmount events
        unmountObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didUnmountNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self,
                  let url = notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
            let path = url.path
            Task { @MainActor in
                self.handleUnmount(volumePath: path)
            }
        }
    }
    
    func stopMonitoring() {
        if let observer = mountObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            mountObserver = nil
        }
        if let observer = unmountObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            unmountObserver = nil
        }
        isMonitoring = false
    }
    
    // MARK: - System, Disk Image, SD Card & Thumb Drive Filtering
    
    /// Checks if a given volume path or name belongs to macOS internal root, system snapshots, or update mount points (e.g., mnt1, msu-target-*).
    nonisolated static func isIgnoredSystemVolume(path: String, name: String) -> Bool {
        if path == "/" { return true }
        if path.hasPrefix("/System/Volumes") ||
           path.hasPrefix("/System/") ||
           path.hasPrefix("/private/") ||
           path.hasPrefix("/dev/") ||
           path.hasPrefix("/net/") ||
           path.hasPrefix("/home/") {
            return true
        }
        
        let lowerName = name.lowercased()
        let lowerPath = path.lowercased()
        
        if lowerName == "mnt1" ||
           lowerName.hasPrefix("mnt") ||
           lowerPath.contains("/mnt1") ||
           lowerName.hasPrefix("msu-target") ||
           lowerPath.contains("msu-target") ||
           lowerName.contains("sfr") ||
           lowerName.hasPrefix("com.apple.") {
            return true
        }
        
        let systemNames: Set<String> = [
            "macintosh hd",
            "macintosh hd - data",
            "preboot",
            "recovery",
            "vm",
            "update",
            "hardware",
            "xarts",
            "iscpreboot",
            "data",
            "timemachine",
            "time machine",
            " kual",
            "qual"
        ]
        if systemNames.contains(lowerName) {
            return true
        }
        
        // If not in /Volumes/ and not a network share, ignore
        let mountInfo = getMountInfo(for: path)
        if !path.hasPrefix("/Volumes/") && !mountInfo.isNetwork {
            return true
        }
        
        return false
    }
    
    /// Comprehensive check for whether a mounted volume URL should be ignored (system volume, .dmg disk image, SD/camera card, or <64GB USB thumb stick).
    nonisolated static func shouldIgnoreVolume(_ url: URL, precomputedDetails: DiskHardwareDetails? = nil) -> Bool {
        let path = url.path
        let name = url.lastPathComponent
        
        if isIgnoredSystemVolume(path: path, name: name) {
            return true
        }
        
        let mountInfo = getMountInfo(for: path)
        if !mountInfo.isNetwork {
            let values = try? url.resourceValues(forKeys: [
                .volumeTotalCapacityKey,
                .volumeIsInternalKey,
                .volumeIsReadOnlyKey
            ])
            let capacity = Int64(values?.volumeTotalCapacity ?? 0)
            
            // Ignore small USB thumb drives / installer partitions under 60 GB
            if capacity > 0 && capacity < minimumArchiveDriveBytes {
                return true
            }
            
            // Check camera card directory structure on volumes < 1 TB
            if capacity < 1_000_000_000_000 && isCameraCardByContents(at: path) {
                return true
            }
        }
        
        let details = precomputedDetails ?? inspectHardware(for: url)
        if details.isExcludedVolume {
            return true
        }
        
        return false
    }
    
    /// Detects camera SD / CFexpress / XQD cards by checking for standard camera root directories (`DCIM`, `PRIVATE`, `M4ROOT`, `AVF_INFO`, `XDROOT`).
    private nonisolated static func isCameraCardByContents(at volumePath: String) -> Bool {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: volumePath) else {
            return false
        }
        let visible = entries.filter { !$0.hasPrefix(".") && $0 != "System Volume Information" && $0 != "$RECYCLE.BIN" }
        guard !visible.isEmpty && visible.count <= 8 else { return false }
        
        let cameraRootFolders: Set<String> = ["DCIM", "PRIVATE", "M4ROOT", "AVF_INFO", "XDROOT", "CLIP", "MISC", "NIKON001.DSC", "SONY"]
        let upperVisible = Set(visible.map { $0.uppercased() })
        
        // Any volume with DCIM + (PRIVATE / M4ROOT / AVF_INFO / MISC), or only camera folders at root
        if upperVisible.contains("DCIM") && visible.count <= 4 {
            return true
        }
        let cameraMatches = upperVisible.intersection(cameraRootFolders).count
        return cameraMatches >= 2
    }
    
    // MARK: - Private
    
    /// Cleans up any previously mis-saved internal system drives, .dmg disk images, SD cards, small thumb drives, and orphan projects.
    private func cleanupInvalidAndSystemDrives() {
        guard let context = modelContext else { return }
        let descriptor = FetchDescriptor<Drive>()
        let drives = (try? context.fetch(descriptor)) ?? []
        
        var changed = false
        for drive in drives {
            let busLower = (drive.busType ?? "").lowercased()
            let modelLower = (drive.hardwareModel ?? "").lowercased()
            let typeLower = drive.driveType.lowercased()
            let nameLower = drive.name.lowercased()
            
            let isBogusDrive =
                Self.isIgnoredSystemVolume(path: drive.volumePath, name: drive.name) ||
                busLower.contains("virtual") ||
                busLower.contains("disk image") ||
                busLower.contains("apple fabric") ||
                busLower.contains("secure digital") ||
                busLower.contains("sdxc") ||
                modelLower.contains("disk image") ||
                modelLower.contains("apple ssd") ||
                modelLower.contains("sdxc") ||
                modelLower.contains("sd card") ||
                modelLower.contains("card reader") ||
                modelLower.contains("vendorco") ||
                typeLower == "sd" ||
                typeLower == "sd card" ||
                nameLower.hasPrefix("gemini ") ||
                nameLower.hasPrefix("chrome remote desktop") ||
                (!drive.isNAS && drive.totalCapacityBytes > 0 && drive.totalCapacityBytes < Self.minimumArchiveDriveBytes)
            
            if isBogusDrive {
                for project in drive.projects {
                    context.delete(project)
                }
                context.delete(drive)
                changed = true
                continue
            }
            
            // Normalize legacy Croatian NAS location label if present
            if drive.location == "NAS / Mreža" {
                drive.location = "NAS / Network"
                changed = true
            }
        }
        
        // Also purge any orphaned projects whose drive relationship is nil
        let projectDescriptor = FetchDescriptor<Project>()
        if let allProjects = try? context.fetch(projectDescriptor) {
            for project in allProjects where project.drive == nil {
                context.delete(project)
                changed = true
            }
        }
        
        if changed {
            try? context.save()
        }
    }
    
    private func refreshConnectedDrives() {
        let keys: [URLResourceKey] = [
            .volumeNameKey,
            .volumeIsRemovableKey,
            .volumeIsEjectableKey,
            .volumeIsInternalKey,
            .volumeIsLocalKey,
            .volumeIsReadOnlyKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeUUIDStringKey,
            .volumeTypeNameKey,
            .volumeLocalizedFormatDescriptionKey
        ]
        
        guard let volumes = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys,
            options: [.skipHiddenVolumes]
        ) else { return }
        
        connectedDrives = volumes.filter { url in
            let path = url.path
            let mountInfo = Self.getMountInfo(for: path)
            if !mountInfo.isNetwork && !path.hasPrefix("/Volumes/") {
                return false
            }
            return !Self.shouldIgnoreVolume(url)
        }
    }
    
    private func markAllDrivesDisconnected() {
        guard let context = modelContext else { return }
        let descriptor = FetchDescriptor<Drive>()
        guard let drives = try? context.fetch(descriptor) else { return }
        for drive in drives {
            drive.isConnected = false
        }
        try? context.save()
    }
    
    /// Auto-migrates existing drives and updates their hardware metadata when connected.
    private func migrateExistingDrives() {
        guard let context = modelContext else { return }
        let descriptor = FetchDescriptor<Drive>()
        guard let drives = try? context.fetch(descriptor) else { return }
        
        var changed = false
        for drive in drives {
            let path = drive.volumePath
            
            // 1. If currently connected, inspect actual hardware
            if FileManager.default.fileExists(atPath: path) {
                let url = URL(fileURLWithPath: path)
                let details = Self.inspectHardware(for: url)
                if details.isExcludedVolume {
                    continue
                }
                
                if drive.hardwareModel != details.fullDisplayName {
                    drive.hardwareModel = details.fullDisplayName
                    changed = true
                }
                if drive.driveType != details.driveType {
                    drive.driveType = details.driveType
                    changed = true
                }
                if drive.busType != details.busType {
                    drive.busType = details.busType
                    changed = true
                }
                if let realSerial = details.serialNumber, !realSerial.isEmpty, drive.serialNumber != realSerial {
                    drive.serialNumber = realSerial
                    changed = true
                }
            } else {
                // 2. Offline drive cleanup: fix legacy naive substring misclassifications (e.g., HDDs wrongly tagged as Samsung T5)
                let nameLower = drive.name.lowercased()
                let modelLower = (drive.hardwareModel ?? "").lowercased()
                
                if modelLower.contains("samsung t5") && !nameLower.contains("samsung") {
                    if nameLower.contains("seagate") || nameLower.contains("basic") {
                        drive.hardwareModel = "Seagate Basic"
                        drive.driveType = "HDD"
                        drive.busType = "USB 3.0"
                        changed = true
                    } else if nameLower.contains("t5tb") || nameLower.contains("tb5") {
                        drive.hardwareModel = "External HDD"
                        drive.driveType = "HDD"
                        drive.busType = "USB 3.0"
                        changed = true
                    }
                }
            }
            
            // 3. Network / NAS verification
            let mountInfo = Self.getMountInfo(for: path)
            let isNet = mountInfo.isNetwork ||
                         drive.busType?.localizedCaseInsensitiveContains("smb") == true ||
                         drive.busType?.localizedCaseInsensitiveContains("nfs") == true ||
                         drive.busType?.localizedCaseInsensitiveContains("afp") == true ||
                         drive.hardwareModel?.localizedCaseInsensitiveContains("nas") == true ||
                         drive.hardwareModel?.localizedCaseInsensitiveContains("ugreen") == true ||
                         drive.hardwareModel?.localizedCaseInsensitiveContains("synology") == true ||
                         drive.hardwareModel?.localizedCaseInsensitiveContains("qnap") == true
            
            if isNet && drive.driveType != "NAS" {
                drive.driveType = "NAS"
                if drive.location == nil || drive.location?.isEmpty == true {
                    drive.location = "NAS / Network"
                }
                changed = true
            }
        }
        
        if changed {
            try? context.save()
        }
    }
    
    private func syncConnectedDrives() {
        guard let context = modelContext else { return }
        let allDrivesDesc = FetchDescriptor<Drive>()
        let allExistingDrives = (try? context.fetch(allDrivesDesc)) ?? []
        
        for volumeURL in connectedDrives {
            let volumePath = volumeURL.path
            let volumeName = volumeURL.lastPathComponent
            let hardwareDetails = Self.inspectHardware(for: volumeURL)
            if Self.shouldIgnoreVolume(volumeURL, precomputedDetails: hardwareDetails) {
                continue
            }
            
            let stableSerial = hardwareDetails.serialNumber ?? Self.getSerialNumber(for: volumeURL)
            
            // Match existing drive by hardware/volume serial first, then exact volumePath, then volumeName
            let existingDrive = allExistingDrives.first { !stableSerial.isEmpty && $0.serialNumber == stableSerial }
                ?? allExistingDrives.first { $0.volumePath == volumePath }
                ?? allExistingDrives.first { $0.name == volumeName }
            
            if let existing = existingDrive {
                existing.volumePath = volumePath
                existing.name = volumeName
                existing.isConnected = true
                existing.lastConnectedDate = Date()
                existing.driveType = hardwareDetails.driveType
                existing.hardwareModel = hardwareDetails.fullDisplayName
                existing.busType = hardwareDetails.busType
                if !stableSerial.isEmpty {
                    existing.serialNumber = stableSerial
                }
                if existing.isNAS && (existing.location == nil || existing.location?.isEmpty == true) {
                    existing.location = "NAS / Network"
                }
                updateDriveCapacity(existing, from: volumeURL)
                
                // Auto-scan on launch only if the drive has no catalogued projects yet;
                // newly mounted drives and manual rescans always trigger a full scan.
                if existing.projects.isEmpty {
                    onDriveMounted?(existing)
                }
            } else {
                // Create new drive entry
                let drive = createDrive(from: volumeURL, name: volumeName, path: volumePath, details: hardwareDetails)
                context.insert(drive)
                onDriveMounted?(drive)
            }
        }
        
        try? context.save()
    }
    
    private func handleMount(volumeURL: URL, volumePath: String, volumeName: String) {
        let hardwareDetails = Self.inspectHardware(for: volumeURL)
        guard !Self.shouldIgnoreVolume(volumeURL, precomputedDetails: hardwareDetails) else {
            return
        }
        
        guard let context = modelContext else { return }
        
        refreshConnectedDrives()
        
        let allDrivesDesc = FetchDescriptor<Drive>()
        let allExistingDrives = (try? context.fetch(allDrivesDesc)) ?? []
        let stableSerial = hardwareDetails.serialNumber ?? Self.getSerialNumber(for: volumeURL)
        
        // Match existing drive by hardware/volume serial first, then exact volumePath, then volumeName
        let existingDrive = allExistingDrives.first { !stableSerial.isEmpty && $0.serialNumber == stableSerial }
            ?? allExistingDrives.first { $0.volumePath == volumePath }
            ?? allExistingDrives.first { $0.name == volumeName }
        
        if let existing = existingDrive {
            existing.volumePath = volumePath
            existing.name = volumeName
            existing.isConnected = true
            existing.lastConnectedDate = Date()
            existing.driveType = hardwareDetails.driveType
            existing.hardwareModel = hardwareDetails.fullDisplayName
            existing.busType = hardwareDetails.busType
            if !stableSerial.isEmpty {
                existing.serialNumber = stableSerial
            }
            if existing.isNAS && (existing.location == nil || existing.location?.isEmpty == true) {
                existing.location = "NAS / Network"
            }
            updateDriveCapacity(existing, from: volumeURL)
            try? context.save()
            
            onDriveMounted?(existing)
        } else {
            // Brand new drive
            let drive = createDrive(from: volumeURL, name: volumeName, path: volumePath, details: hardwareDetails)
            context.insert(drive)
            try? context.save()
            
            onDriveMounted?(drive)
        }
    }
    
    private func handleUnmount(volumePath: String) {
        guard let context = modelContext else { return }
        
        refreshConnectedDrives()
        
        let descriptor = FetchDescriptor<Drive>(
            predicate: #Predicate<Drive> { $0.volumePath == volumePath }
        )
        
        if let drive = try? context.fetch(descriptor).first {
            drive.isConnected = false
            drive.lastConnectedDate = Date()
            try? context.save()
        }
    }
    
    private func createDrive(from url: URL, name: String, path: String, details: DiskHardwareDetails? = nil) -> Drive {
        let values = try? url.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey
        ])
        
        let total = Int64(values?.volumeTotalCapacity ?? 0)
        let available = Int64(values?.volumeAvailableCapacity ?? 0)
        
        let hardwareDetails = details ?? Self.inspectHardware(for: url)
        let defaultLocation = (hardwareDetails.driveType == "NAS") ? "NAS / Network" : nil
        let serial = hardwareDetails.serialNumber ?? Self.getSerialNumber(for: url)
        
        return Drive(
            name: name,
            volumePath: path,
            serialNumber: serial,
            totalCapacityBytes: total,
            availableCapacityBytes: available,
            driveType: hardwareDetails.driveType,
            isConnected: true,
            hardwareModel: hardwareDetails.fullDisplayName,
            busType: hardwareDetails.busType,
            location: defaultLocation,
            lastConnectedDate: Date()
        )
    }
    
    private func updateDriveCapacity(_ drive: Drive, from url: URL) {
        let values = try? url.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey
        ])
        drive.totalCapacityBytes = Int64(values?.volumeTotalCapacity ?? 0)
        drive.availableCapacityBytes = Int64(values?.volumeAvailableCapacity ?? 0)
        drive.lastConnectedDate = Date()
    }
    
    // MARK: - Hardware Inspection (DiskArbitration + IOKit)
    
    nonisolated static func inspectHardware(for url: URL) -> DiskHardwareDetails {
        let path = url.path
        let name = url.lastPathComponent
        let mountInfo = getMountInfo(for: path)
        
        // 1. Network / NAS drives
        if mountInfo.isNetwork {
            let bus = mountInfo.fstype.uppercased().contains("AFP") ? "AFP" :
                      mountInfo.fstype.uppercased().contains("NFS") ? "NFS" : "SMB"
            let hostUpper = mountInfo.host.uppercased()
            let combined = "\(name) \(path) \(mountInfo.host) \(mountInfo.mountFrom)".lowercased()
            
            let model: String
            if hostUpper.contains("DXP4800") || combined.contains("dxp4800") {
                model = "UGREEN DXP4800 Plus"
            } else if hostUpper.contains("DXP") || combined.contains("ugreen") {
                model = "UGREEN NASync"
            } else if hostUpper.contains("SYNOLOGY") || hostUpper.contains("DS") || combined.contains("synology") {
                model = "Synology DiskStation"
            } else if hostUpper.contains("QNAP") || hostUpper.contains("TS-") || combined.contains("qnap") {
                model = "QNAP NAS"
            } else if hostUpper.contains("TRUENAS") || combined.contains("truenas") {
                model = "TrueNAS"
            } else if hostUpper.contains("ASUSTOR") || combined.contains("asustor") {
                model = "Asustor NAS"
            } else if !mountInfo.host.isEmpty {
                model = "\(mountInfo.host) NAS"
            } else {
                model = "NAS Share"
            }
            
            return DiskHardwareDetails(
                vendor: mountInfo.host.isEmpty ? nil : mountInfo.host,
                model: model,
                fullDisplayName: model,
                driveType: "NAS",
                busType: bus,
                serialNumber: mountInfo.mountFrom.isEmpty ? nil : stableHash(mountInfo.mountFrom),
                isSolidState: false,
                isExcludedVolume: false
            )
        }
        
        // 2. Query DiskArbitration & IOKit
        var vendor: String?
        var model: String?
        var bsdProtocol: String?
        var isSSD = false
        var isSDCard = false
        var isDiskImage = false
        var isInternalSystemDisk = false
        var serial: String?
        var linkSpeed: UInt64 = 0
        var bcdUSB: Int = 0
        
        if let session = DASessionCreate(kCFAllocatorDefault),
           let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, url as CFURL) {
            
            if let diskDict = DADiskCopyDescription(disk) as? [String: Any] {
                if let v = diskDict[kDADiskDescriptionDeviceVendorKey as String] as? String {
                    vendor = v.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if let m = diskDict[kDADiskDescriptionDeviceModelKey as String] as? String {
                    model = m.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if let p = diskDict[kDADiskDescriptionDeviceProtocolKey as String] as? String {
                    bsdProtocol = p.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if let isInternal = diskDict[kDADiskDescriptionDeviceInternalKey as String] as? Bool, isInternal {
                    if bsdProtocol?.localizedCaseInsensitiveContains("Apple Fabric") == true {
                        isInternalSystemDisk = true
                    }
                }
                if let iconDict = diskDict[kDADiskDescriptionMediaIconKey as String] as? [String: Any],
                   let iconFile = iconDict["IOBundleResourceFile"] as? String {
                    if iconFile.localizedCaseInsensitiveContains("SD") || iconFile.localizedCaseInsensitiveContains("CardReader") {
                        isSDCard = true
                    }
                    if iconFile.localizedCaseInsensitiveContains("DiskImage") {
                        isDiskImage = true
                    }
                }
                if let bus = diskDict[kDADiskDescriptionBusNameKey as String] as? String,
                   bus.localizedCaseInsensitiveContains("sdreader") || bus.localizedCaseInsensitiveContains("sd") {
                    isSDCard = true
                }
                if let devPath = diskDict[kDADiskDescriptionDevicePathKey as String] as? String {
                    if devPath.localizedCaseInsensitiveContains("AppleSDXC") || devPath.localizedCaseInsensitiveContains("pcie-sdreader") || devPath.localizedCaseInsensitiveContains("SD Card") {
                        isSDCard = true
                    }
                    if devPath.localizedCaseInsensitiveContains("DiskImage") || devPath.localizedCaseInsensitiveContains("Virtual") {
                        isDiskImage = true
                    }
                }
            }
            
            // Query whole disk or slice BSD name in IOKit
            let diskToQuery = DADiskCopyWholeDisk(disk) ?? disk
            if let wholeDict = DADiskCopyDescription(diskToQuery) as? [String: Any] {
                if vendor == nil, let v = wholeDict[kDADiskDescriptionDeviceVendorKey as String] as? String {
                    vendor = v.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if model == nil, let m = wholeDict[kDADiskDescriptionDeviceModelKey as String] as? String {
                    model = m.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if bsdProtocol == nil, let p = wholeDict[kDADiskDescriptionDeviceProtocolKey as String] as? String {
                    bsdProtocol = p.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if let iconDict = wholeDict[kDADiskDescriptionMediaIconKey as String] as? [String: Any],
                   let iconFile = iconDict["IOBundleResourceFile"] as? String {
                    if iconFile.localizedCaseInsensitiveContains("SD") || iconFile.localizedCaseInsensitiveContains("CardReader") {
                        isSDCard = true
                    }
                    if iconFile.localizedCaseInsensitiveContains("DiskImage") {
                        isDiskImage = true
                    }
                }
                if let devPath = wholeDict[kDADiskDescriptionDevicePathKey as String] as? String {
                    if devPath.localizedCaseInsensitiveContains("AppleSDXC") || devPath.localizedCaseInsensitiveContains("pcie-sdreader") || devPath.localizedCaseInsensitiveContains("SD Card") {
                        isSDCard = true
                    }
                    if devPath.localizedCaseInsensitiveContains("DiskImage") || devPath.localizedCaseInsensitiveContains("Virtual") {
                        isDiskImage = true
                    }
                }
            }
            
            if let bsdName = DADiskGetBSDName(diskToQuery) {
                let bsdStr = String(cString: bsdName)
                
                let matching = IOBSDNameMatching(kIOMainPortDefault, 0, bsdStr)
                let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
                if service != 0 {
                    var current = service
                    while current != 0 {
                        var parent: io_registry_entry_t = 0
                        var props: Unmanaged<CFMutableDictionary>?
                        if IORegistryEntryCreateCFProperties(current, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                           let dict = props?.takeRetainedValue() as? [String: Any] {
                            
                            if let devChar = dict["Device Characteristics"] as? [String: Any] {
                                if let medType = devChar["Medium Type"] as? String {
                                    if medType.lowercased().contains("solid state") { isSSD = true }
                                    if medType.lowercased().contains("secure digital") || medType.lowercased().contains("sd") { isSDCard = true }
                                }
                                if vendor == nil || vendor?.isEmpty == true, let v = devChar["Vendor Name"] as? String {
                                    vendor = v.trimmingCharacters(in: .whitespacesAndNewlines)
                                }
                                if model == nil || model?.isEmpty == true, let m = devChar["Product Name"] as? String {
                                    model = m.trimmingCharacters(in: .whitespacesAndNewlines)
                                }
                            }
                            
                            if let medType = dict["Medium Type"] as? String {
                                if medType.lowercased().contains("solid state") { isSSD = true }
                                if medType.lowercased().contains("secure digital") || medType.lowercased().contains("sd") { isSDCard = true }
                            }
                            if let isSolid = dict["Solid State"] as? Bool, isSolid {
                                isSSD = true
                            }
                            
                            if vendor == nil || vendor?.isEmpty == true {
                                if let v = dict["kUSBVendorString"] as? String ?? dict["USB Vendor Name"] as? String {
                                    vendor = v.trimmingCharacters(in: .whitespacesAndNewlines)
                                }
                            }
                            
                            if model == nil || model?.isEmpty == true {
                                if let m = dict["kUSBProductString"] as? String ?? dict["USB Product Name"] as? String ?? dict["Product Name"] as? String {
                                    model = m.trimmingCharacters(in: .whitespacesAndNewlines)
                                }
                            }
                            
                            if serial == nil || serial?.isEmpty == true {
                                if let s = dict["kUSBSerialNumberString"] as? String ?? dict["USB Serial Number"] as? String ?? dict["Serial Number"] as? String {
                                    let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                                    if !trimmed.isEmpty { serial = trimmed }
                                }
                            }
                            
                            if let protoChar = dict["Protocol Characteristics"] as? [String: Any] {
                                if let phys = protoChar["Physical Interconnect"] as? String {
                                    bsdProtocol = phys
                                    if phys.localizedCaseInsensitiveContains("Secure Digital") || phys.localizedCaseInsensitiveContains("SD") {
                                        isSDCard = true
                                    }
                                    if phys.localizedCaseInsensitiveContains("Virtual") || phys.localizedCaseInsensitiveContains("Disk Image") {
                                        isDiskImage = true
                                    }
                                    if phys.localizedCaseInsensitiveContains("Apple Fabric") {
                                        isInternalSystemDisk = true
                                    }
                                }
                            }
                            
                            if let speed = dict["UsbLinkSpeed"] as? UInt64 {
                                linkSpeed = max(linkSpeed, speed)
                            }
                            if let bcd = dict["bcdUSB"] as? Int {
                                bcdUSB = max(bcdUSB, bcd)
                            }
                        }
                        let status = IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
                        if current != service { IOObjectRelease(current) }
                        current = (status == KERN_SUCCESS) ? parent : 0
                    }
                    IOObjectRelease(service)
                }
            }
        }
        
        // 3. Reject Disk Images, Internal System Disks & SD Cards
        let protoLower = (bsdProtocol ?? "").lowercased()
        let modelLower = (model ?? "").lowercased()
        let vendorLower = (vendor ?? "").lowercased()
        let nameLower = name.lowercased()
        
        if protoLower.contains("virtual") || protoLower.contains("disk image") ||
           modelLower.contains("disk image") || vendorLower == "apple" && modelLower.contains("image") {
            isDiskImage = true
        }
        
        if protoLower.contains("apple fabric") || modelLower.contains("apple ssd") {
            isInternalSystemDisk = true
        }
        
        if protoLower.contains("secure digital") || protoLower.contains("sdxc") || protoLower == "sd" ||
           modelLower.contains("sdxc") || modelLower.contains("sdhc") || modelLower.contains("sd card") || modelLower.contains("card reader") ||
           nameLower.contains("sdxc") || nameLower.contains("sdhc") {
            isSDCard = true
        }
        
        if isDiskImage || isInternalSystemDisk || isSDCard {
            return DiskHardwareDetails(
                vendor: vendor,
                model: model,
                fullDisplayName: model ?? "Excluded Volume",
                driveType: "Unknown",
                busType: bsdProtocol ?? "Unknown",
                serialNumber: serial,
                isSolidState: false,
                isExcludedVolume: true
            )
        }
        
        if !isSSD {
            if nameLower.contains("ssd") || nameLower.contains("nvme") || nameLower.contains("solid state") ||
               modelLower.contains("t7") || modelLower.contains("t5") || modelLower.contains("t9") ||
               modelLower.contains("extreme") || modelLower.contains("x9") || modelLower.contains("x8") || modelLower.contains("xs") {
                isSSD = true
            }
        }
        
        let driveType = isSSD ? "SSD" : "HDD"
        
        // 4. Bus Type resolution
        var bus = bsdProtocol ?? "USB"
        if bus.uppercased() == "USB" {
            if linkSpeed >= 10_000_000_000 || bcdUSB >= 0x0320 {
                bus = "USB 3.2"
            } else if linkSpeed >= 5_000_000_000 || bcdUSB >= 0x0300 {
                bus = "USB 3.0"
            } else if bcdUSB >= 0x0200 && bcdUSB < 0x0300 {
                bus = "USB 2.0"
            } else {
                bus = isSSD ? "USB 3.2" : "USB 3.0"
            }
        } else if bus.uppercased().contains("THUNDERBOLT") {
            bus = "Thunderbolt"
        }
        
        // 5. Fallback serial to filesystem Volume UUID if USB hardware serial wasn't exposed
        let resolvedSerial = serial ?? getVolumeUUIDOrHash(for: url)
        
        // 6. Clean full display name
        let fullDisplayName = formatCleanHardwareModel(vendor: vendor, model: model, name: name, isSSD: isSSD)
        
        return DiskHardwareDetails(
            vendor: vendor,
            model: model,
            fullDisplayName: fullDisplayName,
            driveType: driveType,
            busType: bus,
            serialNumber: resolvedSerial,
            isSolidState: isSSD,
            isExcludedVolume: false
        )
    }
    
    nonisolated static func formatCleanHardwareModel(vendor: String?, model: String?, name: String, isSSD: Bool) -> String {
        let rawVendor = vendor?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawModel = model?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        
        let vLower = rawVendor.lowercased()
        let mLower = rawModel.lowercased()
        let nLower = name.lowercased()
        
        var brand = rawVendor
        if vLower.contains("seagate") || nLower.contains("seagate") { brand = "Seagate" }
        else if vLower.contains("samsung") || nLower.contains("samsung") { brand = "Samsung" }
        else if vLower.contains("sandisk") || nLower.contains("sandisk") { brand = "SanDisk" }
        else if vLower.contains("western") || vLower.contains("wd") || vLower == "wdc" || nLower.contains("western digital") { brand = "WD" }
        else if vLower.contains("lacie") || nLower.contains("lacie") { brand = "LaCie" }
        else if vLower.contains("crucial") || vLower.contains("micron") || nLower.contains("crucial") { brand = "Crucial" }
        else if vLower.contains("kingston") || nLower.contains("kingston") { brand = "Kingston" }
        else if vLower.contains("toshiba") || nLower.contains("toshiba") { brand = "Toshiba" }
        else if vLower.contains("owc") || vLower.contains("other world") || nLower.contains("owc") { brand = "OWC" }
        else if vLower.contains("glyph") || nLower.contains("glyph") { brand = "Glyph" }
        else if vLower.contains("g-tech") || vLower.contains("g-raid") || nLower.contains("g-raid") { brand = "G-Technology" }
        
        var cleanModel = rawModel
        if mLower.contains("extreme") {
            cleanModel = "Extreme"
        } else if mLower.contains("t7 shield") {
            cleanModel = "T7 Shield"
        } else if mLower.contains("t7") {
            cleanModel = "T7"
        } else if mLower.contains("t5") {
            cleanModel = "T5"
        } else if mLower.contains("t9") {
            cleanModel = "T9"
        } else if mLower.contains("my passport") {
            cleanModel = "My Passport"
        } else if mLower.contains("my book") {
            cleanModel = "My Book"
        } else if mLower.contains("elements") {
            cleanModel = "Elements"
        } else if mLower.contains("d2") {
            cleanModel = "d2"
        } else if mLower.contains("rugged") {
            cleanModel = "Rugged"
        } else if mLower.contains("x9 pro") || mLower.contains("x9pro") {
            cleanModel = "X9 Pro"
        } else if mLower.contains("x8") {
            cleanModel = "X8"
        } else if mLower.contains("xs2000") {
            cleanModel = "XS2000"
        } else if mLower.contains("xs1000") {
            cleanModel = "XS1000"
        } else if mLower.contains("basic") {
            cleanModel = "Basic"
        } else if mLower.contains("expansion") {
            cleanModel = "Expansion"
        } else if mLower.contains("one touch") {
            cleanModel = "One Touch"
        } else if mLower.contains("barracuda") {
            cleanModel = "BarraCuda"
        } else if mLower.contains("firecuda") {
            cleanModel = "FireCuda"
        } else if mLower.contains("ironwolf") {
            cleanModel = "IronWolf"
        } else if mLower.contains("canvio") {
            cleanModel = "Canvio"
        }
        
        if !brand.isEmpty && !cleanModel.isEmpty {
            if cleanModel.lowercased().hasPrefix(brand.lowercased()) {
                return cleanModel
            }
            return "\(brand) \(cleanModel)"
        } else if !cleanModel.isEmpty {
            return cleanModel
        } else if !brand.isEmpty {
            return "\(brand) \(isSSD ? "SSD" : "Drive")"
        }
        
        return isSSD ? "External SSD" : "External HDD"
    }
    
    private nonisolated static func getVolumeUUIDOrHash(for url: URL) -> String {
        if let values = try? url.resourceValues(forKeys: [.volumeUUIDStringKey]),
           let uuid = values.volumeUUIDString, !uuid.isEmpty {
            return uuid
        }
        return getSerialNumber(for: url)
    }
    
    private nonisolated static func getSerialNumber(for url: URL) -> String {
        let mountInfo = getMountInfo(for: url.path)
        let identifier: String
        if mountInfo.isNetwork && !mountInfo.mountFrom.isEmpty {
            identifier = mountInfo.mountFrom
        } else if let values = try? url.resourceValues(forKeys: [.volumeUUIDStringKey]),
                  let uuid = values.volumeUUIDString, !uuid.isEmpty {
            identifier = uuid
        } else {
            identifier = url.path
        }
        return stableHash(identifier)
    }
    
    /// Produces a stable, deterministic hash string that persists across app launches.
    private nonisolated static func stableHash(_ input: String) -> String {
        let data = Data(input.utf8)
        var hash: UInt64 = 14695981039346656037 // FNV offset basis
        for byte in data {
            hash ^= UInt64(byte)
            hash &*= 1099511628211 // FNV prime
        }
        return String(hash, radix: 16)
    }
    
    private nonisolated static func getMountInfo(for path: String) -> (isNetwork: Bool, fstype: String, host: String, mountFrom: String) {
        var stat = statfs()
        guard statfs(path, &stat) == 0 else {
            return (false, "", "", "")
        }
        
        let isLocal = (stat.f_flags & UInt32(MNT_LOCAL)) != 0
        let fstype = withUnsafePointer(to: &stat.f_fstypename) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MFSTYPENAMELEN)) { String(cString: $0) }
        }
        let mountFrom = withUnsafePointer(to: &stat.f_mntfromname) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MNAMELEN)) { String(cString: $0) }
        }
        
        var host = ""
        if mountFrom.hasPrefix("//") {
            let withoutPrefix = String(mountFrom.dropFirst(2))
            let hostPart: String
            if let atIndex = withoutPrefix.firstIndex(of: "@") {
                hostPart = String(withoutPrefix[withoutPrefix.index(after: atIndex)...])
            } else {
                hostPart = withoutPrefix
            }
            if let slashIndex = hostPart.firstIndex(of: "/") {
                host = String(hostPart[..<slashIndex])
            } else if let colonIndex = hostPart.firstIndex(of: ":") {
                host = String(hostPart[..<colonIndex])
            } else {
                host = hostPart
            }
        }
        
        let isNet = !isLocal || fstype == "smbfs" || fstype == "afpfs" || fstype == "nfs"
        return (isNet, fstype, host, mountFrom)
    }
}
