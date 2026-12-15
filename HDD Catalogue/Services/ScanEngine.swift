import Foundation
import SwiftData
#if canImport(Darwin)
import Darwin
#endif

/// Asynchronously scans drives for project folders, extracts metadata,
/// and performs fast folder structure analysis (NLE, media, cameras, exports, shoot days).
@Observable
final class ScanEngine {
    var isScanning: Bool = false
    var scanProgress: Double = 0.0
    var currentFolder: String = ""
    var scannedCount: Int = 0
    var totalCount: Int = 0
    
    /// Lowercased directory names to skip during scanning and recursive pruning.
    static let skipDirectories: Set<String> = [
        ".trash", ".spotlight-v100", ".fseventsd", ".temporaryitems",
        ".ds_store", ".trashes", ".vol", ".documentrevisions-v100",
        "system volume information", "$recycle.bin", "recycler",
        ".git", "node_modules", ".svn", "__pycache__", "cache", "caches",
        ".appledouble", ".appledb", ".appledesktop",
        "cacheclip", "render files", "adobe premiere pro video previews",
        "adobe premiere pro audio previews", "adobe after effects disk cache",
        "peak files", "media cache", "media cache files", "high quality media",
        "transcoded media", "proxymedia", "optimizedmedia", "proxies",
        ".gallery", ".galleryclip", ".davinci", "blendcache",
        "deriveddata", ".build", "pods", ".thumbnails", ".cache", "vendor", "target", "__macosx",
        "#recycle", "@eadir", "#snapshot", "lost.dir", "found.000", "system"
    ]
    
