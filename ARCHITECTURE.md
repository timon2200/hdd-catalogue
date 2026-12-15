# HDD Catalogue — System Architecture & Technical Specification

> **A lightweight, unsandboxed macOS application built with SwiftUI and SwiftData that indexes external storage drives and NAS shares, catalogues creative media project folders, and keeps project metadata searchable offline.**

---

## 1. High-Level Architecture Overview

```mermaid
flowchart TD
    subgraph macOS System Layer
        NSWorkspace["NSWorkspace Mount/Unmount Notifications"]
        IOKit["DiskArbitration & IOKit Hardware Inspection"]
        POSIXFS["BSD/POSIX Kernel Streams (fts / opendir / readdir / stat)"]
        AVFoundation["AVFoundation Video Decoders"]
        Sparkle["Sparkle 2 OTA Updater"]
    end

    subgraph Core Services Layer
        DriveMonitor["DriveMonitor (@Observable)"]
        ScanEngine["ScanEngine (@Observable, POSIX fts)"]
        BackupService["DatabaseBackupService (Pre-flight, Snapshot, Mirror)"]
        VideoThumbs["VideoThumbnailService (Background AVAsset Generator)"]
        ThumbManager["ThumbnailManager (Custom Image, Emoji, SF Symbol)"]
        StorageCalc["StorageCalculator (Aggregate Capacities)"]
        ExportService["ExportService (CSV / JSON)"]
        UndoService["UndoManagerService (Undo / Redo)"]
    end

    subgraph Data Persistence Layer (SwiftData)
        ModelContainer["Shared ModelContainer (SQLite Store + WAL)"]
        Drive["Drive (@Model)"]
        Project["Project (@Model)"]
        Client["Client (@Model)"]
        MediaSummary["MediaSummary (JSON Struct)"]
        ColorPalette["ColorPalette (Thread-Safe Lock)"]
    end

    subgraph User Interface Layer (SwiftUI)
        MenuBarView["MenuBarView (MenuBarExtra Popover)"]
        ContentView["ContentView (NavigationSplitView)"]
        SidebarView["SidebarView (Drives, Clients, Tags, Statuses)"]
        DriveArchiveView["DriveArchiveView (Drives Overview & Shelves)"]
        CatalogueGridView["CatalogueGridView (Project Grid / List)"]
        ProjectDrawerView["ProjectDrawerView (Inspector & Editor)"]
        StorageDashboardView["StorageDashboardView (Capacity Analytics)"]
        QuickSearchOverlay["QuickSearchOverlay (⌘K Search)"]
        SettingsView["SettingsView (General, Scanning, Backups)"]
    end

    NSWorkspace -->|DidMount / DidUnmount| DriveMonitor
    IOKit -->|Model / Bus / Serial| DriveMonitor
    DriveMonitor -->|Trigger Auto-Scan| ScanEngine
    POSIXFS -->|Kernel Traversal & stat| ScanEngine
    ScanEngine -->|Persist Metadata| ModelContainer
    ScanEngine -->|Queue Video Extraction| VideoThumbs
    AVFoundation -->|Keyframe Extraction| VideoThumbs
    VideoThumbs -->|Store Thumbnail Blob| ModelContainer
    BackupService -->|Pre-flight Copy & Mirror| ModelContainer

    ModelContainer --- Drive
    ModelContainer --- Project
    ModelContainer --- Client
    Drive -->|Nullify Delete Rule| Project
    Client -->|Nullify Delete Rule| Project

    ModelContainer -->|@Query Reactive Fetch| ContentView
    ModelContainer -->|@Query Reactive Fetch| MenuBarView
    ContentView --> SidebarView
    ContentView --> DriveArchiveView
    ContentView --> CatalogueGridView
    ContentView --> StorageDashboardView
    ContentView --> QuickSearchOverlay
    CatalogueGridView --> ProjectDrawerView
```

---

## 2. Core Design Principles & Constraints

