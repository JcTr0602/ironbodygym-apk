// 20×20 TRAMO 5 · Grupo 19 (congelaciones): una pausa
// cerrada no está en curso (M18-02) y una entrada sin
// id/cliente es contrato roto, no una pendiente
// accionable (M18-04).
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/congelaciones_gestion.dart';

void main() {
  final hoy = DateTime(2026, 12, 10);

  CongelacionGestion aprobada({String? cerradoEn}) =>
      CongelacionGestion(
        id: 'x',
        clienteId: 20,
        motivoCategoria: 'viaje',
        motivo: 'Viaje',
        estado: 'aprobada',
        inicioEfectivo: hoy.subtract(const Duration(days: 2)),
        hastaEfectivo: hoy.add(const Duration(days: 5)),
        cerradoEn: cerradoEn,
      );

  group('T5·G19 pausa cerrada (M18-02)', () {
    test('sin cerrar: en curso de verdad', () {
      final c = aprobada();
      expect(c.enCursoEn(hoy), isTrue);
      expect(c.etiquetaEstado(hoy), 'En curso');
    });
    test('cerrada: ni en curso ni etiquetada como tal', () {
      final c = aprobada(cerradoEn: '2026-12-09T10:00:00');
      expect(c.cerrada, isTrue);
      expect(c.enCursoEn(hoy), isFalse);
      expect(c.etiquetaEstado(hoy), 'Terminada · cerrada');
      expect(c.esVigenteCerrable(hoy), isFalse);
    });
  });

  group('T5·G19 entradas fantasma (M18-04)', () {
    test('una entrada sin id tumba el contrato (ok:false)', () {
      final r = CongelacionesService.parsearRespuestaListar({
        'ok': true,
        'lista': [
          {'cliente_id': 20, 'estado': 'pendiente'},
        ],
      });
      expect(r.ok, isFalse);
      expect(r.datos, isEmpty);
    });
    test('una entrada sana pasa entera', () {
      final r = CongelacionesService.parsearRespuestaListar({
        'ok': true,
        'lista': [
          {'id': 'abc', 'cliente_id': 20, 'estado': 'pendiente'},
        ],
      });
      expect(r.ok, isTrue);
      expect(r.datos.length, 1);
      expect(r.datos.first.esPendiente, isTrue);
    });
  });
}
