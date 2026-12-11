import '../main.dart';
import 'avatar_upload.dart';
import 'edge_functions.dart';
import 'local_changes.dart';
import 'sync_bus.dart';
import 'invite_links.dart';

/// Someone the caller already shares an album or a Space with -- the "per
/// Name" list when inviting (migrations/0073 known_people()).
class KnownPerson {
  const KnownPerson({
    required this.userId,
    required this.name,
    this.avatarUrl,
    this.context,
    this.managesASpace = false,
    this.handle,
  });

  final String userId;
  final String name;
  final String? avatarUrl;
  /// Where one knows them from: an album or a Space name.
  final String? context;
  final bool managesASpace;

  /// Their Smile name, if they chose one (migrations/0080, 0081).
  final String? handle;
}

/// An album the caller manages, to invite someone into.
class InvitableAlbum {
  const InvitableAlbum({required this.id, required this.name, required this.spaceName});

  final String id;
  final String name;
  final String spaceName;
}

/// What an invite code is for (create-invite-code).
enum InviteKind {
  albumMember('album_member'),
  albumShare('album_share'),
  spaceCoOwner('space_co_owner'),
  frameAdmin('frame_admin'),
  // "Darf Alben anlegen" (migrations/0110).
  albumCreator('album_creator');

  const InviteKind(this.wire);
  final String wire;
}

class InviteCode {
  const InviteCode({required this.code, required this.expiresAt, required this.targetName});

  final String code;
  final DateTime expiresAt;
  final String targetName;

  /// As shown and typed: K7P-2QX.
  String get pretty => '${code.substring(0, 3)}-${code.substring(3)}';

  /// What the QR code holds (2026-10-17): the invite link, marked as shown
  /// in person -- any phone camera opens it; with Smile installed the app,
  /// without it the web page and the store.
  String get qrData => InviteLinks.forCode(code, inPerson: true);

  /// The link for a message (the admins decide, as with a typed code).
  String get messageLink => InviteLinks.forCode(code, inPerson: false);
}

/// A sent link that still counts ("Offene Links", 2026-12-11, invite-links).
class OpenInviteLink {
  const OpenInviteLink({
    required this.id,
    required this.group,
    required this.expiresAt,
    required this.mine,
    this.createdByName,
    this.waiting = 0,
    this.joined = 0,
  });

  final String id;
  final bool group;
  final DateTime expiresAt;
  final bool mine;
  final String? createdByName;
  final int waiting;
  final int joined;
}

/// The outcome of redeeming a code (redeem-invite-code).
class RedeemResult {
  const RedeemResult({
    required this.status,
    this.kind,
    this.channelId,
    this.channelName,
    this.spaceId,
    this.spaceName,
    this.frameName,
    this.spaces = const [],
  });

  /// joined / requested / needs_space / already_member / already_shared /
  /// already_co_owner.
  final String status;
  final String? kind;
  final String? channelId;
  final String? channelName;
  final String? spaceId;
  final String? spaceName;
  final String? frameName;
  /// needs_space: the caller's Spaces to choose from.
  final List<({String id, String name})> spaces;
}

/// A refused code: invalid_code / expired_code / qr_only / no_space / ...
class InviteException implements Exception {
  const InviteException(this.code);
  final String code;

  @override
  String toString() => 'InviteException($code)';
}

/// Inviting by name and by QR code (decided 2026-10-11).
class InviteService {
  Future<List<KnownPerson>> knownPeople() async {
    final rows = await supabase.rpc('known_people') as List;
    return rows
        .cast<Map<String, dynamic>>()
        .map((r) => KnownPerson(
              userId: r['user_id'] as String,
              name: r['display_name'] as String,
              avatarUrl: avatarPathToUrl(r['avatar_path'] as String?),
              context: r['context'] as String?,
              managesASpace: r['manages_a_space'] == true,
              handle: r['handle'] as String?,
            ))
        .toList();
  }