1. **Unsandboxed Native macOS App:**
   - Runs without App Sandbox (`com.apple.security.app-sandbox = false`) to inspect arbitrary `/Volumes/*` mount points, query DiskArbitration/IOKit, and traverse POSIX file descriptors without repeated security-scoped bookmark prompts.
   - Provides a full main window (`Window("HDD Catalogue", id: "main")`), a `MenuBarExtra` companion popover, and a native `Settings` window sharing a single SwiftData `ModelContainer`.

2. **Zero-Overhead POSIX Kernel Streaming:**
   - Directory discovery and recursive analysis use BSD/POSIX `opendir`/`readdir` and `fts_open`/`fts_read` directly on kernel `stat` structs instead of Cocoa `FileManager` enumerators.

3. **100% Local & Offline-First:**
   - Zero cloud AI calls, zero external API keys, and zero telemetry. All metadata persists locally in `~/Library/Application Support/HDD_Catalogue.store`.

4. **Disaster-Resilient Data Persistence:**
   - SwiftData SQLite stores are protected with synchronous pre-flight backups before container initialization, manual named snapshots, corruption quarantine, and a lightweight JSON metadata mirror (`metadata_mirror.json`) for re-linking user metadata.

---

## 3. Data Model Architecture & Schemas

### 3.1 `Drive` (`Models/Drive.swift`)
Represents an external hard drive, SSD, or network-attached storage (NAS) share.

| Field | Type | Description |
|---|---|---|
| `id` | `UUID` (Unique) | Unique identifier |
| `name` | `String` | Volume name (e.g. `Archive_HDD_01`, `Studio_NAS`) |
| `volumePath` | `String` | Mount path (e.g. `/Volumes/Archive_HDD_01`) |
| `serialNumber` | `String` | Hardware serial number, Volume UUID, or 64-bit FNV-1a hash |
| `totalCapacityBytes` | `Int64` | Total volume capacity |
| `availableCapacityBytes` | `Int64` | Available free space |
| `lastScanned` | `Date?` | Timestamp of last completed scan |
| `driveType` | `String` | `"HDD"`, `"SSD"`, `"NAS"`, `"Unknown"` |
| `isConnected` | `Bool` | `true` if currently mounted; `false` if offline |
| `hardwareModel` | `String?` | Detected hardware model string (e.g. `Samsung T7`, `Synology DiskStation`) |
| `busType` | `String?` | `"USB 3.0"`, `"USB 3.2"`, `"Thunderbolt"`, `"SMB"`, `"NFS"`, `"AFP"` |
| `location` | `String?` | User-assigned physical shelf / storage box location |
| `lastConnectedDate` | `Date?` | Timestamp of last detected mount |
| `projects` | `[Project]` | Relationship (`deleteRule: .nullify, inverse: \Project.drive`) |

### 3.2 `Project` (`Models/Project.swift`)
Represents an indexed project folder on a drive.

| Field | Type | Description |
|---|---|---|
| `id` | `UUID` (Unique) | Unique project identifier |
| `folderName` | `String` | Directory name on disk |
| `displayName` | `String` | User-editable display name |
| `folderPath` | `String` | Full path to the project directory |
| `projectType` | `String` | `"Video Edit"`, `"Photography"`, `"Audio"`, `"3D/Motion"`, `"Development"`, `"Unknown"` |
| `sizeBytes` | `Int64` | Total recursive byte size on disk |
| `fileCount` | `Int` | Total count of files contained |
| `dateModified` | `Date?` | File system modification date |
| `dateCreated` | `Date?` | File system creation date |
| `isEdited` | `Bool` | `true` if manually overridden by user |
| `isFavorite` | `Bool` | `true` if pinned to top |
| `thumbnailTypeRaw` | `String` | `"icon"`, `"emoji"`, `"image"`, `"auto"`, `"videoFrame"` |
| `thumbnailData` | `Data?` (`.externalStorage`) | Compressed PNG/JPEG thumbnail blob |
| `thumbnailEmoji` | `String?` | Custom emoji representation |
| `thumbnailIconName` | `String?` | SF Symbol icon name |
| `detectedNLEs` | `[String]` | Detected editors (`"Premiere Pro"`, `"DaVinci Resolve"`, `"Final Cut Pro"`, `"After Effects"`, `"Adobe Audition"`) |
| `nleProjectFileDate` | `Date?` | Timestamp of latest NLE project file |
| `mediaSummaryJSON` | `String?` | Encoded `MediaSummary` breakdown |
| `hasExports` | `Bool` | `true` if an export/deliverables folder or rendered output was detected |
| `isDelivered` | `Bool` | `true` if final deliverables are present |
| `cameraSources` | `[String]` | Detected camera models (`"FX3"`, `"A7SIII"`, `"BMPCC6K"`, etc.) |
| `hasDroneFootage` | `Bool` | `true` if drone footage folders detected |
| `shootDayCount` | `Int` | Number of detected shoot days |
| `shootDayFolders` | `[String]` | Names of shoot day subfolders |
| `projectCompleteness` | `Double` | `0.0`–`1.0` calculated project stage score |
| `tags` | `[String]` | User tags |
| `notes` | `String` | Free-text notes |
| `statusRaw` | `String` | `"new"`, `"inProgress"`, `"review"`, `"delivered"`, `"archived"` |
| `drive` | `Drive?` | Parent drive reference |
| `client` | `Client?` | Assigned client reference |

