/// ANUNCIOS J-07 — la foto controlada de un anuncio:
/// compresión con presupuesto estricto (WebP, ≤960 px
/// de ancho y ≤150 KB) y subida al bucket del sistema.
///
/// CONTRATO SQL FINAL (impl_tmp/SQL.md §3 y
/// sql/08_BUCKET_IMAGENES.md): el bucket público es
/// `anuncios-imagenes` y lo que viaja a la RPC y se
/// guarda en la fila es el PATH dentro del bucket
/// (`anuncio-<id>.webp`), nunca la URL: la URL pública
/// la construye cada app al pintar. TODA la
/// subida/borrado pasa por los adaptadores de este
/// archivo — si el bucket no existe aún, las funciones
/// devuelven null/no hacen nada y el editor degrada con
/// mensaje honesto.
library;

import 'dart:typed_data';

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image/image.dart' as img;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config.dart' show AppConfig;

/// Bucket de las imágenes de anuncios (contrato SQL
/// final: sql/08_BUCKET_IMAGENES.md).
const bucketImagenesAnuncios = 'anuncios-imagenes';

/// URL pública de la foto a partir de su path dentro
/// del bucket (lo que pintan la tarjeta y el editor).
/// Un valor que ya es URL http(s) se respeta tal cual
/// (copias locales viejas del panel guardaban la URL).
String? urlPublicaImagenAnuncioGestion(String? path) {
  final p = path?.trim() ?? '';
  if (p.isEmpty) return null;
  if (p.startsWith('http://') || p.startsWith('https://')) return p;
  final limpio = p.startsWith('/') ? p.substring(1) : p;
  return '${AppConfig.supabaseUrl}/storage/v1/object/public/'
      '$bucketImagenesAnuncios/$limpio';
}

/// Presupuesto de la foto de un anuncio (J-07a).
const anchoMaxImagenAnuncio = 960;
const bytesMaxImagenAnuncio = 150 * 1024;

/// Comprime [original] al presupuesto: primero WebP
/// vía flutter_image_compress (el compresor de la
/// casa, el de comprobantes) bajando la calidad hasta
/// caber en ≤150 KB; si el plugin no está (p. ej. en
/// tests) o falla, cae a JPEG con package:image
/// cumpliendo el mismo tope — desviación anotada en
/// impl_tmp/GESTION.md. Null solo si ni decodifica.
Future<({Uint8List bytes, String ext})?> comprimirImagenAnuncio(
    Uint8List original) async {
  // Vía WebP (plataforma).
  try {
    for (final calidad in const [85, 70, 55, 40]) {
      final res = await FlutterImageCompress.compressWithList(
        original,
        minWidth: anchoMaxImagenAnuncio,
        minHeight: anchoMaxImagenAnuncio,
        quality: calidad,
        format: CompressFormat.webp,
      );
      if (res.isNotEmpty && res.length <= bytesMaxImagenAnuncio) {
        return (bytes: res, ext: 'webp');
      }
      if (res.isNotEmpty && calidad == 40) {
        // Ni a la calidad más baja cabe: se sigue con
        // el fallback JPEG antes de rendirse.
        break;
      }
    }
  } catch (_) {
    // Sin plugin (tests) o fallo de plataforma: fallback.
  }
  // Fallback JPEG puro (package:image, Dart puro).
  try {
    final decodificada = img.decodeImage(original);
    if (decodificada == null) return null;
    var trabajo = decodificada;
    if (trabajo.width > anchoMaxImagenAnuncio) {
      trabajo = img.copyResize(trabajo, width: anchoMaxImagenAnuncio);
    }
    for (final calidad in const [85, 70, 55, 40, 30]) {
      final bytes = img.encodeJpg(trabajo, quality: calidad);
      if (bytes.length <= bytesMaxImagenAnuncio) {
        return (bytes: bytes, ext: 'jpg');
      }
    }
    return null;
  } catch (_) {
    return null;
  }
}

/// Adaptador de subida real: sube al bucket y devuelve
/// el PATH dentro del bucket (contrato SQL final: es
/// lo que viaja en p_imagen_path); cualquier fallo
/// (bucket aún no creado o sin red) ⇒ null.
Future<String?> subirImagenAnuncioReal(
    Uint8List bytes, String ext) async {
  try {
    final nombre =
        'anuncio-${DateTime.now().microsecondsSinceEpoch}.$ext';
    final storage =
        Supabase.instance.client.storage.from(bucketImagenesAnuncios);
    await storage.uploadBinary(
      nombre,
      bytes,
      fileOptions: FileOptions(
        contentType: ext == 'webp' ? 'image/webp' : 'image/jpeg',
        upsert: true,
      ),
    );
    return nombre;
  } catch (_) {
    return null;
  }
}

/// Al borrar un anuncio con imagen, intenta borrar
/// también el objeto del bucket. Acepta el path del
/// contrato o una URL pública vieja (extrae el path).
/// Los fallos se tragan: el anuncio ya se borró y un
/// objeto huérfano no bloquea al dueño.
Future<void> borrarImagenAnuncioReal(String pathOUrl) async {
  try {
    var ruta = pathOUrl.trim();
    final marca = '/$bucketImagenesAnuncios/';
    final i = ruta.indexOf(marca);
    if (i >= 0) ruta = ruta.substring(i + marca.length);
    if (ruta.isEmpty || ruta.contains('://')) return;
    await Supabase.instance.client.storage
        .from(bucketImagenesAnuncios)
        .remove([Uri.decodeComponent(ruta)]);
  } catch (_) {}
}
