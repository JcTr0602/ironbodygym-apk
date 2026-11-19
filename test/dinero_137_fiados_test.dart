/// 1.37 (137-10, ADJ-09 F1R-cuentas-D1/D2): si la lectura
/// de «Fiados por cobrar» FALLA, la pantalla pinta error
/// visible con reintento — nunca el vacío sano «Sin fiados
/// pendientes», que disfrazaba el fallo de cero.
///
/// Archivo aparte a propósito: la prueba rompe la tabla del
/// espejo en su propia BD de test para forzar el fallo.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/cuentas_por_cobrar.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets('lectura rota: error visible, no «Sin fiados pendientes»',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      final d = await LocalDb.instance.db;
      await d.execute('DROP TABLE ventas_suplementos');
    });
    jornadaViewport(tester);
    await tester.pumpWidget(
        const MaterialApp(home: CuentasPorCobrarScreen()));
    await jornadaDrenar(tester, vueltas: 10);
    await jornadaEsperar(
        tester, find.text('No se pudieron cargar los fiados'));
    expect(find.text('No se pudieron cargar los fiados'),
        findsOneWidget);
    expect(find.text('Sin fiados pendientes'), findsNothing,
        reason: 'un fallo de lectura no es un cero sano');
    expect(find.text('Reintentar'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
