/// 1.38 (G14): la cabecera del Directorio deja de comerse
/// la pantalla — el protagonista es el LISTADO.
///
/// Reporte de campo de Jc (2026-11-20): toda la cabecera
/// (Inscribir / Control de Acceso, pestañas, buscador,
/// línea de conteo y frescura, fila de chips) ocupaba
/// casi el 50 % de la pantalla. Corrección:
/// - acciones en fila fina de 40 dp, rótulos en una línea;
/// - segmentos con el aire estrechado (el botón conserva
///   sus 48 dp de objetivo táctil);
/// - filtros PLEGADOS: un botón «Filtros» que resume el
///   filtro activo con su conteo y abre la hoja con las
///   opciones y sus conteos (regla de Jc 2026-11-13);
///   desde la 1.43 son siete, en dos grupos (estado y
///   «ficha incompleta»);
/// - la frescura sigue en la franja de una línea.
///
/// Arnés: el de ui135_ui08/ui135_ui06 (BD FFI + espejo
/// sembrado + sesión de dueño falsa para la puerta de
/// permisos de Inscribir).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/buscar.dart';
import 'package:ironbody_gym/ui/control_acceso.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/inscribir.dart';
import 'package:ironbody_gym/ui/invitados.dart';
import 'package:ironbody_gym/ui/listas.dart';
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
    'sub': '00000000-0000-0000-0000-0000000000e6',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
    'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
  });
  return '$header.$payload.firma-de-mentira';
}

/// Siembra determinista de conteos: con [cuatro] — 2 al
/// día, 1 por vencer, 1 vencido, los 4 sin foto (conteos:
/// Todos 4 · Al día 2 · Por vencer 1 · Vencidos 1 ·
/// Sin foto 4). Con [catorce], 14 clientes variados para
/// medir la primera pantalla.
Future<void> _sembrar(WidgetTester tester,
    {bool catorce = false, bool sesionDueno = false}) async {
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
    if (sesionDueno) {
      final sesion = jsonEncode({
        'access_token': _jwtFalso('jc@ironbody.local', 735772141),
        'token_type': 'bearer',
        'expires_in': 3600,
        'refresh_token': 'refresh-de-mentira',
        'user': {
          'id': '00000000-0000-0000-0000-0000000000e6',
          'aud': 'authenticated',
          'email': 'jc@ironbody.local',
          'app_metadata': {'telegram_id': 735772141, 'provider': 'email'},
          'user_metadata': <String, dynamic>{},
          'created_at': '2024-01-01T00:00:00.000Z',
        },
      });
      await Supabase.instance.client.auth.setInitialSession(sesion);
    }
    final dir = await getDatabasesPath();
    try {
      await File(p.join(dir, 'ironbody.db')).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
    final hoy = ahoraHabana();
    Future<void> cli(int id, String nombre, int dias) =>
        LocalDb.instance.upsertMirror('clientes', id, {
          'id': id,
          'nombre': nombre,
          'telefono': '581900${id.toString().padLeft(2, '0')}',
          'pagado_hasta': _iso(hoy.add(Duration(days: dias))),
          'estado': 'activo',
          'activo': 1,
        }, 1);
    if (catorce) {
      for (var i = 1; i <= 14; i++) {
        final dias = switch (i % 4) {
          0 => -10,
          1 => 20,
          2 => 3,
          _ => 45,
        };
        await cli(i, 'Cliente Cabecera $i', dias);
      }
    } else {
      await cli(1, 'Al Dia Uno', 30);
      await cli(2, 'Al Dia Dos', 20);
      await cli(3, 'Por Vencer Uno', 3);
      await cli(4, 'Vencido Uno', -5);
    }
  });
}

