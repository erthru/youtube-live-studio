import Foundation

enum YouTubeAPIError: LocalizedError {
    case http(status: Int, body: String)
    case missing(String)

    var errorDescription: String? {
        switch self {
        case .http(let status, let body):
            return "YouTube API error (\(status)): \(body)"
        case .missing(let what):
            return "YouTube API response missing \(what)"
        }
    }
}

final class YouTubeAPI {
    private let base = "https://www.googleapis.com/youtube/v3"
    private let session: URLSession = .shared

    func fetchMyChannel(accessToken: String) async throws -> YouTubeChannelInfo {
        let url = URL(string: "\(base)/channels?part=snippet&mine=true")!
        let data = try await request(url: url, method: "GET", accessToken: accessToken, body: nil)
        let decoded = try JSONDecoder().decode(ChannelsListResponse.self, from: data)
        guard let item = decoded.items.first else {
            throw YouTubeAPIError.missing("channel (is this Google account connected to a YouTube channel?)")
        }
        return YouTubeChannelInfo(id: item.id, title: item.snippet.title)
    }

    func createLiveStream(title: String, accessToken: String) async throws -> LiveStreamInfo {
        var components = URLComponents(string: "\(base)/liveStreams")!
        components.queryItems = [URLQueryItem(name: "part", value: "snippet,cdn,contentDetails")]
        let body: [String: Any] = [
            "snippet": [
                "title": title.isEmpty ? "TubeLiveStudio Stream" : "\(title) - Stream"
            ],
            "cdn": [
                "frameRate": "60fps",
                "ingestionType": "rtmp",
                "resolution": "1080p"
            ],
            "contentDetails": [
                "isReusable": false
            ]
        ]
        let data = try await request(url: components.url!, method: "POST", accessToken: accessToken, body: body)
        let decoded = try JSONDecoder().decode(LiveStreamResponse.self, from: data)
        guard let ingestion = decoded.cdn?.ingestionInfo else {
            throw YouTubeAPIError.missing("cdn.ingestionInfo (RTMPS ingest URL/key)")
        }
        return LiveStreamInfo(id: decoded.id, ingestUrl: ingestion.ingestionAddress, streamName: ingestion.streamName)
    }

    func createLiveBroadcast(draft: BroadcastDraft, accessToken: String) async throws -> LiveBroadcast {
        var components = URLComponents(string: "\(base)/liveBroadcasts")!
        components.queryItems = [URLQueryItem(name: "part", value: "snippet,status,contentDetails")]
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let startTime = iso.string(from: Date().addingTimeInterval(60))
        let body: [String: Any] = [
            "snippet": [
                "title": draft.title.isEmpty ? "Untitled live stream" : draft.title,
                "description": draft.description,
                "scheduledStartTime": startTime
            ],
            "status": [
                "privacyStatus": draft.privacy.apiValue,
                "selfDeclaredMadeForKids": false
            ],
            "contentDetails": [
                "enableAutoStart": false,
                "enableAutoStop": false,
                "latencyPreference": latencyValue(draft.latency)
            ]
        ]
        let data = try await request(url: components.url!, method: "POST", accessToken: accessToken, body: body)
        return try decodeBroadcast(data)
    }

    func bindBroadcast(broadcastID: String, streamID: String, accessToken: String) async throws -> LiveBroadcast {
        var components = URLComponents(string: "\(base)/liveBroadcasts/bind")!
        components.queryItems = [
            URLQueryItem(name: "id", value: broadcastID),
            URLQueryItem(name: "streamId", value: streamID),
            URLQueryItem(name: "part", value: "id,snippet,status,contentDetails")
        ]
        let data = try await request(url: components.url!, method: "POST", accessToken: accessToken, body: nil)
        return try decodeBroadcast(data)
    }

    func transitionBroadcast(id: String, status: String, accessToken: String) async throws -> LiveBroadcast {
        var components = URLComponents(string: "\(base)/liveBroadcasts/transition")!
        components.queryItems = [
            URLQueryItem(name: "broadcastStatus", value: status),
            URLQueryItem(name: "id", value: id),
            URLQueryItem(name: "part", value: "id,snippet,status,contentDetails")
        ]
        let data = try await request(url: components.url!, method: "POST", accessToken: accessToken, body: nil)
        return try decodeBroadcast(data)
    }

    func getLiveBroadcast(id: String, accessToken: String) async throws -> LiveBroadcast {
        var components = URLComponents(string: "\(base)/liveBroadcasts")!
        components.queryItems = [
            URLQueryItem(name: "part", value: "id,snippet,status,contentDetails"),
            URLQueryItem(name: "id", value: id)
        ]
        let data = try await request(url: components.url!, method: "GET", accessToken: accessToken, body: nil)
        let decoded = try JSONDecoder().decode(LiveBroadcastListResponse.self, from: data)
        guard let item = decoded.items.first else {
            throw YouTubeAPIError.missing("broadcast \(id)")
        }
        return decodeBroadcastItem(item)
    }

