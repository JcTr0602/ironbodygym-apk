// v1.4.4 — Vista previa por pestañas: semáforo de membresía (espejo de
// Clientes, calculado contra la fecha del servidor) y formato de montos.
import 'dart:ui' show Color;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/vista_previa_cliente.dart';

void main() {
  group('semaforoVistaPrevia', () {
    test('sin fecha registrada', () {
      final s = semaforoVistaPrevia(null, '2026-10-21');
      expect(s.titulo, 'SIN FECHA REGISTRADA');
      expect(s.badge, 'Pendiente');
    });

    test('fecha no parseable → Pendiente (caza Clientes #11: una '
        'fecha ilegible NO es un Activo confirmado)', () {
      final s = semaforoVistaPrevia('pronto', '2026-10-21');
      expect(s.titulo, 'VENCE: pronto');
      expect(s.badge, 'Pendiente');
    });

    test('vencida hace 3 días (contra fecha del servidor)', () {
      final s = semaforoVistaPrevia('2026-10-18', '2026-10-21');
      expect(s.titulo, 'MENSUALIDAD VENCIDA');
      expect(s.subtitulo, contains('hace 3 días'));
      expect(s.badge, 'Vencido');
    });

    test('vence hoy', () {
      final s = semaforoVistaPrevia('2026-10-21', '2026-10-21');
      expect(s.titulo, 'VENCE HOY');
      expect(s.badge, 'Hoy');
      // Pedido de Jc (2026-10-21): vence hoy va en ROJO.
      // E1-G3: desde 1.36 (136-263) el rojo es el token de
      // la casa (AppColores.error), no el #EF5350 duplicado
      // que el semáforo traía de antes.
      expect(s.color, AppColores.error);
    });

    test('próximo a vencer (3 días, plural y singular)', () {
      final s = semaforoVistaPrevia('2026-10-24', '2026-10-21');
      expect(s.titulo, 'PRÓXIMO A VENCER');
      expect(s.subtitulo, contains('Quedan 3 días'));
      expect(s.badge, '3 días');
      final s1 = semaforoVistaPrevia('2026-10-22', '2026-10-21');
      expect(s1.subtitulo, contains('Quedan 1 día'));
      expect(s1.badge, '1 día');
    });

    test('sin fecha del servidor válida → SIN VERIFICAR (nunca el reloj local)',
        () {
      for (final fs in <String?>[null, '', 'no-es-fecha']) {
        final s = semaforoVistaPrevia('2026-10-21', fs);
        expect(s.titulo, 'ESTADO SIN VERIFICAR');
        expect(s.badge, 'Pendiente');
      }
    });

    test('cuota al día', () {
      final s = semaforoVistaPrevia('2026-11-18', '2026-10-21');
      expect(s.titulo, 'CUOTA AL DÍA');
      expect(s.subtitulo, contains('Tienes 28 días'));
      expect(s.badge, '+28 días');
    });

    test('borde: 5 días = próximo, 6 días = al día', () {
      expect(
          semaforoVistaPrevia('2026-10-26', '2026-10-21').titulo,
          'PRÓXIMO A VENCER');
      expect(semaforoVistaPrevia('2026-10-27', '2026-10-21').titulo,
          'CUOTA AL DÍA');
    });
  });

  group('formatoMonto', () {
    // 1.48 (F2A-13): contrato ACTUALIZADO a lo adjudicado —
    // el dinero de la previa usa el formato único de la
    // casa (fmtMonto): miles agrupados con «.» y decimales
    // con «,»; lo no numérico no se pinta como dinero.
    test('enteros con el formato de la casa (miles con «.»)', () {
      expect(formatoMonto(2000.0), '2.000');
      expect(formatoMonto(35), '35');
      expect(formatoMonto('2500'), '2.500');
    });

    test('decimales con «,» de la casa', () {
      expect(formatoMonto(35.5), '35,5');
      expect(formatoMonto(35.55), '35,55');
      expect(formatoMonto(0.25), '0,25');
    });

    test('nulo y no numérico no se pintan como dinero', () {
      expect(formatoMonto(null), '—');
      expect(formatoMonto('abc'), '—');
    });
  });

  group('fechaHumana', () {
    test('ISO → DD/MM/YYYY', () {
      expect(fechaHumana('2026-10-21'), '21/10/2026');
    });
    test('nulo → guion; texto raro pasa tal cual', () {
      expect(fechaHumana(null), '—');
      expect(fechaHumana('ayer'), 'ayer');
    });
  });
}
