/// CORR-GINT A-15 (G-INT-17, adjudicación del pase Neon
/// de integración de Gestión): el aviso de minify queda
/// escrito en el bloque release.
///
/// Cuando A-15 se escribió, el plugin de Crashlytics no
/// estaba ni aplicado ni declarado, y el riesgo era
/// futuro: activar isMinifyEnabled sin él dejaría las
/// pilas ofuscadas sin mapping en la consola. El fix
/// 144b15a (el SDK moría al arrancar sin el build ID que
/// inyecta el plugin) lo declaró en settings.gradle.kts
/// (3.0.8, apply false) y lo aplicó en el bloque plugins
/// de la app: la exigencia del aviso quedó CUMPLIDA.
/// Re-anclaje (deuda de la suite de entrega, 2026-11-30):
/// el contrato ahora fija esa realidad — aviso escrito,
/// plugin declarado y aplicado — y conserva la otra
/// mitad de A-15: minify sigue SIN activarse. Contrato
/// de fuente sobre los gradle.kts.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('el bloque release documenta la exigencia y el '
      'plugin ya está declarado y aplicado', () {
    final app = File('android/app/build.gradle.kts').readAsStringSync();
    final i = app.indexOf('buildTypes {');
    expect(i, isNonNegative);
    final release = app.substring(i, i + 1800);
    expect(release.contains('com.google.firebase.crashlytics'),
        isTrue,
        reason: 'el aviso nombra el plugin exigido');
    // YUNQUE 1.40 (D-1): el aviso no puede afirmar en
    // presente que el plugin «NO está aplicado ni
    // declarado»: era cierto cuando A-15 se escribió,
    // pero el fix 144b15a lo declaró y lo aplicó, y el
    // comentario quedó falso en el árbol (un futuro
    // editor podría «aplicarlo» otra vez o dudar del
    // estado real antes de activar minify).
    expect(release.contains('NO está aplicado ni declarado'),
        isFalse,
        reason: 'el aviso debe contar la realidad post-fix: '
            'plugin declarado y aplicado desde 144b15a');
    // Esta corrección NO activa minify: ninguna línea de
    // código (fuera de comentarios) asigna isMinifyEnabled.
    final asignaciones = app
        .split('\n')
        .map((l) => l.trim())
        .where((l) =>
            l.startsWith('isMinifyEnabled') && !l.startsWith('//'))
        .toList();
    expect(asignaciones, isEmpty,
        reason: 'minify sigue sin activarse: solo se '
            'documenta la exigencia');

    // El fix 144b15a cumplió la exigencia del aviso: el
    // plugin está declarado en settings (versión fijada,
    // apply false) y aplicado en el bloque plugins de la
    // app (línea de código, no el comentario del aviso).
    final settings =
        File('android/settings.gradle.kts').readAsStringSync();
    expect(
        settings.contains('id("com.google.firebase.crashlytics") '
            'version "3.0.8" apply false'),
        isTrue,
        reason: 'el plugin quedó declarado en settings '
            'por el fix 144b15a');
    final plugins = app.substring(0, app.indexOf('android {'));
    final aplicadas = plugins
        .split('\n')
        .map((l) => l.trim())
        .where((l) =>
            l == 'id("com.google.firebase.crashlytics")')
        .toList();
    expect(aplicadas, isNotEmpty,
        reason: 'el plugin está aplicado en el bloque '
            'plugins de la app (fix 144b15a)');
  });
}
