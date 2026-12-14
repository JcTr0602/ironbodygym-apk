/// 1.50 (B10b-01, MATIZADA) — la puerta de entrada
/// ancla su zona de acción al fondo: en un viewport
/// alto, «Entrar» y el pie viven abajo (hueco flexible
/// sobre el botón); en uno corto, el scroll sigue
/// mandando y todo se alcanza desplazando.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/login.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> montar(WidgetTester t, Size tamano) async {
    await t.runAsync(() async {
      try {
        await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'x');
      } catch (_) {}
    });
    t.view.physicalSize = tamano;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: LoginScreen()));
    await t.pump();
  }

  testWidgets('B10b-01: en viewport alto, Entrar vive en la mitad baja',
      (t) async {
    await montar(t, const Size(360, 800));
    final entrar = find.text('Entrar');
    expect(entrar, findsOneWidget);
    // Sin anclaje, el botón quedaba pegado a los campos
    // (~60 % del alto); anclado, su centro pasa del 75 %.
    expect(t.getCenter(entrar).dy, greaterThan(800 * 0.75));
    // El pie (versión) cierra la pantalla, al fondo.
    expect(find.textContaining('© Creado por'), findsOneWidget);
  });

  testWidgets('B10b-01: en viewport corto todo se alcanza con scroll',
      (t) async {
    await montar(t, const Size(360, 420));
    final scroll = find.byType(Scrollable);
    expect(scroll, findsWidgets);
    await t.scrollUntilVisible(find.text('Entrar'),
        120, scrollable: scroll.first);
    expect(find.text('Entrar'), findsOneWidget);
  });
}
