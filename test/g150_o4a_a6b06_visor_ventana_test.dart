// 1.50 · A6b-06 — el visor acota _futuros a una ventana de
// ±2 páginas alrededor del índice: hojear ya no retiene los
// bytes de todas las fotos vistas.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/fotos_progreso_nube_ficha.dart').readAsStringSync();
  final ini = src.indexOf('class _VisorFotosNubeState');
  final f = src.substring(ini);

  test('existe la poda de futuros por ventana', () {
    expect(f, contains('void _podarFuturos()'));
    expect(f, contains('_futuros.removeWhere'));
    expect(f, contains('_indice - 2'));
    expect(f, contains('_indice + 2'));
  });

  test('la poda se invoca al cambiar de página', () {
    expect(f, contains('_podarFuturos();'));
    final iCambio = f.indexOf('onPageChanged');
    final iPoda = f.indexOf('_podarFuturos();', iCambio);
    expect(iPoda, greaterThan(iCambio));
  });
}
