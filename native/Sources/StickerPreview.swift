import AVFoundation
import Foundation
import ImageIO

struct PreviewAssets: Sendable {
  let wave: Data
  let frames: [CGImage]
  let frameEnds: [Double]
  let levels: [Double]

  static func make(_ media: RenderedSticker, converter: Converter) async throws -> PreviewAssets {
    guard let images = CGImageSourceCreateWithData(media.sticker as CFData, nil) else {
      throw StudioError("The sticker could not be opened for preview.")
    }
    let count = max(1, media.frameTimes.count)
    var frames: [CGImage] = []
    for index in 0..<count {
      try Task.checkCancellation()
      guard let frame = CGImageSourceCreateImageAtIndex(images, index, nil) else {
        throw StudioError("An animation frame could not be decoded.")
      }
      frames.append(frame)
    }
    var end = 0.0
    let times = media.frameTimes.map { ms in
      end += Double(ms) / 1000
      return end
    }

    guard let sound = media.audio else {
      let samples = max(1, media.durationMs * 8)
      let bytes = samples * 2
      var wave = Data()
      func append(_ number: UInt32, bytes: Int) {
        for offset in 0..<bytes { wave.append(UInt8(truncatingIfNeeded: number >> (offset * 8))) }
      }
      wave.append(contentsOf: "RIFF".utf8)
      append(UInt32(bytes + 36), bytes: 4)
      wave.append(contentsOf: "WAVEfmt ".utf8)
      append(16, bytes: 4)
      append(1, bytes: 2)
      append(1, bytes: 2)
      append(8000, bytes: 4)
      append(16000, bytes: 4)
      append(2, bytes: 2)
      append(16, bytes: 2)
      wave.append(contentsOf: "data".utf8)
      append(UInt32(bytes), bytes: 4)
      wave.append(Data(count: bytes))
      return PreviewAssets(wave: wave, frames: frames, frameEnds: times, levels: [])
    }

    let files = FileManager.default
    let dir = files.temporaryDirectory.appendingPathComponent("preview-" + UUID().uuidString)
    try files.createDirectory(
      at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? files.removeItem(at: dir) }
    let ogg = dir.appendingPathComponent("audio.ogg")
    let wav = dir.appendingPathComponent("audio.wav")
    let raw = dir.appendingPathComponent("waveform.raw")
    try sound.write(to: ogg)
    try await converter.encode([
      "-protocol_whitelist", "file,pipe", "-i", ogg.path,
      "-c:a", "pcm_s16le", wav.path, "-c:a", "pcm_s16le", "-f", "s16le", raw.path,
    ])

    let pcm = try Data(contentsOf: raw)
    let bins = 36
    let samples = pcm.count / 2
    let binSize = max(1, (samples + bins - 1) / bins)
    var peaks = Array(repeating: 0, count: bins)
    for index in 0..<samples {
      let offset = index * 2
      let sample = Int16(bitPattern: UInt16(pcm[offset]) | UInt16(pcm[offset + 1]) << 8)
      peaks[index / binSize] = max(peaks[index / binSize], abs(Int(sample)))
    }
    let scale = Double(max(3277, peaks.max() ?? 0))
    return PreviewAssets(
      wave: try Data(contentsOf: wav), frames: frames, frameEnds: times,
      levels: peaks.map { Double($0) / scale })
  }

  func frame(at position: Double) -> CGImage {
    frames[frameEnds.firstIndex(where: { position < $0 }) ?? frames.count - 1]
  }
}
