import AVFoundation
import SwiftUI
import WebRTC

private enum CallAccessError: Error { case microphoneDenied }

enum CallMode {
  case voice, video

  init(incomingOffer: String) {
    let lines = incomingOffer.split(whereSeparator: \.isNewline)
    for index in lines.indices where lines[index].hasPrefix("m=video ") {
      let fields = lines[index].split(separator: " ")
      guard fields.count >= 4, let port = UInt16(fields[1]) else { continue }
      let attributes = lines[(index + 1)...].prefix { !$0.hasPrefix("m=") }
      if (port > 0 || attributes.contains("a=bundle-only")) && !attributes.contains("a=inactive") {
        self = .video
        return
      }
    }
    self = .voice
  }

  var incomingTitle: String { self == .voice ? "Incoming voice call" : "Incoming video call" }
}

struct TravelCall: Decodable, Identifiable {
  let id: UUID, caller: UUID, recipient: UUID
  let state: String
  let offer: String?, answer: String?
}
struct CallRoute: Identifiable {
  let id: UUID
  let peer: UUID
  let offer: String?
  let mode: CallMode
}
@MainActor final class VideoLink: ObservableObject {
  private let mode: CallMode
  init(mode: CallMode) { self.mode = mode }

  private static let factory: RTCPeerConnectionFactory = {
    RTCInitializeSSL()
    return RTCPeerConnectionFactory(
      encoderFactory: RTCDefaultVideoEncoderFactory(),
      decoderFactory: RTCDefaultVideoDecoderFactory())
  }()
  private var peer: RTCPeerConnection?
  private var capture: RTCCameraVideoCapturer?
  private var switchingCamera = false
  private var audio: RTCAudioTrack?
  private let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
  @Published var localVideo: RTCVideoTrack?
  @Published var remoteVideo: RTCVideoTrack?
  @Published var connected = false
  @Published var muted = false
  @Published var speaker = true
  @Published private(set) var isFrontCamera = false
  @Published private(set) var canSwitchCamera = false
  func prepare(_ api: TravelService, peerID: UUID) async throws {
    guard await AVCaptureDevice.requestAccess(for: .audio) else {
      throw CallAccessError.microphoneDenied
    }
    struct Server: Decodable {
      let urls: [String]
      let username: String
      let credential: String
    }
    try Task.checkCancellation()
    let data = try await api.request("functions/v1/call-ice", "POST", json: ["peer": peerID.key])
    let servers = try JSONDecoder().decode([Server].self, from: data)
    try Task.checkCancellation()
    let cfg = RTCConfiguration()
    cfg.sdpSemantics = .unifiedPlan
    cfg.iceServers = servers.map {
      RTCIceServer(urlStrings: $0.urls, username: $0.username, credential: $0.credential)
    }
    guard let pc = Self.factory.peerConnection(with: cfg, constraints: constraints, delegate: nil)
    else { throw Issue.message("Calling is unavailable.") }
    peer = pc
    let mic = Self.factory.audioTrack(
      with: Self.factory.audioSource(with: constraints), trackId: "audio")
    guard pc.add(mic, streamIds: ["travel"]) != nil else {
      throw Issue.message("Could not start call audio.")
    }
    mic.isEnabled = !muted
    audio = mic
    if mode == .video { try await attachCameraIfAvailable(to: pc) }
  }
  private func attachCameraIfAvailable(to pc: RTCPeerConnection) async throws {
    let cameras = RTCCameraVideoCapturer.captureDevices()
    guard let device = cameras.first(where: { $0.position == .front }) ?? cameras.first,
      await AVCaptureDevice.requestAccess(for: .video)
    else { return }
    try Task.checkCancellation()
    guard peer === pc else { throw CancellationError() }
    let source = Self.factory.videoSource()
    let capturer = RTCCameraVideoCapturer(delegate: source)
    capture = capturer
    let started = await startCamera(device, using: capturer)
    try Task.checkCancellation()
    guard peer === pc else { throw CancellationError() }
    if started {
      let track = Self.factory.videoTrack(with: source, trackId: "video")
      if pc.add(track, streamIds: ["travel"]) != nil {
        isFrontCamera = device.position == .front
        canSwitchCamera = oppositeCamera(to: device) != nil
        localVideo = track
        return
      }
    }
    await capturer.stopCapture()
    if capture === capturer { capture = nil }
  }

