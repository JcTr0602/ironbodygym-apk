// 20×20 TRAMO 5 · Grupo 12 (precios-y-parseo-tienda):
// pines del parser único de la casa y del simulador
// bloqueado sin rendimiento real (M14-01).
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/estadisticas_servicios.dart';

void main() {
  group('T5·G12 parser único (m025a-04/m035-05/m088-02)', () {
    test('«1.500» y «1,500» son mil quinientos', () {
      expect(parsearMontoTeclado('1.500'), 1500);
      expect(parsearMontoTeclado('1,500'), 1500);
    });
    test('«1.250,50» y «1,250.50» son 1250.50', () {
      expect(parsearMontoTeclado('1.250,50'), 1250.50);
      expect(parsearMontoTeclado('1,250.50'), 1250.50);
    });
    test('enteros y decimales simples, sin cambios', () {
      expect(parsearMontoTeclado('600'), 600);
      expect(parsearMontoTeclado('99.5'), 99.5);
      expect(parsearMontoTeclado(' 250 '), 250);
    });
    test('ilegible o vacío: null (nunca un número falso)', () {
      expect(parsearMontoTeclado('abc'), isNull);
      expect(parsearMontoTeclado(''), isNull);
      expect(parsearMontoTeclado('1.2.3'), isNull);
    });
  });

  group('T5·G12 simulador sin rendimiento (M14-01)', () {
    test('rendimiento 0 o negativo: no hay simulación', () {
      expect(
          simularPrecios(
              costoBote: 3000,
              rendimiento: 0,
              precioSinAgua: 600,
              precioConAgua: 900,
              costoAgua: 220),
          isNull);
      expect(
          simularPrecios(
              costoBote: 3000,
              rendimiento: -2,
              precioSinAgua: 600,
              precioConAgua: 900,
              costoAgua: 220),
          isNull);
    });
    test('con rendimiento real: costo y márgenes de siempre', () {
      final sim = simularPrecios(
          costoBote: 3000,
          rendimiento: 30,
          precioSinAgua: 600,
          precioConAgua: 900,
          costoAgua: 220)!;
      expect(sim.costoPorDosis, 100);
      expect(sim.margenSinAgua, 500);
      expect(sim.margenConAgua, 580);
    });
    test('costo 0 con rendimiento real SÍ simula (dato posible)', () {
      final sim = simularPrecios(
          costoBote: 0,
          rendimiento: 30,
          precioSinAgua: 600,
          precioConAgua: 900,
          costoAgua: 220)!;
      expect(sim.costoPorDosis, 0);
      expect(sim.margenSinAgua, 600);
    });
  });
}
