/// 1.36 FICHA (136-191…136-230): contratos del carril
/// F-FICHA sobre las piezas puras de la ficha — la
/// credencial (Hero siempre montado, banda replanteada,
/// teléfono en la tira, botón de foto de 48 dp), el
/// esqueleto con la silueta real y el reparto explícito
/// de pestañas.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/ficha.dart';
import 'package:ironbody_gym/ui/ficha_congelacion.dart';
import 'package:ironbody_gym/ui/ficha_secciones.dart';
import 'package:ironbody_gym/ui/skeleton.dart';

Widget _cabecera({
  File? foto,
  String? heroTag,
  String? telefonoTexto,
  bool telefonoEsWa = false,
}) =>
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
            child: CabeceraFicha(
          nombre: 'Ana Pérez',
          foto: foto,
          colorMarco: Colors.green,
          esCasa: false,
          dias: 20,
          heroTag: heroTag,
          onFotoTap: null,
          onCambiarFoto: () {},
          pagadoHastaTexto: '05/12/2026',
          telefonoTexto: telefonoTexto,
          telefonoEsWa: telefonoEsWa,
            )),
      ),
    );

void main() {
  testWidgets('136-214/215 · sin foto y con origen, el Hero destino '
      'existe desde el primer frame', (t) async {
    await t.pumpWidget(_cabecera(heroTag: 'hero-buscar-7'));
    expect(find.byType(Hero), findsOneWidget);
  });

  testWidgets('136-192 · con foto o sin ella, la cabecera '
      'mide lo mismo (1.38, G11)', (t) async {
    await t.pumpWidget(_cabecera());
    final sinFoto = t.getSize(find.byType(CabeceraFicha)).height;
    // PNG válido de 1×1 (un FileImage roto haría fallar el
    // frame por el error de carga, no por el alto).
    final f = File('${Directory.systemTemp.path}/ficha136.png')
      ..writeAsBytesSync(const [
        137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, //
        82, 0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0, 31, 21, 196, //
        137, 0, 0, 0, 10, 73, 68, 65, 84, 120, 156, 98, 0, 1, 0, //
        0, 5, 0, 1, 13, 10, 45, 180, 0, 0, 0, 0, 73, 69, 78, 68, //
        174, 66, 96, 130,
      ]);
    await t.pumpWidget(_cabecera(foto: f));
    final conFoto = t.getSize(find.byType(CabeceraFicha)).height;
    // Hasta la 1.37.1 la credencial medía 152 sin foto y
    // 196 con foto (la banda crecía 44 con la foto y se
    // comía el alto útil: el defecto de campo de G11).
    // Con la fila de identidad el avatar mide 80+4 tenga
    // foto o lleve el logo: la cabecera ya no crece.
    expect(conFoto - sinFoto, 0);
  });

  testWidgets('136-228 · el botón de foto mide 48 dp de alto',
      (t) async {
    // 1.41 (G41-FICHA): el botón es SOLO ICONO, 48×48
    // exactos, arriba a la derecha — la palabra vive en
    // su tooltip («Añadir foto»), ya no en un texto.
    await t.pumpWidget(_cabecera());
    final ink = find.ancestor(
        of: find.byIcon(Icons.photo_camera_rounded),
        matching: find.byType(InkWell));
    expect(t.getSize(ink), const Size(48, 48));
    expect(find.text('Añadir foto'), findsNothing);
    expect(find.byTooltip('Añadir foto'), findsOneWidget);
  });

  testWidgets('136-191 · el teléfono válido sube a la '
      'cabecera; sin teléfono el ancla no se pinta',
      (t) async {
    // 1.41 (G41-FICHA): el teléfono es el ancla derecha
    // del piso operativo; con número válido para wa.me
    // la etiqueta dice «WhatsApp» (matiz M2). La ficha
    // real calcula telefonoEsWa del número efectivo
    // (≥10 dígitos con prefijo); el widget ya no lo
    // presume por defecto (20×20: el default pasó a
    // false — quien no lo dice, no promete WhatsApp),
    // así que el arnés lo pasa como lo pasaría la ficha.
    await t.pumpWidget(_cabecera(
        telefonoTexto: '58191577', telefonoEsWa: true));
    expect(find.text('WhatsApp'), findsOneWidget);
    expect(find.text('58191577'), findsOneWidget);
    await t.pumpWidget(_cabecera());
    expect(find.text('WhatsApp'), findsNothing);
    expect(find.text('Teléfono'), findsNothing);
  });

  testWidgets('136-216 · el esqueleto dibuja la fila de '
      'identidad de G11 (avatar de 84), no la banda de 196',
      (t) async {
    await t.pumpWidget(const MaterialApp(
      home: Scaffold(body: SkeletonFicha()),
    ));
    // 1.38 (integración): SkeletonFicha espeja la fila de
    // identidad — la silueta del avatar es la línea de
    // 84×84 (el avatar de 80 con su anillo); la banda de
    // la credencial (196) ya no se dibuja.
    expect(
        find.byWidgetPredicate(
            (w) => w is SkeletonLinea && w.alto == 84),
        findsOneWidget);
    expect(
        find.byWidgetPredicate(
            (w) => w is SkeletonLinea && w.alto == 196),
        findsNothing);
    expect(
        find.byWidgetPredicate(
            (w) => w is SkeletonLinea && w.alto == 96),
        findsNothing);
  });

  test('136-194 · reparto explícito: Congelación iba a '
      '«Pagos y Notas» por decisión (0) — E3-F (F-A §1.4) '
      'la muda a «App y gestión» (2), con lo administrativo',
      () {
    expect(
        pestanaDeSeccionFicha(
            const SeccionCongelacionFicha(clienteId: 1)),
        2);
    // 1.41 (G41-FICHA): Resumen360Ficha muere como clase
    // (la banda sale de la ficha); su rama del reparto
    // cae con ella y el caso «sección de la pestaña 0»
    // se fija con una sección viva de esa pestaña.
    expect(
        pestanaDeSeccionFicha(const FilaInfoFicha(
            icono: Icons.badge_rounded,
            etiqueta: 'Carnet',
            valor: '950620')),
        0);
  });

  testWidgets('136-207 · el Historial memoizado pinta igual '
      'en dos builds con las mismas entradas', (t) async {
    final entradas = <Map<String, dynamic>>[
      {
        'tipo': 'pago',
        'titulo': 'Pago de mensualidad',
        'subtitulo': 'Efectivo',
        'trailing': '2000',
        'color': Colors.green,
        'icono': Icons.payments_rounded,
        'pago': {'metodo': 'efectivo', 'monto': 2000},
        'fecha': '2026-11-05',
      },
    ];
    Widget app() => MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: TarjetaHistorialFicha(
                entradas: entradas,
                filtro: 'todo',
                onFiltro: (_) {},
                serviciosHist: const [],
                clienteId: 1,
                esAdmin: false,
                esOwner: false,
                onReenviarRecibo: (_) {},
                onVerComprobante: (_) {},
                onCorregirPago: (_) {},
                onConciliar: (_) {},
              ),
            ),
          ),
        );
    await t.pumpWidget(app());
    expect(find.text('Pago de mensualidad'), findsOneWidget);
    await t.pumpWidget(app());
    expect(find.text('Pago de mensualidad'), findsOneWidget);
  });
}
