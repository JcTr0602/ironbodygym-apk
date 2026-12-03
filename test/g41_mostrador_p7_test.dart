/// 1.41 · G41-MOSTRADOR pieza 7 (pedido de Jc,
/// 2026-11-30): «Registrar recogida» en la vista
/// principal, dentro del panel EL DINERO, con la
/// posición de efectivo por entrenador (en mano por
/// entregar · recogido sin aplicar, por moneda) y el
/// total de lo recogido sin aplicar.
///
/// - filasRecogidasPanel cruza el roster con las dos
///   monedas y deja solo a quien tiene alguna cifra.
/// - La puerta del panel abre el MISMO flujo
///   compartido de Caja (registrarRecogidaDesdeRoster)
///   — contrato de fuente.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/home.dart' show filasRecogidasPanel;

void main() {
  group('filasRecogidasPanel (pieza 7)', () {
    test('cruza monedas y conserva solo a quien '
        'tiene alguna cifra', () {
      final filas = filasRecogidasPanel(
        opciones: [
          (telegramId: 1, nombre: 'Duany', pendiente: 3200.0),
          (telegramId: 2, nombre: 'Gabriel', pendiente: 0.0),
          (telegramId: 3, nombre: 'Sin Nada', pendiente: 0.0),
        ],
        pendienteUsdPorTid: const {2: 20.0},
        sinAplicarCup: const {1: 5000.0},
        sinAplicarUsd: const {},
      );
      expect(filas.length, 2,
          reason: 'el entrenador en doble cero no '
              'aparece');
      final duany = filas.firstWhere((f) => f.telegramId == 1);
      expect(duany.enManoCup, 3200);
      expect(duany.sinAplicarCup, 5000);
      expect(duany.enManoUsd, 0);
      final gabriel = filas.firstWhere((f) => f.telegramId == 2);
      expect(gabriel.enManoCup, 0);
      expect(gabriel.enManoUsd, 20,
          reason: 'su USD le da fila aunque el CUP '
              'esté en cero');
    });

    test('quien solo tiene recogido sin aplicar '
        'también tiene fila (nunca invisible)', () {
      final filas = filasRecogidasPanel(
        opciones: [
          (telegramId: 7, nombre: 'Adelantado', pendiente: 0.0),
        ],
        pendienteUsdPorTid: const {},
        sinAplicarCup: const {7: 4000.0},
        sinAplicarUsd: const {},
      );
      expect(filas.length, 1);
      expect(filas.single.sinAplicarCup, 4000);
      expect(filas.single.enManoCup, 0);
    });

    test('roster vacío: sin filas', () {
      expect(
          filasRecogidasPanel(
            opciones: const [],
            pendienteUsdPorTid: const {},
            sinAplicarCup: const {},
            sinAplicarUsd: const {},
          ),
          isEmpty);
    });
  });

  test('contrato de fuente: la puerta de la principal '
      'abre el flujo compartido y la zona vive en la '
      'banda, ya sin botón propio', () {
    final home = File('lib/ui/home.dart').readAsStringSync();
    expect(home, contains('registrarRecogidaDesdeRoster(context)'),
        reason: 'el MISMO flujo de Caja, sin duplicar');
    // 1.43 (campo de Jc, 2026-12-03): el botón de la
    // banda se retiró; la puerta única es la baldosa
    // del Dock, que corre por _registrarRecogidaPanel.
    expect(home, isNot(contains("ValueKey('hoy-registrar-recogida')")),
        reason: 'sin botón duplicado dentro de la banda');
    expect(home, contains('_registrarRecogidaPanel()'));
    expect(home, contains('_zonaRecogidas()'));
    expect(home, contains('_cargarRecogidasPanel()'));
    expect(home, contains('recogidoSinAplicarPorEntrenador'),
        reason: 'la foto del panel sale de la fórmula '
            'visible de recogida.dart');
  });
}
