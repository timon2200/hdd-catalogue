import SwiftUI
import SwiftData

/// Main content view with NavigationSplitView — sidebar + detail grid.
/// Lightweight, fast, zero-AI architecture.
struct ContentView: View {
    let driveMonitor: DriveMonitor
    let scanEngine: ScanEngine
    
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Drive.name) private var drives: [Drive]
    @Query(sort: \Client.name) private var clients: [Client]
    @Query private var projects: [Project]
    
    @State private var selectedDrive: Drive?
    @State private var selectedClient: Client?
    @State private var searchText = ""
    @State private var debouncedSearchText = ""
    @State private var searchDebounceTask: Task<Void, Never>?
    
    // Advanced filters
    @State private var showFilters = false
    @State private var filterType: String = "All"
    @State private var filterDateFrom: Date?
    @State private var filterDateTo: Date?
    @State private var filterMinSize: Int64 = 0
    @State private var filterNLE: String = "All NLEs"
    @State private var filterStatus: String = "All Statuses"
    @State private var filterTags: Set<String> = []
    @State private var showQuickSearch = false
    @State private var showStorageDashboard = false
    @State private var showDriveArchive = true
    
    // Detail Drawer
    @State private var drawerProject: Project?
    
    @AppStorage("autoScanOnMount") private var autoScanOnMount = true
    @AppStorage("scanDepth") private var scanDepth = 1
    
    // MARK: - Computed Properties
    
    /// Only projects that belong to a valid catalogued drive (excludes any orphaned records)
    var validProjects: [Project] {
        projects.filter { $0.drive != nil }
    }
    
    var filteredProjects: [Project] {
        var result = validProjects
        
        // Filter by drive
        if let drive = selectedDrive {
            result = result.filter { $0.drive?.id == drive.id }
        }
        
        // Filter by client
        if let client = selectedClient {
            result = result.filter { $0.client?.id == client.id }
        }
        
        // Filter by search (uses debounced text to avoid lag)
        if !debouncedSearchText.isEmpty {
            let query = debouncedSearchText.lowercased()
            result = result.filter { project in
                project.displayName.lowercased().contains(query) ||
                project.folderName.lowercased().contains(query) ||
                project.projectType.lowercased().contains(query) ||
                (project.client?.name.lowercased().contains(query) ?? false) ||
                (project.drive?.name.lowercased().contains(query) ?? false) ||
                project.detectedNLEs.contains(where: { $0.lowercased().contains(query) }) ||
                project.cameraSources.contains(where: { $0.lowercased().contains(query) }) ||
                project.tags.contains(where: { $0.lowercased().contains(query) }) ||
                project.notes.lowercased().contains(query)
            }
        }
        
        // Advanced filter: project type
        if filterType != "All" {
            result = result.filter { $0.projectType == filterType }
        }
        
        // Advanced filter: NLE
        if filterNLE != "All NLEs" {
            result = result.filter { $0.detectedNLEs.contains(filterNLE) }
        }
        
        // Advanced filter: date range
        if let from = filterDateFrom {
            result = result.filter { ($0.projectDate ?? .distantPast) >= from }
        }
        if let to = filterDateTo {
            result = result.filter { ($0.projectDate ?? .distantFuture) <= to }
        }
        
        // Advanced filter: minimum size
        if filterMinSize > 0 {
            result = result.filter { $0.sizeBytes >= filterMinSize }
        }
        
        // Status filter
        if filterStatus != "All Statuses" {
            result = result.filter { $0.statusRaw == filterStatus }
        }
        
        // Tag filter
        if !filterTags.isEmpty {
            result = result.filter { project in
                filterTags.isSubset(of: Set(project.tags))
            }
        }
        
        return result
    }
    
    var displayedProjects: [Project] {
        filteredProjects
    }
    
    var isDashboardVisible: Bool {
        selectedDrive == nil &&
        selectedClient == nil &&
        filterStatus == "All Statuses" &&
        filterTags.isEmpty &&
        searchText.isEmpty
    }
    
    // MARK: - Body
    
    var body: some View {
        NavigationSplitView {
            sidebarContent
        } detail: {
            ZStack {
                detailContent
                
                if scanEngine.isScanning {
                    ScanProgressView(scanEngine: scanEngine)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: scanEngine.isScanning)
        }
        .searchable(text: $searchText, prompt: "Search projects, drives, clients, cameras, tags…")
        .onChange(of: searchText) { _, newValue in
            if newValue.isEmpty {
                searchDebounceTask?.cancel()
                debouncedSearchText = ""
            } else {
                // Automatically switch to project results when searching from the toolbar
                if showDriveArchive || showStorageDashboard {
                    showDriveArchive = false
                    showStorageDashboard = false
                }
                triggerDebouncedSearch(newValue)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openProjectDetail)) { notification in
            if let projectId = notification.object as? UUID,
               let project = validProjects.first(where: { $0.id == projectId }) {
                selectedDrive = project.drive
                selectedClient = nil
                showDriveArchive = false
                showStorageDashboard = false
                drawerProject = project
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleQuickSearch)) { _ in
            showQuickSearch.toggle()
        }
        .onReceive(NotificationCenter.default.publisher(for: .openDriveInCatalogue)) { notification in
            if let driveId = notification.object as? UUID,
               let drive = drives.first(where: { $0.id == driveId }) {
                selectedDrive = drive
                selectedClient = nil
                showStorageDashboard = false
                showDriveArchive = false
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openCatalogueArchive)) { _ in
            selectedDrive = nil
            selectedClient = nil
            showDriveArchive = true
            showStorageDashboard = false
        }
        .toolbar {
            toolbarContent
        }
        .onAppear {
            setupDriveMonitoring()
        }
        .onDisappear {
            searchDebounceTask?.cancel()
        }
    }
    
    // MARK: - Subviews
    
    @ViewBuilder
    private var sidebarContent: some View {
        SidebarView(
            drives: drives,
            clients: clients,
            projects: validProjects,
            selectedDrive: $selectedDrive,
            selectedClient: $selectedClient,
            filterStatus: $filterStatus,
            filterTags: $filterTags,
            scanEngine: scanEngine,
            onScanDrive: { drive in
                selectedDrive = drive
                selectedClient = nil
                showStorageDashboard = false
                showDriveArchive = false
                Task { await scanDrive(drive) }
            },
            onScanAll: {
                showStorageDashboard = false
                Task { await scanAllDrives() }
            },
            showStorageDashboard: $showStorageDashboard,
            showDriveArchive: $showDriveArchive
        )
        .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 320)
        .onChange(of: selectedDrive) { _, newValue in
            if newValue != nil {
                showStorageDashboard = false
                showDriveArchive = false
            }
        }
        .onChange(of: selectedClient) { _, newValue in
            if newValue != nil {
                showStorageDashboard = false
                showDriveArchive = false
            }
        }
    }
    
    @ViewBuilder
    private var detailContent: some View {
        HStack(spacing: 0) {
            ZStack {
                Group {
                    if showDriveArchive {
                        DriveArchiveView(
                            drives: Array(drives),
                            projects: validProjects,
                            scanEngine: scanEngine,
                            onSelectDrive: { drive in
                                selectedDrive = drive
                                selectedClient = nil
                                showDriveArchive = false
                                showStorageDashboard = false
                            },
                            onSelectProject: { project in
                                selectedDrive = project.drive
                                selectedClient = nil
                                showDriveArchive = false
                                showStorageDashboard = false
                                drawerProject = project
                            },
                            onRescanDrive: { drive in
                                Task { await scanDrive(drive) }
                            },
                            onScanAll: {
                                Task { await scanAllDrives() }
                            }
                        )
                    } else if showStorageDashboard {
                        StorageDashboardView(
                            drives: Array(drives),
                            projects: validProjects,
                            clients: Array(clients)
                        )
                    } else {
                        CatalogueGridView(
                            projects: displayedProjects,
                            allProjects: validProjects,
                            clients: clients,
                            selectedDrive: selectedDrive,
                            searchText: $searchText,
                            selectedClient: $selectedClient,
                            showFilters: $showFilters,
                            filterType: $filterType,
                            filterNLE: $filterNLE,
                            filterStatus: $filterStatus,
                            filterTags: $filterTags,
                            selectedProject: $drawerProject,
                            scanEngine: scanEngine,
                            onRescanDrive: { drive in
                                Task { await scanDrive(drive) }
                            },
                            onBackToDrives: {
                                selectedDrive = nil
                                showDriveArchive = true
                                showStorageDashboard = false
                            }
                        )
                    }
                }
                .transition(.opacity)
                
                // Quick Search ⌘K overlay
                if showQuickSearch {
                    QuickSearchOverlay(isPresented: $showQuickSearch)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.15), value: showQuickSearch)
            
            if let project = drawerProject {
                ProjectDrawerView(
                    project: project,
                    isPresented: $drawerProject
                )
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: drawerProject?.id)
    }
    
    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .automatic) {
            Button {
                showFilters.toggle()
            } label: {
                Label("Filters", systemImage: showFilters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
            }
            .help("Toggle advanced filters")
            
            Menu {
                Button("Export as CSV…") {
                    ExportService.exportCSV(projects: filteredProjects)
                }
                Button("Export as JSON…") {
                    ExportService.exportJSON(projects: filteredProjects)
                }
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .disabled(filteredProjects.isEmpty)
            
            SettingsLink {
                Label("Settings", systemImage: "gearshape")
            }
            .help("Settings (⌘,)")
        }
    }
    
    // MARK: - Search Debouncing
    
    private func triggerDebouncedSearch(_ queryText: String) {
        searchDebounceTask?.cancel()
        searchDebounceTask = Task {
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                debouncedSearchText = queryText
            }
        }
    }
    
    // MARK: - Drive Monitoring & Scanning
    
    private func setupDriveMonitoring() {
        Task { @MainActor in
            driveMonitor.startMonitoring(
                modelContext: modelContext,
                scanEngine: scanEngine
            ) { drive in
                if autoScanOnMount {
                    Task { await scanDrive(drive) }
                }
            }
        }
    }
    
    private func scanAllDrives() async {
        let connectedDrives = drives.filter(\.isConnected)
        for drive in connectedDrives {
            await scanDrive(drive)
        }
    }
    
    private func scanDrive(_ drive: Drive) async {
        let scannedProjects = await scanEngine.scanDrive(drive, modelContext: modelContext, maxDepth: scanDepth)
        DatabaseBackupService.exportMetadataMirror(modelContext: modelContext)
        NotificationService.notifyScanComplete(driveName: drive.name, projectCount: scannedProjects.count)
    }
}
