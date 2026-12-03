import Foundation
import Security

enum SignInError: Error {
  case registrationAvailable
}

struct Session: Codable {
  struct User: Codable { let id: UUID }
  let access_token: String
  let refresh_token: String
  let expires_at: Double?
  let user: User
}

@MainActor
final class TravelService {
  static let revision = "tati-2026-12-02"
  private enum MessageWriteError: Error { case permissionDenied }
  private struct Config: Decodable {
    let url: URL
    let publishableKey: String
  }
  private let config: Config?
  private(set) var session: Session?
  private var refresh: Task<Session, Error>?
  private var generation = UUID()
  private let credential: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "Tati.Auth",
    kSecAttrAccount as String: "Current session",
  ]

  init() {
    config = Bundle.main.url(forResource: "Service", withExtension: "json")
      .flatMap { try? Data(contentsOf: $0) }.flatMap {
        try? JSONDecoder().decode(Config.self, from: $0)
      }
    var query = credential
    query[kSecReturnData as String] = true
    var result: CFTypeRef?
    if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
      let data = result as? Data
    {
      session = try? JSONDecoder().decode(Session.self, from: data)
    }
  }
  func remember(_ value: Session) throws {
    let data = try JSONEncoder().encode(value)
    let attrs = [kSecValueData as String: data] as [String: Any]
    var status = SecItemUpdate(credential as CFDictionary, attrs as CFDictionary)
    if status == errSecItemNotFound {
      var record = credential.merging(attrs) { _, new in new }
      record[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
      status = SecItemAdd(record as CFDictionary, nil)
    }
    guard status == errSecSuccess else {
      throw Issue.message("Your session could not be saved. Please sign in again.")
    }
    session = value
  }
  func clear() throws {
    let status = SecItemDelete(credential as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw Issue.message("Could not remove this session. Please try again.")
    }
    generation = UUID()
    refresh?.cancel()
    refresh = nil
    session = nil
  }
  private func token() async throws -> String {
    guard let current = session else { throw Issue.message("Please sign in to continue.") }
    if (current.expires_at ?? 0) > Date().timeIntervalSince1970 + 60 { return current.access_token }
    if let refresh { return try await refresh.value.access_token }
    let expected = generation
    let task = Task { () throws -> Session in
      let data = try await self.transfer(
        "auth/v1/token", "POST", ["grant_type": "refresh_token"],
        ["refresh_token": current.refresh_token], nil)
      let renewed = try JSONDecoder().decode(Session.self, from: data)
      guard self.generation == expected else { throw CancellationError() }
      try self.remember(renewed)
      return renewed
    }
    refresh = task
    defer { if generation == expected { refresh = nil } }
    return try await task.value.access_token
  }
  func request(
    _ path: String, _ method: String = "GET", query: [String: String] = [:],
    json: [String: Any]? = nil, prefer: String? = nil
  ) async throws -> Data {
    let expected = generation
    let bearer = try await token()
    let data = try await transfer(path, method, query, json, bearer, prefer: prefer)
    guard expected == generation else { throw CancellationError() }
    return data
  }
  private func transfer(
    _ path: String, _ method: String, _ query: [String: String], _ json: [String: Any]?,
    _ bearer: String?, prefer: String? = nil, bytes: Data? = nil, mime: String? = nil
  ) async throws -> Data {
    guard let config,
      var parts = URLComponents(
        url: config.url.appendingPathComponent(path), resolvingAgainstBaseURL: false)
    else { throw Issue.message("The service is unavailable.") }
    if !query.isEmpty {
      parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
    }
    guard let url = parts.url else { throw Issue.message("This request could not be opened.") }
    let timeout: TimeInterval = path == "functions/v1/trip-planner" || bytes != nil ? 120 : 30
    var req = URLRequest(url: url, timeoutInterval: timeout)
    req.httpMethod = method
    req.setValue(config.publishableKey, forHTTPHeaderField: "apikey")
    if path.hasPrefix("rest/v1/") {
      req.setValue("social-travel-v1", forHTTPHeaderField: "X-Tati-Media-Packs")
    }
    if let bearer { req.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization") }
    if let prefer { req.setValue(prefer, forHTTPHeaderField: "Prefer") }
    if let json {
      req.setValue("application/json", forHTTPHeaderField: "Content-Type")
      req.httpBody = try JSONSerialization.data(withJSONObject: json)
    }
    if let bytes {
      req.setValue(mime, forHTTPHeaderField: "Content-Type")
      req.httpBody = bytes
    }
    let (data, response) = try await URLSession.shared.data(for: req)
    guard let http = response as? HTTPURLResponse else {
      throw Issue.message("Check your connection and try again.")
    }
    guard (200..<300).contains(http.statusCode) else {
      let failure = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
      if path == "functions/v1/travel-account", json?["action"] as? String == "sign_in",
        http.statusCode == 404, failure?["code"] as? String == "registration_available"
      {
        throw SignInError.registrationAvailable
      }
      let text = failure?["message"] as? String
      if text == Issue.mutualContact.errorDescription { throw Issue.mutualContact }
      if path == "rest/v1/messages", method == "POST", http.statusCode == 403,
        failure?["code"] as? String == "42501" {
        throw MessageWriteError.permissionDenied
      }
      if path.hasPrefix("functions/"), let text, text.count < 155 { throw Issue.message(text) }
      if path == "auth/v1/token" {
        throw Issue.message("Please check your email and password, or sign in again.")
      }
      if text == "Insufficient Diamonds" {
        throw Issue.message("You do not have enough Diamonds for this request.")
      }
      switch http.statusCode {
      case 401: throw Issue.message("Please sign in again.")
      case 403: throw Issue.message("This action is unavailable for this account.")
      case 409: throw Issue.message("This change was already recorded. Refresh to see it.")
      case 413: throw Issue.message("This file is too large. Choose a smaller file.")
      case 429: throw Issue.message("Please wait a moment and try again.")
      default: throw Issue.message("Your request could not be completed. Please try again.")
      }
    }
    return data
  }
  func authenticate(_ email: String, _ password: String) async throws -> Session {
    let data = try await transfer(
      "functions/v1/travel-account", "POST", [:],
      ["action": "sign_in", "email": email, "password": password], nil)
    return try JSONDecoder().decode(Session.self, from: data)
  }
  func register(_ email: String, _ password: String) async throws {
    _ = try await transfer(
      "functions/v1/travel-account", "POST", [:],
      ["action": "register", "email": email, "password": password, "consent": Self.revision], nil)
  }
  func diamondWallet() async throws -> DiamondWallet {
    let data = try await request("rest/v1/rpc/diamond_wallet", "POST", json: [:])
    return try JSONDecoder().decode(DiamondWallet.self, from: data)
  }

  func list<T: Decodable>(_ table: String, query: [String: String] = [:]) async throws -> [T] {
    let data = try await request("rest/v1/" + table, query: query)
    return try JSONDecoder().decode([T].self, from: data)
  }
  func pages<T: Decodable>(_ table: String, order: String, filters: [String: String] = [:])
    async throws -> [T]
  {
    let size = 200
    var rows: [T] = []
    while true {
      try Task.checkCancellation()
      var q = filters
      q["order"] = order
      q["limit"] = String(size)
      q["offset"] = String(rows.count)
      let page: [T] = try await list(table, query: q)
      rows.append(contentsOf: page)
      if page.count < size { return rows }
    }
  }
  func insert(_ table: String, _ values: [String: Any], ignoreDuplicate: Bool = false) async throws
  {
    let account = session?.user.id
    do {
      _ = try await request(
        "rest/v1/" + table, "POST", json: values,
        prefer: ignoreDuplicate ? "resolution=ignore-duplicates,return=minimal" : "return=minimal")
    } catch MessageWriteError.permissionDenied {
      guard let account, session?.user.id == account else { throw CancellationError() }
      if let id = values["recipient"] as? String, let recipient = UUID(uuidString: id),
        try await canContact(recipient) == false { throw Issue.mutualContact }
      throw Issue.message("This message could not be sent.")
    }
  }
  func canContact(_ peer: UUID) async throws -> Bool {
    let data = try await request("rest/v1/rpc/can_contact", "POST", json: ["peer": peer.key])
    return try JSONDecoder().decode(Bool.self, from: data)
  }
  func remove(_ table: String, _ query: [String: String]) async throws {
    _ = try await request("rest/v1/" + table, "DELETE", query: query)
  }
  func upload(_ bytes: Data, key: String, mime: String, bucket: String = "travel-media")
    async throws
  {
    _ = try await transfer(
      "storage/v1/object/" + bucket + "/" + key, "POST", [:], nil, try await token(), bytes: bytes,
      mime: mime)
  }
  func signedURL(_ file: String, bucket: String = "travel-media") async throws -> URL {
    struct Signed: Decodable { let signedURL: String }
    let data = try await request(
      "storage/v1/object/sign/" + bucket + "/" + file, "POST", json: ["expiresIn": 3600])
    let result = try JSONDecoder().decode(Signed.self, from: data)
    guard let config,
      let url = URL(string: "/storage/v1" + result.signedURL, relativeTo: config.url)?.absoluteURL,
      url.host == config.url.host
    else { throw Issue.message("This file is unavailable.") }
    return url
  }
  func realtimeCredentials() async throws -> (URL, String, String)? {
    guard let config,
      var parts = URLComponents(url: config.url, resolvingAgainstBaseURL: false)
    else { return nil }
    parts.scheme = "wss"
    parts.path = "/realtime/v1/websocket"
    parts.queryItems = [
      .init(name: "apikey", value: config.publishableKey), .init(name: "vsn", value: "1.0.0"),
    ]
    guard let url = parts.url else { return nil }
    return (url, try await token(), config.publishableKey)
  }
}
