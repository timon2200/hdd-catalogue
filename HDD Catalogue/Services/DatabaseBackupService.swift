import Foundation
import SwiftData
import AppKit

/// Comprehensive database backup, safety, and metadata disaster recovery service.
/// Prevents data loss during schema migrations, app crashes, and rapid development.
public enum DatabaseBackupService {
    
    // MARK: - Paths
    
    public static var appSupportURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
    }
    
    public static var defaultStoreURL: URL {
        let config = ModelConfiguration("HDD_Catalogue", isStoredInMemoryOnly: false)
        return config.url
    }
    
    public static var backupsDirectoryURL: URL {
        appSupportURL.appendingPathComponent("HDD_Catalogue_Backups", isDirectory: true)
    }
    
    public static var metadataMirrorURL: URL {
        backupsDirectoryURL.appendingPathComponent("metadata_mirror.json")
    }
    
    // MARK: - Backup Information Model
    
    public struct BackupItem: Identifiable, Sendable {
        public var id: String { url.path }
        public let name: String
        public let url: URL
        public let date: Date
        public let sizeBytes: Int64
        public let isManual: Bool
        public let isEmergency: Bool
        
        public var formattedSize: String {
            ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
        }
        
        public var formattedDate: String {
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            return formatter.string(from: date)
        }
    }
    
    // MARK: - Pre-Flight Automatic Backup (Called before ModelContainer initializes)
    
    /// Synchronously backs up current database files before SwiftData touches or migrates them.
    public static func preFlightBackup() {
        let fm = FileManager.default
        let storeURL = defaultStoreURL
        
        // Ensure backups directory exists
        try? fm.createDirectory(at: backupsDirectoryURL, withIntermediateDirectories: true)
        
        guard fm.fileExists(atPath: storeURL.path) else { return }
        
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let timestamp = formatter.string(from: Date())
        let backupFolder = backupsDirectoryURL.appendingPathComponent("launch_\(timestamp)", isDirectory: true)
        
        performCopy(from: storeURL, toFolder: backupFolder)
        pruneOldBackups(keeping: 15)
    }
    
    // MARK: - Named / Manual Snapshot
    
    /// Creates a manual named snapshot that is never auto-pruned.
    @discardableResult
    public static func createManualBackup(label: String = "manual") -> URL? {
        let fm = FileManager.default
        let storeURL = defaultStoreURL
        
        try? fm.createDirectory(at: backupsDirectoryURL, withIntermediateDirectories: true)
        guard fm.fileExists(atPath: storeURL.path) else { return nil }
        
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let timestamp = formatter.string(from: Date())
        let sanitized = label.replacingOccurrences(of: " ", with: "_").filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
        let backupFolder = backupsDirectoryURL.appendingPathComponent("snapshot_\(sanitized)_\(timestamp)", isDirectory: true)
        
        performCopy(from: storeURL, toFolder: backupFolder)
        return backupFolder
    }
    
    // MARK: - Emergency Quarantine (On Migration or Container Failure)
    
    /// Safely quarantines an un-openable database with diagnostic logs instead of deleting it.
    @discardableResult
    public static func quarantineFailedStore(error: Error) -> URL? {
        let fm = FileManager.default
        let storeURL = defaultStoreURL
        
        try? fm.createDirectory(at: backupsDirectoryURL, withIntermediateDirectories: true)
        
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let timestamp = formatter.string(from: Date())
        let quarantineFolder = backupsDirectoryURL.appendingPathComponent("emergency_quarantine_\(timestamp)", isDirectory: true)
        
        performCopy(from: storeURL, toFolder: quarantineFolder)
        
        // Write diagnostic report
        let report = """
        HDD Catalogue Emergency Quarantine Report
        Date: \(Date())
        Error: \(error)
        Localized Description: \(error.localizedDescription)
        Store Path: \(storeURL.path)
        """
        let logURL = quarantineFolder.appendingPathComponent("diagnostic_error.txt")
        try? report.write(to: logURL, atomically: true, encoding: .utf8)
        
        return quarantineFolder
    }
    
    // MARK: - List & Restore
    
    /// Lists all available backup snapshots ordered from newest to oldest.
    public static func listBackups() -> [BackupItem] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: backupsDirectoryURL, includingPropertiesForKeys: [.creationDateKey, .fileSizeKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        
        var backups: [BackupItem] = []
        for folderURL in items where folderURL.hasDirectoryPath {
            let name = folderURL.lastPathComponent
            let isManual = name.starts(with: "snapshot_")
            let isEmergency = name.starts(with: "emergency_")
            
            var totalSize: Int64 = 0
            if let enumerator = fm.enumerator(at: folderURL, includingPropertiesForKeys: [.fileSizeKey]) {
                for case let fileURL as URL in enumerator {
                    if let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
                       let size = attrs[.size] as? Int64 {
                        totalSize += size
                    }
                }
            }
            
            let attrs = try? fm.attributesOfItem(atPath: folderURL.path)
            let date = attrs?[.creationDate] as? Date ?? Date()
            
            backups.append(BackupItem(
                name: name,
                url: folderURL,
                date: date,
                sizeBytes: totalSize,
                isManual: isManual,
                isEmergency: isEmergency
            ))
        }
        
        return backups.sorted { $0.date > $1.date }
    }
    
    /// Restores database files from a chosen backup folder.
    public static func restoreBackup(from backupFolderURL: URL) throws {
        let fm = FileManager.default
        let storeURL = defaultStoreURL
        
        // 1. Take safety snapshot of current live state first
        createManualBackup(label: "pre_restore_safety")
        
        // 2. Remove current live store files
        for suffix in ["", "-wal", "-shm"] {
            let fileURL = URL(fileURLWithPath: storeURL.path + suffix)
            try? fm.removeItem(at: fileURL)
        }
        
        let supportFolderURL = appSupportURL.appendingPathComponent(".HDD_Catalogue_SUPPORT", isDirectory: true)
        try? fm.removeItem(at: supportFolderURL)
        
        // 3. Copy files from backup folder to live location
        let contents = (try? fm.contentsOfDirectory(at: backupFolderURL, includingPropertiesForKeys: nil)) ?? []
        for item in contents {
            let filename = item.lastPathComponent
            if filename.hasPrefix("HDD_Catalogue.store") {
                let dest = storeURL.deletingLastPathComponent().appendingPathComponent(filename)
                try? fm.copyItem(at: item, to: dest)
            } else if filename == ".HDD_Catalogue_SUPPORT" {
                try? fm.copyItem(at: item, to: supportFolderURL)
            }
        }
    }
    
    /// Open the backups directory in Finder.
    public static func openBackupsFolderInFinder() {
        let url = backupsDirectoryURL
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: url.path)
    }
    
    // MARK: - JSON Metadata Mirror (Disaster Recovery & Re-linking)
    
    public struct MirrorPayload: Codable {
        public struct ClientRecord: Codable {
            public let id: String
            public let name: String
            public let colorHex: String
        }
        
        public struct ProjectRecord: Codable {
            public let id: String
            public let folderName: String
            public let folderPath: String
            public let driveName: String?
            public let displayName: String
            public let clientName: String?
            public let statusRaw: String
            public let tags: [String]
            public let notes: String
            public let isFavorite: Bool
            public let projectType: String
            public let dateModified: Date?
        }
        
        public let exportDate: Date
        public let version: Int
        public let clients: [ClientRecord]
        public let projects: [ProjectRecord]
    }
    
    /// Exports lightweight JSON snapshot of all user-assigned metadata (clients, tags, notes, statuses).
    @MainActor
    public static func exportMetadataMirror(modelContext: ModelContext) {
        let clientsDesc = FetchDescriptor<Client>()
        let allClients = (try? modelContext.fetch(clientsDesc)) ?? []
        
        let projectsDesc = FetchDescriptor<Project>()
        let allProjects = ((try? modelContext.fetch(projectsDesc)) ?? []).filter { $0.drive != nil }
        
        // Do not overwrite an existing non-empty mirror with an empty database on first launch
        if allProjects.isEmpty && allClients.isEmpty && FileManager.default.fileExists(atPath: metadataMirrorURL.path) {
            return
        }
        
        let clientRecords = allClients.map {
            MirrorPayload.ClientRecord(
                id: $0.id.uuidString,
                name: $0.name,
                colorHex: $0.colorHex
            )
        }
        
        let projectRecords = allProjects.map {
            MirrorPayload.ProjectRecord(
                id: $0.id.uuidString,
                folderName: $0.folderName,
                folderPath: $0.folderPath,
                driveName: $0.drive?.name,
                displayName: $0.displayName,
                clientName: $0.client?.name,
                statusRaw: $0.statusRaw,
                tags: $0.tags,
                notes: $0.notes,
                isFavorite: $0.isFavorite,
                projectType: $0.projectType,
                dateModified: $0.dateModified
            )
        }
        
        let payload = MirrorPayload(
            exportDate: Date(),
            version: 2,
            clients: clientRecords,
            projects: projectRecords
        )
        
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        
        if let data = try? encoder.encode(payload) {
            let dir = backupsDirectoryURL
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: metadataMirrorURL, options: [.atomic])
        }
    }
    
    /// Reconciles existing or newly scanned projects with the JSON metadata mirror,
    /// seamlessly restoring client assignments, tags, statuses, and notes even after clean rescans.
    @MainActor
    public static func reconcileMetadataFromMirror(modelContext: ModelContext) -> Int {
        guard let data = try? Data(contentsOf: metadataMirrorURL) else { return 0 }
        
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let payload = try? decoder.decode(MirrorPayload.self, from: data) else { return 0 }
        
        // 1. Recreate or match clients
        let clientsDesc = FetchDescriptor<Client>()
        let existingClients = (try? modelContext.fetch(clientsDesc)) ?? []
        var clientByName: [String: Client] = [:]
        for c in existingClients {
            clientByName[c.name.lowercased()] = c
        }
        
        for cr in payload.clients {
            let key = cr.name.lowercased()
            if clientByName[key] == nil {
                let newClient = Client(name: cr.name, colorHex: cr.colorHex)
                modelContext.insert(newClient)
                clientByName[key] = newClient
            }
        }
        
        // 2. Fetch projects and index them
        let projectsDesc = FetchDescriptor<Project>()
        let existingProjects = ((try? modelContext.fetch(projectsDesc)) ?? []).filter { $0.drive != nil }
        var projectByPath: [String: Project] = [:]
        var projectByDriveAndName: [String: Project] = [:]
        var projectByName: [String: Project] = [:]
        for p in existingProjects {
            projectByPath[p.folderPath] = p
            if let dName = p.drive?.name.lowercased() {
                projectByDriveAndName["\(dName)::\(p.folderName.lowercased())"] = p
            }
            projectByName[p.folderName.lowercased()] = p
        }
        
        var restoredCount = 0
        
        // 3. Reconcile metadata
        for pr in payload.projects {
            let driveAndNameKey = pr.driveName.map { "\($0.lowercased())::\(pr.folderName.lowercased())" }
            let target = projectByPath[pr.folderPath]
                ?? (driveAndNameKey.flatMap { projectByDriveAndName[$0] })
                ?? projectByName[pr.folderName.lowercased()]
            guard let project = target else { continue }
            
            var modified = false
            
            // Restore client assignment
            if project.client == nil, let cName = pr.clientName, let client = clientByName[cName.lowercased()] {
                project.client = client
                modified = true
            }
            
            // Restore custom status
            if project.statusRaw == ProjectStatus.new.rawValue, pr.statusRaw != ProjectStatus.new.rawValue {
                project.statusRaw = pr.statusRaw
                modified = true
            }
            
            // Restore tags
            if project.tags.isEmpty && !pr.tags.isEmpty {
                project.tags = pr.tags
                modified = true
            }
            
            // Restore notes
            if project.notes.isEmpty && !pr.notes.isEmpty {
                project.notes = pr.notes
                modified = true
            }
            
            // Restore favorite
            if !project.isFavorite && pr.isFavorite {
                project.isFavorite = true
                modified = true
            }
            
            if modified {
                restoredCount += 1
            }
        }
        
        if restoredCount > 0 {
            try? modelContext.save()
        }
        
        return restoredCount
    }
    
    // MARK: - Private Helpers
    
    private static func performCopy(from storeURL: URL, toFolder: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: toFolder, withIntermediateDirectories: true)
        
        for suffix in ["", "-wal", "-shm"] {
            let src = URL(fileURLWithPath: storeURL.path + suffix)
            if fm.fileExists(atPath: src.path) {
                let dst = toFolder.appendingPathComponent("HDD_Catalogue.store\(suffix)")
                try? fm.copyItem(at: src, to: dst)
            }
        }
        
        // Copy external support thumbnails if present
        let supportSrc = appSupportURL.appendingPathComponent(".HDD_Catalogue_SUPPORT", isDirectory: true)
        if fm.fileExists(atPath: supportSrc.path) {
            let supportDst = toFolder.appendingPathComponent(".HDD_Catalogue_SUPPORT", isDirectory: true)
            try? fm.copyItem(at: supportSrc, to: supportDst)
        }
    }
    
    private static func pruneOldBackups(keeping: Int) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: backupsDirectoryURL, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles]) else {
            return
        }
        
        // Only prune automated launch backups
        let launchBackups = items.filter { $0.lastPathComponent.starts(with: "launch_") }
        let sorted = launchBackups.sorted {
            let d1 = (try? $0.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date.distantPast
            let d2 = (try? $1.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date.distantPast
            return d1 > d2
        }
        
        if sorted.count > keeping {
            for old in sorted.dropFirst(keeping) {
                try? fm.removeItem(at: old)
            }
        }
    }
}
