// What the AI model is for, where an AI feature has no model yet (owner 2026-12-13: the Chat tab stays; without the
// model it explains the model and offers the download). The mascot (its still under Reduce Motion), the Experimental
// mark, two or three plain sentences, and below them the SAME card as Scan ([AiModelCard], one PackDelivery: one
// state source), or on a memory-gated phone the existing "this iPhone cannot run it" sentence with no button and
// no request to the system. Builds without packs (documents) point to Settings, where the model is added.
import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../app/model_files.dart' show ModelFileServices, kPacksSize;
import '../../app/packs/pack_delivery.dart';
import '../../l10n/app_localizations.dart';
import '../../ui/brand_progress.dart';
import '../../ui/needs_model_note.dart';
import 'ai_model_card.dart';

class AiModelExplainer extends StatelessWidget {
  const AiModelExplainer({super.key, required this.services, this.delivery});
  final AppServices services;

  /// The pack delivery of a packs build (null otherwise): its card is the one Scan shows.
  final PackDelivery? delivery;

  /// The phone is below the memory floor: no download is offered and nothing is asked of the system.
  /// Below the floor means a KNOWN reading (AppServices.belowMemoryFloor); an unknown one is never said to be too small.
  static bool gated(AppServices s, PackDelivery? d) => s.belowMemoryFloor || d?.aiState == AiModelState.gated;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final d = delivery;
    final small = gated(services, d);
    return ListView(
      key: const ValueKey('ai_explainer'),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: [
        // an empty screen: the mascot (its still under Reduce Motion)
        const Center(child: BrandProgress.long(key: ValueKey('ai_explainer_mascot'), size: 96)),
        const SizedBox(height: 12),
        Center(
          child: DecoratedBox(
            decoration: BoxDecoration(color: theme.colorScheme.tertiaryContainer, borderRadius: BorderRadius.circular(8)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: Text(l.chatExperimental,
                  key: const ValueKey('ai_explainer_experimental'), style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onTertiaryContainer)),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(l.chatExplainPurpose, key: const ValueKey('ai_explainer_purpose'), style: theme.textTheme.bodyLarge),
        const SizedBox(height: 8),
        if (small)
          Text(l.modelDeviceTooSmall, key: const ValueKey('ai_explainer_gated'), style: theme.textTheme.bodyLarge)
        else
          Text(l.chatExplainSize(kPacksSize), key: const ValueKey('ai_explainer_size'), style: theme.textTheme.bodyLarge),
        const SizedBox(height: 8),
        Text(l.chatExperimentalNote, key: const ValueKey('ai_explainer_note'), style: theme.textTheme.bodyMedium),
        const SizedBox(height: 16),
        if (!small)
          if (d != null)
            AiModelCard(delivery: d, onDelete: services is ModelFileServices ? (services as ModelFileServices).deleteModelFiles : null)
          else
            NeedsModelNote(services: services),
      ],
    );
  }
}
