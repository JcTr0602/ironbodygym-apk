// 1.50 (A1-17·c): tope anti-goteo del bucle TUS =
// 3 × ceil(bytes/32 KB) + 20.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/sync.dart';

void main() {
  test('A1-17·c · fórmula del tope de vueltas TUS', () {
    expect(topeVueltasTus(0), 20);
    expect(topeVueltasTus(32768), 23);
    expect(topeVueltasTus(32769), 26);
    // Una foto de 5 MB: 3*160+20 = 500 vueltas holgadas.
    expect(topeVueltasTus(5 * 1024 * 1024), 500);
  });
}
