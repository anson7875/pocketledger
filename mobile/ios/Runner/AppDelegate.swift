import AVFoundation
import ContactsUI
import Flutter
import ImageIO
import PhotosUI
import UIKit
import UniformTypeIdentifiers
import Vision

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var ocrHandler: OfflineOcrHandler?
  private var filesHandler: LocalPlatformFilesHandler?
  private var filesChannel: FlutterMethodChannel?
  private var initialDeepLink: String?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if let url = launchOptions?[.url] as? URL,
       url.scheme?.lowercased() == "pocketledger" {
      initialDeepLink = url.absoluteString
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    if url.scheme?.lowercased() == "pocketledger" {
      initialDeepLink = url.absoluteString
      filesHandler?.initialDeepLink = url.absoluteString
      filesChannel?.invokeMethod("onDeepLink", arguments: url.absoluteString)
      return true
    }
    return super.application(app, open: url, options: options)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()

    let channel = FlutterMethodChannel(
      name: "pocketledger/offline_ocr",
      binaryMessenger: messenger
    )
    let handler = OfflineOcrHandler()
    self.ocrHandler = handler
    channel.setMethodCallHandler { [weak handler] call, result in
      handler?.handle(call: call, result: result)
    }

    let fChannel = FlutterMethodChannel(
      name: "pocketledger/local_files",
      binaryMessenger: messenger
    )
    self.filesChannel = fChannel
    let fHandler = LocalPlatformFilesHandler()
    fHandler.initialDeepLink = initialDeepLink
    self.filesHandler = fHandler
    fChannel.setMethodCallHandler { [weak fHandler] call, result in
      fHandler?.handle(call: call, result: result)
    }
  }
}

private final class OfflineOcrHandler: NSObject, PHPickerViewControllerDelegate {
  private var pendingResult: FlutterResult?

  func handle(call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "scanFromCamera":
      guard beginCall(result) else { return }
      startCameraFlow()
    case "scanFromGallery":
      guard beginCall(result) else { return }
      startGalleryFlow()
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func beginCall(_ result: @escaping FlutterResult) -> Bool {
    if pendingResult != nil {
      result(
        FlutterError(
          code: "OCR_BUSY",
          message: "正在進行另一筆收據辨識，請稍候。",
          details: nil
        )
      )
      return false
    }
    pendingResult = result
    return true
  }

  private func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let keyWindow = scenes.flatMap { $0.windows }.first { $0.isKeyWindow }
    var top = keyWindow?.rootViewController
    while let presented = top?.presentedViewController {
      top = presented
    }
    return top
  }

