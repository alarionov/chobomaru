// `chobo/packs` + `chobo/packs/events`: Apple-hosted asset packs (Background Assets) for the store-packs build
// (docs/design-model-asset-packs.md; Dart side lib/app/packs/pack_platform.dart). Based on the spike's
// SpikePacks.swift (iOS 27.2 simulator, RESULTS.md).
//
// Registered ONLY when the built Info.plist has BAHasManagedAssetPacks = YES (the Runner phase "Asset packs" adds
// it in a packs build) and the OS is iOS 26.4 or later. A bundled or dev build never registers the channel and so
// never refers to AssetPackManager ("The first time that your code refers to the shared manager, Background Assets
// considers that your app is opting into automatic system management"). Dart asks nothing before its memory gate.
//
// No network code: the system downloads. No URLSession, no Network framework (policy test).
//
// Spike findings honoured:
//  1. url(for:) returns a path even when the file does not exist: `status` uses assetPackIsAvailableLocally and
//     localStatus, `paths` refuses unless both packs are local and both files exist.
//  2. every url(for:) call stages a new clone (new inode): `paths` resolves once per process (cleared by `remove`).
//  3. the file is in the Background Assets daemon's container: `probe` opens and maps it as llama.cpp does and
//     reports errno verbatim; `probeDescriptor` tries descriptor(for:searchingInAssetPackWithID:).
import BackgroundAssets
import CryptoKit
import Darwin
import Flutter
import Foundation
import Network // NWPathMonitor only (reads the path type; no connection is ever made)
import System
import UIKit
import UserNotifications

/// The pack ids and paths. The Dart twin is lib/app/model_files.dart (kModelPackId, kModelPackPath,
/// kAdapterPackId, kAdapterPackPath); test/policy/model_packs_policy_test.dart checks that they are equal.
enum ChoboPacks {
  static let modelPackID = "model-gemma4e2b-q4km-1"
  static let modelPackPath = "model/gemma-4-E2B-it-Q4_K_M.gguf"
  static let adapterPackID = "addon-v3b-clean-1"
  static let adapterPackPath = "addon/v3b-clean-1.gguf"
  static let ids = [modelPackID, adapterPackID]

  /// A packs build: the Runner phase "Asset packs" put BAHasManagedAssetPacks into the built Info.plist.
  static var enabled: Bool { (Bundle.main.object(forInfoDictionaryKey: "BAHasManagedAssetPacks") as? Bool) == true }

  @MainActor static func register(messenger: FlutterBinaryMessenger) {
    guard enabled else { return }
    if #available(iOS 26.4, *) {
      PackChannel.shared.register(messenger: messenger)
    }
  }
}

@available(iOS 26.4, *)
@MainActor
final class PackChannel: NSObject, FlutterStreamHandler {
  static let shared = PackChannel()
  private var sink: FlutterEventSink?
  private var lastError: [String: String] = [:]
  private var running: Set<String> = []
  /// The last byte counts seen per pack (statusUpdates), for `status` of a pack that is downloading.
  private var progress: [String: (done: Int, total: Int)] = [:]
  private var watchers: [String: Task<Void, Never>] = [:]
  /// url(for:) of both files, once per process (spike finding 2).
  private var resolved: (model: String, adapter: String)?

