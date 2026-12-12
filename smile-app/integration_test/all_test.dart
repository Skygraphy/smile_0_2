// Eine Test-App für alle Kapitel (2026-12-12): statt pro Kapitel eine eigene
// App zu bauen und zu installieren, steckt jedes Kapitel hier drin. Welches
// läuft, legt tools/testsuite/run.sh vor dem Start in die Datei
// files/testsuite_chapter der Test-App (z.B. "ch06f" auf dem Tablet).
import 'dart:io';

import 'ch01_test.dart' as ch01;
import 'ch02_test.dart' as ch02;
import 'ch03_test.dart' as ch03;
import 'ch04_test.dart' as ch04;
import 'ch05_test.dart' as ch05;
import 'ch06_test.dart' as ch06;
import 'ch06f_test.dart' as ch06f;
import 'ch07_test.dart' as ch07;
import 'ch07f_test.dart' as ch07f;
import 'ch08_test.dart' as ch08;
import 'ch08f_test.dart' as ch08f;
import 'ch09_test.dart' as ch09;
import 'ch10_test.dart' as ch10;
import 'ch11_test.dart' as ch11;
import 'ch12_test.dart' as ch12;
import 'ch12f_test.dart' as ch12f;
import 'ch13_test.dart' as ch13;
import 'ch13f_test.dart' as ch13f;
import 'ch14_test.dart' as ch14;
import 'ch15_test.dart' as ch15;
import 'ch16_test.dart' as ch16;
import 'ch17_test.dart' as ch17;
import 'demo_test.dart' as demo;
import 'demof_test.dart' as demof;

const _chapters = <String, void Function()>{
  'ch01': ch01.main,
  'ch02': ch02.main,
  'ch03': ch03.main,
  'ch04': ch04.main,
  'ch05': ch05.main,
  'ch06': ch06.main,
  'ch06f': ch06f.main,
  'ch07': ch07.main,
  'ch07f': ch07f.main,
  'ch08': ch08.main,
  'ch08f': ch08f.main,
  'ch09': ch09.main,
  'ch10': ch10.main,
  'ch11': ch11.main,
  'ch12': ch12.main,
  'ch12f': ch12f.main,
  'ch13': ch13.main,
  'ch13f': ch13f.main,
  'ch14': ch14.main,
  'ch15': ch15.main,
  'ch16': ch16.main,
  'ch17': ch17.main,
  'demo': demo.main,
  'demof': demof.main,
};

void main() {
  final file = File('/data/user/0/com.smile.smile_app.test/files/testsuite_chapter');
  final id = file.existsSync() ? file.readAsStringSync().trim() : '';
  final chapter = _chapters[id];
  if (chapter == null) {
    throw StateError('Kein Kapitel gewählt ("$id"): run.sh schreibt es nach files/testsuite_chapter');
  }
  chapter();
}
