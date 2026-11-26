/// Escalón 5 (1.32) · Piezas 2+3 — COMPUERTA de versión y
/// novedades. Rehecha en E1-G2 (censo #27 extendido):
///
/// La 1.31 salió SIN su entrada en «Lo Nuevo» (la lista se
/// quedó en 1.30.0) y la constante a mano de la versión
/// quedó atrás del pubspec una y otra vez (la última:
/// '1.37.1+99' dentro de la 1.39). Desde E1-G2 la versión
/// se lee del paquete instalado (VersionApp) y NO existe
/// constante: esta compuerta ata las fuentes que quedan —
/// la suite FALLA si la primera entrada de `novedades` no
/// es la versión del pubspec, o si el literal del pubspec
/// o una declaración `appVersion` reaparecen escritos en
/// lib/ (la guarda fina vive en version_guard_test.dart;
/// aquí se repite el barrido como segunda red).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/novedades.dart';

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

void main() {
  test('compuerta: la versión vive solo en el pubspec '
      '(sin constante a mano)', () {
    final literal = _versionPubspec();
    final pubspec = _buscarPubspec()!;
    final lib = Directory('${pubspec.parent.path}/lib');
    final archivos = lib
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'));
    for (final f in archivos) {
      final contenido = f.readAsStringSync();
      expect(contenido.contains(literal), isFalse,
          reason: '${f.path} contiene el literal $literal: la '
              'versión se lee del paquete (VersionApp)');
      expect(
          RegExp(r'static\s+const\s+(String\s+)?appVersion')
              .hasMatch(contenido),
          isFalse,
          reason: '${f.path} declara una constante appVersion');
    }
  });

  test('compuerta: la primera novedad es la versión actual', () {
    final semantica = _versionPubspec().split('+').first;
    expect(novedades, isNotEmpty);
    expect(novedades.first.version, semantica,
        reason:
            'La última entrada de «Lo Nuevo» (lib/novedades.dart) '
            'debe ser la versión del pubspec: $semantica');
    expect(novedades.first.cambios, isNotEmpty,
        reason: 'la versión actual debe traer cambios que contar');
  });

  test('la doble entrada de la 1.32: 1.31.0 existe y no está vacía',
      () {
    // La 1.31.0 se entregó sin entrada propia; la 1.32 la trae
    // de forma retroactiva. Si alguien la «limpia», la suite
    // grita: los teléfonos que saltan de la 1.30 a la 1.32
    // merecen leer también lo que trajo la 1.31.
    final e131 = novedades.where((n) => n.version == '1.31.0').toList();
    expect(e131, hasLength(1),
        reason: 'falta la entrada retroactiva de la 1.31.0');
    expect(e131.single.cambios, isNotEmpty);
  });
}
