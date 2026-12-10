/// P-GES-50 (Gestión 1.48): reportes Plus — mapa de ops por
/// reporte (estado/decisión/monto/error) y total de hoy
/// separado en servidor / en camino.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/plus_reportes.dart';

Map<String, dynamic> _op({
  required String tipo,
  required String estado,
  required Map<String, dynamic> payload,
  String? error,
}) =>
    {
      'tipo': tipo,
      'estado': estado,
      'payload': jsonEncode(payload),
      if (error != null) 'error': error,
    };

ReportePlus _rep(String id, double monto, {String estado = 'confirmado'}) =>
    ReportePlus(
      id: id,
      invitadoId: 'inv-$id',
      nombre: 'Inv $id',
      telefono: '51234567',
      monto: monto,
      referencia: 'REF$id',
      banco: '',
      movilOrigen: '',
      creadoEn: DateTime(2026, 12, 10),
      estado: estado,
    );

void main() {
  test('el mapa de ops trae estado, decisión, monto y error por reporte',
      () {
    final mapa = mapaOpsReportesPlus([
      _op(
        tipo: kTipoOpConfirmarPlus,
        estado: 'pendiente',
        payload: {'reporte_id': 7, 'monto_cup': 3000},
      ),
      _op(
        tipo: kTipoOpRechazarPlus,
        estado: 'error',
        payload: {'reporte_id': 9, 'motivo': 'sin referencia'},
        error: 'REPORTE_YA_RESUELTO',
      ),
      _op(
        tipo: 'pago_mensual',
        estado: 'pendiente',
        payload: {'reporte_id': 99},
      ),
    ]);
    expect(mapa.keys, {'7', '9'});
    expect(mapa['7']!.confirmar, isTrue);
    expect(mapa['7']!.monto, 3000);
    expect(mapa['7']!.palabra, 'en camino');
    expect(mapa['9']!.confirmar, isFalse);
    expect(mapa['9']!.conError, isTrue);
    expect(mapa['9']!.palabra, 'con error');
    expect(mapa['9']!.error, 'REPORTE_YA_RESUELTO');
  });

  test('el conjunto de bloqueadas se deriva del mismo mapa', () {
    final ops = [
      _op(
        tipo: kTipoOpConfirmarPlus,
        estado: 'enviada',
        payload: {'reporte_id': 3, 'monto_cup': 1000},
      ),
    ];
    expect(reportesPlusConOpPendiente(ops), {'3'});
    expect(mapaOpsReportesPlus(ops)['3']!.palabra, 'enviada');
  });

  test('el total de hoy separa servidor de en camino, sin duplicar',
      () {
    final totales = totalesDecididoHoyPlus(
      servidor: [_rep('1', 3000), _rep('2', 3000, estado: 'rechazado')],
      sesion: [
        (reporte: _rep('3', 3000), confirmado: true, monto: 3000),
        // La misma decisión ya bajó del servidor: no se suma dos veces.
        (reporte: _rep('1', 3000), confirmado: true, monto: 3000),
        (reporte: _rep('4', 3000), confirmado: false, monto: 3000),
      ],
    );
    expect(totales.servidor, 3000);
    expect(totales.enCamino, 3000);
  });
}
