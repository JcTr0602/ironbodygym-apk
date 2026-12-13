// 1.50 B2b-07: color del importe por tipo en el timeline.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/ficha_secciones.dart';

void main() {
  testWidgets('fiado=error, cortesía/cero=secundario, pago/venta=primario',
      (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      }),
    ));
    expect(
        colorImporteTimelineFicha(ctx, {'tipo': 'fiado'}),
        AppColores.error);
    expect(
        colorImporteTimelineFicha(ctx, {
          'tipo': 'pago',
          'pago': {'metodo': 'cortesia', 'monto': 0.0},
        }),
        AppColores.textoSecundario(ctx));
    expect(
        colorImporteTimelineFicha(ctx, {
          'tipo': 'pago',
          'pago': {'metodo': 'efectivo', 'monto': 2500.0},
        }),
        AppColores.texto(ctx));
    expect(
        colorImporteTimelineFicha(ctx, {
          'tipo': 'venta',
          'montoVenta': 900.0,
        }),
        AppColores.texto(ctx));
  });
}
