import AppKit
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import Wavelength

struct AudioExportPanelTests {
  @MainActor @Test func progressPaletteCanBecomeKeyAndCancelOnce() async throws {
    let progress = Progress(totalUnitCount: 100)
    let panel = AudioExporter.progressPanel(filename: "Interview.mp3", progress: progress)
    defer { panel.close() }

    #expect(panel.isFloatingPanel)
    #expect(panel.level == .floating)
    #expect(panel.styleMask.contains(.utilityWindow))
    #expect(panel.isMovableByWindowBackground)
    #expect(panel.canBecomeKey)
    #expect(!panel.styleMask.contains(.nonactivatingPanel))
    #expect(!panel.styleMask.contains(.closable))
    let stack = try #require(panel.contentView as? NSStackView)
    stack.layoutSubtreeIfNeeded()
    let row = try #require(stack.arrangedSubviews.last as? NSStackView)
    let bar = try #require(row.arrangedSubviews.first as? NSProgressIndicator)
    let cancel = try #require(row.arrangedSubviews.last as? NSButton)
    #expect(cancel.title == "Cancel")
    #expect(cancel.controlSize == .small)
    #expect(cancel.keyEquivalent == "\u{1b}")
    #expect(bar.frame.width > 180)
    #expect(bar.frame.height > 0)
    #expect(row.bounds.contains(bar.frame))
    #expect(row.bounds.contains(cancel.frame))
    #expect(bar.observedProgress === progress)
    #expect(!bar.isIndeterminate)
    #expect(bar.doubleValue == 0)

    let merge = Progress(totalUnitCount: 1_000)
    progress.addChild(merge, withPendingUnitCount: 80)
    merge.completedUnitCount = 625
    for _ in 0..<50 {
      if !bar.isIndeterminate && bar.doubleValue > 0 { break }
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(!bar.isIndeterminate)
    #expect(bar.doubleValue == bar.maxValue / 2)

    var cancellations = 0
    panel.onCancel = { cancellations += 1 }
    cancel.performClick(nil)
    panel.cancelOperation(nil)
    #expect(cancellations == 1)
    #expect(!cancel.isEnabled)
  }

  @MainActor @Test func offersMP3AndM4AWithMP3Selected() {
    let panel = AudioExporter.makePanel(title: "Interview")
    #expect(panel.showsContentTypes)
    #expect(panel.allowedContentTypes == [.mp3, .mpeg4Audio])
    #expect(panel.currentContentType == .mp3)
    #expect(panel.nameFieldStringValue == "Interview.mp3")
    #expect(panel.delegate?.panel?(panel, displayNameFor: .mp3) == "MP3")
    #expect(panel.delegate?.panel?(panel, displayNameFor: .mpeg4Audio) == "M4A")
  }
}

struct AudioNavigationTests {
  private let boundaries = [0.0, 2.0, 5.0]
  private let duration = 9.0

  private func destination(_ movement: AudioNavigation, from time: Double) -> Double {
    movement.destination(from: time, duration: duration, boundaries: boundaries)
  }

  @Test func stepsOneSecondAndStopsAtTheEnds() {
    #expect(destination(.backwardSecond, from: 3.5) == 2.5)
    #expect(destination(.forwardSecond, from: 3.5) == 4.5)
    #expect(destination(.backwardSecond, from: 0.2) == 0)
    #expect(destination(.forwardSecond, from: 8.8) == duration)
  }

  @Test func movesThroughEverySegmentBoundaryInBothDirections() {
    var time = 0.0
    for expected in [2.0, 5.0, 9.0, 9.0] {
      time = destination(.nextSegment, from: time)
      #expect(time == expected)
    }

    for expected in [5.0, 2.0, 0.0, 0.0] {
      time = destination(.previousSegment, from: time)
      #expect(time == expected)
    }
  }

