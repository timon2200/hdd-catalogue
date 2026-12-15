import SwiftUI
import SwiftData

/// Clean, storage-focused sidebar showing connected drives, offline archive, capacity gauges, and quick filters.
struct SidebarView: View {
    let drives: [Drive]
    let clients: [Client]
    let projects: [Project]
    @Binding var selectedDrive: Drive?
    @Binding var selectedClient: Client?
    @Binding var filterStatus: String
    @Binding var filterTags: Set<String>
    let scanEngine: ScanEngine
    let onScanDrive: (Drive) -> Void
    let onScanAll: () -> Void
    @Binding var showStorageDashboard: Bool
    @Binding var showDriveArchive: Bool
    
    @Environment(\.modelContext) private var modelContext
    @Environment(UndoManagerService.self) private var undoService
    @State private var driveToDelete: Drive?
    @State private var clientToDelete: Client?
    @State private var showClientManagement = false
    @State private var editingLocationDrive: Drive?
    
    var connectedDrives: [Drive] {
        drives.filter { $0.isConnected }
    }
    
    var disconnectedDrives: [Drive] {
        drives.filter { !$0.isConnected }
    }
    
    private var totalArchiveCapacity: Int64 {
        StorageCalculator.totalCapacity(for: drives)
    }
    
    private var totalArchiveAvailable: Int64 {
        StorageCalculator.totalAvailable(for: drives)
    }
    
    private var isDrivesOverviewActive: Bool {
        showDriveArchive && selectedDrive == nil && selectedClient == nil && !showStorageDashboard
    }
    
    private var isAllProjectsActive: Bool {
        !showDriveArchive && !showStorageDashboard && selectedDrive == nil && selectedClient == nil && filterStatus == "All Statuses" && filterTags.isEmpty
    }
    
