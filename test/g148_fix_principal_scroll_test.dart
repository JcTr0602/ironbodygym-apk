/// Gestión 1.48 · FIX-BANCO — regresión del blanco de
/// la Principal al hacer scroll (banco Android real,
/// 2026-12-11, INFORME_BANCO_148.md).
///
/// Causa raíz: al cruzar el umbral de scroll (140 dp),
/// `_alDesplazar` compacta el Dock (F3H-07) y el
/// `AnimatedSize` que lo envuelve MIDE a su hijo con
/// alto sin límite para animar el cambio de tamaño.
/// La fila compacta del Dock llevaba
/// `crossAxisAlignment: stretch`, que pasaba ese alto
/// infinito al `Material` de «Cobrar»
/// (RenderPhysicalShape): «BoxConstraints forces an
/// infinite height» y el layout entero del pilar
/// quedaba sin tamaño ni pintura — cuerpo y Dock en
/// blanco, sin recuperación al invertir el scroll
/// (en release el error va al manejador propio: ni
/// rastro en logcat). La corrección: la fila compacta
/// ya no estira (CrossAxisAlignment.center); la
/// pastilla conserva su alto intrínseco al medir.
///
/// Este test monta la Home REAL hasta su estado
/// cargado (el arnés clásico se quedaba en el
/// esqueleto: hace falta alternar runAsync/pump hasta
/// que la carga aterriza), hace scroll cruzando el
/// umbral de compactado y exige: sin errores de layout
/// y contenido CON TAMAÑO (pintable) tras bajar y tras
/// volver a subir. Sin la corrección, la bajada trae
/// el error de alto infinito y las secciones quedan
/// sin layout: el test cae en rojo.
///
/// 1.51 (punto n.º 40, reabierto por Jc en campo):
/// el contrato del compacto cambió — ya no deja solo
/// «Cobrar»: con la pantalla desplazada TODAS las
/// acciones del Dock siguen presentes a un toque. El
/// tramo de la bajada de este test lo afirma ahora
/// así; la protección FIX-BANCO (sin blanco, sin
/// errores, suelo de 48) queda intacta.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/home.dart';
import 'package:ironbody_gym/ui/marco.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _jwtDeMentira(String email, int telegramId) {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64({
    'sub': '00000000-0000-0000-0000-0000000000aa',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
  });
  return '$header.$payload.firma-de-mentira';
}

