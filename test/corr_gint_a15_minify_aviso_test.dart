/// CORR-GINT A-15 (G-INT-17, adjudicación del pase Neon
/// de integración de Gestión): el aviso de minify queda
/// escrito en el bloque release.
///
/// Hoy el release no minifica y no hay impacto; el riesgo
/// es futuro: activar isMinifyEnabled sin el plugin de
/// Crashlytics (ni aplicado ni declarado) dejaría las
/// pilas ofuscadas sin mapping en la consola. Contrato
/// de fuente sobre los gradle.kts.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('el bloque release documenta la exigencia y el '
      'plugin sigue sin declararse', () {
    final app = File('android/app/build.gradle.kts').readAsStringSync();
    final i = app.indexOf('buildTypes {');
    expect(i, isNonNegative);
    final release = app.substring(i, i + 1800);
    expect(release.contains('com.google.firebase.crashlytics'),
        isTrue,
        reason: 'el aviso nombra el plugin exigido');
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

    final settings =
        File('android/settings.gradle.kts').readAsStringSync();
    expect(settings.contains('firebase.crashlytics'), isFalse,
        reason: 'premisa del aviso: el plugin no está '
            'declarado en settings');
    expect(app.contains('id("com.google.firebase.crashlytics")'),
        isTrue,
        reason: 'el aviso deja el id exacto a aplicar');
  });
}
