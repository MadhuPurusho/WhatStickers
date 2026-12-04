import AVKit
import SwiftUI

@main
struct WhatStickers: App {
  static let timelineWindow = "timeline"
  @StateObject private var studio = StudioModel()

  var body: some Scene {
    Window("WhatStickers", id: "studio") {
      StudioView(studio: studio)
    }
    .defaultSize(width: 1010, height: 680)

    Window("Timeline Editor", id: Self.timelineWindow) {
      TimelineEditor(studio: studio)
    }
    .defaultSize(width: 960, height: 740)
  }
}

private struct StudioView: View {
  @ObservedObject var studio: StudioModel
  @StateObject private var batch = StickerBatch()
  @State private var tool: StudioTool?
  @Environment(\.openWindow) private var openWindow
  private let green = Color(red: 0.10, green: 0.43, blue: 0.34)

  enum StudioTool: String, Identifiable {
    case library, batch, export, appearance
    var id: String { rawValue }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack {
        Text("WhatStickers").font(.largeTitle.bold())
        Spacer()
        Button("Library") { tool = .library }.disabled(studio.busy)
        Button("Batch") { tool = .batch }.disabled(studio.busy)
        Label(
          studio.link.label,
          systemImage: studio.link == .linked ? "checkmark.circle.fill" : "circle"
        )
        .foregroundStyle(studio.link == .linked ? Color.green : studio.link == .expired ? .red : .secondary)
        Menu("WhatsApp") {
          if studio.link == .unlinked {
            Button("Link device") { studio.connect(send: false) }
          }
          if studio.link == .linked {
            Button("Check connection", action: studio.checkConnection)
          }
          if studio.link != .unlinked {
            Button("Clear saved link", role: .destructive) { studio.confirmClear = true }
          }
        }
        .disabled(studio.busy)
      }

      HStack(alignment: .top, spacing: 16) {
        editor.frame(width: 270)
        preview.frame(maxWidth: .infinity)
      }
      HStack {
        if studio.busy { ProgressView().controlSize(.small) }
        Text(studio.status).foregroundStyle(studio.failed ? Color.red : .secondary)
          .textSelection(.enabled)
        Spacer()
        if studio.busy { Button("Cancel") { studio.cancel() }.keyboardShortcut(.cancelAction) }
        if let url = studio.exportURL {
          Button("Show files") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
      }
    }
    .padding(24)
    .frame(minWidth: 760, minHeight: 640)
    .background(Color(nsColor: .windowBackgroundColor))
    .overlay {
      if studio.dropTarget && !studio.busy {
        RoundedRectangle(cornerRadius: 12)
          .strokeBorder(green, style: StrokeStyle(lineWidth: 3, dash: [8]))
          .padding(8).allowsHitTesting(false)
      }
    }
    .dropDestination(for: URL.self) { urls, _ in
      guard !studio.busy, urls.count == 1, let url = urls.first, url.isFileURL else { return false }
      studio.load(url)
      return true
    } isTargeted: {
      studio.dropTarget = $0
    }
    .task { await studio.refreshLink() }
    .onOpenURL { if tool == nil { studio.load($0) } }
    .sheet(item: $tool) { tool in
      switch tool {
      case .library: LibraryView(studio: studio)
      case .batch: BatchView(batch: batch, converter: studio.converter)
      case .appearance: AppearanceEditor(appearance: studio.appearance, save: studio.setAppearance)
      case .export:
        ExportOptions(name: RenderedSticker.exportName(for: studio.outputSourceName ?? ""),
                      directory: studio.source?.deletingLastPathComponent(), save: studio.export)
      }
    }
    .sheet(
      isPresented: Binding(
        get: { studio.qr != nil }, set: { if !$0, studio.qr != nil { studio.cancel() } })
    ) {
      VStack(alignment: .leading, spacing: 16) {
        Text("Link WhatsApp").font(.title2.bold())
        Text("On your phone, open WhatsApp → Linked devices → Link a device. Scan this code.")
          .frame(width: 310, alignment: .leading)
        if let qr = studio.qr {
          Image(decorative: qr, scale: 1)
            .interpolation(.none).resizable().scaledToFit()
            .frame(width: 280, height: 280).padding(20)
            .background(.white)
            .accessibilityLabel("WhatsApp linking QR code")
        }
        Button("Cancel") { studio.cancel() }.keyboardShortcut(.cancelAction)
      }
      .padding(24)
      .interactiveDismissDisabled()
    }
    .confirmationDialog("Clear the saved WhatsApp link?", isPresented: $studio.confirmClear) {
      Button("Clear saved link", role: .destructive) { studio.clearLink() }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("To remove this device from your account, use Linked devices on your phone.")
    }
  }

