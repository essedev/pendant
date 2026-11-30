import Foundation
import PendantKit

/// Scenes for simulator screenshots, chosen with `-demo <scene>` at launch.
///
/// Each scene fixes the clock at 17:42 of 26 November 2026 and fills the screens with the
/// states of the mock (docs/concepts/concept-b-app.html): the real views render them, with no
/// pendant and no server.
enum DemoScene: String, CaseIterable {
  case homeRec = "home.rec"
  case homePause = "home.pause"
  case homeOff = "home.off"
  case homeQueue = "home.queue"
  case homeCharge = "home.charge"
  case homeLow = "home.low"
  case homeBluetoothOff = "home.btoff"
  case homeCut = "home.cut"
  case homeFirst = "home.first"
  case homeBusy = "home.busy"
  case homeOffline = "home.offline"
  case homeOfflineAsk = "home.offline.ask"
  case homeDenied = "home.denied"
  case homeToken = "home.token"
  case homeFull = "home.full"
  case homeFirmware = "home.fw"
  case today
  case yesterday = "today.yesterday"
  case emptyDay = "today.empty"
  case conversationLive = "conv.live"
  case conversationSent = "conv.sent"
  case conversationCut = "conv.cut"
  case conversationTranscribing = "conv.transcribing"
  case transcript
  case transcriptSearch = "transcript.search"
  case settings
  case pagePendant = "page.pendant"
  case pagePendantOff = "page.pendant.off"
  case pageGestures = "page.gestures"
  case pageOffline = "page.offline"
  case pageNotifications = "page.notifications"
  case pageServer = "page.server"
  case pageServerFail = "page.server.fail"
  case pageControls = "page.controls"
  case pageControlsGuide = "page.controls.guide"
  case pageControlsPause = "page.controls.pause"
  case pageControlsOff = "page.controls.off"
  case pageAdvanced = "page.advanced"
  case pageInfo = "page.info"
  case pageLicenses = "page.licenses"
  case pageTheme = "page.theme"
  case obWelcome = "ob.welcome"
  case obBluetooth = "ob.bluetooth"
  case obDenied = "ob.denied"
  case obSearch = "ob.search"
  case obFound = "ob.found"
  case obLinking = "ob.linking"
  case obStuck = "ob.stuck"
  case obLinked = "ob.linked"
  case obNone = "ob.none"
  case obServer = "ob.server"
  case obServerTesting = "ob.server.testing"
  case obServerFail = "ob.server.fail"
  case obNotifications = "ob.notifications"
  case obDone = "ob.done"

  /// The fixed clock of every scene.
  var now: Date { Self.at(17, 42) }

  private static func at(_ hour: Int, _ minute: Int, day: Int = 26, second: Int = 0) -> Date {
    Calendar.current.date(
      from: DateComponents(
        year: 2026, month: 11, day: day, hour: hour, minute: minute, second: second))!
  }

  var tab: AppModel.Tab {
    switch self {
    case .today, .yesterday, .emptyDay, .conversationLive, .conversationSent, .conversationCut,
      .conversationTranscribing, .transcript, .transcriptSearch:
      .today
    case .settings, .pagePendant, .pagePendantOff, .pageGestures, .pageOffline, .pageNotifications,
      .pageServer, .pageServerFail, .pageControls, .pageControlsGuide, .pageControlsPause,
      .pageControlsOff, .pageAdvanced, .pageInfo, .pageLicenses,
      .pageTheme:
      .settings
    default: .now
    }
  }

  var settingsPath: [AppModel.Page] {
    switch self {
    case .pagePendant, .pagePendantOff: [.pendant]
    case .pageGestures: [.gestures]
    case .pageOffline: [.offline]
    case .pageNotifications: [.notifications]
    case .pageServer, .pageServerFail: [.server]
    case .pageControls, .pageControlsGuide, .pageControlsPause, .pageControlsOff:
      [.systemControls]
    case .pageAdvanced: [.advanced]
    case .pageInfo: [.info]
    case .pageLicenses: [.info, .licenses]
    case .pageTheme: [.theme]
    default: []
    }
  }

  /// The conversation pushed on Oggi.
  var todayPath: [UUID] {
    switch self {
    case .conversationLive: [Fixture.live]
    case .conversationSent: [Fixture.morning]
    case .conversationCut: [Fixture.cut]
    case .conversationTranscribing: [Fixture.latest]
    case .transcript, .transcriptSearch: [Fixture.morning]
    default: []
    }
  }

