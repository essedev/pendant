import PendantKit
import SwiftUI

/// A conversation's whole transcript: a paragraph per turn with its time, the bookmarks where
/// they were marked, a search with its results, and a timeline on the right edge to move in
/// time (docs/concepts/concept-h-trascrizione.html, variant A).
struct TranscriptView: View {
  let conversation: Conversation
  @Environment(AppModel.self) private var model
  @State private var query = AppModel.shared.demo?.transcriptQuery ?? ""
  /// The result the reader is on.
  @State private var hitIndex = 0
  /// The item at the top of the page: the scroll position, read and set.
  @State private var position: Int?
  @State private var copied = false

  var body: some View {
    let transcript = conversation.submission?.transcript ?? Transcript()
    let paragraphs = transcript.paragraphs
    let speakers = transcript.speakers
    let items = Self.items(paragraphs, conversation: conversation, timed: transcript.isTimed)
    let hits = TranscriptSearch.hits(of: query, in: paragraphs)
    let length = max(1, conversation.duration(now: model.now))
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0) {
        ForEach(items) { item in
          switch item.kind {
          case .turn(let index, let p):
            TurnRow(
              paragraph: p, time: p.start.map { conversation.start.addingTimeInterval($0) },
              color: p.speaker.flatMap { speakers.firstIndex(of: $0) }.map(Theme.speaker),
              hits: hits.enumerated().filter { $0.element.paragraph == index }
                .map { ($0.element.range, $0.offset == hitIndex) })
          case .bookmark(let date):
            BookmarkRow(date: date)
          }
        }
        Text("End of the conversation, \(Clock.time(conversation.end ?? model.now)).")
          .type(13, 18)
          .foregroundStyle(Theme.ink2)
          .padding(.leading, TurnRow.margin)
          .padding(.top, 20)
      }
      .scrollTargetLayout()
      .padding(.leading, Theme.Gutter.surface)
      .padding(.trailing, transcript.isTimed ? Theme.Gutter.surface + TimelineRail.width : 24)
      .padding(.bottom, 32)
    }
    .scrollPosition(id: $position, anchor: .top)
    .overlay(alignment: .trailing) {
      if transcript.isTimed {
        // The page scrolls under the bars; the rail stays between them.
        GeometryReader { geo in
          TimelineRail(
            length: length,
            turns: paragraphs.compactMap { p in
              p.start.map { ($0, p.speaker.flatMap { speakers.firstIndex(of: $0) } ?? 0) }
            },
            bookmarks: conversation.bookmarks.map { $0.timeIntervalSince(conversation.start) },
            hits: hits.compactMap { paragraphs[$0.paragraph].start },
            current: seconds(at: position, items: items),
            start: conversation.start
          ) { target in
            position = Self.nearest(target, in: items)
          }
          .padding(.top, 8)
          .padding(.bottom, geo.safeAreaInsets.bottom + 8)
          .frame(maxWidth: .infinity, alignment: .trailing)
          .padding(.trailing, 8)
        }
      }
    }
    .safeAreaBar(edge: .top) {
      SearchField(query: $query, index: hitIndex, count: hits.count) { step in
        guard !hits.isEmpty else { return }
        hitIndex = (hitIndex + step + hits.count) % hits.count
        jump(to: hits[hitIndex], in: items)
      }
    }
    .onChange(of: query) {
      hitIndex = 0
      if let first = hits.first { jump(to: first, in: items) }
    }
    .onAppear {
      if let first = hits.first { jump(to: first, in: items) }
    }
    .page("Transcript") {
      HStack(spacing: 0) {
        Button {
          UIPasteboard.general.string = Self.plainText(paragraphs, start: conversation.start)
          copied = true
        } label: {
          Image(systemName: copied ? "checkmark" : "doc.on.doc")
            .frame(width: 44, height: 44)
        }
        .accessibilityLabel(Text("Copy the transcript"))
        ShareLink(item: Self.plainText(paragraphs, start: conversation.start)) {
          Image(systemName: "square.and.arrow.up")
            .frame(width: 44, height: 44)
        }
        .accessibilityLabel(Text("Share the transcript"))
      }
      .font(.system(size: 17, weight: .semibold))
      .foregroundStyle(Theme.ink)
      .buttonStyle(.plain)
      .glassEffect(.regular.interactive(), in: Capsule())
    }
  }

  private func jump(to hit: TranscriptSearch.Hit, in items: [Item]) {
    withAnimation(.easeOut(duration: 0.25)) {
      position =
        items.first { if case .turn(hit.paragraph, _) = $0.kind { true } else { false } }?
        .id
    }
  }

  /// The time, from the conversation's start, of the item at the top.
  private func seconds(at id: Int?, items: [Item]) -> Double {
    guard let id, let item = items.first(where: { $0.id == id }) else { return 0 }
    return item.seconds ?? 0
  }

  /// A row of the page.
  struct Item: Identifiable {
    enum Kind {
      case turn(Int, Transcript.Paragraph)
      case bookmark(Date)
    }
    let id: Int
    let kind: Kind
    /// Seconds from the start of the conversation.
    let seconds: Double?
  }

  /// The turns in order, with each bookmark before the first turn that starts after it; a
  /// transcript without times has no place for them.
  static func items(_ paragraphs: [Transcript.Paragraph], conversation: Conversation, timed: Bool)
    -> [Item]
  {
    var out: [Item] = []
    var marks =
      timed ? conversation.bookmarks.sorted().map { $0.timeIntervalSince(conversation.start) } : []
    for (i, p) in paragraphs.enumerated() {
      while let m = marks.first, let start = p.start, m <= start {
        out.append(
          Item(
            id: 100_000 + out.count, kind: .bookmark(conversation.start.addingTimeInterval(m)),
            seconds: m))
        marks.removeFirst()
      }
      out.append(Item(id: i, kind: .turn(i, p), seconds: p.start))
    }
    for m in marks {
      out.append(
        Item(
          id: 100_000 + out.count, kind: .bookmark(conversation.start.addingTimeInterval(m)),
          seconds: m))
    }
    return out
  }

  /// The item closest to a time: where the timeline jumps.
  static func nearest(_ seconds: Double, in items: [Item]) -> Int? {
    items.filter { $0.seconds != nil }.min {
      abs($0.seconds! - seconds) < abs($1.seconds! - seconds)
    }?
    .id
  }

  /// The transcript as text to copy or share: the time and the speaker before each turn.
  static func plainText(_ paragraphs: [Transcript.Paragraph], start: Date) -> String {
    paragraphs.map { p in
      let head = [p.start.map { Clock.time(start.addingTimeInterval($0)) }, p.speaker]
        .compactMap { $0 }.joined(separator: " ")
      return head.isEmpty ? p.text : "\(head)\n\(p.text)"
    }.joined(separator: "\n\n")
  }
}

