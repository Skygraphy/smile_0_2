import 'dart:async';

import 'package:flutter/material.dart';
import 'package:smile_design_system/smile_design_system.dart';
import '../services/offline_http_client.dart';
import '../widgets/friendly_error.dart';

import '../main.dart';
import '../services/frame_service.dart';
import '../services/membership_service.dart';
import '../services/avatar_upload.dart';
import '../services/space_service.dart';
import '../services/sync_bus.dart';
import '../services/tips.dart';
import '../services/tip_cards.dart';
import '../services/trash_service.dart';
import '../services/channel_picker_service.dart';
import 'scan_code_screen.dart';
import '../widgets/album_covers.dart';

/// "Neuigkeiten" (navigation decision A, 2026-10-05): everything waiting
/// for the caller in one place, opened from the top-bar icon --
///   - Einladungen: invites addressed to them (Co-Admin of a Space, Member
///     of an album, an album offered to one of their Spaces),
///   - Anfragen: as a manager, people asking to join or see their albums,
///   - Eigene Anfragen: requests they sent, still waiting,
///   - Papierkorb: deleted Spaces/albums, restorable for 30 days.
///
/// The connection model behind it is the symmetric invite/request/accept
/// of migrations/0031 -- there is no shareable code, only a known person
/// inviting another known person.
class NewsScreen extends StatefulWidget {
  NewsScreen({super.key, MembershipService? membershipService, SpaceService? spaceService, TrashService? trashService})
    : membershipService = membershipService ?? MembershipService(),
      spaceService = spaceService ?? SpaceService(),
      trashService = trashService ?? TrashService();

  final MembershipService membershipService;
  final SpaceService spaceService;
  final TrashService trashService;

  @override
  State<NewsScreen> createState() => _NewsScreenState();
}

class _NewsScreenState extends State<NewsScreen> with SyncReload {
  MyInvitesInbox? _inbox;
  List<MyCoOwnerInvite> _coAdminInvites = const [];
  List<MyFrameAdminInvite> _frameAdminInvites = const [];
  /// "In 'Space' Alben anlegen" (migrations/0110).
  List<MyAlbumCreatorInvite> _albumCreatorInvites = const [];
  /// An album creator suggests someone new; I manage the Space (0111).
  List<Map<String, dynamic>> _proposals = const [];
  List<Map<String, dynamic>> _mySpaces = const [];
  List<TrashItem> _trash = const [];
  List<Map<String, dynamic>> _history = const [];

