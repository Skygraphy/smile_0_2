// Vorführung für den Play Store, Teil am Tablet (X200). Läuft gleichzeitig
// mit demo_test.dart: wird selbst zum Frame Oma Hilde und macht nach jedem
// Signal des Handys (pN) sein Bild, dann antwortet es (fN).
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:smile_app/frame/frame.dart' as frame;
import 'package:smile_app/main.dart' as app;

import 'support/backend.dart';
import 'support/chapter.dart';

const en = bool.fromEnvironment('SMILE_DEMO_EN');
String l(String de, String english) => en ? english : de;

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Vorführung (Tablet)', (tester) async {
    final semantics = tester.ensureSemantics();
    final c = Chapter(tester, binding, id: 'demof', title: 'Vorführung (Tablet)', intro: '', device: 'X200');
    const version = String.fromEnvironment('SMILE_APP_VERSION', defaultValue: '0.0.1');

    Future<bool> eventually(FutureOr<bool> Function() test, {double seconds = 10}) async {
      final end = DateTime.now().add(Duration(milliseconds: (seconds * 1000).round()));
      while (true) {
        try {
          if (await test()) return true;
        } catch (_) {}
        if (DateTime.now().isAfter(end)) return false;
        await tester.pump(const Duration(milliseconds: 500));
      }
    }

    unawaited(app.main());
    try {
      if (!await eventually(() async => (await TestBackend.select('frames', 'select=id')).isEmpty, seconds: 180)) {
        throw TestFailure('Der Server wurde nicht zurückgesetzt');
      }
      String? code;
      await eventually(() async {
        final rows = await TestBackend.select('frames', 'select=pairing_code&name=eq.${l('Oma Hilde', 'Grandma Hilde')}');
        code = rows.isEmpty ? null : (rows.first as Map)['pairing_code'] as String?;
        return code != null;
      }, seconds: 900);
      if (code == null) throw TestFailure('Anna hat keinen Frame angelegt');
      await c.waitFor('Dieses Gerät als Frame verwenden', seconds: 30);
      await frame.becomeFrame(code!);
      c.screen('Frame: Diashow');
      if (!await eventually(() => c.find_(l('~Sommerurlaub 2026', '~Summer holiday 2026')).evaluate().isNotEmpty, seconds: 120)) {
        throw TestFailure('Der Frame zeigt keine Fotos');
      }
      await c.letLoad(seconds: 3);
      await c.start();
      await TestBackend.signal('f0');

      final size = tester.view.physicalSize / tester.view.devicePixelRatio;
      final center = Offset(size.width / 2, size.height / 2);

      Future<void> shot(int n, String title, {Future<void> Function()? before, Future<void> Function()? then}) async {
        await c.awaitSignal('p$n', seconds: 900);
        c.clearMessages();
        c.step(title, '', '');
        await c.letLoad(seconds: 5);
        await before?.call();
        await c.snap();
        await then?.call();
        await TestBackend.signal('f$n');
      }

      await shot(1, 'Diashow mit Absender und Titel');
      await shot(2, 'Neue Fotos', before: () async {
        if (!await eventually(() => c.find_(l('~neue Fotos', '~new photos')).evaluate().isNotEmpty, seconds: 60)) {
          throw TestFailure('Kein Hinweis auf neue Fotos');
        }
        await c.letLoad(seconds: 2);
      }, then: () async {
        await tester.tapAt(center);
        await c.letLoad(seconds: 2);
      });
      await shot(3, 'Große Uhr');
      await shot(4, 'Bedienstufe Komfort', before: () async {
        for (var i = 0; i < 20 && c.find_(l('Übersicht', 'Overview')).hitTestable().evaluate().isEmpty; i++) {
          await tester.longPressAt(center);
          await c.letLoad(seconds: 1.5);
        }
      });
      await c.awaitSignal('p9', seconds: 900);
      await c.finish(appVersion: version);
    } catch (e) {
      await c.finish(appVersion: version, error: e);
      rethrow;
    } finally {
      semantics.dispose();
    }
  }, timeout: const Timeout(Duration(minutes: 40)));
}
