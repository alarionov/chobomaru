import Flutter
import UIKit
import os

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    ChoboFiles.prepare()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let reg = engineBridge.pluginRegistry.registrar(forPlugin: "ChoboSys") {
      ChoboSys.register(messenger: reg.messenger())
    }
    if let reg = engineBridge.pluginRegistry.registrar(forPlugin: "ChoboOcr") {
      OcrChannel.register(with: reg.messenger())
    }
    // chobo/store: the App Store subscription (StoreChannel.swift); starts the Transaction.updates listener
    if let reg = engineBridge.pluginRegistry.registrar(forPlugin: "ChoboStore") {
      StoreChannel.register(messenger: reg.messenger())
    }
    // chobo/packs: Apple-hosted asset packs (PackChannel.swift); registers only in a packs build (BAHasManagedAssetPacks
    // in the built Info.plist) on iOS 26.4+, so other builds never refer to AssetPackManager
    if let reg = engineBridge.pluginRegistry.registrar(forPlugin: "ChoboPacks") {
      ChoboPacks.register(messenger: reg.messenger())
    }
  }
}

/// Documents/models (the 3 GB GGUF), Documents/dataset and Documents/book (PoC household book, throwaway): created at launch and excluded from iCloud /
/// computer backups (the flag on a directory covers its contents). Both live in Documents, which app
/// updates and reinstalls over the cable keep; nothing valuable is kept in Caches or tmp.
enum ChoboFiles {
  /// The folders marked at launch and whenever Dart names none. Dart mirrors this list
  /// (lib/app/private_dirs.dart kNativePrivateDirNames): UPDATE BOTH TOGETHER.
  static let defaultNames = ["models", "dataset", "book", "photos"]

  /// defaultNames plus the `names` Dart passes (chobo/sys prepareFiles / backupExcluded {names}); single
  /// folder names under Documents only (no "/", ".", "..").
  static func names(_ arguments: Any?) -> [String] {
    let extra = ((arguments as? [String: Any])?["names"] as? [String]) ?? []
    var out = defaultNames
    for n in extra where !n.isEmpty && n != "." && n != ".." && !n.contains("/") && !out.contains(n) {
      out.append(n)
    }
    return out
  }

  static func prepare(names: [String] = ChoboFiles.defaultNames) {
    guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
    for name in names {
      var url = docs.appendingPathComponent(name, isDirectory: true)
      try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
      var v = URLResourceValues()
      v.isExcludedFromBackup = true
      do { try url.setResourceValues(v) } catch { NSLog("CHOBO_FILES exclude %@ failed: %@", name, "\(error)") }
    }
  }

  /// {models, dataset, book}: each folder's isExcludedFromBackup (false when missing or unreadable).
  static func excluded(names: [String] = ChoboFiles.defaultNames) -> [String: Any] {
    guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return [:] }
    var out: [String: Any] = [:]
    for name in names {
      let url = docs.appendingPathComponent(name, isDirectory: true)
      out[name] = (try? url.resourceValues(forKeys: [.isExcludedFromBackupKey]))?.isExcludedFromBackup ?? false
    }
    return out
  }
}


/// `chobo/sys` (iOS): memory readout and memory warnings for the PoC (docs/platform-contract.md).
///  - `memory` → {phys_footprint, available, limit_hint, resident, physical} in bytes.
///    phys_footprint is what jetsam counts (task_info TASK_VM_INFO); available is os_proc_available_memory();
///    limit_hint = phys_footprint + available ≈ this app's current jetsam limit.
///  - `freeSpace` → {important, available, total} bytes on the Documents volume (before a model fetch).
///  - native → Dart `memoryWarning` (same map) on UIApplication.didReceiveMemoryWarningNotification;
///    Dart answers with chobo_memory_pressure.
final class ChoboSys {
  private static var channel: FlutterMethodChannel?
  private static var observer: NSObjectProtocol?

  static func register(messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "chobo/sys", binaryMessenger: messenger)
    ch.setMethodCallHandler { call, result in
      switch call.method {
      case "memory": result(memory())
      case "keepAwake":
        let on = ((call.arguments as? [String: Any])?["on"] as? Bool) ?? false
        DispatchQueue.main.async { UIApplication.shared.isIdleTimerDisabled = on; result(nil) }
      case "deviceState": result(deviceState())
      case "freeSpace": result(freeSpace())
      case "prepareFiles": ChoboFiles.prepare(names: ChoboFiles.names(call.arguments)); result(nil)
      case "backupExcluded": result(ChoboFiles.excluded(names: ChoboFiles.names(call.arguments)))
      default: result(FlutterMethodNotImplemented)
      }
    }
    channel = ch
    observer = NotificationCenter.default.addObserver(
      forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
    ) { _ in
      NSLog("CHOBO_SYS memory warning %@", memory().description)
      ch.invokeMethod("memoryWarning", arguments: memory())
    }
  }

  /// {thermal_state: nominal|fair|serious|critical, low_power: Bool}
  static func deviceState() -> [String: Any] {
    let t: String
    switch ProcessInfo.processInfo.thermalState {
    case .nominal: t = "nominal"
    case .fair: t = "fair"
    case .serious: t = "serious"
    case .critical: t = "critical"
    @unknown default: t = "unknown"
    }
    #if targetEnvironment(simulator)
    let sim = true
    #else
    let sim = false
    #endif
    return ["thermal_state": t, "low_power": ProcessInfo.processInfo.isLowPowerModeEnabled, "simulator": sim]
  }

  /// `freeSpace` → {important, available, total} in bytes for the volume of Documents (where models/ is).
  /// important = volumeAvailableCapacityForImportantUsage: what iOS will make room for (it may purge caches);
  /// the app checks it before any model fetch (docs/platform-contract.md 3d). NSNull when unreadable.
  static func freeSpace() -> [String: Any] {
    guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
      return ["important": NSNull(), "available": NSNull(), "total": NSNull()]
    }
    let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey, .volumeTotalCapacityKey]
    let v = try? docs.resourceValues(forKeys: keys)
    func num<T: BinaryInteger>(_ x: T?) -> Any { x.map { Int($0) } ?? NSNull() }
    return [
      "important": num(v?.volumeAvailableCapacityForImportantUsage),
      "available": num(v?.volumeAvailableCapacity),
      "total": num(v?.volumeTotalCapacity),
    ]
  }

  static func memory() -> [String: Any] {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
      }
    }
    let footprint = kr == KERN_SUCCESS ? Int(info.phys_footprint) : -1
    let available = Int(os_proc_available_memory())
    return [
      "phys_footprint": footprint,
      "resident": kr == KERN_SUCCESS ? Int(info.resident_size) : -1,
      "available": available,
      // os_proc_available_memory() is 0 where no limit applies (e.g. the simulator): no hint then
      "limit_hint": (available > 0 && footprint >= 0) ? footprint + available : NSNull(),
      "physical": Int(ProcessInfo.processInfo.physicalMemory),
    ]
  }
}
