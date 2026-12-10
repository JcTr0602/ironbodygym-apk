/// ARGON-USD-APP (adjudicación del veredicto de Argón
/// sobre IBG-138-USD-APP) — las superficies de dinero del
/// dueño con las dos monedas, contra la BD real:
///
/// - 2.1 [ALTA] pestaña Caja: un entrenador EN la lista
///   por su pendiente CUP enseña igualmente su exceso
///   USD en «RECOGIDO SIN APLICAR» (la exclusión es por
///   moneda, no por persona).
/// - 2.2 [ALTA] «Pendiente a recoger»: con arrastre USD
///   vivo, la tarjeta sintética NO fabrica un «Recogido
///   sin aplicar» USD falso (contribución − arrastre).
/// - 2.3 [MEDIA] la misma tarjeta, con una anticipada
///   USD sola, se subtitula «Recogida anticipada sin
///   pagos que la cubran», no «Solo saldo de cobros
///   parciales».
/// - 2.4 [MEDIA] la puerta de la tarjeta (pliegue «Más
///   acciones» → «Registrar recogida…») abre el diálogo
///   CON la advertencia anti-duplicado en USD.
///
/// Arnés: el de recogida_137_ui_test (FFI + sesión de
/// dueño de mentira + bombeo real intercalado). El
/// estado se siembra directo (espejo/libro): lo que se
/// prueba es la SUPERFICIE; el registro real lo fijan
/// recogida_usd_138_test y recogida_137_test.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/ui/pendiente.dart';
import 'package:ironbody_gym/ui/pilar_negocio.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _tid = 111;
const _dueno = 735772141;

String _jwtFalso(String email, int telegramId) {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64({
    'sub': '00000000-0000-0000-0000-0000000000ee',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
    'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
  });
  return '$header.$payload.firma-de-mentira';
}

