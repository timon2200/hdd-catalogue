<h1 align="center">HDD Catalogue</h1>

<p align="center">
  <strong>A fast, native macOS app for indexing external hard drives, SSDs, and NAS shares — keeping every creative project searchable, organized, and traceable even when drives are offline.</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/platform-macOS%2014%2B-blue?logo=apple" alt="macOS 14+">
  <img src="https://img.shields.io/badge/swift-5.9%2B-orange?logo=swift&logoColor=white" alt="Swift 5.9+">
  <img src="https://img.shields.io/badge/SwiftData-local%20only-purple" alt="SwiftData">
  <img src="https://img.shields.io/badge/privacy-100%25%20offline-brightgreen" alt="100% Offline">
  <img src="https://img.shields.io/badge/license-MIT-green" alt="MIT License">
</p>

---

## The Problem

Video editors, photographers, and creative teams accumulate dozens of external drives and NAS shares filled with project folders. Finding "that one shoot from two years ago" usually means plugging drives in one by one just to see what is on them.

## The Solution

**HDD Catalogue** runs natively on macOS with a full desktop window and a menu bar companion. Plug in a drive and it automatically detects the hardware, crawls project folders at kernel speed using POSIX filesystem streams, extracts technical media metadata and video keyframe thumbnails, and saves everything in a local SwiftData database so your entire archive stays searchable offline.

- **100% local & private** — No cloud accounts, no telemetry, no AI API keys required. Your catalogue never leaves your Mac.

---

## Features

### Drive & Archive Management
- **Automatic Mount Detection** — Watches `NSWorkspace` mount/unmount events, reads real drive hardware info via DiskArbitration & IOKit (vendor, model, USB/Thunderbolt/SMB protocol, SSD vs HDD vs NAS), and updates online/offline status automatically.
- **Drive Archive & Shelf Tracking** — Dedicated dark-mode Drives Overview with live capacity bars, hardware specs, and customizable physical shelf/box locations (`Shelf A1`, `Box 02`, etc.) so you know exactly which drive to pull off the shelf.
- **Smart Volume Filtering** — Automatically ignores macOS system volumes, `.dmg` disk images, camera SD/CFexpress cards, and small USB flash sticks (< 60 GB) to keep your archive focused on real storage drives.
- **Menu Bar Companion** — Always-accessible menu bar dropdown showing connected and offline drives, free space, and quick navigation.

### High-Speed Project Indexing
- **POSIX Kernel-Stream Scanner** — Crawls drives using BSD/POSIX `fts` and `opendir`/`readdir` with drive-aware bounded concurrency (4 workers for USB HDDs & SMB NAS shares, 8 for SSDs) and zero-overhead cache/trash pruning (`#recycle`, `@eaDir`, `$RECYCLE.BIN`, `node_modules`, render caches, etc.).
- **Creative Metadata Detection** — Automatically detects NLE project files (Premiere Pro, DaVinci Resolve, Final Cut Pro, After Effects, Audition), camera sources (Sony, Canon, Blackmagic, RED, ARRI, Panasonic, etc.), drone footage, shoot days, export/deliverable status, and media breakdown.
- **Video Frame Thumbnails** — Background AVFoundation keyframe extraction plus a 3-tab custom thumbnail picker (custom image drag-and-drop, emoji, or SF Symbols).

### Organization, Search & Analytics
- **Instant Offline Search & `⌘K` Quick Search** — Search across project names, folder names, drives, clients, NLEs, cameras, tags, and notes even when every drive is unplugged.
- **Clients, Tags, Statuses & Notes** — Color-coded clients (20 curated colors), custom tags with autocomplete, workflow statuses (`New`, `In Progress`, `Review`, `Delivered`, `Archived`), favorites/pinning, and full Undo/Redo (`⌘Z`).
- **Storage Dashboard** — Total archive capacity, free space breakdown, per-client storage usage, and drive type analytics.
- **Export** — Export filtered or full catalogues to **CSV** or **JSON**.

### Data Safety & Backups
- **Pre-Flight SQLite Snapshots** — Automatically backs up your SwiftData database before every launch (keeping the last 15 rolling launch backups).
- **Named Snapshots & One-Click Restore** — Create permanent manual snapshots, export the raw SQLite file, or restore a previous snapshot directly from **Settings → Backups & Safety**.
- **JSON Metadata Mirror & Emergency Quarantine** — Mirrors user-assigned clients, tags, statuses, and notes to a lightweight JSON file and quarantines corrupted stores instead of deleting them.

---

## Installation

### Option 1: Build from Source (Recommended — No Developer Account Needed)

Requires **macOS 14.0 (Sonoma)+** and **Xcode 15+**.

```bash
git clone https://github.com/timon2200/hdd-catalogue.git
cd hdd-catalogue
open "HDD Catalogue.xcodeproj"
```