    var body: some View {
        List {
            // MARK: - Overview
            Section {
                // Drives Overview (Primary Dashboard)
                Button {
                    showDriveArchive = true
                    showStorageDashboard = false
                    selectedDrive = nil
                    selectedClient = nil
                    filterStatus = "All Statuses"
                    filterTags.removeAll()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "externaldrive.fill.badge.checkmark")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.cyan)
                            .frame(width: 20)
                        
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Drives Overview")
                                .font(.system(size: 13, weight: isDrivesOverviewActive ? .bold : .medium))
                            
                            if totalArchiveCapacity > 0 {
                                Text("\(ByteCountFormatter.string(fromByteCount: totalArchiveAvailable, countStyle: .file)) free · \(drives.count) drives")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        
                        Spacer()
                        
                        Text("\(drives.count)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                    }
                    .padding(.vertical, 3)
                    .padding(.horizontal, 6)
                    .background(
                        isDrivesOverviewActive ? Color.accentColor.opacity(0.14) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                
                // All Projects
                Button {
                    showDriveArchive = false
                    showStorageDashboard = false
                    selectedDrive = nil
                    selectedClient = nil
                    filterStatus = "All Statuses"
                    filterTags.removeAll()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "square.grid.2x2.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(.blue)
                            .frame(width: 20)
                        
                        VStack(alignment: .leading, spacing: 2) {
                            Text("All Projects")
                                .font(.system(size: 13, weight: isAllProjectsActive ? .bold : .medium))
                            
                            Text("Browse across all drives")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        
                        Spacer()
                        
                        Text("\(projects.count)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                    }
                    .padding(.vertical, 3)
                    .padding(.horizontal, 6)
                    .background(
                        isAllProjectsActive ? Color.accentColor.opacity(0.14) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                
                // Storage Analytics
                Button {
                    showStorageDashboard = true
                    showDriveArchive = false
                    selectedDrive = nil
                    selectedClient = nil
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "chart.bar.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(.orange)
                            .frame(width: 20)
                        
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Storage Analytics")
                                .font(.system(size: 13, weight: showStorageDashboard ? .bold : .medium))
                            Text("Capacity & offload planner")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        
                        Spacer()
                    }
                    .padding(.vertical, 3)
                    .padding(.horizontal, 6)
                    .background(
                        showStorageDashboard ? Color.accentColor.opacity(0.14) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            
            // MARK: - Connected Drives
            Section {
                if connectedDrives.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "cable.connector.slash")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Text("No external drives connected")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                } else {
                    ForEach(connectedDrives, id: \.id) { drive in
                        driveRow(drive, connected: true)
                            .contextMenu {
                                Button("Show Projects") {
                                    selectedDrive = drive
                                    selectedClient = nil
                                    showStorageDashboard = false
                                    showDriveArchive = false
                                }
                                Button("Rescan Drive") { onScanDrive(drive) }
                                if FileManager.default.fileExists(atPath: drive.volumePath) {
                                    Button("Show in Finder") {
                                        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: drive.volumePath)
                                    }
                                }
                                Button("Edit Shelf Location…") { editingLocationDrive = drive }
                                Divider()
                                Button("Delete from Catalogue", role: .destructive) {
                                    driveToDelete = drive
                                }
                            }
                    }
                }
            } header: {
                HStack {
                    Text("Connected Drives")
                    Spacer()
                    Text("\(connectedDrives.count)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            
            // MARK: - Offline Archive Drives
            if !disconnectedDrives.isEmpty {
                Section {
                    ForEach(disconnectedDrives, id: \.id) { drive in
                        driveRow(drive, connected: false)
                            .contextMenu {
                                Button("Show Projects") {
                                    selectedDrive = drive
                                    selectedClient = nil
                                    showStorageDashboard = false
                                    showDriveArchive = false
                                }
                                Button("Edit Shelf Location…") { editingLocationDrive = drive }
                                Divider()
                                Button("Delete from Catalogue", role: .destructive) {
                                    driveToDelete = drive
                                }
                            }
                    }
                } header: {
                    HStack {
                        Text("Offline Drives")
                        Spacer()
                        Text("\(disconnectedDrives.count)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            
            // MARK: - Clients Section
            Section {
                if clients.isEmpty {
                    Button {
                        showClientManagement = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "plus.circle")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            Text("Add or manage clients…")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                } else {
                    ForEach(clients.sorted(by: { $0.name < $1.name }), id: \.id) { client in
                        Button {
                            if selectedClient?.id == client.id {
                                selectedClient = nil
                            } else {
                                selectedClient = client
                                selectedDrive = nil
                                showStorageDashboard = false
                                showDriveArchive = false
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(client.color)
                                    .frame(width: 8, height: 8)
                                
                                Text(client.name)
                                    .font(.system(size: 12, weight: selectedClient?.id == client.id ? .semibold : .regular))
                                    .lineLimit(1)
                                
                                Spacer()
                                
                                Text("\(client.projects.count)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(.quaternary, in: Capsule())
                            }
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Manage Clients…") {
                                showClientManagement = true
                            }
                            Divider()
                            Button("Delete Client", role: .destructive) {
                                clientToDelete = client
                            }
                        }
                    }
                }
            } header: {
                HStack {
                    Text("Clients")
                    Spacer()
                    Button {
                        showClientManagement = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Manage Clients")
                }
            }
            
            // MARK: - Status Filter
            Section("Status") {
                ForEach(ProjectStatus.allCases) { status in
                    let count = projects.filter { $0.projectStatus == status }.count
                    Button {
                        if filterStatus == status.rawValue {
                            filterStatus = "All Statuses"
                        } else {
                            filterStatus = status.rawValue
                            selectedDrive = nil
                            selectedClient = nil
                            showStorageDashboard = false
                            showDriveArchive = false
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: status.icon)
                                .font(.system(size: 11))
                                .foregroundStyle(status.color)
                                .frame(width: 14)
                            
                            Text(status.rawValue)
                                .font(.system(size: 12, weight: filterStatus == status.rawValue ? .semibold : .regular))
                                .lineLimit(1)
                            
                            Spacer()
                            
                            if count > 0 {
                                Text("\(count)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(.quaternary, in: Capsule())
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            
            // MARK: - Popular Tags
            if !popularTags.isEmpty {
                Section("Tags") {
                    ForEach(popularTags, id: \.tag) { item in
                        Button {
                            if filterTags.contains(item.tag) {
                                filterTags.remove(item.tag)
                            } else {
                                filterTags.insert(item.tag)
                                selectedDrive = nil
                                selectedClient = nil
                                showStorageDashboard = false
                                showDriveArchive = false
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: filterTags.contains(item.tag) ? "tag.fill" : "tag")
                                    .font(.system(size: 10))
                                    .foregroundStyle(TagColorHelper.color(for: item.tag))
                                    .frame(width: 14)
                                
                                Text(item.tag)
                                    .font(.system(size: 12, weight: filterTags.contains(item.tag) ? .semibold : .regular))
                                    .lineLimit(1)
                                
                                Spacer()
                                
                                Text("\(item.count)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(.quaternary, in: Capsule())
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                Divider()
                
                HStack(spacing: 8) {
                    Button {
                        onScanAll()
                    } label: {
                        HStack(spacing: 6) {
                            if scanEngine.isScanning {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Scanning…")
                                    .font(.system(size: 12, weight: .medium))
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 11))
                                Text("Scan All Drives")
                                    .font(.system(size: 12, weight: .medium))
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(scanEngine.isScanning || connectedDrives.isEmpty)
                    
                    SettingsLink {
                        Image(systemName: "gearshape")
                            .font(.system(size: 12, weight: .medium))
                            .frame(width: 26, height: 26)
                    }
                    .buttonStyle(.bordered)
                    .help("Settings (⌘,)")
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }
            .background(.ultraThinMaterial)
        }
        .alert("Delete Drive", isPresented: .init(
            get: { driveToDelete != nil },
            set: { if !$0 { driveToDelete = nil } }
        )) {
            Button("Cancel", role: .cancel) { driveToDelete = nil }
            Button("Delete", role: .destructive) {
                if let drive = driveToDelete {
                    deleteDrive(drive)
                }
            }
        } message: {
            Text("Delete \"\(driveToDelete?.name ?? "")\" and all \(driveToDelete?.projects.count ?? 0) catalogued projects? Files on the physical drive are not affected.")
        }
        .alert("Delete Client", isPresented: .init(
            get: { clientToDelete != nil },
            set: { if !$0 { clientToDelete = nil } }
        )) {
            Button("Cancel", role: .cancel) { clientToDelete = nil }
            Button("Delete", role: .destructive) {
                if let client = clientToDelete {
                    deleteClient(client)
                }
            }
        } message: {
            Text("Delete client \"\(clientToDelete?.name ?? "")\"? Projects will become uncategorized.")
        }
        .sheet(isPresented: $showClientManagement) {
            ClientManagementView()
        }
        .popover(item: $editingLocationDrive) { drive in
            ShelfLocationEditorPopover(drive: drive, isPresented: Binding(
                get: { editingLocationDrive != nil },
                set: { if !$0 { editingLocationDrive = nil } }
            ))
        }
    }
    
    // MARK: - Actions
    
    private func deleteDrive(_ drive: Drive) {
        if selectedDrive?.id == drive.id { selectedDrive = nil }
        let projects = drive.projects
        undoService.registerDriveDeletion(drive: drive, projects: projects, context: modelContext)
        for project in projects {
            modelContext.delete(project)
        }
        modelContext.delete(drive)
        try? modelContext.save()
    }
    
    private func deleteClient(_ client: Client) {
        if selectedClient?.id == client.id { selectedClient = nil }
        let projectIds = client.projects.map(\.id)
        undoService.registerClientDeletion(client: client, projectIds: projectIds, context: modelContext)
        modelContext.delete(client)
        try? modelContext.save()
    }
    
    // MARK: - Drive Row with Storage Bar
    
    @ViewBuilder
    private func driveRow(_ drive: Drive, connected: Bool) -> some View {
        Button {
            if selectedDrive?.id == drive.id {
                selectedDrive = nil
            } else {
                selectedDrive = drive
                selectedClient = nil
                showStorageDashboard = false
                showDriveArchive = false
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    // Drive Icon
                    ZStack(alignment: .bottomTrailing) {
                        Image(systemName: drive.isNAS ? "server.rack" : (connected ? "externaldrive.fill" : "externaldrive"))
                            .font(.system(size: 15))
                            .foregroundStyle(connected ? driveColor(drive) : (drive.isNAS ? Color.purple.opacity(0.7) : .gray))
                        
                        if !connected {
                            Circle()
                                .fill(drive.isNAS ? Color.purple.opacity(0.6) : .gray.opacity(0.8))
                                .frame(width: 6, height: 6)
                        } else {
                            Circle()
                                .fill(drive.isLowSpace ? Color.red : Color.green)
                                .frame(width: 6, height: 6)
                        }
                    }
                    .frame(width: 22)
                    
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(drive.name)
                                .font(.system(size: 12, weight: selectedDrive?.id == drive.id ? .bold : .medium))
                                .opacity(connected ? 1.0 : 0.6)
                                .lineLimit(1)
                            
                            Text(drive.driveType)
                                .font(.system(size: 8, weight: .bold))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(driveTypeColor(drive.driveType).opacity(0.15), in: Capsule())
                                .foregroundStyle(driveTypeColor(drive.driveType))
                        }
                        
                        // Storage subtitle: Free space / Total / Location / NAS
                        if connected {
                            if let loc = drive.location, !loc.isEmpty, loc != "NAS / Network" && loc != "NAS / Mreža" {
                                HStack(spacing: 3) {
                                    Text(loc)
                                        .font(.system(size: 9, weight: .medium))
                                        .foregroundStyle(Color.cyan.opacity(0.9))
                                    Text("· \(drive.formattedAvailable) free · \(drive.projects.count) proj")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                }
                            } else {
                                Text("\(drive.formattedAvailable) free · \(drive.projects.count) proj")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            // Offline state
                            if drive.isNAS {
                                if let loc = drive.location, !loc.isEmpty, loc != "NAS / Network" && loc != "NAS / Mreža" {
                                    HStack(spacing: 3) {
                                        Text(loc)
                                            .font(.system(size: 9, weight: .medium))
                                            .foregroundStyle(Color.purple.opacity(0.9))
                                        Text("· \(drive.offlineSubtitle)")
                                            .font(.system(size: 10))
                                            .foregroundStyle(.tertiary)
                                    }
                                } else {
                                    Text(drive.offlineSubtitle)
                                        .font(.system(size: 10))
                                        .foregroundStyle(.tertiary)
                                }
                            } else {
                                if let loc = drive.location, !loc.isEmpty {
                                    HStack(spacing: 3) {
                                        Text(loc)
                                            .font(.system(size: 9, weight: .medium))
                                            .foregroundStyle(Color.cyan.opacity(0.9))
                                        Text("· \(drive.formattedCapacity)")
                                            .font(.system(size: 10))
                                            .foregroundStyle(.tertiary)
                                    }
                                } else {
                                    Text(drive.offlineSubtitle)
                                        .font(.system(size: 10))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                    
                    Spacer()
                    
                    if connected && !scanEngine.isScanning {
                        Button {
                            onScanDrive(drive)
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Rescan drive")
                    }
                }
                
                // Capacity Storage Bar (shown for both connected and offline drives)
                if drive.totalCapacityBytes > 0 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.gray.opacity(connected ? 0.2 : 0.15))
                            
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: driveBarColors(for: drive.usagePercentage),
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(2, geo.size.width * CGFloat(drive.usagePercentage)))
                                .opacity(connected ? 1.0 : 0.8)
                        }
                    }
                    .frame(height: 4)
                }
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 4)
            .background(
                selectedDrive?.id == drive.id
                ? Color.accentColor.opacity(0.12)
                : Color.clear,
                in: RoundedRectangle(cornerRadius: 6)
            )
        }
        .buttonStyle(.plain)
    }
    
    // MARK: - Helpers
    
    private struct TagItem {
        let tag: String
        let count: Int
    }
    
    private var popularTags: [TagItem] {
        var tagCounts: [String: Int] = [:]
        for project in projects {
            for tag in project.tags {
                tagCounts[tag, default: 0] += 1
            }
        }
        return tagCounts
            .map { TagItem(tag: $0.key, count: $0.value) }
            .sorted { $0.count > $1.count }
            .prefix(8)
            .map { $0 }
    }
    
    private func driveColor(_ drive: Drive) -> Color {
        if drive.isLowSpace { return .red }
        if drive.usagePercentage > 0.75 { return .orange }
        if drive.isNAS { return .purple }
        return .blue
    }
    
    private func driveTypeColor(_ type: String) -> Color {
        switch type {
        case "SSD": return .cyan
        case "HDD": return .blue
        case "USB": return .green
        case "NAS": return .purple
        default: return .gray
        }
    }
    
    private func driveBarColors(for usage: Double) -> [Color] {
        switch usage {
        case 0.9...:     return [.orange, .red]
        case 0.75..<0.9: return [.yellow, .orange]
        default:         return [.blue, .cyan]
        }
    }
}