/// One turn: the time in the margin, the speaker with their colour, the text with the results.
private struct TurnRow: View {
  /// Room for the time, left of the text.
  static let margin: CGFloat = 60
  let paragraph: Transcript.Paragraph
  let time: Date?
  let color: Color?
  /// The results in this turn, and whether each is the one the reader is on.
  let hits: [(Range<String.Index>, Bool)]

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 0) {
      Text(time.map(Clock.time) ?? "")
        .type(13, 20, .medium)
        .monospacedDigit()
        .foregroundStyle(Theme.ink2)
        .frame(width: Self.margin, alignment: .leading)
      VStack(alignment: .leading, spacing: 2) {
        if let speaker = paragraph.speaker {
          HStack(spacing: 6) {
            Circle().fill(color ?? Theme.ink2).frame(width: 8, height: 8)
            Text(speaker).type(13, 18, .medium).foregroundStyle(Theme.ink2)
          }
        }
        Text(highlighted)
          .type(17, 24)
          .foregroundStyle(Theme.ink)
          .textSelection(.enabled)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(.vertical, 10)
    .accessibilityElement(children: .combine)
  }

  private var highlighted: AttributedString {
    let text = paragraph.text
    guard !hits.isEmpty else { return AttributedString(text) }
    var out = AttributedString()
    var from = text.startIndex
    for (range, current) in hits.sorted(by: { $0.0.lowerBound < $1.0.lowerBound }) {
      out += AttributedString(String(text[from..<range.lowerBound]))
      var hit = AttributedString(String(text[range]))
      hit.backgroundColor = current ? Theme.searchHitCurrent : Theme.searchHit
      out += hit
      from = range.upperBound
    }
    out += AttributedString(String(text[from...]))
    return out
  }
}

/// A bookmark where it was marked.
private struct BookmarkRow: View {
  let date: Date

  var body: some View {
    HStack(spacing: 0) {
      Text(Clock.time(date))
        .type(13, 20, .semibold)
        .monospacedDigit()
        .foregroundStyle(Theme.ink)
        .frame(width: TurnRow.margin, alignment: .leading)
      HStack(spacing: 8) {
        Image(systemName: "bookmark.fill").font(.system(size: 13, weight: .semibold))
        Text("Marked moment").type(15, 20, .medium)
      }
      .foregroundStyle(Theme.ink)
      .padding(.horizontal, 12)
      .frame(height: 32)
      .background(Capsule().fill(Theme.ink.opacity(0.08)))
    }
    .padding(.vertical, 6)
  }
}

