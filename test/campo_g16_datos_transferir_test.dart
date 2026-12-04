/// Gestión 1.38 · CAMPO-G16: acceso rápido del staff a
/// los datos para transferir desde la principal.
///
/// Palabra de Jc (2026-11-20 19:31): «los entrenadores
/// deberían tener acceso a ver los datos de a donde se
/// debe transferir de forma más rápida quizás con un
/// botón en la pantalla principal como había antes».
/// El botón existió: la loseta «Transferencia»
/// (Icons.account_balance_rounded) de la rejilla de
/// herramientas de la principal, viva hasta la 1.31 y
/// retirada en la cáscara de la 1.32 sin redistribuir el
/// destino; la pantalla quedó huérfana y se retiró como
/// código muerto. En la 1.37 los datos volvieron solo
/// dentro del cobro por transferencia.
///
/// La 1.38 lo resuelve con una puerta sobria al final
/// del Mostrador — espejo de «Todas las secciones» —
/// visible para TODOS los roles y solo si hay tarjetas
/// configuradas, que abre la tarjeta de solo lectura de
/// siempre (TarjetaDatosTransferir) en un DialogoApp.
///
/// Este test bombea la HomeScreen REAL como entrenador
/// (sin sesión = no dueño) con el arnés de
/// banco_flujos (FFI sin isolate) y el ritual de
/// banco_widget (avanzar el tiempo falso, ventana
/// runAsync para los diálogos reales y descarte
/// determinista por el Navigator):
///  A) con tarjetas en los ajustes, la puerta aparece
///     al final del Mostrador y su diálogo enseña
///     BANDEC, BPA, móvil de confirmación y titular;
///  B) sin tarjetas, la puerta NO aparece ni bajando
///     el Mostrador hasta el final (regla de la casa:
///     filas en cero no aparecen).
///
/// ARGON-RESTO-B (B5): la cobertura que faltaba —
///  C) con solo móvil y titular (sin tarjetas), la
///     puerta tampoco aparece: su condición son las
///     TARJETAS, no que haya «algún dato»;
///  D) dentro del diálogo de la puerta no hay botones
///     de WhatsApp/SMS (sin cliente en contexto: B3) y
///     copiar un número funciona;
///  E) en la principal del DUEÑO, la puerta convive con
///     la de «Todas las secciones» al final del
///     Mostrador.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/app_log.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/permisos_entrenador.dart';
import 'package:ironbody_gym/ui/home.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> _sembrarPermisosBanco() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(
      'cache_permisos_entrenador_json@',
      jsonEncode({
        'can_cobrar_pagos': true,
        'can_inscribir_clientes': true,
        'can_editar_fichas': true,
        'can_gestionar_turnos': true,
        'can_registrar_gastos': true,
        'can_vender_suplementos': true,
        'can_view_payroll': true,
      }));
  await prefs.setBool('cache_entrenador_activo@', true);
  await prefs.setBool('cache_entrenador_habilitado@', true);
  PermisosEntrenador().limpiar();
  await PermisosEntrenador().cargar();
}

/// BD fresca + permisos de banco; los ajustes varían
/// por escenario (con o sin tarjetas).
Future<void> _preparar(
    WidgetTester tester, Map<String, dynamic> ajustes) async {
  await tester.runAsync(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    SharedPreferences.setMockInitialValues({});
    final dir = await getDatabasesPath();
    try {
      await File(p.join(dir, 'ironbody.db')).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    await _sembrarPermisosBanco();
    await LocalDb.instance.db;
    await LocalDb.instance.setAjustes(ajustes);
  });
}

bool _aLaVista(Finder f) => f.hitTestable().evaluate().isNotEmpty;

/// Registro de errores de marco y drenado de desbordes:
/// el mismo mecanismo del test de CAMPO-G15 (a 420 dp
/// en el banco de widgets, la fuente de pruebas puede
/// desbordar filas que en el teléfono caben; solo se
/// tolera RenderFlex overflowed, nada más).
final _erroresMarco = <FlutterErrorDetails>[];

