import PhotosUI
import SwiftUI

struct ProfileScreen: View {
  let person: UUID?
  var personal: Bool
  @EnvironmentObject var store: TravelStore
  @State private var type = "All"
  private var traveler: Traveler? { store.travelers.first { $0.id == person } }
  var body: some View {
    if let person, let traveler {
      ScrollView {
        VStack(alignment: .leading, spacing: 15) {
          ZStack(alignment: .topTrailing) {
            MediaPicture(asset: traveler.cover == nil ? "journeyArt" : nil, file: traveler.cover)
              .frame(height: 205).clipped()
            if personal {
              IconButton(art: "gear", label: "Settings") { store.go(.settings) }.padding(8)
            } else {
              Menu {
                Button("Report") { store.report(person, kind: "traveler") }
                Button("Block", role: .destructive) { store.block(person) }
              } label: {
                Icon("more", 34)
              }.padding(12)
            }
          }
          VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .bottom) {
              Avatar(person: traveler, size: 74)
              VStack(alignment: .leading) {
                Text(traveler.name).font(.title.bold())
                if !traveler.place.isEmpty { Text(traveler.place).font(.caption) }
              }
              Spacer()
              if personal { IconButton(art: "edit", label: "Edit profile") { store.go(.edit) } }
            }
            if !traveler.bio.isEmpty { Text(traveler.bio) }
            HStack {
              countButton("Following", store.links.filter { $0.owner == person }.count) {
                store.go(.connections(person, true))
              }
              Spacer()
              countButton("Followers", store.links.filter { $0.target == person }.count) {
                store.go(.connections(person, false))
              }
            }.padding(.horizontal, 16).travelField()
            if personal {
              Button {
                store.go(.wallet)
              } label: {
                HStack {
                  Icon("diamond")
                  Text("My Wallet").bold()
                  Spacer()
                  Text("Recharge").font(.footnote.bold())
                }.travelField()
              }
              HStack {
                card("checkCard", "Check in", .checkin)
                card("backpackCard", "Backpack", .backpack)
              }
              ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                  forRoute("Saved", .saved)
                  forRoute("Drafts", .drafts)
                  forRoute("My Plans", .plans)
                }
              }
            } else if person != store.me {
              HStack {
                MainButton(title: store.follows(person) ? "Following" : "Follow") {
                  store.follow(person)
                }
                MainButton(title: "Message") { store.requireAccount { store.go(.chat(person)) } }
              }
            }
            Picker("Posts", selection: $type) {
              ForEach(["All", "Clips", "Journals"], id: \.self) { Text($0) }
            }.pickerStyle(.segmented)
            let works = store.works.filter {
              $0.owner == person && (type == "All" || ($0.isClip ? "Clips" : "Journals") == type)
            }
            if personal {
              ForEach(works.filter { $0.status != "published" }) { w in
                HStack {
                  Text(w.title)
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
            WorkGrid(works: works.filter { $0.status == "published" })
            if personal {
              ForEach(works.filter { $0.status == "published" }) { w in
                Menu("Manage " + w.title) {
                  Button("Remove post", role: .destructive) { remove(w) }
                }.font(.footnote)
              }
            }
          }.padding(.horizontal)
        }.padding(.bottom)
      }.refreshable { await store.reload() }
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
      VStack {
        Text("\(n)").bold()
        Text(text).font(.caption)
      }
    }
  }
  private func card(_ art: String, _ title: String, _ route: Screen) -> some View {
    Button {
      store.go(route)
    } label: {
      Image(art).resizable().scaledToFit()
    }.accessibilityLabel(title)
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
        name = p.name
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
    busy = true
    Task {
      defer { busy = false }
      do {
        var fields: [String: Any] = ["name": name.clean, "bio": bio.clean, "place": place.clean]
        for (field, item) in [("avatar", avatar), ("cover", cover)] {
          if let item {
            guard let data = try await item.loadTransferable(type: Data.self),
              let picture = UIImage(data: data),
              let jpg = picture.jpegData(compressionQuality: 0.8), jpg.count <= 52_428_800
            else { throw Issue.message("Choose a smaller photo.") }
            let key = id.key + "/" + UUID().key + ".jpg"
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
                store.requireAccount { store.go(.chat(id)) }
              }
            }
          }.travelField()
        }
      }.padding()
    }.navigationTitle(following ? "Following" : "Followers")
  }
}
struct BlockedScreen: View {
  @EnvironmentObject var store: TravelStore
  @State private var rows: [Relationship] = []
  private func load() async throws { rows = try await store.api.list("blocks") }
  var body: some View {
    ScrollView {
      VStack {
        if rows.isEmpty { EmptyPanel(text: "No blocked travelers") }
        ForEach(rows, id: \.target) { row in
          HStack {
            Text("Traveler " + row.target.key.prefix(8))
            Spacer()
            Button("Unblock") {
              store.perform("unblock") {
                try await store.api.remove("blocks", ["target": "eq." + row.target.key])
                try await load()
                try await store.refresh()
              }
            }
          }.travelField()
        }
      }.padding()
    }.navigationTitle("Blocked Travelers").task {
      do { try await load() } catch { Notices.error(error) }
    }
  }
}
struct SettingsScreen: View {
  @EnvironmentObject var store: TravelStore
  @AppStorage("Tati.activityBadge") private var badges = true
  @State private var deleting = false
  @State private var password = ""
  var body: some View {
    ScrollView {
      VStack(spacing: 11) {
        link("Blocked travelers", .blocked)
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
        Button("Delete account", role: .destructive) { deleting = true }.travelField()
      }.padding()
    }.navigationTitle("Settings").alert("Delete your account?", isPresented: $deleting) {
      SecureField("Password", text: $password)
      Button("Cancel", role: .cancel) { password = "" }
      Button("Delete", role: .destructive) {
        guard !password.isEmpty else {
          Notices.show("Enter your password")
          return
        }
        let confirmation = password
        password = ""
        store.perform("deleteAccount") {
          _ = try await store.api.request(
            "functions/v1/travel-account", "POST",
            json: ["action": "delete", "password": confirmation])
          let owner = store.me
          try store.leave()
          if let owner { try FileManager.default.removeItem(at: try Draft.directory(owner)) }
        }
      }
    } message: {
      Text(
        "Your posts, messages and account data will be removed. Enter your password to continue.")
    }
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
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        Image("chatTitle").resizable().scaledToFit().frame(height: 46).accessibilityLabel("Inbox")
        if let me = store.me {
          ForEach(
            [
              ("Interactions", "activityNotice"), ("System", "systemNotice"),
              ("Likes", "likeNotice"),
            ], id: \.0
          ) { item in
            Button {
              store.go(.activity(item.0))
            } label: {
              HStack {
                Icon(item.1, 38)
                Text(item.0).bold()
                Spacer()
                if badges {
                  let n = store.activity.filter { $0.read_at == nil }.filter {
                    item.0 == "System"
                      ? $0.kind == "system"
                      : (item.0 == "Likes"
                        ? $0.kind == "like" : !["like", "system"].contains($0.kind))
                  }.count
                  if n > 0 {
                    Text("\(n)").font(.caption).padding(6).background(Palette.sand, in: Circle())
                  }
                }
              }.padding(.vertical, 5)
            }
          }
          Divider()
          let peers = store.messages.reduce(into: [UUID]()) { ids, m in
            let peer = m.owner == me ? m.recipient : m.owner
            if !ids.contains(peer) { ids.append(peer) }
          }
          if peers.isEmpty { EmptyPanel(text: "No conversations yet") }
          ForEach(peers, id: \.self) { peer in
            Button {
              store.go(.chat(peer))
            } label: {
              HStack {
                Avatar(person: store.travelers.first { $0.id == peer })
                VStack(alignment: .leading) {
                  Text(store.name(peer)).bold()
                  Text(
                    store.messages.first { $0.owner == peer || $0.recipient == peer }?.body ?? ""
                  ).lineLimit(1).foregroundStyle(.secondary)
                }
                Spacer()
                if badges {
                  let unread = store.messages.filter {
                    $0.owner == peer && $0.recipient == me && $0.read_at == nil
                  }.count
                  if unread > 0 {
                    Text(String(unread)).font(.caption.bold()).padding(5).background(
                      Palette.sand, in: Circle())
                  }
                }
              }.padding(.vertical, 6)
            }
          }
        } else {
          EmptyPanel(text: "Sign in to see your messages")
          MainButton(title: "Sign in") { store.showAuth = true }
        }
      }.padding()
    }.refreshable { await store.reload() }
  }
}
struct ChatScreen: View {
  let peer: UUID
  @EnvironmentObject var store: TravelStore
  @State private var draft = ""
  @State private var op = UUID()
  @State private var sending = false
  var body: some View {
    VStack {
      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(spacing: 12) {
            ForEach(store.messages.filter { $0.owner == peer || $0.recipient == peer }.reversed()) {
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
        }.onChange(of: store.messages.first?.id, initial: true) { _, _ in
          if let id = store.messages.first(where: { $0.owner == peer || $0.recipient == peer })?.id
          {
            proxy.scrollTo(id, anchor: .bottom)
            if let me = store.me,
              store.messages.contains(where: { $0.owner == peer && $0.read_at == nil })
            {
              store.perform("read" + peer.key) {
                _ = try await store.api.request(
                  "rest/v1/messages", "PATCH",
                  query: [
                    "owner": "eq." + peer.key, "recipient": "eq." + me.key, "read_at": "is.null",
                  ], json: ["read_at": Date().ISO8601Format()])
                try await store.refresh()
              }
            }
          }
        }
      }
      HStack(spacing: 4) {
        ChatAttachments(peer: peer)
        TextField("Message", text: $draft, axis: .vertical).lineLimit(1...4).travelField()
        IconButton(art: "send", label: "Send") { send() }.disabled(sending)
      }.padding().background(.black)
    }.navigationTitle(store.name(peer)).toolbar {
      IconButton(art: "call", label: "Video call") {
        store.currentCall = CallRoute(id: UUID(), peer: peer, offer: nil)
      }
      Menu {
        Button("View profile") { store.go(.traveler(peer)) }
        Button("Block traveler") { store.block(peer) }
      } label: {
        Image(systemName: "ellipsis")
      }
    }
  }
  private func send() {
    guard let me = store.me, !draft.clean.isEmpty, !sending else { return }
    sending = true
    Task {
      defer { sending = false }
      do {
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
        TextField("Find a traveler", text: $query).travelField()
        let people = store.travelers.filter {
          $0.id != store.me && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query))
        }
        if people.isEmpty { EmptyPanel(text: "No travelers to share with yet") }
        ForEach(people) { person in
          Button {
            guard let me = store.me else { return }
            store.perform("sharePost") {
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
              Text(person.name)
              Spacer()
              Icon("send", 22)
            }.travelField()
          }
        }
      }.padding()
    }.navigationTitle("Share in a Message")
  }
}
