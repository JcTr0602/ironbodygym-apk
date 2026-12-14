/// 1.41 · G41-RECOGIDA-DOCK (campo de Jc, 2026-12-01):
/// «Registrar recogida» SIEMPRE visible en la principal.
///
/// Defecto: la puerta vivía DENTRO de la banda EL DINERO
/// (_zonaRecogidas, llave 'hoy-registrar-recogida') y la
/// banda no se monta cuando todo está en cero
/// (`dinero: _bandaDineroVacia ? null : _bandaDinero()`).
/// En el teléfono de Jc la banda no aparecía y no había
/// forma de registrar una recogida adelantada desde la
/// principal — justo el caso que la pieza 7 quería cubrir.
///
/// Corrección: la puerta sale de la banda y vive en el
/// Dock del dueño, junto a Cobrar (llave 'dock-recogida',
/// icono + etiqueta corta «Recogida», MISMO flujo
/// compartido de Caja: registrarRecogidaDesdeRoster).
/// La zona de recogidas DENTRO de la banda se queda como
/// está cuando la banda se muestra; la regla de la casa
/// (filas en cero no aparecen) no se toca — lo que se
/// mueve es la puerta, que es una acción, no una cifra.
///
/// 1.43 (campo de Jc, 2026-12-03): la banda además PIERDE
/// su botón «Registrar recogida» — con la baldosa del
/// Dock ya permanente, en la misma pantalla se veían dos
/// botones idénticos para el mismo flujo. La zona
/// conserva título, posición por entrenador y total; la
/// puerta única de la principal es la del Dock.
///
/// Coste medido del 7º botón (Barlow 12/w700, real):
/// a 360 dp las 7 etiquetas no caben a escala 1 (310,7 dp
/// de texto contra 264 dp de presupuesto) y la red
/// FittedBox encoge — la peor queda a ≈0,81. A 390 dp
/// ≈0,90 y a 412 dp (el teléfono de Jc) ≈0,96. Los
/// cazadores de abajo fijan esos suelos: si un cambio
/// futuro los rompe, el test lo dice con la cifra.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart' show pendienteEntregaUsd;
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/home.dart';
import 'package:ironbody_gym/ui/marco.dart';
import 'package:ironbody_gym/ui/recogida.dart'
    show cargarOpcionesRecogida, recogidoSinAplicarPorEntrenador;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _jwtDeMentira(String email, int telegramId) {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64({
    'sub': '00000000-0000-0000-0000-0000000000aa',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
  });
  return '$header.$payload.firma-de-mentira';
}

