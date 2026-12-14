import ApplicationServices
import Core
import CoreGraphics
import Foundation
import UserNotifications

/// Read-only checks. None of these prompt.
struct SystemPermissionChecker: PermissionChecker {
    func status(of permission: Permission) async -> PermissionStatus {
        switch permission {
        case .screenRecording:
            return CGPreflightScreenCaptureAccess() ? .granted : .notGranted
        case .accessibility:
            return AXIsProcessTrusted() ? .granted : .notGranted
        case .notifications:
            let s = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            return s == .authorized || s == .provisional ? .granted : .notGranted
        }
    }
}

/// Asks macOS for Accessibility. The prompt is what adds the app to System Settings' list;
/// without it the app never appears there and the switch cannot be turned on.
func requestAccessibility() -> Bool {
    AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
}
