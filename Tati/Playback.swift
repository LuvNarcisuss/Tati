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
  @Published var playing = false
  @Published var muted = false
  @Published var waiting = false
  @Published var position: Double = 0
  @Published var duration: Double = 0
  private var observer: Any?
  private var status: NSKeyValueObservation?, timeControl: NSKeyValueObservation?
  private var finish: AnyCancellable?
  private var failed: AnyCancellable?
  func load(_ url: URL, seconds: Double) {
    stop()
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
      .receive(on: RunLoop.main).sink { [weak self] _ in self?.playing = false }
    failed = NotificationCenter.default.publisher(
      for: .AVPlayerItemFailedToPlayToEndTime, object: item
    ).receive(on: RunLoop.main).sink { [weak self] _ in
      self?.player.pause()
      Notices.show("Playback interrupted", "Tap play to try again.")
    }
    observer = player.addPeriodicTimeObserver(
      forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
    ) { [weak self] time in
      Task { @MainActor in
        guard let self else { return }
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
  private var items: [Work] {
    store.works.filter { $0.isClip && ($0.status == "published" || $0.id == first) }
  }
  private var work: Work? { items.first { $0.id == (selected ?? first) } }
  var body: some View {
    ZStack {
      Color.black.ignoresSafeArea()
      if let work {
        MovieSurface(player: playback.player).ignoresSafeArea(edges: .bottom).accessibilityHidden(
          true)
        Rectangle().fill(.clear).contentShape(Rectangle()).onTapGesture { playback.toggle() }
          .gesture(
            DragGesture(minimumDistance: 45).onEnded { change in
              guard abs(change.translation.height) > abs(change.translation.width),
                let index = items.firstIndex(where: { $0.id == work.id })
              else { return }
              let next = index + (change.translation.height < 0 ? 1 : -1)
              if items.indices.contains(next) { selected = items[next].id }
            })
        if playback.waiting {
          ProgressView().tint(.white).allowsHitTesting(false)
        } else if !playback.playing {
          IconButton(art: "play", label: "Play", size: 54) { playback.toggle() }
        }
        VStack {
          Spacer()
          HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 7) {
              if let author = work.owner {
                Button(store.name(author)) { store.go(.traveler(author)) }.bold()
              } else {
                Text(store.byline(work)).bold()
              }
              Text(work.title).font(.headline)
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
              IconButton(art: store.reacting(work.id, "like") ? "liked" : "heart", label: "Like") {
                store.react(work.id, "like")
              }
              Text("\(store.counts[work.id]?.likes ?? 0)").font(.caption2)
              IconButton(art: "comment", label: "Comments") { store.go(.discussion(work.id)) }
              Button {
                store.react(work.id, "save")
              } label: {
                Image(systemName: store.reacting(work.id, "save") ? "bookmark.fill" : "bookmark")
                  .frame(width: 44, height: 44)
              }.accessibilityLabel("Save clip")
              if work.owner != nil && work.owner != store.me {
                IconButton(art: "gift", label: "Send a gift") {
                  store.requireAccount { store.go(.gifts(work.id)) }
                }
              }
              if let link = URL(string: "tati://work/" + work.id.key) {
                ShareLink(item: link) {
                  Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
                }.accessibilityLabel("Share clip")
              }
              Menu {
                Button("Share in a message") {
                  store.requireAccount { store.go(.sharePost(work.id)) }
                }
                Button("Report") { store.report(work.id, kind: "post") }
                if let owner = work.owner, owner != store.me {
                  Button("Block traveler", role: .destructive) { store.block(owner) }
                }
              } label: {
                Icon("more", 36)
              }.accessibilityLabel("More options")
            }
          }
          HStack {
            Button {
              playback.toggle()
            } label: {
              Image(systemName: playback.playing ? "pause.fill" : "play.fill")
            }.accessibilityLabel("Play or pause")
            Slider(
              value: Binding(
                get: { min(playback.position, max(0.1, playback.duration)) },
                set: { playback.seek($0) }), in: 0...max(0.1, playback.duration)
            ).tint(.white).accessibilityLabel("Video progress")
            Text("\(Int(playback.position))s").font(.caption.monospacedDigit())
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
      } else {
        MissingContent(message: "This clip is no longer available.").foregroundStyle(.white)
      }
    }.toolbarColorScheme(.dark, for: .navigationBar)
      .onAppear { isVisible = true }.onDisappear {
        if let work { previous[work.id] = playback.position }
        isVisible = false
        playback.stop()
      }
      .onChange(of: phase) { _, p in if p != .active { playback.player.pause() } }
      .onChange(of: store.showAuth) { _, open in if open { playback.player.pause() } }
      .task(id: "\(work?.id.key ?? "")-\(isVisible)") {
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
          playback.load(url, seconds: work.duration)
          if let pos = previous[work.id] { playback.seek(pos) }
        } catch { Notices.error(error) }
      }
  }
}
struct JournalScreen: View {
  let workID: UUID
  @EnvironmentObject var store: TravelStore
  var body: some View {
    ScrollView {
      if let post = store.works.first(where: { $0.id == workID }) {
        VStack(alignment: .leading, spacing: 12) {
          Text(post.title).font(.title.bold())
          Text(store.byline(post)).font(.subheadline)
          ForEach(post.files, id: \.self) { path in
            MediaPicture(file: path).frame(height: 320).clipShape(
              RoundedRectangle(cornerRadius: 17))
          }
          Button(post.place) { store.go(.place(post.place)) }
          HStack {
            Button(store.reacting(post.id, "like") ? "Liked" : "Like") {
              store.react(post.id, "like")
            }
            Spacer()
            Button("Save") { store.react(post.id, "save") }
            Spacer()
            Button("Comments") { store.go(.discussion(post.id)) }
            Spacer()
            Button("Report") { store.report(post.id, kind: "post") }
          }
        }.padding()
      } else {
        MissingContent(message: "This journal is no longer available.")
      }
    }.navigationTitle("Photo Journal")
  }
}
struct DiscussionScreen: View {
  let work: UUID
  @EnvironmentObject var store: TravelStore
  @State private var rows: [Comment] = []
  @State private var draft = ""
  @State private var sending = false
  @State private var operation = UUID()
  func load() async throws {
    rows = try await store.api.list(
      "comments", query: ["post": "eq." + work.key, "order": "created_at.asc"])
  }
  var body: some View {
    VStack {
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 16) {
          if rows.isEmpty { EmptyPanel(text: "Start the conversation") }
          ForEach(rows) { row in
            HStack(alignment: .top) {
              Button {
                store.go(.traveler(row.owner))
              } label: {
                Avatar(person: store.travelers.first { $0.id == row.owner }, size: 42)
              }
              VStack(alignment: .leading) {
                Text(store.name(row.owner)).font(.subheadline.bold())
                Text(row.body)
              }
              Spacer()
              Menu {
                Button("Reply") { draft = "@" + store.name(row.owner) + " " }
                Button("Report") { store.report(row.id, kind: "comment") }
                if row.owner == store.me {
                  Button("Delete", role: .destructive) {
                    store.perform("removeComment") {
                      try await store.api.remove("comments", ["id": "eq." + row.id.key])
                      try await load()
                      try await store.refresh()
                    }
                  }
                }
              } label: {
                Image(systemName: "ellipsis").frame(width: 38, height: 38)
              }
            }
          }
        }.padding()
      }.refreshable { do { try await load() } catch { Notices.error(error) } }
      HStack {
        TextField("Add a comment", text: $draft, axis: .vertical).lineLimit(1...4).travelField()
        Button("Send") {
          store.requireAccount {
            guard let owner = store.me, !draft.clean.isEmpty, !sending else { return }
            sending = true
            Task {
              defer { sending = false }
              do {
                try await store.api.insert(
                  "comments",
                  ["id": operation.key, "owner": owner.key, "post": work.key, "body": draft.clean],
                  ignoreDuplicate: true)
                operation = UUID()
                draft = ""
                try await load()
                try await store.refresh()
              } catch { Notices.error(error) }
            }
          }
        }
      }.padding()
    }.navigationTitle("Discussion").task { do { try await load() } catch { Notices.error(error) } }
  }
}
