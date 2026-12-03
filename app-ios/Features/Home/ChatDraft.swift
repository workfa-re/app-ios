import Foundation

struct ChatDraft {
    private let file: URL

    init(owner: UUID, conversation: UUID) {
        file = URL.applicationSupportDirectory.appending(path: "ChatDrafts", directoryHint: .isDirectory)
            .appending(path: owner.uuidString, directoryHint: .isDirectory)
            .appending(path: conversation.uuidString)
    }

    func read() -> String { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }

    func save(_ text: String) {
        guard !text.isEmpty else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        let directory = file.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var folders = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folders.setResourceValues(values)
            try Data(text.utf8).write(to: file, options: [.atomic, .completeFileProtection])
        } catch { /* The in-memory text remains editable if local storage is unavailable. */ }
    }
}
