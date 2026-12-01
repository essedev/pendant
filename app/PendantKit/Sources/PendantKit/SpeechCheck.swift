import AVFoundation
import SoundAnalysis

/// How much of a piece of offline audio is speech, by the system's sound classifier
/// (SoundAnalysis, on the phone): the pendant writes to its memory at any sound, so a night of
/// clicks would otherwise reach the server as dozens of conversations (DECISIONS, "Speech check
/// on offline audio").
public enum SpeechCheck {
  /// The classifier's window and how often a new one starts, in seconds: each window that
  /// reaches the confidence counts as `hop` seconds of speech.
  static let window = 1.0
  static let hop = 0.5

  /// Seconds of speech in the pendant's Opus frames; nil when the classifier is not available,
  /// and the caller then sends the piece.
  public static func seconds(frames: [Data], confidence: Double) -> Double? {
    guard let decoder = OpusDecoder() else { return nil }
    return seconds(confidence: confidence) { feed in
      var chunk = Data()
      for frame in frames {
        chunk.append(decoder.decode(frame))
        // About two seconds at a time, so a long piece never sits whole as PCM.
        if chunk.count >= 64000 {
          feed(chunk)
          chunk = Data()
        }
      }
      if !chunk.isEmpty { feed(chunk) }
    }
  }

  /// Seconds of speech in 16-bit PCM, mono, 16 kHz.
  static func seconds(pcm: Data, confidence: Double) -> Double? {
    seconds(confidence: confidence) { $0(pcm) }
  }

  private static func seconds(
    confidence: Double, source: ((Data) -> Void) -> Void
  ) -> Double? {
    let format = OpusDecoder.pcmFormat
    let analyzer = SNAudioStreamAnalyzer(format: format)
    guard let request = try? SNClassifySoundRequest(classifierIdentifier: .version1) else {
      return nil
    }
    request.windowDuration = CMTime(seconds: window, preferredTimescale: 1000)
    request.overlapFactor = 1 - hop / window
    let counter = SpeechCounter(confidence: confidence)
    guard (try? analyzer.add(request, withObserver: counter)) != nil else { return nil }
    var position: AVAudioFramePosition = 0
    source { pcm in
      let count = pcm.count / 2
      guard count > 0,
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
        let samples = buffer.int16ChannelData
      else { return }
      buffer.frameLength = AVAudioFrameCount(count)
      pcm.withUnsafeBytes { raw in
        samples[0].update(from: raw.bindMemory(to: Int16.self).baseAddress!, count: count)
      }
      analyzer.analyze(buffer, atAudioFramePosition: position)
      position += AVAudioFramePosition(count)
    }
    // Returns once every window has been classified.
    analyzer.completeAnalysis()
    return Double(counter.windows) * hop
  }
}

/// Counts the windows the classifier judges as speech; it reports on its own queue.
private final class SpeechCounter: NSObject, SNResultsObserving, @unchecked Sendable {
  private let confidence: Double
  private let lock = NSLock()
  private var count = 0

  init(confidence: Double) { self.confidence = confidence }

  var windows: Int { lock.withLock { count } }

  func request(_ request: SNRequest, didProduce result: SNResult) {
    guard let result = result as? SNClassificationResult,
      let speech = result.classification(forIdentifier: "speech"),
      speech.confidence >= confidence
    else { return }
    lock.withLock { count += 1 }
  }
}
