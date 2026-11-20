/// Y4 · X4-04 (MEDIA, ROL, E-19): «Ventas de hoy» y el
/// Historial de Servicios mostraban al entrenador el nombre
/// e importe de clientes PROTEGIDOS sin aplicar
/// esVistaProtegida (pasa cuando el dueño vende una dosis
/// desde el pomo del entrenador a un protegido). Era la
/// única superficie de dinero sin blindaje: fiados e
/// historial de suplementos sí lo aplican.
///
/// Lo que se fija (patrón de la casa, «Cliente protegido 🔒»
/// de mi_nomina): para el NO-dueño, la fila de una venta a
/// protegido enseña «Cliente protegido 🔒» y oculta el
/// importe (y la comisión de la insignia); el dueño sigue
/// viendo nombre e importe completos.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/servicios.dart';
import 'package:ironbody_gym/ui/servicios_historial.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _jwtFalso(String email, int telegramId) {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64({
    'sub': '00000000-0000-0000-0000-0000000000dd',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
    'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
  });
  return '$header.$payload.firma-de-mentira';
}

Future<void> _fijarSesion({
  required String email,
  required int telegramId,
}) async {
  final sesion = jsonEncode({
    'access_token': _jwtFalso(email, telegramId),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000dd',
      'aud': 'authenticated',
      'email': email,
      'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
      'user_metadata': <String, dynamic>{},
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await Supabase.instance.client.auth.setInitialSession(sesion);
}

const _tidGabriel = 1403501391;
const _tidDueno = 735772141;

Future<void> _bdVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfiNoIsolate;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  try {
    await File(p.join(dir, 'ironbody.db')).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

Future<bool> _esperarTexto(WidgetTester tester, String fragmento) async {
  for (var i = 0; i < 90; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)));
    await tester.pump(const Duration(milliseconds: 100));
    if (find.textContaining(fragmento).evaluate().isNotEmpty) {
      return true;
    }
  }
  return false;
}

/// La venta del escenario X4-04: el DUEÑO vende una dosis
/// desde el pomo de Gabriel (pomo 7) a la clienta protegida
/// 50. Gabriel la ve por ser su pomo (visibleParaMi).
Future<void> _sembrarEscenario() async {
  await LocalDb.instance.upsertMirror('suplementos', 3, {
    'id': 3,
    'nombre': 'Creatina',
  }, 1);
  await LocalDb.instance.upsertMirror('servicio_pomos', 7, {
    'id': 7,
    'suplemento_id': 3,
    'titular_telegram_id': _tidGabriel,
    'es_principal': 0,
    'activo': 1,
  }, 1);
  await LocalDb.instance.upsertMirror('clientes', 50, {
    'id': 50,
    'nombre': 'Protegida Uno',
    'estado': 'activo',
    'protegido': 1,
  }, 1);
  await LocalDb.instance.upsertMirror('servicio_ventas', 77, {
    'id': 77,
    'fecha': '${hoyHabanaIso()} 10:30:00',
    'hora': '10:30',
    'tipo': 'dosis_sin_agua',
    'cantidad': 1,
    'precio_unitario': 600,
    'cliente_id': 50,
    'cliente_nombre': 'Protegida Uno',
    'vendedor_id': _tidDueno,
    'registrado_por': _tidDueno,
    'registrado_por_nombre': 'Jc',
    'metodo': 'efectivo',
    'pomo_id': 7,
    'casa': 0,
  }, 1);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.llfbandit.app_links/messages'),
            (call) async => null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.llfbandit.app_links/events'),
            (call) async => null);
    await Supabase.initialize(
        url: 'http://127.0.0.1:9', publishableKey: 'dummy');
  });

  testWidgets(
      'Historial como ENTRENADOR: la venta a protegida sale '
      'enmascarada (sin nombre ni importe)', (tester) async {
    await tester.runAsync(() async {
      await _bdVacia();
      await _sembrarEscenario();
    });
    await tester.pumpWidget(const MaterialApp(
      home: ServiciosHistorialScreen(
        esDueno: false,
        miTid: _tidGabriel,
        misPomosIds: {7},
        personas: {_tidGabriel: 'Gabriel', _tidDueno: 'Jc'},
      ),
    ));
    expect(await _esperarTexto(tester, 'Cliente protegido'),
        isTrue,
        reason: 'X4-04: la fila debe salir enmascarada');
    expect(find.textContaining('Protegida Uno'), findsNothing,
        reason: 'X4-04: el nombre de la protegida no se ve');
    expect(find.textContaining('600 CUP'), findsNothing,
        reason: 'X4-04: el importe de la protegida no se ve');
  });

  Future<void> montarVentasHoy(
      WidgetTester tester,
      {required String email,
      required int tidSesion}) async {
    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await _bdVacia();
      await LocalDb.instance.setAjustes({
        'servicio_precio_sin_agua': 600,
        'servicio_precio_con_agua': 900,
        'servicio_precio_agua': 300,
        'servicio_comision_dosis': 50,
      });
      await LocalDb.instance.setMeta(
          'usuarios_apk',
          jsonEncode([
            {'telegram_id': _tidGabriel, 'nombre': 'Gabriel'},
            {'telegram_id': _tidDueno, 'nombre': 'Jc'},
          ]));
      await _sembrarEscenario();
      await _fijarSesion(email: email, telegramId: tidSesion);
    });
    await tester.pumpWidget(
        const MaterialApp(home: ServiciosScreen()));
    expect(await _esperarTexto(tester, 'Día'), isTrue);
    await tester.tap(find.text('Día'));
    expect(await _esperarTexto(tester, 'Ventas de hoy'), isTrue);
  }

  testWidgets(
      'Ventas de hoy como ENTRENADOR: la venta del dueño '
      'desde su pomo a la protegida sale enmascarada',
      (tester) async {
    await montarVentasHoy(tester,
        email: 'gabriel@ironbody.local', tidSesion: _tidGabriel);
    expect(await _esperarTexto(tester, 'Cliente protegido'),
        isTrue,
        reason: 'X4-04: la fila de hoy debe salir enmascarada');
    expect(find.textContaining('Protegida Uno'), findsNothing,
        reason: 'X4-04: el nombre no se ve en Ventas de hoy');
    expect(find.textContaining('600 CUP'), findsNothing,
        reason: 'X4-04: el importe no se ve en Ventas de hoy');
  });

  testWidgets(
      'Ventas de hoy como DUEÑO: la misma venta se ve '
      'completa', (tester) async {
    await montarVentasHoy(tester,
        email: 'jctr0602@ironbody.gym', tidSesion: _tidDueno);
    expect(await _esperarTexto(tester, 'Protegida Uno'), isTrue,
        reason: 'el dueño sigue viendo todo');
    expect(find.textContaining('600 CUP'), findsWidgets);
  });

  testWidgets(
      'Historial como DUEÑO: la misma venta se ve completa '
      '(nombre e importe)', (tester) async {
    await tester.runAsync(() async {
      await _bdVacia();
      await _sembrarEscenario();
    });
    await tester.pumpWidget(const MaterialApp(
      home: ServiciosHistorialScreen(
        esDueno: true,
        miTid: _tidDueno,
        personas: {_tidGabriel: 'Gabriel', _tidDueno: 'Jc'},
      ),
    ));
    expect(await _esperarTexto(tester, 'Protegida Uno'), isTrue,
        reason: 'el dueño sigue viendo todo');
    expect(find.textContaining('600 CUP'), findsWidgets);
    expect(find.textContaining('Cliente protegido'), findsNothing);
  });
}
