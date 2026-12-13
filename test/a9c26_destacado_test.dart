import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/plus_reportes.dart';
import 'package:ironbody_gym/ui/invitados.dart' as ui_inv;

ReportePlus rep(String id, String inv, double monto, String fecha) =>
    ReportePlus(
      id: id,
      invitadoId: inv,
      nombre: 'Uno',
      telefono: '58112233',
      monto: monto,
      referencia: 'ref',
      banco: 'BANDEC',
      movilOrigen: '58112233',
      creadoEn: DateTime.parse(fecha),
    );

void main() {
  test('A9c-26: con varios y nadie puntuando, no hay destacado', () {
    final pendientes = [
      rep('8', 'inv-1', 500, '2026-11-28T10:00:00'),
      rep('9', 'inv-1', 700, '2026-11-29T10:00:00'),
    ];
    expect(
        ui_inv.idReportePendienteDestacado(
            invitadoId: 'inv-1',
            pendientes: pendientes,
            montoCup: 1000,
            fecha: DateTime.parse('2026-11-30T10:00:00')),
        isNull);
  });
  test('A9c-26: con puntuación positiva el destacado no cambia', () {
    final pendientes = [
      rep('8', 'inv-1', 500, '2026-11-28T10:00:00'),
      rep('9', 'inv-1', 1000, '2026-11-30T10:01:00'),
    ];
    expect(
        ui_inv.idReportePendienteDestacado(
            invitadoId: 'inv-1',
            pendientes: pendientes,
            montoCup: 1000,
            fecha: DateTime.parse('2026-11-30T10:00:00')),
        '9');
  });
}
