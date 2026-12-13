// 1.50 B8b-06: el re-toque del pilar activo hace algo —
// sube al inicio en el Mostrador y recarga en los demás
// pilares; la selección normal no cambia.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('_seleccionarPilar distingue re-toque de selección', () {
    final s = File('lib/ui/home.dart').readAsStringSync();
    final i = s.indexOf('void _seleccionarPilar(int i)');
    final tramo = s.substring(i, i + 1400);
    expect(tramo, contains('if (i == _pilarActivo) {'));
    expect(tramo, contains('_scrollCtrl.animateTo(0,'));
    expect(tramo, contains('_cargar(forceRefresh: true);'));
    // La selección de siempre sigue tras el re-toque.
    expect(tramo, contains('_pilarActivo = i;'));
  });
}
