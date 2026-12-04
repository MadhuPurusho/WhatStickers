import Darwin
import Foundation

struct StudioError: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}

struct RenderedSticker {
  let sticker: Data
  let audio: Data
  let frameTimes: [Int]
  let durationMs: Int

  func export(to destination: URL) throws {
    let files = FileManager.default
    let staging = destination.deletingLastPathComponent().appendingPathComponent(
      ".sticker-" + UUID().uuidString)
    try files.createDirectory(
      at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? files.removeItem(at: staging) }
    try sticker.write(to: staging.appendingPathComponent("sticker.webp"))
    try audio.write(to: staging.appendingPathComponent("audio.ogg"))
    guard renamex_np(staging.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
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

  func encode(_ executable: URL, _ args: [String]) throws {
    let errors = Pipe()
    process.standardError = errors
    try launch(executable, ["-hide_banner", "-loglevel", "error", "-nostdin", "-y"] + args)
    let output = errors.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    try Task.checkCancellation()
    guard process.terminationStatus == 0 else {
      let text = String(decoding: output, as: UTF8.self).trimmingCharacters(
        in: .whitespacesAndNewlines)
      throw StudioError(
        text.contains("matches no streams") && text.contains("0:a:0")
          ? "The video needs an audio track." : (text.isEmpty ? "FFmpeg failed." : text))
    }
  }
}

struct Converter {
  let ffmpeg: URL
  func encode(_ args: [String]) async throws {
    let job = ChildProcess()
    try await withTaskCancellationHandler {
      try job.encode(ffmpeg, args)
    } onCancel: {
      job.stop()
    }
  }

  func convert(
    _ input: URL, start: Double = 0, duration: Double = 10,
    progress: @Sendable (String) -> Void = { _ in }
  ) async throws -> RenderedSticker {
    guard ["mp4", "mov"].contains(input.pathExtension.lowercased()),
      try input.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
    else {
      throw StudioError("Choose a regular MP4 or MOV file.")
    }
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
    let source = ["-protocol_whitelist", "file,pipe", "-ss", String(start), "-i", input.path]
    for (fps, side, quality) in [
      (15, 512, 70), (12, 384, 58), (10, 320, 46), (8, 256, 36), (6, 192, 26),
    ] {
      progress(fps == 15 ? "Encoding animation" : "Compressing animation")
      let scale =
        "scale=w='if(gte(dar,1),\(side),max(2,2*trunc(\(side)*dar/2)))':h='if(gte(dar,1),max(2,2*trunc(\(side)/dar/2)),\(side))'"
      let filters = [
        "fps=\(fps):start_time=0:round=up", scale, "setsar=1", "format=yuva420p",
        "pad=512:512:(ow-iw)/2:(oh-ih)/2:color=black@0",
      ]
      try await encode(
        source + [
          "-t", String(duration), "-map", "0:V:0", "-map_metadata", "-1",
          "-vf", filters.joined(separator: ","), "-an", "-c:v", "libwebp_anim", "-quality",
          String(quality),
          "-compression_level", "4", "-loop", "0", webp.path,
        ])
      guard let size = try files.attributesOfItem(atPath: webp.path)[.size] as? Int, size > 0,
        size <= 500_000
      else { continue }
      var sticker = try Data(contentsOf: webp)
      let times = try normalize(&sticker, fps: fps)
      let ms = times.isEmpty ? Int((1000 / Double(fps)).rounded()) : times.reduce(0, +)
      progress("Encoding sound")
      try await encode(
        source + [
          "-t", String(Double(ms) / 1000), "-map", "0:a:0", "-map_metadata", "-1",
          "-vn", "-af", "aresample=async=1:first_pts=0,apad", "-c:a", "libopus", "-ar", "48000",
          "-ac", "1", "-b:a", "64k", "-application", "audio", ogg.path,
        ])
      let audio = try Data(contentsOf: ogg)
      guard audio.starts(with: "OggS".utf8),
        audio.prefix(100).range(of: Data("OpusHead".utf8)) != nil
      else {
        throw StudioError("FFmpeg did not produce Opus audio.")
      }
      return RenderedSticker(sticker: sticker, audio: audio, frameTimes: times, durationMs: ms)
    }
    throw StudioError("The animation could not fit within 500 KB.")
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
