/// 1.48 · F3B-TRANS: contratos de las primitivas transversales
/// (F3B-02/07/14/24/30/31/32/33/34/49). F3B-01 diferida: no
/// hay MoneyHero que probar.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/transversales.dart';

Widget envolver(Widget hijo) => MaterialApp(home: Scaffold(body: hijo));

void main() {
  testWidgets('F3B-02: la barra enseña el estado encima de la acción',
      (t) async {
    var toques = 0;
    await t.pumpWidget(envolver(BarraAccionFija(
      textoAccion: 'Cobrar',
      estado: 'Falta el método',
      estadoEsError: true,
      onAccion: () => toques++,
    )));
    expect(find.text('Falta el método'), findsOneWidget);
    expect(find.text('Cobrar'), findsOneWidget);
    await t.tap(find.text('Cobrar'));
    expect(toques, 1);
  });

  testWidgets('F3B-07: la previa fija se expande sin perder el hijo',
      (t) async {
    await t.pumpWidget(envolver(const VistaPreviaViva(
      fija: true,
      hijo: Text('Contenido previo'),
    )));
    expect(find.text('Contenido previo'), findsOneWidget);
    await t.tap(find.byIcon(Icons.expand_more_rounded));
    await t.pump();
    expect(find.text('Contenido previo'), findsOneWidget);
  });

  testWidgets('F3B-14: la zona de riesgo se rotula y separa', (t) async {
    await t.pumpWidget(envolver(const ZonaRiesgo(
      hijos: [Text('Eliminar')],
    )));
    expect(find.text('Zona de riesgo'), findsOneWidget);
    expect(find.text('Eliminar'), findsOneWidget);
  });

  testWidgets('F3B-24: la consecuencia va en el botón destructivo',
      (t) async {
    await t.pumpWidget(envolver(Builder(builder: (ctx) {
      return TextButton(
        onPressed: () => mostrarConfirmacionConsecuencia(
          ctx,
          titulo: 'Suspender a Ana',
          consecuencia: 'Ana pierde el acceso hoy.',
          etiquetaBoton: 'Suspender a Ana',
        ),
        child: const Text('Abrir'),
      );
    })));
    await t.tap(find.text('Abrir'));
    await t.pumpAndSettle();
    expect(find.text('Ana pierde el acceso hoy.'), findsOneWidget);
    // El botón destructivo nombra la consecuencia, no «Confirmar».
    expect(find.text('Suspender a Ana'), findsWidgets);
    expect(find.text('Confirmar'), findsNothing);
  });

  testWidgets('F3B-30: la tarjeta de decisión expande el motivo en sitio',
      (t) async {
    await t.pumpWidget(envolver(const TarjetaDecisionCola(
      datoPrincipal: 'Adelanto de 5.000 CUP',
      estadoTexto: 'Por revisar',
      motivo: 'Motivo secreto del adelanto',
      textoAccionPrimaria: 'Aprobar',
      textoAccionSecundaria: 'Rechazar',
    )));
    expect(find.text('Motivo secreto del adelanto'), findsNothing);
    await t.tap(find.text('Ver motivo'));
    await t.pump();
    expect(find.text('Motivo secreto del adelanto'), findsOneWidget);
    expect(find.text('Aprobar'), findsOneWidget);
    expect(find.text('Rechazar'), findsOneWidget);
  });

  testWidgets('F3B-31: la cabecera pegajosa enseña título y subtotal',
      (t) async {
    await t.pumpWidget(envolver(const CabeceraPegajosaSeccion(
      titulo: 'Hoy',
      subtotalTexto: '3.000 CUP',
    )));
    expect(find.text('Hoy'), findsOneWidget);
    expect(find.text('3.000 CUP'), findsOneWidget);
  });

  testWidgets('F3B-32: la barra de contexto dice la frescura una vez',
      (t) async {
    await t.pumpWidget(envolver(const BarraContexto(
      periodo: '1 – 10 dic 2026',
      alcance: '12 visibles de 40',
      frescura: 'Actualizado hace 5 min',
    )));
    expect(find.text('Actualizado hace 5 min'), findsOneWidget);
    expect(find.text('12 visibles de 40'), findsOneWidget);
  });

  testWidgets('F3B-33: el error ocupa el slot del resumen vivo', (t) async {
    await t.pumpWidget(envolver(const ResumenVivoPie(
      frase: 'Ana · 3.000 CUP · Efectivo',
      error: 'Falta el método',
    )));
    expect(find.text('Falta el método'), findsOneWidget);
    expect(find.text('Ana · 3.000 CUP · Efectivo'), findsNothing);
    await t.pumpWidget(envolver(const ResumenVivoPie()));
    expect(find.byType(SizedBox), findsWidgets);
  });

  testWidgets('F3B-49: iniciales y etiqueta semántica del nombre completo',
      (t) async {
    expect(inicialesPersona('Ana María Pérez'), 'AP');
    expect(inicialesPersona('Ana'), 'A');
    await t.pumpWidget(envolver(const AvatarPersona(nombre: 'Ana Pérez')));
    expect(find.text('AP'), findsOneWidget);
    expect(
        find.byWidgetPredicate((w) =>
            w is Semantics && w.properties.label == 'Ana Pérez'),
        findsOneWidget);
  });

  testWidgets(
      'F3B-34: un solo distintivo por prioridad y Cobrar en su columna',
      (t) async {
    await t.pumpWidget(envolver(const FilaPersona(
      nombre: 'Ana Pérez',
      metadato: 'Vence hoy',
      importeTexto: '3.000 CUP',
      distintivos: [
        DistintivoFila(
            texto: 'Secundario',
            icono: Icons.info_outline_rounded,
            prioridad: PrioridadDistintivo.secundario),
        DistintivoFila(
            texto: 'Bloqueado',
            icono: Icons.block_rounded,
            prioridad: PrioridadDistintivo.bloqueante),
      ],
    )));
    expect(find.text('Bloqueado'), findsOneWidget);
    expect(find.text('Secundario'), findsNothing);

    await t.pumpWidget(envolver(FilaPersona(
      nombre: 'Ana Pérez',
      importeTexto: '3.000 CUP',
      onCobrar: () {},
      distintivos: const [
        DistintivoFila(
            texto: 'Bloqueado',
            icono: Icons.block_rounded,
            prioridad: PrioridadDistintivo.bloqueante),
      ],
    )));
    expect(find.text('Cobrar'), findsOneWidget);
    expect(find.text('Bloqueado'), findsNothing);
  });
}
