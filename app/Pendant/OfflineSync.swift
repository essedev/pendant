import Foundation
import Observation
import PendantKit

/// Brings the audio the pendant recorded in its memory to the server (docs/PROTOCOL.md,
/// `offline`; ARCHITECTURE, "Audio custody"; DECISIONS, "Offline audio from the pendant's
/// memory").
///
/// On connection, when the policy is Send and the server declares `offline`, it downloads the
/// memory into a file, cuts it into pieces with `OfflinePlan` (PendantKit, tested), deletes what
/// was recorded in pause, keeps what it cannot judge for the user to decide, and uploads the
/// rest one piece at a time. Custody: the firmware frees what it has sent and refuses to send it
/// again, so every byte goes to a file as it arrives; a read cut short, even by the app being
/// killed, is cut into pieces from that file, and a piece stays on the phone, as an Ogg file in
/// a manifest, until the server confirms it.
@MainActor @Observable
final class OfflineSync {
  /// What it is doing now.
  enum Activity: Equatable {
    case idle
    /// Downloading: packets read of those to read.
    case reading(done: UInt64, total: UInt64)
    /// Uploading: the piece being sent, from 1.
    case sending(index: Int, count: Int)
  }

  /// A piece waiting on the phone.
  struct Piece: Codable, Equatable, Identifiable {
    enum State: String, Codable {
      /// To send.
      case pending
      /// For the user to decide: the app did not know what it was doing when it was recorded.
      case asking
      /// The server refused it for good (422, 413): sending it again would fail again.
      case rejected
    }
    let id: UUID
    let key: String
    let seqFirst: UInt64
    let seqLast: UInt64
    let startedAt: Date
    let endedAt: Date
    let seconds: Double
    /// The runs of audio: when each starts and how many frames it has.
    let spans: [Span]
    /// The submission of the conversation it fills, when any.
    var continues: String?
    var state: State
    /// Failed uploads so far, and the last reason.
    var attempts: Int
    var lastError: String?

    struct Span: Codable, Equatable {
      let at: Date
      let frames: Int
    }
  }

  /// What is kept on disk between runs.
  private struct Manifest: Codable {
    var pieces: [Piece] = []
    /// The first packet not yet saved as a piece or judged: where the next read starts.
    var cursor: UInt64?
    /// The first packet of the read whose bytes are in the read file, until they are cut into
    /// pieces.
    var readingFrom: UInt64?
    var lastSync: Date?
    var lastDeleted: Date?
    var deletedSeconds: Double = 0
  }

  private(set) var activity: Activity = .idle
  /// Pieces waiting on the phone, to send or to decide.
  var pieces: [Piece] { manifest.pieces }
  /// When the last piece reached the server.
  var lastSync: Date? { manifest.lastSync }
  /// The offline audio recorded in pause and deleted, in total, and the last time.
  var deletedSeconds: Double { manifest.deletedSeconds }
  var lastDeleted: Date? { manifest.lastDeleted }
  /// Why the last upload failed, when it did.
  private(set) var problem: String?

  private var manifest: Manifest
  private let link: DeviceLink
  private let capture: CaptureCoordinator
  private let log: ProbeLog
  private let server: () -> ServerInfo
  private let session = URLSession(configuration: .ephemeral)
  private var readFile: FileHandle?
  private var readStart: UInt64 = 0
  private var readEnd: UInt64 = 0
  private var readBytes: UInt64 = 0
  /// Where the current run of reads began and where the memory ended, for the progress.
  private var readFrom: UInt64?
  private var lastWrite: UInt64 = 0
  private var uploadTask: Task<Void, Never>?
  private static let timeout: TimeInterval = 120

  private static let directory: URL = {
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appending(path: "offline")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }()
  private static let manifestURL = directory.appending(path: "manifest.json")
  private static let readURL = directory.appending(path: "read.bin")

  init(
    link: DeviceLink, capture: CaptureCoordinator, log: ProbeLog,
    server: @escaping () -> ServerInfo
  ) {
    self.link = link
    self.capture = capture
    self.log = log
    self.server = server
    manifest =
      (try? Data(contentsOf: Self.manifestURL)).flatMap {
        try? JSONDecoder().decode(Manifest.self, from: $0)
      } ?? Manifest()
    link.onStorageData = { [weak self] bytes in self?.received(bytes) }
    link.onStorageReadEnd = { [weak self] complete in self?.readEnded(complete: complete) }
  }

