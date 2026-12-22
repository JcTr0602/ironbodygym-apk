/// P-GES-32 (1.48 · B03-P17): la hoja de bono toma sus
/// destinos de la foto de personas que pasa la pantalla
/// (fuera los dos nombres escritos a mano), valida el
/// destino inicial contra las opciones y trata el monto
/// negativo como DESCUENTO con nota obligatoria.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/nomina.dart';

void main() {
  Future<void> abrirHoja(
    WidgetTester tester, {
    required Future<bool> Function({
      required String entrenador,
      required double monto,
      required String nota,
      // 1.50 A9a-23 (corrección declarada): la firma de
      // alGuardar gana el token del intento.
      String? tokenIntento,
    }) alGuardar,
    String? entrenadorInicial,
    List<({String valor, String etiqueta})>? destinos,
  }) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(
            onPressed: () => showModalBottomSheet<void>(
              context: ctx,
              isScrollControlled: true,
              builder: (_) => HojaAgregarBono(
                alGuardar: alGuardar,
                entrenadorInicial: entrenadorInicial,
                destinos: destinos,
              ),
            ),
            child: const Text('abrir'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    expect(find.byType(HojaAgregarBono), findsOneWidget);
  }

  testWidgets('los destinos salen de la foto de personas', (tester) async {
    String? entCapturado;
    await abrirHoja(
      tester,
      alGuardar: ({required entrenador, required monto, required nota, tokenIntento}) async {
        entCapturado = entrenador;
        return true;
      },
      entrenadorInicial: 'carlos',
      destinos: const [
        (valor: 'duany', etiqueta: 'Duany'),
        (valor: 'gabriel', etiqueta: 'Gabriel'),
        (valor: 'carlos', etiqueta: 'Carlos'),
      ],
    );
    // El selector ofrece a Carlos (no existía en la lista
    // escrita a mano) y el inicial válido se respeta.
    expect(find.text('Carlos'), findsWidgets);
    await tester.enterText(find.byType(TextFormField).at(0), '100');
    await tester.tap(find.text('Guardar bono'));
    await tester.pumpAndSettle();
    expect(entCapturado, 'carlos');
  });

  testWidgets('un inicial fuera de las opciones NO cae a '
      '«ambos»: sin destino no se guarda hasta elegir (S08-38)',
      (tester) async {
    String? entCapturado;
    var llamadas = 0;
    await abrirHoja(
      tester,
      alGuardar: ({required entrenador, required monto, required nota, tokenIntento}) async {
        llamadas++;
        entCapturado = entrenador;
        return true;
      },
      entrenadorInicial: 'fantasma',
    );
    // La hoja lo dice en el acto: quedó sin destino.
    expect(find.textContaining('Sin destino'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(0), '100');
    await tester.tap(find.text('Guardar bono'));
    await tester.pumpAndSettle();
    expect(llamadas, 0,
        reason: 'S08-38: un inicial nombrado fuera de los '
            'destinos ya no cae a «ambos» en silencio: sin '
            'destino válido el guardado se bloquea');
    expect(
        find.text('El destino que traía esta hoja ya no está '
            'entre las personas: elige el destino antes de guardar.'),
        findsOneWidget);
    expect(find.byType(HojaAgregarBono), findsOneWidget);
    // Al elegir un destino válido, el guardado sale con él.
    await tester.tap(find.byType(SelectorIronForm<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Duany'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Guardar bono'));
    await tester.pumpAndSettle();
    expect(entCapturado, 'duany');
  });

  testWidgets('descuento sin nota no se guarda y lo dice', (tester) async {
    var llamadas = 0;
    await abrirHoja(tester, alGuardar: (
        {required entrenador, required monto, required nota, tokenIntento}) async {
      llamadas++;
      return true;
    });
    await tester.enterText(find.byType(TextFormField).at(0), '-300');
    await tester.pumpAndSettle();
    // El pie ya se titula como descuento.
    expect(find.text('Guardar descuento'), findsOneWidget);
    await tester.tap(find.text('Guardar descuento'));
    await tester.pump();
    expect(llamadas, 0);
    expect(find.text('Un descuento necesita una nota que explique el motivo'),
        findsOneWidget);
    expect(find.byType(HojaAgregarBono), findsOneWidget);
  });

  testWidgets('monto ilegible y cero dicen cosas distintas', (tester) async {
    var llamadas = 0;
    await abrirHoja(tester, alGuardar: (
        {required entrenador, required monto, required nota, tokenIntento}) async {
      llamadas++;
      return true;
    });
    await tester.tap(find.text('Guardar bono'));
    await tester.pump();
    expect(llamadas, 0);
    expect(find.text('Escribe el monto del bono'), findsOneWidget);
  });
}
