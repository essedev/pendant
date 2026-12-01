import Foundation

/// The audio the pendant records to its memory while away from the phone, and what the app does
/// with it (docs/PROTOCOL.md, `offline`; DECISIONS, "Offline audio from the pendant's memory").
///
/// The firmware writes to its memory only while disconnected and streams only while connected,
/// so offline audio never repeats the live stream. The app reads the memory, cuts it into pieces
/// by time, and decides each piece by what the app was doing when the pendant went away:
/// recording (send it, the first piece inside the interrupted conversation), paused (delete it,
/// it was never meant to be recorded), unknown (ask).

/// One packet of the pendant's memory: about 100 ms of Opus frames with the time it was written.
public struct StoredPacket: Equatable, Sendable {
  /// Its place in the ring.
  public let seq: UInt64
  /// When the firmware wrote it: the end of its frames, to the second.
  public let time: Date
  /// Opus frames of 20 ms at 16 kHz.
  public let frames: [Data]

  public init(seq: UInt64, time: Date, frames: [Data]) {
    self.seq = seq
    self.time = time
    self.frames = frames
  }
}

/// The packets of a read of the memory (`sd_card.c`, `transport.c` at 3.0.21).
public enum StoredPackets {
  /// Bytes of a packet: a 4-byte big-endian UTC time and 440 bytes of frames.
  public static let packetBytes = 444
  /// Bytes of frames in a packet, each as `[length][frame]`.
  public static let audioBytes = 440
  /// Seconds of audio in a packet, about: five frames of 20 ms. For estimates on screen only.
  public static let packetSeconds = 0.1

  /// The packets in the bytes of a read that started at `firstSeq`; a trailing partial packet
  /// is left out.
  ///
  /// The firmware fills only the first 439 bytes of a block (`MAX_WRITE_SIZE - 1`) frame by
  /// frame and, when the next frame does not fit, writes its length byte without the frame and
  /// flushes the block, whose tail keeps bytes of earlier blocks: a frame is taken only while it
  /// ends within the 439 bytes, so the stray length ends the block. Checked on a real dump:
  /// every frame taken this way decodes.
  public static func parse(_ data: Data, firstSeq: UInt64) -> [StoredPacket] {
    let bytes = [UInt8](data)
    var out: [StoredPacket] = []
    var offset = 0
    var seq = firstSeq
    while offset + packetBytes <= bytes.count {
      let seconds =
        UInt32(bytes[offset]) << 24 | UInt32(bytes[offset + 1]) << 16
        | UInt32(bytes[offset + 2]) << 8 | UInt32(bytes[offset + 3])
      var frames: [Data] = []
      var at = offset + 4
      let end = offset + packetBytes
      let filled = end - 1
      while at < filled {
        let length = Int(bytes[at])
        guard length > 0, at + 1 + length <= filled else { break }
        frames.append(Data(bytes[(at + 1)..<(at + 1 + length)]))
        at += 1 + length
      }
      if seconds > 0 {
        out.append(
          StoredPacket(
            seq: seq, time: Date(timeIntervalSince1970: TimeInterval(seconds)), frames: frames))
      }
      offset = end
      seq += 1
    }
    return out
  }
}

/// A time the pendant was away from the phone, and what the app was doing when it left.
public struct AwayWindow: Codable, Equatable, Sendable {
  /// When the pendant went away.
  public let from: Date
  /// When it came back; nil while away.
  public var to: Date?
  /// Whether the app was recording when it went away.
  public let recording: Bool
  /// The conversation cut by the disconnection, when recording.
  public let conversation: UUID?
  /// Its submission on the server, when the server announced one.
  public let submission: String?

  public init(
    from: Date, to: Date? = nil, recording: Bool, conversation: UUID? = nil,
    submission: String? = nil
  ) {
    self.from = from
    self.to = to
    self.recording = recording
    self.conversation = conversation
    self.submission = submission
  }

  /// Whether a moment falls in the window.
  public func contains(_ date: Date) -> Bool {
    date >= from && date <= (to ?? .distantFuture)
  }
}

/// The windows of the last days, kept to judge the packets the memory still holds.
public struct AwayLog: Codable, Equatable, Sendable {
  public private(set) var windows: [AwayWindow] = []

  /// Days kept: longer than any memory holds unread audio in practice.
  public static let retentionDays = 30

  public init(windows: [AwayWindow] = []) { self.windows = windows }

  /// The pendant went away; an open window left by a crash is closed at the same moment.
  public mutating func left(
    at date: Date, recording: Bool, conversation: UUID?, submission: String?
  ) {
    came(at: date)
    windows.append(
      AwayWindow(
        from: date, recording: recording, conversation: conversation, submission: submission))
  }

  /// The pendant came back.
  public mutating func came(at date: Date) {
    for i in windows.indices where windows[i].to == nil { windows[i].to = date }
  }

