import AVFoundation
import SwiftUI

struct CameraCapture: UIViewControllerRepresentable {
  let picked: (Data?) -> Void
  func makeUIViewController(context: Context) -> CaptureController {
    CaptureController(picked: picked)
  }
  func updateUIViewController(_ controller: CaptureController, context: Context) {}
}

final class CaptureController: UIViewController, AVCapturePhotoCaptureDelegate {
  private let session = AVCaptureSession()
  private let output = AVCapturePhotoOutput()
  private let worker = DispatchQueue(label: "app.lovepet.camera")
  private let picked: (Data?) -> Void
  private let shutter = UIButton(type: .system)
  private let close = UIButton(type: .system)
  private let hint = UILabel()
  private lazy var preview = AVCaptureVideoPreviewLayer(session: session)
  init(picked: @escaping (Data?) -> Void) {
    self.picked = picked
    super.init(nibName: nil, bundle: nil)
  }
  required init?(coder: NSCoder) { nil }
  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .black
    preview.videoGravity = .resizeAspectFill
    view.layer.addSublayer(preview)
    shutter.configuration = .filled()
    shutter.setTitle("拍摄照片", for: .normal)
    shutter.isEnabled = false
    close.configuration = .gray()
    close.setTitle("取消", for: .normal)
    shutter.addTarget(self, action: #selector(shoot), for: .touchUpInside)
    close.addTarget(self, action: #selector(cancel), for: .touchUpInside)
    hint.textColor = .white
    hint.numberOfLines = 0
    hint.textAlignment = .center
    for v in [shutter, close, hint] {
      v.translatesAutoresizingMaskIntoConstraints = false
      view.addSubview(v)
    }
    NSLayoutConstraint.activate([
      shutter.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      shutter.bottomAnchor.constraint(
        equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),
      shutter.heightAnchor.constraint(greaterThanOrEqualToConstant: 52),
      close.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
      close.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
      close.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
      hint.centerYAnchor.constraint(equalTo: view.centerYAnchor),
      hint.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
      hint.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
    ])
    let session = self.session
    let output = self.output
    worker.async { [weak self] in
      guard let device = AVCaptureDevice.default(for: .video),
        let input = try? AVCaptureDeviceInput(device: device),
        session.canAddInput(input), session.canAddOutput(output)
      else {
        DispatchQueue.main.async { self?.hint.text = "相机暂不可用，可以返回后从相册选择。" }
        return
      }
      session.beginConfiguration()
      session.sessionPreset = .photo
      session.addInput(input)
      session.addOutput(output)
      session.commitConfiguration()
      session.startRunning()
      DispatchQueue.main.async { self?.shutter.isEnabled = true }
    }
  }
  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    preview.frame = view.bounds
  }
  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    let session = self.session
    worker.async { if session.isRunning { session.stopRunning() } }
  }
  @objc private func cancel() { picked(nil) }
  @objc private func shoot() {
    shutter.isEnabled = false
    if let connection = output.connection(with: .video),
      let device = session.inputs.compactMap({ ($0 as? AVCaptureDeviceInput)?.device }).first
    {
      let rotation = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: preview)
      let angle = rotation.videoRotationAngleForHorizonLevelCapture
      if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
    }
    output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
  }
  nonisolated func photoOutput(
    _ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?
  ) {
    let data = photo.fileDataRepresentation()
    Task { @MainActor in
      guard self.viewIfLoaded?.window != nil else { return }
      if error == nil, let data {
        self.picked(data)
      } else {
        self.hint.text = "未保存照片，请重试。"
        self.shutter.isEnabled = true
      }
    }
  }
}
