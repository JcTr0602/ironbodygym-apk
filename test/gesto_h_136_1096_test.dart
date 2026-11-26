/// 136-1096 · GESTO H (1.39): el recibo de mensualidad
/// lleva el sello «PAGADO» verde inclinado SOBRE la
/// cabecera y el importe en caja naranja SÓLIDA con la
/// cifra en blanco (tarjetas_canva/PROPUESTAS.md §3,
/// concepto H, aprobado por Jc el 2026-11-18).
///
/// Lo que este test FIJA:
/// - Recibo: sello presente una sola vez, rotado, con el
///   borde verde del cuño, y colocado en la zona de la
///   cabecera (su borde superior cae dentro de la banda
///   del logo/wordmark, por encima del título).
/// - Recibo: la caja del importe es naranja sólida
///   (AppColores.naranja, sin borde) y la cifra y la
///   etiqueta van en blanco.
/// - Alcance de la cita: el COMPROBANTE de venta NO es el
///   recibo de §3 — conserva su sello junto al título y
///   su caja ámbar; el FIADO sigue sin decir «PAGADO» en
///   ninguna parte; la tarjeta de PRODUCTO conserva su
///   caja ámbar de precio.
/// Render en viewport de teléfono real (420×800).
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/tarjetas_wa.dart';

const _verdeSello = Color(0xFF2FBF71);
const _ambarCaja = Color(0xFF3A2C17);

Future<void> _pintar(WidgetTester tester, Widget tarjeta) async {
  tester.view.physicalSize = const Size(420, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: Center(child: tarjeta)),
    ),
  );
}

Container _cajaImporte(WidgetTester tester) => tester.widget<Container>(
    find.byKey(const ValueKey('caja_importe_tarjeta_wa')));

BoxDecoration _decoCaja(WidgetTester tester) =>
    _cajaImporte(tester).decoration! as BoxDecoration;

