// 1.50 A9b-14: la foto de nómina no finge comisiones.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/adelantos.dart';
import 'package:ironbody_gym/nomina_foto.dart';

FotoNominaMes _foto({required bool calculadas}) => (
      tarifa: 150,
      comisionesCalculadas: calculadas,
      comisionDosis: const {},
      personas: const {
        'duany': (id: 'd', telegramId: 1, nombre: 'Duany'),
        'gabriel': (id: 'g', telegramId: 2, nombre: 'Gabriel'),
      },
      eventosPorEnt: const {},
      libroMes: const {},
      liquidadas: const {
        'duany': EstadoLiquidacionNomina.noLiquidada,
        'gabriel': EstadoLiquidacionNomina.noLiquidada,
      },
      confirmaciones: const {},
    );

void main() {
  test('sin comisiones calculadas el neto a pagar es null (no un número falso)',
      () {
    expect(
        netoTotalDueno(_foto(calculadas: false),
            clientesPagados: 10, bonos: const []),
        isNull);
    expect(
        netoTotalDueno(_foto(calculadas: true),
            clientesPagados: 10, bonos: const []),
        isNotNull);
  });
}
