// Notifier app for usb-ethernet-watchdog: posts one notification and quits.
// Usage: USBEthernetWatchdogNotifier [title] [message]
// Exit codes: 0 delivered, 2 authorization error, 3 permission denied,
// 4 delivery error.
import AppKit
import Foundation
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private let title: String
    private let message: String

    override init() {
        let arguments = CommandLine.arguments
        self.title = arguments.count > 1 ? arguments[1] : "USB Ethernet Watchdog"
        self.message = arguments.count > 2 ? arguments[2] : "Ethernet monitoring is active."
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        center.requestAuthorization(options: [.alert, .sound]) { [title, message] granted, error in
            if let error {
                FileHandle.standardError.write(Data("Notification authorization error: \(error)\n".utf8))
                self.finish(exitCode: 2)
                return
            }

            guard granted else {
                FileHandle.standardError.write(Data("Notification permission is not granted.\n".utf8))
                self.finish(exitCode: 3)
                return
            }

            let content = UNMutableNotificationContent()
            content.title = title
            content.body = message
            content.sound = .default

            let request = UNNotificationRequest(
                identifier: UUID().uuidString,
                content: content,
                trigger: nil
            )

            center.add(request) { addError in
                if let addError {
                    FileHandle.standardError.write(Data("Notification delivery error: \(addError)\n".utf8))
                    self.finish(exitCode: 4)
                } else {
                    self.finish(exitCode: 0, delay: 1.0)
                }
            }
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    private func finish(exitCode: Int32, delay: TimeInterval = 0.1) {
        // terminate(_:) always exits 0; exit() lets the watchdog see failures
        // and fall back to a generic notification.
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            exit(exitCode)
        }
    }
}

let application = NSApplication.shared
let appDelegate = AppDelegate()
application.delegate = appDelegate
application.setActivationPolicy(.accessory)
application.run()
