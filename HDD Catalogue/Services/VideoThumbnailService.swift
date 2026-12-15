import Foundation
import AVFoundation
import AppKit
import SwiftData

/// Extracts video frame thumbnails from project folders using AVFoundation.
enum VideoThumbnailService {
    
    /// Video file extensions eligible for thumbnail extraction.
    static let videoExtensions: Set<String> = ["mp4", "mov", "mxf", "m4v"]
    
    /// Thread-safe Sendable item for background thumbnail extraction
    public struct ThumbnailTaskItem: Sendable {
        public let projectId: UUID
        public let folderPath: String
        public let candidateURL: URL?
        
        public init(projectId: UUID, folderPath: String, candidateURL: URL?) {
            self.projectId = projectId
            self.folderPath = folderPath
            self.candidateURL = candidateURL
        }
    }
    
    /// Background task queue to process video thumbnails asynchronously without blocking scanning or UI.
    @MainActor
    static func processThumbnailsInBackground(
        for items: [ThumbnailTaskItem],
        modelContext: ModelContext
    ) {
        guard !items.isEmpty else { return }
        
        Task.detached(priority: .utility) {
            // Process with bounded concurrency of 2 workers so disk I/O is not flooded
            let workerCount = 2
            var index = 0
            let total = items.count
            
            await withTaskGroup(of: (UUID, Data?).self) { group in
                while index < min(workerCount, total) {
                    let item = items[index]
                    index += 1
                    let projId = item.projectId
                    let candidate = item.candidateURL ?? findVideoFile(in: URL(fileURLWithPath: item.folderPath))
                    
                    group.addTask {
                        if let videoURL = candidate,
                           let data = await extractFrame(from: videoURL, maxSize: 400) {
                            return (projId, data)
                        }
                        return (projId, nil)
                    }
                }
                
                for await (projId, data) in group {
                    if let data = data {
                        await MainActor.run {
                            let descriptor = FetchDescriptor<Project>(predicate: #Predicate<Project> { $0.id == projId })
                            if let project = try? modelContext.fetch(descriptor).first {
                                if project.thumbnailType == .auto || project.thumbnailType == .videoFrame {
                                    project.thumbnailData = data
                                    project.thumbnailType = .videoFrame
                                    try? modelContext.save()
                                }
                            }
                        }
                    }
                    
                    if index < total {
                        let item = items[index]
                        index += 1
                        let projId = item.projectId
                        let candidate = item.candidateURL ?? findVideoFile(in: URL(fileURLWithPath: item.folderPath))
                        
                        group.addTask {
                            if let videoURL = candidate,
                               let data = await extractFrame(from: videoURL, maxSize: 400) {
                                return (projId, data)
                            }
                            return (projId, nil)
                        }
                    }
                }
            }
        }
    }
    
    /// Find the best video file for a project:
    /// 1. Export/render subfolders inside the project
    /// 2. Root-level final/exported video on the parent volume matching the project folder name
    /// 3. Non-camera video files in the project folder
    /// 4. Any video file in the project folder (up to depth 3)
    static func findVideoFile(in projectURL: URL) -> URL? {
        let fm = FileManager.default
        
        // 1. Try export/render folders for a "hero" video
        let exportFolderNames = NLEDetector.exportFolderNames
        if let contents = try? fm.contentsOfDirectory(
            at: projectURL,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) {
            for dir in contents {
                let isDir = (try? dir.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                if isDir {
                    if exportFolderNames.contains(dir.lastPathComponent.lowercased()) {
                        if let video = firstVideoInDirectory(dir) {
                            return video
                        }
                    }
                } else {
                    let ext = dir.pathExtension.lowercased()
                    let nameLower = dir.lastPathComponent.lowercased()
                    let size = (try? dir.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                    if videoExtensions.contains(ext) && size >= 5_000_000 &&
                        (nameLower.contains("final") || nameLower.contains("export") || nameLower.contains("master")) {
                        return dir
                    }
                }
            }
        }
        
        // 2. Check parent volume root for a matching exported video file (e.g. "Ivanec 2026_FINAL ZVUK.mp4")
        let parentURL = projectURL.deletingLastPathComponent()
        let folderName = projectURL.lastPathComponent
        let separators = CharacterSet.alphanumerics.inverted
        let tokens = folderName.lowercased()
            .components(separatedBy: separators)
            .filter { $0.count >= 3 && !( $0.count == 4 && Int($0) != nil ) }
        
        if !tokens.isEmpty,
           let parentContents = try? fm.contentsOfDirectory(
               at: parentURL,
               includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
               options: [.skipsHiddenFiles]
           ) {
            let matchingRootVideos = parentContents.filter { item in
                let ext = item.pathExtension.lowercased()
                guard videoExtensions.contains(ext),
                      let vals = try? item.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                      vals.isRegularFile == true,
                      let size = vals.fileSize, size >= 5_000_000 else {
                    return false
                }
                let base = item.deletingPathExtension().lastPathComponent.lowercased()
                return tokens.contains(where: { base.contains($0) })
            }
            if let bestRoot = matchingRootVideos.first {
                return bestRoot
            }
        }
        
        // 3. Fall back: find first video anywhere in project (limit depth to 3)
        return firstVideoInDirectory(projectURL, maxDepth: 3)
    }
    
    /// Extract a frame from a video at ~10% of its duration.
    static func extractFrame(from videoURL: URL, maxSize: CGFloat = 200) async -> Data? {
        let asset = AVAsset(url: videoURL)
        
        guard let duration = try? await asset.load(.duration),
              duration.seconds > 0 else {
            return nil
        }
        
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxSize * 2, height: maxSize * 2)
        
        // Grab frame at 10% of duration
        let timestamp = CMTime(
            seconds: duration.seconds * 0.1,
            preferredTimescale: duration.timescale
        )
        
        return await withTaskCancellationHandler {
            do {
                let (cgImage, _) = try await generator.image(at: timestamp)
                let nsImage = NSImage(cgImage: cgImage, size: NSSize(
                    width: cgImage.width,
                    height: cgImage.height
                ))
                return ThumbnailManager.resizeImage(nsImage, maxSize: maxSize)
            } catch {
                return nil
            }
        } onCancel: {
            generator.cancelAllCGImageGeneration()
        }
    }
    
    /// Convenience: find a video in the project and extract a thumbnail.
    static func generateThumbnail(for projectURL: URL) async -> Data? {
        guard let videoURL = findVideoFile(in: projectURL) else { return nil }
        return await extractFrame(from: videoURL, maxSize: 400)
    }
    
    // MARK: - Private
    
    /// Finds the first video file in a directory, optionally limited by depth.
    private static func firstVideoInDirectory(_ url: URL, maxDepth: Int = 1, currentDepth: Int = 0) -> URL? {
        guard currentDepth < maxDepth else { return nil }
        
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }
        
        // Check files first
        for item in contents {
            let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            if !isDir {
                let ext = item.pathExtension.lowercased()
                if videoExtensions.contains(ext) {
                    return item
                }
            }
        }
        
        // Then recurse into subdirectories
        for item in contents {
            let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            if isDir {
                if let found = firstVideoInDirectory(item, maxDepth: maxDepth, currentDepth: currentDepth + 1) {
                    return found
                }
            }
        }
        
        return nil
    }
}
