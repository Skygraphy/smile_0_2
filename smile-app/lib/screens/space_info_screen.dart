import 'dart:async';

import 'package:flutter/material.dart';
import 'package:smile_design_system/smile_design_system.dart';
import '../services/tips.dart';
import '../services/screen_report.dart';
import '../services/tip_cards.dart';
import '../services/offline_http_client.dart';
import '../widgets/friendly_error.dart';
import 'package:intl/intl.dart';
import '../services/plan_service.dart';
import 'plan_screen.dart';
import '../services/play_billing.dart';
import 'redeem_voucher_screen.dart';

import '../main.dart';
import '../services/channel_service.dart';
import '../services/channel_picker_service.dart';
import '../services/frame_service.dart';
import '../services/membership_service.dart';
import '../services/space_service.dart';
import '../services/sync_bus.dart';
import '../widgets/email_dialog.dart';
import '../widgets/frame_status.dart';
import '../widgets/invite_sheet.dart';
import '../services/invite_service.dart';
import 'contacts_invite_screen.dart';
import 'invite_code_screen.dart';
import '../widgets/album_covers.dart';
import '../widgets/local_display.dart';
import '../services/local_changes.dart';
import '../services/avatar_upload.dart';
import '../services/object_picture_service.dart';
import '../widgets/picture_sheet.dart';
import 'channel_feed_screen.dart';
import 'create_frame_screen.dart';
import 'frame_remote_screen.dart';
import 'trash_screen.dart';

/// A Space's info page, same pattern as the album's (decision 5,
/// 2026-10-05): icon + name (tap to rename), quick actions, then Alben,
/// albums shared into this Space, Frames, Admins, and Papierkorb /
/// Admin übergeben / Space löschen last. Replaces the old per-Space
/// overflow menu and its separate screens (channel list, frame list,
/// shares, "Verwaltung teilen").
///
/// Roles: the Admin is `spaces.owner_id` ("founder" in code), Co-Admins
/// are `space_co_owners`. Both manage everything; only the Admin invites
/// Co-Admins, hands the Admin role over and deletes the Space -- RLS and
/// the Edge Functions enforce the same, the UI only hides what can't work.
class SpaceInfoScreen extends StatefulWidget implements FeedbackScreenLabel {
  SpaceInfoScreen({
    super.key,
    required this.spaceId,
    required this.spaceName,
    SpaceService? spaceService,
    ChannelService? channelService,
    FrameService? frameService,
    MembershipService? membershipService,
  })  : spaceService = spaceService ?? SpaceService(),
        channelService = channelService ?? ChannelService(),
        frameService = frameService ?? FrameService(),
        membershipService = membershipService ?? MembershipService();

  final String spaceId;
  final String spaceName;

  /// "Screenshot melden": where it happened (Verwaltung only).
  @override
  String get feedbackLabel => 'Space-Info „$spaceName“';

  final SpaceService spaceService;
  final ChannelService channelService;
  final FrameService frameService;
  final MembershipService membershipService;

  @override
  State<SpaceInfoScreen> createState() => _SpaceInfoScreenState();
}

class _SpaceInfoScreenState extends State<SpaceInfoScreen> with SyncReload {
  late String _name = widget.spaceName;
  String? _avatarPath;
  List<Map<String, dynamic>>? _albums;
  List<SharedChannelSummary> _sharedIn = const [];

  /// Which Space each shared-in album comes from (0099), by channel id.
  Map<String, String> _homes = const {};
  List<SmileFrame> _frames = const [];
  SpaceCoOwnership? _admins;
  /// Who may create albums here, or is invited to (migrations/0110).
  List<AlbumCreatorEntry> _albumCreators = const [];
  Map<String, ChannelWithActivity> _covers = const {};
  String? _errorMessage;

  /// The Frame plan with storage (space_plan, migrations/0102, 2026-11-11);
  /// null for anyone who doesn't manage the Space.
  SpacePlan? _plan;

  Future<void> _loadPlan() async {
    try {
      final plan = await PlanService().load(widget.spaceId);
      if (mounted) setState(() => _plan = plan);
    } catch (_) {}
  }