  /// The window holding a moment, the latest if two touch.
  public func window(at date: Date) -> AwayWindow? {
    windows.last { $0.contains(date) }
  }

  /// Drops windows older than the retention.
  public mutating func prune(now: Date) {
    let limit = now.addingTimeInterval(-Double(Self.retentionDays) * 86400)
    windows.removeAll { ($0.to ?? now) < limit }
  }
}

/// A run of packets with no pause between them: it starts at `at` and lasts its frames.
public struct OfflineSpan: Equatable, Sendable {
  public let at: Date
  public let frames: [Data]
  /// Seconds of audio.
  public var seconds: Double { Double(frames.count) * OfflinePlan.frameSeconds }
}

/// A piece of the memory and what to do with it.
public struct OfflinePiece: Equatable, Sendable {
  /// What the app does with a piece.
  public enum Action: Equatable, Sendable {
    /// Send it; `continues` is the submission of the conversation it fills, when any.
    case send(continues: String?, conversation: UUID?)
    /// Delete it: the app was paused when it was recorded.
    case discard
    /// Ask: the app does not know what it was doing then (installed after, or its log lost).
    case ask
  }

  public let seqFirst: UInt64
  public let seqLast: UInt64
  public let spans: [OfflineSpan]
  public let action: Action

  /// When the audio starts.
  public var startedAt: Date { spans.first?.at ?? .distantPast }
  /// When it ends.
  public var endedAt: Date {
    guard let last = spans.last else { return .distantPast }
    return last.at.addingTimeInterval(last.seconds)
  }
  /// Seconds of audio, pauses left out.
  public var seconds: Double { spans.reduce(0) { $0 + $1.seconds } }
  /// Every frame, in order.
  public var frames: [Data] { spans.flatMap(\.frames) }
}

/// How the memory is cut into pieces and judged.
public enum OfflinePlan {
  /// Seconds of one Opus frame.
  public static let frameSeconds = 0.02

  /// The pieces of `packets`, in order.
  ///
  /// A new piece starts when the judgement changes, after a silence longer than
  /// `offlinePieceGap`, when the time goes back, or past `offlinePieceMax` (and the server's
  /// limit when it declares one).
  /// Inside a piece a new span starts after more than a second without packets: the pendant
  /// stops writing in silence, and the server puts the silence back from the spans' times. The
  /// first piece of a window recorded while recording continues the interrupted conversation
  /// when it starts within the resume grace of the disconnection; the rest are new
  /// conversations.
  public static func pieces(
    _ packets: [StoredPacket], away: AwayLog, config: Configuration, serverMax: Double? = nil
  ) -> [OfflinePiece] {
    let maxSeconds = min(config.offlinePieceMax, serverMax ?? .infinity)
    var out: [OfflinePiece] = []
    var current: [StoredPacket] = []
    var currentAction: OfflinePiece.Action?

    func action(for p: StoredPacket) -> OfflinePiece.Action {
      guard let w = away.window(at: p.time) else { return .ask }
      guard w.recording else { return config.offlineDropPaused ? .discard : .ask }
      return .send(continues: nil, conversation: nil)
    }
    func close() {
      guard let action = currentAction, !current.isEmpty else { return }
      var spans: [OfflineSpan] = []
      var run: [StoredPacket] = []
      func flush() {
        guard let first = run.first else { return }
        let frames = run.flatMap(\.frames)
        // A packet's time is when it was written, at the end of its frames.
        let at = first.time.addingTimeInterval(-Double(first.frames.count) * frameSeconds)
        spans.append(OfflineSpan(at: at, frames: frames))
        run = []
      }
      for p in current {
        if let last = run.last, p.time.timeIntervalSince(last.time) > 1 { flush() }
        run.append(p)
      }
      flush()
      var resolved = action
      if case .send = action, let w = away.window(at: current[0].time), w.recording,
        current[0].time.timeIntervalSince(w.from) <= config.resumeGrace + 5,
        !out.contains(where: {
          if case .send(let c, _) = $0.action { c != nil && c == w.submission } else { false }
        })
      {
        resolved = .send(continues: w.submission, conversation: w.conversation)
      }
      out.append(
        OfflinePiece(
          seqFirst: current[0].seq, seqLast: current[current.count - 1].seq, spans: spans,
          action: resolved))
      current = []
    }
    // Where the piece and its last span start, and their frames, as `close` will send them: the
    // limit is checked on those, since a span's frames can run past its packets' times.
    var pieceStart = Date.distantPast
    var spanStart = Date.distantPast
    var pieceFrames = 0
    var spanFrames = 0
    for p in packets where !p.frames.isEmpty {
      let a = action(for: p)
      let start = p.time.addingTimeInterval(-Double(p.frames.count) * frameSeconds)
      var newSpan = true
      if let last = current.last {
        let gap = p.time.timeIntervalSince(last.time)
        newSpan = gap > 1
        let end =
          newSpan
          ? p.time
          : spanStart.addingTimeInterval(Double(spanFrames + p.frames.count) * frameSeconds)
        let length = max(
          end.timeIntervalSince(pieceStart), Double(pieceFrames + p.frames.count) * frameSeconds)
        // A second of margin under the limit, which the server checks on both lengths. A time
        // going back (the clock set again) would put a span before the piece's start.
        if a != currentAction || gap > config.offlinePieceGap || gap < 0
          || length > maxSeconds - 1 || away.window(at: p.time) != away.window(at: last.time)
        {
          close()
          newSpan = true
        }
      }
      if current.isEmpty {
        currentAction = a
        pieceStart = start
        pieceFrames = 0
      }
      if newSpan {
        spanStart = start
        spanFrames = 0
      }
      current.append(p)
      pieceFrames += p.frames.count
      spanFrames += p.frames.count
    }
    close()
    return out
  }
}

