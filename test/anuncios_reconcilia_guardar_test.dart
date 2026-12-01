/// ANUNCIOS RECONCILIA (Gestión) — guardar contra el
/// contrato SQL final (impl_tmp/SQL.md §3):
/// - el envío usa p_imagen_path (path en el bucket
///   anuncios-imagenes) y NO manda p_imagen_url;
/// - ANUNCIOS P1 (2026-12-01): el envío SÍ manda
///   p_cta_mensaje — el parámetro ya existe en la RPC
///   viva y el mensaje prellenado de WhatsApp se
///   persiste (antes este test fijaba lo contrario:
///   el contrato viejo lo tiraba a la basura);
/// - el tipo CTA viaja en el vocabulario del contrato
///   (ruta_interna|url_https|whatsapp) y al parsear se
///   traduce al del editor (pantalla|web|whatsapp);
/// - el bucket es anuncios-imagenes y la URL pública se
///   construye desde el path.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/anuncios_admin.dart';
import 'package:ironbody_gym/config.dart';
import 'package:ironbody_gym/ui/imagen_anuncio.dart';

import 'anuncios_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('RECONCILIA · _guardarReal manda p_imagen_path y '
      'p_cta_mensaje, y no manda p_imagen_url', () {
    final fuente =
        File('lib/ui/panel_anuncios.dart').readAsStringSync();
    expect(fuente, contains("'p_imagen_path': d.imagenPath"));
    expect(fuente, isNot(contains("'p_imagen_url'")));
    // ANUNCIOS P1: el mensaje prellenado ya se persiste.
    expect(fuente, contains("'p_cta_mensaje': d.ctaMensaje"));
    // Los parámetros confirmados del contrato van todos.
    for (final p in [
      'p_fijado',
      'p_categoria',
      'p_cta_texto',
      'p_cta_tipo',
      'p_cta_destino',
      'p_cta_mensaje',
      'p_republicar',
      'p_imagen_path',
    ]) {
      expect(fuente, contains("'$p'"), reason: 'falta $p en el envío');
    }
  });

  test('RECONCILIA · traducción de tipos CTA en la frontera', () {
    expect(ctaTipoServidorDesdeEditor('pantalla'), 'ruta_interna');
    expect(ctaTipoServidorDesdeEditor('web'), 'url_https');
    expect(ctaTipoServidorDesdeEditor('whatsapp'), 'whatsapp');
    expect(ctaTipoServidorDesdeEditor(null), isNull);
    expect(ctaTipoEditorDesdeServidor('ruta_interna'), 'pantalla');
    expect(ctaTipoEditorDesdeServidor('url_https'), 'web');
    expect(ctaTipoEditorDesdeServidor('whatsapp'), 'whatsapp');
    // Al parsear una fila del contrato, el modelo queda
    // en vocabulario del editor.
    final a = parseAnunciosAdmin({
      'ok': true,
      'anuncios': [
        filaAnuncio(extra: const {
          'cta_tipo': 'url_https',
          'cta_texto': 'Ver',
          'cta_destino': 'https://ejemplo.cu',
          'imagen_path': 'anuncio-9.webp',
          'publicacion_revision': 2,
        }),
      ],
    }).single;
    expect(a.ctaTipo, 'web');
    expect(a.imagenPath, 'anuncio-9.webp');
  });

  test('RECONCILIA · bucket anuncios-imagenes y URL desde el path', () {
    expect(bucketImagenesAnuncios, 'anuncios-imagenes');
    expect(
        urlPublicaImagenAnuncioGestion('anuncio-9.webp'),
        '${AppConfig.supabaseUrl}/storage/v1/object/public/'
        'anuncios-imagenes/anuncio-9.webp');
    expect(urlPublicaImagenAnuncioGestion(null), isNull);
    expect(urlPublicaImagenAnuncioGestion(''), isNull);
  });
}
