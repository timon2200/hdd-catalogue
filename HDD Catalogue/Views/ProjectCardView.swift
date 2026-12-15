import SwiftUI
import UniformTypeIdentifiers

/// Minimalist, high-performance project card with fast hero thumbnails,
/// storage tags, camera & NLE indicators, and direct Finder integration.
struct ProjectCardView: View {
    let project: Project
    let onEdit: () -> Void
    let onChangeThumbnail: () -> Void
    let onShowDetail: () -> Void
    var onTrash: (() -> Void)? = nil
    var onDeleteFromCatalogue: (() -> Void)? = nil
    
    @State private var isHovering = false
    @State private var isDropTargeted = false
    @State private var cachedImage: NSImage?
    @Environment(\.modelContext) private var modelContext
    @Environment(UndoManagerService.self) private var undoService
    
    // Theme colors
    private let cardBackground = Color(red: 0.12, green: 0.14, blue: 0.18)
    private let cardBorder = Color(red: 0.20, green: 0.24, blue: 0.30)
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // ── Hero Thumbnail ──
            heroThumbnail
            
            // ── Content ──
            VStack(alignment: .leading, spacing: 8) {
                // Row 1: Status + Title
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: project.projectStatus.icon)
                        .font(.system(size: 10))
                        .foregroundStyle(project.projectStatus.color)
                        .padding(.top, 2)
                    
                    Text(project.displayName)
                        .font(.system(size: 13, weight: .bold))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                
                // Row 2: Client & Delivery
                HStack(spacing: 6) {
                    if let client = project.client {
                        Circle()
                            .fill(client.color)
                            .frame(width: 6, height: 6)
                        Text(client.name)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color(white: 0.75))
                            .lineLimit(1)
                    }
                    
                    Spacer()
                    
