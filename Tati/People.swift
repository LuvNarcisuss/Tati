import CryptoKit
import PhotosUI
import SwiftUI

@MainActor private func openConversation(with peer: UUID, in store: TravelStore) {
  store.requireAccount {
    if store.messages.contains(where: { $0.owner == peer || $0.recipient == peer }) {
      store.go(.chat(peer))
      return
    }
    let source = store.path
    store.perform("open-chat-" + peer.key) {
      try await store.verifyMutualContact(peer)
      if store.path == source { store.go(.chat(peer)) }
    }
  }
}

struct ProfileScreen: View {
  let author: WorkAuthor?
  var personal = false
  @EnvironmentObject var store: TravelStore
  @Environment(\.dismiss) private var dismiss
  @State private var type = "All"
  @ScaledMetric(relativeTo: .body) private var avatarSize: CGFloat = 74
  private var person: UUID? {
    if case .traveler(let id) = author { return id }
    return nil
  }
  private var traveler: Traveler? { store.travelers.first { $0.id == person } }
  var body: some View {
    GeometryReader { viewport in
      profile(topInset: viewport.safeAreaInsets.top)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .overlay(alignment: .topLeading) {
      if !personal {
        IconButton(art: "walletBack", label: "Back", size: 24) { dismiss() }
          .padding(8)
      }
    }
    .toolbar(.hidden, for: .navigationBar)
  }

  @ViewBuilder
  private func profile(topInset: CGFloat) -> some View {
    let portfolio = store.works.filter { $0.author == author && (personal || $0.status == "published") }
    if let author, traveler != nil || (person == nil && !portfolio.isEmpty) {
      ScrollView {
        VStack(alignment: .leading, spacing: 15) {
          profileHeader(author, portfolio: portfolio, topInset: topInset)
          VStack(alignment: .leading, spacing: 13) {
            if let traveler {
              if !traveler.place.isEmpty { Text(traveler.place).font(.caption) }
              if !traveler.bio.isEmpty { Text(traveler.bio) }
            }
            if personal {
              HStack {
                Button { store.go(.checkin) } label: {
                  Image("checkCard").resizable().scaledToFit()
                }.accessibilityLabel("Check in")
                Button { store.go(.wallet) } label: {
                  ProfileWalletCard()
                }.accessibilityLabel("My Wallet")
              }
              ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                  forRoute("Saved", .saved)
                  forRoute("Drafts", .drafts)
                  forRoute("My Plans", .plans)
                }
              }
            } else if let person, person != store.me {
              HStack {
                MainButton(title: store.follows(person) ? "Following" : "Follow") {
                  store.follow(person)
                }
                MainButton(title: "Message") { openConversation(with: person, in: store) }
              }
            }
            Picker("Posts", selection: $type) {
              ForEach(["All", "Clips", "Journals"], id: \.self) { Text($0) }
            }.pickerStyle(.segmented)
            let works = portfolio.filter {
              type == "All" || ($0.isClip ? "Clips" : "Journals") == type
            }
            if personal {
              ForEach(works.filter { $0.status != "published" }) { w in
                HStack {
                  Button(w.title) { store.open(w) }.buttonStyle(.plain)
                  Spacer()
                  Text(w.status == "declined" ? "Needs changes" : "In review").font(.caption)
                  if w.status == "declined" {
                    Button("Revise") { store.perform("revise") { try await revise(w) } }
                    Button("Details") {
                      Notices.show(
                        "Changes requested", w.reason ?? "Edit and submit a new version.")
                    }
                  }
                  Menu {
                    Button("Remove", role: .destructive) { remove(w) }
                  } label: {
                    Image(systemName: "ellipsis")
                  }
                }.travelField()
              }
            }
            let published = works.filter { $0.status == "published" }
            if !published.isEmpty || works.isEmpty { WorkGrid(works: published) }
            if personal {
              ForEach(works.filter { $0.status == "published" }) { w in
                Menu("Manage " + w.title) {
                  Button("Remove post", role: .destructive) { remove(w) }
                }.font(.footnote)
              }
            }
          }.padding(.horizontal)
        }.padding(.bottom)
      }
      .ignoresSafeArea(.container, edges: .top)
      .refreshable { await store.reload() }
    } else if personal {
      VStack(spacing: 15) {
        Icon("empty", 62)
        Text("Your travel profile").font(.title.bold())
        MainButton(title: "Sign in") { store.showAuth = true }
      }.padding(25)
    } else {
      MissingContent(message: "This traveler is no longer available.")
    }
  }
  private func profileHeader(_ author: WorkAuthor, portfolio: [Work], topInset: CGFloat) -> some View {
    let avatarTop = topInset + 220
    let avatarOnCover = avatarSize * 2 / 3
    return HStack(alignment: .top) {
      WorkAuthorAvatar(author: author, size: avatarSize)
      VStack(alignment: .leading, spacing: 0) {
        Text(store.authorName(author))
          .font(.title.bold()).lineLimit(1).minimumScaleFactor(0.70).foregroundStyle(.white)
          .padding(.bottom, 2)
          .frame(height: avatarOnCover, alignment: .bottomLeading)
        if let person {
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
              countButton("Following", store.links.filter { $0.owner == person }.count) {
                store.go(.connections(person, true))
              }
              countButton("Followers", store.links.filter { $0.target == person }.count) {
                store.go(.connections(person, false))
              }
            }
          }
          .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        } else {
          Text(portfolio.count == 1 ? "1 post" : "\(portfolio.count) posts")
            .font(.subheadline).padding(.top, 5)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if personal {
        IconButton(art: "edit", label: "Edit profile") { store.go(.edit) }
          .padding(.top, max(0, avatarSize - 44))
      }
    }
    .padding(.horizontal)
    .padding(.top, avatarTop)
    .background(alignment: .top) {
      let fallback = traveler.map(TravelerPresentation.coverAsset(for:))
        ?? portfolio.compactMap(\.asset).first ?? "hero-grand-canal"
      MediaPicture(asset: traveler?.cover == nil ? fallback : nil, file: traveler?.cover)
        .overlay(alignment: .bottom) {
          LinearGradient(stops: [
            .init(color: .clear, location: 0),
            .init(color: .black.opacity(0.64), location: 0.48),
            .init(color: .black.opacity(0.76), location: 1),
          ], startPoint: .top, endPoint: .bottom)
          .frame(height: avatarSize + 84)
        }
        .frame(height: avatarTop + avatarOnCover)
        .accessibilityHidden(true)
    }
    .overlay(alignment: .topTrailing) {
      if personal {
        IconButton(art: "gear", label: "Settings") { store.go(.settings) }
          .padding(8).padding(.top, topInset)
      } else if let person {
        Menu {
          Button("Report") { store.report(person, kind: "traveler") }
          Button("Block", role: .destructive) { store.block(person) }
        } label: {
          Icon("more", 34).frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("More options")
        .padding(8).padding(.top, topInset)
      }
    }
  }
  private func revise(_ work: Work) async throws {
    guard let owner = store.me, work.owner == owner else { return }
    var draft = Draft()
    draft.kind = work.kind
    draft.title = work.title
    draft.place = work.place
    draft.duration = work.duration
    draft.challenge =
      work.challenge && store.challenge?.id == work.challenge_id && store.challenge?.open == true
    draft.challengeID = draft.challenge ? work.challenge_id : nil
    let dir = try draft.folder(owner)
    for path in Set(work.files + [work.poster].compactMap({ $0 })) {
      let url = try await store.media(path)
      let (bytes, response) = try await URLSession.shared.data(from: url)
      guard (response as? HTTPURLResponse)?.statusCode == 200, !bytes.isEmpty else {
        throw Issue.message("The original media could not be recovered.")
      }
      let name = (path as NSString).lastPathComponent
      try bytes.write(to: dir.appendingPathComponent(name), options: .atomic)
    }
    draft.files = work.files.map { ($0 as NSString).lastPathComponent }
    draft.poster = work.poster.map { ($0 as NSString).lastPathComponent }
    try draft.save(owner)
    store.go(.drafts)
  }
  private func countButton(_ text: String, _ n: Int, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 4) {
        Text(n, format: .number).bold()
        Text(text)
      }
      .font(.subheadline)
      .lineLimit(1)
      .padding(.top, 5)
      .frame(minHeight: 44, alignment: .topLeading)
      .contentShape(Rectangle())
    }.buttonStyle(.plain)
  }
  private func forRoute(_ title: String, _ route: Screen) -> some View {
    Button(title) { store.go(route) }.font(.subheadline.bold()).padding(.horizontal, 14).padding(
      .vertical, 9
    ).background(.white, in: Capsule())
  }
  private func remove(_ w: Work) {
    Notices.show(
      "Remove this post?", "Its public links will stop working.",
      choices: [
        .init(title: "Cancel", style: .cancel),
        .init(title: "Remove", style: .destructive) {
          store.perform("removeWork") {
            try await store.api.remove("posts", ["id": "eq." + w.id.key])
            try await store.refresh()
          }
        },
      ])
  }
}
private struct ProfileWalletCard: View {
  var body: some View {
    // The reference tile is 162 by 84 points, including its transparent margins.
    Color.clear.aspectRatio(162.0 / 84.0, contentMode: .fit)
      .overlay {
        GeometryReader { geometry in
          let scale = geometry.size.width / 162
          ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 10)
              .fill(Color(red: 0.91, green: 0.95, blue: 1))
              .frame(width: 160, height: 80)
              .offset(x: 1, y: 2)
            Image("diamond").resizable().scaledToFit()
              .frame(width: 52, height: 52)
              .offset(x: 105, y: 26)
            Text("My Wallet").font(.system(size: 16, weight: .heavy))
              .foregroundStyle(Color(red: 0.12, green: 0.39, blue: 0.67))
              .offset(x: 16, y: 14)
            Image(systemName: "arrow.right").font(.system(size: 11, weight: .bold))
              .foregroundStyle(.white)
              .frame(width: 20, height: 20)
              .background(Color(red: 0.44, green: 0.67, blue: 0.92), in: Circle())
              .offset(x: 16, y: 47)
          }
          .frame(width: 162, height: 84, alignment: .topLeading)
          .scaleEffect(scale, anchor: .topLeading)
        }
      }
      .contentShape(Rectangle())
  }
}
struct EditProfileScreen: View {
  @EnvironmentObject var store: TravelStore
  @Environment(\.dismiss) var dismiss
  @State private var name = ""
  @State private var bio = ""
  @State private var place = ""
  @State private var avatar: PhotosPickerItem?
  @State private var cover: PhotosPickerItem?
  @State private var busy = false
  var body: some View {
    ScrollView {
      VStack(spacing: 13) {
        PhotosPicker(selection: $cover, matching: .images) {
          VStack {
            Icon("photo", 46)
            Text(cover == nil ? "Change cover" : "Cover selected")
          }.frame(maxWidth: .infinity, minHeight: 135).travelField()
        }
        PhotosPicker(selection: $avatar, matching: .images) {
          Label(
            avatar == nil ? "Change profile photo" : "Photo selected",
            systemImage: "person.crop.circle"
          ).travelField()
        }
        TextField("Name", text: $name).travelField()
        TextField("Home city", text: $place).travelField()
        TextField("About you", text: $bio, axis: .vertical).lineLimit(2...5).travelField()
        MainButton(title: "Save", busy: busy) { save() }
      }.padding()
    }.navigationTitle("Edit Profile").onAppear {
      if let p = store.travelers.first(where: { $0.id == store.me }) {
        name = p.nickname
        bio = p.bio
        place = p.place
      }
    }
  }
  private func save() {
    guard let id = store.me, !busy else { return }
    guard !name.clean.isEmpty, name.clean.count <= 60, bio.count <= 250, place.count <= 100 else {
      Notices.show("Check your profile", "Use a name under 61 characters and a bio under 251.")
      return
    }
    let others = store.travelers.filter { $0.id != id }
    if name.clean != store.name(id),
      others.contains(where: { TravelerPresentation.nameKey($0.nickname) == TravelerPresentation.nameKey(name) })
    {
      Notices.show("Choose another nickname", "That nickname is already in use.")
      return
    }
    busy = true
    Task {
      defer { busy = false }
      do {
        var fields: [String: Any] = ["bio": bio.clean, "place": place.clean]
        if name.clean != store.name(id) { fields["name"] = name.clean }
        for (field, item) in [("avatar", avatar), ("cover", cover)] {
          if let item {
            guard let data = try await item.loadTransferable(type: Data.self),
              let picture = UIImage(data: data),
              let jpg = picture.jpegData(compressionQuality: 0.8), jpg.count <= 52_428_800
            else { throw Issue.message("Choose a smaller photo.") }
            var filename = UUID().key + ".jpg"
            if field == "avatar" {
              let digest = SHA256.hash(data: jpg).map { String(format: "%02x", $0) }.joined()
              if others.compactMap(\.avatar).contains(where: { TravelerPresentation.avatarKey($0) == digest }) {
                throw Issue.message("That profile photo is already in use. Choose another one.")
              }
              filename = "avatar-" + digest + "-" + filename
            }
            let key = id.key + "/" + filename
            try await store.api.upload(jpg, key: key, mime: "image/jpeg")
            fields[field] = key
          }
        }
        _ = try await store.api.request(
          "rest/v1/travelers", "PATCH", query: ["id": "eq." + id.key], json: fields)
        try await store.refresh()
        dismiss()
      } catch { Notices.error(error) }
    }
  }
}
struct ConnectionsScreen: View {
  let person: UUID, following: Bool
  @EnvironmentObject var store: TravelStore
  var body: some View {
    let ids = store.links.filter { following ? $0.owner == person : $0.target == person }.map {
      following ? $0.target : $0.owner
    }
    ScrollView {
      VStack {
        if ids.isEmpty { EmptyPanel(text: following ? "No follows yet" : "No followers yet") }
        ForEach(ids, id: \.self) { id in
          HStack {
            Button {
              store.go(.traveler(id))
            } label: {
              HStack {
                Avatar(person: store.travelers.first { $0.id == id })
                Text(store.name(id))
              }
            }
            Spacer()
            if id != store.me {
              IconButton(art: "chat", label: "Message") {
                openConversation(with: id, in: store)
              }
            }
          }.travelField()
        }
      }.padding()
    }.navigationTitle(following ? "Following" : "Followers")
      .refreshable {
        do { try await store.refreshRelationships(for: person) } catch { Notices.error(error) }
      }
  }
}
struct BlockedScreen: View {
  @EnvironmentObject var store: TravelStore
  @State private var rows: [Traveler] = []
  private func load() async throws {
    struct Identity: Decodable { let id: UUID, name: String, avatar: String? }
    let blocked: [Identity] = try await store.api.pages("rpc/blocked_travelers", order: "id")
    let ids = Set(blocked.map(\.id))
    let people = blocked.map { Traveler(id: $0.id, name: $0.name, bio: "", place: "", avatar: $0.avatar) }
    rows = TravelerPresentation.prepare(store.travelers.filter { !ids.contains($0.id) } + people)
      .filter { ids.contains($0.id) }.sorted { $0.nickname < $1.nickname }
  }
  private func unblock(_ person: Traveler) {
    Notices.show("Unblock " + person.nickname + "?", choices: [
      .init(title: "Cancel", style: .cancel), .init(title: "Unblock") {
        store.perform("unblock") {
          try await store.api.remove("blocks", ["target": "eq." + person.id.key])
          try await store.refresh()
          try await load()
        }
      }])
  }
  var body: some View {
    ScrollView {
      VStack {
        if rows.isEmpty { EmptyPanel(text: "No blocked travelers") }
        ForEach(rows) { person in
          HStack {
            Avatar(person: person)
            Text(person.nickname)
            Spacer()
            Button("Unblock") { unblock(person) }
          }.travelField()
        }
      }.padding()
    }.navigationTitle("Blocked Travelers").task {
      do { try await load() } catch { Notices.error(error) }
    }
  }
}
struct ReportedScreen: View {
  @EnvironmentObject private var store: TravelStore
  @State private var rows: [SafetyReport] = []

