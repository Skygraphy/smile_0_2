/// The Frame's control levels (decided 2026-10-14, migrations/0075): each
/// level is just a preset of the switches below. A switch changed one by one
/// that matches no level makes "Eigene Auswahl" (control_level null).
class FrameControlLevels {
  FrameControlLevels._();

  /// In the order the app lists them.
  static const keys = [
    'easy_stop', 'next', 'back', 'pause', 'newest', 'zoom', 'favorite', 'favorites', 'overview', 'album', 'duration', 'sound_all', 'captions', 'playback', //
  ];

  static const _onFrom = {
    // Easy Stopping (migrations/0095): on every level, even Oma manages it.
    'easy_stop': 1,
    'next': 2,
    'pause': 2,
    // Back on level 2 too (Ernst 2026-12-28).
    'back': 2,
    'newest': 3,
    // Zooming with two fingers on the Frame (2026-12-28, migrations/0125).
    'zoom': 3,
    // Lieblingsbilder (migrations/0076).
    'favorite': 3,
    'favorites': 3,
    // Ton for all videos from the Frame's sound button (2026-11-19, migrations/0108).
    'sound_all': 3,
    'overview': 4,
    'album': 4,
    'duration': 4,
    // The "Titel" button (migrations/0084).
    'captions': 4,
    'playback': 5,
  };

  static Map<String, bool> preset(int level) => {for (final key in keys) key: level >= _onFrom[key]!};

  /// The level these switches are exactly, or null ("Eigene Auswahl").
  static int? levelOf(Map<String, bool> controls) {
    for (var level = 1; level <= 5; level++) {
      final p = preset(level);
      if (keys.every((k) => (controls[k] ?? false) == p[k])) return level;
    }
    return null;
  }

  /// The row update for these switches: level, switches, and the older
  /// album-switch column kept in step.
  static Map<String, dynamic> update(Map<String, bool> controls) => {
        'controls': controls,
        'control_level': levelOf(controls),
        'channel_switch_enabled': controls['album'] ?? false,
        // The Frame reads its own column (migrations/0094).
        'easy_stop': controls['easy_stop'] ?? true,
      };
}
