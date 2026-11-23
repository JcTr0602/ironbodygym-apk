/// Frente «Dinero honesto en pantalla» de la 1.37
/// (lista viva 137): cada grupo cita su fila.
///
/// - 137-07 (ADJ-22 F24): el mes de una liquidación es su
///   mes de negocio (La Habana), no el prefijo UTC crudo de
///   `creada_en` — la noche del 31 no cae en el mes siguiente.
/// - 137-08 (ADJ-22 F16): el titular «Cobrado hoy» de Mi Día
///   es la suma de su desglose (espejo + cola); con un cobro
///   en cola no queda por debajo hasta que sincroniza.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/arqueo.dart';
import 'package:ironbody_gym/ui/mi_dia.dart';

import 'jornada_ayudas.dart';

void main() {
  group('137-07 · mesNegocioHabana', () {
    test('la noche del 31 (UTC del 1.º) pertenece al mes del 31', () {
      // 2026-11-01T03:30Z = 31 oct 23:30 en La Habana: el
      // prefijo crudo diría 2026-11; el mes de negocio es 10.
      expect(mesNegocioHabana('2026-11-01T03:30:00Z'), '2026-10');
    });

    test('el 1.º de madrugada habanera ya es el mes nuevo', () {
      // 2026-11-01T12:00Z = 1 nov 07:00 en La Habana.
      expect(mesNegocioHabana('2026-11-01T12:00:00Z'), '2026-11');
    });

    test('una fecha plana ya es fecha de negocio', () {
      expect(mesNegocioHabana('2026-10-15'), '2026-10');
      expect(
          mesNegocioHabana('2026-10-31T23:30:00-04:00'), '2026-10');
    });

    test('sin fecha válida no hay mes', () {
      expect(mesNegocioHabana(''), '');
      expect(mesNegocioHabana(null), '');
      expect(mesNegocioHabana('basura'), '');
      expect(mesNegocioHabana('2026-02-31T10:00:00Z'), '');
    });
  });

  group('137-08 · Mi Día: titular = espejo + cola', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    setUpAll(() async {
      await jornadaSetUpAll();
      await jornadaCargarRoboto();
    });

    testWidgets(
        'un cobro en cola suma al titular igual que al desglose',
        (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await tester.runAsync(() async {
        final hoy = hoyHabanaIso();
        final db = LocalDb.instance;
        await db.upsertMirror('clientes', 901, {
          'id': 901,
          'nombre': 'Cliente Visible',
          'protegido': 0,
          'estado': 'activo',
          'pagado_hasta': '2027-01-01',
        }, 1);
        // Cobro ya sincronizado (espejo): 2000 en efectivo.
        await db.upsertMirror('pagos', 1, {
          'id': 1,
          'cliente_id': 901,
          'monto': 2000,
          'fecha': hoy,
          'metodo': 'efectivo',
          'periodo': 'mensual',
          'registrado_por': 'Jc',
          'creado_en': '${hoy}T09:00:00-05:00',
        }, 2);
        // Cobro aún en cola (sin espejo): otros 2000.
        final d = await db.db;
        await d.insert('ops_queue', {
          'op_uuid': 'op-pago-cola-137-08',
          'tipo': 'pago',
          'payload': jsonEncode({
            'cliente_id': 901,
            'monto': 2000,
            'metodo': 'efectivo',
            'periodo': 'mensual',
            'fecha': hoy,
          }),
          'estado': 'pendiente',
          'creada_ts': '${hoy}T11:00:00-05:00',
          'telegram_id': 735772141,
        });
      });
      jornadaViewport(tester);
      await tester.pumpWidget(const MaterialApp(home: MiDiaScreen()));
      await jornadaDrenar(tester, vueltas: 10);
      // El desglose siempre contó espejo + cola (Ef. 4000);
      // el titular debe decir lo mismo, no los 2000 del espejo.
      await jornadaEsperar(tester, find.text('4.000 CUP'));
      expect(find.text('4.000 CUP'), findsOneWidget);
      expect(find.textContaining('Ef. 4.000'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('137-12 · sello del arqueo con la liquidación en cola', () {
    testWidgets('dice «EN COLA», no «LIQUIDADO»', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await tester.runAsync(() async {
        final d = await LocalDb.instance.db;
        await d.insert('ops_queue', {
          'op_uuid': 'test-137-12-liq',
          'tipo': 'liquidar_caja',
          'payload': jsonEncode({
            'entrenador_telegram_id': 969869611,
            'moneda': 'CUP',
            'monto': 900,
          }),
          'estado': 'pendiente',
          'creada_ts': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        });
      });
      jornadaViewport(tester);
      await tester.pumpWidget(const MaterialApp(
          home: DetalleArqueoScreen(
              telegramId: 969869611, nombre: 'Duany')));
      await jornadaDrenar(tester, vueltas: 10);
      await jornadaEsperar(tester, find.text('EN COLA'));
      expect(find.text('EN COLA'), findsOneWidget);
      expect(find.text('LIQUIDADO'), findsNothing,
          reason: 'en cola no es un hecho confirmado');
      expect(tester.takeException(), isNull);
    });
  });
}