  @Test func jumpsFromWithinASegmentToItsSurroundingBoundaries() {
    #expect(destination(.previousSegment, from: 3) == 2)
    #expect(destination(.nextSegment, from: 3) == 5)
    #expect(destination(.nextSegment, from: 6) == duration)
  }

  @Test func toleratesRoundingAtSegmentBoundaries() {
    #expect(destination(.previousSegment, from: 2.00001) == 0)
    #expect(destination(.nextSegment, from: 1.99999) == 5)
  }

  @Test func jumpsToRecordingEndpoints() {
    #expect(destination(.beginning, from: 4) == 0)
    #expect(destination(.end, from: 4) == duration)
    #expect(AudioNavigation.end.destination(from: 0, duration: 0, boundaries: []) == 0)
  }
}

struct PostContentTests {
  @Test func classifiesVisibleAudioAsPodcast() {
    #expect(PostContent.kind(of: "<p>Hi</p><audio src=\"a.mp3\" controls></audio>") == .podcast)
  }

  @Test func classifiesHiddenAudioAsNarrated() {
    let content = #"<audio src="https://cdn/n.m4a?a=1&amp;b=2" preload="metadata" style="display: none"></audio><p>Hello</p>"#
    #expect(PostContent.kind(of: content) == .narrated)
    #expect(PostContent.narrationAudioURL(in: content) == "https://cdn/n.m4a?a=1&b=2")
  }

  @Test func classifiesPlainTextAsPost() {
    #expect(PostContent.kind(of: "Just words") == .post)
  }

  @Test func teleprompterStripsAudioAndEscapesTitle() {
    let html = NarrateHTML.build(
      title: "Tom & <Jerry>",
      content: #"<p>Read me</p><audio src="x" style="display: none"></audio>"#,
      palette: .light
    )

    #expect(html.contains("<h1>Tom &amp; &lt;Jerry&gt;</h1>"))
    #expect(!html.contains("<audio"))
    #expect(html.contains("<p>Read me</p>"))
  }

  @Test func teleprompterRendersMarkdownLinksAndEmphasis() {
    let html = NarrateHTML.build(
      title: "",
      content: "From [the Artificial trailer](https://www.youtube.com/watch?v=example&t=2s), the characterization is _so_ over the top. **Really.**",
      palette: .light
    )

    #expect(html.contains("<a href=\"https://www.youtube.com/watch?v=example&amp;t=2s\">the Artificial trailer</a>"))
    #expect(html.contains("<em>so</em>"))
    #expect(html.contains("<strong>Really.</strong>"))
    #expect(!html.contains("[the Artificial trailer]"))
  }

  @Test func teleprompterRendersMarkdownWithEmbeddedHTML() {
    let content = """
    First paragraph with _emphasis_.

    <img src="https://example.com/photo.jpg" alt="A photo">

    - One
    - Two
    """
    let html = NarrateHTML.build(
      title: "",
      content: #"<audio src="https://example.com/audio.m4a" style="display: none"></audio>"# + "\n" + content,
      palette: .light
    )

    #expect(html.contains("<p>First paragraph with <em>emphasis</em>.</p>"))
    #expect(html.contains("<img src=\"https://example.com/photo.jpg\" alt=\"A photo\">"))
    #expect(html.contains("<ul>"))
    #expect(html.contains("<li>One</li>"))
    #expect(html.contains("<li>Two</li>"))
    #expect(!html.contains("<audio"))
  }

  @Test func teleprompterRendersFencedCodeAndTables() {
    let html = NarrateHTML.build(
      title: "",
      content: """
      ```swift
      let x = 1 < 2
      ```

      | Episode | Length |
      | --- | --- |
      | One | 2:00 |
      """,
      palette: .dark
    )

    #expect(html.contains("<pre><code"))
    #expect(html.contains("let x = 1 &lt; 2"))
    #expect(html.contains("<table>"))
    #expect(html.contains("<td>2:00</td>"))
    #expect(html.contains("color-scheme: dark;"))
    #expect(html.contains("background: Canvas;"))
  }

