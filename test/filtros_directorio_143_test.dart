/// Gestión 1.43 · Filtros del Directorio — familia
/// «ficha incompleta» (pedido de Jc, 2026-12-03: «no
/// puedo filtrar los registros que no tienen móvil»,
/// con la captura de la hoja «Filtrar por estado»).
///
/// Cubre, contra el código vivo:
/// - los predicados `clienteSinMovilBuscar` (ni telefono
///   ni movil con dígitos válidos; un campo vacío NO
///   basta si el otro es válido) y
///   `clienteSinCarnetBuscar` (carnet vacío o nulo);
/// - los conteos nuevos de `conteosDeBuscar` en la
///   misma pasada, con la regla del protegido (no
///   alimenta ningún contador de completitud);
/// - la hoja «Filtrar clientes»: dos grupos (estado y,
///   tras el divisor rotulado, «Ficha incompleta») y el
///   resumen del botón «Filtros» con la opción activa
///   sea del grupo que sea.
///
/// Arnés: el de gestion138 (BD FFI + espejo sembrado +
/// pilar de clientes) y el de gestion129 para la sesión
/// de mentira de los puros.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/buscar.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/pilar_clientes.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

String _jwtFalso(String email, int telegramId) {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64({
    'sub': '00000000-0000-0000-0000-0000000000e7',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
    'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
  });
  return '$header.$payload.firma-de-mentira';
}

