/// 1.48 F3B-39 · Diagnóstico y Verificación por gravedad:
/// la clasificación común (lib/diagnostico_gravedad.dart)
/// que agrupa en «Requiere atención» / «Revisar» /
/// «En orden» conservando el orden dentro de cada grupo.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/diagnostico_gravedad.dart';

void main() {
  group('F3B-39 · gravedadDeValorDiagnostico', () {
    test('ERROR exige atención, SIN VERIFICAR pide revisar, '
        'el resto está en orden', () {
      expect(gravedadDeValorDiagnostico('ERROR de lectura'),
          GravedadAdmin.atencion);
      expect(gravedadDeValorDiagnostico('SIN VERIFICAR: foto vieja'),
          GravedadAdmin.revisar);
      expect(gravedadDeValorDiagnostico('OK'), GravedadAdmin.enOrden);
      expect(gravedadDeValorDiagnostico('128'), GravedadAdmin.enOrden);
    });
  });

  group('F3B-39 · agruparPorGravedad', () {
    test('agrupa conservando el orden relativo y trae los '
        'tres grupos aunque queden vacíos', () {
      final filas = [
        ('clientes', '128'),
        ('sync', 'ERROR caído'),
        ('pagos', '64'),
        ('fotos', 'SIN VERIFICAR'),
        ('cola', 'ERROR timeout'),
      ];
      final grupos = agruparPorGravedad(
          filas, (f) => gravedadDeValorDiagnostico(f.$2));
      expect(grupos[GravedadAdmin.atencion]!.map((f) => f.$1),
          ['sync', 'cola']);
      expect(grupos[GravedadAdmin.revisar]!.map((f) => f.$1),
          ['fotos']);
      expect(grupos[GravedadAdmin.enOrden]!.map((f) => f.$1),
          ['clientes', 'pagos']);
    });

    test('sin elementos: tres grupos vacíos (quien pinta '
        'decide: «Revisar» no se pinta y «En orden» se pliega)',
        () {
      final grupos = agruparPorGravedad<String>(
          const [], (_) => GravedadAdmin.enOrden);
      expect(grupos.length, 3);
      expect(grupos.values.every((l) => l.isEmpty), isTrue);
    });
  });
}
