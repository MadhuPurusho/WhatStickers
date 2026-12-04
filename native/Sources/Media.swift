import Darwin
import Foundation

struct StudioError: LocalizedError {
  let message: String
  let missingAudio: Bool
  init(_ message: String, missingAudio: Bool = false) {
    self.message = message
    self.missingAudio = missingAudio
  }
  var errorDescription: String? { message }
}

struct RenderedSticker: Sendable {
  let sticker: Data
  let audio: Data?
  let frameTimes: [Int]
  let durationMs: Int

  enum ExportFormat: String, CaseIterable {
    case files = "Media files"
    case zip = "ZIP archive"
  }

  func export(to destination: URL) throws {
    try withStickerStaging(in: destination.deletingLastPathComponent()) { staging in
      try writeFiles(to: staging)
      try publishSticker(staging, to: destination)
    }
  }

  static func exportName(for sourceName: String) -> String {
    let base = (sourceName as NSString).deletingPathExtension
    let safe = base.components(separatedBy: invalidNameCharacters).joined(separator: "-")
    var name = safe.trimmingCharacters(in: .whitespacesAndNewlines)
    while name.utf8.count > 232 { name.removeLast() }
    return "\(name.isEmpty ? "WhatStickers" : name)-sticker"
  }

  private static let invalidNameCharacters = CharacterSet(charactersIn: "/:\\")
    .union(.controlCharacters)

  func export(in directory: URL, name: String, format: ExportFormat) throws -> URL {
    var base = name.trimmingCharacters(in: .whitespacesAndNewlines)
    if format == .zip && base.lowercased().hasSuffix(".zip") { base.removeLast(4) }
    guard !base.isEmpty, base != ".", base != "..", base.utf8.count <= 240,
      base.rangeOfCharacter(from: Self.invalidNameCharacters) == nil
    else { throw StudioError("Enter a name up to 240 bytes without slashes or colons.") }

    return try withStickerStaging(in: directory) { staging in
      let payload = staging.appendingPathComponent("files", isDirectory: true)
      try FileManager.default.createDirectory(at: payload, withIntermediateDirectories: false,
                                              attributes: [.posixPermissions: 0o700])
      try writeFiles(to: payload)
      let artifact: URL
      if format == .zip {
        artifact = staging.appendingPathComponent("sticker.zip")
        let process = ChildProcess()
        try process.run(URL(fileURLWithPath: "/usr/bin/ditto"),
                        ["-c", "-k", "--norsrc", payload.path, artifact.path])
      } else {
        artifact = payload
      }
      try Task.checkCancellation()

      for number in 1...100 {
        let stem = number == 1 ? base : "\(base)-\(number)"
        let destination = directory.appendingPathComponent(
          format == .zip ? stem + ".zip" : stem, isDirectory: format == .files)
        do {
          try publishSticker(artifact, to: destination)
          return destination
        } catch let error as POSIXError where error.code == .EEXIST {}
      }
      throw StudioError("Choose a different name or an output folder with room for a new export.")
    }
  }

  func writeFiles(to directory: URL) throws {
    try sticker.write(to: directory.appendingPathComponent("sticker.webp"))
    try audio?.write(to: directory.appendingPathComponent("audio.ogg"))
  }
}

