/// Gestión 1.39 · G-A-07 — el candado programa su
/// reevaluación a la caducidad del bloqueo vigente.
///
/// El servicio no admite reloj falso (su hora es la estimada
/// del servidor, CD-02), así que la regresión se fija sobre
/// el CÁLCULO DEL PLAZO (función pura) y sobre la evaluación
/// que lo alimenta: un bloqueo cuya caducidad ya pasó para
/// la hora estimada no se devuelve vigente — por eso la
/// reevaluación inmediata al vencer no puede girar en bucle.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/acceso_bloqueo.dart';

void main() {
  final ahora = DateTime.utc(2026, 11, 23, 12, 0, 0);

  BloqueoVigente bloqueo(DateTime? expira) => BloqueoVigente(
        alcance: 'global',
        objetivo: null,
        mensaje: 'Pausa de prueba',
        expiraEn: expira,
      );

  group('G-A-07 · plazoReevaluacionExpiracion', () {
    test('sin bloqueo no hay plazo', () {
      expect(plazoReevaluacionExpiracion(null, ahora), isNull);
    });

    test('bloqueo manual (sin caducidad) no hay plazo', () {
      expect(plazoReevaluacionExpiracion(bloqueo(null), ahora),
          isNull);
    });

    test('caducidad futura: el plazo es la diferencia '
        'contra la hora estimada', () {
      expect(
          plazoReevaluacionExpiracion(
              bloqueo(ahora.add(const Duration(minutes: 5))), ahora),
          const Duration(minutes: 5));
    });

    test('caducidad ya pasada: plazo cero (reevaluar ya)',
        () {
      expect(
          plazoReevaluacionExpiracion(
              bloqueo(ahora.subtract(const Duration(minutes: 5))),
              ahora),
          Duration.zero);
    });

    test('caducidad exacta ahora: plazo cero', () {
      expect(plazoReevaluacionExpiracion(bloqueo(ahora), ahora),
          Duration.zero);
    });
  });

  group('G-A-07 · la evaluación que alimenta el plazo', () {
    Map<String, dynamic> fila(String expiraTs) => {
          'alcance': 'global',
          'app': 'ambas',
          'activo': 1,
          'expira_ts': expiraTs,
          'mensaje': 'Pausa de prueba',
        };

    test('antes de caducar: vigente con su expiraEn (hay '
        'plazo que programar)', () {
      final b = evaluarBloqueoLocal(
        [fila('2026-11-23T12:05:00.000Z')],
        telegramId: 123,
        ahoraServidor: ahora,
      );
      expect(b, isNotNull);
      expect(b!.expiraEn, DateTime.utc(2026, 11, 23, 12, 5));
      expect(plazoReevaluacionExpiracion(b, ahora),
          const Duration(minutes: 5));
    });

    test('al caducar para la hora estimada: ya no vigente '
        '(la reevaluación programada lo levanta y no '
        'reprograma)', () {
      final b = evaluarBloqueoLocal(
        [fila('2026-11-23T12:05:00.000Z')],
        telegramId: 123,
        ahoraServidor: DateTime.utc(2026, 11, 23, 12, 5),
      );
      expect(b, isNull);
      expect(plazoReevaluacionExpiracion(b, ahora), isNull);
    });
  });
}