  private var editor: some View {
    VStack(alignment: .leading, spacing: 18) {
      Text("Edit clip").font(.title3.bold())
      VStack(alignment: .leading, spacing: 8) {
        if let source = studio.source {
          Label(source.lastPathComponent, systemImage: "film")
            .font(.headline).lineLimit(2)
          Text(seconds(studio.sourceDuration)).foregroundStyle(.secondary)
        } else if let name = studio.outputSourceName {
          Label(name, systemImage: "film").font(.headline).lineLimit(2)
          Text("Original video unavailable").foregroundStyle(.secondary)
        } else {
          Label("Drop a video or GIF here", systemImage: "film").font(.headline)
        }
        HStack {
          Button(studio.source == nil ? "Choose a video…" : "Replace video…") { studio.choose() }
            .disabled(studio.busy)
          Button("Timeline…") { openWindow(id: WhatStickers.timelineWindow) }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(14)
      .background(green.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))

      VStack(alignment: .leading, spacing: 10) {
        ClipTimeFields(studio: studio)
        if let source = studio.sourcePreviewURL {
          TrimTimeline(studio: studio, source: source, tint: green).id(source)
        }
        Text("Up to 10 seconds").font(.caption).foregroundStyle(.secondary)
        Picker("Framing", selection: Binding(get: { studio.framing }, set: studio.setFraming)) {
          ForEach(Converter.Framing.allCases, id: \.self) { framing in
            Text(framing.rawValue).tag(framing)
          }
        }
        .pickerStyle(.segmented)
        Text(studio.framing == .fit ? "Fit adds transparent padding." : "Fill crops to the center.")
          .font(.caption).foregroundStyle(.secondary)
        if !studio.hasTimelineAudio {
          Text("No audio · WebP export").font(.caption).foregroundStyle(.secondary)
        }
        HStack {
          Button("Create sticker", action: studio.render)
            .buttonStyle(.borderedProminent).tint(green)
            .disabled(!studio.canRender)
          Button("Appearance…") { tool = .appearance }
        }
      }
      .disabled(studio.source == nil || studio.busy)
      Spacer(minLength: 0)
    }
    .padding(18)
    .frame(maxHeight: .infinity)
    .background(.background, in: RoundedRectangle(cornerRadius: 14))
  }

  private var preview: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text("Preview").font(.title3.bold())
        Spacer()
        if studio.output != nil {
          Button(studio.savedID == nil ? "Save to Library" : "Saved to Library", action: studio.saveSticker)
            .disabled(studio.source == nil || studio.savedID != nil || studio.busy)
        }
        Picker("Preview", selection: $studio.view) {
          Text("Original").tag(StudioModel.PreviewMode.original)
          Text("Sticker").tag(StudioModel.PreviewMode.sticker)
        }
        .pickerStyle(.segmented).labelsHidden()
        .frame(width: 165)
        .disabled(studio.preview == nil || studio.original == nil)
      }
      GeometryReader { geometry in
        let side = min(geometry.size.width, geometry.size.height)
        ZStack {
          Color.black.opacity(0.88)
          if studio.view == .sticker, let assets = studio.preview {
            Image(decorative: assets.frame(at: studio.position), scale: 1)
              .resizable().scaledToFit()
              .accessibilityLabel("Sticker animation")
          } else if let player = studio.original {
            OriginalPlayer(player: player, framing: studio.framing)
          } else {
            Label("No video selected", systemImage: "play.rectangle").foregroundStyle(
              .white.opacity(0.65))
          }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      .frame(minHeight: 250, maxHeight: .infinity)

      if studio.view == .sticker, let assets = studio.preview {
        HStack(spacing: 12) {
          Button(action: studio.togglePlayback) {
            Image(systemName: studio.playing ? "pause.fill" : "play.fill")
          }.accessibilityLabel(studio.playing ? "Pause sticker" : "Play sticker")
          VStack(spacing: 0) {
            HStack(spacing: 3) {
              ForEach(assets.levels.indices, id: \.self) { index in
                Capsule().fill(green.opacity(0.6))
                  .frame(maxWidth: .infinity)
                  .frame(height: 2 + 17 * assets.levels[index])
              }
            }
            .frame(height: 20).accessibilityHidden(true)
            Slider(
              value: Binding(get: { studio.position }, set: studio.seek),
              in: 0...max(0.001, Double(studio.output?.durationMs ?? 0) / 1000)
            ) {
              Text("Sticker playback position")
            }.labelsHidden()
          }
          Text(seconds(studio.position)).font(.caption.monospacedDigit())
          if studio.output?.audio != nil {
            Button(studio.muted ? "Unmute" : "Mute") { studio.muted.toggle() }
          }
        }
      }

      HStack {
        if let output = studio.output {
          Text(
            "\(seconds(Double(output.durationMs) / 1000)) · \(output.sticker.count / 1000) KB WebP"
          )
          .font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
        Button("Export…") { tool = .export }
        Button(studio.sendFailed ? "Retry send" : "Send to myself") { studio.connect(send: true) }
          .buttonStyle(.borderedProminent).tint(green)
          .disabled(studio.link != .linked || studio.output?.audio == nil)
          .help(studio.link == .linked ? "Send a sound sticker to Message yourself" : "Link WhatsApp from the WhatsApp menu")
      }
      .disabled(studio.output == nil || studio.busy)
    }
    .padding(18)
    .background(.background, in: RoundedRectangle(cornerRadius: 14))
  }

  private func seconds(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(1))) + " s"
  }
}

