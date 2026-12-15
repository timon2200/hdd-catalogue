import Foundation
import UserNotifications

/// Manages macOS notifications for scan completion and drive events.
enum NotificationService {
    
    /// Request notification permission on app launch.
    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            if let error = error {
                print("⚠️ Notification permission error: \(error.localizedDescription)")
            }
            if !granted {
                print("ℹ️ Notification permissions not granted")
            }
        }
    }
    
    /// Whether notifications are enabled (defaults to true on fresh installs).
    private static var isEnabled: Bool {
        if UserDefaults.standard.object(forKey: "showNotifications") == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: "showNotifications")
    }
    
    /// Notify when a scan completes.
    static func notifyScanComplete(driveName: String, projectCount: Int) {
        guard isEnabled else { return }
        
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized else { return }
            let content = UNMutableNotificationContent()
            content.title = "Scan Complete"
            content.body = "Found \(projectCount) projects on \(driveName)."
            content.sound = .default
            
            let request = UNNotificationRequest(
                identifier: "scan-complete-\(UUID().uuidString)",
                content: content,
                trigger: nil
            )
            center.add(request)
        }
    }
    
    /// Notify when a new drive is detected for the first time.
    static func notifyNewDrive(name: String) {
        guard isEnabled else { return }
        
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized else { return }
            let content = UNMutableNotificationContent()
            content.title = "New Drive Detected"
            content.body = "\(name) has been connected and added to the catalogue."
            content.sound = .default
            
            let request = UNNotificationRequest(
                identifier: "new-drive-\(UUID().uuidString)",
                content: content,
                trigger: nil
            )
            center.add(request)
        }
    }
    
    /// Notify when duplicates are found.
    static func notifyDuplicatesFound(count: Int) {
        guard isEnabled else { return }
        
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized else { return }
            let content = UNMutableNotificationContent()
            content.title = "Duplicates Detected"
            content.body = "Found \(count) duplicate project\(count == 1 ? "" : "s") across your drives."
            content.sound = .default
            
            let request = UNNotificationRequest(
                identifier: "duplicates-\(UUID().uuidString)",
                content: content,
                trigger: nil
            )
            center.add(request)
        }
    }
}