  func register(messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "chobo/packs", binaryMessenger: messenger)
    ch.setMethodCallHandler { [weak self] call, result in
      MainActor.assumeIsolated { self?.handle(call, result) }
    }
    FlutterEventChannel(name: "chobo/packs/events", binaryMessenger: messenger).setStreamHandler(self)
  }

  nonisolated func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    MainActor.assumeIsolated { self.sink = events }
    return nil
  }

  nonisolated func onCancel(withArguments arguments: Any?) -> FlutterError? {
    MainActor.assumeIsolated { self.sink = nil }
    return nil
  }

  /// Every event has id, event, done, total (bytes; 0 when unknown) and error (failed only).
  private func send(_ id: String, _ event: String, done: Int = 0, total: Int = 0, error: String? = nil) {
    var m: [String: Any] = ["id": id, "event": event, "done": done, "total": total]
    if let error { m["error"] = error }
    sink?(m)
  }

  private func arg<T>(_ call: FlutterMethodCall, _ key: String) -> T? { (call.arguments as? [String: Any])?[key] as? T }

  private func err(_ code: String, _ message: String) -> FlutterError { FlutterError(code: code, message: message, details: nil) }

  private func pinnedID(_ call: FlutterMethodCall, _ result: FlutterResult) -> String? {
    guard let id: String = arg(call, "id"), ChoboPacks.ids.contains(id) else {
      result(err("bad_args", "id must be one of \(ChoboPacks.ids)")); return nil
    }
    return id
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let m = AssetPackManager.shared
    switch call.method {
    case "status":
      guard let ids: [String] = arg(call, "ids") else { result(err("bad_args", "ids must be a list of pack ids")); return }
      Task { @MainActor in
        var out: [String: Any] = [:]
        for id in ids {
          let avail = m.assetPackIsAvailableLocally(withID: id)
          let st = await m.localStatus(ofAssetPackWithID: id)
          let state: String
          if avail { state = "available" }
          else if st.contains(.downloading) || running.contains(id) { state = "downloading" }
          else if lastError[id] != nil { state = "failed" }
          else { state = "absent" }
          let p = progress[id] ?? (0, 0)
          var e: [String: Any] = ["state": state, "done": p.done, "total": p.total]
          if state == "failed", let le = lastError[id] { e["error"] = le }
          out[id] = e
        }
        result(out)
      }
    case "ensure":
      guard let id = pinnedID(call, result) else { return }
      let notify: Bool = arg(call, "notify") ?? false
      running.insert(id)
      lastError[id] = nil
      watch(id)
      Task { @MainActor in
        do {
          let pack: AssetPack
          do {
            pack = try await m.assetPack(withID: id)
          } catch {
            // right after launch assetPack(withID:) may read a stale cached manifest that lacks a new id: once more
            try await Task.sleep(nanoseconds: 2_000_000_000)
            pack = try await m.assetPack(withID: id)
          }
          try await m.ensureLocalAvailability(of: pack, requireLatestVersion: false)
          running.remove(id)
          if notify && ChoboPacks.ids.allSatisfy({ m.assetPackIsAvailableLocally(withID: $0) }) { postReady() }
          result(nil)
        } catch {
          running.remove(id)
          let text = PackErrors.text(for: error)
          if lastError[id] == nil { send(id, "failed", error: text) } // the watcher did not report it
          lastError[id] = text
          result(err(PackErrors.code(for: error), text))
        }
      }
    case "paths":
      if let r = resolved { result(["model": r.model, "adapter": r.adapter, "kind": "url"]); return }
      guard ChoboPacks.ids.allSatisfy({ m.assetPackIsAvailableLocally(withID: $0) }) else {
        result(err("absent", "an asset pack is not local: \(ChoboPacks.ids.filter { !m.assetPackIsAvailableLocally(withID: $0) })")); return
      }
      Task.detached(priority: .userInitiated) { // url(for:) must not block the main thread
        var paths: (String, String)?
        var failure: (code: String, message: String)?
        do {
          let mp = try m.url(for: FilePath(ChoboPacks.modelPackPath)).path
          let ap = try m.url(for: FilePath(ChoboPacks.adapterPackPath)).path
          if let missing = [mp, ap].first(where: { !FileManager.default.fileExists(atPath: $0) }) {
            failure = ("absent", "url(for:) names a missing file: \(missing)")
          } else {
            paths = (mp, ap)
          }
        } catch {
          failure = ("failed", String(describing: error))
        }
        let (got, bad) = (paths, failure)
        await MainActor.run {
          if let got {
            PackChannel.shared.resolved = PackChannel.shared.resolved ?? got // a parallel call may have won: keep one
            let k = PackChannel.shared.resolved!
            result(["model": k.model, "adapter": k.adapter, "kind": "url"])
          } else {
            result(FlutterError(code: bad?.code ?? "failed", message: bad?.message ?? "no path", details: nil))
          }
        }
      }
    case "probe":
      guard let path: String = arg(call, "path") else { result(err("bad_args", "path must be a String")); return }
      let hash: Bool = arg(call, "hash") ?? false
      Task.detached(priority: .userInitiated) {
        let r = PackFiles.probe(path: path, hash: hash)
        await MainActor.run { result(r) }
      }
    case "probeDescriptor":
      guard let id = pinnedID(call, result) else { return }
      guard let path: String = arg(call, "path") else { result(err("bad_args", "path must be a String")); return }
      let hash: Bool = arg(call, "hash") ?? false
      Task.detached(priority: .userInitiated) {
        var r: [String: Any]
        do {
          let fd = try m.descriptor(for: FilePath(path), searchingInAssetPackWithID: id)
          defer { try? fd.close() }
          r = PackFiles.probe(fd: fd.rawValue, hash: hash)
        } catch {
          r = PackFiles.failure(open: false, error: String(describing: error))
        }
        r["path_kind"] = "descriptor"
        let out = r
        await MainActor.run { result(out) }
      }
    case "remove":
      // any id of ours the app ever requested (an old app version's pack is removed after the new one is verified)
      guard let id: String = arg(call, "id"), !id.isEmpty else { result(err("bad_args", "id must be a pack id")); return }
      if ChoboPacks.ids.contains(id) { resolved = nil } // the next paths call resolves again (a new download is a new file)
      Task { @MainActor in
        do {
          try await m.remove(assetPackWithID: id)
          lastError[id] = nil
          progress[id] = nil
          result(nil)
        } catch { result(err("failed", String(describing: error))) }
      }
    case "keepAwake":
      // only while a pack downloads with the app in front (Dart decides): leaving the app can lose the download
      UIApplication.shared.isIdleTimerDisabled = (arg(call, "on") as Bool?) ?? false
      result(nil)
    case "network":
      // one reading of the current path, then the monitor is cancelled
      let monitor = NWPathMonitor()
      let once = PackOnce()
      monitor.pathUpdateHandler = { path in
        guard once.first() else { return }
        monitor.cancel()
        let type: String
        if path.status != .satisfied { type = "none" }
        else if path.usesInterfaceType(.wifi) { type = "wifi" }
        else if path.usesInterfaceType(.cellular) { type = "cellular" }
        else if path.usesInterfaceType(.wiredEthernet) { type = "wired" }
        else { type = "other" }
        let out: [String: Any] = ["type": type, "expensive": path.isExpensive, "constrained": path.isConstrained]
        DispatchQueue.main.async { result(out) }
      }
      monitor.start(queue: DispatchQueue(label: "chobo.packs.network"))
    case "requestNotifications":
      UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
        DispatchQueue.main.async { result(granted) }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// statusUpdates of one pack -> events {id, event, done, total, error}; downloading at most every 0.5 %.
  private func watch(_ id: String) {
    watchers[id]?.cancel()
    watchers[id] = Task { @MainActor in
      var last = -1.0
      for await u in AssetPackManager.shared.statusUpdates(forAssetPackWithID: id) {
        switch u {
        case .began(let p):
          progress[id] = (0, p.downloadSize)
          send(id, "began", done: 0, total: p.downloadSize)
        case .paused:
          let p = progress[id] ?? (0, 0)
          send(id, "paused", done: p.done, total: p.total)
        case .downloading(_, let pr):
          let done = Int(pr.completedUnitCount), total = Int(pr.totalUnitCount)
          let known = done >= 0 && total > 0
          progress[id] = known ? (done, total) : (0, 0)
          let f = pr.fractionCompleted
          if f - last >= 0.005 || f >= 1.0 {
            last = f
            send(id, "downloading", done: known ? done : 0, total: known ? total : 0)
          }
        case .finished:
          let p = progress[id] ?? (0, 0)
          send(id, "finished", done: p.total > 0 ? p.total : p.done, total: p.total)
          return
        case .failed(_, let e):
          let text = PackErrors.text(for: e)
          lastError[id] = text
          let p = progress[id] ?? (0, 0)
          send(id, "failed", done: p.done, total: p.total, error: text)
          return
        @unknown default: break
        }
      }
    }
  }

  /// The opt-in notification (Settings switch; permission asked there): only when the app is not in front.
  private func postReady() {
    guard UIApplication.shared.applicationState != .active else { return }
    let c = UNMutableNotificationContent()
    let ja = Locale.preferredLanguages.first?.hasPrefix("ja") ?? false
    c.body = ja ? "AIでの読み取りが使えるようになりました。" : "AI reading is ready."
    UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "chobo.pack.ready", content: c, trigger: nil))
  }
}

