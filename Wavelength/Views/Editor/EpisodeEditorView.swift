import SwiftUI
import UniformTypeIdentifiers

struct EpisodeEditorView: View {
  let episodeID: String

  @Environment(AppModel.self) private var model
  @Environment(Library.self) private var library
  @Environment(Toasts.self) private var toasts
  @Environment(NowPlaying.self) private var nowPlaying
  @Environment(Recorder.self) private var recorder
  @Environment(\.openURL) private var openURL
  @State private var document: EpisodeDocument?
  @State private var player = SegmentPlayer()
  @State private var titleDraft = ""
  @State private var isRenaming = false
  @State private var isConfirmingDelete = false
  @State private var isExporting = false

  var body: some View {
    Group {
      if let episode = library.episode(episodeID), let document {
        VStack(spacing: 0) {
          header(episode)

          SegmentEditorView(editor: document, player: player, focusTitle: episode.title)
        }
        .navigationSubtitle(subtitle(episode))
        .toolbar { toolbar(episode) }
        .focusedSceneValue(\.episodeActions, actions(for: episode))
        .onKeyPress(.space, phases: .down) { _ in
          guard !recorder.isActive else { return .ignored }
          togglePlayback()
          return .handled
        }
        .onChange(of: player.isPlaying) { _, isPlaying in
          if isPlaying && nowPlaying.post != nil {
            nowPlaying.stop()
          }
        }
        .episodeDeleteDialog(episode: episode, isPresented: $isConfirmingDelete)
        .alert("Rename Episode", isPresented: $isRenaming) {
          TextField("Episode name", text: $titleDraft)
          Button("Rename", action: commitRename)
          Button("Cancel", role: .cancel) {}
        }
      } else {
        EmptyStateView(symbol: "waveform", title: "Episode Unavailable", message: "This episode is no longer available.")
      }
    }
    .navigationTitle(library.episode(episodeID)?.title ?? "Episode")
    .onAppear {
      document = EpisodeDocument(id: episodeID, library: library)
    }
    .onDisappear {
      player.reset()
    }
  }

  private func header(_ episode: Episode) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(episode.title)
        .font(.title2.weight(.semibold))
        .lineLimit(1)
        .truncationMode(.middle)

      Text(subtitle(episode))
        .font(.callout.monospacedDigit())
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 20)
    .padding(.top, 16)
  }

  @ToolbarContentBuilder
  private func toolbar(_ episode: Episode) -> some ToolbarContent {
    FlexibleToolbarSpacer()

    ToolbarItemGroup {
      if !episode.isPublished {
        Button {
          model.sheet = .publish(episodeID: episode.id)
        } label: {
          Text("Post…")
            .frame(minWidth: 44)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .help("Post to Micro.blog (⇧⌘P)")
      }
    }
  }

  private func subtitle(_ episode: Episode) -> String {
    var parts = [
      Formatting.duration(episode.durationSeconds),
      episode.clips.count == 1 ? "1 segment" : "\(episode.clips.count) segments",
      Formatting.fileSize(episode.totalSizeBytes),
    ]

    if episode.isPublished {
      parts.append("Published")
    }

    return parts.joined(separator: " · ")
  }

  private func togglePlayback() {
    if nowPlaying.isPlaying {
      nowPlaying.stop()
    } else {
      player.toggle()
    }
  }

  private func actions(for episode: Episode) -> EpisodeActions {
    let canUpload = !episode.clips.isEmpty && !library.isWorking(episode.id) && !isExporting

    return EpisodeActions(
      isPlaying: player.isPlaying || nowPlaying.isPlaying,
      togglePlayback: recorder.isActive ? nil : { togglePlayback() },
      publish: episode.isPublished ? nil : { model.sheet = .publish(episodeID: episode.id) },
      upload: canUpload ? { model.sheet = .upload(episodeID: episode.id) } : nil,
      rename: startRename,
      duplicate: { model.duplicate(episode: episode.id) },
      export: export,
      delete: { isConfirmingDelete = true }
    )
  }

  private func startRename() {
    guard let episode = library.episode(episodeID) else { return }
    titleDraft = episode.title
    isRenaming = true
  }

  private func commitRename() {
    do {
      try library.rename(episodeID, to: titleDraft)
    } catch {
      toasts.show(error.localizedDescription)
    }
  }

  private func export() {
    guard !isExporting, let episode = library.episode(episodeID) else { return }
    isExporting = true

    Task {
      defer { isExporting = false }

      do {
        try await AudioExporter.save(episode, library: library)
      } catch {
        toasts.show(error.localizedDescription)
      }
    }
  }
}

struct EpisodeMenuItems: View {
  let episode: Episode
  let rename: () -> Void
  let export: () -> Void
  let delete: () -> Void

  @Environment(AppModel.self) private var model
  @Environment(\.openURL) private var openURL