Future<void> _fijarSesionDueno() async {
  final sesion = jsonEncode({
    'access_token': _jwtDeMentira('jctr0602@ironbody.gym', 735772141),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000aa',
      'aud': 'authenticated',
      'email': 'jctr0602@ironbody.gym',
      'app_metadata': {'telegram_id': 735772141, 'provider': 'email'},
      'user_metadata': {'nombre': 'Jc', 'telegram_id': 735772141},
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await Supabase.instance.client.auth.setInitialSession(sesion);
}

String _fuente(String ruta) => File(ruta).readAsStringSync();

/// Panel Neon 1.42 (P3-H2): la carpeta material_fonts del
/// SDK se resuelve DINÁMICAMENTE — la ruta absoluta de una
/// máquina concreta (/home/hatch/…) mataba este archivo en
/// cualquier otra estación (el banco de InstaBox, otro
/// equipo). Candidatos, en orden: $FLUTTER_ROOT, la ruta
/// del ejecutable de Dart del propio SDK (bin/cache/
/// dart-sdk/bin/dart → bin/cache/artifacts) y, como último
/// recurso controlado, la ruta histórica de esta máquina.
/// Si ninguno existe, el error dice qué se buscó.
String _dirMaterialFonts() {
  final candidatos = <String>[];
  final raiz = Platform.environment['FLUTTER_ROOT'];
  if (raiz != null && raiz.isNotEmpty) {
    candidatos.add(p.join(raiz, 'bin', 'cache', 'artifacts',
        'material_fonts'));
  }
  // resolvedExecutable = <sdk>/bin/cache/dart-sdk/bin/dart
  final cache = p.dirname(
      p.dirname(p.dirname(Platform.resolvedExecutable)));
  candidatos.add(p.join(cache, 'artifacts', 'material_fonts'));
  candidatos.add(
      '/home/hatch/flutter-sdk/flutter/bin/cache/artifacts/material_fonts');
  for (final c in candidatos) {
    if (File(p.join(c, 'Roboto-Regular.ttf')).existsSync()) {
      return c;
    }
  }
  throw StateError('material_fonts no encontrado; buscado '
      'en: ${candidatos.join(' · ')}');
}

/// Escala real a la que se pinta una etiqueta del Dock:
/// ancho disponible en su FittedBox / ancho natural con
/// la Barlow real. 1.0 = entera a escala 1.
double _escalaEtiqueta(WidgetTester t, String etiqueta) {
  final tp = TextPainter(
    text: TextSpan(
        text: etiqueta,
        style: AppTexto.etiqueta
            .copyWith(fontWeight: FontWeight.w700)),
    textDirection: TextDirection.ltr,
  )..layout();
  final disponible = t
      .getSize(find.ancestor(
          of: find.text(etiqueta), matching: find.byType(FittedBox)))
      .width;
  final escala = disponible / tp.width;
  return escala > 1.0 ? 1.0 : escala;
}

Future<void> _bombearDock(
  WidgetTester t, {
  required double ancho,
  required bool esDueno,
  VoidCallback? onRecogida,
}) async {
  t.view.physicalSize = Size(ancho, 800);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: AppTema.tacticoOscuro(),
    home: Scaffold(
      body: Column(children: [
        DockMostrador(
          esDueno: esDueno,
          onCobrar: () {},
          onServicio: () {},
          onPase: () {},
          onInscribir: () {},
          onSuplemento: () {},
          onGasto: () {},
          onRecogida: onRecogida,
        ),
      ]),
    ),
  ));
  await t.pump();
}

