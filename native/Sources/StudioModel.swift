import AVKit
import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI
import UniformTypeIdentifiers

private final class PreviewFolder {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent("sticker-input-\(UUID())")

  init() throws {
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o700])
  }

  deinit { try? FileManager.default.removeItem(at: url) }
}

@MainActor
final class StudioModel: ObservableObject {
  static let videoTypes = Converter.extensions.compactMap { UTType(filenameExtension: $0) }

  @Published private(set) var source: URL?
  @Published private(set) var sourcePreviewURL: URL?
  @Published private(set) var sourceHasAudio = true
  @Published private(set) var original: AVPlayer?
  @Published private(set) var sourceDuration = 0.0
  @Published var dropTarget = false
  @Published var confirmClear = false
  @Published private(set) var start = 0.0
  @Published private(set) var length = 10.0
  @Published private(set) var framing = Converter.Framing.fit
  @Published private(set) var appearance = Converter.Appearance()
  @Published private(set) var timeline = TimelineEdits()
  @Published private(set) var output: RenderedSticker?
  @Published private(set) var outputSourceName: String?
  @Published private(set) var savedID: UUID?
  @Published private(set) var preview: PreviewAssets?
  @Published private(set) var status = "Choose a video or GIF."
  @Published private(set) var failed = false
  @Published private(set) var busy = false
  @Published private(set) var link = Link.unlinked
  @Published private(set) var sendFailed = false
  @Published private(set) var qr: CGImage?
  @Published private(set) var exportURL: URL?
  @Published var view = PreviewMode.original {
    didSet { if view != oldValue { modeChanged() } }
  }
  @Published var position = 0.0
  @Published private(set) var playing = false
  @Published var muted = false {
    didSet { audio?.volume = muted ? 0 : 1 }
  }

  enum PreviewMode { case original, sticker }
  enum Link: String {
    case unlinked, linked, expired
    var label: String {
      switch self {
      case .unlinked: return "WhatsApp not linked"
      case .linked: return "WhatsApp linked"
      case .expired: return "WhatsApp link expired"
      }
    }
  }

  private struct InputVideo {
    let source: URL
    let asset: AVURLAsset
    let duration: Double
    let hasAudio: Bool
    let proxy: PreviewFolder?
  }

  var end: Double { min(sourceDuration, start + length) }
  var hasTimelineAudio: Bool {
    (sourceHasAudio && timeline.sourceAudio) || !timeline.effects(in: length).isEmpty
  }
  var canRender: Bool { source != nil && !busy && (timeline.video || hasTimelineAudio) }
  private var minimumLength: Double { min(0.02, sourceDuration) }

  private var audio: AVAudioPlayer?
  private var playback: Task<Void, Never>?
  private var proxy: PreviewFolder?
  private var job: Task<Void, Never>?
  let converter: Converter
  let library = StickerLibrary()
  private let helper: WhatsAppHelper
  private let qrContext = CIContext()

  init() {
    let tools = Bundle.main.executableURL!.deletingLastPathComponent()
    converter = Converter(ffmpeg: tools.appendingPathComponent("ffmpeg"))
    helper = WhatsAppHelper(executable: tools.appendingPathComponent("sticker-sender"))
  }

  private func run(_ message: String, _ work: @escaping @MainActor () async throws -> Void) {
    guard job == nil else { return }
    status = message
    failed = false
    busy = true
    job = Task {
      defer {
        qr = nil
        busy = false
        job = nil
      }
      do {
        try await work()
      } catch is CancellationError {
        status = "Cancelled."
      } catch {
        failed = true
        status = error.localizedDescription
      }
    }
  }

  func cancel() {
    guard let job else { return }
    qr = nil
    status = "Cancelling…"
    job.cancel()
  }

  func choose() {
    let dialog = NSOpenPanel()
    dialog.allowedContentTypes = Self.videoTypes
    dialog.begin { result in
      if result == .OK, let url = dialog.url { self.load(url) }
    }
  }

  func load(_ url: URL) {
    run("Opening video…") {
      let input = try await self.inputVideo(url)
      self.setSource(input)
      self.status = input.hasAudio ? "Choose the start and length of your sticker."
        : "This source has no audio. Create a sticker to export as WebP."
    }
  }

