// 1.53 · Cura adjudicada del enjambre de sync — D10-10.
//
// El rescate parcial del espejo se anunciaba como éxito
// total: tras rescatar, si el espejo ya no estaba vacío el
// diagnóstico se apagaba y la tarjeta desaparecía SIN pintar
// la palabra de rescate («parcial», P-GES-84); y el snackbar
// salía verde con «Datos recuperados» aunque hubieran
// vuelto 5 de 200 clientes.
//
// La cura: el resultado parcial se dice y se pinta como
// parcial — snack en alerta con las cifras, y la palabra del
// rescate queda pintada en la nota de la tarjeta aunque el
// diagnóstico se apague.
//
// El test nace contra la conducta vieja: con la 1.52, este
// mismo escenario pintaba el snack verde de éxito y ninguna
// mención a «parcial» en pantalla.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/diagnostico_espejo.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/diagnostico_espejo_card.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> _esperarTexto(WidgetTester t, String texto,
    {int intentos = 60}) async {
  for (var i = 0;
      i < intentos && find.textContaining(texto).evaluate().isEmpty;
      i++) {
    await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    SharedPreferences.setMockInitialValues({});
    LocalDb.nombreArchivoDbForzado = 'test_curas153_d10.db';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
            const EventChannel('com.llfbandit.app_links/events'),
            MockStreamHandler.inline(onListen: (args, events) {}));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.llfbandit.app_links/messages'),
            (call) async => null);
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalDb.resetParaTest();
    final d = await LocalDb.instance.db;
    await d.delete('clientes');
    // Espejo vacío con testigo de 200: la tarjeta debe salir.
    await registrarTestigoClientes(200);
  });

  testWidgets('rescate de 5 de 200: se dice y se pinta PARCIAL',
      (t) async {
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TarjetaDiagnosticoEspejo(
          cicloSyncParaTest: () async {
            // La «bajada» del ciclo: vuelven solo 5 de los 200.
            final d = await LocalDb.instance.db;
            for (var i = 1; i <= 5; i++) {
              await d.insert(
                  'clientes', {'id': i, 'data': '{}', 'sync_seq': i});
            }
          },
        ),
      ),
    ));
    await _esperarTexto(t, 'Los clientes aparecen en cero');
    expect(find.text('Sincronizar ahora'), findsOneWidget);
    await t.tap(find.text('Sincronizar ahora'));

    // El aviso dice parcial, con las cifras — no el verde
    // de éxito total de la conducta vieja.
    await _esperarTexto(t, 'Rescate parcial');
    expect(
        find.textContaining(
            'Rescate parcial: volvieron 5 de los 200 clientes que había.'),
        findsOneWidget);
    expect(find.textContaining('Datos recuperados. Ya se ven los clientes.'),
        findsNothing,
        reason: 'un rescate parcial jamás se anuncia como éxito total');

    // Y la palabra del rescate queda PINTADA aunque el
    // diagnóstico se apague (el espejo ya no está vacío):
    // con la conducta vieja la tarjeta desaparecía en
    // silencio y la palabra jamás se veía.
    await _esperarTexto(t, 'Último rescate');
    expect(find.textContaining('Último rescate'), findsOneWidget);
    expect(find.textContaining('faltan clientes de los 200 que había'),
        findsOneWidget);
    expect(find.text('Los clientes aparecen en cero'), findsNothing,
        reason: 'el diagnóstico grande se apagó; queda la nota');
    await t.pumpWidget(const SizedBox());
  });
}
