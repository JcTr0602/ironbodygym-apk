/// Y2 · D-01 — la pantalla de bloqueo ante el PIN dañado.
///
/// Con el guardado v2 malformado sembrado, teclear el PIN
/// NO puede terminar en «PIN incorrecto»: el mensaje es el
/// propio del daño, en lenguaje sencillo, guiando a
/// «Olvidé mi PIN». Y se dice desde la apertura, sin esperar
/// a que el usuario queme un intento.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/perfil.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/pin_lock.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('D-01 · PinLockScreen con el PIN dañado dice '
      'que está dañado y guía a «Olvidé mi PIN»', (t) async {
    t.view.physicalSize = const Size(420, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    // Sin sesión: la clave del hash es la base, sin sufijo.
    SharedPreferences.setMockInitialValues({
      'seg_pin_hash':
          r'v2$0123456789abcdef0123456789abcdef${_hashPinV2(pin, salt)}',
    });
    await t.runAsync(() async {
      try {
        await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'x');
      } catch (_) {}
    });
    const canal = MethodChannel('ironbody/seguridad');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(canal, (call) async {
      if (call.method == 'elapsedRealtime') return 0;
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(canal, null);
    });

    await t.pumpWidget(MaterialApp(
      theme: AppTema.sol(),
      home: const PinLockScreen(),
    ));
    await t.pumpAndSettle();

    expect(find.text(PerfilService.mensajePinDanado), findsOneWidget,
        reason: 'el daño se nombra al abrir, no tras quemar '
            'intentos contra «PIN incorrecto»');
    expect(find.text('PIN incorrecto'), findsNothing);

    // Teclear el PIN (correcto para el usuario) tampoco
    // degrada el mensaje a «PIN incorrecto».
    for (final d in ['1', '2', '3', '4']) {
      await t.tap(find.text(d));
      await t.pump();
    }
    await t.pumpAndSettle();
    expect(find.text('PIN incorrecto'), findsNothing);
    expect(find.text(PerfilService.mensajePinDanado), findsOneWidget);
    expect(find.text('Olvidé mi PIN'), findsOneWidget,
        reason: 'la salida guiada queda visible y alcanzable');

    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
  });
}
