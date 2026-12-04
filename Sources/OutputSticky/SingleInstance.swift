import Foundation

enum SingleInstance {
    static let showExistingNotification = Notification.Name("\(AppProfile.current.bundleIdentifier).show-existing")

    // Independent of executable location, fixture mode.
    static var lockURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("\(AppProfile.current.supportFolderName)/gui-instance.lock")
    }

    static func showExisting() {
        DistributedNotificationCenter.default().postNotificationName(showExistingNotification,
            object: nil, userInfo: nil, deliverImmediately: true)
    }
}
