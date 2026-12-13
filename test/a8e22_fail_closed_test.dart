// 1.50 A8e-22: para el NO-dueño, una reserva cuyo cliente
// NO está en el espejo cuenta como protegida (fail-closed)
// en la bandeja, el conteo y la reserva viva; el dueño lo
// ve todo.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/reservas.dart';

Map<String, dynamic> _reserva(int clienteId) => {
      'id': 10,
      'cliente_id': clienteId,
      'suplemento_id': 1,
      'estado': 'solicitada',
      'cantidad': 1,
      'precio_unitario': 500,
      'moneda': 'CUP',
      'creada_ts': '2026-12-12T10:00:00Z',
    };

final _sups = [
  {'id': 1, 'nombre': 'Proteína'},
];

void main() {
  test('bandeja: cliente ausente no se ve para el entrenador', () {
    final b = construirBandeja([_reserva(99)], const [], _sups,
        esDueno: false);
    expect(b.solicitadas, isEmpty);
    final bd = construirBandeja([_reserva(99)], const [], _sups,
        esDueno: true);
    expect(bd.solicitadas.length, 1);
  });

  test('conteo: cliente ausente no cuenta para el entrenador', () {
    expect(
        contarSolicitadasVisibles([_reserva(99)], const [],
            esDueno: false),
        0);
    expect(
        contarSolicitadasVisibles([_reserva(99)], const [],
            esDueno: true),
        1);
  });

  test('reserva viva: cliente ausente → ninguna para el '
      'entrenador', () {
    final v = reservaVivaDeCliente(
      reservas: [_reserva(99)],
      clientes: const [],
      suplementos: _sups,
      clienteId: 99,
      ahora: DateTime.utc(2026, 12, 12, 11),
      esDueno: false,
    );
    expect(v, isNull);
  });
}
