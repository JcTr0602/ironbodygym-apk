/// 1.41 · Cazadores de las correcciones del pase Neon
/// N141-03 (Mostrador), adjudicadas en ADJ_N141-03:
/// -01 las claves de «recogido sin aplicar» fuera del
///     roster (bloqueado/de baja con exceso vivo) tienen
///     fila huérfana en el panel: su dinero no
///     desaparece de la foto ni del total.
/// -02 la guarda de banda vacía mira el panel entero
///     (!_recogidasPanel.isEmpty): paridad 1:1 entre la
///     guarda y la fuente que pinta.
/// -03 la frescura sale del reparto flex de la segunda
///     línea (el turno es el único hijo flex) y su
///     padding izquierdo solo existe con turno delante.
/// -04 el aire superior de hoy-accion vuelve a depender
///     solo de accionVisible (M1-08): nada de hueco
///     muerto cuando hay dinero y el día está limpio.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/home.dart'
    show filasRecogidasPanel, tidsSinAplicarFueraDeRoster;

void main() {
  group('N141-03-01 · filas huérfanas del panel', () {
    test('las claves fuera del roster se detectan en '
        'ambas monedas, sin duplicar', () {
      final h = tidsSinAplicarFueraDeRoster(
        enRoster: const [1, 2],
        sinAplicarCup: const {2: 100.0, 9: 4000.0},
        sinAplicarUsd: const {9: 10.0, 7: 25.0},
      );
      expect(h.length, 2);
      expect(h, containsAll(<int>[9, 7]),
          reason: 'el bloqueado (9) y el de baja (7) no '
              'pueden caer del panel');
    });

    test('sin claves fuera del roster, no hay huérfanas',
        () {
      expect(
          tidsSinAplicarFueraDeRoster(
            enRoster: const [1],
            sinAplicarCup: const {1: 500.0},
            sinAplicarUsd: const {},
          ),
          isEmpty);
    });

    test('la huérfana resuelta tiene su fila con el '
        'exceso, aunque su pendiente del roster sea 0',
        () {
      final filas = filasRecogidasPanel(
        opciones: [
          (telegramId: 1, nombre: 'Duany', pendiente: 0.0),
          // La opción huérfana que resuelve
          // cargarOpcionesHuerfanasRecogida.
          (telegramId: 9, nombre: 'Bloqueado', pendiente: 0.0),
        ],
        pendienteUsdPorTid: const {},
        sinAplicarCup: const {9: 4000.0},
        sinAplicarUsd: const {},
      );
      expect(filas.length, 1);
      expect(filas.single.telegramId, 9);
      expect(filas.single.sinAplicarCup, 4000);
    });

    test('contrato de fuente: la carga del panel pide '
        'las huérfanas y consulta su USD', () {
      final home = File('lib/ui/home.dart').readAsStringSync();
      final i = home.indexOf('Future<void> _cargarRecogidasPanel()');
      final j = home.indexOf('Future<void> _cargarBuzonDueno()');
      expect(i, greaterThanOrEqualTo(0));
      expect(j, greaterThan(i));
      final carga = home.substring(i, j);
      expect(carga, contains('tidsSinAplicarFueraDeRoster('));
      expect(carga, contains('cargarOpcionesHuerfanasRecogida('));
      expect(carga, contains('for (final o in opcionesPanel)'),
          reason: 'el pendienteEntregaUsd se consulta '
              'también para las huérfanas, no solo para '
              'el roster');
      final recogida =
          File('lib/ui/recogida.dart').readAsStringSync();
      expect(recogida, contains('cargarOpcionesHuerfanasRecogida'),
          reason: 'la resolución vive junto a las demás '
              'fuentes de la foto');
    });
  });

  group('N141-03-02 · la guarda de la banda y su fuente', () {
    test('contrato de fuente: _bandaDineroVacia mira el '
        'panel entero, no solo el sin-aplicar', () {
      final home = File('lib/ui/home.dart').readAsStringSync();
      final i = home.indexOf('bool get _bandaDineroVacia');
      expect(i, greaterThanOrEqualTo(0));
      final guarda = home.substring(i, home.indexOf(';', i));
      expect(guarda, contains('_recogidasPanel.isEmpty'),
          reason: 'una fila que nace del «en mano» (la '
              'venta de servicio aún en cola) también es '
              'contenido: la banda no puede esconderse '
              'con filas reales');
      expect(guarda, isNot(contains('sinAplicarCup > 0.01')),
          reason: 'el término parcial viejo dejaba fuera '
              'enManoCup/enManoUsd');
    });
  });
}
