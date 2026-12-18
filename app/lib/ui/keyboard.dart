// The way out of every text field (owner rule: no hidden gesture is ever the only path to an action).
// The on-screen keyboard covers the tab bar (the iOS / Messages layout: the bar stays under the
// keyboard), iOS has no system key that hides it, and the number pad has no return key. So, for every
// field of the app (installed once in ChoboMaterialApp.builder, above the Navigator, so pushed pages
// get it too):
//  - a visible bar with a keyboard-down "Done" button sits on top of the keyboard while a text field has
//    focus and the keyboard is up (text and number pads alike); tapping it unfocuses the field;
//  - extras: a tap outside the focused field unfocuses it (Flutter's default does that only for a
//    mouse), and lists may use ScrollViewKeyboardDismissBehavior.onDrag.
import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';

const keyboardBarHeight = 44.0;

class KeyboardDismiss extends StatefulWidget {
  const KeyboardDismiss({super.key, required this.child});
  final Widget child;

  @override
  State<KeyboardDismiss> createState() => _KeyboardDismissState();
}

class _KeyboardDismissState extends State<KeyboardDismiss> {
  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_onFocus);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFocus);
    super.dispose();
  }

  void _onFocus() {
    if (mounted) setState(() {});
  }

  /// A field (not a scope) has focus: with a keyboard inset, that is a text field being edited.
  static bool get _editing {
    final f = FocusManager.instance.primaryFocus;
    return f != null && f is! FocusScopeNode;
  }

  static void _hide() => FocusManager.instance.primaryFocus?.unfocus();

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final kb = mq.viewInsets.bottom;
    final show = _editing && kb > 0;
    final l = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;
    return Actions(
      actions: {
        EditableTextTapOutsideIntent: CallbackAction<EditableTextTapOutsideIntent>(onInvoke: (i) {
          // never in the middle of an IME composition (the field's own checks handle that; Done still works)
          final st = i.focusNode.context?.findAncestorStateOfType<EditableTextState>();
          if (st != null && st.textEditingValue.composing.isValid) return null;
          i.focusNode.unfocus();
          return null;
        }),
      },
      // the same tree shape whether or not the bar shows (the app below keeps its state and focus)
      child: Stack(
        fit: StackFit.expand,
        children: [
          MediaQuery(
            data: show ? mq.copyWith(viewInsets: mq.viewInsets.copyWith(bottom: kb + keyboardBarHeight)) : mq,
            child: widget.child,
          ),
          if (show)
            // The bar's background runs from the bar down to the screen bottom, behind the keyboard: the iOS
            // keyboard has rounded top corners, so a bar ending at the keyboard's top left a gap at its corners
            // (owner, v8b). The visible bar itself still sits right on top of the keyboard.
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: kb + keyboardBarHeight,
              child: Material(
                key: const ValueKey('keyboard_bar_bg'),
                color: cs.surfaceContainerHigh,
                elevation: 2,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: SizedBox(
                    key: const ValueKey('keyboard_bar'),
                    height: keyboardBarHeight,
                    child: Row(
                      children: [
                        const Spacer(),
                        Semantics(
                          label: l?.keyboardHide,
                          child: TextButton.icon(
                            key: const ValueKey('keyboard_done'),
                            onPressed: _hide,
                            icon: const Icon(Icons.keyboard_hide_outlined),
                            label: Text(l?.keyboardDone ?? 'Done'),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
