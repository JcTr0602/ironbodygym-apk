/// Pieza 3 (1.48): «2 meses» y «3 meses» directos en el
/// selector de Periodo del cobro.
///
/// La selección «2 meses» produce un PeriodoSel mensual con
/// meses=2 y el monto del motor (tarifa del cliente y del
/// método × meses), para adulto y menor, en efectivo y en
/// transferencia. Las entradas directas nunca son
/// preselección: nacen del tipo mensual/menores y el asiento
/// es el de siempre (UN pago, periodo mensual, meses = N).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/tipos_pago.dart';
import 'package:ironbody_gym/ui/dialogo_pago.dart';

const _precios = <String, double>{
  'mensual': 4000,
  'menores': 3000,
  'transfer': 5000,
  'semanal': 1000,
  'quincenal': 2000,
};

const _mensual = TipoPago(
    id: 'mensual', nombre: 'Mensualidad', monto: 4000, dias: 30);
const _menores = TipoPago(
    id: 'menores',
    nombre: 'Mensualidad menores',
    monto: 3000,
    dias: 30,
    soloMenores: true);

PeriodoSel _sel(TipoPago tipo, String metodo, int meses,
        {bool menor = false}) =>
    periodoSelDeCobro(
      tipoSel: tipo,
      metodo: metodo,
      meses: meses,
      diasTexto: '',
      montoTexto: '',
      esCasa: false,
      esMenor: menor,
      preciosMapa: _precios,
      filasEspecial: const [],
    );

void main() {
  group('entradas directas: valor y parseo', () {
    test('valor y parseo son inversos', () {
      expect(valorPeriodoDirecto('mensual', 2), 'mensual:2');
      expect(valorPeriodoDirecto('menores', 3), 'menores:3');
      final p = parsePeriodoDirecto('menores:3');
      expect(p?.tipoId, 'menores');
      expect(p?.meses, 3);
    });

    test('los valores que no son entrada directa dan null', () {
      expect(parsePeriodoDirecto('mensual'), isNull);
      expect(parsePeriodoDirecto('personalizado'), isNull);
      expect(parsePeriodoDirecto('mensual:x'), isNull);
      expect(parsePeriodoDirecto(':2'), isNull);
    });

    test('solo mensual y menores generan entradas directas', () {
      expect(esTipoMensualDeCobro('mensual'), isTrue);
      expect(esTipoMensualDeCobro('menores'), isTrue);
      expect(esTipoMensualDeCobro('semanal'), isFalse);
      expect(esTipoMensualDeCobro('oferta_50'), isFalse);
      expect(kMesesDirectosPeriodo, [2, 3]);
    });

    test('etiqueta en el formato de la lista, precio del motor', () {
      expect(etiquetaPeriodoDirecto('Mensualidad', 2, 4000),
          'Mensualidad · 2 meses · 8.000 CUP');
      expect(etiquetaPeriodoDirecto('Mensualidad menores', 3, 3000),
          'Mensualidad menores · 3 meses · 9.000 CUP');
    });
  });

  group('la selección produce el asiento de siempre', () {
    test('adulto efectivo: 2 meses = 8.000, 3 meses = 12.000', () {
      final s2 = _sel(_mensual, 'efectivo', 2);
      expect(s2.periodo, 'mensual');
      expect(s2.meses, 2);
      expect(s2.monto, 8000);
      final s3 = _sel(_mensual, 'efectivo', 3);
      expect(s3.meses, 3);
      expect(s3.monto, 12000);
    });

    test('adulto transferencia: 2 meses = 10.000, 3 = 15.000',
        () {
      expect(_sel(_mensual, 'transferencia', 2).monto, 10000);
      expect(_sel(_mensual, 'transferencia', 3).monto, 15000);
    });

    test('menor: 2 meses = 6.000 y 3 meses = 9.000 (su tarifa)',
        () {
      final s2 = _sel(_menores, 'efectivo', 2, menor: true);
      expect(s2.periodo, 'mensual');
      expect(s2.meses, 2);
      expect(s2.monto, 6000);
      expect(_sel(_menores, 'efectivo', 3, menor: true).monto, 9000);
    });

    test('la tarifa especial manda por método y se multiplica '
        'por los meses', () {
      final s = periodoSelDeCobro(
        tipoSel: _menores,
        metodo: 'efectivo',
        meses: 2,
        diasTexto: '',
        montoTexto: '',
        esCasa: false,
        esMenor: true,
        preciosMapa: _precios,
        filasEspecial: const [
          {
            'activa': 1,
            'periodo': 'mensual',
            'monto_efectivo': 2800,
            'monto_transferencia': null,
          }
        ],
      );
      expect(s.monto, 5600);
      expect(s.escalon, 'especial');
    });

    test('sin entrada directa, 1 mes sigue siendo el base', () {
      final s = _sel(_mensual, 'efectivo', 1);
      expect(s.meses, 1);
      expect(s.monto, 4000);
    });
  });
}