/// Drenaje con I/O real (la búsqueda lee la BD por el
/// canal FFI): el patrón de la casa (yunque/ui135).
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
      // Como en producción: el pilar vive dentro del
      // Scaffold de Home (ListasScreen usa ChoiceChip y
      // exige el Material que ese Scaffold aporta).
      home: const Scaffold(body: PilarClientes(esDueno: true)),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'G14: el botón Filtros resume el activo y la hoja '
      'aplica cada filtro con su conteo', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await _sembrar(tester);
    await tester.pumpWidget(_app());
    await _drenar(tester);

    final boton = find.byKey(const ValueKey('directorio-filtros'));
    expect(boton, findsOneWidget);
    expect(find.text('Filtros · Todos (4)'), findsOneWidget);
    // La fila permanente de chips ya no existe.
    // 1.40 (E1-G-2): el assert se acota al Directorio —
    // la tira de segmentos del pilar también son
    // ChoiceChip desde E1-G-2, pero son NAVEGACIÓN del
    // pilar, no la fila de filtros que G14 jubiló; la
    // intención (el Directorio sin reguero de chips) se
    // conserva entera.
    expect(
        find.descendant(
            of: find.byType(BuscarScreen),
            matching: find.byType(ChoiceChip)),
        findsNothing);

    // La hoja enseña las siete opciones con sus conteos,
    // en dos grupos (1.43: la familia «ficha incompleta»
    // trae Sin móvil y Sin carnet; la siembra lleva
    // teléfono válido y ningún carnet: 0 y 4).
    await tester.tap(boton);
    await _drenar(tester, vueltas: 4);
    expect(find.text('Filtrar clientes'), findsOneWidget);
    expect(find.text('Ficha incompleta'), findsOneWidget);
    for (final etiqueta in [
      'Todos (4)',
      'Al día (2)',
      'Por vencer (1)',
      'Vencidos (1)',
      'Sin foto (4)',
      'Sin móvil (0)',
      'Sin carnet (4)',
    ]) {
      expect(find.text(etiqueta), findsOneWidget,
          reason: 'la hoja debe enseñar «$etiqueta»');
    }

    // Aplicar «Vencidos»: la hoja cierra, el botón resume
    // el nuevo filtro y la lista enseña solo al vencido.
    await tester.tap(find.text('Vencidos (1)'));
    await _drenar(tester);
    expect(find.text('Filtrar clientes'), findsNothing);
    expect(find.text('Filtros · Vencidos (1)'), findsOneWidget);
    expect(find.text('Vencido Uno'), findsOneWidget);
    expect(find.text('Al Dia Uno'), findsNothing);

    // Aplicar «Al día»: promete exactamente sus 2.
    await tester.tap(boton);
    await _drenar(tester, vueltas: 4);
    await tester.tap(find.text('Al día (2)'));
    await _drenar(tester);
    expect(find.text('Filtros · Al día (2)'), findsOneWidget);
    expect(find.text('Al Dia Uno'), findsOneWidget);
    expect(find.text('Al Dia Dos'), findsOneWidget);
    expect(find.text('Vencido Uno'), findsNothing);
    expect(find.text('Por Vencer Uno'), findsNothing);
  });

  testWidgets('G14: las tres pestañas del pilar navegan',
      (tester) async {
    // Sin fijar 360: la navegación no depende del ancho
    // y con la fuente ancha del arnés los segmentos no
    // caben en 360 (en el teléfono, con Roboto, entran
    // Directorio y Vencimientos y el resto se desliza,
    // como en la captura de Jc). Lo de 360 es la
    // cabecera, que se mide en su propio test.
    await _sembrar(tester);
    await tester.pumpWidget(_app());
    await _drenar(tester);
    expect(find.byType(BuscarScreen), findsOneWidget);

    await tester.tap(find.text('Vencimientos'));
    await _drenar(tester, vueltas: 4);
    expect(find.byType(ListasScreen), findsOneWidget);

    await tester.tap(find.text('Invitados/Plus'));
    await _drenar(tester, vueltas: 4);
    expect(find.byType(InvitadosScreen), findsOneWidget);

    await tester.tap(find.text('Directorio'));
    await _drenar(tester, vueltas: 4);
    expect(find.byType(BuscarScreen), findsOneWidget);
  });

  testWidgets(
      'G14: Inscribir y Control de Acceso se alcanzan en '
      'un toque (dueño)', (tester) async {
    // Superficie por defecto del arnés: a 360 la fuente
    // ancha de tests desborda filas internas de la
    // pantalla de Inscribir (artefacto preexistente de
    // esa pantalla bajo esta fuente, ajeno a G14); lo
    // que se vigila aquí es el toque → destino.
    await _sembrar(tester, sesionDueno: true);
    await tester.pumpWidget(_app());
    await _drenar(tester);

    await tester
        .tap(find.byKey(const ValueKey('clientes-inscribir')));
    await _drenar(tester, vueltas: 4);
    expect(find.byType(InscribirScreen), findsOneWidget);
    await tester.pageBack();
    await _drenar(tester, vueltas: 4);

    await tester.tap(find.byKey(const ValueKey('clientes-acceso')));
    await _drenar(tester, vueltas: 4);
    expect(find.byType(ControlAccesoScreen), findsOneWidget);
    // Drenaje de teardown (deuda cat. 10): temporizador
    // de un disparo de las cargas de Control de Acceso
    // pendiente al desmontar el árbol.
    await tester.pump(const Duration(seconds: 10));
    await tester.pump();
  });

  testWidgets(
      'G14: la cabecera es compacta — el listado empieza '
      'pronto y se ven más filas en la primera pantalla',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await _sembrar(tester, catorce: true);
    await tester.pumpWidget(_app());
    await _drenar(tester);

    // El último elemento de la cabecera es el botón de
    // filtros: su fondo marca el fin de la cabecera.
    // (Sonda G14 sobre la base 1.37.1: la cabecera medía
    // 316 dp hasta el fondo de los chips; la meta de Jc
    // es ≤30 % de 800 = 240 dp.)
    final fondoFiltros = tester
        .getRect(find.byKey(const ValueKey('directorio-filtros')))
        .bottom;
    // 1.50 (B4a-09): el botón de limpiar de la búsqueda
    // ganó su hueco reglamentario de 48 dp y la cabecera
    // cierra 1 dp por encima de la meta original (241 =
    // 30,1 % de 800): el suelo táctil de la casa manda
    // sobre el redondeo de la meta. Se fija 241 con la
    // cita; si la cabecera crece más, este pin salta.
    expect(fondoFiltros, lessThanOrEqualTo(241),
        reason: 'la cabecera debe cerrar en ≤241 dp '
            '(meta 30 % de 800 + el dp del suelo de 48 de '
            'B4a-09); cierra en $fondoFiltros');

    // Y el espacio ganado es listado: la sonda sobre la
    // base contó 5 tarjetas generales enteras en la
    // primera pantalla; ahora deben verse al menos 6.
    var enteras = 0;
    for (final e in find.byType(Card).evaluate()) {
      final r = tester.getRect(find.byWidget(e.widget));
      if (r.bottom <= 800 && r.top >= fondoFiltros) enteras++;
    }
    expect(enteras, greaterThanOrEqualTo(6),
        reason: 'deben verse ≥6 tarjetas enteras; '
            'se ven $enteras');
  });
}
