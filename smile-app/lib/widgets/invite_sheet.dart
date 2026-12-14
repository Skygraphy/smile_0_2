import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_contacts/flutter_contacts.dart' show PermissionStatus;
import 'package:smile_design_system/smile_design_system.dart';

import '../services/contacts_match.dart';
import '../services/invite_service.dart';
import '../services/profile_service.dart';

/// "Einladen" like WhatsApp (decided 2026-10-11): first the people one
/// already knows in Smile (by name, with a search), then a QR code for
/// someone standing next to you, a code to send as a message, and email
/// as the last resort.
///
/// [people] are all the people one knows. [whyNot] says why someone can't
/// be invited here (e.g. "Schon im Album"): without a search they're left
/// out, in a search they show greyed out with that reason (2026-10-17) --
/// as does a stranger found by their exact Smile name. Known people match
/// by name or by a part of their @name. [onShareCode] null: no "Einladungslink teilen" (Co-Admin is
/// in person only).
///
/// [simple] ("Einladen vereinfachen", 2026-12-11, album members): three
/// ways only -- search (contacts who have Smile appear in the list too),
/// "Link schicken" ([onShareCode]: a personal link, for everyone without
/// Smile as well) and "QR-Code zeigen". No contacts screen, no email.
Future<void> showInviteSheet(
  BuildContext context, {
  required String title,
  required Future<List<KnownPerson>> people,
  String? Function(KnownPerson person)? subtitle,
  String? Function(KnownPerson person)? whyNot,
  required Future<void> Function(KnownPerson person) onPerson,
  VoidCallback? onContacts,
  required VoidCallback onShowQr,
  VoidCallback? onShareCode,
  VoidCallback? onEmail,
  bool simple = false,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => _InviteSheet(
      title: title,
      simple: simple,
      people: people,
      subtitle: subtitle,
      whyNot: whyNot,
      // The sheet closes first; the caller reports what happened.
      onPerson: (person) {
        Navigator.of(sheetContext).pop();
        onPerson(person);
      },
      onContacts: onContacts == null
          ? null
          : () {
              Navigator.of(sheetContext).pop();
              onContacts();
            },
      onShowQr: () {
        Navigator.of(sheetContext).pop();
        onShowQr();
      },
      onShareCode: onShareCode == null
          ? null
          : () {
              Navigator.of(sheetContext).pop();
              onShareCode();
            },
      onEmail: onEmail == null
          ? null
          : () {
              Navigator.of(sheetContext).pop();
              onEmail();
            },
    ),
  );
}

class _InviteSheet extends StatefulWidget {
  const _InviteSheet({
    required this.title,
    required this.simple,
    required this.people,
    required this.subtitle,
    required this.whyNot,
    required this.onPerson,
    required this.onContacts,
    required this.onShowQr,
    required this.onShareCode,
    required this.onEmail,
  });

  final String title;
  final bool simple;
  final Future<List<KnownPerson>> people;
  final String? Function(KnownPerson person)? subtitle;
  final String? Function(KnownPerson person)? whyNot;
  final void Function(KnownPerson person) onPerson;
  final VoidCallback? onContacts;
  final VoidCallback onShowQr;
  final VoidCallback? onShareCode;
  final VoidCallback? onEmail;

  @override
  State<_InviteSheet> createState() => _InviteSheetState();
}

class _InviteSheetState extends State<_InviteSheet> {
  String _query = '';
  Timer? _debounce;
  /// Found by the exact Smile name (the query without "@").
  KnownPerson? _byHandle;
  String? _byHandleFor;

  /// [_InviteSheet.simple]: contacts who have Smile, once the phone book
  /// may be read (null: not allowed yet / still loading).
  List<KnownPerson>? _contactPeople;
  bool _contactsAllowed = true;

