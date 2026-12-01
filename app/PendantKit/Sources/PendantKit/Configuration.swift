import Foundation

/// What a gesture on the pendant does, mapped in the configuration.
public enum GestureAction: String, Codable, Sendable, CaseIterable {
  /// Pause or resume the continuous recording.
  case toggleRecording
  /// Mark this moment in the conversation in progress.
  case bookmark
  /// Nothing.
  case none
}

/// When the pendant's LED is lit. The firmware decides its color; the app only its brightness
/// (`lib/core/led.c` at 3.0.21), which the pendant keeps while disconnected.
public enum LedPolicy: String, Codable, Sendable, CaseIterable {
  /// Lit while recording, off while paused: the LED tells people around that it records.
  case followRecording
  /// Always lit.
  case alwaysOn
  /// Always off.
  case alwaysOff
}

/// When the pendant vibrates for the warning of a pendant on without recording.
public enum IdleVibration: String, Codable, Sendable, CaseIterable {
  /// At every warning, the first and each repetition.
  case every
  /// At the first warning only; the repetitions are notifications on the phone.
  case first
  /// Never: notifications only.
  case never
}

/// The app's appearance.
public enum AppAppearance: String, Codable, Sendable, CaseIterable {
  /// Follows the phone.
  case system
  /// Always light.
  case light
  /// Always dark.
  case dark
}

/// What to do with the audio the pendant recorded away from the phone, when it comes back.
public enum OfflinePolicy: String, Codable, Sendable, CaseIterable {
  /// Download it, send what was recorded while recording with its real time, delete what was
  /// recorded in pause; only to a server that declares `offline`, otherwise it stays.
  case send
  /// Reset the pendant's memory.
  case clear
  /// Leave it; the oldest audio is overwritten when the memory is full.
  case keep
}

