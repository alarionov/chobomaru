// The entitlement state machine (lib/app/subscription/entitlement.dart): every state and transition, the
// remembered verified expiry offline, a clock set back, revoked, grace, billing retry, unverified, could_not_check.
import 'package:chobomaru/app/subscription/entitlement.dart';
import 'package:chobomaru/app/subscription/subscription_store.dart';
import 'package:flutter_test/flutter_test.dart';

final now = DateTime.utc(2027, 4, 10, 9);
final inAMonth = DateTime.utc(2027, 5, 10, 9);
final yesterday = DateTime.utc(2027, 4, 9, 9);

StoredEntitlement stored(DateTime expires, {DateTime? seen}) => StoredEntitlement(expires: expires, seen: seen ?? yesterday);

EntitlementState stateOf(EntitlementDecision d) => d.status.state;

void main() {
  group('StoreKit answered (verified)', () {
    test('subscribed: entitled, and the verified expiry is remembered with the time seen', () {
      final d = decideEntitlement(StoreReading(state: 'subscribed', expires: inAMonth), null, now);
      expect(d.status, const EntitlementStatus(EntitlementState.entitled));
      expect(d.status.grantsAccess, isTrue);
      expect(d.stored, StoredEntitlement(expires: inAMonth, seen: now));
    });

    test('grace period: entitled_grace; remembered until the later of the grace end and the expiry', () {
      final graceEnd = DateTime.utc(2027, 4, 20);
      final d = decideEntitlement(StoreReading(state: 'inGracePeriod', expires: yesterday, graceUntil: graceEnd), null, now);
      expect(stateOf(d), EntitlementState.entitledGrace);
      expect(d.status.grantsAccess, isTrue);
      expect(d.stored!.expires, graceEnd);
    });

    test('billing retry: not entitled, the remembered expiry is forgotten', () {
      final d = decideEntitlement(StoreReading(state: 'inBillingRetryPeriod', expires: yesterday), stored(inAMonth), now);
      expect(stateOf(d), EntitlementState.billingRetry);
      expect(d.status.grantsAccess, isFalse);
      expect(d.stored, isNull);
    });

    test('expired: not entitled, forgotten', () {
      final d = decideEntitlement(StoreReading(state: 'expired', expires: yesterday), stored(inAMonth), now);
      expect(stateOf(d), EntitlementState.expired);
      expect(d.status.grantsAccess, isFalse);
      expect(d.stored, isNull);
    });

    test('revoked ends access at once, even with a remembered expiry still ahead', () {
      final d = decideEntitlement(StoreReading(state: 'revoked', revoked: now), stored(inAMonth), now);
      expect(stateOf(d), EntitlementState.revoked);
      expect(d.status.grantsAccess, isFalse);
      expect(d.stored, isNull);
      // a subscribed transaction that carries a revocation date is revoked too
      final d2 = decideEntitlement(StoreReading(state: 'subscribed', expires: inAMonth, revoked: now), stored(inAMonth), now);
      expect(stateOf(d2), EntitlementState.revoked);
      expect(d2.stored, isNull);
    });

    test('nothing on the device, App Store reachable: never_subscribed; expired when one was remembered', () {
      expect(stateOf(decideEntitlement(const StoreReading(state: 'none'), null, now)), EntitlementState.neverSubscribed);
      final d = decideEntitlement(const StoreReading(state: 'none'), stored(inAMonth), now);
      expect(stateOf(d), EntitlementState.expired);
      expect(d.stored, isNull);
    });
  });

  group('unverified grants nothing', () {
    test('a "subscribed" answer that is not verified reads as no subscription and is never remembered', () {
      final d = decideEntitlement(StoreReading(state: 'subscribed', verified: false, unverified: true, expires: inAMonth), null, now);
      expect(stateOf(d), EntitlementState.neverSubscribed);
      expect(d.status.grantsAccess, isFalse);
      expect(d.stored, isNull);
    });

    test('only unverified, offline, nothing remembered: could_not_check (never open)', () {
      final d = decideEntitlement(
          StoreReading(state: 'subscribed', verified: false, unverified: true, expires: inAMonth, storeReachable: false), null, now);
      expect(stateOf(d), EntitlementState.couldNotCheck);
      expect(d.status.grantsAccess, isFalse);
    });
  });

  group('fail safe: StoreKit cannot be read', () {
    test('the channel failed, nothing remembered: could_not_check, not entitled', () {
      final d = decideEntitlement(null, null, now);
      expect(stateOf(d), EntitlementState.couldNotCheck);
      expect(d.status.grantsAccess, isFalse);
      expect(d.stored, isNull);
    });

    test('offline first launch after a reinstall (no transaction, App Store unreachable): could_not_check', () {
      final d = decideEntitlement(const StoreReading(state: 'none', verified: false, storeReachable: false), null, now);
      expect(stateOf(d), EntitlementState.couldNotCheck);
    });

    test('could_not_check with a remembered, unexpired verified expiry still counts as entitled', () {
      for (final r in [null, const StoreReading(state: 'none', verified: false, storeReachable: false)]) {
        final d = decideEntitlement(r, stored(inAMonth), now);
        expect(d.status, const EntitlementStatus(EntitlementState.entitled, fromStored: true));
        expect(d.status.grantsAccess, isTrue);
        expect(d.stored!.expires, inAMonth, reason: 'kept as it was');
      }
    });

    test('offline subscriber: in until the remembered expiry, not a second longer', () {
      final s = stored(inAMonth);
      expect(decideEntitlement(null, s, inAMonth.subtract(const Duration(seconds: 1))).status.grantsAccess, isTrue);
      expect(stateOf(decideEntitlement(null, s, inAMonth)), EntitlementState.couldNotCheck);
      expect(stateOf(decideEntitlement(null, s, inAMonth.add(const Duration(days: 3)))), EntitlementState.couldNotCheck);
    });

    test('the remembered expiry is an upper bound: repeated offline checks never prolong it', () {
      StoredEntitlement? s = stored(inAMonth);
      for (var day = 0; day < 40; day++) {
        final d = decideEntitlement(null, s, now.add(Duration(days: day)));
        s = d.stored;
        expect(s!.expires, inAMonth);
      }
    });
  });

  group('clock set back', () {
    test('local time is never earlier than a time already seen: setting the clock back does not reopen', () {
      // the app saw 2027-05-12 (after the expiry); the clock is then set back to 2027-04-10
      final s = stored(inAMonth, seen: DateTime.utc(2027, 5, 12));
      final d = decideEntitlement(null, s, now);
      expect(stateOf(d), EntitlementState.couldNotCheck);
      expect(d.stored!.seen, DateTime.utc(2027, 5, 12), reason: 'the time seen never moves back');
      expect(beforeFirstCheck(s, now).status.state, EntitlementState.checking);
    });

    test('the time seen moves forward with the clock', () {
      final d = decideEntitlement(null, stored(inAMonth), now);
      expect(d.stored!.seen, now);
    });
  });

  group('before the first check at launch', () {
    test('a valid remembered expiry: entitled at once (no flash of the subscribe screen)', () {
      expect(beforeFirstCheck(stored(inAMonth), now).status, const EntitlementStatus(EntitlementState.entitled, fromStored: true));
    });
    test('nothing remembered, or expired: checking (not entitled)', () {
      expect(beforeFirstCheck(null, now).status.state, EntitlementState.checking);
      expect(beforeFirstCheck(stored(yesterday), now).status.grantsAccess, isFalse);
    });
  });

  group('plain maps from the channel', () {
    test('StoreReading.fromMap', () {
      final r = StoreReading.fromMap({
        'state': 'inGracePeriod',
        'verified': true,
        'unverified': false,
        'expirationDate': inAMonth.millisecondsSinceEpoch,
        'gracePeriodExpirationDate': inAMonth.millisecondsSinceEpoch,
        'revocationDate': null,
        'storeReachable': true,
      });
      expect(r.state, 'inGracePeriod');
      expect(r.verified, isTrue);
      expect(r.expires, inAMonth);
      expect(r.graceUntil, inAMonth);
      expect(r.revoked, isNull);
      expect(r.storeReachable, isTrue);
      final empty = StoreReading.fromMap(const {});
      expect((empty.state, empty.verified, empty.storeReachable), ('none', false, false), reason: 'missing fields read as nothing verified');
    });

    test('StoredEntitlement json round trip; junk reads as nothing', () {
      final s = StoredEntitlement(expires: inAMonth, seen: now);
      expect(StoredEntitlement.fromJson(s.toJson()), s);
      expect(StoredEntitlement.fromJson('x'), isNull);
      expect(StoredEntitlement.fromJson(const {'expires_ms': 'soon'}), isNull);
    });

    test('StoreProduct and PurchaseResult', () {
      final p = StoreProduct.fromMap(
          {'id': kSubscriptionProductId, 'displayName': 'M', 'displayPrice': 'XTS 1', 'periodUnit': 'month', 'periodValue': 3})!;
      expect((p.periodUnit, p.periodValue, p.displayPrice), (PeriodUnit.month, 3, 'XTS 1'));
      expect(StoreProduct.fromMap({'id': 1}), isNull);
      expect(PurchaseResult.fromMap({'result': 'success'}).outcome, PurchaseOutcome.success);
      expect(PurchaseResult.fromMap({'result': 'userCancelled'}).outcome, PurchaseOutcome.userCancelled);
      expect(PurchaseResult.fromMap({'result': 'pending'}).outcome, PurchaseOutcome.pending);
      final f = PurchaseResult.fromMap({'result': 'failed', 'reason': 'network'});
      expect((f.outcome, f.reason), (PurchaseOutcome.failed, 'network'));
      expect(PurchaseResult.fromMap(null).outcome, PurchaseOutcome.failed);
    });
  });
}
