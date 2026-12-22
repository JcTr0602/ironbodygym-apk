import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/detalle_suplemento.dart';

void main() {
  group('P-GES-53 snapshotSuplemento', () {
    test('normaliza números que vienen como texto', () {
      final s = snapshotSuplemento({
        'id': 3,
        'nombre': 'Creatina',
        'stock': '12',
        'precio': '3.000,50',
      });
      // «3.000,50» no es un número Dart: se conserva el texto
      // (el parseo de miles vive en el editor, no aquí); el
      // stock entero sí se normaliza a número.
      expect(s['stock'], 12);
      expect(s['precio'], 3000.5,
          reason: '1.53 (T5 m025a-04): el snapshot PARSEA el '
              'texto con el parser único y guarda el número; '
              'el texto crudo ya no viaja como precio');
      expect(s['nombre'], 'Creatina');
    });
    test('nombre ausente no rompe la ficha', () {
      final s = snapshotSuplemento({'id': 1});
      expect(s['nombre'], 'Sin nombre');
    });
    test('es una copia: mutar el snapshot no toca la fila', () {
      final crudo = {'id': 1, 'nombre': 'X', 'stock': 5};
      final s = snapshotSuplemento(crudo);
      s['stock'] = 99;
      expect(crudo['stock'], 5);
    });
    test('los números ya numéricos pasan intactos', () {
      final s = snapshotSuplemento({'stock': 7, 'precio': 250.5});
      expect(s['stock'], 7);
      expect(s['precio'], 250.5);
    });
  });
}