  private func activeCamera(in capturer: RTCCameraVideoCapturer) -> AVCaptureDevice? {
    capturer.captureSession.inputs.compactMap { ($0 as? AVCaptureDeviceInput)?.device }.first
  }

  private func oppositeCamera(to device: AVCaptureDevice) -> AVCaptureDevice? {
    guard device.position == .front || device.position == .back else { return nil }
    let position: AVCaptureDevice.Position = device.position == .front ? .back : .front
    return RTCCameraVideoCapturer.captureDevices().first { $0.position == position }
  }

  private func startCamera(_ device: AVCaptureDevice, using capturer: RTCCameraVideoCapturer) async -> Bool {
    guard let format = RTCCameraVideoCapturer.supportedFormats(for: device).min(by: {
      abs(Int(CMVideoFormatDescriptionGetDimensions($0.formatDescription).width) - 640)
        < abs(Int(CMVideoFormatDescriptionGetDimensions($1.formatDescription).width) - 640)
    }) else { return false }
    let fps = min(24, Int(format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 24))
    let started = await withCheckedContinuation { continuation in
      capturer.startCapture(with: device, format: format, fps: fps) { error in
        continuation.resume(returning: error == nil)
      }
    }
    return started && capturer.captureSession.isRunning && activeCamera(in: capturer)?.uniqueID == device.uniqueID
  }

