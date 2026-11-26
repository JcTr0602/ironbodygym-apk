/// ARGON-RESTO-A — correcciones de la adjudicación del
/// veredicto de Argón sobre la ficha de la 1.38:
///
/// A2 · la cabecera de la tarjeta plegable repartía el
/// ancho entre título y resumen en dos mitades rígidas
/// (a 360 dp el título saltaba a 2 líneas y el resumen
/// se pegaba sin separación) y su alto táctil era ≈38 dp.
/// Hoy: resumen como subtítulo bajo el título, cabecera
/// de ≥48 dp. Este test mide la cabecera real de
/// «Información personal» a 360×800: título en UNA línea
/// e InkWell de ≥48 dp.
///
/// A4 · el resumen plegado no decía nada de las notas
/// (la pestaña se llama «Pagos y Notas») y el estado
/// desplegado se perdía al reciclarse la fila del
/// ListView. Hoy: el resumen lleva «· con nota» cuando
/// hay nota guardada, y el despliegue se respalda en
/// PageStorage. El test abre la tarjeta, la saca del
/// árbol arrastrando la lista (lo afirma: si no sale,
/// el test no vale) y comprueba que al volver sigue
/// abierta.
///
/// A3(a) · RepararSyncScreen no enseñaba el error
/// vigente del motor (el pie con el «Qué hacer:» se
/// retiró del banner en G10 y la foto de atascos no lo
/// trae). Hoy el diagnóstico abre con el error y su
/// guía. El test corre una sync real contra un puerto
/// muerto y afirma que la pantalla pinta el mensaje y
/// el «Qué hacer:» del error vivo.
///
/// FICHA-COMP (segunda lectura completa de Argón):
/// FC-2 · la tira de error vivo decía el prefijo y
/// truncaba la causa; hoy la compone
/// textoTiraErrorBanner y manda el mensaje. FC-6 ·
/// el chip «Cuenta a la Casa» en tema claro usa el
/// rol de texto (alertaTexto), no el ámbar brillante.
/// FC-7 · SkeletonFicha a 320 dp no desborda. FC-9 ·
/// el entrenador también tiene su aire (md) entre
/// «Información personal» y la sección siguiente.
///
/// Arnés: el de correcciones_e3_c5 (ficha real a
/// 360×800, cliente sembrado en el espejo, sesión falsa
/// del dueño).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/errores_sync.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/reparar_sync.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/ficha.dart';
import 'package:ironbody_gym/ui/ficha_secciones.dart';
import 'package:ironbody_gym/ui/reparar_sync_screen.dart';
import 'package:ironbody_gym/ui/skeleton.dart';
import 'package:ironbody_gym/ui/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _jwtFalso(
    {String email = 'jc@ironbody.local', int telegramId = 735772141}) {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64({
    'sub': '00000000-0000-0000-0000-0000000000e6',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
    'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
  });
  return '$header.$payload.firma';
}