  private func inputVideo(_ url: URL) async throws -> InputVideo {
    try Converter.validate(url)
    let ext = url.pathExtension.lowercased()
    var playableURL = url
    var proxy: PreviewFolder?
    if ext == "webm" || ext == "gif" {
      status = "Preparing the source preview…"
      let folder = try PreviewFolder()
      playableURL = folder.url.appendingPathComponent("preview.mp4")
      try await converter.encode(Converter.inputArguments(for: url) + [
        "-map", "0:V:0", "-map", "0:a:0?",
        "-vf", "scale=480:480:force_original_aspect_ratio=decrease:force_divisible_by=2,setsar=1",
        "-c:v", "mpeg4", "-q:v", "5", "-pix_fmt", "yuv420p", "-c:a", "aac", playableURL.path,
      ])
      proxy = folder
    }
    let asset = AVURLAsset(url: playableURL)
    let seconds: Double
    let hasAudio: Bool
    do {
      seconds = try await asset.load(.duration).seconds
      guard try await !asset.loadTracks(withMediaType: .video).isEmpty else {
        throw StudioError("The file needs a video track. Choose another clip.")
      }
      hasAudio = try await !asset.loadTracks(withMediaType: .audio).isEmpty
    } catch let error as StudioError {
      throw error
    } catch {
      try Task.checkCancellation()
      throw StudioError("This source could not be opened. Try a different clip.")
    }
    try Task.checkCancellation()
    guard seconds.isFinite, seconds > 0 else {
      throw StudioError("The video has no usable duration. Choose another clip.")
    }
    return InputVideo(source: url, asset: asset, duration: seconds, hasAudio: hasAudio, proxy: proxy)
  }

  private func setSource(_ input: InputVideo?, start: Double = 0, length: Double = 10) {
    original?.pause()
    clearOutput()
    let seconds = input?.duration ?? 0
    source = input?.source
    sourcePreviewURL = input?.asset.url
    sourceHasAudio = input?.hasAudio ?? true
    timeline = TimelineEdits()
    sourceDuration = seconds
    self.start = min(max(0, start), max(0, seconds - minimumLength))
    self.length = min(max(minimumLength, length), 10, seconds - self.start)
    original = input.map { AVPlayer(playerItem: AVPlayerItem(asset: $0.asset)) }
    proxy = input?.proxy
    original?.seek(to: CMTime(seconds: self.start, preferredTimescale: 600))
    view = .original
  }

  func setStart(_ time: Double) {
    guard source != nil, !busy, time.isFinite else { return }
    let from = min(max(0, time), max(0, sourceDuration - minimumLength))
    setRange(start: from, length: min(length, sourceDuration - from), seek: from)
  }

  func setLength(_ seconds: Double) {
    guard source != nil, !busy, seconds.isFinite else { return }
    let duration = min(max(minimumLength, seconds), 10, sourceDuration - start)
    setRange(start: start, length: duration, seek: start + duration)
  }

  func moveStart(_ time: Double) {
    guard source != nil, !busy, time.isFinite else { return }
    let from = min(max(0, end - 10, time), max(0, end - minimumLength))
    setRange(start: from, length: min(10, end - from), seek: from)
  }

  private func setRange(start: Double, length: Double, seek: Double) {
    guard self.start != start || self.length != length else { return }
    self.start = start
    self.length = length
    editChanged()
    original?.pause()
    original?.seek(to: CMTime(seconds: max(0, min(seek, sourceDuration - 0.001)),
                              preferredTimescale: 600),
                   toleranceBefore: .zero, toleranceAfter: .zero)
  }

  func setFraming(_ framing: Converter.Framing) {
    guard !busy, self.framing != framing else { return }
    self.framing = framing
    editChanged()
  }

  func setAppearance(_ appearance: Converter.Appearance) {
    guard !busy, self.appearance != appearance else { return }
    self.appearance = appearance
    editChanged()
  }

