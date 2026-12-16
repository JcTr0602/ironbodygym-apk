// lib/actualizador_verificacion.dart (Gestion)
// ACTUALIZADOR R5 (diseño §5.6): la verificación
// completa ANTES de ofrecer instalar. En orden, y
// todas obligatorias:
//
// 1. Tamaño exacto del manifiesto.
// 2. SHA-256 completo en streaming, igual al del
//    manifiesto.
// 3. El APK declara el paquete de la casa.
// 4. Su versionCode es EXACTAMENTE el de la release y
//    mayor que el instalado.
// 5. Su certificado firmante coincide con el esperado.
//
// El ancla de identidad (pasos 3 y 5) es doble: si el
// manifiesto trae paquete/certificado, mandan; si no,
// manda la app YA instalada (su paquete y su
// certificado, leídos por el puente nativo) — que es
// exactamente lo que Android va a exigir al instalar
// encima. Descubrir una firma equivocada DESPUÉS de
// descargar ~127 MB sería un fracaso evitable (§5.6).
//
// La lectura del APK (paquete/versión/certificado) va
// por el puerto [PuertoInfoApk]: en producción lo
// implementa el puente nativo (R6); en tests, un doble.
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';

import 'actualizacion_app.dart';

/// A4A-02 (1.49): SHA-256 de un archivo grande en un
/// isolate aparte (función top-level, solo recibe la
/// ruta): mismo digest y mismos veredictos, sin
/// procesar ~100 MB en el isolate de la UI.
Future<String> sha256DeArchivoEnIsolate(String ruta) =>
    Isolate.run(() async {
      final digest = await sha256.bind(File(ruta).openRead()).first;
      return digest.toString();
    });

/// El paquete de esta app (fijo del diseño §5.2).
const String kPaqueteAppGestion = 'com.ironbodygym.ironbody_gym';

/// Lo que el puente nativo lee de un APK o de la app
/// instalada.
class InfoApk {
  final String paquete;
  final int versionCode;
  final String? certificadoSha256;

  const InfoApk({
    required this.paquete,
    required this.versionCode,
    this.certificadoSha256,
  });
}

/// Puerto de lectura de APKs (lo implementa el canal
/// nativo `ironbody_gym/actualizador`).
abstract interface class PuertoInfoApk {
  /// Info del APK en [ruta]; null si no se puede leer
  /// como APK válido.
  Future<InfoApk?> infoApk(String ruta);

  /// Info de la app instalada (el ancla de identidad).
  Future<InfoApk?> infoInstalada();
}

enum FalloVerificacion {
  tamano,
  hash,
  ilegible,
  paquete,
  version,
  certificado,
}

class ResultadoVerificacion {
  final bool ok;
  final FalloVerificacion? fallo;
  final String? detalle;

  const ResultadoVerificacion.ok()
      : ok = true,
        fallo = null,
        detalle = null;

  const ResultadoVerificacion.fallo(this.fallo, [this.detalle])
      : ok = false;
}

class VerificadorActualizacion {
  VerificadorActualizacion({required this.puerto});

  final PuertoInfoApk puerto;

