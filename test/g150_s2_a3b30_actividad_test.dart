// 1.50 (A3b-30): una fila de auditoría sin instante
// legible es ILEGIBLE (null), no una fila de 1970; el
// actor no textual ya no revienta la fila.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/actividad_cliente.dart';

void main() {
  group('A3b-30 · desdeRpcSegura', () {
    test('fila válida pasa con su instante real', () {
      final a = ActividadCliente.desdeRpcSegura({
        'fuente': 'auditoria',
        'id_origen': 7,
        'actor': 'dueno',
        'accion': 'reactivar',
        'detalle': <String, dynamic>{},
        'creado_en': '2026-12-01T10:00:00Z',
      });
      expect(a, isNotNull);
      expect(a!.creadoEn.year, 2026);
      expect(a.actor, 'dueno');
    });

    test('sin creado_en legible → ilegible (no 1970)', () {
      expect(
          ActividadCliente.desdeRpcSegura({
            'fuente': 'sesion',
            'accion': 'x',
            'creado_en': 'no-es-fecha',
          }),
          isNull);
      expect(
          ActividadCliente.desdeRpcSegura({'fuente': 'sesion'}),
          isNull);
    });

    test('actor numérico no revienta: se lee como texto', () {
      final a = ActividadCliente.desdeRpcSegura({
        'fuente': 'vale',
        'actor': 42,
        'accion': 'canje',
        'creado_en': '2026-12-01T10:00:00Z',
      });
      expect(a, isNotNull);
      expect(a!.actor, '42');
    });
  });
}
