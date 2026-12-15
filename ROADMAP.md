# HDD Catalogue — Roadmap

## Completed

### Core Architecture & Scanning
- [x] Native macOS SwiftUI + SwiftData application with shared `ModelContainer`
- [x] Menu bar companion (`MenuBarExtra`) + full desktop window
- [x] Automatic drive mount/unmount detection (`NSWorkspace`)
- [x] DiskArbitration & IOKit hardware detection (vendor, model, USB/Thunderbolt/SMB bus, SSD/HDD/NAS)
- [x] Smart filtering of system volumes, `.dmg` disk images, camera SD cards, and small USB flash sticks (< 60 GB)
- [x] High-speed POSIX `fts`/`readdir` directory crawler with bounded drive-aware concurrency
- [x] Zero-overhead cache and trash pruning (`#recycle`, `@eaDir`, `$RECYCLE.BIN`, `node_modules`, NLE caches)
- [x] Offline browsing and searching across disconnected drives

### Creative Media Detection
- [x] NLE project file detection (Premiere Pro, DaVinci Resolve, Final Cut Pro, After Effects, Audition)
- [x] Camera source and drone footage folder detection
- [x] Shoot-day folder detection and project completeness scoring
- [x] Media breakdown summary (video, audio, image, project files)
- [x] Background AVFoundation video keyframe thumbnail extraction

### UI, Organization & Analytics
- [x] Drive Archive dark-mode overview with live capacity bars and physical shelf/box locations
- [x] Project grid and list views with sorting, filtering, and favorites/pinning
- [x] Slide-over project inspector drawer with inline editing
- [x] Client management with 20 curated colors
- [x] Tag input with autocomplete, workflow statuses, and free-text notes
- [x] 3-tab custom thumbnail picker (custom image drag-and-drop, emoji, SF Symbols)
- [x] Spotlight-style `⌘K` Quick Search overlay
- [x] Storage Dashboard with capacity and per-client breakdowns
- [x] Full Undo / Redo support (`⌘Z`)
- [x] CSV and JSON catalogue export

### Safety & Updates
- [x] Pre-flight rolling SQLite backups (last 15 launches)
- [x] Manual named snapshots, SQLite export, and in-app restore
- [x] Emergency database quarantine with diagnostic logs
- [x] JSON metadata mirror and reconciliation
- [x] Sparkle 2 OTA update integration + GitHub Actions release workflow

---

## Planned

- [ ] Configurable minimum drive size threshold in Settings (currently 60 GB)
- [ ] Custom excluded folder patterns in Settings
- [ ] Unit tests for `ScanEngine`, `StorageCalculator`, `ExportService`, and `DatabaseBackupService`
- [ ] Drag-and-drop projects between clients in the catalogue view
- [ ] Side-by-side drive comparison and cross-drive duplicate project detection
- [ ] Optional Apple Developer ID signing and notarization for Gatekeeper-free releases
