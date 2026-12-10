/// SL-11 · Hub de Turnos (hub_turnos.dart): tres fichas VIS.
///
/// - G12-4: el hub tiene tres puertas al mismo calendario
///   (la tarjeta a «Horario y turnos», que dentro trae otro
///   Calendario, MÁS el «Calendario de excepciones» directo)
///   y la explicación de precedencia dos veces (la tarjeta
///   del hub de configuración y la del desplegable «¿Cómo
///   funciona este hub?»). Corregido: en el hub operativo
///   queda UNA puerta al calendario y la precedencia se
///   explica una sola vez (en el hub de configuración).
/// - G12-6: la tarjeta «¿Un cierre no baja?» vive fija
///   siendo contingencia. Corregido: va PLEGADA; desplegada,
///   su «Comprobar» sigue accesible.
/// - G12-9: la leyenda del mapa semanal (Row rígido)
///   desborda a 360 dp. Corregido: leyenda acotada (Wrap).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/hub_turnos.dart';
import 'package:ironbody_gym/ui/turnos_hub.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<bool> _esperar(WidgetTester tester, bool Function() cond,
    {int intentos = 36}) async {
  for (var i = 0; i < intentos; i++) {
    if (cond()) return true;
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 250)));
    await tester.pump(const Duration(milliseconds: 80));
  }
  return cond();
}