func withStickerStaging<T>(in directory: URL, _ work: (URL) throws -> T) throws -> T {
  let files = FileManager.default
  let staging = directory.appendingPathComponent(".sticker-" + UUID().uuidString, isDirectory: true)
  try files.createDirectory(
    at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
  defer { try? files.removeItem(at: staging) }
  return try work(staging)
}

func publishSticker(_ staging: URL, to destination: URL) throws {
  guard renamex_np(staging.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
  }
}

// Holding the lock across launch closes the race between cancellation and Process.run().
final class ChildProcess: @unchecked Sendable {
  private let lock = NSLock()
  let process = Process()
  private var cancelled = false

  func stop() {
    lock.withLock {
      cancelled = true
      if process.isRunning { process.terminate() }
    }
  }

  func launch(_ executable: URL, _ args: [String]) throws {
    process.executableURL = executable
    process.arguments = args
    try lock.withLock {
      if cancelled { throw CancellationError() }
      try process.run()
    }
  }

  func encode(_ executable: URL, _ args: [String], workingDirectory: URL? = nil) throws {
    process.currentDirectoryURL = workingDirectory
    try run(executable, ["-hide_banner", "-loglevel", "error", "-nostdin", "-y"] + args)
  }

  func run(_ executable: URL, _ args: [String]) throws {
    let errors = Pipe()
    process.standardError = errors
    try launch(executable, args)
    let output = errors.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    try Task.checkCancellation()
    guard process.terminationStatus == 0 else {
      let text = String(decoding: output, as: UTF8.self).trimmingCharacters(
        in: .whitespacesAndNewlines)
      if text.contains("matches no streams") {
        if text.contains("0:a:0") { throw StudioError("The video needs an audio track.", missingAudio: true) }
        if text.contains("0:V:0") { throw StudioError("The file needs a video track.") }
      }
      throw StudioError(text.isEmpty ? "\(executable.lastPathComponent) failed." : text)
    }
  }
}

struct Converter {
  static let extensions = ["mp4", "mov", "m4v", "webm", "gif"]

  enum Framing: String, CaseIterable, Codable {
    case fit = "Fit"
    case fill = "Fill"
  }

  struct Appearance: Codable, Equatable {
    enum Placement: String, CaseIterable, Codable { case top = "Top", bottom = "Bottom" }
    enum Color: String, CaseIterable, Codable {
      case original = "Original", contrast = "High contrast", monochrome = "Black and white"
    }

    var caption = ""
    var placement = Placement.bottom
    var color = Color.original

    func filters(in directory: URL) throws -> [String] {
      var filters: [String] = []
      switch color {
      case .original: break
      case .contrast: filters.append("lutyuv=y='clip((val-128)*1.25+128,0,255)'")
      case .monochrome: filters.append("lutyuv=u=128:v=128")
      }
      var remaining = caption.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(42)
      if !remaining.isEmpty {
        var lines: [Substring] = []
        while remaining.count > 21 {
          let line = remaining.prefix(21)
          let breakIndex = line.lastIndex(of: " ") ?? line.endIndex
          lines.append(line[..<breakIndex])
          remaining = remaining[breakIndex...].drop(while: \.isWhitespace)
        }
        lines.append(remaining)
        try Data(lines.joined(separator: "\n").utf8).write(to: directory.appendingPathComponent("caption.txt"))
        let y = placement == .top ? "24" : "h-th-24"
        filters.append("drawtext=fontfile='/System/Library/Fonts/Supplemental/Arial Bold.ttf':textfile=caption.txt:expansion=none:fontsize=22:fontcolor=white:bordercolor=black:borderw=2:line_spacing=4:x=(w-tw)/2:y=\(y)")
      }
      return filters
    }
  }

  let ffmpeg: URL
  func encode(_ args: [String], workingDirectory: URL? = nil) async throws {
    let job = ChildProcess()
    try await withTaskCancellationHandler {
      try job.encode(ffmpeg, args, workingDirectory: workingDirectory)
    } onCancel: {
      job.stop()
    }
  }

  func convert(
    _ input: URL, start: Double = 0, duration: Double = 10, framing: Framing = .fit,
    appearance: Appearance = Appearance(), allowSilent: Bool = false,
    timeline: TimelineEdits = TimelineEdits(),
    progress: @Sendable (String) async -> Void = { _ in }
  ) async throws -> RenderedSticker {
    try Self.validate(input)
    guard start.isFinite, start >= 0, duration.isFinite, duration > 0, duration <= 10 else {
      throw StudioError("Choose a valid start and a clip length of up to 10 seconds.")
    }
    let files = FileManager.default
    let dir = files.temporaryDirectory.appendingPathComponent("sticker-" + UUID().uuidString)
    try files.createDirectory(
      at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? files.removeItem(at: dir) }
    let webp = dir.appendingPathComponent("sticker.webp")
    let ogg = dir.appendingPathComponent("audio.ogg")
    let source = ["-ss", String(start)] + Self.inputArguments(for: input)
    let effects = timeline.effects(in: duration)
    let finishingFilters = try appearance.filters(in: dir)
    let presets = [
      (15, 512, 70), (12, 384, 58), (10, 320, 46), (8, 256, 36), (6, 192, 26),
    ]
    for (index, preset) in presets.enumerated() {
      let (fps, side, quality) = preset
      try Task.checkCancellation()
      await progress(index == 0 ? "Encoding animation…" :
        "Reducing animation size (attempt \(index + 1) of \(presets.count))…")
      var filters = ["fps=\(fps):start_time=0:round=up"]
      switch framing {
      case .fit:
        filters += [
          "scale=w='if(gte(dar,1),\(side),max(2,2*trunc(\(side)*dar/2)))':h='if(gte(dar,1),max(2,2*trunc(\(side)/dar/2)),\(side))'",
          "setsar=1", "format=yuva420p",
          "pad=\(side):\(side):(ow-iw)/2:(oh-ih)/2:color=black@0",
        ]
      case .fill:
        let aspect = "if(gt(sar,0),sar,1)"
        filters += [
          "format=yuva420p",
          "crop=w='min(iw,max(1,ih/\(aspect)))':h='min(ih,max(1,iw*\(aspect)))':exact=1",
          "scale=\(side):\(side)", "setsar=1",
        ]
      }
      if side != 512 { filters.append("scale=512:512") }
      filters += finishingFilters
      let videoInput = timeline.video ? source : ["-f", "lavfi", "-i", "color=c=black:s=512x512"]
      let videoFilters = timeline.video ? filters : finishingFilters
      try await encode(
        videoInput + (timeline.video ? [] : ["-frames:v", "1"]) + [
          "-t", String(duration), "-map", "0:V:0", "-map_metadata", "-1",
        ] + (videoFilters.isEmpty ? [] : ["-vf", videoFilters.joined(separator: ",")]) + [
          "-an", "-c:v", "libwebp_anim", "-quality",
          String(quality),
          "-compression_level", "4", "-loop", "0", webp.path,
        ], workingDirectory: dir)
      guard let size = try files.attributesOfItem(atPath: webp.path)[.size] as? Int, size > 0,
        size <= 500_000
      else { continue }
      var sticker = try Data(contentsOf: webp)
      var times = try normalize(&sticker, fps: fps)
      if times.isEmpty && (!timeline.video || !effects.isEmpty) {
        sticker = Self.holdFrame(sticker, milliseconds: max(20, Int((duration * 1000).rounded())))
        if sticker.count > 500_000 { continue }
        times = try normalize(&sticker, fps: fps)
      }
      if times.isEmpty && size > 100_000 { continue }
      let ms = times.isEmpty ? Int((1000 / Double(fps)).rounded()) : times.reduce(0, +)
      if !timeline.sourceAudio && effects.isEmpty {
        return RenderedSticker(sticker: sticker, audio: nil, frameTimes: times, durationMs: ms)
      }
      await progress("Matching audio to the animation…")
      let audio = try await renderAudio(source: timeline.sourceAudio ? source : [], effects: effects,
                                        duration: Double(ms) / 1000, allowSilent: allowSilent, to: ogg)
      return RenderedSticker(sticker: sticker, audio: audio, frameTimes: times, durationMs: ms)
    }
    throw StudioError("The sticker could not fit within the size limit. Try a shorter clip or simpler framing.")
  }

  private func renderAudio(source: [String], effects: [TimelineEdits.Effect], duration: Double,
                           allowSilent: Bool, to ogg: URL) async throws -> Data? {
    let opus = ["-t", String(duration), "-map_metadata", "-1", "-vn", "-c:a", "libopus",
                "-ar", "48000", "-ac", "1", "-b:a", "64k", "-application", "audio", ogg.path]
    let sync = "aresample=async=1:first_pts=0,apad"
    do {
      if effects.isEmpty {
        try await encode(source + ["-map", "0:a:0", "-af", sync] + opus)
      } else {
        var inputs: [String] = []
        var filters: [String] = []
        if !source.isEmpty {
          let wav = ogg.deletingLastPathComponent().appendingPathComponent("source.wav")
          do {
            try await encode(source + ["-map", "0:a:0", "-af", sync, "-t", String(duration),
                                       "-ar", "48000", "-ac", "1", "-c:a", "pcm_s16le", wav.path])
            inputs += ["-f", "wav", "-i", wav.path]
            filters.append("[0:a:0]anull[a0]")
          } catch let error as StudioError where error.missingAudio {}
        }
        for effect in effects where effect.start < duration {
          let index = filters.count
          let samples = Int((effect.start * 48_000).rounded())
          let length = min(effect.duration, duration - effect.start)
          inputs += try effect.sound.inputArguments()
          filters.append("[\(index):a:0]aresample=48000:first_pts=0,aformat=channel_layouts=mono,atrim=duration=\(length),adelay=\(samples)S[a\(index)]")
        }
        guard !filters.isEmpty else { return nil }
        let tracks = filters.indices.map { "[a\($0)]" }.joined()
        filters.append("\(tracks)amix=inputs=\(filters.count):dropout_transition=0,apad[mix]")
        try await encode(inputs + ["-filter_complex", filters.joined(separator: ";"), "-map", "[mix]"] + opus)
      }
    } catch let error as StudioError where allowSilent && effects.isEmpty && error.missingAudio {
      return nil
    }
    let audio = try Data(contentsOf: ogg)
    guard audio.starts(with: "OggS".utf8),
      audio.prefix(100).range(of: Data("OpusHead".utf8)) != nil
    else { throw StudioError("FFmpeg did not produce Opus audio.") }
    return audio
  }

  // libwebp emits a static image for identical frames. Give that image an animation duration for sound.
  private static func holdFrame(_ webp: Data, milliseconds: Int) -> Data {
    func littleEndian(_ value: Int, bytes: Int) -> [UInt8] {
      (0..<bytes).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
    }
    func chunk(_ name: String, _ payload: Data) -> Data {
      Data(name.utf8) + Data(littleEndian(payload.count, bytes: 4)) + payload
    }
    let dimension = littleEndian(511, bytes: 3)
    let extended = webp[12...].starts(with: "VP8X".utf8)
    let flags: UInt8 = extended ? webp[20] & 0x10 : 0
    let image = webp.dropFirst(extended ? 30 : 12)
    let canvas = chunk("VP8X", Data([flags | 2, 0, 0, 0] + dimension + dimension))
    let animation = chunk("ANIM", Data(repeating: 0, count: 6))
    let frames = [milliseconds / 2, (milliseconds + 1) / 2].reduce(into: Data()) { result, time in
      let header = Array(repeating: UInt8(0), count: 6) + dimension + dimension
        + littleEndian(time, bytes: 3) + [2]
      result += chunk("ANMF", Data(header) + image)
    }
    let contents = Data("WEBP".utf8) + canvas + animation + frames
    return chunk("RIFF", contents)
  }

  static func validate(_ input: URL) throws {
    guard input.isFileURL, extensions.contains(input.pathExtension.lowercased()),
      try input.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
    else { throw StudioError("Choose an MP4, MOV, M4V, WebM, or GIF file.") }
  }

  static func inputArguments(for input: URL) -> [String] {
    let format = ["gif": "gif", "webm": "matroska"][input.pathExtension.lowercased()] ?? "mov"
    return ["-protocol_whitelist", "file,pipe", "-f", format, "-i", input.path]
  }

  private func normalize(_ data: inout Data, fps: Int) throws -> [Int] {
    guard data.count >= 12, data.starts(with: "RIFF".utf8), data[8..<12].elementsEqual("WEBP".utf8)
    else {
      throw StudioError("Invalid WebP header.")
    }
    var offset = 12
    var times = [Int]()
    while offset < data.count {
      guard offset + 8 <= data.count else { throw StudioError("Truncated WebP header.") }
      let size = (0..<4).reduce(0) { $0 | Int(data[offset + 4 + $1]) << (8 * $1) }
      let next = offset + 8 + size + size % 2
      guard next <= data.count else { throw StudioError("Truncated WebP chunk.") }
      if data[offset..<offset + 4].elementsEqual("ANMF".utf8) {
        guard size >= 16 else { throw StudioError("Invalid WebP frame.") }
        let pos = offset + 20
        let encoded = Int(data[pos]) | Int(data[pos + 1]) << 8 | Int(data[pos + 2]) << 16
        let ms = max(8, encoded == 0 ? Int((1000 / Double(fps)).rounded()) : encoded)
        for i in 0..<3 { data[pos + i] = UInt8(truncatingIfNeeded: ms >> (i * 8)) }
        times.append(ms)
      }
      offset = next
    }
    return times
  }
}
