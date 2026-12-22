/// Yunque Exhaustivo 1.37 · X3-01 (ALTA) + X3-04 (BAJA),
/// pantalla `VentaSuplementoInscripcionScreen`:
///
/// - X3-01: en la base, `_confirmar` abría con awaits y la
///   guarda `_guardando` se activaba recién tras el diálogo
///   de confirmación, con un `opUuid` nuevo en cada intento:
///   dos toques abrían dos flujos y encolaban DOS ops
///   (cliente duplicado + venta duplicada + stock ×2). La
///   corrección hereda el patrón de Inscribir: guarda a la
///   ENTRADA de `_confirmar` y UUID de intento reutilizado.
///   Este test toca el botón dos veces y exige UN diálogo,
///   UNA op encolada y el stock descontado UNA vez.
///
/// - X3-04: el diálogo final afirmaba «mes gratis…
///   encolados» aunque la promo estuviera inactiva. Sin
///   promo, el cierre dice «Cliente y venta quedaron
///   encolados» y no promete mes gratis; con promo activa,
///   el mes gratis sí se nombra.
///
/// Arnés: testWidgets corre en zona FakeAsync y el flujo
/// hace E/S real (BD ffi, refresco de permisos) — las
/// esperas reales viven dentro de `tester.runAsync`, como
/// en yunque_b_ser_test.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/permisos_entrenador.dart';
import 'package:ironbody_gym/ui/venta_suplemento_inscripcion.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void _mockAppLinks() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockStreamHandler(
          const EventChannel('com.llfbandit.app_links/events'),
          MockStreamHandler.inline(onListen: (args, events) {}));
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
          const MethodChannel('com.llfbandit.app_links/messages'),
          (call) async => null);
}

/// BD vacía con el suplemento (stock 10) y la foto de
/// permisos con `can_vender_suplementos` Y
/// `can_inscribir_clientes` (las dos guardas de entrada del
/// flujo las exigen desde la 1.39 G4-04; sin sesión, la
/// caché por usuario usa el sufijo '@').
Future<void> _preparar(WidgetTester tester, {bool promo = false}) async {
  _mockAppLinks();
  SharedPreferences.setMockInitialValues({
    'cache_permisos_entrenador_json@':
        jsonEncode({
          'can_vender_suplementos': true,
          'can_inscribir_clientes': true,
        }),
    'cache_entrenador_activo@': true,
    'cache_entrenador_habilitado@': true,
  });
  await tester.runAsync(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    try {
      await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
    } catch (_) {}
    final dir = await getDatabasesPath();
    try {
      await File(p.join(dir, 'ironbody.db')).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
    await LocalDb.instance.upsertMirror('suplementos', 5, {
      'id': 5,
      'nombre': 'Proteína X',
      'stock': 10,
      'precio': 100,
    }, 1);
    if (promo) {
      await LocalDb.instance.setAjustes({'promo_suplementos': 1});
    }
    PermisosEntrenador().limpiar();
    await PermisosEntrenador().cargar();
    expect(PermisosEntrenador().canVenderSuplementos, isTrue,
        reason: 'el arnés necesita el permiso de vender');
  });
}

Future<void> _montar(WidgetTester tester, String nombre) async {
  await tester.pumpWidget(const MaterialApp(
    home: VentaSuplementoInscripcionScreen(
      suplemento: {
        'id': 5,
        'nombre': 'Proteína X',
        'stock': 10,
        'precio': 100,
      },
      cantidad: 1,
      precio: 100,
      moneda: 'CUP',
      precioOficial: 100,
    ),
  ));
  await tester.pump();
  await tester.enterText(find.byType(TextField).first, nombre);
  await tester.pump();
}

/// Espera (con E/S real entre bombas) a que [buscador]
/// encuentre algo, hasta ~6 s: el flujo hace E/S real y una
/// espera fija quedaba corta según la carga de la máquina.
Future<void> _esperar(WidgetTester tester, Finder buscador) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump();
    if (buscador.evaluate().isNotEmpty) return;
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
  }
  await tester.pump();
}

