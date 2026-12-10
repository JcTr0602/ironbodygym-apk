/// P-GES-59 (Gestión 1.48, F-TUR): cobertura de hoy resuelta
/// una sola vez, suplencias solo donde aún se pueden y
/// suplentes por telegram_id.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/turnos_resolucion.dart';
import 'package:ironbody_gym/ui/turno_abrir.dart';

void main() {
  setUp(restablecerVentanasFranja);

  // 2026-12-07 = lunes; 12 = sábado; 13 = domingo.
  final lunes = DateTime(2026, 12, 7);
  final patron = <int, Map<String, String?>>{
    1: {'manana': 'Duany', 'tarde': 'Gabriel'},
    6: {'manana': 'Duany'},
  };

  group('resolverCoberturaDia (una sola resolución)', () {
    test('domingo sin franjas; sábado solo mañana', () {
      final dom = resolverCoberturaDia(
        fecha: DateTime(2026, 12, 13),
        patron: patron,
        excepciones: const {},
        aperturas: const [],
        aperturasDia: const [],
        cierres: const [],
      );
      expect(dom.franjas, isEmpty);
      final sab = resolverCoberturaDia(
        fecha: DateTime(2026, 12, 12),
        patron: patron,
        excepciones: const {},
        aperturas: const [],
        aperturasDia: const [],
        cierres: const [],
      );
      expect(sab.franjas.map((f) => f.franja), ['manana']);
      expect(sab.franjas.single.programado, 'Duany');
    });

    test('la apertura ajena viva desplaza al programado y la '
        'suplencia sale de la misma resolución', () {
      final cov = resolverCoberturaDia(
        fecha: lunes,
        patron: patron,
        excepciones: const {},
        aperturas: [
          (
            nombre: 'Gabriel',
            aperturaEn: DateTime(2026, 12, 7, 6, 5),
            viva: true,
            cubreA: 'Duany',
          ),
        ],
        aperturasDia: const [],
        cierres: const [],
      );
      final manana =
          cov.franjas.firstWhere((f) => f.franja == 'manana');
      expect(manana.programado, 'Duany');
      expect(manana.mostrado, 'Gabriel');
      expect(manana.cubriendo, isTrue);
      expect(manana.estado, 'abierto');
      expect(cov.suplencias, [(nombre: 'Gabriel', cubreA: 'Duany')]);
    });

    test('las entradas reales de la hoja salen de la misma '
        'lista que el estado de la franja', () {
      final cov = resolverCoberturaDia(
        fecha: lunes,
        patron: patron,
        excepciones: const {},
        aperturas: const [],
        aperturasDia: [
          {
            'entrenador_nombre': 'Duany',
            'turno': 'manana',
            'hora_apertura': '2026-12-07T06:02:00',
          },
        ],
        cierres: const [],
      );
      final manana =
          cov.franjas.firstWhere((f) => f.franja == 'manana');
      expect(manana.entradas, hasLength(1));
      expect(manana.entradas.single.nombre, 'Duany');
      expect(manana.entradas.single.cerrado, isFalse);
    });
  });

  group('franjasSuplenciables (hoy no empezada o futuro)', () {
    test('día pasado: ninguna', () {
      expect(
        franjasSuplenciables(
            DateTime(2026, 12, 6), DateTime(2026, 12, 7, 5, 0)),
        isEmpty,
      );
    });

    test('hoy antes de la mañana: ambas franjas', () {
      expect(
        franjasSuplenciables(lunes, DateTime(2026, 12, 7, 5, 30)),
        ['manana', 'tarde'],
      );
    });

    test('hoy con la mañana empezada: solo la tarde', () {
      expect(
        franjasSuplenciables(lunes, DateTime(2026, 12, 7, 7, 0)),
        ['tarde'],
      );
    });

    test('hoy con todo empezado: ninguna', () {
      expect(
        franjasSuplenciables(lunes, DateTime(2026, 12, 7, 15, 0)),
        isEmpty,
      );
    });

    test('futuro: todas las del día; domingo futuro: ninguna', () {
      expect(
        franjasSuplenciables(
            DateTime(2026, 12, 8), DateTime(2026, 12, 7, 18, 0)),
        ['manana', 'tarde'],
      );
      expect(
        franjasSuplenciables(
            DateTime(2026, 12, 13), DateTime(2026, 12, 7, 8, 0)),
        isEmpty,
      );
      // Sábado futuro: solo mañana.
      expect(
        franjasSuplenciables(
            DateTime(2026, 12, 12), DateTime(2026, 12, 7, 8, 0)),
        ['manana'],
      );
    });
  });

  group('normalizarSuplentesPorTelegram (P-GES-59)', () {
    test('dos entrenadores con el mismo nombre NO se fusionan',
        () {
      final out = normalizarSuplentesPorTelegram([
        (tid: 111, nombre: 'Alex'),
        (tid: 222, nombre: 'Alex'),
      ]);
      expect(out, hasLength(2));
      expect(out.map((s) => s.tid), containsAll([111, 222]));
    });

    test('el mismo telegram_id repetido cuenta una vez', () {
      final out = normalizarSuplentesPorTelegram([
        (tid: 111, nombre: 'Duany'),
        (tid: 111, nombre: 'Duany'),
        (tid: 222, nombre: 'Gabriel'),
      ]);
      expect(out, hasLength(2));
    });

    test('nombres vacíos fuera y orden alfabético', () {
      final out = normalizarSuplentesPorTelegram([
        (tid: 3, nombre: '  '),
        (tid: 2, nombre: 'Gabriel'),
        (tid: 1, nombre: 'duany'),
      ]);
      expect(out.map((s) => s.nombre), ['duany', 'Gabriel']);
    });
  });
}