/// Behaviour values of the app: the schema with defaults and limits, stored on the phone.
///
/// A key missing from a stored document keeps its default, a value out of range is clamped and
/// an unknown enum value falls back to the default, so an older or partial document never
/// breaks the app (DECISIONS 2026-11-26, "Independent app").
public struct Configuration: Codable, Equatable, Sendable {
  /// A forward jump of the audio counter larger than this is a counter restart, not a loss.
  public var audioRestartGap: Int
  /// Seconds between two audio statistics entries in the log.
  public var audioStatsInterval: Double
  /// Seconds between two records of the pendant's and the phone's battery in the log, to
  /// measure the drain while recording and in pause.
  public var powerLogInterval: Double
  /// Seconds between two reads of battery and storage status.
  public var statusPollInterval: Double
  /// Log entries kept in memory; the file keeps everything.
  public var logScreenEntries: Int
  /// Language sent to the server with each conversation, ISO 639-1; empty lets the server decide.
  public var language: String
  /// Action of each gesture, keyed by gesture name (`singleTap`, `doubleTap`).
  public var gestures: [String: GestureAction]
  /// Whether the pendant vibrates to confirm an action.
  public var vibrationConfirm: Bool
  /// Unsubscribe from the pendant's audio while paused. Firmware 3.0.21 drops the packets
  /// of a connected phone that is not subscribed instead of sending them, so the pendant's
  /// radio rests; the microphone keeps running. Without audio iOS may suspend the app in a
  /// pause: the gestures still wake it.
  public var stopAudioInPause: Bool
  /// Vibration confirming a pause or the end of something.
  public var pauseVibration: Vibration
  /// Vibration confirming a resume or the start of something.
  public var resumeVibration: Vibration
  /// When the LED is lit.
  public var ledPolicy: LedPolicy
  /// LED brightness when lit, 0-100.
  public var ledBrightness: Int
  /// What to do with offline audio when the pendant comes back.
  public var offlinePolicy: OfflinePolicy
  /// Seconds between two WebSocket pings in silence.
  public var pingInterval: Double
  /// Longest wait between two reconnection attempts to the server, in seconds.
  public var reconnectMaxDelay: Double
  /// Seconds of audio kept while the server is unreachable; older audio is dropped past it.
  public var spoolSeconds: Double
  /// Delete the offline audio recorded while the app was paused instead of asking.
  public var offlineDropPaused: Bool
  /// Download the memory also while recording, when the radio carries the live audio too.
  public var offlineReadWhileRecording: Bool
  /// Seconds of silence after which offline audio starts a new piece, so a new conversation.
  public var offlinePieceGap: Double
  /// Longest piece of offline audio sent at once, in seconds.
  public var offlinePieceMax: Double
  /// Seconds of audio downloaded from the memory in one read: each read is cut into pieces and
  /// saved before the next, so a long memory never sits whole in the phone's memory.
  public var offlineReadChunk: Double
  /// Seconds of speech a piece of offline audio needs to be sent: with less, the pendant only
  /// heard noise (a click, a cough, a night of silence) and the piece is deleted. 0 sends all.
  public var offlineMinSpeech: Double
  /// Confidence, 0 to 1, from which the system's sound classifier counts a second as speech.
  public var offlineSpeechConfidence: Double
  /// Receive the transcripts the server announces and keep them with the conversations on the
  /// phone. Off, the app reads nothing back and forgets the transcripts it has.
  public var transcripts: Bool
  /// Seconds after a conversation closes before the first read of its transcript; the next
  /// reads double the wait.
  public var transcriptCheckFirst: Double
  /// Longest wait between two reads of a transcript, in seconds.
  public var transcriptCheckMax: Double
  /// Seconds after a conversation closes past which the app stops asking for its transcript.
  public var transcriptGiveUp: Double
  /// Longest wait, in seconds, for the server to finish closing a conversation before deleting
  /// it: it answers 409 with a `Retry-After` until then.
  public var deleteWaitMax: Double
  /// Notify when the pendant stays disconnected while recording.
  public var notifyDisconnect: Bool
  /// Seconds before that notification.
  public var disconnectNotifyAfter: Double
  /// Notify when the server stays unreachable while audio waits.
  public var notifyUplink: Bool
  /// Seconds before that notification.
  public var uplinkNotifyAfter: Double
  /// Notify when the pendant battery goes low.
  public var notifyBattery: Bool
  /// Battery percentage under which to notify.
  public var batteryThreshold: Int
  /// Warn, with a notification and a vibration, when the pendant stays on without recording:
  /// it drains its battery for nothing, as after a tap in a pocket. Firmware 3.0.21 cannot be
  /// switched off from the app; 3.0.24 can.
  public var notifyIdle: Bool
  /// Seconds connected without recording before that warning.
  public var idleNotifyAfter: Double
  /// Seconds between repetitions of that warning, until the recording starts or the pendant
  /// goes; 0 warns once.
  public var idleRepeatEvery: Double
  /// When the pendant vibrates for that warning.
  public var idleVibration: IdleVibration
  /// Notify before the app signature expires.
  public var notifySignature: Bool
  /// Days before the expiry for that notification.
  public var signatureDaysBefore: Int
  /// Show the Live Activity while recording.
  public var liveActivity: Bool
  /// Seconds of pause after which the Live Activity ends.
  public var liveActivityPauseEnd: Double
  /// Keep the Live Activity also in pause and with the pendant away, instead of ending it.
  public var liveActivityAlways: Bool
  /// Seconds within which the server resumes a conversation cut by a disconnection; it is the
  /// grace of `audio_stream`, mirrored here to tell the user what happened.
  public var resumeGrace: Double
  /// Seconds the connection test waits for the server before calling it unreachable.
  public var probeTimeout: Double
  /// Seconds of scanning without a pendant before the first launch shows the likely causes.
  public var searchPatience: Double
  /// Seconds connecting to a pendant that does not get ready before the first launch says it
  /// can't connect; the connection goes on underneath.
  public var linkPatience: Double
  /// Light, dark, or as the phone.
  public var appearance: AppAppearance
  /// The display surface of the theme.
  public var displayStyle: DisplayStyle
  /// The accent of the theme.
  public var accentStyle: AccentStyle
  /// The pendant's name, only in this app.
  public var pendantName: String

  /// The defaults.
  public static let defaults = Configuration()