  var body: some View {
    if episode.isPublished {
      if let url = episode.postURL.flatMap(URL.init(string:)) {
        Button("View Post", systemImage: "safari") { openURL(url) }
      }

      if let uid = episode.postID {
        Button("Edit Post…", systemImage: "square.and.pencil") { model.sheet = .editPost(postUID: uid) }
      }

      Divider()
    }
    Button("Rename", systemImage: "pencil", action: rename)
    Button("Duplicate", systemImage: "plus.square.on.square") { model.duplicate(episode: episode.id) }
    Button("Export Audio…", systemImage: "square.and.arrow.up", action: export)
    Button("Show in Finder", systemImage: "folder") {
      NSWorkspace.shared.activateFileViewerSelecting([episode.folder])
    }
    Divider()
    Button("Delete Episode…", systemImage: "trash", role: .destructive, action: delete)
  }
}

struct EpisodeActions {
  let isPlaying: Bool
  let togglePlayback: (() -> Void)?
  let publish: (() -> Void)?
  let upload: (() -> Void)?
  let rename: () -> Void
  let duplicate: () -> Void
  let export: () -> Void
  let delete: () -> Void
}

extension FocusedValues {
  @Entry var episodeActions: EpisodeActions?
}

extension View {
  func episodeDeleteDialog(episode: Episode, isPresented: Binding<Bool>) -> some View {
    modifier(EpisodeDeleteDialog(episode: episode, isPresented: isPresented))
  }
}

private struct EpisodeDeleteDialog: ViewModifier {
  let episode: Episode
  @Binding var isPresented: Bool
  @Environment(AppModel.self) private var model

  @ViewBuilder
  func body(content: Content) -> some View {
    if episode.isPublished {
      content.confirmationDialog("Delete “\(episode.title)”?", isPresented: $isPresented) {
        Button("Remove from This Mac", role: .destructive) {
          Task { await model.delete(episode: episode.id, deletingPost: false) }
        }
        Button("Delete Everywhere", role: .destructive) {
          Task { await model.delete(episode: episode.id, deletingPost: true) }
        }
      } message: {
        Text("You can remove it from this Mac and keep its Micro.blog post, or delete it everywhere.")
      }
    } else {
      content.alert("Delete “\(episode.title)”?", isPresented: $isPresented) {
        Button("Delete", role: .destructive) {
          Task { await model.delete(episode: episode.id, deletingPost: false) }
        }
        .keyboardShortcut(.defaultAction)
        Button("Cancel", role: .cancel) {}
      } message: {
        Text("It will be permanently removed from this Mac.")
      }
    }
  }
}

enum AudioExporter {
  private final class FormatLabels: NSObject, NSOpenSavePanelDelegate {
    func panel(_ sender: Any, displayNameFor type: UTType) -> String? {
      switch type {
      case .mp3: "MP3"
      case .mpeg4Audio: "M4A"
      default: nil
      }
    }
  }

  private static let labels = FormatLabels()

  static func makePanel(title: String) -> NSSavePanel {
    let panel = NSSavePanel()
    panel.delegate = labels
    panel.allowedContentTypes = [.mp3, .mpeg4Audio]
    panel.currentContentType = .mp3
    panel.showsContentTypes = true
    panel.nameFieldStringValue = Formatting.exportFilename(for: title)
    panel.canCreateDirectories = true
    return panel
  }

  static func save(_ episode: Episode, library: Library) async throws {
    guard !episode.clips.isEmpty else {
      throw AudioError(message: "This episode has no audio to export.")
    }

    let panel = makePanel(title: episode.title)
    guard await panel.begin() == .OK, let destination = panel.url,
          let type = panel.currentContentType else { return }

    let preset = MP3Encoder.Preset.preferred()
    let progress = Progress(totalUnitCount: 100)
    let window = progressPanel(filename: destination.lastPathComponent, progress: progress)
    let task = Task {
      try await export(episode.id, library: library, to: destination, type: type, preset: preset, progress: progress) {
        window.cancelButton.isEnabled = false
      }
    }
    window.onCancel = { task.cancel() }
    let showWindow = Task {
      try await Task.sleep(for: .milliseconds(250))
      try Task.checkCancellation()
      NSApp.activate()
      window.makeKeyAndOrderFront(nil)
    }
    defer {
      showWindow.cancel()
      window.onCancel = nil
      window.close()
    }

    do {
      try await withTaskCancellationHandler {
        try await task.value
      } onCancel: {
        task.cancel()
      }
    } catch where task.isCancelled {
      return
    }
    if window.isVisible {
      try? await Task.sleep(for: .milliseconds(200))
    }
  }