  String _gb(num bytes) {
    final locale = Localizations.localeOf(context).toLanguageTag();
    final gb = bytes / (1024 * 1024 * 1024);
    return gb < 0.1
        ? '${NumberFormat.decimalPattern(locale).format((bytes / (1024 * 1024)).round())} MB'
        : '${NumberFormat('#,##0.#', locale).format(gb)} GB';
  }

  String _count(num n) => NumberFormat.decimalPattern(Localizations.localeOf(context).toLanguageTag()).format(n);

  Future<void> _openPlan() async {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => PlanScreen(spaceId: widget.spaceId, spaceName: _name, plan: _plan),
    ));
    if (changed == true) await _loadPlan();
  }

  Future<void> _openRedeem() async {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => RedeemVoucherScreen(spaceId: widget.spaceId, spaceName: _name),
    ));
    if (changed == true) await _loadPlan();
  }

  Widget _planCard(SmileTexts t, SpacePlan plan) {
    final scheme = Theme.of(context).colorScheme;
    final date = DateFormat.yMMMMd(Localizations.localeOf(context).toLanguageTag());
    final share = plan.storageBytes == 0 ? 0.0 : (plan.usedBytes / plan.storageBytes).clamp(0.0, 1.0).toDouble();
    final full = share >= 0.95;
    final (IconData icon, Color color, String title, String? badge, String subtitle) = switch (plan.status) {
      'trial' => (
          SmileIcons.timer,
          SmileTheme.primary,
          t.planTrial,
          t.planDaysLeft(plan.endsAt == null ? 0 : plan.endsAt!.difference(DateTime.now()).inDays.clamp(0, 999)),
          t.planTrialUntil(plan.endsAt == null ? '' : date.format(plan.endsAt!)),
        ),
      'active' => (
          SmileIcons.check,
          SmileTheme.primary,
          t.planFrames(plan.frames),
          t.planActive,
          [
            switch (plan.source) { 'play' => t.planSourcePlay, 'staff' => t.planSourceStaff, _ => t.planSourceVoucher },
            plan.endsAt == null ? t.planNoEnd : t.planUntil(date.format(plan.endsAt!)),
          ].join(' · '),
        ),
      _ when !plan.trialUsed => (SmileIcons.frame, scheme.onSurfaceVariant, t.planFree, null, t.planTrialStartsWithFrame),
      _ => (SmileIcons.warning, scheme.error, t.planNone, null, t.planNoneText),
    };
    final lines = [
      if (plan.isActive) t.planFramesUsed(plan.framesUsed, plan.frames),
      t.planVideoLength(plan.videoSeconds ~/ 60),
    ].join(' · ');
    return SmileInfoSection(
      title: t.planSectionTitle,
      children: [
        SmileObjectTile(
          leading: CircleAvatar(
            radius: 20,
            backgroundColor: color.withValues(alpha: 0.14),
            child: Icon(icon, color: color, size: 20),
          ),
          title: badge == null ? title : '$title · $badge',
          subtitle: subtitle,
          subtitleMaxLines: 3,
          trailing: Icon(SmileIcons.chevron, size: 16, color: scheme.onSurfaceVariant),
          onTap: _openPlan,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(SmileSpacing.l, SmileSpacing.s, SmileSpacing.l, SmileSpacing.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: Text(t.storageUsed)),
                  Text(t.storageOf(_gb(plan.usedBytes), _gb(plan.storageBytes)),
                      style: TextStyle(color: full ? scheme.error : scheme.onSurfaceVariant)),
                ],
              ),
              const SizedBox(height: SmileSpacing.s),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: share,
                  minHeight: 8,
                  color: full ? scheme.error : null,
                  backgroundColor: scheme.surfaceContainerHighest,
                ),
              ),
              const SizedBox(height: SmileSpacing.s),
              Text(
                '${t.storageCounts(_count(plan.photos), _count(plan.videos))} · $lines',
                style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
        if (!plan.isActive && plan.trialUsed) SmileActionRow(icon: SmileIcons.frame, label: t.choosePlan, onTap: _openPlan),
        SmileActionRow(icon: SmileIcons.voucher, label: t.redeemVoucher, onTap: _openRedeem),
      ],
    );
  }

  @override
  void initState() {
    super.initState();
    unawaited(_loadPlan());
    // "Wusstest du?" (2026-10-29).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Tips.offerCard(context, TipPage.spaces);
    });
    unawaited(_loadFromPhoneThenServer());
  }

  @override
  Future<void> onSync() async {
    if (await closeIfGone(context, table: 'spaces', id: widget.spaceId)) return;
    await _load();
  }

  /// What it showed last, at once from the phone -- then from the server
  /// (2026-10-12: every info page opened with a spinner first).
  Future<void> _loadFromPhoneThenServer() async {
    await OfflineCachingClient.fromPhone(_load);
    await _load();
  }

  Future<void> _load() async {
    unawaited(_loadPlan());
    unawaited(loadAlbumCovers().then((c) {
      if (mounted) setState(() => _covers = c);
    }));
    unawaited(widget.membershipService.sharedInHomeSpaces(widget.spaceId).then((h) {
      if (mounted) setState(() => _homes = h);
    }, onError: (_) {}));
    unawaited(widget.spaceService.listAlbumCreators(widget.spaceId).then((p) {
      if (mounted) setState(() => _albumCreators = p);
    }, onError: (_) {}));
    try {
      final results = await Future.wait<dynamic>([
        supabase.from('spaces').select('name, avatar_path').eq('id', widget.spaceId).maybeSingle(),
        widget.channelService.listChannels(widget.spaceId),
        widget.membershipService.listSharedChannelsForSpace(widget.spaceId),
        widget.frameService.listFrames(widget.spaceId),
        widget.spaceService.listCoOwners(widget.spaceId),
      ]);
      if (!mounted) return;
      final row = results[0] as Map<String, dynamic>?;
      setState(() {
        if (row != null) _name = row['name'] as String;
        _avatarPath = row?['avatar_path'] as String?;
        _albums = results[1] as List<Map<String, dynamic>>;
        _sharedIn = results[2] as List<SharedChannelSummary>;
        _frames = results[3] as List<SmileFrame>;
        _admins = results[4] as SpaceCoOwnership;
        _errorMessage = null;
      });
    } catch (e) {
      if (CacheMissException.isIn(e)) return;
      if (!mounted) return;
      final shown = _albums != null;
      setState(() {
        _albums ??= const [];
        // Something already shows: it stays, quietly (2026-11-26).
        if (!shown) _errorMessage = SmileTexts.of(context).spaceInfoLoadError(errorReason(context, e));
      });
    }
  }

  /// "Darf Alben anlegen" by invitation (migrations/0110): by name or QR,
  /// like a Co-Admin -- the person accepts. Being in an album never gives it.
  Future<void> _inviteAlbumCreator() async {
    final t = SmileTexts.of(context);
    final admins = _admins;
    final managers = {
      if (admins != null) admins.founderUserId,
      for (final c in admins?.coOwners ?? const <SpaceCoOwner>[]) c.userId,
    };
    final already = {for (final e in _albumCreators) e.userId};
    String? whyNot(KnownPerson p) => managers.contains(p.userId)
        ? t.alreadyAdmin
        : already.contains(p.userId)
            ? t.albumCreatorAlready
            : null;
    await showInviteSheet(
      context,
      title: t.albumCreatorFor(_shownName),
      people: InviteService().knownPeople(),
      whyNot: whyNot,
      onPerson: (person) => _invitePerson(
        person,
        () => widget.spaceService.inviteAlbumCreator(spaceId: widget.spaceId, userId: person.userId),
      ),
      onShowQr: () => _showCode(InviteKind.albumCreator, t.albumCreatorFor(_shownName), t.qrScanHintAlbumCreator),
      onEmail: _inviteAlbumCreatorByEmail,
    );
  }

  Future<void> _inviteAlbumCreatorByEmail() async {
    final t = SmileTexts.of(context);
    final email = await showDialog<String>(
      context: context,
      builder: (context) => EmailDialog(title: t.albumCreatorInvite, explanation: t.albumCreatorsHint, confirmLabel: t.actionInvite),
    );
    if (email == null || email.trim().isEmpty) return;
    await _run(() => widget.spaceService.inviteAlbumCreatorByEmail(spaceId: widget.spaceId, email: email.trim()));
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
      await _load();
    } on SpaceServiceException catch (e) {
      if (mounted) setState(() => _errorMessage = e.message);
    } catch (e) {
      if (mounted) setState(() => _errorMessage = SmileTexts.of(context).actionFailed(errorReason(context, e)));
    }
  }

  Future<void> _rename() async {
    final t = SmileTexts.of(context);
    final name = await showSmileNameDialog(context, title: t.renameSpace, confirmLabel: t.save, initialValue: _shownName);
    if (name == null) return;
    // Shows at once everywhere (LocalChanges, 2026-10-09).
    final saved = await LocalChanges.instance.run(
      overrides: {LocalChanges.spaceName(widget.spaceId): name},
      commit: () => widget.spaceService.renameSpace(spaceId: widget.spaceId, name: name),
      affects: tablesChanged({'spaces'}, spaceIds: {widget.spaceId}),
    );
    if (saved && mounted) await _load();
  }

  String get _shownName => spaceNameOf(widget.spaceId, _name);

  Future<void> _changePicture() async {
    final changed = await changeObjectPicture(
      context,
      kind: ObjectKind.space,
      id: widget.spaceId,
      name: _shownName,
      hasCustomPicture: _avatarPath != null,
    );
    if (changed) await _load();
  }

  Future<void> _createAlbum() async {
    final t = SmileTexts.of(context);
    final name = await showSmileNameDialog(context, title: t.createAlbum, confirmLabel: t.create, hint: t.createAlbumHint);
    if (name == null) return;
    await _run(() => widget.channelService.createChannel(spaceId: widget.spaceId, name: name));
  }

  Future<void> _connectFrame() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => CreateFrameScreen(spaceId: widget.spaceId)));
    await _load();
  }

  /// By name or by QR code in person (decided 2026-10-11) -- deliberately
  /// no code to send: a forwarded message must never make anyone Co-Admin.
  Future<void> _inviteCoAdmin() async {
    final t = SmileTexts.of(context);
    final admins = _admins;
    final already = {
      if (admins != null) admins.founderUserId,
      for (final c in admins?.coOwners ?? const <SpaceCoOwner>[]) c.userId,
    };
    await showInviteSheet(
      context,
      title: t.coAdminFor(_shownName),
      people: InviteService().knownPeople(),
      whyNot: (p) => already.contains(p.userId) ? t.alreadyAdmin : null,
      onPerson: (person) => _invitePerson(
        person,
        () => widget.spaceService.inviteCoOwner(spaceId: widget.spaceId, userId: person.userId),
      ),
      // Co-Admin only for people who already have Smile: no SMS link.
      onContacts: () => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ContactsInviteScreen(
          title: t.coAdminFor(_shownName),
          whyNot: (p) => already.contains(p.userId) ? t.alreadyAdmin : null,
          onPerson: (person) => _invitePerson(
            person,
            () => widget.spaceService.inviteCoOwner(spaceId: widget.spaceId, userId: person.userId),
          ),
        ),
      )),
      onShowQr: () => _showCode(InviteKind.spaceCoOwner, t.coAdminFor(_shownName), t.qrScanHintCoAdmin),
      onEmail: _inviteCoAdminByEmail,
    );
  }

  /// "QR-Code zeigen": in person, in at once.
  Future<void> _showCode(InviteKind kind, String title, String hint) => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => InviteCodeScreen(kind: kind, targetId: widget.spaceId, title: title, hint: hint),
        ),
      );


  /// By name: the invite goes out, a short note says so.
  Future<void> _invitePerson(KnownPerson person, Future<void> Function() invite) async {
    final t = SmileTexts.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await invite();
      messenger.showSnackBar(SnackBar(content: Text(t.inviteSentTo(person.name))));
      await _load();
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMessage = e is ChannelRequestException ? e.message : t.actionFailed(errorReasonIn(t, e)));
    }
  }

  Future<void> _inviteCoAdminByEmail() async {
    final t = SmileTexts.of(context);
    final email = await showDialog<String>(
      context: context,
      builder: (context) => EmailDialog(title: t.inviteCoAdmin, explanation: t.inviteCoAdminHint, confirmLabel: t.actionInvite),
    );
    if (email == null || email.trim().isEmpty) return;
    await _run(() => widget.spaceService.inviteCoOwner(spaceId: widget.spaceId, email: email.trim()));
  }

  /// The payer's hint (2026-11-17): a Google Play subscription is not ours
  /// to stop -- handing over, stepping down or deleting reminds them of it.
  Future<String> _withPayHint(String message, String hint) async {
    final paid = await PlayBilling.myPaidSpaceNames(onlySpace: widget.spaceId);
    return paid.isEmpty ? message : '$message\n\n$hint';
  }

  Future<void> _makeAdmin(SpaceCoOwner coAdmin) async {
    final t = SmileTexts.of(context);
    final message = await _withPayHint(t.makeAdminMessage, t.playHintLeave);
    if (!mounted) return;
    final confirmed = await showSmileConfirmDialog(
      context,
      title: t.makeAdminTitle(coAdmin.label),
      message: message,
      confirmLabel: t.makeAdmin,
    );
    if (!confirmed) return;
    await _run(() => widget.spaceService.transferOwnership(spaceId: widget.spaceId, newOwnerUserId: coAdmin.userId));
  }

  Future<void> _handOver() async {
    final t = SmileTexts.of(context);
    final coAdmins = _admins?.coOwners ?? const [];
    final picked = await showDialog<SpaceCoOwner>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(t.chooseNewAdmin),
        children: [
          for (final coAdmin in coAdmins)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(coAdmin),
              child: Row(
                children: [
                  SmileAvatar(name: coAdmin.label, avatarUrl: coAdmin.avatarUrl, size: 32),
                  const SizedBox(width: SmileSpacing.m),
                  Expanded(child: Text(coAdmin.label)),
                ],
              ),
            ),
        ],
      ),
    );
    if (picked != null) await _makeAdmin(picked);
  }

  Future<void> _removeCoAdmin(SpaceCoOwner coAdmin) async {
    final t = SmileTexts.of(context);
    final isSelf = coAdmin.userId == supabase.auth.currentUser?.id;
    final message = isSelf ? await _withPayHint(t.stepDownMessage, t.playHintLeave) : t.removeCoAdminMessage;
    if (!mounted) return;
    final confirmed = await showSmileConfirmDialog(
      context,
      title: isSelf ? '${t.stepDown}?' : t.removeCoAdminTitle(coAdmin.label),
      message: message,
      confirmLabel: isSelf ? t.actionStepDown : t.actionRemove,
      destructive: true,
    );
    if (!confirmed) return;
    try {
      await widget.spaceService.removeCoOwner(spaceId: widget.spaceId, userId: coAdmin.userId);
      // Stepping down means this Space is no longer visible to the caller
      // (spaces_select) -- leave instead of reloading into an error.
      if (isSelf) {
        if (mounted) Navigator.of(context).pop();
      } else {
        await _load();
      }
    } catch (e) {
      if (mounted) setState(() => _errorMessage = t.actionFailed(errorReason(context, e)));
    }
  }

  Future<void> _stopShowing(SharedChannelSummary album) async {
    final t = SmileTexts.of(context);
    final confirmed = await showSmileConfirmDialog(
      context,
      title: t.stopShowingTitle(album.channelName),
      message: t.stopShowingMessage,
      names: [album.channelName],
      confirmLabel: t.stopShowing,
      destructive: true,
    );
    if (!confirmed) return;
    await _run(() => widget.membershipService.revokeShare(channelId: album.channelId, spaceId: widget.spaceId));
  }

  Future<void> _delete() async {
    final t = SmileTexts.of(context);
    final message = await _withPayHint(t.deleteSpaceMessage, t.playHintDeleteSpace);
    if (!mounted) return;
    final confirmed = await showSmileConfirmDialog(
      context,
      title: t.deleteSpaceTitle(_name),
      message: message,
      names: [_name],
      confirmLabel: t.actionDelete,
      destructive: true,
    );
    if (!confirmed) return;
    try {
      await widget.spaceService.deleteSpace(widget.spaceId);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).popUntil((route) => route.isFirst);
      messenger.showSnackBar(SnackBar(content: SmileNamedText(t.inTrash(_name), names: [_name])));
    } catch (e) {
      if (mounted) setState(() => _errorMessage = t.actionFailed(errorReason(context, e)));
    }
  }

  Future<void> _sheet({required Widget header, required List<SmileActionRow> actions}) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            header,
            for (final action in actions)
              SmileActionRow(
                icon: action.icon,
                label: action.label,
                destructive: action.destructive,
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  action.onTap();
                },
              ),
          ],
        ),
      ),
    );
  }

  /// An active Frame that gets no new photos (no plan, or beyond it).
  bool _frameUncovered(SmileFrame frame) {
    final plan = _plan;
    return plan != null && frame.lifecycleState == 'active' && !plan.coveredFrames.contains(frame.id);
  }

  String _frameSubtitle(SmileTexts t, SmileFrame frame) {
    if (!_frameUncovered(frame)) return _frameStatus(t, frame);
    return _plan!.isNone ? t.frameNoPlan : t.frameNotCovered;
  }

  String _frameStatus(SmileTexts t, SmileFrame frame) => switch (frame.lifecycleState) {
        // Same words as the Frames tab (2026-11-26): Online / Offline seit ...
        'active' => frameStatusLine(t, frame),
        'revoked' => t.frameRevoked,
        _ => t.framePending,
      };

  @override
  Widget build(BuildContext context) {
    final t = SmileTexts.of(context);
    final albums = _albums;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(icon: const Icon(SmileIcons.back), onPressed: () => Navigator.of(context).maybePop()),
        // ⋮ like on every page (2026-10-16).
        actions: [
          PopupMenuButton<VoidCallback>(
            icon: const Icon(SmileIcons.more),
            tooltip: t.moreOptions,
            onSelected: (action) => action(),
            itemBuilder: (context) {
              PopupMenuItem<VoidCallback> item(IconData icon, String label, VoidCallback onTap) => PopupMenuItem(
                    value: onTap,
                    child: Row(children: [Icon(icon, size: 20), const SizedBox(width: SmileSpacing.m), Text(label)]),
                  );
              return [
                item(SmileIcons.member, t.renameSpace, _rename),
                item(SmileIcons.picture, t.changeObjectPicture, _changePicture),
                item(SmileIcons.add, t.createAlbum, _createAlbum),
                item(SmileIcons.frame, t.connectFrame, _connectFrame),
                if (_admins?.callerIsFounder ?? false) item(SmileIcons.coAdmin, t.inviteCoAdmin, _inviteCoAdmin),
              ];
            },
          ),
        ],
      ),
      // Name and picture at once, the rest loads below (2026-12-12).
      body: albums == null
          ? ListView(
              padding: SmileReadableWidth.padding(context),
              children: [
                SmileInfoHeader(
                  icon: SmileIcons.space,
                  leading: objectPicture(
                    key: LocalChanges.spacePicture(widget.spaceId),
                    name: _shownName,
                    serverUrl: avatarPathToUrl(_avatarPath),
                    size: 80,
                  ),
                  title: _shownName,
                ),
                const SmileSkeletonSection(),
              ],
            )
          : RefreshIndicator(onRefresh: _load, child: _buildBody(context, t, albums)),
    );
  }

  Widget _buildBody(BuildContext context, SmileTexts t, List<Map<String, dynamic>> albums) {
    final admins = _admins;
    final currentUserId = supabase.auth.currentUser?.id;
    final isAdmin = admins?.callerIsFounder ?? false;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;

    return ListView(
      padding: SmileReadableWidth.padding(context),
      children: [
        SmileInfoHeader(
          icon: SmileIcons.space,
          // Managers only ever see this page -- all of them may change it.
          leading: SmileEditablePicture(
            tooltip: t.changeObjectPicture,
            onEdit: _changePicture,
            child: objectPicture(
              key: LocalChanges.spacePicture(widget.spaceId),
              name: _shownName,
              serverUrl: avatarPathToUrl(_avatarPath),
              size: 80,
            ),
          ),
          title: _shownName,
          subtitleIcon: isAdmin ? SmileIcons.admin : SmileIcons.coAdmin,
          subtitle: admins == null ? null : (isAdmin ? t.youAreAdmin : t.youAreCoAdmin),
          onRename: _rename,
          renameTooltip: t.renameSpace,
        ),
        SmileQuickActions(actions: [
          SmileQuickAction(icon: SmileIcons.add, label: t.createAlbum, onTap: _createAlbum),
          SmileQuickAction(icon: SmileIcons.frame, label: t.connectFrame, onTap: _connectFrame),
          if (isAdmin) SmileQuickAction(icon: SmileIcons.coAdmin, label: t.inviteCoAdmin, onTap: _inviteCoAdmin),
        ]),
        // Frame plan and storage (2026-11-11): only for who manages it.
        if (_plan != null) _planCard(t, _plan!),
        if (_errorMessage != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Text(_errorMessage!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),

        // --- Alben ------------------------------------------------------
        SmileInfoSection(
          title: t.albumCount(albums.length),
          children: [
            if (albums.isEmpty) SmileSectionHint(icon: SmileIcons.album, text: t.noAlbumYet),
            for (final album in albums)
              SmileObjectTile(
                leading: albumCover(album['id'] as String, album['name'] as String, _covers, size: 40),
                title: albumNameOf(album['id'] as String, album['name'] as String),
                trailing: Icon(SmileIcons.chevron, size: 16, color: muted),
                onTap: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => ChannelFeedScreen(
                        channelId: album['id'] as String,
                        channelName: album['name'] as String,
                      ),
                    ),
                  );
                  await _load();
                },
              ),
            SmileActionRow(icon: SmileIcons.add, label: t.createAlbum, onTap: _createAlbum),
          ],
        ),

        // --- Albums of other Spaces shared into this one (view only) -----
        if (_sharedIn.isNotEmpty)
          SmileInfoSection(
            title: t.sharedIntoSpace(_name),
            children: [
              for (final album in _sharedIn)
                SmileObjectTile(
                  leading: albumCover(album.channelId, album.channelName, _covers, size: 40),
                  title: album.channelName,
                  // "aus dem Space Davidopa · nur ansehen" (Ernst 2026-11-06).
                  subtitle: (_homes[album.channelId] ?? '').isEmpty ? t.viewOnly : t.sharedFromSpace(_homes[album.channelId]!),
                  onTap: () => _sheet(
                    header: ListTile(
                      leading: albumCover(album.channelId, album.channelName, _covers, size: 36),
                      title: Text(album.channelName),
                    ),
                    actions: [
                      SmileActionRow(
                        icon: SmileIcons.hide,
                        label: t.stopShowing,
                        destructive: true,
                        onTap: () => _stopShowing(album),
                      ),
                    ],
                  ),
                ),
            ],
          ),

        // --- Frames -----------------------------------------------------
        SmileInfoSection(
          title: t.frameCount(_frames.length),
          children: [
            if (_frames.isEmpty) SmileSectionHint(icon: SmileIcons.frame, text: t.noFrameYet),
            for (final frame in _frames)
              SmileObjectTile(
                leading: SmileStatusDot(
                  online: frame.isOnline,
                  child: objectPicture(
                    key: LocalChanges.framePicture(frame.id),
                    name: frameNameOf(frame.id, frame.name),
                    serverUrl: avatarPathToUrl(frame.avatarPath),
                    size: 40,
                  ),
                ),
                title: frameNameOf(frame.id, frame.name),
                subtitle: _frameSubtitle(t, frame),
                subtitleHighlight: _frameUncovered(frame),
                trailing: Icon(SmileIcons.chevron, size: 16, color: muted),
                onTap: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute(
                      // The remote control first (2026-10-11); settings and
                      // device are one tap further (gear icon).
                      builder: (_) => FrameRemoteScreen(
                        frameId: frame.id,
                        frame: frame,
                        spaceId: widget.spaceId,
                        spaceName: _name,
                      ),
                    ),
                  );
                  await _load();
                },
              ),
            SmileActionRow(icon: SmileIcons.add, label: t.connectFrame, onTap: _connectFrame),
          ],
        ),

        // --- Admins -----------------------------------------------------
        if (admins != null)
          SmileInfoSection(
            title: t.admins,
            children: [
              SmileObjectTile(
                leading: SmileAvatar(name: admins.founderLabel, avatarUrl: admins.founderAvatarUrl, size: 40),
                title: admins.founderUserId == currentUserId ? t.you : admins.founderLabel,
                trailing: const SmileRoleBadge(role: SmileRole.admin),
              ),
              // Without a Co-Admin everything hangs on the admin (2026-12-11).
              if (isAdmin && admins.coOwners.isEmpty && admins.pendingInvites.isEmpty)
                SmileSectionHint(icon: SmileIcons.coAdmin, text: t.noCoAdminHint),
              for (final coAdmin in admins.coOwners)
                Builder(builder: (context) {
                  final isSelf = coAdmin.userId == currentUserId;
                  final actions = [
                    if (isAdmin)
                      SmileActionRow(icon: SmileIcons.handOver, label: t.makeAdmin, onTap: () => _makeAdmin(coAdmin)),
                    if (isAdmin || isSelf)
                      SmileActionRow(
                        icon: isSelf ? SmileIcons.leave : SmileIcons.remove,
                        label: isSelf ? t.stepDown : t.removeCoAdmin,
                        destructive: true,
                        onTap: () => _removeCoAdmin(coAdmin),
                      ),
                  ];
                  return SmileObjectTile(
                    leading: SmileAvatar(name: coAdmin.label, avatarUrl: coAdmin.avatarUrl, size: 40),
                    title: isSelf ? t.you : coAdmin.label,
                    trailing: const SmileRoleBadge(role: SmileRole.coAdmin),
                    onTap: actions.isEmpty
                        ? null
                        : () => _sheet(
                              header: ListTile(
                                leading: SmileAvatar(name: coAdmin.label, avatarUrl: coAdmin.avatarUrl, size: 36),
                                title: Text(coAdmin.label),
                              ),
                              actions: actions,
                            ),
                  );
                }),
              for (final invite in admins.pendingInvites)
                SmileObjectTile(
                  leading: SmileAvatar(name: invite.label, avatarUrl: invite.avatarUrl, size: 40),
                  title: invite.label,
                  subtitleIcon: SmileIcons.pending,
                  subtitle: t.invitedWaiting,
                  subtitleMaxLines: 2,
                  trailing: IconButton(
                    icon: Icon(SmileIcons.close, color: muted),
                    tooltip: t.actionWithdraw,
                    onPressed: () => _run(() => widget.spaceService.withdrawCoOwnerInvite(invite.id)),
                  ),
                ),
              if (isAdmin) SmileActionRow(icon: SmileIcons.invite, label: t.inviteCoAdmin, onTap: _inviteCoAdmin),
            ],
          ),

        // --- Who may create albums: by invitation only (migrations/0110) --
        SmileInfoSection(
          title: t.albumCreatorsTitle,
          children: [
            if (_albumCreators.isEmpty) SmileSectionHint(icon: SmileIcons.album, text: t.albumCreatorsHint),
            for (final entry in _albumCreators)
              Builder(builder: (context) {
                final name = (entry.displayName ?? '').trim().isEmpty ? t.someone : entry.displayName!;
                final avatar = SmileAvatar(name: name, avatarUrl: avatarPathToUrl(entry.avatarPath), size: 40);
                if (entry.pending) {
                  return SmileObjectTile(
                    leading: avatar,
                    title: name,
                    subtitleIcon: SmileIcons.pending,
                    subtitle: t.invitedWaiting,
                    subtitleMaxLines: 2,
                    trailing: IconButton(
                      icon: Icon(SmileIcons.close, color: muted),
                      tooltip: t.actionWithdraw,
                      onPressed: () => _run(() => widget.spaceService.withdrawAlbumCreatorInvite(entry.inviteId!)),
                    ),
                  );
                }
                return SmileObjectTile(
                  leading: avatar,
                  title: name,
                  subtitle: t.albumCreatorOn,
                  onTap: () => _sheet(
                    header: ListTile(leading: SmileAvatar(name: name, avatarUrl: avatarPathToUrl(entry.avatarPath), size: 36), title: Text(name)),
                    actions: [
                      SmileActionRow(
                        icon: SmileIcons.remove,
                        label: t.albumCreatorRemove,
                        destructive: true,
                        onTap: () => _run(() => widget.spaceService.removeAlbumCreator(spaceId: widget.spaceId, userId: entry.userId)),
                      ),
                    ],
                  ),
                );
              }),
            SmileActionRow(icon: SmileIcons.invite, label: t.albumCreatorInvite, onTap: _inviteAlbumCreator),
          ],
        ),

        // --- Papierkorb / hand over / delete -----------------------------
        SmileInfoSection(
          children: [
            SmileActionRow(
              icon: SmileIcons.trash,
              label: t.trashTitle,
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => TrashScreen())),
            ),
            if (isAdmin && (admins?.coOwners.isNotEmpty ?? false))
              SmileActionRow(icon: SmileIcons.handOver, label: t.actionHandOver, onTap: _handOver),
            if (isAdmin) SmileActionRow(icon: SmileIcons.delete, label: t.deleteSpace, destructive: true, onTap: _delete),
          ],
        ),
        const SizedBox(height: 24),
      ],
    );
  }
}
