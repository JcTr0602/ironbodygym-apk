/// Gestión 1.37 · Frente TRANSFERENCIAS Y FICHA (CAMPO-G1/G2).
///
/// Filas de la lista viva (~/workspace/cola-123/gestion/
/// 137_lista_viva.md):
/// - 137-14 (CAMPO-G1a): fusión defensiva en
///   aplicarEstadoServidor — un pull con las claves bancarias
///   ausentes o vacías ya NO borra los datos locales.
/// - 137-15 (CAMPO-G1b): tarjeta de solo lectura «Datos para
///   transferir» dentro del cobro por transferencia, visible
///   para entrenadores y dueño, con envío al cliente por
///   WhatsApp/SMS.
/// - 137-16 (CAMPO-G2): la cabecera de la ficha sin foto
///   enseña el LOGO del gym, no el arte del rayo.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/ui/ficha_secciones.dart';
import 'package:ironbody_gym/ui/transferencia.dart';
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

Future<void> _bdVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  try {
    await File(p.join(dir, 'ironbody.db')).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

const _ajustesConBanco = <String, dynamic>{
  'tarjeta_bandec': '9224069992732798',
  'tarjeta_bpa': '9205129975185449',
  'movil_confirmacion': '58191577',
  'titular': 'Julio Cesar Perez',
  'efectivo': 2000,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
  });

  group('137-14 · fusión defensiva (función pura)', () {
    test('un pull vacío NO borra ninguna de las 4 claves locales', () {
      final r = fusionarAjustesIntocables(
        <String, dynamic>{
          'tarjeta_bandec': '',
          'tarjeta_bpa': '   ',
          'efectivo': 2100,
        },
        _ajustesConBanco,
      );
      expect(r['tarjeta_bandec'], '9224069992732798');
      expect(r['tarjeta_bpa'], '9205129975185449');
      // Ausentes en el entrante: también se conservan.
      expect(r['movil_confirmacion'], '58191577');
      expect(r['titular'], 'Julio Cesar Perez');
    });

    test('el valor entrante manda cuando trae valor', () {
      final r = fusionarAjustesIntocables(
        <String, dynamic>{'tarjeta_bandec': '1111222233334444'},
        _ajustesConBanco,
      );
      expect(r['tarjeta_bandec'], '1111222233334444');
    });

    test('sin valor en ningún lado, la clave queda sin valor', () {
      final r = fusionarAjustesIntocables(
        <String, dynamic>{'tarjeta_bandec': ''},
        <String, dynamic>{},
      );
      expect((r['tarjeta_bandec'] ?? '').toString().trim(), isEmpty);
    });

    test('las claves NO protegidas siguen el reemplazo total', () {
      final r = fusionarAjustesIntocables(
        <String, dynamic>{'efectivo': 2100},
        _ajustesConBanco,
      );
      expect(r['efectivo'], 2100);
      // Una clave no protegida ausente en el entrante NO se
      // rescata: el reemplazo total sigue siendo la regla.
      final r2 = fusionarAjustesIntocables(
        <String, dynamic>{'tarjeta_bandec': '9224069992732798'},
        <String, dynamic>{'tema': 'oscuro'},
      );
      expect(r2.containsKey('tema'), isFalse);
    });
  });

  group('137-14 · aplicarEstadoServidor (integración)', () {
    test(
        'el pull con bancarias vacías conserva los datos del '
        'teléfono y el resto de ajustes sí se reemplaza', () async {
      await _bdVacia();
      await _fijarSesion(
          email: 'duany@ironbody.gym', telegramId: 111111);
      await LocalDb.instance.setAjustes(_ajustesConBanco);

      await SyncEngine.instance.aplicarEstadoServidor({
        'ajustes': <String, dynamic>{
          'tarjeta_bandec': '',
          'efectivo': 2100,
        },
      });

      final aj = await LocalDb.instance.getAjustes();
      expect(aj['tarjeta_bandec'], '9224069992732798',
          reason: 'la cadena vacía entrante no es orden de borrado');
      expect(aj['tarjeta_bpa'], '9205129975185449');
      expect(aj['movil_confirmacion'], '58191577');
      expect(aj['titular'], 'Julio Cesar Perez');
      expect(aj['efectivo'], 2100,
          reason: 'fuera de las 4 claves, manda el servidor');
    });

    test('el pull con valores nuevos SÍ actualiza los datos',
        () async {
      await _bdVacia();
      await _fijarSesion(
          email: 'duany@ironbody.gym', telegramId: 111111);
      await LocalDb.instance.setAjustes(_ajustesConBanco);

      await SyncEngine.instance.aplicarEstadoServidor({
        'ajustes': <String, dynamic>{
          'tarjeta_bandec': '9999888877776666',
          'tarjeta_bpa': '9205129975185449',
          'movil_confirmacion': '58191577',
          'titular': 'Julio Cesar Perez',
        },
      });

      final aj = await LocalDb.instance.getAjustes();
      expect(aj['tarjeta_bandec'], '9999888877776666');
    });
  });

  group('137-15 · mensaje de datos (puro)', () {
    test('con las dos tarjetas: ambas agrupadas, titular, móvil '
        'y monto', () {
      final m = mensajeDatosTransferencia(
        bandec: '9224069992732798',
        bpa: '9205129975185449',
        movil: '58191577',
        titular: 'Julio Cesar Perez',
        montoTxt: '2 500',
      );
      expect(m, contains('9224 0699 9273 2798'));
      expect(m, contains('9205 1299 7518 5449'));
      expect(m, contains('Julio Cesar Perez'));
      expect(m, contains('58191577'));
      expect(m, contains('2 500'));
    });

    test('con una sola tarjeta no se menciona la otra', () {
      final m = mensajeDatosTransferencia(
        bandec: '9224069992732798',
        bpa: '',
        movil: '',
        titular: '',
        montoTxt: '2 500',
      );
      expect(m, contains('9224 0699 9273 2798'));
      expect(m, isNot(contains('BPA')));
    });

    test('hayDatosTransferencia: hace falta al menos una tarjeta',
        () {
      expect(hayDatosTransferencia('', ''), isFalse);
      expect(hayDatosTransferencia('  ', ''), isFalse);
      expect(hayDatosTransferencia('9224069992732798', ''), isTrue);
      expect(hayDatosTransferencia('', '9205129975185449'), isTrue);
    });
  });

  group('137-15 · tarjeta «Datos para transferir» (widget)', () {
    Widget envolver(Widget hijo) => MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: hijo)),
        );

    testWidgets('enseña los datos agrupados y los dos envíos',
        (t) async {
      await t.pumpWidget(envolver(const TarjetaDatosTransferir(
        bandec: '9224069992732798',
        bpa: '9205129975185449',
        movil: '58191577',
        titular: 'Julio Cesar Perez',
        telefonoClienteWa: '5358191577',
        montoTxt: '2 500',
      )));
      expect(find.text('Datos para transferir'), findsOneWidget);
      expect(find.text('9224 0699 9273 2798'), findsOneWidget);
      expect(find.text('9205 1299 7518 5449'), findsOneWidget);
      expect(find.textContaining('Julio Cesar Perez'), findsWidgets);
      expect(find.textContaining('58191577'), findsWidgets);
      expect(find.text('WhatsApp'), findsOneWidget);
      expect(find.text('SMS'), findsOneWidget);
    });

    testWidgets('sin tarjetas configuradas no se pinta nada',
        (t) async {
      await t.pumpWidget(envolver(const TarjetaDatosTransferir(
        bandec: '',
        bpa: '',
        movil: '58191577',
        titular: 'Julio Cesar Perez',
        telefonoClienteWa: '5358191577',
        montoTxt: '2 500',
      )));
      expect(find.text('Datos para transferir'), findsNothing);
    });

    testWidgets(
        'sin móvil válido del cliente, el envío avisa y no abre '
        'nada', (t) async {
      await t.pumpWidget(envolver(const TarjetaDatosTransferir(
        bandec: '9224069992732798',
        bpa: '',
        movil: '58191577',
        titular: '',
        telefonoClienteWa: '',
        montoTxt: '2 500',
      )));
      await t.tap(find.text('WhatsApp'));
      await t.pump();
      expect(find.textContaining('no tiene un móvil válido'),
          findsOneWidget);
    });
  });

  group('137-15 · cableado en el diálogo de cobro (fuente)', () {
    final s = File('lib/ui/dialogo_pago.dart').readAsStringSync();

    test('el diálogo pinta la tarjeta y lee las 4 claves de los '
        'ajustes', () {
      expect(s.contains('TarjetaDatosTransferir('), isTrue);
      expect(s.contains("aj['tarjeta_bandec']"), isTrue);
      expect(s.contains("aj['tarjeta_bpa']"), isTrue);
      expect(s.contains("aj['movil_confirmacion']"), isTrue);
      expect(s.contains("aj['titular']"), isTrue);
    });

    test('el teléfono del cliente sale de la regla única de la '
        'casa', () {
      expect(s.contains('telefonoEfectivoWa(cliente)'), isTrue);
    });
  });

  group('137-16 · cabecera de la ficha sin foto (widget)', () {
    Widget cabecera({String? heroTag}) => MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: CabeceraFicha(
                nombre: 'Milagro Pineda',
                foto: null,
                colorMarco: Colors.green,
                esCasa: false,
                dias: 20,
                heroTag: heroTag,
                onFotoTap: null,
                onCambiarFoto: () {},
                pagadoHastaTexto: '18/12/2026',
                telefonoTexto: null,
              ),
            ),
          ),
        );

    bool esAsset(Image w, String nombre) =>
        w.image is AssetImage &&
        (w.image as AssetImage).assetName == nombre;

    // 1.41 (G41-FICHA): la adjudicación de la cabecera
    // DEROGA la 137-16 — el logo rectangular recortado
    // al círculo era el defecto FC-03 de la auditoría.
    // Sin foto, el avatar son las INICIALES del cliente
    // y no vive imagen alguna (ni logo ni rayo).
    testWidgets('sin foto: el avatar son las iniciales, '
        'sin logo ni rayo', (t) async {
      await t.pumpWidget(cabecera());
      final imagenes = t.widgetList<Image>(find.byType(Image));
      expect(
          imagenes.any((w) => esAsset(w, 'assets/logo.jpg')), isFalse,
          reason: 'el logo ya no preside la cabecera');
      expect(
          imagenes.any((w) => esAsset(w, 'assets/arte_marca_rayo.jpg')),
          isFalse,
          reason: 'el arte del rayo ya no es el fondo de la ficha');
      expect(find.text('MP'), findsOneWidget,
          reason: 'sin foto, el avatar son las iniciales');
    });

    testWidgets('sin foto y con Hero: también iniciales',
        (t) async {
      await t.pumpWidget(cabecera(heroTag: 'hero-ficha-245'));
      final imagenes = t.widgetList<Image>(find.byType(Image));
      expect(
          imagenes.any((w) => esAsset(w, 'assets/logo.jpg')), isFalse);
      expect(
          imagenes.any((w) => esAsset(w, 'assets/arte_marca_rayo.jpg')),
          isFalse);
      expect(find.byType(Hero), findsOneWidget);
      expect(find.text('MP'), findsOneWidget);
    });
  });
}
