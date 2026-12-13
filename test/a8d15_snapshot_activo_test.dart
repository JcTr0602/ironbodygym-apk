// 1.50 A8d-15: snapshotSuplemento normaliza `activo` — un
// flag bool/texto/double ya no tumba la ficha; el entero
// 0/1 de siempre queda idéntico.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/detalle_suplemento.dart';

void main() {
  test('activo en sus formas', () {
    expect(snapshotSuplemento({'activo': 1})['activo'], 1);
    expect(snapshotSuplemento({'activo': 0})['activo'], 0);
    expect(snapshotSuplemento({'activo': true})['activo'], 1);
    expect(snapshotSuplemento({'activo': false})['activo'], 0);
    expect(snapshotSuplemento({'activo': '1'})['activo'], 1);
    expect(snapshotSuplemento({'activo': 1.0})['activo'], 1);
    // Basura no parseable: queda null (la ficha lo lee como
    // inactivo, sin lanzar).
    expect(snapshotSuplemento({'activo': 'si'})['activo'], isNull);
    // Sin la clave, no se inventa.
    expect(snapshotSuplemento({}).containsKey('activo'), isFalse);
  });
}