### 3.3 `Client` (`Models/Client.swift`)
Represents a client profile with color coding.

| Field | Type | Description |
|---|---|---|
| `id` | `UUID` (Unique) | Unique client ID |
| `name` | `String` | Client name |
| `colorHex` | `String` | Assigned color hex code from `ColorPalette` |
| `sortOrder` | `Int` | Sidebar display order |
| `projects` | `[Project]` | Relationship (`deleteRule: .nullify, inverse: \Project.client`) |

---

## 4. Core Services

### 4.1 `ScanEngine` (`Services/ScanEngine.swift`)
- Discovers top-level project folders up to configurable `scanDepth` (1–5) using POSIX `opendir`/`readdir`.
- Skips dot-folders, `#recycle`, `@eaDir`, `$RECYCLE.BIN`, `node_modules`, `.git`, render caches, and proxy folders in zero overhead.
- Crawls project folders with `fts_open`/`fts_read` using bounded concurrency (4 workers on USB HDD/NAS, 8 on SSD).
- Persists updates to SwiftData, immediately clears `isScanning`, and extracts video frame thumbnails asynchronously via `VideoThumbnailService`.

### 4.2 `DriveMonitor` (`Services/DriveMonitor.swift`)
- Observes `NSWorkspace.didMountNotification` and `NSWorkspace.didUnmountNotification`.
- Uses DiskArbitration & IOKit to detect hardware vendor, model, bus protocol, serial number, SSD/HDD status, and NAS mount host.
- Filters out internal macOS system volumes, `.dmg` disk images, camera SD/CFexpress cards, and small USB flash sticks (< 60 GB).
- Computes deterministic 64-bit FNV-1a fallback hashes (`stableHash`) when hardware serials are unavailable.

### 4.3 `DatabaseBackupService` (`Services/DatabaseBackupService.swift`)
- **Pre-Flight Backup (`preFlightBackup`):** Copies `HDD_Catalogue.store` (+ `-wal`, `-shm`, `.HDD_Catalogue_SUPPORT`) before `ModelContainer` opens, keeping the latest 15 automated backups.
- **Manual Snapshot (`createManualBackup`):** Permanent named backups excluded from auto-pruning.
- **Emergency Quarantine (`quarantineFailedStore`):** Preserves failed stores with a diagnostic report instead of deleting data.
- **JSON Metadata Mirror (`exportMetadataMirror` / `reconcileMetadataFromMirror`):** Exports and reconciles user-assigned clients, tags, notes, statuses, and favorites.

---

## 5. Build & Verification

### Prerequisites
- macOS 14.0 (Sonoma) or newer
- Xcode 15.0+ / Swift 5.9+

### Build Commands

```bash
# Debug Build (ad-hoc signed — no Developer ID required)
xcodebuild -project "HDD Catalogue.xcodeproj" -scheme "HDD Catalogue" -configuration Debug build

# Release Build
xcodebuild -project "HDD Catalogue.xcodeproj" -scheme "HDD Catalogue" -configuration Release build
```
