import Foundation

struct SenderEvent: Decodable, Sendable {
  let kind: String
  let value: String?
}

struct WhatsAppHelper {
  let executable: URL

  func run(_ arguments: [String], event: @Sendable (SenderEvent) async -> Void) async throws {
    let job = ChildProcess()
    let pipe = Pipe()
    job.process.standardOutput = pipe
    // The helper reports structured errors on stdout and keeps QR data off stderr.
    job.process.standardError = FileHandle.nullDevice
    try await withTaskCancellationHandler {
      try job.launch(executable, ["--gui"] + arguments)
      let input = pipe.fileHandleForReading
      let decoder = JSONDecoder()
      var buffer = Data()
      var failure: String?
      while true {
        let chunk = input.availableData
        if chunk.isEmpty { break }
        buffer.append(chunk)
        while let newline = buffer.firstIndex(of: 10) {
          if let entry = try? decoder.decode(SenderEvent.self, from: buffer[..<newline]) {
            if entry.kind == "error" {
              failure = entry.value
            } else if !Task.isCancelled {
              await event(entry)
            }
          }
          buffer.removeSubrange(...newline)
        }
      }
      job.process.waitUntilExit()
      try Task.checkCancellation()
      guard job.process.terminationStatus == 0 else {
        throw StudioError(failure ?? "The WhatsApp helper closed unexpectedly.")
      }
    } onCancel: {
      job.stop()
    }
  }
}
