/// 1.39 (GC-01 · GC-02 · GC-03) — caza visual G-C de
/// Gestión: los ejes de la cara diaria, MEDIDOS a
/// 360×800 con la fuente real (Roboto, como el arnés
/// de argonfix_directorio):
///
/// GC-01 · los rótulos de sección de la Lupa («CLIENTES»,
/// «RECIENTES») nacían en x=0 mientras el buscador y las
/// filas viven a 16 dp. Hoy: el rótulo nace en el eje de
/// la casa (variante pagina de EncabezadoSeccion).
///
/// GC-02 · el Directorio convivía con dos ejes (16 y
/// 12): buscador, cartel de lista vieja, tarjetas y el
/// borde del panel RECIENTES a 12; el resto a 16. Hoy:
/// todo nace a 16 y cierra a 344 (360 − 16).
///
/// GC-03 · la píldora de estado recortaba la fecha con
/// elipsis («vence 20/12/…») de forma sistemática en las
/// filas con botón de cobro: el chip lleva la fecha
/// corta (dd/mm, sin año — el año vive en la ficha) como
/// SEGMENTO FIJO del badge, que nunca se recorta; lo que
/// cede es el verbo de la frase. La prueba mide el
/// párrafo de la fecha contra su ancho natural: si la
/// elipsis actuara, el ancho pintado sería menor.
///
/// Arnés: el de gestion138_recientes_panel /
/// argonfix_directorio (BD FFI + espejo sembrado +
/// recientes en SharedPreferences).
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/buscar.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/lupa_universal.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _kPanel = ValueKey('directorio-recientes-panel');

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

String _ddmm(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/'
    '${d.month.toString().padLeft(2, '0')}';

Map<String, Object?> _cliente(int id, String nombre, String pagadoHasta) => {
      'id': id,
      'nombre': nombre,
      'telefono': '581900$id',
      'pagado_hasta': pagadoHasta,
      'estado': 'activo',
      'activo': 1,
    };

Future<void> _preparar(
  WidgetTester tester, {
  required List<Map<String, Object?>> clientes,
  List<String>? recientesDirectorio,
  List<String>? recientesLupa,
  bool listaVieja = false,
}) async {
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
    var seq = 0;
    for (final c in clientes) {
      await LocalDb.instance
          .upsertMirror('clientes', c['id'] as int, c, ++seq);
    }
    final prefs = await SharedPreferences.getInstance();
    if (recientesDirectorio != null) {
      await prefs.setStringList(
          'directorio_recientes_v1', recientesDirectorio);
    }
    if (recientesLupa != null) {
      await prefs.setStringList('lupa_recientes_v1', recientesLupa);
    }
    if (listaVieja) {
      // La última bajada completa, hace 48 h: el cartel
      // de «lista vieja» (≥24 h) debe aparecer.
      await LocalDb.instance.setMeta(
          'ultimo_pull_ts',
          ahoraHabana()
              .subtract(const Duration(hours: 48))
              .toIso8601String());
    }
  });
}

