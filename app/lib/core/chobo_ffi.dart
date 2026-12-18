// Hand-written bindings for core/include/chobo.h (the subset the PoC uses). ffigen needs libclang,
// which is not available on the build machine; keep this file in step with the header.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io' show Platform;

import 'package:ffi/ffi.dart';

final class ChoboT extends Opaque {}

final class ChoboStoreT extends Opaque {}

typedef ChoboProgressCbC = Int32 Function(Int32 perMille, Pointer<Void> user);

/// chobo_token_cb: `len` UTF-8 bytes (not NUL-terminated, may end inside a character); nonzero cancels.
typedef ChoboTokenCbC = Int32 Function(Pointer<Uint8> piece, Int32 len, Pointer<Void> user);
typedef _ChatC = Int32 Function(
    Pointer<ChoboT>, Pointer<Utf8>, Pointer<NativeFunction<ChoboTokenCbC>>, Pointer<Void>, Pointer<Pointer<Utf8>>);
typedef ChatTurnD = int Function(
    Pointer<ChoboT>, Pointer<Utf8>, Pointer<NativeFunction<ChoboTokenCbC>>, Pointer<Void>, Pointer<Pointer<Utf8>>);

typedef _StrFnC = Pointer<Utf8> Function();
typedef _OpenC = Int32 Function(Pointer<Utf8>, Pointer<Pointer<ChoboT>>);
typedef _OpenD = int Function(Pointer<Utf8>, Pointer<Pointer<ChoboT>>);
typedef _HC = Void Function(Pointer<ChoboT>);
typedef _HD = void Function(Pointer<ChoboT>);
typedef _HIntC = Int32 Function(Pointer<ChoboT>);
typedef _HIntD = int Function(Pointer<ChoboT>);
typedef _LoadC = Int32 Function(Pointer<ChoboT>, Pointer<Utf8>, Pointer<NativeFunction<ChoboProgressCbC>>, Pointer<Void>);
typedef _LoadD = int Function(Pointer<ChoboT>, Pointer<Utf8>, Pointer<NativeFunction<ChoboProgressCbC>>, Pointer<Void>);
typedef _H2OutC = Int32 Function(Pointer<ChoboT>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Pointer<Utf8>>);
typedef _H2OutD = int Function(Pointer<ChoboT>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Pointer<Utf8>>);
typedef _HOutC = Int32 Function(Pointer<ChoboT>, Pointer<Pointer<Utf8>>);
typedef _HOutD = int Function(Pointer<ChoboT>, Pointer<Pointer<Utf8>>);
typedef _ModePrepC = Int32 Function(Pointer<ChoboT>, Pointer<Utf8>);
typedef _ModePrepD = int Function(Pointer<ChoboT>, Pointer<Utf8>);
typedef _ModeExpC = Int32 Function(Pointer<ChoboT>, Pointer<Utf8>, Pointer<Utf8>);
typedef _ModeExpD = int Function(Pointer<ChoboT>, Pointer<Utf8>, Pointer<Utf8>);
typedef _PressC = Int32 Function(Pointer<ChoboT>, Int32);
typedef _PressD = int Function(Pointer<ChoboT>, int);
typedef _LastErrC = Pointer<Utf8> Function(Pointer<ChoboT>);
typedef _FreeC = Void Function(Pointer<Utf8>);
typedef _FreeD = void Function(Pointer<Utf8>);
typedef _SOpenC = Int32 Function(Pointer<Utf8>, Pointer<Pointer<ChoboStoreT>>);
typedef _SOpenD = int Function(Pointer<Utf8>, Pointer<Pointer<ChoboStoreT>>);
typedef _SCloseC = Void Function(Pointer<ChoboStoreT>);
typedef _SCloseD = void Function(Pointer<ChoboStoreT>);
typedef _SCallC = Int32 Function(Pointer<ChoboStoreT>, Pointer<Utf8>, Pointer<Pointer<Utf8>>);
typedef _SCallD = int Function(Pointer<ChoboStoreT>, Pointer<Utf8>, Pointer<Pointer<Utf8>>);

/// chobo_container(op_json, password, password_len, out_json): the password travels as bytes, never in
/// the JSON (core docs/export-container.md).
typedef _ContainerC = Int32 Function(Pointer<Utf8>, Pointer<Uint8>, Size, Pointer<Pointer<Utf8>>);
typedef ContainerD = int Function(Pointer<Utf8>, Pointer<Uint8>, int, Pointer<Pointer<Utf8>>);

abstract final class ChoboStatus {
  static const ok = 0;

