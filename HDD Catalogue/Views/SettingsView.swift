import SwiftUI
import SwiftData
import ServiceManagement
import UniformTypeIdentifiers

/// Settings view for scan preferences, general behavior, and database management.
struct SettingsView: View {
    @ObservedObject var updateViewModel: CheckForUpdatesViewModel
    @Environment(\.modelContext) private var modelContext
    @State private var scanDepth: Int = 1
    @State private var loginItemError: String?
    
    // Database stats
    @State private var projectCount: Int = 0
    @State private var driveCount: Int = 0
    @State private var clientCount: Int = 0
    @State private var databaseSizeBytes: Int64 = 0
    
    @AppStorage("scanDepth") private var storedScanDepth = 1
    @AppStorage("launchAtLogin") private var launchAtLogin = false
    @State private var isUpdatingLaunchAtLogin = false
    @AppStorage("autoScanOnMount") private var autoScanOnMount = true
    @AppStorage("showNotifications") private var showNotifications = true
    // Backup state
    @State private var backups: [DatabaseBackupService.BackupItem] = []
    @State private var backupSuccessMessage: String?
    @State private var backupErrorMessage: String?
    @State private var selectedBackupToRestore: DatabaseBackupService.BackupItem?
    @State private var showRestoreConfirm = false
    @State private var showCustomSnapshotSheet = false
    @State private var customSnapshotLabel = ""
    @State private var showRebuildConfirm = false
    
