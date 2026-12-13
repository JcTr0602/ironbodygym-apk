// 1.50 S2-4 (A10-28·a): la forma inesperada en reportes Plus
// es error visible con reintento, nunca vacío-con-éxito.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/plus_reportes.dart';

void main() {
  test('A10-28·a · formaReportesPlusValida', () {
    expect(formaReportesPlusValida({'reportes': []}), isTrue);
    expect(formaReportesPlusValida({'pendientes': []}), isTrue);
    expect(formaReportesPlusValida(const []), isTrue);
    expect(formaReportesPlusValida({'reportes': 42}), isFalse);
    expect(formaReportesPlusValida({'reportes': {'no': 'lista'}}), isFalse);
    expect(formaReportesPlusValida({'otra': []}), isFalse);
    expect(formaReportesPlusValida(null), isFalse);
    expect(formaReportesPlusValida(42), isFalse);
    // El parser tolerante no cambia su contrato.
    expect(parsearReportesPlus({'reportes': 42}), isEmpty);
  });
}
