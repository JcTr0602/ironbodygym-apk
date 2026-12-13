// 1.50 A8b-21: monto estricto en precio/comisión/saldo.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/servicios.dart';

void main() {
  test('num pasa y texto numérico recuperable se parsea', () {
    expect(montoEstrictoServicio(1500), 1500.0);
    expect(montoEstrictoServicio(1500.5), 1500.5);
    expect(montoEstrictoServicio('1500'), 1500.0);
    expect(montoEstrictoServicio(' 1500,50 '), 1500.5);
  });
  test('lo demás es null (sin confirmar), nunca 0 supuesto', () {
    expect(montoEstrictoServicio(null), isNull);
    expect(montoEstrictoServicio('abc'), isNull);
    expect(montoEstrictoServicio(true), isNull);
    expect(montoEstrictoServicio(''), isNull);
  });
  test('el cast viejo reventaba con int: la vía estricta no', () {
    // En Dart, (5 as double?) lanza; montoEstrictoServicio(5) no.
    expect(() => montoEstrictoServicio(5), returnsNormally);
  });
}
