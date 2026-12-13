// 1.50 B3-12: TarjetaDatosTransferir se valida al
// pintarse — motivos visibles en la tarjeta y envío
// apagado con su motivo si los datos o el teléfono del
// cliente no son válidos. Widget a 384 dp.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/transferencia.dart';

Widget _envolver(Widget w) => MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: w,
          ),
        ),
      ),
    );

void main() {
  testWidgets('tarjeta inválida: motivos pintados y envío apagado',
      (tester) async {
    tester.view.physicalSize = const Size(384, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_envolver(const TarjetaDatosTransferir(
      bandec: '1234', // tarjeta sin 16 dígitos
      bpa: '',
      movil: '58191577',
      titular: 'Jc',
      telefonoClienteWa: '5358191577',
      montoTxt: '2 500',
    )));
    expect(find.text('La tarjeta BANDEC no tiene 16 dígitos.'),
        findsOneWidget);
    final wa = tester.widget<OutlinedButton>(
        find.widgetWithText(OutlinedButton, 'Enviar por WhatsApp'));
    expect(wa.onPressed, isNull);
    expect(
        find.text('Corrige los datos en Administración → '
            'Datos bancarios para poder enviarlos.'),
        findsOneWidget);
  });

  testWidgets('teléfono del cliente inválido: envío apagado con motivo',
      (tester) async {
    tester.view.physicalSize = const Size(384, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_envolver(const TarjetaDatosTransferir(
      bandec: '9224129972035419',
      bpa: '',
      movil: '58191577',
      titular: 'Jc',
      telefonoClienteWa: '',
      montoTxt: '2 500',
    )));
    final wa = tester.widget<OutlinedButton>(
        find.widgetWithText(OutlinedButton, 'Enviar por WhatsApp'));
    expect(wa.onPressed, isNull);
    expect(find.textContaining('no tiene un móvil válido en su ficha'),
        findsOneWidget);
  });

  testWidgets('tarjeta válida: envío activo', (tester) async {
    tester.view.physicalSize = const Size(384, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_envolver(const TarjetaDatosTransferir(
      bandec: '9224129972035419',
      bpa: '',
      movil: '58191577',
      titular: 'Jc',
      telefonoClienteWa: '5358191577',
      montoTxt: '2 500',
    )));
    final wa = tester.widget<OutlinedButton>(
        find.widgetWithText(OutlinedButton, 'Enviar por WhatsApp'));
    expect(wa.onPressed, isNotNull);
  });
}
