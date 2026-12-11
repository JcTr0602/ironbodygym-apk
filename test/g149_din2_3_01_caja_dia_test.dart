/// 1.49 (DIN2-3-01 · CRÍTICA confirmada de la inmersión
/// de dinero, 2ª ronda): el saldo de un fiado de
/// suplemento se contaba DOS veces en la Caja del día.
///
/// Mecanismo del defecto: al saldar, la UI encola la op
/// `saldar_fiado_suplemento` Y marca la venta en el
/// espejo en la misma transacción (es_fiado=0 y fecha
/// del cobro). La foto del día del cobro sumaba el
/// movimiento de la COLA (uuid de la op de saldo) y el
/// del ESPEJO (uuid de la venta, fecha ya reescrita al
/// día del cobro): la llave de dedupe (opUuid, subtipo)
/// no los reconoce como el mismo dinero.
///
/// La cura es el corte D-02 de la 1.23 (el de
/// pendienteEntrega) dentro del cargador: si la venta
/// ya figura saldada en el espejo, la op de saldo no
/// aporta desde la cola. Y el contraste: si el espejo
/// aún la trae al fiado sin saldar (saldo hecho sin la
/// marca local), la op SÍ aporta — el dinero no puede
/// desaparecer.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/caja_dia.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/cuentas_por_cobrar.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

const _ventaId = 77;
const _diaVenta = '2026-12-09';
const _diaCobro = '2026-12-10';
const _monto = 1500.0;

Future<void> _abrirDbVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, 'ironbody.db');
  try {
    await File(dbPath).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

Future<void> _sembrarVentaFiada() async {
  await LocalDb.instance.upsertMirror('ventas_suplementos', _ventaId, {
    'id': _ventaId,
    'op_uuid': 'uuid-de-la-venta',
    'cliente_id': 5,
    'registrado_por': 111,
    'cantidad': 1,
    'precio': _monto,
    'total': _monto,
    'moneda': 'CUP',
    'metodo': 'efectivo',
    'es_fiado': 1,
    'fiado_saldado': 0,
    'fecha': _diaVenta,
  }, 1);
}

List<MovimientoCajaDia> _deSuplemento(FotoCajaDia foto) => [
      for (final m in foto.movimientos)
        if (m.tipo == TipoMovimientoCajaDia.ventaSuplemento) m,
    ];

void main() {
  group('DIN2-3-01 · saldo de fiado en la Caja del día', () {
    test(
        'saldado con la marca del espejo (vía real de la UI): '
        'el cobro se cuenta UNA vez el día del cobro', () async {
      await _abrirDbVacia();
      await _sembrarVentaFiada();
      // La vía real: encolarSaldarFiado encola la op y
      // marca el espejo en la misma transacción.
      final ok = await encolarSaldarFiado(
        ventaId: _ventaId,
        fecha: _diaCobro,
        metodo: 'efectivo',
        monto: _monto,
        moneda: 'CUP',
      );
      expect(ok, isTrue);

      final r = await cargarCajaDia(fecha: _diaCobro);
      expect(r.ok, isTrue, reason: '${r.error}');
      final foto = r.data!;
      expect(foto.completa, isTrue,
          reason: 'fallos por sección: ${foto.fallosPorSeccion}');
      final movs = _deSuplemento(foto);
      expect(movs.length, 1,
          reason: 'el mismo cobro contado dos veces: '
              '${movs.map((m) => '${m.origen}:${m.opUuid}:${m.monto}')}');
      expect(foto.totales.efectivoCup, _monto);

      // El día de la venta ya no enseña el cobro: la
      // fecha del espejo se reescribió al día del cobro.
      final rVenta = await cargarCajaDia(fecha: _diaVenta);
      expect(rVenta.ok, isTrue);
      expect(_deSuplemento(rVenta.data!), isEmpty);
    });

    test(
        'op de saldo SIN la marca en el espejo (la venta '
        'sigue al fiado): la op aporta y el dinero no '
        'desaparece', () async {
      await _abrirDbVacia();
      await _sembrarVentaFiada();
      // La op cruda, sin marcarFiadoSaldado: el espejo
      // sigue trayendo la venta como fiado sin saldar
      // (fuera de las listas de la foto) y la cola es el
      // único registro del cobro.
      await LocalDb.instance.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'saldar_fiado_suplemento',
        payload: payloadSaldarFiado(
          ventaId: _ventaId,
          fecha: _diaCobro,
          metodo: 'efectivo',
          monto: _monto,
          moneda: 'CUP',
        ),
      );

      final r = await cargarCajaDia(fecha: _diaCobro);
      expect(r.ok, isTrue, reason: '${r.error}');
      final foto = r.data!;
      final movs = _deSuplemento(foto);
      expect(movs.length, 1,
          reason: 'el cobro debe contar exactamente una vez');
      expect(movs.single.origen, OrigenMovimientoCajaDia.cola);
      expect(foto.totales.efectivoCup, _monto);
    });
  });
}
