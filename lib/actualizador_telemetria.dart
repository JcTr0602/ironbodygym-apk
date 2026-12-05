// lib/actualizador_telemetria.dart (Gestion)
// ACTUALIZADOR R10 (diseño §5.9): telemetría MÍNIMA y
// local del receptor. Solo hechos del flujo, sin PII:
// nada de nombre, teléfono, cliente_id ni —jamás— la
// URL prefirmada (es una credencial temporal, §5.3).
// La instalación se identifica por el SHA-256 de su
// installation_id, nunca por el id en claro.
//
// Los eventos viven en <soporte>/actualizaciones/
// eventos.json (lista JSON, tope 200, el más viejo sale
// primero). Escribir NUNCA lanza: un fallo de telemetría
// no puede tumbar una descarga ni una instalación. El
// drenado para el futuro cableado de sync queda en
// [drenar]: devuelve los eventos y limpia el archivo.
//
// ADAPTACION GESTION (espec, adaptacion 6): se busco el
// canal de diagnosticos vivo de Gestion. Lo que hay es
// AppLog (bitacora LOCAL en el aparato, sin transporte)
// y CrashReport (canal Crashlytics SOLO para errores,
// saneados). Ninguno es un transporte de eventos del
// flujo de actualizacion, asi que esta telemetria queda
// LOCAL, identica a la de Clientes: eventos.json en la
// raiz del actualizador, drenable por [drenar] cuando un
// carril futuro lo cablee. NO se inventa transporte.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// Tipos de evento del flujo (contrato §5.9).
abstract final class EventoActualizacion {
  static const ofrecida = 'ofrecida';
  static const descargaIniciada = 'descarga_iniciada';
  static const descargaPausada = 'descarga_pausada';
  static const descargaReanudada = 'descarga_reanudada';
  static const descargaCompletada = 'descarga_completada';

  /// 0.3.3 · C1: la pasada terminó en ERROR (no en
  /// pausa): hasta hoy las descargas fallidas no
  /// dejaban evento — el teléfono real del 2026-12-03
  /// falló en las dos vías sin que la telemetría
  /// pudiera decir ni la clase del error.
  static const descargaFallida = 'descarga_fallida';
  static const verificacionFallida = 'verificacion_fallida';
  static const instaladorAbierto = 'instalador_abierto';
  static const instalacionObservada = 'instalacion_observada';

  // DELTA (1.3, §2.9): sin estos eventos, un modelo de
  // teléfono que falle siempre en la vía ligera sería
  // invisible.
  static const viaElegida = 'via_elegida';
  static const parcheDescartado = 'parche_descartado';
  static const aplicacionIniciada = 'aplicacion_iniciada';
  static const aplicacionCompletada = 'aplicacion_completada';
  static const aplicacionFallida = 'aplicacion_fallida';
}

/// DELTA: los motivos por los que un parche se descarta
/// o la vía ligera se rechaza en un teléfono (contrato
/// cerrado de §2.9 — sin PII, como todo el flujo).
abstract final class MotivoDelta {
  static const shaOrigen = 'sha_origen';
  static const sinEspacio = 'sin_espacio';
  static const shaParche = 'sha_parche';
  static const errorAplicador = 'error_aplicador';
  static const verificacionReconstruido = 'verificacion_reconstruido';
  static const interrumpida2x = 'interrumpida_2x';
  static const splits = 'splits';
  static const noLegible = 'no_legible';
}

class TelemetriaActualizacion {
  TelemetriaActualizacion({
    required this.directorioRaiz,
    required this.hashInstalacion,
    DateTime Function()? ahora,
  }) : _ahora = ahora ?? DateTime.now;

  /// La raíz «actualizaciones» (la misma de los estados).
  final Directory directorioRaiz;

  /// SHA-256 del installation_id (no el id en claro).
  final String hashInstalacion;

  final DateTime Function() _ahora;

  static const int topeEventos = 200;

  File get _archivo => File(p.join(directorioRaiz.path, 'eventos.json'));

  /// El hash que identifica a esta instalación en los
  /// eventos: SHA-256 hex del installation_id.
  static String hashDeInstalacion(String installationId) =>
      sha256.convert(utf8.encode(installationId)).toString();

  /// Registra un evento. Nunca lanza.
  Future<void> registrar(
    String tipo, {
    String? releaseId,
    int? versionOrigen,
    int? versionDestino,
    int? bytes,
    String? red,
    String? error,
    // DELTA (§2.9): la vía y sus hechos, sin PII.
    String? via,
    int? duracionAplicacionMs,
    String? motivoDescarteParche,
    int? bytesAhorrados,
  }) async {
    try {
      final evento = <String, Object?>{
        'tipo': tipo,
        'ts': _ahora().toUtc().toIso8601String(),
        'instalacion': hashInstalacion,
        if (releaseId != null) 'release_id': releaseId,
        if (versionOrigen != null) 'version_origen': versionOrigen,
        if (versionDestino != null) 'version_destino': versionDestino,
        if (bytes != null) 'bytes': bytes,
        if (red != null) 'red': red,
        if (error != null) 'error': error,
        if (via != null) 'via': via,
        if (duracionAplicacionMs != null)
          'duracion_aplicacion_ms': duracionAplicacionMs,
        if (motivoDescarteParche != null)
          'motivo_descarte_parche': motivoDescarteParche,
        if (bytesAhorrados != null) 'bytes_ahorrados': bytesAhorrados,
      };
      final eventos = await leerEventos();
      eventos.add(evento);
      while (eventos.length > topeEventos) {
        eventos.removeAt(0);
      }
      await directorioRaiz.create(recursive: true);
      final tmp = File('${_archivo.path}.tmp');
      await tmp.writeAsString(jsonEncode(eventos), flush: true);
      await tmp.rename(_archivo.path);
    } catch (_) {
      // La telemetría jamás interrumpe el flujo.
    }
  }

  /// Los eventos guardados (lista vacía si no hay o el
  /// archivo está ilegible).
  Future<List<Map<String, dynamic>>> leerEventos() async {
    try {
      if (!await _archivo.exists()) return [];
      final crudo = jsonDecode(await _archivo.readAsString());
      if (crudo is! List) return [];
      return [
        for (final e in crudo)
          if (e is Map) Map<String, dynamic>.from(e),
      ];
    } catch (_) {
      return [];
    }
  }

  /// Devuelve los eventos y limpia el archivo: el
  /// llamante (futuro cableado de sync) asume su envío.
  Future<List<Map<String, dynamic>>> drenar() async {
    final eventos = await leerEventos();
    try {
      if (await _archivo.exists()) await _archivo.delete();
    } catch (_) {}
    return eventos;
  }
}
