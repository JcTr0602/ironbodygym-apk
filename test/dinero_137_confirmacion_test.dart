/// 1.37 (137-13, ADJ-09 K1-D1): si la lectura del estado
/// de la op FALLA en la confirmación del cobro, la pantalla
/// dice «No se pudo comprobar si el cobro ya subió» — antes
/// el fallo y el «sin fila» eran el mismo null y todo lo que
/// no era pendiente/error se anunciaba como «ya subió»,
/// también sobre una lectura rota.
///
/// Archivo aparte: la prueba rompe `ops_queue` en su BD.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/confirmacion_cobro.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets('lectura rota: tercera rama, no «ya subió»',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      final d = await LocalDb.instance.db;
      await d.execute('DROP TABLE ops_queue');
    });
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(
        home: ConfirmacionCobroScreen(
      nombreCliente: 'Cliente Prueba',
      monto: '2000 CUP',
      nuevoVencimiento: '2026-12-19',
      opUuid: 'op-137-13',
    )));
    await jornadaDrenar(tester, vueltas: 10);
    await jornadaEsperar(tester,
        find.text('No se pudo comprobar si el cobro ya subió.'));
    expect(find.text('No se pudo comprobar si el cobro ya subió.'),
        findsOneWidget);
    expect(
        find.textContaining('El cobro ya subió: cualquier '
            'corrección'),
        findsNothing);
    expect(find.textContaining('Deshacer'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
