/// 1.37 · Frente de seguridad — la pantalla de bloqueo.
///
/// 137-04 (G06-31, ADJ-18): la ventana del PIN no tenía
/// FLAG_SECURE: el teclado del PIN salía en cualquier
/// captura y en la vista de apps recientes. Fijado aquí
/// por el contrato del canal: al montar la pantalla se
/// pide «activarSeguro» y al desmontarla «desactivar
/// Seguro» (el resto de la app vuelve a ser capturable,
/// p. ej. para compartir tarjetas).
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

  testWidgets(
      '137-04 · PinLockScreen activa la ventana segura '
      'al entrar y la desactiva al salir', (t) async {
    t.view.physicalSize = const Size(420, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    await t.runAsync(() async {
      try {
        await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'x');
      } catch (_) {}
    });

    const canal = MethodChannel('ironbody/seguridad');
    final llamadas = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(canal, (call) async {
      llamadas.add(call.method);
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
    expect(find.byType(PinLockScreen), findsOneWidget);
    expect(llamadas, contains('activarSeguro'),
        reason: 'al montar el bloqueo se pide FLAG_SECURE');
    expect(llamadas, isNot(contains('desactivarSeguro')));

    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
    expect(llamadas, contains('desactivarSeguro'),
        reason: 'al salir del bloqueo la ventana vuelve '
            'a ser normal');
    expect(llamadas.indexOf('activarSeguro'),
        lessThan(llamadas.indexOf('desactivarSeguro')),
        reason: 'primero se activa y luego se desactiva');
  });
}
