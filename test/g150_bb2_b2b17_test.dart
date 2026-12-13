// 1.50 B2b-17: diálogos de la ficha con validación en
// línea y botones de la casa; WhatsApp a DialogoApp sin
// tocar la lógica de confirmación con guarda.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/ficha.dart').readAsStringSync();

  test('Editar pago: Continuar BotonPrimario condicionado y error en línea',
      () {
    expect(s, contains("texto: 'Continuar',"));
    expect(s, contains('onPressed: _valido'));
    expect(s, contains('bool get _valido =>'));
    expect(s, contains("Text('El monto no es válido.'"));
    expect(s, isNot(contains("child: const Text('Continuar')")));
  });

  test('sin ElevatedButton naranja en los diálogos de esta pieza', () {
    // La zona de diálogos al final de ficha.dart (Editar
    // pago, WhatsApp, Notas, Suplemento): ningún botón
    // naranja crudo queda en ella.
    final i = s.indexOf('class _DialogoEditarPagoFicha');
    final zona = s.substring(i);
    expect(zona, isNot(contains('ElevatedButton(')));
    expect(zona, isNot(contains('backgroundColor: AppColores.naranja')));
  });

  test('WhatsApp de regalo: DialogoApp, mismos retornos de siempre', () {
    final i = s.indexOf('class _DialogoWhatsAppRegaloState');
    final tramo = s.substring(i, i + 4200);
    expect(tramo, contains('return DialogoApp('));
    expect(tramo, isNot(contains('AlertDialog(')));
    expect(tramo, contains("pop('tarjeta')"));
    expect(tramo, contains("pop('copiado')"));
    expect(tramo, contains("pop('whatsapp')"));
  });
}
