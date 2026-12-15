/// E3-F (F-A · «El cliente primero», REDISENO_FICHA_TARJETAS
/// §1.4, dirección aprobada por Jc el 2026-11-26): la ficha
/// de Gestión reorganizada.
///
/// Contrato que se caza aquí, sobre la ficha ENSAMBLADA
/// (cabecera + banda + pestañas + barra fija) a tamaño de
/// teléfono real (360×800):
/// - Las pestañas se llaman «El cliente» · «Progreso» ·
///   «App y gestión»; los nombres viejos no existen.
/// - La pestaña 0 ABRE con el bloque de información
///   desplegado (estado en llano, pagado hasta, notas si
///   las hay): visible en el primer pantallazo, por encima
///   del Historial.
/// - Sin nota, la fila «Notas» no existe.
/// - Un solo «Renovar»: el de la barra fija. La
///   «Renovación rápida (1 mes)» de la pestaña murió.
/// - «Cobrar» primario siempre en la barra fija.
/// - Editar es icono del AppBar (tooltip), no botón de
///   texto en la cabecera; «Vender» vive al pie del bloque.
/// - «Qué le falta» ya no es tarjeta con título: pastillas.
/// - Con incidencias, la fila ámbar sube al primer
///   pantallazo de la pestaña 0.
/// - En «Progreso» no hay tarjeta «Última medida:»; la
///   puerta es el pie de Medidas («Ver progreso completo»).
/// - pestanaDeSeccionFicha: Congelación y Acciones van a
///   la 2 (gestión), no a la del dinero.
///
/// Arnés: el de gestion139_ficha_scroll (ficha real, espejo
/// sembrado, sesión falsa del dueño).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/ficha.dart';
import 'package:ironbody_gym/ui/ficha_acceso_app.dart';
import 'package:ironbody_gym/ui/ficha_congelacion.dart';
import 'package:ironbody_gym/ui/foto_personal_ficha.dart';
import 'package:ironbody_gym/ui/ficha_que_falta.dart';
import 'package:ironbody_gym/ui/medidas_cliente.dart';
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

