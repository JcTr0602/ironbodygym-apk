import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/servicios.dart';
import 'package:ironbody_gym/ui/servicios.dart';

void main() {
  group('P-GES-52 pomoSeleccionadoEntre: solo pomos activos', () {
    final pomos = [
      {'id': 1, 'activo': 0, 'es_principal': 1},
      {'id': 2, 'activo': 1, 'es_principal': 0},
      {'id': 3, 'activo': 1, 'es_principal': 0},
    ];
    test('la selección inactiva no se conserva', () {
      expect(pomoSeleccionadoEntre(pomos, 1, esDueno: false), 2);
    });
    test('el principal inactivo no es el fallback del dueño', () {
      expect(pomoSeleccionadoEntre(pomos, null, esDueno: true), 2);
    });
    test('sin pomos activos no hay selección', () {
      expect(
          pomoSeleccionadoEntre([
            {'id': 9, 'activo': 0}
          ], 9, esDueno: true),
          isNull);
    });
    test('fila sin clave activo se trata como activa (compat)', () {
      expect(
          pomoSeleccionadoEntre([
            {'id': 7}
          ], null, esDueno: false),
          7);
    });
    test('la selección activa se conserva', () {
      expect(pomoSeleccionadoEntre(pomos, 3, esDueno: false), 3);
    });
  });

  group('P-GES-52 etiquetaEfectivoCuadre', () {
    test('dueño en su vista: su caja (CAMPO-15)', () {
      expect(etiquetaEfectivoCuadre(esDueno: true, vistaGym: false),
          'Efectivo en mi caja');
    });
    test('dueño en vista gym', () {
      expect(etiquetaEfectivoCuadre(esDueno: true, vistaGym: true),
          'Efectivo del gym');
    });
    test('entrenador: a entregar', () {
      expect(etiquetaEfectivoCuadre(esDueno: false, vistaGym: false),
          'Efectivo a entregar');
      expect(etiquetaEfectivoCuadre(esDueno: false, vistaGym: true),
          'Efectivo a entregar');
    });
  });

  group('P-GES-52 totalesDiaHistorialServicios separa protegidas', () {
    test('lo protegido no suma y se cuenta aparte', () {
      final t = totalesDiaHistorialServicios([
        {'kind': 'venta', 'monto': 900.0, 'protegida': false},
        {'kind': 'venta', 'monto': 0.0, 'protegida': true},
        {'kind': 'salida', 'monto': 0.0},
      ]);
      expect(t.operaciones, 3);
      expect(t.importe, 900.0);
      expect(t.protegidas, 1);
    });
  });
}
