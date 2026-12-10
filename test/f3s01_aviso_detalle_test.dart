// 1.48 (F3S-01): el cuerpo del aviso flotante es tocable y
// abre su ventana de detalle cuando el flujo aporta detalle
// (o el aviso es un error clasificado); sin detalle, el
// cuerpo no abre ninguna ventana.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

Widget _app(VoidCallback alPulsar) {
  return MaterialApp(
    theme: AppTema.oscuro(),
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: TextButton(onPressed: alPulsar, child: const Text('mostrar')),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('con detalle: tocar el cuerpo abre la ventana con el texto íntegro',
      (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(_app(() {
      mostrarSnack(ctx, 'Guardado',
          significado: SignificadoChip.exito,
          detalle: 'Se guardó el pago completo del cliente.');
    }));
    // Captura el contexto del Builder vía el botón.
    ctx = tester.element(find.text('mostrar'));
    await tester.tap(find.text('mostrar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('aviso-cuerpo-tocable')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('aviso-cuerpo-tocable')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Detalle del aviso'), findsOneWidget);
    expect(find.text('Se guardó el pago completo del cliente.'),
        findsOneWidget);
    await tester.tap(find.text('Cerrar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Detalle del aviso'), findsNothing);
  });

  testWidgets('sin detalle: el cuerpo no es tocable y no se abre ventana',
      (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(_app(() {
      mostrarSnack(ctx, 'Guardado', significado: SignificadoChip.exito);
    }));
    ctx = tester.element(find.text('mostrar'));
    await tester.tap(find.text('mostrar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('aviso-cuerpo-tocable')), findsNothing);
    await tester.tap(find.text('Guardado'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Detalle del aviso'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
  });

  testWidgets(
      'clasificado C1: el cuerpo abre el detalle con el texto canónico y la acción sigue viva',
      (tester) async {
    late BuildContext ctx;
    var reintentos = 0;
    await tester.pumpWidget(_app(() {
      mostrarErrorClasificado(ctx, ClaseError.lectura, 'texto del llamador',
          alAccion: () => reintentos++);
    }));
    ctx = tester.element(find.text('mostrar'));
    await tester.tap(find.text('mostrar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    // La acción de la clase sigue siendo suya (Reintentar).
    await tester.tap(find.text('Reintentar'));
    await tester.pump();
    expect(reintentos, 1);
    // Segunda barra: tocar el cuerpo abre el detalle canónico.
    await tester.tap(find.text('mostrar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey('aviso-cuerpo-tocable')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Detalle del aviso'), findsOneWidget);
    expect(
        find.text('Sin conexión al servidor. Mostrando datos locales.'),
        findsWidgets);
    await tester.tap(find.text('Cerrar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets('alAbrirDetalle del flujo manda sobre la ventana de la casa',
      (tester) async {
    late BuildContext ctx;
    var aperturas = 0;
    await tester.pumpWidget(_app(() {
      mostrarSnack(ctx, 'Guardado',
          significado: SignificadoChip.exito,
          detalle: 'detalle de la casa',
          alAbrirDetalle: () => aperturas++);
    }));
    ctx = tester.element(find.text('mostrar'));
    await tester.tap(find.text('mostrar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey('aviso-cuerpo-tocable')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(aperturas, 1);
    expect(find.text('Detalle del aviso'), findsNothing);
  });
}
