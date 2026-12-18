// Chat in no-AI mode (the switch "AI model on this phone" is off, or the model is not on the phone yet):
// a plain note that chat needs the AI model, with a shortcut to the switch (Settings tab).
import 'package:material_ui/material_ui.dart';

import '../app/app_scope.dart';
import '../l10n/app_localizations.dart';

class NeedsModelNote extends StatelessWidget {
  const NeedsModelNote({super.key, required this.services});
  final AppServices services;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final t = Theme.of(context);
    return Padding(
      key: const ValueKey('chat_no_model'),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
      child: Row(children: [
        Icon(Icons.info_outline, color: t.colorScheme.primary),
        const SizedBox(width: 12),
        Expanded(child: Text(l.chatNeedsModel)),
        TextButton(
          key: const ValueKey('chat_model_settings'),
          onPressed: () => services.tabRequest.value = 4, // Settings, where the switch is
          child: Text(l.chatOpenModelSettings),
        ),
      ]),
    );
  }
}
