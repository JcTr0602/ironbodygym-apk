/// 1.54 (banco 1.53, H3): la pausa de descarga por Wi-Fi se
/// dice en pantalla («Esperando Wi-Fi») y apagar el
/// interruptor la reanuda sin salir. Aquí se caza el
/// predicado puro pausaPorWifi sobre el motivo persistido.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/actualizador_descarga.dart';
import 'package:ironbody_gym/actualizador_estado.dart';
import 'package:ironbody_gym/ui/actualizar_app_screen.dart';

EstadoDescarga _estado(String? motivo) => EstadoDescarga(
      releaseId: 'r1',
      versionCode: 116,
      sizeBytes: 100,
      downloadedBytes: 0,
      sha256: 'x',
      fase: FaseDescarga.pausada,
      motivoPausa: motivo,
    );

void main() {
  group('pausaPorWifi', () {
    test('motivo wifi: true', () {
      expect(pausaPorWifi(_estado(MotivoPausaDescarga.wifi.name)), isTrue);
    });

    test('motivo usuario: false', () {
      expect(
          pausaPorWifi(_estado(MotivoPausaDescarga.usuario.name)), isFalse);
    });

    test('motivo corte: false', () {
      expect(pausaPorWifi(_estado(MotivoPausaDescarga.corte.name)), isFalse);
    });

    test('sin motivo (estados viejos): false', () {
      expect(pausaPorWifi(_estado(null)), isFalse);
    });

    test('estado null: false', () {
      expect(pausaPorWifi(null), isFalse);
    });

    test('el texto de la causa es el aprobado', () {
      expect(
        textoPausaPorWifi,
        'Esperando Wi-Fi — la descarga sigue sola cuando te '
        'conectes a una red Wi-Fi.',
      );
    });
  });
}