  private func load() async throws {
    let reports: [SafetyReport] = try await store.api.pages("reports", order: "created_at.desc,id",
      filters: ["withdrawn_at": "is.null"])
    var seen = Set<String>()
    rows = reports.filter { seen.insert($0.kind + $0.subject.key).inserted }
  }
  private func withdraw(_ report: SafetyReport) {
    Notices.show("Withdraw this report?", report.label, choices: [
      .init(title: "Cancel", style: .cancel), .init(title: "Withdraw") {
        store.perform("withdraw" + report.id.key) {
          _ = try await store.api.request("rest/v1/rpc/withdraw_report", "POST",
            json: ["target_kind": report.kind, "target_id": report.subject.key])
          try await load()
          try await store.refresh()
        }
      }])
  }
  var body: some View {
    ScrollView {
      VStack {
        if rows.isEmpty { EmptyPanel(text: "No active reports") }
        ForEach(rows) { row in
          VStack(alignment: .leading, spacing: 5) {
            Text(row.kind.capitalized + " · " + row.reason).font(.caption)
            Text(row.label)
            Button("Withdraw report") { withdraw(row) }
          }.frame(maxWidth: .infinity, alignment: .leading).travelField()
            .contextMenu { Button("Withdraw report") { withdraw(row) } }
        }
      }.padding()
    }.navigationTitle("Reported Content").task { do { try await load() } catch { Notices.error(error) } }
  }
}