    func getLiveStreamStatus(id: String, accessToken: String) async throws -> LiveStreamStatusInfo {
        var components = URLComponents(string: "\(base)/liveStreams")!
        components.queryItems = [
            URLQueryItem(name: "part", value: "status"),
            URLQueryItem(name: "id", value: id)
        ]
        let data = try await request(url: components.url!, method: "GET", accessToken: accessToken, body: nil)
        let decoded = try JSONDecoder().decode(LiveStreamListResponse.self, from: data)
        guard let item = decoded.items.first else {
            throw YouTubeAPIError.missing("liveStream \(id)")
        }
        return LiveStreamStatusInfo(
            streamStatus: item.status?.streamStatus ?? "unknown",
            healthStatus: item.status?.healthStatus?.status
        )
    }

    // MARK: - Helpers

    private func request(url: URL, method: String, accessToken: String, body: [String: Any]?) async throws -> Data {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])
        }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw YouTubeAPIError.http(status: -1, body: "No HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            let bodyText = String(data: data, encoding: .utf8) ?? "<non-utf8 body>"
            // Try to extract a readable Google API error message.
            if let apiErr = try? JSONDecoder().decode(GoogleAPIErrorEnvelope.self, from: data) {
                let reason = apiErr.error.errors?.first?.reason
                let msg = reason != nil ? "\(apiErr.error.message) (reason: \(reason!))" : apiErr.error.message
                throw YouTubeAPIError.http(status: http.statusCode, body: msg)
            }
            throw YouTubeAPIError.http(status: http.statusCode, body: bodyText)
        }
        return data
    }

    private func decodeBroadcast(_ data: Data) throws -> LiveBroadcast {
        let decoded = try JSONDecoder().decode(LiveBroadcastResponse.self, from: data)
        return decodeBroadcastItem(decoded)
    }

    private func decodeBroadcastItem(_ decoded: LiveBroadcastResponse) -> LiveBroadcast {
        let privacy = BroadcastPrivacy(rawValue: decoded.status?.privacyStatus ?? "private") ?? .private_
        return LiveBroadcast(
            id: decoded.id,
            title: decoded.snippet?.title ?? "(untitled)",
            description: decoded.snippet?.description ?? "",
            privacy: privacy,
            status: decoded.status?.lifeCycleStatus ?? "unknown"
        )
    }

    private func latencyValue(_ latency: BroadcastLatency) -> String {
        switch latency {
        case .normal: return "normal"
        case .low: return "low"
        case .ultraLow: return "ultraLow"
        }
    }
}

// MARK: - Response models

private struct ChannelsListResponse: Decodable {
    let items: [ChannelItem]
}
private struct ChannelItem: Decodable {
    let id: String
    let snippet: ChannelSnippet
}
private struct ChannelSnippet: Decodable {
    let title: String
}

private struct LiveStreamResponse: Decodable {
    let id: String
    let cdn: CDN?
}
private struct CDN: Decodable {
    let ingestionInfo: IngestionInfo?
}
private struct IngestionInfo: Decodable {
    let ingestionAddress: String
    let streamName: String
}

private struct LiveBroadcastListResponse: Decodable {
    let items: [LiveBroadcastResponse]
}

private struct LiveBroadcastResponse: Decodable {
    let id: String
    let snippet: BroadcastSnippet?
    let status: BroadcastStatus?
}
private struct BroadcastSnippet: Decodable {
    let title: String?
    let description: String?
}
private struct BroadcastStatus: Decodable {
    let privacyStatus: String?
    let lifeCycleStatus: String?
}

private struct LiveStreamListResponse: Decodable {
    let items: [LiveStreamStatusItem]
}
private struct LiveStreamStatusItem: Decodable {
    let status: LiveStreamStatus?
}
private struct LiveStreamStatus: Decodable {
    let streamStatus: String?
    let healthStatus: LiveStreamHealthStatus?
}
private struct LiveStreamHealthStatus: Decodable {
    let status: String?
}

struct LiveStreamStatusInfo {
    let streamStatus: String
    let healthStatus: String?
}

private struct GoogleAPIErrorEnvelope: Decodable {
    let error: GoogleAPIErrorBody
}
private struct GoogleAPIErrorBody: Decodable {
    let message: String
    let errors: [GoogleAPIErrorReason]?
}
private struct GoogleAPIErrorReason: Decodable {
    let reason: String?
    let message: String?
}
