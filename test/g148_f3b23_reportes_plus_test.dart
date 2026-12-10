/// 1.48 F3B-23 · Bandeja de Reportes Plus: la ventana más
/// urgente de la cabecera fija — el tiempo restante solo
/// se enseña cuando aprieta (≤ 2 h). Funciones puras de
/// lib/plus_reportes.dart.
library;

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

  group('F3B-23 · restoVentanaMasUrgentePlus', () {
    test('sin reportes o sin ventanas legibles: null', () {
      expect(restoVentanaMasUrgentePlus(const [], ahora), isNull);
      expect(restoVentanaMasUrgentePlus([_r('1', null)], ahora), isNull);
    });

    test('elige el cierre más próximo, no el primero', () {
      final lista = [
        _r('1', ahora.subtract(const Duration(hours: 10))),
        _r('2', ahora.subtract(const Duration(hours: 23))),
        _r('3', ahora.subtract(const Duration(hours: 1))),
      ];
      expect(restoVentanaMasUrgentePlus(lista, ahora),
          const Duration(hours: 1));
    });

    test('manda el expira_en de la cotización sobre creado+24 h', () {
      final lista = [
        _r('1', ahora,
            expira: ahora.add(const Duration(minutes: 30))),
      ];
      expect(restoVentanaMasUrgentePlus(lista, ahora),
          const Duration(minutes: 30));
    });
  });

  group('F3B-23 · ventanaPlusAprieta', () {
    test('aprieta a ≤ 2 h y no aprieta con margen, vencida o sin dato',
        () {
      expect(ventanaPlusAprieta(const Duration(hours: 2)), isTrue);
      expect(ventanaPlusAprieta(const Duration(minutes: 5)), isTrue);
      expect(
          ventanaPlusAprieta(const Duration(hours: 2, seconds: 1)),
          isFalse);
      expect(ventanaPlusAprieta(const Duration(hours: 20)), isFalse);
      expect(ventanaPlusAprieta(Duration.zero), isFalse);
      expect(ventanaPlusAprieta(const Duration(minutes: -10)), isFalse);
      expect(ventanaPlusAprieta(null), isFalse);
    });
  });
}
