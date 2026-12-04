import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class StickerBatch: ObservableObject {
  struct Item: Identifiable {
    let id = UUID()
    let input: URL
    var state = State.queued

    enum State: Equatable {
      case queued, working(String), skipped, failed(String), finished(URL)
    }
  }

  @Published private(set) var items: [Item] = []
  @Published private(set) var running = false
  @Published var directory: URL?
  @Published var framing = Converter.Framing.fit
  private var runner: Task<Void, Never>?
  private var active: Task<URL, Error>?

  var hasQueuedItems: Bool { items.contains { $0.state == .queued } }

  func add(_ urls: [URL]) {
    var existing = Set(items.map(\.input))
    for input in urls.map(\.standardizedFileURL) where existing.insert(input).inserted {
      items.append(Item(input: input))
    }
  }

  func start(using converter: Converter) {
    guard !running, let directory, hasQueuedItems else { return }
    running = true
    let framing = self.framing
    runner = Task {
      defer {
        active = nil
        runner = nil
        running = false
      }
      while !Task.isCancelled, let index = items.firstIndex(where: { $0.state == .queued }) {
        let input = items[index].input
        items[index].state = .working("Opening video…")
        let task = Task {
          let media = try await converter.convert(input, framing: framing, allowSilent: true) { @MainActor step in
            if !Task.isCancelled { self.items[index].state = .working(step) }
          }
          try Task.checkCancellation()
          items[index].state = .working("Exporting files…")
          return try media.export(in: directory,
                                  name: RenderedSticker.exportName(for: input.lastPathComponent),
                                  format: .files)
        }
        active = task
        do {
          items[index].state = .finished(try await task.value)
        } catch {
          if task.isCancelled {
            items[index].state = Task.isCancelled ? .queued : .skipped
          } else {
            items[index].state = .failed(error.localizedDescription)
          }
        }
        active = nil
      }
    }
  }

  func skip(_ id: UUID) {
    guard let index = items.firstIndex(where: { $0.id == id }) else { return }
    switch items[index].state {
    case .working:
      items[index].state = .working("Skipping…")
      active?.cancel()
    case .queued: items[index].state = .skipped
    default: break
    }
  }

  func retry(_ id: UUID) {
    guard let index = items.firstIndex(where: { $0.id == id }) else { return }
    switch items[index].state {
    case .failed, .skipped: items[index].state = .queued
    default: break
    }
  }

  func stop() {
    runner?.cancel()
    active?.cancel()
  }

  func clear() {
    if !running { items.removeAll() }
  }
}

struct BatchView: View {
  @ObservedObject var batch: StickerBatch
  let converter: Converter
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Batch creation").font(.title2.bold())
      Text("Create stickers from the first 10 seconds of each video.")
        .foregroundStyle(.secondary)
      HStack {
        Button("Add videos…", action: addVideos)
        Button("Choose output folder…") {
          chooseOutputFolder(from: batch.directory) { batch.directory = $0 }
        }
        Spacer()
        Picker("Framing", selection: $batch.framing) {
          ForEach(Converter.Framing.allCases, id: \.self) { framing in
            Text(framing.rawValue).tag(framing)
          }
        }
        .fixedSize()
      }
      .disabled(batch.running)
      if let directory = batch.directory {
        Text(directory.path).font(.caption).foregroundStyle(.secondary)
          .lineLimit(1).truncationMode(.middle).help(directory.path)
      }
      if batch.items.isEmpty {
        Text("Add videos or GIFs to start a batch.")
          .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        List(batch.items) { item in
          HStack {
            VStack(alignment: .leading, spacing: 3) {
              Text(item.input.lastPathComponent).lineLimit(1).help(item.input.path)
              itemStatus(item.state)
            }
            Spacer()
            switch item.state {
            case .queued, .working:
              Button("Skip") { batch.skip(item.id) }.accessibilityLabel("Skip \(item.input.lastPathComponent)")
            case .failed, .skipped:
              Button("Retry") { batch.retry(item.id) }.accessibilityLabel("Retry \(item.input.lastPathComponent)")
            case let .finished(url):
              Button("Show files") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
          }
          .padding(.vertical, 3)
        }
      }
      HStack {
        Button("Clear queue", action: batch.clear).disabled(batch.running || batch.items.isEmpty)
        Spacer()
        Button("Done") { dismiss() }.disabled(batch.running)
        if batch.running {
          Button("Stop batch", action: batch.stop)
        } else {
          Button("Start batch") { batch.start(using: converter) }
            .buttonStyle(.borderedProminent)
            .disabled(batch.directory == nil || !batch.hasQueuedItems)
        }
      }
    }
    .padding(24)
    .frame(width: 580, height: 420)
    .interactiveDismissDisabled(batch.running)
  }

  @ViewBuilder
  private func itemStatus(_ state: StickerBatch.Item.State) -> some View {
    switch state {
    case .queued: Text("Queued").font(.caption).foregroundStyle(.secondary)
    case let .working(message):
      HStack {
        ProgressView().controlSize(.small)
        Text(message).font(.caption).foregroundStyle(.secondary)
      }
    case .skipped: Text("Skipped").font(.caption).foregroundStyle(.secondary)
    case let .failed(message):
      Text(message).font(.caption).foregroundStyle(.red).lineLimit(3).help(message)
    case let .finished(url):
      Text("Exported to \(url.lastPathComponent)").font(.caption).foregroundStyle(.secondary)
    }
  }

  private func addVideos() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = StudioModel.videoTypes
    panel.allowsMultipleSelection = true
    panel.begin { if $0 == .OK { batch.add(panel.urls) } }
  }
}
