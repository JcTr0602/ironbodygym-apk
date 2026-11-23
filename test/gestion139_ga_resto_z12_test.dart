/// Gestión 1.39 · Carril G-A resto Zonas 1–2 — regresiones
/// dirigidas de las piezas testeables en aislamiento:
///
/// - G-A-05: una fila de acceso con `bloqueado=true` y
///   `bloqueado_hasta` ilegible SOBREVIVE al parseo tolerante
///   y cuenta como bloqueo vigente (sin el `!` que pendía de
///   un tryParse forzado).
/// - G-A-12: cambiar de rango en «Actividad en la app de
///   clientes» sin caché de ese rango y sin red NO presenta
///   las filas del rango anterior: queda el vacío con la
///   banda honesta.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/acceso_app_cache.dart';
import 'package:ironbody_gym/actividad_cliente.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/actividad_cliente.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// ── Arnés (la pauta de gestion129_oleada8_test) ───────

String _jwtFalso(String email, int telegramId, {bool admin = false}) {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64({
    'sub': '00000000-0000-0000-0000-0000000000e8',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
    'app_metadata': {
      'telegram_id': telegramId,
      'provider': 'email',
      if (admin) 'rol': 'admin',
    },
  });
  return '$header.$payload.firma-de-mentira';
}

Future<void> _sesionDueno(WidgetTester tester) async {
  final sesion = jsonEncode({
    'access_token': _jwtFalso('jctr0602@ironbody.local', 735772141,
        admin: true),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000e8',
      'aud': 'authenticated',
      'email': 'jctr0602@ironbody.local',
      'app_metadata': {
        'telegram_id': 735772141,
        'provider': 'email',
        'rol': 'admin',
      },
      'user_metadata': <String, dynamic>{},
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await tester.runAsync(() async {
    await Supabase.instance.client.auth.setInitialSession(sesion);
  });
}

Future<void> _bdVacia() async {
  // La pauta de la oleada 8: fábrica SIN isolate — con la de
  // isolate, las lecturas de la sección no completan bajo el
  // reloj falso de testWidgets. Y la BD se PRECALIENTA aquí
  // (dentro de runAsync): si la creación termina después del
  // primer frame, la consulta automática del cliente fijo se
  // pierde y la sección nace vacía.
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfiNoIsolate;
  SharedPreferences.setMockInitialValues({});
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
  await LocalDb.instance.getMeta('calentamiento');
}

Future<void> _pumps(WidgetTester tester, [int n = 12]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    try {
      await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
    } catch (_) {}
  });

  // ── G-A-05 · acceso_app_cache ───────────────────────
  group('G-A-05 · bloqueado_hasta ilegible no tumba la fila', () {
    Map<String, dynamic> fila({
      bool bloqueado = true,
      Object? bloqueadoHasta = 'no-es-una-fecha',
      bool? bloqueoManualVigente,
    }) =>
        {
          'cliente_id': 321,
          'nombre': 'Cliente De Prueba',
          'bloqueado': bloqueado,
          if (bloqueadoHasta != null) 'bloqueado_hasta': bloqueadoHasta,
          if (bloqueoManualVigente != null)
            'bloqueo_manual_vigente': bloqueoManualVigente,
        };

    test('fecha ilegible: la fila sobrevive y el bloqueo '
        'cuenta vigente', () {
      final a = AccesoCliente.intentarDesdeJson(fila());
      expect(a, isNotNull,
          reason: 'una fecha ilegible no puede costar la fila '
              'entera (antes el «!» del tryParse la tumbaba)');
      expect(a!.bloqueoManualVigente, isTrue,
          reason: 'bloqueado sin fecha legible = vigente '
              '(lado seguro)');
    });

    test('sin fecha alguna: también vigente', () {
      final a =
          AccesoCliente.intentarDesdeJson(fila(bloqueadoHasta: null));
      expect(a, isNotNull);
      expect(a!.bloqueoManualVigente, isTrue);
    });

    test('fecha pasada legible: ya no vigente', () {
      final a = AccesoCliente.intentarDesdeJson(
          fila(bloqueadoHasta: '2020-01-01T00:00:00.000Z'));
      expect(a, isNotNull);
      expect(a!.bloqueoManualVigente, isFalse);
    });

    test('fecha futura legible: vigente', () {
      final a = AccesoCliente.intentarDesdeJson(
          fila(bloqueadoHasta: '2999-01-01T00:00:00.000Z'));
      expect(a, isNotNull);
      expect(a!.bloqueoManualVigente, isTrue);
    });

    test('el explícito bloqueo_manual_vigente manda sobre '
        'la fecha ilegible', () {
      final a = AccesoCliente.intentarDesdeJson(
          fila(bloqueoManualVigente: false));
      expect(a, isNotNull);
      expect(a!.bloqueoManualVigente, isFalse);
    });

    test('no bloqueado: no vigente aunque la fecha sea '
        'ilegible', () {
      final a =
          AccesoCliente.intentarDesdeJson(fila(bloqueado: false));
      expect(a, isNotNull);
      expect(a!.bloqueoManualVigente, isFalse);
    });
  });

  // ── G-A-12 · actividad_cliente (widget) ─────────────
  group('G-A-12 · cambiar de rango sin caché ni red', () {
    testWidgets(
        'no presenta las filas del rango anterior: vacío '
        'con la banda honesta', (tester) async {
      var fallar = false;
      final svc = ActividadClienteService(rpcParaTest: (params) async {
        if (fallar) {
          throw Exception('sin red (simulado)');
        }
        return [
          ActividadCliente(
            fuente: 'auditoria',
            idOrigen: 66,
            actor: null,
            accion: 'auto_activacion',
            detalle: const {},
            creadoEn: DateTime.utc(2026, 11, 7, 15),
          ),
        ];
      });
      await tester.runAsync(() async {
        await _bdVacia();
      });
      await _sesionDueno(tester);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SeccionActividadAppClientes(
                servicio: svc, clienteIdFijo: 11),
          ),
        ),
      ));
      await tester.runAsync(
          () => Future.delayed(const Duration(milliseconds: 300)));
      await _pumps(tester);
      // La consulta del rango «Todo» pinta su fila.
      expect(find.text('Activación de la app'), findsOneWidget);
      expect(find.text('Rango: Todo'), findsOneWidget);

      // Cambiar a «Últimos 7 días» sin caché de ese rango
      // y con la red caída.
      fallar = true;
      await tester.tap(find.text('Rango: Todo'));
      await _pumps(tester, 4);
      await tester.tap(find.text('Últimos 7 días'));
      await tester.runAsync(
          () => Future.delayed(const Duration(milliseconds: 300)));
      await _pumps(tester);

      expect(find.text('Activación de la app'), findsNothing,
          reason: 'la fila era del rango anterior: pintarla '
              'bajo el rango nuevo es afirmar un dato falso');
      expect(
          find.textContaining('Sin conexión y sin nada descargado'),
          findsOneWidget,
          reason: 'la banda honesta del vacío sin caché, sin '
              'la fecha de descarga del rango anterior');
    });
  });
}