  /// CHOBO_ERR_LIMIT: input over a documented size or work limit (codes `limit`, `too_deep`, `context_full`).
  static const limit = 4;
  static const cancelled = 7;
}

class ChoboLib {
  ChoboLib._(DynamicLibrary l)
      : _dl = l,
        version =l.lookupFunction<_StrFnC, _StrFnC>('chobo_version'),
        specHash = l.lookupFunction<_StrFnC, _StrFnC>('chobo_spec_hash'),
        open = l.lookupFunction<_OpenC, _OpenD>('chobo_open'),
        close = l.lookupFunction<_HC, _HD>('chobo_close'),
        modelLoad = l.lookupFunction<_LoadC, _LoadD>('chobo_model_load'),
        modelUnload = l.lookupFunction<_HIntC, _HIntD>('chobo_model_unload'),
        extract = l.lookupFunction<_H2OutC, _H2OutD>('chobo_extract'),
        cancel = l.lookupFunction<_HC, _HD>('chobo_cancel'),
        metrics = l.lookupFunction<_HOutC, _HOutD>('chobo_metrics'),
        memoryPressure = l.lookupFunction<_PressC, _PressD>('chobo_memory_pressure'),
        modePrepare = l.lookupFunction<_ModePrepC, _ModePrepD>('chobo_mode_prepare'),
        modeStateExport = l.lookupFunction<_ModeExpC, _ModeExpD>('chobo_mode_state_export'),
        lastError = l.lookupFunction<_LastErrC, _LastErrC>('chobo_last_error'),
        free = l.lookupFunction<_FreeC, _FreeD>('chobo_free'),
        storeOpen = l.lookupFunction<_SOpenC, _SOpenD>('chobo_store_open'),
        storeClose = l.lookupFunction<_SCloseC, _SCloseD>('chobo_store_close'),
        storeOp = l.lookupFunction<_SCallC, _SCallD>('chobo_store_op'),
        ledgerApply = l.lookupFunction<_SCallC, _SCallD>('chobo_ledger_apply'),
        ledgerDecide = l.lookupFunction<_SCallC, _SCallD>('chobo_ledger_decide'),
        ledgerPeriod = l.lookupFunction<_SCallC, _SCallD>('chobo_ledger_period');

  static ChoboLib? _i;

  /// Android: libchobo.so from jniLibs. iOS (later): the core is linked statically into the app.
  static ChoboLib get instance =>
      _i ??= ChoboLib._(Platform.isIOS ? DynamicLibrary.process() : DynamicLibrary.open('libchobo.so'));

  final Pointer<Utf8> Function() version;
  final Pointer<Utf8> Function() specHash;
  final _OpenD open;
  final _HD close;
  final _LoadD modelLoad;
  final _HIntD modelUnload;
  final _H2OutD extract;
  final _HD cancel;
  final _HOutD metrics;
  final _PressD memoryPressure;
  final _ModePrepD modePrepare;
  final _ModeExpD modeStateExport;
  final Pointer<Utf8> Function(Pointer<ChoboT>) lastError;
  final _FreeD free;
  final _SOpenD storeOpen;
  final _SCloseD storeClose;
  final _SCallD storeOp;
  final _SCallD ledgerApply;
  final _SCallD ledgerDecide;
  final _SCallD ledgerPeriod;

  final DynamicLibrary _dl;

  /// chobo_chat_turn, looked up on first use (an older core without it still opens).
  late final ChatTurnD chatTurn = _dl.lookupFunction<_ChatC, ChatTurnD>('chobo_chat_turn');

  /// The core has chobo_container (the password-protected export file).
  bool get hasContainer => _dl.providesSymbol('chobo_container');

  /// chobo_container, looked up on first use (a core without it still opens; see [hasContainer]).
  late final ContainerD container = _dl.lookupFunction<_ContainerC, ContainerD>('chobo_container');

  /// Takes ownership of a returned string: copies it to Dart and frees it.
  String take(Pointer<Utf8> p) {
    if (p == nullptr) return '';
    final s = p.toDartString();
    free(p);
    return s;
  }
}

/// Error from the core: status code plus the last-error JSON.
class ChoboError implements Exception {
  ChoboError(this.status, this.detail);
  final int status;
  final String detail;
  bool get cancelled => status == ChoboStatus.cancelled;

  /// The last-error JSON's `code` (`no_model`, `invalid_input`, …), or null when [detail] is not that JSON.
  String? get code {
    try {
      final j = jsonDecode(detail);
      return j is Map && j['code'] is String ? j['code'] as String : null;
    } catch (_) {
      return null;
    }
  }

  @override
  String toString() => 'chobo error $status: $detail';
}
