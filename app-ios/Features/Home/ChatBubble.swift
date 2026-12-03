import SwiftUI

extension MemberMessage {
    var date: Date? {
        (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(createdAt))
            ?? (try? Date(createdAt, strategy: .iso8601))
    }
}

struct ChatReceipt: View {
    let message: MemberMessage
    let own: Bool
    var overlaysPhoto = false

    var body: some View {
        HStack(spacing: 3) {
            if let date = message.date { Text(date, style: .time).monospacedDigit() }
            if own {
                Image(systemName: message.readAt == nil ? "checkmark" : "checkmark.circle.fill")
                    .foregroundStyle(overlaysPhoto ? Color.white : message.readAt != nil ? JobBridgeTheme.accent : .secondary)
                    .accessibilityLabel(message.readAt == nil ? "Gesendet" : "Gelesen")
            }
        }
        .font(.caption2)
        .foregroundStyle(overlaysPhoto ? Color.white : .secondary)
        .environment(\.colorScheme, overlaysPhoto ? .dark : colorScheme)
    }

    @Environment(\.colorScheme) private var colorScheme
}

struct ChatBubble: View {
    @EnvironmentObject private var calls: ChatCallCenter
    private var meetingID: UUID? {
        let prefix="Zum Anruf beitreten\nhttps://app.workfa.re/app-home/meeting/"
        guard message.content.hasPrefix(prefix) else { return nil }
        return UUID(uuidString:String(message.content.dropFirst(prefix.count)))
    }

    let message: MemberMessage
    let direct: Bool
    let own: Bool
    let delete: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: 17, bottomLeadingRadius: own ? 17 : 5,
                               bottomTrailingRadius: own ? 5 : 17, topTrailingRadius: 17)
    }

    var body: some View {
        if message.kind == "system" {
            Text(verbatim: message.deletedAt == nil ? message.content : "Nachricht gelöscht")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .padding(.horizontal, 12).padding(.vertical, 5)
                .frame(maxWidth: .infinity)
        } else {
            Group {
                if message.hasPhoto == true && message.deletedAt == nil {
                    ChatInlinePhoto(message: message, direct: direct, own: own)
                } else {
                    textBubble.padding(.horizontal, 11).padding(.vertical, 7)
                        .background {
                            if reduceTransparency || contrast == .increased {
                                shape.fill(own ? (scheme == .dark ? Color(red: 0.12,green: 0.22,blue: 0.33) : Color(red: 0.85,green: 0.91,blue: 0.98)) : JobBridgeTheme.fieldSurface)
                            } else {
                                Color.clear.glassEffect(.regular.tint(own ? JobBridgeTheme.accent.opacity(scheme == .dark ? 0.22 : 0.12) : nil), in: shape)
                            }
                        }
                }
            }
            .contextMenu {
                if own && message.deletedAt == nil {
                    Button("Löschen", systemImage: "trash", role: .destructive, action: delete)
                }
            }
            .padding(own ? .leading : .trailing, 38)
            .frame(maxWidth: .infinity, alignment: own ? .trailing : .leading)
            .accessibilityElement(children: .contain)
        }
    }

    @ViewBuilder private var textBubble: some View {
        if message.deletedAt != nil {
            VStack(alignment: .trailing, spacing: 3) {
                Text("Nachricht gelöscht").italic().foregroundStyle(.secondary)
                ChatReceipt(message: message, own: own)
            }
        } else if let meetingID {
            VStack(alignment:.trailing,spacing:3) {
                Button("Zum Anruf beitreten") { Task { await calls.openMeeting(meetingID) } }
                ChatReceipt(message:message,own:own)
            }
        } else if let (kind,url) = ChatSharedLink.parse(message.content), kind == .photo {
            VStack(alignment: .trailing, spacing: 3) {
                Link("Foto ansehen",destination: url)
                ChatReceipt(message: message, own: own)
            }
        } else if message.content.contains("\n") {
            stackedText
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .lastTextBaseline, spacing: 7) {
                    Text(verbatim: message.content).multilineTextAlignment(.leading)
                    ChatReceipt(message: message, own: own)
                }.fixedSize(horizontal: true, vertical: false)
                stackedText
            }.font(.body)
        }
    }

    private var stackedText: some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text(verbatim: message.content).multilineTextAlignment(.leading)
            ChatReceipt(message: message, own: own)
        }.font(.body)
    }
}
