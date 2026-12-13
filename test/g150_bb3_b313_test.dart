// 1.50 B3-13: la revisión del cobro enseña la foto del
// comprobante en miniatura de 56 dp (el flujo ya pasa la
// ruta, no solo el bool conComprobante). Widget a 384 dp
// con un archivo de imagen real en disco temporal.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/preview_cobro.dart';

// PNG 1x1 transparente.
const _png = [
  137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, //
  0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0, 31, 21, 196, 137, 0, 0, //
  0, 10, 73, 68, 65, 84, 120, 156, 98, 0, 1, 0, 0, 5, 0, 1, 13, //
  10, 45, 180, 0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130,
];

void main() {
  // El archivo se escribe FUERA del cuerpo del testWidgets
  // (zona real): dentro, el IO real queda atrapado en la
  // zona de tiempo falso y el test muere por timeout.
  final f = File('${Directory.systemTemp.path}/bb3_b313_comprobante.png');
  setUpAll(() async {
    await f.writeAsBytes(_png);
  });

  testWidgets('el preview pinta la miniatura de 56 dp del comprobante',
      (tester) async {
    tester.view.physicalSize = const Size(384, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: PreviewCobroScreen(
        nombreCliente: 'Cliente Prueba',
        montoTexto: '2 500 CUP',
        metodoTexto: 'Transferencia',
        periodoTexto: 'Mensual',
        nuevoVencimientoTexto: '13/01/2027',
        fechaTexto: '13/12/2026',
        conComprobante: true,
        comprobanteRuta: f.path,
      ),
    ));
    await tester.pump();
    final img = tester.widget<Image>(find.byType(Image));
    expect(img.width, 56);
    expect(img.height, 56);
    expect(find.text('Se adjunta al confirmar'), findsOneWidget);
  });

  test('el flujo pasa la ruta del payload al preview', () {
    final s = File('lib/ui/preview_cobro.dart').readAsStringSync();
    expect(
        s,
        contains(
            "comprobanteRuta: payload['_comprobante_ruta'] as String?,"));
    expect(s, contains('final String? comprobanteRuta;'));
  });
}
