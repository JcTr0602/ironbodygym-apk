import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/nomina_calc.dart';

void main() {
  test('A9b-11: idTolerante exige finito y entero exacto', () {
    expect(NominaCalc.idTolerante(double.infinity), isNull);
    expect(NominaCalc.idTolerante(double.nan), isNull);
    expect(NominaCalc.idTolerante('10.9'), isNull);
    expect(NominaCalc.idTolerante(10.5), isNull);
    expect(NominaCalc.idTolerante(10), 10);
    expect(NominaCalc.idTolerante(10.0), 10);
    expect(NominaCalc.idTolerante('10'), 10);
    expect(NominaCalc.idTolerante('10.0'), 10);
    expect(NominaCalc.idTolerante('x'), isNull);
  });
}
