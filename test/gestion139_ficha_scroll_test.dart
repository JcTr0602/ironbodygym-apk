/// 1.39 · CAMPO (hallazgo de Jc sobre la 1.38, 2026-11-22
/// 15:05): en la ficha de un cliente «no puedo hacer
/// scroll.. la pantalla siempre se estira no me deja
/// bajar». La captura: ficha de un vencido de 8 días, en
/// la pestaña «App Clientes», con la tarjeta «Acceso App»
/// visible y contenido debajo inalcanzable por gesto.
///
/// Este test monta la ficha ENSAMBLADA (cabecera + banda
/// + pestañas + barra fija) a tamaño de teléfono real
/// (360×800) con un cliente como el de la captura y
/// arrastra de verdad sobre cada pestaña: la lista de la
/// pestaña tiene que desplazarse y su último bloque tiene
/// que poder alcanzarse.
///
/// Segunda pieza del mismo carril (hallazgo de Jc de las
/// 15:07): la pestaña «Pagos y Notas» abría con la tarjeta
/// Membresía — datos que la cabecera ya dice — y la
/// información principal (pagos y notas) quedaba debajo.
/// La pestaña abre ahora con el Historial; la Membresía
/// baja tras las notas y ya no repite la línea de período
/// que la cabecera afirma («Vencido hace N días» /
/// «Pagado hasta»); «Avisar por WhatsApp» y «Renovación
/// rápida» quedan como fila de acciones al abrir la
/// pestaña, sin bajar.
///
/// Arnés: el de argonfix_ficha (ficha real, espejo
/// sembrado, sesión falsa del dueño).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/ficha.dart';
import 'package:ironbody_gym/ui/medidas_cliente.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _jwtFalso() {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64({
    'sub': '00000000-0000-0000-0000-0000000000e6',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': 'jc@ironbody.local',
    'role': 'authenticated',
    'app_metadata': {'telegram_id': 735772141, 'provider': 'email'},
  });
  return '$header.$payload.firma';
}