struct SettingsScreen: View {
  @EnvironmentObject var store: TravelStore
  @AppStorage("Tati.activityBadge") private var badges = true
  @State private var password = ""
  var body: some View {
    ScrollView {
      VStack(spacing: 11) {
        link("Blocked travelers", .blocked)
        link("Reported content", .reports)
        link("Privacy Policy", .agreement("Privacy Policy"))
        link("Terms of Use", .agreement("Terms of Use"))
        Toggle("Activity badges", isOn: $badges).travelField()
        HStack {
          Text("Language")
          Spacer()
          Text("English")
        }.travelField()
        HStack {
          Text("App version")
          Spacer()
          Text(
            Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
              ?? "1.0")
        }.travelField()
        Button("Sign out") {
          Notices.show(
            "Sign out?",
            choices: [
              .init(title: "Cancel", style: .cancel),
              .init(title: "Sign out") {
                store.perform("signout") {
                  _ = try await store.api.request(
                    "auth/v1/logout", "POST", query: ["scope": "local"])
                  try store.leave()
                }
              },
            ])
        }.travelField()
        Button("Delete account", role: .destructive, action: confirmAccountDeletion).travelField()
      }.padding()
    }.navigationTitle("Settings")
  }

  private func confirmAccountDeletion() {
    password = ""
    Notices.show(
      "Delete your account?",
      "Your posts, messages and account data will be removed. Enter your password to continue.",
      secureFields: [("Password", $password)],
      choices: [
        .init(title: "Cancel", style: .cancel),
        .init(title: "Delete", style: .destructive) {
          guard !password.isEmpty else {
            Notices.show("Enter your password")
            return
          }
          let confirmation = password
          store.perform("deleteAccount") {
            _ = try await store.api.request(
              "functions/v1/travel-account", "POST",
              json: ["action": "delete", "password": confirmation])
            let owner = store.me
            try store.leave()
            if let owner { try FileManager.default.removeItem(at: try Draft.directory(owner)) }
          }
        },
      ], onDismiss: { password = "" })
  }

