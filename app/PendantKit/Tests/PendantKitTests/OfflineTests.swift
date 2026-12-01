import Foundation
import Testing

@testable import PendantKit

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

/// A stored packet as the firmware writes it: big-endian time, then `[length][frame]` blocks,
/// then whatever was left in the buffer.
private func packetBytes(at time: Date, frames: [Int], tail: [UInt8] = []) -> Data {
  var d = Data()
  let s = UInt32(time.timeIntervalSince1970)
  d.append(contentsOf: [
    UInt8(s >> 24), UInt8((s >> 16) & 0xFF), UInt8((s >> 8) & 0xFF), UInt8(s & 0xFF),
  ])
  var body: [UInt8] = []
  for (i, n) in frames.enumerated() {
    body.append(UInt8(n))
    body.append(contentsOf: [UInt8](repeating: UInt8(i + 1), count: n))
  }
  body.append(contentsOf: tail)
  body.append(contentsOf: [UInt8](repeating: 0xAB, count: max(0, 440 - body.count)))
  d.append(contentsOf: body.prefix(440))
  return d
}

private func packet(_ seq: UInt64, _ seconds: Double, frames: Int = 5) -> StoredPacket {
  StoredPacket(
    seq: seq, time: t0.addingTimeInterval(seconds),
    frames: (0..<frames).map { _ in Data([0xF8, 0xFF, 0xFE]) })
}

@Suite struct OfflineTests {
  @Test func parsesPacketsAndStopsAtTheStrayLength() {
    // Five frames of 80 bytes fill 405 bytes; the sixth does not fit: the firmware writes its
    // length (80) and flushes, with stale bytes after it.
    let stray: [UInt8] = [80] + [UInt8](repeating: 7, count: 34)
    var data = packetBytes(at: t0, frames: [80, 80, 80, 80, 80], tail: stray)
    // The firmware never flushes a half-full block: two frames of 200 bytes, then a stray length.
    data.append(
      packetBytes(
        at: t0.addingTimeInterval(1), frames: [200, 200],
        tail: [80] + [UInt8](repeating: 9, count: 30)))
    data.append(Data([1, 2, 3]))  // a partial packet is left out
    let packets = StoredPackets.parse(data, firstSeq: 41)
    #expect(packets.map(\.seq) == [41, 42])
    let sizes = packets[0].frames.map(\.count)
    #expect(sizes == [80, 80, 80, 80, 80])
    #expect(packets[1].frames.map(\.count) == [200, 200])
    #expect(packets[1].time == t0.addingTimeInterval(1))
    // A stray length whose stale frame would end exactly at byte 440 is not a frame: the last
    // byte of a block is never filled.
    let edge = packetBytes(
      at: t0, frames: [200, 200], tail: [37] + [UInt8](repeating: 5, count: 37))
    #expect(StoredPackets.parse(edge, firstSeq: 0).first?.frames.count == 2)
  }

  @Test func remembersWhatTheAppWasDoingWhileAway() {
    var log = AwayLog()
    let conv = UUID()
    log.left(at: t0, recording: true, conversation: conv, submission: "s1")
    #expect(log.window(at: t0.addingTimeInterval(3600))?.recording == true)
    log.came(at: t0.addingTimeInterval(600))
    log.left(at: t0.addingTimeInterval(900), recording: false, conversation: nil, submission: nil)
    #expect(log.window(at: t0.addingTimeInterval(300))?.submission == "s1")
    #expect(log.window(at: t0.addingTimeInterval(700)) == nil)
    #expect(log.window(at: t0.addingTimeInterval(1000))?.recording == false)
    log.came(at: t0.addingTimeInterval(1200))
    log.prune(now: t0.addingTimeInterval(40 * 86400))
    #expect(log.windows.isEmpty)
  }

  @Test func sendsWhatWasRecordedAndDeletesWhatWasPaused() {
    var away = AwayLog()
    away.left(at: t0, recording: true, conversation: UUID(), submission: "cut")
    away.came(at: t0.addingTimeInterval(2000))
    away.left(at: t0.addingTimeInterval(3000), recording: false, conversation: nil, submission: nil)
    away.came(at: t0.addingTimeInterval(4000))
    let config = Configuration.defaults
    var packets: [StoredPacket] = []
    var seq: UInt64 = 0
    // Recorded right after the cut, then after a long silence, then while paused, then before
    // any window.
    for s in stride(from: 10.0, to: 70, by: 0.1) {
      packets.append(packet(seq, s.rounded()))
      seq += 1
    }
    for s in stride(from: 900.0, to: 960, by: 0.1) {
      packets.append(packet(seq, s.rounded()))
      seq += 1
    }
    for s in stride(from: 3100.0, to: 3130, by: 0.1) {
      packets.append(packet(seq, s.rounded()))
      seq += 1
    }
    for s in stride(from: -500.0, to: -480, by: 0.1) {
      packets.append(packet(seq, s.rounded()))
      seq += 1
    }
    let pieces = OfflinePlan.pieces(packets.sorted { $0.seq < $1.seq }, away: away, config: config)
    #expect(pieces.count == 4)
    #expect(pieces[0].action == .send(continues: "cut", conversation: away.windows[0].conversation))
    #expect(pieces[1].action == .send(continues: nil, conversation: nil))
    #expect(pieces[2].action == .discard)
    #expect(pieces[3].action == .ask)
    #expect(pieces[0].seqFirst == 0 && pieces[1].seqFirst == pieces[0].seqLast + 1)
  }

