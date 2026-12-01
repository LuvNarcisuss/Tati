import SwiftUI
import UIKit

@MainActor
enum Notices {
  struct Choice {
    var title: String
    var style: UIAlertAction.Style = .default
    var run: () -> Void = {}
  }
  private static var queue: [(String, String, [Choice])] = []
  private static weak var displayed: UIAlertController?
  static func show(
    _ title: String, _ message: String = "", choices: [Choice] = [.init(title: "OK")]
  ) {
    if displayed?.title == title && displayed?.message == message { return }
    guard !queue.contains(where: { $0.0 == title && $0.1 == message }) else { return }
    queue.append((title, message, choices))
    presentNext()
  }
  static func error(_ failure: Error) {
    if failure is CancellationError || (failure as? URLError)?.code == .cancelled { return }
    let message =
      (failure as? Issue)?.errorDescription
      ?? ((failure is URLError)
        ? "Check your connection and try again."
        : "This action could not be completed. Please try again.")
    show("Something went wrong", message)
  }
  private static func presentNext() {
    guard displayed == nil, !queue.isEmpty else { return }
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first {
      $0.activationState == .foregroundActive
    }
    guard var top = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController else {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { presentNext() }
      return
    }
    while let child = top.presentedViewController { top = child }
    if top.isBeingDismissed || top.isBeingPresented {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { presentNext() }
      return
    }
    let (title, message, choices) = queue.removeFirst()
    let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
    for choice in choices {
      alert.addAction(
        UIAlertAction(title: choice.title, style: choice.style) { _ in
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            displayed = nil
            choice.run()
            presentNext()
          }
        })
    }
    displayed = alert
    top.present(alert, animated: true)
  }
}

@MainActor
final class TravelStore: ObservableObject {
  let api = TravelService()
  @Published private(set) var me: UUID?
  @Published var works: [Work] = []
  @Published var challenge: TravelChallenge?
  @Published var travelers: [Traveler] = []
  @Published var counts: [UUID: Counts] = [:]
  @Published var links: [Relationship] = []
  @Published var reactions: [Reaction] = []
  @Published var messages: [Letter] = []
  @Published var activity: [ActivityItem] = []
  @Published private(set) var entry = true
  @Published var path: [Screen] = []
  @Published var tab = 0
  @Published var currentCall: CallRoute?
  private var seenCalls = Set<UUID>()
  @Published var showAuth = false
  @Published var loading = false
  @Published private(set) var busy = Set<String>()
  private var inbound: UUID?
  private var histories: [Int: [Screen]] = [:]
  private var channel: Task<Void, Never>?
  private var scope = UUID()
  private var sequence = 0
  private var signed: [String: (URL, Date)] = [:]

