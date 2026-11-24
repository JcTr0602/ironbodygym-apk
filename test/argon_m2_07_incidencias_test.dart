// ARGÓN M2-07 (CONFIRMADO PLENO) — puerta muerta: tocar
// una incidencia de la ficha no la expandía jamás. La
// expansión vivía en un Set del State de la ficha que NO
// formaba parte de la versión de CacheSeccionesFicha: la
// caché servía siempre la instancia colapsada.
//
// Cazador: la tarjeta extraída (TarjetaIncidenciasFicha)
// guarda su expansión en estado propio: antes del toque
// el texto va cortado a 2 líneas; tras tocar la fila, el
// texto completo queda visible (sin tope de líneas).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/ficha.dart';

const _descripcion =
    'El cliente reportó que la caminadora número dos hace '
    'un ruido extraño al pasar de seis kilómetros por hora '
    'y que además la banda se desplaza hacia la izquierda '
    'cuando corre más de diez minutos seguidos sin parar.';

void main() {
  testWidgets(
      'M2-07 · tocar una incidencia la expande de verdad',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
      theme: AppTema.claro(),
      home: const Scaffold(
        body: SingleChildScrollView(
          child: TarjetaIncidenciasFicha(incidencias: [
            {
              'descripcion': _descripcion,
              'estado': 'pendiente',
              'visibilidad': 'publica',
              'creada_en': '2026-11-20',
            },
          ]),
        ),
      ),
    ));
    await tester.pump();

    Text textoDescripcion() => tester.widget<Text>(
        find.text(_descripcion, findRichText: false));

    expect(textoDescripcion().maxLines, 2,
        reason: 'colapsada: cortada a 2 líneas');
    expect(textoDescripcion().overflow, TextOverflow.ellipsis);

    await tester.tap(find.text(_descripcion));
    await tester.pump();

    expect(textoDescripcion().maxLines, isNull,
        reason: 'tras el toque, el texto completo se lee: '
            'la expansión ya no muere en la caché');
    expect(textoDescripcion().overflow, TextOverflow.visible);

    // Y se puede volver a plegar.
    await tester.tap(find.text(_descripcion));
    await tester.pump();
    expect(textoDescripcion().maxLines, 2);
  });
}
