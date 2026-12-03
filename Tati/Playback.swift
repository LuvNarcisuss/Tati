import AVFoundation
import Combine
import SwiftUI

private final class PlayerCanvas: UIView {
  override class var layerClass: AnyClass { AVPlayerLayer.self }
  var videoLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
private struct MovieSurface: UIViewRepresentable {
  let player: AVPlayer
  func makeUIView(context: Context) -> PlayerCanvas {
    let v = PlayerCanvas()
    v.backgroundColor = .black
    v.videoLayer.videoGravity = .resizeAspect
    return v
  }
  func updateUIView(_ view: PlayerCanvas, context: Context) { view.videoLayer.player = player }
}
@MainActor private final class Playback: ObservableObject {
  let player = AVPlayer()
  @Published private(set) var clipID: UUID?
  @Published var playing = false
  @Published var muted = false
  @Published var waiting = false
  @Published var position: Double = 0
  @Published var duration: Double = 0
  private var observer: Any?
  private var status: NSKeyValueObservation?, timeControl: NSKeyValueObservation?
  private var finish: AnyCancellable?
  private var failed: AnyCancellable?
  func load(_ url: URL, clipID: UUID, seconds: Double) {
    stop()
    self.clipID = clipID
    duration = seconds
    position = 0
    player.isMuted = muted
    let item = AVPlayerItem(url: url)
    player.replaceCurrentItem(with: item)
    status = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
      Task { @MainActor in
        guard let self, self.player.currentItem === item else { return }
        if item.status == .failed {
          self.player.pause()
          self.waiting = false
          Notices.show("Video unavailable", "Open the clip again to retry.")
        }
      }
    }
    timeControl = player.observe(\.timeControlStatus, options: [.initial, .new]) {
      [weak self] player, _ in
      Task { @MainActor in
        self?.playing = player.timeControlStatus == .playing
        self?.waiting = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
      }
    }
    finish = NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime, object: item)
      .receive(on: RunLoop.main).sink { [weak self, weak item] _ in
        guard let self, let item, self.player.currentItem === item,
          UIApplication.shared.applicationState == .active else { return }
        self.player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        self.player.play()
      }
    failed = NotificationCenter.default.publisher(
      for: .AVPlayerItemFailedToPlayToEndTime, object: item
    ).receive(on: RunLoop.main).sink { [weak self] _ in
      self?.player.pause()
      Notices.show("Playback interrupted", "Tap play to try again.")
    }
    observer = player.addPeriodicTimeObserver(
      forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
    ) { [weak self, weak item] time in
      Task { @MainActor in
        guard let self, let item, self.player.currentItem === item else { return }
        if time.seconds.isFinite { self.position = time.seconds }
        if let d = self.player.currentItem?.duration.seconds, d.isFinite, d > 0 {
          self.duration = d
        }
      }
    }
    player.play()
  }
  func toggle() {
    if playing || waiting {
      player.pause()
    } else {
      if duration > 0, position >= duration - 0.4 { seek(0) }
      player.play()
    }
  }
  func seek(_ value: Double) {
    player.seek(to: CMTime(seconds: value, preferredTimescale: 600))
    position = value
  }
  func mute() {
    muted.toggle()
    player.isMuted = muted
  }
  func stop() {
    status = nil
    timeControl = nil
    finish = nil
    failed = nil
    if let observer {
      player.removeTimeObserver(observer)
      self.observer = nil
    }
    player.pause()
    player.replaceCurrentItem(with: nil)
    clipID = nil
    playing = false
    waiting = false
  }
}
struct ClipPlayerScreen: View {
  let first: UUID
  @EnvironmentObject var store: TravelStore
  @Environment(\.scenePhase) private var phase
  @StateObject private var playback = Playback()
  @State private var selected: UUID?
  @State private var previous: [UUID: Double] = [:]
  @State private var isVisible = false
  @State private var showingComments = false
  private var items: [Work] {
    if let preview = store.works.first(where: { $0.id == first && $0.status != "published" }) { return [preview] }
    return store.discoveryClips
  }
  private var work: Work? { items.first { $0.id == (selected ?? first) } }
  var body: some View {
    ZStack {
      Color.black.ignoresSafeArea()
      if let work {
        ClipPager(items: items.map(\.id), current: work.id, store: store, playback: playback,
          showingComments: $showingComments) { id in
          guard isVisible, id != work.id else { return }
          if let playingID = playback.clipID { previous[playingID] = playback.position }
          playback.stop()
          selected = id
        }
        .id(items.map(\.id))
      } else {
        MissingContent(message: "This clip is no longer available.").foregroundStyle(.white)
      }
    }.toolbarColorScheme(.dark, for: .navigationBar)
      .modifier(WorkDiscussion(work: work?.id ?? first, isPresented: $showingComments))
      .onAppear { isVisible = true }.onDisappear {
        if let id = playback.clipID { previous[id] = playback.position }
        isVisible = false
        playback.stop()
      }
      .onChange(of: phase) { _, p in if p != .active { playback.player.pause() } }
      .onChange(of: store.showAuth) { _, open in if open { playback.player.pause() } }
      .task(id: "\(work?.id.key ?? "")-\(isVisible)") {
        playback.stop()
        guard isVisible, let work else { return }
        do {
          let url: URL
          if let asset = work.asset,
            let local = Bundle.main.url(forResource: asset, withExtension: "mp4")
          {
            url = local
          } else if let file = work.files.first {
            url = try await store.media(file)
          } else {
            throw Issue.message("This video is unavailable.")
          }
          try Task.checkCancellation()
          playback.load(url, clipID: work.id, seconds: work.duration)
          if phase != .active || store.showAuth { playback.player.pause() }
          if let pos = previous[work.id] { playback.seek(pos) }
        } catch { Notices.error(error) }
      }
  }
}
private struct ClipPager: UIViewControllerRepresentable {
  let items: [UUID]
  let current: UUID
  let store: TravelStore
  let playback: Playback
  @Binding var showingComments: Bool
  let select: (UUID) -> Void

