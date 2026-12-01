import AVFoundation
import SwiftUI
import WebRTC

struct TravelCall: Decodable, Identifiable {
  let id: UUID, caller: UUID, recipient: UUID
  let state: String
  let offer: String?, answer: String?
}
struct CallRoute: Identifiable {
  let id: UUID
  let peer: UUID
  let offer: String?
}
@MainActor final class VideoLink: ObservableObject {
  private static let factory: RTCPeerConnectionFactory = {
    RTCInitializeSSL()
    return RTCPeerConnectionFactory(
      encoderFactory: RTCDefaultVideoEncoderFactory(),
      decoderFactory: RTCDefaultVideoDecoderFactory())
  }()
  private var peer: RTCPeerConnection?
  private var capture: RTCCameraVideoCapturer?
  private var audio: RTCAudioTrack?
  private let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
  @Published var localVideo: RTCVideoTrack?
  @Published var remoteVideo: RTCVideoTrack?
  @Published var connected = false
  @Published var muted = false
  @Published var speaker = true
  func prepare(_ api: TravelService) async throws {
    guard await AVCaptureDevice.requestAccess(for: .video),
      await AVCaptureDevice.requestAccess(for: .audio)
    else {
      throw Issue.message("Enable camera and microphone access in Settings to place a video call.")
    }
    struct Server: Decodable {
      let urls: [String]
      let username: String
      let credential: String
    }
    let data = try await api.request("functions/v1/call-ice", "POST", json: [:])
    let servers = try JSONDecoder().decode([Server].self, from: data)
    try Task.checkCancellation()
    let cfg = RTCConfiguration()
    cfg.sdpSemantics = .unifiedPlan
    cfg.iceServers = servers.map {
      RTCIceServer(urlStrings: $0.urls, username: $0.username, credential: $0.credential)
    }
    guard let pc = Self.factory.peerConnection(with: cfg, constraints: constraints, delegate: nil)
    else { throw Issue.message("Video calling is unavailable.") }
    peer = pc
    let mic = Self.factory.audioTrack(
      with: Self.factory.audioSource(with: constraints), trackId: "audio")
    pc.add(mic, streamIds: ["travel"])
    audio = mic
    let source = Self.factory.videoSource()
    let capturer = RTCCameraVideoCapturer(delegate: source)
    let cameras = RTCCameraVideoCapturer.captureDevices()
    guard let device = cameras.first(where: { $0.position == .front }) ?? cameras.first,
      let format = RTCCameraVideoCapturer.supportedFormats(for: device).min(by: {
        abs(Int(CMVideoFormatDescriptionGetDimensions($0.formatDescription).width) - 640)
          < abs(Int(CMVideoFormatDescriptionGetDimensions($1.formatDescription).width) - 640)
      })
    else { throw Issue.message("A camera is required to place this call.") }
    let video = Self.factory.videoTrack(with: source, trackId: "video")
    pc.add(video, streamIds: ["travel"])
    capture = capturer
    localVideo = video
    let fps = min(24, Int(format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 24))
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      capturer.startCapture(with: device, format: format, fps: fps) { error in
        if let error { continuation.resume(throwing: error) } else { continuation.resume() }
      }
    }
    try AVAudioSession.sharedInstance().overrideOutputAudioPort(.speaker)
  }
  func description(answering offer: String?) async throws -> String {
    guard let peer else { throw Issue.message("The camera session ended.") }
    if let offer { try await receive(offer, type: .offer) }
    let desc: RTCSessionDescription = try await withCheckedThrowingContinuation { continuation in
      let completion: (RTCSessionDescription?, Error?) -> Void = { d, e in
        if let d {
          continuation.resume(returning: d)
        } else {
          continuation.resume(throwing: e ?? Issue.message("Could not connect this call."))
        }
      }
      if offer == nil {
        peer.offer(for: constraints, completionHandler: completion)
      } else {
        peer.answer(for: constraints, completionHandler: completion)
      }
    }
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
      peer.setLocalDescription(desc) { e in if let e { c.resume(throwing: e) } else { c.resume() } }
    }
    let deadline = Date().addingTimeInterval(8)
    while peer.iceGatheringState != .complete && Date() < deadline {
      try await Task.sleep(for: .milliseconds(150))
    }
    try Task.checkCancellation()
    guard let sdp = peer.localDescription?.sdp else {
      throw Issue.message("Could not prepare this connection.")
    }
    return sdp
  }
  func receive(_ sdp: String, type: RTCSdpType) async throws {
    guard let peer else { throw Issue.message("The call ended.") }
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
      peer.setRemoteDescription(RTCSessionDescription(type: type, sdp: sdp)) { e in
        if let e { c.resume(throwing: e) } else { c.resume() }
      }
    }
  }
  func update() throws {
    guard let peer else { return }
    if peer.connectionState == .failed || peer.connectionState == .closed {
      throw Issue.message("The call could not connect. Try another network.")
    }
    if let track = peer.receivers.compactMap({ $0.track as? RTCVideoTrack }).first,
      remoteVideo !== track
    {
      remoteVideo = track
    }
    connected = peer.connectionState == .connected && remoteVideo != nil
  }
  func toggleMic() {
    muted.toggle()
    audio?.isEnabled = !muted
  }
  func toggleSpeaker() {
    do {
      try AVAudioSession.sharedInstance().overrideOutputAudioPort(speaker ? .none : .speaker)
      speaker.toggle()
    } catch { Notices.error(error) }
  }
  func close() {
    capture?.stopCapture()
    capture = nil
    localVideo?.isEnabled = false
    audio?.isEnabled = false
    peer?.close()
    peer = nil
    remoteVideo = nil
    localVideo = nil
    connected = false
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
  }
}
private struct CallVideo: UIViewRepresentable {
  let track: RTCVideoTrack
  final class Coordinator { var track: RTCVideoTrack? }
  func makeCoordinator() -> Coordinator { Coordinator() }
  func makeUIView(context: Context) -> RTCMTLVideoView {
    let v = RTCMTLVideoView()
    v.videoContentMode = .scaleAspectFill
    return v
  }
  func updateUIView(_ v: RTCMTLVideoView, context: Context) {
    if context.coordinator.track !== track {
      context.coordinator.track?.remove(v)
      track.add(v)
      context.coordinator.track = track
    }
  }
  static func dismantleUIView(_ v: RTCMTLVideoView, coordinator: Coordinator) {
    coordinator.track?.remove(v)
  }
}
struct PrivateCallScreen: View {
  let route: CallRoute
  @EnvironmentObject var store: TravelStore
  @Environment(\.scenePhase) private var phase
  @StateObject private var link = VideoLink()
  @State private var invited = false
  @State private var answered = false
  @State private var connectedAt: Date?
  @State private var now = Date()
  var body: some View {
    ZStack {
      Color.black.ignoresSafeArea()
      if let remote = link.remoteVideo, link.connected {
        CallVideo(track: remote).ignoresSafeArea()
      } else {
        VStack {
          Avatar(person: store.travelers.first { $0.id == route.peer }, size: 96)
          Text(store.name(route.peer)).font(.title.bold())
          Text(invited ? "Calling…" : "Connecting…")
        }.foregroundStyle(.white)
      }
      VStack {
        HStack {
          Spacer()
          if let local = link.localVideo {
            CallVideo(track: local).frame(width: 98, height: 145).clipShape(
              RoundedRectangle(cornerRadius: 14))
          }
        }
        Spacer()
        if let connectedAt {
          Text(
            Duration.seconds(max(0, Int(now.timeIntervalSince(connectedAt)))).formatted(
              .time(pattern: .minuteSecond))
          ).monospacedDigit().foregroundStyle(.white)
        }
        HStack(spacing: 24) {
          IconButton(art: link.speaker ? "speakerOn" : "speakerOff", label: "Speaker", size: 48) {
            link.toggleSpeaker()
          }
          IconButton(art: "hangUp", label: "End call", size: 48) { end() }
          IconButton(art: link.muted ? "micOff" : "micOn", label: "Microphone", size: 48) {
            link.toggleMic()
          }
        }.padding(.bottom)
      }.padding()
    }.task { await run() }.onDisappear { link.close() }.onChange(of: phase) { _, p in
      if p == .background { end() }
    }
  }
  private func run() async {
    do {
      try await link.prepare(store.api)
      let sdp = try await link.description(answering: route.offer)
      try Task.checkCancellation()
      _ = try await store.api.request(
        "rest/v1/rpc/update_travel_call", "POST",
        json: [
          "operation": route.offer == nil ? "invite" : "answer", "call_id": route.id.key,
          "peer": route.peer.key, "description": sdp,
        ])
      invited = true
      let deadline = Date().addingTimeInterval(46)
      while !Task.isCancelled {
        let list: [TravelCall] = try await store.api.list(
          "private_calls", query: ["id": "eq." + route.id.key])
        guard let call = list.first, !["ended", "declined"].contains(call.state) else {
          end()
          return
        }
        if route.offer == nil, !answered, let answer = call.answer {
          try await link.receive(answer, type: .answer)
          answered = true
        }
        try link.update()
        now = Date()
        if link.connected && connectedAt == nil { connectedAt = now }
        if !link.connected && connectedAt == nil && now > deadline {
          throw Issue.message("The call was not connected. Try again later.")
        }
        try await Task.sleep(for: .seconds(1))
      }
    } catch {
      if !Task.isCancelled {
        end()
        Notices.error(error)
      }
    }
  }
  private func end() {
    link.close()
    store.currentCall = nil
    if invited || route.offer != nil {
      store.perform("end-" + route.id.key) {
        _ = try await store.api.request(
          "rest/v1/rpc/update_travel_call", "POST",
          json: ["operation": "end", "call_id": route.id.key])
      }
    }
  }
}
