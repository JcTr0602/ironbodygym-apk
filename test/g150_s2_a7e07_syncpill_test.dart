// 1.50 A7e-07: SyncPill retirada; SyncBanner sigue por lotes GC-2.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('lib no define ni usa SyncPill; SyncBanner sigue definida', () {
    final w = File('lib/ui/widgets.dart').readAsStringSync();
    expect(w, isNot(contains('class SyncPill')));
    expect(w, contains('class SyncBanner'));
    expect(w, contains('class IconoSyncCabecera'));
    // Ningún uso vivo del constructor en lib/ (el patrón
    // se arma sin el literal para no contar como uso).
    final patron = RegExp(r'\bSync' 'Pill' r'\s*\(');
    for (final f in Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))) {
      expect(patron.hasMatch(f.readAsStringSync()), isFalse,
          reason: f.path);
    }
  });
}