  /// Exactly one person by their Smile name, or null (never oneself).
  Future<KnownPerson?> findByHandle(String raw) async {
    final rows = await supabase.rpc('find_person_by_handle', params: {'raw': raw}) as List;
    if (rows.isEmpty) return null;
    final r = rows.first as Map<String, dynamic>;
    return KnownPerson(
      userId: r['user_id'] as String,
      name: r['display_name'] as String,
      avatarUrl: avatarPathToUrl(r['avatar_path'] as String?),
      managesASpace: r['manages_a_space'] == true,
      handle: r['handle'] as String?,
    );
  }

  /// The albums of Spaces the caller manages.
  Future<List<InvitableAlbum>> albumsICanInviteTo() async {
    final rows = await supabase.rpc('albums_i_can_invite_to') as List;
    return rows
        .cast<Map<String, dynamic>>()
        .map((r) => InvitableAlbum(
              id: r['channel_id'] as String,
              name: r['channel_name'] as String,
              spaceName: r['space_name'] as String,
            ))
        .toList();
  }

  /// The active code for this target (the same again until [renew]).
  /// [personal] ("Link schicken", 2026-12-11, album members only): a new
  /// code for one person, valid 7 days, in at once (migrations/0120).
  /// [group] (with [personal], 2026-12-11): a link for many -- each person
  /// asks and a manager confirms (migrations/0121).
  Future<InviteCode> createCode(InviteKind kind, String targetId,
      {bool renew = false, bool personal = false, bool group = false}) async {
    final response = await invokeEdge('create-invite-code', body: {
      'kind': kind.wire,
      'target_id': targetId,
      if (renew) 'renew': true,
      if (personal) 'personal': true,
      if (personal && group) 'group': true,
    });
    final data = response.data as Map<String, dynamic>;
    if (data['error'] != null) throw InviteException(data['error'] as String);
    return InviteCode(
      code: data['code'] as String,
      expiresAt: DateTime.parse(data['expires_at'] as String),
      targetName: data['target_name'] as String? ?? '',
    );
  }

  /// The album's sent links that still count (managers only).
  Future<List<OpenInviteLink>> openLinks(String channelId) async {
    final response = await invokeEdge('invite-links', body: {'action': 'list', 'channel_id': channelId});
    final data = response.data as Map<String, dynamic>;
    if (data['error'] != null) throw InviteException(data['error'] as String);
    return [
      for (final r in (data['links'] as List).cast<Map<String, dynamic>>())
        OpenInviteLink(
          id: r['id'] as String,
          group: r['group'] == true,
          expiresAt: DateTime.parse(r['expires_at'] as String).toLocal(),
          mine: r['mine'] == true,
          createdByName: r['created_by_name'] as String?,
          waiting: (r['waiting'] as num?)?.toInt() ?? 0,
          joined: (r['joined'] as num?)?.toInt() ?? 0,
        ),
    ];
  }

  /// Withdraws a sent link: nobody new gets in with it; who is in stays.
  Future<void> withdrawLink(String id) async {
    final response = await invokeEdge('invite-links', body: {'action': 'revoke', 'code_id': id});
    final data = response.data as Map<String, dynamic>;
    if (data['error'] != null) throw InviteException(data['error'] as String);
  }

  /// [viaQr]: scanned in person (in at once); typed: the admins decide.
  Future<RedeemResult> redeem(String code, {required bool viaQr, String? spaceId}) async {
    final response = await invokeEdge('redeem-invite-code', body: {
      'code': code,
      'via': viaQr ? 'qr' : 'typed',
      'space_id': ?spaceId,
    });
    final data = response.data as Map<String, dynamic>;
    if (data['error'] != null) throw InviteException(data['error'] as String);
    final result = RedeemResult(
      status: data['status'] as String,
      kind: data['kind'] as String?,
      channelId: data['channel_id'] as String?,
      channelName: data['channel_name'] as String?,
      spaceId: data['space_id'] as String?,
      spaceName: data['space_name'] as String?,
      // A Frame (frame_admin, migrations/0089) -- in the album fields.
      frameName: data['frame_name'] as String?,
      spaces: [
        for (final s in (data['spaces'] as List? ?? const []).cast<Map<String, dynamic>>())
          (id: s['id'] as String, name: s['name'] as String),
      ],
    );
    // Albums, Spaces, Neuigkeiten -- whatever it changed shows at once.
    LocalChanges.saved(const SyncEvent.everything());
    return result;
  }
}
