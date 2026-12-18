// The Chat tab's gate (owner 2026-12-13: "keep the chat, put experimental on it"). Chat needs the AI model: with the
// model absent, or on a memory-gated phone, the tab shows the explainer (lib/screens/packs/ai_model_explainer.dart:
// the same download card as Scan) under the Experimental header; as soon as the model is there (AppServices
// aiAvailable / modelPresent, the one state Scan reads too) it switches to the chat itself, without a restart. With
// the model present but switched off, the chat shows its existing note (NeedsModelNote). The subscription lock is
// the shell's (LockedShell stands in for every tab).
import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../app/model_delivery.dart' show ModelDeliveryKind, PackHost, kModelDeliveryKind;
import '../../app/packs/pack_delivery.dart';
import '../../l10n/app_localizations.dart';
import '../packs/ai_model_explainer.dart';

class ChatGate extends StatelessWidget {
  const ChatGate({super.key, required this.chat, this.deliveryKind = kModelDeliveryKind});

  /// The chat itself (built only when the model is there).
  final WidgetBuilder chat;
  final ModelDeliveryKind deliveryKind;

  /// The explainer instead of the chat: the model is not on this phone, or the phone cannot run it.
  static bool explains(AppServices s) => !s.aiAvailable && (!s.modelPresent || s.modelBlock == 'device');

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context); // rebuilds on every change of the services (the download included)
    final packs = deliveryKind == ModelDeliveryKind.packs && s is PackHost && (s as PackHost).packDelivery is PackDelivery
        ? (s as PackHost).packDelivery as PackDelivery
        : null;
    if (!explains(s) && packs?.aiState != AiModelState.gated) return chat(context);
    final l = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(l.chatTitleExperimental, key: const ValueKey('chat_title'))),
      body: SafeArea(child: AiModelExplainer(services: s, delivery: packs)),
    );
  }
}
