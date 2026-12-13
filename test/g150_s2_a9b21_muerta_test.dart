// 1.50 A9b-21 — MUERTA (ya cumplida en código vivo, 1.49):
// los llamadores donde se calcula/persiste dinero ya usan
// las variantes Segura/Estricta; la tolerancia queda solo
// en visualización y calentamiento de caché.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('la foto de nómina usa el conteo Seguro y usuarios estrictos', () {
    final s = File('lib/nomina_foto.dart').readAsStringSync();
    expect(s, contains('clientesQuePagaronElMesSeguro'));
    expect(s, contains('usuariosApkEstricto'));
  });
  test('las pantallas de dinero usan asegurarSeguro', () {
    for (final f in [
      'lib/ui/nomina.dart',
      'lib/ui/mi_nomina.dart',
      'lib/nomina_total.dart',
    ]) {
      expect(File(f).readAsStringSync(), contains('asegurarSeguro'),
          reason: f);
    }
  });
  test('el conteo tolerante solo sobrevive como respaldo marcado no fiable',
      () {
    final s = File('lib/nomina_precalc.dart').readAsStringSync();
    // El fallback de _recalcular devuelve fiable: false.
    expect(s, contains('fiable: false'));
    // Y asegurarSeguro no sirve la cifra si no es fiable.
    expect(s, contains('return r.fiable ? r.n : null'));
  });
}
