/// Gestión 1.48 · F3B-12 — Una sola tarjeta de
/// suplemento en todas las vistas.
///
/// Contrato nuevo (ADJ_F3_AREA §2): `SuplementoCard`
/// única para lista (fila), rejilla y «Más vendidos»
/// (compacta) — foto/estado, categoría, nombre, precio
/// héroe tabular, stock solo si bajo/agotado y «Vender»
/// según la densidad (la compacta no lo lleva).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/suplementos.dart';

Map<String, dynamic> _sup({required int stock}) => {
      'id': 7,
      'nombre': 'Proteína X',
      'precio_oficial': 1500,
      'moneda': 'CUP',
      'stock': stock,
      'umbral_stock': 5,
      'activo': 1,
    };

Widget _host(Widget card) => MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: card)),
    );

void main() {
  group('F3B-12 · SuplementoCard única', () {
    testWidgets('fila: categoría, nombre, precio héroe y Vender',
        (tester) async {
      await tester.pumpWidget(_host(SuplementoCard.fila(
        sup: _sup(stock: 20),
        onVender: () {},
        onTap: () {},
        categoriaNombre: 'Proteínas',
      )));
      await tester.pump();
      expect(find.text('Proteína X'), findsOneWidget);
      expect(find.text('Proteínas'), findsOneWidget,
          reason: 'la categoría entra en la anatomía única');
      expect(find.textContaining('1500', findRichText: true), findsOneWidget,
          reason: 'el precio héroe');
      expect(find.text('Vender'), findsOneWidget);
      expect(find.text('Stock bajo · 20'), findsNothing);
      expect(find.text('20 disponibles'), findsNothing,
          reason: 'con stock sano, el stock no se pinta');
    });

    testWidgets('rejilla: misma tarjeta, Vender a lo ancho',
        (tester) async {
      await tester.pumpWidget(_host(SizedBox(
        width: 200,
        height: 340,
        child: SuplementoCard(
          sup: _sup(stock: 20),
          onVender: () {},
          onTap: () {},
          categoriaNombre: 'Proteínas',
        ),
      )));
      await tester.pump();
      expect(find.text('Proteína X'), findsOneWidget);
      expect(find.text('Proteínas'), findsOneWidget);
      expect(find.text('Vender'), findsOneWidget);
    });

    testWidgets(
        'rejilla con stock bajo: el estado se dice UNA '
        'sola vez (badge sobre la foto, sin chip repetido)',
        (tester) async {
      await tester.pumpWidget(_host(SizedBox(
        width: 200,
        height: 340,
        child: SuplementoCard(
          sup: _sup(stock: 3),
          onVender: () {},
          onTap: () {},
          categoriaNombre: 'Proteínas',
        ),
      )));
      await tester.pump();
      expect(find.text('Stock bajo · 3'), findsOneWidget,
          reason: 'FIX-BANCO 1.48: badge y chip decían lo '
              'mismo en la misma tarjeta (banco, captura '
              '12); queda solo el badge de F3B-12');
    });

    testWidgets(
        'compacta (Más vendidos): misma anatomía sin Vender, '
        'con su pie', (tester) async {
      await tester.pumpWidget(_host(SuplementoCard.compacta(
        sup: _sup(stock: 3),
        onTap: () {},
        categoriaNombre: 'Proteínas',
        pie: '12 uds. vendidas',
      )));
      await tester.pump();
      expect(find.text('Proteína X'), findsOneWidget);
      expect(find.text('Proteínas'), findsOneWidget);
      expect(find.textContaining('1500', findRichText: true), findsOneWidget);
      expect(find.text('Vender'), findsNothing,
          reason: 'la densidad compacta no vende: abre el detalle');
      expect(find.text('12 uds. vendidas'), findsOneWidget);
      expect(find.text('Stock bajo · 3'), findsWidgets,
          reason: 'el stock bajo SÍ se pinta');
    });

    testWidgets('agotado: el estado se dice y Vender se apaga',
        (tester) async {
      var vendio = false;
      await tester.pumpWidget(_host(SuplementoCard.fila(
        sup: _sup(stock: 0),
        onVender: () => vendio = true,
        onTap: () {},
        categoriaNombre: 'Proteínas',
      )));
      await tester.pump();
      expect(find.text('Sin stock'), findsWidgets);
      await tester.tap(find.text('Sin stock').last);
      await tester.pump();
      expect(vendio, isFalse,
          reason: 'sin stock el botón no vende');
    });
  });
}