  /// Whether the server takes offline audio.
  var serverTakesOffline: Bool { server().supports(.offline) }

  /// Looks again: the ring was reported, the server introduced itself, recording stopped.
  func poke() {
    recoverRead()
    startReadIfDue()
    startUploads()
  }

  /// Recording started or stopped: a read gives way to the live audio unless the setting says.
  func recordingChanged(_ recording: Bool) {
    if recording, !capture.config.offlineReadWhileRecording, link.storageReading {
      link.stopStorageRead()
    } else {
      poke()
    }
  }

  /// Reads the memory now, whatever the conditions on recording: the button in the settings.
  func readNow() {
    startReadIfDue(force: true)
  }

  /// The user decided a piece the app could not judge.
  func decide(_ id: UUID, send: Bool) {
    guard let i = manifest.pieces.firstIndex(where: { $0.id == id }) else { return }
    if send {
      manifest.pieces[i].state = .pending
      save()
      startUploads()
    } else {
      delete(manifest.pieces[i], reason: "deleted by the user")
    }
  }

  // MARK: Reading

  /// The app stopped during a read: what reached the file is the only copy left, so it is cut
  /// into pieces before anything else. It waits for the pendant, whose id goes in the keys.
  private func recoverRead() {
    guard let from = manifest.readingFrom, link.ready, !link.storageReading, activity == .idle
    else { return }
    readStart = from
    readEnd = from
    readEnded(complete: false)
  }

  private func startReadIfDue(force: Bool = false) {
    let config = capture.config
    guard link.ready, !link.storageReading, link.ringRead == nil, activity == .idle,
      config.offlinePolicy == .send, serverTakesOffline, let info = link.ringInfo
    else { return }
    guard force || !capture.controller.recording || config.offlineReadWhileRecording else {
      return
    }
    // The firmware reads only from its pointer on, and moves it every couple of seconds of a
    // read: the cursor may be a little ahead of it, never usefully behind.
    var start = info.readSeq
    if let cursor = manifest.cursor, cursor > start, cursor <= info.writeSeq { start = cursor }
    if let cursor = manifest.cursor, cursor < info.readSeq {
      log.record("offlineGap", "\(cursor)-\(info.readSeq - 1) left the memory unread")
    }
    guard info.writeSeq > start else {
      readFrom = nil
      return
    }
    let chunk = UInt64(max(1, config.offlineReadChunk / StoredPackets.packetSeconds))
    let path = Self.readURL.path(percentEncoded: false)
    guard FileManager.default.createFile(atPath: path, contents: nil),
      let file = FileHandle(forWritingAtPath: path)
    else {
      log.record("offlineReadFailed", "cannot create \(path)")
      return
    }
    readFile = file
    readStart = start
    readEnd = min(info.writeSeq, start + chunk)
    readBytes = 0
    if readFrom == nil { readFrom = start }
    lastWrite = info.writeSeq
    manifest.cursor = start
    manifest.readingFrom = start
    save()
    activity = progress()
    log.record("offlineRead", "from \(start) to \(readEnd), memory to \(info.writeSeq)")
    link.readStorage(from: start, count: UInt32(readEnd - start))
  }

  private func received(_ bytes: Data) {
    guard let file = readFile else { return }
    do {
      try file.write(contentsOf: bytes)
    } catch {
      // The phone is full or the file is gone: the rest of this read would be lost.
      log.record("offlineReadFailed", error.localizedDescription)
      readFile = nil
      link.stopStorageRead()
      return
    }
    readBytes += UInt64(bytes.count)
    activity = progress()
  }

  /// Packets read of those to read, from where this run of reads started.
  private func progress() -> Activity {
    let from = readFrom ?? readStart
    let done =
      readStart - from + min(readBytes / UInt64(StoredPackets.packetBytes), readEnd - readStart)
    return .reading(done: done, total: max(lastWrite, readEnd) - from)
  }

  private func readEnded(complete: Bool) {
    try? readFile?.close()
    readFile = nil
    activity = .idle
    let data = (try? Data(contentsOf: Self.readURL)) ?? Data()
    try? FileManager.default.removeItem(at: Self.readURL)
    let packets = StoredPackets.parse(data, firstSeq: readStart)
    log.record(
      "offlineReadEnd", "\(complete ? "complete" : "cut short"), \(packets.count) packets")
    manifest.readingFrom = nil
    guard let lastSeq = packets.last?.seq else {
      if complete { manifest.cursor = readEnd }
      save()
      return
    }
    plan(packets)
    manifest.cursor = complete ? max(readEnd, lastSeq + 1) : lastSeq + 1
    save()
    // Everything read is now on the phone or judged: the memory may overwrite it.
    if link.ready { link.advanceStorage(to: manifest.cursor ?? lastSeq + 1) }
    startUploads()
  }