Future<void> _sembrarSesion(WidgetTester tester) async {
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

/// Cliente vencido hace 8 días, con teléfono, CON nota y
/// con historial — el primer pantallazo de F-A.
Future<void> _sembrarClienteVencido(WidgetTester tester) async {
  final hoy = DateTime.parse(hoyHabanaIso());
  final vencioHace8 =
      hoy.subtract(const Duration(days: 8)).toIso8601String().substring(0, 10);
  await tester.runAsync(() async {
    await LocalDb.instance.upsertMirror('clientes', 501, {
      'id': 501,
      'nombre': 'Michel Lemo Montardi',
      'telefono': '54420122',
      'estado': 'activo',
      'pagado_hasta': vencioHace8,
      'fecha_inscripcion': '2025-03-14',
      'notas': 'Nota de prueba del cliente.',
    }, 11);
    for (var i = 0; i < 6; i++) {
      await LocalDb.instance.upsertMirror('pagos', 900 + i, {
        'id': 900 + i,
        'cliente_id': 501,
        'monto': 2000,
        'metodo': 'efectivo',
        'fecha': '2026-${(1 + (i % 10)).toString().padLeft(2, '0')}-15',
        'registrado_por': 735772141,
      }, 20 + i);
    }
    final d = await LocalDb.instance.db;
    await d.insert('incidencias_mirror', {
      'id': 'inc-e3f-1',
      'tipo': 'otro',
      'entidad': 'cliente',
      'entidad_id': 501,
      'descripcion': 'Incidencia de prueba E3-F',
      'estado': 'pendiente',
      'creada_por': '735772141',
      'creada_en': '2026-11-20',
      'sync_seq': 99,
      'visibilidad': 'compartida',
    });
  });
}

/// Cliente al día SIN nota: la fila «Notas» no existe.
Future<void> _sembrarClienteSinNota(WidgetTester tester) async {
  final hoy = DateTime.parse(hoyHabanaIso());
  final venceEn20 =
      hoy.add(const Duration(days: 20)).toIso8601String().substring(0, 10);
  await tester.runAsync(() async {
    await LocalDb.instance.upsertMirror('clientes', 502, {
      'id': 502,
      'nombre': 'Cliente Sin Nota',
      'telefono': '53333333',
      'estado': 'activo',
      'pagado_hasta': venceEn20,
      'fecha_inscripcion': '2026-01-05',
    }, 12);
    await LocalDb.instance.upsertMirror('pagos', 950, {
      'id': 950,
      'cliente_id': 502,
      'monto': 2000,
      'metodo': 'efectivo',
      'fecha': hoyHabanaIso().substring(0, 10),
      'registrado_por': 735772141,
    }, 30);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('E3-F · funciones puras', () {
    test('textoEstadoLlanoFicha dice el estado en llano', () {
      expect(
          textoEstadoLlanoFicha(esCasa: true, pausado: false, dias: null),
          'Cuenta a la Casa');
      expect(
          textoEstadoLlanoFicha(esCasa: false, pausado: true, dias: 5),
          'En congelación');
      expect(
          textoEstadoLlanoFicha(esCasa: false, pausado: false, dias: null),
          'Sin pagos');
      expect(textoEstadoLlanoFicha(esCasa: false, pausado: false, dias: 0),
          'Al día · vence hoy');
      expect(textoEstadoLlanoFicha(esCasa: false, pausado: false, dias: 1),
          'Al día · queda 1 día');
      expect(textoEstadoLlanoFicha(esCasa: false, pausado: false, dias: 20),
          'Al día · quedan 20 días');
      expect(textoEstadoLlanoFicha(esCasa: false, pausado: false, dias: -1),
          'Vencido hace 1 día');
      expect(textoEstadoLlanoFicha(esCasa: false, pausado: false, dias: -8),
          'Vencido hace 8 días');
    });

    test('pestanaDeSeccionFicha: la gestión va a la 2', () {
      expect(
          pestanaDeSeccionFicha(
              const SeccionCongelacionFicha(clienteId: 7)),
          2);
      expect(
          pestanaDeSeccionFicha(const TarjetaAccionesCliente(
              congelado: false, onCongelar: null, onPapelera: null)),
          2);
      expect(pestanaDeSeccionFicha(const TarjetaMedidas(clienteId: 7)), 1);
      expect(
          pestanaDeSeccionFicha(const SeccionAccesoAppFicha(
              clienteId: 7, nombreCliente: 'X', telefonoEfectivoWa: '')),
          2);
      expect(
          pestanaDeSeccionFicha(
              const SeccionFotoPersonal(clienteId: 7)),
          0);
      expect(
          pestanaDeSeccionFicha(SeccionQueFaltaFicha(
            clienteId: 7,
            tieneFoto: true,
            telefonoValido: true,
            ultimaMedicionEn: null,
            puedeGestionarAcceso: false,
            onFoto: () {},
            onTelefono: () {},
            onAcceso: () {},
            onMedicion: () {},
          )),
          0);
    });
  });

  group('E3-F · ficha ensamblada', () {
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
      LocalDb.nombreArchivoDbForzado = 'test_e3_f_ficha.db';
      try {
        await Supabase.initialize(
            url: 'http://127.0.0.1:9', publishableKey: 'dummy');
      } catch (_) {}
      final docs = await Directory.systemTemp.createTemp('e3f_docs');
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
          await File(p.join(dir, 'test_e3_f_ficha.db$suf')).delete();
        } catch (_) {}
      }
      await LocalDb.resetParaTest();
      await LocalDb.instance.db;
    });

    Future<void> montarFicha(WidgetTester tester, int clienteId,
        Future<void> Function(WidgetTester) sembrar) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await sembrar(tester);
      await _sembrarSesion(tester);
      await tester.pumpWidget(MaterialApp(
        theme: AppTema.tacticoOscuro(),
        home: FichaScreen(clienteId: clienteId),
      ));
      await _drenar(tester);
    }

    testWidgets(
        'la información abre la pestaña 0 y las pestañas '
        'tienen nombre honesto', (tester) async {
      await montarFicha(tester, 501, _sembrarClienteVencido);

      // Pestañas honestas; los nombres viejos no existen.
      expect(find.text('Cliente y pagos'), findsOneWidget);
      expect(find.text('Medidas y fotos'), findsOneWidget);
      expect(find.text('App y gestión'), findsOneWidget);
      // 1.51 (B2a-10): los nombres viejos de las pestañas
      // 0 y 1 ya no existen en la ficha.
      expect(find.text('El cliente'), findsNothing);
      expect(find.text('Progreso'), findsNothing);
      expect(find.text('Pagos y Notas'), findsNothing);
      expect(find.text('Progreso y Marcas'), findsNothing);
      expect(find.text('App Clientes'), findsNothing);

      // El bloque de información, DESPLEGADO en el primer
      // pantallazo: título y último pago.
      expect(find.text('Información del cliente'), findsOneWidget);
      // 1.41 (G41-FICHA): el estado en llano sale del
      // bloque — el estado vive UNA vez, en el sello de
      // la cabecera con los días dentro («VENCIDO 8
      // DÍAS»); la frase «Vencido hace 8 días» ya no se
      // pinta en la pestaña.
      expect(find.text('VENCIDO 8 DÍAS'), findsOneWidget);
      expect(find.text('Vencido hace 8 días'), findsNothing);
      // La vigencia vive SOLO en el ancla de la cabecera
      // (1.41): una presencia, no dos — y con el cliente
      // vencido su etiqueta dice «Venció el».
      expect(find.text('Venció el'), findsOneWidget);
      expect(find.text('Pagado hasta'), findsNothing);
      expect(find.text('Último pago'), findsOneWidget);
      // La nota se lee en el bloque (hay nota sembrada).
      expect(find.text('Nota de prueba del cliente.'), findsOneWidget);

      // La información va POR ENCIMA del Historial.
      final yInfo = tester.getTopLeft(find.text('Información del cliente')).dy;
      final historial = find.text('Historial');
      if (historial.evaluate().isNotEmpty) {
        expect(tester.getTopLeft(historial).dy, greaterThan(yInfo));
      }

      // El aviso de incidencias subió al primer pantallazo.
      expect(find.text('Tiene 1 incidencia registrada'), findsOneWidget);

      // Cabecera adelgazada: Editar es icono con tooltip;
      // no hay botón de texto Editar en la cabecera.
      expect(find.byTooltip('Editar'), findsOneWidget);
      expect(find.text('Editar'), findsNothing);

      // Un solo Renovar: el de la barra fija. La
      // «Renovación rápida» de la pestaña no existe y
      // «Cobrar» es el primario siempre visible.
      expect(find.text('Renovación rápida (1 mes)'), findsNothing);
      expect(find.text('Cobrar'), findsOneWidget);
      expect(find.text('Renovar'), findsOneWidget);

      // Bajando: Vender al pie del bloque (una sola vez),
      // la acción del momento y las pastillas de «Qué le
      // falta» — que ya no es tarjeta con título.
      Future<void> bajarHasta(Finder f) async {
        for (var i = 0; i < 10 && f.evaluate().isEmpty; i++) {
          await tester.drag(
              find.byType(ListView).first, const Offset(0, -400));
          await tester.pump(const Duration(milliseconds: 80));
        }
        await _drenar(tester, vueltas: 3, ms: 50);
      }

      await bajarHasta(find.text('Vender'));
      expect(find.text('Vender'), findsOneWidget);
      await bajarHasta(find.text('Avisar por WhatsApp'));
      expect(find.text('Avisar por WhatsApp'), findsOneWidget);
      await bajarHasta(find.text('Sin foto'));
      expect(find.text('Sin foto'), findsOneWidget);
      expect(find.text('Qué le falta'), findsNothing);
    });

    testWidgets('sin nota, la fila «Notas» no existe',
        (tester) async {
      await montarFicha(tester, 502, _sembrarClienteSinNota);
      expect(find.text('Información del cliente'), findsOneWidget);
      // 1.41 (G41-FICHA): el estado ya no es una fila del
      // bloque («Al día · quedan 20 días» era su frase en
      // llano): vive en el sello de la cabecera.
      expect(find.text('AL DÍA · 20 DÍAS'), findsOneWidget);
      expect(find.text('Al día · quedan 20 días'), findsNothing);
      expect(find.text('Notas'), findsNothing);
      // Sin vencimiento cercano ni incidencias: ni acción
      // del momento ni fila ámbar.
      expect(find.text('Avisar por WhatsApp'), findsNothing);
      expect(find.textContaining('incidencia registrada'), findsNothing);
      // Al día: la barra fija solo trae «Cobrar».
      expect(find.text('Cobrar'), findsOneWidget);
      expect(find.text('Renovar'), findsNothing);
    });

    testWidgets(
        '«Progreso» abre por Medidas y no hay tarjeta '
        '«Última medida»', (tester) async {
      await montarFicha(tester, 501, _sembrarClienteVencido);
      await tester.tap(find.byKey(const ValueKey('ficha-tab-progreso')));
      await _drenar(tester, vueltas: 6, ms: 60);
      expect(find.text('Medidas'), findsOneWidget);
      expect(find.textContaining('Última medida:'), findsNothing);
    });

    testWidgets(
        '«App y gestión» trae el acceso y el panel del '
        'dueño', (tester) async {
      await montarFicha(tester, 501, _sembrarClienteVencido);
      await tester.tap(find.byKey(const ValueKey('ficha-tab-app')));
      await _drenar(tester, vueltas: 6, ms: 60);
      expect(find.text('Acceso App'), findsOneWidget);
      // El panel del dueño vive en esta pestaña (plegado),
      // al fondo de su lista: se baja hasta él.
      for (var i = 0;
          i < 8 && find.text('Panel del dueño').evaluate().isEmpty;
          i++) {
        await tester.drag(find.byType(ListView).last, const Offset(0, -400));
        await tester.pump(const Duration(milliseconds: 80));
      }
      await _drenar(tester, vueltas: 4, ms: 50);
      expect(find.text('Panel del dueño'), findsOneWidget);
      // Y la acción destructiva ya no vive en la pestaña
      // del dinero: «Acciones» está aquí.
      expect(find.text('Acciones'), findsWidgets);
    });
  });

  group('E3-F · pie de Medidas', () {
    testWidgets(
        'con medidas y onVerProgreso, el pie «Ver progreso '
        'completo» es la puerta', (tester) async {
      var toques = 0;
      await tester.pumpWidget(MaterialApp(
        theme: AppTema.claro(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: TarjetaMedidas(
              clienteId: 1,
              medidasIniciales: const [
                {
                  'fecha_medicion': '2026-11-05',
                  'espejado': true,
                  'medidas': {'peso_kg': 80.0},
                },
              ],
              onVerProgreso: () => toques++,
            ),
          ),
        ),
      ));
      await tester.pump();
      expect(find.text('Ver progreso completo'), findsOneWidget);
      await tester.tap(find.text('Ver progreso completo'));
      await tester.pump();
      expect(toques, 1);
    });

    testWidgets('sin onVerProgreso no hay pie', (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: TarjetaMedidas(
              clienteId: 1,
              medidasIniciales: [
                {
                  'fecha_medicion': '2026-11-05',
                  'espejado': true,
                  'medidas': {'peso_kg': 80.0},
                },
              ],
            ),
          ),
        ),
      ));
      await tester.pump();
      expect(find.text('Ver progreso completo'), findsNothing);
    });
  });
}
