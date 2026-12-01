import AVKit
import CryptoKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct Draft: Codable, Identifiable {
  var id = UUID()
  var kind = "clip", title = "", place = ""
  var challenge = false
  var challengeID: UUID?
  var files: [String] = []
  var poster: String?
  var duration = 0.0
  static func directory(_ owner: UUID) throws -> URL {
    let root = try FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    let dir = root.appendingPathComponent("TatiDrafts/" + owner.key, isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }
  func folder(_ owner: UUID) throws -> URL {
    let dir = try Self.directory(owner).appendingPathComponent(id.key, isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }
  func save(_ owner: UUID) throws {
    try JSONEncoder().encode(self).write(
      to: try folder(owner).appendingPathComponent("draft.json"),
      options: [.atomic, .completeFileProtection])
  }
  static func all(_ owner: UUID) throws -> [Draft] {
    let urls = try FileManager.default.contentsOfDirectory(
      at: directory(owner), includingPropertiesForKeys: nil)
    return try urls.compactMap { dir in
      let url = dir.appendingPathComponent("draft.json")
      guard FileManager.default.fileExists(atPath: url.path) else { return nil }
      return try JSONDecoder().decode(Draft.self, from: Data(contentsOf: url))
    }
  }
}
struct ImportedMovie: Transferable {
  let url: URL
  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(importedContentType: .movie) { item in
      let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().key)
        .appendingPathExtension(item.file.pathExtension)
      try FileManager.default.copyItem(at: item.file, to: url)
      return ImportedMovie(url: url)
    }
  }
}
private struct Capture: UIViewControllerRepresentable {
  var video: Bool
  var result: (URL?, UIImage?) -> Void
  @Environment(\.dismiss) var dismiss
  func makeCoordinator() -> Coordinator { Coordinator(self) }
  func makeUIViewController(context: Context) -> UIImagePickerController {
    let picker = UIImagePickerController()
    picker.sourceType = .camera
    picker.mediaTypes = [video ? UTType.movie.identifier : UTType.image.identifier]
    picker.videoMaximumDuration = 60
    picker.delegate = context.coordinator
    return picker
  }
  func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
  final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate
  {
    let parent: Capture
    init(_ parent: Capture) { self.parent = parent }
    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    func imagePickerController(
      _ picker: UIImagePickerController,
      didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
    ) {
      parent.result(info[.mediaURL] as? URL, info[.originalImage] as? UIImage)
      parent.dismiss()
    }
  }
}
struct Composer: View {
  @EnvironmentObject var store: TravelStore
  @Environment(\.dismiss) private var dismiss
  @State private var draft: Draft
  @State private var picks: [PhotosPickerItem] = []
  @State private var capturing = false
  @State private var preview = false
  @State private var busy = false
  @State private var start = 0.0
  @State private var length = 0.0
  @State private var coverTime = 0.0
  @State private var original: URL?
  init(challenge: Bool, existing: Draft? = nil) {
    _draft = State(initialValue: existing ?? Draft(challenge: challenge))
  }
  private var owner: UUID? { store.me }
  private var photoURL: URL? {
    guard let owner, let name = draft.poster ?? draft.files.first else { return nil }
    return try? draft.folder(owner).appendingPathComponent(name)
  }
  var body: some View {
    ScrollView {
      VStack(spacing: 15) {
        Picker(
          "Post type",
          selection: Binding(
            get: { draft.kind },
            set: { kind in
              guard kind != draft.kind else { return }
              if draft.files.isEmpty {
                draft.kind = kind
                original = nil
              } else {
                Notices.show(
                  "Change post type?", "This removes the selected media from this draft.",
                  choices: [
                    .init(title: "Cancel", style: .cancel),
                    .init(title: "Change") {
                      draft.kind = kind
                      draft.files = []
                      draft.poster = nil
                      draft.duration = 0
                      original = nil
                      persist()
                    },
                  ])
              }
            })
        ) {
          Text("Travel Clip").tag("clip")
          Text("Photo Journal").tag("journal")
        }.pickerStyle(.segmented)
        ZStack(alignment: .topTrailing) {
          if let url = photoURL, let photo = UIImage(contentsOfFile: url.path) {
            Button {
              preview = true
            } label: {
              ZStack {
                Image(uiImage: photo).resizable().scaledToFill()
                Label("Preview", systemImage: "eye").font(.caption.bold()).padding(8).background(
                  .white, in: Capsule())
              }.frame(height: 245).frame(maxWidth: .infinity).clipped()
            }
            IconButton(art: "close", label: "Remove media") {
              draft.files = []
              draft.poster = nil
              draft.duration = 0
              original = nil
              persist()
            }
          } else {
            VStack {
              Icon("attach", 44)
              Text(draft.kind == "clip" ? "Add a travel video" : "Add travel photos")
            }.frame(maxWidth: .infinity, minHeight: 205).background(.white.opacity(0.9))
          }
        }.clipShape(RoundedRectangle(cornerRadius: 20))
        HStack {
          PhotosPicker(
            selection: $picks, maxSelectionCount: draft.kind == "clip" ? 1 : 8,
            selectionBehavior: .ordered, matching: draft.kind == "clip" ? .videos : .images
          ) { Label("Choose Media", systemImage: "photo.on.rectangle") }
          Spacer()
          Button {
            camera()
          } label: {
            Label("Camera", systemImage: "camera")
          }
        }.padding(.horizontal)
        if original != nil && length > 60 {
          HStack {
            Text("Start")
            Slider(value: $start, in: 0...max(0.1, length - 60))
            Text("\(Int(start))s")
          }
          Button("Use this 60-second clip") {
            if let original { importAction { try await prepareMovie(original, offset: start) } }
          }
        }
        if draft.kind == "clip", !draft.files.isEmpty {
          HStack {
            Text("Cover frame")
            Slider(value: $coverTime, in: 0...max(0.1, draft.duration - 0.05))
            Button("Set") { importAction { try await chooseCover() } }
          }
        }
        if draft.kind == "journal", draft.files.count > 1 {
          ScrollView(.horizontal) {
            HStack {
              ForEach(draft.files, id: \.self) { f in
                if let owner, let url = try? draft.folder(owner).appendingPathComponent(f),
                  let photo = UIImage(contentsOfFile: url.path)
                {
                  Menu {
                    Button("Move to front") {
                      draft.files.removeAll { $0 == f }
                      draft.files.insert(f, at: 0)
                      persist()
                    }
                    Button("Remove", role: .destructive) {
                      draft.files.removeAll { $0 == f }
                      persist()
                    }
                  } label: {
                    Image(uiImage: photo).resizable().scaledToFill().frame(width: 62, height: 72)
                      .clipped().cornerRadius(8)
                  }
                }
              }
            }
          }
        }
        TextField("Write a caption", text: $draft.title, axis: .vertical).lineLimit(2...4)
          .travelField()
        TextField("City or place", text: $draft.place).travelField()
        Toggle("Weekly Challenge", isOn: $draft.challenge).travelField().disabled(
          store.challenge?.open != true && !draft.challenge)
        MainButton(title: "Submit for Review", busy: busy) { submit() }
        Button("Save Draft") {
          guard let owner else { return }
          do {
            try draft.save(owner)
            dismiss()
          } catch { Notices.error(error) }
        }
      }.padding().disabled(busy)
    }.navigationTitle("Create").interactiveDismissDisabled(busy)
      .onChange(of: picks) { _, items in
        guard !items.isEmpty else { return }
        importAction { try await importItems(items) }
      }
      .onDisappear { if !busy && (!draft.title.isEmpty || !draft.files.isEmpty) { persist() } }
      .sheet(isPresented: $capturing) {
        Capture(video: draft.kind == "clip") { url, image in
          importAction {
            if let url {
              try await prepareMovie(url, offset: 0)
            } else if let image {
              try addPhoto(image)
            }
          }
        }
      }
      .sheet(isPresented: $preview) {
        NavigationStack {
          Group {
            if let owner, draft.kind == "clip", let f = draft.files.first,
              let url = try? draft.folder(owner).appendingPathComponent(f)
            {
              PreviewMovie(url: url)
            } else if let url = photoURL, let im = UIImage(contentsOfFile: url.path) {
              Image(uiImage: im).resizable().scaledToFit()
            }
          }.toolbar { Button("Done") { preview = false } }
        }
      }
  }
  private func chooseCover() async throws {
    guard let owner, let file = draft.files.first else { return }
    let dir = try draft.folder(owner)
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: dir.appendingPathComponent(file)))
    generator.appliesPreferredTrackTransform = true
    let frame = try await generator.image(at: CMTime(seconds: coverTime, preferredTimescale: 600))
      .image
    guard let data = UIImage(cgImage: frame).jpegData(compressionQuality: 0.86) else {
      throw Issue.message("Choose another frame.")
    }
    let name = UUID().key + ".jpg"
    try data.write(to: dir.appendingPathComponent(name), options: .atomic)
    draft.poster = name
  }
  private func camera() {
    guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
      Notices.show("Camera unavailable", "Choose media from your library.")
      return
    }
    let status = AVCaptureDevice.authorizationStatus(for: .video)
    if status == .denied || status == .restricted {
      Notices.show(
        "Camera access is off", "Allow camera access in Settings or choose existing media.",
        choices: [
          .init(title: "Cancel", style: .cancel),
          .init(title: "Settings") {
            if let url = URL(string: UIApplication.openSettingsURLString) {
              UIApplication.shared.open(url)
            }
          },
        ])
      return
    }
    capturing = true
  }
  private func persist() {
    guard let owner else { return }
    do { try draft.save(owner) } catch { Notices.error(error) }
  }
  private func importAction(_ action: @escaping @MainActor () async throws -> Void) {
    guard !busy else { return }
    busy = true
    Task {
      defer {
        busy = false
        picks = []
      }
      do {
        try await action()
        persist()
      } catch { Notices.error(error) }
    }
  }
  private func importItems(_ items: [PhotosPickerItem]) async throws {
    if draft.kind == "clip" {
      guard let first = items.first,
        let imported = try await first.loadTransferable(type: ImportedMovie.self)
      else { throw Issue.message("Choose a readable video.") }
      try await prepareMovie(imported.url, offset: 0)
    } else {
      guard items.count + draft.files.count <= 8 else {
        throw Issue.message("Choose up to eight photos per journal.")
      }
      for item in items {
        guard let data = try await item.loadTransferable(type: Data.self),
          let image = UIImage(data: data)
        else { throw Issue.message("Choose a readable photo.") }
        try addPhoto(image)
      }
    }
  }
  private func addPhoto(_ image: UIImage) throws {
    guard let owner, draft.files.count < 8, let bytes = image.jpegData(compressionQuality: 0.82),
      bytes.count <= 52_428_800
    else { throw Issue.message("Choose a smaller photo or remove one from the journal.") }
    let name = UUID().key + ".jpg"
    try bytes.write(to: try draft.folder(owner).appendingPathComponent(name), options: .atomic)
    draft.files.append(name)
  }
  private func prepareMovie(_ source: URL, offset: Double) async throws {
    guard let owner else { return }
    let asset = AVURLAsset(url: source)
    let seconds = try await asset.load(.duration).seconds
    guard seconds.isFinite, seconds > 0 else {
      throw Issue.message("This video has no playable duration.")
    }
    let exported = min(60, seconds - offset)
    let file = UUID().key + ".mp4"
    let poster = UUID().key + ".jpg"
    let folder = try draft.folder(owner)
    guard
      let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetMediumQuality)
    else { throw Issue.message("This video could not be prepared.") }
    session.outputURL = folder.appendingPathComponent(file)
    session.outputFileType = .mp4
    session.timeRange = CMTimeRange(
      start: CMTime(seconds: offset, preferredTimescale: 600),
      duration: CMTime(seconds: exported, preferredTimescale: 600))
    await session.export()
    guard session.status == .completed else {
      throw Issue.message("This video could not be exported.")
    }
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    let frame = try await generator.image(
      at: CMTime(seconds: offset + min(0.25, exported / 2), preferredTimescale: 600)
    ).image
    guard let bytes = UIImage(cgImage: frame).jpegData(compressionQuality: 0.82) else {
      throw Issue.message("Could not prepare the cover.")
    }
    try bytes.write(to: folder.appendingPathComponent(poster), options: .atomic)
    original = source
    length = seconds
    draft.files = [file]
    draft.poster = poster
    draft.duration = exported
  }
  private func submit() {
    guard let owner, !busy else { return }
    guard !draft.files.isEmpty, !draft.title.clean.isEmpty, draft.title.clean.count <= 160,
      draft.place.clean.count <= 100
    else {
      Notices.show(
        "Check your post",
        "Add media and a caption of up to 160 characters. Keep the place under 100 characters.")
      return
    }
    busy = true
    Task {
      defer { busy = false }
      do {
        if draft.challenge {
          guard let challenge = store.challenge, challenge.open,
            draft.challengeID == nil || draft.challengeID == challenge.id
          else {
            throw Issue.message(
              "This challenge has closed. Turn off the challenge to publish independently.")
          }
          draft.challengeID = challenge.id
        } else {
          draft.challengeID = nil
        }
        try draft.save(owner)
        let folder = try draft.folder(owner)
        var paths: [String: String] = [:]
        for f in draft.files + [draft.poster].compactMap({ $0 }) {
          let data = try Data(contentsOf: folder.appendingPathComponent(f), options: .mappedIfSafe)
          guard data.count <= 52_428_800 else {
            throw Issue.message("Choose a file smaller than 50 MB.")
          }
          let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
          let ext = (f as NSString).pathExtension
          let key = owner.key + "/" + digest + "." + ext
          do {
            try await store.api.upload(
              data, key: key, mime: ext == "mp4" ? "video/mp4" : "image/jpeg")
          } catch { _ = try await store.api.signedURL(key) }
          paths[f] = key
        }
        var values: [String: Any] = [
          "id": draft.id.key, "owner": owner.key, "kind": draft.kind, "title": draft.title.clean,
          "place": draft.place.clean, "challenge": draft.challenge, "duration": draft.duration,
          "files": draft.files.compactMap { paths[$0] },
        ]
        if let challengeID = draft.challengeID { values["challenge_id"] = challengeID.key }
        if let poster = draft.poster { values["poster"] = paths[poster] }
        try await store.api.insert("posts", values, ignoreDuplicate: true)
        try FileManager.default.removeItem(at: folder)
        draft = Draft()
        Notices.show(
          "Submitted for review", "You can check your post in Profile.",
          choices: [.init(title: "OK") { dismiss() }])
        try await store.refresh()
      } catch { Notices.error(error) }
    }
  }
}
private struct PreviewMovie: View {
  let url: URL
  @State private var player: AVPlayer?
  var body: some View {
    VideoPlayer(player: player).onAppear {
      player = AVPlayer(url: url)
      player?.play()
    }.onDisappear {
      player?.pause()
      player = nil
    }
  }
}
struct DraftList: View {
  @EnvironmentObject var store: TravelStore
  @State private var drafts: [Draft] = []
  @State private var chosen: Draft?
  func reload() {
    guard let me = store.me else { return }
    do { drafts = try Draft.all(me) } catch { Notices.error(error) }
  }
  var body: some View {
    ScrollView {
      VStack {
        if drafts.isEmpty { EmptyPanel(text: "No drafts yet") }
        ForEach(drafts) { draft in
          HStack {
            Button(draft.title.isEmpty ? "Untitled post" : draft.title) { chosen = draft }
            Spacer()
            Button("Delete", role: .destructive) {
              Notices.show(
                "Delete draft?",
                choices: [
                  .init(title: "Cancel", style: .cancel),
                  .init(title: "Delete", style: .destructive) {
                    guard let me = store.me else { return }
                    do {
                      try FileManager.default.removeItem(at: try draft.folder(me))
                      reload()
                    } catch { Notices.error(error) }
                  },
                ])
            }
          }.travelField()
        }
      }.padding()
    }.navigationTitle("Drafts").onAppear { reload() }.sheet(item: $chosen, onDismiss: reload) {
      draft in
      NavigationStack {
        Composer(challenge: draft.challenge, existing: draft).background { Paper() }.toolbar {
          Button("Done") { chosen = nil }
        }
      }
    }
  }
}
