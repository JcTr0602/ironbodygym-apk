// 1.50 (A3c-21): la descarga de fotos va en streaming
// con tope — el contrato queda pinchado: tope holgado
// para una foto real (20 MB) y muy por debajo del límite
// total de la caché.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/fotos.dart';

void main() {
  test('A3c-21 · tope de descarga individual', () {
    expect(FotoCache.maxBytesDescarga, 20 * 1024 * 1024);
    expect(FotoCache.maxBytesDescarga,
        lessThan(FotoCache.maxBytes ~/ 4));
  });
}
