// 1.50 · A6a-20 — la foto de la carga corre desacoplada en
// segundo plano: _cargarInterno ya no espera a FotoCache.obtener
// (descarga de red con timeout de 30 s) para devolver.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha.dart').readAsStringSync();
  final iniCargar = src.indexOf('Future<void> _cargarInterno');
  final iniFoto = src.indexOf('Future<void> _fotoCargaSegundoPlano');
  final cargar = src.substring(iniCargar, iniFoto);
  final foto = src.substring(iniFoto, src.indexOf('_clienteNoEncontrado', iniFoto));

  test('_cargarInterno dispara la foto con unawaited y no la espera', () {
    expect(cargar, contains('unawaited(_fotoCargaSegundoPlano('));
    expect(cargar, isNot(contains('FotoCache.instance')));
  });

  test('la descarga vive en el método desacoplado, con su guarda _fotoGen',
      () {
    expect(foto, contains('FotoCache.instance'));
    expect(foto, contains('++_fotoGen'));
    expect(foto, contains('gen == _fotoGen'));
  });
}
