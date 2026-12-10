/// Gestión 1.48 · F3B-09 — Venta rápida de servicios:
/// orden de decisión y revisión-recibo única.
///
/// Contrato nuevo (ADJ_F3_AREA §2): el diálogo de venta
/// decide en orden producto → cliente → cantidad, con el
/// TOTAL pegado al stepper de cantidad; el primario del
/// formulario es «Revisar» y la confirmación («Cobrar»)
/// vive en una revisión con la misma anatomía de recibo
/// que la hoja de cierre; al confirmar, la venta cierra
/// con su hoja de recibo y «Listo» primario.
///
/// Arnés: el de la Jornada 1 (BD ffi real, sesión del
/// dueño, pomo principal propio con saldo).
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/servicios.dart';

import 'jornada_ayudas.dart';

const _tidDueno = 735772141;
const _tidGabriel = 1403501391;

Future<void> _sembrarBase(WidgetTester tester) async {
  await tester.runAsync(() async {
    final db = await LocalDb.instance.db;
    final ahora = ahoraHabana();
    await db.insert('turnos', {
      'turno_id': 'turno-f3b09-dueno',
      'fecha_turno': hoyHabanaIso(),
      'turno': ahora.hour >= 12 ? 'tarde' : 'mañana',
      'hora_apertura': isoHabana(ahora),
      'hora_cierre': null,
      'telegram_id': _tidDueno,
      'estado': 'abierto_local',
      'cubre_a': null,
    });
    await LocalDb.instance.upsertMirror('suplementos', 5, {
      'id': 5,
      'nombre': 'Pre-entreno F3B09',
      'precio': 2500,
      'stock': 4,
    }, 1);
    await LocalDb.instance.upsertMirror('servicio_pomos', 8, {
      'id': 8,
      'activo': 1,
      'titular_telegram_id': _tidDueno,
      'es_principal': 1,
      'dosis_asignadas': 20,
      'dosis_repartidas': 0,
      'suplemento_id': 5,
    }, 1);
    await LocalDb.instance.upsertMirror('servicio_agua_movimientos', 1, {
      'id': 1,
      'tipo': 'entrada',
      'cantidad': 10,
      'costo_unitario': 100,
    }, 1);
    await LocalDb.instance.setAjustes({'servicio_precio_agua': 300});
    await LocalDb.instance.setMeta(
        'usuarios_apk',
        jsonEncode([
          {'telegram_id': _tidGabriel, 'nombre': 'Gabriel'},
          {'telegram_id': _tidDueno, 'nombre': 'Jc'},
        ]));
  });
}

Widget _hostServicios() {
  return MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                    builder: (_) => const ServiciosScreen())),
            child: const Text('abrir'),
          ),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'F3B-09: orden cliente→cantidad con total al stepper, '
      'revisión-recibo y hoja de cierre con Listo',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await _sembrarBase(tester);
    jornadaViewport(tester);
    final toques = ContadorToques();

    await tester.pumpWidget(_hostServicios());
    await toques.tap(tester, find.text('abrir'));
    await jornadaDrenar(tester, vueltas: 6);
    await jornadaEsperar(tester, find.text('Dosis'));

    await toques.tap(tester, find.text('Dosis'));
    // Fase de formulario: el primario es «Revisar», no
    // «Cobrar» — nadie cobra sin pasar por la revisión.
    await jornadaEsperar(tester, find.text('Revisar'));
    expect(find.text('Cobrar'), findsNothing,
        reason: 'en el formulario aún no se cobra');

    // Orden de decisión: el campo de cliente va ANTES
    // que el stepper de cantidad con su total.
    final yCliente = tester
        .getTopLeft(find.textContaining('Cliente: sin identificar'))
        .dy;
    final yTotal = tester.getTopLeft(find.textContaining('= ')).dy;
    expect(yCliente < yTotal, isTrue,
        reason: 'cliente primero, cantidad con total después');

    // El total vive pegado al stepper: subir a 2 dosis lo
    // mueve en la misma fila (600 × 2 = 1.200).
    await tester.tap(find.byIcon(Icons.add_circle_outline_rounded));
    await tester.pump();
    expect(find.text('= 1.200 CUP'), findsOneWidget,
        reason: 'el total junto al stepper sigue a la cantidad');

    // Revisión: la misma anatomía de recibo.
    await tester.ensureVisible(find.text('Revisar'));
    await toques.tap(tester, find.text('Revisar'));
    await jornadaEsperar(tester, find.text('Revisar la venta'));
    expect(find.text('Producto'), findsOneWidget);
    expect(find.text('Cliente'), findsOneWidget);
    expect(find.text('Total'), findsOneWidget);
    expect(find.text('1.200 CUP'), findsOneWidget,
        reason: 'el total héroe de la revisión');

    // Confirmar desde la revisión → hoja de cierre.
    await toques.tap(tester, find.text('Cobrar'));
    await jornadaEsperar(tester, find.text('Venta registrada'));
    expect(find.text('Listo'), findsOneWidget,
        reason: 'la hoja de cierre manda con «Listo» primario');
    await toques.tap(tester, find.text('Listo'));
    await jornadaDrenar(tester, vueltas: 6);

    final ops = await jornadaOpsTodas('venta_servicio');
    expect(ops, isNotEmpty,
        reason: 'la venta confirmada encola su(s) op(s)');
    var dosisTotal = 0;
    for (final op in ops) {
      final payload = jornadaPayloadDe(op);
      expect(payload['tipo'], 'dosis_sin_agua');
      dosisTotal += (payload['cantidad'] as num?)?.toInt() ?? 1;
    }
    expect(dosisTotal, 2,
        reason: 'las ops encoladas suman las 2 dosis vendidas');

    Navigator.of(tester.element(find.byType(ServiciosScreen))).pop();
    await jornadaDrenar(tester, vueltas: 4);
    await jornadaCerrarCascara(tester);
  });
}
