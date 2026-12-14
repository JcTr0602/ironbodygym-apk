// 1.50 (B10c-02, CONFIRMADA) — en la fila mini del
// mes, «Reintentar» lleva el suelo de 48 (era
// shrinkWrap, el blanco más pequeño de la banda) y el
// chevron solo se pinta si la fila navega.
// Test de fuente (patrón BB-1, métodos privados de
// Home).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/home.dart').readAsStringSync();
  final ini = s.indexOf('Widget _filaMiniMes(');
  final fila = s.substring(ini, ini + 3400);

  test('B10c-02: Reintentar con suelo 48 y padded', () {
    expect(fila, contains('minimumSize: const Size(48, 48)'));
    expect(fila, contains('MaterialTapTargetSize.padded'));
    expect(fila, isNot(contains('MaterialTapTargetSize.shrinkWrap')));
    expect(fila, isNot(contains('minimumSize: Size.zero')));
  });

  test('B10c-02: el chevron solo aparece si la fila navega', () {
    expect(fila, contains('if (alTocar != null) ...['));
    final iChevron = fila.indexOf('Icons.chevron_right_rounded');
    final iCond = fila.indexOf('if (alTocar != null) ...[');
    expect(iCond, lessThan(iChevron),
        reason: 'el chevron vive dentro de la condición de navegación');
  });
}