const _etiquetasDueno = [
  'Cobrar',
  'Recogida',
  'Servicio',
  'Pase',
  'Inscribir',
  'Suplemento',
  'Gasto',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
    // La fuente REAL de la casa (y su fallback Roboto):
    // medir con el glifo de reserva fabrica desbordes
    // fantasma. La familia de cuerpo/display es hoy
    // Manrope (diseno.dart): el arnés cargaba Barlow, la
    // familia antigua, y las etiquetas caían a Roboto —
    // «Suplemento» medía 122 dp de natural en vez de
    // sus ~67 reales y la escala salía hundida a 0,41.
    final loaderManrope = FontLoader('Manrope');
    for (final f in [
      'Manrope-Regular.ttf',
      'Manrope-Medium.ttf',
      'Manrope-SemiBold.ttf',
      'Manrope-Bold.ttf',
      'Manrope-ExtraBold.ttf',
    ]) {
      final bytes = await File('assets/fonts/$f').readAsBytes();
      loaderManrope.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await loaderManrope.load();
    final loaderRoboto = FontLoader('Roboto');
    final dirFuentes = _dirMaterialFonts();
    for (final f in [
      'Roboto-Regular.ttf',
      'Roboto-Medium.ttf',
      'Roboto-Bold.ttf',
    ]) {
      final bytes =
          await File(p.join(dirFuentes, f)).readAsBytes();
      loaderRoboto.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await loaderRoboto.load();
  });

  setUp(() async {
    final dir = await getDatabasesPath();
    final dbPath = p.join(dir, 'ironbody.db');
    try {
      await File(dbPath).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
  });

  group('contrato de fuente: la puerta vive en el Dock', () {
    test('marco.dart: el Dock tiene la acción Recogida '
        'solo del dueño, con su llave y su icono', () {
      final marco = _fuente('lib/ui/marco.dart');
      expect(marco, contains('onRecogida'));
      expect(marco, contains("'dock-recogida'"),
          reason: 'la llave de la acción (el ValueKey se '
              'arma desde la clave)');
      expect(marco, contains('Icons.handshake_rounded'));
      expect(marco, contains("'Recogida'"));
      expect(marco, contains('esDueno && onRecogida != null'),
          reason: 'solo del dueño, como Suplemento y Gasto');
    });

    test('home.dart: la Home cablea el Dock al MISMO '
        'flujo compartido de Caja', () {
      final home = _fuente('lib/ui/home.dart');
      // Panel Neon 1.42 (P3-H12): la aserción ancla la
      // ASIGNACIÓN, no tres cadenas sueltas — con los
      // contains() independientes, un `onRecogida: () {}`
      // pasaba mientras el resto siguiera existiendo.
      final plano = home.replaceAll(RegExp(r'\s+'), ' ');
      expect(
          plano,
          contains('onRecogida: esDueno '
              '? () => _registrarRecogidaPanel() : null'),
          reason: 'la puerta del Dock ES el flujo del '
              'panel, y solo para el dueño');
      // Y el cuerpo de ese método llama al flujo
      // compartido de Caja (no a una copia).
      final inicio = home.indexOf('Future<void> _registrarRecogidaPanel()');
      expect(inicio, greaterThanOrEqualTo(0));
      final cuerpo = home.substring(inicio, home.indexOf('\n  }', inicio));
      expect(cuerpo, contains('registrarRecogidaDesdeRoster(context)'),
          reason: 'el MISMO flujo de Caja, sin duplicar');
    });

    test('la banda sigue escondiéndose en cero y ya '
        'NO trae botón: la única puerta es el Dock', () {
      final home = _fuente('lib/ui/home.dart');
      // INTEGRACIÓN 1.48 R2 (contrato actualizado a lo
      // adjudicado en F3H-03, E-PRINCIPAL): el slot
      // «dinero» ya no recibe la banda pelada — recibe
      // _dineroConRecogidas(), que devuelve null si ni la
      // banda ni la franja de recogidas existen, y solo
      // pinta _bandaDinero() cuando hay banda (no vacía o
      // fallo de carga). La regla de la casa se conserva:
      // la banda en cero total sigue sin montarse; el pin
      // se actualiza a la nueva forma.
      expect(home, contains('dinero: _dineroConRecogidas(),'),
          reason: 'el slot del dinero es el compuesto de '
              'F3H-03 (banda + franja), null en cero total');
      expect(home, contains('if (hayBanda) _bandaDinero(),'),
          reason: 'la banda solo se pinta cuando hay banda: '
              'en cero total no se monta');
      // 1.43 (campo de Jc, 2026-12-03): el botón de la
      // banda se retiró — en la misma pantalla convivía
      // con la baldosa del Dock y eran dos botones
      // idénticos para el mismo flujo.
      expect(home, isNot(contains("ValueKey('hoy-registrar-recogida')")),
          reason: 'la banda ya no trae su propio botón de '
              'recogida: la puerta única es la del Dock');
      expect(home, contains('_franjaRecogidas()'),
          reason: 'la zona de recogidas se conserva como '
              'franja de F3H-03: título, posición por '
              'entrenador y total');
    });
  });

  group('Dock del dueño: 7 acciones', () {
    testWidgets('a 360 dp: las 7 etiquetas están, el '
        'toque abre el flujo y la peor no baja de 0,78',
        (t) async {
      var toques = 0;
      await _bombearDock(t,
          ancho: 360, esDueno: true, onRecogida: () => toques++);
      for (final e in _etiquetasDueno) {
        expect(find.text(e), findsOneWidget,
            reason: 'etiqueta completa: $e');
      }
      await t.tap(find.byKey(const ValueKey('dock-recogida')));
      await t.pump();
      expect(toques, 1,
          reason: 'el toque en el Dock dispara la puerta');
      var peor = 1.0;
      var peorEtiqueta = '';
      for (final e in _etiquetasDueno) {
        final escala = _escalaEtiqueta(t, e);
        if (escala < peor) {
          peor = escala;
          peorEtiqueta = e;
        }
      }
      expect(peor, greaterThanOrEqualTo(0.78),
          reason: 'la peor etiqueta a 360 dp es $peorEtiqueta '
              'a ${peor.toStringAsFixed(2)}; si baja de 0,78 '
              'el Dock ya no se lee');
      expect(t.takeException(), isNull,
          reason: 'el Dock no desborda a 360 dp');
    });

    testWidgets('a 412 dp (el teléfono de Jc): la peor '
        'etiqueta no baja de 0,93', (t) async {
      await _bombearDock(t, ancho: 412, esDueno: true,
          onRecogida: () {});
      for (final e in _etiquetasDueno) {
        expect(find.text(e), findsOneWidget,
            reason: 'etiqueta completa: $e');
      }
      var peor = 1.0;
      var peorEtiqueta = '';
      for (final e in _etiquetasDueno) {
        final escala = _escalaEtiqueta(t, e);
        if (escala < peor) {
          peor = escala;
          peorEtiqueta = e;
        }
      }
      expect(peor, greaterThanOrEqualTo(0.93),
          reason: 'la peor etiqueta a 412 dp es $peorEtiqueta '
              'a ${peor.toStringAsFixed(2)}');
      expect(t.takeException(), isNull,
          reason: 'el Dock no desborda a 412 dp');
    });

    testWidgets('entrenador: sin Recogida en el Dock',
        (t) async {
      await _bombearDock(t,
          ancho: 360, esDueno: false, onRecogida: () {});
      expect(find.byKey(const ValueKey('dock-recogida')),
          findsNothing,
          reason: 'la recogida es puerta del dueño');
      for (final e in ['Cobrar', 'Servicio', 'Pase', 'Inscribir']) {
        expect(find.text(e), findsOneWidget);
      }
      expect(t.takeException(), isNull);
    });
  });

  group('cazador del defecto: todo en cero, banda '
      'ausente, puerta presente', () {
    testWidgets('dueño · 390×800 · sin cifras: la banda '
        'EL DINERO no se monta pero «Recogida» está en '
        'el Dock', (tester) async {
      await tester.runAsync(() async {
        await _fijarSesionDueno();
        // Roster mínimo: un entrenador, sin pagos ni
        // recogidas — el estado todo-en-cero del defecto.
        await LocalDb.instance.setMeta(
            'usuarios_apk',
            jsonEncode([
              {
                'telegram_id': 969869611,
                'nombre': 'Duany',
                'rol': 'entrenador',
              }
            ]));
      });
      tester.view.physicalSize = const Size(1170, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(seconds: 2));
      });
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }

      // El defecto, reproducido: con todo en cero la
      // banda no existe en el árbol…
      expect(find.byKey(const ValueKey('hoy-banda-dinero')),
          findsNothing,
          reason: 'en cero total la banda no se monta');
      // …pero la puerta SÍ está, en el Dock.
      expect(find.byKey(const ValueKey('dock-recogida')),
          findsOneWidget,
          reason: 'la recogida adelantada tiene puerta '
              'aunque la banda no exista');
      expect(find.text('Recogida'), findsOneWidget);
      expect(tester.takeException(), isNull,
          reason: 'la principal no desborda a 390×800 '
              'con el Dock de 7');
      // Drenaje como en el arnés e3: la Home deja un
      // Timer pendiente y el binding lo cobra al
      // desmontar si no se drena.
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(seconds: 1));
      });
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 11));
      }
    });

    // El toque del Dock dispara la puerta (grupo de
    // arriba, «toques == 1») y la Home la cablea al
    // flujo compartido (contrato de fuente). Lo que
    // falta para «abre el flujo» es la puerta de
    // datos del propio flujo — y esa SÍ se puede
    // probar fuera del arnés de widgets: en testWidgets
    // la cadena de lecturas ffi tras el toque no avanza
    // en tiempo falso (bisección: usuariosApk retorna,
    // pendienteDeltaC1 no; en test plano todo retorna
    // al instante; correr el flujo entero en runAsync
    // se bloquea en showDialog, que espera un pump).
    // La apertura del diálogo queda para la captura
    // de banco (paso pendiente del informe).
    test('el flujo compartido llega a su selector en '
        'el estado todo-en-cero', () async {
      await _fijarSesionDueno();
      await LocalDb.instance.setMeta(
          'usuarios_apk',
          jsonEncode([
            {
              'telegram_id': 969869611,
              'nombre': 'Duany',
              'rol': 'entrenador',
            }
          ]));
      final opciones = await cargarOpcionesRecogida();
      expect(opciones.length, 1,
          reason: 'el roster llega al selector aunque '
              'no deba nada');
      expect(opciones.single.nombre, 'Duany');
      expect(opciones.single.pendiente, 0,
          reason: 'recogida adelantada: pendiente 0');
      expect(await recogidoSinAplicarPorEntrenador(), isEmpty);
      expect(
          await recogidoSinAplicarPorEntrenador(moneda: 'USD'),
          isEmpty);
      expect(await pendienteEntregaUsd(969869611), 0);
    });
  });
}
