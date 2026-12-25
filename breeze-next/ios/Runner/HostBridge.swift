import AVKit
import Flutter
import LocalAuthentication
import Network
import PhotosUI
import UIKit
import UniformTypeIdentifiers

/// Breeze's native half on an iPhone; the Dart half is `lib/ios/ios_host.dart`.
final class HostBridge: NSObject {
  static let shared = HostBridge()

  private let audio = AudioSession()
  private let playing = NowPlaying()
  private let network = NWPathMonitor()
  private lazy var picker = AVRoutePickerView()
  private var channel: FlutterMethodChannel?
  private var ready = false
  private var link: String?
  /// Wants music / is heard right now.
  private var intent = false, sounding = false
  private var leaving = UIBackgroundTaskIdentifier.invalid
  private var bridging = UIBackgroundTaskIdentifier.invalid
  /// The answer a picker or the camera owes Dart.
  private var answer: FlutterResult?

  func connect(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "app.melo.music/host", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in self?.handle(call, result) }
    self.channel = channel
    audio.wantsSound = { [weak self] in self?.intent == true }
    audio.onInterrupt = { [weak self] in self?.tell("interrupt", $0) }
    audio.onOutput = { [weak self] in self?.tell("output", $0) }
    playing.onCommand = { [weak self] name, args in
      self?.tell("command", args.merging(["name": name]) { a, _ in a })
    }
    network.pathUpdateHandler = { [weak self] _ in self?.tell("network", nil) }
    network.start(queue: .main)
    NotificationCenter.default.addObserver(
      self, selector: #selector(bridgeGap), name: UIApplication.didEnterBackgroundNotification, object: nil)
  }

  func open(_ link: String) {
    if ready { tell("link", link) } else { self.link = link }
  }

  private func tell(_ method: String, _ arguments: Any?) {
    if ready { channel?.invokeMethod(method, arguments: arguments) }
  }

