/// Gestión 1.48 · FIX-BANCO — secundarios del banco
/// Android real (2026-12-11): contrato de fuente de la
/// pestaña «A Entregar» de Mi Caja.
///
/// (a) A 360 dp la etiqueta se partía en «A Entrega /
/// r»: la etiqueta del SegmentedButton de PilarNegocio
/// va ahora a una línea con FittedBox scaleDown (el
/// patrón del Dock). El comportamiento del badge/chip
/// de stock (secundario b) se prueba en
/// g148_f3b12_suplemento_card_test.dart.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pilar_negocio: las etiquetas de pestaña van a '
      'una línea con scaleDown, nunca partidas', () {
    final fuente = File('lib/ui/pilar_negocio.dart').readAsStringSync();
    expect(fuente, contains('FittedBox('),
        reason: 'la etiqueta se encoge, no se parte');
    expect(fuente, contains('BoxFit.scaleDown'));
    expect(fuente, contains('maxLines: 1, softWrap: false'));
    expect(fuente, isNot(contains('label: Text(t.titulo)')),
        reason: 'la forma vieja (Text a pelo) partía '
            '«A Entregar» a 360 dp');
  });
}