  typealias Page = UIHostingController<ClipPage>

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeUIViewController(context: Context) -> UIPageViewController {
    let pager = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .vertical)
    pager.view.backgroundColor = .black
    pager.dataSource = items.count > 1 ? context.coordinator : nil
    pager.delegate = context.coordinator
    pager.setViewControllers([page(current, active: true)], direction: .forward, animated: false)
    return pager
  }

  func updateUIViewController(_ pager: UIPageViewController, context: Context) {
    context.coordinator.parent = self
  }

  private func page(_ id: UUID, active: Bool = false) -> Page {
    let host = Page(rootView: ClipPage(id: id, isCurrent: active, store: store, playback: playback,
      showingComments: $showingComments))
    host.view.backgroundColor = .black
    return host
  }

  @MainActor final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
    var parent: ClipPager
    init(_ parent: ClipPager) { self.parent = parent }

    func pageViewController(_ pager: UIPageViewController, viewControllerBefore page: UIViewController) -> UIViewController? {
      neighbor(of: page, step: -1)
    }

    func pageViewController(_ pager: UIPageViewController, viewControllerAfter page: UIViewController) -> UIViewController? {
      neighbor(of: page, step: 1)
    }

    private func neighbor(of controller: UIViewController, step: Int) -> Page? {
      let ids = parent.items
      guard ids.count > 1, let page = controller as? Page,
        let index = ids.firstIndex(of: page.rootView.id) else { return nil }
      return parent.page(ids[(index + step + ids.count) % ids.count])
    }

    func pageViewController(_ pager: UIPageViewController, didFinishAnimating finished: Bool,
      previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
      guard completed, let next = pager.viewControllers?.first as? Page else { return }
      for case let previous as Page in previousViewControllers { previous.rootView.isCurrent = false }
      next.rootView.isCurrent = true
      parent.select(next.rootView.id)
    }
  }
}

