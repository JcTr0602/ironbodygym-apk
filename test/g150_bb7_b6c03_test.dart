/// 1.50 (B6c-03, MATIZADA — parte ejecutable sin
/// rediseño) — AppPesos expone extrabold (w800, real en
/// Manrope) y los roles de AppTexto piden sus pesos a
/// AppPesos. La re-nivelación de tamaños NO se toca:
/// es decisión de Jc con capturas comparadas.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  test('B6c-03: extrabold expuesto y pesos de roles intactos', () {
    expect(AppPesos.extrabold, FontWeight.w800);
    expect(AppTexto.display.fontWeight, AppPesos.bold);
    expect(AppTexto.subtitulo.fontWeight, AppPesos.semibold);
    expect(AppTexto.pinDigitos.fontWeight, AppPesos.semibold);
    expect(AppTexto.cifraFila.fontWeight, AppPesos.bold);
    // Escalera de tamaños intacta (contractual).
    expect(AppTexto.display.fontSize, 32);
    expect(AppTexto.cuerpo.fontSize, 14);
    expect(AppTexto.metadato.fontSize, 12);
  });
}
