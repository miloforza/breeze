import AVFoundation
import ObjectiveC

/// The iPhone's one audio session: what lets Breeze sound with the screen
/// locked, and where calls and unplugged headphones are announced.
final class AudioSession {
  /// Android stops waiting for the end of a call after the same time.
  static let resumeWithin: TimeInterval = 4 * 60

  /// `pause` and `resume`.
  var onInterrupt: ((String) -> Void)?
  var onOutput: (([String: String]) -> Void)?
  /// Whether the listener wants music right now, loading included.
  var wantsSound: () -> Bool = { false }

  private let session = AVAudioSession.sharedInstance()
  private var interruptedAt: Date?

  init() {
    let center = NotificationCenter.default
    center.addObserver(
      self, selector: #selector(interrupted), name: AVAudioSession.interruptionNotification, object: session)
    center.addObserver(
      self, selector: #selector(routeChanged), name: AVAudioSession.routeChangeNotification, object: session)
    center.addObserver(
      self, selector: #selector(wasReset), name: AVAudioSession.mediaServicesWereResetNotification, object: session)
  }

  func start() throws {
    try session.setCategory(.playback, mode: .default, options: [])
    try session.setActive(true)
    // Playing again by hand settles whatever a call had paused.
    interruptedAt = nil
  }

  var output: [String: String] {
    guard let port = session.currentRoute.outputs.first else { return ["kind": "speaker"] }
    switch port.portType {
    case .builtInSpeaker, .builtInReceiver: return ["kind": "speaker"]
    case .headphones: return ["kind": "jack"]
    case .airPlay: return ["kind": "device", "name": port.portName, "port": "airplay"]
    case .carAudio: return ["kind": "device", "name": port.portName, "port": "car"]
    default: return ["kind": "device", "name": port.portName]
    }
  }

  @objc private func interrupted(_ note: Notification) {
    let info = note.userInfo
    let type = (info?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
    let options = AVAudioSession.InterruptionOptions(
      rawValue: info?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
    DispatchQueue.main.async { [self] in
      switch type {
      case .began:
        guard wantsSound() else { return }
        interruptedAt = Date()
        onInterrupt?("pause")
      case .ended:
        guard let since = interruptedAt else { return }
        interruptedAt = nil
        if options.contains(.shouldResume), Date().timeIntervalSince(since) < Self.resumeWithin {
          onInterrupt?("resume")
        }
      default: break
      }
    }
  }

  @objc private func routeChanged(_ note: Notification) {
    let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
      .flatMap(AVAudioSession.RouteChangeReason.init)
    DispatchQueue.main.async { [self] in
      // Headphones came out: the music must not go on from the speaker.
      if reason == .oldDeviceUnavailable, wantsSound() { onInterrupt?("pause") }
      onOutput?(output)
    }
  }

  @objc private func wasReset(_ note: Notification) {
    DispatchQueue.main.async { [self] in
      interruptedAt = nil
      if wantsSound() { onInterrupt?("pause") }
    }
  }

  /// libmpv turns the whole session off whenever one of its players closes its
  /// output. Breeze uses two for crossfades, so the end of one song would
  /// silence the next. It also asks for the processing meant for films.
  static func keepOn() {
    func swap(_ original: Selector, _ ours: Selector) {
      guard let a = class_getInstanceMethod(AVAudioSession.self, original),
        let b = class_getInstanceMethod(AVAudioSession.self, ours)
      else { return assertionFailure("AVAudioSession changed") }
      method_exchangeImplementations(a, b)
    }
    swap(
      #selector(AVAudioSession.setActive(_:options:)), #selector(AVAudioSession.breezeSetActive(_:options:)))
    swap(#selector(AVAudioSession.setMode(_:)), #selector(AVAudioSession.breezeSetMode(_:)))
  }
}

extension AVAudioSession {
  // Once swapped, each of these names leads to Apple's own method.
  @objc dynamic fileprivate func breezeSetActive(_ active: Bool, options: SetActiveOptions) throws {
    if active { try breezeSetActive(active, options: options) }
  }

  @objc dynamic fileprivate func breezeSetMode(_ mode: Mode) throws {
    try breezeSetMode(mode == .moviePlayback ? .default : mode)
  }
}
