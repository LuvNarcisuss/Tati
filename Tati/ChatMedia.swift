import AVFoundation
import PhotosUI
import SwiftUI

@MainActor final class VoiceNote: NSObject, ObservableObject {
  @Published var recording = false
  private var recorder: AVAudioRecorder?
  func start() async throws {
    let permission = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
      AVAudioSession.sharedInstance().requestRecordPermission { c.resume(returning: $0) }
    }
    try Task.checkCancellation()
    guard permission else {
      throw Issue.message("Allow microphone access in Settings to record a voice message.")
    }
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
    try session.setActive(true)
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().key + ".m4a")
    let r = try AVAudioRecorder(
      url: url,
      settings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 24000, AVNumberOfChannelsKey: 1,
        AVEncoderBitRateKey: 48000,
      ])
    guard r.record(forDuration: 60) else { throw Issue.message("The microphone is unavailable.") }
    recorder = r
    recording = true
  }
  func finish() -> URL? {
    guard let r = recorder else { return nil }
    r.stop()
    recorder = nil
    recording = false
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    return r.url
  }
  func cancel() { if let url = finish() { try? FileManager.default.removeItem(at: url) } }
}
struct PrivateAttachment: View {
  let kind: String, file: String
  @EnvironmentObject var store: TravelStore
  @State private var url: URL?
  @State private var player: AVPlayer?
  var body: some View {
    Group {
      if kind == "photo", let url {
        AsyncImage(url: url) { phase in
          switch phase {
          case .success(let image):
            image.resizable().scaledToFit().frame(maxHeight: 210).clipShape(
              RoundedRectangle(cornerRadius: 12))
          case .failure:
            Color.clear.frame(height: 28).onAppear {
              Notices.show("Photo unavailable", "Reopen the conversation to retry.")
            }
          default: ProgressView()
          }
        }
      } else if kind == "voice" {
        Button {
          if player?.timeControlStatus == .playing {
            player?.pause()
          } else if let url {
            let audio = AVPlayer(url: url)
            player = audio
            audio.play()
          }
        } label: {
          Label("Voice message", systemImage: "waveform")
        }.disabled(url == nil)
      } else {
        ProgressView()
      }
    }.task(id: file) {
      do { url = try await store.api.signedURL(file, bucket: "chat-media") } catch {
        Notices.error(error)
      }
    }.onDisappear {
      player?.pause()
      player = nil
    }
  }
}
struct ChatAttachments: View {
  let peer: UUID
  @EnvironmentObject var store: TravelStore
  @StateObject private var voice = VoiceNote()
  @State private var photo: PhotosPickerItem?
  @State private var sending = false
  @State private var requestingRecording = false
  var body: some View {
    HStack(spacing: 0) {
      PhotosPicker(selection: $photo, matching: .images) {
        Icon("addPhoto", 32).frame(width: 40, height: 44)
      }.accessibilityLabel("Send photo")
      Button {
        if voice.recording {
          guard let url = voice.finish() else { return }
          store.perform("voice") {
            defer { try? FileManager.default.removeItem(at: url) }
            try await upload(Data(contentsOf: url), kind: "voice")
          }
        } else {
          requestingRecording = true
        }
      } label: {
        if voice.recording {
          Image(systemName: "stop.circle.fill").foregroundStyle(.red).frame(width: 40, height: 44)
        } else {
          Icon("record", 32).frame(width: 40, height: 44)
        }
      }.accessibilityLabel(voice.recording ? "Finish and send" : "Record a voice message")
    }.disabled(sending || requestingRecording)
    .task(id: requestingRecording) {
      guard requestingRecording else { return }
      defer { requestingRecording = false }
      do {
        try await store.verifyMutualContact(peer)
        try Task.checkCancellation()
        try await voice.start()
      } catch {
        if !Task.isCancelled { Notices.error(error) }
      }
    }.onChange(of: photo) { _, item in
      guard let item else { return }
      store.perform("chatPhoto") {
        defer { photo = nil }
        try store.requireMutualContact(peer)
        guard let d = try await item.loadTransferable(type: Data.self), let im = UIImage(data: d),
          let jpg = im.jpegData(compressionQuality: 0.76)
        else { throw Issue.message("This photo could not be read.") }
        try await upload(jpg, kind: "photo")
      }
    }.onDisappear { voice.cancel() }
  }
  private func upload(_ data: Data, kind: String) async throws {
    guard let me = store.me else { return }
    try store.requireMutualContact(peer)
    guard !data.isEmpty, data.count <= 10_485_760 else {
      throw Issue.message("Choose an attachment under 10 MB.")
    }
    sending = true
    defer { sending = false }
    let id = UUID()
    let key = me.key + "/" + peer.key + "/" + id.key + (kind == "photo" ? ".jpg" : ".m4a")
    try await store.api.upload(
      data, key: key, mime: kind == "photo" ? "image/jpeg" : "audio/mp4", bucket: "chat-media")
    guard store.me == me else { throw CancellationError() }
    do {
      try store.requireMutualContact(peer)
      try await store.api.insert(
        "messages",
        [
          "id": id.key, "owner": me.key, "recipient": peer.key,
          "body": kind == "photo" ? "Photo" : "Voice message", "attachment": key, "media_kind": kind,
        ], ignoreDuplicate: true)
    } catch let issue as Issue where issue.errorDescription == Issue.mutualContact.errorDescription {
      _ = try? await store.api.request("storage/v1/object/chat-media/" + key, "DELETE")
      throw issue
    }
    try await store.refresh()
  }
}
