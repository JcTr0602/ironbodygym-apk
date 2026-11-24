// Correcciones G13 (1.39): contratos de la oleada Guía/Premios.
import 'package:flutter_test/flutter_test.dart';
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
}
