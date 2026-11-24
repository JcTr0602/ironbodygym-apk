/// Carril corr139-tienda · Nº15 (G2-01): unicidad de carnet.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/negocio.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Nº15 G2-01 · unicidad de carnet con cualquier longitud',
      () {
    Map<String, dynamic> dup(String motivo) =>
        {'nombre': 'Otro', '_motivo': motivo};

    test('un duplicado exacto de 10 dígitos bloquea la '
        'inscripción (el caso real 0809062234)', () {
      expect(
          carnetBloqueaInscripcion(
              '0809062234', [dup('mismo carnet')]),
          isTrue);
    });

    test('un duplicado exacto de 5 dígitos también bloquea: '
        'la unicidad es sobre el valor completo', () {
      expect(
          carnetBloqueaInscripcion('95022', [dup('mismo carnet')]),
          isTrue);
    });

    test('carnet vacío no bloquea y «misma fecha» sigue '
        'siendo solo aviso', () {
      expect(carnetBloqueaInscripcion('', [dup('mismo carnet')]),
          isFalse);
      expect(
          carnetBloqueaInscripcion(
              '0809062234', [dup('misma fecha de carnet')]),
          isFalse);
    });

    test('motivoBloqueoEdicion bloquea con un carnet de 10 '
        'dígitos idéntico al de otro cliente', () {
      expect(
          motivoBloqueoEdicion(
              {'id': 2, 'carnet': '0809062234'}, 1, '0809062234', ''),
          'carnet');
    });

    test('motivoBloqueoEdicion lee el carnet de la fila aunque '
        'el espejo lo traiga como número (sin cast frágil)', () {
      expect(
          motivoBloqueoEdicion(
              {'id': 2, 'carnet': 809062234}, 1, '0809062234', ''),
          isNull,
          reason: '809062234 (num) normaliza a «809062234», que '
              'no es el carnet tecleado: no bloquea ni revienta');
      expect(
          motivoBloqueoEdicion(
              {'id': 2, 'carnet': 12345678901}, 1, '12345678901', ''),
          'carnet');
    });

    test('la propia fila nunca bloquea su edición', () {
      expect(
          motivoBloqueoEdicion(
              {'id': 1, 'carnet': '0809062234'}, 1, '0809062234', ''),
          isNull);
    });
  });

}
