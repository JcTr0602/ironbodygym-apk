/// 1.39 (Hydrogen H-03, adjudicado CONFIRMADO): el
/// módulo «Por recoger» tenía dos defectos — su InkWell
/// vivía DENTRO del acolchado de la Tarjeta, así que el
/// perímetro de la tarjeta era zona muerta al dedo (la
/// corrección M1-06 se aplicó a «Cobrado hoy» vía
/// Tarjeta.onTap y no a esta), y su subtítulo largo
/// («En mano de los entrenadores · ver entregas
/// pendientes») envolvía varias líneas en la columna
/// del 38 % del mosaico y estiraba el módulo hermano.
///
/// La corrección: Tarjeta.onTap como la hermana (la
/// tarjeta entera es la puerta, con la llave
/// 'hoy-por-recoger' sobre la Tarjeta) y subtítulo
/// corto en el mosaico; el detalle vive en su pantalla.
///
/// Verificación: contratos de fuente sobre _zonaDinero.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final home = File('lib/ui/home.dart').readAsStringSync();
  final ini = home.indexOf('Widget moduloPendiente()');
  final fin = home.indexOf('return Column(', ini);
  final modulo = home.substring(ini, fin);

  group('H-03: «Por recoger» tocable entera y breve', () {
    test('la puerta es Tarjeta.onTap, sin InkWell '
        'interior', () {
      expect(modulo, contains('onTap: () => _ir(const PendienteScreen())'));
      expect(modulo, isNot(contains('child: InkWell(')));
    });

    test('la llave vive sobre la Tarjeta', () {
      expect(modulo,
          contains("key: const ValueKey('hoy-por-recoger'),"));
    });

    test('el subtítulo del mosaico es el corto', () {
      expect(modulo, contains("'En mano de entrenadores'"));
      // El literal largo que se pintaba en el Text.
      expect(modulo,
          isNot(contains("'En mano de los entrenadores · '")));
    });
  });
}