  /// Verifica el archivo [archivo] (el parcial ya
  /// completo) contra la [oferta]. [versionCodeInstalado]
  /// es el de la app en el teléfono: la release debe
  /// superarlo, no solo igualarlo.
  Future<ResultadoVerificacion> verificar({
    required File archivo,
    required OfertaActualizacion oferta,
    required int versionCodeInstalado,
  }) async {
    // 1 · Tamaño exacto.
    // 1.50 (A4A-26): un fallo de LECTURA al verificar
    // (el archivo desapareció o el disco falló entre la
    // descarga y la comprobación) tiene desenlace de
    // error — `ilegible` con su detalle — en vez de
    // lanzar y dejar la pasada sin veredicto.
    final int tamanoReal;
    try {
      tamanoReal = await archivo.length();
    } catch (e) {
      return ResultadoVerificacion.fallo(
          FalloVerificacion.ilegible, 'lectura_tamano: $e');
    }
    if (tamanoReal != oferta.tamanoBytes) {
      return ResultadoVerificacion.fallo(
          FalloVerificacion.tamano, '$tamanoReal!=${oferta.tamanoBytes}');
    }

    // 2 · SHA-256 en streaming (nunca en memoria).
    // 1.1 · P-09 (ADJ-YUNQUE-6 §2.7): la comparación
    // normaliza a minúsculas AMBOS lados — el digest
    // ya nace en minúsculas, pero un manifiesto con la
    // huella en mayúsculas rechazaba una actualización
    // legítima tras descargarla entera. (La regla de
    // publicación sigue siendo minúsculas; esto es la
    // red en la comparación, no otra regla.)
    final String digest;
    try {
      digest = await sha256DeArchivoEnIsolate(archivo.path);
    } catch (e) {
      // A4A-26: ídem en la huella — error, no excepción.
      return ResultadoVerificacion.fallo(
          FalloVerificacion.ilegible, 'lectura_hash: $e');
    }
    if (digest != oferta.sha256.toLowerCase()) {
      return ResultadoVerificacion.fallo(FalloVerificacion.hash,
          'sha256 distinto del manifiesto');
    }

    // 3–5 · Identidad del APK por el puente nativo.
    // 1.51 · PORTE ACT (pieza 8, V-06 adaptada): un puerto
    // que LANZA degrada a null, como el puente real ya
    // hace por dentro — el desenlace es el tipado
    // `ilegible`, no una excepción que escapa y deja al
    // llamante sin veredicto.
    InfoApk? info;
    try {
      info = await puerto.infoApk(archivo.path);
    } catch (_) {
      info = null;
    }
    if (info == null) {
      return const ResultadoVerificacion.fallo(
          FalloVerificacion.ilegible, 'infoApk null');
    }
    InfoApk? instalada;
    try {
      instalada = await puerto.infoInstalada();
    } catch (_) {
      instalada = null;
    }

    final paqueteEsperado =
        oferta.paquete ?? instalada?.paquete ?? kPaqueteAppGestion;
    if (info.paquete != paqueteEsperado) {
      return ResultadoVerificacion.fallo(
          FalloVerificacion.paquete, '${info.paquete}!=$paqueteEsperado');
    }

    if (info.versionCode != oferta.versionCode ||
        info.versionCode <= versionCodeInstalado) {
      return ResultadoVerificacion.fallo(FalloVerificacion.version,
          'apk=${info.versionCode} release=${oferta.versionCode} '
          'instalado=$versionCodeInstalado');
    }

    final certApk = info.certificadoSha256?.toLowerCase();
    if (certApk == null || certApk.isEmpty) {
      return const ResultadoVerificacion.fallo(
          FalloVerificacion.certificado, 'apk sin certificado legible');
    }
    // P-09: el certificado del manifiesto también se
    // normaliza (el del APK y el de la instalada ya se
    // normalizaban; este era el lado que faltaba).
    final certManifiesto = oferta.certificadoSha256?.toLowerCase();
    if (certManifiesto != null && certApk != certManifiesto) {
      return ResultadoVerificacion.fallo(FalloVerificacion.certificado,
          'no coincide con el del manifiesto');
    }
    // F1F-13: un certificado '' es AUSENCIA de ancla, no
    // ancla: se normaliza a null antes de cualquier uso.
    final certInstaladaCrudo =
        instalada?.certificadoSha256?.toLowerCase();
    final certInstalada =
        (certInstaladaCrudo == null || certInstaladaCrudo.isEmpty)
            ? null
            : certInstaladaCrudo;
    if (certInstalada != null && certApk != certInstalada) {
      return ResultadoVerificacion.fallo(FalloVerificacion.certificado,
          'no coincide con el de la app instalada');
    }
    if (certManifiesto == null && certInstalada == null) {
      // 1.51 · PORTE ACT (nota N-4 del paso 0, verificada
      // en Gestión): si la INSTALADA no se pudo leer
      // (instalada == null) y el manifiesto omite el
      // certificado, el desenlace honesto es el
      // transitorio `ilegible`, no el determinista
      // `certificado` — el tropiezo del puente no es una
      // firma equivocada y no debe quemar el archivo.
      if (instalada == null) {
        return const ResultadoVerificacion.fallo(
            FalloVerificacion.ilegible, 'instalada no legible');
      }
      // Sin ninguna ancla de certificado no se instala:
      // fallar cerrado es la única lectura segura (§5.6).
      return const ResultadoVerificacion.fallo(
          FalloVerificacion.certificado, 'sin ancla de certificado');
    }

    return const ResultadoVerificacion.ok();
  }
}