/// The search under the bar: the field, "1 of 8", and the arrows between results.
private struct SearchField: View {
  @Binding var query: String
  let index: Int
  let count: Int
  let step: (Int) -> Void

  var body: some View {
    let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
    HStack(spacing: 8) {
      Image(systemName: "magnifyingglass")
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(Theme.ink2)
      TextField("Search the transcript", text: $query)
        .type(17, 22)
        .foregroundStyle(Theme.ink)
        .submitLabel(.search)
        .autocorrectionDisabled()
        .onSubmit { step(1) }
      if searching {
        Text(count == 0 ? "none" : "\(index + 1) of \(count)")
          .type(13, 18, .medium)
          .monospacedDigit()
          .foregroundStyle(Theme.ink2)
          .fixedSize()
        Button {
          query = ""
        } label: {
          Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.ink3)
        }
        .accessibilityLabel(Text("Clear the search"))
      }
      Group {
        Button {
          step(-1)
        } label: {
          Image(systemName: "chevron.up").frame(width: 32, height: 32)
        }
        .accessibilityLabel(Text("Previous result"))
        Button {
          step(1)
        } label: {
          Image(systemName: "chevron.down").frame(width: 32, height: 32)
        }
        .accessibilityLabel(Text("Next result"))
      }
      .font(.system(size: 15, weight: .semibold))
      .foregroundStyle(count > 1 ? Theme.ink : Theme.ink3)
      .disabled(count < 2)
    }
    .buttonStyle(.plain)
    .padding(.leading, 14)
    .padding(.trailing, 6)
    .frame(height: 44)
    .glassEffect(.regular.interactive(), in: Capsule())
    .padding(.horizontal, Theme.Gutter.surface)
    .padding(.bottom, 8)
  }
}

/// The conversation's length down the right edge: a mark per turn in its speaker's colour,
/// the bookmarks, the search results, and where the reader is. Touched or dragged, the page
/// jumps to that time, which shows beside the finger.
private struct TimelineRail: View {
  static let width: CGFloat = 22
  let length: Double
  /// Each turn's start and speaker.
  let turns: [(Double, Int)]
  let bookmarks: [Double]
  let hits: [Double]
  let current: Double
  let start: Date
  let jump: (Double) -> Void
  @State private var dragging: Double?

  var body: some View {
    GeometryReader { geo in
      let h = geo.size.height
      let y = { (s: Double) in CGFloat(min(1, max(0, s / length))) * h }
      ZStack(alignment: .topLeading) {
        Capsule().fill(Theme.tickEmpty).frame(width: 4, height: h).offset(x: 9)
        ForEach(Array(turns.enumerated()), id: \.offset) { _, turn in
          RoundedRectangle(cornerRadius: 2)
            .fill(Theme.speaker(turn.1))
            .frame(width: 4, height: max(3, h * 0.01))
            .offset(x: 9, y: y(turn.0))
        }
        ForEach(Array(bookmarks.enumerated()), id: \.offset) { _, b in
          Capsule().fill(Theme.ink).frame(width: 16, height: 3).offset(x: 3, y: y(b) - 1.5)
        }
        ForEach(Array(hits.enumerated()), id: \.offset) { _, s in
          Capsule().fill(Theme.searchHitCurrent).frame(width: 6, height: 3).offset(y: y(s) - 1.5)
        }
        RoundedRectangle(cornerRadius: 10)
          .strokeBorder(Theme.ink3, lineWidth: 1.5)
          .background(RoundedRectangle(cornerRadius: 10).fill(Theme.background))
          .frame(width: 20, height: 44)
          .offset(x: 1, y: min(max(0, y(dragging ?? current) - 22), h - 44))
        if let dragging {
          Text(Clock.time(start.addingTimeInterval(dragging)))
            .type(13, 18, .semibold)
            .monospacedDigit()
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .glassEffect(.regular, in: Capsule())
            .fixedSize()
            .offset(x: -64, y: min(max(0, y(dragging) - 12), h - 24))
        }
      }
      .frame(width: Self.width, height: h, alignment: .topLeading)
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { v in
            let s = Double(min(1, max(0, v.location.y / h))) * length
            dragging = s
            jump(s)
          }
          .onEnded { _ in dragging = nil }
      )
    }
    .frame(width: Self.width)
    .accessibilityElement()
    .accessibilityLabel(Text("Timeline"))
    .accessibilityValue(Text(Clock.time(start.addingTimeInterval(current))))
    .accessibilityAdjustableAction { direction in
      let step = length / 10
      jump(direction == .increment ? min(length, current + step) : max(0, current - step))
    }
  }
}
