// 1.50 S2-3 (A10-12·a): detección común por unión de
// marcadores para los mensajes de usuario; textos
// separados por contexto (login ≠ cambio de clave).
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auth.dart';
import 'package:ironbody_gym/marcadores_error.dart';
import 'package:ironbody_gym/sis_admin.dart';

void main() {
  test('unión: RetryableFetch es red en ambos contextos', () {
    expect(esErrorDeRed('AuthRetryableFetchException'), isTrue);
    expect(mensajeErrorCambioClave('AuthRetryableFetchException'),
        contains('Sin conexión'));
    expect(palabraErrorLogin('AuthRetryableFetchException'),
        contains('Sin conexión'));
  });

  test('textos separados por contexto', () {
    expect(mensajeErrorCambioClave('Invalid login credentials'),
        'Tu contraseña actual no es correcta.');
    expect(palabraErrorLogin('Invalid login credentials'),
        'Usuario o contraseña incorrectos.');
    expect(palabraErrorLogin('timeout'), contains('tardó demasiado'));
    expect(mensajeErrorCambioClave('otra cosa'),
        contains('No se pudo cambiar'));
  });
}
