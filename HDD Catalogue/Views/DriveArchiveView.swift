import SwiftUI
import SwiftData

/// Dedicated Drive Archive View.
/// Displays connected and offline shelf drives with glowing neon capacity bars, hardware specs, and shelf locations.
struct DriveArchiveView: View {
    let drives: [Drive]
    let projects: [Project]
    var scanEngine: ScanEngine? = nil
    var onSelectDrive: ((Drive) -> Void)? = nil
    var onSelectProject: ((Project) -> Void)? = nil
    var onRescanDrive: ((Drive) -> Void)? = nil
    var onScanAll: (() -> Void)? = nil
    
    @Environment(\.modelContext) private var modelContext
    @State private var searchFilter: String = ""
    @State private var editingLocationDrive: Drive?
    @State private var editingHardwareDrive: Drive?
    @State private var driveToDelete: Drive?
    @State private var hoveredDriveId: UUID?
    
    // MARK: - Computed Properties
    
    private var totalCapacityBytes: Int64 {
        StorageCalculator.totalCapacity(for: drives)
    }
    
    private var totalAvailableBytes: Int64 {
        StorageCalculator.totalAvailable(for: drives)
    }
    
    private var totalUsedBytes: Int64 {
        StorageCalculator.totalUsed(for: drives)
    }
    
    private var globalUsageRatio: Double {
        StorageCalculator.globalUsageRatio(for: drives)
    }
    
    private var filteredDrives: [Drive] {
        let query = searchFilter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if query.isEmpty {
            return drives
        }
        return drives.filter { drive in
            drive.name.lowercased().contains(query) ||
            (drive.location?.lowercased().contains(query) ?? false) ||
            (drive.hardwareModel?.lowercased().contains(query) ?? false) ||
            (drive.busType?.lowercased().contains(query) ?? false) ||
            drive.driveType.lowercased().contains(query) ||
            drive.projects.contains(where: { $0.displayName.lowercased().contains(query) })
        }
    }
    
