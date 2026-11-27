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
/// E3-G (dirección G-A aprobada por Jc el 2026-11-26,
/// REDISENO_PRINCIPAL_MEDALLAS.md §3): el módulo se
/// jubiló como tarjeta — «Por recoger» es la segunda
/// cifra de la BANDA del dinero y su puerta es el
/// InkWell que envuelve la cifra ENTERA (rótulo, cifra
/// y subtítulo) con la llave 'hoy-por-recoger' sobre
/// él: la intención de H-03 (nada de zona muerta en la
/// superficie que se lee como puerta, subtítulo corto)
/// se conserva en la forma nueva.
///
/// Verificación: contratos de fuente sobre
/// _cifraPendienteBanda.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final home = File('lib/ui/home.dart').readAsStringSync();
  final ini = home.indexOf('Widget _cifraPendienteBanda()');
  final fin = home.indexOf('Widget _filaMiniMes', ini);
  final modulo = home.substring(ini, fin);

  group('H-03: «Por recoger» tocable entera y breve', () {
    test('la puerta es el InkWell que envuelve la '
        'cifra entera', () {
      expect(
          modulo,
          contains(
              'onTap: () => _ir(const PendienteScreen())'));
      expect(modulo, contains("Text('Por recoger'"),
          reason: 'el rótulo vive DENTRO de la puerta: '
              'no hay perímetro mudo en la cifra');
    });

    test('la llave vive sobre la puerta', () {
      expect(modulo,
          contains("key: const ValueKey('hoy-por-recoger'),"));
    });

    test('el subtítulo de la banda es el corto', () {
      expect(modulo, contains("'En mano de entrenadores'"));
      // El literal largo que se pintaba en el Text.
      expect(modulo,
          isNot(contains("'En mano de los entrenadores · '")));
    });
  });
}
