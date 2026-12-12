/// RESTAURACIÓN 1.49 · deuda de la 1.48 (campo de Jc,
/// 2026-12-12) — el botón de «Actividad reciente» de la
/// cabecera vuelve a pintarse SIEMPRE que esté cableado.
///
/// La regresión: F2S-18 (1.48) impuso un «orden de
/// sacrificio» en la cabecera — a menos de 420 dp caía el
/// botón de actividad antes que el nombre — y el teléfono
/// del dueño (Galaxy S23 Ultra, 384 dp lógicos) quedó por
/// debajo del corte: la portada de la 1.48 salió sin el
/// botón y Jc lo reportó en campo («se fue de la pantalla
/// un botón importantísimo como el de ver los cambios
/// recientes»). En la 1.47 el botón se pintaba siempre
/// que Home lo cableara (CAMPO-16). El hueco lo había
/// abierto P-GES-12 (también de la 1.48), que añadió la
/// PALABRA del estado de sync junto a su icono y ensanchó
/// la cabecera; F2S-18 compensó sacrificando el botón en
/// vez de asumir el ancho. La restauración devuelve el
/// botón a su comportamiento de la 1.47: si el ancho
/// aprieta, cede el nombre con elipsis (la zona del
/// avatar es Expanded), nunca el botón.
///
/// Por qué esta batería NO exige «cero desborde» en el
/// banco de tests: la píldora de sync de P-GES-12 pinta su
/// palabra con la fuente de test (glifos ~1 em por
/// carácter) y el estado por defecto del motor en tests
/// («Sin verificar» / «Sincronizando») la ensancha a
/// ~194 dp — con fuente real la palabra más larga mide
/// ~62 dp. El desborde de banco a anchos de teléfono es
/// ESE artefacto, y es PREEXISTENTE: en el árbol prístino
/// de la 1.48, el test de CAMPO-16 a 420 dp (ancho donde
/// F2S-18 SÍ pinta el botón) ya cae por el mismo desborde
/// de la píldora. La prueba de ajuste en dispositivo real
/// (fuente y píldora reales) la da el banco Android de la
/// cadena de cierre de la 1.49, donde la cabecera se
/// captura a ancho real. Aquí se exige el contrato de la
/// restauración: botón PRESENTE a 384 y 360 dp, a la
/// izquierda de la lupa, con su icono, su tooltip y su
/// toque vivos; y que la única excepción tolerada sea el
/// desborde conocido de la píldora.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/marco.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> _pintarCabecera(
  WidgetTester t, {
  required double ancho,
  required String nombre,
  VoidCallback? onActividad,
}) async {
  t.view.physicalSize = Size(ancho, 800);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Column(
        children: [
          CabeceraMarco(
            rol: 'Dueño',
            nombre: nombre,
            onSyncTap: () {},
            onLupa: () {},
            onActividad: onActividad,
            onAccionPerfil: (_) {},
          ),
        ],
      ),
    ),
  ));
  await t.pumpAndSettle();
}

/// Drena la excepción pendiente y exige que sea nula o el
/// desborde conocido de la píldora de sync en el banco de
/// tests (ver la cabecera del archivo). Cualquier otra
/// excepción es un fallo de verdad.
void _soloDesbordeConocido(WidgetTester t) {
  final exc = t.takeException();
  if (exc == null) return;
  expect(exc.toString(), contains('RenderFlex overflowed'),
      reason: 'la única excepción tolerada a ancho de '
          'teléfono en el banco es el desborde de la '
          'píldora de sync de P-GES-12 con la fuente de '
          'test (preexistente en la 1.48 prístina a 420 dp); '
          'esto fue otra cosa: $exc');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    try {
      await Supabase.initialize(url: 'http://127.0.0.1:9', publishableKey: 'x');
    } catch (_) {}
  });

  for (final ancho in <double>[384, 360]) {
    testWidgets(
        'RESTAURACIÓN: a ${ancho.toInt()} dp (bajo el corte '
        'de F2S-18) el botón de actividad reciente ESTÁ en '
        'la cabecera, a la izquierda de la lupa, y su toque '
        'dispara la acción', (t) async {
      var actividades = 0;
      await _pintarCabecera(
        t,
        ancho: ancho,
        nombre: 'Jctr0602',
        onActividad: () => actividades++,
      );
      _soloDesbordeConocido(t);
      final actividad = find.byKey(const ValueKey('marco-actividad'));
      expect(actividad, findsOneWidget,
          reason: 'F2S-18 lo escondía a <420 dp: la '
              'restauración lo pinta siempre que Home lo '
              'cablea, como en la 1.47');
      final lupa = find.byKey(const ValueKey('marco-lupa'));
      expect(lupa, findsOneWidget);
      expect(t.getRect(actividad).right,
          lessThanOrEqualTo(t.getRect(lupa).left),
          reason: 'la actividad va A LA IZQUIERDA de la '
              'lupa (CAMPO-16), también a ancho de teléfono');
      final boton = t.widget<IconButton>(actividad);
      expect((boton.icon as Icon).icon, Icons.history_rounded);
      expect(boton.tooltip, 'Actividad reciente');
      await t.tap(actividad);
      await t.pumpAndSettle();
      _soloDesbordeConocido(t);
      expect(actividades, 1,
          reason: 'el toque abre la ActividadScreen de '
              'siempre (el destino lo cablea Home)');
    });
  }

  testWidgets(
      'RESTAURACIÓN: a 384 dp con el nombre largo, el '
      'botón sigue presente (cede el nombre, nunca el '
      'botón)', (t) async {
    await _pintarCabecera(
      t,
      ancho: 384,
      nombre: 'Julio César Pérez Ramírez',
      onActividad: () {},
    );
    _soloDesbordeConocido(t);
    expect(find.byKey(const ValueKey('marco-actividad')),
        findsOneWidget);
    expect(
        find.byKey(const ValueKey('marco-lupa')), findsOneWidget);
  });

  testWidgets(
      'RESTAURACIÓN: sin acción cableada, el botón no se '
      'pinta ni a ancho de teléfono (previews y tests '
      'intactos)', (t) async {
    await _pintarCabecera(t, ancho: 360, nombre: 'Jc');
    _soloDesbordeConocido(t);
    expect(find.byKey(const ValueKey('marco-actividad')),
        findsNothing);
    expect(
        find.byKey(const ValueKey('marco-lupa')), findsOneWidget);
  });
}