  private func startCameraFlow() {
    guard UIImagePickerController.isSourceTypeAvailable(.camera),
          AVCaptureDevice.default(for: .video) != nil
    else {
      finishError(
        code: "CAMERA_UNAVAILABLE",
        message: "目前裝置無法使用相機（例如模擬器），請改用相簿選圖或貼上文字。"
      )
      return
    }

    let status = AVCaptureDevice.authorizationStatus(for: .video)
    switch status {
    case .authorized:
      presentCameraController()
    case .notDetermined:
      AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
        DispatchQueue.main.async {
          if granted {
            self?.presentCameraController()
          } else {
            self?.finishError(code: "PERMISSION_DENIED", message: "尚未取得相機權限。")
          }
        }
      }
    default:
      finishError(code: "PERMISSION_DENIED", message: "尚未取得相機權限。")
    }
  }

  private func presentCameraController() {
    guard let presenter = topViewController() else {
      finishError(code: "OCR_FAILED", message: "無法顯示相機畫面。")
      return
    }
    let cameraVC = ReceiptCameraViewController { [weak self] imageData in
      guard let self else { return }
      guard let data = imageData else {
        self.finishSuccess(nil)
        return
      }
      self.recognizeInMemory(data: data)
    }
    cameraVC.modalPresentationStyle = .fullScreen
    presenter.present(cameraVC, animated: true)
  }

  private func startGalleryFlow() {
    guard let presenter = topViewController() else {
      finishError(code: "OCR_FAILED", message: "無法開啟相簿選擇器。")
      return
    }
    var config = PHPickerConfiguration()
    config.filter = .images
    config.selectionLimit = 1
    let picker = PHPickerViewController(configuration: config)
    picker.delegate = self
    presenter.present(picker, animated: true)
  }

  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    picker.dismiss(animated: true)
    guard let provider = results.first?.itemProvider,
          provider.hasItemConformingToTypeIdentifier(UTType.image.identifier)
    else {
      finishSuccess(nil)
      return
    }

    provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { [weak self] data, error in
      guard let self else { return }
      if let error {
        DispatchQueue.main.async {
          self.finishError(code: "OCR_FAILED", message: error.localizedDescription)
        }
        return
      }
      guard let data else {
        DispatchQueue.main.async {
          self.finishError(code: "OCR_FAILED", message: "無法讀取所選圖片。")
        }
        return
      }
      self.recognizeInMemory(data: data)
    }
  }

  private func recognizeInMemory(data: Data) {
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      guard let self else { return }
      guard let uiImage = UIImage(data: data),
            let cgImage = uiImage.cgImage
      else {
        DispatchQueue.main.async {
          self.finishError(code: "OCR_FAILED", message: "無法解碼圖片內容。")
        }
        return
      }

      let pixelWidth = Double(uiImage.size.width * uiImage.scale)
      let pixelHeight = Double(uiImage.size.height * uiImage.scale)
      let orientation = cgImageOrientation(from: uiImage.imageOrientation)

      let request = VNRecognizeTextRequest()
      request.recognitionLevel = .accurate
      request.recognitionLanguages = ["zh-Hant", "zh-Hans", "en-US"]
      request.usesLanguageCorrection = true

      let handler = VNImageRequestHandler(
        cgImage: cgImage,
        orientation: orientation,
        options: [:]
      )
      do {
        try handler.perform([request])
        let observations = request.results ?? []
        var boxes: [[String: Any]] = []
        boxes.reserveCapacity(observations.count)
        for obs in observations {
          guard let topCandidate = obs.topCandidates(1).first else { continue }
          let text = topCandidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
          if text.isEmpty { continue }
          let bbox = obs.boundingBox
          let xLeft = Double(bbox.minX) * pixelWidth
          let xRight = Double(bbox.maxX) * pixelWidth
          let topY = (1.0 - Double(bbox.maxY)) * pixelHeight
          let bottomY = (1.0 - Double(bbox.minY)) * pixelHeight
          let yCenter = (topY + bottomY) / 2.0
          let height = max(1.0, bottomY - topY)
          boxes.append([
            "text": text,
            "xLeft": xLeft,
            "xRight": xRight,
            "yCenter": yCenter,
            "height": height,
            "score": Double(topCandidate.confidence),
          ])
        }
        DispatchQueue.main.async {
          self.finishSuccess(boxes)
        }
      } catch {
        DispatchQueue.main.async {
          self.finishError(code: "OCR_FAILED", message: error.localizedDescription)
        }
      }
    }
  }

  private func cgImageOrientation(
    from orientation: UIImage.Orientation
  ) -> CGImagePropertyOrientation {
    switch orientation {
    case .up: return .up
    case .down: return .down
    case .left: return .left
    case .right: return .right
    case .upMirrored: return .upMirrored
    case .downMirrored: return .downMirrored
    case .leftMirrored: return .leftMirrored
    case .rightMirrored: return .rightMirrored
    @unknown default: return .up
    }
  }

  private func finishSuccess(_ payload: Any?) {
    let result = pendingResult
    pendingResult = nil
    result?(payload)
  }

  private func finishError(code: String, message: String) {
    let result = pendingResult
    pendingResult = nil
    result?(FlutterError(code: code, message: message, details: nil))
  }
}

private final class QrScannerViewController: UIViewController,
  AVCaptureMetadataOutputObjectsDelegate
{
  private let onScan: (String?) -> Void
  private let session = AVCaptureSession()
  private var didComplete = false

  init(onScan: @escaping (String?) -> Void) {
    self.onScan = onScan
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .black

    guard let device = AVCaptureDevice.default(for: .video),
          let input = try? AVCaptureDeviceInput(device: device),
          session.canAddInput(input)
    else {
      dismiss(animated: true) { [onScan] in onScan(nil) }
      return
    }
    session.addInput(input)

    let output = AVCaptureMetadataOutput()
    if session.canAddOutput(output) {
      session.addOutput(output)
      output.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
      if output.availableMetadataObjectTypes.contains(.qr) {
        output.metadataObjectTypes = [.qr]
      }
    }

    let previewLayer = AVCaptureVideoPreviewLayer(session: session)
    previewLayer.videoGravity = .resizeAspectFill
    previewLayer.frame = view.bounds
    view.layer.addSublayer(previewLayer)

    let cancelBtn = UIButton(type: .system)
    cancelBtn.setTitle("取消", for: .normal)
    cancelBtn.setTitleColor(.white, for: .normal)
    cancelBtn.backgroundColor = UIColor.black.withAlphaComponent(0.6)
    cancelBtn.layer.cornerRadius = 12
    cancelBtn.translatesAutoresizingMaskIntoConstraints = false
    cancelBtn.addTarget(self, action: #selector(handleCancel), for: .touchUpInside)
    view.addSubview(cancelBtn)
    NSLayoutConstraint.activate([
      cancelBtn.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      cancelBtn.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),
      cancelBtn.widthAnchor.constraint(equalToConstant: 120),
      cancelBtn.heightAnchor.constraint(equalToConstant: 44),
    ])

    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      self?.session.startRunning()
    }
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    if session.isRunning {
      session.stopRunning()
    }
  }

  @objc private func handleCancel() {
    guard !didComplete else { return }
    didComplete = true
    dismiss(animated: true) { [onScan] in
      onScan(nil)
    }
  }

  func metadataOutput(
    _ output: AVCaptureMetadataOutput,
    didOutput metadataObjects: [AVMetadataObject],
    from connection: AVCaptureConnection
  ) {
    guard !didComplete,
          let obj = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
          let value = obj.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
          !value.isEmpty
    else { return }
    didComplete = true
    session.stopRunning()
    dismiss(animated: true) { [onScan] in
      onScan(value)
    }
  }
}

