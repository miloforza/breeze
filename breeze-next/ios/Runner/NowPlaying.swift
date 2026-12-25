import MediaPlayer
import UIKit

/// The lock screen, Control Centre and the buttons on headphones and in cars.
final class NowPlaying {
  /// Breeze's name for a command and what comes with it.
  var onCommand: ((String, [String: Any]) -> Void)?

  private var artwork: (source: String, image: MPMediaItemArtwork, full: Any?)?
  private var loading: (source: String, task: URLSessionDataTask?)?
  private var info: [String: Any] = [:]
  private var shown: [URL] = []
  private let commands = MPRemoteCommandCenter.shared()

  init() {
    add(commands.playCommand) { _ in ("resume", [:]) }
    add(commands.pauseCommand) { _ in ("pause", [:]) }
    add(commands.togglePlayPauseCommand) { _ in ("toggle", [:]) }
    add(commands.nextTrackCommand) { _ in ("next", [:]) }
    add(commands.previousTrackCommand) { _ in ("previous", [:]) }
    add(commands.changePlaybackPositionCommand) { event in
      guard let e = event as? MPChangePlaybackPositionCommandEvent else { return nil }
      return ("seek", ["ms": e.positionTime * 1000])
    }
    // The same steps as Android's podcast buttons.
    commands.skipBackwardCommand.preferredIntervals = [15]
    commands.skipForwardCommand.preferredIntervals = [30]
    add(commands.skipBackwardCommand) { event in
      (event as? MPSkipIntervalCommandEvent).map { ("seekDelta", ["seconds": -$0.interval]) }
    }
    add(commands.skipForwardCommand) { event in
      (event as? MPSkipIntervalCommandEvent).map { ("seekDelta", ["seconds": $0.interval]) }
    }
    show([:])
  }

  private func add(
    _ command: MPRemoteCommand, _ name: @escaping (MPRemoteCommandEvent) -> (String, [String: Any])?
  ) {
    command.addTarget { [weak self] event in
      guard let self, !self.info.isEmpty, let (name, args) = name(event) else { return .noActionableNowPlayingItem }
      self.onCommand?(name, args)
      return .success
    }
  }

  /// `s` is `hostSnapshot` from Dart; empty when nothing is playing.
  func show(_ s: [String: Any]) {
    let has = s["id"] != nil
    let podcast = s["podcast"] as? Bool == true
    let length = (s["duration"] as? NSNumber)?.doubleValue ?? 0
    commands.playCommand.isEnabled = has
    commands.pauseCommand.isEnabled = has
    commands.togglePlayPauseCommand.isEnabled = has
    // iOS shows either the track buttons or the skip buttons.
    commands.nextTrackCommand.isEnabled = has && !podcast && s["canNext"] as? Bool == true
    commands.previousTrackCommand.isEnabled = has && !podcast
    commands.skipBackwardCommand.isEnabled = has && podcast
    commands.skipForwardCommand.isEnabled = has && podcast
    commands.changePlaybackPositionCommand.isEnabled = has && length > 0
    guard has else {
      info = [:]
      loading?.task?.cancel()
      loading = nil
      MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
      return
    }
    let speed = (s["speed"] as? NSNumber)?.doubleValue ?? 1
    info = [
      MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
      MPMediaItemPropertyTitle: s["title"] as? String ?? "",
      MPMediaItemPropertyArtist: s["artist"] as? String ?? "",
      MPNowPlayingInfoPropertyElapsedPlaybackTime: ((s["position"] as? NSNumber)?.doubleValue ?? 0) / 1000,
      MPNowPlayingInfoPropertyPlaybackRate: s["playing"] as? Bool == true ? speed : 0,
      MPNowPlayingInfoPropertyDefaultPlaybackRate: speed,
    ]
    if let album = s["album"] as? String, !album.isEmpty { info[MPMediaItemPropertyAlbumTitle] = album }
    if length > 0 {
      info[MPMediaItemPropertyPlaybackDuration] = length / 1000
    } else {
      info[MPNowPlayingInfoPropertyIsLiveStream] = true
    }
    let remote = s["artwork"] as? String ?? "", file = s["artworkFile"] as? String
    cover(file ?? remote, instead: file == nil ? nil : remote)
    publish()
  }

