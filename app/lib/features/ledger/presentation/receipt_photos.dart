import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/backend/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/friendly_error.dart';
import '../domain/ledger_forms.dart';
import '../../../core/motion/motion.dart';
import '../../../core/feedback/feedback.dart';

/// Takes a photo or picks a screenshot / PDF-free image. Swapped for a fake in tests.
abstract interface class ReceiptPicker {
  Future<ReceiptFile?> camera();
  Future<ReceiptFile?> gallery();
}

class ImagePickerReceiptPicker implements ReceiptPicker {
  final _p = ImagePicker();
  Future<ReceiptFile?> _pick(ImageSource s) async {
    // 2000 px / quality 75 keeps a bank screenshot readable at ~200–500 KB
    final x = await _p.pickImage(source: s, maxWidth: 2000, maxHeight: 2000, imageQuality: 75);
    return x == null ? null : ReceiptFile(bytes: await x.readAsBytes(), name: x.name);
  }

  @override
  Future<ReceiptFile?> camera() => _pick(ImageSource.camera);
  @override
  Future<ReceiptFile?> gallery() => _pick(ImageSource.gallery);
}

final receiptPickerProvider = Provider<ReceiptPicker>((_) => ImagePickerReceiptPicker());

final receiptsProvider = FutureProvider.autoDispose.family<List<ReceiptRef>, (String, String)>(
  (ref, k) => ref.watch(ledgerFormsRepositoryProvider).receipts(k.$1, k.$2),
);

/// Fix 07 — "Add a photo of the receipt / bank screenshot" for ONE saved entry.
/// Camera or gallery; several photos allowed; tap a thumbnail to see it full size.
class ReceiptPhotos extends ConsumerStatefulWidget {
  const ReceiptPhotos({super.key, required this.ownerType, required this.ownerId, this.compact = false});
  final String ownerType, ownerId;
  final bool compact;

  @override
  ConsumerState<ReceiptPhotos> createState() => _ReceiptPhotosState();
}

class _ReceiptPhotosState extends ConsumerState<ReceiptPhotos> {
  bool _busy = false;

  Future<void> _add(Future<ReceiptFile?> Function() pick) async {
    final messenger = ScaffoldMessenger.of(context);
    final file = await pick();
    if (file == null) return;
    setState(() => _busy = true);
    try {
      await ref.read(ledgerFormsRepositoryProvider).uploadReceipt(widget.ownerType, widget.ownerId, file);
      ref.invalidate(receiptsProvider((widget.ownerType, widget.ownerId)));
      messenger.showSuccess('Photo added');
    } catch (e) {
      messenger.showError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(ReceiptRef r) async {
    if (r.isPdf) return;
    final bytes = await ref.read(ledgerFormsRepositoryProvider).receiptBytes(r.id);
    if (!mounted) return;
    await showDialog<void>(context: context, builder: (c) => Dialog(child: InteractiveViewer(child: Image.memory(bytes))));
  }

  @override
  Widget build(BuildContext context) {
    final picker = ref.watch(receiptPickerProvider);
    final list = ref.watch(receiptsProvider((widget.ownerType, widget.ownerId)));
    final brand = context.brand;
    final scheme = Theme.of(context).colorScheme;
    final count = list.valueOrNull?.length ?? 0;
    final buttons = Wrap(spacing: 8, runSpacing: 8, children: [
      OutlinedButton.icon(key: Key('camera-${widget.ownerId}'), onPressed: _busy ? null : () => _add(picker.camera), icon: const Icon(Icons.photo_camera_outlined), label: const Text('Take photo')),
      OutlinedButton.icon(key: Key('gallery-${widget.ownerId}'), onPressed: _busy ? null : () => _add(picker.gallery), icon: const Icon(Icons.image_outlined), label: const Text('Screenshot')),
      if (_busy) const Padding(padding: EdgeInsets.all(10), child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))),
    ]);
    if (widget.compact) {
      return Row(children: [
        Icon(Icons.attach_file, size: 18, color: count > 0 ? brand.income : scheme.outline),
        Text(count == 0 ? 'No photo' : '$count photo${count == 1 ? '' : 's'}', style: Theme.of(context).textTheme.bodySmall),
        const Spacer(),
        IconButton(tooltip: 'Take photo', onPressed: _busy ? null : () => _add(picker.camera), icon: const Icon(Icons.photo_camera_outlined)),
        IconButton(tooltip: 'Screenshot', onPressed: _busy ? null : () => _add(picker.gallery), icon: const Icon(Icons.image_outlined)),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Receipt / bank screenshot (optional)', style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 8),
      buttons,
      const SizedBox(height: 8),
      list.when(
        loading: () => const SizedBox.shrink(),
        error: (e, _) => FriendlyError(e, compact: true, onRetry: () => ref.invalidate(receiptsProvider((widget.ownerType, widget.ownerId)))),
        data: (rs) => rs.isEmpty
            ? Text('No photo yet', style: Theme.of(context).textTheme.bodySmall)
            : Wrap(spacing: 8, runSpacing: 8, children: [
                for (var i = 0; i < rs.length; i++)
                  ActionChip(
                    key: Key('receipt-${rs[i].id}'),
                    avatar: Icon(rs[i].isPdf ? Icons.picture_as_pdf_outlined : Icons.image, color: brand.income, size: 18),
                    label: Text('Photo ${i + 1}'),
                    onPressed: () => _open(rs[i]),
                  ),
              ]),
      ),
    ]);
  }
}

/// After saving: what was saved, then the place for the photo(s). "Done" closes the form.
class SavedEntriesView extends StatelessWidget {
  const SavedEntriesView({super.key, required this.entries, required this.onDone, this.onAnother});
  final List<SavedEntry> entries;
  final VoidCallback onDone;
  final VoidCallback? onAnother;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final brand = context.brand;
    final total = entries.fold(entries.first.amount - entries.first.amount, (s, e) => s + e.amount);
    return Column(children: [
      Expanded(
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 24), children: [
          Row(children: [
            PopIn(child: Icon(Icons.check_circle, color: brand.income, size: 32)), // Fix 17: the check mark pops in
            const SizedBox(width: 12),
            Expanded(child: Text(entries.length == 1 ? 'Saved' : 'Saved ${entries.length} lines · ${total.format()}', key: const Key('saved-title'), style: t.titleLarge)),
          ]),
          const SizedBox(height: 4),
          Text(entries.length == 1 ? 'Add a photo of the receipt or the bank screenshot now, or later from the ledger.' : 'Add a photo to any line now, or later from the ledger.', style: t.bodyMedium),
          const SizedBox(height: 12),
          for (final e in entries)
            Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    Expanded(child: Text(e.title, style: t.titleMedium)),
                    Text(e.amount.format(), style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(width: 8),
                  ]),
                  if (e.detail != null && e.detail!.isNotEmpty) Text(e.detail!, style: t.bodySmall),
                  const SizedBox(height: 8),
                  if (e.ownerId.isNotEmpty) ReceiptPhotos(ownerType: e.ownerType, ownerId: e.ownerId, compact: entries.length > 1),
                ]),
              ),
            ),
        ]),
      ),
      SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(children: [
            if (onAnother != null) ...[Expanded(child: OutlinedButton(onPressed: onAnother, style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)), child: const Text('Add another'))), const SizedBox(width: 12)],
            Expanded(child: FilledButton(key: const Key('done'), onPressed: onDone, style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)), child: const Text('Done'))),
          ]),
        ),
      ),
    ]);
  }
}
