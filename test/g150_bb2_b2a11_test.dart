// 1.50 B2a-11: Panel del dueño con resumen dinámico,
// fila «Cliente protegido», sin dense y con separación.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/ficha.dart').readAsStringSync();

  test('resumen dinámico desde el estado real', () {
    expect(s, contains('final resumenPanelDueno ='));
    expect(s, contains("if (esCasa) 'Casa activa',"));
    expect(s, contains("if (protegido) 'Cliente protegido',"));
    expect(s, contains('resumen: resumenPanelDueno,'));
  });

  test('fila de protección y sin dense en el panel', () {
    final i = s.indexOf("'ficha-plegable-dueno'");
    final zona = s.substring(i, i + 14000);
    expect(zona, contains("'Cliente protegido'"));
    expect(zona, contains("'Sin protección especial'"));
    expect(zona, isNot(contains('dense: true,')));
    expect(zona, contains('const Divider(height: 1),'));
  });
}
