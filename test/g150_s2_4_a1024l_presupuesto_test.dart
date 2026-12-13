// 1.50 S2-4 (A10-24·l): null/no utilizable = fuera de
// presupuesto; se comprime (calidad y ancho progresivo)
// hasta encajar en el presupuesto, que no cambia.
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:ironbody_gym/ui/imagen_anuncio.dart';

void main() {
  test('A10-24·l · una foto ruidosa enorme termina encajando', () async {
    final rnd = Random(42);
    final im = img.Image(width: 2000, height: 1500);
    for (final px in im) {
      px.setRgb(rnd.nextInt(256), rnd.nextInt(256), rnd.nextInt(256));
    }
    final crudos = Uint8List.fromList(img.encodePng(im));
    final res = await comprimirImagenAnuncio(crudos);
    expect(res, isNotNull);
    expect(res!.bytes.length, lessThanOrEqualTo(bytesMaxImagenAnuncio));
    expect(imagenAnuncioDentroDePresupuesto(res.bytes), isTrue);
  });

  test('A10-24·l · bytes no utilizables no caben ni comprimen', () async {
    expect(imagenAnuncioDentroDePresupuesto(Uint8List(0)), isFalse);
    expect(
        imagenAnuncioDentroDePresupuesto(
            Uint8List.fromList(List.filled(100, 7))),
        isFalse);
    expect(await comprimirImagenAnuncio(Uint8List.fromList([1, 2, 3])),
        isNull);
  });
}
