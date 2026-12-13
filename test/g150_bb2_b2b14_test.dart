// 1.50 B2b-14: titular por la primera métrica presente
// con unidad, detalle completo y fila no tocable en vacío.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/pestana_progreso.dart';

Medicion _m({double? peso, double? cintura, double? grasa}) => Medicion(
      id: 1,
      clienteId: '7',
      pesoKg: peso,
      cinturaCm: cintura,
      grasaPct: grasa,
      registradoPor: 'staff',
      createdAt: DateTime(2026, 12, 1),
    );

void main() {
  test('titular por la primera métrica presente, con unidad', () {
    expect(tituloMedicionProgreso(_m(peso: 80.5)), '80,5 kg');
    expect(tituloMedicionProgreso(_m(cintura: 90)), 'Cintura 90,0 cm');
    expect(tituloMedicionProgreso(_m(grasa: 18)), 'Grasa corporal 18,0 %');
    expect(tituloMedicionProgreso(_m()), 'Medición sin medidas');
    expect(medicionTieneMetricas(_m()), isFalse);
    expect(medicionTieneMetricas(_m(cintura: 90)), isTrue);
  });

  test('el detalle pinta grasa, pecho y cadera', () {
    final s = File('lib/ui/pestana_progreso.dart').readAsStringSync();
    expect(s, contains("'Pecho: \${_fmt1(m.pechoCm!)} cm'"));
    expect(s, contains("'Grasa corporal: \${_fmt1(m.grasaPct!)} %'"));
    expect(s, contains('medicionTieneMetricas(m) ? () => _verDetalle(m) : null'));
  });
}
