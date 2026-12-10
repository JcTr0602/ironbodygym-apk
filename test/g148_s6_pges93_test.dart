// test/g148_s6_pges93_test.dart — 1.48 · Familia F-S6
// (porte de la Pieza 1 de gestion_siguiente/LISTA.md:
// la tarjeta de descarga §6 variante A ya construida en
// la 1.47 como G147-02) + P-GES-93, el residuo §6 propio
// de Gestión (LISTA.md, P-GES-93; adjudicación Ember
// B08-P16 = GES-016 A-17/A-18/B-11 y B12-P15 = GES-283
// A-01/A-04…A-07/A-10/A-12/B-04/B-05/B-09/B-10):
//
// · % acotado ANTES de pintar (ni 140 % ni −5 %).
// · Anillo ATENUADO que no gira; y sin giro tampoco
//   con «reducir movimiento» del sistema.
// · Lectura semántica ÚNICA por estado en la tarjeta.
// · Datos SIN FittedBox y solo cuando existen: valores
//   «—» o vacíos no pintan fila; cadenas vacías (ruta,
//   línea de estado) cuentan como ausentes.
// · El texto sobre menta sale de token (sobreVerdeBosque
//   / sobreEsmeralda), nunca de Colors.white suelto.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/tarjeta_descarga_heroe.dart';

const _tema = TemaTarjetaDescarga(
  superficie: Color(0xFF10241E),
  anillo: Color(0xFF35D0A5),
  texto: Color(0xFFF2F2F2),
  textoSecundario: Color(0xFF9E9E9E),
  ruta: Color(0xFF35D0A5),
);

Widget _tarjeta(DatosTarjetaDescarga datos,
        {bool reducirMovimiento = false}) =>
    MaterialApp(
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(
              disableAnimations: reducirMovimiento),
          child: TarjetaDescargaHeroe(datos: datos, tema: _tema),
        ),
      ),
    );

Widget _anillo({int? pct, bool atenuado = false, bool reducir = false}) =>
    MaterialApp(
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(disableAnimations: reducir),
          child: AnilloProgresoActualizacion(
            porcentajeEntero: pct,
            pie: 'descargado',
            color: const Color(0xFF35D0A5),
            colorTexto: const Color(0xFFF2F2F2),
            colorTextoSecundario: const Color(0xFF9E9E9E),
            atenuado: atenuado,
          ),
        ),
      ),
    );

/// El pintor que el anillo lleva montado AHORA: si el
/// giro corre, cada tick crea un pintor nuevo; si está
/// parado, es la misma instancia.
CustomPainter? _pintorActual(WidgetTester tester) => tester
    .widget<CustomPaint>(find
        .descendant(
            of: find.byType(AnilloProgresoActualizacion),
            matching: find.byType(CustomPaint))
        .first)
    .painter;

void main() {
  group('P-GES-93 · % acotado antes de pintar', () {
    testWidgets('140 % se pinta 100 %', (tester) async {
      await tester.pumpWidget(_anillo(pct: 140));
      expect(find.text('100 %'), findsOneWidget);
      expect(find.text('140 %'), findsNothing);
    });

    testWidgets('−5 % se pinta 0 %', (tester) async {
      await tester.pumpWidget(_anillo(pct: -5));
      expect(find.text('0 %'), findsOneWidget);
    });
  });

  group('P-GES-93 · el anillo atenuado no gira', () {
    testWidgets('atenuado + indeterminado: pintor inmóvil',
        (tester) async {
      await tester.pumpWidget(_anillo(atenuado: true));
      final p1 = _pintorActual(tester);
      await tester.pump(const Duration(milliseconds: 700));
      expect(identical(p1, _pintorActual(tester)), isTrue,
          reason: 'en pausa el anillo NO gira (B12-P15)');
    });

    testWidgets('vivo + indeterminado: el pintor cambia (gira)',
        (tester) async {
      await tester.pumpWidget(_anillo());
      final p1 = _pintorActual(tester);
      await tester.pump(const Duration(milliseconds: 350));
      expect(identical(p1, _pintorActual(tester)), isFalse);
    });

    testWidgets('reducir movimiento: el indeterminado no gira',
        (tester) async {
      await tester.pumpWidget(_anillo(reducir: true));
      final p1 = _pintorActual(tester);
      await tester.pump(const Duration(milliseconds: 700));
      expect(identical(p1, _pintorActual(tester)), isTrue);
    });
  });

  group('P-GES-93 · datos solo cuando existen', () {
    testWidgets('«—» y vacíos no pintan fila; vacías = ausentes',
        (tester) async {
      await tester.pumpWidget(_tarjeta(const DatosTarjetaDescarga(
        titular: 'Descargando el parche',
        ruta: '',
        porcentajeEntero: 8,
        pieAnillo: 'descargado',
        datos: [
          ('Descargado', '852,0 KB de 9,2 MB'),
          ('Velocidad', '—'),
          ('Queda', ''),
        ],
        lineaEstado: '   ',
      )));
      expect(find.text('Descargado'), findsOneWidget);
      expect(find.text('852,0 KB de 9,2 MB'), findsOneWidget);
      expect(find.text('Velocidad'), findsNothing);
      expect(find.text('Queda'), findsNothing);
      expect(find.text('—'), findsNothing);
    });

    testWidgets('los datos van SIN FittedBox', (tester) async {
      await tester.pumpWidget(_tarjeta(const DatosTarjetaDescarga(
        titular: 'Descargando el parche',
        porcentajeEntero: 8,
        pieAnillo: 'descargado',
        datos: [('Descargado', '852,0 KB de 9,2 MB')],
      )));
      expect(
          find.ancestor(
              of: find.text('852,0 KB de 9,2 MB'),
              matching: find.byType(FittedBox)),
          findsNothing);
    });
  });

  group('P-GES-93 · lectura semántica única por estado', () {
    testWidgets('una sola lectura con titular, cifra y datos',
        (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_tarjeta(const DatosTarjetaDescarga(
        titular: 'Descargando el parche',
        ruta: 'Gestión 1.47 → 1.48 · Te ahorras 100 MB',
        porcentajeEntero: 140,
        pieAnillo: 'descargado',
        datos: [('Descargado', '852,0 KB de 9,2 MB')],
      )));
      final nodo = tester.getSemantics(find.byType(TarjetaDescargaHeroe));
      // La lectura única lleva el % YA acotado y el dato.
      expect(nodo.label, contains('Descargando el parche'));
      expect(nodo.label, contains('100 % descargado'));
      expect(nodo.label, contains('Descargado: 852,0 KB de 9,2 MB'));
      handle.dispose();
    });
  });

  group('P-GES-93 · texto sobre menta desde token', () {
    test('sobreVerdeBosque es el token del blanco sobre menta', () {
      expect(AppColores.sobreVerdeBosque, const Color(0xFFFFFFFF));
      expect(AppColores.sobreEsmeralda, const Color(0xFF06231B));
    });
  });
}
