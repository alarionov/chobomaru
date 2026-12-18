// chobo/store MethodChannel for iOS: the App Store subscription through StoreKit 2
// (Dart side: lib/app/subscription/channel_store.dart, the only Dart file that names this channel).
// Registered in AppDelegate.didInitializeImplicitFlutterEngine, which also starts the Transaction.updates
// listener at launch. Only VerificationResult.verified transactions count; unverified ones grant nothing.
// No network code of ours: StoreKit talks to the App Store. No analytics, no account.
//
// Methods (all answer plain maps; dates are milliseconds since 1970):
//  - products {ids} -> [{id, displayName, displayPrice, periodUnit: day|week|month|year, periodValue}]
//    (FlutterError code network | not_available | failed when StoreKit cannot answer)
//  - entitlement -> {state: subscribed | inGracePeriod | inBillingRetryPeriod | expired | revoked | none,
//    verified, unverified, expirationDate?, revocationDate?, gracePeriodExpirationDate?, storeReachable}
//  - purchase {id} -> {result: success | userCancelled | pending | failed, reason?}
//  - restore -> {result: success | userCancelled | failed, reason?} (AppStore.sync)
//  - openUrl {url} -> Bool (https only, the system browser; no web view)
//  - native -> Dart `updated` (no arguments) on every Transaction.updates element.
import Flutter
import StoreKit
import UIKit

@MainActor
enum StoreChannel {
  static let productID = "ai.kmgn.chobomaru.monthly"
  private static var channel: FlutterMethodChannel?
  private static var updates: Task<Void, Never>?

  static func register(messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "chobo/store", binaryMessenger: messenger)
    ch.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any]
      Task { @MainActor in
        switch call.method {
        case "products": result(await products(ids: args?["ids"] as? [String] ?? [productID]))
        case "entitlement": result(await entitlement())
        case "purchase": result(await purchase(id: args?["id"] as? String ?? productID))
        case "restore": result(await restore())
        case "openUrl":
          guard let s = args?["url"] as? String, let url = URL(string: s), url.scheme == "https" else { result(false); return }
          UIApplication.shared.open(url, options: [:]) { ok in result(ok) }
        default: result(FlutterMethodNotImplemented)
        }
      }
    }
    channel = ch
    // renewals, refunds, Ask to Buy approvals, purchases made on another device: finish, then let Dart re-check
    updates = Task.detached {
      for await update in Transaction.updates {
        if case .verified(let t) = update { await t.finish() }
        await StoreChannel.notifyUpdated()
      }
    }
  }

  static func notifyUpdated() { channel?.invokeMethod("updated", arguments: nil) }

  static func ms(_ d: Date) -> Int { Int((d.timeIntervalSince1970 * 1000).rounded()) }

  static func errorKind(_ error: Error) -> String {
    if let e = error as? StoreKitError {
      switch e {
      case .networkError: return "network"
      case .userCancelled: return "cancelled"
      case .notAvailableInStorefront, .notEntitled: return "not_available"
      default: return "failed"
      }
    }
    if error is URLError { return "network" }
    return "failed"
  }

  static func unitName(_ u: Product.SubscriptionPeriod.Unit) -> String {
    switch u {
    case .day: return "day"
    case .week: return "week"
    case .month: return "month"
    case .year: return "year"
    @unknown default: return "unknown"
    }
  }

  static func products(ids: [String]) async -> Any {
    do {
      let list = try await Product.products(for: ids)
      return list.map { p -> [String: Any] in
        var m: [String: Any] = ["id": p.id, "displayName": p.displayName, "displayPrice": p.displayPrice]
        if let period = p.subscription?.subscriptionPeriod {
          m["periodUnit"] = unitName(period.unit)
          m["periodValue"] = period.value
        }
        return m
      }
    } catch {
      return FlutterError(code: errorKind(error), message: "\(error)", details: nil)
    }
  }

  /// Rank of a renewal state: the best one wins when there are several (Family Sharing).
  static func rank(_ s: Product.SubscriptionInfo.RenewalState) -> (Int, String) {
    switch s {
    case .subscribed: return (5, "subscribed")
    case .inGracePeriod: return (4, "inGracePeriod")
    case .inBillingRetryPeriod: return (3, "inBillingRetryPeriod")
    case .expired: return (2, "expired")
    case .revoked: return (1, "revoked")
    default: return (0, "none")
    }
  }

  static func entitlement() async -> [String: Any] {
    var out: [String: Any] = ["state": "none", "verified": false, "unverified": false, "storeReachable": false]
    // offline too: the device's own copy of the verified transactions
    for await r in Transaction.currentEntitlements {
      switch r {
      case .verified(let t):
        guard t.productID == productID else { continue }
        out["verified"] = true
        out["state"] = t.revocationDate == nil ? "subscribed" : "revoked"
        if let d = t.expirationDate { out["expirationDate"] = ms(d) }
        if let d = t.revocationDate { out["revocationDate"] = ms(d) }
      case .unverified(let t, _):
        if t.productID == productID { out["unverified"] = true }
      }
    }
    // grace period, billing retry, expired, revoked: the subscription status (needs the App Store or its cache)
    do {
      guard let product = try await Product.products(for: [productID]).first else { return out }
      out["storeReachable"] = true
      var best = -1
      for s in try await product.subscription?.status ?? [] {
        guard case .verified(let t) = s.transaction, t.productID == productID else {
          out["unverified"] = true
          continue
        }
        let (r, name) = rank(s.state)
        guard r > best else { continue }
        best = r
        out["verified"] = true
        out["state"] = name
        out["expirationDate"] = t.expirationDate.map(ms) ?? NSNull()
        out["revocationDate"] = t.revocationDate.map(ms) ?? NSNull()
        out["gracePeriodExpirationDate"] = NSNull()
        if s.state == .inGracePeriod, case .verified(let info) = s.renewalInfo, let g = info.gracePeriodExpirationDate {
          out["gracePeriodExpirationDate"] = ms(g)
        }
      }
    } catch {
      out["storeReachable"] = false
    }
    return out
  }

  static func purchase(id: String) async -> [String: Any] {
    do {
      guard let product = try await Product.products(for: [id]).first else { return ["result": "failed", "reason": "not_available"] }
      switch try await product.purchase() {
      case .success(let v):
        guard case .verified(let t) = v else { return ["result": "failed", "reason": "unverified"] }
        await t.finish()
        return ["result": "success"]
      case .userCancelled: return ["result": "userCancelled"]
      case .pending: return ["result": "pending"]
      @unknown default: return ["result": "failed", "reason": "failed"]
      }
    } catch {
      let k = errorKind(error)
      return k == "cancelled" ? ["result": "userCancelled"] : ["result": "failed", "reason": k]
    }
  }

  static func restore() async -> [String: Any] {
    do {
      try await AppStore.sync()
      return ["result": "success"]
    } catch {
      let k = errorKind(error)
      return k == "cancelled" ? ["result": "userCancelled"] : ["result": "failed", "reason": k]
    }
  }
}