private struct ClipPage: View {
  let id: UUID
  var isCurrent: Bool
  @ObservedObject var store: TravelStore
  @ObservedObject var playback: Playback
  @Binding var showingComments: Bool
  private var active: Bool { isCurrent && playback.clipID == id }

  var body: some View {
    if let work = store.works.first(where: { $0.id == id }) {
      ZStack {
        Color.black.ignoresSafeArea()
        if active {
          GeometryReader { bounds in
            MovieSurface(player: playback.player)
              .frame(height: showingComments ? bounds.size.height * 0.43 : bounds.size.height)
          }.accessibilityHidden(true)
        } else {
          ClipPoster(work: work, store: store).accessibilityHidden(true)
        }
        Rectangle().fill(.clear).contentShape(Rectangle()).onTapGesture { playback.toggle() }
        if !showingComments && active && playback.waiting {
          ProgressView().tint(.white).allowsHitTesting(false)
        } else if !showingComments && active && !playback.playing {
          IconButton(art: "play", label: "Play", size: 54) { playback.toggle() }
        }
        if !showingComments { controls(for: work) }
      }.environmentObject(store).allowsHitTesting(isCurrent)
    }
  }

  private func controls(for work: Work) -> some View {
    let duration = max(0.1, active ? playback.duration : work.duration)
    return VStack {
      Spacer()
      HStack(alignment: .bottom) {
        VStack(alignment: .leading, spacing: 7) {
          if let author = work.author {
            Button(store.authorName(author)) { store.go(author.profile) }.bold()
          } else {
            Text(store.byline(work)).bold()
          }
          Text(work.title).font(.headline)
          if let credit = work.mediaCredit { Text(credit).font(.caption) }
          if let label = store.counts[work.id]?.editorialLikeLabel { Text(label).font(.caption) }
          if !work.place.isEmpty {
            Button {
              store.go(.place(work.place))
            } label: {
              Label(work.place, systemImage: "mappin.and.ellipse")
            }.font(.caption)
          }
        }.shadow(radius: 3)
        Spacer()
        VStack(spacing: 8) {
          if let author = work.author {
            WorkAuthorLink(author: author, size: 44)
          }
          if work.status == "published" { WorkActions(work: work) { showingComments = true } }
        }
      }
      HStack {
        Button {
          playback.toggle()
        } label: {
          Image(systemName: active && playback.playing ? "pause.fill" : "play.fill")
        }.accessibilityLabel("Play or pause")
        Slider(
          value: Binding(
            get: { active ? min(playback.position, duration) : 0 },
            set: { playback.seek($0) }), in: 0...duration
        ).tint(.white).accessibilityLabel("Video progress")
        Text("\(Int(active ? playback.position : 0))s").font(.caption.monospacedDigit())
        Button {
          playback.mute()
        } label: {
          Image(systemName: playback.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
        }.accessibilityLabel("Toggle sound")
      }.padding(.vertical, 6)
    }.foregroundStyle(.white).padding().background(alignment: .bottom) {
      LinearGradient(
        colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom
      ).frame(height: 200).allowsHitTesting(false)
    }
  }
}

private struct WorkActionLabel<Glyph: View>: View {
  var count: Int? = nil
  @ViewBuilder let glyph: Glyph

  var body: some View {
    VStack(spacing: 2) {
      glyph
        .frame(width: 36, height: 36)
        .background(.black.opacity(0.55), in: Circle())
      if let count {
        Text(count, format: .number.notation(.compactName))
          .font(.caption2.weight(.semibold).monospacedDigit())
      }
    }
    .frame(minWidth: 44, minHeight: 44, alignment: .top)
    .contentShape(Rectangle())
  }
}

struct WorkOptionsMenu: View {
  let work: Work
  @EnvironmentObject private var store: TravelStore

  var body: some View {
    Menu {
      Button("Share in a message") { store.requireAccount { store.go(.sharePost(work.id)) } }
      if work.owner != store.me {
        Button("Report") { store.report(work.id, kind: "post") }
        if let owner = work.owner {
          Button("Block traveler", role: .destructive) { store.block(owner) }
        }
      }
    } label: {
      WorkActionLabel { Icon("more", 36) }
    }
    .buttonStyle(.plain)
    .accessibilityLabel("More options")
  }
}

private struct WorkActions: View {
  let work: Work
  let openComments: () -> Void
  @EnvironmentObject private var store: TravelStore