                    if project.isDelivered {
                        Text("DELIVERED")
                            .font(.system(size: 8, weight: .bold, design: .rounded))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                    } else if project.hasExports {
                        Text("EXPORTS")
                            .font(.system(size: 8, weight: .bold, design: .rounded))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                    }
                }
                
                // Row 3: Cameras & NLE Badges
                if !project.cameraSources.isEmpty || !project.nleIcons.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(project.nleIcons, id: \.name) { nle in
                            badgePill(nle.abbreviation, color: .purple)
                        }
                        
                        ForEach(project.cameraSources.prefix(3), id: \.self) { camera in
                            badgePill(camera, color: .indigo)
                        }
                        if project.cameraSources.count > 3 {
                            Text("+\(project.cameraSources.count - 3)")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                
                // Divider
                Rectangle()
                    .fill(Color.white.opacity(0.06))
                    .frame(height: 0.5)
                
                // Row 4: Drive Location & File Specs
                HStack(spacing: 8) {
                    if let drive = project.drive {
                        HStack(spacing: 3) {
                            Circle()
                                .fill(drive.isConnected ? Color.green : Color.gray)
                                .frame(width: 5, height: 5)
                            Text(drive.name)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(drive.isConnected ? .secondary : Color.gray.opacity(0.6))
                                .lineLimit(1)
                        }
                    }
                    
                    Spacer()
                    
                    Text(project.formattedSize)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                    
                    Text(project.formattedDate)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                
                // Row 5: User Tags
                if !project.tags.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(project.tags.prefix(3), id: \.self) { tag in
                            Text(tag)
                                .font(.system(size: 9, weight: .medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(TagColorHelper.color(for: tag).opacity(0.15), in: Capsule())
                                .foregroundStyle(TagColorHelper.color(for: tag))
                        }
                        if project.tags.count > 3 {
                            Text("+\(project.tags.count - 3)")
                                .font(.system(size: 8))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(12)
        }
        .background(cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(
                    isDropTargeted ? Color.blue :
                    isHovering ? cardBorder.opacity(0.9) : cardBorder.opacity(0.4),
                    lineWidth: isDropTargeted ? 2 : 1
                )
        }
        .scaleEffect(isHovering ? 1.015 : 1.0)
        .shadow(color: .black.opacity(isHovering ? 0.3 : 0.15), radius: isHovering ? 8 : 4, y: 3)
        .opacity(project.drive?.isConnected == false ? 0.65 : 1.0)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .animation(.spring(response: 0.2, dampingFraction: 0.75), value: isHovering)
        .onTapGesture {
            onShowDetail()
        }
        .contextMenu { contextMenuContent }
        .onDrop(of: [.image, .fileURL], isTargeted: $isDropTargeted) { handleImageDrop($0) }
        .task(id: project.thumbnailData) {
            if let data = project.thumbnailData {
                let image = await Task.detached {
                    NSImage(data: data)
                }.value
                cachedImage = image
            } else {
                cachedImage = nil
            }
        }
    }
    
    // MARK: - Hero Thumbnail
    
    private var heroThumbnail: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                switch project.thumbnailType {
                case .image, .videoFrame:
                    if let nsImage = cachedImage {
                        Image(nsImage: nsImage)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .clipped()
                    } else {
                        placeholderGradient
                    }
                case .emoji:
                    emojiPlaceholder(project.resolvedThumbnailEmoji)
                case .icon:
                    iconPlaceholder
                case .auto:
                    if project.mediaSummary?.videoCount ?? 0 > 0 {
                        cinemaGradient
                    } else {
                        emojiPlaceholder(project.autoThumbnailEmoji)
                    }
                }
            }
            .frame(height: 140)
            .frame(maxWidth: .infinity)
            .clipped()
            .contentShape(Rectangle())
            
            // Pinned/Favorite badge
            if project.isFavorite {
                VStack {
                    HStack {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.yellow)
                            .padding(5)
                            .background(.black.opacity(0.6), in: Circle())
                            .padding(8)
                        Spacer()
                    }
                    Spacer()
                }
            }
            
            // Offline Badge
            if project.drive?.isConnected == false {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        HStack(spacing: 3) {
                            Image(systemName: "eject.fill")
                                .font(.system(size: 8))
                            Text("Offline")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .foregroundStyle(.white.opacity(0.8))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.65), in: Capsule())
                        .padding(8)
                    }
                }
            }
        }
    }
    
    private var placeholderGradient: some View {
        LinearGradient(
            colors: [cardBackground, Color.gray.opacity(0.15)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay {
            Image(systemName: "photo")
                .font(.system(size: 24))
                .foregroundStyle(.white.opacity(0.2))
        }
    }
    
    private var cinemaGradient: some View {
        LinearGradient(
            colors: [
                (project.client?.color ?? .purple).opacity(0.35),
                cardBackground
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay {
            Image(systemName: "film")
                .font(.system(size: 28))
                .foregroundStyle(.white.opacity(0.25))
        }
    }
    
    private func emojiPlaceholder(_ emoji: String) -> some View {
        ZStack {
            LinearGradient(
                colors: [
                    (project.client?.color ?? .gray).opacity(0.12),
                    cardBackground
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Text(emoji)
                .font(.system(size: 44))
        }
    }
    
    private var iconPlaceholder: some View {
        ZStack {
            LinearGradient(
                colors: [
                    (project.client?.color ?? .blue).opacity(0.15),
                    cardBackground
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: project.thumbnailIconName ?? ThumbnailManager.defaultSFSymbol(for: project.projectType))
                .font(.system(size: 32))
                .foregroundStyle(project.client?.color ?? .blue)
        }
    }
    
    private func badgePill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 8, weight: .bold, design: .rounded))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.2), in: RoundedRectangle(cornerRadius: 4))
            .foregroundStyle(color)
    }
    

    // MARK: - Context Menu
    
    @ViewBuilder
    private var contextMenuContent: some View {
        Button("Project Details") { onShowDetail() }
        Button("Change Thumbnail") { onChangeThumbnail() }
        
        Divider()
        
        Menu("Set Status") {
            ForEach(ProjectStatus.allCases) { status in
                Button {
                    project.projectStatus = status
                    try? modelContext.save()
                } label: {
                    HStack {
                        Image(systemName: status.icon)
                        Text(status.rawValue)
                        if project.projectStatus == status {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        }
        
        Divider()
        
        if project.drive?.isConnected == true && FileManager.default.fileExists(atPath: project.folderPath) {
            Button("Show in Finder") {
                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: project.folderPath)
            }
        }
        
        Divider()
        
        Button(project.isFavorite ? "Unpin from Top" : "Pin to Top") {
            project.isFavorite.toggle()
            try? modelContext.save()
        }
        
        Divider()
        
        if project.drive?.isConnected == true && FileManager.default.fileExists(atPath: project.folderPath) {
            Button(role: .destructive) {
                onTrash?()
            } label: {
                Label("Move to Trash", systemImage: "trash")
            }
        }
        
        Button {
            onDeleteFromCatalogue?()
        } label: {
            Label("Remove from Catalogue", systemImage: "xmark.circle")
        }
    }
    
    // MARK: - Drag & Drop
    
    private func handleImageDrop(_ providers: [NSItemProvider]) -> Bool {
        let oldSnapshot = UndoManagerService.ThumbnailSnapshot(
            thumbnailTypeRaw: project.thumbnailTypeRaw,
            thumbnailData: project.thumbnailData,
            thumbnailEmoji: project.thumbnailEmoji,
            thumbnailIconName: project.thumbnailIconName
        )
        
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    if let data = data, let thumbnailData = ThumbnailManager.processDroppedImage(data) {
                        DispatchQueue.main.async {
                            project.thumbnailData = thumbnailData
                            project.thumbnailType = .image
                            registerThumbnailUndo(oldSnapshot: oldSnapshot)
                            try? modelContext.save()
                        }
                    }
                }
                return true
            }
            
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { item, _ in
                    if let data = item as? Data,
                       let url = URL(dataRepresentation: data, relativeTo: nil),
                       let thumbnailData = ThumbnailManager.processImageFile(url) {
                        DispatchQueue.main.async {
                            project.thumbnailData = thumbnailData
                            project.thumbnailType = .image
                            registerThumbnailUndo(oldSnapshot: oldSnapshot)
                            try? modelContext.save()
                        }
                    }
                }
                return true
            }
        }
        return false
    }
    
    private func registerThumbnailUndo(oldSnapshot: UndoManagerService.ThumbnailSnapshot) {
        let newSnapshot = UndoManagerService.ThumbnailSnapshot(
            thumbnailTypeRaw: project.thumbnailTypeRaw,
            thumbnailData: project.thumbnailData,
            thumbnailEmoji: project.thumbnailEmoji,
            thumbnailIconName: project.thumbnailIconName
        )
        undoService.registerThumbnailChange(
            project: project,
            oldSnapshot: oldSnapshot,
            newSnapshot: newSnapshot,
            context: modelContext
        )
    }
}
