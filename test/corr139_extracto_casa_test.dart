/// Carril corr139-tienda · Nº4 (G4-01): el Extracto de
/// compras incluye las ventas a cuentas Casa.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/centro_compras.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Nº4 G4-01 · el Extracto incluye las ventas a Casa',
      () {
    setUpAll(() async {
      await jornadaSetUpAll();
      await jornadaCargarRoboto();
    });

    testWidgets('una venta a un cliente Casa sale en las filas '
        'y en el Total general, como en caja', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      final hoy = hoyHabanaIso();
      await tester.runAsync(() async {
        final db = LocalDb.instance;
        await db.upsertMirror('clientes', 50, {
          'id': 50,
          'nombre': 'Hermana Casa',
          'estado': 'activo',
          'cuenta_casa': 1,
        }, 1);
        await db.upsertMirror('suplementos', 1, {
          'id': 1,
          'nombre': 'Normalina',
          'precio_oficial': 500,
          'stock': 9,
          'moneda': 'CUP',
          'activo': 1,
        }, 2);
        await db.upsertMirror('suplementos', 2, {
          'id': 2,
          'nombre': 'Casavent',
          'precio_oficial': 400,
          'stock': 9,
          'moneda': 'CUP',
          'activo': 1,
        }, 3);
        // Venta normal sin cliente: suma.
        await db.upsertMirror('ventas_suplementos', 1, {
          'id': 1,
          'suplemento_id': 1,
          'cantidad': 1,
          'precio': 500,
          'total': 500,
          'moneda': 'CUP',
          'fecha': hoy,
          'anulada': 0,
        }, 4);
        // Venta a la cuenta Casa: también suma (G4-01).
        await db.upsertMirror('ventas_suplementos', 2, {
          'id': 2,
          'suplemento_id': 2,
          'cliente_id': 50,
          'cantidad': 1,
          'precio': 400,
          'total': 400,
          'moneda': 'CUP',
          'fecha': hoy,
          'anulada': 0,
        }, 5);
      });
      jornadaViewport(tester);
      await tester.pumpWidget(const MaterialApp(
        home: CentroComprasScreen(),
      ));
      await jornadaDrenar(tester, vueltas: 8);
      await jornadaEsperar(tester, find.textContaining('Casavent'));
      expect(find.textContaining('Casavent'), findsWidgets,
          reason: 'la venta a Casa entra en el Extracto');
      expect(find.textContaining('Normalina'), findsWidgets);
      // 20×20 T2 · m045-01: el Extracto abre en el período
      // «Mes» y su cabecera dice «Total Mes»; el «Total
      // general» de este contrato (G4-01) es el del período
      // «Todo»: se elige en la hoja del período antes de
      // leer la cabecera.
      await tester.tap(find.text('Período · Mes'));
      await jornadaDrenar(tester, vueltas: 6);
      await tester.tap(find.widgetWithText(ListTile, 'Todo'));
      await jornadaDrenar(tester, vueltas: 6);
      final cabecera = find.textContaining('Total general:');
      await jornadaEsperar(tester, cabecera);
      final texto = tester.widget<Text>(cabecera.first).data ?? '';
      expect(texto, contains('900'),
          reason: '500 de la normal + 400 de la venta a Casa');
      expect(tester.takeException(), isNull);
    });
  });
}
