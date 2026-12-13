/// 1.50 (B6c-12, CONFIRMADA) — el tema de campos declara
/// los estilos de etiqueta, flotante, ayuda, error y
/// contador con su rol: el error no cae a 11-12 px del
/// textTheme por defecto.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  test('B6c-12: inputDecorationTheme con roles completos', () {
    final t = AppTema.tacticoOscuro().inputDecorationTheme;
    expect(t.labelStyle!.fontSize, AppTexto.cuerpo.fontSize);
    expect(t.floatingLabelStyle!.fontSize, AppTexto.subtitulo.fontSize);
    expect(t.helperStyle, isNotNull);
    expect(t.helperStyle!.fontSize, 12);
    expect(t.errorStyle, isNotNull);
    expect(t.errorStyle!.fontSize, 12);
    expect(t.errorStyle!.color, AppColores.error);
    expect(t.counterStyle, isNotNull);
    expect(t.counterStyle!.fontSize, 12);
  });
}
