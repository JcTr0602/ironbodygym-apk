/// ACT-153 P-06 (DISEÑO_ACTIVIDAD §2.1/§4): la jerarquía
/// de alarma de R3 — «Enviada» es rutina (secundario, no
/// ámbar) y la op RECHAZADA gana fila propia con su estado
/// terminal, sin sumar a ningún total (P-09).
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/actividad.dart';
import 'package:ironbody_gym/ui/diseno.dart';

import 'jornada_ayudas.dart';

Future<void> _op(String uuid, String estado, String hoy) async {
  final db = await LocalDb.instance.db;
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': 'pago_mensual',
    'payload': jsonEncode({
      'cliente_id': 7,
      'periodo': 'mensual',
      'metodo': 'efectivo',
      'monto': 2000,
    }),
    'estado': estado,
    'creada_ts': '${hoy}T10:00:00-05:00',
    'telegram_id': 735772141,
  });
}

Future<void> _montar(WidgetTester tester) async {
  await tester.pumpWidget(const MaterialApp(home: ActividadScreen()));
  await jornadaDrenar(tester, vueltas: 10);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  Future<void> preparar(WidgetTester tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await LocalDb.instance.upsertMirror('clientes', 7, {
        'id': 7,
        'nombre': 'Cliente Siete',
        'estado': 'activo',
      }, 1);
      await LocalDb.instance
          .setMeta('sync_estado_actividad', jsonEncode([]));
    });
  }

  testWidgets('la rechazada tiene fila propia y no suma',
      (tester) async {
    final hoy = hoyHabanaIso();
    await preparar(tester);
    await tester.runAsync(() => _op('op-rechazada-p06', 'rechazada', hoy));
    jornadaViewport(tester);
    await _montar(tester);
    await jornadaEsperar(tester, find.text('Rechazada'));
    // Su importe se enseña (vestido enCola) pero NO suma:
    // el total de la cabecera sigue «Sin cobros».
    expect(find.text('Sin cobros'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('«Enviada» va en secundario, no en ámbar',
      (tester) async {
    final hoy = hoyHabanaIso();
    await preparar(tester);
    await tester.runAsync(() => _op('op-enviada-p06', 'enviada', hoy));
    jornadaViewport(tester);
    await _montar(tester);
    await jornadaEsperar(tester, find.text('Enviada'));
    final ctx = tester.element(find.text('Enviada'));
    expect(tester.widget<Text>(find.text('Enviada')).style?.color,
        AppColores.textoSecundario(ctx));
    expect(tester.takeException(), isNull);
  });
}
