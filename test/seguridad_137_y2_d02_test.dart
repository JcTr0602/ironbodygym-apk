/// Y2 · D-02 — FLAG_SECURE en el modal del PIN de acceso.
///
/// 137-04 protegió la pantalla de bloqueo, pero el PIN de
/// acceso de un cliente se muestra EN CLARO en
/// `mostrarModalPin` sobre una ventana sin proteger: una
/// captura o la miniatura de recientes fija una credencial
/// temporal viva. Fijado aquí por el contrato del canal: al
/// mostrarse el modal se pide «activarSeguro» y al cerrarse
/// — por su botón o por cualquier otra vía — «desactivar
/// Seguro», con el mismo patrón de ciclo de vida de
/// PinLockScreen (initState/dispose).
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/modal_pin_acceso.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<List<String>> montarModal(WidgetTester t) async {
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
    // El botón de cierre lee el portapapeles (solo limpia
    // si aún contiene este PIN): sin mock del canal de
    // plataforma, esa lectura nunca vuelve bajo fake-async
    // y el cierre no se puede ejercitar.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform,
            (call) async => null);
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });
    await t.pumpWidget(MaterialApp(
      theme: AppTema.sol(),
      home: Builder(
        builder: (ctx) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => mostrarModalPin(
                  ctx, '123456', '53123456', 'Cliente Prueba'),
              child: const Text('Abrir modal'),
            ),
          ),
        ),
      ),
    ));
    await t.tap(find.text('Abrir modal'));
    await t.pumpAndSettle();
    expect(find.text('PIN de acceso'), findsOneWidget);
    return llamadas;
  }

  testWidgets('D-02 · el modal activa la ventana segura al '
      'mostrarse y la desactiva al cerrarse por su botón',
      (t) async {
    final llamadas = await montarModal(t);
    expect(llamadas, contains('activarSeguro'),
        reason: 'al mostrarse el modal se pide FLAG_SECURE');
    expect(llamadas, isNot(contains('desactivarSeguro')),
        reason: 'mientras el modal vive, la ventana sigue '
            'protegida');

    await t.tap(find.text('Ya lo envié (Cerrar)'));
    await t.pumpAndSettle();
    expect(find.text('PIN de acceso'), findsNothing);
    expect(llamadas, contains('desactivarSeguro'),
        reason: 'al cerrarse, la ventana vuelve a ser normal');
    expect(llamadas.indexOf('activarSeguro'),
        lessThan(llamadas.indexOf('desactivarSeguro')));
  });

  testWidgets('D-02 · si el modal se desmonta por otra vía, '
      'la ventana tampoco queda protegida', (t) async {
    final llamadas = await montarModal(t);
    expect(llamadas, contains('activarSeguro'));

    // Ruta alternativa: el árbol entero se repliega (p. ej.
    // cierre de sesión con el modal abierto). El dispose
    // del modal debe soltar la ventana igualmente.
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
    expect(llamadas, contains('desactivarSeguro'),
        reason: 'ninguna vía de cierre deja FLAG_SECURE '
            'puesto para el resto de la app');
  });
}
