/// Jornada 1.37 · Bloque A — S-06: inscripción con foto webp.
///
/// Fuente: cola-123/gestion/137_jornadas/GUIONES.md (S-06).
/// Paso 0 (citas verificadas en integra-137 @ 6ef4e19):
/// - Pantalla: InscribirScreen (lib/ui/inscribir.dart:37); el
///   selector «Comenzó el» en inscribir.dart:1765ss y la fecha
///   efectiva `_inicioIso` (hoy por defecto) viaja como
///   `fecha` del payload de la op `inscribir` (:834ss).
/// - La foto se encola con FotosColaService.encolarFoto
///   (lib/fotos_cola.dart:278) ligada al op_uuid de la
///   inscripción; SP-01 (fotos_cola.dart:205ss): sin la entidad
///   en el espejo la vinculación NO completa la foto ni encola
///   la op `foto` — la fila espera en 'pendiente'.
///
/// Tres guiones de día real sobre la pantalla ENSAMBLADA:
/// 1. Galería devuelve un .webp REAL: el editor lo abre, la
///    inscripción nace (op en cola), el pago se asienta HOY
///    por defecto y la foto queda pendiente en la cola, sin
///    op `foto` (no sale sin confirmación del servidor).
/// 2. Foto webp rehidratada (fotoInicial, la vía de
///    recuperación de la pantalla): el original .webp entra
///    tal cual a la cola de fotos, pendiente.
/// 3. Excepción «Comenzó el»: elegir otra fecha asienta el
///    pago en ESA fecha (payload `fecha`), no en hoy.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/inscribir.dart';
import 'package:path/path.dart' as p;

import 'jornada_ayudas.dart';

/// Espera en TIEMPO REAL (pauta de jornada1_inscripciones): el
/// editor prepara la foto en un isolate y eso no avanza con
/// los frames falsos de pump.
Future<void> _esperaReal(WidgetTester tester, bool Function() cond) async {
  for (var i = 0; i < 240; i++) {
    if (cond()) return;
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(cond(), isTrue, reason: 'la condición no se cumplió en tiempo real');
}

Widget _hostInscribir({File? fotoInicial}) {
  return MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                    builder: (_) =>
                        InscribirScreen(fotoInicial: fotoInicial))),
            child: const Text('abrir'),
          ),
        ),
      ),
    ),
  );
}

