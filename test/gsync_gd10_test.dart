/// Test 1.39 (Argón GSYNC-PANTALLA GD-10, pata montos)
/// — todo importe de detallesDeOp va con fmtMonto.
///
/// pago_mensual, pago_diario, gasto y confirmar_entrega
/// interpolaban el monto crudo («Monto: 2000 CUP»)
/// mientras liquidar_nomina, venta_suplemento y
/// cierre_turno ya formateaban («2.000»): la misma
/// pantalla mezclaba las dos formas de escribir el
/// dinero. Los payloads de este test no traen
/// cliente_id: detallesDeOp no toca la BD.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/cola.dart';

Map<String, dynamic> _op(String tipo, Map<String, dynamic> payload) => {
      'op_uuid': 'op-gd10-$tipo',
      'tipo': tipo,
      'payload': jsonEncode(payload),
      'estado': 'error',
    };

void main() {
  group('GD-10: montos de detallesDeOp con fmtMonto', () {
    test('pago_mensual: «Monto: 2.000 CUP»', () async {
      final d = await detallesDeOp(_op('pago_mensual', {'monto': 2000}));
      expect(d, contains('Monto: 2.000 CUP'));
      expect(d.any((l) => l.contains('2000 CUP')), isFalse,
          reason: 'sin el monto crudo sin formatear');
    });

    test('pago_diario: «Monto: 1.500 CUP»', () async {
      final d = await detallesDeOp(_op('pago_diario', {'monto': 1500}));
      expect(d, contains('Monto: 1.500 CUP'));
    });

    test('gasto: concepto y «Monto: 12.500 CUP»', () async {
      final d = await detallesDeOp(
          _op('gasto', {'concepto': 'Agua', 'monto': 12500}));
      expect(d, contains('Agua'));
      expect(d, contains('Monto: 12.500 CUP'));
    });

    test('confirmar_entrega: «Monto: 1.500 CUP»', () async {
      final d = await detallesDeOp(_op('confirmar_entrega',
          {'trainer_nombre': 'Entrenador X', 'monto': 1500}));
      expect(d, contains('Entrenador: Entrenador X'));
      expect(d, contains('Monto: 1.500 CUP'));
    });

    test('crear_suplemento: «Precio: 1.500 USD»', () async {
      final d = await detallesDeOp(
          _op('crear_suplemento', {'nombre': 'Proteína', 'precio': 1500}));
      expect(d, contains('Precio: 1.500 USD'));
    });
  });
}