  private func plan(_ packets: [StoredPacket]) {
    let config = capture.config
    let pieces = OfflinePlan.pieces(
      packets, away: capture.away, config: config, serverMax: server().offlineMaxSeconds)
    let device = link.pendantID ?? "pendant"
    for p in pieces {
      switch p.action {
      case .discard:
        manifest.deletedSeconds += p.seconds
        manifest.lastDeleted = Date()
        log.record("offlineDeleted", "\(p.seqFirst)-\(p.seqLast), recorded in pause")
      case .send, .ask:
        let continuesID: String? = if case .send(let c, _) = p.action { c } else { nil }
        let piece = Piece(
          id: UUID(),
          key: "\(device):\(Int(p.startedAt.timeIntervalSince1970)):\(p.seqFirst)-\(p.seqLast)",
          seqFirst: p.seqFirst, seqLast: p.seqLast, startedAt: p.startedAt, endedAt: p.endedAt,
          seconds: p.seconds,
          spans: p.spans.map { Piece.Span(at: $0.at, frames: $0.frames.count) },
          continues: continuesID, state: p.action == .ask ? .asking : .pending, attempts: 0)
        do {
          try OggOpus.file(frames: p.frames).write(to: audioURL(piece.id), options: .atomic)
          manifest.pieces.append(piece)
        } catch {
          log.record("offlineSaveFailed", error.localizedDescription)
        }
      }
    }
  }

  // MARK: Uploading

  private func startUploads() {
    guard uploadTask == nil, serverTakesOffline,
      manifest.pieces.contains(where: { $0.state == .pending })
    else { return }
    uploadTask = Task { [weak self] in
      await self?.uploadAll()
      self?.uploadTask = nil
      // A long memory is read in chunks: the next one waits for this one's pieces.
      self?.startReadIfDue()
    }
  }

  private func uploadAll() async {
    let queue = manifest.pieces.filter { $0.state == .pending }
    for (n, piece) in queue.enumerated() {
      guard !Task.isCancelled else { break }
      activity = .sending(index: n + 1, count: queue.count)
      guard await upload(piece) else { break }
    }
    if case .sending = activity { activity = .idle }
  }

