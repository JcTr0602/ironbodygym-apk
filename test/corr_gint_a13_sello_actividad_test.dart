/// CORR-GINT A-13 (G-INT-16, adjudicación del pase Neon
/// de integración de Gestión): el sello de actividad
/// compara INSTANTES, no horas de pared.
///
/// - La marca se persiste con isoHabana() (desplazamiento
///   explícito) y se lee con instanteDeMarcaActividad:
///   las marcas legadas ingenuas (pared habanera sin
///   zona, escritas por versiones anteriores) se
///   interpretan como pared habanera, no en la zona del
///   aparato.
/// - selloActividadPermiteSalto exige diferencia no
///   negativa y < 24 h: una marca en el futuro (reloj
///   adelantado) ya no congela el feed.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/tiempo.dart';

void main() {
  group('instanteDeMarcaActividad', () {
    test('null, vacío y basura no denotan instante', () {
      expect(instanteDeMarcaActividad(null), isNull);
      expect(instanteDeMarcaActividad(''), isNull);
      expect(instanteDeMarcaActividad('no-es-fecha'), isNull);
    });

    test('la marca nueva (con desplazamiento) es su '
        'instante exacto', () {
      // 2026-11-26 12:00 en La Habana (estándar, -05:00)
      // = 17:00 UTC.
      expect(instanteDeMarcaActividad('2026-11-26T12:00:00-05:00'),
          DateTime.utc(2026, 11, 26, 17, 0));
      expect(instanteDeMarcaActividad('2026-11-26T17:00:00Z'),
          DateTime.utc(2026, 11, 26, 17, 0));
    });

    test('la marca legada ingenua se lee como pared '
        'habanera, en invierno y en verano', () {
      expect(instanteDeMarcaActividad('2026-11-26T12:00:00.000'),
          DateTime.utc(2026, 11, 26, 17, 0));
      // Julio: horario de verano (-04:00).
      expect(instanteDeMarcaActividad('2026-07-15T12:00:00.000'),
          DateTime.utc(2026, 7, 15, 16, 0));
    });

    test('ida y vuelta: lo que isoHabana escribe, la '
        'lectura devuelve al mismo instante', () {
      final pared = DateTime(2026, 11, 26, 12, 0);
      expect(instanteDeMarcaActividad(isoHabana(pared)),
          instanteUtcDeHabana(pared));
    });
  });

  group('selloActividadPermiteSalto · ventana [0, 24 h)', () {
    final ahora = DateTime.utc(2026, 11, 26, 17, 0);

    bool salta(DateTime? avance) => selloActividadPermiteSalto(
        sellosIguales: true,
        hayFeedGuardado: true,
        ultimoAvance: avance,
        ahora: ahora);

    test('marca en el FUTURO ya no salta (antes congelaba '
        'el feed)', () {
      expect(salta(ahora.add(const Duration(hours: 1))), isFalse);
      expect(salta(ahora.add(const Duration(days: 30))), isFalse);
    });

    test('instante exacto y dentro de la ventana: salta', () {
      expect(salta(ahora), isTrue);
      expect(
          salta(ahora
              .subtract(const Duration(hours: 23, minutes: 59))),
          isTrue);
    });

    test('24 h exactas o más: no salta', () {
      expect(salta(ahora.subtract(const Duration(hours: 24))),
          isFalse);
    });
  });

  test('contrato de fuente: persistencia con isoHabana y '
      'comparación contra ahoraUtcReal', () {
    final sync = File('lib/sync.dart').readAsStringSync();
    expect(
        sync.contains("await _db.setMeta('sync_estado_actividad_seq_ts',\n"
            '                  isoHabana(ahoraHabana()));'),
        isTrue);
    expect(
        sync.contains('ultimoAvance: instanteDeMarcaActividad(avanceTxt)'),
        isTrue);
    expect(sync.contains('ahora: ahoraUtcReal(),'), isTrue);
  });
}
