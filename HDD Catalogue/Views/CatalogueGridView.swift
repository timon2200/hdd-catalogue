import SwiftUI
import SwiftData

/// Grid and List view of projects with prominent Drive Capacity Header, sorting, and fast filtering.
struct CatalogueGridView: View {
    let projects: [Project]
    let allProjects: [Project]
    let clients: [Client]
    let selectedDrive: Drive?
    @Binding var searchText: String
    @Binding var selectedClient: Client?
    
    // Filter bindings
    @Binding var showFilters: Bool
    @Binding var filterType: String
    @Binding var filterNLE: String
    @Binding var filterStatus: String
    @Binding var filterTags: Set<String>
    @Binding var selectedProject: Project?
    var scanEngine: ScanEngine? = nil
    let onRescanDrive: ((Drive) -> Void)?
    var onBackToDrives: (() -> Void)? = nil
    
    @State private var showThumbnailPicker: Project?
    @State private var projectToDelete: Project?
    @State private var projectToTrash: Project?
    @State private var viewMode: ViewMode = .grid
    @State private var sortBy: SortOption = .date
    @State private var sortAscending: Bool = false
    
    enum ViewMode: String, CaseIterable {
        case grid = "Grid"
        case list = "List"
    }
    
    enum SortOption: String, CaseIterable {
        case date = "Date"
        case size = "Size"
        case name = "Name"
        case client = "Client"
        case status = "Status"
        
        var icon: String {
            switch self {
            case .date: return "calendar"
            case .size: return "externaldrive"
            case .name: return "textformat.abc"
            case .client: return "person.2"
            case .status: return "circle.lefthalf.filled"
            }
        }
    }
    
    private let gridColumns = [
        GridItem(.adaptive(minimum: 280, maximum: 380), spacing: 16)
    ]
    
    /// Projects sorted by user's chosen criteria, with favorites pinned to top.
    private var sortedProjects: [Project] {
        projects.sorted { p1, p2 in
            if p1.isFavorite != p2.isFavorite {
                return p1.isFavorite && !p2.isFavorite
            }
            switch sortBy {
            case .date:
                let d0 = p1.projectDate ?? .distantPast
                let d1 = p2.projectDate ?? .distantPast
                return sortAscending ? d0 < d1 : d0 > d1
            case .size:
                return sortAscending ? p1.sizeBytes < p2.sizeBytes : p1.sizeBytes > p2.sizeBytes
            case .name:
                return sortAscending
                    ? p1.displayName.localizedCompare(p2.displayName) == .orderedAscending
                    : p1.displayName.localizedCompare(p2.displayName) == .orderedDescending
            case .client:
                let c0 = p1.client?.name ?? "zzz"
                let c1 = p2.client?.name ?? "zzz"
                return sortAscending ? c0 < c1 : c0 > c1
            case .status:
                let order: [ProjectStatus] = [.new, .inProgress, .review, .delivered, .archived]
                let i0 = order.firstIndex(of: p1.projectStatus) ?? 0
                let i1 = order.firstIndex(of: p2.projectStatus) ?? 0
                return sortAscending ? i0 < i1 : i0 > i1
            }
        }
    }
    
