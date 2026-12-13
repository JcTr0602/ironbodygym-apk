/// 1.50 (B4a-13): segmentos del nombre que casan con la
/// consulta (sin tildes, por tokens) y extracto de la nota
/// que casó en la vía de notas. El resaltado se pinta en
/// el verde de la casa de Gestión (su «menta»).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/buscar.dart';

void main() {
  test('resalta el token que casa, sin tildes', () {
    final segs = segmentosResaltadosNombre('José Pérez', 'jose');
    expect(segs.where((s) => s.resaltar).map((s) => s.texto), ['José']);
    final segs2 = segmentosResaltadosNombre('Juan Pérez', 'perez');
    expect(segs2.where((s) => s.resaltar).map((s) => s.texto), ['Pérez']);
  });

  test('sin coincidencia: un segmento sin resaltar', () {
    final segs = segmentosResaltadosNombre('Ana Díaz', 'luis');
    expect(segs.length, 1);
    expect(segs.single.resaltar, isFalse);
    expect(segmentosResaltadosNombre('Ana Díaz', '').single.resaltar,
        isFalse);
  });

  test('extracto de nota alrededor de la coincidencia', () {
    const nota = 'Vino con su hermano mayor el martes y pidio '
        'la rutina de camion para la semana que viene';
    final ex = extractoNotaBuscar(nota, 'camión');
    expect(ex, isNotNull);
    expect(ex!.toLowerCase(), contains('camion'));
    expect(extractoNotaBuscar(nota, 'zzz'), isNull);
    expect(extractoNotaBuscar('', 'camion'), isNull);
  });
}