  private func link(_ text: String, _ route: Screen) -> some View {
    Button {
      store.go(route)
    } label: {
      HStack {
        Text(text)
        Spacer()
        Image(systemName: "chevron.right").font(.caption)
      }.travelField()
    }
  }
}
struct InboxScreen: View {
  @EnvironmentObject var store: TravelStore
  @AppStorage("Tati.activityBadge") private var badges = true
  var body: some View {
    List {
      VStack(alignment: .leading, spacing: 12) {
        Image("chatTitle").resizable().scaledToFit().frame(height: 46).accessibilityLabel("Inbox")
        if store.me != nil {
          ForEach([("Interactions", "activityNotice"), ("System", "systemNotice"), ("Likes", "likeNotice")], id: \.0) { item in
            Button { store.go(.activity(item.0)) } label: {
              HStack {
                Icon(item.1, 38)
                Text(item.0).bold()
                Spacer()
                if badges {
                  let count = store.activity.filter { row in
                    guard row.read_at == nil else { return false }
                    switch item.0 {
                    case "System": return row.kind == "system"
                    case "Likes": return row.kind == "like"
                    default: return !["like", "system"].contains(row.kind)
                    }
                  }.count
                  if count > 0 {
                    Text(String(count)).font(.caption).padding(6).background(Palette.sand, in: Circle())
                  }
                }
              }.padding(.vertical, 5).contentShape(Rectangle())
            }.buttonStyle(.plain)
          }
          Divider()
        }
      }
      .listRowInsets(EdgeInsets(top: 16, leading: 16, bottom: 0, trailing: 16))
      .listRowBackground(Color.clear).listRowSeparator(.hidden)

      if store.me != nil {
        let conversations = store.conversations
        if conversations.isEmpty {
          EmptyPanel(text: "No conversations yet").listRowBackground(Color.clear).listRowSeparator(.hidden)
        }
        ForEach(conversations) { chat in
          conversationRow(chat)
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            .listRowBackground(Color.clear).listRowSeparator(.hidden)
        }
      } else {
        EmptyPanel(text: "Sign in to see your messages").listRowBackground(Color.clear)
        MainButton(title: "Sign in") { store.showAuth = true }.listRowBackground(Color.clear)
      }
    }
    .listStyle(.plain).scrollContentBackground(.hidden)
    .refreshable { await store.reload() }
  }

