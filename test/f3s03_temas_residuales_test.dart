// 1.48 (F3S-03): cierre de los temas Material residuales
// con uso real en diseno.dart — dialogTheme (barrera y
// contenido), floatingActionButtonTheme (forma y
// elevación) y progressIndicatorTheme (pista tokenizada).
// popupMenuTheme y navigationBarTheme NO se tocan.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  for (final (nombre, tema) in [
    ('oscuro', AppTema.oscuro()),
    ('claro', AppTema.claro()),
  ]) {
    group(nombre, () {
      test('dialogTheme: barrera con el velo de la escala y contenido de la casa',
          () {
        final d = tema.dialogTheme;
        expect(d.barrierColor,
            Colors.black.withValues(alpha: AppOpacidad.velo));
        expect(d.contentTextStyle?.fontSize, AppTexto.cuerpo.fontSize);
        expect(d.contentTextStyle?.color, isNotNull);
        final shape = d.shape as RoundedRectangleBorder;
        expect(shape.borderRadius,
            BorderRadius.circular(AppRadio.xl));
      });

      test('floatingActionButtonTheme: forma lg y elevación de la escala',
          () {
        final f = tema.floatingActionButtonTheme;
        expect(f.backgroundColor, AppColores.naranja);
        expect(f.foregroundColor, AppColores.sobreMarca);
        expect(f.elevation, 2);
        expect(f.highlightElevation, 2);
        expect(f.disabledElevation, 0);
        final shape = f.shape as RoundedRectangleBorder;
        expect(shape.borderRadius,
            BorderRadius.circular(AppRadio.lg));
      });

      test('progressIndicatorTheme: pista tokenizada con AppOpacidad', () {
        final p = tema.progressIndicatorTheme;
        expect(p.color, isNotNull);
        expect(p.linearTrackColor, isNotNull);
        expect(p.linearTrackColor!.a,
            closeTo(AppOpacidad.tinteFuerte, 0.001));
      });

      test('popupMenuTheme intacto (descartado en la adjudicación)', () {
        expect(tema.popupMenuTheme.elevation, 8);
        expect(tema.popupMenuTheme.shadowColor,
            Colors.black.withValues(alpha: 0.4));
      });
    });
  }
}
