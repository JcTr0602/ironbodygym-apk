// test/g151_act_textos_test.dart (Gestión 1.51)
// PORTE ACT: pieza 1 de GymCuba 0.6.3 (A-01/A-02, textos
// del aviso) adaptada a las superficies de Gestión.
// El cuerpo de la ventana SIN vía ligera prometía «se
// descarga sola» y «No pierdes nada de lo guardado»:
// nada se descarga sin el toque del botón y la promesa
// absoluta sale; el texto describe el toque real.
import 'package:flutter_test/flutter_test.dart';

import 'package:ironbody_gym/actualizacion_app.dart';
import 'package:ironbody_gym/actualizacion_textos.dart';
import 'package:ironbody_gym/version_aviso.dart';

void main() {
  const veredicto = VeredictoVersionGestion(
    estado: 'recomendada',
    instalada: '1.50.0',
    ultima: '1.51.0',
    minima: '1.40.0',
  );

  final ofertaSinParche = OfertaActualizacion(
    releaseId: 'rel-151',
    version: '1.51.0',
    versionCode: 113,
    tamanoBytes: 136314880,
    sha256: 'a' * 64,
    urlDescarga: 'https://example.test/app.apk',
    urlExpiraEn: DateTime.now().add(const Duration(hours: 1)),
  );

  final ofertaConParche = OfertaActualizacion(
    releaseId: 'rel-151',
    version: '1.51.0',
    versionCode: 113,
    tamanoBytes: 136314880,
    sha256: 'a' * 64,
    urlDescarga: 'https://example.test/app.apk',
    urlExpiraEn: DateTime.now().add(const Duration(hours: 1)),
    parche: ParcheOferta(
      desdeVersionCode: 112,
      desdeTamanoBytes: 130000000,
      desdeSha256: 'b' * 64,
      tamanoBytes: 6920602,
      sha256: 'c' * 64,
      urlDescarga: 'https://example.test/parche.bsdiff',
    ),
  );

  test('cuerpo sin ligera: describe el toque real, sin promesas', () {
    final cuerpo = cuerpoVentanaActualizacion(veredicto, ofertaSinParche,
        ligera: false);
    expect(cuerpo, contains('Actualizar ahora'));
    expect(cuerpo, isNot(contains('se descarga sola')));
    expect(cuerpo, isNot(contains('No pierdes nada')));
    expect(cuerpo, isNot(contains('no pierdes nada')));
  });

  test('cuerpo con ligera afirmada pero oferta SIN parche: '
      'cae a la forma completa sin reventar', () {
    final cuerpo = cuerpoVentanaActualizacion(veredicto, ofertaSinParche,
        ligera: true);
    expect(cuerpo, contains('Actualizar ahora'));
  });

  test('banda y botón con ligera rancia sin parche: forma '
      'completa, sin cifra ligera', () {
    final banda = textoBandaActualizacion(veredicto, ofertaSinParche,
        ligera: true);
    expect(banda, isNot(contains('solo')));
    expect(
        etiquetaBotonVentanaActualizacion(ofertaSinParche, ligera: true),
        'Actualizar ahora');
  });

  test('con parche y ligera: la cifra ligera sigue saliendo', () {
    final banda = textoBandaActualizacion(veredicto, ofertaConParche,
        ligera: true);
    expect(banda, contains('solo'));
    expect(
        etiquetaBotonVentanaActualizacion(ofertaConParche, ligera: true),
        contains('Actualizar ('));
  });
}
