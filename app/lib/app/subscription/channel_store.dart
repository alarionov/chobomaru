// The store build's SubscriptionStore: StoreKit 2 through the native chobo/store channel
// (ios-ocr-src/ios/Runner/StoreChannel.swift). The ONLY Dart file that names that channel
// (test/policy/subscription_policy_test.dart).
import 'dart:async';

import 'package:flutter/services.dart';

import 'entitlement.dart';
import 'subscription_store.dart';

class ChannelSubscriptionStore implements SubscriptionStore {
  ChannelSubscriptionStore({MethodChannel? channel}) : _ch = channel ?? const MethodChannel('chobo/store') {
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'updated') _updates.add(null);
    });
  }
  final MethodChannel _ch;
  final _updates = StreamController<void>.broadcast();

  @override
  bool get paywall => true;

  static StoreFailure _failure(Object e) => switch (e) {
        PlatformException(:final code, :final message) =>
          StoreFailure(const {'network', 'not_available'}.contains(code) ? code : 'failed', message),
        _ => StoreFailure('failed', '$e'),
      };

  @override
  Future<List<StoreProduct>> products(List<String> ids) async {
    try {
      final v = await _ch.invokeMethod<List<Object?>>('products', {'ids': ids});
      return [for (final p in v ?? const []) StoreProduct.fromMap(p)].whereType<StoreProduct>().toList();
    } catch (e) {
      throw _failure(e);
    }
  }

  @override
  Future<StoreReading> entitlement() async {
    final v = await _ch.invokeMethod<Map<Object?, Object?>>('entitlement');
    if (v == null) throw const StoreFailure('failed', 'no answer');
    return StoreReading.fromMap(v);
  }

  @override
  Future<PurchaseResult> purchase(String productId) async {
    try {
      return PurchaseResult.fromMap(await _ch.invokeMethod<Object?>('purchase', {'id': productId}));
    } catch (e) {
      return PurchaseResult(PurchaseOutcome.failed, _failure(e).kind);
    }
  }

  @override
  Future<PurchaseResult> restore() async {
    try {
      return PurchaseResult.fromMap(await _ch.invokeMethod<Object?>('restore'));
    } catch (e) {
      return PurchaseResult(PurchaseOutcome.failed, _failure(e).kind);
    }
  }

  @override
  Future<bool> openUrl(String url) async {
    try {
      return await _ch.invokeMethod<bool>('openUrl', {'url': url}) ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Stream<void> get updates => _updates.stream;
}
