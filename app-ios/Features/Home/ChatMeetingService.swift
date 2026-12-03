import Foundation
import Supabase

nonisolated struct CallMeeting: Decodable {
    let meetingId: UUID
    let canManage: Bool
    let canInvite: Bool?
    let members: [Member]
    struct Member: Decodable, Identifiable {
        let id: UUID
        let name: String
    }
    var url: URL {
        URL(string: "https://app.workfa.re/app-home/meeting/" + meetingId.uuidString.lowercased())!
    }
}

nonisolated struct MeetingTransport: Decodable {
    let transport: String
    let meeting: CallMeeting?
    enum CodingKeys: String, CodingKey { case transport }
    init(from decoder: Decoder) throws {
        transport = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .transport)
        meeting = transport == "room" ? try CallMeeting(from: decoder) : nil
    }
}

nonisolated struct CallRoomCredentials: Decodable {
    let token: String
    let serverUrl: String
}

enum ChatMeetingService {
    static func request<T: Decodable & Sendable>(_ action: String, call: UUID? = nil, meeting: UUID? = nil,
                                                 device: UUID? = nil, contact: UUID? = nil) async throws -> T {
        let client = JobBridgeSupabaseClient.shared
        let session = try await client.auth.session
        var body = ["action": action]
        body["callId"] = call?.uuidString
        body["meetingId"] = meeting?.uuidString
        body["deviceId"] = device?.uuidString
        body["contactId"] = contact?.uuidString
        var request = URLRequest(url: URL(string: "https://app.workfa.re/api/chat/meetings")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + session.accessToken, forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(body)
        let (data, response) = try await URLSession.shared.data(for: request)
        try Task.checkCancellation()
        guard client.auth.currentSession?.user.id == session.user.id,
              let response = response as? HTTPURLResponse, response.statusCode == 200 else {
            throw URLError(.userAuthenticationRequired)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
