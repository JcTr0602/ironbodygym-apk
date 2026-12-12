/// 1.50 A8b-04: en ServiciosAdmin, un refresco con la lista ya
/// cargada NO la sustituye por el SkeletonAjustes (solo la
/// carga inicial y el reintento tras error lo muestran).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/servicios_admin.dart';
import 'package:ironbody_gym/ui/skeleton.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets('refresco tras carga sana no muestra esqueleto',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.pumpWidget(
        const MaterialApp(home: ServiciosAdminScreen()));
    await jornadaDrenar(tester, vueltas: 10);
    expect(find.byType(SkeletonAjustes), findsNothing);
    expect(find.byType(ListView), findsOneWidget);

    // Toque en «Actualizar»: el primer frame del refresco debe
    // conservar la lista, no cambiarla por el esqueleto.
    await tester.tap(find.byTooltip('Actualizar'));
    await tester.pump();
    expect(find.byType(SkeletonAjustes), findsNothing,
        reason: 'el refresco no sustituye la lista por el esqueleto');
    await jornadaDrenar(tester, vueltas: 10);
    expect(find.byType(ListView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
