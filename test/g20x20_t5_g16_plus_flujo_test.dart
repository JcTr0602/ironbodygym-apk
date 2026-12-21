// 20×20 TRAMO 5 · Grupo 16 (plus-flujo): la ventana que
// aprieta no la tapa un vencido (M13-01), el desempate
// por creación también con ventanas iguales (M13-02) y
// los descartes del parser se cuentan (M13-04).
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/plus_reportes.dart';

ReportePlus _r(String id, DateTime? creado, {DateTime? expira}) =>
    ReportePlus(
      id: id,
      invitadoId: 'inv-$id',
      nombre: 'Persona $id',
      telefono: '',
      monto: 1000,
      referencia: 'REF-$id',
      banco: '',
      movilOrigen: '',
      creadoEn: creado,
      cotizacionExpiraEn: expira,
    );

void main() {
  final ahora = DateTime(2026, 12, 10, 12);

  group('T5·G16 ventana urgente (M13-01)', () {
    test('un vencido no tapa al que cierra en 1 h', () {
      final vencido = _r('1', ahora.subtract(const Duration(days: 2)));
      final porCerrar = _r('2', ahora,
          expira: ahora.add(const Duration(hours: 1)));
      final resto =
          restoVentanaMasUrgentePlus([vencido, porCerrar], ahora);
      expect(resto, const Duration(hours: 1));
      expect(ventanaPlusAprieta(resto), isTrue);
    });
    test('solo vencidos: no hay resto urgente ni apriete', () {
      final vencido = _r('1', ahora.subtract(const Duration(days: 2)));
      expect(restoVentanaMasUrgentePlus([vencido], ahora), isNull);
      expect(ventanaPlusAprieta(null), isFalse);
    });
  });

  group('T5·G16 desempate por creación (M13-02)', () {
    test('ventanas iguales: manda el creado antes', () {
      final cierre = ahora.add(const Duration(hours: 5));
      final tarde = _r('2', ahora.subtract(const Duration(hours: 1)),
          expira: cierre);
      final temprano =
          _r('1', ahora.subtract(const Duration(hours: 3)),
              expira: cierre);
      final orden = ordenarPorVentanaPlus([tarde, temprano]);
      expect(orden.map((r) => r.id).toList(), ['1', '2']);
    });
  });

  group('T5·G16 descartes contados (M13-04)', () {
    test('las filas sin id/invitado se cuentan', () {
      final res = {
        'reportes': [
          {
            'id': 7,
            'invitado_id': 'inv-7',
            'nombre': 'Bien',
            'monto': 1000,
          },
          {'nombre': 'Sin id', 'monto': 500},
          'no-es-mapa',
        ],
      };
      expect(contarDescartesReportesPlus(res), 2);
      expect(parsearReportesPlus(res).length, 1);
    });
    test('sin descartes: cero', () {
      expect(contarDescartesReportesPlus(const []), 0);
    });
  });
}