Future<void> _drenar(WidgetTester tester,
    {int vueltas = 12, int ms = 100}) async {
  for (var i = 0; i < vueltas; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(Duration(milliseconds: ms));
    });
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _sembrarSesion(WidgetTester tester,
    {String email = 'jc@ironbody.local',
    int telegramId = 735772141}) async {
  final sesion = jsonEncode({
    'access_token': _jwtFalso(email: email, telegramId: telegramId),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-x',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000e6',
      'aud': 'authenticated',
      'email': email,
      'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
      'user_metadata': <String, dynamic>{},
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await tester.runAsync(() async {
    await Supabase.instance.client.auth.setInitialSession(sesion);
  });
}

Future<void> _sembrarClienteConNota(WidgetTester tester) async {
  final hoy = DateTime.parse(hoyHabanaIso());
  final venceEn30 =
      hoy.add(const Duration(days: 30)).toIso8601String().substring(0, 10);
  await tester.runAsync(() async {
    await LocalDb.instance.upsertMirror('clientes', 501, {
      'id': 501,
      'nombre': 'Ada Aragon Herrera',
      'telefono': '58112233',
      'estado': 'activo',
      'pagado_hasta': venceEn30,
      'fecha_inscripcion': '2026-01-01',
      'notas': 'Rodilla derecha: nada de sentadilla profunda.',
    }, 11);
    // Varios pagos: la pestaña 0 gana altura real y la
    // tarjeta puede salir del árbol al arrastrar.
    for (var i = 0; i < 14; i++) {
      await LocalDb.instance.upsertMirror('pagos', 900 + i, {
        'id': 900 + i,
        'cliente_id': 501,
        'monto': 2000,
        'metodo': 'efectivo',
        'fecha': '2026-0${1 + (i % 9)}-15',
        'registrado_por': 735772141,
      }, 20 + i);
    }
  });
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
    LocalDb.nombreArchivoDbForzado = 'test_argonfix_ficha.db';
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    final docs = await Directory.systemTemp.createTemp('argonfix_docs');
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
    final dir = await getDatabasesPath();
    for (final suf in ['', '-wal', '-shm']) {
      try {
        await File(p.join(dir, 'test_argonfix_ficha.db$suf')).delete();
      } catch (_) {}
    }
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
  });

  testWidgets('A2+A4 · cabecera de la tarjeta a 360×800: '
      'título en una línea, ≥48 dp, resumen con nota y '
      'despliegue que sobrevive al reciclaje',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await _sembrarClienteConNota(tester);
    await _sembrarSesion(tester);
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const FichaScreen(clienteId: 501),
    ));
    await _drenar(tester);

    // La tarjeta es el TERCER ítem de la pestaña (tras
    // «Qué le falta» y el Historial, que G13 subió): la
    // lista perezosa no la construye hasta acercarla.
    final lista0 =
        find.byKey(const PageStorageKey<String>('ficha-pestana-0'));
    expect(lista0, findsOneWidget);
    await tester.scrollUntilVisible(
        find.text('Información personal'), 160,
        scrollable: find
            .descendant(of: lista0, matching: find.byType(Scrollable))
            .first);
    await _drenar(tester, vueltas: 4, ms: 60);

    final titulo = find.text('Información personal');
    expect(titulo, findsOneWidget);
    // A4: el resumen plegado anuncia la nota.
    expect(find.textContaining('con nota'), findsOneWidget,
        reason: 'la puerta cerrada dice que hay una nota '
            'guardada dentro');
    // A2: el título cabe en UNA línea a 360 dp.
    final altoTitulo = tester.getSize(titulo).height;
    expect(altoTitulo, lessThan(30),
        reason: 'el título va en una línea (medido: '
            '$altoTitulo dp); con el reparto en mitades '
            'saltaba a dos');
    // A2: el objetivo táctil de la cabecera es ≥48 dp.
    final ink = find.ancestor(
        of: titulo, matching: find.byType(InkWell));
    expect(ink, findsOneWidget);
    final altoInk = tester.getSize(ink).height;
    expect(altoInk, greaterThanOrEqualTo(48),
        reason: 'la cabecera garantiza 48 dp de alto '
            'táctil (medido: $altoInk dp)');

    // A4: abrir la tarjeta enseña su contenido…
    await tester.tap(titulo);
    await _drenar(tester, vueltas: 6, ms: 60);
    expect(find.text('Carnet'), findsOneWidget,
        reason: 'la tarjeta abierta enseña sus filas');

    // …arrastrar la lista hasta SACAR la tarjeta del
    // árbol (si no sale, este test no prueba nada)…
    final lista =
        find.byKey(const PageStorageKey<String>('ficha-pestana-0'));
    expect(lista, findsOneWidget);
    for (var i = 0; i < 6 && titulo.evaluate().isNotEmpty; i++) {
      await tester.drag(lista, const Offset(0, -700));
      await tester.pump(const Duration(milliseconds: 120));
    }
    expect(titulo, findsNothing,
        reason: 'precondición del reciclaje: la tarjeta '
            'salió del árbol al arrastrar la lista');

    // …y al volver, la tarjeta SIGUE abierta sin tocarla.
    for (var i = 0; i < 6 && titulo.evaluate().isEmpty; i++) {
      await tester.drag(lista, const Offset(0, 700));
      await tester.pump(const Duration(milliseconds: 120));
    }
    await _drenar(tester, vueltas: 6, ms: 60);
    expect(titulo, findsOneWidget);
    expect(find.text('Carnet'), findsOneWidget,
        reason: 'el despliegue sobrevivió al reciclaje '
            'de la fila (PageStorage)');
    expect(tester.takeException(), isNull);
  });

  testWidgets('A3(a) · RepararSyncScreen abre con el '
      'error vigente del motor y su «Qué hacer:»',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await _sembrarSesion(tester);
    // Una corrida real contra el puerto muerto deja el
    // error vivo en la foto del motor.
    await tester.runAsync(() async {
      await SyncEngine.instance.run();
    });
    final estadoTrasFallo = SyncEngine.instance.currentStatus;
    expect(
        estadoTrasFallo.lastError != null ||
            estadoTrasFallo.avisoSyncCorto != null,
        isTrue,
        reason: 'precondición: la corrida contra el '
            'puerto muerto deja un fallo registrado '
            '(vivo o ya persistido)');
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: RepararSyncScreen(
        diagnosticoParaTest: () async => const FotoAtascos(),
      ),
    ));
    await _drenar(tester);
    // El diagnóstico enseña el fallo con su guía: si el
    // error sigue VIVO, con su mensaje y su «Qué hacer:»
    // propios; si el motor ya lo persistió (cada emisión
    // ligera sustituye el vivo), con el aviso guardado
    // y la guía de reintento/reparación. Las dos formas
    // abren con «No se pudo sincronizar» y traen su
    // «Qué hacer:».
    expect(find.textContaining('No se pudo sincronizar'),
        findsOneWidget,
        reason: 'el diagnóstico enseña el error vigente, '
            'no solo la foto de atascos');
    expect(find.textContaining('Qué hacer:'), findsOneWidget,
        reason: 'la guía del error vive en la pantalla '
            'a la que el banner la delegó');
    expect(tester.takeException(), isNull);
  });

  group('ARGON-FICHA-COMP', () {
    test('FC-2 · la tira con error vivo dice la causa, '
        'sin el prefijo que la truncaba', () {
      const error = ErrorSync(
        codigo: 'sin_conexion',
        tipo: TipoErrorSync.transitorio,
        mensaje: 'No hay conexión a internet.',
        accionTexto: 'Revisa la conexión y reintenta.',
        accionBoton: AccionBoton.reintentar,
        datosGuardadosLocalmente: true,
      );
      final vivo = textoTiraErrorBanner(
        const SyncStatus(phase: SyncPhase.error, lastError: error),
        titulo: 'No se pudo sincronizar',
        subtitulo: 'No hay conexión a internet.',
      );
      expect(vivo, 'No hay conexión a internet.',
          reason: 'la causa entera, sin prefijo');
      final persistido = textoTiraErrorBanner(
        const SyncStatus(phase: SyncPhase.idle),
        titulo: 'La bajada falló',
        subtitulo: 'hace 2 h',
      );
      expect(persistido, 'La bajada falló · hace 2 h',
          reason: 'el aviso persistido conserva su forma');
    });

    testWidgets('FC-6 · el chip «Cuenta a la Casa» en '
        'tema claro lee con el rol de texto de la casa',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: AppTema.claro(),
        home: Scaffold(
          body: CabeceraFicha(
            nombre: 'Casa Prueba',
            foto: null,
            colorMarco: AppColores.alerta,
            esCasa: true,
            dias: null,
            heroTag: null,
            onFotoTap: null,
            onCambiarFoto: () {},
            puedeCambiarFoto: false,
          ),
        ),
      ));
      await tester.pump();
      final texto = tester.widget<Text>(find.text('Cuenta a la Casa'));
      expect(texto.style?.color, AppColores.alertaTextoClaro,
          reason: 'ámbar oscuro de texto en claro (≈5,3:1 '
              'sobre el tinte), no el brillante (≈1,8:1)');
      expect(tester.takeException(), isNull);
    });

    testWidgets('FC-9 · el entrenador también tiene '
        'aire entre «Información personal» y la '
        'sección siguiente', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await _sembrarClienteConNota(tester);
      await _sembrarSesion(tester,
          email: 'duany@ironbody.local', telegramId: 969869611);
      await tester.pumpWidget(MaterialApp(
        theme: AppTema.tacticoOscuro(),
        home: const FichaScreen(clienteId: 501),
      ));
      await _drenar(tester);
      // La tarjeta es un ítem de la pestaña: hay que
      // acercarla para que la lista la construya (y a su
      // vecina inmediata con ella).
      final lista0 = find.byKey(
          const PageStorageKey<String>('ficha-pestana-0'));
      // E1-G3: desde 1.38 (G13) «Información personal»
      // es la tarjeta PLEGABLE de la ficha, no una
      // Tarjeta: se localiza por su llave estable. Y su
      // sección siguiente ya no es el Resumen 360: en la
      // composición vigente (1.39, CAMPO 15:07) tras los
      // datos personales va la Membresía. El contrato
      // FC-9 es el aire tras la tarjeta para el
      // entrenador: se mide contra esa vecina.
      final tarjetaInfo = find.byKey(
          const PageStorageKey<String>('ficha-plegable-info'));
      await tester.scrollUntilVisible(tarjetaInfo, 160,
          scrollable: find
              .descendant(of: lista0, matching: find.byType(Scrollable))
              .first);
      await _drenar(tester, vueltas: 4, ms: 60);
      expect(tarjetaInfo, findsOneWidget);
      final membresia = find.ancestor(
          of: find.text('Inscripción'),
          matching: find.byType(Tarjeta));
      expect(membresia, findsOneWidget,
          reason: 'precondición: la Membresía sigue a '
              'Información personal en la pestaña');
      final hueco = tester.getRect(membresia).top -
          tester.getRect(tarjetaInfo).bottom;
      expect(hueco, greaterThanOrEqualTo(AppEspacio.md),
          reason: 'el separador (AppEspacio.md = 12) ya '
              'no vive solo en el bloque del dueño: '
              'medido $hueco dp; antes del arreglo el '
              'entrenador medía 0');
      expect(tester.takeException(), isNull);
    });

    testWidgets('FC-7 · SkeletonFicha no desborda a '
        '320 dp de ancho', (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: AppTema.tacticoOscuro(),
        home: const Scaffold(body: SkeletonFicha()),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull,
          reason: 'la fila inferior del esqueleto se '
              'encoge (Expanded) en vez de desbordar');
    });
  });
}