    /// Precompiled date regex for shoot-day detection.
    private static let shootDayDateRegex = try! NSRegularExpression(pattern: #"^\d{4}[-_]?\d{2}[-_]?\d{2}$"#)
    
    /// Raw camera clip filename prefixes that should not be mistaken for exported final videos.
    private static let rawCameraPrefixes: [String] = [
        "c00", "c01", "c02", "dji_", "gx0", "gh0", "mvi_", "dsc_", "dscf", "a00", "b00", "img_", "vid_", "p10"
    ]
    
    /// Scan a drive's folder structure and return project entries.
    @MainActor
    func scanDrive(_ drive: Drive, modelContext: ModelContext, maxDepth: Int = 1) async -> [Project] {
        // Serialize concurrent scan requests so multiple drives never race on ScanEngine state or SwiftData context
        while isScanning {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        isScanning = true
        var volumeURL = URL(fileURLWithPath: drive.volumePath)
        
        // If volumePath does not exist on disk, check if it's mounted under /Volumes/<drive.name> or in mountedVolumeURLs
        if !FileManager.default.fileExists(atPath: volumeURL.path) {
            let directCandidate = URL(fileURLWithPath: "/Volumes/\(drive.name)")
            if FileManager.default.fileExists(atPath: directCandidate.path) {
                volumeURL = directCandidate
                drive.volumePath = directCandidate.path
                drive.isConnected = true
            } else if let mounted = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) {
                if let matched = mounted.first(where: { $0.lastPathComponent == drive.name }) {
                    volumeURL = matched
                    drive.volumePath = matched.path
                    drive.isConnected = true
                }
            }
        }
        
        guard FileManager.default.fileExists(atPath: volumeURL.path) else {
            isScanning = false
            return []
        }
        
        drive.isConnected = true
        drive.lastConnectedDate = Date()
        
        isScanning = true
        scanProgress = 0.0
        scannedCount = 0
        currentFolder = drive.name
        
        // Discover all project directories up to maxDepth AND any loose root-level final/exported video files
        let (projectURLs, rootVideos) = await Task.detached(priority: .userInitiated) {
            let dirs = Self.discoverProjectDirectories(at: volumeURL, maxDepth: maxDepth)
            let videos = Self.discoverRootExportVideos(at: volumeURL)
            return (dirs, videos)
        }.value
        let total = projectURLs.count
        totalCount = total
        
        guard total > 0 else {
            updateDriveCapacity(drive, from: volumeURL)
            drive.lastScanned = Date()
            drive.lastConnectedDate = Date()
            try? modelContext.save()
            isScanning = false
            scanProgress = 1.0
            currentFolder = ""
            return []
        }
        
        // Fetch all existing projects in DB for fast O(1) path lookups
        let allProjectsDesc = FetchDescriptor<Project>()
        let allExistingProjects = (try? modelContext.fetch(allProjectsDesc)) ?? []
        
        // Build fast in-memory index for exact path lookups and drive-scoped folder name lookups
        var existingByPath: [String: Project] = [:]
        var existingByDriveAndName: [String: Project] = [:]
        for proj in allExistingProjects {
            existingByPath[proj.folderPath] = proj
            if proj.drive?.id == drive.id {
                existingByDriveAndName[proj.folderName.lowercased()] = proj
            }
        }
        
        // Analyze all discovered project folders concurrently using structured concurrency
        let toAnalyzeURLs = projectURLs
        var analysisResults: [(url: URL, analysis: ProjectAnalysis)] = []
        analysisResults.reserveCapacity(total)
        
        let concurrencyLimit = Self.optimalConcurrency(for: volumeURL)
        var currentIndex = 0
        var completedCount = 0
        self.scannedCount = 0
        self.scanProgress = 0.0
        
        if !toAnalyzeURLs.isEmpty {
            let toAnalyzeCount = toAnalyzeURLs.count
            await withTaskGroup(of: (URL, ProjectAnalysis).self) { group in
                // Seed initial batch of tasks
                while currentIndex < min(concurrencyLimit, toAnalyzeCount) {
                    let targetURL = toAnalyzeURLs[currentIndex]
                    currentIndex += 1
                    self.currentFolder = targetURL.lastPathComponent
                    group.addTask {
                        let analysis = await Self.analyzeProjectFast(
                            at: targetURL,
                            rootVideos: rootVideos,
                            totalProjectsOnDrive: total
                        )
                        return (targetURL, analysis)
                    }
                }
                
                // As each task completes, record result, update progress, and spawn next task
                for await (url, analysis) in group {
                    analysisResults.append((url, analysis))
                    completedCount += 1
                    
                    self.scannedCount = completedCount
                    self.scanProgress = Double(completedCount) / Double(total)
                    
                    if currentIndex < toAnalyzeCount {
                        let nextURL = toAnalyzeURLs[currentIndex]
                        currentIndex += 1
                        self.currentFolder = nextURL.lastPathComponent
                        group.addTask {
                            let analysis = await Self.analyzeProjectFast(
                                at: nextURL,
                                rootVideos: rootVideos,
                                totalProjectsOnDrive: total
                            )
                            return (nextURL, analysis)
                        }
                    }
                }
            }
        }
        
        var projects: [Project] = []
        var pendingThumbnailItems: [VideoThumbnailService.ThumbnailTaskItem] = []
        
        // Process analyzed project data into SwiftData models on @MainActor
        for (itemURL, analysis) in analysisResults {
            let folderName = itemURL.lastPathComponent
            let folderPath = itemURL.path
            
            let project: Project
            
            // 1. Check if project already exists with this exact folderPath, or relocated on the same drive
            let relocatedProject: Project? = {
                guard existingByPath[folderPath] == nil,
                      let candidate = existingByDriveAndName[folderName.lowercased()],
                      !FileManager.default.fileExists(atPath: candidate.folderPath) else {
                    return nil
                }
                return candidate
            }()
            
            if let existingProject = existingByPath[folderPath] ?? relocatedProject {
                existingProject.drive = drive
                existingProject.folderName = folderName
                existingProject.folderPath = folderPath
                existingProject.sizeBytes = analysis.size
                existingProject.fileCount = analysis.fileCount
                if let modified = analysis.dateModified {
                    existingProject.dateModified = modified
                }
                applyAnalysis(analysis, to: existingProject)
                if existingProject.projectType == "Unknown" || existingProject.projectType.isEmpty {
                    existingProject.projectType = inferProjectType(for: analysis, currentType: existingProject.projectType)
                }
                project = existingProject
            } else {
                // 2. Create new project entry scoped to this specific drive
                let inferredType = inferProjectType(for: analysis, currentType: "Unknown")
                let newProject = Project(
                    folderName: folderName,
                    folderPath: folderPath,
                    projectType: inferredType,
                    sizeBytes: analysis.size,
                    fileCount: analysis.fileCount,
                    dateModified: analysis.dateModified,
                    dateCreated: analysis.dateCreated
                )
                newProject.drive = drive
                applyAnalysis(analysis, to: newProject)
                modelContext.insert(newProject)
                project = newProject
            }
            
            // Queue for background thumbnail extraction if eligible (non-blocking!)
            let hasVideoForThumbnail = analysis.candidateVideoURL != nil || analysis.mediaSummary.videoCount > 0
            if (project.thumbnailType == .auto || (project.thumbnailType == .videoFrame && project.thumbnailData == nil)) && hasVideoForThumbnail {
                pendingThumbnailItems.append(
                    VideoThumbnailService.ThumbnailTaskItem(
                        projectId: project.id,
                        folderPath: project.folderPath,
                        candidateURL: analysis.candidateVideoURL
                    )
                )
            }
            
            projects.append(project)
        }
        
        // Remove projects belonging to this drive that are no longer present on disk
        let scannedPaths = Set(projects.map { $0.folderPath })
        let projectsToDelete = drive.projects.filter { !scannedPaths.contains($0.folderPath) }
        for dbProject in projectsToDelete {
            if dbProject.drive?.id == drive.id && !FileManager.default.fileExists(atPath: dbProject.folderPath) {
                dbProject.drive = nil
                dbProject.client = nil
                modelContext.delete(dbProject)
            }
        }
        
        // Update drive capacity from disk
        updateDriveCapacity(drive, from: volumeURL)
        
        // Update drive's last scanned and last connected timestamp
        drive.lastScanned = Date()
        drive.lastConnectedDate = Date()
        
        try? modelContext.save()
        
        // Keep JSON metadata mirror up to date
        DatabaseBackupService.exportMetadataMirror(modelContext: modelContext)
        
        // Unblock UI immediately so scanning overlay dismisses with zero delay
        isScanning = false
        scanProgress = 1.0
        currentFolder = ""
        
        // Dispatch asynchronous background video thumbnail generation without blocking scan completion
        if !pendingThumbnailItems.isEmpty {
            VideoThumbnailService.processThumbnailsInBackground(for: pendingThumbnailItems, modelContext: modelContext)
        }
        
        return projects
    }
    
    /// Fast integrity verification of a drive's catalogued projects.
    /// Checks if catalogued folders still exist on disk, removes deleted ones,
    /// checks for moved projects, and updates live drive capacity.
    @MainActor
    func quickVerifyDrive(_ drive: Drive, modelContext: ModelContext) -> (removedCount: Int, migratedCount: Int) {
        guard drive.isConnected else { return (0, 0) }
        let volumeURL = URL(fileURLWithPath: drive.volumePath)
        guard FileManager.default.fileExists(atPath: volumeURL.path) else { return (0, 0) }
        
        var removedCount = 0
        
        // Check all projects catalogued for this drive
        for project in drive.projects {
            let path = project.folderPath
            if !FileManager.default.fileExists(atPath: path) {
                project.drive = nil
                project.client = nil
                modelContext.delete(project)
                removedCount += 1
            }
        }
        
        // Update drive capacity from disk
        updateDriveCapacity(drive, from: volumeURL)
        drive.lastScanned = Date()
        drive.lastConnectedDate = Date()
        
        try? modelContext.save()
        return (removedCount, 0)
    }
    
    /// Safely moves a project folder to macOS Trash and removes it from the catalogue.
    @MainActor
    func trashProjectFolder(_ project: Project, modelContext: ModelContext) throws {
        let url = URL(fileURLWithPath: project.folderPath)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
        
        let drive = project.drive
        project.drive = nil
        project.client = nil
        modelContext.delete(project)
        
        if let drive = drive, drive.isConnected {
            let volumeURL = URL(fileURLWithPath: drive.volumePath)
            updateDriveCapacity(drive, from: volumeURL)
        }
        
        try? modelContext.save()
    }
    
    private func updateDriveCapacity(_ drive: Drive, from url: URL) {
        let values = try? url.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey
        ])
        drive.totalCapacityBytes = Int64(values?.volumeTotalCapacity ?? 0)
        drive.availableCapacityBytes = Int64(values?.volumeAvailableCapacity ?? 0)
    }
    
    // MARK: - Concurrency Optimization
    
    private static func optimalConcurrency(for volumeURL: URL) -> Int {
        let values = try? volumeURL.resourceValues(forKeys: [.volumeIsInternalKey, .volumeIsLocalKey])
        let isInternal = values?.volumeIsInternal ?? false
        let isLocal = values?.volumeIsLocal ?? true
        
        if isInternal && isLocal {
            // Fast internal NVMe / SSD: up to 8 concurrent tasks
            return min(8, max(4, ProcessInfo.processInfo.activeProcessorCount))
        } else {
            // External USB HDD / NAS SMB Share: 4 concurrent tasks to prevent head thrashing & socket saturation
            return min(4, max(2, ProcessInfo.processInfo.activeProcessorCount / 2))
        }
    }
    
    // MARK: - Private: Project Discovery
    
    /// Directories that strongly indicate the parent folder is a project folder, not a container.
    private static let projectSubfolderNames: Set<String> = [
        "footage", "audio", "exports", "renders", "raw", "graphics", "assets",
        "proxies", "music", "sound", "vfx", "stills", "capture scratch",
        "adobe premiere pro auto-save", "autosave", "project files", "edit",
        "deliverables", "output", "delivery"
    ]
    
    /// Checks if a directory appears to be a standalone project rather than a container of projects.
    private static func isProjectDirectory(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        
        // 1. Bundle packages like .fcpbundle are project entities
        if ext == "fcpbundle" {
            return true
        }
        
        let path = url.path
        guard let dir = opendir(path) else { return false }
        defer { closedir(dir) }
        
        var hasNLEFile = false
        var hasProjectSubfolder = false
        var hasMediaFiles = false
        
        while let entry = readdir(dir) {
            let name = extractName(from: entry)
            if shouldSkip(name) { continue }
            
            let dType = entry.pointee.d_type
            var isDir = (dType == DT_DIR)
            if dType == DT_UNKNOWN {
                let fullPath = (path as NSString).appendingPathComponent(name)
                var st = stat()
                if stat(fullPath, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR {
                    isDir = true
                }
            }
            
            let nameLower = name.lowercased()
            let itemExt: String
            if let dotIndex = name.lastIndex(of: ".") {
                itemExt = String(name[name.index(after: dotIndex)...]).lowercased()
            } else {
                itemExt = ""
            }
            
            if isDir {
                if itemExt == "fcpbundle" {
                    return true
                }
                if projectSubfolderNames.contains(nameLower) ||
                   NLEDetector.exportFolderNames.contains(nameLower) ||
                   detectShootDay(name: name) ||
                   detectCameraSource(name: name) != nil ||
                   detectDrone(name: name) {
                    hasProjectSubfolder = true
                }
            } else {
                if NLEDetector.nleExtensions[itemExt] != nil {
                    hasNLEFile = true
                }
                if MediaSummary.category(for: itemExt) != nil {
                    hasMediaFiles = true
                }
            }
        }
        
        return hasNLEFile || hasProjectSubfolder || hasMediaFiles
    }
    
    /// Recursively discovers project directories up to `maxDepth` levels.
    private static func discoverProjectDirectories(at url: URL, maxDepth: Int, currentDepth: Int = 1) -> [URL] {
        let subdirectories = getDirectories(at: url)
        
        var projectURLs: [URL] = []
        
        for dir in subdirectories {
            let name = dir.lastPathComponent
            if shouldSkip(name) { continue }
            
            // If it is a bundle (e.g. .fcpbundle), it's a project
            if dir.pathExtension.lowercased() == "fcpbundle" {
                projectURLs.append(dir)
                continue
            }
            
            // Check if this directory is already a project
            if isProjectDirectory(dir) {
                projectURLs.append(dir)
            } else if currentDepth < maxDepth {
                // If not a project and depth allows, explore subdirectories (e.g., Client/Year containers)
                let nested = discoverProjectDirectories(at: dir, maxDepth: maxDepth, currentDepth: currentDepth + 1)
                if nested.isEmpty {
                    // If no nested projects found, keep the directory itself
                    projectURLs.append(dir)
                } else {
                    projectURLs.append(contentsOf: nested)
                }
            } else {
                // Reached max depth: treat as project
                projectURLs.append(dir)
            }
        }
        
        return projectURLs
    }
    
    private static func getDirectories(at url: URL) -> [URL] {
        let path = url.path
        guard let dir = opendir(path) else { return [] }
        defer { closedir(dir) }
        
        var directories: [URL] = []
        while let entry = readdir(dir) {
            let name = extractName(from: entry)
            if shouldSkip(name) { continue }
            
            let dType = entry.pointee.d_type
            var isDir = (dType == DT_DIR)
            
            if dType == DT_UNKNOWN {
                let fullPath = (path as NSString).appendingPathComponent(name)
                var st = stat()
                if stat(fullPath, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR {
                    isDir = true
                }
            }
            
            if isDir {
                directories.append(url.appendingPathComponent(name))
            }
        }
        return directories.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending })
    }
    
    /// Discovers exported video files (> 5 MB) sitting directly at the root of a drive volume.
    private static func discoverRootExportVideos(at volumeURL: URL) -> [URL] {
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: volumeURL,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        
        var videos: [URL] = []
        for item in contents {
            let ext = item.pathExtension.lowercased()
            guard VideoThumbnailService.videoExtensions.contains(ext) else { continue }
            guard let vals = try? item.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  vals.isRegularFile == true,
                  let size = vals.fileSize,
                  size >= 5_000_000 else { continue }
            videos.append(item)
        }
        return videos
    }
    
    /// Matches a project folder name to a loose root-level final/export video on the same drive.
    private static func matchRootVideo(
        for folderName: String,
        rootVideos: [URL],
        totalProjectsOnDrive: Int
    ) -> URL? {
        guard !rootVideos.isEmpty else { return nil }
        
        let separators = CharacterSet.alphanumerics.inverted
        let tokens = folderName.lowercased()
            .components(separatedBy: separators)
            .filter { token in
                guard token.count >= 3 else { return false }
                // Exclude pure 4-digit year numbers (e.g. "2025", "2026") from acting as the sole match key
                if token.count == 4, Int(token) != nil { return false }
                return true
            }
        
        var matchedVideos: [URL] = []
        if !tokens.isEmpty {
            matchedVideos = rootVideos.filter { videoURL in
                let videoName = videoURL.deletingPathExtension().lastPathComponent.lowercased()
                return tokens.contains(where: { videoName.contains($0) })
            }
        }
        
        // Fallback if the drive has only a single project folder and root videos exist
        if matchedVideos.isEmpty && totalProjectsOnDrive == 1 {
            matchedVideos = rootVideos
        }
        
        guard !matchedVideos.isEmpty else { return nil }
        
        // Prefer videos with "final", "master", "export", or "zvuk" in their filename
        let heroKeywords = ["final", "master", "export", "zvuk", "render"]
        let sorted = matchedVideos.sorted { a, b in
            let aName = a.lastPathComponent.lowercased()
            let bName = b.lastPathComponent.lowercased()
            let aHero = heroKeywords.contains(where: { aName.contains($0) })
            let bHero = heroKeywords.contains(where: { bName.contains($0) })
            if aHero != bHero { return aHero }
            let aSize = (try? a.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            let bSize = (try? b.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            return aSize > bSize
        }
        
        return sorted.first
    }
    
    static func shouldSkip(_ name: String) -> Bool {
        if name.hasPrefix(".") { return true }
        if name.hasPrefix("#") { return true }
        if name.hasPrefix("@") { return true }
        if name.hasPrefix("$") { return true }
        let lower = name.lowercased()
        if skipDirectories.contains(lower) { return true }
        if isCacheDirectory(lower) { return true }
        // Skip macOS application, installer, and disk image bundles
        if lower.hasSuffix(".app") ||
           lower.hasSuffix(".pkg") ||
           lower.hasSuffix(".bundle") ||
           lower.hasSuffix(".framework") ||
           lower.hasSuffix(".plugin") ||
           lower.hasSuffix(".component") ||
           lower.hasSuffix(".dmg") ||
           lower.hasSuffix(".sparsebundle") {
            return true
        }
        return false
    }
    
    private static func isCacheDirectory(_ lowerName: String) -> Bool {
        if lowerName.hasPrefix("cache") ||
           lowerName.hasSuffix(" previews") ||
           lowerName.hasSuffix(" preview") ||
           lowerName.contains("render files") ||
           lowerName.contains("transcoded") ||
           lowerName.contains("optimized media") ||
           lowerName.contains("proxy media") ||
           lowerName.hasPrefix("blendcache") {
            return true
        }
        return false
    }
    
    /// Infers project type if not explicitly set by user.
    private func inferProjectType(for analysis: ProjectAnalysis, currentType: String) -> String {
        if currentType != "Unknown" && !currentType.isEmpty {
            return currentType
        }
        
        if !analysis.detectedNLEs.isEmpty {
            if analysis.detectedNLEs.contains("DaVinci Resolve") ||
               analysis.detectedNLEs.contains("Premiere Pro") ||
               analysis.detectedNLEs.contains("Final Cut Pro") ||
               analysis.detectedNLEs.contains("After Effects") {
                return "Video Edit"
            }
            if analysis.detectedNLEs.contains("Adobe Audition") {
                return "Audio"
            }
            if analysis.detectedNLEs.contains("Motion Graphics") {
                return "3D/Motion"
            }
        }
        
        if analysis.mediaSummary.videoCount > 0 {
            return "Video Edit"
        }
        if analysis.mediaSummary.graphicsCount > 5 && analysis.mediaSummary.videoCount == 0 {
            return "Photography"
        }
        if analysis.mediaSummary.audioCount > 0 && analysis.mediaSummary.videoCount == 0 {
            return "Audio"
        }
        
        return "Video Edit"
    }
    
    // MARK: - Fast Single-Pass Project Metadata Analysis
    
    /// High-speed single-pass analysis of a project folder extracting size, file count,
    /// NLEs, cameras, media counts, and candidate video URL in one pruned traversal.
    static func analyzeProjectFast(
        at url: URL,
        rootVideos: [URL] = [],
        totalProjectsOnDrive: Int = 0
    ) async -> ProjectAnalysis {
        await Task.detached(priority: .userInitiated) {
            Self.analyzeProjectFastSync(
                at: url,
                rootVideos: rootVideos,
                totalProjectsOnDrive: totalProjectsOnDrive
            )
        }.value
    }
    
    private static func analyzeProjectFastSync(
        at url: URL,
        rootVideos: [URL] = [],
        totalProjectsOnDrive: Int = 0
    ) -> ProjectAnalysis {
        let path = url.path
        let folderName = url.lastPathComponent
        var totalSize: Int64 = 0
        var fileCount = 0
        var dateModified: Date?
        var dateCreated: Date?
        
        var detectedNLEs: Set<String> = []
        var nleProjectFileDate: Date?
        var mediaSummary = MediaSummary()
        var hasExports = false
        var isDelivered = false
        var cameraSources: Set<String> = []
        var hasDroneFootage = false
        var shootDayFolders: Set<String> = []
        var hasSources = false
        var hasNLE = false
        
        var bestExportVideoURL: URL?
        var rootLevelVideoURL: URL?
        var firstVideoURL: URL?
        
        let matchedRootVideo = matchRootVideo(
            for: folderName,
            rootVideos: rootVideos,
            totalProjectsOnDrive: totalProjectsOnDrive
        )
        if matchedRootVideo != nil {
            hasExports = true
            isDelivered = true
        }
        
        // Fast folder stat
        var folderStat = stat()
        if stat(path, &folderStat) == 0 {
            dateModified = Date(timeIntervalSince1970: TimeInterval(folderStat.st_mtimespec.tv_sec))
            dateCreated = Date(timeIntervalSince1970: TimeInterval(folderStat.st_birthtimespec.tv_sec))
        }
        
        let exportFolders = NLEDetector.exportFolderNames
        
        let cPath = (path as NSString).fileSystemRepresentation
        var paths: [UnsafeMutablePointer<CChar>?] = [strdup(cPath), nil]
        defer { free(paths[0]) }
        
        guard let ftsp = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else {
            return ProjectAnalysis(
                size: totalSize, fileCount: fileCount, dateModified: dateModified, dateCreated: dateCreated,
                detectedNLEs: [], nleProjectFileDate: nil, mediaSummary: mediaSummary,
                hasExports: hasExports, isDelivered: isDelivered, cameraSources: [],
                hasDroneFootage: false, shootDayFolders: [], projectCompleteness: 0.0,
                candidateVideoURL: matchedRootVideo
            )
        }
        defer { fts_close(ftsp) }
        
        while let cur = fts_read(ftsp) {
            let info = Int32(cur.pointee.fts_info)
            let depth = Int(cur.pointee.fts_level)
            let name = extractName(from: cur)
            
            if info == FTS_D {
                // Directory pre-order
                if depth > 0 {
                    if shouldSkip(name) {
                        fts_set(ftsp, cur, FTS_SKIP)
                        continue
                    }
                    
                    let nameLower = name.lowercased()
                    
                    // Top-level subfolder checks (depth 1)
                    if depth == 1 {
                        if exportFolders.contains(nameLower) {
                            hasExports = true
                        }
                        if detectShootDay(name: name) {
                            shootDayFolders.insert(name)
                        }
                    }
                    
                    // Camera & drone detection up to depth 3
                    if depth <= 3 {
                        if let camera = detectCameraSource(name: name) {
                            cameraSources.insert(camera)
                            hasSources = true
                        }
                        if detectDrone(name: name) {
                            hasDroneFootage = true
                            hasSources = true
                        }
                    }
                }
            } else if info == FTS_F || info == FTS_DEFAULT {
                if name.hasPrefix(".") { continue }
                // Regular file
                let fileSize = Int64(cur.pointee.fts_statp.pointee.st_size)
                totalSize += fileSize
                fileCount += 1
                
                // Fast extension extraction
                let ext: String
                if let dotIndex = name.lastIndex(of: ".") {
                    ext = String(name[name.index(after: dotIndex)...]).lowercased()
                } else {
                    ext = ""
                }
                
                // NLE project file detection
                if let nle = NLEDetector.nleExtensions[ext] {
                    detectedNLEs.insert(nle)
                    hasNLE = true
                    
                    let fileModDate = Date(timeIntervalSince1970: TimeInterval(cur.pointee.fts_statp.pointee.st_mtimespec.tv_sec))
                    if let existing = nleProjectFileDate {
                        if fileModDate > existing {
                            nleProjectFileDate = fileModDate
                        }
                    } else {
                        nleProjectFileDate = fileModDate
                    }
                }
                
                // Media category breakdown
                if let category = MediaSummary.category(for: ext) {
                    switch category {
                    case .video:
                        mediaSummary.videoCount += 1
                        hasSources = true
                        if let rawPath = cur.pointee.fts_path {
                            let fileURL = URL(fileURLWithPath: String(cString: rawPath))
                            let nameLower = name.lowercased()
                            let isRawClip = rawCameraPrefixes.contains(where: { nameLower.hasPrefix($0) })
                            
                            if firstVideoURL == nil && fileSize >= 500_000 {
                                firstVideoURL = fileURL
                            }
                            if !isRawClip && fileSize >= 5_000_000 {
                                if nameLower.contains("final") || nameLower.contains("export") || nameLower.contains("master") || nameLower.contains("render") {
                                    hasExports = true
                                    isDelivered = true
                                    if bestExportVideoURL == nil {
                                        bestExportVideoURL = fileURL
                                    }
                                } else if depth == 1 && rootLevelVideoURL == nil {
                                    rootLevelVideoURL = fileURL
                                }
                            }
                        }
                    case .audio:
                        mediaSummary.audioCount += 1
                    case .graphics:
                        mediaSummary.graphicsCount += 1
                    case .font:
                        mediaSummary.fontCount += 1
                    case .render:
                        mediaSummary.renderCount += 1
                    }
                }
                
                // Check if inside export folder
                if let parent = cur.pointee.fts_parent {
                    let parentName = extractName(from: parent).lowercased()
                    if exportFolders.contains(parentName) {
                        hasExports = true
                        isDelivered = true
                        mediaSummary.renderCount += 1
                        if bestExportVideoURL == nil && MediaSummary.videoExtensions.contains(ext), let rawPath = cur.pointee.fts_path {
                            bestExportVideoURL = URL(fileURLWithPath: String(cString: rawPath))
                        }
                    }
                }
                
                // RAW formats detection
                if ext == "r3d" || ext == "braw" || ext == "ari" {
                    hasSources = true
                }
            }
            
            // Safety threshold
            if fileCount >= 100_000 {
                break
            }
        }
        
        if mediaSummary.videoCount > 0 || matchedRootVideo != nil {
            hasSources = true
        }
        
        // Completeness scoring: sources (0.33) + NLE (0.33) + exports (0.34)
        var completeness: Double = 0.0
        if hasSources { completeness += 0.33 }
        if hasNLE { completeness += 0.33 }
        if hasExports { completeness += 0.34 }
        
        let candidateVideo = bestExportVideoURL ?? matchedRootVideo ?? rootLevelVideoURL ?? firstVideoURL
        
        return ProjectAnalysis(
            size: totalSize,
            fileCount: fileCount,
            dateModified: dateModified,
            dateCreated: dateCreated,
            detectedNLEs: Array(detectedNLEs).sorted(),
            nleProjectFileDate: nleProjectFileDate,
            mediaSummary: mediaSummary,
            hasExports: hasExports,
            isDelivered: isDelivered,
            cameraSources: Array(cameraSources).sorted(),
            hasDroneFootage: hasDroneFootage,
            shootDayFolders: Array(shootDayFolders).sorted(),
            projectCompleteness: completeness,
            candidateVideoURL: candidateVideo
        )
    }
    
    private func applyAnalysis(_ analysis: ProjectAnalysis, to project: Project) {
        project.detectedNLEs = analysis.detectedNLEs
        project.nleProjectFileDate = analysis.nleProjectFileDate
        project.mediaSummary = analysis.mediaSummary
        project.hasExports = analysis.hasExports
        project.isDelivered = analysis.isDelivered
        project.cameraSources = analysis.cameraSources
        project.hasDroneFootage = analysis.hasDroneFootage
        project.shootDayCount = analysis.shootDayFolders.count
        project.shootDayFolders = analysis.shootDayFolders
        project.projectCompleteness = analysis.projectCompleteness
    }
    
    // MARK: - POSIX Helper
    
    private static func extractName(from entry: UnsafeMutablePointer<FTSENT>) -> String {
        withUnsafePointer(to: &entry.pointee.fts_name) { ptr in
            String(cString: UnsafeRawPointer(ptr).assumingMemoryBound(to: CChar.self))
        }
    }
    
    private static func extractName(from entry: UnsafeMutablePointer<dirent>) -> String {
        withUnsafePointer(to: &entry.pointee.d_name) { ptr in
            String(cString: UnsafeRawPointer(ptr).assumingMemoryBound(to: CChar.self))
        }
    }
    
    // MARK: - Fast Tokenized Detection Helpers
    
    private static func detectCameraSource(name: String) -> String? {
        let upper = name.uppercased()
        let nameTokens = upper.components(separatedBy: NLEDetector.tokenSeparators).filter { !$0.isEmpty }
        guard !nameTokens.isEmpty else { return nil }
        let tokenSet = Set(nameTokens)
        
        for (patternName, patternTokens) in NLEDetector.tokenizedCameraPatterns {
            if patternTokens.count == 1 {
                if tokenSet.contains(patternTokens[0]) {
                    return patternName
                }
            } else if patternTokens.count <= nameTokens.count {
                for i in 0...(nameTokens.count - patternTokens.count) {
                    if Array(nameTokens[i..<(i + patternTokens.count)]) == patternTokens {
                        return patternName
                    }
                }
            }
        }
        return nil
    }
    
    private static func detectDrone(name: String) -> Bool {
        let upper = name.uppercased()
        let nameTokens = upper.components(separatedBy: NLEDetector.tokenSeparators).filter { !$0.isEmpty }
        guard !nameTokens.isEmpty else { return false }
        let tokenSet = Set(nameTokens)
        
        for patternTokens in NLEDetector.tokenizedDronePatterns {
            if patternTokens.count == 1 {
                if tokenSet.contains(patternTokens[0]) {
                    return true
                }
            } else if patternTokens.count <= nameTokens.count {
                for i in 0...(nameTokens.count - patternTokens.count) {
                    if Array(nameTokens[i..<(i + patternTokens.count)]) == patternTokens {
                        return true
                    }
                }
            }
        }
        return false
    }
    
    private static func detectShootDay(name: String) -> Bool {
        let lower = name.lowercased()
        for pattern in NLEDetector.shootDayPatterns {
            if lower.hasPrefix(pattern) {
                return true
            }
        }
        let range = NSRange(lower.startIndex..., in: lower)
        return shootDayDateRegex.firstMatch(in: lower, range: range) != nil
    }
}

// MARK: - Supporting Types

struct ProjectAnalysis: Sendable {
    let size: Int64
    let fileCount: Int
    let dateModified: Date?
    let dateCreated: Date?
    let detectedNLEs: [String]
    let nleProjectFileDate: Date?
    let mediaSummary: MediaSummary
    let hasExports: Bool
    let isDelivered: Bool
    let cameraSources: [String]
    let hasDroneFootage: Bool
    let shootDayFolders: [String]
    let projectCompleteness: Double
    let candidateVideoURL: URL?
}