Future<void> _fijarSesion(
    String email, int telegramId, String nombre) async {
  final sesion = jsonEncode({
    'access_token': _jwtDeMentira(email, telegramId),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000aa',
      'aud': 'authenticated',
      'email': email,
      'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
      'user_metadata': {'nombre': nombre, 'telegram_id': telegramId},
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await Supabase.instance.client.auth.setInitialSession(sesion);
}

/// Corre [accion] recogiendo los errores de Flutter
/// que ocurran durante ella y restaurando el manejador
/// al salir (el marco de tests exige el manejador
/// original fuera de la captura, también antes de
/// cualquier expect). El «overflowed» de la cabecera
/// con las fuentes del arnés es ruido preexistente
/// ajeno a esta pieza y se filtra nombrándolo.
Future<List<String>> _capturandoErrores(
    Future<void> Function() accion) async {
  final errores = <String>[];
  final previo = FlutterError.onError;
  FlutterError.onError = (detalles) {
    final msg = detalles.exceptionAsString();
    if (!msg.contains('overflowed')) errores.add(msg);
  };
  try {
    await accion();
  } finally {
    FlutterError.onError = previo;
  }
  return errores;
}

/// La carga de la Home solo aterriza alternando tiempo
/// real (la BD ffi) y frames: el arnés histórico se
/// quedaba en el esqueleto por no hacerlo.
Future<void> _hastaCargada(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump(const Duration(milliseconds: 300));
    if (find
        .byKey(const ValueKey('home-cargando-esqueleto'))
        .evaluate()
        .isEmpty) {
      return;
    }
  }
  fail('la Home no salió del esqueleto en el arnés');
}

Future<void> _drenar(WidgetTester tester) async {
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(seconds: 1));
  });
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(seconds: 11));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
  });

  setUp(() async {
    final dir = await getDatabasesPath();
    final dbPath = p.join(dir, 'ironbody.db');
    try {
      await File(dbPath).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
  });

  testWidgets(
      'la Principal NO se queda en blanco al bajar '
      '(compactado del Dock) ni al volver a subir',
      (tester) async {
    await tester.runAsync(() async {
      await _fijarSesion('jctr0602@ironbody.gym', 735772141, 'Jc');
    });
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await _capturandoErrores(() async {
      await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
      await _hastaCargada(tester);
    });

    final lista =
        find.byKey(const PageStorageKey<String>('mostrador-scroll'));
    expect(lista, findsOneWidget);
    // Testigo de pintura: el bloque «hoy-accion» va
    // siempre montado en la vista del dueño y dentro
    // del primer pliegue (la rejilla de puertas queda
    // bajo el pliegue y el ListView perezoso aún no la
    // construye). Que su render object TENGA tamaño
    // es lo que separa «pintado» de «en blanco».
    final accion = find.byKey(const ValueKey('hoy-accion'));
    expect(accion, findsOneWidget);
    expect((tester.renderObject(accion) as RenderBox).hasSize, isTrue,
        reason: 'antes del scroll, el cuerpo está '
            'tendido (tiene tamaño)');
    expect(find.byType(DockMostrador), findsOneWidget);
    expect(find.text('Servicio'), findsOneWidget,
        reason: 'el Dock abre desplegado');

    // UN swipe hacia arriba cruzando el umbral de
    // compactado (140 dp): la firma exacta del banco.
    final erroresBajada = await _capturandoErrores(() async {
      await tester.drag(lista, const Offset(0, -250));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
    });

    expect(erroresBajada, isEmpty,
        reason: 'al compactarse el Dock ningún layout '
            'puede reventar (alto infinito / sin '
            'tamaño): $erroresBajada');
    Finder enElDock(String texto) => find.descendant(
        of: find.byType(DockMostrador), matching: find.text(texto));
    expect(enElDock('Servicio'), findsOneWidget,
        reason: '1.51 (n.º 40): el Dock SÍ se compactó '
            '(el gesto ocurrió) pero ya no deja solo '
            '«Cobrar»: «Servicio» sigue a un toque con '
            'la pantalla desplazada');
    expect(enElDock('Inscribir'), findsOneWidget,
        reason: '1.51 (n.º 40): «Inscribir» también '
            'sigue presente en el Dock compacto');
    expect(enElDock('Recogida'), findsOneWidget,
        reason: '1.51 (n.º 40): «Recogida» del dueño '
            'también sigue presente en el Dock compacto');
    expect((tester.renderObject(accion) as RenderBox).hasSize, isTrue,
        reason: 'tras bajar, el cuerpo sigue tendido: '
            'sin tamaño no hay pintura (el blanco del '
            'banco)');
    expect(tester.getSize(find.byType(DockMostrador)).height,
        greaterThanOrEqualTo(48),
        reason: 'el Dock compacto conserva su suelo '
            'de 48 dp');

    // El scroll inverso del banco: tampoco recuperaba.
    final erroresSubida = await _capturandoErrores(() async {
      await tester.drag(lista, const Offset(0, 250));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
    });

    expect(erroresSubida, isEmpty,
        reason: 'al desplegarse el Dock tampoco puede '
            'reventar el layout: $erroresSubida');
    expect(find.text('Servicio'), findsOneWidget,
        reason: 'al volver arriba el Dock se despliega');
    expect((tester.renderObject(accion) as RenderBox).hasSize, isTrue,
        reason: 'tras volver a subir, el cuerpo sigue '
            'tendido y pintable');

    await _capturandoErrores(() => _drenar(tester));
  });
}
