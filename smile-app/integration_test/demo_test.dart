// Vorführung für den Play Store (tools/testsuite, 2026-11-30), Teil am Handy.
// Kein Kapitel: baut die Familie Berger mit echten, gemeinfreien Fotos
// (CC0, tools/testsuite/demo/quellen.json, Dateien in fixtures/demo) und
// macht die Bilder für den Store-Eintrag. Der Teil am Tablet läuft
// gleichzeitig (demof_test.dart), mit Signalen pN (Handy) und fN (Tablet).
//   DEV_S26=… DEV_X200=… ./run.sh demo
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:smile_app/main.dart' as app;
import 'package:smile_app/screens/frame_live_screen.dart';
import 'package:smile_app/screens/frame_remote_screen.dart';
import 'package:smile_app/screens/frames_screen.dart';
import 'package:smile_app/screens/send_preview_screen.dart';
import 'package:smile_app/services/channel_service.dart';
import 'package:smile_app/services/frame_controls.dart';
import 'package:smile_app/services/frame_service.dart';
import 'package:smile_app/services/membership_service.dart';
import 'package:smile_app/services/object_picture_service.dart';
import 'package:smile_app/services/space_service.dart';
import 'package:smile_app/services/upload_queue.dart';
import 'package:smile_app/screens/album_info_screen.dart';
import 'package:smile_app/services/app_language.dart';

import 'support/backend.dart';
import 'support/chapter.dart';
import 'support/seed.dart';