  func accept(_ url: URL) {
    guard url.scheme == "tati", url.host == "work", let id = UUID(uuidString: url.lastPathComponent)
    else { return }
    inbound = id
    if !entry { resolveInbound() }
  }
  private func resolveInbound() {
    guard let id = inbound else { return }
    inbound = nil
    if let work = published.first(where: { $0.id == id }) {
      open(work)
    } else {
      Notices.show("Post unavailable", "This post may have been removed or made private.")
    }
  }
  func select(_ index: Int) {
    if index == tab {
      path.removeAll()
      return
    }
    histories[tab] = path
    tab = index
    path = histories[index] ?? []
  }
  func go(_ screen: Screen) { path.append(screen) }
  func open(_ work: Work) { go(work.isClip ? .player(work.id) : .journal(work.id)) }
  func name(_ id: UUID?) -> String { travelers.first { $0.id == id }?.name ?? "Traveler" }
  func byline(_ work: Work) -> String { work.byline ?? name(work.owner) }
  var published: [Work] { works.filter { $0.status == "published" } }
  func requireAccount(_ action: () -> Void) {
    if me != nil { action() } else { showAuth = true }
  }
  func perform(_ key: String, _ action: @escaping @MainActor () async throws -> Void) {
    guard busy.insert(key).inserted else { return }
    let current = scope
    Task {
      defer { if current == scope { busy.remove(key) } }
      do { try await action() } catch { if current == scope { Notices.error(error) } }
    }
  }
  func signIn(email: String, password: String) async throws {
    let session = try await api.authenticate(email, password)
    try api.remember(session)
    let activeScope = scope
    do {
      try await api.insert(
        "consents", ["owner": session.user.id.key, "revision": TravelService.revision],
        ignoreDuplicate: true)
      try await resumeSession()
    } catch {
      if scope == activeScope, api.session?.user.id == session.user.id { try api.clear() }
      throw error
    }
  }
  func resumeSession() async throws {
    guard let user = api.session?.user.id else { throw Issue.message("Please sign in to continue.") }
    let activeScope = scope
    let old = me
    me = user
    do { try await refresh() } catch {
      if scope == activeScope { me = old }
      throw error
    }
    guard scope == activeScope, api.session?.user.id == user else { throw CancellationError() }
    showAuth = false
    entry = false
    channel?.cancel()
    resolveInbound()
    startChannel()
  }
  func leave() throws {
    try api.clear()
    scope = UUID()
    busy.removeAll()
    channel?.cancel()
    channel = nil
    currentCall = nil
    seenCalls = []
    me = nil
    messages = []
    reactions = []
    activity = []
    works = []
    travelers = []
    links = []
    counts = [:]
    signed = [:]
    path = []
    histories = [:]
    tab = 0
    entry = true
    showAuth = false
  }
  func refresh() async throws {
    guard let account = me else { throw CancellationError() }
    sequence += 1
    let version = sequence
    loading = true
    defer { if version == sequence { loading = false } }
    async let themes: [TravelChallenge] = api.list(
      "challenges", query: ["order": "starts_at.desc", "limit": "1"])
    async let posts: [Work] = api.pages("posts", order: "created_at.desc,id")
    async let people: [Traveler] = api.pages("travelers", order: "name,id")
    async let totals: [Counts] = api.pages("rpc/clip_counts", order: "post")
    async let relationships: [Relationship] = api.pages("follows", order: "owner,target")
    let (p, t, c, r, challenges) = try await (posts, people, totals, relationships, themes)
    async let saved: [Reaction] = api.pages(
      "reactions", order: "post,kind", filters: ["owner": "eq." + account.key])
    async let inbox: [Letter] = api.pages("messages", order: "created_at.desc,id")
    async let events: [ActivityItem] = api.pages("activity", order: "created_at.desc,id")
    let (mine, letters, notes) = try await (saved, inbox, events)
    guard version == sequence, account == me else { return }
    challenge = challenges.first
    var seenWork = Set<UUID>()
    works = p.filter { seenWork.insert($0.id).inserted }
    travelers = t
    counts = Dictionary(c.map { ($0.post, $0) }, uniquingKeysWith: { _, latest in latest })
    links = r
    reactions = mine
    messages = letters
    activity = notes
  }
  private func invitations() async throws {
    guard let me, currentCall == nil else { return }
    let rows: [TravelCall] = try await api.list(
      "private_calls",
      query: [
        "recipient": "eq." + me.key, "state": "eq.ringing",
        "expires_at": "gt." + Date().ISO8601Format(), "limit": "1",
      ])
    guard let row = rows.first, let offer = row.offer, seenCalls.insert(row.id).inserted else {
      return
    }
    Notices.show(
      "Incoming video call", name(row.caller),
      choices: [
        .init(title: "Decline", style: .cancel) {
          self.perform("decline") {
            _ = try await self.api.request(
              "rest/v1/rpc/update_travel_call", "POST",
              json: ["operation": "decline", "call_id": row.id.key])
          }
        },
        .init(title: "Answer") {
          self.currentCall = CallRoute(id: row.id, peer: row.caller, offer: offer)
        },
      ])
  }
  func reload() async { do { try await refresh() } catch { Notices.error(error) } }
  func media(_ file: String) async throws -> URL {
    if let (url, expires) = signed[file], expires > Date() { return url }
    let current = scope
    let url = try await api.signedURL(file)
    guard current == scope else { throw CancellationError() }
    signed[file] = (url, Date().addingTimeInterval(3000))
    return url
  }
  func reacting(_ work: UUID, _ kind: String) -> Bool {
    reactions.contains { $0.post == work && $0.kind == kind }
  }
  func react(_ work: UUID, _ kind: String) {
    requireAccount {
      guard let owner = me else { return }
      perform(kind + work.key) {
        if self.reacting(work, kind) {
          try await self.api.remove(
            "reactions",
            ["owner": "eq." + owner.key, "post": "eq." + work.key, "kind": "eq." + kind])
        } else {
          try await self.api.insert(
            "reactions", ["owner": owner.key, "post": work.key, "kind": kind], ignoreDuplicate: true
          )
        }
        try await self.refresh()
      }
    }
  }
  func follows(_ user: UUID) -> Bool { links.contains { $0.owner == me && $0.target == user } }
  func follow(_ user: UUID) {
    requireAccount {
      guard let owner = me, owner != user else { return }
      perform("follow" + user.key) {
        if self.follows(user) {
          try await self.api.remove(
            "follows", ["owner": "eq." + owner.key, "target": "eq." + user.key])
        } else {
          try await self.api.insert(
            "follows", ["owner": owner.key, "target": user.key], ignoreDuplicate: true)
        }
        try await self.refresh()
      }
    }
  }
  func report(_ id: UUID, kind: String) {
    requireAccount {
      guard let owner = me else { return }
      let reasons = [
        "Harassment", "Inappropriate content", "Misleading information", "Spam", "Other",
      ]
      Notices.show(
        "Report", "Choose a reason.",
        choices: reasons.map { reason in
          .init(title: reason) {
            self.perform("report") {
              try await self.api.insert(
                "reports", ["owner": owner.key, "subject": id.key, "kind": kind, "reason": reason])
              Notices.show("Report received")
            }
          }
        } + [.init(title: "Cancel", style: .cancel)])
    }
  }
  func block(_ target: UUID) {
    requireAccount {
      guard let owner = me else { return }
      Notices.show(
        "Block traveler?", "Their posts and messages will be hidden.",
        choices: [
          .init(title: "Cancel", style: .cancel),
          .init(title: "Block", style: .destructive) {
            self.perform("block") {
              try await self.api.insert(
                "blocks", ["owner": owner.key, "target": target.key], ignoreDuplicate: true)
              self.signed.removeAll()
              self.path.removeAll()
              try await self.refresh()
            }
          },
        ])
    }
  }
  private func startChannel() {
    channel = Task {
      while !Task.isCancelled {
        do {
          guard let (url, token, _) = try await api.realtimeCredentials() else { return }
          let socket = URLSession.shared.webSocketTask(with: url)
          socket.resume()
          defer { socket.cancel(with: .goingAway, reason: nil) }
          let config: [[String: String]] = ["messages", "activity", "private_calls"].map {
            ["event": "*", "schema": "public", "table": $0]
          }
          let join: [String: Any] = [
            "topic": "realtime:travel-inbox", "event": "phx_join",
            "payload": ["config": ["postgres_changes": config], "access_token": token]
              as [String: Any], "ref": "1",
          ]
          let data = try JSONSerialization.data(withJSONObject: join)
          try await socket.send(.string(String(decoding: data, as: UTF8.self)))
          let pulse = Task {
            while !Task.isCancelled {
              try await Task.sleep(for: .seconds(25))
              try await socket.send(
                .string(#"{"topic":"phoenix","event":"heartbeat","payload":{},"ref":"ping"}"#))
            }
          }
          defer { pulse.cancel() }
          try await withTaskCancellationHandler {
            while !Task.isCancelled {
              let message = try await socket.receive()
              if case .string(let text) = message, let raw = text.data(using: .utf8),
                let frame = try JSONSerialization.jsonObject(with: raw) as? [String: Any]
              {
                if frame["event"] as? String == "postgres_changes" || frame["ref"] as? String == "1"
                {
                  try await self.refresh()
                  try await self.invitations()
                }
                if frame["event"] as? String == "phx_error" { break }
              }
            }
          } onCancel: {
            socket.cancel(with: .goingAway, reason: nil)
          }
        } catch { if Task.isCancelled { return } }
        try? await Task.sleep(for: .seconds(4))
      }
    }
  }
}
