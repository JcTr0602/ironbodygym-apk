/// 1.50 (B10b-07, MATIZADA) — en el modal del PIN de
/// acceso, Copiar y WhatsApp ya no son dos TextButton
/// pequeños pegados al «Cerrar» (que limpia el
/// portapapeles al salir): son botones de la casa en
/// su propia fila del contenido, y la fila de acciones
/// queda solo para cerrar.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/modal_pin_acceso.dart';

void main() {
  testWidgets('B10b-07: compartir en su fila, cerrar solo en acciones',
      (t) async {
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(
            onPressed: () =>
                mostrarModalPin(ctx, '1234', '58123456', 'Ana'),
            child: const Text('abrir'),
          ),
        ),
      ),
    ));
    await t.tap(find.text('abrir'));
    await t.pumpAndSettle();

    final copiar = find.widgetWithText(BotonSecundario, 'Copiar PIN');
    final wa = find.widgetWithText(BotonSecundario, 'WhatsApp');
    expect(copiar, findsOneWidget);
    expect(wa, findsOneWidget);
    // Botones de la casa: suelo de 48 medido.
    expect(t.getSize(copiar).height, greaterThanOrEqualTo(48));
    expect(t.getSize(wa).height, greaterThanOrEqualTo(48));
    // En su propia fila: ambos comparten la misma banda
    // vertical y quedan POR ENCIMA del botón de cerrar.
    expect(t.getCenter(copiar).dy, closeTo(t.getCenter(wa).dy, 1.5));
    final cerrar = find.widgetWithText(BotonPrimario, 'Ya lo envié (Cerrar)');
    expect(cerrar, findsOneWidget);
    expect(t.getCenter(copiar).dy, lessThan(t.getCenter(cerrar).dy));
    // Ya no queda ningún TextButton en el modal (el
    // finder se acota al diálogo: fuera está el «abrir»
    // del propio test).
    expect(
        find.descendant(
            of: find.byType(Dialog),
            matching: find.byType(TextButton)),
        findsNothing);
  });
}