  var body: some View {
    let vertical = work.isClip
    let layout = vertical ? AnyLayout(VStackLayout(spacing: 5)) : AnyLayout(HStackLayout(alignment: .top, spacing: 0))
    let liked = store.reacting(work.id, "like")
    let saved = store.reacting(work.id, "save")
    let counts = store.counts[work.id]
    let likes = counts?.likes ?? 0
    let comments = counts?.discussions ?? 0
    return layout {
      Group {
        Button { store.react(work.id, "like") } label: {
          WorkActionLabel(count: likes) { Icon(liked ? "liked" : "heart", 36) }
        }
        .accessibilityLabel(liked ? "Liked" : "Like")
        .accessibilityValue(["\(likes)", counts?.editorialLikeLabel].compactMap { $0 }.joined(separator: ", "))

        Button(action: openComments) {
          WorkActionLabel(count: comments) { Icon("comment", 36) }
        }
        .accessibilityLabel("Comments").accessibilityValue("\(comments)")

        Button { store.react(work.id, "save") } label: {
          WorkActionLabel {
            ZStack {
              Circle().fill(.white.opacity(0.30))
              Image(systemName: "bookmark.fill").font(.system(size: 18, weight: .bold))
                .foregroundStyle(saved ? Color(red: 1, green: 0.255, blue: 0.03) : .white)
            }
          }
        }
        .accessibilityLabel(vertical ? (saved ? "Remove saved clip" : "Save clip") : (saved ? "Saved" : "Save"))
        if let link = URL(string: "tati://work/" + work.id.key) {
          ShareLink(item: link) {
            WorkActionLabel {
              ZStack {
                Circle().fill(.white.opacity(0.30))
                Image("send").renderingMode(.template).resizable().scaledToFit()
                  .frame(width: 19, height: 19).foregroundStyle(.white)
              }
            }
          }.accessibilityLabel(vertical ? "Share clip" : "Share journal")
        }
        WorkOptionsMenu(work: work)
      }
      .frame(maxWidth: vertical ? nil : .infinity)
    }
    .buttonStyle(.plain).foregroundStyle(vertical ? Color.white : Color.primary)
  }
}

private struct ClipPoster: View {
  let work: Work
  let store: TravelStore
  @State private var url: URL?

  var body: some View {
    Group {
      if let asset = work.asset {
        Image(decorative: asset).resizable().scaledToFit()
      } else if let url {
        AsyncImage(url: url) { image in image.resizable().scaledToFit() } placeholder: { Color.black }
      } else {
        Color.black
      }
    }
    .task(id: work.poster) {
      if work.asset == nil, let file = work.poster { url = try? await store.media(file) }
    }
  }
}

struct JournalScreen: View {
  private static let editorialNotes: [String: String] = {
    guard let url = Bundle.main.url(forResource: "EditorialNotes", withExtension: "json"),
      let data = try? Data(contentsOf: url)
    else { return [:] }
    return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
  }()
  let workID: UUID
  @EnvironmentObject var store: TravelStore
  @State private var showingComments = false
  var body: some View {
    ScrollView {
      if let post = store.works.first(where: { $0.id == workID }) {
        VStack(alignment: .leading, spacing: 12) {
          Text(post.title).font(.title.bold())
          if let author = post.author {
            WorkAuthorLink(author: author, size: 36, showsName: true)
          } else {
            Text(store.byline(post)).font(.subheadline)
          }
          if let asset = post.asset {
            MediaPicture(asset: asset).frame(height: 320).clipShape(RoundedRectangle(cornerRadius: 17))
              .allowsHitTesting(false)
          }
          ForEach(post.files, id: \.self) { path in
            MediaPicture(file: path).frame(height: 320).clipShape(
              RoundedRectangle(cornerRadius: 17)).allowsHitTesting(false)
          }
          if let asset = post.asset, let note = Self.editorialNotes[asset] { Text(note) }
          if let credit = post.mediaCredit { Text(credit).font(.caption) }
          Button(post.place) { store.go(.place(post.place)) }
          if post.status == "published" {
            WorkActions(work: post) { showingComments = true }
            if let label = store.counts[post.id]?.editorialLikeLabel {
              Text(label).font(.caption).foregroundStyle(.secondary)
            }
          }
        }.padding()
      } else {
        MissingContent(message: "This journal is no longer available.")
      }
    }.navigationTitle("Photo Journal")
      .refreshable {
        do { try await store.refreshCounts(for: workID) } catch { Notices.error(error) }
      }
      .modifier(WorkDiscussion(work: workID, isPresented: $showingComments))
  }
}

private struct WorkDiscussion: ViewModifier {
  let work: UUID
  @Binding var isPresented: Bool
  @EnvironmentObject private var store: TravelStore
  @Environment(\.scenePhase) private var scenePhase
  @State private var pendingProfile: UUID?

