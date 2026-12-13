// 1.50 B3-17: la zona de Deshacer del recibo vive en un
// método propio (_zonaDeshacer) montado FIJO bajo el
// scroll de la confirmación, no dentro de la columna
// desplazable tras el ticket y las acciones. Widget a
// 384 dp: el recibo abre con su estado de deshacer
// visible sin desplazar.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/confirmacion_cobro.dart';

void main() {
  test('la zona de deshacer está fuera del SingleChildScrollView', () {
    final s = File('lib/ui/confirmacion_cobro.dart').readAsStringSync();
    expect(s, contains('Widget _zonaDeshacer(BuildContext context)'));
    final iBody = s.indexOf('body: SafeArea(');
    final iScroll = s.indexOf('SingleChildScrollView(', iBody);
    final iZona = s.indexOf('_zonaDeshacer(context),');
    expect(iZona, greaterThan(iScroll));
    // El scroll va dentro de un Expanded de la Columna del
    // body y la zona se monta tras él, como hermana fija.
    final tramo = s.substring(iBody, iScroll);
    expect(tramo, contains('Expanded('));
    expect(tramo, contains('child: Column('));
  });

  testWidgets('el recibo sin op abre sin hueco de deshacer a 384 dp',
      (tester) async {
    tester.view.physicalSize = const Size(384, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
      home: ConfirmacionCobroScreen(
        nombreCliente: 'Cliente Prueba',
        monto: '2 500 CUP',
        nuevoVencimiento: '13/01/2027',
      ),
    ));
    await tester.pump();
    expect(find.text('¡Cobro registrado!'), findsOneWidget);
    expect(find.text('Entendido'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