/// True exactly once (the first NWPathMonitor update answers the call).
final class PackOnce: @unchecked Sendable {
  private let lock = NSLock()
  private var done = false
  func first() -> Bool {
    lock.lock(); defer { lock.unlock() }
    if done { return false }
    done = true
    return true
  }
}

/// The contract's error code of a failed `ensure`; the message stays String(describing: error) verbatim.
enum PackErrors {
  /// The whole chain, verbatim: the description, then each underlying error and the userInfo (PipelineNotFound may
  /// sit only in an underlying error of a generic helper error, Code=1).
  static func text(for error: Error) -> String {
    var parts = [String(describing: error)]
    var e: NSError? = error as NSError
    var depth = 0
    while let cur = e, depth < 6 {
      if !cur.userInfo.isEmpty { parts.append("userInfo: \(cur.userInfo)") }
      e = cur.userInfo[NSUnderlyingErrorKey] as? NSError
      if let u = e { parts.append("underlying: \(String(describing: u))") }
      depth += 1
    }
    return parts.joined(separator: " | ")
  }

  static func code(for error: Error) -> String {
    if error is CancellationError { return "cancelled" }
    let ns = error as NSError
    if ns.domain == NSURLErrorDomain {
      switch ns.code {
      case NSURLErrorCancelled: return "cancelled"
      case NSURLErrorNetworkConnectionLost: return "interrupted"
      case NSURLErrorNotConnectedToInternet, NSURLErrorTimedOut, NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost,
           NSURLErrorDNSLookupFailed, NSURLErrorInternationalRoamingOff, NSURLErrorDataNotAllowed: return "network"
      default: return "failed"
      }
    }
    if (ns.domain == NSCocoaErrorDomain && ns.code == NSFileWriteOutOfSpaceError) || (ns.domain == NSPOSIXErrorDomain && ns.code == Int(ENOSPC)) {
      return "no_space"
    }
    return "failed"
  }
}