  func setTimeline(_ edits: TimelineEdits) {
    guard source != nil, !busy, timeline != edits else { return }
    original?.pause()
    timeline = edits
    original?.isMuted = !edits.sourceAudio
    editChanged()
  }

  func importEffect(at position: Double) {
    let dialog = NSOpenPanel()
    dialog.allowedContentTypes = TimelineEdits.Sound.fileFormats.keys.compactMap {
      UTType(filenameExtension: $0)
    }
    dialog.message = "Choose a WAV, MP3, or M4A sound effect."
    guard let source else { return }
    dialog.begin { result in
      guard result == .OK, let url = dialog.url, self.source == source else { return }
      self.run("Opening sound effect…") {
        let sound = TimelineEdits.Sound.file(url)
        _ = try sound.inputArguments()
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0, try await !asset.loadTracks(withMediaType: .audio).isEmpty else {
          throw StudioError("Choose a sound effect with a playable audio track.")
        }
        try Task.checkCancellation()
        self.addEffect(sound, duration: duration, at: position)
      }
    }
  }

  func addEffect(_ sound: TimelineEdits.Sound, at position: Double) {
    guard !busy else { return }
    addEffect(sound, duration: sound.duration, at: position)
  }

  private func addEffect(_ sound: TimelineEdits.Sound, duration: Double, at position: Double) {
    original?.pause()
    timeline.effects.append(.init(sound: sound, duration: duration,
                                  start: min(max(0, position), max(0, length - 0.01))))
    editChanged()
  }

  private func editChanged() {
    if output != nil { clearOutput() }
    view = .original
    failed = false
    status = "Ready to create a sticker."
  }

  private func clearOutput() {
    playback?.cancel()
    playback = nil
    audio?.stop()
    audio = nil
    playing = false
    position = 0
    output = nil
    outputSourceName = nil
    savedID = nil
    sendFailed = false
    preview = nil
    exportURL = nil
  }

  func render() {
    guard let source, canRender else { return }
    run("Encoding animation…") {
      self.original?.pause()
      self.clearOutput()
      self.view = .original
      let media = try await self.converter.convert(
        source, start: self.start, duration: self.length, framing: self.framing,
        appearance: self.appearance, allowSilent: true, timeline: self.timeline
      ) { @MainActor [weak self] step in
        if !Task.isCancelled {
          self?.status = step
        }
      }
      try Task.checkCancellation()
      try await self.showSticker(media, sourceName: source.lastPathComponent)
    }
  }

  private func showSticker(_ media: RenderedSticker, sourceName: String,
                           savedID: UUID? = nil) async throws {
    output = media
    outputSourceName = sourceName
    self.savedID = savedID
    status = "Preparing the sticker preview…"
    do {
      let assets = try await PreviewAssets.make(media, converter: converter)
      try Task.checkCancellation()
      let player = try AVAudioPlayer(data: assets.wave)
      player.volume = muted ? 0 : 1
      player.prepareToPlay()
      audio = player
      preview = assets
      view = .sticker
      status = media.audio == nil ? "Sticker ready. Export as WebP."
        : "Sticker ready."
    } catch is CancellationError {
      clearOutput()
      throw CancellationError()
    } catch {
      status = "You can still export this sticker. " + error.localizedDescription
      failed = true
    }
  }

  private func modeChanged() {
    if view == .sticker {
      original?.pause()
    } else {
      audio?.pause()
      playing = false
      playback?.cancel()
      playback = nil
    }
  }

  func togglePlayback() {
    guard let audio else { return }
    if audio.isPlaying {
      audio.pause()
      playback?.cancel()
      playback = nil
    } else {
      if position >= audio.duration { seek(0) }
      audio.play()
      playback = Task { [weak self] in
        while !Task.isCancelled, self?.playing == true {
          do { try await Task.sleep(for: .milliseconds(33)) } catch { return }
          self?.playbackTick()
        }
      }
    }
    playing = audio.isPlaying
  }

  private func playbackTick() {
    guard playing, let audio else { return }
    position = audio.isPlaying ? audio.currentTime : audio.duration
    playing = audio.isPlaying
  }