  /// Sends one piece; false when it failed and the rest should wait.
  private func upload(_ piece: Piece) async -> Bool {
    guard let credentials = Credentials.load(), let base = credentials.httpBase,
      let url = URL(
        string: server().offlineURL ?? ServerInfo.defaultOfflinePath, relativeTo: base)?
        .absoluteURL,
      let audio = try? Data(contentsOf: audioURL(piece.id))
    else {
      fail(piece, String(localized: "No server set up."))
      return false
    }
    let boundary = "pendant-\(piece.id.uuidString)"
    var request = credentials.get(url, timeout: Self.timeout)
    request.httpMethod = "POST"
    request.setValue(piece.key, forHTTPHeaderField: "Idempotency-Key")
    request.setValue(
      "multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
    request.httpBody = Self.body(
      piece, audio: audio, boundary: boundary, device: link.pendantID,
      language: capture.config.language)
    do {
      let (data, response) = try await session.data(for: request)
      let status = (response as? HTTPURLResponse)?.statusCode ?? 0
      log.record("offlineUpload", "\(piece.key), HTTP \(status)")
      switch status {
      case 200, 201:
        break
      case 409:
        // The server is still working on the same key: ask again when it says.
        let wait =
          (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After")
          .flatMap(Double.init) ?? capture.config.reconnectMaxDelay
        problem = String(localized: "The server is still working on this piece.")
        Task { [weak self] in
          try? await Task.sleep(for: .seconds(wait))
          self?.startUploads()
        }
        return false
      case 413, 422:
        reject(piece, Self.reason(data) ?? String(localized: "The server refused this piece."))
        return true
      default:
        fail(
          piece,
          status == 401
            ? String(localized: "The server rejected the token.")
            : String(localized: "The server answered with an error (\(status))."))
        return false
      }
      received(Self.answer(data), for: piece)
      return true
    } catch {
      log.record("offlineUpload", "\(piece.key), \(error.localizedDescription)")
      fail(piece, String(localized: "The server isn’t responding."))
      return false
    }
  }

  /// The server took a piece: it becomes a conversation, or more of the one it continues.
  private func received(_ answer: (submission: Submission?, continued: Bool), for piece: Piece) {
    if answer.continued, let id = answer.submission?.id,
      capture.addOfflineSeconds(piece.seconds, toSubmission: id)
    {
      log.record("offlineFolded", "\(piece.key) into \(id)")
    } else {
      capture.addOfflineConversation(
        start: piece.startedAt, end: piece.endedAt, submission: answer.submission)
    }
    manifest.pieces.removeAll { $0.id == piece.id }
    manifest.lastSync = Date()
    problem = nil
    try? FileManager.default.removeItem(at: audioURL(piece.id))
    save()
  }

  private func fail(_ piece: Piece, _ reason: String) {
    problem = reason
    if let i = manifest.pieces.firstIndex(where: { $0.id == piece.id }) {
      manifest.pieces[i].attempts += 1
      manifest.pieces[i].lastError = reason
    }
    save()
  }

  /// The server will not take a piece: it stays on the phone for the user to delete.
  private func reject(_ piece: Piece, _ reason: String) {
    guard let i = manifest.pieces.firstIndex(where: { $0.id == piece.id }) else { return }
    manifest.pieces[i].state = .rejected
    manifest.pieces[i].lastError = reason
    log.record("offlineRejected", "\(piece.key), \(reason)")
    save()
  }

  /// Deletes a piece the user gave up on.
  func discard(_ id: UUID) {
    guard let piece = manifest.pieces.first(where: { $0.id == id }) else { return }
    delete(piece, reason: "deleted by the user")
  }

  /// The reason in an error answer, `{"error": {"message": …}}`.
  static func reason(_ data: Data) -> String? {
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let error = object["error"] as? [String: Any]
    else { return nil }
    return error["message"] as? String
  }

  private func delete(_ piece: Piece, reason: String) {
    manifest.pieces.removeAll { $0.id == piece.id }
    try? FileManager.default.removeItem(at: audioURL(piece.id))
    log.record("offlineDeleted", "\(piece.key), \(reason)")
    save()
  }

  /// The multipart body: the metadata as JSON, then the Ogg Opus audio.
  static func body(
    _ piece: Piece, audio: Data, boundary: String, device: String?, language: String
  ) -> Data {
    let iso = ISO8601DateFormatter()
    var meta: [String: Any] = [
      "device": device ?? "pendant",
      "seq_first": piece.seqFirst,
      "seq_last": piece.seqLast,
      "started_at": iso.string(from: piece.startedAt),
      "ended_at": iso.string(from: piece.endedAt),
      "spans": piece.spans.map { ["at": iso.string(from: $0.at), "frames": $0.frames] },
      "continues": piece.continues ?? NSNull(),
    ]
    meta["language"] = language.isEmpty ? NSNull() : language
    let json = (try? JSONSerialization.data(withJSONObject: meta, options: [.sortedKeys])) ?? Data()
    var body = Data()
    func part(_ name: String, filename: String? = nil, type: String, _ content: Data) {
      body.append(Data("--\(boundary)\r\n".utf8))
      let file = filename.map { "; filename=\"\($0)\"" } ?? ""
      body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\(file)\r\n".utf8))
      body.append(Data("Content-Type: \(type)\r\n\r\n".utf8))
      body.append(content)
      body.append(Data("\r\n".utf8))
    }
    part("metadata", type: "application/json", json)
    part("audio", filename: "piece.ogg", type: "audio/ogg", audio)
    body.append(Data("--\(boundary)--\r\n".utf8))
    return body
  }

  /// The submission in the server's answer, and whether it folded the piece into another.
  static func answer(_ data: Data) -> (submission: Submission?, continued: Bool) {
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let id = object["id"] as? String
    else { return (nil, false) }
    let url = object["url"] as? String
    let expires = (object["expires_at"] as? String).flatMap(ISODate.parse)
    return (Submission(id: id, url: url, expiresAt: expires), object["continued"] as? Bool ?? false)
  }

  private func audioURL(_ id: UUID) -> URL {
    Self.directory.appending(path: "\(id.uuidString).ogg")
  }

  private func save() {
    do {
      try JSONEncoder().encode(manifest).write(to: Self.manifestURL, options: .atomic)
    } catch {
      log.record("offlineManifestFailed", error.localizedDescription)
    }
  }
}
