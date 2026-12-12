import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:io';
import 'package:shared_preferences/shared_preferences.dart';

import 'backend.dart';

/// Records a chapter inside the test app (2026-10-20): the same steps,
/// checks, screenshots, tappable elements and states as the former adb
/// scripts, but found in the widget tree in milliseconds instead of asking
/// the phone for seconds. The app writes screenshots and steps.json itself;
/// tools/testsuite/run.sh starts it and fetches them into `out/chNN`.
class Chapter {
  Chapter(this.tester, this.binding, {required this.id, required this.title, required this.intro, this.device = 'S26'}) {
    // Animations (tap ripple, page changes) run 20x faster: the screenshots
    // show the same end state, the waiting for them shrinks to nothing.
    timeDilation = 0.05;
  }

  /// The app replaces it with its friendly one; the test framework wants the
  /// original back at the end.
  final ErrorWidgetBuilder _errorWidgetBuilder = ErrorWidget.builder;

  final WidgetTester tester;
  final IntegrationTestWidgetsFlutterBinding binding;
  final String id;
  final String title;
  final String intro;

  /// Which device the steps were recorded on (chapter 6 on: a second part
  /// runs on the Frame, tools/testsuite/merge.js puts both together by time).
  final String device;

  final _steps = <Map<String, Object?>>[];
  final _taps = <List<String>>[];
  String _screen = '';
  int _no = 0;
  Map<String, Object?> _current = {};
  List<Map<String, Object?>> _checks = [];
  Object? _stateBefore;
  ui.Image? _lastShot;

  // ------------------------------------------------------------ recording

  void screen(String name) => _screen = name;

  /// Old messages (SnackBars) gone, as they would be after a few seconds --
  /// the test is faster than a person (chapter 5).
  void clearMessages() {
    for (final m in tester.stateList<ScaffoldMessengerState>(find.byType(ScaffoldMessenger))) {
      m.clearSnackBars();
    }
  }

  /// Waits for the other device's signal (TestBackend.signal), the app
  /// running on meanwhile; a missing one stops the chapter.
  Future<void> awaitSignal(String name, {double seconds = 120}) async {
    final end = DateTime.now().add(Duration(milliseconds: (seconds * 1000).round()));
    while (!await TestBackend.hasSignal(name)) {
      if (DateTime.now().isAfter(end)) throw TestFailure('Das andere Gerät hat sich nicht gemeldet ($name)');
      await tester.pump(const Duration(milliseconds: 400));
    }
  }