/// open + fstat + mmap(PROT_READ, MAP_SHARED) like llama-mmap.cpp, the GGUF magic, and the sha256 over the mapping
/// in 8 MB chunks (CryptoKit). Errors carry errno and strerror verbatim.
enum PackFiles {
  /// The contract's probe map: path_kind, open, mmap, bytes, sha256 (null unless hashed), seconds (the hash's time;
  /// 0 without a hash), error (null when ok).
  static func failure(open: Bool, bytes: Int = 0, error: String) -> [String: Any] {
    ["path_kind": "url", "open": open, "mmap": false, "bytes": bytes, "sha256": NSNull(), "seconds": 0.0, "error": error]
  }

  private static func errnoText(_ what: String) -> String { "\(what) errno=\(errno) \(String(cString: strerror(errno)))" }

  static func probe(path: String, hash: Bool) -> [String: Any] {
    let fd = open(path, O_RDONLY)
    if fd < 0 { return failure(open: false, error: errnoText("open")) }
    defer { close(fd) }
    var r = probe(fd: fd, hash: hash)
    r["path_kind"] = "url"
    return r
  }

  static func probe(fd: Int32, hash: Bool) -> [String: Any] {
    var st = stat()
    guard fstat(fd, &st) == 0 else { return failure(open: true, error: errnoText("fstat")) }
    let size = Int(st.st_size)
    guard size >= 4 else { return failure(open: true, bytes: size, error: "file too small for GGUF (\(size) bytes)") }
    guard let base = mmap(nil, size, PROT_READ, MAP_SHARED, fd, 0), base != MAP_FAILED else {
      return failure(open: true, bytes: size, error: errnoText("mmap"))
    }
    defer { munmap(base, size) }
    let p = base.assumingMemoryBound(to: UInt8.self)
    var out: [String: Any] = ["path_kind": "url", "open": true, "mmap": true, "bytes": size, "sha256": NSNull(), "seconds": 0.0, "error": NSNull()]
    if !(p[0] == 0x47 && p[1] == 0x47 && p[2] == 0x55 && p[3] == 0x46) { // "GGUF"
      out["error"] = String(format: "bad GGUF magic %02x%02x%02x%02x", p[0], p[1], p[2], p[3])
    }
    if hash {
      let t = Date()
      var h = SHA256()
      var off = 0
      let chunk = 8 * 1024 * 1024
      while off < size {
        let n = min(chunk, size - off)
        h.update(bufferPointer: UnsafeRawBufferPointer(start: base + off, count: n))
        off += n
      }
      out["sha256"] = h.finalize().map { String(format: "%02x", $0) }.joined()
      out["seconds"] = Date().timeIntervalSince(t)
    }
    return out
  }
}
