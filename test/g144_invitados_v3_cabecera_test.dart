// 1.44 · Invitados V3 (v3a-0/1/2 + selección §5.1): el
// modelo parsea la solicitud pendiente que la RPC ya
// devolvía, la cabecera es la de la propuesta (contexto,
// buscador, fila dual, ayuda con «Seleccionar») SIN chips
// y SIN riel de letras (adenda de Jc), las hojas de
// filtros/orden llevan la gramática de la casa y la
// selección es un estado explícito que entra con cero
// elegidos y sin barra de lote.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/bloque3.dart';
import 'package:ironbody_gym/invitados.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/invitados.dart' as ui_inv;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> _bdVacia() async {
  final dir = await getDatabasesPath();
  for (final sufijo in ['', '-wal', '-shm']) {
    try {
      await File('${p.join(dir, 'ironbody.db')}$sufijo').delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

Future<void> _drenar(WidgetTester tester,
    {int vueltas = 10, int ms = 60}) async {
  for (var i = 0; i < vueltas; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(Duration(milliseconds: ms));
    });
    await tester.pump(const Duration(milliseconds: 60));
  }
}

String _jwtFalso(String email, String sub) {
  String b64(String s) =>
      base64Url.encode(utf8.encode(s)).replaceAll('=', '');
  final exp = (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 3600;
  return '${b64('{"alg":"HS256","typ":"JWT"}')}'
      '.${b64('{"exp":$exp,"sub":"$sub",'
          '"email":"$email","aud":"authenticated"}')}'
      '.firma';
}

class _HttpReal extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    HttpOverrides.global = null;
    try {
      return HttpClient(context: context);
    } finally {
      HttpOverrides.global = this;
    }
  }
}

Future<HttpServer> _servidorFake() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final res = req.response;
    try {
      final path = req.uri.path;
      if (req.method == 'POST' && path.endsWith('/auth/v1/token')) {
        final cuerpo = await utf8.decoder.bind(req).join();
        final datos = jsonDecode(cuerpo) as Map<String, dynamic>;
        final email = '${datos['email'] ?? ''}';
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({
          'access_token': _jwtFalso(email, 'uuid-dueno'),
          'token_type': 'bearer',
          'expires_in': 3600,
          'refresh_token': 'refresh-falso',
          'user': {
            'id': 'uuid-dueno',
            'email': email,
            'aud': 'authenticated',
            'app_metadata': {'telegram_id': 735772141},
            'user_metadata': {},
          },
        }));
      } else if (req.method == 'GET') {
        res.headers.contentType = ContentType.json;
        res.write('[]');
      } else {
        res.statusCode = 201;
        res.write('[]');
      }
    } finally {
      await res.close();
    }
  });
  return server;
}

Map<String, dynamic> _invJson(String id, String nombre,
        {bool solicitud = false}) =>
    {
      'id': id,
      'nombre': nombre,
      'telefono': '58112233',
      'estado': 'activo',
      'creado_en': '2026-11-20T10:00:00',
      'caduca_en': '2026-12-15T10:00:00',
      'dias_restantes': 24,
      'tiene_solicitud_pendiente': solicitud,
      if (solicitud) 'solicitud_desde': '2026-12-01T09:00:00',
    };

InvitadosService _svcFalso() => InvitadosService(
      rpc: (nombre, params) async {
        if (nombre == 'invitados_listar') {
          return {
            'invitados': [
              _invJson('a', 'Ana Torres', solicitud: true),
              _invJson('b', 'Beto Ruiz'),
              _invJson('g', 'Gloria Paz'),
            ],
          };
        }
        if (nombre == 'invitados_resumen') {
          return {
            'total': 3,
            'solicitudes': 1,
            'nuevos': 2,
            'por_expirar': 0,
            'plus': 0,
            'plus_por_vencer': 0,
            'caducados': 0,
            'convertidos': 0,
          };
        }
        return null;
      },
    );

