import 'package:flutter/material.dart';
import 'package:smile_design_system/smile_design_system.dart';

import '../services/feedback_service.dart';
import '../services/media_service.dart';

/// "Foto melden" (2026-12-07, Google Play: users must be able to report
/// content): a reason and an optional text about someone else's photo or
/// video. It goes in confidence to the Verwaltung on smileapp.app (Edge
/// Function `feedback`, kind content, migrations/0117); the sender never
/// learns who reported it. Without a network it goes out later by itself.
class ReportMediaSheet extends StatefulWidget {
  const ReportMediaSheet._(this.item);

  final MediaItem item;

  static Future<void> show(BuildContext context, MediaItem item) async {
    final messenger = ScaffoldMessenger.of(context);
    final t = SmileTexts.of(context);
    final sent = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => ReportMediaSheet._(item),
    );
    if (sent == true) messenger.showSnackBar(SnackBar(content: Text(t.reportThanks)));
  }

  @override
  State<ReportMediaSheet> createState() => _ReportMediaSheetState();
}

enum _Reason { offensive, privacy, spam, other }

class _ReportMediaSheetState extends State<ReportMediaSheet> {
  _Reason? _reason;
  final _text = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final reason = _reason;
    if (reason == null || _sending) return;
    setState(() => _sending = true);
    // Into the outbox first: whether it arrives now or later, it is on its way.
    await FeedbackService.instance.send(
      kind: FeedbackKind.content,
      message: _text.text.trim(),
      mediaId: widget.item.id,
      reason: reason.name,
      screen: 'Fotoansicht',
    );
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final t = SmileTexts.of(context);
    final video = widget.item.mediaType == 'video';
    final labels = {
      _Reason.offensive: t.reportReasonOffensive,
      _Reason.privacy: t.reportReasonPrivacy,
      _Reason.spam: t.reportReasonSpam,
      _Reason.other: t.reportReasonOther,
    };
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(SmileSpacing.l, 0, SmileSpacing.l, SmileSpacing.l),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(video ? t.reportVideo : t.reportPhoto, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: SmileSpacing.s),
              Text(
                t.reportHint(widget.item.senderDisplayName ?? t.someone),
                style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13.5),
              ),
              const SizedBox(height: SmileSpacing.s),
              RadioGroup<_Reason>(
                groupValue: _reason,
                onChanged: (r) => setState(() => _reason = r),
                child: Column(
                  children: [
                    for (final r in _Reason.values)
                      RadioListTile<_Reason>(
                        value: r,
                        title: Text(labels[r]!),
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                      ),
                  ],
                ),
              ),
              const SizedBox(height: SmileSpacing.s),
              TextField(
                controller: _text,
                maxLines: 3,
                minLines: 1,
                maxLength: 1000,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(hintText: t.reportMessageHint, counterText: ''),
              ),
              const SizedBox(height: SmileSpacing.m),
              ElevatedButton(
                onPressed: _reason == null || _sending ? null : _send,
                child: _sending
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(t.reportSend),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
