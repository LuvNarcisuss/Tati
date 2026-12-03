import Foundation

struct Traveler: Codable, Identifiable, Hashable {
  let id: UUID
  var name: String
  var bio: String
  var place: String
  var avatar: String?
  var cover: String?
  var editorial_asset: String?
  var displayNickname: String?
  var portraitNumber: Int?
  var usesUploadedAvatar = true
  var nickname: String { displayNickname ?? name }
  enum CodingKeys: String, CodingKey { case id, name, bio, place, avatar, cover, editorial_asset }
}

enum WorkAuthor: Hashable {
  case traveler(UUID)
  case contributor(String)

  var profile: Screen {
    switch self {
    case .traveler(let id): return .traveler(id)
    case .contributor(let name): return .contributor(name)
    }
  }
}

struct Work: Codable, Identifiable, Hashable {
  let id: UUID
  let owner: UUID?
  let kind: String
  let title: String
  let place: String
  let byline: String?
  let asset: String?
  let files: [String]
  let poster: String?
  let duration: Double
  let challenge_id: UUID?
  let challenge: Bool
  let status: String
  let reason: String?
  var author: WorkAuthor? {
    if let owner { return .traveler(owner) }
    guard let name = byline?.clean, !name.isEmpty else { return nil }
    return .contributor(name)
  }
  var isClip: Bool { kind == "clip" }
  var mediaCredit: String? {
    guard owner != nil, let credit = byline?.clean, !credit.isEmpty else { return nil }
    return (isClip ? "Video by " : "Photo by ") + credit
  }
  var length: String { String(format: "%d:%02d", Int(duration) / 60, Int(duration) % 60) }
}
struct Reaction: Codable {
  let post: UUID
  let kind: String
}
struct Counts: Codable, Equatable {
  let post: UUID
  let likes: Int
  var discussions: Int
  let editorial_likes: Int
  var editorialLikeLabel: String? {
    guard editorial_likes > 0 else { return nil }
    return "\(editorial_likes) Tati editorial " + (editorial_likes == 1 ? "like" : "likes")
  }
}
struct Relationship: Codable, Hashable {
  let owner: UUID
  let target: UUID
}
struct Comment: Codable, Identifiable {
  let parent_id: UUID?
  let was_reply: Bool?
  var isReply: Bool { parent_id != nil || was_reply == true }
  let id: UUID
  let owner: UUID
  let body: String
}
struct Letter: Codable, Identifiable {
  let id: UUID
  let owner: UUID
  let recipient: UUID
  let body: String
  let created_at: String
  let attachment: String?
  let read_at: String?
  let media_kind: String?
  let pinned: Bool
  let marked_unread: Bool
}

enum ConversationAction: String {
  case pin, unpin, read, unread, delete
}

struct InboxConversation: Identifiable {
  let id: UUID
  let latest: Letter
  var unreadCount: Int
  var isUnread: Bool { unreadCount > 0 || latest.marked_unread }
}
struct ActivityItem: Codable, Identifiable {
  let id: UUID
  let kind: String
  let body: String
  let post: UUID?
  let actor: UUID?
  let read_at: String?
}
struct Plan: Codable, Identifiable {
  let id: UUID
  let title: String
  let body: String
}
struct SafetyReport: Decodable, Identifiable {
  let id: UUID
  let kind: String
  let subject: UUID
  let label: String
  let reason: String
}
struct Stamp: Codable { let day: String }
struct RechargeTier: Codable, Identifiable {
  let slot: Int
  let price: Decimal
  let diamonds: Int
  let productID: String
  var id: Int { slot }
}
enum Issue: LocalizedError {
  case message(String)
  static let mutualContact = Issue.message("Follow each other to message or call.")
  var errorDescription: String? {
    switch self {
    case .message(let text): return text
    }
  }
}
extension UUID { var key: String { uuidString.lowercased() } }
extension String { var clean: String { trimmingCharacters(in: .whitespacesAndNewlines) } }

enum Screen: Hashable {
  case search
  case create(Bool)
  case challenge
  case player(UUID)
  case journal(UUID)
  case traveler(UUID)
  case contributor(String)
  case place(String)
  case reports
  case planner(String)
  case plans, saved, drafts, edit, settings
  case wallet, checkin, blocked
  case connections(UUID, Bool)
  case chat(UUID)
  case activity(String)
  case sharePost(UUID)
  case agreement(String)
}

struct TravelChallenge: Decodable {
  let id: UUID, title: String, brief: String, closes_at: String
  let cover_asset: String?
  var closing: Date? {
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return iso.date(from: closes_at) ?? ISO8601DateFormatter().date(from: closes_at)
  }
  var open: Bool { (closing ?? .distantPast) > Date() }
}
