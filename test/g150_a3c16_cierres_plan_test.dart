/// 1.50 · A3c-16: los `catch (_) {}` de _cierresPendientes /
/// _guardarCierresPendientes (planes_solicitudes.dart) se
/// tragaban los fallos de SharedPreferences sin rastro y el
/// marcador de reintento F1F-18 se perdía en silencio. Ahora
/// el best-effort se conserva pero con AppLog.aviso.
/// (Contrato de fuente: las funciones son privadas y su
/// camino feliz exige la RPC de Supabase; el patrón de
/// contratos de fuente es el de la casa para esta capa.)
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/planes_solicitudes.dart').readAsStringSync();

  String cuerpo(String desde, String hasta) =>
      src.substring(src.indexOf(desde), src.indexOf(hasta));

  test('A3c-16 · la lectura de cierres pendientes avisa al fallar '
      'y sigue devolviendo el conjunto vacío', () {
    final c = cuerpo('Future<Set<String>> _cierresPendientes()',
        'Future<void> _guardarCierresPendientes');
    expect(c.contains('catch (_) {}'), isFalse);
    expect(c.contains('catch (_) {\n      return {};'), isFalse,
        reason: 'el catch mudo de la lectura es el defecto');
    expect(c.contains("AppLog.aviso('planes', "
        "'cierres_pendientes_lectura_fallo'"), isTrue);
    expect(c.contains('return {};'), isTrue,
        reason: 'el best-effort no cambia: fallo = sin '
            'marcadores conocidos, como antes');
  });

  test('A3c-16 · el guardado de cierres pendientes avisa al fallar',
      () {
    final c = cuerpo('Future<void> _guardarCierresPendientes',
        'Future<bool> intentarMarcarAtendidaCliente');
    expect(c.contains('catch (_) {}'), isFalse,
        reason: 'el catch mudo del guardado es el defecto');
    expect(c.contains("AppLog.aviso('planes', "
        "'cierres_pendientes_guardado_fallo'"), isTrue);
  });
}
