/// 1.37 (137-11, ADJ-09 M1-D1): si el bloque del libro de
/// adelantos falla dentro de la carga de Mi Nómina, el neto
/// se marca PARCIAL («este neto NO los descuenta») y las
/// líneas de adelantos/deuda enseñan «—» — antes el catch
/// mudo dejaba el libro en null, los getters devolvían 0 y
/// el neto se pintaba bueno sin descontar nada.
///
/// La costura del fallo: sin liquidaciones propias, la
/// única lectura de `nomina_liquidada_snapshot` en la carga
/// es la del bloque del libro (aplicarFotosLibro →
/// snapshotNomina, sin try propio). Archivo aparte porque
/// la prueba rompe esa tabla en su propia BD.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/mi_nomina.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets('libro ilegible: neto marcado parcial, no bueno',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionEntrenador(tester);
    await tester.runAsync(() async {
      final d = await LocalDb.instance.db;
      await d.execute('DROP TABLE nomina_liquidada_snapshot');
    });
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(home: MiNominaScreen()));
    await jornadaDrenar(tester, vueltas: 10);
    await jornadaEsperar(
        tester, find.textContaining('este neto NO los descuenta'));
    expect(find.textContaining('este neto NO los descuenta'),
        findsOneWidget);
    // La pantalla cargó (no es el error total de la casa):
    // la vista previa y su neto estimado están, marcados.
    expect(find.textContaining('NETO ESTIMADO'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
