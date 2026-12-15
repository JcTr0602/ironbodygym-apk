// 1.50 B2a-12: «al día» como línea sobria (no tarjeta) y
// pestaña visitada vacía con salida a la pestaña 0.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('la ficha al día es una línea de metadato, no una tarjeta', () {
    final s = File('lib/ui/ficha_que_falta.dart').readAsStringSync();
    expect(s, contains("Text('Sin pendientes: ficha al día'"));
    expect(s, contains('AppTexto.metadato'));
    // Solo con el acceso verificado o no aplicable.
    expect(s, contains('final accesoVerificado ='));
  });

  test('pestaña vacía con mensaje y salida a «Cliente y pagos»', () {
    final s = File('lib/ui/ficha.dart').readAsStringSync();
    expect(s, contains("Text(\n                                                          'Nada por aquí todavía.'"));
    expect(s, contains("'Ir a «Cliente y pagos»'"));
    expect(s, contains('_alCambiarPestanaFicha(\n                                                                  0)'));
  });
}
