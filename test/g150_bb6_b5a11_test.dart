/// 1.50 (B5a-11 ≡ B6c-01) — la tipografía viva es la de
/// la vara de la casa: Manrope en display y en cuerpo
/// (antes Barlow Condensed / Barlow, fijados por
/// ADJ-TIPO-02 de la 1.40, que esta pieza sustituye).
/// Los TTF de Manrope (400–800) van empaquetados y
/// declarados en pubspec; las cifras conservan sus
/// tabulares. Ojo asentado en la nota: Manrope es más
/// ancho que Barlow — display, metrica y el nombre del
/// cliente se verifican en la captura del cierre.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  test('familias de la casa: Manrope', () {
    expect(AppTexto.familiaDisplay, 'Manrope');
    expect(AppTexto.familiaCuerpo, 'Manrope');
    expect(AppTexto.display.fontFamily, 'Manrope');
    expect(AppTexto.cuerpo.fontFamily, 'Manrope');
    // Las cifras no pierden los tabulares con el cambio.
    expect(AppTexto.display.fontFeatures,
        contains(const FontFeature.tabularFigures()));
  });

  test('Manrope empaquetado y declarado (400-800)', () {
    for (final peso in [
      'Regular',
      'Medium',
      'SemiBold',
      'Bold',
      'ExtraBold',
    ]) {
      expect(File('assets/fonts/Manrope-$peso.ttf').existsSync(), isTrue,
          reason: peso);
    }
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec.contains('family: Manrope'), isTrue);
    expect(pubspec.contains('assets/fonts/Manrope-Regular.ttf'), isTrue);
    expect(pubspec.contains('assets/fonts/Manrope-ExtraBold.ttf'), isTrue);
  });
}