void main() {
  group('modelo: la solicitud pendiente se parsea (v3a-0)', () {
    test('con el campo de la RPC: true y su fecha', () {
      final inv = InvitadoResumen.fromJson(
          _invJson('a', 'Ana', solicitud: true));
      expect(inv.tieneSolicitudPendiente, isTrue);
      expect(inv.solicitudDesde, isNotNull);
      expect(inv.toJson()['tiene_solicitud_pendiente'], isTrue);
    });

    test('sin el campo (RPC vieja): false y null, sin romper', () {
      final inv = InvitadoResumen.fromJson(_invJson('b', 'Beto'));
      expect(inv.tieneSolicitudPendiente, isFalse);
      expect(inv.solicitudDesde, isNull);
    });
  });

  group('orden «Plus vence antes» (v3a-2)', () {
    InvitadoResumen inv(String id, {DateTime? plusHasta}) =>
        InvitadoResumen(
          id: id,
          nombre: id,
          telefono: '58112233',
          estado: 'activo',
          plusActivo: plusHasta != null,
          plusHasta: plusHasta,
        );

    test('el Plus que vence antes va primero; sin Plus, al final',
        () {
      final tarde = inv('tarde', plusHasta: DateTime(2027, 2, 1));
      final pronto = inv('pronto', plusHasta: DateTime(2026, 12, 20));
      final sinPlus = inv('sin');
      final out = ordenarInvitados([tarde, sinPlus, pronto],
          'plus_vence');
      expect(out.map((i) => i.id).toList(),
          ['pronto', 'tarde', 'sin']);
    });
  });

  group('plan de la tarjeta (V3 §4.1: principal + 1)', () {
    test('reporte manda y el estado acompaña', () {
      final p = planTarjetaInvitadoV3(
          estadoEspecial: 'Caduca en 5 días', reportePendiente: true);
      expect(p.principal?.texto, '⭐ Reporte por confirmar');
      expect(p.secundario?.texto, 'Caduca en 5 días');
    });

    test('candidato: acompañan las visitas antes que el estado', () {
      final p = planTarjetaInvitadoV3(
          estadoEspecial: 'Caduca en 5 días',
          candidato: true,
          visitas: 4);
      expect(p.principal?.texto, '⭐ Listo para inscribirse');
      expect(p.secundario?.texto, contains('4 visitas'));
      expect(p.metadatos, isEmpty);
    });

    test('Plus a 3 días es la señal; a 7, no', () {
      final p3 = planTarjetaInvitadoV3(plusDiasRestantes: 3);
      expect(p3.principal?.texto, '⭐ PLUS · vence en 3 días');
      final p7 = planTarjetaInvitadoV3(plusDiasRestantes: 7);
      expect(p7.principal, isNull);
    });

    test('caducado con visitas: principal + visitas', () {
      final p = planTarjetaInvitadoV3(
          estadoEspecial: 'Caducado', visitas: 2);
      expect(p.principal?.texto, 'Caducado');
      expect(p.secundario?.texto, contains('2 visitas'));
    });

    test('la conversión local desplaza al candidato a metadatos',
        () {
      final p = planTarjetaInvitadoV3(
          conversionLocal: 'Conversión en curso', candidato: true);
      expect(p.principal?.texto, 'Conversión en curso');
      expect(p.metadatos, contains('⭐ Listo para inscribirse'));
    });
  });

  group('pantalla: cabecera V3', () {
    late HttpServer server;

    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfiNoIsolate;
      SharedPreferences.setMockInitialValues({});
      HttpOverrides.global = _HttpReal();
      server = await _servidorFake();
      await Supabase.initialize(
        url: 'http://${server.address.host}:${server.port}',
        anonKey: 'anon-falsa',
      );
      final docs = await Directory.systemTemp.createTemp('g144v3_docs');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'),
              (call) async => docs.path);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(
              const EventChannel('com.llfbandit.app_links/events'),
              MockStreamHandler.inline(onListen: (_, __) {}));
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('com.llfbandit.app_links/messages'),
              (call) async => null);
    });

    tearDownAll(() async {
      await server.close(force: true);
    });

    setUp(() async {
      await _bdVacia();
      ui_inv.servicioInvitadosParaTest = _svcFalso();
      ui_inv.conteoReportesPlusParaTest = () async => 0;
    });

    tearDown(() {
      ui_inv.servicioInvitadosParaTest = null;
      ui_inv.conteoReportesPlusParaTest = null;
    });

    Future<void> montar(WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: AppTema.oscuro(),
        home: const Scaffold(
            body: ui_inv.InvitadosScreen(embebido: true)),
      ));
      await _drenar(tester);
      await tester.pump(const Duration(milliseconds: 450));
    }

    testWidgets(
        'contexto, fila dual con conteos y ayuda; ni chips ni riel',
        (tester) async {
      await montar(tester);
      expect(find.textContaining('Personas registradas en la app'),
          findsOneWidget);
      expect(find.text('Buscar por nombre o teléfono'),
          findsOneWidget);
      // Botón de filtros: etiqueta + conteo del servidor.
      expect(find.text('Todos (3)'), findsOneWidget);
      expect(find.text('Sugerido'), findsOneWidget);
      expect(find.text('Toca una tarjeta para ver su ficha.'),
          findsOneWidget);
      expect(find.text('Seleccionar'), findsOneWidget);
      // La fila de chips y el riel de letras ya no existen.
      expect(find.byType(ChoiceChip), findsNothing);
      expect(find.text('Seleccionar los cargados'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('la hoja de filtros: grupos, conteos y pie',
        (tester) async {
      await montar(tester);
      await tester.tap(find.text('Todos (3)'));
      await _drenar(tester, vueltas: 4);
      expect(find.text('Filtrar invitados'), findsOneWidget);
      expect(find.text('Estado'), findsOneWidget);
      expect(find.text('Tipo'), findsOneWidget);
      expect(find.text('Nuevos (2)'), findsOneWidget);
      expect(find.text('Cuenta por vencer (0)'), findsOneWidget);
      expect(find.text('Vencidos (0)'), findsOneWidget);
      expect(find.text('Ver todos los invitados'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('la hoja de orden: «Orden sugerido», no del servidor',
        (tester) async {
      await montar(tester);
      await tester.tap(find.text('Sugerido'));
      await _drenar(tester, vueltas: 4);
      expect(find.text('Ordenar la lista'), findsOneWidget);
      expect(find.text('Orden sugerido'), findsOneWidget);
      expect(find.text('Más nuevos primero'), findsOneWidget);
      expect(find.text('Plus vence antes'), findsOneWidget);
      expect(find.text('Orden del servidor'), findsNothing);
    });

    testWidgets(
        'la tarjeta: señal de solicitud arriba y acciones con WhatsApp',
        (tester) async {
      await montar(tester);
      // Ana pidió inscribirse: la señal superior se pinta.
      expect(find.textContaining('Pidió inscribirse desde su app'),
          findsOneWidget);
      // Contacto con número válido (iconos con tooltip) y
      // la acción de la solicitud (llena) en la tarjeta.
      expect(find.byIcon(Icons.chat_rounded), findsWidgets);
      expect(find.byIcon(Icons.call_rounded), findsWidgets);
      expect(find.text('Convertir en cliente'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        '«Seleccionar» entra al modo con CERO elegidos y sin barra',
        (tester) async {
      await montar(tester);
      await tester.tap(find.text('Seleccionar'));
      await _drenar(tester, vueltas: 4);
      expect(find.text('Ningún invitado elegido todavía'),
          findsOneWidget);
      // Sin barra de lote: sus acciones no están.
      expect(find.text('Dar Plus'), findsNothing);
      expect(find.text('Dar más días'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
