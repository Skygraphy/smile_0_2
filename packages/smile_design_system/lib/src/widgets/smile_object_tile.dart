import 'package:flutter/material.dart';

import 'smile_fit_text.dart';

import '../theme/smile_tokens.dart';

/// Rounded square carrying an object icon (Space, Album, Frame). Square,
/// not round, so objects never look like a person's (round) avatar.
class SmileObjectIcon extends StatelessWidget {
  const SmileObjectIcon({super.key, required this.icon, this.size = 42, this.iconSize});

  final IconData icon;
  final double size;
  final double? iconSize;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(size * 0.29),
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: iconSize ?? size * 0.52, color: scheme.onSurfaceVariant),
    );
  }
}

/// The one list-row pattern for every object: leading icon or avatar,
/// name, one line of context (optionally led by a small role icon), and
/// an optional trailing widget (role badge, time, status dot, chevron).
class SmileObjectTile extends StatelessWidget {
  const SmileObjectTile({
    super.key,
    required this.leading,
    required this.title,
    this.subtitle,
    this.subtitleIcon,
    this.subtitleLead,
    this.subtitleLeadMine = false,
    this.subtitleMaxLines = 1,
    this.subtitleHighlight = false,
    this.subtitleCounts,
    this.subtitleSemantics,
    this.trailing,
    this.onTap,
    this.onLongPress,
  });

  final Widget leading;
  final String title;
  final String? subtitle;
  final IconData? subtitleIcon;

  /// A short context shown in front of the subtitle, a little brighter and
  /// set off by a dot (the album's Space: "Familie · Du: Foto", 2026-12-10).
  final String? subtitleLead;

  /// The lead names something of the viewer's own (their Space, 2026-12-10):
  /// coral icon, brighter name.
  final bool subtitleLeadMine;
  final int subtitleMaxLines;

  /// Coral context line for a state that matters right now (e.g. the album
  /// a Frame is showing: "Läuft gerade").
  final bool subtitleHighlight;

  /// Small icon + number pairs after the subtitle ("Du: [Bild] 35 [Kamera] 4",
  /// 2026-12-11) instead of the words Fotos/Videos.
  final List<(IconData, int)>? subtitleCounts;

  /// What a screen reader says for the subtitle line when [subtitleCounts]
  /// replaces words with icons ("Du: 35 Fotos, 4 Videos").
  final String? subtitleSemantics;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final subColor = subtitleHighlight ? theme.colorScheme.primary : muted;
    final sub = subtitle;
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        // Rows like WhatsApp's chat list (variant B, 2026-10-17): 76 dp with a 52 cover.
        padding: const EdgeInsets.symmetric(horizontal: SmileSpacing.l, vertical: 12),
        child: Row(
          children: [
            leading,
            const SizedBox(width: SmileSpacing.m),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  SmileFitText(
                    title,
                    style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600, fontSize: 16.5),
                  ),
                  if (sub != null && sub.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Row(
                        children: [
                          if (subtitleIcon != null) ...[
                            Icon(subtitleIcon, size: SmileIconSize.badge, color: subtitleLeadMine ? theme.colorScheme.primary : subColor),
                            const SizedBox(width: SmileSpacing.xs),
                          ],
                          Expanded(
                            child: Text.rich(
                              TextSpan(children: [
                                if (subtitleLead case final lead? when lead.isNotEmpty)
                                  TextSpan(
                                    text: '$lead · ',
                                    style: TextStyle(
                                      color: theme.colorScheme.onSurface.withValues(alpha: subtitleLeadMine ? 1 : 0.82),
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                TextSpan(text: sub),
                                for (final (i, (icon, count)) in (subtitleCounts ?? const <(IconData, int)>[]).indexed) ...[
                                  if (i > 0) const TextSpan(text: '  '),
                                  WidgetSpan(
                                    alignment: PlaceholderAlignment.middle,
                                    child: Padding(
                                      padding: const EdgeInsets.only(right: 3),
                                      child: Icon(icon, size: 15, color: subColor),
                                    ),
                                  ),
                                  TextSpan(text: '$count'),
                                ],
                              ]),
                              semanticsLabel: subtitleSemantics,
                              maxLines: subtitleMaxLines,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: subColor,
                                fontSize: 14,
                                fontWeight: subtitleHighlight ? FontWeight.w600 : null,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: SmileSpacing.s),
              trailing!,
            ],
          ],
        ),
      ),
    );
  }
}
