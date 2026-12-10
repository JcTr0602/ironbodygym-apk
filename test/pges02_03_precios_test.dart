/// P-GES-02 + P-GES-03 (1.48): el motor de precios no cobra
/// con importes de reserva viejos y sus avisos dicen la verdad.
///
/// - Clave ausente/inválida, periodo o método desconocidos →
///   PrecioNoDisponible (nunca el literal 2000/1500/2500/600/1200).
/// - Invariante: monto finito > 0 fuera de Casa.
/// - La especial sin monto para el método elegido AVISA y
///   nombra el escalón que de verdad rigió.
/// - «Se aplica tarifa normal» solo cuando el escalón es el
///   estándar; con un menor tras vencer la especial, el aviso
///   dice «tarifa de menores».
/// - El aviso de menores dice la diferencia contra su tarifa.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/precio_cobro.dart';

const _precios = <String, double>{
  'mensual': 4000,
  'menores': 3000,
  'transfer': 5000,
  'semanal': 1000,
  'quincenal': 2000,
};
const _hoy = '2026-12-01';

PrecioCobro _cobro({
  String periodo = 'mensual',
  String metodo = 'efectivo',
  bool esCasa = false,
  bool menor = false,
  Map<String, double> precios = _precios,
  Map<String, dynamic>? especial,
  double? oferta,
}) =>
    calcularPrecioCobro(
      periodo: periodo,
      metodo: metodo,
      esCasa: esCasa,
      esMenor: menor,
      precios: precios,
      especial: especial,
      montoOferta: oferta,
      hoyHabana: _hoy,
    );

void main() {
  group('P-GES-02: sin precios inventados', () {
    test('con el mapa vigente completo cobra lo de siempre', () {
      expect(_cobro().monto, 4000);
      expect(_cobro(metodo: 'transferencia').monto, 5000);
      expect(_cobro(periodo: 'semanal').monto, 1000);
      expect(_cobro(periodo: 'quincenal').monto, 2000);
      expect(_cobro(menor: true).monto, 3000);
    });

    test('falta la clave mensual → PrecioNoDisponible', () {
      final sin = {..._precios}..remove('mensual');
      expect(() => _cobro(precios: sin),
          throwsA(isA<PrecioNoDisponible>()));
    });

    test('falta la clave de menores → PrecioNoDisponible', () {
      final sin = {..._precios}..remove('menores');
      expect(() => _cobro(precios: sin, menor: true),
          throwsA(isA<PrecioNoDisponible>()));
    });

    test('falta transfer/semanal/quincenal → PrecioNoDisponible',
        () {
      for (final (clave, llamada) in <(String, PrecioCobro Function())>[
        ('transfer', () => _cobro(metodo: 'transferencia')),
        ('semanal', () => _cobro(periodo: 'semanal')),
        ('quincenal', () => _cobro(periodo: 'quincenal')),
      ]) {
        final sin = {..._precios}..remove(clave);
        expect(() => _cobro(precios: sin), throwsA(isA<PrecioNoDisponible>()),
            reason: clave);
        expect(llamada, isNotNull);
      }
    });

    test('clave en cero o negativa → PrecioNoDisponible', () {
      expect(() => _cobro(precios: {..._precios, 'mensual': 0}),
          throwsA(isA<PrecioNoDisponible>()));
      expect(() => _cobro(precios: {..._precios, 'mensual': -5}),
          throwsA(isA<PrecioNoDisponible>()));
    });

    test('periodo desconocido no cae a mensual: lanza', () {
      expect(() => _cobro(periodo: 'bimestral'),
          throwsA(isA<PrecioNoDisponible>()));
      expect(() => _cobro(periodo: 'diario'),
          throwsA(isA<PrecioNoDisponible>()));
    });

    test('método desconocido en mensual: lanza', () {
      expect(() => _cobro(metodo: 'tarjeta'),
          throwsA(isA<PrecioNoDisponible>()));
    });

    test('oferta inválida (0, negativa, NaN) no se cobra', () {
      expect(() => _cobro(oferta: 0),
          throwsA(isA<PrecioNoDisponible>()));
      expect(() => _cobro(oferta: -100),
          throwsA(isA<PrecioNoDisponible>()));
      expect(() => _cobro(oferta: double.nan),
          throwsA(isA<PrecioNoDisponible>()));
    });

    test('especial con monto 0 no se cobra: lanza', () {
      expect(
          () => _cobro(especial: {
                'periodo': 'mensual',
                'monto_efectivo': 0,
              }),
          throwsA(isA<PrecioNoDisponible>()));
    });

    test('Casa sigue en 0 sin exigir claves', () {
      final r = _cobro(esCasa: true, precios: const {});
      expect(r.monto, 0);
      expect(r.escalon, 'casa');
    });
  });

  group('P-GES-03: avisos que dicen la verdad', () {
    test('especial sin monto para el método avisa y nombra el '
        'escalón real', () {
      final r = _cobro(especial: {
        'periodo': 'mensual',
        'monto_efectivo': 3500,
        'monto_transferencia': null,
      }, metodo: 'transferencia');
      expect(r.monto, 5000);
      expect(r.escalon, 'estandar');
      expect(r.avisos.join(' '), contains('no tiene monto para transferencia'));
      expect(r.avisos.join(' '), contains('tarifa normal'));
    });

    test('especial sin monto en efectivo para un menor: avisa '
        'que rige la tarifa de menores', () {
      final r = _cobro(menor: true, especial: {
        'periodo': 'mensual',
        'monto_efectivo': null,
        'monto_transferencia': 4500,
      });
      expect(r.monto, 3000);
      expect(r.escalon, 'menores');
      expect(r.avisos.join(' '), contains('tarifa de menores'));
    });

    test('especial vencida de un menor: NO dice «tarifa normal», '
        'dice la de menores', () {
      final r = _cobro(menor: true, especial: {
        'periodo': 'mensual',
        'monto_efectivo': 2500,
        'vigente_hasta': '2026-11-01',
      });
      expect(r.monto, 3000);
      expect(r.avisos.join(' '), contains('vencida'));
      expect(r.avisos.join(' '), contains('tarifa de menores'));
      expect(r.avisos.join(' '), isNot(contains('tarifa normal')));
    });

    test('especial vencida de un adulto: sí dice «tarifa normal»',
        () {
      final r = _cobro(especial: {
        'periodo': 'mensual',
        'monto_efectivo': 2500,
        'vigente_hasta': '2026-11-01',
      });
      expect(r.monto, 4000);
      expect(r.avisos.join(' '), contains('tarifa normal'));
    });

    test('menor con especial: el aviso dice la diferencia contra '
        'su tarifa', () {
      final r = _cobro(menor: true, especial: {
        'periodo': 'mensual',
        'monto_efectivo': 2800,
      });
      expect(r.monto, 2800);
      expect(r.escalon, 'especial');
      final txt = r.avisos.join(' ');
      expect(txt, contains('3.000'));
      expect(txt, contains('200'));
    });

    test('oferta más barata que menores: el aviso trae ambos '
        'importes', () {
      final r = _cobro(menor: true, oferta: 2000);
      expect(r.monto, 2000);
      expect(r.escalon, 'oferta');
      final txt = r.avisos.join(' ');
      expect(txt, contains('2.000'));
      expect(txt, contains('3.000'));
    });
  });
}
