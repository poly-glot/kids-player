import SwiftUI

func announce(_ message: String) {
    AccessibilityNotification.Announcement(message).post()
}