void _vista360(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    // La fuente REAL (Roboto): sin cargarla, el glifo de
    // prueba es ~60 % más ancho que el de la app y la
    // medición de GC-03 no mediría nada real. Mismo
    // patrón que el arnés de argonfix_directorio.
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
    // 1.40 (ADJ-TIPO-01/02): la Barlow real, como en el
    // arnés de jornada — el cuerpo de la app ya es
    // Barlow y medirlo con el glifo de reserva fabrica
    // desbordes fantasma.
    final loaderBarlow = FontLoader('Barlow');
    for (final f in [
      'Barlow-Regular.ttf',
      'Barlow-Italic.ttf',
      'Barlow-Medium.ttf',
      'Barlow-SemiBold.ttf',
      'Barlow-Bold.ttf',
      'Barlow-ExtraBold.ttf'
    ]) {
      final bytes = await File('assets/fonts/$f').readAsBytes();
      loaderBarlow
          .addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await loaderBarlow.load();
  });

  testWidgets(
      'GC-02 · Directorio: buscador y tarjeta de resultado '
      'nacen a 16 dp y cierran a 344 a 360×800',
      (tester) async {
    _vista360(tester);
    final hoy = ahoraHabana();
    await _preparar(tester, clientes: [
      _cliente(78, 'Directorio Uno', _iso(hoy.add(const Duration(days: 28)))),
    ]);
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.oscuro(),
      home: const BuscarScreen(),
    ));
    await tester.pumpAndSettle();

    final buscador = find.byType(CampoTexto).first;
    expect(buscador, findsOneWidget);
    expect(tester.getTopLeft(buscador).dx, closeTo(AppEspacio.lg, 0.1),
        reason: 'el buscador nacía a 12 dp (AppEspacio.md) '
            'mientras la cabecera va a 16');

    // La superficie PINTADA de la tarjeta (su Material):
    // el widget Card incluye su propio margen en su caja,
    // así que el eje se mide sobre la superficie.
    final tarjeta = find.ancestor(
        of: find.byType(FilaCliente).first, matching: find.byType(Card));
    expect(tarjeta, findsOneWidget);
    final superficie = find.descendant(
        of: tarjeta, matching: find.byType(Material));
    final rect = tester.getRect(superficie.first);
    expect(rect.left, closeTo(AppEspacio.lg, 0.1),
        reason: 'la tarjeta de resultado nacía a 12 dp; la '
            'misma FilaCliente va a 16 en Lupa y Listas');
    expect(rect.right, closeTo(360 - AppEspacio.lg, 0.1),
        reason: 'el eje es simétrico: cierra a 360 − 16');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'GC-02 · Directorio: el borde del panel RECIENTES '
      'nace a 16 dp a 360×800', (tester) async {
    _vista360(tester);
    final hoy = ahoraHabana();
    await _preparar(
      tester,
      clientes: [
        _cliente(
            77, 'Reciente Uno', _iso(hoy.add(const Duration(days: 28)))),
        _cliente(78, 'Directorio Uno',
            _iso(hoy.add(const Duration(days: 28)))),
      ],
      recientesDirectorio: const ['77'],
    );
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.oscuro(),
      home: const BuscarScreen(),
    ));
    await tester.pumpAndSettle();

    final panel = find.byKey(_kPanel);
    expect(panel, findsOneWidget);
    // La caja DECORADA del panel (su DecoratedBox): el
    // Container incluye su margen exterior en su caja.
    final caja = find.descendant(
        of: panel, matching: find.byType(DecoratedBox));
    final rect = tester.getRect(caja.first);
    expect(rect.left, closeTo(AppEspacio.lg, 0.1),
        reason: 'el panel era el tercer elemento al eje '
            'de 12 de la pantalla');
    expect(rect.right, closeTo(360 - AppEspacio.lg, 0.1));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'GC-02 · Directorio: el cartel de lista vieja nace '
      'a 16 dp a 360×800', (tester) async {
    _vista360(tester);
    final hoy = ahoraHabana();
    await _preparar(
      tester,
      clientes: [
        _cliente(
            78, 'Directorio Uno', _iso(hoy.add(const Duration(days: 28)))),
      ],
      listaVieja: true,
    );
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.oscuro(),
      home: const BuscarScreen(),
    ));
    await tester.pumpAndSettle();

    final cartel = find.ancestor(
        of: find.textContaining('Lista desactualizada'),
        matching: find.byType(Container));
    expect(cartel, findsWidgets);
    final rect = tester.getRect(cartel.first);
    expect(rect.left, closeTo(AppEspacio.lg, 0.1),
        reason: 'el cartel vivía a 12 dp con literales, '
            'fuera del eje de su pantalla');
    expect(rect.right, closeTo(360 - AppEspacio.lg, 0.1));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'GC-03 · la fecha del chip se lee ENTERA a 360 dp '
      'en la fila con botón de cobro y menú', (tester) async {
    _vista360(tester);
    final hoy = ahoraHabana();
    final alDia = hoy.add(const Duration(days: 28));
    final porVencer = hoy.add(const Duration(days: 4));
    final vencido = hoy.subtract(const Duration(days: 5));
    final vencido14 = hoy.subtract(const Duration(days: 14));
    await _preparar(tester, clientes: [
      _cliente(78, 'Al Dia Prueba', _iso(alDia)),
      _cliente(79, 'Por Vencer Prueba', _iso(porVencer)),
      _cliente(80, 'Vencido Prueba', _iso(vencido)),
      _cliente(81, 'Vencido Catorce', _iso(vencido14)),
    ]);
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.oscuro(),
      home: const BuscarScreen(),
    ));
    await tester.pumpAndSettle();

    // El escenario de la caza: la fila ancha del
    // Directorio, con su botón circular de cobro.
    expect(find.byType(BotonCobroRapidoFila), findsWidgets,
        reason: 'la fila medida es la del Directorio, con '
            'el botón de cobro que le roba el ancho al chip');

    // Frase (flexible: el dato de urgencia manda) y fecha
    // (segmento fijo del badge: jamás se recorta). La
    // lectura completa es frase + ' ' + fecha.
    final esperados = <int, (String, String)>{
      78: ('Al día · vence', _ddmm(alDia)),
      80: ('Hace 5 días · venció', _ddmm(vencido)),
      81: ('Hace 14 días · venció', _ddmm(vencido14)),
    };
    for (final e in esperados.entries) {
      final fila = find.byWidgetPredicate(
          (w) => w is FilaCliente && w.cliente['id'] == e.key);
      expect(fila, findsOneWidget);
      final badge =
          find.descendant(of: fila, matching: find.byType(BadgeEstado));
      expect(badge, findsOneWidget);
      final b = tester.widget<BadgeEstado>(badge);
      expect(b.texto, e.value.$1,
          reason: 'la frase del chip (dato de urgencia '
              'primero, doctrina 136-233)');
      expect(b.fecha, e.value.$2,
          reason: 'la fecha del chip va corta (dd/mm, sin '
              'año — el año vive en la ficha) y aparte');
      // El segmento de la fecha es el ÚLTIMO Text del
      // badge y se pinta a su ancho natural completo:
      // si la elipsis lo tocara, mediría menos.
      final textos =
          find.descendant(of: badge, matching: find.byType(Text));
      expect(textos, findsNWidgets(2));
      expect(tester.widget<Text>(textos.last).data, ' ${e.value.$2}');
      final rp = tester.renderObject<RenderParagraph>(textos.last);
      final natural = rp.getMaxIntrinsicWidth(double.infinity);
      expect(rp.size.width, greaterThanOrEqualTo(natural - 0.5),
          reason: 'la fecha «${e.value.$2}» se pinta a '
              '${rp.size.width} dp de '
              '${natural.toStringAsFixed(1)} naturales: '
              'quedó recortada (antes: «vence 20/12/…»)');
    }

    // La fila del por-vencer CON teléfono lleva además la
    // pastilla «Avisar» (trailing de 172 dp): el badge
    // queda a ~48 dp, donde ni el segmento fijo cabe. Ahí
    // el badge degrada a su tercer escalón — un solo texto
    // flexible, el comportamiento histórico — y sobre
    // todo NO desborda (un segmento fijo sin medir
    // desbordaba 25 px en esta fila).
    final fila79 = find.byWidgetPredicate(
        (w) => w is FilaCliente && w.cliente['id'] == 79);
    expect(fila79, findsOneWidget);
    final badge79 =
        find.descendant(of: fila79, matching: find.byType(BadgeEstado));
    expect(badge79, findsOneWidget);
    expect(tester.widget<BadgeEstado>(badge79).fecha, _ddmm(porVencer));
    // 1.40 (ADJ-TIPO-01/02): la cota de 71 dp estaba
    // calibrada con la pastilla «Avisar» medida con el
    // glifo de reserva (124 dp: exprimía el badge a
    // 48 dp y su tercer escalón). Con la Barlow real la
    // pastilla mide sus 79 dp verdaderos y el badge
    // respira hasta su segundo escalón (frase flexible
    // + fecha FIJA): la doctrina GC-03 se conserva —
    // la fecha se lee entera, como segmento fijo que
    // jamás se recorta — y el badge no desborda.
    expect(tester.getSize(badge79).width, lessThan(100),
        reason: 'con la fuente real el badge de la fila '
            'estrecha queda en su segundo escalón, sin '
            'desbordar la fila de 328 dp');
    final textos79 =
        find.descendant(of: badge79, matching: find.byType(Text));
    expect(textos79, findsOneWidget);
    expect(tester.widget<Text>(textos79).data,
        'En 4 días · vence ${_ddmm(porVencer)}');
    expect(tester.takeException(), isNull,
        reason: 'ninguna fila desborda: el badge degrada '
            'sin romper el layout');
  });

  testWidgets(
      'GC-01 · Lupa: los rótulos «RECIENTES» y «CLIENTES» '
      'nacen a 16 dp, en el eje del buscador', (tester) async {
    _vista360(tester);
    final hoy = ahoraHabana();
    await _preparar(
      tester,
      clientes: [
        _cliente(
            77, 'Lupa Probada', _iso(hoy.add(const Duration(days: 28)))),
      ],
      recientesLupa: const ['cliente:77'],
    );
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.oscuro(),
      home: const LupaUniversalScreen(),
    ));
    await tester.pumpAndSettle();

    // Sin buscar: la vista de recientes.
    final recientes = find.text('RECIENTES');
    expect(recientes, findsOneWidget);
    expect(tester.getTopLeft(recientes).dx, closeTo(AppEspacio.lg, 0.1),
        reason: 'el rótulo de recientes nacía en x=0, '
            'fuera del eje de su lista');

    // Buscando: el rótulo de resultados, contra el eje
    // del propio buscador de la pantalla.
    await tester.enterText(find.byType(TextField).first, 'Lupa');
    await tester.pumpAndSettle();
    final clientes = find.text('CLIENTES');
    expect(clientes, findsOneWidget);
    final ejeBuscador =
        tester.getTopLeft(find.byType(CampoTexto).first).dx;
    expect(ejeBuscador, closeTo(AppEspacio.lg, 0.1));
    expect(tester.getTopLeft(clientes).dx, closeTo(ejeBuscador, 0.1),
        reason: 'el rótulo de resultados nacía en x=0 '
            'mientras el buscador y las filas van a 16');
    expect(tester.takeException(), isNull);
  });
}
