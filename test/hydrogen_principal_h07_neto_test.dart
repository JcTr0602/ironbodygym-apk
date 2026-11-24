/// 1.39 (Hydrogen H-07, adjudicado CONFIRMADO): el neto
/// de nómina (res[18]) era la única lectura del lote
/// cuyo fallo se conservaba EN SILENCIO — null dejaba la
/// cifra anterior (o el 0 inicial) sin bandera alguna,
/// mientras su fila vecina (res[16]) sí marcaba
/// _pagaronMesSinLeer y lo decía en su detalle.
///
/// La corrección: bandera equivalente
/// (_pagoEntrenadoresNetoSinLeer) — la fila lo dice en
/// su detalle y las dos compuertas que esconden la zona
/// o afirman el día en cero la respetan, como la de
/// res[16].
///
/// Verificación: contratos de fuente sobre home.dart.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final home = File('lib/ui/home.dart').readAsStringSync();

  group('H-07: el neto sin leer se marca y se dice', () {
    test('la bandera existe y la carga la mantiene', () {
      expect(home, contains('bool _pagoEntrenadoresNetoSinLeer = false;'));
      expect(home, contains('_pagoEntrenadoresNetoSinLeer = false;'));
      expect(home, contains('_pagoEntrenadoresNetoSinLeer = true;'));
    });

    test('la fila lo dice en su detalle', () {
      expect(
          home,
          contains('detalle: _pagoEntrenadoresNetoSinLeer\n'
              "                    ? 'No se pudo leer el neto del mes'"));
    });

    test('la zona no se esconde por el fallo de lectura',
        () {
      expect(home, contains('!_pagoEntrenadoresNetoSinLeer\n'
          '            ? null'));
    });

    test('el día en cero no se afirma con el neto sin '
        'leer', () {
      expect(home,
          contains('_pagoEntrenadoresNeto <= 0 &&\n'
              '      !_pagoEntrenadoresNetoSinLeer &&'));
    });
  });
}
