import Darwin
import Foundation

@main
struct StickerCLI {
  static let usage = "Usage: sticker CLIP.(mp4|mov|m4v|webm|gif) [--export NEW_DIRECTORY]"
  static func run(_ args: [String]) async throws {
    if args == ["--help"] || args == ["-h"] {
      print(usage)
      return
    }
    var paths = [String]()
    var destination: URL?
    var i = 0
    while i < args.count {
      if args[i] == "--export" {
        i += 1
        guard destination == nil, i < args.count, !args[i].isEmpty else { throw StudioError(usage) }
        destination = URL(fileURLWithPath: args[i])
      } else {
        guard !args[i].hasPrefix("-") else { throw StudioError(usage) }
        paths.append(args[i])
      }
      i += 1
    }
    guard paths.count == 1 else { throw StudioError(usage) }
    guard let executable = Bundle.main.executableURL else {
      throw StudioError("Cannot locate the native tools.")
    }
    let directory = executable.resolvingSymlinksInPath().deletingLastPathComponent()
    let ffmpeg =
      ProcessInfo.processInfo.environment["FFMPEG_PATH"].map { URL(fileURLWithPath: $0) }
      ?? directory.appendingPathComponent("ffmpeg")
    let media = try await Converter(ffmpeg: ffmpeg).convert(URL(fileURLWithPath: paths[0]),
                                                           allowSilent: destination != nil)
    try Task.checkCancellation()
    if let destination {
      try media.export(to: destination)
      print("Exported \(media.audio == nil ? "sticker.webp" : "sticker.webp and audio.ogg") to \(destination.path)")
      return
    }
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent(
      "sticker-send-" + UUID().uuidString)
    try media.export(to: temp)
    defer { try? FileManager.default.removeItem(at: temp) }
    let helper = ChildProcess()
    try await withTaskCancellationHandler {
      try helper.launch(directory.appendingPathComponent("sticker-sender"), ["send", temp.path])
      helper.process.waitUntilExit()
      try Task.checkCancellation()
      guard helper.process.terminationStatus == 0 else {
        throw StudioError("WhatsApp sender exited with status \(helper.process.terminationStatus).")
      }
    } onCancel: {
      helper.stop()
    }
  }

  static func main() async {
    umask(0o077)
    signal(SIGINT, SIG_IGN)
    let task = Task { try await run(Array(CommandLine.arguments.dropFirst())) }
    let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
    interrupt.setEventHandler { task.cancel() }
    interrupt.resume()
    defer { interrupt.cancel() }
    do { try await task.value } catch is CancellationError { exit(130) } catch {
      FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
      exit(1)
    }
  }
}
