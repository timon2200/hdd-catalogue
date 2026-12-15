# Agent Instructions for HDD Catalogue

## Primary Documentation References

1. **[AGENT_GUIDE.md](AGENT_GUIDE.md)**: High-density operating manual with the codebase map, architecture overview, and strict coding invariants.
2. **[ARCHITECTURE.md](ARCHITECTURE.md)**: Full system technical specification, SwiftData schemas, POSIX scanning engine, and backup architecture.
3. **[README.md](README.md)**: Project overview, feature list, installation instructions, and build guide.

## Key Rules

- **Language:** Strictly **English** for all UI strings, logs, code comments, and documentation.
- **Privacy:** Never commit personal paths, drive names, client names, databases (`*.store*`, `*.sqlite*`), or Apple Team IDs.
- **SwiftData Delete Rules:** Keep `.nullify` on relationships from `Drive` and `Client` to `Project` (never `.cascade`).
- **Hashing:** Use 64-bit FNV-1a `stableHash` for deterministic persistent keys (never Swift's randomized `hashValue`).
- **File System Traversal:** Use POSIX `fts_open`/`fts_read` and `opendir`/`readdir` for deep scanning (never `FileManager.enumerator`).
- **Concurrency:** Cap concurrent scan workers at **4** for USB/NAS drives and **8** for SSDs.
- **Build Verification:** Verify changes with:
  ```bash
  xcodebuild -project "HDD Catalogue.xcodeproj" -scheme "HDD Catalogue" -configuration Debug build
  ```
