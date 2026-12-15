import Foundation
import SwiftUI
import SwiftData

enum ThumbnailType: String, Codable {
    case icon = "icon"           // SF Symbol name
    case emoji = "emoji"         // Emoji character
    case image = "image"         // User-provided image data
    case auto = "auto"           // Auto-assigned based on project type
    case videoFrame = "videoFrame" // Auto-extracted video frame
}

@Model
final class Project {
    @Attribute(.unique) var id: UUID
    var folderName: String
    var displayName: String
    var folderPath: String
    var projectType: String  // "Web Design", "Video Edit", "Photography", "3D/Motion", "Development", etc.
    var sizeBytes: Int64
    var fileCount: Int
    var dateModified: Date?
    var dateCreated: Date?
    var isEdited: Bool
    var isFavorite: Bool
    
    // Thumbnail
    var thumbnailTypeRaw: String  // ThumbnailType raw value
    @Attribute(.externalStorage) var thumbnailData: Data?
    var thumbnailEmoji: String?
    var thumbnailIconName: String?
    
    // NLE Detection
    var detectedNLEs: [String]       // e.g. ["Premiere Pro", "After Effects"]
    var nleProjectFileDate: Date?    // Date from NLE project file (more accurate)
    
    // Media Summary (JSON-encoded MediaSummary)
    var mediaSummaryJSON: String?
    
    // Render / Export Detection
    var hasExports: Bool
    var isDelivered: Bool
    
    // Camera Source Detection
    var cameraSources: [String]      // e.g. ["ZV-E1", "Mavic 4 Pro"]
    var hasDroneFootage: Bool
    
    // Shoot-Day Grouping
    var shootDayCount: Int
    var shootDayFolders: [String]    // e.g. ["Day 1", "Day 2"]
    
    // Project Structure & Completeness
    var projectCompleteness: Double  // 0.0–1.0
    
    // Tags & Notes
    var tags: [String]               // e.g. ["#urgent", "#archived"]
    var notes: String                // User's free-text note
    
    // Project Status Workflow
    var statusRaw: String            // ProjectStatus raw value
    
    // Relationships
    var drive: Drive?
    var client: Client?
    
    init(
        folderName: String,
        folderPath: String,
        displayName: String? = nil,
        projectType: String = "Unknown",
        sizeBytes: Int64 = 0,
        fileCount: Int = 0,
        dateModified: Date? = nil,
        dateCreated: Date? = nil
    ) {
        self.id = UUID()
        self.folderName = folderName
        self.displayName = displayName ?? folderName
        self.folderPath = folderPath
        self.projectType = projectType
        self.sizeBytes = sizeBytes
        self.fileCount = fileCount
        self.dateModified = dateModified
        self.dateCreated = dateCreated
        self.isEdited = false
        self.isFavorite = false
        self.thumbnailTypeRaw = ThumbnailType.auto.rawValue
        
        // Detection defaults
        self.detectedNLEs = []
        self.hasExports = false
        self.isDelivered = false
        self.cameraSources = []
        self.hasDroneFootage = false
        self.shootDayCount = 0
        self.shootDayFolders = []
        self.projectCompleteness = 0.0
        
        // Metadata defaults
        self.tags = []
        self.notes = ""
        self.statusRaw = ProjectStatus.new.rawValue
    }
    
    var thumbnailType: ThumbnailType {
        get { ThumbnailType(rawValue: thumbnailTypeRaw) ?? .auto }
        set { thumbnailTypeRaw = newValue.rawValue }
    }
    
    var projectStatus: ProjectStatus {
        get { ProjectStatus(rawValue: statusRaw) ?? .new }
        set { statusRaw = newValue.rawValue }
    }
    
    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }
    
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()
    
    var formattedDate: String {
        guard let date = projectDate else { return "Unknown" }
        return Self.dateFormatter.string(from: date)
    }
    
    /// Best date for this project — prefers NLE project file date over folder date.
    var projectDate: Date? {
        nleProjectFileDate ?? dateModified
    }
    
    /// Decoded media summary from JSON.
    var mediaSummary: MediaSummary? {
        get {
            guard let json = mediaSummaryJSON,
                  let data = json.data(using: .utf8) else { return nil }
            return try? JSONDecoder().decode(MediaSummary.self, from: data)
        }
        set {
            guard let value = newValue,
                  let data = try? JSONEncoder().encode(value) else {
                mediaSummaryJSON = nil
                return
            }
            mediaSummaryJSON = String(data: data, encoding: .utf8)
        }
    }
    
    /// The dominant media type in this project.
    var dominantMediaType: String {
        mediaSummary?.dominantType ?? "Unknown"
    }
    
    /// SF Symbol names for each detected NLE.
    var nleIcons: [(name: String, symbol: String, abbreviation: String)] {
        detectedNLEs.map { nle in
            (nle, NLEDetector.sfSymbol(for: nle), NLEDetector.abbreviation(for: nle))
        }
    }
    
    /// Returns the appropriate SF Symbol or emoji for the project type.
    var autoThumbnailEmoji: String {
        if !detectedNLEs.isEmpty {
            if detectedNLEs.contains("DaVinci Resolve") { return "🎨" }
            if detectedNLEs.contains("After Effects") { return "✨" }
            return "🎬"
        }
        
        switch projectType.lowercased() {
        case let t where t.contains("web"):
            return "🌐"
        case let t where t.contains("video") || t.contains("motion"):
            return "🎬"
        case let t where t.contains("photo"):
            return "📸"
        case let t where t.contains("3d") || t.contains("render"):
            return "🎨"
        case let t where t.contains("dev") || t.contains("code") || t.contains("software"):
            return "💻"
        case let t where t.contains("music") || t.contains("audio"):
            return "🎵"
        case let t where t.contains("brand") || t.contains("logo") || t.contains("identity"):
            return "✏️"
        case let t where t.contains("document") || t.contains("writing"):
            return "📝"
        default:
            return "📁"
        }
    }
    
    /// The display thumbnail — resolves the actual thumbnail to show based on type.
    var resolvedThumbnailEmoji: String {
        switch thumbnailType {
        case .emoji:
            return thumbnailEmoji ?? autoThumbnailEmoji
        case .icon:
            return thumbnailIconName != nil ? "" : autoThumbnailEmoji  // icons handled separately via SF Symbol
        case .image, .videoFrame:
            return ""  // these types use thumbnailData, not emoji
        case .auto:
            return autoThumbnailEmoji
        }
    }
}

// MARK: - Project Status

enum ProjectStatus: String, Codable, CaseIterable, Identifiable {
    case new = "New"
    case inProgress = "In Progress"
    case review = "Review"
    case delivered = "Delivered"
    case archived = "Archived"
    
    var id: String { rawValue }
    
    var color: Color {
        switch self {
        case .new: return .blue
        case .inProgress: return .orange
        case .review: return .purple
        case .delivered: return .green
        case .archived: return .gray
        }
    }
    
    var icon: String {
        switch self {
        case .new: return "circle"
        case .inProgress: return "circle.lefthalf.filled"
        case .review: return "eye.circle"
        case .delivered: return "checkmark.circle.fill"
        case .archived: return "archivebox"
        }
    }
}
