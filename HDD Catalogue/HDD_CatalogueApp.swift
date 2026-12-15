import SwiftUI
import SwiftData
import Sparkle

@main
struct HDD_CatalogueApp: App {
    @State private var driveMonitor = DriveMonitor()
    @State private var scanEngine = ScanEngine()
    @State private var undoService = UndoManagerService()
    @State private var showMainWindow = false
    @StateObject private var updateViewModel = CheckForUpdatesViewModel()
    
    @Environment(\.scenePhase) private var scenePhase
    
    let sharedModelContainer: ModelContainer = {
        // 1. Safety first: take a pre-flight rotating snapshot before SwiftData touches anything
        DatabaseBackupService.preFlightBackup()
        
        let schema = Schema([
            Drive.self,
            Project.self,
            Client.self
        ])
        let config = ModelConfiguration("HDD_Catalogue", isStoredInMemoryOnly: false)
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            print("⚠️ SwiftData container initialization failed: \(error)")
            // 2. Safe Quarantine: Never delete files silently! Quarantine existing database and log diagnostics
            let quarantineURL = DatabaseBackupService.quarantineFailedStore(error: error)
            if let qPath = quarantineURL?.path {
                print("🛡️ Quarantined database safely to: \(qPath)")
            }
            
            let storeURL = config.url
            let fm = FileManager.default
            autoreleasepool {
                for suffix in ["", "-wal", "-shm"] {
                    let fileURL = URL(fileURLWithPath: storeURL.path + suffix)
                    try? fm.removeItem(at: fileURL)
                }
            }
            do {
                let freshContainer = try ModelContainer(for: schema, configurations: [config])
                // 3. Attempt disaster auto-recovery from JSON metadata mirror
                Task { @MainActor in
                    let restored = DatabaseBackupService.reconcileMetadataFromMirror(modelContext: freshContainer.mainContext)
                    if restored > 0 {
                        print("✨ Auto-recovered \(restored) project metadata entries from JSON mirror!")
                    }
                }
                return freshContainer
            } catch {
                fatalError("Could not create ModelContainer even after emergency reset: \(error)")
            }
        }
    }()
    
    init() {
        UserDefaults.standard.register(defaults: [
            "showNotifications": true,
            "autoScanOnMount": true,
            "scanDepth": 1
        ])
        NotificationService.requestPermission()
        
        let container = sharedModelContainer
        // Reconcile and ensure mirror is fresh
        Task { @MainActor in
            _ = DatabaseBackupService.reconcileMetadataFromMirror(modelContext: container.mainContext)
            DatabaseBackupService.exportMetadataMirror(modelContext: container.mainContext)
        }
    }
    
    var body: some Scene {
        // Main Window (listed first so it opens automatically when launching the app)
        Window("HDD Catalogue", id: "main") {
            ContentView(
                driveMonitor: driveMonitor,
                scanEngine: scanEngine
            )
            .environment(undoService)
            .frame(minWidth: 960, minHeight: 640)
        }
        .defaultSize(width: 1240, height: 820)
        .modelContainer(sharedModelContainer)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    updateViewModel.checkForUpdates()
                }
                .disabled(!updateViewModel.canCheckForUpdates)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo \(undoService.undoManager.undoActionName)") {
                    undoService.undoManager.undo()
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!undoService.undoManager.canUndo)
                
                Button("Redo \(undoService.undoManager.redoActionName)") {
                    undoService.undoManager.redo()
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!undoService.undoManager.canRedo)
            }
            
            CommandGroup(after: .textEditing) {
                Button("Quick Search") {
                    NotificationCenter.default.post(name: .toggleQuickSearch, object: nil)
                }
                .keyboardShortcut("k", modifiers: .command)
            }
        }
        
        // Menu Bar Extra
        MenuBarExtra("HDD Catalogue", systemImage: scanEngine.isScanning ? "externaldrive.badge.timemachine" : "externaldrive.fill") {
            MenuBarView(
                driveMonitor: driveMonitor,
                scanEngine: scanEngine,
                showMainWindow: $showMainWindow
            )
        }
        .menuBarExtraStyle(.window)
        .modelContainer(sharedModelContainer)
        
        // Settings Window
        Settings {
            SettingsView(updateViewModel: updateViewModel)
        }
        .modelContainer(sharedModelContainer)
    }
}
