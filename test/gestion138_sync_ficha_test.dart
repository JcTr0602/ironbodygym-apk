/// 1.38 — G10 + G11 + G13 (campo 2026-11-20): la ficha
/// desaturada.
///
/// G10: el error de sync en el SyncBanner compartido ya
/// no es un AvisoEstado sólido de ~200 dp («cartel
/// gigante» en la captura de Jc) sino una tira compacta
/// de 48 dp: aviso y hora en UNA línea, «Reintentar»
/// con el mismo disparo de siempre y el detalle («Ver
/// qué quedó») al tocar la tira, que abre la misma
/// RepararSyncScreen. Sin fallo, no hay tira.
///
/// G11: la cabecera ya no es la banda credencial con el
/// nombre pintado SOBRE el logo centrado: fila de
/// identidad con avatar en miniatura y nombre e
/// insignia sobre superficie limpia; el alto deja de
/// depender de que haya foto.
///
/// G13: presupuesto vertical de la ficha real a
/// 360×800 — cabecera compacta + tira fina devuelven el
/// alto a las secciones: la lista de la pestaña pasa de
/// 97 dp (medido sobre la 1.37.1) a ver la Membresía
/// entera; el Historial sube tras «Qué le falta»;
/// Información personal y el Panel del dueño viven
/// PLEGADOS tras su puerta; la tarjeta «Acciones» sin
/// acciones (entrenador) no se pinta; «Cobrar» sigue
/// siendo el primario fijo.
///
/// Arneses: el de yunque3_banner_test (foto del motor
/// sembrada por metas) para el banner y el de
/// correcciones_e3_c5_banda_error_test (ficha real,
/// cliente en el espejo, sesión falsa de dueño) para la
/// ficha. Viewport de teléfono real: 360×800.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/ficha.dart';
import 'package:ironbody_gym/ui/ficha_acceso_app.dart';
import 'package:ironbody_gym/ui/ficha_secciones.dart';
import 'package:ironbody_gym/ui/medidas_cliente.dart';
import 'package:ironbody_gym/ui/reparar_sync_screen.dart';
import 'package:ironbody_gym/ui/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _jwtFalso() {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64({
    'sub': '00000000-0000-0000-0000-0000000000e6',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': 'jc@ironbody.local',
    'role': 'authenticated',
    'app_metadata': {'telegram_id': 735772141, 'provider': 'email'},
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

/// Siembra la foto «al día» (solo una sync buena) y la
/// publica como currentStatus (patrón yunque3: la foto
/// se cachea 3 s — la espera la invalida).
Future<void> _sembrarAlDia(WidgetTester tester) async {
  await tester.runAsync(() async {
    final db = LocalDb.instance;
    await db.setMeta('last_sync_ok',
        isoHabana(ahoraHabana().subtract(const Duration(minutes: 5))));
    await Future<void>.delayed(const Duration(seconds: 4));
    final s = await SyncEngine.instance.fotoEstado();
    expect(varianteBannerDe(s), VarianteBanner.alDia,
        reason: 'la siembra debe producir la foto al día');
  });
}

/// Siembra el error de bajada PERSISTIDO (el estado de
/// la captura de Jc: la app reabierta tras un fallo) y
/// publica la foto.
Future<void> _sembrarErrorPersistido(WidgetTester tester) async {
  await tester.runAsync(() async {
    final db = LocalDb.instance;
    await db.setMeta('last_sync_ok',
        isoHabana(ahoraHabana().subtract(const Duration(hours: 1))));
    await db.setMeta('last_sync_error', 'sin_conexion');
    await db.setMeta('last_sync_error_pierna', 'bajada');
    await db.setMeta(
        'last_sync_error_ts', '2026-11-12T17:05:00.000Z');
    await Future<void>.delayed(const Duration(seconds: 4));
    final s = await SyncEngine.instance.fotoEstado();
    expect(s.avisoSyncCorto, 'La bajada falló');
    expect(varianteBannerDe(s), VarianteBanner.error,
        reason: 'la siembra debe producir la variante de '
            'error (idle con aviso persistido, K1-1)');
    expect(s.lastError, isNull,
        reason: 'error solo persistido: sin lastError en '
            'memoria (el caso tras reiniciar la app)');
  });
}

