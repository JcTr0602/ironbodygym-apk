/// P-GES-64 (1.48, F-COM): tarjetas y recibos veraces —
/// validación de datos obligatorios antes del «PAGADO» y
/// el «pagado hasta» que dejó AQUEL cobro.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/tarjetas_wa.dart';

void main() {
  group('erroresDatosTarjetaRecibo', () {
    test('un recibo completo no tiene errores', () {
      expect(
          erroresDatosTarjetaRecibo(
            cliente: 'Ana Pérez',
            metodo: 'Efectivo',
            total: 4000,
            fechaIso: '2026-12-01',
            pagadoHastaIso: '2027-01-01',
          ),
          isEmpty);
    });

    test('cada dato obligatorio que falta se nombra', () {
      final e = erroresDatosTarjetaRecibo(
        cliente: ' ',
        metodo: '',
        total: 0,
        fechaIso: 'no-es-fecha',
        pagadoHastaIso: '',
      );
      expect(e, hasLength(5));
    });

    test('importe no finito o negativo es inválido', () {
      expect(
          erroresDatosTarjetaRecibo(
            cliente: 'Ana',
            metodo: 'Efectivo',
            total: double.nan,
            fechaIso: '2026-12-01',
            pagadoHastaIso: '2027-01-01',
          ),
          isNotEmpty);
      expect(
          erroresDatosTarjetaRecibo(
            cliente: 'Ana',
            metodo: 'Efectivo',
            total: -5,
            fechaIso: '2026-12-01',
            pagadoHastaIso: '2027-01-01',
          ),
          isNotEmpty);
    });
  });

  group('pagadoHastaDeAquelCobro', () {
    test('el pago trae su resultante: ese manda', () {
      final r = pagadoHastaDeAquelCobro(
        pagosCliente: [
          {'fecha': '2026-03-05', 'pagado_hasta': '2026-04-05'},
          {'fecha': '2026-04-05', 'pagado_hasta': '2026-05-05'},
        ],
        fechaCobroIso: '2026-03-05T10:00:00',
        pagadoHastaActual: '2026-05-05',
      );
      expect(r, '2026-04-05');
    });

    test('con pagos posteriores y sin resultante: no se certifica',
        () {
      final r = pagadoHastaDeAquelCobro(
        pagosCliente: [
          {'fecha': '2026-03-05'},
          {'fecha': '2026-04-05'},
        ],
        fechaCobroIso: '2026-03-05',
        pagadoHastaActual: '2026-05-05',
      );
      expect(r, isNull);
    });

    test('siendo el último cobro, el vigente es el suyo', () {
      final r = pagadoHastaDeAquelCobro(
        pagosCliente: [
          {'fecha': '2026-03-05'},
        ],
        fechaCobroIso: '2026-03-05',
        pagadoHastaActual: '2026-04-05',
      );
      expect(r, '2026-04-05');
    });

    test('sin fecha de cobro legible: null', () {
      expect(
          pagadoHastaDeAquelCobro(
            pagosCliente: const [],
            fechaCobroIso: '',
            pagadoHastaActual: '2026-04-05',
          ),
          isNull);
    });
  });
}
