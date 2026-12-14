/// 1.50 (B9b-08, MATIZADA; fusión con B9a-07) — las
/// acciones de los diálogos de dinero son los botones de
/// la casa (una sola receta): el Paso 1 del cobro, el
/// gasto (guardar y anular) y la confirmación de
/// inscripción dejan los TextButton/ElevatedButton con
/// receta propia.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/dialogo_confirmar_inscripcion.dart';
import 'package:ironbody_gym/ui/dialogo_gasto.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('B9b-08: inscripción con botones de la casa',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        body: DialogoConfirmarInscripcion(
          nombre: 'Ana Pérez',
          periodoEtiqueta: 'Mensualidad',
          montoTxt: '2 000 CUP',
          metodoPago: 'efectivo',
          validoHastaTxt: '13/01/2027',
        ),
      ),
    ));
    await tester.pump();
    expect(find.widgetWithText(BotonPrimario, 'Confirmar'),
        findsOneWidget);
    expect(find.widgetWithText(BotonSecundario, 'Cancelar'),
        findsOneWidget);
    expect(find.byType(TextButton), findsNothing);
  });

  testWidgets('B9b-08: gasto con botones de la casa',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(body: DialogoAgregarGasto()),
    ));
    await tester.pump();
    expect(find.widgetWithText(BotonPrimario, 'Guardar'),
        findsOneWidget);
    expect(find.widgetWithText(BotonSecundario, 'Cancelar'),
        findsOneWidget);
    expect(find.byType(TextButton), findsNothing);
  });
}
