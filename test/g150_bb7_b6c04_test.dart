/// 1.50 (B6c-04, CONFIRMADA) — pestañas con el rol de los
/// segmentos (subtitulo) y fila con acolchado declarado.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  test('B6c-04: tabBar y listTile del tema', () {
    final tema = AppTema.tacticoOscuro();
    expect(tema.tabBarTheme.labelStyle!.fontSize, 15);
    expect(tema.tabBarTheme.unselectedLabelStyle!.fontSize, 15);
    expect(tema.listTileTheme.contentPadding,
        const EdgeInsets.symmetric(horizontal: AppEspacio.lg));
    expect(tema.listTileTheme.titleTextStyle!.fontSize,
        AppTexto.cuerpo.fontSize);
  });
}
