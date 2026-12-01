import Foundation

struct Traveler: Codable, Identifiable, Hashable {
  let id: UUID
  var name: String
  var bio: String
  var place: String
  var avatar: String?
  var cover: String?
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
  var isClip: Bool { kind == "clip" }
  var length: String { String(format: "%d:%02d", Int(duration) / 60, Int(duration) % 60) }
}
struct Reaction: Codable {
  let post: UUID
  let kind: String
}
struct Counts: Codable {
  let post: UUID
  let likes: Int
  let discussions: Int
}
struct Relationship: Codable {
  let owner: UUID
  let target: UUID
}
struct Comment: Codable, Identifiable {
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
struct OwnedGift: Codable {
  let gift: String
  let quantity: Int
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
  case place(String)
  case discussion(UUID)
  case gifts(UUID)
  case planner(String)
  case plans, saved, drafts, edit, settings
  case wallet, backpack, checkin, blocked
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
