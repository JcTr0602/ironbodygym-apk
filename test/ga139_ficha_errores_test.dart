/// G-A-08/09/10 (1.39) · Clasificación de errores de la ficha.
///
/// Un solo criterio (esErrorDeRed, en errores_sync) para las
/// tres superficies: Marcas y las dos ramas de Progreso.
/// PostgrestException/StateError → aviso neutro con
/// Reintentar; solo red/timeout → «Sin conexión». Y la
/// guarda canViewProgress abre _cargar() en Progreso: sin
/// permiso no se consulta el servidor.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/errores_sync.dart';
import 'package:ironbody_gym/marcas_cliente.dart';
import 'package:ironbody_gym/ui/ficha_marcas.dart';
import 'package:ironbody_gym/ui/pestana_progreso.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> _asentar(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
  });

  group('esErrorDeRed · criterio único', () {
    test('SocketException es de red', () {
      expect(esErrorDeRed(const SocketException('sin red')), isTrue);
    });

    test('TimeoutException es de red (encargo G-A-08/09)', () {
      expect(
          esErrorDeRed(TimeoutException('tardó', const Duration(seconds: 12))),
          isTrue);
    });

    test('el corte de transporte envuelto en Exception es de red', () {
      expect(esErrorDeRed(Exception('SocketException: sin red')), isTrue);
      expect(esErrorDeRed(Exception('Failed host lookup: x')), isTrue);
    });

    test('PostgrestException NO es de red (el servidor respondió)', () {
      expect(
          esErrorDeRed(const PostgrestException(
              message: 'permission denied', code: '42501')),
          isFalse);
    });

    test('StateError NO es de red (respuesta malformada)', () {
      expect(
          esErrorDeRed(
              StateError('Respuesta inesperada del servidor (marcas).')),
          isFalse);
    });

    test('un error desconocido NO se rotula «sin conexión»', () {
      expect(esErrorDeRed(Exception('algo raro')), isFalse);
    });
  });

  group('G-A-08 · Marcas clasifica antes de rotular', () {
    testWidgets('PostgrestException → aviso neutro, nunca «Sin conexión»',
        (tester) async {
      final svc = MarcasClienteService(
          rpcParaTest: (rpc, params) async => throw const PostgrestException(
              message: 'permission denied', code: '42501'));
      await tester.pumpWidget(MaterialApp(
        home: MarcasClienteScreen(
          clienteId: 11,
          nombreCliente: 'Ana Pérez',
          servicio: svc,
        ),
      ));
      await _asentar(tester);
      expect(find.textContaining('No se pudieron consultar las marcas'),
          findsOneWidget);
      expect(find.textContaining('Sin conexión'), findsNothing);
      expect(find.text('Reintentar'), findsOneWidget);
    });

    testWidgets('respuesta malformada (StateError) → aviso neutro',
        (tester) async {
      final svc = MarcasClienteService(
          rpcParaTest: (rpc, params) async => ['no', 'es', 'un', 'mapa']);
      await tester.pumpWidget(MaterialApp(
        home: MarcasClienteScreen(
          clienteId: 11,
          nombreCliente: 'Ana Pérez',
          servicio: svc,
        ),
      ));
      await _asentar(tester);
      expect(find.textContaining('No se pudieron consultar las marcas'),
          findsOneWidget);
      expect(find.textContaining('Sin conexión'), findsNothing);
      expect(find.text('Reintentar'), findsOneWidget);
    });

    testWidgets('fallo de red → «Sin conexión» (como antes)', (tester) async {
      final svc = MarcasClienteService(
          rpcParaTest: (rpc, params) async =>
              throw const SocketException('sin red'));
      await tester.pumpWidget(MaterialApp(
        home: MarcasClienteScreen(
          clienteId: 11,
          nombreCliente: 'Ana Pérez',
          servicio: svc,
        ),
      ));
      await _asentar(tester);
      expect(find.textContaining('Sin conexión'), findsOneWidget);
      expect(find.text('Reintentar'), findsOneWidget);
    });
  });

  group('G-A-10 · Progreso sin permiso no consulta', () {
    testWidgets('sin sesión ni permiso pinta el aviso de permiso '
        'sin tocar el servidor', (tester) async {
      // Sin sesión: canViewProgress fail-closed = false y
      // isOwner = false. Si la guarda no abriera _cargar(),
      // la RPC a Supabase (sin inicializar en test) dejaría
      // la pantalla en EstadoError, no en el aviso.
      await tester.pumpWidget(const MaterialApp(
        home: PestanaProgreso(clienteId: '11', nombreCliente: 'Ana Pérez'),
      ));
      await _asentar(tester);
      expect(find.text('No tienes permisos para visualizar el progreso.'),
          findsOneWidget);
      expect(find.textContaining('No se pudo cargar el progreso'),
          findsNothing);
    });

    test('la guarda está en _cargar, antes de la RPC (fuente)', () {
      final src = File('lib/ui/pestana_progreso.dart').readAsStringSync();
      final iCargar = src.indexOf('Future<void> _cargar()');
      final iGuarda = src.indexOf('canViewProgress', iCargar);
      final iRpc = src.indexOf("'listar_mediciones_cliente'", iGuarda);
      expect(iGuarda, greaterThan(iCargar));
      expect(iRpc, greaterThan(iGuarda));
    });
  });
}
