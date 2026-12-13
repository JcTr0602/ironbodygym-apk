// 1.50 A9a-23: token por intento de guardado, no por contenido.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/nomina_bonos.dart';

void main() {
  test('el token se reutiliza dentro del intento y rota al cerrarlo', () {
    final t = TokenIntentoGuardado();
    final a = t.tomar();
    expect(t.tomar(), a); // reintento del mismo intento
    t.rotar();
    final b = t.tomar();
    expect(b, isNot(a)); // intento nuevo, token nuevo
    expect(t.tomar(), b);
  });
  test('dos intentos con el mismo contenido tienen tokens distintos', () {
    final t1 = TokenIntentoGuardado();
    final t2 = TokenIntentoGuardado();
    expect(t1.tomar(), isNot(t2.tomar()));
  });
}
