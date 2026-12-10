/// P-GES-48 (Gestión 1.48): bandeja y ficha de invitados —
/// todos los reportes decidibles, fusión de páginas por id
/// y error con caché dicho «actualizando datos guardados».
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/invitados.dart';
import 'package:ironbody_gym/ui/invitados.dart';

InvitadoResumen _inv(String id) => InvitadoResumen(
      id: id,
      nombre: 'Inv $id',
      telefono: '51234567',
      estado: 'activo',
      diasRestantes: 10,
    );

void main() {
  test('la ficha lista TODOS los reportes pendientes, no solo el primero',
      () {
    final d = InvitadoDetalle(
      id: 'i1',
      nombre: 'Ana',
      telefono: '51234567',
      estado: 'activo',
      plus: PlusDetalle(
        estado: 'vencido',
        historial: [
          PlusHistorialItem(
              tipo: 'reporte_pendiente',
              fecha: DateTime(2026, 12, 9),
              montoCup: 1000),
          PlusHistorialItem(
              tipo: 'reporte_confirmado',
              fecha: DateTime(2026, 12, 8),
              montoCup: 1000),
          PlusHistorialItem(
              tipo: 'reporte_pendiente',
              fecha: DateTime(2026, 12, 10),
              montoCup: 2000),
        ],
      ),
    );
    final pendientes = reportesPendientesDe(d);
    expect(pendientes.length, 2);
    expect(pendientes.every((e) => e.esReportePendiente), isTrue);
  });

  test('sin reportes pendientes la lista es vacía (sin inventar)', () {
    const d = InvitadoDetalle(
      id: 'i2',
      nombre: 'Luis',
      telefono: '51234567',
      estado: 'activo',
    );
    expect(reportesPendientesDe(d), isEmpty);
  });

  test('la paginación fusiona por id sin duplicar filas', () {
    final fusion = fusionarPaginaInvitados(
      [_inv('a'), _inv('b')],
      [_inv('b'), _inv('c')],
    );
    expect(fusion.map((i) => i.id), ['a', 'b', 'c']);
  });

  test('el error con caché se dice «actualizando datos guardados»', () {
    expect(textoErrorConCacheInvitados(fueRed: true),
        contains('Actualizando datos guardados'));
    expect(textoErrorConCacheInvitados(fueRed: true),
        isNot(contains('Sin conexión')));
    expect(textoErrorConCacheInvitados(fueRed: false),
        contains('última lista guardada'));
  });
}
