// Settings "Receipt photos" (owner ruling 2026-12-12): the switch "Keep receipt photos" (default on; off
// only stops keeping NEW photos, its subtitle says so), the space the kept photos use, and "Delete all
// photos, keep the book": its own action behind a confirm sheet with the count and the size (a large,
// hard-to-recover deletion is never a side effect of the switch). Scans, read text and book stay.
import 'package:material_ui/material_ui.dart';

import '../../app/receipt_photos.dart';
import '../../l10n/app_localizations.dart';

class PhotosSection extends StatefulWidget {
  const PhotosSection({super.key, required this.p, this.enabled = true});
  final PhotoServices p;
  final bool enabled;
  @override
  State<PhotosSection> createState() => _PhotosSectionState();
}

class _PhotosSectionState extends State<PhotosSection> {
  PhotoUsage? usage;
  bool working = false;

  @override
  void initState() {
    super.initState();
    _measure();
  }

  /// Settings stays alive in the shell's IndexedStack, so initState alone would keep the count from app start:
  /// measure again on every rebuild while enabled (a scan queue or a Settings action just ended, or the app
  /// changed: a saved receipt's book photo is copied in the background and notifies when done).
  @override
  void didUpdateWidget(PhotosSection old) {
    super.didUpdateWidget(old);
    if (widget.enabled) _measure();
  }

  bool _measuring = false, _again = false;

  /// One measurement at a time; a request meanwhile runs once more afterwards.
  Future<void> _measure() async {
    if (_measuring) {
      _again = true;
      return;
    }
    _measuring = true;
    try {
      do {
        _again = false;
        final u = await widget.p.photoUsage();
        if (mounted && (u.count != usage?.count || u.bytes != usage?.bytes)) setState(() => usage = u);
      } while (_again && mounted);
    } finally {
      _measuring = false;
    }
  }

  Future<void> _deleteAll() async {
    final l = AppLocalizations.of(context)!;
    final u = await widget.p.photoUsage();
    if (!mounted) return;
    if (u.count == 0) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.settingsDeletePhotosNone)));
      return;
    }
    final theme = Theme.of(context);
    final ok = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Padding(
          key: const ValueKey('photos_delete_sheet'),
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(l.settingsDeletePhotosTitle(u.count), key: const ValueKey('photos_delete_title'), style: theme.textTheme.titleLarge),
            const SizedBox(height: 12),
            Text(l.settingsDeletePhotosBody(photoSizeText(u.bytes)), key: const ValueKey('photos_delete_body')),
            const SizedBox(height: 16),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              TextButton(key: const ValueKey('photos_delete_cancel'), onPressed: () => Navigator.of(c).pop(false), child: Text(l.shellCancel)),
              const SizedBox(width: 8),
              FilledButton(
                key: const ValueKey('photos_delete_confirm'),
                style: FilledButton.styleFrom(backgroundColor: theme.colorScheme.error, foregroundColor: theme.colorScheme.onError),
                onPressed: () => Navigator.of(c).pop(true),
                child: Text(l.settingsDeletePhotosConfirm),
              ),
            ]),
          ]),
        ),
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => working = true);
    try {
      final out = await widget.p.removeAllPhotos();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.settingsDeletePhotosDone(out.count))));
    } finally {
      if (mounted) setState(() => working = false);
      await _measure();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final keep = widget.p.keepPhotos;
    final u = usage;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SwitchListTile(
        key: const ValueKey('keep_photos'),
        title: Text(l.settingsKeepPhotos),
        subtitle: Text(keep ? l.settingsKeepPhotosOn : l.settingsKeepPhotosOff, key: const ValueKey('keep_photos_subtitle')),
        value: keep,
        onChanged: (v) async {
          await widget.p.setKeepPhotos(v); // new scans only: nothing is deleted here
          if (mounted) setState(() {});
        },
      ),
      ListTile(
        key: const ValueKey('photos_used'),
        leading: const Icon(Icons.photo_library_outlined),
        title: Text(u == null ? '…' : l.settingsPhotosUsed(u.count, photoSizeText(u.bytes))),
      ),
      ListTile(
        key: const ValueKey('photos_delete'),
        leading: Icon(Icons.hide_image_outlined, color: widget.enabled ? theme.colorScheme.error : null),
        title: Text(l.settingsDeletePhotos, style: widget.enabled ? TextStyle(color: theme.colorScheme.error) : null),
        enabled: widget.enabled && !working && (u?.count ?? 0) > 0,
        onTap: _deleteAll,
      ),
      if (working) const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: LinearProgressIndicator()),
    ]);
  }
}