  static func export(_ episodeID: String, library: Library, to destination: URL, type: UTType,
                     preset: MP3Encoder.Preset, progress: Progress, beforeCommit: (@MainActor () -> Void)? = nil) async throws {
    try Task.checkCancellation()
    let source = try await library.mergedAudio(episodeID) {
      // Only allocate merge work on a cache miss. Encoding usually dominates MP3 exports.
      let merge = Progress(totalUnitCount: 1_000)
      let mergeUnits = progress.totalUnitCount * (type == .mp3 ? 15 : 80) / 100
      progress.addChild(merge, withPendingUnitCount: mergeUnits)
      return merge
    }

    let writing = Progress(totalUnitCount: 1)
    // Keep the last percent visible until the staged file is safely in place.
    let remaining = progress.totalUnitCount - progress.completedUnitCount
    progress.addChild(writing, withPendingUnitCount: remaining - 1)
    try await write(source, to: destination, type: type, preset: preset, progress: writing, beforeCommit: beforeCommit)
    progress.completedUnitCount = progress.totalUnitCount
  }

  final class ExportPanel: NSPanel {
    let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)
    var onCancel: (() -> Void)?

    override func cancelOperation(_ sender: Any?) {
      guard cancelButton.isEnabled else { return }
      cancelButton.isEnabled = false
      title = "Cancelling…"
      onCancel?()
    }
  }

  static func progressPanel(filename: String, progress: Progress) -> ExportPanel {
    let window = ExportPanel(contentRect: .zero, styleMask: [.titled, .utilityWindow], backing: .buffered, defer: false)
    let label = NSTextField(labelWithString: filename)
    label.lineBreakMode = .byTruncatingMiddle
    let bar = NSProgressIndicator()
    bar.style = .bar
    bar.isIndeterminate = false
    bar.observedProgress = progress

    let cancel = window.cancelButton
    cancel.controlSize = .small
    cancel.bezelStyle = .push
    cancel.keyEquivalent = "\u{1b}"
    cancel.target = window
    cancel.action = #selector(NSResponder.cancelOperation(_:))

    let row = NSStackView(views: [bar, cancel])
    row.spacing = 12
    let stack = NSStackView(views: [label, row])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 8
    stack.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 16, right: 16)
    row.widthAnchor.constraint(equalToConstant: 300).isActive = true
    label.widthAnchor.constraint(equalTo: row.widthAnchor).isActive = true

    window.setContentSize(stack.fittingSize)
    window.title = "Exporting Audio…"
    window.isReleasedWhenClosed = false
    window.isFloatingPanel = true
    window.isMovableByWindowBackground = true
    window.hidesOnDeactivate = true
    window.contentView = stack
    if let frame = NSApp.mainWindow?.frame {
      window.setFrameOrigin(NSPoint(x: frame.midX - window.frame.width / 2, y: frame.midY - window.frame.height / 2))
    } else {
      window.center()
    }
    return window
  }

  @concurrent static func write(_ source: URL, to destination: URL, type: UTType, preset: MP3Encoder.Preset,
                                progress: Progress, beforeCommit: (@MainActor () -> Void)? = nil) async throws {
    try Task.checkCancellation()
    let files = FileManager.default
    // Stage on the destination volume so a failed export leaves any existing file intact.
    let directory = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                  appropriateFor: destination, create: true)
    defer { try? files.removeItem(at: directory) }
    let temporary = directory.appending(path: destination.lastPathComponent)

    if type == .mp3 {
      try await MP3Encoder.encode(source, to: temporary, preset: preset, progress: progress)
    } else if clonefile(source.path, temporary.path, 0) != 0 {
      // Keep instant APFS clones. For other volumes, report bytes as they are copied.
      try copyAudio(source, to: temporary, progress: progress)
    }

    // Stop accepting cancellation before replacing the destination.
    await beforeCommit?()
    try Task.checkCancellation()
    if files.fileExists(atPath: destination.path) {
      _ = try files.replaceItemAt(destination, withItemAt: temporary)
    } else {
      try files.moveItem(at: temporary, to: destination)
    }
    progress.completedUnitCount = progress.totalUnitCount
  }

  nonisolated static func copyAudio(_ source: URL, to destination: URL, progress: Progress) throws {
    let input = try FileHandle(forReadingFrom: source)
    defer { try? input.close() }
    progress.totalUnitCount = max(1, SegmentFolder.fileSize(source))
    try Data().write(to: destination, options: .withoutOverwriting)
    let output = try FileHandle(forWritingTo: destination)
    do {
      var copied: Int64 = 0
      while let chunk = try input.read(upToCount: 1_048_576) {
        try Task.checkCancellation()
        try output.write(contentsOf: chunk)
        copied += Int64(chunk.count)
        // Reserve the last unit until the staged file reaches its destination.
        progress.completedUnitCount = min(copied, progress.totalUnitCount - 1)
      }
      try output.close()
    } catch {
      try? output.close()
      throw error
    }
  }
}
