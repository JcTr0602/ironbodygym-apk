// 1.44 (R-1, auditoría de toques): la variante `accion:`
// de los botones de la casa es dueña de su vuelo —
// mientras la acción async corre, el botón se pinta
// cargando y un segundo toque NO entra.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';

Widget _envolver(Widget hijo) => MaterialApp(
      home: Scaffold(body: Center(child: hijo)),
    );

void main() {
  testWidgets('BotonPrimario con accion: un solo vuelo aunque '
      'se toque dos veces', (tester) async {
    final puerta = Completer<void>();
    var llamadas = 0;
    await tester.pumpWidget(_envolver(BotonPrimario(
      texto: 'Guardar',
      accion: () async {
        llamadas++;
        await puerta.future;
      },
    )));
    await tester.tap(find.text('Guardar'));
    await tester.pump();
    expect(llamadas, 1);
    expect(find.text('Procesando…'), findsOneWidget);
    // Segundo toque con el vuelo en curso: el botón está
    // deshabilitado; ni siquiera llega al callback.
    await tester.tap(find.byType(ElevatedButton), warnIfMissed: false);
    await tester.pump();
    expect(llamadas, 1);
    puerta.complete();
    await tester.pumpAndSettle();
    expect(find.text('Guardar'), findsOneWidget);
    // Liberado el vuelo, vuelve a aceptar toques.
    await tester.tap(find.text('Guardar'));
    await tester.pump();
    expect(llamadas, 2);
  });

  testWidgets('BotonSecundario y BotonPeligro con accion: '
      'también dueños de su vuelo', (tester) async {
    final puerta = Completer<void>();
    var llamadas = 0;
    Future<void> accion() async {
      llamadas++;
      await puerta.future;
    }

    await tester.pumpWidget(_envolver(Column(children: [
      BotonSecundario(texto: 'Revisar', accion: accion),
      BotonPeligro(texto: 'Borrar', accion: accion),
    ])));
    await tester.tap(find.text('Revisar'));
    await tester.pump();
    await tester.tap(find.text('Borrar'));
    await tester.pump();
    expect(llamadas, 2);
    expect(find.text('Procesando…'), findsNWidgets(2));
    puerta.complete();
    await tester.pumpAndSettle();
    expect(find.text('Revisar'), findsOneWidget);
    expect(find.text('Borrar'), findsOneWidget);
  });

  testWidgets('sin accion, onPressed sigue mandando como antes',
      (tester) async {
    var toques = 0;
    await tester.pumpWidget(_envolver(BotonPrimario(
      texto: 'Normal',
      onPressed: () => toques++,
    )));
    await tester.tap(find.text('Normal'));
    await tester.pump();
    expect(toques, 1);
  });
}