// English store pictures: --dart-define=SMILE_DEMO_EN=true (run.sh with DEMO_EN=1).
const en = bool.fromEnvironment('SMILE_DEMO_EN');
String l(String de, String english) => en ? english : de;

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Vorführung für den Play Store', (tester) async {
    final semantics = tester.ensureSemantics();
    final c = Chapter(tester, binding, id: 'demo', title: 'Vorführung', intro: 'Bilder für den Play Store.');
    const version = String.fromEnvironment('SMILE_APP_VERSION', defaultValue: '0.0.1');
    await freshAnna(tester, c);
    unawaited(app.main());
    try {
      await signIn(c, anna);
      if (!await c.waitFor('Willkommen bei Smile', seconds: 20)) throw TestFailure('Startseite erscheint nicht');
      if (en) await AppLanguage.choose('en');
      final support = (await getApplicationSupportDirectory()).path;
      final demo = '$support/fixtures/demo';
      Future<Uint8List> bytes(String name) => File('$demo/$name.jpg').readAsBytes();

      Future<bool> eventually(FutureOr<bool> Function() test, {double seconds = 10}) async {
        final end = DateTime.now().add(Duration(milliseconds: (seconds * 1000).round()));
        while (true) {
          if (await test()) return true;
          if (DateTime.now().isAfter(end)) return false;
          await tester.pump(const Duration(milliseconds: 300));
        }
      }

      // ---------------------------------------------------------------- Leute
      Future<void> picture(String mail, String file) async =>
          TestBackend.setAvatar(mail, await File('$support/fixtures/profiles/$file').readAsBytes(), 'image/png');
      await picture(paulMail, 'mann_mittel.png');
      await TestBackend.person(lenaMail, 'Lena Huber', handle: 'lena.huber');
      await picture(lenaMail, 'frau_jung.png');
      await TestBackend.person(tomMail, 'Tom Berger', handle: 'tom.berger');
      await picture(tomMail, 'mann_jung.png');
      final paul = await TestUser.signIn(paulMail);
      final lena = await TestUser.signIn(lenaMail);
      final tom = await TestUser.signIn(tomMail);
      final annaId = await TestBackend.userId(anna);

      // ---------------------------------------------------------------- Space und Alben
      final spaceId = await SpaceService().createSpace(l('Familie Berger', 'The Bergers'));
      final pictures = ObjectPictureService();
      final spacePic = (bytes: await File('$demo/urlaub_hand_in_hand.jpg').readAsBytes(), mimeType: 'image/jpeg');
      await pictures.save(ObjectKind.space, spaceId, await pictures.uploadPicked(ObjectKind.space, spaceId, spacePic));
      final channels = ChannelService();
      final garden = await channels.createChannel(spaceId: spaceId, name: l('Garten', 'Garden'));
      final christmas = await channels.createChannel(spaceId: spaceId, name: l('Weihnachten', 'Christmas'));
      final birthdays = await channels.createChannel(spaceId: spaceId, name: l('Geburtstage', 'Birthdays'));
      final summer = await channels.createChannel(spaceId: spaceId, name: l('Sommerurlaub 2026', 'Summer holiday 2026'));
      final members = MembershipService();
      Future<void> join(TestUser who, String album) async {
        await members.inviteMember(channelId: album, userId: who.id);
        final open = await who.select('channel_membership_requests', 'select=id&status=eq.pending&channel_id=eq.$album&user_id=eq.${who.id}');
        await who.patch('channel_membership_requests', 'id=eq.${open.first['id']}', {'status': 'accepted'});
      }

      for (final album in [garden, christmas, birthdays, summer]) {
        await join(paul, album);
        await join(tom, album);
      }
      await join(lena, birthdays);
      await join(lena, christmas);

      // Lena's own Space with Wanderungen, Anna in it.
      final huber = (await lena.insert('spaces', {'name': l('Familie Huber', 'The Hubers')})).first['id'];
      final hiking = (await lena.insert('channels', {'space_id': huber, 'name': l('Wanderungen', 'Hiking')})).first['id'] as String;
      await lena.edge('invite-channel-member', {'channel_id': hiking, 'user_id': annaId});
      final annaInvite = (await TestBackend.select(
              'channel_membership_requests', 'select=id&status=eq.pending&channel_id=eq.$hiking&user_id=eq.$annaId'))
          .first['id'] as String;
      await members.decideMembershipRequest(annaInvite, accept: true);

      // ---------------------------------------------------------------- Fotos, der Reihe nach
      Future<int> count(String album) async => (await TestBackend.select('media_items', 'select=id&channel_id=eq.$album')).length;
      final ids = <String, String>{};
      Future<void> send(Object who, String album, String file, [String? caption]) async {
        if (who is TestUser) {
          final id = (await who.sendPhotos(album, [await bytes(file)])).first;
          if (caption != null) await TestBackend.patch('media_items', 'id=eq.$id', {'caption': caption});
          ids[file] = id;
        } else {
          final n = await count(album) + 1;
          await UploadQueue.instance.enqueue(album, [XFile('$demo/$file.jpg')], captions: [caption]);
          if (!await eventually(() async => await count(album) >= n, seconds: 120)) throw TestFailure('Senden von $file dauert zu lange');
          final rows = await TestBackend.select('media_items', 'select=id&channel_id=eq.$album&order=created_at.desc&limit=1');
          ids[file] = (rows.first as Map)['id'] as String;
        }
        await tester.pump(const Duration(milliseconds: 1200));
      }

      const me = 'anna';
      await send(paul, garden, 'garten_welpe', l('Darf ich vorstellen: Bruno', 'Meet Bruno'));
      await send(me, garden, 'garten_ernte', l('Die erste Ernte', 'Our first harvest'));
      await send(tom, garden, 'garten_korb');
      await send(me, christmas, 'weihnachten_plaetzchen', l('Plätzchen backen mit Oma', 'Baking cookies with Grandma'));
      await send(lena, christmas, 'weihnachten_lebkuchen');
      await send(me, christmas, 'weihnachten_sterne');
      await send(lena, hiking, 'wandern_gletscher');
      await send(lena, hiking, 'wandern_gipfel', l('Geschafft!', 'Made it!'));
      await send(lena, birthdays, 'geburtstag_torte_kerzen', l('Omas 80. Geburtstag', 'Grandma\'s 80th birthday'));
      await send(paul, birthdays, 'geburtstag_happy_birthday');
      await send(me, birthdays, 'geburtstag_torte_halten', l('Alles Gute, Oma!', 'Happy birthday, Grandma!'));
      await send(paul, summer, 'urlaub_sonnenuntergang', l('Erster Abend am Meer', 'First evening by the sea'));
      await send(me, summer, 'urlaub_familie_am_meer', l('Endlich Meer!', 'The sea at last!'));
      await send(tom, summer, 'urlaub_eis', l('Bestes Eis der Stadt', 'Best ice cream in town'));
      await send(paul, summer, 'urlaub_sandburg', l('Unsere Sandburg', 'Our sandcastle'));
      await send(me, summer, 'urlaub_hand_in_hand');
      await send(tom, summer, 'urlaub_fuesse_im_sand');
      await eventually(
          () async => (await TestBackend.select('media_items', 'select=processing_status'))
              .every((r) => (r as Map)['processing_status'] == 'ready'),
          seconds: 120);
      await pictures.setAlbumCoverPhoto(summer, ids['urlaub_familie_am_meer']!);
      await pictures.setAlbumCoverPhoto(birthdays, ids['geburtstag_torte_kerzen']!);
      await pictures.setAlbumCoverPhoto(christmas, ids['weihnachten_plaetzchen']!);
      await pictures.setAlbumCoverPhoto(garden, ids['garten_welpe']!);

      // ---------------------------------------------------------------- Frame bei Oma Hilde
      final frames = FrameService();
      final frame = await frames.createFrame(spaceId: spaceId, name: l('Oma Hilde', 'Grandma Hilde'));
      final framePic = (bytes: await File('$demo/weihnachten_winterbaum.jpg').readAsBytes(), mimeType: 'image/jpeg');
      await pictures.save(ObjectKind.frame, frame.id, await pictures.uploadPicked(ObjectKind.frame, frame.id, framePic));
      await frames.updateSettings(frameId: frame.id, changes: {
        ...FrameControlLevels.update(FrameControlLevels.preset(1)),
        'show_sender': true,
        'show_captions': true,
        'slideshow_interval_seconds': 600,
        'slow_zoom': false,
        if (en) 'language': 'en',
      });
      for (final album in [summer, birthdays, garden]) {
        await frames.assignChannel(frameId: frame.id, channelId: album);
      }
      await frames.showChannelNow(frameId: frame.id, channelId: summer);

      Future<void> frameShows(int n) async {
        await TestBackend.signal('p$n');
        await c.awaitSignal('f$n', seconds: 600);
      }

      Future<void> tapExact(String text) async {
        await c.waitFor(text, seconds: 10);
        await tester.tap(find.text(text).last, warnIfMissed: false);
        c.logTap(text);
        await c.settle();
      }

      Future<void> until(Type page, Future<void> Function() tap) async {
        for (var i = 0; i < 4 && find.byType(page).evaluate().isEmpty; i++) {
          await tap();
          for (var t = 0; t < 30 && find.byType(page).evaluate().isEmpty; t++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
        }
        if (find.byType(page).evaluate().isEmpty) throw TestFailure('Seite erscheint nicht: $page');
      }

      Future<void> home() async {
        for (var i = 0; i < 6 && find.text('Spaces').hitTestable().evaluate().isEmpty; i++) {
          await c.back();
        }
        if (find.text(l('Sommerurlaub 2026', 'Summer holiday 2026')).hitTestable().evaluate().isEmpty) await tapExact(l('Alben', 'Albums'));
        await c.waitFor(l('Sommerurlaub 2026', 'Summer holiday 2026'), seconds: 10);
      }

      // The tablet becomes the Frame by itself (demof) and says when it shows the photos.
      await c.awaitSignal('f0', seconds: 400);
      await c.waitFor(l('Sommerurlaub 2026', 'Summer holiday 2026'), seconds: 30);
      await c.hideKeyboard();
      await c.letLoad(seconds: 4);
      await c.start();

      // ================================================================ 1 Alben
      c.screen('Startseite');
      c.step('Alben', '', '');
      await c.snap();

      // ================================================================ 2 Im Album
      c.step('Im Album', '', '');
      await c.tap(l('Sommerurlaub 2026', 'Summer holiday 2026'));
      c.screen('Album');
      await c.waitFor(l('Endlich Meer!', 'The sea at last!'), seconds: 10);
      await c.letLoad(seconds: 4);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 520));
      await c.letLoad(seconds: 3);
      await c.snap();

      // ================================================================ 3 Senden mit Titel
      c.step('Senden', '', '');
      final nav = app.navigatorKey.currentState!;
      unawaited(nav.push(MaterialPageRoute(
          builder: (_) => SendPreviewScreen(
              files: [for (final f in ['urlaub_sandburg_gross', 'urlaub_eis_am_strand', 'urlaub_sonnenuntergang']) XFile('$demo/$f.jpg')],
              albumName: l('Sommerurlaub 2026', 'Summer holiday 2026')))));
      c.screen('Vorschau');
      await c.letLoad(seconds: 2);
      await tester.enterText(find.byType(TextField).last, l('Letzter Tag am Strand', 'Last day at the beach'));
      await c.hideKeyboard();
      await c.letLoad(seconds: 2);
      await c.snap();
      nav.pop();
      await c.settle();
      await home();

      // ================================================================ Frame-Bilder am Tablet
      await frames.sendCommand(frameId: frame.id, command: 'show', mediaItemId: ids['urlaub_familie_am_meer']!);
      await frameShows(1); // Diashow mit Absender und Titel
      final more = await paul.sendPhotos(summer, [await bytes('urlaub_sandburg_gross'), await bytes('urlaub_eis_am_strand')]);
      await TestBackend.patch('media_items', 'id=eq.${more.first}', {'caption': l('Noch eine Sandburg', 'Another sandcastle')});
      await frameShows(2); // 2 neue Fotos von Paul Berger
      await frames.updateSettings(frameId: frame.id, changes: {'show_clock': true});
      await frames.sendCommand(frameId: frame.id, command: 'show', mediaItemId: ids['urlaub_sonnenuntergang']!);
      await frameShows(3); // große Uhr
      await frames.updateSettings(frameId: frame.id, changes: {'show_clock': false});
      await frames.sendCommand(frameId: frame.id, command: 'show', mediaItemId: ids['urlaub_familie_am_meer']!);
      await tester.pump(const Duration(seconds: 4));

      // ================================================================ 4 Fernbedienung
      c.step('Fernbedienung', '', '');
      await until(FramesScreen, () => tapExact('Frames'));
      c.screen('Frames');
      await until(FrameRemoteScreen, () => tapExact(l('Oma Hilde', 'Grandma Hilde')));
      c.screen('Fernbedienung');
      await c.waitFor(l('Neueste 20 Fotos abspielen', 'Play the newest 20 photos'), seconds: 8);
      await c.letLoad(seconds: 3);
      await c.snap();

      // ================================================================ 5 Live
      c.step('Live', '', '');
      await tester.scrollUntilVisible(find.text(l('Live ansehen', 'Watch live')), -300, scrollable: find.byType(Scrollable).first);
      await until(FrameLiveScreen, () => tapExact(l('Live ansehen', 'Watch live')));
      c.screen('Live');
      await c.waitFor(l('~Live · vor', '~Live ·'), seconds: 30);
      await c.letLoad(seconds: 4);
      await c.snap();
      await c.back();
      await c.letLoad(seconds: 3);

      // ================================================================ Bedienstufe am Tablet
      await frames.updateSettings(frameId: frame.id, changes: FrameControlLevels.update(FrameControlLevels.preset(4)));
      // A landscape photo from another album that no other store picture shows
      // (picture 1 is the family at the sea).
      await frames.sendCommand(frameId: frame.id, command: 'show', mediaItemId: ids['geburtstag_torte_kerzen']!);
      await tester.pump(const Duration(seconds: 4));
      await frameShows(4);
      await home();

      // ================================================================ 6 Einladen
      c.step('Einladen', '', '');
      await c.tap(l('Geburtstage', 'Birthdays'));
      c.screen('Album');
      final info = find.byType(AlbumInfoScreen, skipOffstage: false);
      for (var i = 0; i < 3 && info.evaluate().isEmpty; i++) {
        await c.settle(max: const Duration(seconds: 2));
        await c.tap(l('Geburtstage', 'Birthdays'), last: true);
        for (var t = 0; t < 60 && info.evaluate().isEmpty; t++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }
      c.screen('Album-Infos');
      await c.tap(l('Person einladen', 'Invite a person'));
      c.screen('Einladen');
      await c.tap(l('QR-Code zeigen', 'Show QR code'));
      c.screen('QR-Code');
      await c.waitFor(l('Gilt 24 Stunden', 'Valid for 24 hours'), seconds: 10);
      await c.letLoad(seconds: 2);
      await c.snap();

      await TestBackend.signal('p9');
      await c.finish(appVersion: version);
    } catch (e) {
      await c.finish(appVersion: version, error: e);
      rethrow;
    } finally {
      semantics.dispose();
    }
  }, timeout: const Timeout(Duration(minutes: 40)));
}
