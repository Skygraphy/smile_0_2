import 'package:flutter/material.dart';
import 'package:smile_design_system/smile_design_system.dart';

import '../main.dart' show supabase;
import '../services/media_export.dart';
import '../widgets/report_media_sheet.dart';
import '../services/media_service.dart';
import '../services/tips.dart';
import '../services/tip_cards.dart';
import 'photo_viewer_screen.dart';
import 'video_player_screen.dart';

/// Full screen, swiping through the album like WhatsApp (2026-10-28): left
/// to the next newer photo or video, right to the older one. Only the
/// picture moves -- the bar with its buttons stays and acts on the one
/// shown (Ernst). A zoomed photo pans instead of turning the page; a video
/// plays only while it is shown.
class MediaPagerScreen extends StatefulWidget {
  const MediaPagerScreen({
    super.key,
    required this.items,
    required this.initialIndex,
    required this.isFavorite,
    this.onFavorite,
    this.onShowOnFrame,
    required this.canEditCaption,
    required this.onEditCaption,
    this.onDelete,
  });

  /// Oldest first, as in the album.
  final List<MediaItem> items;
  final int initialIndex;

  /// A Lieblingsbild of a Frame already (the heart filled).
  final bool Function(MediaItem item) isFavorite;

  /// Marks or takes back; whether it is one afterwards (null: unchanged).
  /// Null when the album runs on no Frame of the caller.
  final Future<bool?> Function(MediaItem item)? onFavorite;
  final void Function(MediaItem item)? onShowOnFrame;
  final bool Function(MediaItem item) canEditCaption;

  /// The new title ('' = removed), null when nothing changed.
  final Future<String?> Function(MediaItem item, String? current) onEditCaption;

  /// Asks as in the album -- for everyone or for me (2026-11-15, Ernst);
  /// whether it is gone. The next photo shows then, after the last one
  /// the album.
  final Future<bool> Function(MediaItem item)? onDelete;

  @override
  State<MediaPagerScreen> createState() => _MediaPagerScreenState();
}

