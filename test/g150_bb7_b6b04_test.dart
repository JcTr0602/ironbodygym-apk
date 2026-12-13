/// 1.50 (B6b-04, CONFIRMADA) — el título de las filas de
/// TarjetaAccionesCliente lleva el rol subtitulo (antes
/// heredaba el tema); la explicación ya quedó alineada
/// a 54 en B5b-19.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('B6b-04: título de fila en subtitulo', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: TarjetaAccionesCliente(
          congelado: false,
          onCongelar: () {},
          onPapelera: () {},
        ),
      ),
    ));
    final t = tester.widget<Text>(find.text('Congelar'));
    expect(t.style!.fontSize, AppTexto.subtitulo.fontSize);
    final peligro = tester.widget<Text>(find.text('A papelera'));
    expect(peligro.style!.fontSize, AppTexto.subtitulo.fontSize);
    expect(peligro.style!.color, AppColores.errorTexto(
        tester.element(find.text('A papelera'))));
  });
}
