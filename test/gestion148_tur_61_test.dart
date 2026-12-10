/// P-GES-61 (Gestión 1.48, F-TUR): horario del gym con
/// cargador único tipado, semana normalizada 1..7 y parser
/// HH:MM único.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/horario_gym.dart';

Map<String, dynamic> _fila(int ds,
        {bool abierto = true,
        String? a1 = '06:00:00',
        String? c1 = '12:00:00',
        String? a2 = '14:00:00',
        String? c2 = '20:00:00'}) =>
    {
      'dia_semana': ds,
      'abierto': abierto,
      'apertura_1': a1,
      'cierre_1': c1,
      'apertura_2': a2,
      'cierre_2': c2,
    };

List<Map<String, dynamic>> _semana() =>
    [for (var i = 1; i <= 7; i++) _fila(i)];

void main() {
  group('minutosDeHhMm / normalizarHhMm (parser único)', () {
    test('acepta HH:MM y HH:MM:SS del tipo TIME', () {
      expect(minutosDeHhMm('06:00'), 360);
      expect(minutosDeHhMm('06:00:00'), 360);
      expect(minutosDeHhMm('20:30'), 1230);
      expect(normalizarHhMm('06:00:00'), '06:00');
      expect(normalizarHhMm('7:05'), '07:05');
    });

    test('rechaza horas imposibles y basura', () {
      expect(minutosDeHhMm('25:00'), isNull);
      expect(minutosDeHhMm('06:99'), isNull);
      expect(minutosDeHhMm('06:00:99'), isNull);
      expect(minutosDeHhMm(''), isNull);
      expect(minutosDeHhMm(null), isNull);
      expect(minutosDeHhMm('seis'), isNull);
      expect(normalizarHhMm('25:99'), isNull);
    });
  });

  group('normalizarSemanaHorario (semana 1..7)', () {
    DiaHorario dia(int ds) =>
        DiaHorario(diaSemana: ds, nombre: 'D$ds');

    test('ordena una semana desordenada de lunes a domingo',
        () {
      final out = normalizarSemanaHorario(
          [dia(5), dia(1), dia(7), dia(3), dia(2), dia(6), dia(4)]);
      expect(out, isNotNull);
      expect(out!.map((d) => d.diaSemana), [1, 2, 3, 4, 5, 6, 7]);
    });

    test('dos lunes y ningún miércoles NO es una semana', () {
      expect(
        normalizarSemanaHorario(
            [dia(1), dia(1), dia(2), dia(4), dia(5), dia(6), dia(7)]),
        isNull,
      );
    });

    test('falta un día o sobra uno fuera de rango: null', () {
      expect(
          normalizarSemanaHorario([for (var i = 1; i <= 6; i++) dia(i)]),
          isNull);
      expect(
        normalizarSemanaHorario(
            [for (var i = 1; i <= 7; i++) dia(i), dia(8)]),
        isNull,
      );
    });
  });

  group('cargarHorarioGymUnico (cargador único tipado)', () {
    test('el servidor manda sobre la caché y el resultado '
        'conserva ambas fuentes', () async {
      final cacheJson = jsonEncode([
        for (final f in _semana()) f..['apertura_1'] = '05:00:00',
      ]);
      var cacheAvisada = false;
      final r = await cargarHorarioGymUnico(
        leerCacheCruda: () async => cacheJson,
        leerServidorCrudo: () async => _semana(),
        alTenerCache: (_) => cacheAvisada = true,
      );
      expect(cacheAvisada, isTrue);
      expect(r.origen, OrigenHorarioGym.servidor);
      expect(r.completo, isTrue);
      expect(r.dias.first.apertura1, '06:00');
      expect(r.diasCache!.first.apertura1, '05:00');
      expect(r.diasServidor!.first.apertura1, '06:00');
      expect(r.refrescoFallo, isFalse);
    });

    test('servidor caído: foto de caché y refrescoFallo', () async {
      final r = await cargarHorarioGymUnico(
        leerCacheCruda: () async => jsonEncode(_semana()),
        leerServidorCrudo: () async => throw Exception('sin red'),
      );
      expect(r.origen, OrigenHorarioGym.cache);
      expect(r.completo, isTrue);
      expect(r.refrescoFallo, isTrue);
      expect(r.diasServidor, isNull);
    });

    test('semana del servidor no normalizable no cuenta '
        'como dato', () async {
      final incompleta = [for (var i = 1; i <= 6; i++) _fila(i)];
      final r = await cargarHorarioGymUnico(
        leerCacheCruda: () async => jsonEncode(_semana()),
        leerServidorCrudo: () async => incompleta,
      );
      expect(r.diasServidor, isNull);
      expect(r.refrescoFallo, isTrue);
      expect(r.origen, OrigenHorarioGym.cache);
    });

    test('sin ninguna fuente: origen ninguno y lista vacía',
        () async {
      final r = await cargarHorarioGymUnico(
        leerCacheCruda: () async => null,
        leerServidorCrudo: () async => throw Exception('sin red'),
      );
      expect(r.origen, OrigenHorarioGym.ninguno);
      expect(r.dias, isEmpty);
      expect(r.completo, isFalse);
    });

    test('solo caché (siembra): no intenta el servidor',
        () async {
      var servidorLlamado = false;
      final r = await cargarHorarioGymUnico(
        incluirServidor: false,
        leerCacheCruda: () async => jsonEncode(_semana()),
        leerServidorCrudo: () async {
          servidorLlamado = true;
          return _semana();
        },
      );
      expect(servidorLlamado, isFalse);
      expect(r.origen, OrigenHorarioGym.cache);
      expect(r.refrescoFallo, isFalse);
    });
  });
}