private final class ReceiptCameraViewController: UIViewController,
  AVCapturePhotoCaptureDelegate
{
  private let onCapture: (Data?) -> Void
  private let session = AVCaptureSession()
  private let photoOutput = AVCapturePhotoOutput()
  private var previewLayer: AVCaptureVideoPreviewLayer?
  private let shutterButton = UIButton(type: .system)
  private var didComplete = false

  init(onCapture: @escaping (Data?) -> Void) {
    self.onCapture = onCapture
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .black
    setupCamera()
    setupOverlay()
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    previewLayer?.frame = view.bounds
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    if session.isRunning {
      DispatchQueue.global(qos: .userInitiated).async { [weak self] in
        self?.session.stopRunning()
      }
    }
  }

  private func setupCamera() {
    session.beginConfiguration()
    session.sessionPreset = .photo
    if let device = AVCaptureDevice.default(for: .video),
       let input = try? AVCaptureDeviceInput(device: device),
       session.canAddInput(input)
    {
      session.addInput(input)
    }
    if session.canAddOutput(photoOutput) {
      session.addOutput(photoOutput)
    }
    session.commitConfiguration()

    let layer = AVCaptureVideoPreviewLayer(session: session)
    layer.videoGravity = .resizeAspectFill
    layer.frame = view.bounds
    view.layer.addSublayer(layer)
    previewLayer = layer

    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      self?.session.startRunning()
    }
  }

  private func setupOverlay() {
    let banner = UILabel()
    banner.text = "對準收據（純記憶體離線辨識，不保留原圖）"
    banner.textColor = .white
    banner.backgroundColor = UIColor.black.withAlphaComponent(0.55)
    banner.textAlignment = .center
    banner.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
    banner.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(banner)

    let cancelBtn = UIButton(type: .system)
    cancelBtn.setTitle("取消", for: .normal)
    cancelBtn.setTitleColor(.white, for: .normal)
    cancelBtn.addTarget(self, action: #selector(handleCancel), for: .touchUpInside)

    shutterButton.setTitle("拍攝收據", for: .normal)
    shutterButton.setTitleColor(.white, for: .normal)
    shutterButton.backgroundColor = UIColor.systemGreen
    shutterButton.layer.cornerRadius = 22
    shutterButton.contentEdgeInsets = UIEdgeInsets(top: 10, left: 22, bottom: 10, right: 22)
    shutterButton.addTarget(self, action: #selector(handleShutter), for: .touchUpInside)

    let stack = UIStackView(arrangedSubviews: [cancelBtn, shutterButton])
    stack.axis = .horizontal
    stack.spacing = 28
    stack.alignment = .center
    stack.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(stack)

    NSLayoutConstraint.activate([
      banner.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
      banner.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
      banner.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
      banner.heightAnchor.constraint(equalToConstant: 36),
      stack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),
      stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
    ])
  }

  @objc private func handleCancel() {
    guard !didComplete else { return }
    didComplete = true
    dismiss(animated: true) { [onCapture] in
      onCapture(nil)
    }
  }

  @objc private func handleShutter() {
    shutterButton.isEnabled = false
    let settings = AVCapturePhotoSettings()
    photoOutput.capturePhoto(with: settings, delegate: self)
  }

  func photoOutput(
    _ output: AVCapturePhotoOutput,
    didFinishProcessingPhoto photo: AVCapturePhoto,
    error: Error?
  ) {
    guard !didComplete else { return }
    didComplete = true
    let data = error == nil ? photo.fileDataRepresentation() : nil
    dismiss(animated: true) { [onCapture] in
      onCapture(data)
    }
  }
}

