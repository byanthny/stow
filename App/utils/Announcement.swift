import SwiftUI

/// What VoiceOver says when something changes that isn't under its cursor.
enum Announcement {
    @MainActor static func post(_ message: String) {
        var text = AttributedString(message)
        text.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(text).post()
    }
}