  private func conversationRow(_ chat: InboxConversation) -> some View {
    let pinned = chat.latest.pinned
    return Button { store.go(.chat(chat.id)) } label: {
      HStack {
        Avatar(person: store.travelers.first { $0.id == chat.id })
        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 6) {
            Text(store.name(chat.id)).bold().lineLimit(1)
            if pinned { Image(systemName: "pin.fill").font(.caption).foregroundStyle(.secondary) }
          }
          Text(chat.latest.body).lineLimit(1).foregroundStyle(.secondary)
        }
        Spacer()
        if badges && chat.isUnread {
          if chat.unreadCount > 0 {
            Text(String(chat.unreadCount)).font(.caption.bold()).padding(5).background(Palette.sand, in: Circle())
          } else {
            Circle().fill(Color.blue).frame(width: 9, height: 9)
          }
        }
      }.padding(.vertical, 6).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityValue([pinned ? "Pinned" : nil, chat.isUnread ? "Unread" : nil].compactMap { $0 }.joined(separator: ", "))
    .accessibilityIdentifier("inbox.chat." + chat.id.key)
    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
      Button {
        store.updateConversation(.delete, with: chat.id, through: chat.latest.id)
      } label: { Label("Delete", systemImage: "trash") }
      .tint(.red)
      Button {
        store.updateConversation(chat.isUnread ? .read : .unread, with: chat.id, through: chat.latest.id)
      } label: {
        Label(chat.isUnread ? "Mark as read" : "Mark as unread", systemImage: chat.isUnread ? "envelope.open" : "envelope.badge")
      }.tint(.blue)
      Button {
        store.updateConversation(pinned ? .unpin : .pin, with: chat.id, through: chat.latest.id)
      } label: { Label(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin") }
      .tint(.orange)
    }
  }
}
struct ChatScreen: View {
  let peer: UUID
  @EnvironmentObject var store: TravelStore
  @Environment(\.scenePhase) private var scenePhase
  @State private var draft = ""
  @State private var op = UUID()
  @State private var sending = false
  var body: some View {
    let thread = store.messages.filter { $0.owner == peer || $0.recipient == peer }
    let latest = thread.first
    let needsRead = latest?.marked_unread == true || thread.contains { $0.owner == peer && $0.read_at == nil }
    let readThrough = needsRead && scenePhase == .active && store.path.last == .chat(peer) ? latest?.id : nil
    return VStack {
      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(spacing: 12) {
            ForEach(thread.reversed()) {
              m in
              HStack {
                if m.owner == store.me { Spacer(minLength: 37) }
                Group {
                  if let kind = m.media_kind, let file = m.attachment {
                    PrivateAttachment(kind: kind, file: file)
                  } else {
                    if let link = URL(string: m.body), link.scheme == "tati", link.host == "work" {
                      Button {
                        store.accept(link)
                      } label: {
                        Label("View travel post", systemImage: "play.rectangle")
                      }
                    } else {
                      Text(m.body)
                    }
                  }
                }.padding(12).foregroundStyle(m.owner == store.me ? .white : .black).background(
                  m.owner == store.me ? Color.black : Color.white,
                  in: RoundedRectangle(cornerRadius: 15))
                if m.owner != store.me { Spacer(minLength: 37) }
              }.id(m.id)
            }
          }.padding()
        }.refreshable { await store.reload() }
        .onChange(of: latest?.id, initial: true) { _, id in
          if let id { proxy.scrollTo(id, anchor: .bottom) }
        }
        .onChange(of: readThrough, initial: true) { _, id in
          if let id { store.updateConversation(.read, with: peer, through: id) }
        }
      }
      if store.canContact(peer) {
        HStack(spacing: 4) {
          ChatAttachments(peer: peer)
          TextField("Message", text: $draft, axis: .vertical).lineLimit(1...4).travelField()
          IconButton(art: "send", label: "Send") { send() }.disabled(sending || draft.clean.isEmpty)
        }.padding().background(.black)
      } else {
        Button { store.go(.traveler(peer)) } label: {
          HStack {
            Label("Follow each other to message or call.", systemImage: "lock.fill")
            Spacer()
            Image(systemName: "chevron.right")
          }.font(.subheadline).padding()
            .frame(maxWidth: .infinity).foregroundStyle(.white).background(.black)
        }.accessibilityHint("View profile")
      }
    }.navigationTitle(store.name(peer)).toolbar {
      if store.canContact(peer) {
        ToolbarItem(placement: .topBarTrailing) {
          HStack(spacing: 0) {
            Button { placeCall(.voice) } label: {
              Image(systemName: "phone.fill").font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white).frame(width: 28, height: 28)
                .background(.orange.gradient, in: RoundedRectangle(cornerRadius: 5))
                .frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel("Voice call")
            Button { placeCall(.video) } label: {
              Icon("call", 30).frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel("Video call")
          }.buttonStyle(.plain).fixedSize()
        }
      }
      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          Button("View profile") { store.go(.traveler(peer)) }
          Button("Block traveler") { store.block(peer) }
        } label: {
          Image(systemName: "ellipsis")
        }
      }
    }
  }
  private func placeCall(_ mode: CallMode) {
    guard store.canContact(peer), store.currentCall == nil else { return }
    store.currentCall = CallRoute(id: UUID(), peer: peer, offer: nil, mode: mode)
  }
  private func send() {
    guard let me = store.me, !draft.clean.isEmpty, !sending else { return }
    sending = true
    Task {
      defer { sending = false }
      do {
        try store.requireMutualContact(peer)
        try await store.api.insert(
          "messages", ["id": op.key, "owner": me.key, "recipient": peer.key, "body": draft.clean],
          ignoreDuplicate: true)
        draft = ""
        op = UUID()
        try await store.refresh()
      } catch { Notices.error(error) }
    }
  }
}
struct ActivityScreen: View {
  let kind: String
  @EnvironmentObject var store: TravelStore
  var body: some View {
    ScrollView {
      VStack {
        let rows = store.activity.filter {
          kind == "System"
            ? $0.kind == "system"
            : (kind == "Likes" ? $0.kind == "like" : !["system", "like"].contains($0.kind))
        }
        if rows.isEmpty { EmptyPanel(text: "No activity yet") }
        ForEach(rows) { r in
          HStack {
            Button(r.body) {
              if let id = r.post, let w = store.works.first(where: { $0.id == id }) {
                store.open(w)
              } else if let actor = r.actor {
                store.go(.traveler(actor))
              } else {
                Notices.show("Activity", r.body)
              }
            }
            Spacer()
            IconButton(art: "trash", label: "Remove notification") {
              store.perform("activity") {
                try await store.api.remove("activity", ["id": "eq." + r.id.key])
                try await store.refresh()
              }
            }
          }.travelField()
        }
      }.padding()
    }.navigationTitle(kind).task {
      let unread = store.activity.filter { r in
        r.read_at == nil
          && (kind == "System"
            ? r.kind == "system"
            : kind == "Likes" ? r.kind == "like" : !["system", "like"].contains(r.kind))
      }
      guard !unread.isEmpty else { return }
      do {
        _ = try await store.api.request(
          "rest/v1/activity", "PATCH",
          query: ["id": "in.(" + unread.map { $0.id.key }.joined(separator: ",") + ")"],
          json: ["read_at": Date().ISO8601Format()])
        try await store.refresh()
      } catch { Notices.error(error) }
    }
  }
}

struct SharePostScreen: View {
  let id: UUID
  @EnvironmentObject var store: TravelStore
  @State private var query = ""
  var body: some View {
    ScrollView {
      VStack {
        TextField("Search travelers", text: $query).travelField()
        let people = store.travelers.filter {
          store.canContact($0.id) && (query.isEmpty || $0.nickname.localizedCaseInsensitiveContains(query))
        }
        if people.isEmpty {
          EmptyPanel(text: query.isEmpty ? "Follow each other to share posts in a message." : "No matching travelers")
        }
        ForEach(people) { person in
          Button {
            guard let me = store.me else { return }
            store.perform("sharePost") {
              try store.requireMutualContact(person.id)
              try await store.api.insert(
                "messages",
                [
                  "id": UUID().key, "owner": me.key, "recipient": person.id.key,
                  "body": "tati://work/" + id.key,
                ])
              try await store.refresh()
              store.go(.chat(person.id))
            }
          } label: {
            HStack {
              Avatar(person: person)
              Text(person.nickname)
              Spacer()
              Icon("send", 22)
            }.travelField()
          }
        }
      }.padding()
    }.navigationTitle("Share in a Message").refreshable { await store.reload() }
  }
}