  @override
  void initState() {
    super.initState();
    // After the first frame: the texts (SmileTexts) are not readable in
    // initState (2026-12-14, the testsuite found the row missing).
    if (widget.simple) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_loadContacts(ask: false));
      });
    }
  }

  Future<void> _loadContacts({required bool ask}) async {
    final fromContacts = SmileTexts.of(context).fromYourContacts;
    try {
      var status = await ContactsMatch.permission();
      if (ask && status != PermissionStatus.granted && status != PermissionStatus.limited) {
        status = await ContactsMatch.askPermission();
      }
      final allowed = status == PermissionStatus.granted || status == PermissionStatus.limited;
      if (!mounted) return;
      setState(() => _contactsAllowed = allowed);
      if (!allowed) return;
      final contacts = await ContactsMatch.load();
      final seen = <String>{};
      final people = <KnownPerson>[
        for (final c in contacts)
          if (c.smile case final p? when seen.add(p.userId))
            KnownPerson(
              userId: p.userId,
              name: p.name,
              avatarUrl: p.avatarUrl,
              context: fromContacts,
              managesASpace: p.managesASpace,
              handle: p.handle,
            ),
      ];
      if (mounted) setState(() => _contactPeople = people);
    } catch (_) {
      // No phone book: the search works with the known people alone.
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _onQuery(String value) {
    setState(() => _query = value.trim().toLowerCase());
    _debounce?.cancel();
    final handle = normalizeHandle(value);
    if (!isValidHandle(handle)) {
      if (_byHandle != null) setState(() => _byHandle = null);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 400), () async {
      KnownPerson? found;
      try {
        found = await InviteService().findByHandle(handle);
      } catch (_) {
        return;
      }
      if (!mounted || normalizeHandle(_query) != handle) return;
      setState(() {
        _byHandle = found;
        _byHandleFor = handle;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = SmileTexts.of(context);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
      child: Padding(
        // The keyboard, or else Android's navigation bar (2026-11-19: "Per
        // E-Mail einladen" sat half under |||, ○, <).
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom > 0
              ? MediaQuery.viewInsetsOf(context).bottom
              : MediaQuery.viewPaddingOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(SmileSpacing.l, 0, SmileSpacing.l, SmileSpacing.s),
              child: Text(widget.title, style: theme.textTheme.titleMedium),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: SmileSpacing.m),
              child: TextField(
                onChanged: _onQuery,
                decoration: InputDecoration(
                  prefixIcon: const Icon(SmileIcons.search),
                  hintText: widget.simple ? t.searchNameHandleOrContact : t.searchNameOrHandle,
                  isDense: true,
                  filled: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(SmileRadius.m), borderSide: BorderSide.none),
                ),
              ),
            ),
            Flexible(
              child: FutureBuilder<List<KnownPerson>>(
                future: widget.people,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Padding(
                      padding: EdgeInsets.all(SmileSpacing.l),
                      child: Center(child: CircularProgressIndicator()),
                    );
                  }
                  final known0 = snapshot.data ?? const <KnownPerson>[];
                  final knownIds = {for (final p in known0) p.userId};
                  final all = [
                    ...known0,
                    for (final p in _contactPeople ?? const <KnownPerson>[])
                      if (!knownIds.contains(p.userId)) p,
                  ];
                  final handleQuery = normalizeHandle(_query);
                  final byHandle = _byHandleFor == handleQuery ? _byHandle : null;
                  bool matches(KnownPerson p) =>
                      p.name.toLowerCase().contains(_query) ||
                      (handleQuery.isNotEmpty && (p.handle?.startsWith(handleQuery) ?? false));
                  final known = _query.isEmpty
                      ? all.where((p) => widget.whyNot?.call(p) == null).toList()
                      : all.where(matches).toList();
                  final shown = [
                    if (byHandle != null && !known.any((p) => p.userId == byHandle.userId)) byHandle,
                    ...known,
                  ];
                  if (shown.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.all(SmileSpacing.l),
                      child: Text(_query.isEmpty ? t.noKnownPeople : t.noPersonFound, style: TextStyle(color: muted)),
                    );
                  }
                  return ListView(
                    shrinkWrap: true,
                    children: [
                      for (final person in shown)
                        if (widget.whyNot?.call(person) case final reason?)
                          Opacity(
                            opacity: 0.5,
                            child: SmileObjectTile(
                              leading: SmileAvatar(name: person.name, avatarUrl: person.avatarUrl, size: 40),
                              title: person.name,
                              subtitle: [if (person.handle != null) '@${person.handle}', reason].join(' · '),
                              // Why not, in full (2026-10-26, like Fund 36).
                              subtitleMaxLines: 2,
                            ),
                          )
                        else
                          SmileObjectTile(
                            leading: SmileAvatar(name: person.name, avatarUrl: person.avatarUrl, size: 40),
                            title: person.name,
                            subtitle: [
                              if (person.handle != null) '@${person.handle}',
                              ?(widget.subtitle?.call(person) ?? person.context),
                            ].join(' · '),
                            subtitleMaxLines: 2,
                            onTap: () => widget.onPerson(person),
                          ),
                    ],
                  );
                },
              ),
            ),
            // While searching, the people found get the room (Fund 40,
            // 2026-10-26: with the keyboard open the found person was cut
            // off under these rows).
            if (_query.isEmpty && widget.simple) ...[
              if (!_contactsAllowed)
                SmileActionRow(
                  icon: SmileIcons.contacts,
                  label: t.findContactsWithSmile,
                  hint: t.findContactsWithSmileHint,
                  onTap: () => _loadContacts(ask: true),
                ),
              const Divider(height: SmileSpacing.l),
              if (widget.onShareCode != null)
                SmileActionRow(icon: SmileIcons.shareOut, label: t.sendLink, hint: t.sendLinkHint, onTap: widget.onShareCode!),
              SmileActionRow(icon: SmileIcons.inviteCode, label: t.showQrCode, hint: t.showQrCodeHint, onTap: widget.onShowQr),
            ] else if (_query.isEmpty) ...[
              const Divider(height: SmileSpacing.l),
              // The phone book, like WhatsApp (2026-10-17).
              if (widget.onContacts != null)
                SmileActionRow(icon: SmileIcons.contacts, label: t.fromContacts, onTap: widget.onContacts!),
              SmileActionRow(icon: SmileIcons.inviteCode, label: t.showQrCode, onTap: widget.onShowQr),
              if (widget.onShareCode != null)
                SmileActionRow(icon: SmileIcons.shareOut, label: t.shareInviteLink, onTap: widget.onShareCode!),
              if (widget.onEmail != null)
                SmileActionRow(icon: SmileIcons.email, label: t.inviteByEmail, onTap: widget.onEmail!),
            ],
            const SizedBox(height: SmileSpacing.m),
          ],
        ),
      ),
    );
  }
}
