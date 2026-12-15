# AGENT_GUIDE.md — Contributor & AI Agent Operating Manual

This document is a concise technical guide to the **HDD Catalogue** codebase for contributors and coding agents.

---

## 1. 30-Second Mental Model

**HDD Catalogue** is a native, 100% local macOS app written in **Swift 5.9+ / SwiftUI / SwiftData**. It monitors external drives and NAS shares on mount, scans project folders using BSD/POSIX kernel streams (`fts` / `opendir` / `readdir`), extracts creative metadata (NLEs, cameras, drone footage, shoot days, exports) and video keyframe thumbnails, and keeps the full catalogue searchable offline.

### System Lifecycle
```text
[App Launch]
    ├── 1. DatabaseBackupService.preFlightBackup() (Snapshot store to ~/Library/Application Support/HDD_Catalogue_Backups/)
    ├── 2. Initialize Shared ModelContainer (SwiftData SQLite + WAL)
    ├── 3. Reconcile & export JSON metadata mirror
    ├── 4. DriveMonitor initializes NSWorkspace mount/unmount observers
    └── 5. Render Main Window (ContentView), MenuBarExtra (MenuBarView), and Settings (SettingsView)
            │
[Drive Mounts: /Volumes/<DriveName>]
    ├── 1. DriveMonitor filters out system volumes, DMGs, SD cards, and <60 GB USB sticks
    ├── 2. Inspects hardware via DiskArbitration / IOKit and computes stable serial/FNV-1a ID
    ├── 3. Marks drive connected and triggers ScanEngine.scanDrive (if autoScanOnMount enabled)
    └── 4. ScanEngine crawls folders with bounded POSIX workers, saves SwiftData, and queues AVFoundation thumbnails
```

---

## 2. File & Architecture Map (31 Swift Files)

```text
HDD Catalogue/
├── HDD_CatalogueApp.swift                  # Entry point; pre-flight backup; shared ModelContainer; scenes
├── Models/
│   ├── Drive.swift                         # External/NAS drive entity (@Model); .nullify relationship to Project
│   ├── Project.swift                       # Catalogued project folder (@Model); NLEs, cameras, tags, status
│   ├── Client.swift                        # Client entity (@Model); colorHex; .nullify relationship to Project
│   ├── MediaSummary.swift                  # Media file counts + pre-tokenized NLE/camera/drone patterns
│   └── ColorPalette.swift                  # 20 curated client colors with NSLock synchronization
├── Services/
│   ├── DriveMonitor.swift                  # NSWorkspace mount/unmount listener + DiskArbitration/IOKit inspection
│   ├── ScanEngine.swift                    # POSIX (fts/readdir) crawler; bounded concurrency; metadata detection
│   ├── DatabaseBackupService.swift         # Pre-flight backups, manual snapshots, quarantine, JSON metadata mirror
│   ├── StorageCalculator.swift             # Capacity deduplication and aggregate storage math
│   ├── VideoThumbnailService.swift         # Background AVFoundation keyframe extraction
│   ├── ThumbnailManager.swift              # Image resizing + emoji/SF Symbol defaults
│   ├── ExportService.swift                 # CSV and JSON export via NSSavePanel
│   ├── NotificationService.swift           # macOS UserNotifications wrapper
│   ├── UndoManagerService.swift            # Undo/redo helper for project & client edits
│   └── CheckForUpdatesViewModel.swift      # Sparkle 2 OTA updater wrapper
└── Views/
    ├── ContentView.swift                   # NavigationSplitView container; search/filter state; ⌘K coordinator
    ├── SidebarView.swift                   # Drives, clients, tags, statuses, dashboard/archive navigation
    ├── DriveArchiveView.swift              # Dark-mode Drives Overview & shelf/hardware popovers
    ├── CatalogueGridView.swift             # Project grid & list view with sorting and filtering
    ├── ProjectCardView.swift               # Project card with drag-and-drop thumbnail support
    ├── ProjectDrawerView.swift             # Slide-over project inspector & editor
    ├── StorageDashboardView.swift          # Capacity charts and per-client storage breakdown
    ├── ClientManagementView.swift          # Client CRUD editor with color picker
    ├── ThumbnailPickerView.swift           # 3-tab thumbnail picker (Image, Emoji, SF Symbol)
    ├── QuickSearchOverlay.swift            # Spotlight-style ⌘K search overlay
    ├── ScanProgressView.swift              # Animated scan progress ring overlay
    ├── MenuBarView.swift                   # Menu bar dropdown UI
    ├── TagInputView.swift                  # Tokenized tag chip input field
    ├── TagColorHelper.swift                # Deterministic tag color helper
    └── SettingsView.swift                  # General, Scanning, and Backups & Safety tabs
```

---

## 3. Coding Invariants

1. **SwiftData Relationships Use `.nullify`:** Keep `.nullify` on `Drive -> Project` and `Client -> Project` relationships (never `.cascade` at the schema level).
2. **Deterministic Hashing (`stableHash`):** Never use Swift's randomized `String.hashValue` for persistent IDs or drive serial fallbacks; use the 64-bit FNV-1a `stableHash`.
3. **POSIX File Traversal:** Use POSIX `fts_open`/`fts_read` and `opendir`/`readdir` for deep scanning rather than `FileManager.default.enumerator`.
4. **Zero-Overhead Prefix Pruning:** Always skip `.` hidden items, `#` NAS snapshots/recycle bins, `@` Synology dirs, and `$` Windows recycle bins first in `ScanEngine.shouldSkip`.
5. **Bounded Concurrency:** Keep scan concurrency capped at 4 workers for USB HDDs/NAS shares and 8 for SSDs.
6. **Thread Safety:** Keep SwiftData `ModelContext` mutations on `@MainActor` and heavy filesystem/video I/O off the main actor. Protect shared mutable state with locks.
7. **English UI & Docs:** Keep all UI strings, logs, comments, and documentation in English.
8. **Preserve User Data Compatibility:** Never make destructive SwiftData schema changes without preserving pre-flight backups and existing user store compatibility.

---

## 4. Build & Verification

```bash
# Debug build
xcodebuild -project "HDD Catalogue.xcodeproj" -scheme "HDD Catalogue" -configuration Debug build

# Release build
xcodebuild -project "HDD Catalogue.xcodeproj" -scheme "HDD Catalogue" -configuration Release build
```