  /// Pictures from the internet load in real time: before a screenshot
  /// that shows profile pictures (else their initials stand in).
  Future<void> letLoad({double seconds = 1.5}) async {
    final end = DateTime.now().add(Duration(milliseconds: (seconds * 1000).round()));
    while (DateTime.now().isBefore(end)) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  void step(String title, String doIt, String expect, {String kind = 'Hauptweg', String explain = ''}) {
    _no++;
    _current = {'title': title, 'do': doIt, 'expect': expect, 'kind': kind, 'why': explain};
    _checks = [];
    debugPrint('Schritt $_no: $title');
  }

  Future<void> check(String desc, FutureOr<bool> Function() test) async {
    bool ok;
    try {
      ok = await test();
    } catch (e) {
      ok = false;
    }
    _checks.add({'desc': desc, 'ok': ok});
    if (!ok) debugPrint('  PRÜFUNG FEHLGESCHLAGEN: $desc');
  }

  Future<void> start() async {
    _stateBefore = await state();
  }

  /// Screenshot, tappable elements and state close the step.
  Future<void> snap() async {
    await settle();
    // In an album the floating date only shows while scrolling; the picture
    // shows the album at rest, as one sees it after scrolling (find 23).
    if (_screen == 'Album' || _screen == 'Album (leer)' || _screen.startsWith('Auswahl') || _screen == 'Ausgeblendete') {
      final end = DateTime.now().add(const Duration(milliseconds: 1900));
      while (DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await settle();
    }
    final img = await _grab();
    _lastShot = img;
    final file = File('${(await outDir()).path}/${_no.toString().padLeft(2, '0')}.png');
    // PNG and server state at the same time: both just wait.
    final results = await Future.wait([
      img.toByteData(format: ui.ImageByteFormat.png).then((png) => file.writeAsBytes(png!.buffer.asUint8List())),
      state(),
    ]);
    final after = results[1] as Map<String, Object?>;
    _steps.add({
      'no': _no,
      ..._current,
      'device': device,
      'at': DateTime.now().millisecondsSinceEpoch,
      'image': '${_no.toString().padLeft(2, '0')}.png',
      'checks': _checks,
      'screen': _screen,
      'elements': elements(),
      'stateBefore': _stateBefore,
      'stateAfter': after,
    });
    _stateBefore = after;
  }

  /// Where the chapter's results go on the phone; the PC fetches them
  /// (tools/testsuite/run.sh) once done.done or failed.txt is there.
  Future<Directory> outDir() async {
    final dir = Directory('${(await getExternalStorageDirectory())!.path}/testsuite_out/$id');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// Writes steps.json and taps.tsv, then the signal for the PC.
  Future<void> finish({required String appVersion, Object? error}) async {
    // The test framework checks these are back to normal.
    timeDilation = 1.0;
    ErrorWidget.builder = _errorWidgetBuilder;
    final dir = await outDir();
    await File('${dir.path}/steps.json').writeAsString(const JsonEncoder.withIndent(' ').convert(
        {'id': id, 'title': title, 'intro': intro, 'appVersion': appVersion, 'ranAt': DateTime.now().toIso8601String(), 'steps': _steps}));
    await File('${dir.path}/taps.tsv').writeAsString('${_taps.map((t) => t.join('\t')).join('\n')}\n');
    if (error != null) await File('${dir.path}/failed.txt').writeAsString('Schritt $_no (${_current['title']}): $error');
    await File('${dir.path}/done.done').writeAsString('ok');
  }

  /// The screen as the app draws it (straight from its layer: no driver,
  /// no flicker).
  Future<ui.Image> _grab() async {
    await tester.pump();
    final view = tester.binding.renderViews.first;
    final layer = view.debugLayer! as OffsetLayer;
    // The root layer already scales to physical pixels: bounds in physical
    // pixels, no second scaling.
    return layer.toImage(Offset.zero & (view.size * tester.view.devicePixelRatio), pixelRatio: 1);
  }

  // ------------------------------------------------------------ state

  /// Server (testsuite_state) and what the app keeps on the phone, with
  /// user ids replaced so runs compare.
  Future<Map<String, Object?>> state() async {
    final server = await TestBackend.state();
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final phone = <String, Object?>{};
    for (final k in prefs.getKeys().toList()..sort()) {
      final key = k.replaceAll(RegExp(r'[0-9a-f]{8}-[0-9a-f-]{27}'), '<person>');
      final v = prefs.get(k);
      if (key.contains('auth-token')) {
        phone['angemeldet'] = true;
      } else if (key.startsWith('albums_cache')) {
        // A cache the app fills in the background, a moment earlier or
        // later: no context, it would only make steps look changed.
        continue;
      } else {
        var text = v is List ? v.join(',') : '$v';
        // Today's date (e.g. the day of the last tip) only as "heute": the
        // context must not change just because a run is on another day.
        if (text == DateTime.now().toIso8601String().substring(0, 10)) text = 'heute';
        // Long values (e.g. the upload queue's picture data) only by size:
        // they say nothing about the context and would bloat every review.
        phone[key] = text.length > 200 ? '${text.length} Zeichen' : text;
      }
    }
    phone.putIfAbsent('angemeldet', () => false);
    // The Frame's own part under its own name (merge.js keeps both).
    return {
      'server': server,
      device == 'S26' ? 'handy' : 'frame': Map.fromEntries(phone.entries.toList()..sort((a, b) => a.key.compareTo(b.key))),
    };
  }

  // ------------------------------------------------------------ the screen

  /// Every element a user can tap right now, by its label (the coverage map).
  List<String> elements() {
    final out = <String>[];
    void visit(SemanticsNode n) {
      final d = n.getSemanticsData();
      if (d.hasAction(SemanticsAction.tap) && !n.isInvisible) {
        var label = d.label.replaceAll('\n', ' · ').trim();
        if (d.flagsCollection.isTextField) label = 'Eingabefeld${d.hint.isNotEmpty ? ': ${d.hint}' : (label.isNotEmpty ? ': $label' : '')}';
        if (RegExp(r'^[0-9 ·]+$').hasMatch(label)) label = 'Code-Kästchen';
        if (label.isNotEmpty && !out.contains(label)) out.add(label);
      }
      n.visitChildren((c) {
        visit(c);
        return true;
      });
    }

    final root = tester.binding.rootPipelineOwner.semanticsOwner?.rootSemanticsNode ??
        RendererBinding.instance.renderViews.first.owner?.semanticsOwner?.rootSemanticsNode;
    if (root != null) visit(root);
    return out;
  }

  /// Frames until nothing moves any more (at most [max]); never hangs on a
  /// spinner.
  void _slow(String what, Stopwatch sw) {
    if (sw.elapsedMilliseconds > 300) debugPrint('  langsam: $what ${sw.elapsedMilliseconds} ms');
  }

  Future<void> settle({Duration max = const Duration(seconds: 3)}) async {
    final sw = Stopwatch()..start();
    final end = DateTime.now().add(max);
    await tester.pump(const Duration(milliseconds: 50));
    while (DateTime.now().isBefore(end)) {
      if (!tester.binding.hasScheduledFrame) break;
      await tester.pump(const Duration(milliseconds: 50));
    }
    _slow('settle', sw);
  }

  /// Something with this text, label or tooltip (prefix; '~' = contains).
  Finder find_(String what) {
    final contains = what.startsWith('~');
    final w = contains ? what.substring(1) : what;
    bool match(String? s) => s != null && (contains ? s.contains(w) : s.startsWith(w));
    return find.byWidgetPredicate((widget) {
      if (widget is Text) return match(widget.data ?? widget.textSpan?.toPlainText());
      if (widget is EditableText) return match(widget.controller.text);
      if (widget is Tooltip) return match(widget.message);
      if (widget is Semantics) return match(widget.properties.label);
      return false;
    }, skipOffstage: true);
  }

  /// The position of the switch next to [label] (the nearest one around
  /// it, e.g. in the same row), or null if there is none (2026-12-12:
  /// "Ton bei Videos" shows its state as a switch, not as words).
  bool? switchBy(String label) {
    final hits = find_(label).hitTestable().evaluate();
    if (hits.isEmpty) return null;
    bool? value;
    hits.last.visitAncestorElements((ancestor) {
      final found = find
          .descendant(of: find.byElementPredicate((e) => identical(e, ancestor)), matching: find.byType(Switch))
          .evaluate();
      if (found.isEmpty) return true;
      value = (found.first.widget as Switch).value;
      return false;
    });
    return value;
  }

  /// Waits until the switch next to [label] shows [on].
  Future<bool> switchShows(String label, bool on, {double seconds = 5}) async {
    for (var i = 0; i < seconds * 10; i++) {
      if (switchBy(label) == on) return true;
      await tester.pump(const Duration(milliseconds: 100));
    }
    return false;
  }

  /// The text [what] is on screen and shown in full, not cut off with "…"
  /// (0.0.13: subtitles next to buttons wrap into a second line).
  bool fullyShown(String what) {
    final f = find.text(what);
    if (f.evaluate().isEmpty) return false;
    return f.evaluate().every((e) {
      final r = e.renderObject;
      return r is RenderParagraph && !r.didExceedMaxLines;
    });
  }

  /// Waits until it is there (real time: the network answers meanwhile).
  Future<bool> waitFor(String what, {double seconds = 10}) async {
    final sw = Stopwatch()..start();
    try {
      return await _waitFor(what, seconds);
    } finally {
      _slow('waitFor $what', sw);
    }
  }

  Future<bool> _waitFor(String what, double seconds) async {
    final end = DateTime.now().add(Duration(milliseconds: (seconds * 1000).round()));
    while (true) {
      await tester.pump(const Duration(milliseconds: 60));
      if (find_(what).evaluate().isNotEmpty) return true;
      if (DateTime.now().isAfter(end)) return false;
    }
  }

  /// Wipes over the screen (up, or down with [up] false) until [what] can
  /// be tapped: works on pages with several scrollables underneath (the
  /// Space page lies over the start page's list).
  Future<bool> dragTo(String what, {bool up = true, int max = 14}) async {
    await waitFor(what, seconds: 2);
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    for (var i = 0; i < max && find_(what).hitTestable().evaluate().isEmpty; i++) {
      await tester.dragFrom(Offset(size.width / 2, size.height * (up ? 0.7 : 0.3)), Offset(0, (up ? -1 : 1) * size.height * 0.3));
      await settle();
    }
    return find_(what).hitTestable().evaluate().isNotEmpty;
  }

  /// [what] is on screen and not faded out: a text inside a fully
  /// transparent AnimatedOpacity/Opacity/FadeTransition does not count (the
  /// Frame keeps its "Angehalten"/"Läuft weiter" sign in the tree, invisible).
  bool visibleNow(String what) {
    for (final element in find_(what).evaluate()) {
      var hidden = false;
      element.visitAncestorElements((a) {
        final w = a.widget;
        if ((w is AnimatedOpacity && w.opacity == 0) ||
            (w is Opacity && w.opacity == 0) ||
            (w is FadeTransition && w.opacity.value < 0.05)) {
          hidden = true;
          return false;
        }
        return true;
      });
      if (!hidden) return true;
    }
    return false;
  }

  /// [what] becomes visible (see [visibleNow]) within [seconds].
  Future<bool> showsUp(String what, {double seconds = 5}) async {
    final end = DateTime.now().add(Duration(milliseconds: (seconds * 1000).round()));
    while (DateTime.now().isBefore(end)) {
      if (visibleNow(what)) return true;
      await tester.pump(const Duration(milliseconds: 100));
    }
    return visibleNow(what);
  }

  /// [what] does not become visible for [seconds] (see [visibleNow]).
  Future<bool> neverShows(String what, {double seconds = 5}) async {
    final end = DateTime.now().add(Duration(milliseconds: (seconds * 1000).round()));
    while (DateTime.now().isBefore(end)) {
      await tester.pump(const Duration(milliseconds: 200));
      if (visibleNow(what)) return false;
    }
    return true;
  }

  /// [what] does not show up for [seconds] (for things that must stay away).
  Future<bool> never(String what, {double seconds = 15}) async {
    final end = DateTime.now().add(Duration(milliseconds: (seconds * 1000).round()));
    while (DateTime.now().isBefore(end)) {
      await tester.pump(const Duration(milliseconds: 300));
      if (find_(what).evaluate().isNotEmpty) return false;
    }
    return true;
  }

  Future<bool> gone(String what, {double seconds = 5}) async {
    final sw = Stopwatch()..start();
    try {
      return await _gone(what, seconds);
    } finally {
      _slow('gone $what', sw);
    }
  }

  Future<bool> _gone(String what, double seconds) async {
    final end = DateTime.now().add(Duration(milliseconds: (seconds * 1000).round()));
    while (true) {
      await tester.pump(const Duration(milliseconds: 60));
      if (find_(what).evaluate().isEmpty) return true;
      if (DateTime.now().isAfter(end)) return false;
    }
  }

  /// Taps it (the last match with [last], e.g. a dialog button over a row
  /// of the same name); stops the chapter if it isn't there.
  Future<void> tap(String what, {double seconds = 10, bool last = false, bool twice = false}) async {
    if (!await waitFor(what, seconds: seconds)) throw TestFailure('Nicht gefunden: $what');
    final f = last ? find_(what).last : find_(what).first;
    await _scrollIntoView(f);
    await tester.tap(f, warnIfMissed: false);
    if (twice) await tester.tap(f, warnIfMissed: false);
    _taps.add([_screen, what.replaceFirst('~', '')]);
    await settle();
  }

  /// A target below or above the screen edge (a tablet, a longer page) is
  /// scrolled just far enough in first (2026-12-12); one already on screen
  /// stays where it is, so the pictures don't shift.
  Future<void> _scrollIntoView(Finder f) async {
    final element = f.evaluate().first;
    final box = element.renderObject;
    if (box is! RenderBox || !box.hasSize) return;
    final view = tester.view;
    final height = view.physicalSize.height / view.devicePixelRatio;
    final center = box.localToGlobal(box.size.center(Offset.zero)).dy;
    if (center >= 0 && center <= height) return;
    if (Scrollable.maybeOf(element) == null) return;
    await Scrollable.ensureVisible(element,
        alignmentPolicy: center > height
            ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
            : ScrollPositionAlignmentPolicy.keepVisibleAtStart);
    await settle();
  }

  /// A tap on a spot (screen coordinates in logical pixels), logged under [label].
  Future<void> tapAt(Offset at, String label) async {
    await tester.tapAt(at);
    _taps.add([_screen, label]);
    await settle();
  }

  /// Logs a tap done directly with the tester (coverage map).
  void logTap(String label) => _taps.add([_screen, label]);

  Future<void> back() async {
    await tester.binding.handlePopRoute();
    _taps.add([_screen, 'Zurück']);
    await settle();
  }

  /// Types into the field labelled [label] ('' = the only or last field) and
  /// checks the text arrived there.
  Future<void> typeInto(String label, String text, {String? logAs}) async {
    final field = find.byWidgetPredicate((w) {
      if (w is! TextField) return false;
      if (label.isEmpty) return true;
      final d = w.decoration;
      return (d?.labelText ?? d?.hintText ?? d?.label?.toString() ?? '').startsWith(label);
    });
    if (!await _waitFinder(field)) throw TestFailure('Eingabefeld nicht gefunden: $label');
    final target = field.last;
    // Tap it first, as a person would: after hideKeyboard the field has no
    // input connection, and enterText alone then goes nowhere.
    await tester.tap(target, warnIfMissed: false);
    await settle();
    await tester.enterText(target, text);
    // Checked at once: a code field sends itself off and empties afterwards.
    final controller = tester.widget<TextField>(target).controller;
    if (controller != null && !controller.text.contains(text)) {
      throw TestFailure('Text kam nicht im Feld $label an: ${controller.text}');
    }
    _taps.add([_screen, logAs ?? 'Eingabefeld${label.isEmpty ? '' : ': $label'}']);
    await settle();
  }

  Future<bool> _waitFinder(Finder f, {double seconds = 10}) async {
    final end = DateTime.now().add(Duration(milliseconds: (seconds * 1000).round()));
    while (true) {
      await tester.pump(const Duration(milliseconds: 60));
      if (f.evaluate().isNotEmpty) return true;
      if (DateTime.now().isAfter(end)) return false;
    }
  }

  /// Closes the keyboard (as a user would before looking).
  Future<void> hideKeyboard() async {
    FocusManager.instance.primaryFocus?.unfocus();
    await settle();
    // The screen only looks right once the keyboard is really gone (the
    // login hides its big S while it is open).
    final end = DateTime.now().add(const Duration(seconds: 2));
    while (tester.binding.platformDispatcher.views.first.viewInsets.bottom > 0 && DateTime.now().isBefore(end)) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await settle();
  }

  /// The colour at [x],[y] (physical pixels) of the last screenshot is close
  /// to [hex] (each channel within 40).
  Future<bool> colorNear(int x, int y, String hex) async {
    final img = _lastShot;
    if (img == null) return false;
    final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) return false;
    final i = (y * img.width + x) * 4;
    final want = [for (var k = 1; k < 7; k += 2) int.parse(hex.substring(k, k + 2), radix: 16)];
    return [data.getUint8(i), data.getUint8(i + 1), data.getUint8(i + 2)]
        .asMap()
        .entries
        .every((e) => (e.value - want[e.key]).abs() <= 40);
  }

  /// The colour inside the [index]th widget of type [type] (e.g. 'SmileAvatar'),
  /// at [fx],[fy] as fractions of its size, is close to [hex]. Follows the
  /// layout instead of fixed pixels.
  /// Waits up to [seconds] for it: a loaded picture appears a moment later.
  Future<bool> colorIn(String type, String hex,
      {double fx = 0.2, double fy = 0.3, int index = 0, double seconds = 8}) async {
    final f = find.byWidgetPredicate((w) => w.runtimeType.toString() == type);
    final end = DateTime.now().add(Duration(milliseconds: (seconds * 1000).round()));
    while (true) {
      await look();
      if (f.evaluate().length > index) {
        final r = tester.getRect(f.at(index));
        final dpr = tester.view.devicePixelRatio;
        if (await colorNear(((r.left + r.width * fx) * dpr).round(), ((r.top + r.height * fy) * dpr).round(), hex)) {
          return true;
        }
      }
      if (DateTime.now().isAfter(end)) return false;
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  /// Takes a screenshot only to look at it (for [colorNear] before the step's snap).
  Future<void> look() async {
    await settle();
    _lastShot = await _grab();
  }

}