Future<void> _sesionDueno(WidgetTester tester) async {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final jwt =
      '${b64({'alg': 'HS256', 'typ': 'JWT'})}.${b64({
            'sub': '00000000-0000-0000-0000-0000000000e6',
            'aud': 'authenticated',
            'exp': 4102444800,
            'iat': 1700000000,
            'email': 'jc@ironbody.local',
            'role': 'authenticated',
            'app_metadata': {
              'telegram_id': 735772141,
              'provider': 'email'
            },
          })}.firma';
  final sesion = jsonEncode({
    'access_token': jwt,
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-x',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000e6',
      'aud': 'authenticated',
      'email': 'jc@ironbody.local',
      'app_metadata': {'telegram_id': 735772141, 'provider': 'email'},
      'user_metadata': <String, dynamic>{},
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await tester.runAsync(() async {
    await Supabase.instance.client.auth.setInitialSession(sesion);
  });
}

/// Sesión de ENTRENADOR (no dueño): las fichas G12-6/G12-9
/// miran la vista del entrenador. Se fija la sesión en vez
/// de cerrar la del dueño: signOut contra el servidor dummy
/// dejaba una AuthUnknownException sin atrapar en el árbol.
Future<void> _sesionEntrenador(WidgetTester tester) async {
  String b64(Map<String, dynamic> m) => base64Url
      .encode(utf8.encode(jsonEncode(m)))
      .replaceAll('=', '');
  final jwt =
      '${b64({'alg': 'HS256', 'typ': 'JWT'})}.${b64({
            'sub': '00000000-0000-0000-0000-0000000000e7',
            'aud': 'authenticated',
            'exp': 4102444800,
            'iat': 1700000000,
            'email': 'gabriel@ironbody.local',
            'role': 'authenticated',
            'app_metadata': {
              'telegram_id': 1403501391,
              'provider': 'email'
            },
          })}.firma';
  final sesion = jsonEncode({
    'access_token': jwt,
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-g',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000e7',
      'aud': 'authenticated',
      'email': 'gabriel@ironbody.local',
      'app_metadata': {'telegram_id': 1403501391, 'provider': 'email'},
      'user_metadata': <String, dynamic>{},
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await tester.runAsync(() async {
    await Supabase.instance.client.auth.setInitialSession(sesion);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    const dirFuentes =
        '/home/hatch/flutter-sdk/flutter/bin/cache/artifacts/material_fonts';
    final loader = FontLoader('Roboto');
    for (final f in [
      'Roboto-Regular.ttf',
      'Roboto-Medium.ttf',
      'Roboto-Bold.ttf'
    ]) {
      final bytes = await File('$dirFuentes/$f').readAsBytes();
      loader.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await loader.load();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://127.0.0.1:9', publishableKey: 'dummy');
  });

  setUp(() async {
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
  });

  testWidgets(
      'G12-4: una sola puerta al calendario en el hub y la '
      'precedencia una sola vez', (tester) async {
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await _sesionDueno(tester);
    await tester.pumpWidget(const MaterialApp(home: HubTurnosScreen()));
    expect(
        await _esperar(
            tester,
            () => find
                .textContaining('alendario')
                .evaluate()
                .isNotEmpty),
        isTrue);
    // Puertas que nombran el calendario en el hub operativo:
    // hoy son DOS («Horario y turnos (patrón y calendario)»,
    // que abre el otro hub con su propio Calendario, y el
    // «Calendario de excepciones» directo).
    // Reconciliación 1.36: la unicidad es de PUERTAS, no de
    // menciones — el párrafo de ayuda del hub (también en
    // una Tarjeta, pero sin onTap) nombra el calendario en
    // prosa y los finders anchos lo contaban como segunda
    // puerta. Se cuentan solo los textos cuya Tarjeta es
    // tocable.
    var puertasCalendario = 0;
    for (final el in find.textContaining('alendario').evaluate()) {
      Tarjeta? tarjeta;
      el.visitAncestorElements((a) {
        if (a.widget is Tarjeta) {
          tarjeta = a.widget as Tarjeta;
          return false;
        }
        return true;
      });
      if (tarjeta?.onTap != null) puertasCalendario++;
    }
    expect(puertasCalendario, 1,
        reason: 'G12-4: una sola puerta al calendario');
    expect(find.text('Calendario de excepciones'), findsOneWidget);
    // La precedencia NO se re-explica en este hub: su única
    // explicación vive en el hub de configuración.
    expect(
        find.textContaining('mientras siga abierto'),
        findsNothing,
        reason: 'G12-4: la precedencia no se explica dos veces');
    await tester.pumpWidget(const MaterialApp(home: TurnosHubScreen()));
    expect(
        await _esperar(
            tester,
            () => find
                .textContaining('haya abierto o no')
                .evaluate()
                .isNotEmpty),
        isTrue,
        reason: 'la explicación de precedencia sigue viva, '
            'una sola vez, en el hub de configuración');
    expect(find.textContaining('haya abierto o no'), findsOneWidget);
  });

  testWidgets(
      'G12-6: «¿Un cierre no baja?» plegada; el control la '
      'despliega y «Comprobar» queda accesible', (tester) async {
    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await _sesionEntrenador(tester);
    await tester.pumpWidget(const MaterialApp(home: HubTurnosScreen()));
    // F3B-16 (CONTRATO MOVIDO): la semana del hub ahora
    // son 7 filas de día con ranuras ≥56 dp — mucho más
    // alta que el mapa de calor anterior — y la tarjeta de
    // la contingencia nace fuera del alcance de la lista
    // perezosa: se llega a ella HACIENDO SCROLL (como el
    // usuario), no esperando frames sin mover la lista.
    // Primero, que el hub termine de cargar (la sección
    // «Semana» montada es la señal: sin ella aún no hay
    // lista que arrastrar).
    expect(
        await _esperar(
            tester,
            () => find.text('Semana').evaluate().isNotEmpty),
        isTrue);
    final titulo = find.textContaining('¿Un cierre no baja?');
    // scrollUntilVisible exige que el buscado ya exista
    // en el árbol: primero se arrastra la lista hasta
    // que la tarjeta entra en su alcance de construcción.
    for (var i = 0; i < 12 && titulo.evaluate().isEmpty; i++) {
      await tester.drag(
          find.byType(Scrollable).first, const Offset(0, -300));
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(titulo, findsOneWidget,
        reason: 'la tarjeta de la contingencia existe en '
            'el hub del entrenador');
    await tester.scrollUntilVisible(titulo, 200,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 300));
    // Plegada: la tarjeta de la contingencia ocupa solo su
    // título (el contenido existe en el árbol — contrato
    // M3-B2/C2 — pero con alto pintado cero).
    final comprobar = find.text('Comprobar');
    expect(comprobar, findsOneWidget);
    final tarjeta = find.ancestor(
        of: comprobar, matching: find.byType(Tarjeta));
    expect(tarjeta, findsOneWidget);
    final altoPlegada = tester.getSize(tarjeta).height;
    expect(altoPlegada, lessThan(90),
        reason: 'G12-6: plegada, la tarjeta no ocupa espacio '
            'permanente (solo el título que resume su estado)');
    // El control la despliega y el contenido queda usable.
    await tester.tap(titulo);
    await tester.pump(const Duration(milliseconds: 300));
    expect(
        await _esperar(
            tester,
            () => tester.getSize(tarjeta).height > altoPlegada + 40,
            intentos: 12),
        isTrue,
        reason: 'G12-6: al desplegar, el contenido de la '
            'contingencia se hace visible');
    expect(tester.takeException(), isNull);
    // F02-HF (z29_sl11-3): «queda accesible» no se mide
    // solo por la altura de la tarjeta: se hace scroll
    // hasta «Comprobar», su rect debe quedar DENTRO del
    // viewport del teléfono (420×800) y el toque debe ser
    // efectivo (sin warnIfMissed silenciado ni excepción
    // de hit-test).
    await tester.scrollUntilVisible(comprobar, 200,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(comprobar, findsOneWidget,
        reason: 'G12-6: desplegada, «Comprobar» sigue en '
            'el árbol');
    final rectComprobar = tester.getRect(comprobar);
    final viewport = tester.view.physicalSize /
        tester.view.devicePixelRatio;
    expect(rectComprobar.top, greaterThanOrEqualTo(0),
        reason: '«Comprobar» no queda sobre el borde '
            'superior del viewport');
    expect(rectComprobar.bottom, lessThanOrEqualTo(viewport.height),
        reason: '«Comprobar» no queda bajo el borde inferior '
            'del viewport tras el scroll');
    expect(rectComprobar.left, greaterThanOrEqualTo(0));
    expect(rectComprobar.right, lessThanOrEqualTo(viewport.width));
    await tester.tap(comprobar);
    await tester.pump(const Duration(milliseconds: 300));
    // El toque dispara la comprobación contra el servidor
    // dummy (falla rápido o por su timeout): se drena para
    // no dejar futuros ni temporizadores colgados.
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 250)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump(const Duration(seconds: 13));
    expect(tester.takeException(), isNull,
        reason: 'el toque sobre «Comprobar» es efectivo '
            '(alcanza el control, no una capa que lo tapa)');
  });

  testWidgets('G12-9: la semana por filas y su leyenda '
      'no desbordan a 360 dp', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await _sesionEntrenador(tester);
    await tester.pumpWidget(const MaterialApp(home: HubTurnosScreen()));
    expect(
        await _esperar(
            tester,
            () => find.text('Semana').evaluate().isNotEmpty),
        isTrue);
    // F3B-16 (CONTRATO MOVIDO): el mapa de calor y su
    // leyenda fija («Lo que pasó» / «Lo programado»
    // siempre) ya no existen: la semana son 7 filas de
    // día con nombre completo y la leyenda SOLO nombra
    // los términos presentes esa semana. Sin patrón
    // sembrado, la semana es «Sin asignar» y ese es el
    // término que la leyenda debe enseñar — sin
    // desbordar a 360 dp.
    await tester.scrollUntilVisible(
        find.textContaining('Domingo'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Sin asignar'), findsWidgets,
        reason: 'las ranuras sin patrón se dicen «Sin '
            'asignar» y la leyenda recoge el término');
    expect(tester.takeException(), isNull,
        reason: 'G12-9: a 360 dp las filas y la leyenda '
            'no pueden desbordar (RenderFlex overflow)');
  });
}
