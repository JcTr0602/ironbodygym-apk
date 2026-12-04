/// SONDA 1.39: censo geométrico de la pantalla de Invitados
/// a 360 dp, ambos temas y estados. Imprime medidas con el
/// prefijo SONDA139 para el informe del carril y ADEMÁS
/// afirma la corrección visual: en la base (79ab3f4) los
/// estados de selección lanzaban excepciones de desborde
/// (barra de lote del dueño: 266 px a la derecha, con
/// «Extender vida» fuera de pantalla; cabecera de selección:
/// 80 px; riel de letras: 16/52 px por abajo) — aquí ningún
/// estado puede lanzar excepción ni sacar un botón de la
/// pantalla, y la fila descriptiva se colapsa al seleccionar.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auth.dart';
import 'package:ironbody_gym/invitados.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/componentes.dart';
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
    };

List<Map<String, dynamic>> _siete() => [
      _invJson('a', 'Ana Torres', solicitud: true),
      _invJson('b', 'Beto Ruiz'),
      _invJson('g', 'Gloria Paz'),
      _invJson('j', 'Jorge Díaz'),
      _invJson('l', 'Laura Mena'),
      _invJson('pe', 'Pedro Sosa'),
      _invJson('r', 'Rosa Lima'),
    ];

InvitadosService _svcFalso({bool vacio = false}) => InvitadosService(
      rpc: (nombre, params) async {
        if (nombre == 'invitados_listar') {
          return {'invitados': vacio ? [] : _siete()};
        }
        if (nombre == 'invitados_resumen') {
          return {
            'total': vacio ? 0 : 7,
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

void _m(String k, Object? v) {
  // ignore: avoid_print
  print('SONDA139 $k = $v');
}

String _r(Rect r) =>
    'L${r.left.toStringAsFixed(1)} T${r.top.toStringAsFixed(1)} '
    'R${r.right.toStringAsFixed(1)} B${r.bottom.toStringAsFixed(1)} '
    '(${r.width.toStringAsFixed(1)}x${r.height.toStringAsFixed(1)})';

void main() {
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
    final docs = await Directory.systemTemp.createTemp('sonda139_docs');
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

  Future<void> _montar(WidgetTester tester,
      {bool oscuro = true, double alto = 640}) async {
    tester.view.physicalSize = Size(360, alto);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: oscuro ? AppTema.oscuro() : AppTema.claro(),
      // La cáscara real monta la pantalla embebida dentro de
      // su Scaffold: sin Material antecesor los ChoiceChip
      // no pueden construirse.
      home: const Scaffold(
          body: ui_inv.InvitadosScreen(embebido: true)),
    ));
    await _drenar(tester);
    await tester.pump(const Duration(milliseconds: 450));
  }

  testWidgets('censo sin seleccion (oscuro)', (tester) async {
    await _montar(tester);
    expect(find.text('Ana Torres'), findsOneWidget);
    final chips = find.byType(ChoiceChip);
    _m('chips.count', tester.widgetList(chips).length);
    for (var i = 0; i < tester.widgetList(chips).length; i++) {
      final r = tester.getRect(chips.at(i));
      _m('chip[$i]', _r(r));
      if (r.left < 360 && r.right > 360) _m('chip[$i].CORTADO', true);
    }
    // 1.44 (Invitados V3): la fila de chips desapareció (los
    // filtros viven en su hoja); el censo de chips solo corre
    // si quedara alguno.
    if (tester.widgetList(chips).isNotEmpty) {
      final scrollChips = find
          .ancestor(
              of: chips.first, matching: find.byType(SingleChildScrollView))
          .first;
      _m('chipsScroll', _r(tester.getRect(scrollChips)));
    }
    _m('buscador', _r(tester.getRect(find.byType(TextField).first)));
    _m('tarjeta0', _r(tester.getRect(find.byType(Tarjeta).first)));
    final lista = find.byType(ListView).first;
    _m('listView', _r(tester.getRect(lista)));
    // Letras del índice.
    for (final letra in ['A', 'B', 'G', 'J', 'L', 'P', 'R']) {
      final f = find.text(letra);
      if (f.evaluate().isEmpty) continue;
      final w = tester.widget<Text>(f.first);
      _m('letra[$letra]',
          '${_r(tester.getRect(f.first))} color=${w.style?.color}');
    }
    final exc = tester.takeException();
    _m('excepcion', exc);
    expect(exc, isNull);
  });

  testWidgets('censo con seleccion (oscuro, no dueno)', (tester) async {
    await _montar(tester);
    await tester.longPress(find.text('Ana Torres'));
    await tester.pump(const Duration(milliseconds: 500));
    await _drenar(tester, vueltas: 4);
    expect(find.text('1 invitado elegido'), findsOneWidget);
    final barraSel = find
        .ancestor(
            of: find.text('1 invitado elegido'),
            matching: find.byType(Container))
        .first;
    _m('barraSeleccion', _r(tester.getRect(barraSel)));
    final barraLote = find
        .ancestor(
            of: find.text('Extender vida'),
            matching: find.byType(Container))
        .first;
    _m('barraLote', _r(tester.getRect(barraLote)));
    _m('descripcionVisible',
        find.textContaining('Registros desde la app').evaluate().length);
    // 1.39: al seleccionar, la fila descriptiva se colapsa.
    expect(find.textContaining('Registros desde la app'), findsNothing);
    final t0 = tester.widget<Tarjeta>(find.byType(Tarjeta).first);
    _m('tarjeta0.color', t0.color);
    _m('tarjeta0', _r(tester.getRect(find.byType(Tarjeta).first)));
    final exc = tester.takeException();
    _m('excepcion', exc);
    expect(exc, isNull);
  });

  testWidgets('censo con seleccion (oscuro, DUENO)', (tester) async {
    await tester.runAsync(() async {
      await Supabase.instance.client.auth.signInWithPassword(
          email: 'jctr0602@ironbody.gym', password: 'da-igual');
    });
    expect(AuthService().isOwner, isTrue);
    await _montar(tester);
    await tester.longPress(find.text('Ana Torres'));
    await tester.pump(const Duration(milliseconds: 500));
    await _drenar(tester, vueltas: 4);
    expect(find.text('Dar Plus'), findsOneWidget);
    final barraLote = find
        .ancestor(
            of: find.text('Extender vida'),
            matching: find.byType(Container))
        .first;
    _m('barraLoteDueno', _r(tester.getRect(barraLote)));
    for (final t in ['Dar Plus', 'Quitar Plus', 'Extender vida']) {
      final rect = tester.getRect(find.text(t));
      _m('btn[$t]', _r(rect));
      // En la base, «Extender vida» vivía en x=420..602:
      // fuera de la pantalla de 360 dp, inalcanzable.
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(360));
    }
    final exc = tester.takeException();
    _m('excepcion', exc);
    expect(exc, isNull);
    await tester.runAsync(() async {
      await Supabase.instance.client.auth.signOut();
    });
  });

  testWidgets('censo claro sin seleccion', (tester) async {
    await _montar(tester, oscuro: false);
    // 1.44 (V3 · adenda de Jc): el riel de letras ya no
    // existe — el censo claro mide la fila dual nueva.
    _m('botonFiltros.claro',
        _r(tester.getRect(find.text('Todos (7)'))));
    _m('tarjeta0.claro',
        _r(tester.getRect(find.byType(Tarjeta).first)));
    final exc = tester.takeException();
    _m('excepcion', exc);
    expect(exc, isNull);
  });

  testWidgets('censo vacio', (tester) async {
    ui_inv.servicioInvitadosParaTest = _svcFalso(vacio: true);
    await _montar(tester);
    _m('vacio.titulo',
        find.text('Todavía no hay invitados').evaluate().length);
    final exc = tester.takeException();
    _m('excepcion', exc);
    expect(exc, isNull);
  });
}
