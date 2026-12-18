// The subscription's entitlement, decided in pure Dart from what StoreKit answered (lib/app/subscription/
// subscription_store.dart StoreReading) and what this app remembered from the last verified answer
// (StoredEntitlement, settings.json `subscription`). No I/O here; the controller does the reading and writing.
//
// Rules (approved design, 2026-12-13):
//  - only verified transactions count (the native side reports state from verified ones only; `verified: false`
//    always reads as no subscription);
//  - fail safe, never open silently: when StoreKit cannot be read and nothing valid is remembered, the state is
//    could_not_check (not entitled; Restore and Try again are offered);
//  - a remembered verified expiry lets an offline subscriber in until that expiry, never longer: the stored expiry
//    is an upper bound written only from StoreKit's own dates, and local time is measured against the latest time
//    this app has seen (a clock set back does not move "now" back);
//  - a revoked (refunded) transaction ends access at once and forgets the remembered expiry;
//  - grace period: entitled; billing retry: not entitled.

/// The states the app tells apart.
enum EntitlementState {
  /// Before the first answer at launch (nothing valid remembered).
  checking,
  entitled,

  /// Apple could not renew, but the grace period keeps the subscription going.
  entitledGrace,

  /// Apple is retrying the payment after the grace period: not entitled.
  billingRetry,
  expired,

  /// Refunded or revoked by Apple.
  revoked,
  neverSubscribed,

  /// StoreKit could not be read and nothing valid is remembered.
  couldNotCheck,
}

class EntitlementStatus {
  const EntitlementStatus(this.state, {this.fromStored = false});
  final EntitlementState state;

  /// Entitled only through the remembered verified expiry (StoreKit not readable now).
  final bool fromStored;

  bool get grantsAccess => state == EntitlementState.entitled || state == EntitlementState.entitledGrace;

  @override
  bool operator ==(Object other) => other is EntitlementStatus && other.state == state && other.fromStored == fromStored;
  @override
  int get hashCode => Object.hash(state, fromStored);
  @override
  String toString() => 'EntitlementStatus($state${fromStored ? ', stored' : ''})';
}

/// What StoreKit answered (the `entitlement` map of chobo/store).
class StoreReading {
  const StoreReading(
      {required this.state, this.verified = true, this.unverified = false, this.expires, this.revoked, this.graceUntil, this.storeReachable = true});

  /// subscribed | inGracePeriod | inBillingRetryPeriod | expired | revoked | none
  final String state;

  /// The state comes from a verified transaction. False: nothing verified was found (reads as none).
  final bool verified;

  /// An unverified transaction was seen (it grants nothing).
  final bool unverified;
  final DateTime? expires, revoked, graceUntil;

  /// StoreKit answered the product / status query (false: offline or the App Store not reachable).
  final bool storeReachable;

  static DateTime? _date(Object? v) => v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt(), isUtc: true) : null;

  factory StoreReading.fromMap(Map<Object?, Object?> m) => StoreReading(
        state: m['state'] is String ? m['state'] as String : 'none',
        verified: m['verified'] == true,
        unverified: m['unverified'] == true,
        expires: _date(m['expirationDate']),
        revoked: _date(m['revocationDate']),
        graceUntil: _date(m['gracePeriodExpirationDate']),
        storeReachable: m['storeReachable'] == true,
      );
}

/// The last verified entitlement: its expiry (from StoreKit) and the latest local time this app has seen.
class StoredEntitlement {
  const StoredEntitlement({required this.expires, required this.seen});
  final DateTime expires;
  final DateTime seen;

  Map<String, Object?> toJson() => {'expires_ms': expires.millisecondsSinceEpoch, 'seen_ms': seen.millisecondsSinceEpoch};

  static StoredEntitlement? fromJson(Object? v) {
    if (v is! Map) return null;
    final e = v['expires_ms'], s = v['seen_ms'];
    if (e is! num || s is! num) return null;
    return StoredEntitlement(
        expires: DateTime.fromMillisecondsSinceEpoch(e.toInt(), isUtc: true), seen: DateTime.fromMillisecondsSinceEpoch(s.toInt(), isUtc: true));
  }

  @override
  bool operator ==(Object other) => other is StoredEntitlement && other.expires == expires && other.seen == seen;
  @override
  int get hashCode => Object.hash(expires, seen);
}

class EntitlementDecision {
  const EntitlementDecision(this.status, this.stored);
  final EntitlementStatus status;

  /// What to remember now (null: forget).
  final StoredEntitlement? stored;
}

DateTime _later(DateTime a, DateTime b) => a.isAfter(b) ? a : b;

/// "Now" for the remembered expiry: never earlier than a time already seen (a clock set back changes nothing).
DateTime effectiveNow(DateTime now, StoredEntitlement? stored) => stored == null ? now.toUtc() : _later(now.toUtc(), stored.seen);

/// Before StoreKit answers at launch: entitled through a valid remembered expiry, else checking.
EntitlementDecision beforeFirstCheck(StoredEntitlement? stored, DateTime now) {
  final eff = effectiveNow(now, stored);
  if (stored != null && eff.isBefore(stored.expires)) {
    return EntitlementDecision(const EntitlementStatus(EntitlementState.entitled, fromStored: true), StoredEntitlement(expires: stored.expires, seen: eff));
  }
  return EntitlementDecision(const EntitlementStatus(EntitlementState.checking), stored == null ? null : StoredEntitlement(expires: stored.expires, seen: eff));
}

/// The decision for one check. [reading] null: StoreKit could not be read at all (the channel failed).
EntitlementDecision decideEntitlement(StoreReading? reading, StoredEntitlement? stored, DateTime now) {
  final eff = effectiveNow(now, stored);
  final storedValid = stored != null && eff.isBefore(stored.expires);
  final kept = stored == null ? null : StoredEntitlement(expires: stored.expires, seen: eff);

  // StoreKit did not answer: the remembered expiry, else "could not check" (never open silently)
  EntitlementDecision unreadable() => storedValid
      ? EntitlementDecision(const EntitlementStatus(EntitlementState.entitled, fromStored: true), kept)
      : EntitlementDecision(const EntitlementStatus(EntitlementState.couldNotCheck), kept);

  if (reading == null) return unreadable();
  // unverified grants nothing: read as no subscription
  final state = reading.verified ? reading.state : 'none';
  StoredEntitlement? remember(DateTime? until) => until == null ? null : StoredEntitlement(expires: until, seen: eff);
  switch (state) {
    case 'revoked':
      return const EntitlementDecision(EntitlementStatus(EntitlementState.revoked), null);
    case 'subscribed':
      if (reading.revoked != null) return const EntitlementDecision(EntitlementStatus(EntitlementState.revoked), null);
      return EntitlementDecision(const EntitlementStatus(EntitlementState.entitled), remember(reading.expires));
    case 'inGracePeriod':
      final until = reading.graceUntil == null || reading.expires == null
          ? (reading.graceUntil ?? reading.expires)
          : _later(reading.graceUntil!, reading.expires!);
      return EntitlementDecision(const EntitlementStatus(EntitlementState.entitledGrace), remember(until));
    case 'inBillingRetryPeriod':
      return const EntitlementDecision(EntitlementStatus(EntitlementState.billingRetry), null);
    case 'expired':
      return const EntitlementDecision(EntitlementStatus(EntitlementState.expired), null);
    default:
      // nothing verified on the device
      if (!reading.storeReachable) return unreadable();
      return EntitlementDecision(EntitlementStatus(stored != null ? EntitlementState.expired : EntitlementState.neverSubscribed), null);
  }
}