  /// The transcript page open over its conversation.
  var opensTranscript: Bool { self == .transcript || self == .transcriptSearch }

  /// The search typed on the transcript page.
  var transcriptQuery: String? { self == .transcriptSearch ? "consegna" : nil }

  /// Days back on Oggi.
  var dayOffset: Int {
    switch self {
    case .yesterday: 1
    case .emptyDay: 2
    default: 0
    }
  }

  var onboarding: AppModel.OnboardingStep? {
    switch self {
    case .obWelcome: .welcome
    case .obBluetooth: .bluetooth
    case .obDenied: .denied
    case .obSearch, .obFound, .obLinking, .obStuck, .obLinked, .obNone: .search
    case .obServer, .obServerTesting, .obServerFail: .server
    case .obNotifications: .notifications
    case .obDone: .done
    default: nil
    }
  }

  /// The search state of the first launch.
  var search: SearchStateDemo {
    switch self {
    case .obFound: .found
    case .obLinking: .linking
    case .obStuck: .stuck
    case .obLinked: .linked
    case .obNone: .none
    default: .scanning
    }
  }

  /// The search states, mirrored for scenes.
  enum SearchStateDemo { case scanning, found, linking, stuck, linked, none }

  var config: Configuration { .defaults }

  var credentials: Credentials? {
    Credentials(
      url: URL(string: "wss://server.example.com/api/audio-stream/ws")!, token: "demo-7f3a")
  }

  var probeOutcome: ServerProbeOutcome {
    [.obServerFail, .pageServerFail].contains(self) ? .unreachable : .ok
  }

  /// The connection test as the scene opens: running, with an outcome, or not tried.
  var probeShown: (probing: Bool, outcome: ServerProbeOutcome?) {
    switch self {
    case .obServerTesting: (true, nil)
    case .obServer, .obServerFail, .pageServerFail: (false, probeOutcome)
    default: (false, nil)
    }
  }

  /// A server that introduces itself with the additions the app knows.
  var serverInfo: ServerInfo {
    ServerInfo(protocolVersion: 1, features: ["submission", "delete", "offline"], resumeGrace: 120)
  }

  /// The offline audio of the scene.
  var offlineStatus: OfflineStatus {
    func piece(_ h: Int, _ m: Int, minutes: Double, asking: Bool = false) -> OfflineSync.Piece {
      let start = Self.at(h, m)
      return OfflineSync.Piece(
        id: UUID(), key: "demo-\(h)-\(m)", seqFirst: 0, seqLast: 0, startedAt: start,
        endedAt: start.addingTimeInterval(minutes * 60), seconds: minutes * 60,
        spans: [], continues: nil, state: asking ? .asking : .pending, attempts: 0)
    }
    var s = OfflineStatus(serverTakesOffline: true)
    s.inPendant = 0
    s.memoryUsed = 0.004
    s.lastSync = Self.at(16, 2)
    switch self {
    case .homeOffline:
      s.activity = .reading(done: 1800, total: 7200)
      s.inPendant = 12 * 60
    case .homeOfflineAsk:
      s.asking = [piece(7, 40, minutes: 6, asking: true)]
    case .pageOffline:
      s.inPendant = 12 * 60
      s.memoryUsed = 0.03
      s.toSend = [piece(15, 30, minutes: 5), piece(15, 41, minutes: 3)]
      s.asking = [piece(7, 40, minutes: 6, asking: true)]
      s.deletedSeconds = 4 * 60
    default:
      break
    }
    return s
  }