  /// The default configuration.
  public init() {
    audioRestartGap = 4096
    audioStatsInterval = 30
    powerLogInterval = 600
    statusPollInterval = 60
    logScreenEntries = 300
    language = "it"
    gestures = ["doubleTap": .toggleRecording, "singleTap": .bookmark]
    vibrationConfirm = true
    stopAudioInPause = false
    pauseVibration = .short
    resumeVibration = .medium
    ledPolicy = .followRecording
    ledBrightness = 50
    offlinePolicy = .send
    pingInterval = 20
    reconnectMaxDelay = 30
    spoolSeconds = 1800
    offlineDropPaused = true
    offlineReadWhileRecording = false
    offlinePieceGap = 300
    offlinePieceMax = 1800
    offlineReadChunk = 1800
    offlineMinSpeech = 1
    offlineSpeechConfidence = 0.5
    transcripts = true
    transcriptCheckFirst = 60
    transcriptCheckMax = 900
    transcriptGiveUp = 86400
    deleteWaitMax = 60
    notifyDisconnect = true
    disconnectNotifyAfter = 120
    notifyUplink = true
    uplinkNotifyAfter = 120
    notifyBattery = true
    batteryThreshold = 20
    notifyIdle = true
    idleNotifyAfter = 300
    idleRepeatEvery = 900
    idleVibration = .every
    notifySignature = true
    signatureDaysBefore = 2
    liveActivity = true
    liveActivityPauseEnd = 600
    liveActivityAlways = false
    resumeGrace = 120
    probeTimeout = 10
    searchPatience = 30
    linkPatience = 20
    pendantName = "Omi"
    appearance = .system
    displayStyle = .graphite
    accentStyle = .ink
  }

  /// The action mapped to a button event, nil when the event is not a gesture.
  public func action(for event: ButtonEvent) -> GestureAction? {
    switch event {
    case .singleTap: gestures["singleTap"] ?? GestureAction.none
    case .doubleTap: gestures["doubleTap"] ?? GestureAction.none
    default: nil
    }
  }

  /// Opus frames the spool holds: the firmware sends one frame every 20 ms.
  public var spoolFrames: Int { Int(spoolSeconds * 50) }