    private var matchingProjects: [Project] {
        let query = searchFilter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return [] }
        return projects.filter { project in
            project.displayName.lowercased().contains(query) ||
            project.folderName.lowercased().contains(query) ||
            (project.client?.name.lowercased().contains(query) ?? false) ||
            project.tags.contains(where: { $0.lowercased().contains(query) })
        }
    }
    
    private var connectedDrives: [Drive] {
        filteredDrives.filter { $0.isConnected }
    }
    
    private var disconnectedDrives: [Drive] {
        filteredDrives.filter { !$0.isConnected }
    }
    
    // MARK: - Body
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                // MARK: - Top Global Header
                globalHeader
                
                // MARK: - Matching Projects (when searching)
                if !matchingProjects.isEmpty {
                    matchingProjectsSection
                }
                
                // MARK: - Section 1: Connected
                if !connectedDrives.isEmpty {
                    connectedSection
                } else if drives.contains(where: { $0.isConnected }) && !searchFilter.isEmpty {
                    emptySearchSection(title: "Connected", message: "No connected drives match the search.")
                }
                
                // MARK: - Section 2: Disconnected (Shelved)
                if !disconnectedDrives.isEmpty {
                    disconnectedSection
                } else if drives.contains(where: { !$0.isConnected }) && !searchFilter.isEmpty {
                    emptySearchSection(title: "Disconnected (Shelved)", message: "No disconnected drives match the search.")
                }
                
                // MARK: - Empty State when no drives catalogued
                if drives.isEmpty {
                    emptyCatalogueState
                }
                
                Spacer(minLength: 40)
            }
            .padding(.horizontal, 32)
            .padding(.top, 24)
            .padding(.bottom, 32)
        }
        .background(Color(red: 0.05, green: 0.06, blue: 0.08).ignoresSafeArea())
        .popover(item: $editingLocationDrive) { drive in
            ShelfLocationEditorPopover(drive: drive, isPresented: Binding(
                get: { editingLocationDrive != nil },
                set: { if !$0 { editingLocationDrive = nil } }
            ))
        }
        .popover(item: $editingHardwareDrive) { drive in
            HardwareEditorPopover(drive: drive, isPresented: Binding(
                get: { editingHardwareDrive != nil },
                set: { if !$0 { editingHardwareDrive = nil } }
            ))
        }
        .alert("Delete Drive from Catalogue?", isPresented: .init(
            get: { driveToDelete != nil },
            set: { if !$0 { driveToDelete = nil } }
        )) {
            Button("Cancel", role: .cancel) { driveToDelete = nil }
            Button("Delete", role: .destructive) {
                if let drive = driveToDelete {
                    for project in drive.projects {
                        modelContext.delete(project)
                    }
                    modelContext.delete(drive)
                    try? modelContext.save()
                    driveToDelete = nil
                }
            }
        } message: {
            Text("Delete \"\(driveToDelete?.name ?? "")\" and all \(driveToDelete?.projects.count ?? 0) catalogued projects from the catalogue? Files on disk are not touched.")
        }
    }
    
    // MARK: - Global Header
    
    private var globalHeader: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 16) {
                // Stylized Drive Enclosure Icon
                DriveArchiveHeaderIcon()
                
                // Title and Capacity Subtitle
                VStack(alignment: .leading, spacing: 3) {
                    Text("Drives Overview")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(.white)
                    
                    Text("\(drives.count) drives · \(projects.count) projects · \(formattedCapacityString(totalCapacityBytes)) Total (\(formattedCapacityString(totalAvailableBytes)) Free)")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(Color(red: 0.62, green: 0.66, blue: 0.74))
                }
                
                Spacer()
                
                // Quick filter field
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(Color(white: 0.5))
                    
                    TextField("Filter drives or projects…", text: $searchFilter)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(.white)
                    
                    if !searchFilter.isEmpty {
                        Button {
                            searchFilter = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(Color(white: 0.5))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .frame(width: 280, height: 32)
                .background(Color(red: 0.12, green: 0.14, blue: 0.19).opacity(0.85), in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.white.opacity(0.12), lineWidth: 1)
                )
            }
            
            // Full-Width Glowing Global Capacity Bar
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    // Background track
                    Capsule()
                        .fill(Color(red: 0.12, green: 0.14, blue: 0.20))
                    
                    // Progress fill with glowing cyan/blue aura
                    if totalCapacityBytes > 0 {
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.22, green: 0.55, blue: 1.0),
                                        Color(red: 0.12, green: 0.75, blue: 1.0)
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(8, geo.size.width * CGFloat(globalUsageRatio)))
                            .shadow(color: Color.cyan.opacity(0.6), radius: 6, x: 0, y: 0)
                    }
                }
            }
            .frame(height: 7)
            .clipShape(Capsule())
        }
    }
    
    // MARK: - Matching Projects Section
    
    private var matchingProjectsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Matching Projects (\(matchingProjects.count))")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.cyan)
            
            VStack(spacing: 4) {
                ForEach(matchingProjects.prefix(8), id: \.id) { project in
                    Button {
                        onSelectProject?(project)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "folder.fill")
                                .foregroundStyle(.cyan)
                                .font(.system(size: 13))
                            
                            Text(project.displayName)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                            
                            if let drive = project.drive {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(drive.isConnected ? Color.green : Color.gray)
                                        .frame(width: 6, height: 6)
                                    Text(drive.name)
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.white.opacity(0.06), in: Capsule())
                            }
                            
                            Spacer()
                            
                            Text(project.formattedSize)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                            
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
    
    // MARK: - Section 1: Connected
    
    private var connectedSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header with glowing green dot
            HStack(spacing: 8) {
                Circle()
                    .fill(Color(red: 0.20, green: 0.85, blue: 0.35))
                    .frame(width: 7, height: 7)
                    .shadow(color: Color(red: 0.20, green: 0.85, blue: 0.35).opacity(0.8), radius: 4)
                
                Text("Connected Drives (\(connectedDrives.count))")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                
                Text("· Click any drive to view its projects")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            
            // Drive Rows
            VStack(spacing: 4) {
                ForEach(connectedDrives, id: \.id) { drive in
                    connectedDriveRow(drive)
                }
            }
        }
    }
    
    @ViewBuilder
    private func connectedDriveRow(_ drive: Drive) -> some View {
        let isHovered = hoveredDriveId == drive.id
        
        HStack(spacing: 16) {
            // Hardware Badge Icon
            DriveHardwareIcon(drive: drive)
            
            // Drive Name & Subtitle
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(drive.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    
                    Text("\(drive.projects.count) proj")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.cyan)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color.cyan.opacity(0.14), in: Capsule())
                }
                
                Text(drive.hardwareSubtitle)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(Color(red: 0.60, green: 0.64, blue: 0.70))
                    .lineLimit(1)
            }
            .frame(width: 240, alignment: .leading)
            
            // Glowing Neon Capsule Progress Bar
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    // Dark track
                    Capsule()
                        .fill(Color(red: 0.12, green: 0.14, blue: 0.20))
                    
                    // Progress fill with glowing shadow
                    Capsule()
                        .fill(drive.usageBarColor)
                        .frame(width: max(6, geo.size.width * CGFloat(drive.usagePercentage)))
                        .shadow(color: drive.usageBarColor.opacity(0.65), radius: 6, x: 0, y: 0)
                }
            }
            .frame(height: 7)
            
            // Percentage Label
            Text(drive.formattedUsagePercentage)
                .font(.system(size: 12, weight: .regular, design: .monospaced))
                .foregroundStyle(Color(red: 0.62, green: 0.66, blue: 0.72))
                .frame(width: 48, alignment: .trailing)
            
            // Free Space
            Text("\(drive.formattedAvailable) free")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(Color(red: 0.65, green: 0.69, blue: 0.75))
                .frame(width: 120, alignment: .trailing)
            
            // Direct Quick Action Buttons (Rescan + Finder)
            HStack(spacing: 6) {
                Button {
                    onRescanDrive?(drive)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color(white: 0.75))
                        .frame(width: 26, height: 26)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .disabled(scanEngine?.isScanning == true)
                .help("Rescan drive")
                
                if FileManager.default.fileExists(atPath: drive.volumePath) {
                    Button {
                        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: drive.volumePath)
                    } label: {
                        Image(systemName: "folder")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color(white: 0.75))
                            .frame(width: 26, height: 26)
                            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .help("Reveal in Finder")
                }
                
                // More options menu
                Menu {
                    Button {
                        onSelectDrive?(drive)
                    } label: {
                        Label("Show projects on drive", systemImage: "square.grid.2x2")
                    }
                    
                    Button {
                        onRescanDrive?(drive)
                    } label: {
                        Label("Rescan drive", systemImage: "arrow.clockwise")
                    }
                    
                    if FileManager.default.fileExists(atPath: drive.volumePath) {
                        Button {
                            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: drive.volumePath)
                        } label: {
                            Label("Reveal in Finder", systemImage: "folder")
                        }
                    }
                    
                    Divider()
                    
                    Button {
                        editingLocationDrive = drive
                    } label: {
                        Label("Edit shelf location…", systemImage: "tag")
                    }
                    
                    Button {
                        editingHardwareDrive = drive
                    } label: {
                        Label("Edit hardware model and bus…", systemImage: "gearshape")
                    }
                    
                    Divider()
                    
                    Button(role: .destructive) {
                        driveToDelete = drive
                    } label: {
                        Label("Remove from catalogue", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isHovered ? Color.white : Color.white.opacity(0.45))
                        .frame(width: 24, height: 26)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .frame(width: 24)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .background(
            isHovered
            ? Color.white.opacity(0.05)
            : Color.white.opacity(0.015),
            in: RoundedRectangle(cornerRadius: 8)
        )
        .contentShape(Rectangle())
        .onHover { hovered in
            hoveredDriveId = hovered ? drive.id : nil
        }
        .onTapGesture {
            onSelectDrive?(drive)
        }
        .contextMenu {
            Button("Show projects") { onSelectDrive?(drive) }
            Button("Rescan drive") { onRescanDrive?(drive) }
            if FileManager.default.fileExists(atPath: drive.volumePath) {
                Button("Reveal in Finder") {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: drive.volumePath)
                }
            }
            Divider()
            Button("Edit shelf location…") { editingLocationDrive = drive }
            Button("Edit hardware…") { editingHardwareDrive = drive }
            Divider()
            Button("Remove from catalogue", role: .destructive) {
                driveToDelete = drive
            }
        }
    }
    
    // MARK: - Section 2: Disconnected (Shelved)
    
    private var disconnectedSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header with muted gray dot
            HStack(spacing: 8) {
                Circle()
                    .fill(Color(red: 0.45, green: 0.50, blue: 0.60))
                    .frame(width: 7, height: 7)
                
                Text("Offline Drives on Shelf (\(disconnectedDrives.count))")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
            }
            
            // Drive Rows
            VStack(spacing: 4) {
                ForEach(disconnectedDrives, id: \.id) { drive in
                    disconnectedDriveRow(drive)
                }
            }
        }
    }
    
    @ViewBuilder
    private func disconnectedDriveRow(_ drive: Drive) -> some View {
        let isHovered = hoveredDriveId == drive.id
        
        HStack(spacing: 16) {
            // Hardware Badge Icon
            DriveHardwareIcon(drive: drive)
                .opacity(0.85)
            
            // Drive Name & Location Details
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(drive.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    
                    Text("\(drive.projects.count) proj")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color(white: 0.65))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color.white.opacity(0.08), in: Capsule())
                }
                
                // Offline Pill Badge
                Button {
                    editingLocationDrive = drive
                } label: {
                    HStack(spacing: 3) {
                        Text("Offline • \(drive.location ?? (drive.isNAS ? "NAS / Network" : "Shelf"))")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(drive.isNAS ? Color.purple.opacity(0.8) : Color(white: 0.6))
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.04), in: Capsule())
                    .overlay(
                        Capsule()
                            .stroke(drive.isNAS ? Color.purple.opacity(0.25) : Color.white.opacity(0.12), lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)
                .help("Click to set shelf location")
            }
            .frame(width: 240, alignment: .leading)
            
            // Glowing Progress Bar (muted neon for offline state)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    // Dark track
                    Capsule()
                        .fill(Color(red: 0.12, green: 0.14, blue: 0.20))
                    
                    // Progress fill with subtle neon glow
                    Capsule()
                        .fill(drive.usageBarColor)
                        .frame(width: max(6, geo.size.width * CGFloat(drive.usagePercentage)))
                        .shadow(color: drive.usageBarColor.opacity(0.45), radius: 5, x: 0, y: 0)
                }
            }
            .frame(height: 7)
            
            // Percentage Label
            Text(drive.formattedUsagePercentage)
                .font(.system(size: 12, weight: .regular, design: .monospaced))
                .foregroundStyle(Color(red: 0.62, green: 0.66, blue: 0.72))
                .frame(width: 48, alignment: .trailing)
            
            // Free Space / Project volume & Last Connected Date
            if drive.isNAS {
                Text("\(drive.offlineSubtitle) • \(drive.formattedLastConnected)")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Color(red: 0.65, green: 0.69, blue: 0.75))
                    .frame(width: 220, alignment: .trailing)
            } else {
                Text("\(drive.formattedAvailable) free • \(drive.formattedLastConnected)")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Color(red: 0.65, green: 0.69, blue: 0.75))
                    .frame(width: 210, alignment: .trailing)
            }
            
            // Context Menu Trigger
            Menu {
                Button {
                    onSelectDrive?(drive)
                } label: {
                    Label("Show projects on drive", systemImage: "square.grid.2x2")
                }
                
                Divider()
                
                Button {
                    editingLocationDrive = drive
                } label: {
                    Label("Edit shelf location…", systemImage: "tag")
                }
                
                Button {
                    editingHardwareDrive = drive
                } label: {
                    Label("Edit hardware model and bus…", systemImage: "gearshape")
                }
                
                Divider()
                
                Button(role: .destructive) {
                    driveToDelete = drive
                } label: {
                    Label("Remove from catalogue", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isHovered ? Color.white : Color.white.opacity(0.45))
                    .frame(width: 24, height: 24)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .frame(width: 24)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .background(
            isHovered
            ? Color.white.opacity(0.05)
            : Color.clear,
            in: RoundedRectangle(cornerRadius: 8)
        )
        .contentShape(Rectangle())
        .onHover { hovered in
            hoveredDriveId = hovered ? drive.id : nil
        }
        .onTapGesture {
            onSelectDrive?(drive)
        }
        .contextMenu {
            Button("Show projects") { onSelectDrive?(drive) }
            Button("Edit shelf location…") { editingLocationDrive = drive }
            Button("Edit hardware…") { editingHardwareDrive = drive }
            Divider()
            Button("Remove from catalogue", role: .destructive) {
                driveToDelete = drive
            }
        }
    }
    
    // MARK: - Empty States
    
    private func emptySearchSection(title: String, message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 8)
    }
    
    private var emptyCatalogueState: some View {
        VStack(spacing: 16) {
            DriveArchiveHeaderIcon()
                .scaleEffect(1.3)
                .padding(.bottom, 8)
            
            Text("No catalogued drives")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
            
            Text("Connect an external hard drive or SSD to your Mac to automatically recognize and catalogue it.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 400)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }
    
    // MARK: - Helper Formatters
    
    private func formattedCapacityString(_ bytes: Int64) -> String {
        let tb = Double(bytes) / 1_000_000_000_000.0
        if tb >= 1.0 {
            return String(format: "%.1f TB", tb)
        }
        let gb = Double(bytes) / 1_000_000_000.0
        return String(format: "%.0f GB", gb)
    }
}

// MARK: - Drive Hardware Icon Component

struct DriveHardwareIcon: View {
    let drive: Drive
    var size: CGSize = CGSize(width: 44, height: 32)
    
    var body: some View {
        let nameLower = "\(drive.name) \(drive.hardwareModel ?? "")".lowercased()
        let brand = drive.hardwareBrand
        
        ZStack {
            switch brand {
            case .seagate:
                let isFireCuda = nameLower.contains("firecuda") || (drive.isSSD && (nameLower.contains("fire") || nameLower.contains("fast")))
                // Seagate Enclosure (Dark titanium chassis with Seagate Emerald Green or FireCuda orange accent)
                RoundedRectangle(cornerRadius: 6)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.14, green: 0.17, blue: 0.20),
                                Color(red: 0.08, green: 0.10, blue: 0.12)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(
                                isFireCuda ?
                                LinearGradient(
                                    colors: [
                                        Color(red: 1.0, green: 0.40, blue: 0.15).opacity(0.85),
                                        Color(red: 1.0, green: 0.40, blue: 0.15).opacity(0.35)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ) :
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.05, green: 0.78, blue: 0.45).opacity(0.85),
                                        Color(red: 0.05, green: 0.78, blue: 0.45).opacity(0.30)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1
                            )
                    )
                
                Text(isFireCuda ? "FIRECUDA" : "SEAGATE")
                    .font(.system(size: max(5, size.width * (isFireCuda ? 0.12 : 0.13)), weight: .heavy, design: .rounded))
                    .tracking(0.4)
                    .foregroundStyle(isFireCuda ? Color(red: 1.0, green: 0.50, blue: 0.20) : Color(red: 0.15, green: 0.85, blue: 0.50))
                
            case .samsung:
                // Samsung T-Series / Portable SSD: dark rugged enclosure with Samsung Blue gradient border
                RoundedRectangle(cornerRadius: 6)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.16, green: 0.18, blue: 0.22),
                                Color(red: 0.11, green: 0.12, blue: 0.15)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.20, green: 0.55, blue: 1.0).opacity(0.85),
                                        Color(red: 0.20, green: 0.55, blue: 1.0).opacity(0.35)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1
                            )
                    )
                
                Text("SAMSUNG")
                    .font(.system(size: max(5.5, size.width * 0.14), weight: .heavy, design: .monospaced))
                    .tracking(0.6)
                    .foregroundStyle(Color(red: 0.40, green: 0.75, blue: 1.0))
                    
            case .sandisk:
                // SanDisk Extreme Pro style: dark rugged enclosure with red accent contour border
                RoundedRectangle(cornerRadius: 6)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.14, green: 0.15, blue: 0.18),
                                Color(red: 0.09, green: 0.10, blue: 0.12)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.95, green: 0.25, blue: 0.25).opacity(0.85),
                                        Color(red: 0.95, green: 0.25, blue: 0.25).opacity(0.35)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1
                            )
                    )
                
                Text("SanDisk")
                    .font(.system(size: max(5.5, size.width * 0.15), weight: .bold, design: .rounded))
                    .foregroundStyle(Color(red: 0.95, green: 0.28, blue: 0.28))
                    
            case .lacie:
                if nameLower.contains("rugged") || drive.isSSD {
                    // LaCie Rugged SSD style with signature orange bumper border
                    RoundedRectangle(cornerRadius: 6)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.16, green: 0.16, blue: 0.18),
                                    Color(red: 0.10, green: 0.10, blue: 0.12)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(
                                    LinearGradient(
                                        colors: [
                                            Color(red: 1.0, green: 0.50, blue: 0.10).opacity(0.9),
                                            Color(red: 1.0, green: 0.50, blue: 0.10).opacity(0.4)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: 1
                                )
                        )
                    
                    Text("LaCie")
                        .font(.system(size: max(5.5, size.width * 0.15), weight: .bold, design: .rounded))
                        .foregroundStyle(Color(red: 1.0, green: 0.55, blue: 0.15))
                } else {
                    // Silver metallic aluminum LaCie style with glowing blue badge & LED
                    RoundedRectangle(cornerRadius: 6)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.82, green: 0.85, blue: 0.89),
                                    Color(red: 0.60, green: 0.63, blue: 0.68)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(Color.white.opacity(0.4), lineWidth: 0.75)
                        )
                    
                    // LaCie signature blue oval with white logo
                    ZStack {
                        Capsule()
                            .fill(Color(red: 0.12, green: 0.35, blue: 0.78))
                            .frame(width: size.width * 0.55, height: size.height * 0.38)
                            .shadow(color: Color.blue.opacity(0.4), radius: 2)
                        
                        Text("LaCie")
                            .font(.system(size: max(5.5, size.width * 0.15), weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    }
                }
                
            case .crucial:
                // Crucial Pro Series SSD with cyan gradient accent border
                RoundedRectangle(cornerRadius: 6)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.14, green: 0.16, blue: 0.20),
                                Color(red: 0.09, green: 0.11, blue: 0.14)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(
                                LinearGradient(
                                    colors: [
                                        Color.cyan.opacity(0.85),
                                        Color.cyan.opacity(0.35)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1
                            )
                    )
                
                VStack(spacing: 2) {
                    Capsule()
                        .fill(Color.cyan)
                        .frame(width: size.width * 0.35, height: 2)
                        .shadow(color: .cyan, radius: 2)
                    Text("crucial")
                        .font(.system(size: max(5.5, size.width * 0.14), weight: .heavy, design: .rounded))
                        .foregroundStyle(Color.white.opacity(0.9))
                }
                
            case .kingston:
                // Kingston XS / SSD series style with crimson accent border
                RoundedRectangle(cornerRadius: 6)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.15, green: 0.16, blue: 0.19),
                                Color(red: 0.10, green: 0.11, blue: 0.13)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.95, green: 0.30, blue: 0.25).opacity(0.85),
                                        Color(red: 0.95, green: 0.30, blue: 0.25).opacity(0.35)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1
                            )
                    )
                
                Text(nameLower.contains("xs") ? "XS" : "KINGSTON")
                    .font(.system(size: max(5.5, size.width * (nameLower.contains("xs") ? 0.20 : 0.13)), weight: .heavy, design: .rounded))
                    .foregroundStyle(Color(red: 0.95, green: 0.35, blue: 0.30))
                
            case .westernDigital:
                let isWDSSD = drive.isSSD || nameLower.contains("black") || nameLower.contains("sn850") || nameLower.contains("sn770") || nameLower.contains("sn570")
                // WD desktop / portable / SSD style
                RoundedRectangle(cornerRadius: 6)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.15, green: 0.17, blue: 0.22),
                                Color(red: 0.10, green: 0.11, blue: 0.14)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(
                                isWDSSD ?
                                LinearGradient(
                                    colors: [
                                        Color(red: 1.0, green: 0.60, blue: 0.15).opacity(0.85),
                                        Color(red: 1.0, green: 0.60, blue: 0.15).opacity(0.35)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ) :
                                LinearGradient(
                                    colors: [Color.white.opacity(0.12), Color.white.opacity(0.12)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: isWDSSD ? 1 : 0.75
                            )
                    )
                
                Text("wd")
                    .font(.system(size: max(7, size.width * 0.2), weight: .heavy, design: .rounded))
                    .foregroundStyle(isWDSSD ? Color(red: 1.0, green: 0.65, blue: 0.20) : Color.white.opacity(0.85))
                
            case .toshiba:
                // Toshiba Canvio style
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color(red: 0.13, green: 0.14, blue: 0.18))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(
                                drive.isSSD ?
                                LinearGradient(
                                    colors: [Color(red: 0.95, green: 0.25, blue: 0.25).opacity(0.85), Color(red: 0.95, green: 0.25, blue: 0.25).opacity(0.35)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ) :
                                LinearGradient(
                                    colors: [Color.white.opacity(0.12), Color.white.opacity(0.12)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: drive.isSSD ? 1 : 0.75
                            )
                    )
                
                Text("TOSHIBA")
                    .font(.system(size: max(5, size.width * 0.13), weight: .heavy, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.8))
                    
            case .gTech:
                // Dark brushed enclosure with bold "G"
                RoundedRectangle(cornerRadius: 6)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.14, green: 0.16, blue: 0.20),
                                Color(red: 0.09, green: 0.11, blue: 0.14)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(
                                drive.isSSD ?
                                LinearGradient(
                                    colors: [Color.cyan.opacity(0.85), Color.cyan.opacity(0.35)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ) :
                                LinearGradient(
                                    colors: [Color.white.opacity(0.15), Color.white.opacity(0.15)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: drive.isSSD ? 1 : 0.75
                            )
                    )
                
                Text("G")
                    .font(.system(size: max(10, size.width * 0.32), weight: .bold, design: .rounded))
                    .foregroundStyle(drive.isSSD ? Color.cyan : Color.white.opacity(0.85))
                    
            case .owc:
                // OWC Thunderbolt style
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color(red: 0.12, green: 0.14, blue: 0.18))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(
                                LinearGradient(
                                    colors: [Color.blue.opacity(0.85), Color.cyan.opacity(0.4)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1
                            )
                    )
                
                Text("OWC")
                    .font(.system(size: max(6, size.width * 0.16), weight: .heavy, design: .rounded))
                    .foregroundStyle(Color.cyan)
                    
            case .nas:
                // NAS / Server Rack enclosure style with glowing network LEDs
                RoundedRectangle(cornerRadius: 6)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.16, green: 0.14, blue: 0.24),
                                Color(red: 0.10, green: 0.08, blue: 0.16)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.purple.opacity(0.35), lineWidth: 0.75)
                    )
                
                VStack(spacing: 2) {
                    HStack(spacing: 3) {
                        Circle()
                            .fill(Color.purple)
                            .frame(width: 3.5, height: 3.5)
                            .shadow(color: .purple, radius: 2)
                        Circle()
                            .fill(Color.cyan)
                            .frame(width: 3.5, height: 3.5)
                            .shadow(color: .cyan, radius: 2)
                    }
                    Text(nameLower.contains("ugreen") || nameLower.contains("dxp") ? "UGREEN" : (nameLower.contains("synology") ? "SYNOLOGY" : (nameLower.contains("qnap") ? "QNAP" : "NAS")))
                        .font(.system(size: max(5, size.width * 0.13), weight: .heavy, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.85))
                }
                
            case .generic:
                if drive.isSSD || drive.driveType == "SSD" || drive.driveType == "NVMe" || nameLower.contains("ssd") || nameLower.contains("nvme") {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.14, green: 0.17, blue: 0.22),
                                    Color(red: 0.09, green: 0.11, blue: 0.15)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(
                                    LinearGradient(
                                        colors: [
                                            Color.cyan.opacity(0.85),
                                            Color.cyan.opacity(0.35)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: 1
                                )
                        )
                    
                    Image(systemName: "bolt.horizontal.fill")
                        .font(.system(size: max(9, size.width * 0.25)))
                        .foregroundStyle(Color.cyan)
                        .shadow(color: Color.cyan.opacity(0.5), radius: 2)
                } else {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color(red: 0.13, green: 0.15, blue: 0.19))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(Color.white.opacity(0.12), lineWidth: 0.75)
                        )
                    
                    Image(systemName: drive.driveType == "NAS" ? "server.rack" : "externaldrive.fill")
                        .font(.system(size: max(9, size.width * 0.25)))
                        .foregroundStyle(Color(red: 0.60, green: 0.64, blue: 0.70))
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .shadow(color: Color.black.opacity(0.35), radius: 3, y: 1.5)
    }
}

