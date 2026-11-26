/// Y4 · X4-02 (MEDIA, E-16): «Agregar pago» solo incorporaba
/// de la cola las ops `pago_mensual`. Una inscripción cobrada
/// hoy y aún sin sincronizar no aparecía ni sumaba en Pago,
/// mientras Mi Día sí la contaba vía cobradoHoyPorMetodo
/// (que valora inscribir / inscripcion_venta_suplemento con
/// montoCobradoCupOp). El día no cuadraba entre pantallas
/// hasta que la op sincronizaba.
///
/// Lo que se fija:
/// - Pago incorpora también las ops de inscripción cobradas
///   hoy (mismo criterio de día y de método que
///   cobradoHoyPorMetodo: fecha del payload con fallback a
///   creada_ts por fechaNegocioHabana; método en
///   `metodo_pago`), valoradas con montoCobradoCupOp.
/// - Sin doble conteo: si la op ya bajó al espejo (su
///   op_uuid ya está en un pago del día), la cola no la
///   vuelve a sumar (disciplina espejo+cola B-03).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/pago.dart';

import 'jornada_ayudas.dart';

Future<void> _montarPago(WidgetTester tester) async {
  await tester.pumpWidget(MaterialApp(
    theme: ThemeData(fontFamily: 'Roboto'),
    home: const PagoScreen(),
  ));
  await jornadaEsperar(tester, find.text('Cobrado hoy'));
}

void main() {
  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'inscripción e inscripción+venta en cola: aparecen y '
      'suman en Pago, por su método', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    jornadaViewport(tester);
    final hoy = hoyHabanaIso();
    await tester.runAsync(() async {
      await LocalDb.instance.queueOp(
        opUuid: 'x4-02-insc-1',
        tipo: 'inscribir',
        payload: {
          'nombre': 'Nueva Inscrita',
          'periodo': 'mensual',
          'meses': 1,
          'monto': 2000,
          'fecha': hoy,
          'metodo_pago': 'efectivo',
        },
      );
      await LocalDb.instance.queueOp(
        opUuid: 'x4-02-insc-venta-1',
        tipo: 'inscripcion_venta_suplemento',
        payload: {
          'cliente': {
            'nombre': 'Inscrita Con Venta',
            'periodo': 'mensual',
            'meses': 1,
            'monto': 2000,
          },
          'venta': {
            'suplemento_id': 1,
            'cantidad': 1,
            'precio': 500,
            'moneda': 'CUP',
          },
          'fecha': hoy,
          'metodo_pago': 'transferencia',
        },
      );
    });
    await _montarPago(tester);
    // 1.38 (ARGON-137 M4): la inscripción+venta son DOS
    // cobros (mensualidad por transferencia + suplemento
    // en efectivo): 3 cobros en la lista. Antes viajaban
    // fundidos en uno solo de 2500 por «transferencia» —
    // el suplemento se cobra en efectivo (D-04).
    await jornadaEsperar(tester, find.text('Últimos cobros (3)'));
    // Total del día: 2000 + (2000 + 500) = 4500.
    // E1-G3: las cifras se pintan con fmtMonto.
    expect(find.text('4.500 CUP'), findsOneWidget,
        reason: 'X4-02: Pago debe sumar las inscripciones '
            'en cola como hace Mi Día');
    // Desglose por método CORREGIDO: efectivo 2500
    // (inscripción 2000 + suplemento 500), transferencia
    // 2000 (solo la mensualidad de la compuesta).
    // E1-G3: fmtMonto.
    expect(find.text('2.000 CUP'), findsWidgets);
    // E1-G3: fmtMonto.
    expect(find.text('2.500 CUP'), findsWidgets);
    // La lista nombra a las dos inscritas (la compuesta,
    // dos veces: un cobro por parte).
    await tester.tap(find.text('Últimos cobros (3)'));
    await tester.pump(const Duration(milliseconds: 400));
    await jornadaEsperar(tester, find.text('Nueva Inscrita'));
    expect(find.text('Inscrita Con Venta'), findsWidgets);
    await jornadaCerrarCascara(tester);
  });

  testWidgets(
      'la misma inscripción ya en el espejo (mismo op_uuid) '
      'no se duplica desde la cola', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    jornadaViewport(tester);
    final hoy = hoyHabanaIso();
    await tester.runAsync(() async {
      await LocalDb.instance.upsertMirror('clientes', 901, {
        'id': 901,
        'nombre': 'Nueva Inscrita',
        'estado': 'activo',
        'pagado_hasta': '2027-01-01',
      }, 1);
      // El pago de la inscripción YA bajó al espejo y trae
      // el op_uuid de la op que aún figura en la cola.
      await LocalDb.instance.upsertMirror('pagos', 901, {
        'id': 901,
        'cliente_id': 901,
        'monto': 2000,
        'metodo': 'efectivo',
        'fecha': hoy,
        'created_at': isoHabana(ahoraHabana()),
        'telegram_user_id': 735772141,
        'op_uuid': 'x4-02-insc-1',
      }, 1);
      await LocalDb.instance.queueOp(
        opUuid: 'x4-02-insc-1',
        tipo: 'inscribir',
        payload: {
          'nombre': 'Nueva Inscrita',
          'periodo': 'mensual',
          'meses': 1,
          'monto': 2000,
          'fecha': hoy,
          'metodo_pago': 'efectivo',
        },
      );
    });
    await _montarPago(tester);
    await jornadaEsperar(tester, find.text('Últimos cobros (1)'));
    // E1-G3: fmtMonto.
    expect(find.text('2.000 CUP'), findsWidgets,
        reason: 'el cobro espejado cuenta una vez');
    expect(find.text('4.000 CUP'), findsNothing,
        reason: 'X4-02: espejo + cola del mismo op_uuid no '
            'pueden sumar dos veces');
    await jornadaCerrarCascara(tester);
  });
}
