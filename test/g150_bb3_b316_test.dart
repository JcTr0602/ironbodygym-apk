// 1.50 B3-16: el recibo del cobro dice método, período y
// fecha del pago (filas del ticket), con los textos que
// ya calcula el preview. La pata del sitio del monto
// (fila → columna centrada) NO se construye: la propia
// nota la deja como decisión visual de Jc (propuesta).
// Widget a 384 dp.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/confirmacion_cobro.dart';

void main() {
  testWidgets('el recibo pinta Método, Período y Fecha del pago',
      (tester) async {
    tester.view.physicalSize = const Size(384, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
      home: ConfirmacionCobroScreen(
        nombreCliente: 'Cliente Prueba',
        monto: '2 500 CUP',
        nuevoVencimiento: '13/01/2027',
        metodoTexto: 'Transferencia',
        periodoTexto: 'Mensual',
        fechaTexto: '13/12/2026',
      ),
    ));
    await tester.pump();
    expect(find.text('Método'), findsOneWidget);
    expect(find.text('Transferencia'), findsOneWidget);
    expect(find.text('Período'), findsOneWidget);
    expect(find.text('Fecha del pago'), findsOneWidget);
    expect(find.text('13/12/2026'), findsOneWidget);
  });
}