/// F3B-13 (CONTRATO MOVIDO): el primario del formulario
/// pasó a «Revisar la inscripción + venta» y la
/// confirmación vive en la vista de revisión de la MISMA
/// pantalla (recibo sin modal intermedio); [veces] cuenta
/// los toques sobre el «Confirmar inscripción + venta»
/// DE LA REVISIÓN, y el flujo llega directo al diálogo
/// final «Inscripción en cola».
Future<void> _tocarConfirmar(WidgetTester tester, int veces) async {
  // 1.53: el primario nace en «Leyendo la mensualidad…»
  // mientras _cargarAjustes resuelve; el viaje espera a
  // que el botón real aparezca antes de tocarlo.
  await _esperar(
      tester, find.text('Revisar la inscripción + venta'));
  await tester.runAsync(() async {
    await tester.tap(find.text('Revisar la inscripción + venta'));
  });
  await _esperar(
      tester, find.text('Confirmar inscripción + venta'));
  await tester.runAsync(() async {
    for (var i = 0; i < veces; i++) {
      await tester.tap(find.text('Confirmar inscripción + venta'));
    }
  });
  await _esperar(tester, find.byType(Dialog));
}

/// F3B-13: ya no hay diálogo de confirmación que confirmar
/// — confirmar en la revisión encola y abre directamente
/// el diálogo final; aquí solo se espera a que aparezca.
Future<void> _confirmarDialogo(WidgetTester tester) async {
  await _esperar(tester, find.text('Inscripción en cola'));
}

Future<List<Map<String, Object?>>> _opsEncoladas(
    WidgetTester tester) async {
  late List<Map<String, Object?>> ops;
  await tester.runAsync(() async {
    final db = await LocalDb.instance.db;
    ops = await db.query('ops_queue',
        where: 'tipo = ?', whereArgs: ['inscripcion_venta_suplemento']);
  });
  return ops;
}

Future<int> _stockActual(WidgetTester tester) async {
  late int stock;
  await tester.runAsync(() async {
    final db = await LocalDb.instance.db;
    final rows = await db.query('suplementos',
        columns: ['data'], where: 'id = ?', whereArgs: [5]);
    stock = ((jsonDecode(rows.first['data'] as String)
            as Map<String, dynamic>)['stock'] as num)
        .toInt();
  });
  return stock;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'X3-01: doble toque = un solo flujo, una sola op, un '
      'solo descuento de stock', (tester) async {
    await _preparar(tester);
    await _montar(tester, 'Cliente Doble Toque');

    await _tocarConfirmar(tester, 2);
    expect(find.byType(Dialog), findsOneWidget,
        reason: 'dos toques no pueden encolar dos veces: '
            'solo nace el diálogo final, una sola vez');

    await _confirmarDialogo(tester);
    expect(find.text('Inscripción en cola'), findsOneWidget);
    await tester.tap(find.text('Entendido'));
    await tester.pump();

    final ops = await _opsEncoladas(tester);
    expect(ops.length, 1,
        reason: 'una sola op inscripcion_venta_suplemento');
    expect(await _stockActual(tester), 9,
        reason: 'el stock se descuenta una sola vez');
  });

  testWidgets(
      'X3-04: sin promo activa, el diálogo final NO promete '
      'mes gratis', (tester) async {
    await _preparar(tester);
    await _montar(tester, 'Cliente Sin Promo');

    await _tocarConfirmar(tester, 1);
    expect(find.byType(Dialog), findsOneWidget);
    await _confirmarDialogo(tester);

    expect(find.text('Inscripción en cola'), findsOneWidget);
    expect(find.textContaining('Cliente y venta quedaron encolados'),
        findsOneWidget);
    expect(find.textContaining('mes gratis'), findsNothing,
        reason: 'sin promo activa el cierre no promete el mes '
            'gratis que el servidor no va a otorgar');
    await tester.tap(find.text('Entendido'));
    await tester.pump();
  });

  testWidgets(
      'X3-04: con promo activa, el diálogo final SÍ nombra el '
      'mes gratis', (tester) async {
    await _preparar(tester, promo: true);
    await _montar(tester, 'Cliente Con Promo');

    await _tocarConfirmar(tester, 1);
    expect(find.byType(Dialog), findsOneWidget);
    await _confirmarDialogo(tester);

    expect(find.text('Inscripción en cola'), findsOneWidget);
    expect(find.textContaining('mes gratis'), findsOneWidget,
        reason: 'con la promo activa el texto completo se '
            'conserva');
    await tester.tap(find.text('Entendido'));
    await tester.pump();
  });
}