private final class LocalPlatformFilesHandler: NSObject,
  CNContactPickerDelegate,
  UIDocumentPickerDelegate
{
  private var pendingResult: FlutterResult?
  var initialDeepLink: String?

  func handle(call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "pickContactName":
      guard beginCall(result) else { return }
      startContactPickFlow()
    case "saveTextFile":
      let args = call.arguments as? [String: Any]
      let filename = args?["filename"] as? String ?? "pocketledger.txt"
      let content = args?["content"] as? String ?? ""
      shareTempFile(filename: filename, content: content, result: result)
    case "pickTextFile":
      guard beginCall(result) else { return }
      startOpenDocumentFlow()
    case "shareText":
      let args = call.arguments as? [String: Any]
      let text = args?["text"] as? String ?? ""
      sharePlainText(text: text, result: result)
    case "scanQrCode":
      guard beginCall(result) else { return }
      startQrScanFlow()
    case "getInitialDeepLink":
      let link = initialDeepLink
      initialDeepLink = nil
      result(link)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func startQrScanFlow() {
    guard UIImagePickerController.isSourceTypeAvailable(.camera),
          AVCaptureDevice.default(for: .video) != nil
    else {
      finishError(code: "CAMERA_UNAVAILABLE", message: "目前裝置無法使用相機，請改用貼上分享連結。")
      return
    }
    let status = AVCaptureDevice.authorizationStatus(for: .video)
    if status == .authorized {
      presentQrScanner()
    } else if status == .notDetermined {
      AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
        DispatchQueue.main.async {
          if granted {
            self?.presentQrScanner()
          } else {
            self?.finishError(code: "PERMISSION_DENIED", message: "尚未取得相機權限。")
          }
        }
      }
    } else {
      finishError(code: "PERMISSION_DENIED", message: "請於系統設定允許 PocketLedger 使用相機。")
    }
  }

  private func presentQrScanner() {
    guard let presenter = topViewController() else {
      finishError(code: "CAMERA_UNAVAILABLE", message: "無法開啟相機預覽視窗。")
      return
    }
    let scanner = QrScannerViewController { [weak self] text in
      self?.finishSuccess(text)
    }
    scanner.modalPresentationStyle = .fullScreen
    presenter.present(scanner, animated: true)
  }

  private func beginCall(_ result: @escaping FlutterResult) -> Bool {
    if pendingResult != nil {
      result(
        FlutterError(
          code: "FILES_BUSY",
          message: "正在處理另一項檔案或聯絡人操作，請稍候。",
          details: nil
        )
      )
      return false
    }
    pendingResult = result
    return true
  }

  private func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let keyWindow = scenes.flatMap { $0.windows }.first { $0.isKeyWindow }
    var top = keyWindow?.rootViewController
    while let presented = top?.presentedViewController {
      top = presented
    }
    return top
  }

  private func startContactPickFlow() {
    guard let presenter = topViewController() else {
      finishError(code: "CONTACT_UNAVAILABLE", message: "無法開啟聯絡人選擇器。")
      return
    }
    let picker = CNContactPickerViewController()
    picker.delegate = self
    presenter.present(picker, animated: true)
  }

  func contactPickerDidCancel(_ picker: CNContactPickerViewController) {
    finishSuccess(nil)
  }

  func contactPicker(_ picker: CNContactPickerViewController, didSelect contact: CNContact) {
    let formatted = CNContactFormatter.string(from: contact, style: .fullName)?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if let name = formatted, !name.isEmpty {
      finishSuccess(name)
      return
    }
    let fallback = [contact.givenName, contact.familyName]
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
      .joined(separator: " ")
    let finalName = fallback.isEmpty ? contact.organizationName.trimmingCharacters(in: .whitespacesAndNewlines) : fallback
    finishSuccess(finalName.isEmpty ? nil : finalName)
  }

  private func shareTempFile(filename: String, content: String, result: @escaping FlutterResult) {
    guard let presenter = topViewController() else {
      result(FlutterError(code: "SAVE_FAILED", message: "無法顯示匯出畫面。", details: nil))
      return
    }
    let tempUrl = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
    do {
      try content.data(using: .utf8)?.write(to: tempUrl, options: .atomic)
    } catch {
      result(FlutterError(code: "SAVE_FAILED", message: error.localizedDescription, details: nil))
      return
    }
    let vc = UIActivityViewController(activityItems: [tempUrl], applicationActivities: nil)
    vc.completionWithItemsHandler = { _, completed, _, _ in
      try? FileManager.default.removeItem(at: tempUrl)
      result(completed)
    }
    if let pop = vc.popoverPresentationController {
      pop.sourceView = presenter.view
      pop.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 0, height: 0)
      pop.permittedArrowDirections = []
    }
    presenter.present(vc, animated: true)
  }

  private func startOpenDocumentFlow() {
    guard let presenter = topViewController() else {
      finishError(code: "OPEN_FAILED", message: "無法開啟檔案選擇器。")
      return
    }
    let picker = UIDocumentPickerViewController(
      forOpeningContentTypes: [UTType.json, UTType.plainText, UTType.commaSeparatedText]
    )
    picker.delegate = self
    picker.allowsMultipleSelection = false
    presenter.present(picker, animated: true)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finishSuccess(nil)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let url = urls.first else {
      finishSuccess(nil)
      return
    }
    let accessed = url.startAccessingSecurityScopedResource()
    defer {
      if accessed {
        url.stopAccessingSecurityScopedResource()
      }
    }
    do {
      let content = try String(contentsOf: url, encoding: .utf8)
      finishSuccess(content)
    } catch {
      finishError(code: "OPEN_FAILED", message: error.localizedDescription)
    }
  }

  private func sharePlainText(text: String, result: @escaping FlutterResult) {
    guard let presenter = topViewController() else {
      result(FlutterError(code: "SHARE_FAILED", message: "無法開啟系統分享。", details: nil))
      return
    }
    let vc = UIActivityViewController(activityItems: [text], applicationActivities: nil)
    if let pop = vc.popoverPresentationController {
      pop.sourceView = presenter.view
      pop.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 0, height: 0)
      pop.permittedArrowDirections = []
    }
    presenter.present(vc, animated: true)
    result(nil)
  }

  private func finishSuccess(_ payload: Any?) {
    let result = pendingResult
    pendingResult = nil
    result?(payload)
  }

  private func finishError(code: String, message: String) {
    let result = pendingResult
    pendingResult = nil
    result?(FlutterError(code: code, message: message, details: nil))
  }
}

