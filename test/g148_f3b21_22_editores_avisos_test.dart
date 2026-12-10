/// F3B-21 (1.48): la cáscara común de editores de
/// contenido — pie fijo y zona destructiva separada.
/// F3B-22 (1.48): la ventana de detalle común de avisos
/// enseña título y cuerpo completos, metadatos reales y
/// las acciones al pie.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/editor_contenido.dart';
import 'package:ironbody_gym/ui/ventana_aviso.dart';

void main() {
  group('F3B-21 · cáscara de editores', () {
    testWidgets('la zona destructiva se rotula y se separa', (t) async {
      await t.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: ZonaDestructivaEditor(
            hijos: [Text('Retirar ficha')],
          ),
        ),
      ));
      expect(find.text('Zona de riesgo'), findsOneWidget);
      expect(find.text('Retirar ficha'), findsOneWidget);
      expect(find.byType(Divider), findsOneWidget);
    });

    testWidgets('la tarjeta de imagen héroe sin imagen lo dice y ofrece elegir',
        (t) async {
      var eligio = false;
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: TarjetaImagenHeroeEditor(
            previa: null,
            textoSinImagen: 'Sin imagen todavía.',
            alElegir: () => eligio = true,
          ),
        ),
      ));
      expect(find.text('Sin imagen todavía.'), findsOneWidget);
      await t.tap(find.text('Elegir imagen'));
      expect(eligio, isTrue);
    });
  });

  group('F3B-22 · ventana común de aviso', () {
    testWidgets('tocar abre la ventana con cuerpo completo y metadatos',
        (t) async {
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => mostrarVentanaDetalleAviso(
                ctx,
                titulo: 'Horario especial',
                cuerpo: 'El viernes el gym abre a las 9.',
                metadatos: const [
                  (etiqueta: 'Estado', valor: 'Activo'),
                  (etiqueta: 'Para', valor: 'Todos'),
                ],
                acciones: const Text('ACCIÓN AL PIE'),
              ),
              child: const Text('Abrir'),
            ),
          ),
        ),
      ));
      await t.tap(find.text('Abrir'));
      await t.pumpAndSettle();
      expect(find.text('Horario especial'), findsOneWidget);
      expect(find.text('El viernes el gym abre a las 9.'), findsOneWidget);
      expect(find.text('Estado: Activo'), findsOneWidget);
      expect(find.text('Para: Todos'), findsOneWidget);
      expect(find.text('ACCIÓN AL PIE'), findsOneWidget);
    });
  });
}
