import AVKit
import Combine
import SwiftUI

@main
struct WhatStickers: App {
  @StateObject private var studio = StudioModel()

  var body: some Scene {
    Window("WhatStickers", id: "studio") {
      StudioView(studio: studio)
        .onOpenURL { studio.load($0) }
    }
    .defaultSize(width: 1010, height: 680)
  }
}

private struct StudioView: View {
  @ObservedObject var studio: StudioModel
  private let timer = Timer.publish(every: 1 / 30, on: .main, in: .common).autoconnect()
  private let green = Color(red: 0.10, green: 0.43, blue: 0.34)

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack {
        Text("WhatStickers").font(.largeTitle.bold())
        Spacer()
        Label(
          studio.linked ? "WhatsApp linked" : "WhatsApp unlinked",
          systemImage: studio.linked ? "checkmark.circle.fill" : "circle"
        )
        .foregroundStyle(studio.linked ? green : .secondary)
        Menu("WhatsApp") {
          Button(studio.linked ? "Check connection" : "Link device") { studio.connect(send: false) }
          if studio.linked {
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
    .onChange(of: studio.start) { _, _ in
      studio.trimChanged()
      studio.seekOriginal()
    }
    .onChange(of: studio.length) { _, _ in studio.trimChanged() }
    .onChange(of: studio.view) { _, _ in studio.modeChanged() }
    .onReceive(timer) { _ in studio.playbackTick() }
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
        } else {
          Label("Drop an MP4 or MOV here", systemImage: "film").font(.headline)
        }
        Button(studio.source == nil ? "Choose a video…" : "Replace video…") { studio.choose() }
          .disabled(studio.busy)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(14)
      .background(green.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))

      VStack(alignment: .leading, spacing: 10) {
        HStack {
          timeField("Start", value: $studio.start)
          timeField("Length", value: $studio.length)
        }
        Slider(value: $studio.start, in: 0...max(0.001, studio.sourceDuration - 0.02)) {
          Text("Start position")
        }.labelsHidden()
        Text("Up to 10 seconds").font(.caption).foregroundStyle(.secondary)
        Button("Create sticker", action: studio.render)
          .buttonStyle(.borderedProminent).tint(green)
          .controlSize(.large)
      }
      .disabled(studio.source == nil || studio.busy)
      Spacer(minLength: 0)
    }
    .padding(18)
    .frame(maxHeight: .infinity)
    .background(.background, in: RoundedRectangle(cornerRadius: 14))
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

  private var preview: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text("Preview").font(.title3.bold())
        Spacer()
        Picker("Preview", selection: $studio.view) {
          Text("Original").tag(StudioModel.PreviewMode.original)
          Text("Sticker").tag(StudioModel.PreviewMode.sticker)
        }
        .pickerStyle(.segmented).labelsHidden()
        .frame(width: 165)
        .disabled(studio.preview == nil)
      }
      ZStack {
        RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.88))
        if studio.view == .sticker, let assets = studio.preview {
          Image(decorative: assets.frame(at: studio.position), scale: 1)
            .resizable().scaledToFit().padding(8)
            .accessibilityLabel("Sticker animation")
        } else if let player = studio.original {
          OriginalPlayer(player: player)
        } else {
          Label("No video selected", systemImage: "play.rectangle").foregroundStyle(
            .white.opacity(0.65))
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: 10))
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
          Button(studio.muted ? "Unmute" : "Mute") { studio.muted.toggle() }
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
        Button("Export files…", action: studio.export)
        Button("Send to myself") { studio.connect(send: true) }
          .buttonStyle(.borderedProminent).tint(green)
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

// Use AVKit's AppKit view directly. The SwiftUI VideoPlayer overlay can abort
// while loading its view metadata on macOS 27.
private struct OriginalPlayer: NSViewRepresentable {
  let player: AVPlayer

  func makeNSView(context: Context) -> AVPlayerView {
    let view = AVPlayerView()
    view.controlsStyle = .inline
    view.player = player
    return view
  }

  func updateNSView(_ view: AVPlayerView, context: Context) {
    if view.player !== player { view.player = player }
  }
}
