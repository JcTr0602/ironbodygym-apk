// 1.50 B7-13/B7-14: etiqueta semántica de carga y pulso
// heredado en los tres esqueletos que montaban grupo directo.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/skeleton.dart';

void main() {
  test('B7-14: SkeletonLista/FilasListas/Panel van por conPulsoEsqueleto', () {
    final s = File('lib/ui/skeleton.dart').readAsStringSync();
    String clase(String nombre, String siguiente) =>
        s.substring(s.indexOf('class $nombre'), s.indexOf('class $siguiente'));
    expect(clase('SkeletonLista', 'SkeletonDashboard'),
        contains('conPulsoEsqueleto('));
    expect(clase('SkeletonFilasListas', 'SkeletonServicios'),
        contains('conPulsoEsqueleto(context, contenido)'));
    expect(clase('SkeletonPanel', 'SkeletonPremiosBandeja'),
        contains('conPulsoEsqueleto('));
  });

  testWidgets('B7-13: el grupo raíz anuncia «Cargando…»', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: SkeletonLista(items: 2)),
    ));
    expect(find.bySemanticsLabel('Cargando…'), findsWidgets);
    // El suelo del pulso de F2G-32 no se toca.
    final s = File('lib/ui/skeleton.dart').readAsStringSync();
    expect(s, contains('0.35 + 0.10 * t'));
  });
}