void _instalarRegistroErrores() {
  final original = FlutterError.onError;
  FlutterError.onError = (detalles) {
    _erroresMarco.add(detalles);
    original?.call(detalles);
  };
  addTearDown(() => FlutterError.onError = original);
}

void _drenarDesbordes(WidgetTester tester) {
  var exc = tester.takeException();
  while (exc != null) {
    final s = '$exc';
    expect(
        s.contains('RenderFlex overflowed') ||
            s.contains('Multiple exceptions'),
        isTrue,
        reason: 'excepción no tolerada en la principal: $exc');
    exc = tester.takeException();
  }
  for (final d in _erroresMarco) {
    expect('${d.exception}', contains('RenderFlex overflowed'),
        reason: 'error de marco no tolerado: ${d.exception}');
  }
  _erroresMarco.clear();
}

/// El ritual de banco_widget para la Home real: avanzar
/// el tiempo falso agota los temporizadores pendientes
/// y la ventana runAsync deja llegar los diálogos
/// reales (permisos / «Lo nuevo»), que se descartan por
/// el Navigator hasta la ruta raíz, sin hit-test.
Future<void> _abrirPrincipal(WidgetTester tester) async {
  await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(seconds: 11));
  }
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(seconds: 2));
    // Cierre 1.43: el porte del actualizador registra
    // en AppLog el fallo del refresco de la oferta al
    // entrar en la principal; ese registro arma el
    // temporizador de vaciado (2 s) de AppLog, que el
    // invariante del arnés cobra como «temporizador
    // pendiente» al cerrar el test. reiniciar() lo
    // cancela y vacía el búfer: es el drenaje de ese
    // temporizador, como el de los futures FFI.
    await AppLog.reiniciar();
  });
  await tester.pump(const Duration(milliseconds: 300));
  for (var i = 0; i < 6; i++) {
    if (find.byType(AlertDialog).evaluate().isEmpty) break;
    Navigator.of(tester.element(find.byType(HomeScreen)))
        .popUntil((r) => r.isFirst);
    await tester.pump(const Duration(milliseconds: 400));
  }
  _drenarDesbordes(tester);
  expect(find.byKey(const ValueKey('marco-pilares')),
      findsOneWidget);
}

Finder _listaMostrador() => find.byWidgetPredicate((w) =>
    w is ListView &&
    w.key == const PageStorageKey<String>('mostrador-scroll'));

const _llavePuerta = ValueKey('home-datos-transferir');