Future<void> _drenar(WidgetTester tester,
    {int vueltas = 12, int ms = 100}) async {
  for (var i = 0; i < vueltas; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(Duration(milliseconds: ms));
    });
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _sembrarSesion(WidgetTester tester) async {
  final sesion = jsonEncode({
    'access_token': _jwtFalso(),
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

/// Cliente como el de la captura de Jc: vencido hace
/// 8 días, con teléfono, sin acceso a la app, con
/// historial de pagos (la pestaña 0 gana alto real).
Future<void> _sembrarClienteVencido(WidgetTester tester) async {
  final hoy = DateTime.parse(hoyHabanaIso());
  final vencioHace8 =
      hoy.subtract(const Duration(days: 8)).toIso8601String().substring(0, 10);
  await tester.runAsync(() async {
    await LocalDb.instance.upsertMirror('clientes', 501, {
      'id': 501,
      'nombre': 'Michel Lemo Montardi',
      'telefono': '54420122',
      'estado': 'activo',
      'pagado_hasta': vencioHace8,
      'fecha_inscripcion': '2025-03-14',
      'notas': 'Nota de prueba del cliente.',
    }, 11);
    for (var i = 0; i < 10; i++) {
      await LocalDb.instance.upsertMirror('pagos', 900 + i, {
        'id': 900 + i,
        'cliente_id': 501,
        'monto': 2000,
        'metodo': 'efectivo',
        'fecha': '2026-${(1 + (i % 10)).toString().padLeft(2, '0')}-15',
        'registrado_por': 735772141,
      }, 20 + i);
    }
    // 1.40 (ADJ-TIPO-01/02): la pestaña «Progreso» se
    // siembra con historial de medidas (fixture a
    // escala real): con la métrica Barlow el contenido
    // sin historial cabía entero a 800 dp y el gesto
    // no tenía nada que desplazar.
    for (var i = 0; i < 3; i++) {
      await LocalDb.instance
          .upsertMirror('cliente_mediciones', 9000 + i, {
        'id': 9000 + i,
        'cliente_id': 501,
        'fecha': '2026-${(9 + i).toString().padLeft(2, '0')}-15',
        'peso_kg': 98.0 - i * 1.5,
        'grasa_pct': 24.0 - i,
        'pecho_cm': 108 + i,
        'brazo_cm': 41 + i,
        'cintura_cm': 100 - i * 2,
        'cadera_cm': 104,
        'muslo_cm': 61 + i,
      }, 40 + i);
    }
  });
}

/// Las posiciones de scroll vivas de la ficha (una por
/// pestaña visitada), para el diagnóstico y la afirmación.
List<ScrollableState> _scrollables(WidgetTester tester) =>
    tester.stateList<ScrollableState>(find.byType(Scrollable)).toList();

String _fotoScroll(WidgetTester tester) => _scrollables(tester)
    .map((s) =>
        '[eje ${s.axisDirection} pos ${s.position.pixels.toStringAsFixed(0)}'
        '/${s.position.maxScrollExtent.toStringAsFixed(0)}]')
    .join(' ');

Future<void> _arrastrarSubir(WidgetTester tester, Finder sobre,
    {int veces = 6}) async {
  for (var i = 0; i < veces; i++) {
    await tester.drag(sobre, const Offset(0, -320));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump(const Duration(milliseconds: 60));
  }
  await _drenar(tester, vueltas: 4, ms: 50);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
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
    // 1.50 (corr-cierre): la familia viva de los estilos
    // AppTexto es Manrope desde B5a-11; sin cargarla, el
    // texto cae a la fuente de reserva del host (glifos
    // anchos) y las filas desbordan en falso — el mismo
    // arreglo que P150-C aplicó a diseno_134_capturas y
    // este cierre a lote135_sl7 (G06-8c).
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
    SharedPreferences.setMockInitialValues({});
    LocalDb.nombreArchivoDbForzado = 'test_gestion139_ficha_scroll.db';
    try {
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    } catch (_) {}
    final docs = await Directory.systemTemp.createTemp('ficha_scroll_docs');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => docs.path);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
            const EventChannel('com.llfbandit.app_links/events'),
            MockStreamHandler.inline(onListen: (_, __) {}));
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final dir = await getDatabasesPath();
    for (final suf in ['', '-wal', '-shm']) {
      try {
        await File(p.join(dir, 'test_gestion139_ficha_scroll.db$suf'))
            .delete();
      } catch (_) {}
    }
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
  });

  Future<void> montarFicha(WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await _sembrarClienteVencido(tester);
    await _sembrarSesion(tester);
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const FichaScreen(clienteId: 501),
    ));
    await _drenar(tester);
  }

  testWidgets(
      'CAMPO 15:05 · la pestaña «Pagos y Notas» se desplaza '
      'con el gesto y su último bloque se alcanza',
      (tester) async {
    await montarFicha(tester);
    debugPrint('SCROLL-INICIO t0: ${_fotoScroll(tester)}');
    final lista = find.byType(ListView);
    expect(lista, findsWidgets);
    await _arrastrarSubir(tester, lista.first);
    debugPrint('SCROLL-TRAS t0: ${_fotoScroll(tester)}');
    final posiciones =
        _scrollables(tester).map((s) => s.position.pixels).toList();
    expect(posiciones.any((p) => p > 0), isTrue,
        reason: 'ninguna lista se movió al arrastrar en la '
            'pestaña 0: ${_fotoScroll(tester)}');
  });

  testWidgets(
      'CAMPO 15:05 · la pestaña «App Clientes» (la de la '
      'captura) deja bajar: el «Panel del dueño» se alcanza '
      'y se sostiene', (tester) async {
    await montarFicha(tester);
    await tester.tap(find.text('App y gestión')); // E3-F (F-A): la pestaña 2 se llama «App y gestión»
    await _drenar(tester);
    debugPrint('SCROLL-INICIO t2: ${_fotoScroll(tester)}');
    // Cadencia de campo: deslizar, dejar asentar
    // (pliegue de la cabecera y muelle terminan) y volver
    // a deslizar. Con la cinta sin fin de la base, cada
    // asentamiento devolvía la ficha arriba del todo y
    // el panel jamás quedaba a la vista.
    for (var i = 0; i < 4; i++) {
      await tester.drag(find.byType(ListView).first, const Offset(0, -400));
      for (var b = 0; b < 30; b++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      debugPrint('SCROLL-ARRASTRE $i t2: ${_fotoScroll(tester)}');
    }
    await _drenar(tester, vueltas: 4, ms: 50);
    debugPrint('SCROLL-TRAS t2: ${_fotoScroll(tester)}');
    // El último bloque de la pestaña está alcanzado:
    // construido Y dentro de la pantalla (no basta con
    // que exista en el árbol bajo el pliegue).
    expect(find.text('Panel del dueño'), findsOneWidget,
        reason: 'el último bloque de la pestaña no se '
            'alcanzó arrastrando: ${_fotoScroll(tester)}');
    final rectPanel = tester.getRect(find.text('Panel del dueño'));
    expect(rectPanel.top, lessThan(800),
        reason: 'el «Panel del dueño» quedó fuera de la '
            'pantalla (top=${rectPanel.top})');
    expect(rectPanel.bottom, greaterThan(0),
        reason: 'el «Panel del dueño» quedó fuera de la '
            'pantalla (bottom=${rectPanel.bottom})');
    // Y SE SOSTIENE: tras diez bombas más y un drenado,
    // sigue alcanzado (la firma de la cinta era que la
    // posición volvía a ~0 con la cabecera desplegada y
    // el panel desaparecía de la vista).
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await _drenar(tester, vueltas: 4, ms: 50);
    expect(find.text('Panel del dueño'), findsOneWidget,
        reason: 'el «Panel del dueño» dejó de estar '
            'alcanzado tras soltar los arrastres');
    final rectPanel2 = tester.getRect(find.text('Panel del dueño'));
    expect(rectPanel2.top, lessThan(800),
        reason: 'el «Panel del dueño» volvió a salir de '
            'la pantalla tras soltar (top=${rectPanel2.top})');
  });

  testWidgets(
      'CAMPO 15:05 · la pestaña «Progreso y Marcas» también '
      'se desplaza con el gesto', (tester) async {
    await montarFicha(tester);
    await tester.tap(find.text('Medidas y fotos')); // 1.51 (B2a-10): la pestaña 1 se llama «Medidas y fotos»
    await _drenar(tester);
    debugPrint('SCROLL-INICIO t1: ${_fotoScroll(tester)}');
    await _arrastrarSubir(tester, find.byType(ListView).first);
    debugPrint('SCROLL-TRAS t1: ${_fotoScroll(tester)}');
    final posiciones =
        _scrollables(tester).map((s) => s.position.pixels).toList();
    expect(posiciones.any((p) => p > 0), isTrue,
        reason: 'ninguna lista se movió al arrastrar en la '
            'pestaña «Progreso y Marcas»: ${_fotoScroll(tester)}');
  });

  testWidgets(
      'CAMPO 15:05 · el diálogo «Editar cliente» se desplaza '
      'con el gesto (RESTO-B2: scroll anidado en DialogoApp)',
      (tester) async {
    // La condición de campo del defecto hermano: pantalla
    // de teléfono con el TECLADO ABIERTO (el comentario
    // H-C1 de la 1.36 lo dejó escrito: el scroll interior
    // nació «con el teclado abierto en pantalla corta»).
    // Sin teclado el formulario cabe y no hay nada que
    // desplazar; con el teclado, el diálogo desborda.
    // El teclado sube DESPUÉS de abrir el diálogo — la
    // secuencia de campo — y a 240 dp: desborda el
    // diálogo sin desbordar la ficha que queda detrás.
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await _sembrarClienteVencido(tester);
    await _sembrarSesion(tester);
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const FichaScreen(clienteId: 501),
    ));
    await _drenar(tester);
    // 1.40 (ADJ-TIPO-01/02): con la métrica Barlow el
    // formulario es más corto y recrear el desborde
    // pide un teclado mayor (400 dp); pero con la
    // cabecera de la ficha DESPLEGADA detrás, ese
    // teclado también exprime la columna de la ficha
    // hasta desbordarla. La secuencia de campo se
    // completa como la haría la mano: primero se baja
    // en la ficha (la cabecera se pliega a su barra
    // compacta) y desde ahí se edita.
    await _arrastrarSubir(tester, find.byType(ListView).first);
    await tester.tap(find.byTooltip('Editar')); // E3-F (F-A): Editar es icono del AppBar
    await _drenar(tester);
    expect(find.text('Editar cliente'), findsOneWidget);
    tester.view.viewInsets = const FakeViewPadding(bottom: 400);
    await tester.pump();
    await _drenar(tester, vueltas: 4, ms: 50);
    final dialogo = find.byType(AlertDialog);
    expect(dialogo, findsOneWidget);
    List<ScrollableState> delDialogo() => tester
        .stateList<ScrollableState>(
            find.descendant(of: dialogo, matching: find.byType(Scrollable)))
        .toList();
    debugPrint('SCROLL-DIALOGO-EDITAR inicio: '
        '${delDialogo().map((s) => '${s.position.pixels.toStringAsFixed(0)}/${s.position.maxScrollExtent.toStringAsFixed(0)}').join(' ')}');
    // El contenido es más alto que el diálogo: hay a
    // dónde bajar.
    expect(
        delDialogo().any((s) => s.position.maxScrollExtent > 0), isTrue,
        reason: 'el diálogo no desborda: el test no vale');
    // El arrastre cae sobre la superficie desplazable
    // del contenido (el centro del AlertDialog queda
    // fuera de su viewport: el diálogo ocupa toda la
    // pantalla y su centro cae sobre las acciones).
    final superficieEditar = find.descendant(
        of: dialogo, matching: find.byType(SingleChildScrollView));
    for (var i = 0; i < 6; i++) {
      await tester.drag(superficieEditar.first, const Offset(0, -300));
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump(const Duration(milliseconds: 60));
    }
    await _drenar(tester, vueltas: 4, ms: 50);
    debugPrint('SCROLL-DIALOGO-EDITAR tras: '
        '${delDialogo().map((s) => '${s.position.pixels.toStringAsFixed(0)}/${s.position.maxScrollExtent.toStringAsFixed(0)}').join(' ')}');
    expect(delDialogo().any((s) => s.position.pixels > 0), isTrue,
        reason: 'el contenido del diálogo no se movió al '
            'arrastrar sobre su superficie desplazable');
  });

  testWidgets(
      'CAMPO 15:05 · el diálogo «Registrar medida» se '
      'desplaza con el gesto (RESTO-B2 en medidas)',
      (tester) async {
    // La tarjeta de medidas montada sola (la vía
    // ensamblada de la ficha la cubre el test de
    // «Editar cliente»): se abre el diálogo y DESPUÉS
    // sube el teclado — la secuencia de campo, y la
    // condición que el comentario H-B2 de la 1.36 dejó
    // escrita («con el teclado abierto las 7 métricas
    // no caben»). Sin teclado el contenido cabe y no
    // hay nada que desplazar.
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await _sembrarClienteVencido(tester);
    await _sembrarSesion(tester);
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        body: SingleChildScrollView(
          child: TarjetaMedidas(
            clienteId: 501,
            medidasIniciales: <Map<String, dynamic>>[],
          ),
        ),
      ),
    ));
    await _drenar(tester);
    // 1.50 (B2b-10): hay DOS «Registrar medida» a la vista
    // (el botón permanente y la acción del estado vacío):
    // se toca el primero.
    await tester.tap(find.text('Registrar medida').first);
    await _drenar(tester);
    final dialogo = find.byType(AlertDialog);
    expect(dialogo, findsOneWidget);
    // Sube el teclado: el diálogo se encoge y su
    // contenido desborda.
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();
    await _drenar(tester, vueltas: 4, ms: 50);
    List<ScrollableState> delDialogo() => tester
        .stateList<ScrollableState>(
            find.descendant(of: dialogo, matching: find.byType(Scrollable)))
        .toList();
    debugPrint('SCROLL-DIALOGO-MEDIDA inicio: '
        '${delDialogo().map((s) => '${s.position.pixels.toStringAsFixed(0)}/${s.position.maxScrollExtent.toStringAsFixed(0)}').join(' ')}');
    expect(
        delDialogo().any((s) => s.position.maxScrollExtent > 0), isTrue,
        reason: 'el diálogo no desborda: el test no vale');
    // Como en «Editar cliente»: el arrastre cae sobre
    // la superficie desplazable del contenido.
    final superficieMedida = find.descendant(
        of: dialogo, matching: find.byType(SingleChildScrollView));
    for (var i = 0; i < 6; i++) {
      await tester.drag(superficieMedida.first, const Offset(0, -300));
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump(const Duration(milliseconds: 60));
    }
    await _drenar(tester, vueltas: 4, ms: 50);
    debugPrint('SCROLL-DIALOGO-MEDIDA tras: '
        '${delDialogo().map((s) => '${s.position.pixels.toStringAsFixed(0)}/${s.position.maxScrollExtent.toStringAsFixed(0)}').join(' ')}');
    expect(delDialogo().any((s) => s.position.pixels > 0), isTrue,
        reason: 'el contenido del diálogo no se movió al '
            'arrastrar sobre su superficie desplazable');
  });

  // 1.39 (Argón M2-16a): el rótulo buscado es
  // «Mensualidad» — la tarjeta pinta esa palabra (Decisión
  // de vocabulario de la casa); el test buscaba
  // «Membresía» y fallaba contra código correcto. Era un
  // fallo del TEST, no de la UI.
  testWidgets(
      'E3-F · «El cliente» abre con el bloque de '
      'información: la información primero y el Historial '
      'después; sin tarjetas «Mensualidad» ni «Información '
      'personal»', (tester) async {
    await montarFicha(tester);
    // Al abrir, el bloque de información YA está: es la
    // apertura de la pestaña (F-A §1.4). Las tarjetas que
    // funde no existen como títulos.
    expect(find.text('Información del cliente'), findsOneWidget,
        reason: 'el bloque de información abre la pestaña');
    // La tarjeta «Mensualidad» se fundió en el bloque:
    // ningún TÍTULO dice «Mensualidad» (la palabra sí
    // vive como VALOR de la fila «Tipo»: es la etiqueta
    // del período del último pago).
    final titulosMensualidad = tester
        .widgetList<Text>(find.text('Mensualidad'))
        .where((t) => t.style == AppTexto.titulo)
        .length;
    expect(titulosMensualidad, 0,
        reason: 'la Mensualidad-tarjeta se fundió en el '
            'bloque; queda solo como valor de «Tipo»');
    expect(find.text('Información personal'), findsNothing,
        reason: 'la Información personal se fundió en el bloque');
    // El orden se recorre con saltos de 100 dp (la lista
    // es perezosa): primer salto en que aparece cada
    // bloque. F-A: información (0) → acción del momento →
    // Historial.
    final pos = tester
        .state<ScrollableState>(find.byType(Scrollable))
        .position;
    var saltoHistorial = -1;
    var saltoAvisar = -1;
    var aparecioRenovacionRapida = false;
    for (var s = 0; s <= 30; s++) {
      pos.jumpTo(s * 100.0);
      await tester.pump();
      await _drenar(tester, vueltas: 2, ms: 30);
      if (find.text('Renovación rápida (1 mes)')
          .evaluate()
          .isNotEmpty) {
        aparecioRenovacionRapida = true;
      }
      if (saltoAvisar < 0 &&
          find.text('Avisar por WhatsApp').evaluate().isNotEmpty) {
        saltoAvisar = s;
      }
      if (saltoHistorial < 0 &&
          find.text('Historial').evaluate().isNotEmpty) {
        saltoHistorial = s;
        break;
      }
    }
    debugPrint('ORDEN E3-F saltos: avisar=$saltoAvisar '
        'historial=$saltoHistorial');
    expect(aparecioRenovacionRapida, isFalse,
        reason: 'un solo Renovar por pantalla (F-A): la '
            '«Renovación rápida» no existe en la pestaña');
    expect(saltoAvisar, greaterThanOrEqualTo(0),
        reason: 'la acción del momento no apareció al bajar');
    expect(saltoHistorial, greaterThanOrEqualTo(0),
        reason: 'el Historial no apareció al bajar');
    // 1.41 (G41-FICHA): el bloque de información es más
    // corto (fuera las filas que duplicaban la cabecera
    // y la barra del período) y la acción y el Historial
    // pueden NACER en el mismo salto de 100 dp — el
    // conteo de saltos ya no discrimina el orden. El
    // orden se fija por posición real en el mismo
    // encuadre: la acción queda por encima del Historial.
    expect(saltoAvisar, lessThanOrEqualTo(saltoHistorial),
        reason: 'la acción del momento no aparece DESPUÉS '
            'que el Historial');
    // 1.50 (B2a-04): «Avisar por WhatsApp» vive ahora en
    // la fila de acciones diarias TRAS la cabecera (zona
    // de cabecera, no en la lista de la pestaña): al bajar,
    // la cabecera sale del árbol y la comparación por
    // posición en el mismo encuadre ya no aplica — el
    // orden lo fijan los saltos (avisar nace en el salto 0,
    // antes que el Historial).
    // Nota de reconciliación (1.41): el «Vencido hace 8
    // días» ya no se pinta en la pestaña — el estado vive
    // una sola vez, en el sello de la cabecera con los
    // días dentro (adjudicación de la cabecera); la
    // repetición cabecera/bloque que F-A aprobó sale.
  });
}