  @Test func asksInsteadOfDeletingWhenTheSettingSaysSo() {
    var away = AwayLog()
    away.left(at: t0, recording: false, conversation: nil, submission: nil)
    var config = Configuration.defaults
    config.offlineDropPaused = false
    let pieces = OfflinePlan.pieces([packet(0, 5), packet(1, 5)], away: away, config: config)
    #expect(pieces.map(\.action) == [.ask])
  }

  @Test func keepsPausesAsSpansAndCutsLongPieces() {
    var away = AwayLog()
    away.left(at: t0, recording: true, conversation: nil, submission: nil)
    var config = Configuration.defaults
    config.offlinePieceMax = 60
    // Speech, 20 s of silence, speech: one piece of two spans; then past 60 s a new piece.
    let packets = [packet(0, 1), packet(1, 1), packet(2, 21), packet(3, 22), packet(4, 90)]
    let pieces = OfflinePlan.pieces(packets, away: away, config: config, serverMax: nil)
    #expect(pieces.count == 2)
    #expect(pieces[0].spans.count == 2)
    #expect(pieces[0].spans[1].at == t0.addingTimeInterval(21 - 0.1))
    #expect(abs(pieces[0].seconds - 0.4) < 0.001)
    #expect(pieces[1].seqFirst == 4)
  }

  @Test func startsANewPieceWhenTheClockGoesBack() {
    var away = AwayLog()
    away.left(at: t0.addingTimeInterval(-1000), recording: true, conversation: nil, submission: nil)
    // The clock was set 218 s back in the middle: one piece would have a span before its start.
    let packets = [packet(0, 100), packet(1, 101), packet(2, -118), packet(3, -117)]
    let pieces = OfflinePlan.pieces(packets, away: away, config: .defaults)
    #expect(pieces.map(\.seqFirst) == [0, 2])
    for piece in pieces {
      #expect(piece.spans.allSatisfy { $0.at >= piece.startedAt && $0.at <= piece.endedAt })
    }
  }

  @Test func keepsPiecesUnderTheLimitWhenFramesOutrunTheClock() {
    var away = AwayLog()
    away.left(at: t0.addingTimeInterval(-10), recording: true, conversation: nil, submission: nil)
    var config = Configuration.defaults
    config.offlinePieceMax = 60
    // 1.2 s of frames for every second of clock, as a real piece refused at 1800.12 s had.
    let packets = (0..<100).map { packet(UInt64($0), Double($0), frames: 60) }
    let pieces = OfflinePlan.pieces(packets, away: away, config: config)
    #expect(pieces.count > 1)
    for piece in pieces {
      #expect(piece.endedAt.timeIntervalSince(piece.startedAt) <= 59)
      #expect(piece.seconds <= 59)
    }
    #expect(zip(pieces, pieces.dropFirst()).allSatisfy { $0.seqLast + 1 == $1.seqFirst })
  }

  @Test func addsOfflineConversationsAndFoldsAudioIntoOthers() {
    var log = ConversationLog()
    log.begin(at: t0)
    _ = log.attach(submissionID: "live", url: nil)
    log.end(at: t0.addingTimeInterval(300), status: .interrupted)
    let id = log.addOffline(
      start: t0.addingTimeInterval(1000), end: t0.addingTimeInterval(1200),
      submission: Submission(id: "off", url: nil))
    #expect(log.conversations.first?.id == id && log.conversations.first?.isOffline == true)
    let folded = log.addOfflineSeconds(42, toSubmission: "live")
    #expect(folded)
    #expect(log.conversations.last?.offlineSeconds == 42)
    let missing = log.addOfflineSeconds(1, toSubmission: "nope")
    #expect(!missing)
  }

  @Test func readsTheOfflineAdditionInTheHello() {
    let hello = ServerMessage.parse(
      #"{"type":"Hello","protocol":1,"features":["offline"],"offline_url":"/up","offline_max_seconds":900}"#
    )
    guard case .hello(let info)? = hello else {
      Issue.record("no hello")
      return
    }
    #expect(info.supports(.offline) && info.offlineURL == "/up" && info.offlineMaxSeconds == 900)
  }

  @Test func writesAnOggOpusFile() {
    let frames = (0..<120).map { i in
      Data([0xF8, 0xFF, 0xFE] + [UInt8](repeating: UInt8(i), count: i % 7))
    }
    let file = OggOpus.file(frames: frames)
    let bytes = [UInt8](file)
    // Pages: head, tags, then 50 + 50 + 20 frames; the last one ends the stream.
    var offset = 0
    var pages: [(flags: UInt8, granule: UInt64, crcOK: Bool)] = []
    while offset < bytes.count {
      #expect(Array(bytes[offset..<offset + 4]) == Array("OggS".utf8))
      let flags = bytes[offset + 5]
      let granule = (0..<8).reduce(UInt64(0)) { $0 | UInt64(bytes[offset + 6 + $1]) << ($1 * 8) }
      let count = Int(bytes[offset + 26])
      let body = bytes[(offset + 27)..<(offset + 27 + count)].reduce(0) { $0 + Int($1) }
      let length = 27 + count + body
      var page = Data(bytes[offset..<offset + length])
      let stored = (0..<4).reduce(UInt32(0)) { $0 | UInt32(page[22 + $1]) << ($1 * 8) }
      page.replaceSubrange(22..<26, with: [0, 0, 0, 0])
      pages.append((flags, granule, OggOpus.checksum(page) == stored))
      offset += length
    }
    #expect(pages.count == 5)
    #expect(pages.first?.flags == 0x02 && pages.last?.flags == 0x04)
    #expect(pages.last?.granule == 120 * 960)
    let checked = pages.filter { $0.crcOK }.count
    #expect(checked == pages.count)
    #expect(Array(bytes[28..<36]) == Array("OpusHead".utf8))
  }
}
