/// 1.38 · Auditoría de diseño, zona BUS (Buscar + Cola de
/// sincronización + Buzón/notificaciones).
///
/// DES-BU-01 (regla 6 de Jc: el estado se dice UNA sola
/// vez): en el Directorio, con la última bajada completa
/// a ≥24 h, la franja de resumen decía «Última bajada
/// completa: hace 1 d» y el cartel de lista vieja, justo
/// debajo, repetía el mismo dato («la última bajada
/// completa fue hace más de 24 h») con su botón. La
/// corrección: con el cartel visible manda el cartel (es
/// la superficie con la acción) y la franja calla su
/// secundario; sin cartel, la frescura sigue en la
/// franja como siempre (contrato SP-00).
///
/// DES-BU-02 (regla 6): en la tarjeta en vivo del Centro
/// de sincronización, el veredicto en reposo ya lleva la
/// cifra («Faltan N por subir») y la línea suelta
/// «N por subir» de debajo la repetía en la misma
/// tarjeta. La línea solo queda corriendo, cuando el
/// veredicto («Sincronizando ahora…») no lleva cifra.
/// La conducta en pantalla la cubre además la Jornada
/// S19 actualizada (jornada1_sync_test).
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/buscar.dart';
import 'package:ironbody_gym/ui/centro_sync.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> _bdVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfiNoIsolate;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  try {
    await File(p.join(dir, 'ironbody.db')).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

String _hace(Duration d) => isoHabana(ahoraHabana().subtract(d));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    const canalEventos = EventChannel('com.llfbandit.app_links/events');
    const canalMensajes = MethodChannel('com.llfbandit.app_links/messages');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
            canalEventos, MockStreamHandler.inline(onListen: (_, __) {}));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(canalMensajes, (_) async => null);
    try {
      await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
    } catch (_) {}
  });

  group('DES-BU-01 · Buscar: frescura y cartel no se repiten', () {
    Future<void> preparar(
        WidgetTester tester, Map<String, String> metas) async {
      await tester.runAsync(() async {
        await _bdVacia();
        for (final e in metas.entries) {
          await LocalDb.instance.setMeta(e.key, e.value);
        }
      });
      await tester.pumpWidget(const MaterialApp(home: BuscarScreen()));
      await tester.pumpAndSettle();
    }

    testWidgets(
        'con lista vieja (30 h): el cartel dice la bajada y '
        'la franja NO la repite', (tester) async {
      await preparar(tester, {
        'ultimo_pull_ts': _hace(const Duration(hours: 30)),
      });
      // El cartel, con su acción, está.
      expect(
          find.textContaining('la última bajada completa '
              'fue hace más de 24 h'),
          findsOneWidget);
      expect(find.text('Actualizar'), findsOneWidget);
      // La franja no repite el mismo dato encima.
      expect(find.textContaining('Última bajada completa: hace'),
          findsNothing,
          reason: 'DES-BU-01: la frescura de la franja '
              'duplicaba el dato del cartel');
    });

    testWidgets(
        'con bajada reciente (5 min): la frescura vive en '
        'la franja y no hay cartel', (tester) async {
      await preparar(tester, {
        'ultimo_pull_ts': _hace(const Duration(minutes: 5)),
      });
      expect(find.textContaining('Última bajada completa: hace 5 min'),
          findsOneWidget);
      expect(find.textContaining('hace más de 24 h'), findsNothing);
    });
  });

  group('DES-BU-02 · Centro: la cifra de pendientes, una vez', () {
    test('el veredicto en reposo ya lleva la cifra', () {
      expect(
          resumenMostradorSync(
              corriendo: false,
              pendientes: 3,
              enLinea: true,
              hayError: false,
              hayNovedades: false),
          'Faltan 3 por subir');
    });

    test('la línea suelta solo se pinta corriendo (fuente)', () {
      final src = File('lib/ui/centro_sync.dart').readAsStringSync();
      expect(src, contains('if (st.pending > 0 && corriendo)'),
          reason: 'DES-BU-02: sin la guarda, la línea '
              '«N por subir» repite la cifra del veredicto '
              'en la misma tarjeta');
    });
  });
}
