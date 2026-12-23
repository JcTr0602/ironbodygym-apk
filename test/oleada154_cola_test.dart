/// Oleada 1 de la 1.54 · Reorganización de la sección
/// «Sincronización» (adjudicación de la auditoría
/// Helium+Neon, `gestion_152/auditoria_seccion_sync/`).
///
/// Piezas cubiertas, en el orden de la oleada:
/// P-05 (fotos visibles sin pliegue, pastilla sin ceros,
/// overflow de 32 px), P-08 (textos sin jerga), P-03
/// («Requiere atención» sobre «Por subir», dinero
/// primero, «Reintentar todos» acotado), P-06 (héroe
/// «solo faltan fotos» + «Ya subidas» plegado +
/// antigüedad en la cabecera de «Por subir»), P-01
/// (héroe compacto + estado «Sin conexión») y P-02
/// (fuera el panel de 4 contadores y el pliegue
/// «Resumen y detalle», con sus datos absorbidos).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/cola.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _jwtFalso(String email, int telegramId) {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64({
    'sub': '00000000-0000-0000-0000-0000000000e9',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
    'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
  });
  return '$header.$payload.firma-de-mentira';
}

Future<void> _sesion(WidgetTester tester,
    {required String email,
    required int telegramId,
    Map<String, dynamic> userMetadata = const {}}) async {
  final sesion = jsonEncode({
    'access_token': _jwtFalso(email, telegramId),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000e9',
      'aud': 'authenticated',
      'email': email,
      'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
      'user_metadata': userMetadata,
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await tester.runAsync(() async {
    await Supabase.instance.client.auth.setInitialSession(sesion);
  });
}

Future<void> _sesionDueno(WidgetTester tester) =>
    _sesion(tester, email: 'jc@ironbody.local', telegramId: 735772141);

Future<void> _bdVacia() async {
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, 'test_oleada154.db$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

Future<void> _pumps(WidgetTester tester, [int n = 16]) async {
  for (var i = 0; i < n; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pump(const Duration(milliseconds: 80));
  }
}

Future<void> _op({
  required String uuid,
  required String estado,
  String tipo = 'pago_mensual',
  required String ts,
  int? telegramId,
  String? error,
  String? resultadoServidor,
  String? proximoReintento,
  Map<String, dynamic> payload = const {'cliente_id': 7},
}) async {
  final db = await LocalDb.instance.db;
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': tipo,
    'payload': jsonEncode(payload),
    'estado': estado,
    'creada_ts': ts,
    if (telegramId != null) 'telegram_id': telegramId,
    if (error != null) 'error': error,
    if (resultadoServidor != null) 'resultado_servidor': resultadoServidor,
    if (proximoReintento != null) 'proximo_reintento': proximoReintento,
  });
}

Future<void> _foto({
  required String uuid,
  int clienteId = 7,
  String estado = 'pendiente',
  String creadoEn = '2026-12-21T07:30:00.000-04:00',
}) async {
  final archivo =
      await File('${Directory.systemTemp.path}/oleada154_$uuid.jpg')
          .create(recursive: true);
  await archivo.writeAsBytes([1, 2, 3]);
  final db = await LocalDb.instance.db;
  for (final tipo in ['thumb', 'display', 'original']) {
    await db.insert('fotos_cola', {
      'op_uuid': uuid,
      'tipo': tipo,
      'cliente_id': clienteId,
      'ruta_local': archivo.path,
      'estado': estado,
      'intentos': 0,
      'ultimo_error': null,
      'forzar_qos': 0,
      'creado_en': creadoEn,
      'actualizado_en': creadoEn,
    });
  }
}

String _ts(int hora, int minuto) =>
    '2026-12-21T${hora.toString().padLeft(2, '0')}:'
    '${minuto.toString().padLeft(2, '0')}:00.000-04:00';

/// 1.54 Diferencial (c) semilla relativa: instante de HOY
/// (el día de la corrida) hace [minutosAtras] minutos, con
/// el offset real de ese instante. La semilla fija
/// 2026-12-21 de _ts dejó de ser «hoy» al día siguiente y
/// el conteo «(H hoy)» de P-06 caía a cero: lo que el test
/// verifica (plegado, despliegue, separador «Hoy») no
/// cambia; cambia solo la fecha de la semilla.
String _tsRel(int minutosAtras) {
  final t = DateTime.now().subtract(Duration(minutes: minutosAtras));
  String d2(int n) => n.toString().padLeft(2, '0');
  final off = t.timeZoneOffset;
  final signo = off.isNegative ? '-' : '+';
  final offTxt =
      '$signo${d2(off.inMinutes.abs() ~/ 60)}:${d2(off.inMinutes.abs() % 60)}';
  return '${t.year}-${d2(t.month)}-${d2(t.day)}T${d2(t.hour)}:'
      '${d2(t.minute)}:${d2(t.second)}.000$offTxt';
}

/// 1.54 Diferencial (c): instante futuro en UTC con offset
/// explícito (+00:00). El futuro ingenuo de DateTime.now()
/// (sin zona) lo lee SQLite como UTC y, en hora de La
/// Habana, quedaba 5 h en el PASADO: la op nunca contaba
/// como retenida. Lo verificado no cambia.
String _futuroUtc(int minutos) {
  final t = DateTime.now().toUtc().add(Duration(minutes: minutos));
  String d2(int n) => n.toString().padLeft(2, '0');
  return '${t.year}-${d2(t.month)}-${d2(t.day)}T${d2(t.hour)}:'
      '${d2(t.minute)}:${d2(t.second)}.000+00:00';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    const dirFuentes =
        '/home/hatch/flutter-sdk/flutter/bin/cache/artifacts/material_fonts';
    final loader = FontLoader('Roboto');
    for (final f in [
      'Roboto-Regular.ttf',
      'Roboto-Medium.ttf',
      'Roboto-Bold.ttf'
    ]) {
      final bytes = await File('$dirFuentes/$f').readAsBytes();
      loader.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await loader.load();
    SharedPreferences.setMockInitialValues({});
    LocalDb.nombreArchivoDbForzado = 'test_oleada154.db';
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    final docs = await Directory.systemTemp.createTemp('oleada154_docs');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => docs.path);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
            const EventChannel('com.llfbandit.app_links/events'),
            MockStreamHandler.inline(onListen: (_, __) {}));
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await _bdVacia();
  });

  group('P-05 · fotos visibles', () {
    testWidgets(
        'a 420 dp, una foto pendiente NO desborda (residual '
        'de 32 px de la cura de la vista)', (tester) async {
      // Superficie alta a propósito: toda la pantalla se
      // construye en la primera pasada de layout (sin
      // scroll), así cualquier flex que desborde a 420 dp
      // salta aquí como excepción.
      tester.view.physicalSize = const Size(420, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        await _foto(uuid: 'foto-pend-1');
      });
      await _sesionDueno(tester);
      await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
      await _pumps(tester);
      expect(find.text('Fotos'), findsOneWidget);
      expect(tester.takeException(), isNull,
          reason: 'sin desbordamiento horizontal a 420 dp '
              'con la foto visible');
      await tester.pumpWidget(const SizedBox());
      await _pumps(tester, 4);
    });

    testWidgets(
        'con 1 foto, su fila se ve SIN tocar la tarjeta y la '
        'pastilla no imprime «0 subiendo»', (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        await _foto(uuid: 'foto-pend-1');
      });
      await _sesionDueno(tester);
      await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
      await _pumps(tester);
      await tester.scrollUntilVisible(find.text('Fotos'), 120,
          scrollable: find.byType(Scrollable).first);
      await _pumps(tester, 4);
      expect(find.textContaining('Solicitada'), findsOneWidget,
          reason: 'la fila de la foto nace visible (1–3 fotos '
              'no llevan pliegue)');
      expect(find.textContaining('0 subiendo'), findsNothing,
          reason: 'la pastilla omite cualquier contador en cero');
      expect(find.text('1 por subir'), findsOneWidget,
          reason: 'la pastilla dice «1 por subir» (glosario P-08)');
      await tester.pumpWidget(const SizedBox());
      await _pumps(tester, 4);
    });

    testWidgets(
        'con 5 fotos, nacen 2 visibles y el resto tras '
        '«Ver todas las fotos (5)»', (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        for (var i = 0; i < 5; i++) {
          await _foto(uuid: 'foto-pend-$i', clienteId: 7 + i);
        }
      });
      await _sesionDueno(tester);
      await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
      await _pumps(tester);
      await tester.scrollUntilVisible(find.text('Fotos'), 120,
          scrollable: find.byType(Scrollable).first);
      await _pumps(tester, 4);
      expect(find.textContaining('Solicitada'), findsNWidgets(2),
          reason: 'con ≥4 fotos solo las 2 primeras nacen '
              'visibles');
      expect(find.text('Ver todas las fotos (5)'), findsOneWidget);
      await tester.tap(find.text('Ver todas las fotos (5)'));
      await _pumps(tester, 4);
      expect(find.textContaining('Solicitada'), findsNWidgets(5),
          reason: 'un toque despliega el resto');
      await tester.pumpWidget(const SizedBox());
      await _pumps(tester, 4);
    });
  });

  group('P-08 · textos sin jerga', () {
    testWidgets(
        'el grupo de otro teléfono dice «usuario», no «actor»',
        (tester) async {
      await tester.runAsync(() async {
        // Op pendiente firmada por OTRO telegram: en la
        // vista del dueño va al grupo de ajenas.
        await _op(
            uuid: 'op-ajena-1',
            estado: 'pendiente',
            ts: _ts(7, 0),
            telegramId: 999);
      });
      await _sesionDueno(tester);
      await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
      await _pumps(tester);
      expect(find.text('De otro usuario en este teléfono · 1'),
          findsOneWidget);
      expect(find.textContaining('De otro actor'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await _pumps(tester, 4);
    });

    testWidgets(
        'los descartes por regla se nombran «No son fallos · K»',
        (tester) async {
      await tester.runAsync(() async {
        await _op(
          uuid: 'op-diseno-1',
          estado: 'rechazada',
          ts: _ts(7, 0),
          error: 'Liquidación del propio dueño no aceptada',
        );
      });
      await _sesionDueno(tester);
      await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
      await _pumps(tester);
      await tester.scrollUntilVisible(
          find.text('No son fallos · 1'), 120,
          scrollable: find.byType(Scrollable).first);
      await _pumps(tester, 4);
      expect(find.text('No son fallos · 1'), findsOneWidget);
      expect(find.textContaining('Descartadas por diseño'),
          findsNothing);
      await tester.pumpWidget(const SizedBox());
      await _pumps(tester, 4);
    });

    testWidgets(
        'la fila de foto ya no imprime el conteo de versiones',
        (tester) async {
      await tester.runAsync(() async {
        await _foto(uuid: 'foto-vers-1');
      });
      await _sesionDueno(tester);
      await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
      await _pumps(tester);
      await tester.scrollUntilVisible(find.text('Fotos'), 120,
          scrollable: find.byType(Scrollable).first);
      await _pumps(tester, 4);
      // La foto sembrada trae 3 variantes: la fila NO dice
      // «3 versiones» (el botón «Ver versiones» sí existe
      // y no es lo que se mide).
      expect(find.textContaining('3 versiones'), findsNothing);
      expect(find.textContaining('Solicitada'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await _pumps(tester, 4);
    });
  });

  group('P-03 · Requiere atención', () {
    Future<void> _pantallaAlta(WidgetTester tester) async {
      tester.view.physicalSize = const Size(420, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await _sesionDueno(tester);
      await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
      await _pumps(tester);
    }

    Future<String?> _estadoOp(WidgetTester tester, String uuid) async {
      return tester.runAsync<String?>(() async {
        final db = await LocalDb.instance.db;
        final r = await db.query('ops_queue',
            columns: ['estado'],
            where: 'op_uuid = ?',
            whereArgs: [uuid]);
        return r.isEmpty ? null : '${r.first['estado']}';
      });
    }

    testWidgets(
        'la sección va ANTES que «Por subir» y se llama '
        '«Requiere atención · N» sin sumar los de diseño',
        (tester) async {
      await tester.runAsync(() async {
        await _op(uuid: 'op-pend-1', estado: 'pendiente', ts: _ts(7, 0));
        await _op(
            uuid: 'op-error-1',
            estado: 'error',
            ts: _ts(7, 1),
            error: 'Sin conexión');
        await _op(
          uuid: 'op-diseno-1',
          estado: 'rechazada',
          ts: _ts(7, 0),
          error: 'Liquidación del propio dueño no aceptada',
        );
      });
      await _pantallaAlta(tester);
      // N = 1 (solo el error): el descarte por regla no suma.
      expect(find.text('Requiere atención · 1'), findsOneWidget);
      expect(find.textContaining('Qué falló'), findsNothing);
      final dyAtencion =
          tester.getTopLeft(find.text('Requiere atención · 1')).dy;
      final dyPorSubir =
          tester.getTopLeft(find.text('Por subir · 1')).dy;
      expect(dyAtencion < dyPorSubir, isTrue,
          reason: 'la atención va sobre la cola');
      await tester.pumpWidget(const SizedBox());
      await _pumps(tester, 4);
    });

    testWidgets(
        'dinero primero: la op con monto se pinta antes '
        'que la antigua sin dinero', (tester) async {
      await tester.runAsync(() async {
        await _op(
          uuid: 'op-plana-1',
          tipo: 'inscribir',
          estado: 'error',
          error: 'Sin conexión',
          ts: _ts(2, 0),
        );
        await _op(
          uuid: 'op-dinero-1',
          estado: 'error',
          error: 'Sin conexión',
          payload: {'monto': 4000},
          ts: _ts(7, 0),
        );
      });
      await _pantallaAlta(tester);
      final pago = find.textContaining('Pago');
      final inscripcion = find.textContaining('Inscripci');
      expect(pago, findsOneWidget);
      expect(inscripcion, findsOneWidget);
      expect(tester.getTopLeft(pago).dy <
          tester.getTopLeft(inscripcion).dy, isTrue,
          reason: 'el dinero manda en el orden de la sección');
      await tester.pumpWidget(const SizedBox());
      await _pumps(tester, 4);
    });

    testWidgets(
        '«Reintentar todos» reactiva error y revisión sin '
        'veredicto; la revisión CON veredicto no se toca',
        (tester) async {
      await tester.runAsync(() async {
        await _op(
            uuid: 'op-err-1',
            estado: 'error',
            ts: _ts(7, 0),
            error: 'Sin conexión');
        await _op(
            uuid: 'op-err-2',
            estado: 'error',
            ts: _ts(7, 5),
            error: 'Sin conexión');
        await _op(
          uuid: 'op-rev-veredicto',
          estado: 'necesita_revision',
          ts: _ts(7, 10),
          error: 'Cobro repetido el mismo día',
          resultadoServidor: '{"ok":false,"codigo":"REVISION"}',
        );
      });
      await _pantallaAlta(tester);
      final boton = find.byKey(const ValueKey('cola-reintentar-todos'));
      expect(boton, findsOneWidget);
      await tester.tap(boton);
      await _pumps(tester);
      await tester.runAsync(() =>
          Future<void>.delayed(const Duration(milliseconds: 700)));
      await _pumps(tester);
      // La reactivación del masivo es el UPDATE a pendiente
      // + el mismo push del botón individual. En este
      // arnés el «servidor» responde 400 y el motor, por
      // su tabla YS-1 (decisionAnte4xxPush), marca la op
      // 'rechazada' — la misma suerte que correría con el
      // «Reintentar» individual. Lo que la pieza promete
      // y este test fija: las de error SALEN de 'error'
      // (fueron reactivadas) y la revisión CON veredicto
      // jamás se toca.
      expect(await _estadoOp(tester, 'op-err-1'), isNot('error'));
      expect(await _estadoOp(tester, 'op-err-2'), isNot('error'));
      expect(await _estadoOp(tester, 'op-rev-veredicto'),
          'necesita_revision',
          reason: 'HB01R-01: con veredicto no se re-empuja');
      await tester.pumpWidget(const SizedBox());
      await _pumps(tester, 4);
    });

    testWidgets(
        'con menos de 2 reintentables el botón masivo no sale',
        (tester) async {
      await tester.runAsync(() async {
        await _op(
            uuid: 'op-err-solo',
            estado: 'error',
            ts: _ts(7, 0),
            error: 'Sin conexión');
      });
      await _pantallaAlta(tester);
      expect(find.byKey(const ValueKey('cola-reintentar-todos')),
          findsNothing,
          reason: 'con 1 reintentable el botón no sale');
      await tester.pumpWidget(const SizedBox());
      await _pumps(tester, 4);
    });

    testWidgets(
        'la revisión SIN veredicto sí entra en el masivo (H-08)',
        (tester) async {
      await tester.runAsync(() async {
        await _op(
            uuid: 'op-err-solo',
            estado: 'error',
            ts: _ts(7, 0),
            error: 'Sin conexión');
        await _op(
          uuid: 'op-rev-sin-veredicto',
          estado: 'necesita_revision',
          ts: _ts(7, 5),
          error: 'Sin respuesta del servidor',
        );
      });
      await _pantallaAlta(tester);
      final boton = find.byKey(const ValueKey('cola-reintentar-todos'));
      expect(boton, findsOneWidget);
      await tester.tap(boton);
      await _pumps(tester);
      await tester.runAsync(() =>
          Future<void>.delayed(const Duration(milliseconds: 700)));
      await _pumps(tester);
      // Como en el test hermano: lo que se fija es la
      // reactivación (salir del estado de fallo), no el
      // estado final tras el push contra el «servidor»
      // del arnés.
      expect(await _estadoOp(tester, 'op-err-solo'), isNot('error'));
      expect(await _estadoOp(tester, 'op-rev-sin-veredicto'),
          isNot('necesita_revision'),
          reason: 'H-08: la sin veredicto SÍ se reactiva');
      await tester.pumpWidget(const SizedBox());
      await _pumps(tester, 4);
    });
  });

  group('P-06 · Ya subidas y héroe de fotos', () {
    testWidgets(
        'si solo faltan fotos, el héroe lo dice: los cobros '
        'ya subieron', (tester) async {
      await tester.runAsync(() async {
        await _foto(uuid: 'foto-sola-1');
      });
      await _sesionDueno(tester);
      await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
      await _pumps(tester);
      expect(find.text('1 foto por subir'), findsOneWidget);
      expect(find.textContaining('Tus cobros y registros ya subieron'),
          findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await _pumps(tester, 4);
    });

    testWidgets(
        '«Ya subidas · N (H hoy)» nace plegada y despliega '
        'con un toque', (tester) async {
      tester.view.physicalSize = const Size(420, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        // 1.54 Diferencial (c): semilla relativa a hoy
        // (_tsRel): ambas aplicadas son de hoy a cualquier
        // fecha de corrida.
        await _op(
            uuid: 'op-subida-vieja',
            tipo: 'inscribir',
            estado: 'aplicada',
            ts: _tsRel(10));
        await _op(
            uuid: 'op-subida-nueva',
            estado: 'aplicada',
            ts: _tsRel(5));
      });
      await _sesionDueno(tester);
      await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
      await _pumps(tester);
      expect(find.text('Ya subidas · 2 (2 hoy)'), findsOneWidget);
      expect(find.textContaining('Última: Pago'), findsOneWidget);
      // Plegada: la fila de la inscripción no se pinta.
      expect(find.textContaining('Inscripci'), findsNothing);
      await tester.tap(find.text('Ya subidas · 2 (2 hoy)'));
      await _pumps(tester);
      expect(find.textContaining('Inscripci'), findsOneWidget);
      expect(find.text('Hoy'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await _pumps(tester, 4);
    });

    testWidgets(
        'la cabecera de «Por subir» dice la edad de la más '
        'antigua (ámbar si lleva 6 h o más)', (tester) async {
      // Sembrada a las 00:30 de hoy (formato de la casa,
      // con offset): a cualquier hora de corrida tras las
      // 06:30 lleva 6 h o más sin subir.
      await tester.runAsync(() async {
        await _op(uuid: 'op-vieja-1', estado: 'pendiente', ts: _ts(0, 30));
      });
      await _sesionDueno(tester);
      await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
      await _pumps(tester);
      expect(find.textContaining('Lleva'), findsOneWidget);
      expect(find.textContaining('sin subir'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await _pumps(tester, 4);
    });
  });

  group('P-01 · héroe compacto y retenidas inline', () {
    testWidgets(
        'el héroe ya no trae el párrafo guía de «puedes '
        'seguir trabajando»', (tester) async {
      await tester.runAsync(() async {
        await _op(uuid: 'op-pend-guia', estado: 'pendiente', ts: _ts(7, 0));
      });
      await _sesionDueno(tester);
      await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
      await _pumps(tester);
      expect(find.textContaining('Puedes seguir trabajando'),
          findsNothing);
      // Sin dato de conexión (null = no se sabe), el botón
      // es el primario de siempre.
      expect(find.text('Sincronizar ahora'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await _pumps(tester, 4);
    });

    testWidgets(
        'las retenidas viven como franja dentro de «Por '
        'subir», no como botón suelto', (tester) async {
      // 1.54 Diferencial (c): futuro en UTC con offset
      // explícito (_futuroUtc): el ingenuo sin zona se
      // leía como pasado en hora de La Habana.
      final futuro = _futuroUtc(5);
      await tester.runAsync(() async {
        await _op(
            uuid: 'op-retenida-1',
            estado: 'pendiente',
            ts: _ts(7, 0),
            proximoReintento: futuro);
      });
      await _sesionDueno(tester);
      await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
      await _pumps(tester);
      expect(find.text('Subir ya'), findsOneWidget);
      expect(find.textContaining('recién creada'), findsOneWidget);
      expect(find.textContaining('Subir ahora ('), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await _pumps(tester, 4);
    });
  });

  group('P-02 · fuera panel y pliegue', () {
    testWidgets(
        'con error y pendiente no hay panel de desenlaces '
        'ni «Resumen y detalle»', (tester) async {
      tester.view.physicalSize = const Size(420, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        await _op(
            uuid: 'op-err-p02',
            estado: 'error',
            ts: _ts(7, 0),
            error: 'fallo de red');
        await _op(uuid: 'op-pend-p02', estado: 'pendiente', ts: _ts(7, 5));
      });
      await _sesionDueno(tester);
      await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
      await _pumps(tester);
      expect(find.text('Resumen y detalle'), findsNothing);
      expect(find.text('Con error'), findsNothing);
      expect(find.text('Requiere atención · 1'), findsOneWidget);
      expect(find.text('Por subir · 1'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await _pumps(tester, 4);
    });
  });
}
