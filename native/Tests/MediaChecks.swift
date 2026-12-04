import AVFoundation
import Foundation

@main struct MediaChecks {
  static func alpha(_ image: CGImage, x: Int, y: Int) -> UInt8 {
    let pixel = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1))!
    let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
      bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    return context.data!.assumingMemoryBound(to: UInt8.self)[3]
  }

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
    precondition(alpha(preview.frames[0], x: 256, y: 0) == 0, "Fit lost its transparent padding")
    precondition(alpha(preview.frames[0], x: 256, y: 256) == 255, "Fit hid the video content")
    let fill = try await encoder.convert(source, duration: 1, framing: .fill)
    let fillPreview = try await PreviewAssets.make(fill, converter: encoder)
    let fillFrame = fillPreview.frames[0]
    precondition(fillFrame.width == 512 && fillFrame.height == 512 && fill.sticker.count <= 500_000)
    precondition(alpha(fillFrame, x: 256, y: 0) == 255, "Fill did not reach the canvas edge")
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
    let appearance = Converter.Appearance(caption: "100% ready: clip's caption",
                                          placement: .top, color: .monochrome)
    let styled = try await encoder.convert(silent, appearance: appearance, allowSilent: true)
    precondition(styled.audio == nil)
    let silentPreview = try await PreviewAssets.make(styled, converter: encoder)
    let silentPlayer = try AVAudioPlayer(data: silentPreview.wave)
    precondition(abs(silentPlayer.duration - Double(styled.durationMs) / 1000) < 0.001)
    precondition(silentPreview.levels.isEmpty)

    let noSourceAudio = try await encoder.convert(source, duration: 1, timeline: .init(sourceAudio: false))
    precondition(noSourceAudio.audio == nil && !noSourceAudio.frameTimes.isEmpty)
    let soundFile = base.appendingPathComponent("effect.wav")
    try await encoder.encode(["-f", "lavfi", "-i", "sine=frequency=620:duration=0.18",
                              "-c:a", "pcm_s16le", soundFile.path])
    let edits = TimelineEdits(video: false, sourceAudio: false, effects: [
      .init(sound: .chime, duration: 0.24, start: 0.40),
      .init(sound: .file(soundFile), duration: 0.18, start: 0.85),
      .init(sound: .file(base.appendingPathComponent("outside.wav")), duration: 0.18, start: 2),
    ])
    let audioOnly = try await encoder.convert(source, duration: 1.2, timeline: edits)
    precondition(audioOnly.durationMs == 1200 && audioOnly.frameTimes == [600, 600])
    let mixedPreview = try await PreviewAssets.make(audioOnly, converter: encoder)
    let mixedPlayer = try AVAudioPlayer(data: mixedPreview.wave)
    precondition(abs(mixedPlayer.duration - 1.2) < 0.025)
    precondition(mixedPreview.frames.count == 2)
    precondition(alpha(mixedPreview.frames[0], x: 20, y: 20) == 255)
    precondition(mixedPreview.levels[0..<10].allSatisfy { $0 < 0.03 })
    precondition(mixedPreview.levels[12..<18].contains { $0 > 0.2 })
    precondition(mixedPreview.levels[26..<30].contains { $0 > 0.2 })
    let withSource = try await encoder.convert(source, start: 1, duration: 1.2,
      timeline: .init(effects: [edits.effects[0], edits.effects[1]]))
    let withSourcePreview = try await PreviewAssets.make(withSource, converter: encoder)
    precondition(withSourcePreview.levels[0] > 0.1)
    let fitStill = try await encoder.convert(silent, duration: 0.14,
      timeline: .init(effects: [.init(sound: .pop, duration: 0.18, start: 0)]))
    precondition(fitStill.audio != nil)

    let library = StickerLibrary(directory: base.appendingPathComponent("library"))
    let saved = try library.save(styled, source: silent, start: 0, length: 0.5,
                                 framing: .fit, appearance: appearance)
    let reopened = try library.entries().first!
    precondition(reopened.id == saved.id && reopened.appearance == appearance)
    let savedMedia = try library.media(for: reopened)
    precondition(savedMedia.sticker == styled.sticker && savedMedia.audio == nil)
    let exported = try savedMedia.export(in: base, name: "export", format: .files)
    precondition(exported.lastPathComponent == "export-2")
    let exportedNames = try FileManager.default.contentsOfDirectory(atPath: exported.path)
    precondition(exportedNames == ["sticker.webp"])
    let savedMix = try library.save(audioOnly, source: source, start: 0, length: 1.2,
                                    framing: .fit, appearance: .init(), timeline: edits)
    let reopenedMix = try library.entries().first { $0.id == savedMix.id }
    precondition(reopenedMix?.timeline == edits)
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
