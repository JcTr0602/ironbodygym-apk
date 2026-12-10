/// JORNADA 1.37 · Bloque B — S-09: «Qué falló» con una op
/// rechazada por CAMPO-15.
///
/// Guion (GUIONES.md S-09), sobre la pantalla ENSAMBLADA
/// ColaScreen (Sincronización) con sesión de dueño, 420×800:
/// una liquidación de efectivo del PROPIO DUEÑO rechazada por
/// el servidor (CAMPO-15) se nombra en la sección
/// «Qué falló», con su fila y el motivo en lenguaje llano de
/// DISEÑO («No es un fallo… es por diseño»), no como fallo
/// genérico.
///
/// ACTUALIZADO en la INTEGRACIÓN 1.48 R2 a lo adjudicado en
/// P-GES-14 (LISTA.md): el héroe y la sección separan los
/// descartes por diseño de los fallos de subida, SIN
/// sumarlos a «necesitan tu revisión». El guion 1.37
/// esperaba el héroe contando 2 (la de CAMPO-15 + la de
/// error): manda P-GES-14 — el héroe cuenta SOLO el fallo
/// real (1) y la de CAMPO-15 se nombra en su grupo
/// «Descartadas por diseño (no son fallos)». La lista de
/// BD (opsFallidas) no cambia: sigue trayendo las dos,
/// con la de CAMPO-15 primera por antigüedad.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/cola.dart';

import 'jornada_ayudas.dart';

const _msgCampo15 = 'el liquidado es el propio dueño: su '
    'efectivo no entra al pendiente a entregar y no se liquida';

Future<void> _op({
  required String uuid,
  required String tipo,
  required String estado,
  required String ts,
  String error = '',
}) async {
  final db = await LocalDb.instance.db;
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': tipo,
    'payload': jsonEncode({'cliente_id': 7}),
    'estado': estado,
    'error': error,
    'creada_ts': ts,
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'S-09 · la rechazada por CAMPO-15 se nombra en '
      '«Qué falló» en su grupo de diseño (P-GES-14), y el '
      'héroe cuenta solo el fallo real', (tester) async {
    final toques = ContadorToques();
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      // La de CAMPO-15 es la MÁS VIEJA: la sección ordena de
      // más vieja a más nueva y ella va nombrada primero.
      await _op(
          uuid: 'liq-dueno-campo15',
          tipo: 'liquidar_entrega_efectivo',
          estado: 'rechazada',
          ts: '2026-11-19T08:00:00.000-04:00',
          error: _msgCampo15);
      await _op(
          uuid: 'pago-error-red',
          tipo: 'pago_mensual',
          estado: 'error',
          ts: '2026-11-19T09:00:00.000-04:00',
          error: 'sin conexión');
    });
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(home: ColaScreen()));
    await jornadaDrenar(tester, vueltas: 12);

    // P-GES-14: el héroe cuenta SOLO el fallo de subida
    // (1); la de CAMPO-15 no se suma a «necesitan tu
    // revisión» — se nombra abajo, en su grupo de diseño.
    await jornadaEsperar(
        tester, find.text('1 elemento falló y necesita tu revisión'));
    expect(find.text('1 elemento falló y necesita tu revisión'),
        findsOneWidget);
    final fallidas = await tester.runAsync(
        () => LocalDb.instance.opsFallidas());
    expect(fallidas, hasLength(2));
    expect(fallidas!.first['op_uuid'], 'liq-dueno-campo15',
        reason: 'la de CAMPO-15 es la primera del conjunto');

    await toques.scrollHasta(tester, find.text('Qué falló'));
    await jornadaDrenar(tester, vueltas: 4);
    expect(find.text('Qué falló'), findsOneWidget);
    // P-GES-14: la de CAMPO-15 va en su grupo propio.
    expect(find.text('Descartadas por diseño (no son fallos)'),
        findsOneWidget);
    // Primero: «Qué falló» va por encima de «Operaciones recientes».
    expect(
        tester.getTopLeft(find.text('Qué falló')).dy,
        lessThan(
            tester.getTopLeft(find.text('Operaciones recientes')).dy));

    // Su fila: nombrada con el motivo de DISEÑO, no genérico
    // (la redacción viva de explicacionOp: «No es un fallo: el
    // servidor no acepta la liquidación del propio dueño,
    // porque su efectivo no entra al “pendiente a entregar”»).
    expect(find.textContaining('No es un fallo'), findsWidgets,
        reason: 'el rechazo CAMPO-15 se explica como diseño');
    expect(find.textContaining('no entra al «pendiente a entregar»'),
        findsWidgets);
    expect(find.textContaining('reconócela'), findsWidgets,
        reason: 'la acción propia del rechazo por diseño: '
            'reconocer, no reintentar');
    // La otra fallida también está nombrada (conteo = filas).
    expect(find.text('Reconocer'), findsWidgets);
    // ignore: avoid_print
    print('S-09 toques: ${toques.n}');
    await jornadaCerrarCascara(tester);
  });
}
