/// 1.38 · ARGON-137 (cobro) — A3, M4 y B6.
///
/// A3 (ALTA): PagoScreen sumaba en «Cobrado hoy» las ops
/// de inscripción de la cola SIN filtro de autor: la cola
/// es multiusuario y las ops de otro entrenador que
/// vivieran en el mismo teléfono inflaban el día de quien
/// abriera Pago. Y el descarte por espejo solo miraba los
/// pagos de hoy con su firma: una op ya bajada al espejo
/// podía seguir sumando mientras figurara 'enviada'.
///
/// M4 (MEDIA): inscripcion_venta_suplemento imputaba el
/// suplemento (efectivo por D-04) bajo «Transferencia» y,
/// al sincronizar y descartarse la op, el suplemento
/// desaparecía del total del día.
///
/// B6 (BAJA): el mensaje de datos para transferir decía
/// «(0 CUP)» si el período Personalizado aún no tenía
/// monto tecleado.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/pago.dart';
import 'package:ironbody_gym/ui/transferencia.dart';

import 'jornada_ayudas.dart';

Future<void> _montarPago(WidgetTester tester) async {
  await tester.pumpWidget(MaterialApp(
    theme: ThemeData(fontFamily: 'Roboto'),
    home: const PagoScreen(),
  ));
  // 1.38 (integración): DES-FL-04 (aprobada por Jc
  // 2026-11-21) dejó de pintar el resumen «Cobrado hoy»
  // con el día en cero — la espera de montaje acepta el
  // vacío del día sin cobros, que es la señal de que la
  // pantalla ya cargó en ese escenario (A3).
  await jornadaEsperar(
      tester,
      find.byWidgetPredicate((w) =>
          w is Text &&
          (w.data == 'Cobrado hoy' ||
              w.data == 'Aún no hay cobros hoy')));
}

Map<String, dynamic> _payloadCompuesta(String nombre) => {
      'cliente': {
        'nombre': nombre,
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
      'metodo_pago': 'transferencia',
    };

void main() {
  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  test('M4 · suplementoDeInscripcionVentaOp valora como '
      'montoCobradoCupOp', () {
    expect(
        suplementoDeInscripcionVentaOp(_payloadCompuesta('X')),
        500);
    // Fiado: no es cobro.
    final fiado = _payloadCompuesta('X');
    (fiado['venta'] as Map)['es_fiado'] = true;
    expect(suplementoDeInscripcionVentaOp(fiado), 0);
    // USD: fuera del total CUP.
    final usd = _payloadCompuesta('X');
    (usd['venta'] as Map)['moneda'] = 'USD';
    expect(suplementoDeInscripcionVentaOp(usd), 0);
    // Sin venta: 0.
    expect(suplementoDeInscripcionVentaOp({'cliente': {}}), 0);
  });

  testWidgets(
      'A3 · la inscripción de OTRO entrenador en la cola '
      'no suma en mi Pago', (tester) async {
    await jornadaPreparar(tester);
    // La op nace con la sesión de Duany (su firma).
    await jornadaSesionDuany(tester);
    final hoy = hoyHabanaIso();
    await tester.runAsync(() async {
      await LocalDb.instance.queueOp(
        opUuid: 'argon137-insc-duany',
        tipo: 'inscribir',
        payload: {
          'nombre': 'Inscrita De Duany',
          'periodo': 'mensual',
          'meses': 1,
          'monto': 2000,
          'fecha': hoy,
          'metodo_pago': 'efectivo',
        },
      );
    });
    // Gabriel abre Pago en el mismo teléfono: la op de
    // Duany NO es suya y no puede inflar su día.
    await jornadaSesionEntrenador(tester);
    jornadaViewport(tester);
    await _montarPago(tester);
    // Con cero cobros PROPIOS la sección ni se pinta: sale el
    // vacío «Aún no hay cobros hoy» (pago.dart: con la lista
    // vacía no hay cabecera «Últimos cobros»). Si la op de
    // Duany colara, Gabriel vería «Últimos cobros (1)».
    await jornadaEsperar(tester, find.text('Aún no hay cobros hoy'));
    expect(find.textContaining('Últimos cobros'), findsNothing);
    expect(find.text('Inscrita De Duany'), findsNothing);
    expect(find.text('2.000 CUP'), findsNothing,
        reason: 'A3: el «Cobrado hoy» de Gabriel no puede '
            'sumar la inscripción encolada de Duany');
    await jornadaCerrarCascara(tester);
  });

  testWidgets(
      'M4 · compuesta ya en el espejo: queda el suplemento '
      'en efectivo, sin duplicar la mensualidad',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    jornadaViewport(tester);
    final hoy = hoyHabanaIso();
    await tester.runAsync(() async {
      await LocalDb.instance.upsertMirror('clientes', 902, {
        'id': 902,
        'nombre': 'Inscrita Con Venta',
        'estado': 'activo',
        'pagado_hasta': '2027-01-01',
      }, 1);
      // El pago de la compuesta YA bajó al espejo (2000
      // por transferencia, con el op_uuid de la op).
      await LocalDb.instance.upsertMirror('pagos', 902, {
        'id': 902,
        'cliente_id': 902,
        'monto': 2000,
        'metodo': 'transferencia',
        'fecha': hoy,
        'created_at': isoHabana(ahoraHabana()),
        'telegram_user_id': 735772141,
        'op_uuid': 'argon137-comp-1',
      }, 1);
      // La op sigue en la cola como 'enviada'.
      await LocalDb.instance.queueOp(
        opUuid: 'argon137-comp-1',
        tipo: 'inscripcion_venta_suplemento',
        payload: {
          ..._payloadCompuesta('Inscrita Con Venta'),
          'fecha': hoy,
        },
      );
      final d = await LocalDb.instance.db;
      await d.update('ops_queue', {'estado': 'enviada'},
          where: 'op_uuid=?', whereArgs: ['argon137-comp-1']);
    });
    await _montarPago(tester);
    // Dos cobros: el del espejo (2000 transf.) y el
    // suplemento de la op (500 efectivo). Total 2500.
    await jornadaEsperar(tester, find.text('Últimos cobros (2)'));
    expect(find.text('2.500 CUP'), findsWidgets,
        reason: 'M4: espejo 2000 + suplemento 500 = 2500');
    expect(find.text('4.500 CUP'), findsNothing,
        reason: 'la mensualidad no se cuenta dos veces');
    await jornadaCerrarCascara(tester);
  });

  test('B6 · el mensaje de transferencia sin monto no '
      'dice «(0 CUP)»', () {
    final sinMonto = mensajeDatosTransferencia(
      bandec: '9224069992732798',
      bpa: '',
      movil: '58191577',
      titular: 'Julio Cesar',
      montoTxt: '',
    );
    expect(sinMonto, isNot(contains('0 CUP')));
    expect(sinMonto, contains('paga tu mensualidad por'));
    final conMonto = mensajeDatosTransferencia(
      bandec: '9224069992732798',
      bpa: '',
      movil: '58191577',
      titular: 'Julio Cesar',
      montoTxt: '2 500',
    );
    expect(conMonto, contains('(2 500 CUP)'));
  });
}
