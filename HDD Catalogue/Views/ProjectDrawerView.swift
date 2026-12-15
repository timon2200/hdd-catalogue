import SwiftUI
import SwiftData

/// Modern, unified side drawer combining project inspector details and inline editing.
struct ProjectDrawerView: View {
    @Bindable var project: Project
    @Binding var isPresented: Project?
    
    @Environment(\.modelContext) private var modelContext
    @Environment(UndoManagerService.self) private var undoService
    
    @Query(sort: \Client.name) private var clients: [Client]
    @Query private var allProjects: [Project]
    
    @State private var copiedPath = false
    @State private var showTrashConfirmAlert = false
    @State private var showRemoveFromCatalogueAlert = false
    
    private let projectTypes = [
        "Web Design", "Video Edit", "Photography", "3D/Motion",
        "Development", "Branding", "Music/Audio", "Documentation", "Other"
    ]
    
    var body: some View {
        VStack(spacing: 0) {
            // MARK: - Header
            drawerHeader
            
            Divider().opacity(0.4)
            
            // MARK: - Scrollable Content
            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 14) {
                    // Properties Card (Status, Inline Client, Type)
                    propertiesCard
                    
                    // Tags & Notes Card
                    tagsAndNotesCard
                    
                    // Metrics Card (2x2 Grid)
                    quickStatsCard
                    
                    // NLE & Media Card
                    if !project.detectedNLEs.isEmpty || (project.mediaSummary != nil && !(project.mediaSummary?.isEmpty ?? true)) {
                        mediaAndNLECard
                    }
                    
                    // Production & Checklist Card
                    if !project.cameraSources.isEmpty || project.shootDayCount > 0 || project.hasExports {
                        productionCard
                    }
                    
                    // Location & Actions Card
                    locationAndActionsCard
                }
                .padding(14)
            }
        }
        .frame(width: 350)
        .background(.ultraThinMaterial)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(width: 1)
        }
        .alert("Move to Trash", isPresented: $showTrashConfirmAlert) {
            Button("Cancel", role: .cancel) { }
            Button("Move to Trash", role: .destructive) {
                trashProject()
            }
        } message: {
            Text("Are you sure you want to move the folder \"\(project.displayName)\" to macOS Trash?")
        }
        .alert("Remove from Catalogue", isPresented: $showRemoveFromCatalogueAlert) {
            Button("Cancel", role: .cancel) { }
            Button("Remove", role: .destructive) {
                removeProjectFromCatalogue()
            }
        } message: {
            Text("Remove \"\(project.displayName)\" from the catalogue? Files on disk will not be deleted.")
        }
    }
    
    // MARK: - Header
    
    private var drawerHeader: some View {
        VStack(spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                // Thumbnail
                projectThumbnail
                
                // Title and folder info
                VStack(alignment: .leading, spacing: 3) {
                    TextField("Project Name", text: Binding(
                        get: { project.displayName },
                        set: { newValue in
                            project.displayName = newValue
                            project.isEdited = true
                        }
                    ))
                    .font(.system(size: 15, weight: .bold))
                    .textFieldStyle(.plain)
                    .lineLimit(1)
                    
                    HStack(spacing: 6) {
                        Image(systemName: "folder")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                        Text(project.folderName)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    
                    if let drive = project.drive {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(drive.isConnected ? Color.green : Color.gray)
                                .frame(width: 6, height: 6)
                            Text(drive.name)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                
                Spacer(minLength: 4)
                
                // Close button
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        isPresented = nil
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6), in: Circle())
                        .overlay(Circle().stroke(Color.white.opacity(0.1), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
    }
    
    private var projectThumbnail: some View {
        Group {
            if let data = project.thumbnailData, let img = NSImage(data: data) {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color.secondary.opacity(0.12)
                    Image(systemName: "folder.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 48, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
    }
    
    private var completenessColor: Color {
        switch project.projectCompleteness {
        case 0.9...1.0: return .green
        case 0.5..<0.9: return .yellow
        default:        return .orange
        }
    }
    
    // MARK: - Properties Card
    
    private var propertiesCard: some View {
        cardContainer(title: "Properties", icon: "slider.horizontal.3") {
            VStack(spacing: 10) {
                // Status Row
                HStack {
                    fieldLabel("Status", icon: "circle.dotted")
                    Spacer()
                    Menu {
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
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: project.projectStatus.icon)
                                .font(.caption2)
                                .foregroundStyle(project.projectStatus.color)
                            Text(project.projectStatus.rawValue)
                                .font(.system(size: 11, weight: .medium))
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 8))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(project.projectStatus.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .fixedSize()
                }
                
                Divider().opacity(0.3)
                
                // Client Row (Direct inline editable)
                VStack(alignment: .leading, spacing: 6) {
                    fieldLabel("Client", icon: "person")
                    InlineClientEditor(project: project)
                }
                
                Divider().opacity(0.3)
                
                // Type Row
                HStack {
                    fieldLabel("Type", icon: "doc.text")
                    Spacer()
                    Menu {
                        ForEach(projectTypes, id: \.self) { type in
                            Button {
                                project.projectType = type
                                project.isEdited = true
                                try? modelContext.save()
                            } label: {
                                HStack {
                                    Text(type)
                                    if project.projectType == type {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(project.projectType)
                                .font(.system(size: 11, weight: .medium))
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 8))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .fixedSize()
                }
            }
        }
    }
    
    // MARK: - Tags & Notes Card
    
    private var tagsAndNotesCard: some View {
        cardContainer(title: "Tags & Notes", icon: "tag") {
            VStack(alignment: .leading, spacing: 10) {
                // Tags
                VStack(alignment: .leading, spacing: 6) {
                    TagInputView(
                        tags: Binding(
                            get: { project.tags },
                            set: {
                                project.tags = $0
                                try? modelContext.save()
                            }
                        ),
                        allTags: allExistingTags
                    )
                }
                
                Divider().opacity(0.3)
                
                // Notes
                VStack(alignment: .leading, spacing: 6) {
                    fieldLabel("Notes", icon: "note.text")
                    
                    TextEditor(text: Binding(
                        get: { project.notes },
                        set: {
                            project.notes = $0
                        }
                    ))
                    .font(.system(size: 12))
                    .frame(minHeight: 55, maxHeight: 90)
                    .padding(6)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.5))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(Color.white.opacity(0.06), lineWidth: 1)
                            )
                    )
                    .overlay(alignment: .topLeading) {
                        if project.notes.isEmpty {
                            Text("Add notes…")
                                .font(.system(size: 12))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 10)
                                .allowsHitTesting(false)
                        }
                    }
                }
            }
        }
    }
    
    // MARK: - Quick Stats Card (2x2 Grid)
    
    private var quickStatsCard: some View {
        cardContainer(title: "Metrics", icon: "chart.xyaxis.line") {
            LazyVGrid(columns: [
                GridItem(.flexible(), spacing: 8),
                GridItem(.flexible(), spacing: 8)
            ], spacing: 8) {
                miniStatTile(value: project.formattedSize, label: "Total Size", icon: "internaldrive.fill", color: .blue)
                miniStatTile(value: "\(project.fileCount)", label: "Files", icon: "doc.fill", color: .purple)
                miniStatTile(value: project.formattedDate, label: "Modified", icon: "calendar", color: .orange)
                miniStatTile(
                    value: project.isDelivered ? "Delivered" : (project.hasExports ? "In Progress" : "No Exports"),
                    label: "Status",
                    icon: "checkmark.seal.fill",
                    color: project.isDelivered ? .green : (project.hasExports ? .yellow : .gray)
                )
            }
        }
    }
    
    private func miniStatTile(value: String, label: String, icon: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(color)
                .frame(width: 22, height: 22)
                .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.system(size: 11, weight: .bold))
                    .lineLimit(1)
                Text(label)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.white.opacity(0.04), lineWidth: 1)
        )
    }
    
    // MARK: - Media & NLE Card
    
    private var mediaAndNLECard: some View {
        cardContainer(title: "Media & Editing", icon: "play.rectangle.fill") {
            VStack(alignment: .leading, spacing: 10) {
                // NLE Apps
                if !project.detectedNLEs.isEmpty {
                    ForEach(project.nleIcons, id: \.name) { nle in
                        HStack(spacing: 8) {
                            Image(systemName: nle.symbol)
                                .font(.system(size: 12))
                                .foregroundStyle(.purple)
                                .frame(width: 16)
                            
                            VStack(alignment: .leading, spacing: 1) {
                                Text(nle.name)
                                    .font(.system(size: 11, weight: .semibold))
                                if let date = project.nleProjectFileDate {
                                    Text("Modified: \(date.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.system(size: 9))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            
                            Spacer()
                            
                            Text(nle.abbreviation)
                                .font(.system(size: 9, weight: .heavy))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(Color.purple.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                                .foregroundStyle(.purple)
                        }
                        .padding(8)
                        .background(Color(nsColor: .controlBackgroundColor).opacity(0.35), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
                
                // Media breakdown
                if let summary = project.mediaSummary, !summary.isEmpty {
                    if !project.detectedNLEs.isEmpty {
                        Divider().opacity(0.3)
                    }
                    
                    mediaBreakdownView(summary)
                }
            }
        }
    }
    
    private func mediaBreakdownView(_ summary: MediaSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // Stacked bar
            GeometryReader { geo in
                HStack(spacing: 1.5) {
                    if summary.videoCount > 0 {
                        Color.blue.frame(width: segmentWidth(summary.videoCount, of: summary.totalCount, in: geo.size.width))
                    }
                    if summary.audioCount > 0 {
                        Color.green.frame(width: segmentWidth(summary.audioCount, of: summary.totalCount, in: geo.size.width))
                    }
                    if summary.graphicsCount > 0 {
                        Color.purple.frame(width: segmentWidth(summary.graphicsCount, of: summary.totalCount, in: geo.size.width))
                    }
                    if summary.fontCount > 0 {
                        Color.orange.frame(width: segmentWidth(summary.fontCount, of: summary.totalCount, in: geo.size.width))
                    }
                    if summary.renderCount > 0 {
                        Color.cyan.frame(width: segmentWidth(summary.renderCount, of: summary.totalCount, in: geo.size.width))
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: 6)
            
            // Legend in 2 columns
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 4) {
                if summary.videoCount > 0 { mediaRow("Video", count: summary.videoCount, color: .blue) }
                if summary.audioCount > 0 { mediaRow("Audio", count: summary.audioCount, color: .green) }
                if summary.graphicsCount > 0 { mediaRow("Graphics", count: summary.graphicsCount, color: .purple) }
                if summary.fontCount > 0 { mediaRow("Fonts", count: summary.fontCount, color: .orange) }
                if summary.renderCount > 0 { mediaRow("Renders", count: summary.renderCount, color: .cyan) }
            }
        }
    }
    
    private func segmentWidth(_ count: Int, of total: Int, in width: CGFloat) -> CGFloat {
        guard total > 0 else { return 0 }
        return max(3, (CGFloat(count) / CGFloat(total)) * width)
    }
    
    private func mediaRow(_ label: String, count: Int, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
            Spacer()
            Text("\(count)").font(.system(size: 10, weight: .semibold)).foregroundStyle(.primary)
        }
    }
    
    // MARK: - Production & Checklist Card
    
    private var productionCard: some View {
        cardContainer(title: "Production & Checklist", icon: "film.stack") {
            VStack(alignment: .leading, spacing: 10) {
                // Cameras
                if !project.cameraSources.isEmpty || project.hasDroneFootage {
                    VStack(alignment: .leading, spacing: 5) {
                        fieldLabel("Cameras", icon: "camera.fill")
                        
                        FlowLayoutCompact(spacing: 5) {
                            ForEach(project.cameraSources, id: \.self) { camera in
                                HStack(spacing: 4) {
                                    Image(systemName: "camera.fill")
                                        .font(.system(size: 8))
                                    Text(camera)
                                        .font(.system(size: 10, weight: .medium))
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.indigo.opacity(0.12), in: Capsule())
                                .foregroundStyle(.indigo)
                            }
                            
                            if project.hasDroneFootage {
                                HStack(spacing: 4) {
                                    Image(systemName: "airplane")
                                        .font(.system(size: 8))
                                    Text("Drone")
                                        .font(.system(size: 10, weight: .medium))
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.cyan.opacity(0.12), in: Capsule())
                                .foregroundStyle(.cyan)
                            }
                        }
                    }
                }
                
                // Shoot Days
                if project.shootDayCount > 0 {
                    if !project.cameraSources.isEmpty {
                        Divider().opacity(0.3)
                    }
                    
                    VStack(alignment: .leading, spacing: 5) {
                        fieldLabel("Shoot Days (\(project.shootDayCount))", icon: "calendar.badge.clock")
                        
                        ForEach(project.shootDayFolders, id: \.self) { folder in
                            HStack(spacing: 6) {
                                Image(systemName: "folder.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.orange)
                                Text(folder)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                
                Divider().opacity(0.3)
                
                // Checklist
                VStack(alignment: .leading, spacing: 6) {
                    fieldLabel("Checklist", icon: "checklist")
                    
                    checkRow("Source Footage", done: project.mediaSummary?.videoCount ?? 0 > 0 || !project.cameraSources.isEmpty)
                    checkRow("NLE Project", done: !project.detectedNLEs.isEmpty)
                    checkRow("Exports / Deliverables", done: project.hasExports)
                }
            }
        }
    }
    
    private func checkRow(_ label: String, done: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 11))
                .foregroundStyle(done ? Color.green : Color.secondary.opacity(0.3))
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(done ? .primary : .secondary)
            Spacer()
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(done ? Color.green.opacity(0.04) : Color.clear, in: RoundedRectangle(cornerRadius: 4))
    }
    
    // MARK: - Location & Actions Card
    
    private var locationAndActionsCard: some View {
        cardContainer(title: "Location & Actions", icon: "folder") {
            VStack(alignment: .leading, spacing: 10) {
                // Missing folder warning banner if drive is connected but folder is gone
                if project.drive?.isConnected == true && !FileManager.default.fileExists(atPath: project.folderPath) {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.system(size: 13))
                        
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Folder deleted or moved")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.orange)
                            Text("The project folder no longer exists at this path on the drive.")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        
                        Spacer()
                        
                        Button("Remove") {
                            showRemoveFromCatalogueAlert = true
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(8)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                }
                
                // Path
                VStack(alignment: .leading, spacing: 4) {
                    Text(project.folderPath)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(3)
                        .textSelection(.enabled)
                }
                
                // Primary Action Row
                HStack(spacing: 8) {
                    if project.drive?.isConnected == true && FileManager.default.fileExists(atPath: project.folderPath) {
                        Button {
                            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: project.folderPath)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.right.circle.fill")
                                Text("Reveal in Finder")
                            }
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    }
                    
                    if project.drive?.isConnected == true && ((project.mediaSummary?.videoCount ?? 0) > 0 || project.hasExports) {
                        Button {
                            Task {
                                let projectURL = URL(fileURLWithPath: project.folderPath)
                                if let data = await VideoThumbnailService.generateThumbnail(for: projectURL) {
                                    project.thumbnailData = data
                                    project.thumbnailType = .videoFrame
                                    try? modelContext.save()
                                }
                            }
                        } label: {
                            Image(systemName: "photo.badge.arrow.forward")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .padding(6)
                                .background(Color(nsColor: .controlBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                        .help("Regenerate video thumbnail")
                    }
                }
                
                Divider().opacity(0.3)
                
                // Secondary / Destructive Actions
                HStack(spacing: 8) {
                    if project.drive?.isConnected == true && FileManager.default.fileExists(atPath: project.folderPath) {
                        Button {
                            showTrashConfirmAlert = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "trash")
                                Text("Move to Trash")
                            }
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.red.opacity(0.9))
                        }
                        .buttonStyle(.plain)
                    }
                    
                    Spacer()
                    
                    Button {
                        showRemoveFromCatalogueAlert = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "xmark.circle")
                            Text("Remove from Catalogue")
                        }
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
    
    private func trashProject() {
        let drive = project.drive
        let url = URL(fileURLWithPath: project.folderPath)
        if FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
        
        let snapshot = UndoManagerService.DeletedProjectSnapshot(
            project: project,
            driveId: project.drive?.id,
            clientId: project.client?.id
        )
        undoService.registerProjectDeletion(snapshot: snapshot, context: modelContext)
        
        modelContext.delete(project)
        
        if let drive = drive, drive.isConnected {
            let volumeURL = URL(fileURLWithPath: drive.volumePath)
            let values = try? volumeURL.resourceValues(forKeys: [
                .volumeTotalCapacityKey,
                .volumeAvailableCapacityKey
            ])
            drive.totalCapacityBytes = Int64(values?.volumeTotalCapacity ?? 0)
            drive.availableCapacityBytes = Int64(values?.volumeAvailableCapacity ?? 0)
        }
        
        try? modelContext.save()
        isPresented = nil
    }
    
    private func removeProjectFromCatalogue() {
        let snapshot = UndoManagerService.DeletedProjectSnapshot(
            project: project,
            driveId: project.drive?.id,
            clientId: project.client?.id
        )
        undoService.registerProjectDeletion(snapshot: snapshot, context: modelContext)
        
        modelContext.delete(project)
        try? modelContext.save()
        isPresented = nil
    }
    
    // MARK: - Card Container Helper
    
    private func cardContainer<Content: View>(
        title: String,
        icon: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // Card Title Header
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(title.uppercased())
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .tracking(0.5)
                Spacer()
            }
            .padding(.horizontal, 2)
            
            // Card Body
            VStack(alignment: .leading, spacing: 8) {
                content()
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.4))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.white.opacity(0.06), lineWidth: 1)
            )
        }
    }
    
    private func fieldLabel(_ title: String, icon: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }
    
    private var allExistingTags: [String] {
        Array(Set(allProjects.flatMap(\.tags))).sorted()
    }
}

// MARK: - Compact Flow Layout

struct FlowLayoutCompact: Layout {
    var spacing: CGFloat = 6
    
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth && x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        
        return CGSize(width: maxWidth, height: y + rowHeight)
    }
    
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX && x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - Inline Client Editor

struct InlineClientEditor: View {
    @Bindable var project: Project
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Client.name) private var clients: [Client]
    @State private var showNewClientPopover = false
    @State private var newClientName = ""
    
    var body: some View {
        HStack {
            Menu {
                Button {
                    project.client = nil
                    try? modelContext.save()
                } label: {
                    HStack {
                        Text("Uncategorized")
                        if project.client == nil {
                            Image(systemName: "checkmark")
                        }
                    }
                }
                
                if !clients.isEmpty {
                    Divider()
                    ForEach(clients, id: \.id) { client in
                        Button {
                            project.client = client
                            try? modelContext.save()
                        } label: {
                            HStack {
                                Circle().fill(client.color).frame(width: 8, height: 8)
                                Text(client.name)
                                if project.client?.id == client.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
                
                Divider()
                Button {
                    newClientName = ""
                    showNewClientPopover = true
                } label: {
                    Label("New Client…", systemImage: "plus")
                }
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(project.client?.color ?? .gray)
                        .frame(width: 8, height: 8)
                    Text(project.client?.name ?? "Uncategorized")
                        .font(.system(size: 11, weight: .medium))
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            
            Spacer()
        }
        .popover(isPresented: $showNewClientPopover) {
            VStack(alignment: .leading, spacing: 10) {
                Text("New Client").font(.headline)
                TextField("Client name", text: $newClientName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
                HStack {
                    Button("Cancel") { showNewClientPopover = false }
                    Spacer()
                    Button("Add") {
                        let trimmed = newClientName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        let newClient = Client(name: trimmed)
                        modelContext.insert(newClient)
                        project.client = newClient
                        try? modelContext.save()
                        showNewClientPopover = false
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(newClientName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(12)
        }
    }
}