  func switchCamera() async {
    guard !switchingCamera, canSwitchCamera, let capturer = capture,
      let previous = activeCamera(in: capturer) else { return }
    guard let next = oppositeCamera(to: previous) else {
      canSwitchCamera = false
      Notices.show("Camera unavailable", "There is no other camera available.")
      return
    }
    switchingCamera = true
    defer { switchingCamera = false }
    let switched = await startCamera(next, using: capturer)
    guard capture === capturer else { return }
    if switched {
      isFrontCamera = next.position == .front
      return
    }
    let restored = await startCamera(previous, using: capturer)
    guard capture === capturer else { return }
    if restored {
      Notices.show("Couldn’t switch cameras", "Your original camera is still on.")
    } else {
      await capturer.stopCapture()
      guard capture === capturer else { return }
      capture = nil
      localVideo?.isEnabled = false
      localVideo = nil
      isFrontCamera = false
      canSwitchCamera = false
      Notices.show("Camera unavailable", "Your call can continue with audio.")
    }
  }
  func description(answering offer: String?) async throws -> String {
    try Task.checkCancellation()
    guard let peer else { throw Issue.message("The call ended.") }
    if let offer {
      try await receive(offer, type: .offer)
    } else if mode == .video && localVideo == nil {
      let video = RTCRtpTransceiverInit()
      video.direction = .recvOnly
      peer.addTransceiver(of: .video, init: video)
    }
    let desc: RTCSessionDescription = try await withCheckedThrowingContinuation { continuation in
      let completion: @Sendable (RTCSessionDescription?, Error?) -> Void = { d, e in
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
    let receiver = peer.transceivers.first { transceiver in
      var direction = RTCRtpTransceiverDirection.inactive
      return transceiver.mediaType == .video && transceiver.currentDirection(&direction)
        && (direction == .sendRecv || direction == .recvOnly)
    }?.receiver
    let track = receiver?.track as? RTCVideoTrack
    if remoteVideo?.trackId != track?.trackId { remoteVideo = track }
    let isConnected = peer.connectionState == .connected
    if isConnected && !connected {
      // WebRTC activates the call audio session during negotiation.
      try? setSpeaker(speaker)
    }
    connected = isConnected
  }
  func toggleMic() {
    muted.toggle()
    audio?.isEnabled = !muted
  }
  func toggleSpeaker() {
    do {
      if connected { try setSpeaker(!speaker) }
      speaker.toggle()
    } catch { Notices.error(error) }
  }
  private func setSpeaker(_ enabled: Bool) throws {
    let session = RTCAudioSession.sharedInstance()
    session.lockForConfiguration()
    defer { session.unlockForConfiguration() }
    try session.overrideOutputAudioPort(enabled ? .speaker : .none)
  }
  func close() {
    capture?.stopCapture()
    capture = nil
    canSwitchCamera = false
    isFrontCamera = false
    localVideo?.isEnabled = false
    audio?.isEnabled = false
    audio = nil
    peer?.close()
    peer = nil
    remoteVideo = nil
    localVideo = nil
    connected = false
  }
}
private struct CallVideo: UIViewRepresentable {
  let track: RTCVideoTrack
  var onVideoSize: (() -> Void)? = nil
  final class Coordinator: NSObject, RTCVideoViewDelegate {
    var track: RTCVideoTrack?
    var onVideoSize: (() -> Void)?
    func videoView(_ videoView: RTCVideoRenderer, didChangeVideoSize size: CGSize) {
      guard size.width > 0, size.height > 0 else { return }
      DispatchQueue.main.async { [weak self] in self?.onVideoSize?() }
    }
  }
  func makeCoordinator() -> Coordinator { Coordinator() }
  func makeUIView(context: Context) -> RTCMTLVideoView {
    let v = RTCMTLVideoView()
    v.videoContentMode = .scaleAspectFill
    v.delegate = context.coordinator
    return v
  }
  func updateUIView(_ v: RTCMTLVideoView, context: Context) {
    context.coordinator.onVideoSize = onVideoSize
    if context.coordinator.track !== track {
      context.coordinator.track?.remove(v)
      track.add(v)
      context.coordinator.track = track
    }
  }
  static func dismantleUIView(_ v: RTCMTLVideoView, coordinator: Coordinator) {
    coordinator.onVideoSize = nil
    v.delegate = nil
    coordinator.track?.remove(v)
  }
}
struct PrivateCallScreen: View {
  let route: CallRoute
  @EnvironmentObject var store: TravelStore
  @Environment(\.scenePhase) private var phase
  @StateObject private var link: VideoLink
  init(route: CallRoute) {
    self.route = route
    _link = StateObject(wrappedValue: VideoLink(mode: route.mode))
  }
  @State private var invited = false
  @State private var answered = false
  @State private var endSignalSent = false
  @State private var connectedAt: Date?
  @State private var now = Date()
  @State private var renderedRemoteTrack: String?
  private var showingRemote: Bool {
    guard link.connected, let track = link.remoteVideo else { return false }
    return renderedRemoteTrack == track.trackId
  }
  private var waitingForAnswer: Bool { route.offer == nil && invited && !answered }
  private var callStatus: String {
    if link.connected { return "Connected" }
    return waitingForAnswer ? "Calling…" : "Connecting…"
  }
  var body: some View {
    ZStack {
      LinearGradient(colors: [Color(red: 0.03, green: 0.17, blue: 0.24),
                              Color(red: 0.04, green: 0.31, blue: 0.32)],
                     startPoint: .top, endPoint: .bottom).ignoresSafeArea()
      if !showingRemote {
        if let local = link.localVideo {
          cameraView(local).ignoresSafeArea()
        } else if route.mode == .voice {
          Avatar(person: store.travelers.first { $0.id == route.peer }, size: 100)
        }
      }
      if let remote = link.remoteVideo, link.connected {
        CallVideo(track: remote) { renderedRemoteTrack = remote.trackId }
          .ignoresSafeArea().opacity(showingRemote ? 1 : 0).accessibilityHidden(true)
      }
      if showingRemote || link.localVideo != nil {
        LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
          .ignoresSafeArea().allowsHitTesting(false)
      }
      VStack(spacing: 14) {
        VStack(spacing: 4) {
          Text(store.name(route.peer)).font(.title.bold()).lineLimit(2)
          if link.connected, let connectedAt {
            Text(Duration.seconds(max(0, Int(now.timeIntervalSince(connectedAt)))).formatted(
              .time(pattern: .minuteSecond))).monospacedDigit().accessibilityLabel("Call duration")
          } else {
            Text(callStatus).font(.subheadline)
          }
        }.multilineTextAlignment(.center)
          .padding(.horizontal, 18).padding(.vertical, 9)
          .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
        if showingRemote, let local = link.localVideo {
          cameraView(local).frame(width: 90, height: 128)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        Spacer()
        if link.localVideo != nil && !showingRemote {
          Text("You").font(.caption.weight(.semibold))
            .padding(.horizontal, 10).padding(.vertical, 4).background(.black.opacity(0.55), in: Capsule())
        }
        if link.canSwitchCamera {
          Button { Task { await link.switchCamera() } } label: {
            Image(systemName: "camera.rotate").font(.title3)
              .frame(width: 48, height: 48).background(.black.opacity(0.55), in: Circle())
          }.buttonStyle(.plain).accessibilityLabel("Switch camera")
        }
        HStack(spacing: 18) {
          IconButton(art: link.speaker ? "speakerOn" : "speakerOff", label: "Speaker", size: 54) {
            link.toggleSpeaker()
          }.accessibilityValue(link.speaker ? "On" : "Off")
          IconButton(art: "hangUp", label: "End call", size: 54) { end() }
          IconButton(art: link.muted ? "micOff" : "micOn", label: "Microphone", size: 54) {
            link.toggleMic()
          }.accessibilityValue(link.muted ? "Off" : "On")
        }
      }.foregroundStyle(.white).padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 18)
    }.preferredColorScheme(.dark).task { await run() }.onDisappear { link.close() }.onChange(of: phase) { _, p in
      if p == .background { end() }
    }.onChange(of: store.canContact(route.peer)) { _, allowed in
      if !allowed { end() }
    }
  }
  private func cameraView(_ track: RTCVideoTrack) -> some View {
    CallVideo(track: track).scaleEffect(x: link.isFrontCamera ? -1 : 1, y: 1)
      .accessibilityLabel("Your camera")
  }
  private func run() async {
    do {
      try await store.verifyMutualContact(route.peer)
      try Task.checkCancellation()
      try await link.prepare(store.api, peerID: route.peer)
      let sdp = try await link.description(answering: route.offer)
      try Task.checkCancellation()
      _ = try await store.api.request(
        "rest/v1/rpc/update_travel_call", "POST",
        json: [
          "operation": route.offer == nil ? "invite" : "answer", "call_id": route.id.key,
          "peer": route.peer.key, "description": sdp,
        ])
      invited = true
      if Task.isCancelled || store.currentCall?.id != route.id {
        end()
        return
      }
      let clock = ContinuousClock()
      var nextRenewal = clock.now.advanced(by: .seconds(15))
      var connectionDeadline = route.offer == nil ? nil : clock.now.advanced(by: .seconds(46))
      while !Task.isCancelled {
        var leaseLost = false
        if waitingForAnswer && clock.now >= nextRenewal {
          let data = try await store.api.request("rest/v1/rpc/renew_travel_call", "POST",
            json: ["call_id": route.id.key])
          leaseLost = try !JSONDecoder().decode(Bool.self, from: data)
          nextRenewal = clock.now.advanced(by: .seconds(15))
        }
        // An answer or decline can win the race with a renewal. Read the current state before exiting.
        let list: [TravelCall] = try await store.api.list(
          "private_calls", query: ["id": "eq." + route.id.key])
        guard let call = list.first, !["ended", "declined"].contains(call.state),
          !(leaseLost && call.state == "ringing") else {
          link.close()
          dismissCall()
          return
        }
        if route.offer == nil, !answered, let answer = call.answer {
          try await link.receive(answer, type: .answer)
          answered = true
          connectionDeadline = clock.now.advanced(by: .seconds(46))
        }
        try link.update()
        now = Date()
        if link.connected && connectedAt == nil { connectedAt = now }
        if !link.connected, connectedAt == nil, let connectionDeadline, clock.now > connectionDeadline {
          throw Issue.message("The call was not connected. Try again later.")
        }
        try await Task.sleep(for: .seconds(1))
      }
    } catch {
      guard !Task.isCancelled, store.currentCall?.id == route.id else { return }
      stopCall()
      if error is CallAccessError {
        Notices.show("Microphone access needed", "Allow microphone access in Settings to make or answer calls.",
          choices: [.init(title: "Cancel", style: .cancel), .init(title: "Open Settings") {
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
          }], onDismiss: dismissCall)
      } else if error is CancellationError || (error as? URLError)?.code == .cancelled {
        dismissCall()
      } else {
        Notices.error(error, title: "Call ended", onDismiss: dismissCall)
      }
    }
  }
  private func end() {
    stopCall()
    dismissCall()
  }
  private func dismissCall() {
    if store.currentCall?.id == route.id { store.currentCall = nil }
  }
  private func stopCall() {
    link.close()
    if !endSignalSent && (invited || route.offer != nil) {
      endSignalSent = true
      store.perform("end-" + route.id.key) {
        _ = try await store.api.request(
          "rest/v1/rpc/update_travel_call", "POST",
          json: ["operation": "end", "call_id": route.id.key])
      }
    }
  }
}
