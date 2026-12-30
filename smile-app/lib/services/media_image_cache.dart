import 'package:flutter_cache_manager/flutter_cache_manager.dart';

/// The phone's disk cache for photos and video posters of albums
/// (2026-12-30). The default cache keeps only 200 files -- with a grid and a
/// full picture per photo that is about 100 photos across ALL albums, so an
/// album not opened for a while always had to load again (empty bubbles).
/// This one keeps 3000 files for 60 days. Keys stay `<media id>_grid` /
/// `<media id>_display`; every place that shows album media uses it.
final mediaImageCache = CacheManager(
  Config('smileMedia', stalePeriod: const Duration(days: 60), maxNrOfCacheObjects: 3000),
);