  func seek(_ time: Double) {
    guard let audio else { return }
    position = min(max(0, time), audio.duration)
    audio.currentTime = position
  }

  func saveSticker() {
    guard let output, let source, savedID == nil else { return }
    run("Saving to library…") {
      let entry = try self.library.save(output, source: source, start: self.start,
                                        length: self.length, framing: self.framing,
                                        appearance: self.appearance, timeline: self.timeline)
      self.savedID = entry.id
      self.status = "Saved to your sticker library."
    }
  }

  func openSticker(_ entry: SavedSticker) {
    run("Opening saved sticker…") {
      let media = try self.library.media(for: entry)
      let input = try? await self.inputVideo(entry.source)
      try Task.checkCancellation()
      self.setSource(input, start: entry.start, length: entry.length)
      self.framing = entry.framing
      self.appearance = entry.appearance ?? Converter.Appearance()
      self.timeline = entry.timeline ?? TimelineEdits()
      self.original?.isMuted = !self.timeline.sourceAudio
      try await self.showSticker(media, sourceName: entry.sourceName, savedID: entry.id)
    }
  }

  func removeSticker(_ entry: SavedSticker) throws {
    try library.remove(entry)
    if savedID == entry.id { savedID = nil }
  }

  func export(in directory: URL, name: String, format: RenderedSticker.ExportFormat) {
    guard let output else { return }
    run("Exporting…") {
      let destination = try output.export(in: directory, name: name, format: format)
      self.exportURL = destination
      self.status = "Exported to \(destination.lastPathComponent)."
    }
  }

  func refreshLink() async {
    guard !busy else { return }
    try? await helper.run(["status"]) { [weak self] event in
      await self?.receiveInitialStatus(event)
    }
  }

  private func receiveInitialStatus(_ event: SenderEvent) async {
    if !busy { await receive(event) }
  }

  func clearLink() {
    run("Clearing saved link…") {
      try await self.helper.run(["clear"]) { await self.receive($0) }
      self.status = "Saved link cleared."
    }
  }

  func connect(send: Bool) {
    run("Connecting to WhatsApp…") {
      guard send else {
        try await self.helper.run(["link"]) { await self.receive($0) }
        return
      }
      guard self.link == .linked else { throw StudioError("Link a device before sending.") }
      guard let output = self.output, output.audio != nil else {
        throw StudioError("Create a sticker with sound before sending.")
      }
      let temp = FileManager.default.temporaryDirectory.appendingPathComponent(
        "sticker-send-" + UUID().uuidString)
      try output.export(to: temp)
      defer { try? FileManager.default.removeItem(at: temp) }
      do {
        try await self.helper.run(["send", temp.path]) { await self.receive($0) }
        self.sendFailed = false
      } catch {
        self.sendFailed = true
        if error is CancellationError {
          self.status = "Send cancelled. Check Message yourself before retrying."
          return
        }
        if self.link != .linked { throw error }
        if error.localizedDescription.contains("before retrying") { throw error }
        throw StudioError("Check Message yourself before retrying. " + error.localizedDescription)
      }
    }
  }

  func checkConnection() {
    run("Checking WhatsApp connection…") {
      try await self.helper.run(["check"]) { await self.receive($0) }
      self.status = "WhatsApp connection verified."
    }
  }

  private func receive(_ event: SenderEvent) async {
    switch event.kind {
    case "status": link = event.value.flatMap(Link.init(rawValue:)) ?? .unlinked
    case "qr":
      link = .unlinked
      if let value = event.value {
        let encoder = CIFilter.qrCodeGenerator()
        encoder.message = Data(value.utf8)
        encoder.correctionLevel = "M"
        if let image = encoder.outputImage {
          qr = qrContext.createCGImage(image, from: image.extent)
        }
      }
      status = "Waiting for you to scan the QR code…"
    case "pairing":
      qr = nil
      status = "Device paired. Connecting…"
    case "connected":
      link = .linked
      qr = nil
      status = "Connected to WhatsApp."
    case "sending": status = "Sending to Message yourself…"
    case "sent": status = "WhatsApp acknowledged the sticker. Check Message yourself for playback."
    default: break
    }
  }
}
