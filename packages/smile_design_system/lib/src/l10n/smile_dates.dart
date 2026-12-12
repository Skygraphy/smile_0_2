import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

import 'smile_texts.dart';

/// One date style for the whole app (2026-12-12), like WhatsApp:
/// "14:05" today, "Gestern", "Mittwoch" within the week, "30. Nov." this
/// year, "30. Nov. 2025" before. Album list, Neuigkeiten and Papierkorb.
String smileWhen(BuildContext context, DateTime time) {
  final t = SmileTexts.of(context);
  final language = Localizations.localeOf(context).toLanguageTag();
  final local = time.toLocal();
  final now = DateTime.now();
  final days = DateTime.utc(now.year, now.month, now.day).difference(DateTime.utc(local.year, local.month, local.day)).inDays;
  if (days <= 0) return DateFormat.Hm(language).format(local);
  if (days == 1) return t.dateYesterday;
  if (days < 7) return DateFormat.EEEE(language).format(local);
  if (local.year == now.year) return DateFormat.MMMd(language).format(local);
  return DateFormat.yMMMd(language).format(local);
}

/// A deadline always with its year: "11. Jan. 2027" / "Jan 11, 2027".
String smileDeadline(BuildContext context, DateTime time) {
  final language = Localizations.localeOf(context).toLanguageTag();
  return DateFormat.yMMMd(language).format(time.toLocal());
}
