import Foundation

/// Helper for calculating total storage and available space across drives,
/// with intelligent deduplication for shared NAS (Network Attached Storage) pools.
struct StorageCalculator {
    
    /// Calculates the total physical and network storage capacity across a set of drives.
    /// Deduplicates shared NAS storage pools (e.g. multiple SMB shares pointing to the same server/pool).
    static func totalCapacity(for drives: [Drive]) -> Int64 {
        var directCapacity: Int64 = 0
        var nasPools: [String: Int64] = [:]
        
        for drive in drives {
            if drive.driveType == "NAS" {
                // Key by hardware model or server identifier if available, or by capacity fingerprint
                let key = nasPoolKey(for: drive)
                // Use the largest reported capacity for the pool
                nasPools[key] = max(nasPools[key] ?? 0, drive.totalCapacityBytes)
            } else {
                directCapacity += drive.totalCapacityBytes
            }
        }
        
        let totalNasCapacity = nasPools.values.reduce(Int64(0), +)
        return directCapacity + totalNasCapacity
    }
    
    /// Calculates the total available free space across a set of drives.
    /// Deduplicates available capacity for shares belonging to the same NAS pool.
    static func totalAvailable(for drives: [Drive]) -> Int64 {
        var directAvailable: Int64 = 0
        var nasPools: [String: Int64] = [:]
        
        for drive in drives {
            if drive.driveType == "NAS" {
                let key = nasPoolKey(for: drive)
                // If connected, record pool available space (take min or current connected value)
                if drive.isConnected {
                    nasPools[key] = max(nasPools[key] ?? 0, drive.availableCapacityBytes)
                } else if nasPools[key] == nil {
                    nasPools[key] = drive.availableCapacityBytes
                }
            } else {
                directAvailable += drive.availableCapacityBytes
            }
        }
        
        let totalNasAvailable = nasPools.values.reduce(Int64(0), +)
        return directAvailable + totalNasAvailable
    }
    
    /// Calculates total used bytes across all drives.
    static func totalUsed(for drives: [Drive]) -> Int64 {
        let capacity = totalCapacity(for: drives)
        let available = totalAvailable(for: drives)
        return max(0, capacity - available)
    }
    
    /// Calculates global usage ratio (0.0 to 1.0).
    static func globalUsageRatio(for drives: [Drive]) -> Double {
        let capacity = totalCapacity(for: drives)
        guard capacity > 0 else { return 0 }
        let used = totalUsed(for: drives)
        return min(1.0, max(0.0, Double(used) / Double(capacity)))
    }
    
    /// Total catalogued project size across all given drives.
    static func totalCataloguedSize(for drives: [Drive]) -> Int64 {
        drives.reduce(Int64(0)) { $0 + $1.totalProjectSize }
    }
    
    // MARK: - Private Helpers
    
    /// Generates a deduplication key for a NAS drive/share.
    private static func nasPoolKey(for drive: Drive) -> String {
        // 1. If hardwareModel or serialNumber contains server host, use it
        if let model = drive.hardwareModel, !model.isEmpty, model != "NAS Share" && model != "Network Storage" {
            return model.lowercased()
        }
        
        // 2. Extract host from volumePath if available (e.g. /Volumes/... from same mount)
        if !drive.serialNumber.isEmpty && drive.serialNumber != "0" {
            return drive.serialNumber
        }
        
        // 3. Fallback: group by total capacity if exact match (e.g. same 7.92 TB pool)
        return "nas_pool_\(drive.totalCapacityBytes)"
    }
}