    var body: some View {
        VStack(spacing: 0) {
            // Selected Drive / Archive Header Banner
            driveHeaderBanner
            
            // Client legend bar
            if !clients.isEmpty && selectedClient == nil {
                clientLegendBar
            }
            
            // Filter bar
            if showFilters {
                filterBar
            }
            
            // Main content
            ScrollView {
                if sortedProjects.isEmpty {
                    emptyStateView
                } else {
                    switch viewMode {
                    case .grid:
                        LazyVGrid(columns: gridColumns, spacing: 16) {
                            ForEach(sortedProjects, id: \.id) { project in
                                ProjectCardView(
                                    project: project,
                                    onEdit: { selectedProject = project },
                                    onChangeThumbnail: { showThumbnailPicker = project },
                                    onShowDetail: { selectedProject = project },
                                    onTrash: { projectToTrash = project },
                                    onDeleteFromCatalogue: { projectToDelete = project }
                                )
                            }
                        }
                        .padding(20)
                        
                    case .list:
                        LazyVStack(spacing: 4) {
                            ForEach(sortedProjects, id: \.id) { project in
                                projectListRow(project)
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                    }
                }
            }
            
            // Status bar
            statusBar
        }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                HStack(spacing: 8) {
                    // Sort Menu
                    Menu {
                        ForEach(SortOption.allCases, id: \.self) { option in
                            Button {
                                if sortBy == option {
                                    sortAscending.toggle()
                                } else {
                                    sortBy = option
                                    sortAscending = option == .name
                                }
                            } label: {
                                HStack {
                                    Image(systemName: option.icon)
                                    Text(option.rawValue)
                                    if sortBy == option {
                                        Image(systemName: sortAscending ? "chevron.up" : "chevron.down")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.system(size: 11))
                            Text(sortBy.rawValue)
                                .font(.system(size: 11, weight: .medium))
                            Image(systemName: sortAscending ? "chevron.up" : "chevron.down")
                                .font(.system(size: 8, weight: .bold))
                        }
                        .foregroundStyle(.secondary)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help("Sort projects")
                    
                    // View mode toggle
                    Picker("View", selection: $viewMode) {
                        Image(systemName: "square.grid.2x2")
                            .tag(ViewMode.grid)
                        Image(systemName: "list.bullet")
                            .tag(ViewMode.list)
                    }
                    .pickerStyle(.segmented)
                    .help("Toggle grid/list view")
                }
            }
        }
        .sheet(item: $showThumbnailPicker) { project in
            ThumbnailPickerView(project: project)
        }
        .alert("Move to Trash", isPresented: .init(
            get: { projectToTrash != nil },
            set: { if !$0 { projectToTrash = nil } }
        )) {
            Button("Cancel", role: .cancel) { projectToTrash = nil }
            Button("Move to Trash", role: .destructive) {
                if let project = projectToTrash {
                    trashProject(project)
                }
            }
        } message: {
            Text("Are you sure you want to move the project folder \"\(projectToTrash?.displayName ?? "")\" on drive \"\(projectToTrash?.drive?.name ?? "")\" to macOS Trash?")
        }
        .alert("Remove from Catalogue", isPresented: .init(
            get: { projectToDelete != nil },
            set: { if !$0 { projectToDelete = nil } }
        )) {
            Button("Cancel", role: .cancel) { projectToDelete = nil }
            Button("Remove", role: .destructive) {
                if let project = projectToDelete {
                    deleteProject(project)
                }
            }
        } message: {
            Text("Are you sure you want to remove \"\(projectToDelete?.displayName ?? "")\" from the catalogue? Files on disk will NOT be deleted.")
        }
    }
    
    // MARK: - Drive Header Banner
    
    private var driveHeaderBanner: some View {
        Group {
            if let drive = selectedDrive {
                // Specific Drive Header
                HStack(alignment: .center, spacing: 14) {
                    if let onBackToDrives {
                        Button {
                            onBackToDrives()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 11, weight: .bold))
                                Text("Drives")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                        }
                        .buttonStyle(.plain)
                        .help("Back to Drives Overview")
                    }
                    
                    // Drive Icon
                    ZStack {
                        Circle()
                            .fill(drive.isConnected ? (drive.isNAS ? Color.purple.opacity(0.15) : Color.blue.opacity(0.12)) : Color.gray.opacity(0.12))
                            .frame(width: 44, height: 44)
                        Image(systemName: drive.isNAS ? "server.rack" : (drive.isConnected ? "externaldrive.fill" : "externaldrive"))
                            .font(.system(size: 20))
                            .foregroundStyle(drive.isConnected ? (drive.isNAS ? .purple : .blue) : .gray)
                    }
                    
                    // Drive Info & Capacity
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(drive.name)
                                .font(.system(size: 16, weight: .bold))
                            
                            Text(drive.driveType)
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(driveTypeBadgeColor(drive.driveType).opacity(0.15), in: Capsule())
                                .foregroundStyle(driveTypeBadgeColor(drive.driveType))
                            
                            if !drive.isConnected {
                                Text("Offline")
                                    .font(.system(size: 9, weight: .semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.gray.opacity(0.2), in: Capsule())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        
                        // Storage details
                        HStack(spacing: 12) {
                            if drive.isNAS && !drive.isConnected {
                                Text("\(drive.offlineSubtitle)")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.primary)
                            } else {
                                Text("\(drive.formattedAvailable) free of \(drive.formattedCapacity)")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(drive.isLowSpace ? .red : .primary)
                            }
                            
                            Text("·")
                                .foregroundStyle(.secondary)
                            
                            Text("\(drive.projects.count) projects (\(drive.formattedTotalProjectSize))")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        
                        // Live capacity progress bar
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.gray.opacity(0.2))
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: drive.isLowSpace ? [.orange, .red] : [.blue, .cyan],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .frame(width: max(4, geo.size.width * CGFloat(drive.usagePercentage)))
                            }
                        }
                        .frame(height: 6)
                    }
                    
                    Spacer()
                    
                    // Action Buttons
                    HStack(spacing: 8) {
                        if drive.isConnected && FileManager.default.fileExists(atPath: drive.volumePath) {
                            Button {
                                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: drive.volumePath)
                            } label: {
                                Label("Finder", systemImage: "folder")
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .buttonStyle(.bordered)
                        }
                        
                        if drive.isConnected {
                            Button {
                                onRescanDrive?(drive)
                            } label: {
                                if scanEngine?.isScanning == true {
                                    HStack(spacing: 5) {
                                        ProgressView()
                                            .controlSize(.small)
                                        Text("Scanning…")
                                    }
                                    .font(.system(size: 11, weight: .medium))
                                } else {
                                    Label("Rescan", systemImage: "arrow.clockwise")
                                        .font(.system(size: 11, weight: .medium))
                                }
                            }
                            .buttonStyle(.bordered)
                            .disabled(scanEngine?.isScanning == true)
                            .help("Rescan drive folders and media")
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(Color.black.opacity(0.2))
            } else {
                // All Projects / Filtered Header
                HStack(alignment: .center, spacing: 14) {
                    if let onBackToDrives {
                        Button {
                            onBackToDrives()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 11, weight: .bold))
                                Text("Drives")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                        }
                        .buttonStyle(.plain)
                        .help("Back to Drives Overview")
                    }
                    
                    let headerTitle: String = {
                        if let client = selectedClient {
                            return client.name
                        } else if filterStatus != "All Statuses" {
                            return filterStatus
                        } else if !filterTags.isEmpty {
                            return filterTags.sorted().joined(separator: ", ")
                        } else if !searchText.isEmpty {
                            return "Search Results"
                        } else {
                            return "All Projects"
                        }
                    }()
                    
                    Text(headerTitle)
                        .font(.system(size: 16, weight: .bold))
                    
                    let totalBytes = sortedProjects.reduce(Int64(0)) { $0 + $1.sizeBytes }
                    Text("\(sortedProjects.count) projects · \(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file))")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(Color.black.opacity(0.15))
            }
        }
    }
    
    // MARK: - Client Legend
    
    private var clientLegendBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(clients.sorted(by: { $0.projects.count > $1.projects.count }), id: \.id) { client in
                    Button {
                        if selectedClient?.id == client.id {
                            selectedClient = nil
                        } else {
                            selectedClient = client
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(client.color)
                                .frame(width: 7, height: 7)
                            Text(client.name)
                                .font(.system(size: 11, weight: selectedClient?.id == client.id ? .bold : .regular))
                            Text("(\(client.projects.count))")
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            selectedClient?.id == client.id
                            ? client.color.opacity(0.2)
                            : Color.primary.opacity(0.04),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
        .background(.ultraThinMaterial)
    }
    
    // MARK: - Filter Bar
    
    private let projectTypes = [
        "All", "Web Design", "Video Edit", "Photography", "3D/Motion",
        "Development", "Branding", "Music/Audio", "Documentation", "Other", "Unknown"
    ]
    
    private let nleOptions = [
        "All NLEs", "Premiere Pro", "Final Cut Pro", "DaVinci Resolve",
        "After Effects", "Adobe Audition", "Motion Graphics"
    ]
    
    private let statusOptions: [String] = {
        var opts = ["All Statuses"]
        opts.append(contentsOf: ProjectStatus.allCases.map(\.rawValue))
        return opts
    }()
    
    private var filterBar: some View {
        HStack(spacing: 10) {
            // Type Menu
            Menu {
                ForEach(projectTypes, id: \.self) { type in
                    Button(type) { filterType = type }
                }
            } label: {
                filterChip(label: filterType == "All" ? "Type" : filterType, isActive: filterType != "All", color: .blue)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            
            // NLE Menu
            Menu {
                ForEach(nleOptions, id: \.self) { nle in
                    Button(nle) { filterNLE = nle }
                }
            } label: {
                filterChip(label: filterNLE == "All NLEs" ? "NLE" : filterNLE, isActive: filterNLE != "All NLEs", color: .purple)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            
            // Status Menu
            Menu {
                ForEach(statusOptions, id: \.self) { status in
                    Button(status) { filterStatus = status }
                }
            } label: {
                filterChip(label: filterStatus == "All Statuses" ? "Status" : filterStatus, isActive: filterStatus != "All Statuses", color: .orange)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            
            Spacer()
            
            if filterType != "All" || filterNLE != "All NLEs" || filterStatus != "All Statuses" || !filterTags.isEmpty {
                Button("Reset Filters") {
                    filterType = "All"
                    filterNLE = "All NLEs"
                    filterStatus = "All Statuses"
                    filterTags = []
                }
                .font(.system(size: 11))
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }
    
    private func filterChip(label: String, isActive: Bool, color: Color) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 11, weight: isActive ? .semibold : .regular))
            Image(systemName: "chevron.down")
                .font(.system(size: 7, weight: .bold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(isActive ? color.opacity(0.15) : Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
        .foregroundStyle(isActive ? color : .secondary)
    }
    
    // MARK: - List Row
    
    @ViewBuilder
    private func projectListRow(_ project: Project) -> some View {
        HStack(spacing: 12) {
            // Mini Thumbnail / Emoji
            ZStack {
                if let data = project.thumbnailData, let img = NSImage(data: data) {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Text(project.resolvedThumbnailEmoji)
                        .font(.system(size: 16))
                }
            }
            .frame(width: 32, height: 32)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .background(Color.gray.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
            
            // Client color bar
            RoundedRectangle(cornerRadius: 2)
                .fill(project.client?.color ?? .gray)
                .frame(width: 3, height: 26)
            
            // Name & Client
            VStack(alignment: .leading, spacing: 2) {
                Text(project.displayName)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                
                HStack(spacing: 6) {
                    if let client = project.client {
                        Text(client.name)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Text(project.projectType)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
            }
            
            // NLE badges
            if !project.detectedNLEs.isEmpty {
                HStack(spacing: 3) {
                    ForEach(project.nleIcons.prefix(2), id: \.name) { nle in
                        Text(nle.abbreviation)
                            .font(.system(size: 8, weight: .bold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(Color.purple.opacity(0.15), in: RoundedRectangle(cornerRadius: 3))
                            .foregroundStyle(.purple)
                    }
                }
            }
            
            Spacer()
            
            // Drive name
            if let drive = project.drive {
                HStack(spacing: 4) {
                    Circle()
                        .fill(drive.isConnected ? Color.green : Color.gray)
                        .frame(width: 5, height: 5)
                    Text(drive.name)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            
            Text(project.formattedSize)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .frame(width: 70, alignment: .trailing)
            
            Text(project.formattedDate)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .frame(width: 80, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color(red: 0.12, green: 0.14, blue: 0.18), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture { selectedProject = project }
        .contextMenu {
            Button("Project Details") { selectedProject = project }
            if project.drive?.isConnected == true && FileManager.default.fileExists(atPath: project.folderPath) {
                Button("Show in Finder") {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: project.folderPath)
                }
            }
            Divider()
            if project.drive?.isConnected == true && FileManager.default.fileExists(atPath: project.folderPath) {
                Button(role: .destructive) {
                    projectToTrash = project
                } label: {
                    Label("Move to Trash", systemImage: "trash")
                }
            }
            Button("Remove from Catalogue", role: .destructive) {
                projectToDelete = project
            }
        }
    }
    
    // MARK: - Empty State
    
    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Spacer(minLength: 80)
            Image(systemName: "externaldrive.badge.questionmark")
                .font(.system(size: 44))
                .foregroundStyle(.tertiary)
            
            Text(searchText.isEmpty ? "No Projects Found" : "No Results for \"\(searchText)\"")
                .font(.headline)
                .foregroundStyle(.secondary)
            
            Text(searchText.isEmpty ? "Plug in an external drive to automatically scan project folders." : "Try adjusting your search or filters.")
                .font(.caption)
                .foregroundStyle(.tertiary)
            Spacer(minLength: 80)
        }
        .frame(maxWidth: .infinity)
    }
    
    // MARK: - Status Bar
    
    private var statusBar: some View {
        HStack(spacing: 14) {
            let totalBytes = sortedProjects.reduce(Int64(0)) { $0 + $1.sizeBytes }
            let driveCount = Set(sortedProjects.compactMap(\.drive?.id)).count
            
            Text("\(sortedProjects.count) projects")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            
            Text("\(driveCount) drive\(driveCount == 1 ? "" : "s")")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            
            Text(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.primary)
            
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial)
    }
    
    // MARK: - Actions
    
    @Environment(\.modelContext) private var modelContext
    @Environment(UndoManagerService.self) private var undoService
    
    private func trashProject(_ project: Project) {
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
        projectToTrash = nil
    }
    
    private func deleteProject(_ project: Project) {
        let snapshot = UndoManagerService.DeletedProjectSnapshot(
            project: project,
            driveId: project.drive?.id,
            clientId: project.client?.id
        )
        undoService.registerProjectDeletion(snapshot: snapshot, context: modelContext)
        modelContext.delete(project)
        try? modelContext.save()
        projectToDelete = nil
    }
    
    private func driveTypeBadgeColor(_ type: String) -> Color {
        switch type {
        case "SSD": return .cyan
        case "HDD": return .blue
        case "USB": return .green
        case "NAS": return .purple
        default: return .gray
        }
    }
}