Future<void> _fijarSesion(String email, int telegramId) async {
  final sesion = jsonEncode({
    'access_token': _jwtFalso(email, telegramId),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000e7',
      'aud': 'authenticated',
      'email': email,
      'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
      'user_metadata': <String, dynamic>{},
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await Supabase.instance.client.auth.setInitialSession(sesion);
}

/// Siembra del widget: 3 clientes al día —
/// 1 completo, 1 sin móvil (el caso Freddy: ni telefono
/// ni movil), 1 sin carnet. Conteos esperados:
/// Todos 3 · Sin foto 3 · Sin móvil 1 · Sin carnet 1.
Future<void> _sembrar(WidgetTester tester) async {
  const canalEventos = EventChannel('com.llfbandit.app_links/events');
  const canalMensajes = MethodChannel('com.llfbandit.app_links/messages');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockStreamHandler(
          canalEventos, MockStreamHandler.inline(onListen: (_, __) {}));
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(canalMensajes, (_) async => null);
  await tester.runAsync(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    SharedPreferences.setMockInitialValues({});
    try {
      await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
    } catch (_) {}
    final dir = await getDatabasesPath();
    try {
      await File(p.join(dir, 'ironbody.db')).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
    final hasta = _iso(ahoraHabana().add(const Duration(days: 30)));
    Future<void> cli(int id, String nombre,
            {String? telefono, String? movil, String? carnet}) =>
        LocalDb.instance.upsertMirror('clientes', id, {
          'id': id,
          'nombre': nombre,
          if (telefono != null) 'telefono': telefono,
          if (movil != null) 'movil': movil,
          if (carnet != null) 'carnet': carnet,
          'pagado_hasta': hasta,
          'estado': 'activo',
          'activo': 1,
        }, 1);
    await cli(1, 'Completo Uno',
        telefono: '58190001', carnet: '90010112345');
    await cli(2, 'Sin Movil Uno', carnet: '85050512345');
    await cli(3, 'Sin Carnet Uno', telefono: '58190003');
  });
}

/// Drenaje con I/O real (patrón de la casa, gestion138).
Future<void> _drenar(WidgetTester tester, {int vueltas = 8}) async {
  for (var i = 0; i < vueltas; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
}

Widget _app() => MaterialApp(
      theme: AppTema.oscuro(),
      home: const Scaffold(body: PilarClientes(esDueno: true)),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    SharedPreferences.setMockInitialValues({});
    try {
      await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
    } catch (_) {}
  });

  group('1.43 · predicados de ficha incompleta (puros)', () {
    test('sin móvil: ni telefono ni movil con dígitos válidos', () {
      // El caso que lo destapó: ningún campo (Freddy).
      expect(clienteSinMovilBuscar({'id': 59, 'nombre': 'Freddy'}),
          isTrue);
      expect(
          clienteSinMovilBuscar({'telefono': null, 'movil': null}),
          isTrue);
      expect(clienteSinMovilBuscar({'telefono': '', 'movil': ''}),
          isTrue);
      // Dígitos que no son un móvil válido no salvan la ficha.
      expect(
          clienteSinMovilBuscar({'telefono': '12345', 'movil': '  '}),
          isTrue);
      // Teléfono válido con el móvil vacío: NO es sin móvil.
      expect(
          clienteSinMovilBuscar(
              {'telefono': '58191577', 'movil': ''}),
          isFalse);
      // Y viceversa: teléfono vacío con el móvil válido.
      expect(
          clienteSinMovilBuscar(
              {'telefono': '', 'movil': '51234567'}),
          isFalse);
      // El válido puede venir con espacios: mandan los dígitos.
      expect(
          clienteSinMovilBuscar(
              {'telefono': '5819 1577', 'movil': null}),
          isFalse);
      // Yunque 1.43 (C-01): el número guardado con el
      // prefijo 53 (10 dígitos, filas migradas) SÍ es
      // alcanzable por WhatsApp — la regla única es
      // telefonoEfectivoWa, no los 8 dígitos pelados.
      expect(
          clienteSinMovilBuscar(
              {'telefono': '5351234567', 'movil': ''}),
          isFalse);
      expect(
          clienteSinMovilBuscar(
              {'telefono': '', 'movil': '+53 5123 4567'}),
          isFalse);
      // Un fijo (no empieza por 5/6) no es un móvil:
      // sigue contando como «sin móvil».
      expect(
          clienteSinMovilBuscar(
              {'telefono': '78321234', 'movil': null}),
          isTrue);
    });

    test('sin carnet: vacío, nulo o solo espacios', () {
      expect(clienteSinCarnetBuscar({'carnet': '90010112345'}),
          isFalse);
      expect(clienteSinCarnetBuscar({'carnet': ''}), isTrue);
      expect(clienteSinCarnetBuscar({'carnet': null}), isTrue);
      expect(clienteSinCarnetBuscar({'carnet': '   '}), isTrue);
      expect(clienteSinCarnetBuscar({'id': 1}), isTrue);
    });

    test('conteosDeBuscar: las dos claves nuevas cuentan en '
        'la misma pasada y el protegido no las alimenta',
        () async {
      // Sesión de entrenador: el protegido ES vista
      // protegida (como en gestion129/FB-02).
      await _fijarSesion('duany@ironbody.local', 969869611);
      final hasta = _iso(ahoraHabana().add(const Duration(days: 30)));
      final base = <Map<String, dynamic>>[
        {
          'id': 1,
          'nombre': 'Completo',
          'pagado_hasta': hasta,
          'telefono': '58190001',
          'carnet': '90010112345',
          'foto_storage': 'a.jpg',
        },
        {
          'id': 2,
          'nombre': 'Sin Movil',
          'pagado_hasta': hasta,
          'carnet': '85050512345',
          'foto_storage': 'b.jpg',
        },
        {
          'id': 3,
          'nombre': 'Sin Carnet',
          'pagado_hasta': hasta,
          'telefono': '58190003',
          'foto_storage': 'c.jpg',
        },
        {
          'id': 4,
          'nombre': 'Sin Movil Ni Carnet',
          'pagado_hasta': hasta,
          'foto_storage': 'd.jpg',
        },
        {
          'id': 5,
          'nombre': 'Protegido Sin Nada',
          'pagado_hasta': hasta,
          'protegido': 1,
        },
      ];
      final conteos = conteosDeBuscar(base);
      expect(conteos['todos'], 5);
      expect(conteos['sinmovil'], 2,
          reason: 'sin móvil (2) + sin móvil ni carnet (4); '
              'el protegido no alimenta');
      expect(conteos['sincarnet'], 2,
          reason: 'sin carnet (3) + sin móvil ni carnet (4); '
              'el protegido no alimenta');
      expect(conteos['sinfoto'], 0,
          reason: 'los cuatro visibles tienen foto; el '
              'protegido tampoco alimenta sin foto');
    });
  });

  testWidgets(
      '1.43: la hoja agrupa estado y «Ficha incompleta» y '
      'los filtros nuevos aplican con su resumen',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await _sembrar(tester);
    await tester.pumpWidget(_app());
    await _drenar(tester);

    final boton = find.byKey(const ValueKey('directorio-filtros'));
    expect(boton, findsOneWidget);
    expect(find.text('Filtros · Todos (3)'), findsOneWidget);

    await tester.tap(boton);
    await _drenar(tester, vueltas: 4);
    expect(find.text('Filtrar clientes'), findsOneWidget);
    expect(find.text('Filtrar por estado'), findsNothing);
    for (final etiqueta in [
      'Todos (3)',
      'Al día (3)',
      'Por vencer (0)',
      'Vencidos (0)',
      'Sin foto (3)',
      'Sin móvil (1)',
      'Sin carnet (1)',
    ]) {
      expect(find.text(etiqueta), findsOneWidget,
          reason: 'la hoja debe enseñar «$etiqueta»');
    }
    // Los dos grupos, en su orden: el estado encima del
    // rótulo y la completitud debajo.
    final yRotulo = tester.getTopLeft(find.text('Ficha incompleta')).dy;
    expect(tester.getTopLeft(find.text('Vencidos (0)')).dy,
        lessThan(yRotulo),
        reason: 'el grupo de estado va antes del divisor');
    expect(tester.getTopLeft(find.text('Sin foto (3)')).dy,
        greaterThan(yRotulo),
        reason: 'la completitud va tras el divisor rotulado');
    expect(tester.getTopLeft(find.text('Sin móvil (1)')).dy,
        greaterThan(yRotulo));
    expect(tester.getTopLeft(find.text('Sin carnet (1)')).dy,
        greaterThan(yRotulo));

    // Aplicar «Sin móvil»: cierra, el botón resume la
    // opción del grupo de completitud y la lista enseña
    // solo al cliente sin móvil.
    await tester.ensureVisible(find.text('Sin móvil (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sin móvil (1)'));
    await _drenar(tester);
    expect(find.text('Filtrar clientes'), findsNothing);
    expect(find.text('Filtros · Sin móvil (1)'), findsOneWidget);
    expect(find.text('Sin Movil Uno'), findsOneWidget);
    expect(find.text('Completo Uno'), findsNothing);
    expect(find.text('Sin Carnet Uno'), findsNothing);

    // Aplicar «Sin carnet»: el resumen cambia de opción
    // dentro del mismo grupo.
    await tester.tap(boton);
    await _drenar(tester, vueltas: 4);
    await tester.ensureVisible(find.text('Sin carnet (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sin carnet (1)'));
    await _drenar(tester);
    expect(find.text('Filtros · Sin carnet (1)'), findsOneWidget);
    expect(find.text('Sin Carnet Uno'), findsOneWidget);
    expect(find.text('Sin Movil Uno'), findsNothing);
    expect(find.text('Completo Uno'), findsNothing);
  });
}
