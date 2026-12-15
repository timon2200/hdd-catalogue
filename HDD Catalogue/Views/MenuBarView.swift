import SwiftUI
import SwiftData

/// High-end native macOS menu bar popover matching the reference design.
/// Displays connected drives with photorealistic hardware badges, glowing usage progress bars, and quick actions.
struct MenuBarView: View {
    let driveMonitor: DriveMonitor
    let scanEngine: ScanEngine
    @Binding var showMainWindow: Bool
    
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openWindow) private var openWindow
    @Query private var drives: [Drive]
    @Query private var projects: [Project]
    @Query private var clients: [Client]
    @AppStorage("scanDepth") private var scanDepth = 1
    
    private var connectedDrives: [Drive] {
        drives.filter { $0.isConnected }
    }
    
    private var disconnectedDrives: [Drive] {
        drives.filter { !$0.isConnected }
    }
    
    private var totalAvailableConnectedBytes: Int64 {
        connectedDrives.reduce(Int64(0)) { $0 + $1.availableCapacityBytes }
    }
    
    private var formattedTotalAvailable: String {
        formattedCapacityString(totalAvailableConnectedBytes)
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // MARK: - Header
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("Connected Drives")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                    
                    Spacer()
                    
                    if scanEngine.isScanning {
                        HStack(spacing: 5) {
                            ProgressView()
                                .controlSize(.mini)
                            Text("Scanning…")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.cyan)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.cyan.opacity(0.15), in: Capsule())
                    }
                }
                
                if !connectedDrives.isEmpty {
                    Text("\(activeDrivesText(connectedDrives.count)) · \(formattedTotalAvailable) free")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(Color(red: 0.60, green: 0.64, blue: 0.70))
                } else {
                    Text("No active drives")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(Color(red: 0.60, green: 0.64, blue: 0.70))
                }
            }
            
            // MARK: - Connected Drives List
            if !connectedDrives.isEmpty {
                VStack(spacing: 12) {
                    ForEach(connectedDrives, id: \.id) { drive in
                        MenuBarDriveRow(
                            drive: drive,
                            onSelect: {
                                NotificationCenter.default.post(name: .openDriveInCatalogue, object: drive.id)
                                openWindow(id: "main")
                                NSApp.activate(ignoringOtherApps: true)
                            },
                            onRescan: {
                                Task {
                                    let projects = await scanEngine.scanDrive(drive, modelContext: modelContext, maxDepth: scanDepth)
                                    NotificationService.notifyScanComplete(driveName: drive.name, projectCount: projects.count)
                                }
                            }
                        )
                    }
                }
            } else {
                // Empty state when no drives are connected
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color(red: 0.13, green: 0.15, blue: 0.19))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(Color.white.opacity(0.12), lineWidth: 0.75)
                            )
                        
                        Image(systemName: "cable.connector.slash")
                            .font(.system(size: 15))
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 38, height: 38)
                    
                    VStack(alignment: .leading, spacing: 2) {
                        Text("No connected drives")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white)
                        
                        Text("Connect an external hard drive or SSD to your Mac.")
                            .font(.system(size: 11))
                            .foregroundStyle(Color(red: 0.60, green: 0.64, blue: 0.70))
                    }
                    
                    Spacer()
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 4)
            }
            
            // MARK: - Offline Archive Shortcut (if disconnected drives exist)
            if !disconnectedDrives.isEmpty && !connectedDrives.isEmpty {
                Button {
                    NotificationCenter.default.post(name: .openCatalogueArchive, object: nil)
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "archivebox")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                        
                        Text("\(disconnectedDrives.count) \(offlineDrivesText(disconnectedDrives.count)) on shelf")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        
                        Spacer()
                        
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Color(white: 0.4))
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                }
                .buttonStyle(.plain)
            }
            
            // MARK: - Divider
            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 1)
                .padding(.top, 2)
            
            // MARK: - Action Footer
            HStack(alignment: .center) {
                Button {
                    NotificationCenter.default.post(name: .openCatalogueArchive, object: nil)
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    HStack(spacing: 6) {
                        Text("Open Full Archive…")
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(Color(red: 0.78, green: 0.81, blue: 0.88))
                        
                        Text("⌘O")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(Color(red: 0.50, green: 0.54, blue: 0.62))
                    }
                }
                .buttonStyle(.plain)
                .keyboardShortcut("o", modifiers: .command)
                
                Spacer()
                
                // Settings & Options Menu
                Menu {
                    SettingsLink {
                        Label("Settings…", systemImage: "gearshape")
                    }
                    .keyboardShortcut(",", modifiers: .command)
                    
                    Button {
                        Task {
                            for drive in connectedDrives {
                                let projects = await scanEngine.scanDrive(drive, modelContext: modelContext, maxDepth: scanDepth)
                                NotificationService.notifyScanComplete(driveName: drive.name, projectCount: projects.count)
                            }
                        }
                    } label: {
                        Label("Scan All Drives", systemImage: "arrow.triangle.2.circlepath")
                    }
                    
                    Divider()
                    
                    Button(role: .destructive) {
                        NSApp.terminate(nil)
                    } label: {
                        Label("Quit HDD Catalogue", systemImage: "power")
                    }
                    .keyboardShortcut("q", modifiers: .command)
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color(red: 0.70, green: 0.74, blue: 0.82))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .frame(width: 24)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 12)
        .frame(width: 360)
        .background(
            Color(red: 0.07, green: 0.08, blue: 0.11)
                .ignoresSafeArea()
        )
        .onAppear {
            driveMonitor.startMonitoring(
                modelContext: modelContext,
                scanEngine: scanEngine
            ) { drive in
                Task {
                    let scanned = await scanEngine.scanDrive(drive, modelContext: modelContext, maxDepth: scanDepth)
                    NotificationService.notifyScanComplete(driveName: drive.name, projectCount: scanned.count)
                }
            }
        }
    }
    
    // MARK: - Helpers
    
    private func activeDrivesText(_ count: Int) -> String {
        count == 1 ? "1 active drive" : "\(count) active drives"
    }
    
    private func offlineDrivesText(_ count: Int) -> String {
        count == 1 ? "disconnected drive" : "disconnected drives"
    }
    
    private func formattedCapacityString(_ bytes: Int64) -> String {
        let tb = Double(bytes) / 1_000_000_000_000.0
        if tb >= 1.0 {
            if tb.truncatingRemainder(dividingBy: 1.0) == 0 {
                return String(format: "%.0f TB", tb)
            } else {
                return String(format: "%.1f TB", tb)
            }
        }
        let gb = Double(bytes) / 1_000_000_000.0
        if gb >= 1.0 {
            return String(format: "%.0f GB", gb)
        }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

// MARK: - Menu Bar Drive Row Component

struct MenuBarDriveRow: View {
    let drive: Drive
    let onSelect: () -> Void
    let onRescan: () -> Void
    
    @State private var isHovered = false
    
    var body: some View {
        Button {
            onSelect()
        } label: {
            HStack(alignment: .center, spacing: 12) {
                // Photorealistic Hardware Badge (38x38 square)
                DriveHardwareIcon(drive: drive, size: CGSize(width: 38, height: 38))
                
                // Drive Info & Progress Bar
                VStack(alignment: .leading, spacing: 4) {
                    // Line 1: Drive Name
                    Text(drive.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    
                    // Line 2: Spec (left) & Available (right)
                    HStack {
                        Text(driveSpecText)
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(Color(red: 0.60, green: 0.64, blue: 0.70))
                            .lineLimit(1)
                        
                        Spacer()
                        
                        Text("\(drive.formattedAvailable) free")
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(Color(red: 0.60, green: 0.64, blue: 0.70))
                    }
                    
                    // Line 3: Storage Progress Bar
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            // Dark background track
                            Capsule()
                                .fill(Color(red: 0.16, green: 0.18, blue: 0.23))
                            
                            // Glowing usage bar
                            Capsule()
                                .fill(drive.usageBarColor)
                                .frame(width: max(4, geo.size.width * CGFloat(drive.usagePercentage)))
                                .shadow(color: drive.usageBarColor.opacity(0.55), radius: 4, x: 0, y: 0)
                        }
                    }
                    .frame(height: 6)
                }
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 6)
            .background(
                isHovered
                ? Color.white.opacity(0.04)
                : Color.clear,
                in: RoundedRectangle(cornerRadius: 8)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .contextMenu {
            Button("Show in Catalogue") {
                onSelect()
            }
            Button("Rescan Drive") {
                onRescan()
            }
            if FileManager.default.fileExists(atPath: drive.volumePath) {
                Button("Reveal in Finder") {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: drive.volumePath)
                }
            }
        }
    }
    
    private var driveSpecText: String {
        let capacityStr = formattedCapacity(drive.totalCapacityBytes)
        let typeStr: String
        if !drive.driveType.isEmpty && drive.driveType != "Unknown" {
            typeStr = drive.driveType
        } else {
            typeStr = drive.isSSD ? "SSD" : (drive.isNAS ? "NAS" : "HDD")
        }
        return capacityStr.isEmpty ? typeStr : "\(capacityStr) \(typeStr)"
    }
    
    private func formattedCapacity(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "" }
        let tb = Double(bytes) / 1_000_000_000_000.0
        if tb >= 1.0 {
            if tb.truncatingRemainder(dividingBy: 1.0) == 0 {
                return String(format: "%.0f TB", tb)
            } else {
                return String(format: "%.1f TB", tb)
            }
        }
        let gb = Double(bytes) / 1_000_000_000.0
        if gb >= 1.0 {
            return String(format: "%.0f GB", gb)
        }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