  func body(content: Content) -> some View {
    content
      .task(id: scenePhase == .active ? work : nil) {
        guard scenePhase == .active else { return }
        while !Task.isCancelled {
          try? await store.refreshCounts(for: work)
          do { try await Task.sleep(for: .seconds(30)) } catch { return }
        }
      }
      .allowsHitTesting(!isPresented)
      .accessibilityHidden(isPresented)
      .overlay {
        if isPresented {
          Color.black.opacity(0.10).ignoresSafeArea().contentShape(Rectangle())
            .onTapGesture { isPresented = false }.accessibilityHidden(true)
        }
      }
      .navigationBarBackButtonHidden(isPresented)
      .sheet(isPresented: $isPresented, onDismiss: {
        if let pendingProfile {
          self.pendingProfile = nil
          store.go(.traveler(pendingProfile))
        }
      }) {
        DiscussionSheet(work: work) { id in
          pendingProfile = id
          isPresented = false
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .presentationBackground(Color(uiColor: .systemBackground))
        .presentationCornerRadius(24)
      }
  }
}

private struct DiscussionSheet: View {
  let work: UUID
  let openProfile: (UUID) -> Void
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var scenePhase
  @EnvironmentObject var store: TravelStore
  @State private var rows: [Comment] = []
  @State private var loaded = false
  @State private var loading = true
  @State private var draft = ""
  @State private var sending = false
  @State private var operation = UUID()
  @State private var reply: Comment?
  @State private var loadVersion = 0
  @FocusState private var composing: Bool
  private struct RefreshContext: Equatable {
    let work: UUID
    let viewer: UUID?
    let count: Int?
  }

  private func load() async throws {
    loadVersion += 1
    let version = loadVersion
    loading = true
    defer { if version == loadVersion { loading = false } }
    let result: [Comment] = try await store.api.pages("comments", order: "created_at,id",
      filters: ["post": "eq." + work.key])
    guard version == loadVersion, !Task.isCancelled else { return }
    rows = result
    loaded = true
    if let reply, !rows.contains(where: { $0.id == reply.id }) { self.reply = nil }
  }

  private var orderedRows: [Comment] {
    let ids = Set(rows.map(\.id))
    let children = Dictionary(grouping: rows, by: \.parent_id)
    var result: [Comment] = []
    var stack = Array(rows.filter { $0.parent_id.map(ids.contains) != true }.reversed())
    while let row = stack.popLast() {
      result.append(row)
      stack.append(contentsOf: (children[row.id] ?? []).reversed())
    }
    return result
  }

  private func send() {
    guard let owner = store.me, !draft.clean.isEmpty, !sending else { return }
    var values: [String: Any] = ["id": operation.key, "owner": owner.key, "post": work.key, "body": draft.clean]
    if let reply { values["parent_id"] = reply.id.key }
    sending = true
    Task {
      defer { sending = false }
      do {
        try await store.api.insert("comments", values, ignoreDuplicate: true)
        operation = UUID()
        draft = ""
        reply = nil
        try await load()
        try await store.refresh()
      } catch { Notices.error(error) }
    }
  }

