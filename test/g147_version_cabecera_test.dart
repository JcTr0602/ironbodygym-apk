// 1.47 · G147-11 — la «Versión visible» sube al
// encabezado (corrección de Jc, 2026-12-06 sobre su
// captura de la 1.46: al pie «se ve perdida» entre el
// dock y la navegación; va en la zona superior, junto
// a la identidad, pequeña y atenuada, mismo toque a
// Actualizaciones). Guardas de ubicación: la monta la
// cabecera del marco y la Home ya no la pinta al pie.
// La sustancia de la pieza (texto desde el paquete y
// toque) la sigue probando g146_version_visible_test.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final marco = File('lib/ui/marco.dart').readAsStringSync();
  final home = File('lib/ui/home.dart').readAsStringSync();

  test('la cabecera monta la versión junto a la identidad',
      () {
    expect(marco, contains('const PieVersionVisible()'));
    expect(marco, contains("import 'version_visible.dart';"));
  });

  test('la Home ya no la pinta al pie', () {
    expect(home, isNot(contains('PieVersionVisible')));
    expect(home, isNot(contains("import 'version_visible.dart';")));
  });
}
