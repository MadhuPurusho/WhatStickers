import AVKit
import SwiftUI

struct TimelineEditor: View {
  @ObservedObject var studio: StudioModel
  @State private var cursor = 0.0
  @State private var player: AVPlayer?
  private let tint = Color(red: 0.10, green: 0.43, blue: 0.34)
  private let labelWidth = 104.0
  private let actionWidth = 78.0

  private var cursorLimit: Double { max(0, studio.length - 0.01) }
  private var playhead: Double { studio.preview == nil ? cursor : min(studio.position, studio.length) }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Label(studio.source?.lastPathComponent ?? "Timeline Editor", systemImage: "film")
          .font(.title3.bold()).lineLimit(1)
        Spacer()
        Button(studio.source == nil ? "Choose a video…" : "Replace video…", action: studio.choose)
          .disabled(studio.busy)
        Button("Create & Preview", action: studio.render)
          .buttonStyle(.borderedProminent).tint(tint).disabled(!studio.canRender)
      }

      if let source = studio.sourcePreviewURL {
        HStack(alignment: .center, spacing: 20) {
          canvas.frame(width: 216, height: 216)
          VStack(alignment: .leading, spacing: 12) {
            Text("Source range").font(.headline)
            ClipTimeFields(studio: studio)
            TrimTimeline(studio: studio, source: source, tint: tint).id(source)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .disabled(studio.busy)
        }

        Divider()

        HStack {
          Text("Sticker timeline").font(.headline)
          Spacer()
          Menu {
            ForEach(TimelineEdits.Sound.builtIn, id: \.name) { sound in
              Button(sound.name) { studio.addEffect(sound, at: playhead) }
            }
            Divider()
            Button("Import audio file…") { studio.importEffect(at: playhead) }
          } label: {
            Label("Add sound effect", systemImage: "plus")
          }
        }
        .disabled(studio.busy)
        transport
        tracks
          .disabled(studio.busy)
      } else {
        ContentUnavailableView("Choose a video or GIF", systemImage: "film.stack",
                               description: Text("Open a clip to edit its video and audio tracks."))
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }

      HStack {
        if studio.busy { ProgressView().controlSize(.small) }
        Text(studio.status).foregroundStyle(studio.failed ? Color.red : .secondary)
          .textSelection(.enabled)
        Spacer()
        if studio.busy { Button("Cancel", action: studio.cancel).keyboardShortcut(.cancelAction) }
      }
    }
    .padding(20)
    .frame(minWidth: 750, minHeight: 650)
    .task(id: studio.sourcePreviewURL) {
      cursor = 0
      player = studio.sourcePreviewURL.map { AVPlayer(url: $0) }
      player?.isMuted = true
      updateSourceFrame()
    }
    .onAppear { studio.original?.pause() }
    .onChange(of: studio.start) { _, _ in updateSourceFrame() }
    .onChange(of: studio.length) { _, _ in
      cursor = min(cursor, studio.length)
      updateSourceFrame()
    }
    .onChange(of: studio.position) { _, time in
      if studio.preview != nil { cursor = min(time, studio.length) }
    }
  }

  private var canvas: some View {
    ZStack {
      Color.black
      if let assets = studio.preview {
        Image(decorative: assets.frame(at: studio.position), scale: 1).resizable().scaledToFit()
          .accessibilityLabel("Rendered sticker preview")
      } else if studio.timeline.video, let player {
        OriginalPlayer(player: player, framing: studio.framing, controls: .none)
          .allowsHitTesting(false)
      }
    }
    .clipShape(RoundedRectangle(cornerRadius: 10))
  }

  private var transport: some View {
    HStack(spacing: 10) {
      Button {
        studio.view = .sticker
        studio.togglePlayback()
      } label: {
        Image(systemName: studio.playing ? "pause.fill" : "play.fill")
      }
      .accessibilityLabel(studio.playing ? "Pause sticker" : "Play sticker")
      .disabled(studio.preview == nil || studio.busy)
      .help(studio.preview == nil ? "Create the sticker to play the mixed preview" : "Play or pause the sticker")
      .frame(width: labelWidth, alignment: .leading)

      Slider(value: Binding(get: { playhead }, set: movePlayhead),
             in: 0...max(0.001, studio.length)) { Text("Timeline playhead") }
        .labelsHidden().tint(tint).disabled(studio.busy)
      Text("\(time(playhead)) / \(time(studio.length)) s")
        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        .frame(width: actionWidth, alignment: .trailing)
    }
  }

  private var tracks: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 5) {
        track("Video", icon: "film", active: studio.timeline.video,
              title: studio.source?.lastPathComponent ?? "", empty: "Black canvas", color: .teal) {
          edit { $0.video.toggle() }
        }
        track("Source audio", icon: "waveform", active: studio.sourceHasAudio && studio.timeline.sourceAudio,
              title: "Original audio", empty: studio.sourceHasAudio ? "Removed" : "No audio in source",
              color: .blue, available: studio.sourceHasAudio) {
          edit { $0.sourceAudio.toggle() }
        }
        ForEach(studio.timeline.effects) { effect in
          HStack(spacing: 10) {
            HStack(spacing: 5) {
              Image(systemName: "music.note").foregroundStyle(.secondary)
              TextField("\(effect.sound.name) start in seconds", value: Binding(get: { effect.start }, set: {
                moveEffect(effect, to: $0)
              }), format: .number.precision(.fractionLength(2)))
              .labelsHidden().monospacedDigit()
              Text("s").foregroundStyle(.secondary)
            }
            .frame(width: labelWidth, alignment: .leading)
            GeometryReader { geometry in
              let scale = geometry.size.width / max(0.001, studio.length)
              let clipWidth = min(effect.duration, studio.length - effect.start) * scale
              ZStack(alignment: .leading) {
                laneBackground
                if clipWidth > 0 {
                  EffectBlock(effect: effect, scale: scale, width: clipWidth,
                              latestStart: cursorLimit, move: { moveEffect(effect, to: $0) })
                } else {
                  Text("\(effect.sound.name) · Outside clip").font(.caption)
                    .foregroundStyle(.secondary).lineLimit(1).padding(.horizontal, 8)
                }
              }
              .clipped()
              .overlay(alignment: .leading) { playheadLine(width: geometry.size.width) }
            }
            trackButton("Remove", label: "Remove \(effect.sound.name)") {
              edit { $0.effects.removeAll { $0.id == effect.id } }
            }
          }
          .frame(height: 34)
        }
      }
      .padding(.vertical, 2)
    }
    .frame(minHeight: 100, maxHeight: .infinity)
  }

  private var laneBackground: some View {
    RoundedRectangle(cornerRadius: 5).fill(.quaternary.opacity(0.6))
  }

  private func track(_ name: String, icon: String, active: Bool, title: String, empty: String,
                     color: Color, available: Bool = true, toggle: @escaping () -> Void) -> some View {
    HStack(spacing: 10) {
      Label(name, systemImage: icon).font(.subheadline).frame(width: labelWidth, alignment: .leading)
      GeometryReader { geometry in
        ZStack(alignment: .leading) {
          if active { RoundedRectangle(cornerRadius: 5).fill(color.opacity(0.22)) }
          else { laneBackground }
          Text(active ? title : empty).font(.caption).lineLimit(1).padding(.horizontal, 8)
            .foregroundStyle(active ? .primary : .secondary)
        }
        .overlay(alignment: .leading) { playheadLine(width: geometry.size.width) }
      }
      if available {
        trackButton(active ? "Remove" : "Restore", label: "\(active ? "Remove" : "Restore") \(name)", action: toggle)
      } else {
        Color.clear.frame(width: actionWidth)
      }
    }
    .frame(height: 34)
  }

  private func trackButton(_ title: String, label: String, action: @escaping () -> Void) -> some View {
    Button(title, action: action).controlSize(.small).frame(width: actionWidth)
      .accessibilityLabel(label)
  }

  private func playheadLine(width: Double) -> some View {
    Rectangle().fill(Color.primary.opacity(0.55)).frame(width: 1)
      .offset(x: max(0, width - 1) * playhead / max(0.001, studio.length))
      .allowsHitTesting(false).accessibilityHidden(true)
  }

  private func edit(_ change: (inout TimelineEdits) -> Void) {
    var timeline = studio.timeline
    change(&timeline)
    studio.setTimeline(timeline)
    updateSourceFrame()
  }

  private func moveEffect(_ effect: TimelineEdits.Effect, to position: Double) {
    guard position.isFinite else { return }
    edit { timeline in
      if let index = timeline.effects.firstIndex(where: { $0.id == effect.id }) {
        timeline.effects[index].start = min(max(0, position), cursorLimit)
      }
    }
  }

  private func movePlayhead(_ time: Double) {
    cursor = time
    if studio.preview != nil { studio.seek(time) }
    updateSourceFrame()
  }

  private func updateSourceFrame() {
    let time = min(studio.start + cursor, max(0, studio.end - 0.01))
    player?.seek(to: CMTime(seconds: time, preferredTimescale: 600),
                 toleranceBefore: .zero, toleranceAfter: .zero)
  }

  private func time(_ seconds: Double) -> String {
    seconds.formatted(.number.precision(.fractionLength(2)))
  }
}

private struct EffectBlock: View {
  let effect: TimelineEdits.Effect
  let scale: Double
  let width: Double
  let latestStart: Double
  let move: (Double) -> Void
  @GestureState private var translation = 0.0

  var body: some View {
    RoundedRectangle(cornerRadius: 5).fill(Color.purple.opacity(0.30))
      .overlay(alignment: .leading) {
        Text(effect.sound.name).font(.caption.weight(.medium)).lineLimit(1).padding(.horizontal, 7)
      }
      .frame(width: max(1, width)).clipped()
      .offset(x: min(latestStart, max(0, effect.start + translation / max(1, scale))) * scale)
      .gesture(DragGesture(coordinateSpace: .global)
        .updating($translation) { gesture, state, _ in state = gesture.translation.width }
        .onEnded { move(effect.start + $0.translation.width / max(1, scale)) })
      .accessibilityLabel("\(effect.sound.name) sound effect")
      .help("Drag to move \(effect.sound.name)")
  }
}
