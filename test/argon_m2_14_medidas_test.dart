// ARGÓN M2-14 (CONFIRMADO PLENO) — registrar una medida
// solo recargaba la tarjeta: el resumen «Última medida»
// y el chip «Sin mediciones» de la ficha (estado de
// FichaScreen) quedaban viejos hasta salir y volver.
//
// Cazador: TarjetaMedidas avisa por onMedidaRegistrada
// al completar un registro, para que la ficha recargue.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/medidas_cliente.dart';

import 'jornada_ayudas.dart';

Future<void> _drenar(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _quemarTimers(WidgetTester tester) async {
  await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 3)));
  await tester.pump();
  // Avanzar el reloj falso quema los temporizadores de
  // una sola vez que deja el registro (debounce del
  // motor de sync al encolar la medición).
  await tester.pump(const Duration(minutes: 2));
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  await tester.pump(const Duration(minutes: 2));
}

void main() {
  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'M2-14 · al registrar una medida, la tarjeta avisa '
      'a la ficha', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    jornadaViewport(tester);
    var avisos = 0;

    await tester.pumpWidget(MaterialApp(
      theme: AppTema.claro(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: TarjetaMedidas(
            clienteId: 95,
            medidasIniciales: const [],
            onMedidaRegistrada: () => avisos++,
          ),
        ),
      ),
    ));
    await tester.pump();
    await _drenar(tester);

    // 1.50 (B2b-10/B2b-11): hay dos «Registrar medida» (la
    // cabecera y la acción del vacío) y el diálogo es el
    // unificado, que confirma con «Guardar».
    await tester.tap(find.text('Registrar medida').first);
    await _drenar(tester);
    // El primer campo del diálogo es el peso.
    final campoPeso = find.byType(TextField).first;
    await tester.enterText(campoPeso, '95');
    await tester.pump();
    await tester.tap(find.text('Guardar'));
    await _drenar(tester);

    expect(find.text('Medida registrada.'), findsOneWidget);
    expect(avisos, 1,
        reason: 'la ficha debe enterarse del registro '
            'para refrescar su resumen y sus chips');
    await _quemarTimers(tester);
  });
}