Future<List<Map<String, dynamic>>> _fotosDe(String opUuid) async {
  final db = await LocalDb.instance.db;
  return db.query('fotos_cola', where: 'op_uuid = ?', whereArgs: [opUuid]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory docs;
  late File fotoWebp;

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
    docs = await Directory(p.join(Directory.systemTemp.path, 'jornada137_docs'))
        .create(recursive: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => docs.path);
    // Foto .webp REAL: un asset webp del propio repo (RIFF
    // WebP válido), copiado como si viniera de la galería.
    fotoWebp = File(p.join(docs.path, 'foto_galeria.webp'));
    await File('assets/vacio_lupa.webp').copy(fotoWebp.path);
    final cabecera = await fotoWebp.openRead(0, 12).fold<List<int>>(
        <int>[], (a, b) => [...a, ...b]);
    expect(String.fromCharCodes(cabecera.sublist(0, 4)), 'RIFF');
    expect(String.fromCharCodes(cabecera.sublist(8, 12)), 'WEBP');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/image_picker'),
            (call) async {
      if (call.method == 'pickImage') return fotoWebp.path;
      return null;
    });
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'), null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/image_picker'), null);
  });

  group('S-06 · inscripción con foto webp', () {
    testWidgets(
        'galería webp → editor → inscripción: op inscribir en '
        'efectivo con fecha de HOY, foto en cola pendiente y '
        'ninguna op foto (SP-01)', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionEntrenador(tester);
      // Superficie del editor de fotos (pauta de
      // jornada1_inscripciones S2): 1080×2340 @3.
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      final toques = ContadorToques();

      await tester.pumpWidget(_hostInscribir());
      await toques.tap(tester, find.text('abrir'));
      await jornadaDrenar(tester);
      await jornadaEsperar(tester, find.text('Guardar inscripción'));

      await toques.campo(
          tester, find.byType(TextField).at(0), 'Nueva Webp Seis');
      await toques.campo(tester, find.byType(TextField).at(2), '950310');
      await tester.pumpAndSettle();

      await toques.scrollHasta(tester, find.text('Galería'));
      await tester.drag(
          find.byType(Scrollable).first, const Offset(0, -200));
      await tester.pumpAndSettle();
      toques.n++; // arrastre extra (gesto del usuario)
      await toques.tap(tester, find.text('Galería'));
      await _esperaReal(
          tester,
          () =>
              find.text('Ajusta la foto').evaluate().isNotEmpty &&
              tester
                      .widget<ElevatedButton>(
                          find.widgetWithText(ElevatedButton, 'Usar foto'))
                      .onPressed !=
                  null);
      await toques.tap(tester, find.text('Usar foto'));
      await _esperaReal(
          tester, () => find.text('Quitar foto').evaluate().isNotEmpty);
      expect(find.text('Quitar foto'), findsOneWidget,
          reason: 'la foto .webp elegida quedó puesta en el '
              'formulario (el editor la decodificó sin romper)');

      await toques.scrollHasta(tester, find.text('Guardar inscripción'));
      await toques.tap(tester, find.text('Guardar inscripción'));
      await jornadaEsperar(tester, find.text('Confirmar'));
      await toques.tap(tester, find.text('Confirmar'));
      await jornadaDrenar(tester, vueltas: 8);
      await tester.pumpAndSettle();
      expect(find.byType(InscribirScreen), findsNothing,
          reason: 'al confirmar, la pantalla se cierra');

      // El cliente nace como op encolada (el espejo lo trae el
      // servidor al aplicarla: diseño K5-7, como en la
      // Jornada 1.34 S2/S3).
      final ops = await jornadaOpsTodas('inscribir');
      expect(ops, hasLength(1));
      final payload = jornadaPayloadDe(ops.single);
      expect(payload['nombre'], 'Nueva Webp Seis');
      expect(payload['metodo_pago'], 'efectivo');
      expect((payload['precio_aplicado'] as num).toInt(), 2000);
      expect('${payload['fecha']}', hoyHabanaIso(),
          reason: 'por defecto el pago se asienta el día de la '
              'inscripción (hoy), sin tocar «Comenzó el»');

      // SP-01: la foto queda en la cola, pendiente, ligada a
      // la op; NO hay op `foto` encolada ni fila completada:
      // no sale sin la confirmación del servidor.
      final fotos = await _fotosDe('${ops.single['op_uuid']}');
      expect(fotos, isNotEmpty,
          reason: 'la foto de la inscripción quedó encolada');
      expect(fotos.every((f) => f['estado'] == 'pendiente'), isTrue,
          reason: 'ninguna fila de la foto se completa sin el '
              'servidor (SP-01): ${fotos.map((f) => f['estado'])}');
      expect(await jornadaOpsTodas('foto'), isEmpty,
          reason: 'la op foto NO nace hasta que el espejo trae '
              'al cliente confirmado por el servidor');

      expect(toques.n, 10,
          reason: 'entrada + nombre + carnet + scroll + '
              'arrastre + Galería + Usar foto + scroll + Guardar '
              '+ Confirmar = 10');
      await jornadaCerrarCascara(tester);
    });

    testWidgets(
        'foto webp rehidratada (fotoInicial): el original .webp '
        'entra tal cual a la cola, pendiente (SP-01)',
        (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionEntrenador(tester);
      jornadaViewport(tester);
      final toques = ContadorToques();

      await tester.pumpWidget(_hostInscribir(fotoInicial: fotoWebp));
      await toques.tap(tester, find.text('abrir'));
      await jornadaDrenar(tester);
      await jornadaEsperar(tester, find.text('Guardar inscripción'));
      // Primero los campos de arriba: la lista es perezosa y
      // bajar a la foto desmonta los TextField superiores.
      await toques.campo(
          tester, find.byType(TextField).at(0), 'Nueva Webp Directa');
      await toques.campo(tester, find.byType(TextField).at(2), '010525');
      await tester.pumpAndSettle();
      // El bloque de foto vive abajo: se trae a la vista para
      // verificar que la foto rehidratada quedó puesta.
      await toques.scrollHasta(tester, find.text('Quitar foto'));
      expect(find.text('Quitar foto'), findsOneWidget,
          reason: 'la foto webp rehidratada quedó puesta en el '
              'formulario');

      await toques.scrollHasta(tester, find.text('Guardar inscripción'));
      await toques.tap(tester, find.text('Guardar inscripción'));
      await jornadaEsperar(tester, find.text('Confirmar'));
      await toques.tap(tester, find.text('Confirmar'));
      await jornadaDrenar(tester, vueltas: 8);
      await tester.pumpAndSettle();
      expect(find.byType(InscribirScreen), findsNothing);

      final ops = await jornadaOpsTodas('inscribir');
      expect(ops, hasLength(1));
      final fotos = await _fotosDe('${ops.single['op_uuid']}');
      expect(fotos, isNotEmpty);
      expect(fotos.every((f) => f['estado'] == 'pendiente'), isTrue,
          reason: 'SP-01: pendiente hasta la confirmación del '
              'servidor, nunca completada en local');
      expect(await jornadaOpsTodas('foto'), isEmpty);
      expect(toques.n, 7,
          reason: 'entrada + nombre + carnet + scroll a la foto '
              '+ scroll + Guardar + Confirmar = 7 (la foto ya '
              'venía puesta)');
      await jornadaCerrarCascara(tester);
    });

    testWidgets(
        'excepción «Comenzó el»: elegir el día 15 asienta el '
        'pago en esa fecha (payload fecha), no en hoy',
        (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionEntrenador(tester);
      jornadaViewport(tester);
      final toques = ContadorToques();
      final hoy = hoyHabanaIso();
      final dia15 = '${hoy.substring(0, 8)}15';
      expect(dia15, isNot(hoy),
          reason: 'el guion exige un hoy distinto del 15 '
              '(hoy=$hoy); si corre un día 15, la excepción no '
              'se distingue del defecto');

      await tester.pumpWidget(_hostInscribir());
      await toques.tap(tester, find.text('abrir'));
      await jornadaDrenar(tester);
      await jornadaEsperar(tester, find.text('Guardar inscripción'));

      await toques.campo(
          tester, find.byType(TextField).at(0), 'Nueva Comenzo Seis');
      await toques.campo(tester, find.byType(TextField).at(2), '880720');
      await tester.pumpAndSettle();

      // «Comenzó el» vive en el bloque de pago, abajo (pauta
      // de fase135_campo8: subida extra para que la barra
      // inferior anclada no intercepte el toque al botón).
      await toques.scrollHasta(tester, find.text('Comenzó el:'));
      await tester.drag(
          find.byType(Scrollable).first, const Offset(0, -200));
      await tester.pumpAndSettle();
      toques.n++; // arrastre extra (gesto del usuario)
      final botonFecha = find.ancestor(
          of: find.textContaining('Hoy ('),
          matching: find.byType(OutlinedButton));
      await jornadaEsperar(tester, botonFecha);
      await toques.tap(tester, botonFecha);
      await jornadaEsperar(tester, find.byType(DatePickerDialog));
      final celda15 = find.descendant(
          of: find.byType(DatePickerDialog), matching: find.text('15'));
      await toques.tap(tester, celda15);
      await tester.pumpAndSettle();
      await jornadaEsperar(tester, find.text('OK'));
      await toques.tap(tester, find.text('OK'));
      await tester.pumpAndSettle();
      await jornadaDrenar(tester);

      expect(find.textContaining('El pago se asentará el'),
          findsOneWidget,
          reason: 'la pantalla avisa que el pago se asienta en '
              'la fecha elegida y la cobertura corre desde ella');

      await toques.scrollHasta(tester, find.text('Guardar inscripción'));
      await toques.tap(tester, find.text('Guardar inscripción'));
      await jornadaEsperar(tester, find.text('Confirmar'));
      // El resumen también declara el desde elegido.
      expect(find.textContaining('Desde el'), findsWidgets);
      await toques.tap(tester, find.text('Confirmar'));
      await jornadaDrenar(tester, vueltas: 8);
      await tester.pumpAndSettle();
      expect(find.byType(InscribirScreen), findsNothing);

      final ops = await jornadaOpsTodas('inscribir');
      expect(ops, hasLength(1));
      final payload = jornadaPayloadDe(ops.single);
      expect('${payload['fecha']}', dia15,
          reason: 'con la excepción elegida, la op asienta el '
              'pago el día de inicio, no hoy');
      expect(toques.n, 11,
          reason: 'entrada(1) + nombre(2) + carnet(3) + '
              'scroll(4) + arrastre(5) + botón fecha(6) + '
              'día 15(7) + OK(8) + scroll(9) + Guardar(10) + '
              'Confirmar(11)');
      await jornadaCerrarCascara(tester);
    });
  });
}
