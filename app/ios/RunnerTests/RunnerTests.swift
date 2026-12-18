// StoreKit journeys host (tools/storekit-sim.sh): `xcodebuild test` runs this XCTest inside Runner.app, whose Dart
// entrypoint is integration_test/storekit_journeys_test.dart. The test holds an SKTestSession (StoreKit testing in
// the simulator) made from ios/Runner/Chobomaru.storekit (the file the StoreJourneys scheme attaches in its Test
// action; by name when a local test-time copy is in RunnerTests.xctest, else from its path). StoreKit testing reaches
// the app only from its next launch after a session exists, so tools/storekit-sim.sh primes the simulator first
// (testSessionServesProduct) and again after a reinstall. It answers the test-only channel
// chobo/storetest, so the Dart journeys can buy, refund, expire, approve Ask to Buy and go "offline" while the app's
// real StoreKit code (Runner/StoreChannel.swift) runs. Test target only: nothing here is in Runner.app.
import Flutter
import StoreKit
import StoreKitTest
import UIKit
import XCTest

@MainActor
private final class Outcome { var text: String? }

@MainActor
final class StoreJourneysTests: XCTestCase {
  private var session: SKTestSession?
  private var result: [String: Any]?
  private var channel: FlutterMethodChannel?
  private let product = "ai.kmgn.chobomaru.monthly"

  private func messenger() -> FlutterBinaryMessenger? {
    for scene in UIApplication.shared.connectedScenes {
      guard let ws = scene as? UIWindowScene else { continue }
      for w in ws.windows {
        if let vc = w.rootViewController as? FlutterViewController { return vc.binaryMessenger }
      }
    }
    return nil
  }

  private func spin(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

  func testStoreKitJourneys() throws {
    var m: FlutterBinaryMessenger?
    let start = Date()
    while m == nil && Date().timeIntervalSince(start) < 180 {
      m = messenger()
      if m == nil { spin(0.5) }
    }
    guard let m else { return XCTFail("no FlutterViewController in the host app") }
    let ch = FlutterMethodChannel(name: "chobo/storetest", binaryMessenger: m)
    channel = ch
    ch.setMethodCallHandler { [weak self] call, reply in
      Task { @MainActor in
        guard let self else { return reply(nil) }
        do {
          reply(try await self.handle(call))
        } catch {
          reply(FlutterError(code: "failed", message: "\(error)", details: nil))
        }
      }
    }
    while result == nil && Date().timeIntervalSince(start) < 45 * 60 { spin(0.5) }
    guard let result else { return XCTFail("the Dart journeys did not report (45 min)") }
    let failures = result["failures"] as? [String] ?? ["no failures list"]
    XCTAssertTrue(failures.isEmpty, "Dart journeys failed: \(failures)")
  }

  /// The session: by name when a local test-time copy of Chobomaru.storekit is in the test bundle (never in the
  /// repo's project: a policy test forbids it), else from the path the Dart side sends (ios/Runner/Chobomaru.storekit).
  /// CHOBO_SKMODE=url (TEST_RUNNER_CHOBO_SKMODE) forces the path.
  private func makeSession(path: String?) throws -> (SKTestSession, String) {
    if ProcessInfo.processInfo.environment["CHOBO_SKMODE"] != "url",
      Bundle(for: StoreJourneysTests.self).url(forResource: "Chobomaru", withExtension: "storekit") != nil {
      return (try SKTestSession(configurationFileNamed: "Chobomaru"), "configurationFileNamed")
    }
    guard let path else { throw NSError(domain: "storetest", code: 1, userInfo: [NSLocalizedDescriptionKey: "no .storekit path"]) }
    return (try SKTestSession(contentsOf: URL(fileURLWithPath: path)), "contentsOf")
  }

  private var diagPath: String {
    ProcessInfo.processInfo.environment["CHOBO_STOREKIT_FILE"]
      ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Runner/Chobomaru.storekit").path
  }

  /// Diagnostic: the session serves the product (no Dart journey).
  func testSessionServesProduct() async throws {
    let (s, how) = try makeSession(path: diagPath)
    s.resetToDefaultState()
    s.clearTransactions()
    s.disableDialogs = true
    let list = try await Product.products(for: [product])
    let sf = await Storefront.current
    print("CHOBO_SKDIAG session=\(how) products=\(list.map { "\($0.id) \($0.displayPrice)" }) storefront=\(sf?.countryCode ?? "nil") storefrontSession=\(s.storefront)")
    XCTAssertEqual(list.count, 1)
  }

  /// Diagnostic: the app-side purchase (Product.purchase) completes without a dialog (no Dart journey).
  func testSessionPurchase() async throws {
    let (s, how) = try makeSession(path: diagPath)
    s.resetToDefaultState()
    s.clearTransactions()
    s.disableDialogs = true
    s.askToBuyEnabled = false
    let sf = await Storefront.current
    guard let p = try await Product.products(for: [product]).first else { return XCTFail("no product") }
    let box = Outcome()
    Task { @MainActor in
      do { box.text = "\(try await p.purchase())" } catch { box.text = "error \(error)" }
    }
    for _ in 0..<80 where box.text == nil { try await Task.sleep(nanoseconds: 250_000_000) }
    let outcome = box.text ?? "timeout 20 s"
    print("CHOBO_SKDIAG session=\(how) purchase price=\(p.displayPrice) storefront=\(sf?.countryCode ?? "nil") storefrontSession=\(s.storefront) -> \(outcome) sessionTransactions=\(s.allTransactions().count)")
    XCTAssertFalse(outcome.hasPrefix("timeout"))
  }

  private func handle(_ call: FlutterMethodCall) async throws -> Any? {
    let a = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "hello":
      return true
    case "start":
      let (s, how) = try makeSession(path: a["path"] as? String)
      print("CHOBO_SKDIAG start session=\(how)")
      if a["reset"] as? Bool ?? true {
        s.resetToDefaultState()
        s.clearTransactions()
      }
      s.disableDialogs = true
      s.askToBuyEnabled = false
      session = s
      return s.allTransactions().count
    case "buy":
      // a purchase made by the session, no purchase UI (the app sees it through Transaction.updates)
      guard let s = session else { return false }
      _ = try await s.buyProduct(identifier: product, options: [])
      return true
    case "clear":
      session?.clearTransactions()
      return true
    case "askToBuy":
      session?.askToBuyEnabled = a["on"] as? Bool ?? false
      return true
    case "approve":
      guard let s = session else { return 0 }
      let pending = s.allTransactions().filter { $0.pendingAskToBuyConfirmation }
      for t in pending { try s.approveAskToBuyTransaction(identifier: t.identifier) }
      return pending.count
    case "refund":
      guard let s = session, let t = s.allTransactions().last(where: { $0.productIdentifier == product }) else { return 0 }
      try s.refundTransaction(identifier: t.identifier)
      return 1
    case "expire":
      try session?.expireSubscription(productIdentifier: product)
      return true
    case "offline":
      guard let s = session else { return false }
      let on = a["on"] as? Bool ?? false
      let e: StoreKitError = .networkError(URLError(.notConnectedToInternet))
      try await s.setSimulatedError(on ? .generic(e) : nil, forAPI: .loadProducts)
      try await s.setSimulatedError(on ? .generic(e) : nil, forAPI: .subscriptionStatus)
      return true
    case "done":
      result = a
      return true
    default:
      return FlutterMethodNotImplemented
    }
  }
}