Press **⌘R** in Xcode to build and run. The project uses ad-hoc local signing (`-`), so it builds out of the box without an Apple Developer account.

Or build from the terminal:

```bash
xcodebuild -project "HDD Catalogue.xcodeproj" \
  -scheme "HDD Catalogue" \
  -configuration Release \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=NO \
  build
```

### Option 2: Download from GitHub Releases

1. Download `HDD Catalogue.zip` from [GitHub Releases](https://github.com/timon2200/hdd-catalogue/releases/latest) (when a release tag is published).
2. Unzip and drag **HDD Catalogue.app** into `/Applications`.
3. **First launch (unsigned open-source build):** Because this project is not signed with a paid Apple Developer ID, macOS Gatekeeper may warn that the app cannot be verified. Run:
   ```bash
   xattr -cr "/Applications/HDD Catalogue.app"
   ```
   Then launch **HDD Catalogue** normally.

---

## Where Your Data Lives

All catalogue data stays strictly on your Mac in your user Library folder:
- **Database:** `~/Library/Application Support/HDD_Catalogue.store`
- **Automatic Backups & JSON Mirror:** `~/Library/Application Support/HDD_Catalogue_Backups/`

The app runs unsandboxed (`com.apple.security.app-sandbox = false`) so it can directly inspect mounted `/Volumes/*` drives and SMB/NAS shares without repeated permission prompts. Files on your drives are **read-only** during scanning and are never modified unless you explicitly choose to move a project folder to Trash from the inspector drawer.

---

## Architecture

```text
HDD Catalogue/
├── HDD_CatalogueApp.swift                 # App entry — Main Window, MenuBarExtra, Settings, Sparkle
├── Info.plist                             # App metadata & Sparkle feed config
├── HDD_Catalogue.entitlements             # Unsandboxed volume & network client entitlements
├── Models/
│   ├── Drive.swift                        # External/NAS drive entity (@Model)
│   ├── Project.swift                      # Catalogued project folder (@Model)
│   ├── Client.swift                       # Color-coded client entity (@Model)
│   ├── MediaSummary.swift                 # Media counts + NLE/camera/shoot-day patterns
│   └── ColorPalette.swift                 # 20 curated client colors (thread-safe)
├── Services/
│   ├── DriveMonitor.swift                 # NSWorkspace mount/unmount + DiskArbitration/IOKit inspection
│   ├── ScanEngine.swift                   # POSIX fts/readdir crawler + metadata extraction
│   ├── DatabaseBackupService.swift        # Pre-flight backups, snapshots, quarantine, JSON mirror
│   ├── StorageCalculator.swift            # Capacity & storage aggregation
│   ├── VideoThumbnailService.swift        # Background AVFoundation keyframe extraction
│   ├── ThumbnailManager.swift             # Image resizing, emoji & SF Symbol helpers
│   ├── ExportService.swift                # CSV & JSON catalogue export
│   ├── NotificationService.swift          # macOS UserNotifications wrapper
│   ├── UndoManagerService.swift           # Undo/redo coordinator
│   └── CheckForUpdatesViewModel.swift     # Sparkle 2 updater wrapper
└── Views/
    ├── ContentView.swift                  # NavigationSplitView root & search/filter state
    ├── SidebarView.swift                  # Drives, clients, tags, statuses, dashboard links
    ├── DriveArchiveView.swift             # Dark-mode Drives Overview & shelf location manager
    ├── CatalogueGridView.swift            # Project grid & list views + sorting/filtering
    ├── ProjectCardView.swift              # Project card with drag-drop thumbnail support
    ├── ProjectDrawerView.swift            # Slide-over project inspector & editor
    ├── StorageDashboardView.swift         # Capacity & per-client storage analytics
    ├── ClientManagementView.swift         # Client CRUD & color editor
    ├── ThumbnailPickerView.swift          # Custom image / emoji / SF Symbol picker
    ├── QuickSearchOverlay.swift           # ⌘K Spotlight-style search overlay
    ├── ScanProgressView.swift             # Live scan progress overlay
    ├── MenuBarView.swift                  # Menu bar popover
    ├── TagInputView.swift                 # Tokenized tag chip editor
    ├── TagColorHelper.swift               # Deterministic tag colors
    └── SettingsView.swift                 # General, Scanning, and Backups & Safety tabs
```

### Technical Documentation

- [ARCHITECTURE.md](ARCHITECTURE.md) — System design, data schemas, POSIX crawler, and backup architecture.
- [AGENT_GUIDE.md](AGENT_GUIDE.md) — Codebase map and invariants for contributors and coding agents.
- [ROADMAP.md](ROADMAP.md) — Completed milestones and planned improvements.

---

## License

This project is licensed under the MIT License — see [LICENSE](LICENSE) for details.
