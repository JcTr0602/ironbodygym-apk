/// Recorte real de fotos de cliente (v1.4.1, etapa 4 · Pieza F1).
///
/// Hasta la v1.4.0 el editor de foto era solo visual: el zoom/pan
/// no se aplicaba y se guardaba la foto completa. Aquí vive la
/// parte seria: la geometría del recorte (función pura, testeada),
/// la preparación de la copia de trabajo YA orientada (EXIF
/// aplicado, para que lo que se ve en el editor sea exactamente
/// lo que se recorta) y la aplicación del recorte a un archivo
/// nuevo con escritura atómica.
library;

import 'dart:io';
import 'dart:math' as math;
// (A3d-05: Uint8List llega por foundation; el import de
// dart:typed_data quedó innecesario al salir los bytes de
// las firmas de los isolates.)

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:image/image.dart' as img;

/// Rectángulo de recorte en píxeles de la imagen, o null si la
/// vista no define un recorte válido.
///
/// [matriz] es la transformación del InteractiveViewer. El
/// contrato es traslación + escala uniforme SIN rotación,
/// cizalla, perspectiva ni espejado (lo único que produce el
/// visor de esta app): una matriz fuera de ese contrato se
/// rechaza con null, porque con rotación la región visible deja
/// de ser un rectángulo alineado a ejes y el recorte por
/// rectángulo no sería fiel. Cumplido el contrato, se invierte
/// la matriz y se transforman las 4 esquinas del [viewport]
/// para obtener la región visible del hijo.
/// El hijo ocupa exactamente el viewport y pinta la imagen con
/// BoxFit.cover centrada: el rectángulo pintado se intersecta con
/// la región visible y se convierte a píxeles de imagen.
/// Redondeo cerrado: floor en el origen, ceil en el extremo,
/// clamp a la imagen; si el resultado no llega a 1 px, es null.
/// Ningún valor derivado no finito llega al redondeo: todo se
/// valida antes (null en vez de excepción).
Rect? calcularRecorteFoto({
  required Matrix4 matriz,
  required Size viewport,
  required Size imagen,
}) {
  final vw = viewport.width;
  final vh = viewport.height;
  final iw = imagen.width;
  final ih = imagen.height;
  if (!(vw > 0) || !(vh > 0) || !(iw > 0) || !(ih > 0)) return null;
  if (!vw.isFinite || !vh.isFinite || !iw.isFinite || !ih.isFinite) {
    return null;
  }
  final s = matriz.storage;
  for (final v in s) {
    if (!v.isFinite) return null;
  }
  // Contrato traslación + escala uniforme: escala en [0]=[5],
  // positiva, y cero en rotación/cizalla [1][4], en la tercera
  // fila/columna y en perspectiva [15]=1.
  const eps = 1e-6;
  bool casiCero(double v) => v.abs() <= eps;
  if (!casiCero(s[1]) ||
      !casiCero(s[4]) ||
      !casiCero(s[2]) ||
      !casiCero(s[3]) ||
      !casiCero(s[6]) ||
      !casiCero(s[7]) ||
      !casiCero(s[11]) ||
      (s[15] - 1).abs() > eps) {
    return null;
  }
  final k = s[0];
  if (!(k > 0) || (s[5] - k).abs() > eps * math.max(1, k.abs())) {
    return null;
  }
  final det = matriz.determinant();
  if (det == 0 || !det.isFinite) return null;
  final inversa = Matrix4.copy(matriz)..invert();

  // Región visible del hijo: esquinas del viewport en coords del
  // hijo, y su rectángulo envolvente.
  var minX = double.infinity;
  var minY = double.infinity;
  var maxX = double.negativeInfinity;
  var maxY = double.negativeInfinity;
  for (final esquina in [
    Offset.zero,
    Offset(vw, 0),
    Offset(0, vh),
    Offset(vw, vh),
  ]) {
    final p = MatrixUtils.transformPoint(inversa, esquina);
    if (!p.dx.isFinite || !p.dy.isFinite) return null;
    minX = math.min(minX, p.dx);
    minY = math.min(minY, p.dy);
    maxX = math.max(maxX, p.dx);
    maxY = math.max(maxY, p.dy);
  }

  // Rectángulo pintado de la imagen dentro del hijo (cover).
  final s0 = math.max(vw / iw, vh / ih);
  if (!(s0 > 0) || !s0.isFinite) return null;
  final pLeft = (vw - iw * s0) / 2;
  final pTop = (vh - ih * s0) / 2;
  final pRight = pLeft + iw * s0;
  final pBottom = pTop + ih * s0;
  if (!pLeft.isFinite || !pTop.isFinite || !pRight.isFinite ||
      !pBottom.isFinite) {
    return null;
  }

  // Intersección región visible ∩ imagen pintada.
  final iLeft = math.max(minX, pLeft);
  final iTop = math.max(minY, pTop);
  final iRight = math.min(maxX, pRight);
  final iBottom = math.min(maxY, pBottom);
  if (iRight - iLeft <= 0 || iBottom - iTop <= 0) return null;

  // A píxeles de imagen, con redondeo hacia afuera y clamp.
  // (Se validan finitos ANTES de floor/ceil: con entradas
  // extremas un cociente infinito lanzaría en vez de dar null.)
  final dL = (iLeft - pLeft) / s0;
  final dT = (iTop - pTop) / s0;
  final dR = (iRight - pLeft) / s0;
  final dB = (iBottom - pTop) / s0;
  if (!dL.isFinite || !dT.isFinite || !dR.isFinite || !dB.isFinite) {
    return null;
  }
  var l = dL.floor();
  var t = dT.floor();
  var r = dR.ceil();
  var b = dB.ceil();
  l = math.max(0, math.min(l, iw.toInt() - 1));
  t = math.max(0, math.min(t, ih.toInt() - 1));
  r = math.max(l + 1, math.min(r, iw.toInt()));
  b = math.max(t + 1, math.min(b, ih.toInt()));
  if (r - l < 1 || b - t < 1) return null;
  return Rect.fromLTRB(
      l.toDouble(), t.toDouble(), r.toDouble(), b.toDouble());
}

