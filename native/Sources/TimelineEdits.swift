import Foundation

struct TimelineEdits: Codable, Equatable {
  var video = true
  var sourceAudio = true
  var effects: [Effect] = []

  struct Effect: Codable, Equatable, Identifiable {
    var id = UUID()
    let sound: Sound
    let duration: Double
    var start: Double
  }

  enum Sound: Codable, Equatable {
    case pop, chime, sweep, file(URL)

    static let builtIn: [Sound] = [.pop, .chime, .sweep]
    static let fileFormats = ["wav": "wav", "mp3": "mp3", "m4a": "mov"]

    var name: String {
      switch self {
      case .pop: return "Pop"
      case .chime: return "Chime"
      case .sweep: return "Sweep"
      case .file(let url): return url.lastPathComponent
      }
    }

    var duration: Double {
      switch self {
      case .pop: return 0.18
      case .chime: return 0.85
      case .sweep: return 0.6
      case .file: return 0
      }
    }

    func inputArguments() throws -> [String] {
      let expression: String
      switch self {
      case .pop: expression = "0.55*sin(2*PI*(330*t-500*t*t))*exp(-35*t)"
      case .chime: expression = "(0.33*sin(2*PI*880*t)+0.12*sin(2*PI*1320*t))*exp(-5*t)"
      case .sweep: expression = "0.45*sin(2*PI*(180*t+950*t*t))*sin(PI*t/0.6)^2"
      case .file(let url):
        guard url.isFileURL, let format = Self.fileFormats[url.pathExtension.lowercased()],
          (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        else { throw StudioError("Couldn't open \(name). Locate the file or remove it from the timeline.") }
        return ["-protocol_whitelist", "file,pipe", "-f", format, "-i", url.path]
      }
      return ["-f", "lavfi", "-i", "aevalsrc=\(expression):s=48000:d=\(duration)"]
    }
  }

  func effects(in length: Double) -> [Effect] {
    effects.filter { $0.start >= 0 && $0.start < length && $0.duration.isFinite && $0.duration > 0 }
  }
}