  var snapshot: AppModel.Snapshot {
    let n = now
    var s = AppModel.Snapshot(
      mode: .recording, since: n.addingTimeInterval(-728), battery: 84,
      serverHost: "server.example.com", serverState: .online, level: -16.7, firmware: "3.0.21")
    switch self {
    case .homePause, .homeBusy, .homeOffline, .homeOfflineAsk, .pageControlsPause:
      s.mode = .paused
      s.since = n.addingTimeInterval(-130)
    case .homeOff, .pageControlsOff:
      s.mode = .disconnected
      s.since = n.addingTimeInterval(-182)
      s.battery = nil
    case .homeQueue:
      s.queuedSeconds = 120
      s.serverState = .unreachable
      s.serverFailingSince = n.addingTimeInterval(-150)
    case .homeCharge:
      s.battery = 62
      s.charging = true
    case .homeLow:
      s.battery = 12
      s.notice = .batteryLow
    case .homeBluetoothOff:
      s.mode = .bluetoothOff
      s.since = n.addingTimeInterval(-45)
      s.battery = nil
      s.notice = .bluetoothOff
    case .homeCut:
      s.mode = .disconnected
      s.since = n.addingTimeInterval(-48)
      s.battery = nil
      s.resumesUntil = n.addingTimeInterval(72)
    case .homeFirst:
      s.since = n.addingTimeInterval(-12)
    case .homeDenied:
      s.mode = .denied
      s.since = n.addingTimeInterval(-318)
      s.battery = nil
      s.notice = .bluetoothDenied
    case .homeToken:
      s.queuedSeconds = 180
      s.serverState = .tokenRejected
      s.serverFailingSince = Self.at(17, 39)
      s.notice = .tokenRejected
    case .homeFull:
      s.since = n.addingTimeInterval(-2468)
      s.queuedSeconds = 27 * 60
      s.serverState = .unreachable
      s.serverFailingSince = Self.at(17, 15)
      s.notice = .queueNearlyFull
    case .homeFirmware:
      s.firmware = "3.0.24"
      s.notice = .firmwareUnsupported
    default:
      break
    }
    return s
  }

  var device: AppModel.Device {
    let away: Set<DemoScene> = [
      .homeOff, .homeCut, .homeBluetoothOff, .homeDenied, .pagePendantOff, .pageControlsOff,
    ]
    if away.contains(self) {
      return AppModel.Device(connected: false, lastSeen: Self.at(17, 39))
    }
    return AppModel.Device(
      connected: true, battery: 84, firmware: "3.0.21", micGain: 6, pendingPackets: 53)
  }

  var conversations: ConversationLog {
    if self == .homeFirst { return ConversationLog(conversations: [Fixture.liveConversation(now)]) }
    if self == .homeBusy { return Fixture.log(now: now, busy: true) }
    return Fixture.log(now: now)
  }

  /// The conversations of the mock.
  enum Fixture {
    static let live = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    static let morning = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    static let cut = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
    static let latest = UUID(uuidString: "00000000-0000-0000-0000-000000000004")!

    /// The submission of a conversation whose transcript arrived.
    static var transcribed: Submission {
      var op = Submission(id: "demo-morning", url: nil)
      op.status = .done
      op.transcript = Transcript(
        language: "it", duration: 2892,
        segments: [
          .init(
            speaker: "0", start: 5,
            text:
              "Allora, partiamo dal calendario delle consegne, così fissiamo le date prima di tutto il resto."
          ),
          .init(speaker: "0", start: 116, text: "La prima consegna è fissata per il 12, giusto?"),
          .init(
            speaker: "1", start: 227,
            text:
              "Sì, il 12. Ma la parte dei test la sposterei alla settimana dopo, altrimenti la facciamo di corsa."
          ),
          .init(
            speaker: "2", start: 339,
            text:
              "Sono d’accordo. Per i test servono almeno tre giorni pieni, e il 9 e il 10 sono già occupati dal rilascio dell’app."
          ),
          .init(
            speaker: "0", start: 450,
            text: "Va bene, allora la consegna resta il 12 e i test li mettiamo dal 15 al 17."),
          .init(
            speaker: "1", start: 561,
            text:
              "Bisogna avvisare il cliente però, perché nel contratto c’è scritto che i test sono compresi nella prima consegna."
          ),
          .init(
            speaker: "0", start: 672,
            text: "Giusto. Lo scrivo io stasera, con le date nuove e il motivo."),
          .init(
            speaker: "2", start: 784,
            text: "Mettici anche che la seconda consegna non si sposta, così non si preoccupa."),
          .init(
            speaker: "1", start: 895,
            text:
              "Passiamo al budget? Abbiamo speso il sessanta per cento e siamo a metà del progetto."
          ),
          .init(
            speaker: "0", start: 1006,
            text:
              "Il sessanta per cento è un po’ sopra, ma ci sono dentro le licenze dell’anno, che non si ripetono."
          ),
          .init(
            speaker: "2", start: 1117,
            text: "Se togliamo le licenze siamo intorno al quarantacinque, che è in linea."),
          .init(
            speaker: "1", start: 1229,
            text:
              "Allora lo scriviamo così nel resoconto: speso il sessanta, di cui quindici di licenze annuali."
          ),
          .init(
            speaker: "2", start: 1340,
            text:
              "Poi c’è la questione del server di prova: è lento, e i test di carico lì non dicono niente."
          ),
          .init(
            speaker: "1", start: 1451,
            text:
              "Possiamo prendere una macchina più grande solo per la settimana dei test e poi spegnerla."
          ),
          .init(speaker: "0", start: 1562, text: "Bene. Sulla consegna del 12, cosa manca ancora?"),
          .init(
            speaker: "1", start: 1673,
            text:
              "Mancano la pagina delle impostazioni e le traduzioni. Le impostazioni sono quasi finite."
          ),
          .init(
            speaker: "2", start: 1785,
            text: "Le traduzioni le faccio io, ma mi serve il testo definitivo entro giovedì."),
          .init(
            speaker: "0", start: 1896,
            text:
              "Giovedì è stretto. Facciamo mercoledì sera il testo congelato, e da lì niente modifiche."
          ),
          .init(
            speaker: "2", start: 2007,
            text: "Il cliente ha chiesto se si può esportare tutto in un foglio di calcolo."),
          .init(
            speaker: "0", start: 2118,
            text: "Per la prima consegna no. Lo mettiamo nella lista per la seconda, con una stima."
          ),
          .init(
            speaker: "0", start: 2230, text: "Torniamo alle date: la seconda consegna resta il 30?"),
          .init(
            speaker: "2", start: 2341,
            text: "Il 30 sì, ma solo se il cliente ci manda i dati veri entro il 20."),
          .init(
            speaker: "0", start: 2452,
            text:
              "Questo va scritto chiaro nella mail di stasera. Senza dati entro il 20, il 30 non è garantito."
          ),
          .init(speaker: "1", start: 2563, text: "Lo aggiungo io alla bozza, poi la rileggi tu."),
          .init(
            speaker: "2", start: 2675, text: "Lunedì sono via, la riunione la facciamo martedì?"),
          .init(
            speaker: "0", start: 2786,
            text: "Martedì alle dieci, e riprendiamo da qui. Grazie a tutti."),
        ])
      return op
    }

