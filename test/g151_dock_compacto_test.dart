/// Gestión 1.51 · Punto n.º 40 del paquete de 41
/// (REABIERTO por Jc en campo, 2026-12-15 16:42): al
/// desplazar la pantalla principal más de 140 px, el
/// Dock se compactaba a la SOLA fila «Cobrar» (1.48
/// F3H-07) y el resto de funciones diarias (Servicio,
/// Pase, Inscribir y, en el dueño, Recogida, Suplemento
/// y Gasto) exigía volver arriba de 60 px — «poco
/// funcional» (Jc).
///
/// Contrato nuevo (forma S01-01 del pase S01 del
/// programa 20×20): el Dock COMPACTO conserva TODAS
/// sus acciones a un toque — las 4 comunes en una fila
/// y las 3 del dueño en una segunda —, cada pastilla
/// ≥48×48 dp a los anchos reales de su teléfono (360 y
/// 384 dp), con las mismas llaves y destinos del Dock
/// desplegado, y sin reventar la medición del
/// AnimatedSize que lo envuelve (FIX-BANCO 1.48: nada
/// de stretch, alturas intrínsecas o mínimas).
///
/// Discriminante: con el compacto viejo, a 360 dp solo
/// existe la llave dock-cobrar; este test exige las 7
/// (dueño) / 4 (entrenador) presentes, medidas y
/// tocables en modo compacto.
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

const _clavesEntrenador = [
  'dock-cobrar',
  'dock-servicio',
  'dock-pase',
  'dock-inscribir',
];

class _Contadores {
  final Map<String, int> toques = {};

  void Function() cuenta(String clave) =>
      () => toques[clave] = (toques[clave] ?? 0) + 1;
}

Future<void> _bombear(
  WidgetTester t, {
  required double ancho,
  required bool esDueno,
  required bool compacto,
  _Contadores? contadores,
  bool dentroAnimatedSize = false,
}) async {
  t.view.physicalSize = Size(ancho, 800);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  final c = contadores ?? _Contadores();
  final dock = DockMostrador(
    esDueno: esDueno,
    compacto: compacto,
    onCobrar: c.cuenta('dock-cobrar'),
    onServicio: c.cuenta('dock-servicio'),
    onPase: c.cuenta('dock-pase'),
    onInscribir: c.cuenta('dock-inscribir'),
    onSuplemento: c.cuenta('dock-suplemento'),
    onGasto: c.cuenta('dock-gasto'),
    onRecogida: c.cuenta('dock-recogida'),
  );
  await t.pumpWidget(MaterialApp(
    theme: AppTema.tacticoOscuro(),
    home: Scaffold(
      body: Column(children: [
        const Expanded(child: SizedBox()),
        if (dentroAnimatedSize)
          AnimatedSize(
            duration: AppMovimiento.media,
            curve: Curves.easeOutCubic,
            alignment: Alignment.bottomCenter,
            child: dock,
          )
        else
          dock,
      ]),
    ),
  ));
  await t.pump();
}

void _exigirSuelo(WidgetTester t, List<String> claves, double ancho) {
  for (final k in claves) {
    final finder = find.byKey(ValueKey(k));
    expect(finder, findsOneWidget,
        reason: 'en compacto, $k sigue presente a $ancho dp');
    final s = t.getSize(finder);
    expect(s.width, greaterThanOrEqualTo(48),
        reason: '$k mide ${s.width} dp de ancho a $ancho dp (suelo 48)');
    expect(s.height, greaterThanOrEqualTo(48),
        reason: '$k mide ${s.height} dp de alto a $ancho dp (suelo 48)');
  }
}

void main() {
  for (final ancho in [360.0, 384.0]) {
    testWidgets(
        'n.º 40: dueño COMPACTO a $ancho dp — las 7 acciones '
        'presentes y ≥48×48', (t) async {
      await _bombear(t, ancho: ancho, esDueno: true, compacto: true);
      _exigirSuelo(t, _clavesDueno, ancho);
      // Dos filas: las comunes arriba, las del dueño
      // debajo (Cobrar y Recogida NO comparten fila).
      final yCobrar = t.getTopLeft(find.byKey(const ValueKey('dock-cobrar'))).dy;
      final yServicio =
          t.getTopLeft(find.byKey(const ValueKey('dock-servicio'))).dy;
      final yRecogida =
          t.getTopLeft(find.byKey(const ValueKey('dock-recogida'))).dy;
      expect(yServicio, yCobrar,
          reason: 'Cobrar y Servicio comparten la fila de comunes');
      expect(yRecogida, greaterThan(yCobrar),
          reason: 'Recogida va en la segunda fila del dueño');
      expect(t.takeException(), isNull);
    });

    testWidgets(
        'n.º 40: entrenador COMPACTO a $ancho dp — las 4 acciones '
        'presentes y ≥48×48, en una sola fila', (t) async {
      await _bombear(t, ancho: ancho, esDueno: false, compacto: true);
      _exigirSuelo(t, _clavesEntrenador, ancho);
      final ys = _clavesEntrenador
          .map((k) => t.getTopLeft(find.byKey(ValueKey(k))).dy)
          .toSet();
      expect(ys.length, 1,
          reason: 'el compacto del entrenador es una sola fila');
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('n.º 40: en compacto, cada acción responde a UN toque '
      'con su destino de siempre', (t) async {
    final c = _Contadores();
    await _bombear(t,
        ancho: 360, esDueno: true, compacto: true, contadores: c);
    for (final k in _clavesDueno) {
      await t.tap(find.byKey(ValueKey(k)));
      await t.pump();
      expect(c.toques[k], 1, reason: '$k disparó su callback con un toque');
    }
    expect(t.takeException(), isNull);
  });

  testWidgets('n.º 40: el compacto dentro del AnimatedSize del '
      'Mostrador no revienta al medir (FIX-BANCO) ni al alternar',
      (t) async {
    await _bombear(t,
        ancho: 360,
        esDueno: true,
        compacto: true,
        dentroAnimatedSize: true);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull,
        reason: 'medir el compacto con alto sin límite no revienta');
    await _bombear(t,
        ancho: 360,
        esDueno: true,
        compacto: false,
        dentroAnimatedSize: true);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull,
        reason: 'al desplegarse dentro del AnimatedSize tampoco');
    _exigirSuelo(t, _clavesDueno, 360);
  });

  testWidgets('guardia: el Dock DESPLEGADO no cambia — las 7 del '
      'dueño en una sola fila a 360 dp', (t) async {
    await _bombear(t, ancho: 360, esDueno: true, compacto: false);
    final ys = _clavesDueno
        .map((k) => t.getTopLeft(find.byKey(ValueKey(k))).dy)
        .toSet();
    expect(ys.length, 1, reason: 'el desplegado sigue en una fila');
    expect(t.takeException(), isNull);
  });
}
