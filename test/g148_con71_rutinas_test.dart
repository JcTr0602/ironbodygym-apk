import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/editor_rutinas_gym.dart';

EjercicioGymAdmin ej(String ficha, {String clave = '', int? descanso}) =>
    EjercicioGymAdmin(
        fichaId: ficha,
        clave: clave,
        descansoSeg: descanso,
        series: const [SerieGymAdmin(repsMin: 10)]);

void main() {
  group('P-GES-71 · rutinas del gym', () {
    test('claves estables: deterministas y únicas', () {
      final a = conClavesEstables([ej('press'), ej('press'), ej('remo')]);
      expect(a.map((e) => e.clave).toList(),
          ['press', 'press#2', 'remo']);
      // Misma entrada ⇒ mismas claves (estable entre cargas).
      final b = conClavesEstables([ej('press'), ej('press'), ej('remo')]);
      expect(b.map((e) => e.clave).toList(),
          a.map((e) => e.clave).toList());
      // Una clave guardada se respeta.
      final c = conClavesEstables([ej('press', clave: 'mi-clave')]);
      expect(c.single.clave, 'mi-clave');
      // La clave viaja en el JSON y vuelve.
      final rt = EjercicioGymAdmin.fromJson(a[1].toJson());
      expect(rt.clave, 'press#2');
    });

    test('huella de borrador: cambia solo si cambia el contenido', () {
      final base = [ej('press', descanso: 60)];
      expect(huellaEjercicios(base), huellaEjercicios([ej('press', descanso: 60)]));
      expect(huellaEjercicios(base),
          isNot(huellaEjercicios([ej('press', descanso: 90)])));
      expect(huellaEjercicios(base), isNot(huellaEjercicios([ej('remo')])));
    });

    test('descanso efectivo único con su origen', () {
      expect(descansoEfectivoSeg(deRutina: 90, deFicha: 45), 90);
      expect(descansoEfectivoSeg(deRutina: null, deFicha: 45), 45);
      expect(descansoEfectivoSeg(deRutina: null, deFicha: null), 60);
      expect(origenDescanso(deRutina: 90, deFicha: 45), 'rutina');
      expect(origenDescanso(deRutina: null, deFicha: 45), 'ficha');
      expect(origenDescanso(deRutina: null, deFicha: null), 'defecto');
      // Los totales consumen la misma función.
      final t = totalesRutinaAdmin(
          [ej('press'), ej('remo', descanso: 30)], {'press': 120});
      expect(t.ejercicios, 2);
      expect(t.series, 2);
    });
  });
}
