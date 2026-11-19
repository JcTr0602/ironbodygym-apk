/// 1.37 — carril Carnet, micro textos, búsqueda en Listas
/// y CAMPO-G3. Cada grupo llega con su fila:
/// - Contrato único de carnet (parte Gestión de SRV-02).
/// - 137-24: búsqueda de Listas tolerante (tildes y tokens).
/// - 137-27: la figura se llama «congelación» en todo texto
///   visible (antes convivía con «pausa»).
/// - 137-31: explicacionOp explica el rechazo por diseño
///   (CAMPO-15) como tal.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/errores_sync.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/ui/buscar.dart';
import 'package:ironbody_gym/ui/ficha_congelacion.dart';
import 'package:ironbody_gym/ui/listas.dart';

void main() {
  group('contrato único de carnet (validarCarnet)', () {
    test('6 dígitos: válido (la fecha se avisa aparte)', () {
      expect(validarCarnet('950220'), isTrue);
      // Fecha imposible en el de 6: la forma vale; el aviso
      // sin bloquear es de carnetFechaInvalida (decisión de
      // Jc 2026-10-22: un tecleo no impide inscribir).
      expect(validarCarnet('122303'), isTrue);
      expect(carnetFechaInvalida('122303'), isTrue);
    });

    test('11 con fecha AAMMDD real en los 6 primeros: válido', () {
      expect(validarCarnet('95022012345'), isTrue);
      expect(validarCarnet('00022912345'), isTrue); // 2000 bisiesto
    });

    test('11 sin fecha real: no es un carnet', () {
      expect(validarCarnet('95131012345'), isFalse); // mes 13
      expect(validarCarnet('01022912345'), isFalse); // 2001 no bisiesto
    });

    test('otras longitudes: no son un carnet', () {
      expect(validarCarnet(''), isFalse);
      expect(validarCarnet('12345'), isFalse);
      expect(validarCarnet('9502201'), isFalse); // 7
      expect(validarCarnet('9502201234'), isFalse); // 10
      expect(validarCarnet('950220123456'), isFalse); // 12
    });

    test('se limpian los no dígitos antes de juzgar', () {
      expect(validarCarnet('950220 12345'), isTrue);
      expect(validarCarnet('95-02-20'), isTrue);
    });
  });

  group('137-24 · coincideBusquedaListas tolerante', () {
    test('sin tildes: «jose» encuentra a «José»', () {
      expect(
          coincideBusquedaListas({'nombre': 'José Pérez'}, 'jose'),
          isTrue);
      expect(
          coincideBusquedaListas({'nombre': 'Jose Pérez'}, 'josé'),
          isTrue);
    });

    test('por tokens en cualquier orden', () {
      expect(
          coincideBusquedaListas(
              {'nombre': 'Juan Pérez'}, 'perez juan'),
          isTrue);
      expect(
          coincideBusquedaListas(
              {'nombre': 'Juan Pérez'}, 'PÉREZ   juan'),
          isTrue);
    });

    test('un token ausente no coincide', () {
      expect(
          coincideBusquedaListas(
              {'nombre': 'Juan Pérez'}, 'perez luis'),
          isFalse);
      expect(
          coincideBusquedaListas({'nombre': 'José Pérez'}, 'pedro'),
          isFalse);
    });

    test('la vía de dígitos del teléfono no cambia', () {
      expect(
          coincideBusquedaListas(
              {'nombre': 'Ana', 'telefono': '58191577'}, '5819'),
          isTrue);
      expect(
          coincideBusquedaListas(
              {'nombre': 'Ana', 'telefono': '58191577'}, '9999'),
          isFalse);
    });
  });

  group('137-27 · la figura se llama «congelación»', () {
    test('el cierre de la ficha ya no dice «pausa»', () {
      final t = textoCierreCongelacion(
          hoy: DateTime(2026, 11, 19),
          inicio: DateTime(2026, 11, 14));
      expect(t, contains('La congelación terminó ayer'));
      expect(t, contains('los 5 días'));
      expect(t, isNot(contains('pausa')));
    });

    test('el chip de la fila dice EN CONGELACIÓN', () {
      final chip = chipEstadoFila(
          dias: -5, pagadoHasta: '2026-11-14', enPausa: true);
      expect(chip.texto, 'EN CONGELACIÓN · no vence mientras dura');
    });
  });

  group('137-31 · explicacionOp y el rechazo por diseño', () {
    test('CAMPO-15 se explica como diseño, no como fallo', () {
      final e = explicacionOp(
        estado: 'rechazada',
        error: 'el liquidado es el propio dueño: su efectivo '
            'no entra al pendiente a entregar y no se liquida',
      );
      expect(e.motivo, contains('No es un fallo'));
      expect(e.motivo, contains('propio dueño'));
      expect(e.accion, contains('reconócela'));
    });

    test('otro rechazo de negocio conserva su motivo', () {
      final e = explicacionOp(
        estado: 'rechazada',
        error: 'el cliente tiene una deuda previa sin saldar',
      );
      expect(e.motivo, 'el cliente tiene una deuda previa sin saldar');
    });
  });
}
