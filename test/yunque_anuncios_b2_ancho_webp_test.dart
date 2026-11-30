/// YUNQUE 1.40 · B-2 — el presupuesto de la foto de un
/// anuncio (≤960 px de ancho, ≤150 KB; decisión J-07a de
/// Jc) se cumple MIDIENDO el resultado, no fiándolo a la
/// semántica de `minWidth/minHeight` del plugin WebP
/// (un mínimo, no un tope: una panorámica podía salir
/// con ancho >960 si pesaba poco).
///
/// La guarda `imagenAnuncioDentroDePresupuesto` decide la
/// aceptación de la vía WebP; si la rechaza por ancho, la
/// compresión cae al fallback JPEG, que recorta el ancho
/// explícitamente — eso último se ejercita aquí de punta
/// a punta (en tests el plugin no está y la compresión
/// ya cae al fallback).
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:ironbody_gym/ui/imagen_anuncio.dart';

Uint8List _png(int ancho, int alto, {bool ruido = false}) {
  final im = img.Image(width: ancho, height: alto);
  if (ruido) {
    final rnd = Random(7);
    for (final px in im) {
      px
        ..r = rnd.nextInt(256)
        ..g = rnd.nextInt(256)
        ..b = rnd.nextInt(256);
    }
  } else {
    img.fill(im, color: img.ColorRgb8(30, 90, 160));
  }
  return Uint8List.fromList(img.encodePng(im));
}

void main() {
  test('B-2: panorámica liviana NO cabe (ancho manda)', () {
    final bytes = _png(2000, 300); // sólida: pesa muy poco
    expect(bytes.length, lessThanOrEqualTo(bytesMaxImagenAnuncio));
    expect(imagenAnuncioDentroDePresupuesto(bytes), isFalse,
        reason: '2000 px de ancho rebasan el tope de 960 '
            'aunque el peso pase');
  });

  test('B-2: imagen dentro de ambos topes sí cabe', () {
    expect(imagenAnuncioDentroDePresupuesto(_png(800, 300)),
        isTrue);
    expect(imagenAnuncioDentroDePresupuesto(_png(960, 960)),
        isTrue);
  });

  test('B-2: peso fuera de tope o bytes ilegibles no caben',
      () {
    final pesada = _png(400, 400, ruido: true);
    expect(pesada.length, greaterThan(bytesMaxImagenAnuncio));
    expect(imagenAnuncioDentroDePresupuesto(pesada), isFalse);
    expect(
        imagenAnuncioDentroDePresupuesto(
            Uint8List.fromList([1, 2, 3, 4])),
        isFalse);
    expect(imagenAnuncioDentroDePresupuesto(Uint8List(0)),
        isFalse);
  });

  test('B-2: la compresión de una panorámica entrega el '
      'ancho recortado (fallback que la guarda invoca)',
      () async {
    final res = await comprimirImagenAnuncio(_png(2400, 400));
    expect(res, isNotNull);
    final salida = img.decodeImage(res!.bytes);
    expect(salida, isNotNull);
    expect(salida!.width, lessThanOrEqualTo(anchoMaxImagenAnuncio));
    expect(res.bytes.length,
        lessThanOrEqualTo(bytesMaxImagenAnuncio));
  });
}