class _MediaPagerScreenState extends State<MediaPagerScreen> {
  @override
  void initState() {
    super.initState();
    // "Wusstest du?" (2026-10-29).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Tips.offerCard(context, TipPage.viewer);
      // The viewer's own tips, pointing at its buttons (they moved here with
      // swiping, 2026-10-28; Fund 50: they never showed since).
      Tips.offerFirst(context, [
        if (widget.canEditCaption(_current)) (TipId.captionLater, _captionKey),
        if (widget.onFavorite != null) (TipId.favoriteHeart, _heartKey),
      ]);
    });
  }

  final _captionKey = GlobalKey();
  final _heartKey = GlobalKey();

  late final _controller = PageController(initialPage: widget.initialIndex);
  late final List<MediaItem> _items = List.of(widget.items);
  late int _index = widget.initialIndex;
  bool _zoomed = false;

  /// Changed here meanwhile: hearts and titles, by media id.
  final Map<String, bool> _favorites = {};
  final Map<String, String?> _captions = {};

  MediaItem get _current => _items[_index];

  bool _favoriteOf(MediaItem item) => _favorites[item.id] ?? widget.isFavorite(item);

  String? _captionOf(MediaItem item) => _captions.containsKey(item.id) ? _captions[item.id] : item.caption;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _shareOut(MediaItem item) async {
    final t = SmileTexts.of(context);
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(SnackBar(content: Text(t.preparing), duration: const Duration(seconds: 2)));
    final ok = await MediaExport.share([item]);
    messenger.hideCurrentSnackBar();
    if (!ok) messenger.showSnackBar(SnackBar(content: Text(t.shareFailed)));
  }

  Future<void> _delete(MediaItem item) async {
    final gone = await widget.onDelete!(item);
    if (!gone || !mounted) return;
    if (_items.length == 1) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _items.removeAt(_index);
      // The newer one moves into its place; after the newest, the one before.
      if (_index >= _items.length) _index = _items.length - 1;
      _zoomed = false;
    });
    if (_controller.hasClients) _controller.jumpToPage(_index);
  }

  Future<void> _save(MediaItem item) async {
    final t = SmileTexts.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final saved = await MediaExport.saveToGallery([item]);
    messenger.showSnackBar(SnackBar(content: Text(saved == 1 ? t.savedOne : t.saveFailed)));
  }

  /// Only someone else's photo or video can be reported (never one's own).
  bool _canReport(MediaItem item) {
    final me = supabase.auth.currentUser?.id;
    return me != null && item.senderId != me;
  }

  Widget _actionBar(SmileTexts t, MediaItem item, bool favorite) {
    Widget action({Key? key, required IconData icon, Color? color, required String label, required String tooltip, required VoidCallback onTap}) =>
        Expanded(
          child: InkWell(
            key: key,
            onTap: onTap,
            child: Tooltip(
              message: tooltip,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: SmileSpacing.s),
                child: Column(
                  children: [
                    Icon(icon, color: color ?? Colors.white),
                    const SizedBox(height: 4),
                    Text(
                      label,
                      // Two lines (Ernst 2026-11-29): "Am Frame zeigen" was cut to "Am Frame …".
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 12, height: 1.2),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
    final children = <Widget>[
      if (widget.onFavorite != null)
        action(
          key: _heartKey,
          icon: favorite ? SmileIcons.heartFilled : SmileIcons.heart,
          color: favorite ? SmileTheme.primary : null,
          label: t.viewerFavorite,
          tooltip: t.favoriteFor,
          onTap: () async {
            Tips.markUsed(TipId.favoriteHeart);
            final now = await widget.onFavorite!(item);
            if (now != null && mounted) setState(() => _favorites[item.id] = now);
          },
        ),
      if (widget.onShowOnFrame != null)
        action(icon: SmileIcons.frame, label: t.viewerOnFrame, tooltip: t.showOnFrameNow, onTap: () => widget.onShowOnFrame!(item)),
      if (widget.canEditCaption(item))
        action(
          key: _captionKey,
          icon: SmileIcons.caption,
          label: t.captionShort,
          tooltip: t.captionEdit,
          onTap: () async {
            Tips.markUsed(TipId.captionLater);
            final now = await widget.onEditCaption(item, _captionOf(item));
            if (now != null && mounted) setState(() => _captions[item.id] = now.isEmpty ? null : now);
          },
        ),
      if (widget.onDelete != null) action(icon: SmileIcons.delete, label: t.actionDelete, tooltip: t.actionDelete, onTap: () => _delete(item)),
      // Out of Smile (2026-11-05): share on, or into the gallery -- always last.
      // Melden (2026-12-07): someone else's photo or video, set apart at the bottom.
      if (MediaExport.canExport(item) || _canReport(item))
        Expanded(
          child: PopupMenuButton<VoidCallback>(
            tooltip: t.moreOptions,
            onSelected: (action) => action(),
            itemBuilder: (context) => [
              if (MediaExport.canExport(item)) ...[
              PopupMenuItem(
                value: () => _shareOut(item),
                child: Row(children: [const Icon(SmileIcons.forward, size: 20), const SizedBox(width: SmileSpacing.m), Text(t.shareOutMenu)]),
              ),
              PopupMenuItem(
                value: () => _save(item),
                child: Row(children: [const Icon(SmileIcons.saveToPhone, size: 20), const SizedBox(width: SmileSpacing.m), Text(t.saveToPhone)]),
              ),
              ],
              if (_canReport(item)) ...[
                if (MediaExport.canExport(item)) const PopupMenuDivider(),
                PopupMenuItem(
                  value: () => ReportMediaSheet.show(context, item),
                  child: Row(children: [
                    const Icon(SmileIcons.report, size: 20),
                    const SizedBox(width: SmileSpacing.m),
                    Text(item.mediaType == 'video' ? t.reportVideo : t.reportPhoto),
                  ]),
                ),
              ],
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: SmileSpacing.s),
              child: Column(
                children: [
                  const Icon(SmileIcons.more, color: Colors.white),
                  const SizedBox(height: 4),
                  Text(t.viewerMore, style: const TextStyle(color: Colors.white, fontSize: 12, height: 1.2)),
                ],
              ),
            ),
          ),
        ),
    ];
    if (children.isEmpty) return const SizedBox.shrink();
    return Material(
      color: Colors.black,
      // Icons on one line even when a label takes two lines (Ernst 2026-11-30).
      child: SafeArea(top: false, child: IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: children))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = SmileTexts.of(context);
    final item = _current;
    final favorite = _favoriteOf(item);
    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.black38,
        foregroundColor: Colors.white,
        leading: IconButton(icon: const Icon(SmileIcons.back), onPressed: () => Navigator.of(context).pop()),
      ),
      // The actions with words, at the bottom (2026-11-26, Ernst: the
      // app has to be clear to people who do not know it): five bare
      // symbols at the top said nothing.
      bottomNavigationBar: _actionBar(t, item, favorite),
      // Variant C (Ernst 2026-10-28): a black gap between the pictures, and
      // the leaving one shrinks a little and fades, the coming one grows in
      // -- soft between upright and landscape photos.
      body: LayoutBuilder(
        builder: (context, box) => ClipRect(
          child: OverflowBox(
            alignment: Alignment.centerLeft,
            minWidth: box.maxWidth + _gap,
            maxWidth: box.maxWidth + _gap,
            child: PageView.builder(
              controller: _controller,
              physics: _zoomed ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(),
              itemCount: _items.length,
              onPageChanged: (i) => setState(() {
                _index = i;
                _zoomed = false;
              }),
              itemBuilder: (context, i) => Padding(
                padding: const EdgeInsets.only(right: _gap),
                child: AnimatedBuilder(
                  animation: _controller,
                  builder: (context, child) {
                    final position = _controller.hasClients && _controller.position.haveDimensions
                        ? _controller.page ?? _index.toDouble()
                        : _index.toDouble();
                    final away = (i - position).abs().clamp(0.0, 1.0);
                    return Opacity(
                      opacity: 1 - 0.8 * away,
                      child: Transform.scale(scale: 1 - 0.1 * away, child: child),
                    );
                  },
                  child: _page(i),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static const _gap = 24.0;

  Widget _page(int i) {
    final page = _items[i];
    return page.isVideo
        ? VideoPlayerScreen(
            key: ValueKey(page.id),
            mediaId: page.id,
            url: page.displayUrl,
            caption: _captionOf(page),
            active: i == _index,
            bare: true,
          )
        : PhotoViewerScreen(
            key: ValueKey(page.id),
            item: page,
            caption: _captionOf(page),
            bare: true,
            onZoom: (zoomed) {
              if (i == _index && zoomed != _zoomed) setState(() => _zoomed = zoomed);
            },
          );
  }
}
