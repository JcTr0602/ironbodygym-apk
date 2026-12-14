/// 1.50 (B10b-08, MATIZADA) — «Quitar PIN» ya no
/// comparte la fila de acciones con Cancelar y
/// Guardar: vive en su propia zona, a lo ancho al pie
/// del formulario. El cortafuegos (segunda confirmación
/// en peligro, F2D-35) no se toca: tocarlo sigue sin
/// quitar nada hasta confirmar.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/dialogo_pin.dart';

void main() {
  Future<void> montar(WidgetTester t,
      {required void Function() alQuitar}) async {
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: DialogoConfigurarPin(
          tienePin: true,
          verificarActual: (_) async => true,
          quitarPinActual: () async => alQuitar(),
        ),
      ),
    ));
    await t.pumpAndSettle();
  }

  testWidgets('B10b-08: Quitar PIN va a lo ancho y sobre la fila de acciones',
      (t) async {
    var quitado = false;
    await montar(t, alQuitar: () => quitado = true);
    final quitar = find.widgetWithText(BotonPeligro, 'Quitar PIN');
    expect(quitar, findsOneWidget);
    final cancelar = find.text('Cancelar');
    expect(cancelar, findsOneWidget);
    final rectQuitar = t.getRect(quitar);
    final rectCancelar = t.getRect(cancelar);
    // Propia zona: termina ANTES de que empiece la fila
    // de acciones, y a lo ancho del contenido (no un
    // botón compacto de fila).
    expect(rectQuitar.bottom, lessThanOrEqualTo(rectCancelar.top));
    expect(rectQuitar.width, greaterThan(300));
    // El cortafuegos sigue: tocarlo abre la confirmación
    // en peligro y aún no se ha quitado nada. (Sin
    // pumpAndSettle: mientras confirma, el diálogo de
    // detrás muestra su spinner de «Comprobando…» — es
    // su congelación deliberada, no un atasco.)
    await t.tap(quitar);
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.textContaining('Se quitará el PIN de este teléfono'),
        findsOneWidget);
    expect(quitado, isFalse);
  });
}