/// Resultado de preparar la foto de trabajo del editor.
class FotoTrabajo {
  /// Archivo a mostrar y recortar (el original o la copia
  /// orientada).
  final File archivo;

  /// Dimensiones en píxeles de [archivo] (ya orientado).
  final int ancho;
  final int alto;

  const FotoTrabajo({
    required this.archivo,
    required this.ancho,
    required this.alto,
  });

  Size get tamano => Size(ancho.toDouble(), alto.toDouble());
}

/// 1.49 S-A3 (A3d-07): escritura atómica de un archivo dentro
/// de los isolates — tmp + flush + rename, con borrado del
/// temporal si algo falla. Antes el patrón estaba copiado en
/// los dos isolates (y la limpieza, repetida en los llamadores).
bool _escribirBytesAtomico(String ruta, Uint8List bytes) {
  final tmp = File('$ruta.tmp');
  try {
    tmp.writeAsBytesSync(bytes, flush: true);
    tmp.renameSync(ruta);
    return true;
  } catch (_) {
    try {
      tmp.deleteSync();
    } catch (_) {}
    return false;
  }
}

/// 1.23 (Delta Argón 4ª#5): núcleo pesado de [prepararFotoTrabajo]
/// en un isolate vía compute(): decodificar + hornear EXIF +
/// codificar un JPEG de varios megapíxeles en el hilo principal
/// congelaba el editor. package:image es Dart puro (sin
/// plataforma), así que corre igual en el isolate; la escritura
/// atómica va síncrona dentro del isolate y ante cualquier
/// fallo se limpia el temporal y se devuelve null.
/// 1.49 S-A3 (A3d-05): el isolate recibe las RUTAS y lee el
/// archivo dentro — antes el isolate principal leía la foto
/// entera y compute() la copiaba al isolate: doble huella de
/// memoria antes de decodificar.
({int ancho, int alto})? _prepararFotoEnIsolate(
    (String, String) args) {
  final (rutaOrigen, ruta) = args;
  try {
    final bytes = File(rutaOrigen).readAsBytesSync();
    final im = img.decodeImage(bytes);
    if (im == null) return null;
    final ifd = im.exif.imageIfd;
    final orientacion = ifd.hasOrientation ? ifd.orientation : null;
    final orientada = (orientacion != null && orientacion != 1)
        ? img.bakeOrientation(im)
        : im;
    // FOTO-IMPL-7 (adjudicación §2): la copia de trabajo se
    // exporta a q80 — antes q92 re-guardaba la foto POR
    // ENCIMA de la calidad que el selector ya entregó
    // (q75), inflando la fuente sin ganar nada visible.
    // (Aquí no cabe «conservar los bytes»: la orientación
    // EXIF debe quedar horneada en los píxeles, que es el
    // contrato de prepararFotoTrabajo.)
    // A3d-07: la escritura atómica es la compartida.
    if (!_escribirBytesAtomico(
        ruta, img.encodeJpg(orientada, quality: 80))) {
      return null;
    }
    return (ancho: orientada.width, alto: orientada.height);
  } catch (e) {
    // 1.49 S-A3 (A3d-15): la causa queda registrada — antes
    // todo error de lectura/decodificación/escritura se
    // convertía en null sin rastro.
    debugPrint('[FotoRecorte] preparar en isolate falló: $e');
    return null;
  }
}

