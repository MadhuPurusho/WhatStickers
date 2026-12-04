import AVKit
import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class StudioModel: ObservableObject {
  @Published private(set) var source: URL?
  @Published private(set) var original: AVPlayer?
  @Published private(set) var sourceDuration = 0.0
  @Published var dropTarget = false
  @Published var confirmClear = false
  @Published var start = 0.0
  @Published var length = 10.0
  @Published private(set) var output: RenderedSticker?
  @Published private(set) var preview: PreviewAssets?
  @Published private(set) var status = "Choose an MP4 or MOV with sound."
  @Published private(set) var failed = false
  @Published private(set) var busy = false
  @Published private(set) var linked = false
  @Published private(set) var qr: CGImage?
  @Published private(set) var exportURL: URL?
  @Published var view = PreviewMode.original
  @Published var position = 0.0
  @Published private(set) var playing = false
  @Published var muted = false {
    didSet { audio?.volume = muted ? 0 : 1 }
  }

  enum PreviewMode { case original, sticker }

  private var audio: AVAudioPlayer?
  private var job: Task<Void, Never>?
  private let converter: Converter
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
    qr = nil
    job?.cancel()
  }

  func choose() {
    let dialog = NSOpenPanel()
    dialog.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie]
    dialog.begin { result in
      if result == .OK, let url = dialog.url { self.load(url) }
    }
  }

  func load(_ url: URL) {
    run("Opening video…") {
      guard ["mp4", "mov"].contains(url.pathExtension.lowercased()),
        try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
      else {
        throw StudioError("Choose a regular MP4 or MOV file.")
      }
      let asset = AVURLAsset(url: url)
      let seconds = try await asset.load(.duration).seconds
      guard seconds.isFinite, seconds > 0 else {
        throw StudioError("The video has no usable duration.")
      }
      guard try await !asset.loadTracks(withMediaType: .audio).isEmpty else {
        throw StudioError("The video needs an audio track.")
      }
      try Task.checkCancellation()
      self.original?.pause()
      self.clearOutput()
      self.source = url
      self.sourceDuration = seconds
      self.start = 0
      self.length = min(seconds, 10)
      self.original = AVPlayer(playerItem: AVPlayerItem(asset: asset))
      self.view = .original
      self.status = "Choose the start and length of your sticker."
    }
  }

  func trimChanged() {
    clearOutput()
    let clampedStart = min(max(0, start), max(0, sourceDuration - 0.02))
    if start != clampedStart { start = clampedStart }
    let end = min(10, max(0, sourceDuration - start))
    let clampedLength = min(max(0.02, length), end)
    if length != clampedLength { length = clampedLength }
    if view == .sticker { view = .original }
    if busy { return }
    status = "Ready to create a sticker."
  }

  func seekOriginal() {
    original?.seek(to: CMTime(seconds: start, preferredTimescale: 600))
  }

  private func clearOutput() {
    audio?.stop()
    audio = nil
    playing = false
    position = 0
    output = nil
    preview = nil
    exportURL = nil
  }

  func render() {
    guard let source else { return }
    run("Encoding animation…") {
      self.original?.pause()
      self.clearOutput()
      self.view = .original
      let media = try await self.converter.convert(source, start: self.start, duration: self.length)
      { [weak self] step in
        Task { @MainActor in
          if self?.busy == true && self?.output == nil { self?.status = step + "…" }
        }
      }
      self.output = media
      self.status = "Preparing the sticker preview…"
      do {
        let assets = try await PreviewAssets.make(media, converter: self.converter)
        try Task.checkCancellation()
        let player = try AVAudioPlayer(data: assets.wave)
        player.volume = self.muted ? 0 : 1
        player.prepareToPlay()
        self.audio = player
        self.preview = assets
        self.view = .sticker
        self.status = "Sticker ready."
      } catch is CancellationError {
        self.clearOutput()
        throw CancellationError()
      } catch {
        self.status = "You can still export or send this sticker. " + error.localizedDescription
        self.failed = true
      }
    }
  }

  func modeChanged() {
    if view == .sticker {
      original?.pause()
    } else {
      audio?.pause()
      playing = false
    }
  }

  func togglePlayback() {
    guard let audio else { return }
    if audio.isPlaying {
      audio.pause()
    } else {
      if position >= audio.duration { seek(0) }
      audio.play()
    }
    playing = audio.isPlaying
  }

  func playbackTick() {
    guard playing, let audio else { return }
    position = audio.isPlaying ? audio.currentTime : audio.duration
    playing = audio.isPlaying
  }

  func seek(_ time: Double) {
    guard let audio else { return }
    position = min(time, audio.duration)
    audio.currentTime = position
  }

  func export() {
    guard let output, let source else { return }
    let dialog = NSOpenPanel()
    dialog.message = "Choose where to save sticker.webp and audio.ogg."
    dialog.canChooseFiles = false
    dialog.canChooseDirectories = true
    dialog.canCreateDirectories = true
    dialog.directoryURL = source.deletingLastPathComponent()
    dialog.begin { result in
      guard result == .OK, let directory = dialog.url else { return }
      self.run("Exporting…") {
        let stem = source.deletingPathExtension().lastPathComponent + "-sticker"
        for number in 1...100 {
          let destination = directory.appendingPathComponent(
            number == 1 ? stem : "\(stem)-\(number)")
          do {
            try output.export(to: destination)
            self.exportURL = destination.appendingPathComponent("sticker.webp")
            self.status = "Exported to \(destination.lastPathComponent)."
            return
          } catch let error as POSIXError where error.code == .EEXIST {}
        }
        throw StudioError("Choose a folder with room for a new sticker export.")
      }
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
      guard let output = self.output else { throw StudioError("Create a sticker first.") }
      let temp = FileManager.default.temporaryDirectory.appendingPathComponent(
        "sticker-send-" + UUID().uuidString)
      try output.export(to: temp)
      defer { try? FileManager.default.removeItem(at: temp) }
      try await self.helper.run(["send", temp.path]) { await self.receive($0) }
    }
  }

  private func receive(_ event: SenderEvent) async {
    switch event.kind {
    case "status": linked = event.value == "linked"
    case "qr":
      linked = false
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
      linked = true
      qr = nil
      status = "Connected to WhatsApp."
    case "sent": status = "WhatsApp acknowledged the sticker. Check Message yourself for playback."
    default: break
    }
  }
}
