import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/buzon_dueno.dart';

/// F3B-41 · Buzón del dueño: bandeja ordenada por severidad.
void main() {
  group('F3B-41 · partesPorSeveridad', () {
    test('ordena comprobar > reservas > adelantos > rellenos', () {
      const b = ConteoBuzon(
        reservas: 2,
        adelantos: 1,
        rellenos: 3,
        conciliaciones: 1,
        verificado: true,
      );
      expect(
        b.partesPorSeveridad.map((p) => p.destino).toList(),
        [
          DestinoBuzon.conciliaciones,
          DestinoBuzon.reservas,
          DestinoBuzon.adelantos,
          DestinoBuzon.rellenos,
        ],
      );
    });

    test('partes (texto) conserva el orden de conteo de siempre', () {
      const b = ConteoBuzon(reservas: 1, conciliaciones: 1);
      expect(b.partes.map((p) => p.destino).toList(),
          [DestinoBuzon.reservas, DestinoBuzon.conciliaciones]);
      expect(b.textoCompleto,
          '1 reserva por responder · 1 transferencia por comprobar');
    });

    test('sin pendientes no hay partes ni severidades', () {
      const b = ConteoBuzon();
      expect(b.partesPorSeveridad, isEmpty);
      expect(b.hay, isFalse);
    });

    test('cada parte no-cero lleva su severidad declarada', () {
      const b = ConteoBuzon(
          reservas: 1, adelantos: 1, rellenos: 1, conciliaciones: 1);
      final sev = {for (final p in b.partes) p.destino: p.severidad};
      expect(sev[DestinoBuzon.conciliaciones], 0);
      expect(sev[DestinoBuzon.reservas], 1);
      expect(sev[DestinoBuzon.adelantos], 2);
      expect(sev[DestinoBuzon.rellenos], 3);
    });
  });
}