  @Test func plainTextDropsMarkdownLinkTargets() {
    #expect(PostContent.plainText("I've added the [listen later API](https://a/b) today") == "I've added the listen later API today")
  }

  @Test func postDisplayFallsBackToFirstLine() {
    let post = Post(uid: "1", url: "u", title: "", content: "<p>First line</p><p>Second</p>", summary: "", status: "published", publishedAt: "")

    #expect(post.displayTitle == "First line")
    #expect(post.displaySummary == "First line Second")
  }
}

struct WaveformTests {
  @Test func downsampleKeepsPeaks() {
    let samples: [Float] = [0, 0.9, 0.1, 0.2, 0.5, 0.3]
    #expect(Waveform.downsample(samples, to: 3) == [0.9, 0.2, 0.5])
  }

  @Test func downsampleClampsShortInput() {
    #expect(Waveform.downsample([-1, 2, 0.5], to: 10) == [0, 1, 0.5])
  }

  @Test func mergeWeightsClipsByDuration() {
    let clips = [
      ClipMeta(name: "a", durationSeconds: 3, waveform: [1]),
      ClipMeta(name: "b", durationSeconds: 1, waveform: [0.5]),
    ]

    #expect(Waveform.merge(clips, to: 4) == [1, 1, 1, 0.5])
  }

  @Test func sliceTakesTheRequestedFraction() {
    let waveform: [Float] = [0.1, 0.2, 0.3, 0.4]
    #expect(Waveform.slice(waveform, from: 0, to: 0.5) == [0.1, 0.2])
    #expect(Waveform.slice(waveform, from: 0.5, to: 1) == [0.3, 0.4])
  }

  @Test func decibelsNormalizeToUnitRange() {
    #expect(Waveform.normalize(decibels: -60) == 0)
    #expect(Waveform.normalize(decibels: 0) == 1)
    #expect(Waveform.normalize(decibels: -30) == 0.5)
    #expect(Waveform.normalize(decibels: -.infinity) == 0)
  }
}

struct MarkdownHighlighterTests {
  private func styles(_ text: String) -> [String: MarkdownHighlighter.Style] {
    let string = text as NSString
    return Dictionary(
      MarkdownHighlighter.spans(in: text).map { (string.substring(with: $0.range), $0.style) },
      uniquingKeysWith: { first, _ in first }
    )
  }

  @Test func highlightsInlineMarkdown() {
    let found = styles("Say **hi** to _you_ and `code` now")

    #expect(found["**hi**"] == .bold)
    #expect(found["_you_"] == .italic)
    #expect(found["`code`"] == .code)
  }

  @Test func splitsLinksIntoTextAndURL() {
    let found = styles("See [the show](https://example.com/a_b_c) today")

    #expect(found["[the show]"] == .linkText)
    #expect(found["(https://example.com/a_b_c)"] == .linkURL)
  }

  @Test func leavesBareURLsAlone() {
    let spans = MarkdownHighlighter.spans(in: "Listen at https://example.com/my_great_show_ now")

    #expect(spans.isEmpty)
  }

  @Test func highlightsLineLevelMarkdown() {
    let found = styles("# Episode 3\n> A quote\n---\nHi @manton")

    #expect(found["# Episode 3"] == .header)
    #expect(found["> A quote"] == .quote)
    #expect(found["---"] == .divider)
    #expect(found["@manton"] == .username)
  }

