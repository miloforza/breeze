import AVFoundation
import UIKit

/// A full-screen camera that closes at the first QR code it reads.
final class QRScanner: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
  enum Outcome { case code(String), cancelled, denied, missing }
  var onDone: ((Outcome) -> Void)?

  private let camera = AVCaptureSession()
  private let queue = DispatchQueue(label: "breeze.camera")
  private lazy var picture = AVCaptureVideoPreviewLayer(session: camera)
  private let hint: String, cancel: String

  init(hint: String, cancel: String) {
    self.hint = hint
    self.cancel = cancel
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) { nil }

  override var prefersStatusBarHidden: Bool { true }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .black
    picture.videoGravity = .resizeAspectFill
    view.layer.addSublayer(picture)

    let label = UILabel()
    label.text = hint
    label.textColor = .white
    label.textAlignment = .center
    label.numberOfLines = 0
    label.font = .preferredFont(forTextStyle: .headline)
    label.adjustsFontForContentSizeCategory = true

    var style = UIButton.Configuration.gray()
    style.title = cancel
    style.baseForegroundColor = .white
    style.cornerStyle = .capsule
    style.contentInsets = .init(top: 12, leading: 28, bottom: 12, trailing: 28)
    let button = UIButton(
      configuration: style, primaryAction: UIAction { [weak self] _ in self?.finish(.cancelled) })

    let safe = view.safeAreaLayoutGuide
    for v in [label, button] {
      v.translatesAutoresizingMaskIntoConstraints = false
      view.addSubview(v)
      v.centerXAnchor.constraint(equalTo: safe.centerXAnchor).isActive = true
    }
    NSLayoutConstraint.activate([
      label.topAnchor.constraint(equalTo: safe.topAnchor, constant: 28),
      label.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor, constant: -48),
      button.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -28),
    ])
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    picture.frame = view.bounds
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    AVCaptureDevice.requestAccess(for: .video) { allowed in
      DispatchQueue.main.async { allowed ? self.start() : self.finish(.denied) }
    }
  }

  private func start() {
    let output = AVCaptureMetadataOutput()
    guard let device = AVCaptureDevice.default(for: .video),
      let input = try? AVCaptureDeviceInput(device: device),
      camera.canAddInput(input), camera.canAddOutput(output)
    else { return finish(.missing) }
    // The camera must not touch the music's audio session.
    camera.automaticallyConfiguresApplicationAudioSession = false
    camera.addInput(input)
    camera.addOutput(output)
    output.setMetadataObjectsDelegate(self, queue: .main)
    output.metadataObjectTypes = [.qr]
    queue.async { [camera] in camera.startRunning() }
  }

  func metadataOutput(
    _ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection
  ) {
    guard let code = objects.lazy.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first
    else { return }
    UINotificationFeedbackGenerator().notificationOccurred(.success)
    finish(.code(code))
  }

  private func finish(_ outcome: Outcome) {
    guard let done = onDone else { return }
    onDone = nil
    queue.async { [camera] in camera.stopRunning() }
    dismiss(animated: true) { done(outcome) }
  }
}