/// Baja el Mostrador hasta que la puerta quede a la
/// vista (o se agoten los arrastres).
Future<bool> _bajarHastaLaPuerta(WidgetTester tester) async {
  final puerta = find.byKey(_llavePuerta);
  for (var i = 0; i < 14; i++) {
    if (_aLaVista(puerta)) return true;
    await tester.drag(_listaMostrador(), const Offset(0, -400));
    await tester.pump(const Duration(milliseconds: 300));
    _drenarDesbordes(tester);
  }
  return _aLaVista(puerta);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // El setUpAll de banco_flujos_test.dart, tal cual.
  setUpAll(() async {
    const canalEventos = EventChannel('com.llfbandit.app_links/events');
    const canalMensajes =
        MethodChannel('com.llfbandit.app_links/messages');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(canalEventos,
            MockStreamHandler.inline(onListen: (_, __) {}));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(canalMensajes, (_) async => null);
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
        url: 'http://127.0.0.1:9', anonKey: 'dummy');
  });

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform,
            (MethodCall call) async => null);
  });

  testWidgets(
      'G16-A: con tarjetas, la puerta «Datos para '
      'transferir» está al final del Mostrador del '
      'entrenador y abre la tarjeta completa',
      (tester) async {
    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.reset());
    _instalarRegistroErrores();

    await _preparar(tester, {
      'tarjeta_bandec': '9224069992732798',
      'tarjeta_bpa': '9205129975185449',
      'movil_confirmacion': '58191577',
      'titular': 'Julio Cesar (Jctr0602) Desarrollador del Sistema',
      'transferencia': 2500,
    });
    await _abrirPrincipal(tester);

    expect(await _bajarHastaLaPuerta(tester), isTrue,
        reason: 'la puerta debe existir al final del '
            'Mostrador cuando hay tarjetas configuradas');
    await tester.tap(find.byKey(_llavePuerta));
    await tester.pump(const Duration(milliseconds: 600));
    _drenarDesbordes(tester);

    // La tarjeta de siempre, entera: las dos tarjetas
    // agrupadas, el móvil de confirmación y el titular.
    expect(find.text('9224 0699 9273 2798'), findsOneWidget);
    expect(find.text('9205 1299 7518 5449'), findsOneWidget);
    expect(find.text('Móvil para confirmar: 58191577'),
        findsOneWidget);
    expect(
        find.text('Titular: Julio Cesar (Jctr0602) '
            'Desarrollador del Sistema'),
        findsOneWidget);

    await tester.tap(find.text('Cerrar'));
    await tester.pump(const Duration(milliseconds: 600));
    _drenarDesbordes(tester);
    // Drenaje real de futures FFI que sobrevivan al test.
    await tester.pump(const Duration(seconds: 3));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(seconds: 2));
      await AppLog.reiniciar();
    });
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets(
      'G16-B: sin tarjetas configuradas, la puerta no '
      'aparece ni al final del Mostrador', (tester) async {
    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.reset());
    _instalarRegistroErrores();

    await _preparar(tester, {'transferencia': 2500});
    await _abrirPrincipal(tester);

    // Bajar hasta el fondo de verdad: arrastres de
    // sobra (el contenido del Mostrador de un entrenador
    // sin datos es corto) y la puerta no debe existir.
    for (var i = 0; i < 10; i++) {
      await tester.drag(_listaMostrador(), const Offset(0, -400));
      await tester.pump(const Duration(milliseconds: 300));
      _drenarDesbordes(tester);
    }
    expect(find.byKey(_llavePuerta), findsNothing,
        reason: 'sin tarjetas no hay puerta: las filas '
            'en cero no aparecen');
    await tester.pump(const Duration(seconds: 3));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(seconds: 2));
      await AppLog.reiniciar();
    });
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets(
      'G16-C (B5): con solo móvil y titular, sin '
      'tarjetas, la puerta tampoco aparece',
      (tester) async {
    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.reset());
    _instalarRegistroErrores();

    await _preparar(tester, {
      'movil_confirmacion': '58191577',
      'titular': 'Julio Cesar (Jctr0602) Desarrollador del Sistema',
      'transferencia': 2500,
    });
    await _abrirPrincipal(tester);

    for (var i = 0; i < 10; i++) {
      await tester.drag(_listaMostrador(), const Offset(0, -400));
      await tester.pump(const Duration(milliseconds: 300));
      _drenarDesbordes(tester);
    }
    expect(find.byKey(_llavePuerta), findsNothing,
        reason: 'la condición de la puerta son las '
            'TARJETAS configuradas, no el móvil ni el '
            'titular');
    await tester.pump(const Duration(seconds: 3));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(seconds: 2));
      await AppLog.reiniciar();
    });
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets(
      'G16-D (B5+B3): el diálogo de la puerta no trae '
      'botones de envío y copiar funciona', (tester) async {
    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.reset());
    _instalarRegistroErrores();

    await _preparar(tester, {
      'tarjeta_bandec': '9224069992732798',
      'tarjeta_bpa': '9205129975185449',
      'movil_confirmacion': '58191577',
      'titular': 'Julio Cesar (Jctr0602) Desarrollador del Sistema',
      'transferencia': 2500,
    });
    await _abrirPrincipal(tester);

    expect(await _bajarHastaLaPuerta(tester), isTrue);
    await tester.tap(find.byKey(_llavePuerta));
    await tester.pump(const Duration(milliseconds: 600));
    _drenarDesbordes(tester);

    // B3: sin cliente en contexto no hay a quién
    // enviarle nada: los botones de WhatsApp/SMS no
    // existen en este diálogo (en el cobro, con
    // cliente, siguen vivos).
    expect(find.text('WhatsApp'), findsNothing,
        reason: 'la puerta de la principal no ofrece '
            'enviar: no hay destinatario');
    expect(find.text('SMS'), findsNothing);
    // Copiar sí: es el uso real de la puerta.
    final copiar = find.byWidgetPredicate((w) =>
        w is IconButton && w.tooltip == 'Copiar número');
    expect(copiar, findsNWidgets(2));
    await tester.tap(copiar.first);
    await tester.pump(const Duration(milliseconds: 600));
    _drenarDesbordes(tester);
    expect(find.textContaining('copiado'), findsOneWidget,
        reason: 'copiar un número desde la puerta '
            'confirma con su aviso');

    await tester.tap(find.text('Cerrar'));
    await tester.pump(const Duration(milliseconds: 600));
    _drenarDesbordes(tester);
    await tester.pump(const Duration(seconds: 3));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(seconds: 2));
      await AppLog.reiniciar();
    });
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets(
      'G16-E (B5): en la principal del dueño, la puerta '
      'convive con «Todas las secciones»', (tester) async {
    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.reset());
    _instalarRegistroErrores();

    await _preparar(tester, {
      'tarjeta_bandec': '9224069992732798',
      'tarjeta_bpa': '9205129975185449',
      'movil_confirmacion': '58191577',
      'titular': 'Julio Cesar (Jctr0602) Desarrollador del Sistema',
      'transferencia': 2500,
    });
    // Sesión del dueño (JWT con su telegram_id): la
    // principal es la del dueño, con su índice.
    String b64(Map<String, dynamic> m) => base64Url
        .encode(utf8.encode(jsonEncode(m)))
        .replaceAll('=', '');
    final jwt = '${b64({'alg': 'HS256', 'typ': 'JWT'})}.'
        '${b64({
          'sub': '00000000-0000-0000-0000-0000000000e6',
          'aud': 'authenticated',
          'exp': 4102444800,
          'iat': 1700000000,
          'email': 'jc@ironbody.local',
          'role': 'authenticated',
          'app_metadata': {
            'telegram_id': 735772141,
            'provider': 'email'
          },
        })}.firma';
    final sesion = jsonEncode({
      'access_token': jwt,
      'token_type': 'bearer',
      'expires_in': 3600,
      'refresh_token': 'refresh-x',
      'user': {
        'id': '00000000-0000-0000-0000-0000000000e6',
        'aud': 'authenticated',
        'email': 'jc@ironbody.local',
        'app_metadata': {
          'telegram_id': 735772141,
          'provider': 'email'
        },
        'user_metadata': <String, dynamic>{},
        'created_at': '2024-01-01T00:00:00.000Z',
      },
    });
    await tester.runAsync(() async {
      await Supabase.instance.client.auth.setInitialSession(sesion);
    });
    await _abrirPrincipal(tester);

    // Bajar hasta el final: las dos puertas viven al
    // final del Mostrador del dueño, una tras otra.
    final indice =
        find.byKey(const ValueKey('home-todas-secciones'));
    for (var i = 0; i < 22; i++) {
      if (_aLaVista(indice)) break;
      await tester.drag(_listaMostrador(), const Offset(0, -400));
      await tester.pump(const Duration(milliseconds: 300));
      _drenarDesbordes(tester);
    }
    expect(_aLaVista(indice), isTrue,
        reason: 'la puerta del índice existe en la '
            'principal del dueño');
    expect(find.byKey(_llavePuerta), findsOneWidget,
        reason: 'la puerta de datos para transferir '
            'convive con la del índice');
    await tester.pump(const Duration(seconds: 3));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(seconds: 2));
      await AppLog.reiniciar();
    });
    await tester.pump(const Duration(seconds: 3));
  });
}
