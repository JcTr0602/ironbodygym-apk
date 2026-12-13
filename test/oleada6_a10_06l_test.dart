/// OLEADA 6 · A10-06·l — CIERRE MUERTA con evidencia: la
/// ficha (árbol 1.48) pedía ejecutar/memoizar una sola vez
/// la carga de `initState` del Publicador para que los
/// rebuilds no la repitieran. En el árbol actual la única
/// carga (leer la preferencia `publicador_explicacion_vista`)
/// vive SOLO en `initState` — que el framework ejecuta una
/// vez por ciclo de vida del State — y `build` no toca
/// SharedPreferences (grep sobre lib/ui/publicador.dart:
/// dos únicos getInstance, el de initState y el de la
/// acción de marcar la explicación como vista).
/// Este test fija el comportamiento visible asociado: la
/// pantalla se reconstruye (incluido un cambio de segmento
/// por didUpdateWidget) sin perder su estado ni su puerta.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/publicador.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    try {
      await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
    } catch (_) {}
  });

  testWidgets('A10-06·l · rebuilds y cambio de segmento no reinician '
      'la pantalla', (tester) async {
    await tester.pumpWidget(
        const MaterialApp(home: PublicadorScreen()));
    await tester.pump();
    // Sin sesión: la puerta es «sesión sin resolver».
    expect(find.text('Resolviendo tu sesión…'), findsOneWidget);
    // Reconstrucciones del mismo árbol: el State se
    // conserva (initState no vuelve a correr).
    await tester.pumpWidget(
        const MaterialApp(home: PublicadorScreen()));
    await tester.pump();
    expect(find.text('Resolviendo tu sesión…'), findsOneWidget);
    await tester.pumpWidget(const MaterialApp(
        home: PublicadorScreen(segmentoInicial: 1)));
    await tester.pump();
    expect(find.text('Resolviendo tu sesión…'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
