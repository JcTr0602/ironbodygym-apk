/// 1.50 (B5a-04, MATIZADA) — los subtemas que quedaban sin
/// fijar en _tema se fijan con los tokens de la casa (sin
/// tocar el primario cobalto, que es decisión de Jc 1.33
/// solo-fondo): listTile (selección y textos), tabBar
/// (etiqueta no seleccionada), expansionTile (fondos),
/// navigationBar (icono/etiqueta), chip (fondo) y slider
/// (deshabilitados; también citado por B5a-08).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  for (final (nombre, tema) in [
    ('táctico oscuro', AppTema.tacticoOscuro()),
    ('sol', AppTema.sol()),
  ]) {
    group(nombre, () {
      test('listTile: selección y estilos de texto fijados', () {
        final lt = tema.listTileTheme;
        expect(lt.selectedTileColor, isNotNull);
        expect(lt.titleTextStyle, isNotNull);
        expect(lt.subtitleTextStyle, isNotNull);
      });
      test('tabBar: etiqueta no seleccionada fijada', () {
        expect(tema.tabBarTheme.unselectedLabelColor, isNotNull);
      });
      test('expansionTile: fondos fijados', () {
        expect(tema.expansionTileTheme.backgroundColor, isNotNull);
        expect(
            tema.expansionTileTheme.collapsedBackgroundColor, isNotNull);
      });
      test('navigationBar: icono y etiqueta por estado', () {
        final nb = tema.navigationBarTheme;
        expect(nb.iconTheme, isNotNull);
        expect(nb.labelTextStyle, isNotNull);
        final sel = nb.labelTextStyle!
            .resolve({WidgetState.selected})!;
        final noSel = nb.labelTextStyle!.resolve({})!;
        expect(sel.color, isNot(noSel.color));
      });
      test('chip: fondo y deshabilitado fijados', () {
        expect(tema.chipTheme.backgroundColor, isNotNull);
        expect(tema.chipTheme.disabledColor, isNotNull);
      });
      test('slider: colores deshabilitados fijados', () {
        expect(tema.sliderTheme.disabledActiveTrackColor, isNotNull);
        expect(tema.sliderTheme.disabledInactiveTrackColor, isNotNull);
        expect(tema.sliderTheme.disabledThumbColor, isNotNull);
      });
    });
  }
}