void main() {
  testWidgets('136-1096 recibo: sello PAGADO sobre la cabecera',
      (tester) async {
    await _pintar(
      tester,
      const TarjetaWaRecibo(
        cliente: 'Ana Barbara Duran',
        concepto: '30 días',
        metodo: 'Efectivo',
        fechaIso: '2026-11-17',
        total: 2000,
        pagadoHastaIso: '2026-12-21',
      ),
    );
    expect(find.text('PAGADO'), findsOneWidget);

    // El cuño: un Transform de rotación leve sobre el texto.
    final giro = tester.widgetList<Transform>(
      find.ancestor(
        of: find.text('PAGADO'),
        matching: find.byType(Transform),
      ),
    );
    expect(giro, isNotEmpty);
    final m = giro.first.transform.storage;
    expect(math.atan2(m[1], m[0]), closeTo(-0.09, 0.001),
        reason: 'el sello va inclinado como un cuño');

    // El borde del sello es el verde de la casa de la tarjeta.
    final marco = tester.widget<Container>(
      find
          .ancestor(
            of: find.text('PAGADO'),
            matching: find.byType(Container),
          )
          .first,
    );
    final deco = marco.decoration! as BoxDecoration;
    expect(deco.border?.top.color, _verdeSello);
    expect(tester.widget<Text>(find.text('PAGADO')).style?.color,
        _verdeSello);

    // SOBRE la cabecera: el sello cae dentro de la banda
    // vertical del logo y por encima del título del recibo.
    final selloRect = tester.getRect(find.text('PAGADO'));
    final logoRect = tester.getRect(find.byType(Image).first);
    final tituloRect = tester.getRect(find.text('30 días'));
    expect(selloRect.top, greaterThanOrEqualTo(logoRect.top));
    expect(selloRect.top, lessThan(logoRect.bottom),
        reason: 'el sello se estampa sobre la cabecera, '
            'no junto al título');
    expect(selloRect.bottom, lessThan(tituloRect.top),
        reason: 'el sello ya no vive en la banda del título');
  });

  testWidgets('136-1096 recibo: importe en caja naranja sólida, '
      'cifra en blanco', (tester) async {
    await _pintar(
      tester,
      const TarjetaWaRecibo(
        cliente: 'Ana Barbara Duran',
        concepto: '30 días',
        metodo: 'Efectivo',
        fechaIso: '2026-11-17',
        total: 2000,
        pagadoHastaIso: '2026-12-21',
      ),
    );
    final deco = _decoCaja(tester);
    expect(deco.color, AppColores.naranja,
        reason: 'caja naranja SÓLIDA, no la ámbar translúcida');
    expect(deco.border, isNull);
    final importe = tester.widget<Text>(
        find.byKey(const ValueKey('importe_tarjeta_wa')));
    // E1-G3: el importe del recibo va con fmtMonto
    // (miles con punto), no con espacios duros.
    expect(importe.data, '2.000\u00A0CUP');
    expect(importe.style?.color, Colors.white,
        reason: 'la cifra va en blanco sobre la caja sólida');
    final etiqueta = tester.widget<Text>(find.text('Total pagado'));
    expect(etiqueta.style?.color, Colors.white);
    // El resto del recibo no cambia.
    expect(find.text('Pagado hasta el 21 de diciembre'),
        findsOneWidget);
    expect(find.text('17 de noviembre'), findsOneWidget);
  });

  testWidgets('136-1096 alcance: el comprobante de venta conserva '
      'sello junto al título y caja ámbar', (tester) async {
    await _pintar(
      tester,
      const TarjetaWaComprobante(
        cliente: 'Reinier Guerra',
        titulo: 'Suplemento',
        producto: 'Proteína de suero · 1 kg',
        cantidad: 1,
        fechaIso: '2026-11-17',
        total: 4500,
        esFiado: false,
        conPromo: false,
      ),
    );
    expect(find.text('PAGADO'), findsOneWidget);
    final selloRect = tester.getRect(find.text('PAGADO'));
    final logoRect = tester.getRect(find.byType(Image).first);
    expect(selloRect.top, greaterThan(logoRect.bottom),
        reason: 'la cita §3 es del recibo: el comprobante '
            'no mueve su sello a la cabecera');
    final deco = _decoCaja(tester);
    expect(deco.color, _ambarCaja);
    final importe = tester.widget<Text>(
        find.byKey(const ValueKey('importe_tarjeta_wa')));
    expect(importe.style?.color, AppColores.naranja);
  });

  testWidgets('136-1096 alcance: el comprobante FIADO sigue sin '
      '«PAGADO» y sin caja sólida', (tester) async {
    await _pintar(
      tester,
      const TarjetaWaComprobante(
        cliente: 'Reinier Guerra',
        titulo: 'Suplemento',
        producto: 'Proteína de suero · 1 kg',
        cantidad: 1,
        fechaIso: '2026-11-17',
        total: 4500,
        esFiado: true,
        conPromo: false,
      ),
    );
    for (final t in tester.widgetList<Text>(find.byType(Text))) {
      expect(t.data ?? '', isNot(contains('PAGADO')),
          reason: 'un fiado con «PAGADO» es un documento falso');
    }
    expect(find.text('FIADO'), findsOneWidget);
    expect(_decoCaja(tester).color, _ambarCaja);
  });

  testWidgets('136-1096 alcance: la tarjeta de producto conserva '
      'su caja ámbar de precio', (tester) async {
    await _pintar(
      tester,
      const TarjetaWaProducto(
        nombre: 'Proteína de suero',
        presentacion: '1 kg',
        precio: 4500,
      ),
    );
    expect(find.text('PAGADO'), findsNothing);
    expect(_decoCaja(tester).color, _ambarCaja);
    final precio = tester.widget<Text>(
        find.byKey(const ValueKey('importe_tarjeta_wa')));
    expect(precio.style?.color, AppColores.naranja);
  });
}