  /// Loaded at least once: later load failures keep it quietly (2026-11-26).
  bool _loadedOnce = false;
  Map<String, ChannelWithActivity> _covers = const {};
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    // "Wusstest du?" (2026-10-29).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Tips.offerCard(context, TipPage.news);
    });
    // Found the news on its own (2026-10-18).
    unawaited(Tips.markUsed(TipId.newsIcon));
    unawaited(_loadFromPhoneThenServer());
  }

  @override
  Future<void> onSync() => _load();

  /// What it showed last, at once from the phone -- then from the server
  /// (2026-10-12: every info page opened with a spinner first).
  Future<void> _loadFromPhoneThenServer() async {
    await OfflineCachingClient.fromPhone(_load);
    await _load();
  }

  Future<void> _load() async {
    unawaited(loadAlbumCovers().then((c) {
      if (mounted) setState(() => _covers = c);
    }));
    unawaited(widget.spaceService.listMyAlbumCreatorInvites().then((i) {
      if (mounted) setState(() => _albumCreatorInvites = i);
    }, onError: (Object _) {}));
    unawaited(widget.membershipService.myInviteProposals().then((p) {
      if (mounted) setState(() => _proposals = p);
    }, onError: (Object _) {}));
    try {
      final results = await Future.wait<dynamic>([
        widget.membershipService.listMyInvites(includeManaged: true),
        supabase.from('spaces').select('id, name').order('created_at'),
        widget.spaceService.listMyCoOwnerInvites(),
        widget.trashService.listTrash(),
        // Frame-Admin (migrations/0089); best effort, never blocks the page.
        FrameService().listMyFrameAdminInvites().catchError((Object _) => const <MyFrameAdminInvite>[]),
        // Every push of the last 30 days (migrations/0059), newest first.
        supabase
            .from('user_notifications')
            .select('id, title, body, data, created_at')
            .order('created_at', ascending: false)
            .limit(100),
      ]);
      if (!mounted) return;
      setState(() {
        _inbox = results[0] as MyInvitesInbox;
        _mySpaces = List<Map<String, dynamic>>.from(results[1] as List);
        _coAdminInvites = results[2] as List<MyCoOwnerInvite>;
        _trash = results[3] as List<TrashItem>;
        _frameAdminInvites = results[4] as List<MyFrameAdminInvite>;
        _history = List<Map<String, dynamic>>.from(results[5] as List);
        _errorMessage = null;
        _loadedOnce = true;
      });
    } catch (e) {
      if (CacheMissException.isIn(e)) return;
      if (!mounted) return;
      // Something already shows: it stays, quietly (2026-11-26).
      if (_loadedOnce) return;
      setState(() => _errorMessage = SmileTexts.of(context).newsLoadError(errorReason(context, e)));
    }
  }

  /// Runs [action], reloads, and confirms with [success] -- a row that just
  /// vanishes on success looks exactly like nothing happened.
  Future<void> _run(Future<void> Function() action, {String? success, List<String?> names = const []}) async {
    final t = SmileTexts.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action();
      await _load();
      if (success != null) messenger.showSnackBar(SnackBar(content: SmileNamedText(success, names: names)));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(t.actionFailed(errorReasonIn(t, e)))));
    }
  }

  Future<void> _acceptShareInvite(ChannelRequest request) async {
    final t = SmileTexts.of(context);
    final messenger = ScaffoldMessenger.of(context);
    // Never the album's own Space (Fund 39, 2026-10-26: as its Co-Admin it
    // was offered too, and choosing it failed). Visible only to its admins.
    String? home;
    try {
      home = (await supabase.from('channels').select('space_id').eq('id', request.channelId).maybeSingle())?['space_id']
          as String?;
    } catch (_) {}
    if (!mounted) return;
    final spaces = _mySpaces.where((s) => s['id'] != home).toList();
    if (spaces.isEmpty) {
      messenger.showSnackBar(SnackBar(content: Text(t.needOwnSpace)));
      return;
    }
    var spaceId = spaces.length == 1 ? spaces.first['id'] as String : null;
    spaceId ??= await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(t.chooseSpace),
        children: [
          for (final space in spaces)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(space['id'] as String),
              child: Row(
                children: [
                  SmileInitialsTile(name: space['name'] as String, size: 32),
                  const SizedBox(width: SmileSpacing.m),
                  Expanded(child: Text(space['name'] as String)),
                ],
              ),
            ),
        ],
      ),
    );
    if (spaceId == null) return;
    final chosen = spaceId;
    await _run(
      () => widget.membershipService.decideShareRequest(request.id, accept: true, spaceId: chosen),
      success: t.acceptedShare(request.channelName ?? ''),
      names: [request.channelName],
    );
  }

  Widget _decide({required VoidCallback onAccept, required VoidCallback onDecline}) {
    final t = SmileTexts.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          icon: Icon(SmileIcons.accept, color: Theme.of(context).colorScheme.primary),
          tooltip: t.actionAccept,
          onPressed: onAccept,
        ),
        IconButton(icon: const Icon(SmileIcons.close), tooltip: t.actionDecline, onPressed: onDecline),
      ],
    );
  }

  String _date(DateTime d) => '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';

  @override
  Widget build(BuildContext context) {
    final t = SmileTexts.of(context);
    final inbox = _inbox;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(icon: const Icon(SmileIcons.back), onPressed: () => Navigator.of(context).maybePop()),
        title: Text(t.news),
        actions: [
          // Joining by an invite's QR code or typed code (2026-10-11).
          IconButton(
            icon: const Icon(SmileIcons.scan),
            tooltip: t.scanCode,
            onPressed: () async {
              await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ScanCodeScreen()));
              await _load();
            },
          ),
        ],
      ),
      body: inbox == null
          ? Center(child: _errorMessage != null ? Text(_errorMessage!) : const CircularProgressIndicator())
          : RefreshIndicator(onRefresh: _load, child: _buildBody(context, t, inbox)),
    );
  }

  Widget _buildBody(BuildContext context, SmileTexts t, MyInvitesInbox inbox) {
    bool isInvite(ChannelRequest r) => r.direction == RequestDirection.invite;
    final albumInvites = [...inbox.membershipRequests, ...inbox.shareRequests].where(isInvite).toList();
    final mySent = [...inbox.membershipRequests, ...inbox.shareRequests].where((r) => !isInvite(r)).toList();
    final managed = [...inbox.managedMembershipRequests, ...inbox.managedShareRequests];
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final nothing =
        albumInvites.isEmpty &&
        _coAdminInvites.isEmpty &&
        _albumCreatorInvites.isEmpty &&
        _proposals.isEmpty &&
        managed.isEmpty &&
        mySent.isEmpty &&
        _trash.isEmpty &&
        _history.isEmpty;

    return ListView(
      padding: SmileReadableWidth.padding(context),
      children: [
        if (_errorMessage != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(_errorMessage!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        if (nothing)
          Padding(
            padding: const EdgeInsets.only(top: 140),
            child: SmileEmptyState(icon: SmileIcons.news, title: t.newsEmptyTitle, message: t.newsEmptyMessage),
          ),

        // --- Einladungen (to me) -----------------------------------------
        if (_coAdminInvites.isNotEmpty || albumInvites.isNotEmpty || _frameAdminInvites.isNotEmpty || _albumCreatorInvites.isNotEmpty)
          SmileInfoSection(
            title: t.invitations,
            children: [
              for (final invite in _albumCreatorInvites)
                SmileObjectTile(
                  leading: SmileAvatar(
                    name: invite.inviterName ?? invite.spaceName,
                    avatarUrl: avatarPathToUrl(invite.inviterAvatarPath),
                    size: 40,
                  ),
                  title: invite.spaceName,
                  subtitleIcon: SmileIcons.album,
                  subtitle: t.inviteAlbumCreatorFrom(invite.inviterName ?? t.someone),
                  subtitleMaxLines: 4,
                  trailing: _decide(
                    onAccept: () => _run(
                      () => widget.spaceService.decideAlbumCreatorInvite(invite.id, accept: true),
                      success: t.acceptedAlbumCreator(invite.spaceName),
                      names: [invite.spaceName],
                    ),
                    onDecline: () => _run(() => widget.spaceService.decideAlbumCreatorInvite(invite.id, accept: false)),
                  ),
                ),
              for (final invite in _frameAdminInvites)
                SmileObjectTile(
                  leading: SmileAvatar(name: invite.inviterName ?? invite.frameName, avatarUrl: invite.inviterAvatarUrl, size: 40),
                  title: invite.frameName,
                  subtitleIcon: SmileIcons.frame,
                  subtitle: t.inviteFrameAdminFrom(invite.inviterName ?? ''),
                  subtitleMaxLines: 4,
                  trailing: _decide(
                    onAccept: () => _run(
                      () => FrameService().decideFrameAdminInvite(invite.id, accept: true),
                      success: t.acceptedFrameAdmin(invite.frameName),
                      names: [invite.frameName],
                    ),
                    onDecline: () => _run(() => FrameService().decideFrameAdminInvite(invite.id, accept: false)),
                  ),
                ),
              for (final invite in _coAdminInvites)
                SmileObjectTile(
                  leading: SmileAvatar(name: invite.founderLabel, avatarUrl: invite.founderAvatarUrl, size: 40),
                  title: invite.spaceName ?? invite.spaceId,
                  subtitleIcon: SmileIcons.coAdmin,
                  subtitle: t.inviteCoAdminFrom(invite.founderLabel),
                  subtitleMaxLines: 3,
                  trailing: _decide(
                    onAccept: () => _run(
                      () => widget.spaceService.decideCoOwnerInvite(invite.id, accept: true),
                      success: t.acceptedCoAdmin(invite.spaceName ?? ''),
                      names: [invite.spaceName],
                    ),
                    onDecline: () => _run(() => widget.spaceService.decideCoOwnerInvite(invite.id, accept: false)),
                  ),
                ),
              for (final request in albumInvites)
                SmileObjectTile(
                  leading: SmileAvatar(
                    name: request.counterpartLabel,
                    avatarUrl: request.counterpartAvatarUrl,
                    size: 40,
                  ),
                  title: request.channelName ?? request.channelId,
                  subtitleIcon: request.kind == RequestKind.membership ? SmileIcons.member : SmileIcons.shared,
                  subtitle: request.kind == RequestKind.membership
                      ? t.inviteMemberFrom(request.counterpartLabel)
                      : t.inviteShareFrom(request.counterpartLabel),
                  subtitleMaxLines: 3,
                  trailing: _decide(
                    onAccept: () => request.kind == RequestKind.membership
                        ? _run(
                            () => widget.membershipService.decideMembershipRequest(request.id, accept: true),
                            success: t.acceptedAlbum(request.channelName ?? ''),
                            names: [request.channelName],
                          )
                        : _acceptShareInvite(request),
                    onDecline: () => _run(
                      () => request.kind == RequestKind.membership
                          ? widget.membershipService.decideMembershipRequest(request.id, accept: false)
                          : widget.membershipService.decideShareRequest(request.id, accept: false),
                    ),
                  ),
                ),
            ],
          ),

        // --- Vorschläge: someone new for an album creator's album (0111) --
        if (_proposals.isNotEmpty)
          SmileInfoSection(
            title: t.proposalsTitle,
            children: [
              for (final p in _proposals)
                SmileObjectTile(
                  leading: SmileAvatar(
                    name: p['invitee_name'] as String? ?? t.someone,
                    avatarUrl: avatarPathToUrl(p['invitee_avatar_path'] as String?),
                    size: 40,
                  ),
                  title: p['invitee_name'] as String? ?? t.someone,
                  subtitleIcon: SmileIcons.member,
                  subtitle: t.proposalFrom(p['proposer_name'] as String? ?? t.someone, p['channel_name'] as String? ?? ''),
                  subtitleMaxLines: 3,
                  trailing: _decide(
                    onAccept: () => _run(
                      () => widget.membershipService.decideInviteProposal(p['id'] as String, approve: true),
                      success: t.proposalApproved(p['invitee_name'] as String? ?? ''),
                    ),
                    onDecline: () => _run(() => widget.membershipService.decideInviteProposal(p['id'] as String, approve: false)),
                  ),
                ),
            ],
          ),

        // --- Anfragen (to albums I manage) --------------------------------
        if (managed.isNotEmpty)
          SmileInfoSection(
            title: t.requests,
            children: [
              for (final request in managed)
                SmileObjectTile(
                  leading: SmileAvatar(
                    name: request.counterpartLabel,
                    avatarUrl: request.counterpartAvatarUrl,
                    size: 40,
                  ),
                  title: request.channelName ?? request.channelId,
                  subtitleIcon: request.kind == RequestKind.membership ? SmileIcons.member : SmileIcons.viewer,
                  subtitle: request.kind == RequestKind.membership
                      ? t.requestMemberFrom(request.counterpartLabel)
                      : t.requestShareFrom(request.counterpartLabel),
                  subtitleMaxLines: 3,
                  trailing: _decide(
                    onAccept: () => _run(
                      () => request.kind == RequestKind.membership
                          ? widget.membershipService.decideMembershipRequest(request.id, accept: true)
                          : widget.membershipService.decideShareRequest(request.id, accept: true),
                      success: t.requestAccepted,
                    ),
                    onDecline: () => _run(
                      () => request.kind == RequestKind.membership
                          ? widget.membershipService.decideMembershipRequest(request.id, accept: false)
                          : widget.membershipService.decideShareRequest(request.id, accept: false),
                    ),
                  ),
                ),
            ],
          ),

        // --- Eigene Anfragen ----------------------------------------------
        if (mySent.isNotEmpty)
          SmileInfoSection(
            title: t.myRequests,
            children: [
              for (final request in mySent)
                SmileObjectTile(
                  leading: SmileTypeBadge(
                    icon: SmileIcons.album,
                    child: SmileInitialsTile(name: request.channelName ?? '', size: 40),
                  ),
                  title: request.channelName ?? request.channelId,
                  subtitleIcon: SmileIcons.pending,
                  subtitle: t.waitingForAnswer,
                  trailing: IconButton(
                    icon: Icon(SmileIcons.close, color: muted),
                    tooltip: t.actionWithdraw,
                    onPressed: () => _run(
                      () => request.kind == RequestKind.membership
                          ? widget.membershipService.withdrawMembershipRequest(request.id)
                          : widget.membershipService.withdrawShareRequest(request.id),
                    ),
                  ),
                ),
            ],
          ),

        // --- Verlauf (information only, never turns the icon coral) ----
        if (_history.isNotEmpty)
          SmileInfoSection(
            title: t.history,
            children: [
              // How it works, said once (2026-11-26).
              SmileSectionHint(icon: SmileIcons.help, text: t.historyHint),
              for (final row in _historyRows())
                Builder(
                  builder: (context) {
                    final entry = row.entry;
                    final data = Map<String, dynamic>.from((entry['data'] as Map?) ?? const {});
                    final canOpen = _hasTarget(data);
                    final more = row.more == 0
                        ? null
                        : data['type'] == 'new_photo'
                            ? t.historyMorePosts(row.more)
                            : t.historyMoreChanges(row.more);
                    // Dealt with = gone (decision 2026-10-06): swipe removes it
                    // unopened, a tap opens its target and removes it -- a
                    // grouped row (2026-12-12) all of its entries.
                    return Dismissible(
                      key: ValueKey(row.ids.first),
                      background: _dismissBackground(context, Alignment.centerLeft),
                      secondaryBackground: _dismissBackground(context, Alignment.centerRight),
                      onDismissed: (_) => _dismiss(row.ids),
                      child: SmileObjectTile(
                        leading: SmileTypeBadge(icon: _historyIcon(data['type'] as String?), child: _historyImage(data)),
                        title: entry['title'] as String,
                        subtitle: [
                          row.body,
                          ?more,
                          if (row.done) '✓ ${t.historyDone}',
                        ].join('\n'),
                        subtitleMaxLines: 6, // the whole message, never cut off (Fund 43)
                        trailing: Text(
                          _when(t, DateTime.parse(entry['created_at'] as String).toLocal()),
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: muted),
                        ),
                        onTap: () {
                          unawaited(_dismiss(row.ids));
                          if (canOpen) openNotificationTarget(data);
                        },
                      ),
                    );
                  },
                ),
              SmileActionRow(
                icon: SmileIcons.delete,
                label: t.removeAll,
                onTap: () => _dismiss([for (final e in _history) e['id'] as String]),
              ),
            ],
          ),
        // --- Papierkorb ---------------------------------------------------
        if (_trash.isNotEmpty)
          SmileInfoSection(
            title: t.trashTitle,
            children: [
              for (final item in _trash)
                SmileObjectTile(
                  leading: SmileTypeBadge(
                    icon: item.isSpace ? SmileIcons.space : SmileIcons.album,
                    child: SmileInitialsTile(name: item.name, size: 40),
                  ),
                  title: item.name,
                  subtitle: [
                    if (item.spaceName != null) t.trashSpaceIn(item.spaceName!),
                    t.trashGoneOn(_date(item.purgeAfter)),
                  ].join(' · '),
                  subtitleMaxLines: 2,
                  trailing: IconButton(
                    icon: Icon(SmileIcons.restore, color: Theme.of(context).colorScheme.primary),
                    tooltip: t.actionRestore,
                    onPressed: () => _run(() => widget.trashService.restore(item), success: t.restored(item.name), names: [item.name]),
                  ),
                ),
            ],
          ),
        const SizedBox(height: 24),
      ],
    );
  }

  /// The Verlauf only remembers (2026-12-12): it never asks -- a question
  /// still open stands above under "Offen" with its buttons, so it's left
  /// out here; an answered one says "erledigt". The push's "Antworten unter
  /// Neuigkeiten" / "Soll es auf … laufen?" is dropped. Several Frame
  /// changes per Frame, or new photos per album, on one day are one row.
  List<_HistoryRow> _historyRows() {
    final inbox = _inbox;
    final requests = [...?inbox?.membershipRequests, ...?inbox?.managedMembershipRequests];
    bool open(Map<String, dynamic> data) {
      final channel = data['channel_id'] as String?;
      final space = data['space_id'] as String?;
      return switch (data['type']) {
        'request_created' => requests.any((r) =>
            r.direction == RequestDirection.request &&
            r.channelId == channel &&
            (data['person_name'] == null || r.counterpartDisplayName == data['person_name'])),
        'channel_membership_invite' =>
          requests.any((r) => r.direction == RequestDirection.invite && r.channelId == channel),
        'channel_share_invite' => (inbox?.shareRequests ?? const <ChannelRequest>[])
            .any((r) => r.direction == RequestDirection.invite && r.channelId == channel),
        'space_co_owner_invite' => _coAdminInvites.any((i) => i.spaceId == space),
        'album_creator_invite' => _albumCreatorInvites.any((i) => i.spaceId == space),
        'frame_admin_invite' => _frameAdminInvites.any((i) => i.frameId == data['frame_id'] || i.frameName == data['frame_name']),
        'invite_proposal' => _proposals.any((p) => p['channel_id'] == channel),
        _ => false,
      };
    }

    const questions = {
      'request_created',
      'channel_membership_invite',
      'channel_share_invite',
      'space_co_owner_invite',
      'album_creator_invite',
      'frame_admin_invite',
      'invite_proposal',
    };
    final rows = <_HistoryRow>[];
    final groups = <String, _HistoryRow>{};
    for (final entry in _history) {
      final data = Map<String, dynamic>.from((entry['data'] as Map?) ?? const {});
      final type = data['type'] as String?;
      if (questions.contains(type) && open(data)) continue;
      final day = DateTime.parse(entry['created_at'] as String).toLocal();
      final dayKey = '${day.year}-${day.month}-${day.day}';
      final groupKey = switch (type) {
        // Same heading only: "Küche läuft wieder" must not vanish among album switches.
        'frame_changed' => 'f|${data['space_id']}|${data['frame_name']}|${entry['title']}|$dayKey',
        'new_photo' => 'p|${data['channel_id']}|$dayKey',
        _ => null,
      };
      final existing = groupKey == null ? null : groups[groupKey];
      if (existing != null) {
        existing.ids.add(entry['id'] as String);
        existing.more++;
        continue;
      }
      final row = _HistoryRow(
        entry: entry,
        ids: [entry['id'] as String],
        body: _withoutQuestion(entry['body'] as String),
        done: questions.contains(type),
      );
      rows.add(row);
      if (groupKey != null) groups[groupKey] = row;
    }
    return rows;
  }

  static final _questionTail = RegExp(
    r'\s*(Annehmen unter Neuigkeiten\.|Antworten unter Neuigkeiten\.|Soll es auf .+ laufen\?|Accept under Activity\.|Answer under Activity\.|Should it play on .+\?)\s*$',
  );

  String _withoutQuestion(String body) => body.replaceFirst(_questionTail, '');

  /// Removes history entries -- from the screen at once, then for good.
  Future<void> _dismiss(List<String> ids) async {
    setState(() => _history = _history.where((e) => !ids.contains(e['id'])).toList());
    try {
      await supabase.from('user_notifications').delete().inFilter('id', ids);
    } catch (_) {
      await _load(); // put back what could not be removed
    }
  }

  Widget _dismissBackground(BuildContext context, Alignment alignment) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      color: scheme.primaryContainer,
      alignment: alignment,
      padding: const EdgeInsets.symmetric(horizontal: SmileSpacing.xl),
      child: Icon(SmileIcons.delete, color: scheme.primary),
    );
  }

  /// Same routing as tapping the push itself; some (e.g. "removed from an
  /// album") have nowhere left to go.
  bool _hasTarget(Map<String, dynamic> data) => switch (data['type']) {
    'member_removed' ||
    'co_admin_removed' ||
    'share_ended_for_viewer' ||
    'own_request_expired' ||
    'space_deleted_with_account' ||
    // Viewers of its albums get it too, but only managers may open a Space.
    'space_renamed' ||
    null => false,
    _ => true,
  };

  /// The entry's own picture (2026-10-07): the album's cover, a Frame's or
  /// Space's initials, or the person's avatar -- the type shows in the badge.
  Widget _historyImage(Map<String, dynamic> data) {
    final type = data['type'] as String?;
    final person = data['person_name'] as String?;
    final channelId = data['channel_id'] as String?;
    final frame = data['frame_name'] as String?;
    final space = data['space_name'] as String?;
    if (person != null && person.isNotEmpty) return SmileAvatar(name: person, size: 40);
    if (frame != null && frame.isNotEmpty) return SmileInitialsTile(name: frame, size: 40);
    if (channelId != null) return albumCover(channelId, data['channel_name'] as String? ?? '', _covers, size: 40);
    if (space != null && space.isNotEmpty) return SmileInitialsTile(name: space, size: 40);
    return SmileObjectIcon(icon: _historyIcon(type), size: 40);
  }

  IconData _historyIcon(String? type) => switch (type) {
    'new_photo' || 'album_created' || 'album_renamed' => SmileIcons.album,
    'photo_deleted' => SmileIcons.delete,
    'frame_favorite' => SmileIcons.heart,
    'frame_changed' || 'frame_deleted' => SmileIcons.frame,
    'space_renamed' => SmileIcons.space,
    'media_failed' => SmileIcons.close,
    'channel_trashed' || 'space_trashed' || 'space_deleted_with_account' => SmileIcons.trash,
    'request_expired' || 'own_request_expired' || 'co_admin_invite_expired' => SmileIcons.pending,
    'channel_restored' || 'space_restored' => SmileIcons.restore,
    'space_ownership_transferred' => SmileIcons.admin,
    'space_co_owner_invite' ||
    'frame_admin_invite' ||
    'space_co_owner_invite_decided' ||
    'co_admin_stepped_down' ||
    'co_admin_removed' => SmileIcons.coAdmin,
    'member_left' || 'member_removed' => SmileIcons.leave,
    'channel_share_invite' ||
    'share_invite_decided' ||
    'share_request_decided' ||
    'share_audience_changed' ||
    'share_ended_for_owner' ||
    'share_ended_for_viewer' => SmileIcons.shared,
    _ => SmileIcons.news,
  };

  /// "14:05" today, "Gestern", else "03.10.".
  String _when(SmileTexts t, DateTime time) {
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    if (time.year == now.year && time.month == now.month && time.day == now.day) {
      return '${two(time.hour)}:${two(time.minute)}';
    }
    final yesterday = now.subtract(const Duration(days: 1));
    if (time.year == yesterday.year && time.month == yesterday.month && time.day == yesterday.day) return t.yesterday;
    return '${two(time.day)}.${two(time.month)}.';
  }
}

/// One line in the Verlauf: the newest entry, plus the ids of all it
/// stands for when grouped (2026-12-12).
class _HistoryRow {
  _HistoryRow({required this.entry, required this.ids, required this.body, required this.done});

  final Map<String, dynamic> entry;
  final List<String> ids;
  final String body;
  final bool done;
  int more = 0;
}