struct ClipTimeFields: View {
  @ObservedObject var studio: StudioModel

  var body: some View {
    HStack {
      timeField("Start", value: Binding(get: { studio.start }, set: studio.setStart))
      timeField("Length", value: Binding(get: { studio.length }, set: studio.setLength))
    }
  }

  private func timeField(_ name: String, value: Binding<Double>) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(name).font(.subheadline)
      HStack {
        TextField(name, value: value, format: .number.precision(.fractionLength(0...2)))
          .labelsHidden()
        Text("s").foregroundStyle(.secondary)
      }
    }
  }
}

struct TrimTimeline: View {
  @ObservedObject var studio: StudioModel
  let source: URL
  let tint: Color
  @State private var frames = Array<CGImage?>(repeating: nil, count: 6)

  var body: some View {
    VStack(spacing: 4) {
      GeometryReader { geometry in
        let inset = 12.0
        let width = max(1, geometry.size.width - 2 * inset)
        let from = width * studio.start / studio.sourceDuration
        let to = width * studio.end / studio.sourceDuration
        ZStack(alignment: .topLeading) {
          HStack(spacing: 0) {
            ForEach(frames.indices, id: \.self) { index in
              Color.black.opacity(0.15)
                .overlay {
                  if let frame = frames[index] {
                    Image(decorative: frame, scale: 1).resizable().scaledToFill()
                  }
                }
                .frame(width: width / CGFloat(frames.count), height: 36)
                .clipped()
            }
          }
          .clipShape(RoundedRectangle(cornerRadius: 4))
          .offset(x: inset, y: 14)

          Rectangle().fill(.black.opacity(0.55))
            .frame(width: from, height: 36).offset(x: inset, y: 14)
          Rectangle().fill(.black.opacity(0.55))
            .frame(width: width - to, height: 36).offset(x: inset + to, y: 14)
          Rectangle().strokeBorder(tint, lineWidth: 2)
            .frame(width: max(1, to - from), height: 36).offset(x: inset + from, y: 14)

          handle("Clip start", time: studio.start, x: inset + from, y: 13,
                 width: width, inset: inset, move: studio.moveStart)
          handle("Clip end", time: studio.end, x: inset + to, y: 51,
                 width: width, inset: inset) { studio.setLength($0 - studio.start) }
        }
        .coordinateSpace(name: "trim timeline")
      }
      .frame(height: 64)

      HStack {
        Text("\(timestamp(studio.start))–\(timestamp(studio.end)) selected")
        Spacer()
        Text("\(timestamp(studio.sourceDuration)) total")
      }
      .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
    }
    .task {
      let duration = studio.sourceDuration
      let generator = AVAssetImageGenerator(asset: AVURLAsset(url: source))
      generator.appliesPreferredTrackTransform = true
      generator.maximumSize = CGSize(width: 144, height: 96)
      generator.requestedTimeToleranceBefore = .zero
      generator.requestedTimeToleranceAfter = .zero
      for index in frames.indices {
        let time = duration * (Double(index) + 0.5) / Double(frames.count)
        let frame = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600))
        guard !Task.isCancelled else { return }
        frames[index] = frame?.image
      }
    }
  }

  private func handle(
    _ label: String, time: Double, x: CGFloat, y: CGFloat, width: CGFloat, inset: CGFloat,
    move: @escaping (Double) -> Void
  ) -> some View {
    Image(systemName: "line.3.horizontal").font(.system(size: 10, weight: .bold))
      .foregroundStyle(.white)
      .frame(width: 20, height: 18)
      .background(tint, in: RoundedRectangle(cornerRadius: 4))
      .frame(width: 24, height: 26)
      .contentShape(Rectangle())
      .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("trim timeline"))
        .onChanged { gesture in
          let fraction = min(1, max(0, (gesture.location.x - inset) / width))
          move(Double(fraction) * studio.sourceDuration)
        })
      .focusable()
      .onMoveCommand { direction in
        if direction == .left { move(time - 0.1) }
        if direction == .right { move(time + 0.1) }
      }
      .accessibilityLabel(label)
      .accessibilityValue(timestamp(time))
      .accessibilityAdjustableAction { direction in
        switch direction {
        case .increment: move(time + 0.1)
        case .decrement: move(time - 0.1)
        @unknown default: break
        }
      }
      .help(label)
      .position(x: x, y: y)
  }

  private func timestamp(_ time: Double) -> String {
    time.formatted(.number.precision(.fractionLength(2))) + " s"
  }
}

// Use AVKit's AppKit view directly. The SwiftUI VideoPlayer overlay can abort
// while loading its view metadata on macOS 27.
struct OriginalPlayer: NSViewRepresentable {
  let player: AVPlayer
  let framing: Converter.Framing
  var controls = AVPlayerViewControlsStyle.inline

  func makeNSView(context: Context) -> AVPlayerView {
    let view = AVPlayerView()
    view.controlsStyle = controls
    return view
  }

  func updateNSView(_ view: AVPlayerView, context: Context) {
    if view.player !== player { view.player = player }
    view.videoGravity = framing == .fit ? .resizeAspect : .resizeAspectFill
  }
}