Future<void> _fijarSesionDueno() async {
  final sesion = jsonEncode({
    'access_token': _jwtFalso('jctr0602@ironbody.gym', _dueno),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000ee',
      'aud': 'authenticated',
      'email': 'jctr0602@ironbody.gym',
      'app_metadata': {'telegram_id': _dueno, 'provider': 'email'},
      'user_metadata': <String, dynamic>{},
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await Supabase.instance.client.auth.setInitialSession(sesion);
}

Future<void> _bdVacia() async {
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  try {
    await File(p.join(dir, 'ironbody.db')).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  final db = await LocalDb.instance.db;
  for (final t in [
    'pagos',
    'pagos_diarios',
    'ventas_suplementos',
    'servicio_ventas',
    'ops_queue',
    'gastos',
    'liquidaciones_caja',
    'entregas_efectivo',
    'espejo_entregas_efectivo',
    // H-15 (Argón 1.38): la tabla USD real también se
    // limpia; sin esto, al sembrar en ella las filas se
    // filtrarían entre tests.
    'espejo_entregas_efectivo_usd',
  ]) {
    await db.delete(t);
  }
  await db.delete('meta', where: 'k = ?', whereArgs: ['usuarios_apk']);
  await db.insert(
      'meta',
      {
        'k': 'usuarios_apk',
        'v': jsonEncode([
          {
            'telegram_id': _tid,
            'nombre': 'Duany',
            'username': 'duany',
            'rol': 'entrenador',
          },
        ]),
      },
      conflictAlgorithm: ConflictAlgorithm.replace);
  await _fijarSesionDueno();
}

Future<void> _pumpReal(WidgetTester tester, {int vueltas = 10}) async {
  await tester.runAsync(() async {
    for (var i = 0; i < vueltas; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 60));
      await tester.pump(const Duration(milliseconds: 16));
    }
  });
}

Future<void> _esperarTexto(WidgetTester tester, String texto) async {
  for (var i = 0; i < 25 && find.text(texto).evaluate().isEmpty; i++) {
    await _pumpReal(tester, vueltas: 4);
  }
}

Future<void> _sembrarPagoCup() async {
  final db = await LocalDb.instance.db;
  await db.insert('pagos', {
    'id': 1,
    'data': jsonEncode({
      'id': 1,
      'monto': 2000,
      'metodo': 'efectivo',
      'entregado': 0,
      'fecha': '2026-11-19',
      'telegram_user_id': _tid,
      // En las filas reales el nombre del entrenador
      // viaja en registrado_por (de ahí lo toma la
      // tarjeta); sin él, la tarjeta se titula
      // «Entrenador 111».
      'registrado_por': 'Duany',
    }),
    'sync_seq': 1,
    'fecha': '2026-11-19',
    'cliente_id': 7,
    'telegram_user_id': _tid,
    'metodo': 'efectivo',
  });
}

/// Una recogida USD ya sincronizada, tal como baja al
/// espejo (resto entero, sin ids: anticipada pura).
/// H-15 (Argón 1.38): siembra en la tabla USD real,
/// `espejo_entregas_efectivo_usd` — antes caía en la
/// tabla CUP con 'moneda': 'USD' en el payload y la
/// batería pasaba sin tocar jamás la lectura del
/// espejo USD de producción.
Future<void> _sembrarEspejoEntregaUsd(double monto, String uuid) async {
  await LocalDb.instance
      .upsertMirror('espejo_entregas_efectivo_usd', 9001, {
    'op_uuid': uuid,
    'entrenador_telegram_id': _tid,
    'monto_entregado': monto,
    'fecha_habana': '2026-11-21',
    'autor_dueno_id': _dueno,
    'movimiento': 'entrega_efectivo_dueno',
    'creada_ts': '2026-11-21T10:00:00-05:00',
    'op_ids_json': null,
    'resto_sin_ids': monto,
    'moneda': 'USD',
  }, 9001);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
  });

  void vista(WidgetTester tester) {
    tester.view.physicalSize = const Size(824, 1830);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
  }

  group('2.1 · pestaña Caja', () {
    testWidgets(
        'en lista por el CUP, su exceso USD se ve igual',
        (tester) async {
      vista(tester);
      await tester.runAsync(() async {
        await _bdVacia();
        await _sembrarPagoCup();
        // La anticipada USD, viva en el libro local.
        final d = await LocalDb.instance.db;
        await d.insert('entregas_efectivo', {
          'op_uuid': 'op-usd-21',
          'entrenador_telegram_id': _tid,
          'monto_entregado': 100.0,
          'fecha_habana': '2026-11-21',
          'autor_dueno_id': _dueno,
          'creada_ts': '2026-11-21T10:00:00.000',
          'op_ids_json': null,
          'resto_sin_ids': 100.0,
          'moneda': 'USD',
        });
      });
      await tester.pumpWidget(
          const MaterialApp(home: PilarNegocio(esDueno: true)));
      await _pumpReal(tester, vueltas: 14);
      await _esperarTexto(tester, 'RECOGIDO SIN APLICAR');
      expect(find.text('RECOGIDO SIN APLICAR'), findsOneWidget);
      expect(
          // F2E-35: la etiqueta ya no repite el encabezado
          // de la sección — el importe manda solo, con su
          // moneda, en la única tarjeta del entrenador.
          find.text('${fmtMonto(100)} USD'),
          findsOneWidget,
          reason: 'estar en la lista por un pendiente CUP '
              'no puede esconder el exceso de la otra moneda');
    });
  });

  group('2.2 y 2.3 · Pendiente a recoger', () {
    Future<void> abrirPendiente(WidgetTester tester) async {
      vista(tester);
      await tester.runAsync(() async {
        await tester.pumpWidget(
            const MaterialApp(home: PendienteScreen()));
      });
      await _pumpReal(tester, vueltas: 12);
    }

    testWidgets(
        '2.2 · arrastre USD vivo: sin exceso USD falso',
        (tester) async {
      await tester.runAsync(() async {
        await _bdVacia();
        // Arrastre USD de una liquidación parcial.
        await LocalDb.instance.upsertMirror('liquidaciones_caja', 1, {
          'entrenador_telegram_id': _tid,
          // E1-G3: la fila viva trae el nombre del
          // entrenador (de ahí lo lee la tarjeta de solo
          // arrastre desde 1.39 M3B-02); sin él la tarjeta
          // cae al genérico «Entrenador».
          'entrenador_nombre': 'Duany',
          'estado': 'parcial',
          'saldo_arrastre': 50,
          'moneda': 'USD',
        }, 9000);
        // La recogida USD normal que lo cubre (resto 50).
        await _sembrarEspejoEntregaUsd(50, 'op-usd-22');
      });
      await abrirPendiente(tester);
      await _esperarTexto(tester, 'Duany');
      expect(find.text('Duany'), findsWidgets,
          reason: 'la tarjeta sintética existe (su '
              'historial manda); lo que no puede existir '
              'es el exceso');
      expect(find.text('Recogido sin aplicar'), findsNothing,
          reason: 'contribución 50 − arrastre USD 50 = 0: '
              'el «sin aplicar» de antes era fabricado');
    });

    testWidgets(
        '2.3 · anticipada USD sola: el subtítulo la nombra',
        (tester) async {
      await tester.runAsync(() async {
        await _bdVacia();
        await _sembrarEspejoEntregaUsd(100, 'op-usd-23');
      });
      await abrirPendiente(tester);
      await _esperarTexto(
          tester, 'Recogida anticipada sin pagos que la cubran');
      expect(
          find.text('Recogida anticipada sin pagos que la cubran'),
          findsOneWidget);
      expect(find.text('Solo saldo de cobros parciales'),
          findsNothing);
      // La línea del exceso vive en el cuerpo expandido
      // de la tarjeta.
      await tester.tap(find.text('Duany').first);
      await _pumpReal(tester, vueltas: 6);
      await _esperarTexto(tester, 'Recogido sin aplicar');
      expect(find.text('Recogido sin aplicar'), findsOneWidget);
      expect(find.text('${fmtMonto(100)} USD'), findsOneWidget);
    });

    testWidgets(
        '2.4 · la puerta de la tarjeta avisa el exceso USD '
        'en el diálogo', (tester) async {
      await tester.runAsync(() async {
        await _bdVacia();
        await _sembrarPagoCup();
        await _sembrarEspejoEntregaUsd(100, 'op-usd-24');
      });
      await abrirPendiente(tester);
      await _esperarTexto(tester, 'Duany');
      await tester.tap(find.text('Duany').first);
      await _pumpReal(tester, vueltas: 6);
      await _esperarTexto(tester, 'Más acciones');
      // El pliegue de acciones de la tarjeta.
      final mas = find.textContaining('Más acciones');
      expect(mas, findsWidgets);
      await tester.tap(mas.first);
      await _pumpReal(tester, vueltas: 6);
      await _esperarTexto(tester, 'Registrar recogida…');
      // La acción vive al final de la tarjeta expandida:
      // hay que traerla a la vista antes de tocarla.
      await tester
          .ensureVisible(find.text('Registrar recogida…').first);
      await _pumpReal(tester, vueltas: 4);
      await tester.tap(find.text('Registrar recogida…').first);
      await _pumpReal(tester, vueltas: 10);
      await _esperarTexto(
          tester, 'Pendiente visible: ${fmtMonto(2000)} CUP');
      expect(
          find.text('Pendiente visible: ${fmtMonto(2000)} CUP'),
          findsOneWidget,
          reason: 'el diálogo de la tarjeta abrió en CUP');
      await tester.tap(find.text('USD'));
      await _pumpReal(tester, vueltas: 6);
      expect(
          find.textContaining(
              'Ya recogido sin aplicar: ${fmtMonto(100)} USD'),
          findsOneWidget,
          reason: 'la advertencia anti-duplicado de '
              'ARGON-138 P3-A1 llega también por esta '
              'puerta, en USD');
    });
  });
}
