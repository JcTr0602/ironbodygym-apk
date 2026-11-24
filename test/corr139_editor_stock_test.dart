/// Carril corr139-tienda · Nº79 (G4-02): al editar un
/// suplemento el stock es de solo lectura (fuera de la op de
/// edición); al crear sí se teclea (inventario inicial).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/suplementos.dart';

import 'jornada_ayudas.dart';

Finder _campoStock(String etiqueta) => find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == etiqueta,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets('al EDITAR, el campo Stock es de solo lectura',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(
      home: EditarSuplementoScreen(suplemento: {
        'id': 7,
        'nombre': 'Proteína del gimnasio',
        'descripcion': '',
        'precio_oficial': 3000.0,
        'moneda': 'CUP',
        'stock': 5,
        'activo': 1,
      }),
    ));
    await jornadaDrenar(tester, vueltas: 8);
    final campo = _campoStock('Stock (solo lectura)');
    // El campo vive bajo el pliegue en la lista del editor:
    // se desplaza hasta él (si no, ni se construye).
    await tester.scrollUntilVisible(campo, 200,
        scrollable: find.byType(Scrollable).first);
    await jornadaDrenar(tester, vueltas: 4);
    expect(campo, findsOneWidget);
    final widget = tester.widget<TextField>(campo);
    expect(widget.readOnly, isTrue,
        reason: 'el stock no se toca al editar: se ajusta por '
            '«Ajustar stock», con motivo');
    expect(widget.controller?.text, '5',
        reason: 'el stock actual se MUESTRA, no se oculta');
    expect(tester.takeException(), isNull);
  });

  testWidgets('al CREAR, el campo Stock sí se puede teclear',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(
      home: EditarSuplementoScreen(),
    ));
    await jornadaDrenar(tester, vueltas: 8);
    final campo = _campoStock('Stock');
    await tester.scrollUntilVisible(campo, 200,
        scrollable: find.byType(Scrollable).first);
    await jornadaDrenar(tester, vueltas: 4);
    expect(campo, findsOneWidget);
    expect(tester.widget<TextField>(campo).readOnly, isFalse);
    expect(tester.takeException(), isNull);
  });
}