/// 1.23 (Delta Argón 4ª#5): núcleo pesado de [aplicarRecorteFoto]
/// en un isolate. El Rect (dart:ui) no viaja entre isolates:
/// pasan sus 4 enteros.
bool _aplicarRecorteEnIsolate(
    (String, String, int, int, int, int) args) {
  final (rutaOrigen, ruta, x, y, ancho, alto) = args;
  try {
    // A3d-05: lectura dentro del isolate (ver arriba).
    final bytes = File(rutaOrigen).readAsBytesSync();
    final im = img.decodeImage(bytes);
    if (im == null) return false;
    // FOTO-IMPL-7: sin recorte REAL (el rectángulo es el
    // marco completo) se CONSERVAN los bytes tal cual —
    // re-codificar solo degradaría la foto. Con recorte, la
    // exportación va a q80 (antes q88, por encima de lo que
    // el selector entregó).
    final sinRecorteReal =
        x == 0 && y == 0 && ancho == im.width && alto == im.height;
    // A3d-07: la escritura atómica es la compartida.
    if (sinRecorteReal) {
      return _escribirBytesAtomico(ruta, bytes);
    }
    final cortada =
        img.copyCrop(im, x: x, y: y, width: ancho, height: alto);
    return _escribirBytesAtomico(
        ruta, img.encodeJpg(cortada, quality: 80));
  } catch (e) {
    // A3d-15: con registro, como el isolate de preparación.
    debugPrint('[FotoRecorte] aplicar recorte en isolate falló: $e');
    return false;
  }
}

/// Prepara la copia de trabajo del editor: SIEMPRE un archivo
/// físico con los píxeles ya orientados en [rutaOrientada] (sin
/// depender de que el consumidor respete la etiqueta EXIF).
/// El decodificador JPEG de package:image APLICA la orientación
/// EXIF al decodificar y la consume (verificado con fixtures
/// reales de PIL, orientaciones 6 y 2); si un formato la expusiera
/// SIN aplicarla (exif presente y != 1 tras decodificar), se
/// hornea con bakeOrientation antes de escribir.
/// Devuelve null si la foto no se pudo decodificar o escribir
/// (el editor entonces avisa y ofrece usar la foto completa
/// sin recorte garantizado).
Future<FotoTrabajo?> prepararFotoTrabajo(
  File origen, {
  required String rutaOrientada,
}) async {
  try {
    // Argón #8-2: el trabajo SIEMPRE es un archivo físico con los
    // píxeles ya orientados. Devolver `origen` cuando el
    // decodificador ya aplicó el EXIF dejaba la etiqueta en disco
    // y cualquier consumidor que no respete EXIF (o la copia cruda
    // de `original` si la compresión falla) mostraba la foto girada.
    // bake solo si el decodificador NO aplicó la orientación
    // (post-decode != 1); si ya la aplicó, hornear de nuevo giraría
    // dos veces. (La decisión vive en _prepararFotoEnIsolate.)
    final r = await compute(
        _prepararFotoEnIsolate, (origen.path, rutaOrientada));
    if (r == null) {
      // Fallo dentro del isolate: misma limpieza que el camino
      // clásico (ni archivo final parcial ni temporal).
      try {
        await File(rutaOrientada).delete();
      } catch (_) {}
      try {
        await File('$rutaOrientada.tmp').delete();
      } catch (_) {}
      return null;
    }
    return FotoTrabajo(
      archivo: File(rutaOrientada),
      ancho: r.ancho,
      alto: r.alto,
    );
  } catch (e) {
    // A3d-15: con registro.
    debugPrint('[FotoRecorte] prepararFotoTrabajo falló: $e');
    // [rutaOrientada] es una ruta de trabajo del llamador
    // (nombre único del editor): si algo falló a mitad de camino
    // no se deja ni el archivo final parcial ni su temporal.
    try {
      await File(rutaOrientada).delete();
    } catch (_) {}
    try {
      await File('$rutaOrientada.tmp').delete();
    } catch (_) {}
    return null;
  }
}

/// Aplica [recorte] (píxeles) sobre [trabajo] y escribe el JPEG
/// resultante en [rutaDestino] (atómico). Devuelve el archivo o
/// null si algo falló (decodificar, recortar o escribir).
Future<File?> aplicarRecorteFoto({
  required File trabajo,
  required Rect recorte,
  required String rutaDestino,
}) async {
  try {
    final ok = await compute(
        _aplicarRecorteEnIsolate,
        (
          trabajo.path,
          rutaDestino,
          recorte.left.toInt(),
          recorte.top.toInt(),
          recorte.width.toInt(),
          recorte.height.toInt(),
        ));
    if (!ok) {
      try {
        await File('$rutaDestino.tmp').delete();
      } catch (_) {}
      return null;
    }
    return File(rutaDestino);
  } catch (e) {
    // A3d-15: con registro.
    debugPrint('[FotoRecorte] aplicarRecorteFoto falló: $e');
    try {
      await File('$rutaDestino.tmp').delete();
    } catch (_) {}
    return null;
  }
}
