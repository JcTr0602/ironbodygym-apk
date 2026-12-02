/// INV-RESTOS-G142 — tres restos de APP de Invitados/Plus
/// destapados por el carril de servidor (INV-SERVIDOR-G142,
/// INFORME.md + result.json en
/// ~/workspace/cola-123/gestion/inv_servidor_1.42/):
///
/// - F4 (app): la app republicaba plus_venta_cripto='1' a
///   info_publica desde Ajustes y revertía el arreglo de
///   servidor. La corrección original forzó la publicación
///   a '0' (el cripto estaba descartado por Jc el
///   2026-11-30); el YUNQUE 1.42 (Y-1) la re-adjudicó:
///   Jc reabrió el cripto el 2026-12-02, así que la clave
///   se publica y se lee como las demás y el interruptor
///   es del dueño (ver el grupo F4 de abajo).
/// - N4 (app): clavesPrecioSinFijar inyectaba 1000 si
///   faltaba precio_app_plus; ahora cuenta como sin fijar
///   y la franja «Por revisar» lo nombra «Precio del Plus
///   sin fijar». La app no inventa el precio.
/// - F12 (app): el Dashboard cuenta los Plus vigentes
///   desde invitados_resumen().plus (la fuente de la
///   lista), no desde la página de listar(): un convertido
///   con Plus residual NO suma.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/bloque2_resto.dart';
import 'package:ironbody_gym/invitados.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/permisos_entrenador.dart';
import 'package:ironbody_gym/ui/dashboard.dart';
import 'package:ironbody_gym/ui/panel_por_revisar.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('F4 re-adjudicado (Yunque Y-1) — el cripto se '
      'publica y se lee como los demás métodos', () {
    test('el payload publicado lleva el valor del ajuste '
        'local (1 enciende, como mandó Jc el 2026-12-02)',
        () {
      final pub = ajustesComoInfoPublica(const {
        'plus_venta_activa': 1,
        'plus_venta_transferencia': 1,
        'plus_venta_cripto': 1,
      });
      expect(pub['plus_venta_cripto'], '1');
      expect(pub['plus_venta_activa'], '1');
      expect(pub['plus_venta_transferencia'], '1');
    });

    test('el payload también respeta el ajuste en texto y '
        'el apagado', () {
      expect(
          ajustesComoInfoPublica(const {
            'plus_venta_cripto': '1',
          })['plus_venta_cripto'],
          '1');
      expect(
          ajustesComoInfoPublica(const {
            'plus_venta_cripto': 0,
          })['plus_venta_cripto'],
          '0');
    });

    test('sin ajuste local de cripto, la clave no se '
        'publica (sin verdad que imponer)', () {
      final pub = ajustesComoInfoPublica(const {
        'plus_venta_activa': 1,
      });
      expect(pub.containsKey('plus_venta_cripto'), isFalse);
    });

    test('la reconciliación ya NO re-marca un 1 público a 0: '
        'con el ajuste en 1 no hay deriva', () {
      final locales = ajustesComoInfoPublica(const {
        'plus_venta_cripto': 1,
      });
      final deriva = derivaInfoPublica(
        locales: locales,
        publicos: const {'plus_venta_cripto': '1'},
      );
      expect(deriva, isEmpty);
    });

    test('el estado leído de ajustes sigue al ajuste de '
        'cripto; sin clave, nace dormido', () {
      expect(
          ventaPlusDesdeAjustes(const {'plus_venta_cripto': 1})
              .cripto,
          isTrue);
      expect(
          ventaPlusDesdeAjustes(const {'plus_venta_cripto': 0})
              .cripto,
          isFalse);
      expect(ventaPlusDesdeAjustes(const {}).cripto, isFalse);
      expect(
          textoEstadoVentaPlus(const {
            'plus_venta_activa': 1,
            'plus_venta_transferencia': 0,
            'plus_venta_cripto': 1,
          }),
          contains('Cripto'));
    });
  });

  group('N4 — precio del Plus sin fijar, sin 1000 inventado',
      () {
    test('sin precio_app_plus en el móvil cuenta como sin '
        'fijar', () {
      expect(clavesPrecioSinFijar(const {'mensualidad': 4000}),
          contains('precio_app_plus'));
    });

    test('con precio_app_plus válido no cuenta', () {
      expect(
          clavesPrecioSinFijar(const {'precio_app_plus': 1200}),
          isNot(contains('precio_app_plus')));
    });

    test('precio_app_plus en cero o texto inválido cuenta',
        () {
      expect(clavesPrecioSinFijar(const {'precio_app_plus': 0}),
          contains('precio_app_plus'));
      expect(
          clavesPrecioSinFijar(const {'precio_app_plus': 'x'}),
          contains('precio_app_plus'));
    });

    test('la franja Por revisar lo nombra «Precio del Plus '
        'sin fijar»', () {
      final items = pendientesPorModulo(const FotoPendientesModulos(
          preciosSinFijar: ['precio_app_plus']))[ModuloPanel.configuracion]!;
      expect(items, hasLength(1));
      expect(items.single.titulo, 'Precio del Plus sin fijar');
    });
  });

  group('F12 — Plus vigentes desde invitados_resumen', () {
    // Escenario: 3 invitados con Plus en la lista, uno de
    // ellos CONVERTIDO con Plus residual (la página vieja de
    // listar lo marcaba plus_activo y el conteo local daba
    // 3). El resumen del servidor — la fuente de la lista —
    // dice plus=2: el convertido no cuenta.
    InvitadosService servicioEscenario() => InvitadosService(
          rpc: (nombre, params) async {
            if (nombre == 'invitados_resumen') {
              return {
                'total': 9,
                'plus': 2,
                'plus_por_vencer': 0,
                'por_expirar': 0,
                'nuevos': 4,
                'caducados': 0,
                'convertidos': 4,
              };
            }
            if (nombre == 'invitados_listar') {
              return {
                'invitados': [
                  {
                    'id': '1',
                    'nombre': 'Activo Uno',
                    'estado': 'activo',
                    'plus_activo': true,
                  },
                  {
                    'id': '2',
                    'nombre': 'Activo Dos',
                    'estado': 'activo',
                    'plus_activo': true,
                  },
                  {
                    'id': '3',
                    'nombre': 'Convertido Con Plus',
                    'estado': 'convertido',
                    'plus_activo': true,
                  },
                ],
              };
            }
            throw StateError('RPC inesperada: $nombre');
          },
        );

    test('la cifra del Dashboard (resumen) no cuenta al '
        'convertido con Plus', () async {
      final svc = servicioEscenario();
      final resumen = await svc.resumen();
      expect(resumen, isNotNull);
      expect(resumen!.plus, 2);
    });

    test('control: el conteo viejo sobre la página sí '
        'sobrecontaba (3) — por eso se migró la fuente',
        () async {
      final svc = servicioEscenario();
      final lista = await svc.listar(filtro: 'todos', limite: 500);
      expect(lista.where((i) => i.plusActivo).length, 3,
          reason: 'la página incluye al convertido: contar '
              'desde listar() era el defecto F12');
    });
  });

  // Panel Neon 1.42 (P3-H3): el consumidor REAL de F12 —
  // los tests de arriba prueban el servicio contra su
  // propio mock (se auto-confirman); este monta el
  // Dashboard de verdad contra un servidor HTTP falso
  // cuyo resumen dice plus=2 mientras su página de
  // listar trae 3 plus_activo (el convertido incluido):
  // si el Dashboard volviera a contar desde listar(),
  // pintaría «Plus vigentes: 3» y este test lo caza.
  group('F12 — el Dashboard real pinta el plus del resumen', () {
    late HttpServer server;

    Future<void> drenar(WidgetTester tester,
        {int vueltas = 24, int ms = 120}) async {
      for (var i = 0; i < vueltas; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(Duration(milliseconds: ms));
        });
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfiNoIsolate;
      SharedPreferences.setMockInitialValues({});
      HttpOverrides.global = _HttpRealRestos();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final res = req.response;
        try {
          final path = req.uri.path;
          res.headers.contentType = ContentType.json;
          if (req.method == 'POST' &&
              path.endsWith('obtener_mis_permisos')) {
            // La compuerta del panel: en producción la abre
            // Home con PermisosEntrenador().cargar() antes de
            // pintar el Dashboard; sin esta respuesta el
            // panel se queda en «Cargando tus permisos…».
            res.write(jsonEncode({
              'es_admin': true,
              'activo': true,
              'permisos': <String, dynamic>{},
            }));
          } else if (req.method == 'POST' &&
              path.endsWith('invitados_resumen')) {
            res.write(jsonEncode({
              'total': 9,
              'plus': 2,
              'plus_por_vencer': 0,
              'por_expirar': 0,
              'nuevos': 4,
              'caducados': 0,
              'convertidos': 4,
            }));
          } else if (req.method == 'POST' &&
              path.endsWith('invitados_listar')) {
            res.write(jsonEncode({
              'invitados': [
                {
                  'id': '1',
                  'nombre': 'Activo Uno',
                  'estado': 'activo',
                  'plus_activo': true,
                },
                {
                  'id': '2',
                  'nombre': 'Activo Dos',
                  'estado': 'activo',
                  'plus_activo': true,
                },
                {
                  'id': '3',
                  'nombre': 'Convertido Con Plus',
                  'estado': 'convertido',
                  'plus_activo': true,
                },
              ],
            }));
          } else if (req.method == 'GET') {
            res.write('[]');
          } else {
            res.statusCode = 201;
            res.write('[]');
          }
        } finally {
          await res.close();
        }
      });
      await Supabase.initialize(
        url: 'http://${server.address.host}:${server.port}',
        publishableKey: 'anon-falsa',
      );
    });

    tearDownAll(() async {
      await server.close(force: true);
    });

    /// Sesión de dueño de mentira (el patrón de
    /// inv_ficha_g142): sin ella el Dashboard toma la ruta
    /// del entrenador, que nunca pide el resumen.
    Future<void> fijarSesionDueno() async {
      String b64(Map<String, dynamic> m) => base64Url
          .encode(utf8.encode(jsonEncode(m)))
          .replaceAll('=', '');
      final header = b64({'alg': 'HS256', 'typ': 'JWT'});
      final payload = b64({
        'sub': '00000000-0000-0000-0000-0000000000aa',
        'aud': 'authenticated',
        'exp': 4102444800,
        'iat': 1700000000,
        'email': 'jctr0602@ironbody.gym',
        'role': 'authenticated',
      });
      final sesion = jsonEncode({
        'access_token': '$header.$payload.firma-de-mentira',
        'token_type': 'bearer',
        'expires_in': 3600,
        'refresh_token': 'refresh-de-mentira',
        'user': {
          'id': '00000000-0000-0000-0000-0000000000aa',
          'aud': 'authenticated',
          'email': 'jctr0602@ironbody.gym',
          'app_metadata': {'provider': 'email'},
          'user_metadata': <String, dynamic>{},
          'created_at': '2024-01-01T00:00:00.000Z',
        },
      });
      await Supabase.instance.client.auth.setInitialSession(sesion);
    }

    setUp(() async {
      final dir = await getDatabasesPath();
      for (final sufijo in ['', '-wal', '-shm']) {
        try {
          await File('${p.join(dir, 'ironbody.db')}$sufijo').delete();
        } catch (_) {}
      }
      await LocalDb.resetParaTest();
      await LocalDb.instance.db;
      await fijarSesionDueno();
      // El paso que Home hace en producción antes del
      // panel: cargar los permisos (contra el servidor
      // falso, que responde es_admin).
      await PermisosEntrenador().cargar();
    });

    testWidgets('pinta «Plus vigentes: 2» (del resumen), '
        'no 3 (de la página)', (tester) async {
      tester.view.physicalSize = const Size(1080, 2600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester
          .pumpWidget(const MaterialApp(home: DashboardScreen()));
      await drenar(tester);
      // La fila Plus/Casa vive bajo el balance: se trae a
      // la vista si hace falta.
      final fila = find.text('Plus vigentes: 2');
      if (fila.evaluate().isEmpty) {
        await tester.scrollUntilVisible(fila, 300,
            scrollable: find.byType(Scrollable).first);
        await drenar(tester, vueltas: 6);
      }
      expect(fila, findsOneWidget,
          reason: 'el Dashboard consumió invitados_resumen '
              '(plus=2): el convertido con Plus residual no '
              'suma');
      expect(find.textContaining('Plus vigentes: 3'), findsNothing,
          reason: 'contar desde listar() daría 3: es el '
              'defecto F12 que este test caza si regresa');
      expect(tester.takeException(), isNull);
      // Cierre: desmontar el panel y agotar los
      // temporizadores de una vez que la sesión/panel dejan
      // programados (refresco de sesión, reintentos de
      // sync): sin esto el invariante de timers pendientes
      // tumba el test aunque las aserciones pasen.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(hours: 2));
    });
  });
}

/// HttpOverrides que devuelve el HttpClient REAL (el
/// binding de test instala uno falso que responde 400:
/// aquí el servidor falso es local y de verdad).
class _HttpRealRestos extends HttpOverrides {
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