/// Siembra la sesión falsa de dueño (el mismo JWT del
/// arnés de la ficha real). Sin sesión, el motor sale
/// del ciclo en silencio y no registra desenlace: el
/// test de «Reintentar» la necesita para que el ciclo
/// corra de verdad contra el endpoint muerto y deje su
/// error en memoria (verificado en el relevo: sin
/// sesión run() vuelve en ~4 ms sin lastError; con
/// sesión tarda ~5 s y lo registra).
Future<void> _sembrarSesionFalsa(WidgetTester tester) async {
  final sesion = jsonEncode({
    'access_token': _jwtFalso(),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-x',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000e6',
      'aud': 'authenticated',
      'email': 'jc@ironbody.local',
      'app_metadata': {'telegram_id': 735772141, 'provider': 'email'},
      'user_metadata': <String, dynamic>{},
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await tester.runAsync(() async {
    await Supabase.instance.client.auth.setInitialSession(sesion);
  });
}

Future<void> _montarBanner(WidgetTester tester) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: AppTema.tacticoOscuro(),
    home: const Scaffold(
      body: Column(children: [SyncBanner()]),
    ),
  ));
  await tester.pump();
  await tester.pump();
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
    // 1.40 (ADJ-TIPO-01/02): la Barlow real, como en el
    // arnés de jornada — el cuerpo de la app ya es
    // Barlow y medirlo con el glifo de reserva fabrica
    // desbordes fantasma.
    final loaderBarlow = FontLoader('Barlow');
    for (final f in [
      'Barlow-Regular.ttf',
      'Barlow-Italic.ttf',
      'Barlow-Medium.ttf',
      'Barlow-SemiBold.ttf',
      'Barlow-Bold.ttf',
      'Barlow-ExtraBold.ttf'
    ]) {
      final bytes = await File('assets/fonts/$f').readAsBytes();
      loaderBarlow
          .addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await loaderBarlow.load();
    SharedPreferences.setMockInitialValues({});
    LocalDb.nombreArchivoDbForzado = 'test_g138.db';
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    final docs = await Directory.systemTemp.createTemp('g138_docs');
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
        await File(p.join(dir, 'test_g138.db$suf')).delete();
      } catch (_) {}
    }
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
  });

  group('G10 · la tira de error del SyncBanner', () {
    testWidgets('sin fallo no hay tira: el banner no '
        'ocupa banda', (tester) async {
      await _sembrarAlDia(tester);
      await _montarBanner(tester);
      expect(find.text('Reintentar'), findsNothing);
      expect(tester.getSize(find.byType(SyncBanner)).height, 0,
          reason: 'al día = shrink, como siempre');
    });

    testWidgets('con error persistido: tira de ≤56 dp, '
        'aviso y hora en UNA línea, sin AvisoEstado',
        (tester) async {
      await _sembrarErrorPersistido(tester);
      await _montarBanner(tester);
      final alto = tester.getSize(find.byType(SyncBanner)).height;
      debugPrint('G10 alto de la banda en error: $alto');
      expect(alto, lessThanOrEqualTo(56),
          reason: 'la tira con sus márgenes no pasa de '
              '56 dp (el cartel sólido medía ~200 en la '
              'ficha real)');
      expect(find.byType(AvisoEstado), findsNothing,
          reason: 'fuera el bloque sólido gigante');
      // El aviso y su hora viven en UN solo Text de una
      // línea (con elipsis si no cabe).
      final tira = find.byWidgetPredicate((w) =>
          w is Text &&
          (w.data?.contains('La bajada falló') ?? false));
      expect(tira, findsOneWidget);
      final texto = tester.widget<Text>(tira);
      expect(texto.data, contains(hace(DateTime.parse(
          '2026-11-12T17:05:00.000Z'))),
          reason: 'la hora del aviso viaja en la misma '
              'línea de la tira');
      expect(texto.maxLines, 1);
      expect(texto.overflow, TextOverflow.ellipsis);
      expect(find.byIcon(Icons.sync_problem_rounded),
          findsOneWidget);
      expect(find.text('Reintentar'), findsOneWidget);
      expect(find.text('Reintentar ahora'), findsNothing,
          reason: 'la acción compacta se llama '
              '«Reintentar»');
      expect(find.text('Ver qué quedó'), findsNothing,
          reason: 'el detalle no es un tercer botón: vive '
              'en el toque de la tira');
      expect(find.text('Ver detalle'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('tocar la tira abre RepararSyncScreen '
        '(el «Ver qué quedó» de siempre)', (tester) async {
      await _sembrarErrorPersistido(tester);
      await _montarBanner(tester);
      await tester.tap(find.byWidgetPredicate((w) =>
          w is Text &&
          (w.data?.contains('La bajada falló') ?? false)));
      await _drenar(tester, vueltas: 6, ms: 60);
      expect(find.byType(RepararSyncScreen), findsOneWidget,
          reason: 'la tira navega al mismo destino que '
              'el botón «Ver qué quedó» de la 1.37.1');
    });

    testWidgets('«Reintentar» dispara el ciclo del motor '
        '(el mismo _dispararSync)', (tester) async {
      await _sembrarErrorPersistido(tester);
      // Sin sesión el motor no corre el ciclo (sale en
      // silencio): la sesión falsa es parte del arnés
      // para que el disparo tenga un ciclo real que
      // registrar (corrección del relevo, con DIAG 1/3).
      await _sembrarSesionFalsa(tester);
      // El banner se monta con su aviso de fin de ciclo
      // (alTerminarSync, la vía que usan las pantallas):
      // es la señal PROPIA del disparo de que su ciclo
      // se asentó, en éxito o en error.
      var cicloAsentado = false;
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: AppTema.tacticoOscuro(),
        home: Scaffold(
          body: Column(children: [
            SyncBanner(
                alTerminarSync: () => cicloAsentado = true),
          ]),
        ),
      ));
      await tester.pump();
      await tester.pump();
      expect(SyncEngine.instance.currentStatus.lastError,
          isNull,
          reason: 'precondición: el error es solo '
              'persistido');
      await tester.tap(find.text('Reintentar'));
      // El ciclo corre contra el endpoint muerto del
      // arnés (127.0.0.1:9): falla y el motor lo deja en
      // memoria — señal de que el disparo llegó. El
      // disparo nace en la zona falsa del testWidgets y
      // el ciclo mezcla E/S real con temporizadores de
      // esa zona (el retardo de 2 s de la bajada, el
      // vigilante del cerrojo): la espera DRENA por
      // vueltas — ventana runAsync generosa para la E/S
      // y pump de 2 s para avanzar el reloj falso —
      // hasta que el aviso de fin de ciclo llega; si el
      // ciclo quedara vivo al cerrar el test, sus
      // temporizadores pendientes tumbarían la
      // invariante del arnés (corrección del relevo; el
      // ciclo directo en runAsync tarda ~5 s, DIAG 3).
      for (var i = 0; i < 120 && !cicloAsentado; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(
              const Duration(milliseconds: 250));
        });
        await tester.pump(const Duration(seconds: 2));
      }
      expect(cicloAsentado, isTrue,
          reason: 'el aviso de fin de ciclo del propio '
              'banner certifica que el disparo corrió su '
              'ciclo hasta asentarlo');
      // Asentado: la foto que el motor emite al cerrar
      // el ciclo lanza su comprobación de línea con un
      // temporizador de 5 s en esta zona; hay que dejar
      // que expire (o se cancele por la vía real) antes
      // de desmontar, o la invariante de temporizadores
      // pendientes tumba el test aunque el ciclo haya
      // terminado bien.
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(
              const Duration(milliseconds: 150));
        });
        await tester.pump(const Duration(seconds: 2));
      }
      await tester.pump();
      // El desenlace DURABLE del ciclo: la corrida
      // fallida re-persiste su error con SU hora
      // (_persistirErrorCorrida), no la sembrada de
      // 2026-11-12. (El lastError EN MEMORIA de la foto
      // no sirve de aserto: la foto se re-emite desde lo
      // persistido y ese campo vuelve a null por diseño
      // — leerlo aquí era una carrera, cazada en el
      // relevo con DIAG 3 y las corridas 4–6.)
      String? tsTrasCiclo;
      await tester.runAsync(() async {
        tsTrasCiclo =
            await LocalDb.instance.getMeta('last_sync_error_ts');
      });
      expect(tsTrasCiclo, isNotNull);
      expect(tsTrasCiclo, isNotEmpty);
      expect(tsTrasCiclo, isNot('2026-11-12T17:05:00.000Z'),
          reason: 'la hora del error persistido es la '
              'de la corrida que disparó «Reintentar», no '
              'la sembrada: el ciclo corrió y registró su '
              'desenlace');
      expect(
          varianteBannerDe(SyncEngine.instance.currentStatus),
          VarianteBanner.error,
          reason: 'la foto sigue en error, ahora por la '
              'corrida nueva');
    });
  });

  group('G11 · la cabecera legible y compacta', () {
    Widget cabecera({File? foto, String nombre = 'Jesus Miguel Solano castellanos'}) {
      return MaterialApp(
        theme: AppTema.tacticoOscuro(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: CabeceraFicha(
              nombre: nombre,
              foto: foto,
              colorMarco: AppColores.exito,
              esCasa: false,
              dias: 22,
              heroTag: null,
              onFotoTap: foto != null ? () {} : null,
              onCambiarFoto: () {},
              pagadoHastaTexto: '12/12/2026',
              telefonoTexto: '58490014',
            ),
          ),
        ),
      );
    }

    testWidgets('el nombre NO se pinta sobre la imagen: '
        'sin foto, el avatar son las iniciales',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(cabecera());
      await tester.pump();
      final rectNombre =
          tester.getRect(find.text('Jesus Miguel Solano castellanos'));
      // 1.41 (G41-FICHA): la adjudicación DEROGA la
      // miniatura del logo de G11 — sin foto no hay
      // imagen alguna: el avatar son las iniciales del
      // cliente en su marco de 80 (el logo rectangular
      // recortado era el defecto FC-03).
      expect(find.byType(Image), findsNothing,
          reason: 'sin foto no vive ninguna imagen: ni '
              'fondo ni miniatura del logo');
      expect(find.text('JC'), findsOneWidget,
          reason: 'el avatar sin foto son las iniciales '
              '(primera y última palabra, como AvatarCliente)');
      final rectAvatar = tester.getRect(find.text('JC'));
      expect(rectAvatar.width, lessThanOrEqualTo(88),
          reason: 'el avatar mide ≤88 dp, no la banda de '
              'ancho completo');
      expect(rectNombre.overlaps(rectAvatar), isFalse,
          reason: 'el nombre no se monta sobre el avatar');
      // El nombre hereda el color del tema (superficie
      // limpia): ya no se fuerza el blanco de sobre el
      // velo grafito.
      final estilo =
          tester.widget<Text>(find.text('Jesus Miguel Solano castellanos')).style;
      expect(estilo?.color, isNull,
          reason: 'sin color forzado: lee con el '
              'contraste del tema');
      // 1.41: el sello lleva los días dentro.
      expect(find.text('AL DÍA · 22 DÍAS'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('las anclas se leen en reposo y el '
        'alto ya no depende de la foto', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(cabecera());
      await tester.pump();
      // 1.41 (G41-FICHA): la tira de tercios muere — la
      // vigencia y el teléfono son las dos anclas del
      // piso operativo; «Días que quedan» y su frase ya
      // no existen y el teléfono se etiqueta «WhatsApp»
      // (el número es válido para wa.me, matiz M2).
      for (final t in [
        'Pagado hasta',
        '12/12/2026',
        'WhatsApp',
        '58490014',
      ]) {
        expect(find.text(t), findsOneWidget, reason: t);
        final r = tester.getRect(find.text(t));
        expect(r.bottom, lessThanOrEqualTo(800),
            reason: '«$t» visible sin scroll');
      }
      expect(find.text('Días que quedan'), findsNothing);
      expect(find.text('Quedan 22 días'), findsNothing);
      expect(find.text('Teléfono'), findsNothing);
      final sinFoto =
          tester.getSize(find.byType(CabeceraFicha)).height;
      debugPrint('G11 cabecera sin foto: $sinFoto');
      expect(sinFoto, lessThan(200),
          reason: 'la cabecera compacta devuelve alto '
              '(la credencial medía 206–231)');
      final f = File('${Directory.systemTemp.path}/g138_foto.png')
        ..writeAsBytesSync(const [
          137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, //
          82, 0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0, 31, 21, 196, //
          137, 0, 0, 0, 10, 73, 68, 65, 84, 120, 156, 98, 0, 1, 0, //
          0, 5, 0, 1, 13, 10, 45, 180, 0, 0, 0, 0, 73, 69, 78, 68, //
          174, 66, 96, 130,
        ]);
      await tester.pumpWidget(cabecera(foto: f));
      await tester.pump();
      final conFoto =
          tester.getSize(find.byType(CabeceraFicha)).height;
      debugPrint('G11 cabecera con foto: $conFoto');
      expect((conFoto - sinFoto).abs(), lessThanOrEqualTo(1),
          reason: 'con avatar, la foto no cambia el alto '
              '(la banda crecía 44 dp)');
      expect(tester.takeException(), isNull);
    });
  });

  group('G13 · la ficha desaturada (ficha real)', () {
    Future<void> montarFicha(WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final hoy = DateTime.parse(hoyHabanaIso());
      final venceEn30 = hoy
          .add(const Duration(days: 30))
          .toIso8601String()
          .substring(0, 10);
      await tester.runAsync(() async {
        await LocalDb.instance.upsertMirror('clientes', 501, {
          'id': 501,
          'nombre': 'Jesus Miguel Solano castellanos',
          'telefono': '58490014',
          'estado': 'activo',
          'pagado_hasta': venceEn30,
          'fecha_inscripcion': '2026-01-01',
        }, 11);
        final db = LocalDb.instance;
        await db.setMeta('last_sync_error', 'bajada_incompleta');
        await db.setMeta('last_sync_error_pierna', 'bajada');
        await db.setMeta(
            'last_sync_error_ts', '2026-11-16T07:00:00.000Z');
        await db.setMeta(
            'last_sync_ok', '2026-11-16T06:00:00.000-05:00');
        await db.setMeta(
            'last_pull_ok', '2026-11-16T06:00:00.000-05:00');
      });
      await _sembrarSesionFalsa(tester);
      await tester.pumpWidget(MaterialApp(
        theme: AppTema.tacticoOscuro(),
        home: const FichaScreen(clienteId: 501),
      ));
      await _drenar(tester);
      await tester.runAsync(() async {
        await SyncEngine.instance.reemitirEstado();
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await _drenar(tester, vueltas: 6, ms: 60);
    }

    Future<void> bajarHasta(
        WidgetTester tester, Finder destino,
        {String claveLista = 'ficha-pestana-0'}) async {
      final lista =
          find.byKey(PageStorageKey<String>(claveLista));
      for (var i = 0; i < 10 && destino.evaluate().isEmpty; i++) {
        await tester.drag(lista, const Offset(0, -350));
        await _drenar(tester, vueltas: 3, ms: 50);
      }
      expect(destino, findsWidgets,
          reason: 'la sección aparece al bajar la lista');
    }

    testWidgets('presupuesto vertical: la banda no se '
        'come la lista y la primera sección se ve entera',
        (tester) async {
      await montarFicha(tester);
      expect(varianteBannerDe(SyncEngine.instance.currentStatus),
          VarianteBanner.error);
      final banda = find.byKey(const ValueKey('ficha-banda-sync'));
      final altoBanda = tester.getSize(banda).height;
      debugPrint('G13 banda en la ficha: $altoBanda');
      expect(altoBanda, lessThanOrEqualTo(56));
      final lista =
          find.byKey(const PageStorageKey<String>('ficha-pestana-0'));
      final altoLista = tester.getSize(lista).height;
      debugPrint('G13 lista pestaña 0: $altoLista '
          '(en la 1.37.1 medía 97)');
      expect(altoLista, greaterThanOrEqualTo(240),
          reason: 'la zona de datos recupera el alto que '
              'se comían la banda gigante y el cartel');
      // E3-F (F-A §1.4): la primera sección es el BLOQUE
      // DE INFORMACIÓN, desplegado: está construido sin
      // bajar la lista y su título se ve al abrir. (En la
      // composición G13/1.39 abría el Historial y la
      // Membresía iba tras «Información personal»; F-A lo
      // sustituye: la información del cliente abre.)
      expect(find.text('Información del cliente'),
          findsOneWidget,
          reason: 'la primera pantalla abre con el '
              'bloque de información');
      // 1.41 (G41-FICHA): la fila «Estado» sale del
      // bloque — el estado vive una sola vez, en el
      // sello de la cabecera; «Último pago» se queda.
      expect(find.text('Estado'), findsNothing);
      expect(find.text('Último pago'), findsOneWidget);
      // El primario de la ficha es «Cobrar», fijo.
      expect(find.text('Cobrar'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('jerarquía E3-F: el bloque de '
        'información abre DESPLEGADO y el Historial va '
        'después', (tester) async {
      await montarFicha(tester);
      // El bloque abre la pestaña: su título está sin
      // bajar la lista.
      expect(find.text('Información del cliente'),
          findsOneWidget);
      // Desplegado: el dato se lee sin abrir puerta
      // alguna (la antigua «Información personal» plegada
      // de G13 ya no existe).
      await bajarHasta(tester, find.text('Carnet'));
      expect(find.text('Carnet'), findsOneWidget,
          reason: 'desplegado: el carnet se lee sin '
              'tocar ninguna puerta');
      expect(find.text('Sexo'), findsOneWidget);
      expect(find.text('Información personal'), findsNothing,
          reason: 'la tarjeta plegada se fundió en el '
              'bloque (F-A)');
      // Y el Historial va DESPUÉS del bloque.
      final topInfo =
          tester.getTopLeft(find.text('Información del cliente')).dy;
      await bajarHasta(tester, find.byType(TarjetaHistorialFicha));
      final topHistorial =
          tester.getTopLeft(find.byType(TarjetaHistorialFicha)).dy;
      expect(topInfo, lessThan(topHistorial),
          reason: 'la información del cliente precede a '
              'la consulta (Historial) — F-A §1.4');
      expect(tester.takeException(), isNull);
    });

    testWidgets('costura de pestañas: cada destino '
        'visible y alcanzable; el Panel del dueño, '
        'plegado en la suya', (tester) async {
      await montarFicha(tester);
      // Pestaña 1: Progreso y Marcas.
      await tester.tap(find.byKey(const ValueKey('ficha-tab-progreso')));
      await _drenar(tester, vueltas: 6, ms: 60);
      expect(find.byType(TarjetaMedidas), findsOneWidget);
      expect(find.text('Registrar medida'), findsOneWidget);
      // Pestaña 2: App Clientes.
      await tester.tap(find.byKey(const ValueKey('ficha-tab-app')));
      await _drenar(tester, vueltas: 6, ms: 60);
      expect(find.byType(SeccionAccesoAppFicha), findsOneWidget);
      // El Panel va tras «Acceso App» en la lista
      // perezosa de la pestaña: hay que bajar hasta él
      // para que se construya (corrección del relevo,
      // con DIAG 2: sin bajar no está en el árbol).
      await bajarHasta(tester, find.text('Panel del dueño'),
          claveLista: 'ficha-pestana-2');
      await tester.ensureVisible(find.text('Panel del dueño'));
      await _drenar(tester, vueltas: 3, ms: 50);
      expect(find.text('Panel del dueño'), findsOneWidget);
      expect(find.text('Regalar mensualidad'), findsNothing,
          reason: 'el Panel nace plegado: sus filas no '
              'ocupan la pestaña hasta abrirlo');
      await tester.tap(find.text('Panel del dueño'));
      await _drenar(tester, vueltas: 4, ms: 60);
      expect(find.text('Regalar mensualidad'), findsOneWidget);
      expect(find.text('Tarifa especial'), findsOneWidget);
      // De vuelta a «El cliente» (la antigua «Pagos y
      // Notas»).
      await tester.tap(find.byKey(const ValueKey('ficha-tab-pagos')));
      await _drenar(tester, vueltas: 6, ms: 60);
      // E3-F (F-A): la pestaña abre con el bloque de
      // información y el Historial se alcanza bajando,
      // como los demás destinos de esta costura.
      expect(find.text('Información del cliente'),
          findsOneWidget);
      await bajarHasta(tester, find.byType(TarjetaHistorialFicha));
      expect(find.byType(TarjetaHistorialFicha), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('la tarjeta «Acciones» sin acciones no '
        'se pinta (el caso del entrenador)', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: TarjetaAccionesCliente(
            congelado: false,
            onCongelar: null,
            onPapelera: null,
          ),
        ),
      ));
      await tester.pump();
      expect(find.text('Acciones'), findsNothing,
          reason: 'sin filas, la cáscara no ocupa alto '
              '(filas en cero fuera)');
      expect(
          tester
              .getSize(find.byType(TarjetaAccionesCliente))
              .height,
          0);
    });
  });
}
