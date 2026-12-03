/// YUNQUE 1.42 → 1.43 · E-02: el Dock del dueño (7 acciones)
/// cumple el suelo táctil de la casa: cada acción mide
/// ≥48 dp de ANCHO en los anchos reales de teléfono
/// (360 y 412 dp). Antes del arreglo, con el reparto de
/// flex por largo de etiqueta (total 41), a 360 dp quedaban
/// Pase ≈31, Cobrar/Gasto ≈39 y Servicio/Inscribir ≈47;
/// a 412 dp seguían bajo 48 Pase y Cobrar/Gasto.
///
/// Diseño aplicado (medido con la Barlow real: las 7
/// etiquetas suman 241,5 dp, la mayor «Suplemento» 51,7):
/// flex IGUALADO en las 7 + huecos entre pastillas de 2 dp
/// + acolchado horizontal exterior de 4 dp + acolchado
/// horizontal interior de 2 dp. Presupuesto a 360:
/// 360 − 8 (exterior) − 12 (6 huecos) = 340 → 48,6 dp por
/// acción; a 412: 392/7 = 56 dp. Una sola fila: dos filas
/// duplicaban el alto del Dock (≈54 → ≈116 dp) y la fila
/// desplazable escondía acciones fuera de pantalla.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/marco.dart';

const _clavesDueno = [
  'dock-cobrar',
  'dock-recogida',
  'dock-servicio',
  'dock-pase',
  'dock-inscribir',
  'dock-suplemento',
  'dock-gasto',
];

Future<void> _bombear(
  WidgetTester t, {
  required double ancho,
  required double alto,
  required bool esDueno,
}) async {
  t.view.physicalSize = Size(ancho, alto);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: AppTema.tacticoOscuro(),
    home: Scaffold(
      body: Column(children: [
        DockMostrador(
          esDueno: esDueno,
          onCobrar: () {},
          onServicio: () {},
          onPase: () {},
          onInscribir: () {},
          onSuplemento: () {},
          onGasto: () {},
          onRecogida: () {},
        ),
      ]),
    ),
  ));
  await t.pump();
}

void main() {
  testWidgets('E-02: dueño a 360×640 — las 7 acciones ≥48 dp de ancho',
      (t) async {
    await _bombear(t, ancho: 360, alto: 640, esDueno: true);
    for (final k in _clavesDueno) {
      final w = t.getSize(find.byKey(ValueKey(k))).width;
      expect(w, greaterThanOrEqualTo(48),
          reason: '$k mide $w dp a 360 dp de ancho');
    }
    expect(t.takeException(), isNull);
  });

  testWidgets('E-02: dueño a 412×915 — las 7 acciones ≥48 dp de ancho',
      (t) async {
    await _bombear(t, ancho: 412, alto: 915, esDueno: true);
    for (final k in _clavesDueno) {
      final w = t.getSize(find.byKey(ValueKey(k))).width;
      expect(w, greaterThanOrEqualTo(48),
          reason: '$k mide $w dp a 412 dp de ancho');
    }
    expect(t.takeException(), isNull);
  });

  testWidgets('E-02: entrenador (4 acciones) sigue ≥48 dp a 360 dp',
      (t) async {
    await _bombear(t, ancho: 360, alto: 640, esDueno: false);
    for (final k in [
      'dock-cobrar',
      'dock-servicio',
      'dock-pase',
      'dock-inscribir',
    ]) {
      final w = t.getSize(find.byKey(ValueKey(k))).width;
      expect(w, greaterThanOrEqualTo(48),
          reason: '$k (entrenador) mide $w dp a 360 dp');
    }
    expect(find.byKey(const ValueKey('dock-recogida')), findsNothing);
    expect(t.takeException(), isNull);
  });
}
