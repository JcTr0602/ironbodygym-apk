/// Gestión 1.39 · carril G10-pantallas (oleada): regresiones de
/// los ítems nº 26, 83, 84, 85, 86 y 87 del consolidado
/// (ADJUDICACION_OLEADA_GESTION, módulo G10).
///
///  26 (G10-04) Mi Día: un no-dueño sin telegram_id en la
///     sesión NO ve la vista global (centinela -1).
///  83 (G10-03) Comparativa Mensual: «Nuevos ingresos» cuenta
///     con fechaAltaCliente y sin cuentas de prueba (antes 0).
///  84 (G10-05) Panel: el banner de fallo salta si cae
///     CUALQUIER grupo (dueño) o cualquier lectura antes de la
///     primera carga buena (entrenador).
///  85 (G10-02) fotoIngresosDashboard: los desgloses del mes
///     suman el delta de cola de hoy y «Mejor día» nunca es un
///     día en cero.
///  86 (G10-06) cobradoHoyPorMetodo con banderas: los totales
///     de Mi Día excluyen protegidos (no-dueño) y prueba; sin
///     banderas, el comportamiento de siempre.
///  87 (G10-08) las cuentas de prueba quedan fuera de
///     activosCount/morosos/resumen/nuevosEsteMes, de los
///     desgloses de la foto y del ranking de entrenadores.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/permisos_entrenador.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/comparativa_mensual.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/dashboard.dart';
import 'package:ironbody_gym/ui/mi_dia.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'jornada_ayudas.dart';

// ── Arnés de funciones (patrón gestion128_m2a) ─────────────

int _seq = 77000;
int _opN = 0;

Future<void> _espejo(
    Database db, String tabla, int id, Map<String, dynamic> data,
    {Map<String, Object?>? cols}) async {
  await db.insert(tabla, {
    'id': id,
    'data': jsonEncode(data),
    'sync_seq': _seq++,
    if (cols != null) ...cols,
  });
}

Future<void> _op(String tipo, Map<String, dynamic> payload) =>
    LocalDb.instance.queueOp(
      opUuid: 'g10-op-${_opN++}',
      tipo: tipo,
      payload: payload,
    );

Future<void> _limpiar(Database db) async {
  for (final t in [
    'pagos',
    'pagos_diarios',
    'ventas_suplementos',
    'servicio_ventas',
    'clientes',
    'gastos',
    'ops_queue',
  ]) {
    await db.delete(t);
  }
}

Future<Database> _dbLimpia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  await LocalDb.resetParaTest();
  final db = await LocalDb.instance.db;
  await _limpiar(db);
  return db;
}

String get _hoy => hoyHabanaIso();
String get _pref => _hoy.substring(0, 7);

Map<String, dynamic> _pago(
  int id, {
  required double monto,
  String metodo = 'efectivo',
  int tid = 111,
  int clienteId = 7,
  String? fecha,
}) =>
    {
      'id': id,
      'cliente_id': clienteId,
      'fecha': fecha ?? _hoy,
      'monto': monto,
      'metodo': metodo,
      'entregado': 0,
      'telegram_user_id': tid,
    };

Future<void> _sembrarPago(Database db, Map<String, dynamic> p) =>
    _espejo(db, 'pagos', (p['id'] as num).toInt(), p, cols: {
      'fecha': p['fecha'],
      'cliente_id': p['cliente_id'],
      'telegram_user_id': p['telegram_user_id'],
      'metodo': p['metodo'],
    });

Future<void> _cliente(Database db, int id, Map<String, dynamic> data) =>
    _espejo(db, 'clientes', id, {'id': id, 'estado': 'activo', ...data});

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

// ── Sesión de entrenador SIN telegram_id (nº 26) ───────────

String _jwtSinTelegram(String email, String sub) {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64({
    'sub': sub,
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
    'app_metadata': {'provider': 'email'},
  });
  return '$header.$payload.firma-de-mentira';
}

