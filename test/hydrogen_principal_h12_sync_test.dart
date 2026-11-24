/// 1.39 (Hydrogen H-12): la adjudicación lo confirmó
/// contra widgets.dart:1071-1088 (la SyncPill pintando
/// avisoSyncCorto) y el banner de home.dart. Al ir a
/// aplicar la corrección se verificó el árbol integrado
/// y la duplicación NO existe en pantalla:
///
/// - La SyncPill está @Deprecated como RETIRADA («la
///   sync se dice una sola vez, con el icono de
///   cabecera») y no se monta en NINGUNA pantalla de
///   lib/ (cero construcciones fuera de su propia clase;
///   lote135_sl5b ya fija findsNothing en la Home).
/// - La superficie vigente, IconoSyncCabecera, es un
///   ICONO: el texto del aviso vive solo en su tooltip
///   (nombre accesible), no se pinta visible.
/// - En la principal, el aviso persistido se pinta
///   visible UNA sola vez: el banner _bannerSync.
///
/// Conclusión: H-12 NO PROCEDE en el árbol integrado —
/// no hay dos superficies visibles repitiendo el texto,
/// y tocar el widget retirado sería teatro. Este test
/// fija los hechos: si alguien remonta la píldora o una
/// segunda superficie visible del aviso, salta.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final widgets = File('lib/ui/widgets.dart').readAsStringSync();
  final home = File('lib/ui/home.dart').readAsStringSync();

  group('H-12: el aviso de sync se dice una sola vez', () {
    test('la SyncPill está retirada (Deprecated)', () {
      final i = widgets.indexOf('class SyncPill');
      final antes = widgets.substring(i - 400, i);
      expect(antes, contains('@Deprecated'));
      expect(antes, contains('retirada'));
    });

    test('ninguna pantalla monta la SyncPill ni un '
        'segundo banner de sync en la principal', () {
      final lib = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .where((f) => !f.path.endsWith('widgets.dart'))
          .map((f) => f.readAsStringSync())
          .join('\n');
      expect(lib, isNot(contains('SyncPill(')));
      expect(home, isNot(contains('SyncBanner(')));
      expect(home, isNot(contains('AvisoEstado(')));
    });

    test('la superficie visible del aviso en la '
        'principal es el banner, una sola vez', () {
      expect(home, contains('Widget _bannerSync()'));
      expect('Text(_falloSync'.allMatches(home).length, 0);
      // El banner pinta _falloSync una vez (su Text).
      expect(home, contains("? _falloSync!"));
    });
  });
}
