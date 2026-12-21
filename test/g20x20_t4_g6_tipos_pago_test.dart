// 20×20 T4 · Grupo 6 (tipos-de-pago) — la regla única
// validarDatosTipoPago se prueba como función pura;
// S13-08/S13-10 se fijan con pines de fuente.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/admin.dart';

void main() {
  group('S13-08/S13-09 · validarDatosTipoPago', () {
    test('un tipo válido pasa', () {
      expect(validarDatosTipoPago('Trimestre', '9000', '90'), isNull);
      expect(validarDatosTipoPago('Gratis', '0', '30'), isNull);
      expect(validarDatosTipoPago('Mes', '4000,50', '30'), isNull);
    });

    test('los días inválidos son error, nunca 30 en silencio',
        () {
      expect(validarDatosTipoPago('Mes', '4000', 'abc'),
          'Los días deben ser un número mayor que cero.');
      expect(validarDatosTipoPago('Mes', '4000', ''),
          'Los días deben ser un número mayor que cero.');
      expect(validarDatosTipoPago('Mes', '4000', '0'),
          'Los días deben ser un número mayor que cero.');
      expect(validarDatosTipoPago('Mes', '4000', '-5'),
          'Los días deben ser un número mayor que cero.');
    });

    test('nombre vacío y monto inválido nombran su campo', () {
      expect(validarDatosTipoPago('  ', '4000', '30'),
          'El nombre del tipo no puede estar vacío.');
      expect(validarDatosTipoPago('Mes', '-1', '30'),
          'El monto no puede ser negativo (0 = tipo gratuito).');
      expect(validarDatosTipoPago('Mes', 'abc', '30'),
          'El monto no puede ser negativo (0 = tipo gratuito).');
    });

    test('el id sale del nombre con la regla de siempre', () {
      expect(idTipoPagoDesdeNombre('Oferta 50 %'), 'oferta_50');
      expect(idTipoPagoDesdeNombre('  Mes  '), 'mes');
      expect(idTipoPagoDesdeNombre('***'), '');
    });
  });

  group('pines de fuente · admin.dart', () {
    final s = File('lib/ui/admin.dart').readAsStringSync();

    test('S13-08 · el alta ya no inventa 30 días', () {
      expect(s, isNot(contains('int.tryParse(datos.dias.trim()) ?? 30')));
      expect(s, contains('if (dias == null || dias <= 0)'));
    });

    test('S13-09 · el diálogo valida dentro antes de '
        'devolver', () {
      final i = s.indexOf('class _DialogoTipoPagoState');
      final tramo = s.substring(i, i + 4200);
      expect(tramo, contains('validarDatosTipoPago('));
      expect(tramo, contains('Ya existe un tipo con ese nombre'));
    });

    test('S13-10 · el alta confirma con resumen antes de '
        'guardar', () {
      expect(s, contains("titulo: 'Confirmar nuevo tipo'"));
      expect(s, contains('Días que cubre: \$dias'));
    });
  });
}
