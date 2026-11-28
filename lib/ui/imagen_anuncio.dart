/// ANUNCIOS J-07 — la foto controlada de un anuncio:
/// compresión con presupuesto estricto (WebP, ≤960 px
/// de ancho y ≤150 KB) y subida al bucket del sistema.
///
/// ACOPLAMIENTO («espera contrato SQL»): el nombre del
/// bucket vive en sql/BUCKET_IMAGENES.md del carril SQL,
/// que aún no existe; [bucketImagenesAnuncios] es el
/// valor provisional y TODA la subida/borrado pasa por
/// los adaptadores de este archivo — si la RPC/bucket
/// no existen, las funciones devuelven null/no hacen
/// nada y el editor degrada con mensaje honesto.
library;

import 'dart:typed_data';

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image/image.dart' as img;
import 'package:supabase_flutter/supabase_flutter.dart';

/// Bucket de las imágenes de anuncios («espera
/// contrato SQL»: sql/BUCKET_IMAGENES.md).
const bucketImagenesAnuncios = 'anuncios';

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
/// la URL pública; cualquier fallo (bucket inexistente
/// — «espera contrato SQL» — o sin red) ⇒ null.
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
    return storage.getPublicUrl(nombre);
  } catch (_) {
    return null;
  }
}

/// Al borrar un anuncio con imagen, intenta borrar
/// también el objeto del bucket (si la URL es de ese
/// bucket). Los fallos se tragan: el anuncio ya se
/// borró y un objeto huérfano no bloquea al dueño.
Future<void> borrarImagenAnuncioReal(String url) async {
  try {
    final marca = '/$bucketImagenesAnuncios/';
    final i = url.indexOf(marca);
    if (i < 0) return;
    final ruta = Uri.decodeComponent(url.substring(i + marca.length));
    await Supabase.instance.client.storage
        .from(bucketImagenesAnuncios)
        .remove([ruta]);
  } catch (_) {}
}
