import Foundation

enum TravelerPresentation {
  private struct EditorialProfile: Decodable {
    let avatar: String
    let cover: String
  }

  private static let editorialProfiles: [String: EditorialProfile] = {
    guard let url = Bundle.main.url(forResource: "EditorialProfiles", withExtension: "json"),
      let data = try? Data(contentsOf: url),
      let profiles = try? JSONDecoder().decode([String: EditorialProfile].self, from: data)
    else { return [:] }
    return profiles
  }()

  private static let travelCovers = [
    "hero-grand-canal", "journal-banff", "journal-moray", "journal-barcelona",
    "clip-swiss-alpine-train", "clip-iceland-waterfall", "clip-venice-canal",
  ]
  static let landmarks = [
    "avatar-paris", "avatar-rome", "avatar-swiss-alps", "avatar-london", "avatar-new-york",
    "avatar-yosemite",
  ]
  private static let colors = ["Cedar", "Coral", "Alpine", "Indigo", "Copper", "Golden", "Silver", "Amber"]
  private static let emblems = ["Atlas", "Finch", "Lark", "Sail", "Kite", "Wren", "Pine", "Dune"]

  static func avatarAsset(for person: Traveler) -> String? {
    editorialProfiles[person.id.key]?.avatar ?? person.editorial_asset
  }

  static func coverAsset(for person: Traveler) -> String {
    editorialProfiles[person.id.key]?.cover ?? person.editorial_asset
      ?? travelCovers[Int(person.id.uuid.15) % travelCovers.count]
  }

  static func nameKey(_ name: String) -> String {
    name.clean.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
      locale: Locale(identifier: "en_US_POSIX"))
  }

  static func avatarKey(_ path: String) -> String {
    let filename = (path as NSString).lastPathComponent
    let parts = filename.split(separator: "-")
    if parts.count >= 3, parts[0] == "avatar", parts[1].count == 64 {
      return String(parts[1])
    }
    return path
  }

  static func prepare(_ travelers: [Traveler]) -> [Traveler] {
    var result = travelers
    // Give chosen names priority and break ties consistently across refreshes and screens.
    let order = travelers.indices.sorted {
      let lhs = travelers[$0], rhs = travelers[$1]
      let leftDefault = nameKey(lhs.name) == "traveler", rightDefault = nameKey(rhs.name) == "traveler"
      return leftDefault == rightDefault ? lhs.id.key < rhs.id.key : !leftDefault
    }
    var names = Set<String>()
    for index in order {
      let person = travelers[index]
      let bytes = person.id.uuid
      let base = nameKey(person.name) == "traveler"
        ? colors[Int(bytes.0) % colors.count] + " " + emblems[Int(bytes.1) % emblems.count]
        : person.name
      var nickname = base, suffix = 1
      while !names.insert(nameKey(nickname)).inserted {
        suffix += 1
        nickname = base + " " + String(suffix)
      }
      result[index].displayNickname = nickname
    }
    var portraits = Set<Int>(), uploaded = Set<String>()
    for index in travelers.indices.sorted(by: { travelers[$0].id.key < travelers[$1].id.key }) {
      let person = travelers[index]
      if let file = person.avatar {
        if uploaded.insert(avatarKey(file)).inserted { continue }
        result[index].usesUploadedAvatar = false
      }
      if avatarAsset(for: person) != nil { continue }
      var number = portraits.count + 1
      if portraits.count < landmarks.count {
        number = 1 + Int(person.id.uuid.2) % landmarks.count
        while portraits.contains(number) { number = 1 + number % landmarks.count }
      }
      portraits.insert(number)
      result[index].portraitNumber = number
    }
    return result
  }
}
