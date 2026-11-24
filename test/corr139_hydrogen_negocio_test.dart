/// Gestión 1.39 · adjudicación Hydrogen H1/H2 (negocio):
/// cazadores de los hallazgos confirmados contra el código.
///
/// H2-02 (CONFIRMADO): detallePendiente() era la única
/// lectora de pendiente que no aplicaba los predicados
/// canónicos esVentaSuplementoTransferencia /
/// esVentaSuplementoAnulada: listaba en el desglose del
/// entrenador ventas por transferencia (dinero que nunca
/// es «pendiente a entregar») y ventas anuladas por las
/// marcas alternativas (`anulado`, estado 'anulada') que
/// su chequeo en línea no veía — el desglose no cuadraba
/// con su propio encabezado (pendienteEntrega).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

int _seq = 9300;

Future<Database> _abrirDbVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, 'test_corr139_hydrogen_negocio.db');
  try {
    await File(dbPath).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  return LocalDb.instance.db;
}

Future<void> _espejo(Database db, String tabla, int id,
    Map<String, dynamic> data) async {
  await db.insert(tabla, {
    'id': id,
    'data': jsonEncode(data),
    'sync_seq': _seq++,
  });
}

String get _hoy => hoyHabanaIso();

void main() {
  LocalDb.nombreArchivoDbForzado = 'test_corr139_hydrogen_negocio.db';
  const tid = 111;

  test('H2-02: detallePendiente solo lista la venta en '
      'efectivo vigente del entrenador', () async {
    final db = await _abrirDbVacia();
    Future<void> venta(int id, Map<String, dynamic> extra) =>
        _espejo(db, 'ventas_suplementos', id, {
          'id': id,
          'registrado_por': tid,
          'precio': 1000,
          'cantidad': 1,
          'total': 1000,
          'moneda': 'CUP',
          'entregado': 0,
          'fecha': _hoy,
          ...extra,
        });
    await venta(1, {'metodo': 'efectivo'}); // única listable
    await venta(2, {'metodo': 'transferencia'});
    await venta(3, {'metodo': 'efectivo', 'anulado': true});
    await venta(4, {'metodo': 'efectivo', 'estado': 'anulada'});
    await venta(5, {'metodo': 'efectivo', 'anulada': true});

    final detalle = await detallePendiente(tid);
    final suplementos = detalle.$4;
    expect(suplementos.map((v) => v['id']).toList(), [1],
        reason: 'transferencia no es pendiente a entregar y '
            'anulada no es dinero, venga la marca por el campo '
            'que venga (anulada/anulado/estado)');
    // Y el encabezado manda lo mismo: cuadran.
    expect(await pendienteEntrega(tid), 1000);
  });
}