    var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }
            
            scanTab
                .tabItem {
                    Label("Scanning", systemImage: "doc.viewfinder")
                }
            
            backupTab
                .tabItem {
                    Label("Backups & Safety", systemImage: "shield.lefthalf.filled")
                }
        }
        .frame(width: 540, height: 560)
        .onAppear {
            NSApp.activate(ignoringOtherApps: true)
            scanDepth = storedScanDepth
            refreshStats()
        }
    }
    
    private func refreshStats() {
        databaseSizeBytes = computeDatabaseSize()
        projectCount = (try? modelContext.fetchCount(FetchDescriptor<Project>())) ?? 0
        driveCount = (try? modelContext.fetchCount(FetchDescriptor<Drive>())) ?? 0
        clientCount = (try? modelContext.fetchCount(FetchDescriptor<Client>())) ?? 0
        backups = DatabaseBackupService.listBackups()
    }
    
    // MARK: - General Tab
    
    private var generalTab: some View {
        Form {
            Section {
                Toggle("Launch at Login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, newValue in
                        guard !isUpdatingLaunchAtLogin else { return }
                        toggleLaunchAtLogin(newValue)
                    }
                
                if let error = loginItemError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                
                Toggle("Show Notifications", isOn: $showNotifications)
                
                Toggle("Auto-scan on Drive Mount", isOn: $autoScanOnMount)
            } header: {
                Text("Behavior")
            }
            
            Section {
                HStack {
                    Text("HDD Catalogue")
                        .fontWeight(.semibold)
                    Spacer()
                    Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"))")
                        .foregroundStyle(.secondary)
                }
                
                Button("Check for Updates…") {
                    updateViewModel.checkForUpdates()
                }
                .disabled(!updateViewModel.canCheckForUpdates)
                
                Toggle("Automatically check for updates", isOn: $updateViewModel.automaticallyChecksForUpdates)
            } header: {
                Text("About")
            }
        }
        .formStyle(.grouped)
        .padding()
    }
    
    // MARK: - Backups & Safety Tab
    
    private var backupTab: some View {
        Form {
            // Live Database Overview
            Section {
                HStack {
                    Label("Live Database Size", systemImage: "internaldrive")
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: databaseSizeBytes, countStyle: .file))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                
                HStack {
                    Label("Catalogued Content", systemImage: "square.stack.3d.up")
                    Spacer()
                    Text("\(projectCount) proj · \(driveCount) drives · \(clientCount) clients")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                
                HStack(spacing: 12) {
                    Button {
                        DatabaseBackupService.exportMetadataMirror(modelContext: modelContext)
                        backupSuccessMessage = "Metadata mirror saved to disk!"
                    } label: {
                        Label("Save Metadata Mirror", systemImage: "arrow.triangle.2.circlepath.doc.on.clipboard")
                    }
                    .help("Saves lightweight JSON mirror of clients, tags, notes, and statuses")
                    
                    Spacer()
                    
                    Button {
                        let count = DatabaseBackupService.reconcileMetadataFromMirror(modelContext: modelContext)
                        if count > 0 {
                            backupSuccessMessage = "Reconciled \(count) metadata entries from mirror!"
                        } else {
                            backupSuccessMessage = "All projects are already up to date."
                        }
                    } label: {
                        Label("Reconcile from Mirror", systemImage: "sparkles")
                    }
                    .help("Re-links clients and custom statuses if database was refreshed")
                }
            } header: {
                Text("Database Status & Mirror")
            }
            
            // Backup Actions
            Section {
                HStack(spacing: 12) {
                    Button {
                        showCustomSnapshotSheet = true
                    } label: {
                        Label("Create Snapshot Now", systemImage: "camera.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    
                    Button {
                        DatabaseBackupService.openBackupsFolderInFinder()
                    } label: {
                        Label("Show in Finder", systemImage: "folder")
                    }
                    
                    Spacer()
                    
                    Button {
                        exportDatabaseFile()
                    } label: {
                        Label("Export SQLite", systemImage: "square.and.arrow.up")
                    }
                }
                
                if let msg = backupSuccessMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.green)
                }
                if let err = backupErrorMessage {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            } header: {
                Text("Backup Actions")
            }
            
            // Available Snapshots List
            Section {
                if backups.isEmpty {
                    Text("No backup snapshots found yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    List {
                        ForEach(backups) { item in
                            HStack {
                                Image(systemName: item.isEmergency ? "exclamationmark.shield.fill" : (item.isManual ? "star.fill" : "clock.arrow.circlepath"))
                                    .foregroundStyle(item.isEmergency ? .red : (item.isManual ? .yellow : .blue))
                                    .font(.system(size: 14))
                                
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .font(.system(size: 12, weight: .medium))
                                        .lineLimit(1)
                                    Text("\(item.formattedDate) · \(item.formattedSize)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                
                                Spacer()
                                
                                Button("Restore") {
                                    selectedBackupToRestore = item
                                    showRestoreConfirm = true
                                }
                                .font(.caption)
                                .buttonStyle(.bordered)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    .frame(minHeight: 120, maxHeight: 180)
                }
            } header: {
                Text("Saved Snapshots (\(backups.count))")
            }
            
            // Danger Zone
            Section {
                Button(role: .destructive) {
                    showRebuildConfirm = true
                } label: {
                    Label("Rebuild Database (Safe Reset)", systemImage: "arrow.triangle.2.circlepath")
                }
                .alert("Rebuild Database?", isPresented: $showRebuildConfirm) {
                    Button("Cancel", role: .cancel) { }
                    Button("Rebuild", role: .destructive) {
                        rebuildDatabase()
                    }
                } message: {
                    Text("A safety snapshot will be automatically created before resetting. The app will restart and re-scan your drives.\n\nFiles on disk are never touched.")
                }
            } header: {
                Text("Danger Zone")
            }
        }
        .formStyle(.grouped)
        .padding()
        .sheet(isPresented: $showCustomSnapshotSheet) {
            VStack(spacing: 16) {
                Text("Create Named Backup Snapshot")
                    .font(.headline)
                
                TextField("Snapshot Label (e.g. before_refactor)", text: $customSnapshotLabel)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 280)
                
                HStack {
                    Button("Cancel") {
                        showCustomSnapshotSheet = false
                        customSnapshotLabel = ""
                    }
                    
                    Button("Create Snapshot") {
                        let label = customSnapshotLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                        DatabaseBackupService.createManualBackup(label: label.isEmpty ? "manual" : label)
                        showCustomSnapshotSheet = false
                        customSnapshotLabel = ""
                        refreshStats()
                        backupSuccessMessage = "Snapshot created successfully!"
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(24)
            .frame(width: 340)
        }
        .alert("Restore Backup Snapshot?", isPresented: $showRestoreConfirm) {
            Button("Cancel", role: .cancel) { }
            Button("Restore & Restart", role: .destructive) {
                if let item = selectedBackupToRestore {
                    do {
                        try DatabaseBackupService.restoreBackup(from: item.url)
                        relaunchApp()
                    } catch {
                        backupErrorMessage = "Failed to restore: \(error.localizedDescription)"
                    }
                }
            }
        } message: {
            if let item = selectedBackupToRestore {
                Text("Restoring '\(item.name)' will replace the active database.\n\nA safety backup of current live data will be saved automatically first. The app will restart to apply.")
            }
        }
    }
    
    // MARK: - Scan Tab
    
    private var scanTab: some View {
        Form {
            Section {
                Stepper("Scan Depth: \(scanDepth) levels", value: $scanDepth, in: 1...5)
                    .onChange(of: scanDepth) { _, newValue in
                        storedScanDepth = newValue
                    }
                
                Text("Level 1 = projects at drive root. Increase if projects are nested inside client/year subfolders.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Folder Scanning")
            }
            
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Ignored volumes:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("SD Cards, Disk Images (.dmg), macOS System Partitions, USB sticks < 60 GB")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    
                    Divider()
                        .padding(.vertical, 4)
                    
                    Text("Excluded directories:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(".Trash, .Spotlight-V100, .fseventsd, node_modules, .git, __pycache__, Cache, .TemporaryItems, .app, .pkg")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .textSelection(.enabled)
                }
            } header: {
                Text("Filters")
            }
        }
        .formStyle(.grouped)
        .padding()
    }
    
    // MARK: - Helpers
    
    private func toggleLaunchAtLogin(_ enabled: Bool) {
        isUpdatingLaunchAtLogin = true
        defer {
            DispatchQueue.main.async {
                isUpdatingLaunchAtLogin = false
            }
        }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginItemError = nil
        } catch {
            loginItemError = "Failed to update login item: \(error.localizedDescription)"
            launchAtLogin = !enabled
        }
    }
    
    private func rebuildDatabase() {
        // Always take a full safety snapshot first!
        DatabaseBackupService.createManualBackup(label: "pre_rebuild_safety")
        
        let config = ModelConfiguration("HDD_Catalogue", isStoredInMemoryOnly: false)
        let storeURL = config.url
        let fm = FileManager.default
        for suffix in ["", "-wal", "-shm"] {
            let fileURL = URL(fileURLWithPath: storeURL.path + suffix)
            try? fm.removeItem(at: fileURL)
        }
        
        relaunchApp()
    }
    
    /// Relaunches the app cleanly after a brief delay so the current process releases SQLite locks first.
    private func relaunchApp() {
        let bundlePath = Bundle.main.bundlePath
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 0.6 && open -n \"$1\"", "--", bundlePath]
        try? process.run()
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            NSApplication.shared.terminate(nil)
        }
    }
    
    private func computeDatabaseSize() -> Int64 {
        let config = ModelConfiguration("HDD_Catalogue", isStoredInMemoryOnly: false)
        let storeURL = config.url
        let fm = FileManager.default
        var total: Int64 = 0
        for suffix in ["", "-wal", "-shm"] {
            let fileURL = URL(fileURLWithPath: storeURL.path + suffix)
            if let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
               let size = attrs[.size] as? Int64 {
                total += size
            }
        }
        return total
    }
    
    private func exportDatabaseFile() {
        let config = ModelConfiguration("HDD_Catalogue", isStoredInMemoryOnly: false)
        let storeURL = config.url
        
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "HDD_Catalogue.sqlite"
        panel.allowedContentTypes = [UTType.database]
        panel.canCreateDirectories = true
        
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        
        let fm = FileManager.default
        try? fm.removeItem(at: dest)
        do {
            try fm.copyItem(at: storeURL, to: dest)
        } catch {
            print("Failed to export database: \(error)")
        }
    }
}
