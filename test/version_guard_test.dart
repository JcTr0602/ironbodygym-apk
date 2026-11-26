// Guarda de versión ÚNICA (E1-G2 · censo #27 extendido,
// DEFECTOS_CAMPO §8). Hasta la 1.39 la versión vivía a
// mano en AppConfig.appVersion y quedó dos bumps atrás
// ('1.37.1+99' dentro de la 1.39): el pie, Ajustes,
// Ayuda, Administración, las novedades y los
// diagnósticos enseñaban otra versión. La constante
// desapareció — la única fuente es el paquete
// instalado, leído por VersionApp — y esta guarda es
// la compuerta que impide que vuelva:
//
//  1. El literal de versión del pubspec NO puede
//     aparecer escrito en ningún archivo de lib/
//     (quien lo escriba a mano, en una constante o en
//     un texto, rompe la suite).
//  2. No puede volver una declaración `appVersion`
//     constante en lib/.
//  3. VersionApp.leer() compone 'version+build' tal
//     cual del paquete: con la plataforma sembrada con
//     los valores del pubspec, devuelve su literal.
//
// COMPUERTA DE ZIP: esta guarda (con
// novedades_version_guard_test.dart y
// escalon5_versiones_test.dart) se corre ANTES de
// entregar cualquier ZIP:
//   flutter test -j 1 test/version_guard_test.dart \
//     test/novedades_version_guard_test.dart \
//     test/escalon5_versiones_test.dart
// Si está en rojo, no hay ZIP.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/version_app.dart';
import 'package:package_info_plus/package_info_plus.dart';

File? _buscarPubspec() {
  var dir = Directory.current;
  while (true) {
    final f = File('${dir.path}/pubspec.yaml');
    if (f.existsSync()) return f;
    final padre = dir.parent;
    if (padre.path == dir.path) return null;
    dir = padre;
  }
}

String _versionPubspec() {
  final pubspec = _buscarPubspec();
  expect(pubspec, isNotNull,
      reason: 'No se encontró pubspec.yaml sobre el directorio actual');
  final m = RegExp(r'''^version:\s*["']?([^"'\s]+)["']?\s*$''',
          multiLine: true)
      .firstMatch(pubspec!.readAsStringSync());
  expect(m, isNotNull, reason: 'pubspec.yaml sin línea version:');
  return m!.group(1)!;
}

Iterable<File> _dartDeLib() {
  final pubspec = _buscarPubspec()!;
  final lib = Directory('${pubspec.parent.path}/lib');
  return lib
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'));
}

void main() {
  test('la versión del pubspec no está escrita a mano en lib/', () {
    final literal = _versionPubspec();
    for (final f in _dartDeLib()) {
      final contenido = f.readAsStringSync();
      expect(contenido.contains(literal), isFalse,
          reason: '${f.path} contiene el literal $literal: la '
              'versión se lee del paquete (VersionApp), no se '
              'escribe a mano');
      expect(
          RegExp(r'static\s+const\s+(String\s+)?appVersion')
              .hasMatch(contenido),
          isFalse,
          reason: '${f.path} declara una constante appVersion: '
              'la única fuente de versión es el paquete');
    }
  });

  test('VersionApp compone la versión del paquete tal cual', () async {
    final literal = _versionPubspec();
    final partes = literal.split('+');
    PackageInfo.setMockInitialValues(
      appName: 'Iron Body Gym',
      packageName: 'com.ironbodygym.ironbody_gym',
      version: partes.first,
      buildNumber: partes.length > 1 ? partes[1] : '',
      buildSignature: '',
    );
    expect(await VersionApp.leer(), literal,
        reason: 'VersionApp debe devolver version+build del '
            'paquete, sin tocarla');
    expect(VersionApp.enCache, literal,
        reason: 'tras leer, la versión queda en caché para '
            'las superficies que pintan en síncrono');
  });
}
