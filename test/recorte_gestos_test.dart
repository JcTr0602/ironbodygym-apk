// Recorte de foto · gestos del editor (campo de Jc, 2026-11-23):
// «la herramienta de recortar, el estirar para acercar
// exactamente no funciona bien».
//
// Costura sobre el EditorFotoDialog REAL en viewport de
// teléfono (360x800 dp), con imágenes generadas de tamaño y
// contenido conocidos. Los gestos se simulan con dos punteros
// como los hace una mano de verdad:
//
//   1 · pinza realista: el primer dedo se mueve ANTES de que
//       caiga el segundo (así empieza casi toda pinza real);
//   2 · pinza limpia: los dos dedos caen a la vez;
//   3 · arrastre horizontal a escala 1 hasta el borde de la
//       foto (la foto ancha desborda el marco por los lados);
//   4 · arrastre vertical a escala 1 con foto alta;
//   5 · alejar se detiene en el encuadre cover (el modelo
//       del visor no admite bandas fuera de la foto);
//   6 · correspondencia: encuadre fijado a la esquina
//       superior izquierda -> el archivo guardado ES esa
//       región de la fuente (tamaño y píxeles);
//   7 · Restablecer devuelve el encuadre inicial.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:ironbody_gym/foto_recorte.dart';
import 'package:ironbody_gym/ui/editor_foto.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late File fotoAncha; // 800x450: desborda el marco por los lados
  late File fotoAlta; // 600x900: desborda por arriba/abajo
  late File fotoZonas; // 800x600 con bandas y cuadrantes conocidos

  File generar(String nombre, img.Image im) {
    final f = File('${tmp.path}/$nombre');
    f.writeAsBytesSync(img.encodeJpg(im, quality: 95));
    return f;
  }

  setUpAll(() async {
    tmp = await Directory.systemTemp.createTemp('recorte_gestos_');
    final ancha = img.Image(width: 800, height: 450);
    img.fill(ancha, color: img.ColorRgb8(230, 120, 40));
    fotoAncha = generar('ancha.jpg', ancha);

    final alta = img.Image(width: 600, height: 900);
    img.fill(alta, color: img.ColorRgb8(40, 160, 160));
    fotoAlta = generar('alta.jpg', alta);

    final z = img.Image(width: 800, height: 600);
    img.fill(z, color: img.ColorRgb8(220, 30, 30)); // TL rojo
    img.fillRect(z,
        x1: 400, y1: 0, x2: 800, y2: 300,
        color: img.ColorRgb8(30, 200, 30)); // TR verde
    img.fillRect(z,
        x1: 0, y1: 300, x2: 400, y2: 600,
        color: img.ColorRgb8(30, 30, 220)); // BL azul
    img.fillRect(z,
        x1: 400, y1: 300, x2: 800, y2: 600,
        color: img.ColorRgb8(230, 220, 30)); // BR amarillo
    // Banda blanca a la izquierda (x<120) y banda cian arriba
    // (y<60, x>=120): discriminan si el encuadre llegó de
    // verdad a la esquina o se quedó a mitad de camino.
    img.fillRect(z,
        x1: 0, y1: 0, x2: 120, y2: 600,
        color: img.ColorRgb8(245, 245, 245));
    img.fillRect(z,
        x1: 120, y1: 0, x2: 800, y2: 60,
        color: img.ColorRgb8(30, 220, 230));
    fotoZonas = generar('zonas.jpg', z);
  });

  tearDownAll(() async {
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  void superficieTelefono(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  Future<void> esperaCond(WidgetTester tester, bool Function() cond) async {
    for (var i = 0; i < 160; i++) {
      if (cond()) return;
      await tester
          .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    fail('la condición no se cumplió a tiempo');
  }

  File? devuelta;

  Future<void> abrirEditor(WidgetTester tester, File foto) async {
    devuelta = null;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => Center(
            child: ElevatedButton(
              onPressed: () async {
                devuelta = await mostrarEditorFoto(ctx, foto);
              },
              child: const Text('Abrir editor'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Abrir editor'));
    // La preparación corre en un isolate (compute): se espera
    // a que el visor exista y «Usar foto» se habilite.
    await esperaCond(
        tester,
        () =>
            find.byType(InteractiveViewer).evaluate().isNotEmpty &&
            tester
                    .widget<ElevatedButton>(
                        find.widgetWithText(ElevatedButton, 'Usar foto'))
                    .onPressed !=
                null);
  }

  TransformationController controlador(WidgetTester tester) => tester
      .widget<InteractiveViewer>(find.byType(InteractiveViewer))
      .transformationController!;

  Rect marco(WidgetTester tester) =>
      tester.getRect(find.byType(InteractiveViewer));

  double escala(WidgetTester tester) =>
      controlador(tester).value.storage[0];

  /// Pinza de dos dedos alrededor de [centro]: la distancia
  /// entre dedos pasa de [d0] a [d1] en pasos. Si
  /// [primerDedoSeMueve] es true, el primer dedo se desplaza
  /// 30 dp hacia abajo ANTES de que caiga el segundo (la
  /// forma real de empezar una pinza).
  Future<void> pinza(
    WidgetTester tester, {
    required Offset centro,
    required double d0,
    required double d1,
    bool primerDedoSeMueve = false,
  }) async {
    final g1 = await tester.startGesture(centro + Offset(-d0 / 2, 0));
    if (primerDedoSeMueve) {
      await g1.moveBy(const Offset(0, 30));
      await tester.pump();
    }
    final g2 = await tester.startGesture(centro + Offset(d0 / 2, 0));
    await tester.pump();
    const pasos = 10;
    for (var i = 1; i <= pasos; i++) {
      final d = d0 + (d1 - d0) * i / pasos;
      await g1.moveTo(centro + Offset(-d / 2, primerDedoSeMueve ? 30 : 0));
      await g2.moveTo(centro + Offset(d / 2, 0));
      await tester.pump();
    }
    await g1.up();
    await g2.up();
    await tester.pump();
  }

  Future<void> arrastrar(
      WidgetTester tester, Offset desde, Offset delta) async {
    final g = await tester.startGesture(desde);
    const pasos = 10;
    for (var i = 1; i <= pasos; i++) {
      await g.moveBy(Offset(delta.dx / pasos, delta.dy / pasos));
      await tester.pump();
    }
    await g.up();
    await tester.pump();
  }

  testWidgets(
      '1 · pinza realista (el primer dedo se mueve antes): '
      'el zoom responde', (tester) async {
    superficieTelefono(tester);
    await abrirEditor(tester, fotoAncha);
    final c = marco(tester).center;
    await pinza(tester, centro: c, d0: 60, d1: 200, primerDedoSeMueve: true);
    expect(escala(tester), greaterThan(1.4),
        reason: 'la pinza que empieza con un dedo en movimiento '
            'también debe acercar (escala=${escala(tester)})');
  });

  testWidgets('2 · pinza limpia (dos dedos a la vez): el zoom '
      'responde', (tester) async {
    superficieTelefono(tester);
    await abrirEditor(tester, fotoAncha);
    final c = marco(tester).center;
    await pinza(tester, centro: c, d0: 60, d1: 200);
    expect(escala(tester), greaterThan(1.4),
        reason: 'escala=${escala(tester)}');
  });

  testWidgets(
      '3 · arrastre horizontal a escala 1: se alcanza el borde '
      'izquierdo de la foto', (tester) async {
    superficieTelefono(tester);
    await abrirEditor(tester, fotoAncha);
    final m = marco(tester);
    // Cover de 800x450 en el marco: desborde horizontal total.
    final s0 = math.max(m.width / 800, m.height / 450);
    final margenH = (800 * s0 - m.width) / 2;
    expect(margenH, greaterThan(20),
        reason: 'el fixture debe desbordar de verdad');
    await arrastrar(tester, m.center, const Offset(500, 0));
    final v = controlador(tester).value;
    expect(v.storage[12], closeTo(margenH, 2),
        reason: 'la traslación debe llegar al borde pintado '
            '(tx=${v.storage[12]}, margen=$margenH)');
    final r = calcularRecorteFoto(
      matriz: v,
      viewport: m.size,
      imagen: const Size(800, 450),
    );
    expect(r, isNotNull);
    expect(r!.left, 0,
        reason: 'encuadrando el borde, el recorte empieza en '
            'el píxel 0 de la foto');
  });

  testWidgets(
      '4 · arrastre vertical a escala 1: se alcanza el borde '
      'inferior de la foto alta', (tester) async {
    superficieTelefono(tester);
    await abrirEditor(tester, fotoAlta);
    final m = marco(tester);
    final s0 = math.max(m.width / 600, m.height / 900);
    final margenV = (900 * s0 - m.height) / 2;
    expect(margenV, greaterThan(5),
        reason: 'el fixture debe desbordar de verdad');
    await arrastrar(tester, m.center, const Offset(0, -300));
    final v = controlador(tester).value;
    expect(v.storage[13], closeTo(-margenV, 2),
        reason: 'la traslación debe llegar al borde pintado '
            '(ty=${v.storage[13]}, margen=$margenV)');
    final r = calcularRecorteFoto(
      matriz: v,
      viewport: m.size,
      imagen: const Size(600, 900),
    );
    expect(r, isNotNull);
    expect(r!.bottom, 900,
        reason: 'encuadrando el borde inferior, el recorte '
            'termina en el último píxel de la foto');
  });

  testWidgets(
      '5 · alejar se detiene en el encuadre cover: ni desde '
      'el inicio ni tras acercar se baja de 1', (tester) async {
    superficieTelefono(tester);
    await abrirEditor(tester, fotoAncha);
    final m = marco(tester);
    // Desde el encuadre inicial, alejar no hace nada: el
    // marco ya muestra la ventana cover y el modelo del
    // visor no admite bandas fuera de la foto (la frontera
    // debe cubrir siempre el marco: su escala mínima
    // efectiva es 1 con la frontera = la foto pintada).
    await pinza(tester, centro: m.center, d0: 200, d1: 40);
    expect(escala(tester), closeTo(1, 0.02),
        reason: 'la escala no puede bajar del encuadre cover '
            '(escala=${escala(tester)})');
    // Tras acercar x2, alejar devuelve hasta el cover y se
    // detiene ahí, sin pasarse ni dejar huecos.
    await pinza(tester, centro: m.center, d0: 80, d1: 160);
    expect(escala(tester), closeTo(2, 0.15));
    await pinza(tester, centro: m.center, d0: 200, d1: 40);
    expect(escala(tester), closeTo(1, 0.02),
        reason: 'al alejar, la escala se detiene en 1 '
            '(escala=${escala(tester)})');
  });

  testWidgets(
      '6 · correspondencia: fijado a la esquina superior '
      'izquierda, el guardado ES esa región', (tester) async {
    superficieTelefono(tester);
    await abrirEditor(tester, fotoZonas);
    final m = marco(tester);
    // Zoom x2 limpio y después fijar la ventana a la esquina
    // superior izquierda de la foto (arrastres amplios).
    await pinza(tester, centro: m.center, d0: 80, d1: 160);
    expect(escala(tester), closeTo(2, 0.15));
    await arrastrar(tester, m.center, const Offset(600, 0));
    await arrastrar(tester, m.center, const Offset(0, 600));
    final r = calcularRecorteFoto(
      matriz: controlador(tester).value,
      viewport: m.size,
      imagen: const Size(800, 600),
    );
    expect(r, isNotNull);
    expect(r!.left, 0, reason: 'la ventana debe fijarse al '
        'borde izquierdo (r=$r)');
    expect(r.top, 0,
        reason: 'la ventana debe fijarse al borde superior (r=$r)');
    await tester.tap(find.text('Usar foto'));
    await esperaCond(tester, () => devuelta != null);
    // Lectura SÍNCRONA: dentro del cuerpo de un testWidgets
    // (zona de reloj falso), un await de E/S real jamás se
    // entrega y el test muere por tiempo agotado — cazado
    // con sonda: el guardado en sí tardaba ~1 s; el atasco
    // era esta lectura.
    final dec = img.decodeImage(devuelta!.readAsBytesSync())!;
    expect(dec.width, closeTo(r.width, 1));
    expect(dec.height, closeTo(r.height, 1));
    // Píxel de la banda blanca (x=10) y de la banda cian
    // (y=10, x=150): solo salen si el recorte nace en la
    // esquina real de la foto.
    final pBlanco = dec.getPixel(10, 150);
    expect(pBlanco.r, greaterThan(200),
        reason: 'el borde izquierdo guardado debe ser la '
            'banda blanca de la fuente (r=${pBlanco.r}, '
            'g=${pBlanco.g}, b=${pBlanco.b})');
    expect(pBlanco.g, greaterThan(200));
    final pCian = dec.getPixel(150, 10);
    expect(pCian.g, greaterThan(180),
        reason: 'el borde superior guardado debe ser la '
            'banda cian de la fuente (r=${pCian.r}, '
            'g=${pCian.g}, b=${pCian.b})');
    expect(pCian.b, greaterThan(180));
    expect(pCian.r, lessThan(120));
    // El centro de la ventana (x=116) aún cae dentro de la
    // banda blanca (x<120 en la fuente): la banda manda.
    final pCentro = dec.getPixel(dec.width ~/ 2, dec.height ~/ 2);
    expect(pCentro.r, greaterThan(200));
    expect(pCentro.g, greaterThan(200));
    // Y pasado el borde de la banda, el cuadrante rojo.
    final pRojo = dec.getPixel(200, 150);
    expect(pRojo.r, greaterThan(150),
        reason: 'tras la banda debe verse el cuadrante rojo '
            '(r=${pRojo.r}, g=${pRojo.g}, b=${pRojo.b})');
    expect(pRojo.g, lessThan(120));
  });

  testWidgets('7 · Restablecer devuelve el encuadre inicial',
      (tester) async {
    superficieTelefono(tester);
    await abrirEditor(tester, fotoAncha);
    final m = marco(tester);
    await pinza(tester, centro: m.center, d0: 60, d1: 200);
    expect(escala(tester), greaterThan(1.4));
    await tester.tap(find.text('Restablecer'));
    // La vuelta anima en AppMovimiento.corta (150 ms): el
    // reloj falso necesita varios frames — una sola bomba
    // grande deja el ticker recién nacido en su primer
    // frame y la animación no avanza (verificado con sonda:
    // a bombas de 50 ms la escala recorre 3,33 -> 1,65 ->
    // 1,11 -> 1,0).
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    final v = controlador(tester).value;
    expect(v.storage[0], closeTo(1, 0.02),
        reason: 'la escala vuelve a 1 (escala=${v.storage[0]})');
    expect(v.storage[12], closeTo(0, 1.5));
    expect(v.storage[13], closeTo(0, 1.5));
  });
}
