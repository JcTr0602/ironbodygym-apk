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

import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image/image.dart' as img;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../app_log.dart';
import '../config.dart' show AppConfig;

/// A10-23·l (ADJ-150-11, acotada): timeout HOLGADO de las
/// operaciones de Storage de la imagen de anuncio: sin
/// él, una red colgada congelaba para siempre el editor
/// (PopScope sin salida) y el fallo se tragaba a null
/// sin bitácora.
const timeoutImagenAnuncio = Duration(seconds: 60);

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

/// ¿Los [bytes] caben en el presupuesto MEDIDO: pesan
/// ≤150 KB, decodifican y su ancho es ≤960 px?
/// YUNQUE 1.40 (B-2): la vía WebP del plugin recibe
/// `minWidth/minHeight` = 960, que por su semántica es
/// un MÍNIMO, no un tope — una imagen muy panorámica
/// podía salir con ancho >960 y colarse si pesaba poco.
/// El resultado del plugin solo se acepta si el ancho
/// medido al decodificar cabe; si no, la compresión cae
/// al fallback JPEG, que sí recorta el ancho
/// explícitamente. Bytes no decodificables ⇒ false.
bool imagenAnuncioDentroDePresupuesto(Uint8List bytes) {
  if (bytes.isEmpty || bytes.length > bytesMaxImagenAnuncio) {
    return false;
  }
  // decodeImage puede LANZAR ante bytes malformados (no
  // siempre devuelve null): la guarda es total, todo lo
  // no decodificable limpiamente es «fuera».
  try {
    final decodificada = img.decodeImage(bytes);
    if (decodificada == null) return false;
    return decodificada.width <= anchoMaxImagenAnuncio;
  } catch (_) {
    return false;
  }
}

/// 1.49 (A10-07·l): el fallback JPEG puro, como función
/// de nivel superior para poder correrla en un isolate
/// con `Isolate.run` — decodificar/redimensionar/codificar
/// una foto grande en el hilo de UI congelaba la pantalla.
/// Devuelve los primeros bytes JPEG que caben en el
/// presupuesto, o null si ni decodifica ni cabe a la
/// calidad más baja. Misma lógica y mismo orden de
/// calidades que la vía en línea anterior.
Uint8List? _jpegAnuncioDentroDePresupuesto(Uint8List original) {
  try {
    final decodificada = img.decodeImage(original);
    if (decodificada == null) return null;
    var trabajo = decodificada;
    if (trabajo.width > anchoMaxImagenAnuncio) {
      trabajo = img.copyResize(trabajo, width: anchoMaxImagenAnuncio);
    }
    // A10-24·l (1.50): un resultado null/no utilizable de una
    // vía se trata como «fuera de presupuesto», nunca como
    // válido: se sigue comprimiendo — calidades y, si ni a la
    // más baja cabe, ANCHO progresivo (720/540/405/300) —
    // hasta encajar; solo si ni así cabe se devuelve null y
    // quien llama avisa de que no fue posible.
    var actual = trabajo;
    while (true) {
      for (final calidad in const [85, 70, 55, 40, 30]) {
        final bytes = img.encodeJpg(actual, quality: calidad);
        if (bytes.length <= bytesMaxImagenAnuncio) {
          return bytes;
        }
      }
      if (actual.width <= 300) return null;
      final nuevoAncho = (actual.width * 3) ~/ 4;
      actual = img.copyResize(actual, width: nuevoAncho < 300 ? 300 : nuevoAncho);
    }
  } catch (_) {
    return null;
  }
}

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
        // YUNQUE 1.40 (B-2): pesando poco no basta — el
        // ancho se verifica midiendo el resultado. Si
        // rebasa, bajar la calidad no lo recorta: se
        // sigue con el fallback JPEG, que sí lo recorta.
        // 1.49 (A10-07·l): la medición decodifica la
        // imagen: corre en un isolate para no congelar
        // la UI con fotos grandes.
        if (await Isolate.run(
            () => imagenAnuncioDentroDePresupuesto(res))) {
          return (bytes: res, ext: 'webp');
        }
        break;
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
  // 1.49 (A10-07·l): todo el trabajo corre en un isolate;
  // el resultado (bytes o null) es idéntico al de la vía
  // en línea anterior.
  final bytes =
      await Isolate.run(() => _jpegAnuncioDentroDePresupuesto(original));
  if (bytes == null) return null;
  return (bytes: bytes, ext: 'jpg');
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
    await storage
        .uploadBinary(
          nombre,
          bytes,
          fileOptions: FileOptions(
            contentType: ext == 'webp' ? 'image/webp' : 'image/jpeg',
            upsert: true,
          ),
        )
        .timeout(timeoutImagenAnuncio);
    return nombre;
  } catch (e) {
    // A10-23·l: el null se mantiene (el editor lo trata
    // como fallo reintentable con mensaje), pero ya no es
    // silencioso: queda en bitácora.
    AppLog.error('anuncios', 'subir_imagen_fallo', d: '$e');
    return null;
  }
}

/// La ruta dentro del bucket a partir del path del
/// contrato o de una URL pública vieja (extrae lo que
/// sigue a la marca del bucket).
String rutaObjetoImagenAnuncio(String pathOUrl) {
  var ruta = pathOUrl.trim();
  final marca = '/$bucketImagenesAnuncios/';
  final i = ruta.indexOf(marca);
  if (i >= 0) ruta = ruta.substring(i + marca.length);
  return ruta;
}

/// ¿Alguna ruta de [pathsOtros] apunta al MISMO objeto
/// del bucket que [pathOUrl]? La comparación es por ruta
/// en el bucket: da igual que un lado guarde el path del
/// contrato y el otro una URL pública vieja.
/// YUNQUE 1.40 (B-1): un anuncio DUPLICADO comparte el
/// objeto con su original; antes de borrar el objeto
/// hay que saber si otro anuncio vivo lo referencia.
bool imagenAnuncioCompartida(
    Iterable<String?> pathsOtros, String pathOUrl) {
  final mia = rutaObjetoImagenAnuncio(pathOUrl);
  if (mia.isEmpty || mia.contains('://')) return false;
  return pathsOtros.any(
      (p) => p != null && rutaObjetoImagenAnuncio(p) == mia);
}

/// Al borrar un anuncio con imagen, intenta borrar
/// también el objeto del bucket. Acepta el path del
/// contrato o una URL pública vieja (extrae el path).
/// Los fallos se tragan: el anuncio ya se borró y un
/// objeto huérfano no bloquea al dueño.
Future<void> borrarImagenAnuncioReal(String pathOUrl) async {
  try {
    final ruta = rutaObjetoImagenAnuncio(pathOUrl);
    if (ruta.isEmpty || ruta.contains('://')) return;
    await Supabase.instance.client.storage
        .from(bucketImagenesAnuncios)
        .remove([Uri.decodeComponent(ruta)])
        .timeout(timeoutImagenAnuncio);
  } catch (e) {
    // A10-23·l: el borrado sigue sin bloquear (el anuncio
    // ya se borró), pero el fallo ya no es silencioso.
    AppLog.error('anuncios', 'borrar_imagen_fallo', d: '$e');
  }
}