  // MARK: Dart → iOS

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let text = call.arguments as? String ?? ""
    let map = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "status":
      let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
      #if targetEnvironment(simulator)
        let simulator = true
      #else
        let simulator = false
      #endif
      result([
        "deviceName": UIDevice.current.name, "version": version ?? "", "simulator": simulator,
        "icon": UIApplication.shared.alternateIconName ?? "",
      ])
    case "ready":
      ready = true
      keepOutOfBackups()
      result(nil)
      tell("output", audio.output)
      if let link { tell("link", link) }
      link = nil
    case "publish":
      intent = map["intent"] as? Bool == true
      sounding = map["playing"] as? Bool == true
      playing.show(map)
      bridgeGap()
      result(nil)
    case "session.start":
      do {
        try audio.start()
        result(nil)
      } catch {
        result(FlutterError(code: "audio_busy", message: nil, details: nil))
      }
    case "output.pick":
      pickOutput()
      result(nil)
    case "icon":
      // iOS remembers it, and says so itself.
      UIApplication.shared.setAlternateIconName(text.isEmpty ? nil : text) { error in
        DispatchQueue.main.async {
          result(error.map { FlutterError(code: "icon", message: $0.localizedDescription, details: nil) })
        }
      }
    case "symbol":
      let png = Self.symbol(call.arguments as? [String] ?? [])
      result(png.map(FlutterStandardTypedData.init(bytes:)))
    case "network":
      let path = network.currentPath
      result(["connected": path.status == .satisfied, "metered": path.isExpensive || path.isConstrained])
    case "background.begin": beginLeaving(); result(nil)
    case "background.end": end(&leaving); result(nil)
    case "openExternal":
      if let url = URL(string: text), url.scheme == "https" { UIApplication.shared.open(url) }
      result(nil)
    case "authenticate": authenticate(map, result)
    case "backupPdf": result(FlutterStandardTypedData(bytes: BackupSheet.pdf(call.arguments as? [String] ?? [])))
    case "shareText": share(text, result)
    case "shareFile": share(URL(fileURLWithPath: text), result)
    case "scanQr":
      ask(result) { screen in
        let scanner = QRScanner(hint: map["hint"] as? String ?? "", cancel: map["cancel"] as? String ?? "")
        scanner.onDone = { [weak self] outcome in
          switch outcome {
          case .code(let code): self?.reply(code)
          case .cancelled: self?.reply(nil)
          case .denied: self?.reply(FlutterError(code: "denied", message: map["denied"] as? String, details: nil))
          case .missing: self?.reply(FlutterError(code: "missing", message: map["missing"] as? String, details: nil))
          }
        }
        scanner.modalPresentationStyle = .fullScreen
        screen.present(scanner, animated: true)
      }
    case "pickImage":
      ask(result) { screen in
        var options = PHPickerConfiguration()
        options.filter = .images
        let picker = PHPickerViewController(configuration: options)
        picker.delegate = self
        picker.presentationController?.delegate = self
        screen.present(picker, animated: true)
      }
    case "openDocument":
      ask(result) { screen in
        let picker = UIDocumentPickerViewController(
          forOpeningContentTypes: [.json, .plainText, .data], asCopy: true)
        picker.delegate = self
        screen.present(picker, animated: true)
      }
    case "saveDocument":
      ask(result) { screen in
        let picker = UIDocumentPickerViewController(
          forExporting: [URL(fileURLWithPath: text)], asCopy: true)
        picker.delegate = self
        screen.present(picker, animated: true)
      }
    default: result(FlutterMethodNotImplemented)
    }
  }

  // MARK: Staying awake

  /// With the screen locked iOS stops an app that is silent. Between two songs
  /// there can be a moment of that, so ask for time until the next one sounds.
  @objc private func bridgeGap() {
    let away = UIApplication.shared.applicationState == .background
    if away, intent, !sounding {
      guard bridging == .invalid else { return }
      bridging = UIApplication.shared.beginBackgroundTask { [weak self] in
        guard let self else { return }
        self.end(&self.bridging)
      }
    } else {
      end(&bridging)
    }
  }

  /// Saves the queue, and finishes what it can of a download.
  private func beginLeaving() {
    guard leaving == .invalid else { return }
    leaving = UIApplication.shared.beginBackgroundTask { [weak self] in
      guard let self else { return }
      if !self.sounding { self.tell("downloads.pause", nil) }
      self.end(&self.leaving)
    }
  }

  private func end(_ task: inout UIBackgroundTaskIdentifier) {
    guard task != .invalid else { return }
    UIApplication.shared.endBackgroundTask(task)
    task = .invalid
  }

  /// Downloaded songs can be fetched again, so iCloud backups skip them.
  private func keepOutOfBackups() {
    let files = FileManager.default
    guard let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
    for name in ["downloads", "covers"] {
      var folder = support.appendingPathComponent(name, isDirectory: true)
      try? files.createDirectory(at: folder, withIntermediateDirectories: true)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try? folder.setResourceValues(values)
    }
  }

  // MARK: Screens

  private var screen: UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first
    var top = window?.rootViewController
    while let next = top?.presentedViewController { top = next }
    return top
  }

  private func ask(_ result: @escaping FlutterResult, _ show: (UIViewController) -> Void) {
    guard answer == nil, let screen else {
      return result(FlutterError(code: "busy", message: nil, details: nil))
    }
    answer = result
    show(screen)
  }

  private func reply(_ value: Any?) {
    answer?(value)
    answer = nil
  }

  private func share(_ item: Any, _ result: @escaping FlutterResult) {
    guard let screen else { return result(FlutterError(code: "busy", message: nil, details: nil)) }
    let sheet = UIActivityViewController(activityItems: [item], applicationActivities: nil)
    // Only an iPad needs a place to point at.
    sheet.popoverPresentationController?.sourceView = screen.view
    sheet.popoverPresentationController?.sourceRect = CGRect(
      x: screen.view.bounds.midX, y: screen.view.bounds.maxY - 80, width: 1, height: 1)
    screen.present(sheet, animated: true) { result(nil) }
  }

  /// iOS offers its list of outputs only through this button.
  private func pickOutput() {
    // It has to be part of the screen, or the list has nothing to open over.
    if picker.superview == nil {
      let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
      picker.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
      picker.alpha = 0.02
      picker.isUserInteractionEnabled = false
      picker.isAccessibilityElement = false
      scene?.keyWindow?.rootViewController?.view.insertSubview(picker, at: 0)
    }
    for case let button as UIButton in picker.subviews { button.sendActions(for: .touchUpInside) }
  }

  /// Apple's own drawing of a pair of headphones, for Breeze to colour.
  private static func symbol(_ names: [String]) -> Data? {
    let look = UIImage.SymbolConfiguration(pointSize: 22, weight: .medium)
    guard let image = names.lazy.compactMap({ UIImage(systemName: $0, withConfiguration: look) }).first
    else { return nil }
    let white = image.withTintColor(.white, renderingMode: .alwaysOriginal)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 3
    return UIGraphicsImageRenderer(size: white.size, format: format).pngData { _ in white.draw(at: .zero) }
  }

  private func authenticate(_ map: [String: Any], _ result: @escaping FlutterResult) {
    let context = LAContext()
    guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
      return result(FlutterError(code: "no_lock", message: map["missing"] as? String, details: nil))
    }
    let reason = map["reason"] as? String ?? "Breeze"
    context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { unlocked, _ in
      DispatchQueue.main.async { result(unlocked) }
    }
  }
}

extension HostBridge: PHPickerViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    picker.dismiss(animated: true)
    guard let photo = results.first?.itemProvider, photo.canLoadObject(ofClass: UIImage.self) else {
      return reply(nil)
    }
    photo.loadObject(ofClass: UIImage.self) { [weak self] image, _ in
      // iPhone photos are HEIC and large; Breeze wants a small JPEG.
      let file = (image as? UIImage).flatMap(Self.small)
      DispatchQueue.main.async { self?.reply(file) }
    }
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { reply(nil) }

  private static func small(_ image: UIImage) -> String? {
    let scale = min(1, 1024 / max(image.size.width, image.size.height, 1))
    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let data = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.9) { _ in
      image.draw(in: CGRect(origin: .zero, size: size))
    }
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("picked.jpg")
    return (try? data.write(to: file)) == nil ? nil : file.path
  }
}

extension HostBridge: UIDocumentPickerDelegate {
  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    reply(urls.first?.path)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { reply(nil) }
}
