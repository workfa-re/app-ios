import Foundation
import Intents
import UserNotifications

final class NotificationService: UNNotificationServiceExtension, @unchecked Sendable {
    private let lock = NSLock()
    private var completion: ((UNNotificationContent) -> Void)?
    private var fallback: UNNotificationContent?
    private var work: Task<Void, Never>?

    override func didReceive(_ request: UNNotificationRequest, withContentHandler handler: @escaping (UNNotificationContent) -> Void) {
        let safe = Self.sanitized(request.content)
        lock.withLock {
            completion = handler
            fallback = safe
        }
        let task = Task {
            let content = request.content
            guard let recipient = (content.userInfo["recipient"] as? String).flatMap(UUID.init(uuidString:)),
                  let context = CommunicationContext.read(), context.owner == recipient,
                  let fields = content.userInfo["communication"] as? [String: String],
                  let senderID = fields["sender"].flatMap(UUID.init(uuidString:)),
                  let thread = (content.userInfo["conversation_id"] as? String).flatMap(UUID.init(uuidString:)),
                  ["sender", "full"].contains(context.preview), ["sender", "full"].contains(fields["preview"]) else { finish(safe); return }
            let approved = content.mutableCopy() as! UNMutableNotificationContent
            if context.preview != "full" || fields["preview"] != "full" { approved.body = safe.body }
            let portrait: INImage?
            if let id = fields["portrait"].flatMap(UUID.init(uuidString:)) {
                portrait = await Self.portrait(id)
            } else { portrait = nil }
            guard !Task.isCancelled, let latest = CommunicationContext.read(), latest.owner == recipient,
                  ["sender", "full"].contains(latest.preview) else { finish(safe); return }
            if latest.preview != "full" { approved.body = safe.body }
            let person = INPerson(personHandle: INPersonHandle(value: senderID.uuidString, type: .unknown), nameComponents: nil,
                                  displayName: approved.title, image: portrait, contactIdentifier: nil, customIdentifier: senderID.uuidString)
            let intent = INSendMessageIntent(recipients: nil, outgoingMessageType: .outgoingMessageText, content: approved.body,
                                             speakableGroupName: nil, conversationIdentifier: recipient.uuidString + "/" + thread.uuidString,
                                             serviceName: "JobBridge", sender: person, attachments: nil)
            let interaction = INInteraction(intent: intent, response: nil)
            interaction.direction = .incoming
            do {
                try await interaction.donate()
                guard !Task.isCancelled, let final = CommunicationContext.read(), final.owner == recipient,
                      final.preview == latest.preview else { finish(safe); return }
                finish(try approved.updating(from: intent))
            } catch {
                guard let final = CommunicationContext.read(), final.owner == recipient, final.preview == latest.preview else { finish(safe); return }
                finish(approved)
            }
        }
        lock.withLock { work = task }
    }

    override func serviceExtensionTimeWillExpire() {
        let (task, safe) = lock.withLock { (work, fallback) }
        task?.cancel()
        if let safe { finish(safe) }
    }

    private func finish(_ content: UNNotificationContent) {
        let handler = lock.withLock {
            let callback = completion
            completion = nil
            fallback = nil
            work = nil
            return callback
        }
        handler?(content)
    }

    private static func sanitized(_ original: UNNotificationContent) -> UNNotificationContent {
        let safe = original.mutableCopy() as! UNMutableNotificationContent
        safe.title = "JobBridge"
        safe.subtitle = ""
        safe.body = "Du hast eine neue Nachricht."
        safe.attachments = []
        return safe
    }

    private static func portrait(_ id: UUID) async -> INImage? {
        // The payload can name only a first-party opaque asset. Redirects and credentials are disabled.
        let url = URL(string: "https://my.jobbridge.app/api/profile/avatar/")!.appendingPathComponent(id.uuidString.lowercased() + ".jpg")
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2
        config.timeoutIntervalForResource = 3
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: RedirectBlocker(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            let (stream, response) = try await session.bytes(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.mimeType == "image/jpeg",
                  http.expectedContentLength <= 196608 else { return nil }
            var data = Data()
            for try await byte in stream {
                guard data.count < 196608, !Task.isCancelled else { return nil }
                data.append(byte)
            }
            guard data.starts(with: [0xff, 0xd8, 0xff]) else { return nil }
            return INImage(imageData: data)
        } catch { return nil }
    }
}

private final class RedirectBlocker: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
