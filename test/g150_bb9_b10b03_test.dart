/// 1.50 (B10b-03, CONFIRMADA) — el teclado del PIN ya
/// no vive dentro del scroll: en pantalla corta, la
/// fila del 0 y borrar está visible y tocable sin
/// arrastrar sobre las propias teclas; lo que scrollea
/// es solo la cabecera.
///
/// Cáscara: la de los tests de PIN de la casa
/// (seguridad_137) — Supabase contra puerto muerto y el
/// canal de seguridad con el reloj monótono en cero.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/pin_lock.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('ironbody/seguridad'), (call) async {
      if (call.method == 'elapsedRealtime') return 0;
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('ironbody/seguridad'), null);
  });

  testWidgets(
      'B10b-03: en pantalla corta el teclado entero cabe sin scroll',
      (tester) async {
    final handle = tester.ensureSemantics();
    await tester.runAsync(() async {
      try {
        await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'x');
      } catch (_) {}
    });
    tester.view.physicalSize = const Size(360, 480);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.sol(),
      home: const PinLockScreen(),
    ));
    await tester.pumpAndSettle();

    // Ninguna tecla vive dentro del scroll de cabecera.
    final cero = find.text('0');
    expect(cero, findsOneWidget);
    expect(
        find.ancestor(
            of: cero, matching: find.byType(SingleChildScrollView)),
        findsNothing);
    // Y la fila baja (0 y Borrar) está DENTRO de la
    // pantalla: no hay que desplazar nada para tocarla.
    expect(tester.getRect(cero).bottom, lessThanOrEqualTo(480));
    final borrar = find.byIcon(Icons.backspace_rounded);
    expect(borrar, findsOneWidget);
    expect(tester.getRect(borrar).bottom, lessThanOrEqualTo(480));
    // El pie fijo sigue visible bajo el teclado.
    expect(find.text('Olvidé mi PIN'), findsOneWidget);
    handle.dispose();
  });
}
