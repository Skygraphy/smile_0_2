import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:smile_design_system/smile_design_system.dart';

import '../main.dart';
import '../services/invite_links.dart';
import '../services/invite_service.dart';
import '../services/offline.dart';
import '../services/test_media.dart' show smileTestMode;
import '../widgets/friendly_error.dart';
import 'channel_feed_screen.dart';
import 'person_screen.dart';
import 'redeem_voucher_screen.dart';

/// The invited side (decided 2026-10-11): scan the QR code someone shows
/// you -- in at once -- or type the code from a message -- then the
/// album's admins decide.
class ScanCodeScreen extends StatefulWidget {
  const ScanCodeScreen({super.key, this.initial});

  /// An invite from a link (or the store): redeemed right away.
  final InviteLink? initial;

  @override
  State<ScanCodeScreen> createState() => _ScanCodeScreenState();
}

class _ScanCodeScreenState extends State<ScanCodeScreen> {
  final _service = InviteService();
  // A code from a link is redeemed right away: no camera unless that fails
  // (it was started and disposed at once, 2026-10-17).
  // The test app never opens the camera: no real picture may end up in a
  // test or the tutorial (2026-10-22).
  late final _scanner =
      MobileScannerController(formats: const [BarcodeFormat.qrCode], autoStart: !smileTestMode && widget.initial == null);
  late bool _busy = widget.initial != null;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    if (initial != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (initial.handle != null) {
          _openPerson(initial.handle!);
        } else {
          unawaited(_redeem(initial.code, viaQr: initial.inPerson));
        }
      });
    }
  }

  @override
  void dispose() {
    unawaited(_scanner.dispose());
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_busy) return;
    for (final barcode in capture.barcodes) {
      // The link (2026-10-17) or an older "smile:invite:" code -- scanned,
      // so in person either way.
      final link = barcode.rawValue == null ? null : InviteLinks.parse(barcode.rawValue!);
      if (link != null) {
        if (link.voucher != null) {
          // A voucher card's QR code (2026-11-11): to redeeming it.
          _busy = true;
          unawaited(_scanner.stop());
          Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => RedeemVoucherScreen(code: link.voucher)));
          return;
        }
        if (link.handle != null) {
          _busy = true;
          _openPerson(link.handle!);
        } else {
          unawaited(_redeem(link.code, viaQr: true));
        }
        return;
      }
    }
  }

  /// A Smile name's card (2026-10-17): their page instead of this one.
  void _openPerson(String handle) {
    unawaited(_scanner.stop());
    Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => PersonScreen(handle: handle)));
  }

  Future<void> _typeCode() async {
    final t = SmileTexts.of(context);
    final controller = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t.typeCode),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(hintText: t.codeFieldHint),
          onSubmitted: (value) => Navigator.of(context).pop(value),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(t.actionCancel)),
          TextButton(onPressed: () => Navigator.of(context).pop(controller.text), child: Text(t.ok)),
        ],
      ),
    );
    if (code == null || code.trim().isEmpty || !mounted) return;
    await _redeem(code.trim(), viaQr: false);
  }

  Future<void> _redeem(String code, {required bool viaQr, String? spaceId}) async {
    final t = SmileTexts.of(context);
    setState(() => _busy = true);
    unawaited(_scanner.stop());
    try {
      final result = await _service.redeem(code, viaQr: viaQr, spaceId: spaceId);
      if (!mounted) return;
      if (result.status == 'needs_space') {
        final picked = await showDialog<String>(
          context: context,
          builder: (context) => SimpleDialog(
            title: Text(t.redeemPickSpace),
            children: [
              for (final space in result.spaces)
                SimpleDialogOption(onPressed: () => Navigator.of(context).pop(space.id), child: Text(space.name)),
            ],
          ),
        );
        if (picked == null || !mounted) {
          _resume();
          return;
        }
        await _redeem(code, viaQr: viaQr, spaceId: picked);
        return;
      }
      await _finish(result);
    } catch (e) {
      if (!mounted) return;
      if (Offline.isConnectionError(e)) {
        await showNoConnection(context);
      } else {
        final message = switch (e) {
          InviteException(code: 'invalid_code') => t.codeInvalid,
          InviteException(code: 'expired_code') => t.codeExpired,
          InviteException(code: 'used_code') => t.codeUsed,
          InviteException(code: 'revoked_code') => t.codeRevoked,
          InviteException(code: 'qr_only') => t.codeQrOnly,
          InviteException(code: 'no_space') => t.codeNoSpace,
          _ => t.actionFailed(errorReason(context, e)),
        };
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            content: Text(message),
            actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(t.ok))],
          ),
        );
      }
      _resume();
    }
  }

  void _resume() {
    if (!mounted) return;
    // Opened from a link: nothing to scan, back to where the person was.
    if (_fromLink) {
      Navigator.of(context).pop();
      return;
    }
    setState(() => _busy = false);
    if (!smileTestMode) unawaited(_scanner.start());
  }

  Future<void> _finish(RedeemResult result) async {
    final t = SmileTexts.of(context);
    final messenger = scaffoldMessengerKey.currentState;
    final navigator = Navigator.of(context);
    final names = [result.channelName, result.spaceName];
    void say(String text) => messenger?.showSnackBar(SnackBar(content: SmileNamedText(text, names: names)));

    if (result.status == 'requested') {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(t.redeemRequestedTitle),
          content: SmileNamedText(t.redeemRequested(result.channelName ?? result.spaceName ?? ''), names: names),
          actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(t.ok))],
        ),
      );
      navigator.pop();
      return;
    }
    switch (result.kind) {
      case 'album_member':
        say(result.status == 'joined' ? t.redeemJoinedAlbum(result.channelName ?? '') : t.redeemAlready);
        // Straight into the album, like after joining a WhatsApp group.
        await navigator.pushReplacement(
          MaterialPageRoute(
            builder: (_) => ChannelFeedScreen(channelId: result.channelId!, channelName: result.channelName ?? ''),
          ),
        );
      case 'album_share':
        say(result.status == 'joined'
            ? t.redeemJoinedShare(result.channelName ?? '', result.spaceName ?? '')
            : t.redeemAlready);
        navigator.pop();
      case 'frame_admin':
        say(result.status == 'joined' ? t.redeemJoinedFrameAdmin(result.frameName ?? '') : t.redeemAlready);
        navigator.pop();
      // "Darf Alben anlegen" (migrations/0110).
      case 'album_creator':
        say(result.status == 'joined' ? t.acceptedAlbumCreator(result.spaceName ?? '') : t.redeemAlready);
        navigator.pop();
      default:
        say(result.status == 'joined' ? t.redeemJoinedCoAdmin(result.spaceName ?? '') : t.redeemAlready);
        navigator.pop();
    }
  }

  bool get _fromLink => widget.initial != null && widget.initial!.handle == null;

  @override
  Widget build(BuildContext context) {
    final t = SmileTexts.of(context);
    // From a link: only a quiet spinner over the album list, then the
    // answer (2026-12-12).
    if (_fromLink) {
      return const Material(type: MaterialType.transparency, child: Center(child: CircularProgressIndicator()));
    }
    return Scaffold(
      appBar: AppBar(title: SmileFitText(t.scanCode)),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (smileTestMode)
                  const ColoredBox(color: Colors.black)
                else
                MobileScanner(
                  controller: _scanner,
                  onDetect: _onDetect,
                  errorBuilder: (context, error) => Center(
                    child: Padding(
                      padding: const EdgeInsets.all(SmileSpacing.l),
                      child: Text(t.cameraUnavailable, textAlign: TextAlign.center),
                    ),
                  ),
                ),
                // The frame to hold the code in.
                IgnorePointer(
                  child: Center(
                    child: Container(
                      width: 240,
                      height: 240,
                      decoration: BoxDecoration(
                        border: Border.all(color: Theme.of(context).colorScheme.primary, width: 3),
                        borderRadius: BorderRadius.circular(SmileRadius.l),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: SmileSpacing.l,
                  child: Text(
                    t.scanHint,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, shadows: [Shadow(blurRadius: 6)]),
                  ),
                ),
                if (_busy) const Center(child: CircularProgressIndicator()),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(SmileSpacing.s),
              child: TextButton.icon(
                onPressed: _busy ? null : _typeCode,
                icon: const Icon(SmileIcons.inviteCode),
                label: Text(t.typeCode),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
