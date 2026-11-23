/// JORNADA 1.37 · Bloque B — S-10: principal rediseñada.
///
/// Guion (GUIONES.md S-10), sobre la cáscara ENSAMBLADA
/// HomeScreen, viewport 420×800:
/// - Dueño: el Buzón es tarjeta PROPIA (key `hoy-buzon`, fuera
///   de «Requiere tu acción»); el Dock trae los 6 botones con
///   etiquetas COMPLETAS (nada de «Suplem.»); lo «Por recoger»
///   vive en su módulo propio de la Zona 1 (key
///   `hoy-por-recoger`) con la cifra protagonista; las filas en
///   cero no aparecen (sin pendiente, el módulo no existe).
///   (La redacción «2000 por recoger» con la cifra primero era
///   la voz de la 1.37/1.38; la principal nueva de la 1.39 —
///   decisión de Jc 2026-11-22 — la presenta como módulo
///   rótulo + cifra, como el resto del mosaico de dinero.)
/// - Entrenador: «Mi Turno Hoy» OCULTA en cero (turno de hoy
///   cerrado y todas las cifras en cero).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/home.dart';

import 'jornada_ayudas.dart';

String _iso(DateTime d) => isoHabana(d).substring(0, 10);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'S-10 dueño · Buzón tarjeta propia, Dock de 6 etiquetas '
      'completas y «Por recoger» en su módulo con la cifra',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      // Un pago en efectivo de Gabriel hoy: hay 2000 por recoger.
      await LocalDb.instance.upsertMirror('pagos_diarios', 1, {
        'fecha': hoyHabanaIso(),
        'total': 2000,
        'metodo': 'efectivo',
        'registrado_por': 1403501391,
        'registrado_por_nombre': 'Gabriel',
      }, 9000);
      // Una reserva SOLICITADA: el Buzón solo existe como
      // tarjeta si hay algo por responder (hayBuzon) — en
      // cero no se pinta, como manda la regla de la casa.
      await LocalDb.instance.upsertMirror('reservas', 1, {
        'id': 1,
        'estado': 'solicitada',
        'cliente_id': 20,
        'cliente_nombre': 'Cliente Reserva',
      }, 9000);
    });
    await jornadaMontarHome(tester);

    // Buzón: tarjeta propia con su clave, presente en la principal.
    await jornadaEsperar(tester, find.byKey(const ValueKey('hoy-buzon')));
    expect(find.byKey(const ValueKey('hoy-buzon')), findsOneWidget,
        reason: 'Buzón B: tarjeta propia, no fundida en la acción');

    // «Por recoger»: módulo propio de la Zona 1 con
    // su rótulo y la cifra protagonista (1.39).
    await jornadaEsperar(
        tester, find.byKey(const ValueKey('hoy-por-recoger')));
    expect(find.byKey(const ValueKey('hoy-por-recoger')),
        findsOneWidget);
    expect(find.text('Por recoger'), findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('hoy-por-recoger')),
            matching: find.text('2.000 CUP')),
        findsOneWidget,
        reason: 'la cifra del pendiente se lee entera '
            'en su módulo (la misma cifra vive también '
            'en la fila de arqueo de la bandeja: por eso '
            'se busca DENTRO del módulo). La forma '
            '«2.000» es el formato de la casa de G-E-01 '
            '(miles con punto, en fmtMonto desde la '
            '1.39): la expectativa original «2000 CUP» '
            'quedó escrita contra el fmtMonto anterior '
            'a la integración de ge-textos (re-fijada '
            'en el cierre de la integración, como GC-06)');

    // Dock del dueño: las 6 etiquetas completas, sin recortes.
    for (final etiqueta in [
      'Cobrar',
      'Servicio',
      'Pase',
      'Inscribir',
      'Suplemento',
      'Gasto',
    ]) {
      expect(find.text(etiqueta), findsWidgets,
          reason: 'etiqueta completa del Dock: $etiqueta');
    }
    expect(find.text('Suplem.'), findsNothing,
        reason: 'Dock A: nada de etiquetas recortadas');
    expect(tester.takeException(), isNull);
    await jornadaCerrarCascara(tester);
  });

  testWidgets(
      'S-10 dueño en cero · ni «por recoger» ni el Buzón aparecen',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await jornadaMontarHome(tester);
    await jornadaDrenar(tester, vueltas: 10);
    expect(find.byKey(const ValueKey('hoy-por-recoger')),
        findsNothing,
        reason: 'regla de la casa: el módulo en cero '
            'no aparece');
    expect(find.text('Por recoger'), findsNothing);
    expect(find.byKey(const ValueKey('hoy-buzon')), findsNothing,
        reason: 'sin nada por responder, el Buzón no ocupa '
            'tarjeta (hayBuzon=false)');
    await jornadaCerrarCascara(tester);
  });

  testWidgets(
      'S-10 entrenador · «Mi Turno Hoy» oculto en cero',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionEntrenador(tester);
    await tester.runAsync(() async {
      // Turno de hoy ya CERRADO y ninguna cifra: el cero exacto
      // de la regla (sin turno, la tarjeta quedaría por el
      // «Abrir turno» — eso hay que atenderlo). El turno vive
      // en la tabla LOCAL `turnos` (fecha_turno/turno/
      // telegram_id/estado), que es la que lee turnoVisible().
      final hoy = _iso(ahoraHabana());
      final d = await LocalDb.instance.db;
      await d.insert('turnos', {
        'turno_id': 'turno-jornada-b',
        'fecha_turno': hoy,
        'turno': 'manana',
        'hora_apertura': '08:00',
        'hora_cierre': '12:00',
        'telegram_id': 1403501391,
        'estado': 'cerrado',
      });
    });
    await jornadaMontarHome(tester);
    await jornadaDrenar(tester, vueltas: 8);
    expect(find.text('Mi Turno Hoy'), findsNothing,
        reason: 'en cero, la tarjeta del entrenador no aparece');
    expect(find.byKey(const ValueKey('hoy-entrenador-cero')),
        findsWidgets,
        reason: 'en su lugar, el estado cero con su puerta');
    await jornadaCerrarCascara(tester);
  });
}
