// Subscription policies (store build, 2026-12-13):
//  - price, currency and period come only from StoreKit: no price / currency / period literal in the subscription
//    code or strings, and nowhere in lib/ a hard-coded "0.99", "/month" or 月額 (existing yen formatting of amounts
//    is not concerned: only subscription files and subscribe* strings are checked for currency symbols);
//  - the chobo/store channel is named only in the store implementation (lib/app/subscription/channel_store.dart);
//  - the dev build has no paywall (NoPaywallStore; the gate itself is tested in
//    test/app/subscription/subscription_gate_test.dart, "dev build unchanged");
//  - no wording about building the app from its source anywhere in the app's strings.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/subscription/subscription_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/held_back.dart';

Iterable<File> dartFiles(String dir) =>
    Directory(dir).listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart') && !f.path.contains('app_localizations'));

String rel(File f) => f.path.replaceAll(r'\', '/');

Map<String, String> fragmentStrings() {
  final out = <String, String>{};
  for (final f in Directory('lib/l10n/fragments').listSync().whereType<File>().where((f) => f.path.endsWith('.arb'))) {
    final m = jsonDecode(f.readAsStringSync()) as Map<String, Object?>;
    for (final e in m.entries) {
      if (!e.key.startsWith('@') && e.value is String) out['${f.uri.pathSegments.last}:${e.key}'] = e.value as String;
    }
  }
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final subscriptionFiles = [
    ...dartFiles('lib/app/subscription'),
    ...dartFiles('lib/screens/subscribe'),
  ];

  test('the subscription files exist (the checks below see them)', () {
    expect(subscriptionFiles.map(rel), containsAll([
      contains('lib/app/subscription/channel_store.dart'),
      contains('lib/app/subscription/entitlement.dart'),
      contains('lib/screens/subscribe/subscribe_screen.dart'),
    ]));
  });

  group('no price, currency or period literal', () {
    // a currency sign or code next to a number, a decimal price, "per month" style periods
    final money = RegExp(r'[$¥￥€£]\s?\d|\d\s?(円|yen|JPY|USD)\b|\b\d+\.\d\d\b', caseSensitive: false);
    final period = RegExp(r'/\s?(mo|month|月|year|年|week|週)|per (month|year|week)|a month|monthly|月額|年額|毎月', caseSensitive: false);

    test('subscription code (lib/app/subscription, lib/screens/subscribe): no money or period literal', () {
      for (final f in subscriptionFiles) {
        final lines = f.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          // comments may describe the rule; the product id names the product, not a price; an import path is not a
          // literal ('../../app/model_files.dart' would read as "/mo")
          if (lines[i].trimLeft().startsWith('import ')) continue;
          final code = lines[i].split('//').first.replaceAll(kSubscriptionProductId, '');
          expect(money.hasMatch(code), isFalse, reason: '${rel(f)}:${i + 1}: ${lines[i]}');
          expect(period.hasMatch(code), isFalse, reason: '${rel(f)}:${i + 1}: ${lines[i]}');
        }
      }
    });

    test('subscribe* strings (en, ja): no currency, no digit, no period words outside the StoreKit-filled period keys', () {
      final strings = fragmentStrings().entries.where((e) => e.key.contains(':subscribe'));
      expect(strings, isNotEmpty);
      for (final e in strings) {
        final periodKey = RegExp(r':subscribePeriod(Day|Week|Month|Year)$').hasMatch(e.key);
        // the period keys only spell StoreKit's {count}: their one digit is the plural selector "=1"
        final v = periodKey ? e.value.replaceAll('=1{', '{') : e.value;
        expect(RegExp(r'[$¥￥€£円]|\d').hasMatch(v), isFalse, reason: e.key);
        expect(period.hasMatch(e.value), isFalse, reason: e.key);
        if (!periodKey) {
          expect(RegExp(r'\b(day|week|month|year)s?\b|日|週間|か月|ヶ月|年').hasMatch(e.value.replaceAll('{period}', '')), isFalse,
              reason: '${e.key}: the period comes from StoreKit (the {period} placeholder)');
        }
      }
    });

    test('nowhere in lib/ or the strings: "0.99", "/month", 月額', () {
      final forbidden = RegExp(r'0\.99|/\s?month|月額');
      for (final f in dartFiles('lib')) {
        final lines = f.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final code = lines[i].split('//').first; // doc comments may talk about months
          expect(forbidden.hasMatch(code), isFalse, reason: '${rel(f)}:${i + 1}');
        }
      }
      for (final e in fragmentStrings().entries) {
        expect(forbidden.hasMatch(e.value), isFalse, reason: e.key);
      }
    });
  });

  test('the chobo/store channel is named only in the store implementation', () {
    final users = [
      for (final f in dartFiles('lib'))
        if (f.readAsStringSync().contains("'chobo/store'") || f.readAsStringSync().contains('"chobo/store"')) rel(f)
    ];
    expect(users, [endsWith('lib/app/subscription/channel_store.dart')]);
    final swift = Directory('$iosSource/Runner').listSync().whereType<File>().where((f) => f.path.endsWith('.swift'));
    expect([for (final f in swift) if (f.readAsStringSync().contains('"chobo/store"')) f.uri.pathSegments.last], ['StoreChannel.swift']);
  });

  test('the dev build has no paywall', () {
    final s = subscriptionStoreFor(store: false);
    expect(s, isA<NoPaywallStore>());
    expect(s.paywall, isFalse);
    expect(subscriptionStoreFor(store: true, paywall: true).paywall, isTrue);
  });

  // The App Review release candidate has no paywall: CHOBO_PAYWALL stays off until the subscription journeys are
  // green. Off, the store build gets NoPaywallStore, which never touches chobo/store.
  test('CHOBO_PAYWALL is off by default: the store build has no paywall', () {
    expect(kPaywall, isFalse, reason: 'turn on only after the subscription journeys are green');
    expect(subscriptionStoreFor(store: true), isA<NoPaywallStore>());
    expect(subscriptionStoreFor(store: true).paywall, isFalse);
    expect(subscriptionStoreFor(store: true, paywall: true).runtimeType.toString(), 'ChannelSubscriptionStore');
    final src = File('lib/app/subscription/subscription_store.dart').readAsStringSync();
    expect(src, contains("bool.fromEnvironment('CHOBO_PAYWALL')"), reason: 'no defaultValue: true');
    expect(src, isNot(contains("bool.fromEnvironment('CHOBO_PAYWALL', defaultValue: true)")));
  });

  test('one product id, the same in Dart, Swift and the StoreKit configuration', () {
    expect(kSubscriptionProductId, 'ai.kmgn.chobomaru.monthly');
    expect(File('$iosSource/Runner/StoreChannel.swift').readAsStringSync(), contains('"$kSubscriptionProductId"'));
    final cfg = jsonDecode(File('$iosSource/Runner/Chobomaru.storekit').readAsStringSync()) as Map;
    final group = (cfg['subscriptionGroups'] as List).single as Map;
    expect(group['name'], 'Chobomaru');
    final sub = (group['subscriptions'] as List).single as Map;
    expect((sub['productID'], sub['recurringSubscriptionPeriod']), (kSubscriptionProductId, 'P1M'));
    final pbx = File('$iosSource/Runner.xcodeproj/project.pbxproj').readAsStringSync();
    expect(pbx, contains('StoreChannel.swift in Sources'));
    expect(pbx, contains('/* Chobomaru.storekit */'));
    expect(pbx, isNot(contains('Chobomaru.storekit in Resources')), reason: 'the scheme uses it; it is not shipped');
  });

  test('only verified transactions count (the Swift side)', () {
    final swift = File('$iosSource/Runner/StoreChannel.swift').readAsStringSync();
    expect(swift, contains('case .verified(let t)'));
    expect(swift, contains('"unverified"'));
    expect(swift, isNot(contains('URLSession')), reason: 'no network code of ours');
  });

  test('no free-source-route wording in the app strings (en, ja)', () {
    final route = RegExp(r'github|source code|build it yourself|build the app yourself|compile it yourself|ソースコード|自分でビルド|ビルドして',
        caseSensitive: false);
    for (final e in fragmentStrings().entries) {
      expect(route.hasMatch(e.value), isFalse, reason: e.key);
    }
    for (final lang in ['en', 'ja']) {
      final m = jsonDecode(File('lib/l10n/app_$lang.arb').readAsStringSync()) as Map<String, Object?>;
      for (final e in m.entries.where((e) => !e.key.startsWith('@') && e.value is String)) {
        expect(route.hasMatch(e.value! as String), isFalse, reason: '$lang ${e.key}');
      }
    }
  });
}
