/// 1.50 (B6c-08, CONFIRMADA) — los roles base (titulo,
/// subtitulo, cuerpo) llevan cifras tabulares como los
/// roles de cifra: solo afectan a los dígitos.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  test('B6c-08: titulo/subtitulo/cuerpo con tabulares', () {
    const tab = FontFeature.tabularFigures();
    expect(AppTexto.titulo.fontFeatures, contains(tab));
    expect(AppTexto.subtitulo.fontFeatures, contains(tab));
    expect(AppTexto.cuerpo.fontFeatures, contains(tab));
    // Sin cambio de tamaño ni peso.
    expect(AppTexto.titulo.fontSize, 18);
    expect(AppTexto.subtitulo.fontSize, 15);
    expect(AppTexto.cuerpo.fontSize, 14);
  });
}
