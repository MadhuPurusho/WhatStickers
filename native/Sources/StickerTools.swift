import SwiftUI

@MainActor
func chooseOutputFolder(from directory: URL?, selection: @escaping (URL) -> Void) {
  let panel = NSOpenPanel()
  panel.message = "Choose a folder for your sticker exports."
  panel.prompt = "Choose Folder"
  panel.canChooseFiles = false
  panel.canChooseDirectories = true
  panel.canCreateDirectories = true
  panel.directoryURL = directory
  panel.begin { if $0 == .OK, let url = panel.url { selection(url) } }
}

struct ExportOptions: View {
  @Environment(\.dismiss) private var dismiss
  @State var name: String
  @State var directory: URL?
  @State private var format = RenderedSticker.ExportFormat.files
  let save: (URL, String, RenderedSticker.ExportFormat) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Export sticker").font(.title2.bold())
      TextField("Name", text: $name)
      Picker("Format", selection: $format) {
        ForEach(RenderedSticker.ExportFormat.allCases, id: \.self) { format in
          Text(format.rawValue).tag(format)
        }
      }
      HStack {
        Text(directory?.path ?? "No output folder selected")
          .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
          .help(directory?.path ?? "")
        Spacer()
        Button("Choose Folder…") { chooseOutputFolder(from: directory) { directory = $0 } }
      }
      HStack {
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Export") {
          guard let directory else { return }
          dismiss()
          save(directory, name, format)
        }
        .keyboardShortcut(.defaultAction)
        .disabled(directory == nil || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }
    .padding(24)
    .frame(width: 460)
  }
}

struct AppearanceEditor: View {
  @Environment(\.dismiss) private var dismiss
  @State var appearance: Converter.Appearance
  let save: (Converter.Appearance) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Sticker appearance").font(.title2.bold())
      TextField("Caption", text: $appearance.caption)
        .onChange(of: appearance.caption) { _, caption in
          if caption.count > 42 { appearance.caption = String(caption.prefix(42)) }
        }
      Picker("Caption position", selection: $appearance.placement) {
        ForEach(Converter.Appearance.Placement.allCases, id: \.self) { position in
          Text(position.rawValue).tag(position)
        }
      }
      .disabled(appearance.caption.isEmpty)
      Picker("Color", selection: $appearance.color) {
        ForEach(Converter.Appearance.Color.allCases, id: \.self) { color in
          Text(color.rawValue).tag(color)
        }
      }
      Text("Create the sticker to preview these changes.")
        .font(.caption).foregroundStyle(.secondary)
      HStack {
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Apply") {
          save(appearance)
          dismiss()
        }.keyboardShortcut(.defaultAction)
      }
    }
    .padding(24)
    .frame(width: 370)
  }
}

struct LibraryView: View {
  @ObservedObject var studio: StudioModel
  @Environment(\.dismiss) private var dismiss
  @State private var entries: [SavedSticker] = []
  @State private var toRemove: SavedSticker?
  @State private var error: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Sticker library").font(.title2.bold())
      if entries.isEmpty {
        Text("Save a sticker to find it here later.")
          .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        List(entries) { entry in
          HStack(spacing: 12) {
            ZStack {
              RoundedRectangle(cornerRadius: 6).fill(.quaternary)
              if let thumbnail = studio.library.thumbnail(for: entry) {
                Image(decorative: thumbnail, scale: 1).resizable().scaledToFit()
              } else {
                Image(systemName: "film").foregroundStyle(.secondary)
              }
            }
            .frame(width: 44, height: 44).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
              Text(entry.sourceName).lineLimit(1)
              Text(entry.date, format: .dateTime.day().month().year().hour().minute())
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open") {
              dismiss()
              studio.openSticker(entry)
            }
            .accessibilityLabel("Open \(entry.sourceName)")
            Button(role: .destructive) { toRemove = entry } label: { Image(systemName: "trash") }
              .accessibilityLabel("Move \(entry.sourceName) to Trash")
          }
          .buttonStyle(.borderless)
          .padding(.vertical, 3)
        }
      }
      if let error { Text(error).font(.caption).foregroundStyle(.red) }
      HStack {
        Button("Show Library in Finder") { NSWorkspace.shared.open(studio.library.directory) }
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
      }
    }
    .padding(24)
    .frame(width: 520, height: 400)
    .onAppear {
      do { entries = try studio.library.entries() } catch { self.error = error.localizedDescription }
    }
    .confirmationDialog("Move saved sticker to Trash?", isPresented: Binding(
      get: { toRemove != nil }, set: { if !$0 { toRemove = nil } }
    ), titleVisibility: .visible, presenting: toRemove) { entry in
      Button("Move to Trash", role: .destructive) {
        do {
          try studio.removeSticker(entry)
          entries.removeAll { $0.id == entry.id }
          error = nil
        } catch { self.error = error.localizedDescription }
      }
      Button("Cancel", role: .cancel) {}
    } message: { entry in
      Text("This moves the saved sticker files to Trash. Your original stays in place.")
    }
  }
}
