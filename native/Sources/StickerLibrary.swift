import Foundation
import ImageIO

struct SavedSticker: Codable, Identifiable {
  let id: UUID
  let source: URL
  let date: Date
  let start: Double
  let length: Double
  let framing: Converter.Framing
  let appearance: Converter.Appearance?
  let timeline: TimelineEdits?
  let hasAudio: Bool?
  let frameTimes: [Int]
  let durationMs: Int

  var sourceName: String { source.lastPathComponent }
}

struct StickerLibrary {
  var directory = URL.applicationSupportDirectory
    .appendingPathComponent("WhatStickers/Sticker Library", isDirectory: true)

  func entries() throws -> [SavedSticker] {
    let files = FileManager.default
    try files.createDirectory(at: directory, withIntermediateDirectories: true,
                              attributes: [.posixPermissions: 0o700])
    return try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                        options: .skipsHiddenFiles).compactMap { folder in
      guard let id = UUID(uuidString: folder.lastPathComponent),
        let data = try? Data(contentsOf: folder.appendingPathComponent("sticker.json")),
        let entry = try? JSONDecoder().decode(SavedSticker.self, from: data), entry.id == id,
        (1...11_000).contains(entry.durationMs)
      else { return nil }
      return entry
    }.sorted { $0.date > $1.date }
  }

  func save(_ media: RenderedSticker, source: URL, start: Double, length: Double,
            framing: Converter.Framing, appearance: Converter.Appearance,
            timeline: TimelineEdits = TimelineEdits()) throws -> SavedSticker {
    let entry = SavedSticker(id: UUID(), source: source, date: .now, start: start, length: length,
                             framing: framing, appearance: appearance, timeline: timeline,
                             hasAudio: media.audio != nil,
                             frameTimes: media.frameTimes,
                             durationMs: media.durationMs)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
    try withStickerStaging(in: directory) { staging in
      try media.writeFiles(to: staging)
      try JSONEncoder().encode(entry).write(to: staging.appendingPathComponent("sticker.json"))
      try publishSticker(staging, to: folder(for: entry))
    }
    return entry
  }

  func media(for entry: SavedSticker) throws -> RenderedSticker {
    let folder = folder(for: entry)
    let audio = entry.hasAudio == false ? nil : try Data(contentsOf: folder.appendingPathComponent("audio.ogg"))
    return try RenderedSticker(sticker: Data(contentsOf: folder.appendingPathComponent("sticker.webp")),
                               audio: audio,
                               frameTimes: entry.frameTimes, durationMs: entry.durationMs)
  }

  func thumbnail(for entry: SavedSticker) -> CGImage? {
    let url = folder(for: entry).appendingPathComponent("sticker.webp")
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(source, 0, [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceThumbnailMaxPixelSize: 96,
    ] as CFDictionary)
  }

  func remove(_ entry: SavedSticker) throws {
    try FileManager.default.trashItem(at: folder(for: entry), resultingItemURL: nil)
  }

  private func folder(for entry: SavedSticker) -> URL {
    directory.appendingPathComponent(entry.id.uuidString, isDirectory: true)
  }
}
