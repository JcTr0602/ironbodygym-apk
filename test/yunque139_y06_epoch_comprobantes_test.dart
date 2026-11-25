/// 1.39 (Yunque Y-06) — cazador: en comprobantes.dart no
/// queda ningún `DateTime.now()` crudo; los epochs del
/// lease y del backoff nacen de `ahoraUtcReal()`, como
/// en el resto del subsistema de fotos.
///
/// Es una desviación de norma sin diferencia de valor
/// (un epoch es un epoch: DateTime.now() y ahoraUtcReal()
/// dan el mismo instante), así que el cazador es la
/// guarda de fuente — el patrón de la casa para los
/// contratos de norma (cf. yunque_r5 M2-1) — y el
/// comportamiento lo cubren las baterías vecinas de
/// comprobantes.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _src(String p) => File(p).readAsStringSync();

void main() {
  group('Y-06 · epochs de comprobantes por el helper de '
      'la casa', () {
    final s = _src('lib/comprobantes.dart');

    test('ningún DateTime.now() crudo en el archivo', () {
      expect(s.contains('DateTime.now()'), isFalse,
          reason: 'el estándar 2 de la casa prohíbe '
              'DateTime.now() crudo en lógica/payloads');
    });

    test('_procesarInterno: el epoch del lease y el de '
        'la selección por backoff salen de ahoraUtcReal',
        () {
      final ini = s.indexOf('Future<int> _procesarInterno');
      final fin = s.indexOf('Future<bool> _leaseSigueMio');
      expect(ini, greaterThan(0));
      expect(fin, greaterThan(ini));
      final cuerpo = s.substring(ini, fin);
      final usos = 'ahoraUtcReal().millisecondsSinceEpoch ~/ 1000'
          .allMatches(cuerpo)
          .length;
      expect(usos, greaterThanOrEqualTo(2),
          reason: 'lease (reclamo) y ahoraEpoch (selección '
              'de filas por proximo_intento_en) van por el '
              'helper, comparados en SQL como enteros');
    });

    test('_contarIntento: el epoch del backoff sale de '
        'ahoraUtcReal', () {
      final ini = s.indexOf('Future<void> _contarIntento');
      final fin = s.indexOf('Future<bool> _marcar');
      expect(ini, greaterThan(0));
      expect(fin, greaterThan(ini));
      final cuerpo = s.substring(ini, fin);
      expect(
          cuerpo.contains(
              'ahoraUtcReal().millisecondsSinceEpoch ~/ 1000'),
          isTrue,
          reason: 'proximo_intento_en = epoch del helper '
              '+ backoffComprobanteSegundos(intentos)');
      expect(cuerpo.contains('backoffComprobanteSegundos(intentos)'),
          isTrue,
          reason: 'la fórmula del backoff no se tocó: '
              'solo cambia el origen del epoch');
    });
  });
}
