// 1.50 S2-3 (A10-08·a): cierre SIN código — la recomendada
// es CONSERVAR 2×12 s + local en signOut (la revocación
// remota manda; reducirlo exige OK explícito del dueño,
// que no consta). Este test fija el criterio para que un
// futuro «optimizar el cierre» no lo rebaje en silencio.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-08·a · signOut conserva 2 intentos ×12 s + local', () {
    final src = File('lib/auth.dart').readAsStringSync();
    final i = src.indexOf('var remotoOk = false;');
    expect(i, greaterThan(0));
    final tramo = src.substring(i, i + 1500);
    expect(tramo.contains('intento <= 2'), isTrue);
    expect(tramo.contains('.timeout(const Duration(seconds: 12))'),
        isTrue);
    expect(tramo.contains('SignOutScope.local'), isTrue);
  });
}
