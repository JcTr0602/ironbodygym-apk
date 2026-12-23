/// 1.54 (banco 1.53, H2): la hoja de detalle de un movimiento
/// en cola pinta el motivo que la op guarda. La función pura
/// motivoDetalleOpCola traduce los campos estampados del ítem
/// ('_error_op', '_codigo_error_op', '_resultado_op') con
/// explicacionOp, o devuelve null cuando no aplica.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/actividad.dart';

void main() {
  group('motivoDetalleOpCola', () {
    test('rechazada con error de negocio: el motivo es el del servidor',
        () {
      final r = motivoDetalleOpCola({
        '_en_cola': true,
        '_estado_op': 'rechazada',
        '_error_op': 'Saldo insuficiente para esta venta',
        '_codigo_error_op': '',
        '_resultado_op': '',
      });
      expect(r, isNotNull);
      expect(r!.motivo, 'Saldo insuficiente para esta venta');
      expect(r.accion, isNotEmpty);
    });

    test('necesita_revision sin resultado: texto sin-veredicto', () {
      final r = motivoDetalleOpCola({
        '_en_cola': true,
        '_estado_op': 'necesita_revision',
        '_error_op': '',
        '_codigo_error_op': '',
        '_resultado_op': '',
      });
      expect(r, isNotNull);
      expect(r!.motivo, contains('El servidor nunca la revisó'));
    });

    test('pendiente: null', () {
      expect(
        motivoDetalleOpCola({
          '_en_cola': true,
          '_estado_op': 'pendiente',
          '_error_op': '',
          '_codigo_error_op': '',
          '_resultado_op': '',
        }),
        isNull,
      );
    });

    test('fuera de cola: null aunque el estado sea rechazada', () {
      expect(
        motivoDetalleOpCola({
          '_en_cola': false,
          '_estado_op': 'rechazada',
          '_error_op': 'Saldo insuficiente para esta venta',
        }),
        isNull,
      );
    });

    test('error sin texto guardado: motivo genérico de fallo de envío',
        () {
      final r = motivoDetalleOpCola({
        '_en_cola': true,
        '_estado_op': 'error',
        '_error_op': '',
        '_codigo_error_op': '',
        '_resultado_op': '',
      });
      expect(r, isNotNull);
      expect(r!.motivo, contains('Falló el último intento'));
    });
  });
}
