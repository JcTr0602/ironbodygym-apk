// Correcciones G13 (1.39): contratos de la oleada Guía/Premios.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/panel_premios_catalogo.dart';
import 'package:ironbody_gym/ui/panel_premios_clientes.dart';
import 'package:ironbody_gym/guia_validacion.dart';
import 'package:ironbody_gym/ui/editor_rutinas_gym.dart';
import 'package:ironbody_gym/ui/guia_lista.dart';
import 'package:ironbody_gym/ui/panel_premios.dart';

void main() {
  group('G13-01 señales de Premios separadas', () {
    test('avisar al contador NO dispara la recarga de la Bandeja', () {
      var recargasBandeja = 0;
      void escucha() => recargasBandeja++;
      premiosAvisosExternos.addListener(escucha);
      addTearDown(() => premiosAvisosExternos.removeListener(escucha));
      // La Bandeja resuelve un vale: avisa solo al contador.
      premiosConteoAvisos.value++;
      expect(recargasBandeja, 0,
          reason:
              'si la Bandeja se escucha a sí misma, su recarga se invalida y se congela');
      // Un aviso externo real (conceder en Clientes) sí recarga.
      premiosAvisosExternos.value++;
      expect(recargasBandeja, 1);
    });

    test('las dos señales son objetos distintos', () {
      expect(identical(premiosAvisosExternos, premiosConteoAvisos),
          isFalse);
    });
  });

  group('G13-07 gruposDelCatalogo usa la taxonomía de la Guía', () {
    FichaCatalogo f(String grupo) =>
        FichaCatalogo(id: 'x_$grupo', titulo: 'X', grupo: grupo);

    test('Glúteos y Core aparecen; abdomen no existe', () {
      final grupos = gruposDelCatalogo(
          [f('gluteos'), f('core'), f('pecho'), f('abdomen')]);
      expect(grupos.map((g) => g.$1),
          containsAll(['gluteos', 'core', 'pecho']));
      expect(grupos.map((g) => g.$1), isNot(contains('abdomen')));
      expect(grupos.firstWhere((g) => g.$1 == 'gluteos').$2, 'Glúteos');
      expect(grupos.firstWhere((g) => g.$1 == 'core').$2, 'Core');
    });

    test('el orden es el de GuiaValidacion.siluetas', () {
      final grupos = gruposDelCatalogo(
          [for (final s in GuiaValidacion.siluetas.reversed) f(s)]);
      expect(grupos.map((g) => g.$1).toList(), GuiaValidacion.siluetas);
    });
  });

  group('G13-05 ordenarEsencialesPrimero', () {
    test('las esenciales van primero, orden estable', () {
      final items = [
        (slug: 'a', esencial: false),
        (slug: 'b', esencial: true),
        (slug: 'c', esencial: false),
        (slug: 'd', esencial: true),
      ];
      final orden =
          ordenarEsencialesPrimero(items, (e) => e.esencial);
      expect(orden.map((e) => e.slug), ['b', 'd', 'a', 'c']);
    });

    test('sin esenciales ni con todas, el orden no cambia', () {
      expect(ordenarEsencialesPrimero([1, 2, 3], (_) => false),
          [1, 2, 3]);
      expect(ordenarEsencialesPrimero([1, 2, 3], (_) => true),
          [1, 2, 3]);
    });
  });

  group('G13-06 guardas de dueño en Clientes y Catálogo', () {
    testWidgets('Clientes sin dueño: pantalla cerrada y sin datos',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: PremiosClientesTab(
            esDueno: () => false,
            buscarClientes: () async =>
                [(id: 7, nombre: 'Ana', telefono: '')],
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Solo el dueño administra los premios.'),
          findsOneWidget);
      expect(find.text('Ana'), findsNothing);
    });

    testWidgets('Catálogo sin dueño: pantalla cerrada', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: PremiosCatalogoTab(
            esDueno: () => false,
            cargarCatalogo: () async => {'ok': true, 'items': []},
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Solo el dueño administra los premios.'),
          findsOneWidget);
    });

    testWidgets(
        'Catálogo: si el rol cae a entrenador tras cargar, Editar no guarda',
        (tester) async {
      var dueno = true;
      var guardo = false;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: PremiosCatalogoTab(
            esDueno: () => dueno,
            cargarCatalogo: () async => {
              'ok': true,
              'items': [
                {
                  'logro_id': 'constancia_real',
                  'nombre': 'Constancia',
                  'meta_dias': 15,
                  'premio_dias': 15,
                  'activo': true,
                },
              ],
            },
            guardarEntrada: (_, __, ___, ____) async {
              guardo = true;
              return {'ok': true};
            },
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Constancia'), findsOneWidget);
      dueno = false; // la sesión cambió con el hub montado
      await tester.tap(find.text('Constancia'));
      await tester.pumpAndSettle();
      expect(guardo, isFalse);
    });
  });
}
