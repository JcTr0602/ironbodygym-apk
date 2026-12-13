// 1.50 S2-4 (A10-25·n): token de secuencia en las recargas de
// Auditoría, Auditoría silenciosa y Lista de incidencias.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/secuencia_recarga.dart';

void main() {
  test('A10-25·n · solo la última recarga es vigente', () {
    final t = TokenRecarga();
    final a = t.siguiente();
    final b = t.siguiente();
    expect(t.esVigente(a), isFalse);
    expect(t.esVigente(b), isTrue);
    expect(t.ultimo, b);
    for (final f in [
      'lib/ui/auditoria.dart',
      'lib/ui/auditoria_silenciosa.dart',
      'lib/ui/incidencias/lista_incidencias.dart',
    ]) {
      final src = File(f).readAsStringSync();
      expect(src.contains('TokenRecarga'), isTrue, reason: f);
      expect(src.contains('_tokenCarga.siguiente()'), isTrue, reason: f);
      expect(src.contains('_tokenCarga.esVigente(token)'), isTrue, reason: f);
    }
  });
}
