// Campo de Jc (2026-12-03): el interruptor de la tarjeta
// «Promo activa · 1 mes gratis por compra» se veía como una
// pastilla naranja sólida, sin botón. Causa: el Switch pintaba
// su pulgar con activeThumbColor naranja — el MISMO color que
// la pista activa del switchTheme de la casa — y el círculo
// desaparecía fundido con la pista.
//
// El invariante que fija este test:
// 1. NINGÚN Switch/SwitchListTile de lib/ vuelve a fijar el
//    color del pulgar por su cuenta: manda el switchTheme.
// 2. El switchTheme resuelve, en estado activo, pulgar BLANCO
//    sobre pista NARANJA (distintos: el pulgar se ve).
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  group('interruptor de la promo (campo 2026-12-03)', () {
    test('ningún archivo de lib/ fija activeThumbColor', () {
      final patron = RegExp(r'activeThumbColor\s*:');
      final infractores = <String>[];
      for (final entidad
          in Directory('lib').listSync(recursive: true)) {
        if (entidad is File && entidad.path.endsWith('.dart')) {
          if (patron.hasMatch(entidad.readAsStringSync())) {
            infractores.add(entidad.path);
          }
        }
      }
      expect(infractores, isEmpty,
          reason: 'el color del pulgar es del switchTheme; un '
              'override naranja lo funde con la pista y el '
              'interruptor pierde el botón');
    });

    for (final entrada in <String, ThemeData Function()>{
      'sol': AppTema.sol,
      'tacticoOscuro': AppTema.tacticoOscuro,
    }.entries) {
      test('tema ${entrada.key}: pulgar activo blanco sobre '
          'pista naranja', () {
        final tema = entrada.value();
        final estados = {WidgetState.selected};
        final pulgar = tema.switchTheme.thumbColor?.resolve(estados);
        final pista = tema.switchTheme.trackColor?.resolve(estados);
        expect(pulgar, Colors.white);
        expect(pista, AppColores.naranja);
        expect(pulgar, isNot(pista),
            reason: 'si pulgar y pista coinciden, el círculo '
                'del interruptor desaparece');
      });
    }
  });
}
