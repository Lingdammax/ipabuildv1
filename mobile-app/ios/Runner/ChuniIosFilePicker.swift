import Flutter
import Foundation
import UIKit
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

/// Pure Swift, zero-dependency iOS Files app `.chupack` picker plugin.
///
/// MethodChannel: `chuniport/ios_file_picker`
/// Methods:
/// - `pickChupackToDocuments`: Opens `UIDocumentPickerViewController` with
///   `UTType.item` (`public.item`) so custom `.chupack` extensions are always
///   selectable, and resolves the picked archive into the app's `Documents/`
///   directory:
///   * If the selected file is already inside `Documents/`, returns its path
///     immediately (0 ms, 0 copy).
///   * If external (Downloads / USB / SMB / iCloud), accesses the security-
///     scoped resource on a background queue, copies via `FileManager.copyItem`
///     (APFS clonefile / kernel copyfile) with a constant-memory 4 MiB
///     streaming fallback to a `.tmp` file, and atomically replaces
///     `Documents/<fileName>` with zero OOM risk even for 7+ GB packs.
///   * Returns `nil` cleanly when cancelled or interactively dismissed.
final class ChuniIosFilePicker: NSObject,
  FlutterPlugin,
  UIDocumentPickerDelegate,
  UIAdaptivePresentationControllerDelegate
{
  static let channelName = "chuniport/ios_file_picker"

  private static let pickMethodName = "pickChupackToDocuments"
  /// Fixed 4 MiB streaming buffer ceiling so multi-GB packs never spike RAM.
  private static let streamBufferBytes = 4 * 1024 * 1024

  private struct PickerError: Error {
    let code: String
    let message: String
  }

  private let copyQueue = DispatchQueue(
    label: "com.chuniport.ios_file_picker.copy",
    qos: .userInitiated
  )
  private var methodChannel: FlutterMethodChannel?
  private var pendingResult: FlutterResult?
  private var isDetached = false

  static func register(with registrar: FlutterPluginRegistrar) {
    _ = registerAndCreate(with: registrar)
  }

  @discardableResult
  static func registerAndCreate(with registrar: FlutterPluginRegistrar) -> ChuniIosFilePicker {
    let channel = FlutterMethodChannel(
      name: channelName,
      binaryMessenger: registrar.messenger()
    )
    let instance = ChuniIosFilePicker()
    instance.methodChannel = channel
    registrar.addMethodCallDelegate(instance, channel: channel)
    return instance
  }

  func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    runOnMain { [weak self] in
      guard let self = self else { return }
      self.isDetached = true
      self.finishPendingPickOnMain(with: nil)
      self.methodChannel?.setMethodCallHandler(nil)
      self.methodChannel = nil
    }
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    runOnMain { [weak self] in
      guard let self = self, !self.isDetached else {
        result(nil)
        return
      }
      switch call.method {
      case ChuniIosFilePicker.pickMethodName:
        self.presentDocumentPickerOnMain(result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  // MARK: - Picker Presentation

  private func presentDocumentPickerOnMain(result: @escaping FlutterResult) {
    if pendingResult != nil {
      result(FlutterError(
        code: "PICK_IN_PROGRESS",
        message: "A file pick operation is already in progress.",
        details: nil
      ))
      return
    }

    guard let presenter = activeTopViewController() else {
      result(FlutterError(
        code: "NO_VIEW_CONTROLLER",
        message: "Unable to locate an active UIViewController to present the Files picker.",
        details: nil
      ))
      return
    }

    let picker: UIDocumentPickerViewController
    #if canImport(UniformTypeIdentifiers)
    if #available(iOS 14.0, *) {
      picker = UIDocumentPickerViewController(
        forOpeningContentTypes: [UTType.item],
        asCopy: false
      )
    } else {
      picker = UIDocumentPickerViewController(
        documentTypes: ["public.item"],
        in: .open
      )
    }
    #else
    picker = UIDocumentPickerViewController(
      documentTypes: ["public.item"],
      in: .open
    )
    #endif

    picker.allowsMultipleSelection = false
    picker.delegate = self
    picker.modalPresentationStyle = .formSheet
    picker.presentationController?.delegate = self

    pendingResult = result
    presenter.present(picker, animated: true, completion: nil)
  }

  /// Resolves the topmost presented `UIViewController` on the active
  /// `UIWindowScene` using modern scene-based window lookup.
  private func activeTopViewController() -> UIViewController? {
    let windowScenes = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .sorted { sceneActivationRank($0.activationState) < sceneActivationRank($1.activationState) }

    var rootController: UIViewController?
    for scene in windowScenes {
      if let keyWindow = scene.windows.first(where: { $0.isKeyWindow }),
         let root = keyWindow.rootViewController {
        rootController = root
        break
      }
      if let visibleWindow = scene.windows.first(where: { !$0.isHidden && $0.rootViewController != nil }),
         let root = visibleWindow.rootViewController {
        rootController = root
        break
      }
    }

    guard var top = rootController else { return nil }
    while let presented = top.presentedViewController, !presented.isBeingDismissed {
      top = presented
    }
    return top
  }

  private func sceneActivationRank(_ state: UIScene.ActivationState) -> Int {
    switch state {
    case .foregroundActive:
      return 0
    case .foregroundInactive:
      return 1
    case .background:
      return 2
    case .unattached:
      return 3
    @unknown default:
      return 4
    }
  }

  // MARK: - UIDocumentPickerDelegate & Adaptive Dismiss

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    runOnMain { [weak self] in
      self?.finishPendingPickOnMain(with: nil)
    }
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    runOnMain { [weak self] in
      self?.finishPendingPickOnMain(with: nil)
    }
  }

  func documentPicker(
    _ controller: UIDocumentPickerViewController,
    didPickDocumentsAt urls: [URL]
  ) {
    runOnMain { [weak self] in
      guard let self = self else { return }
      guard let pickedURL = urls.first else {
        self.finishPendingPickOnMain(with: nil)
        return
      }
      self.processPickedURLOnMain(pickedURL)
    }
  }

  // MARK: - Zero-Copy / Streaming Copy Resolution

  private func processPickedURLOnMain(_ sourceURL: URL) {
    let fileManager = FileManager.default
    guard let docsURL = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else {
      finishPendingPickOnMain(with: FlutterError(
        code: "DOCS_UNAVAILABLE",
        message: "Unable to resolve application Documents directory.",
        details: nil
      ))
      return
    }

    do {
      try fileManager.createDirectory(at: docsURL, withIntermediateDirectories: true, attributes: nil)
    } catch {
      finishPendingPickOnMain(with: FlutterError(
        code: "DOCS_CREATE_FAILED",
        message: error.localizedDescription,
        details: nil
      ))
      return
    }

    // Fast path: file is already inside the app's own Documents/ folder (0 ms, 0 copy).
    if isURL(sourceURL, insideDirectory: docsURL) {
      do {
        let resolvedPath = try validateInPlaceFile(sourceURL)
        finishPendingPickOnMain(with: resolvedPath)
      } catch let pickerErr as PickerError {
        finishPendingPickOnMain(with: FlutterError(
          code: pickerErr.code,
          message: pickerErr.message,
          details: nil
        ))
      } catch {
        finishPendingPickOnMain(with: FlutterError(
          code: "INVALID_CHUPACK",
          message: error.localizedDescription,
          details: nil
        ))
      }
      return
    }

    // External location (Downloads / USB / SMB / iCloud): coordinate and copy on background queue.
    copyQueue.async { [weak self] in
      guard let self = self else { return }

      let didStartAccess = sourceURL.startAccessingSecurityScopedResource()
      defer {
        if didStartAccess {
          sourceURL.stopAccessingSecurityScopedResource()
        }
      }

      var coordinatorError: NSError?
      var stageError: Error?
      var resolvedPath: String?

      let coordinator = NSFileCoordinator(filePresenter: nil)
      coordinator.coordinate(
        readingItemAt: sourceURL,
        options: [],
        error: &coordinatorError
      ) { coordinatedURL in
        do {
          resolvedPath = try self.validateAndStageFile(
            from: coordinatedURL,
            intoDocuments: docsURL
          )
        } catch {
          stageError = error
        }
      }

      self.runOnMain { [weak self] in
        guard let self = self else { return }
        if let err = stageError ?? coordinatorError {
          if let pickerErr = err as? PickerError {
            self.finishPendingPickOnMain(with: FlutterError(
              code: pickerErr.code,
              message: pickerErr.message,
              details: nil
            ))
          } else {
            self.finishPendingPickOnMain(with: FlutterError(
              code: "COPY_FAILED",
              message: err.localizedDescription,
              details: nil
            ))
          }
          return
        }
        self.finishPendingPickOnMain(with: resolvedPath)
      }
    }
  }

  private func validateInPlaceFile(_ url: URL) throws -> String {
    let resolvedURL = url.resolvingSymlinksInPath().standardizedFileURL
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: resolvedURL.path, isDirectory: &isDir) else {
      throw PickerError(
        code: "FILE_NOT_FOUND",
        message: "Selected file could not be accessed."
      )
    }
    if isDir.boolValue {
      throw PickerError(
        code: "IS_DIRECTORY",
        message: "Selected item is a directory, not a .chupack file."
      )
    }
    let ext = resolvedURL.pathExtension.lowercased()
    if ext != "chupack" && !hasZipLocalHeader(url: resolvedURL) {
      throw PickerError(
        code: "INVALID_CHUPACK",
        message: "Selected file is not a valid .chupack archive: \(resolvedURL.lastPathComponent)"
      )
    }
    return resolvedURL.path
  }

  private func validateAndStageFile(
    from coordinatedURL: URL,
    intoDocuments docsURL: URL
  ) throws -> String {
    if isURL(coordinatedURL, insideDirectory: docsURL) {
      return try validateInPlaceFile(coordinatedURL)
    }

    let fileManager = FileManager.default
    var isDir: ObjCBool = false
    guard fileManager.fileExists(atPath: coordinatedURL.path, isDirectory: &isDir) else {
      throw PickerError(
        code: "FILE_NOT_FOUND",
        message: "Selected file could not be accessed."
      )
    }
    if isDir.boolValue {
      throw PickerError(
        code: "IS_DIRECTORY",
        message: "Selected item is a directory, not a .chupack file."
      )
    }

    let ext = coordinatedURL.pathExtension.lowercased()
    if ext != "chupack" && !hasZipLocalHeader(url: coordinatedURL) {
      throw PickerError(
        code: "INVALID_CHUPACK",
        message: "Selected file is not a valid .chupack archive: \(coordinatedURL.lastPathComponent)"
      )
    }

    let safeName = sanitizeDestinationFileName(coordinatedURL.lastPathComponent)
    let destURL = docsURL.appendingPathComponent(safeName, isDirectory: false)
    let tmpURL = docsURL.appendingPathComponent(
      ".\(safeName).\(UUID().uuidString).tmp",
      isDirectory: false
    )

    try? fileManager.removeItem(at: tmpURL)
    do {
      do {
        // Uses APFS clonefile on same volume and kernel copyfile across volumes.
        try fileManager.copyItem(at: coordinatedURL, to: tmpURL)
      } catch {
        // Fallback for read-only SMB / third-party FileProviders: 4 MiB streaming copy.
        try? fileManager.removeItem(at: tmpURL)
        try streamCopyFile(from: coordinatedURL, to: tmpURL)
      }

      if fileManager.fileExists(atPath: destURL.path) {
        _ = try fileManager.replaceItemAt(
          destURL,
          withItemAt: tmpURL,
          backupItemName: nil,
          options: []
        )
      } else {
        try fileManager.moveItem(at: tmpURL, to: destURL)
      }
      return destURL.resolvingSymlinksInPath().standardizedFileURL.path
    } catch {
      try? fileManager.removeItem(at: tmpURL)
      throw error
    }
  }

  private func streamCopyFile(from srcURL: URL, to dstURL: URL) throws {
    guard let input = InputStream(url: srcURL) else {
      throw PickerError(
        code: "STREAM_OPEN_FAILED",
        message: "Unable to open input stream for \(srcURL.lastPathComponent)."
      )
    }
    guard let output = OutputStream(url: dstURL, append: false) else {
      throw PickerError(
        code: "STREAM_OPEN_FAILED",
        message: "Unable to open output stream for \(dstURL.lastPathComponent)."
      )
    }

    input.open()
    output.open()
    defer {
      input.close()
      output.close()
    }

    let bufferSize = ChuniIosFilePicker.streamBufferBytes
    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
    defer { buffer.deallocate() }

    while true {
      let bytesRead = input.read(buffer, maxLength: bufferSize)
      if bytesRead < 0 {
        throw input.streamError ?? PickerError(
          code: "STREAM_READ_FAILED",
          message: "Failed while reading \(srcURL.lastPathComponent)."
        )
      }
      if bytesRead == 0 {
        break
      }

      var totalWritten = 0
      while totalWritten < bytesRead {
        let written = output.write(
          buffer.advanced(by: totalWritten),
          maxLength: bytesRead - totalWritten
        )
        if written <= 0 {
          throw output.streamError ?? PickerError(
            code: "STREAM_WRITE_FAILED",
            message: "Failed while writing \(dstURL.lastPathComponent)."
          )
        }
        totalWritten += written
      }
    }
  }

  private func hasZipLocalHeader(url: URL) -> Bool {
    guard let input = InputStream(url: url) else { return false }
    input.open()
    defer { input.close() }
    var header = [UInt8](repeating: 0, count: 4)
    let bytesRead = input.read(&header, maxLength: 4)
    return bytesRead == 4
      && header[0] == 0x50
      && header[1] == 0x4B
      && (header[2] == 0x03 || header[2] == 0x05)
      && (header[3] == 0x04 || header[3] == 0x06)
  }

  private func sanitizeDestinationFileName(_ rawName: String) -> String {
    var name = rawName
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "\\", with: "_")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if name.isEmpty || name == "." || name == ".." {
      name = "Imported.chupack"
    }
    if name.lowercased().hasSuffix(".chupack.zip") {
      name = String(name.dropLast(4))
    }
    return name
  }

  private func isURL(_ fileURL: URL, insideDirectory dirURL: URL) -> Bool {
    let resolvedDir = dirURL.resolvingSymlinksInPath().standardizedFileURL.path
    let resolvedFile = fileURL.resolvingSymlinksInPath().standardizedFileURL.path
    let dirPrefix = resolvedDir.hasSuffix("/") ? resolvedDir : (resolvedDir + "/")
    return resolvedFile.hasPrefix(dirPrefix)
  }

  private func finishPendingPickOnMain(with value: Any?) {
    guard let callback = pendingResult else { return }
    pendingResult = nil
    callback(value)
  }

  private func runOnMain(_ block: @escaping () -> Void) {
    if Thread.isMainThread {
      block()
    } else {
      DispatchQueue.main.async(execute: block)
    }
  }
}