private final class QrScannerViewController: UIViewController,
  AVCaptureMetadataOutputObjectsDelegate
{
  private let onScan: (String?) -> Void
  private let session = AVCaptureSession()
  private var didComplete = false

  init(onScan: @escaping (String?) -> Void) {
    self.onScan = onScan
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .black

    guard let device = AVCaptureDevice.default(for: .video),
          let input = try? AVCaptureDeviceInput(device: device),
          session.canAddInput(input)
    else {
      dismiss(animated: true) { [onScan] in onScan(nil) }
      return
    }
    session.addInput(input)

    let output = AVCaptureMetadataOutput()
    if session.canAddOutput(output) {
      session.addOutput(output)
      output.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
      if output.availableMetadataObjectTypes.contains(.qr) {
        output.metadataObjectTypes = [.qr]
      }
    }

    let previewLayer = AVCaptureVideoPreviewLayer(session: session)
    previewLayer.videoGravity = .resizeAspectFill
    previewLayer.frame = view.bounds
    view.layer.addSublayer(previewLayer)

    let cancelBtn = UIButton(type: .system)
    cancelBtn.setTitle("取消", for: .normal)
    cancelBtn.setTitleColor(.white, for: .normal)
    cancelBtn.backgroundColor = UIColor.black.withAlphaComponent(0.6)
    cancelBtn.layer.cornerRadius = 12
    cancelBtn.translatesAutoresizingMaskIntoConstraints = false
    cancelBtn.addTarget(self, action: #selector(handleCancel), for: .touchUpInside)
    view.addSubview(cancelBtn)
    NSLayoutConstraint.activate([
      cancelBtn.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      cancelBtn.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),
      cancelBtn.widthAnchor.constraint(equalToConstant: 120),
      cancelBtn.heightAnchor.constraint(equalToConstant: 44),
    ])

    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      self?.session.startRunning()
    }
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    if session.isRunning {
      session.stopRunning()
    }
  }

  @objc private func handleCancel() {
    guard !didComplete else { return }
    didComplete = true
    dismiss(animated: true) { [onScan] in
      onScan(nil)
    }
  }

  func metadataOutput(
    _ output: AVCaptureMetadataOutput,
    didOutput metadataObjects: [AVMetadataObject],
    from connection: AVCaptureConnection
  ) {
    guard !didComplete,
          let obj = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
          let value = obj.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
          !value.isEmpty
    else { return }
    didComplete = true
    session.stopRunning()
    dismiss(animated: true) { [onScan] in
      onScan(value)
    }
  }
}