// MARK: - Header Enclosure Icon

struct DriveArchiveHeaderIcon: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.18, green: 0.22, blue: 0.28),
                            Color(red: 0.10, green: 0.13, blue: 0.18)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.white.opacity(0.15), lineWidth: 0.75)
                )
            
            VStack(spacing: 4) {
                // Top drive tray
                HStack(spacing: 4) {
                    Capsule()
                        .fill(Color.cyan)
                        .frame(width: 4, height: 2)
                        .shadow(color: .cyan, radius: 2)
                    Rectangle()
                        .fill(Color.white.opacity(0.18))
                        .frame(height: 1.5)
                }
                .padding(.horizontal, 6)
                
                // Bottom drive tray
                HStack(spacing: 4) {
                    Capsule()
                        .fill(Color.blue)
                        .frame(width: 4, height: 2)
                        .shadow(color: .blue, radius: 2)
                    Rectangle()
                        .fill(Color.white.opacity(0.18))
                        .frame(height: 1.5)
                }
                .padding(.horizontal, 6)
            }
        }
        .frame(width: 36, height: 36)
        .shadow(color: Color.cyan.opacity(0.2), radius: 6)
    }
}

// MARK: - Shelf Location Editor Popover

struct ShelfLocationEditorPopover: View {
    @Bindable var drive: Drive
    @Binding var isPresented: Bool
    @State private var locationText: String = ""
    @Environment(\.modelContext) private var modelContext
    