    /// The submission of a conversation the server is still transcribing.
    static var transcribing: Submission {
      var op = Submission(id: "demo-latest", url: nil)
      op.status = .running
      op.checks = 1
      return op
    }

    static func liveConversation(_ now: Date) -> Conversation {
      Conversation(id: live, start: now.addingTimeInterval(-12))
    }

    /// The log of the mock; `busy` adds five conversations today, for a list longer than the
    /// home shows.
    static func log(now: Date, busy: Bool = false) -> ConversationLog {
      func c(
        _ h: Int, _ m: Int, seconds: Int, id: UUID = UUID(), day: Int = 26,
        status: Conversation.Status = .sent, marks: [(Int, Int)] = [],
        submission: Submission? = nil
      ) -> Conversation {
        let start = DemoScene.at(h, m, day: day)
        return Conversation(
          id: id, start: start, end: start.addingTimeInterval(Double(seconds)), status: status,
          bookmarks: marks.map { DemoScene.at($0.0, $0.1, day: day) }, submission: submission)
      }
      let extra =
        busy
        ? [
          c(16, 40, seconds: 724), c(15, 12, seconds: 1331, status: .interrupted),
          c(13, 5, seconds: 2461), c(10, 15, seconds: 1093), c(8, 40, seconds: 427),
        ] : []
      return ConversationLog(
        conversations: extra + [
          Conversation(
            id: live, start: DemoScene.at(17, 30), bookmarks: [DemoScene.at(17, 36)]),
          c(17, 21, seconds: 287, id: latest, submission: transcribing),
          {
            // Cut at 11:51 for a minute: the server folded that minute from the memory in.
            var morning = c(
              11, 30, seconds: 2892, id: morning, marks: [(11, 42), (12, 5)],
              submission: transcribed)
            morning.offlineSeconds = 64
            return morning
          }(),
          c(9, 4, seconds: 2586),
          {
            // Recorded in the pendant's memory away from the phone, sent when it came back.
            var off = c(14, 2, seconds: 960)
            off.origin = .offline
            return off
          }(),
          c(18, 40, seconds: 552, day: 25),
          c(15, 12, seconds: 1331, id: cut, day: 25, status: .interrupted),
          c(10, 15, seconds: 4335, day: 25, marks: [(10, 48)]),
          c(8, 52, seconds: 1874, day: 25),
        ])
    }
  }
}
