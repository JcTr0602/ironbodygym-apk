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
///
/// H1-03 (CONFIRMADO): cobradoHoyPorMetodo aplicaba las
/// exclusiones del nº 86 (protegidos/prueba, solo con
/// banderas) en pagos y en la cola, pero NO en los bucles
/// de espejo de ventas de suplementos ni de servicios:
/// al sincronizar, el cobro excluido «reaparecía» en el
/// total «Cobrado hoy» de Mi Día.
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

  test('H1-03: cobradoHoyPorMetodo excluye protegidos y '
      'prueba también en las ventas y servicios del ESPEJO '
      '(no solo en pagos y en la cola)', () async {
    final db = await _abrirDbVacia();
    await _espejo(db, 'clientes', 900, {
      'id': 900,
      'nombre': 'Protegido',
      'estado': 'activo',
      'protegido': 1,
    });
    await _espejo(db, 'clientes', 901, {
      'id': 901,
      'nombre': 'Normal',
      'estado': 'activo',
    });
    await _espejo(db, 'clientes', 239, {
      'id': 239,
      'nombre': 'Banco de Pruebas',
      'estado': 'activo',
      'telefono': '50000000',
    });
    Future<void> ventaSup(int id, int clienteId, double total) =>
        _espejo(db, 'ventas_suplementos', id, {
          'id': id,
          'cliente_id': clienteId,
          'registrado_por': tid,
          'precio': total,
          'cantidad': 1,
          'total': total,
          'moneda': 'CUP',
          'metodo': 'efectivo',
          'entregado': 1,
          'fecha': _hoy,
        });
    await ventaSup(1, 900, 1000); // protegido
    await ventaSup(2, 901, 500); // normal
    await ventaSup(3, 239, 700); // prueba
    Future<void> ventaServ(int id, int clienteId, double precio,
            String metodo) =>
        _espejo(db, 'servicio_ventas', id, {
          'id': id,
          'cliente_id': clienteId,
          'registrado_por': tid,
          'precio_unitario': precio,
          'cantidad': 1,
          'metodo': metodo,
          'fecha': _hoy,
        });
    await ventaServ(1, 900, 600, 'efectivo'); // protegido
    await ventaServ(2, 901, 300, 'transferencia'); // normal

    final sinBanderas = await cobradoHoyPorMetodo();
    expect(sinBanderas['efectivo'], 1000 + 500 + 700 + 600,
        reason: 'sin banderas la caja no se filtra (nº 86)');
    expect(sinBanderas['transferencia'], 300);

    final sinProtegidos =
        await cobradoHoyPorMetodo(excluirProtegidos: true);
    expect(sinProtegidos['efectivo'], 500 + 700,
        reason: 'la venta y el servicio del protegido ya '
            'espejados salen del total, como salían en cola');
    expect(sinProtegidos['transferencia'], 300);

    final sinAmbos = await cobradoHoyPorMetodo(
        excluirProtegidos: true, excluirPrueba: true);
    expect(sinAmbos['efectivo'], 500,
        reason: 'con ambas banderas solo queda lo del '
            'cliente normal: el titular no suma cobros que '
            'su lista no enseña');
    expect(sinAmbos['transferencia'], 300);
  });

  test('H2-04 puro: un CONGELADO con el mismo carnet '
      'bloquea la recuperación de la Papelera', () {
    final clientes = <Map<String, dynamic>>[
      {'id': 2, 'estado': 'congelado', 'carnet': '95010112345'},
      {'id': 3, 'estado': 'inactivo', 'carnet': '95010112345'},
    ];
    expect(otroActivoConMismoCarnet(clientes, 7, '95010112345'),
        isTrue,
        reason: 'el congelado sigue VIVO: su carnet está '
            'ocupado y al descongelar habría dos fichas '
            'vigentes con el mismo carnet');
    expect(
        otroActivoConMismoCarnet([clientes[1]], 7, '95010112345'),
        isFalse,
        reason: 'el inactivo de la Papelera no bloquea');
  });

  test('H2-04 vivo: hayOtroActivoConCarnet también mira '
      'a los congelados del espejo', () async {
    final db = await _abrirDbVacia();
    await _espejo(db, 'clientes', 2, {
      'id': 2,
      'nombre': 'Congelado',
      'estado': 'congelado',
      'carnet': '95010112345',
    });
    await _espejo(db, 'clientes', 3, {
      'id': 3,
      'nombre': 'En Papelera',
      'estado': 'inactivo',
      'carnet': '96020254321',
    });
    expect(await hayOtroActivoConCarnet(7, '95010112345'), isTrue,
        reason: 'el barrido vivo no puede limitarse a '
            '_activos(): el congelado no está en ese conjunto '
            'y su carnet sigue ocupado');
    expect(await hayOtroActivoConCarnet(7, '96020254321'), isFalse,
        reason: 'solo hay un inactivo con ese carnet: no '
            'bloquea');
  });
}