  /// The LED brightness to write for a recording state, 0 meaning off.
  public func ledLevel(recording: Bool) -> Int {
    switch ledPolicy {
    case .alwaysOff: 0
    case .alwaysOn: ledBrightness
    case .followRecording: recording ? ledBrightness : 0
    }
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let d = Configuration.defaults
    func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
      ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
    }
    func number<T: Decodable & Comparable>(
      _ key: CodingKeys, _ fallback: T, _ range: ClosedRange<T>
    )
      -> T
    {
      min(max(value(key, fallback), range.lowerBound), range.upperBound)
    }
    audioRestartGap = number(.audioRestartGap, d.audioRestartGap, 1...32768)
    audioStatsInterval = number(.audioStatsInterval, d.audioStatsInterval, 1...3600)
    powerLogInterval = number(.powerLogInterval, d.powerLogInterval, 60...3600)
    statusPollInterval = number(.statusPollInterval, d.statusPollInterval, 5...3600)
    logScreenEntries = number(.logScreenEntries, d.logScreenEntries, 10...5000)
    let lang: String = value(.language, d.language)
    language = lang.isEmpty || lang.count == 2 ? lang.lowercased() : d.language
    var merged = d.gestures
    let raw: [String: String] = value(.gestures, [:])
    for (gesture, action) in raw where merged[gesture] != nil {
      if let known = GestureAction(rawValue: action) { merged[gesture] = known }
    }
    gestures = merged
    vibrationConfirm = value(.vibrationConfirm, d.vibrationConfirm)
    stopAudioInPause = value(.stopAudioInPause, d.stopAudioInPause)
    pauseVibration =
      Vibration(rawValue: value(.pauseVibration, d.pauseVibration.rawValue)) ?? d.pauseVibration
    resumeVibration =
      Vibration(rawValue: value(.resumeVibration, d.resumeVibration.rawValue)) ?? d.resumeVibration
    ledPolicy = LedPolicy(rawValue: value(.ledPolicy, d.ledPolicy.rawValue)) ?? d.ledPolicy
    ledBrightness = number(.ledBrightness, d.ledBrightness, 0...100)
    offlinePolicy =
      OfflinePolicy(rawValue: value(.offlinePolicy, d.offlinePolicy.rawValue)) ?? d.offlinePolicy
    pingInterval = number(.pingInterval, d.pingInterval, 5...90)
    reconnectMaxDelay = number(.reconnectMaxDelay, d.reconnectMaxDelay, 1...300)
    spoolSeconds = number(.spoolSeconds, d.spoolSeconds, 60...14400)
    offlineDropPaused = value(.offlineDropPaused, d.offlineDropPaused)
    offlineReadWhileRecording = value(.offlineReadWhileRecording, d.offlineReadWhileRecording)
    offlinePieceGap = number(.offlinePieceGap, d.offlinePieceGap, 30...3600)
    offlinePieceMax = number(.offlinePieceMax, d.offlinePieceMax, 60...7200)
    offlineReadChunk = number(.offlineReadChunk, d.offlineReadChunk, 60...14400)
    offlineMinSpeech = number(.offlineMinSpeech, d.offlineMinSpeech, 0...60)
    offlineSpeechConfidence = number(
      .offlineSpeechConfidence, d.offlineSpeechConfidence, 0.1...0.95)
    transcripts = value(.transcripts, d.transcripts)
    transcriptCheckFirst = number(.transcriptCheckFirst, d.transcriptCheckFirst, 10...3600)
    transcriptCheckMax = number(.transcriptCheckMax, d.transcriptCheckMax, 60...7200)
    transcriptGiveUp = number(.transcriptGiveUp, d.transcriptGiveUp, 3600...604800)
    deleteWaitMax = number(.deleteWaitMax, d.deleteWaitMax, 0...600)
    notifyDisconnect = value(.notifyDisconnect, d.notifyDisconnect)
    disconnectNotifyAfter = number(.disconnectNotifyAfter, d.disconnectNotifyAfter, 10...86400)
    notifyUplink = value(.notifyUplink, d.notifyUplink)
    uplinkNotifyAfter = number(.uplinkNotifyAfter, d.uplinkNotifyAfter, 10...86400)
    notifyBattery = value(.notifyBattery, d.notifyBattery)
    batteryThreshold = number(.batteryThreshold, d.batteryThreshold, 5...50)
    notifyIdle = value(.notifyIdle, d.notifyIdle)
    idleNotifyAfter = number(.idleNotifyAfter, d.idleNotifyAfter, 60...3600)
    idleRepeatEvery = number(.idleRepeatEvery, d.idleRepeatEvery, 0...3600)
    idleVibration =
      IdleVibration(rawValue: value(.idleVibration, d.idleVibration.rawValue)) ?? d.idleVibration
    notifySignature = value(.notifySignature, d.notifySignature)
    signatureDaysBefore = number(.signatureDaysBefore, d.signatureDaysBefore, 1...6)
    liveActivity = value(.liveActivity, d.liveActivity)
    liveActivityPauseEnd = number(.liveActivityPauseEnd, d.liveActivityPauseEnd, 0...28800)
    liveActivityAlways = value(.liveActivityAlways, d.liveActivityAlways)
    resumeGrace = number(.resumeGrace, d.resumeGrace, 0...3600)
    probeTimeout = number(.probeTimeout, d.probeTimeout, 3...60)
    searchPatience = number(.searchPatience, d.searchPatience, 10...300)
    linkPatience = number(.linkPatience, d.linkPatience, 5...300)
    let name: String = value(.pendantName, d.pendantName)
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    pendantName = trimmed.isEmpty ? d.pendantName : String(trimmed.prefix(32))
    appearance = AppAppearance(rawValue: value(.appearance, d.appearance.rawValue)) ?? d.appearance
    displayStyle =
      DisplayStyle(rawValue: value(.displayStyle, d.displayStyle.rawValue)) ?? d.displayStyle
    accentStyle =
      AccentStyle(rawValue: value(.accentStyle, d.accentStyle.rawValue)) ?? d.accentStyle
  }

  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(audioRestartGap, forKey: .audioRestartGap)
    try c.encode(audioStatsInterval, forKey: .audioStatsInterval)
    try c.encode(powerLogInterval, forKey: .powerLogInterval)
    try c.encode(statusPollInterval, forKey: .statusPollInterval)
    try c.encode(logScreenEntries, forKey: .logScreenEntries)
    try c.encode(language, forKey: .language)
    try c.encode(gestures.mapValues(\.rawValue), forKey: .gestures)
    try c.encode(vibrationConfirm, forKey: .vibrationConfirm)
    try c.encode(stopAudioInPause, forKey: .stopAudioInPause)
    try c.encode(pauseVibration.rawValue, forKey: .pauseVibration)
    try c.encode(resumeVibration.rawValue, forKey: .resumeVibration)
    try c.encode(ledPolicy.rawValue, forKey: .ledPolicy)
    try c.encode(ledBrightness, forKey: .ledBrightness)
    try c.encode(offlinePolicy.rawValue, forKey: .offlinePolicy)
    try c.encode(pingInterval, forKey: .pingInterval)
    try c.encode(reconnectMaxDelay, forKey: .reconnectMaxDelay)
    try c.encode(spoolSeconds, forKey: .spoolSeconds)
    try c.encode(offlineDropPaused, forKey: .offlineDropPaused)
    try c.encode(offlineReadWhileRecording, forKey: .offlineReadWhileRecording)
    try c.encode(offlinePieceGap, forKey: .offlinePieceGap)
    try c.encode(offlinePieceMax, forKey: .offlinePieceMax)
    try c.encode(offlineReadChunk, forKey: .offlineReadChunk)
    try c.encode(offlineMinSpeech, forKey: .offlineMinSpeech)
    try c.encode(offlineSpeechConfidence, forKey: .offlineSpeechConfidence)
    try c.encode(transcripts, forKey: .transcripts)
    try c.encode(transcriptCheckFirst, forKey: .transcriptCheckFirst)
    try c.encode(transcriptCheckMax, forKey: .transcriptCheckMax)
    try c.encode(transcriptGiveUp, forKey: .transcriptGiveUp)
    try c.encode(deleteWaitMax, forKey: .deleteWaitMax)
    try c.encode(notifyDisconnect, forKey: .notifyDisconnect)
    try c.encode(disconnectNotifyAfter, forKey: .disconnectNotifyAfter)
    try c.encode(notifyUplink, forKey: .notifyUplink)
    try c.encode(uplinkNotifyAfter, forKey: .uplinkNotifyAfter)
    try c.encode(notifyBattery, forKey: .notifyBattery)
    try c.encode(batteryThreshold, forKey: .batteryThreshold)
    try c.encode(notifyIdle, forKey: .notifyIdle)
    try c.encode(idleNotifyAfter, forKey: .idleNotifyAfter)
    try c.encode(idleRepeatEvery, forKey: .idleRepeatEvery)
    try c.encode(idleVibration.rawValue, forKey: .idleVibration)
    try c.encode(notifySignature, forKey: .notifySignature)
    try c.encode(signatureDaysBefore, forKey: .signatureDaysBefore)
    try c.encode(liveActivity, forKey: .liveActivity)
    try c.encode(liveActivityPauseEnd, forKey: .liveActivityPauseEnd)
    try c.encode(liveActivityAlways, forKey: .liveActivityAlways)
    try c.encode(resumeGrace, forKey: .resumeGrace)
    try c.encode(probeTimeout, forKey: .probeTimeout)
    try c.encode(searchPatience, forKey: .searchPatience)
    try c.encode(linkPatience, forKey: .linkPatience)
    try c.encode(pendantName, forKey: .pendantName)
    try c.encode(appearance.rawValue, forKey: .appearance)
    try c.encode(displayStyle.rawValue, forKey: .displayStyle)
    try c.encode(accentStyle.rawValue, forKey: .accentStyle)
  }

  private enum CodingKeys: String, CodingKey {
    case audioRestartGap, audioStatsInterval, powerLogInterval, statusPollInterval,
      logScreenEntries, language
    case gestures, vibrationConfirm, stopAudioInPause, pauseVibration, resumeVibration, ledPolicy,
      ledBrightness
    case offlinePolicy, pingInterval, reconnectMaxDelay, spoolSeconds, notifyDisconnect
    case disconnectNotifyAfter, notifyUplink, uplinkNotifyAfter, notifyBattery, batteryThreshold
    case notifyIdle, idleNotifyAfter, idleRepeatEvery, idleVibration, notifySignature,
      signatureDaysBefore, liveActivity,
      liveActivityPauseEnd, liveActivityAlways
    case resumeGrace, pendantName, appearance, displayStyle, accentStyle
    case transcripts, transcriptCheckFirst, transcriptCheckMax, transcriptGiveUp, deleteWaitMax
    case offlineDropPaused, offlineReadWhileRecording, offlinePieceGap, offlinePieceMax,
      offlineReadChunk, offlineMinSpeech, offlineSpeechConfidence
    case probeTimeout, searchPatience, linkPatience
  }
}