  private func publish() {
    guard !info.isEmpty else { return }
    info[MPMediaItemPropertyArtwork] = artwork?.image
    if #available(iOS 26.0, *) {
      info[MPNowPlayingInfoProperty3x4AnimatedArtwork] = artwork?.full
    }
    MPNowPlayingInfoCenter.default().nowPlayingInfo = info
  }

  private func cover(_ source: String, instead: String?) {
    if artwork?.source == source || loading?.source == source { return }
    loading?.task?.cancel()
    loading = nil
    artwork = nil
    guard !source.isEmpty else { return }
    let done: (Data?) -> Void = { [weak self] data in
      let image = data.flatMap(UIImage.init(data:))
      DispatchQueue.main.async {
        guard let self, self.loading?.source == source else { return }
        // A failed cover is not asked for again until the song changes.
        guard let image else {
          if let instead, instead != source { self.cover(instead, instead: nil) }
          return
        }
        self.loading = nil
        self.artwork = (source, MPMediaItemArtwork(boundsSize: image.size) { _ in image }, nil)
        self.publish()
        if #available(iOS 26.0, *) { self.fill(source, image) }
      }
    }
    if source.hasPrefix("/") {
      loading = (source, nil)
      DispatchQueue.global(qos: .utility).async { done(FileManager.default.contents(atPath: source)) }
    } else if let url = URL(string: source), url.scheme == "https" {
      let task = URLSession.shared.dataTask(with: url) { data, _, _ in done(data) }
      loading = (source, task)
      task.resume()
    }
  }

  /// The same cover over the whole lock screen, a moment later.
  @available(iOS 26.0, *)
  private func fill(_ source: String, _ image: UIImage) {
    guard MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys.contains(MPNowPlayingInfoProperty3x4AnimatedArtwork),
      let cover = image.cgImage
    else { return }
    let id = UUID().uuidString
    let film = Self.films.appendingPathComponent("\(id).mov")
    // iOS may stop the app before it is done when nothing plays.
    let task = UIApplication.shared.beginBackgroundTask()
    Task.detached(priority: .utility) { [weak self] in
      let picture = LockCover.picture(cover)
      var problem: Error?
      if let picture {
        do {
          try FileManager.default.createDirectory(at: Self.films, withIntermediateDirectories: true)
          try await LockCover.film(picture, to: film)
        } catch { problem = error }
      }
      let failed = problem
      await MainActor.run {
        UIApplication.shared.endBackgroundTask(task)
        guard let self, let picture, failed == nil, self.artwork?.source == source else {
          if let failed { NSLog("Breeze: no full lock screen cover: \(failed)") }
          try? FileManager.default.removeItem(at: film)
          return
        }
        let still = UIImage(cgImage: picture)
        self.artwork?.full = MPMediaItemAnimatedArtwork(
          artworkID: id,
          previewImageRequestHandler: { _, done in done(still) },
          videoAssetFileURLRequestHandler: { _, done in done(film) })
        self.publish()
        self.tidy(keeping: film)
      }
    }
  }

  private static let films = FileManager.default.temporaryDirectory.appendingPathComponent("lock")

  /// iOS can still be showing the song before, so its film stays too.
  private func tidy(keeping film: URL) {
    let old = shown
    shown = [film] + old.prefix(1)
    let all = (try? FileManager.default.contentsOfDirectory(at: Self.films, includingPropertiesForKeys: nil)) ?? []
    let names = Set(shown.map(\.lastPathComponent))
    for f in all where !names.contains(f.lastPathComponent) { try? FileManager.default.removeItem(at: f) }
  }
}
