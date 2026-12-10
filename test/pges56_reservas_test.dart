import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/reservas.dart';

ReservaVista vista(String estado, String? expira) => ReservaVista(
      id: 1,
      clienteId: 1,
      clienteNombre: 'Ana',
      suplementoId: 1,
      suplementoNombre: 'Creatina',
      suplementoEnEspejo: true,
      cantidad: 1,
      precioUnitario: 100,
      moneda: 'CUP',
      monedaVigente: 'CUP',
      precioVigente: 100,
      estado: estado,
      creadaTs: '2026-12-01T00:00:00Z',
      expiraEn: expira,
      notaResolucion: null,
    );

void main() {
  final ahora = DateTime.utc(2026, 12, 10, 12);
  group('P-GES-56 estadoEfectivo: vencida manda', () {
    test('reservada con plazo pasado es vencida', () {
      expect(vista('reservada', '2026-12-10T11:00:00Z')
          .estadoEfectivo(ahora), 'vencida');
    });
    test('solicitada con plazo pasado es vencida', () {
      expect(vista('solicitada', '2026-12-09T11:00:00Z')
          .estadoEfectivo(ahora), 'vencida');
    });
    test('reservada vigente conserva su estado', () {
      expect(vista('reservada', '2026-12-11T11:00:00Z')
          .estadoEfectivo(ahora), 'reservada');
    });
    test('un estado terminal no se convierte en vencida', () {
      expect(vista('pagada', '2026-12-01T11:00:00Z')
          .estadoEfectivo(ahora), 'pagada');
    });
    test('sin fecha de expiración no vence', () {
      expect(vista('reservada', null).estadoEfectivo(ahora),
          'reservada');
    });
    test('la etiqueta de vencida existe', () {
      expect(etiquetaEstadoReserva('vencida'), 'Vencida');
    });
  });
}
