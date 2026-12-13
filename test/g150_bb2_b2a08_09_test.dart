// 1.50 B2a-08 + B2a-09: Información sin filas en cero
// (Inscrito por, Edad+Cumpleaños fusionadas, Último pago
// completo) y notas siempre accionables a ancho completo.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/ficha.dart').readAsStringSync();

  test('B2a-08: Inscrito por en «—» no se pinta', () {
    expect(s, contains("as String?) !=\n                                '—'"));
    expect(s, contains("etiqueta: 'Inscrito por',"));
  });

  test('B2a-08: Edad y Cumpleaños fusionadas; Último pago con monto y método',
      () {
    expect(s, contains("años · Cumpleaños \${_textoCumple(c)}"));
    expect(s, contains('· \${etiquetaMetodoPagoFicha(_ultimoPagoReal![\'metodo\'])}'));
  });

  test('B2a-09: «Añadir nota» en vacío y nota a ancho completo a la izquierda',
      () {
    expect(s, contains("child: Text('Añadir nota',"));
    expect(s, contains('textAlign: TextAlign.left,'));
    expect(s, isNot(contains('flex: 2,')));
    expect(s, contains('Icon(Icons.edit_rounded,'));
  });
}