  private func rowView(_ row: Comment) -> some View {
    HStack(alignment: .top) {
      Button { openProfile(row.owner) } label: {
        Avatar(person: store.travelers.first { $0.id == row.owner }, size: 38)
      }.accessibilityLabel("View profile of " + store.name(row.owner))
      VStack(alignment: .leading, spacing: 3) {
        Text(store.name(row.owner)).font(.subheadline.bold())
        if store.travelers.first(where: { $0.id == row.owner })?.editorial_asset != nil {
          Text("Tati Editorial").font(.caption).foregroundStyle(.secondary)
        }
        if let parent = row.parent_id {
          if let original = rows.first(where: { $0.id == parent }) {
            Text("Reply to " + store.name(original.owner) + ": " + String(original.body.prefix(55)))
              .font(.caption).foregroundStyle(.secondary)
          } else { Text("Reply to an unavailable comment").font(.caption) }
        } else if row.isReply { Text("Reply to a removed comment").font(.caption) }
        Text(row.body)
      }
      Spacer(minLength: 0)
      Button {
        reply = row
        composing = true
      } label: {
        Image(systemName: "arrowshape.turn.up.left").frame(width: 44, height: 44)
      }.accessibilityLabel("Reply")
      Menu {
        if row.owner == store.me {
          Button("Delete", role: .destructive) {
            store.perform("removeComment") {
              try await store.api.remove("comments", ["id": "eq." + row.id.key])
              try await load()
              try await store.refresh()
            }
          }
        } else {
          Button("Report") { store.report(row.id, kind: "comment") {
            rows.removeAll { $0.id == row.id }
            try await load()
          } }
          Button("Block traveler", role: .destructive) { store.block(row.owner) }
        }
      } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
        .accessibilityLabel("Comment options")
    }.padding(.leading, row.isReply ? 22 : 0)
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 6) {
        Text("Comments").font(.headline)
        Text(loaded ? rows.count : store.counts[work]?.discussions ?? 0, format: .number)
          .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
        Spacer()
        Button { dismiss() } label: {
          Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 44, height: 44)
        }.accessibilityLabel("Close comments")
      }
      .padding(.leading, 16).padding(.trailing, 4).padding(.top, 12)
      Divider()
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 16) {
          if !loaded && loading {
            ProgressView().frame(maxWidth: .infinity)
          } else if !loaded {
            Button("Reload comments") {
              Task { do { try await load() } catch { Notices.error(error) } }
            }.frame(maxWidth: .infinity)
          } else if rows.isEmpty {
            EmptyPanel(text: "Start the conversation")
          }
          ForEach(orderedRows) { row in rowView(row) }
        }.padding()
      }.scrollDismissesKeyboard(.interactively)
        .refreshable { do { try await load() } catch { Notices.error(error) } }
      Divider()
      VStack(alignment: .leading) {
        if let reply {
          HStack {
            Text("Replying to " + store.name(reply.owner) + ": " + String(reply.body.prefix(55))).font(.caption)
            Spacer()
            Button { self.reply = nil } label: {
              Image(systemName: "xmark")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.red)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }.accessibilityLabel("Cancel reply")
          }
        }
        HStack {
          TextField(reply == nil ? "Add a comment" : "Write a reply", text: $draft, axis: .vertical)
            .lineLimit(1...4).focused($composing).travelField()
          Button("Send") { store.requireAccount { send() } }.disabled(draft.clean.isEmpty)
        }
      }.disabled(sending).padding(.horizontal, 16).padding(.vertical, 8)
    }
    .task(id: scenePhase == .active
      ? RefreshContext(work: work, viewer: store.me, count: store.counts[work]?.discussions) : nil) {
      guard scenePhase == .active, store.me != nil else { return }
      do { try await load() } catch { Notices.error(error) }
    }
  }
}
