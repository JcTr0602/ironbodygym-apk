/// 1.50 (B9b-19, MATIZADA) — el wordmark de las tarjetas
/// en imagen sale de UNA receta compartida
/// (estiloWordmarkTarjetaImagen): cabecera a 13/1,4 y
/// firma del pie a 12/1,2, con el mismo peso — sin
/// cambiar ni un píxel de las imágenes que salen.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/tarjeta_imagen.dart';

void main() {
  testWidgets('B9b-19: wordmark con receta única',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            CabeceraTarjetaIron(),
            PieTarjetaImagen(
              colorPrincipal: Colors.black,
              colorSuave: Colors.grey,
              conWordmark: true,
            ),
          ],
        ),
      ),
    ));
    await tester.pump();
    final marcas = tester
        .widgetList<Text>(find.text(wordmarkTarjetaImagen))
        .toList();
    expect(marcas.length, 2);
    final cabecera = marcas.first.style!;
    final pie = marcas.last.style!;
    expect(cabecera.fontSize, 13);
    expect(cabecera.letterSpacing, 1.4);
    expect(pie.fontSize, 12);
    expect(pie.letterSpacing, 1.2);
    expect(cabecera.fontWeight, FontWeight.w700);
    expect(pie.fontWeight, cabecera.fontWeight);
    // Y la receta es la misma función para los dos.
    expect(
        estiloWordmarkTarjetaImagen(Colors.white,
            tamano: 13, tracking: 1.4),
        cabecera);
  });
}
