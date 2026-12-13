/// 1.50 (B5a-09, MATIZADA) — lo que quedaba en pie: el
/// papel *RellenoDe. El chip separaba texto y borde del
/// color de TEXTO y el fondo era ese mismo color con
/// alfa: texto y relleno eran el mismo token. Nace
/// chipRelleno (familia de relleno/gráfico) y ChipEstado
/// pinta su fondo desde él; el texto y el borde siguen
/// saliendo de chipTexto. (verdeDe/ambarDe/rojoDe ya
/// delegaban en *Texto desde la 1.36: esa mitad de la
/// propuesta ya vivía y no se rehace.)
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  test('chipRelleno es la familia de relleno, no la de texto', () {
    // Éxito oscuro: relleno esmeralda (gráfico) frente al
    // verde de texto del chip.
    expect(AppColores.chipRelleno(0, true), AppColores.esmeralda);
    expect(AppColores.chipTexto(0, true), AppColores.chipExitoOscuro);
    expect(AppColores.chipRelleno(0, true),
        isNot(AppColores.chipTexto(0, true)));
    // Info oscuro: el relleno es el azul de relleno; el
    // texto de chip conserva su token propio.
    expect(AppColores.chipRelleno(1, true), AppColores.chipInfoOscuro);
    // Alerta oscuro: relleno ámbar táctico.
    expect(AppColores.chipRelleno(2, true), AppColores.ambarTactico);
  });

  test('colorRellenoSignificadoChip adapta la enum al relleno', () {
    expect(colorRellenoSignificadoChip(SignificadoChip.exito, true),
        AppColores.esmeralda);
    expect(colorRellenoSignificadoChip(SignificadoChip.error, true),
        AppColores.coral);
  });

  testWidgets('ChipEstado: fondo desde el relleno, texto desde '
      'el rol de texto', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        body: ChipEstado(
            texto: 'Al día', significado: SignificadoChip.exito),
      ),
    ));
    final contenedor = tester.widget<Container>(find
        .descendant(
            of: find.byType(ChipEstado),
            matching: find.byType(Container))
        .first);
    final deco = contenedor.decoration as BoxDecoration;
    expect(
        deco.color,
        AppColores.esmeralda
            .withValues(alpha: AppOpacidad.tinte));
    final texto = tester.widget<Text>(find.text('Al día'));
    expect(texto.style!.color, AppColores.chipExitoOscuro);
  });
}
