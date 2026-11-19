/// 1.36 (136-1082, decisión de Jc 2026-11-18): la tarjeta
/// del entrenador «Mi Turno Hoy» se OCULTA cuando no hay
/// nada que atender — la regla de la casa «en cero no
/// aparece» (2026-11-14), como ya manda en la Zona 1 del
/// dueño. Contrato que fijan estos tests:
///
/// 1. Turno de hoy CERRADO y todas las cifras en cero
///    (cobrado hoy, a entregar CUP/USD, pagaron el mes)
///    → la sección no existe: ni la tarjeta ni su clave
///    «hoy-finanzas», ni siquiera como hueco.
/// 2. Turno de hoy ABIERTO (aunque aún no haya cobrado
///    nada) → la tarjeta se pinta: cerrarlo es lo que
///    hay que atender.
/// 3. SIN turno registrado hoy → la tarjeta se pinta con
///    su «Abrir turno»: abrirlo es lo que hay que
///    atender al empezar el día.
///
/// Arnés: el de la Jornada (jornada_ayudas.dart) — la
/// cáscara real con drenajes de E/S real. El arnés
/// ligero de home_a_entregar_127 no asienta la Home del
/// entrenador bajo contención (su test del entrenador
/// falla igual sobre el tip prístino a2f6840, contraste
/// corrido en este carril: es el artefacto de arnés que
/// la reconciliación ya adjudicó al clúster de Home).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';

import 'jornada_ayudas.dart';

/// Siembra el turno de hoy de Duany (969869611) en la
/// tabla local, en el estado pedido. La franja da
/// igual: turnoVisible cae a «el último turno del día»
/// si la franja del instante no casa. Va en runAsync:
/// es E/S FFI real y bajo FakeAsync no resuelve.
Future<void> _sembrarTurnoHoy(WidgetTester tester, String estado) async {
  await tester.runAsync(() async {
    final db = await LocalDb.instance.db;
    final hoy = hoyHabanaIso();
    await db.insert('turnos', {
      'turno_id': 'test-1082-$estado',
      'fecha_turno': hoy,
      'turno': 'manana',
      'hora_apertura': '${hoy}T07:00:00.000',
      'hora_cierre':
          estado.startsWith('cerrado') ? '${hoy}T12:00:00.000' : null,
      'telegram_id': 969869611,
      'estado': estado,
      'tiene_incidencias': 0,
      'turno_id_reconciliado': 0,
    });
  });
}

void main() {
  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      '136-1082 · turno cerrado y todo en cero: la tarjeta '
      '«Mi Turno Hoy» no existe', (tester) async {
    await jornadaPreparar(tester);
    await _sembrarTurnoHoy(tester, 'cerrado_sincronizado');
    await jornadaSesionDuany(tester);
    await jornadaMontarHome(tester);

    // Control positivo: la cáscara montó y es la del
    // entrenador (el botón de personalizar de la línea
    // de contexto y el Dock con «Cobrar» están).
    expect(find.byKey(const ValueKey('mostrador-personalizar')),
        findsOneWidget);
    expect(find.text('Cobrar'), findsWidgets);
    // Ni revelando la lista entera aparece la sección:
    // no ocupa tarjeta ni deja hueco.
    for (var i = 0; i < 4; i++) {
      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await jornadaDrenar(tester, vueltas: 2);
    }
    expect(find.text('Mi Turno Hoy'), findsNothing);
    expect(find.byKey(const ValueKey('hoy-finanzas')), findsNothing);
    expect(find.text('Cobrado hoy'), findsNothing);
    await jornadaCerrarCascara(tester);
  });

  testWidgets(
      '136-1082 · turno ABIERTO sin cobrar aún: la tarjeta '
      'se pinta (cerrarlo es lo que hay que atender)',
      (tester) async {
    await jornadaPreparar(tester);
    await _sembrarTurnoHoy(tester, 'abierto_sincronizado');
    await jornadaSesionDuany(tester);
    await jornadaMontarHome(tester);

    await jornadaEsperar(tester, find.text('Mi Turno Hoy'));
    expect(find.text('Mi Turno Hoy'), findsOneWidget);
    expect(find.byKey(const ValueKey('hoy-finanzas')), findsOneWidget);
    await jornadaCerrarCascara(tester);
  });

  testWidgets(
      '136-1082 · sin turno hoy: la tarjeta se pinta con '
      '«Abrir turno» (abrirlo es lo que hay que atender)',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDuany(tester);
    await jornadaMontarHome(tester);

    await jornadaEsperar(tester, find.text('Mi Turno Hoy'));
    expect(find.text('Mi Turno Hoy'), findsOneWidget);
    expect(find.text('Abrir turno'), findsOneWidget);
    await jornadaCerrarCascara(tester);
  });
}
