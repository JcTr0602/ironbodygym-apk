/// P-GES-65 (1.48, F-COM): campañas — conteos por
/// audiencia con causas de exclusión (la deduplicación es
/// siempre por teléfono).
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/acceso_app_cache.dart';
import 'package:ironbody_gym/ui/campana_wa.dart';

AccesoCliente acceso(int id, String tel,
        {bool activo = true, DateTime? ultimo}) =>
    AccesoCliente(
      clienteId: id,
      nombre: 'Cliente $id',
      telefono: tel,
      activo: activo,
      intentosFallidos: 0,
      bloqueadoHasta: null,
      estaBloqueado: false,
      ultimoAccesoEn: ultimo,
      createdAt: null,
    );

void main() {
  group('conteoAudienciaCampana', () {
    test('cada causa de exclusión se cuenta una vez', () {
      final todos = [
        acceso(1, '51234567'), // incluido
        acceso(2, '51234567'), // mismo teléfono: duplicado
        acceso(3, ''), // sin teléfono
        acceso(238, '57654321'), // cuenta de prueba de la casa
        acceso(4, '58765432'), // ya recibió hoy
        acceso(5, '59876543', ultimo: DateTime(2026, 12, 1)), // ya activó
        acceso(6, '51112233', activo: false), // fuera del grupo
      ];
      final c = conteoAudienciaCampana(
        todos: todos,
        audiencia: 'sin_activar',
        enviadosHoy: {4},
      );
      expect(c['candidatos'], 5);
      expect(c['incluidos'], 1);
      expect(c['duplicados'], 1);
      expect(c['sin_telefono'], 1);
      expect(c['pruebas'], 1);
      expect(c['ya_enviados'], 1);
    });

    test('la audiencia «activos» incluye a quien ya activó', () {
      final todos = [
        acceso(5, '59876543', ultimo: DateTime(2026, 12, 1)),
      ];
      final c = conteoAudienciaCampana(
        todos: todos,
        audiencia: 'activos',
        enviadosHoy: const {},
      );
      expect(c['candidatos'], 1);
      expect(c['incluidos'], 1);
    });
  });
}
