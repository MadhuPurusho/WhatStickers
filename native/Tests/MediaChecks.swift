import AVFoundation
import Foundation

@main struct MediaChecks {
  static func main() async throws {
    let base = URL(fileURLWithPath: CommandLine.arguments[1])
    let ffmpeg = URL(fileURLWithPath: CommandLine.arguments[2])
    let encoder = Converter(ffmpeg: ffmpeg)
    let source = base.appendingPathComponent("input.mp4")
    let silent = base.appendingPathComponent("silent.mp4")
    try await encoder.encode([
      "-f", "lavfi", "-i", "testsrc2=size=320x240:rate=24", "-f", "lavfi", "-i",
      "sine=frequency=440:sample_rate=48000", "-t", "10.5", "-c:v", "mpeg4", "-c:a", "aac",
      source.path,
    ])
    let full = try await encoder.convert(source)
    precondition(
      full.durationMs == 10_000 && full.sticker.count <= 500_000 && !full.frameTimes.isEmpty)
    let tail = try await encoder.convert(source, start: 9.5, duration: 4)
    precondition(abs(tail.durationMs - 1000) <= 67)
    let preview = try await PreviewAssets.make(full, converter: encoder)
    precondition(preview.frames.count == full.frameTimes.count)
    precondition(preview.frames.allSatisfy { $0.width == 512 && $0.height == 512 })
    precondition(preview.levels.count == 36 && preview.levels.contains { $0 > 0 })
    precondition(preview.frame(at: 0) === preview.frames.first)
    precondition(preview.frame(at: 10) === preview.frames.last)
    let player = try AVAudioPlayer(data: preview.wave)
    precondition(abs(player.duration - 10) < 0.025)
    let dest = base.appendingPathComponent("export")
    try full.export(to: dest)
    do {
      try tail.export(to: dest)
      fatalError("Overwrote an export")
    } catch let error as POSIXError { precondition(error.code == .EEXIST) }
    let written = try Data(contentsOf: dest.appendingPathComponent("sticker.webp"))
    precondition(written == full.sticker)
    try await encoder.encode(["-i", source.path, "-t", "0.5", "-an", "-c:v", "copy", silent.path])
    do {
      _ = try await encoder.convert(silent)
      fatalError("Accepted silent clip")
    } catch let error as StudioError { precondition(error.message.contains("audio track")) }
    let task = Task { try await encoder.convert(source) }
    try await Task.sleep(for: .milliseconds(50))
    task.cancel()
    do {
      _ = try await task.value
      fatalError("Ignored cancellation")
    } catch is CancellationError {}
    print("Native media checks passed.")
  }
}