Future<void> _sesionEntrenadorSinTelegram(WidgetTester tester) async {
  const sub = '00000000-0000-0000-0000-0000000000e7';
  final sesion = jsonEncode({
    'access_token': _jwtSinTelegram('gabriel@ironbody.local', sub),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': sub,
      'aud': 'authenticated',
      'email': 'gabriel@ironbody.local',
      'app_metadata': {'provider': 'email'},
      'user_metadata': <String, dynamic>{},
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await tester.runAsync(() async {
    await Supabase.instance.client.auth.setInitialSession(sesion);
    await jornadaSembrarPermisos(username: 'gabriel');
  });
}

Future<void> _romper(WidgetTester tester, String tabla) async {
  await tester.runAsync(() async {
    final d = await LocalDb.instance.db;
    await d.execute('DROP TABLE $tabla');
  });
}

/// La semilla de permisos de jornada no trae can_ver_cifras y
/// el panel del entrenador sin ese permiso enseña el candado,
/// no las cifras (ni su banner). Se re-siembra con el permiso.
Future<void> _permisosConCifras(WidgetTester tester) async {
  await tester.runAsync(() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        'cache_permisos_entrenador_json@gabriel',
        jsonEncode({
          'can_cobrar_pagos': true,
          'can_inscribir_clientes': true,
          'can_editar_fichas': true,
          'can_gestionar_turnos': true,
          'can_registrar_gastos': true,
          'can_vender_suplementos': true,
          'can_view_payroll': true,
          'can_ver_cifras': true,
        }));
    PermisosEntrenador().limpiar();
    await PermisosEntrenador().cargar();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('G10 · funciones (espejo + cola)', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
    });

    test('85a: el desglose del mes suma el cobro de hoy aún '
        'en cola y cuadra con el total', () async {
      final db = await _dbLimpia();
      await _sembrarPago(db, _pago(1, monto: 1000));
      await _op('pago_mensual', {
        'cliente_id': 7,
        'monto': 2000,
        'metodo': 'transferencia',
        'fecha': _hoy,
      });
      final foto = await fotoIngresosDashboard();
      expect(foto.hoy, 3000);
      expect(foto.mes, 3000);
      expect(foto.porMetodo['efectivo'], 1000);
      expect(foto.porMetodo['transferencia'], 2000);
      expect(
          foto.porMetodo.values.fold<double>(0, (a, b) => a + b),
          foto.mes,
          reason: 'el desglose por método suma la tarjeta del mes');
      expect(foto.porTipo['mensual'], 3000);
      expect(
          foto.porTipo.values.fold<double>(0, (a, b) => a + b),
          foto.mes,
          reason: 'el desglose por tipo suma la tarjeta del mes');
      // 85b (lado positivo): el mejor día es hoy con 3000.
      expect(foto.mejorPeor['mejor']?['dia'], _hoy);
      expect(foto.mejorPeor['mejor']?['monto'], 3000);
    });

    test('85b: sin ningún ingreso, «Mejor día» no existe '
        '(nada de «Mejor día: 01 (0 CUP)»)', () async {
      await _dbLimpia();
      final foto = await fotoIngresosDashboard();
      expect(foto.mes, 0);
      expect(foto.mejorPeor, isEmpty);
    });

    test('86: cobradoHoyPorMetodo excluye protegidos y '
        'prueba SOLO con las banderas pedidas', () async {
      final db = await _dbLimpia();
      await _cliente(db, 900, {'nombre': 'Protegido', 'protegido': 1});
      await _cliente(db, 901, {'nombre': 'Normal'});
      await _cliente(db, 239, {
        'nombre': 'Banco de Pruebas',
        'telefono': '50000000',
      });
      await _sembrarPago(db, _pago(1, monto: 2000, clienteId: 900));
      await _sembrarPago(db, _pago(2, monto: 2000, clienteId: 901));
      await _sembrarPago(db, _pago(3, monto: 2000, clienteId: 239));

      final sinBanderas = await cobradoHoyPorMetodo();
      expect(sinBanderas['efectivo'], 6000,
          reason: 'sin banderas manda el comportamiento de '
              'siempre (la caja no se filtra)');
      final sinProtegidos =
          await cobradoHoyPorMetodo(excluirProtegidos: true);
      expect(sinProtegidos['efectivo'], 4000);
      final sinPrueba = await cobradoHoyPorMetodo(excluirPrueba: true);
      expect(sinPrueba['efectivo'], 4000);
      final sinAmbos = await cobradoHoyPorMetodo(
          excluirProtegidos: true, excluirPrueba: true);
      expect(sinAmbos['efectivo'], 2000);
    });

    test('87: contadores sin cuentas de prueba', () async {
      final db = await _dbLimpia();
      final hoy = DateTime.parse(_hoy);
      final ayer = _iso(hoy.subtract(const Duration(days: 1)));
      final en30 = _iso(hoy.add(const Duration(days: 30)));
      final hace60 = _iso(hoy.subtract(const Duration(days: 60)));
      // 41 normal vencido · 42 normal al día · 43 normal nuevo.
      await _cliente(db, 41, {
        'nombre': 'Vencido',
        'pagado_hasta': ayer,
        'creado': hace60,
      });
      await _cliente(db, 42, {
        'nombre': 'Al Dia',
        'pagado_hasta': en30,
        'creado': hace60,
      });
      await _cliente(db, 43, {
        'nombre': 'Nuevo',
        'pagado_hasta': en30,
        'creado': _hoy,
      });
      // 239 prueba: vencida y nueva a la vez — no cuenta en nada.
      await _cliente(db, 239, {
        'nombre': 'Banco de Pruebas',
        'telefono': '50000000',
        'pagado_hasta': ayer,
        'creado': _hoy,
      });
      expect(await activosCount(), 3);
      expect(await morosos(), 1);
      final resumen = await resumenActivosMorosos();
      expect(resumen.activos, 3);
      expect(resumen.morosos, 1);
      expect(await nuevosEsteMes(), 1);
    });

    test('87: la foto no desglosa pagos de prueba y el '
        'ranking no los acredita', () async {
      final db = await _dbLimpia();
      await _cliente(db, 241, {
        'nombre': 'Banco Pago',
        'telefono': '50000001',
      });
      final primeroDelMes = '$_pref-01';
      await _sembrarPago(
          db,
          _pago(1,
                  monto: 5000,
                  clienteId: 241,
                  fecha: primeroDelMes)
              ..['registrado_por_nombre'] = 'Entrenador X');
      await _sembrarPago(
          db,
          _pago(2,
                  monto: 1000, clienteId: 7, fecha: primeroDelMes)
              ..['registrado_por_nombre'] = 'Entrenador X');
      final foto = await fotoIngresosDashboard();
      expect(foto.porMetodo['efectivo'], 1000,
          reason: 'el desglose solo trae el pago real');
      expect(foto.porTipo['mensual'], 1000);
      final ranking = await rankingEntrenadores();
      Map<String, dynamic>? filaX;
      for (final r in ranking) {
        if ('${r['entrenador']}' == 'Entrenador X') filaX = r;
      }
      expect(filaX?['total'], 1000,
          reason: 'el ranking acredita 1000, no 6000');
    });
  });

  group('G10 · pantallas (jornada)', () {
    setUpAll(() async {
      await jornadaSetUpAll();
      await jornadaCargarRoboto();
    });

    testWidgets('26: entrenador sin telegram_id NO ve la '
        'vista global de Mi Día', (tester) async {
      await jornadaPreparar(tester);
      await _sesionEntrenadorSinTelegram(tester);
      await tester.runAsync(() async {
        final db = LocalDb.instance;
        await db.upsertMirror('clientes', 901, {
          'id': 901,
          'nombre': 'Cliente Visible',
          'protegido': 0,
          'estado': 'activo',
          'pagado_hasta': '2027-01-01',
        }, 1);
        await db.upsertMirror('pagos', 1, {
          'id': 1,
          'cliente_id': 901,
          'monto': 2000,
          'fecha': _hoy,
          'metodo': 'efectivo',
          'periodo': 'mensual',
          'telegram_user_id': 1403501391,
          'registrado_por': 'Gabriel',
          'creado_en': '${_hoy}T09:00:00-05:00',
        }, 2);
      });
      jornadaViewport(tester);
      await tester.pumpWidget(const MaterialApp(home: MiDiaScreen()));
      await jornadaDrenar(tester, vueltas: 10);
      expect(find.textContaining('Cliente Visible'), findsNothing,
          reason: 'nº 26: sin identidad no hay filtro que valga '
              '«todos»: la lista de cobrados sale vacía, no global');
      expect(tester.takeException(), isNull);
    });

    testWidgets('83: «Nuevos ingresos» de la Comparativa '
        'cuenta el alta real y no la de prueba', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await tester.runAsync(() async {
        final db = LocalDb.instance;
        await db.upsertMirror('clientes', 501, {
          'id': 501,
          'nombre': 'Nuevo Real',
          'estado': 'activo',
          'creado': '${_hoy}T08:00:00-05:00',
        }, 1);
        await db.upsertMirror('clientes', 239, {
          'id': 239,
          'nombre': 'Banco de Pruebas',
          'telefono': '50000000',
          'estado': 'activo',
          'creado': '${_hoy}T08:30:00-05:00',
        }, 2);
      });
      jornadaViewport(tester);
      await tester.pumpWidget(
          const MaterialApp(home: ComparativaMensual()));
      await jornadaDrenar(tester, vueltas: 12);
      await jornadaEsperar(tester, find.text('Nuevos ingresos'));
      final tarjetaNuevos = find.ancestor(
        of: find.text('Nuevos ingresos'),
        matching: find.byType(Tarjeta),
      );
      expect(
          find.descendant(
              of: tarjetaNuevos, matching: find.text('1')),
          findsOneWidget,
          reason: 'nº 83: un alta real este mes (la de prueba '
              'no cuenta); antes del arreglo salía 0');
      expect(tester.takeException(), isNull);
    });

    testWidgets('84: entrenador, una lectura rota en la '
        'primera carga enciende el banner del Panel',
        (tester) async {
      final fugados = <Object>[];
      await runZonedGuarded(() async {
        await jornadaPreparar(tester);
        await jornadaSesionEntrenador(tester);
        await _permisosConCifras(tester);
        await _romper(tester, 'pagos');
        jornadaViewport(tester);
        await tester.pumpWidget(
            const MaterialApp(home: DashboardScreen()));
        await jornadaDrenar(tester, vueltas: 12);
      }, (e, _) => fugados.add(e));
      await jornadaDrenar(tester, vueltas: 4);
      expect(find.textContaining('No se pudo actualizar el panel'),
          findsWidgets,
          reason: 'nº 84: sin ninguna carga buena previa, el '
              'cero que pinta «seguro» no es un cero tranquilo');
      expect(tester.takeException(), isNull);
      for (final e in fugados) {
        expect('$e', contains('pagos'),
            reason: 'el único error que puede escapar es el '
                'fallo inyectado de la tabla pagos');
      }
    });
  });
}