/// Opus frames in an Ogg container (RFC 7845), the form servers and ffmpeg read.
public enum OggOpus {
  /// The file for mono frames of 20 ms recorded at `sampleRate`.
  public static func file(frames: [Data], sampleRate: UInt32 = 16000, serial: UInt32 = 1) -> Data {
    var out = Data()
    var page: UInt32 = 0
    var head = Data("OpusHead".utf8)
    head.append(1)  // version
    head.append(1)  // channels
    head.append(contentsOf: le16(0))  // pre-skip
    head.append(contentsOf: le32(sampleRate))
    head.append(contentsOf: le16(0))  // output gain
    head.append(0)  // mapping family
    out.append(
      Self.page([head], granule: 0, serial: serial, sequence: page, flags: 0x02))
    page += 1
    var tags = Data("OpusTags".utf8)
    let vendor = Data("pendant".utf8)
    tags.append(contentsOf: le32(UInt32(vendor.count)))
    tags.append(vendor)
    tags.append(contentsOf: le32(0))
    out.append(Self.page([tags], granule: 0, serial: serial, sequence: page, flags: 0))
    page += 1
    // 960 samples at 48 kHz per 20 ms frame, the unit of Opus granule positions.
    var granule: UInt64 = 0
    var batch: [Data] = []
    var segments = 0
    for (i, frame) in frames.enumerated() {
      let needed = frame.count / 255 + 1
      if segments + needed > 255 || batch.count == 50 {
        out.append(Self.page(batch, granule: granule, serial: serial, sequence: page, flags: 0))
        page += 1
        batch = []
        segments = 0
      }
      batch.append(frame)
      segments += needed
      granule += 960
      if i == frames.count - 1 {
        out.append(Self.page(batch, granule: granule, serial: serial, sequence: page, flags: 0x04))
      }
    }
    return out
  }

  private static func page(
    _ packets: [Data], granule: UInt64, serial: UInt32, sequence: UInt32, flags: UInt8
  ) -> Data {
    var lacing: [UInt8] = []
    for p in packets {
      var n = p.count
      while n >= 255 {
        lacing.append(255)
        n -= 255
      }
      lacing.append(UInt8(n))
    }
    var page = Data("OggS".utf8)
    page.append(0)
    page.append(flags)
    page.append(contentsOf: le64(granule))
    page.append(contentsOf: le32(serial))
    page.append(contentsOf: le32(sequence))
    page.append(contentsOf: le32(0))  // checksum, filled below
    page.append(UInt8(lacing.count))
    page.append(contentsOf: lacing)
    for p in packets { page.append(p) }
    let crc = checksum(page)
    page.replaceSubrange(22..<26, with: le32(crc))
    return page
  }

  /// The Ogg checksum: CRC-32 with polynomial 0x04C11DB7, no reflection, initial value 0.
  static func checksum(_ data: Data) -> UInt32 {
    var crc: UInt32 = 0
    for byte in data {
      crc = (crc << 8) ^ table[Int(((crc >> 24) & 0xFF) ^ UInt32(byte))]
    }
    return crc
  }

  private static let table: [UInt32] = (0..<256).map { i in
    var r = UInt32(i) << 24
    for _ in 0..<8 { r = r & 0x8000_0000 != 0 ? (r << 1) ^ 0x04C1_1DB7 : r << 1 }
    return r
  }

  private static func le16(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8)] }
  private static func le32(_ v: UInt32) -> [UInt8] { (0..<4).map { UInt8((v >> ($0 * 8)) & 0xFF) } }
  private static func le64(_ v: UInt64) -> [UInt8] { (0..<8).map { UInt8((v >> ($0 * 8)) & 0xFF) } }
}