    let presets = [
        "Shelf A1", "Shelf A2", "Shelf B1", "Shelf B2",
        "Box 01", "Box 02", "Drawer A", "Drawer B",
        "Archive Cabinet"
    ]
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Drive Shelf Location")
                    .font(.system(size: 13, weight: .bold))
                Spacer()
                Button {
                    isPresented = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            
            Text("Set physical drive location for quick retrieval in storage:")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            
            TextField("e.g. Shelf A1, Box 02...", text: $locationText)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
            
            Text("Quick presets:")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
            
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 80))], spacing: 6) {
                ForEach(presets, id: \.self) { preset in
                    Button {
                        locationText = preset
                    } label: {
                        Text(preset)
                            .font(.system(size: 10))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(
                                locationText == preset
                                ? Color.cyan.opacity(0.2)
                                : Color.white.opacity(0.06),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .stroke(
                                        locationText == preset
                                        ? Color.cyan
                                        : Color.white.opacity(0.12),
                                        lineWidth: 1
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            
            HStack {
                Button("Remove location") {
                    drive.location = nil
                    try? modelContext.save()
                    isPresented = false
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(.red.opacity(0.8))
                
                Spacer()
                
                Button("Save") {
                    let trimmed = locationText.trimmingCharacters(in: .whitespacesAndNewlines)
                    drive.location = trimmed.isEmpty ? nil : trimmed
                    try? modelContext.save()
                    isPresented = false
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(.top, 4)
        }
        .padding(14)
        .frame(width: 280)
        .onAppear {
            locationText = drive.location ?? ""
        }
    }
}

// MARK: - Hardware & Bus Type Editor Popover

struct HardwareEditorPopover: View {
    @Bindable var drive: Drive
    @Binding var isPresented: Bool
    @State private var hardwareModel: String = ""
    @State private var busType: String = ""
    @Environment(\.modelContext) private var modelContext
    
    var busPresets: [String] {
        if drive.isNAS {
            return ["SMB", "SMB 3.0", "10GbE / SMB", "NFS", "AFP", "LAN"]
        }
        return [
            "USB 3.2", "USB 3.1", "USB 3.0", "Thunderbolt 3",
            "Thunderbolt 4", "NVMe USB-C"
        ]
    }
    
    var modelPresets: [String] {
        if drive.isNAS {
            return ["UGREEN DXP4800 Plus", "UGREEN NASync", "Synology DiskStation", "QNAP TurboNAS", "TrueNAS SCALE", "NAS Share"]
        }
        return [
            "Seagate Basic", "Seagate Expansion", "Samsung T7 Shield",
            "SanDisk Extreme Pro", "WD My Passport", "Crucial X9 Pro",
            "LaCie d2 Professional", "G-RAID 8-Bay"
        ]
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(drive.isNAS ? "Network Drive Specs (NAS)" : "Hardware Drive Specs")
                    .font(.system(size: 13, weight: .bold))
                Spacer()
                Button {
                    isPresented = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            
            VStack(alignment: .leading, spacing: 4) {
                Text(drive.isNAS ? "NAS Model / Host:" : "Hardware Model:")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField(drive.isNAS ? "e.g. UGREEN DXP4800 Plus, Synology DS..." : "e.g. Seagate Basic, Samsung T7...", text: $hardwareModel)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
            }
            
            VStack(alignment: .leading, spacing: 4) {
                Text(drive.isNAS ? "Network Protocol:" : "Protocol / Bus Type:")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField(drive.isNAS ? "e.g. SMB 3.0, NFS, 10GbE..." : "e.g. USB 3.0, USB 3.2, Thunderbolt 3...", text: $busType)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
            }
            
            Text("Quick protocol presets:")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
            
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 80))], spacing: 6) {
                ForEach(busPresets, id: \.self) { preset in
                    Button {
                        busType = preset
                    } label: {
                        Text(preset)
                            .font(.system(size: 10))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(
                                busType == preset
                                ? (drive.isNAS ? Color.purple.opacity(0.25) : Color.blue.opacity(0.2))
                                : Color.white.opacity(0.06),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .stroke(
                                        busType == preset
                                        ? (drive.isNAS ? Color.purple : Color.blue)
                                        : Color.white.opacity(0.12),
                                        lineWidth: 1
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            
            HStack {
                if FileManager.default.fileExists(atPath: drive.volumePath) {
                    Button {
                        let details = DriveMonitor.inspectHardware(for: URL(fileURLWithPath: drive.volumePath))
                        hardwareModel = details.fullDisplayName
                        busType = details.busType
                        drive.driveType = details.driveType
                    } label: {
                        Label("Re-detect", systemImage: "sparkles")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                
                Spacer()
                
                Button("Save") {
                    let trimmedModel = hardwareModel.trimmingCharacters(in: .whitespacesAndNewlines)
                    let trimmedBus = busType.trimmingCharacters(in: .whitespacesAndNewlines)
                    drive.hardwareModel = trimmedModel.isEmpty ? nil : trimmedModel
                    drive.busType = trimmedBus.isEmpty ? nil : trimmedBus
                    try? modelContext.save()
                    isPresented = false
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(.top, 4)
        }
        .padding(14)
        .frame(width: 300)
        .onAppear {
            hardwareModel = drive.hardwareModel ?? ""
            busType = drive.busType ?? ""
        }
    }
}
