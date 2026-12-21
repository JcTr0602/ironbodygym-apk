// 20×20 · Tramo 4 · Grupo 8 (conversion-invitados):
// S04-60, S04-80 y S04-85. Pines de fuente sobre
// invitados.dart: las tres guardas viven donde la pieza
// las pide.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/invitados.dart').readAsStringSync();

  group('S04-60 · la rama en línea comprueba la conversión previa', () {
    test('la comprobación del store existe en las dos ramas', () {
      // La rama sin conexión (M6-03) y la rama en línea
      // (T4) leen el store antes de preparar otra.
      final lecturas = 'ConversionInvitadoStore().leer(det.id)'
          .allMatches(s)
          .length;
      expect(lecturas, greaterThanOrEqualTo(1));
      expect(s, contains('previaEnLinea'));
      expect(
          s,
          contains(
              'await ConversionInvitadoStore().leer(detalle.id)'));
      // Y va ANTES de preparar la del servidor.
      final iCheck = s.indexOf('previaEnLinea');
      final iPrep = s.indexOf('_svc.prepararConversion(detalle)');
      expect(iCheck, greaterThan(0));
      expect(iPrep, greaterThan(iCheck));
    });
  });

  group('S04-80 · la caché no resucita la conversión reconciliada', () {
    test('la época existe y la vía fresca la avanza', () {
      expect(s, contains('int _localEpoch = 0;'));
      expect(s, contains('final epoch = _localEpoch;'));
      expect(s, contains('epoch != _localEpoch'));
      expect(s, contains('_localEpoch++;'));
    });
  });

  group('S04-85 · el modo caché se respeta en la presentación', () {
    test('la tarjeta del dueño se oculta en caché', () {
      final i = s.indexOf('_tarjetaAccionesDueno(d)');
      final tramo = s.substring(i - 500, i);
      expect(tramo, contains('!_offlineCache'));
    });

    test('reanudar y cancelar se deshabilitan sin vía offline', () {
      // Dos cancelar (preparada y revisarFallo) + reanudar.
      final guardas = '(_offlineCache &&'
          .allMatches(s)
          .length;
      expect(guardas, greaterThanOrEqualTo(3));
      expect(s, contains('!(_local?.nacidaOffline ?? false)'));
    });

    test('sincronizar no se ofrece accionable en caché', () {
      expect(s, contains('(_actuando || _offlineCache)'));
    });
  });
}
