// ARGÓN M2-11 (MATIZ) — la hoja de error de sync juzgaba
// el éxito con un criterio distinto del icono que la
// abre: estadoSyncSinErrorHoja decía «limpio» con la
// fase en error si lastError venía null (emisión ligera
// de progreso), mientras el banner seguía en error.
//
// Cazador: el criterio unificado de la hoja
// (estadoSyncSinErrorParaHoja) coincide con el del
// banner (varianteBannerDe) en los estados que antes se
// contradecían.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/ui/ficha.dart';
import 'package:ironbody_gym/ui/widgets.dart';

void main() {
  test(
      'M2-11 · fase error sin lastError: el criterio '
      'viejo decía limpio; el unificado dice error', () {
    final s = SyncStatus(
      phase: SyncPhase.error,
      lastOk: DateTime(2026, 11, 23),
    );
    // El hueco: sin lastError ni aviso, el juicio viejo
    // de la hoja declaraba éxito…
    expect(estadoSyncSinErrorHoja(s), isTrue);
    // …pero el banner (el icono que abre la hoja) estaba
    // en error, y el criterio unificado coincide con él.
    expect(varianteBannerDe(s), VarianteBanner.error);
    expect(estadoSyncSinErrorParaHoja(s), isFalse);
  });

  test('M2-11 · limpio de verdad: la hoja sí declara '
      'éxito', () {
    final s = SyncStatus(
      phase: SyncPhase.idle,
      lastOk: DateTime(2026, 11, 23),
      enLinea: true,
    );
    expect(varianteBannerDe(s), isNot(VarianteBanner.error));
    expect(estadoSyncSinErrorParaHoja(s), isTrue);
  });

  test('M2-11 · aviso persistido en idle: error en '
      'ambos criterios', () {
    final s = SyncStatus(
      phase: SyncPhase.idle,
      lastOk: DateTime(2026, 11, 23),
      enLinea: true,
      avisoSyncCorto: 'La bajada falló',
    );
    expect(varianteBannerDe(s), VarianteBanner.error);
    expect(estadoSyncSinErrorParaHoja(s), isFalse);
  });
}
