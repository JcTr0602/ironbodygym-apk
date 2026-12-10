/// F2S-05 (1.48): DeslizarConfirmar no afirma éxito antes
/// de que la operación exista — con la prop `exito`
/// controlada, tras el gesto el carril está en
/// «confirmando» (sin ✓) hasta que el padre confirma.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/primitivas.dart';

Widget _envolver({bool? exito, required VoidCallback alConfirmar}) {
  return MaterialApp(
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: 300,
          child: DeslizarConfirmar(
            texto: 'Desliza para liquidar',
            textoConfirmando: 'Liquidando…',
            habilitado: true,
            exito: exito,
            onConfirmar: alConfirmar,
          ),
        ),
      ),
    ),
  );
}

void main() {
  test('F2S-05: el defecto de textoConfirmando ya no es del arqueo', () {
    const w = DeslizarConfirmar(
      texto: 'x',
      habilitado: true,
      onConfirmar: _nada,
    );
    expect(w.textoConfirmando, 'Un momento…');
  });

  testWidgets('F2S-05: sin exito del padre no hay ✓ tras el gesto',
      (tester) async {
    var llamadas = 0;
    await tester.pumpWidget(_envolver(exito: false, alConfirmar: () => llamadas++));
    await tester.pumpAndSettle();
    await tester.drag(
        find.byKey(const ValueKey('deslizar-pulgar')), const Offset(400, 0));
    await tester.pumpAndSettle();
    expect(llamadas, 1);
    // Estado «confirmando»: rótulo del flujo, SIN check.
    expect(find.text('Liquidando…'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsNothing);
    // El padre confirma: ahora sí el ✓.
    await tester.pumpWidget(_envolver(exito: true, alConfirmar: () => llamadas++));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
  });
}

void _nada() {}