  @Test func highlightsHTMLTagsAndAttributes() {
    let found = styles(#"<img src="a.jpg" alt="x">"#)

    #expect(found["<img"] == .tag)
    #expect(found["src"] == .attributeName)
    #expect(found[#""a.jpg""#] == .attributeValue)
  }

  @Test func ignoresUnderscoresInsideWords() {
    #expect(styles("snake_case_name").isEmpty)
  }

  @Test func italicisesTextRightAfterATag() {
    #expect(styles("<p>_Episode notes_</p>")["_Episode notes_"] == .italic)
  }

  @Test func highlightsAttributeValuesWithApostrophes() {
    #expect(styles(#"<img alt="Manton's show">"#)[#""Manton's show""#] == .attributeValue)
  }

  @MainActor
  @Test func stacksBoldAndItalic() throws {
    let storage = NSTextStorage(string: "**_Episode 3_**")
    MarkdownStyle.apply(to: storage)

    let font = try #require(storage.attribute(.font, at: 5, effectiveRange: nil) as? NSFont)
    let traits = font.fontDescriptor.symbolicTraits
    #expect(traits.contains(.bold))
    #expect(traits.contains(.italic))
  }

  @Test func skipsVeryLongText() {
    let text = String(repeating: "**a** ", count: 1_000)

    #expect(MarkdownHighlighter.spans(in: text).isEmpty)
  }
}

struct MarkdownReturnTests {
  @Test func startsANewParagraph() {
    #expect(MarkdownReturn.newline(after: "First paragraph.") == "\n\n")
  }

  @Test func addsASingleLineOnAnEmptyLine() {
    #expect(MarkdownReturn.newline(after: "") == "\n")
    #expect(MarkdownReturn.newline(after: "First paragraph.\n\n") == "\n")
  }

  @Test func keepsCodeBlocksTight() {
    #expect(MarkdownReturn.newline(after: "```\nlet a = 1") == "\n")
    #expect(MarkdownReturn.newline(after: "```\ncode\n```") == "\n\n")
  }
}

struct MarkdownPasteTests {
  @Test func wrapsSelectedTextInALink() {
    #expect(MarkdownPaste.link(wrapping: "the show", in: " https://example.com/ep/3\n") == "[the show](https://example.com/ep/3)")
  }

  @Test func pastesNormallyWithoutAWebURL() {
    #expect(MarkdownPaste.link(wrapping: "the show", in: "just some words") == nil)
    #expect(MarkdownPaste.link(wrapping: "the show", in: "ftp://example.com/file") == nil)
    #expect(MarkdownPaste.link(wrapping: "the show", in: "https://a.com and more") == nil)
  }

  @Test func replacesALinkWithALink() {
    #expect(MarkdownPaste.link(wrapping: "https://old.com", in: "https://new.com") == nil)
  }

  @Test func needsASelection() {
    #expect(MarkdownPaste.link(wrapping: "", in: "https://example.com") == nil)
  }
}

struct FormattingTests {
  @Test func formatsDurations() {
    #expect(Formatting.duration(0) == "0:00")
    #expect(Formatting.duration(65.9) == "1:05")
    #expect(Formatting.duration(3_725) == "1:02:05")
  }

  @Test func formatsFileSizesInDecimalMegabytes() {
    #expect(Formatting.fileSize(0) == "0 MB")
    #expect(Formatting.fileSize(48_200) == "48 KB")
    #expect(Formatting.fileSize(1_500_000) == "1.5 MB")
    #expect(Formatting.fileSize(75_000_000) == "75 MB")
  }

  @Test func enforcesTheUploadLimit() {
    #expect(!Formatting.isOverUploadLimit(75_000_000))
    #expect(Formatting.isOverUploadLimit(75_000_001))
  }

  @Test func buildsUploadFilenamesFromTitles() {
    #expect(Formatting.audioUploadFilename(for: "Café’s Big Episode #3!") == "cafes-big-episode-3.mp3")
    #expect(Formatting.audioUploadFilename(for: "   ") == "exported.mp3")
  }

  @Test func sanitizesExportFilenames() {
    #expect(Formatting.exportFilename(for: "a/b: c?") == "ab c.mp3")
    #expect(Formatting.exportFilename(for: "...") == "Episode.mp3")
    #expect(Formatting.exportFilename(for: "Interview", extension: "m4a") == "Interview.m4a")
  }
}
