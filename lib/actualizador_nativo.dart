// lib/actualizador_nativo.dart (Gestion)
// ACTUALIZADOR R6 (diseño §5.7): el puente nativo
// estrecho del actualizador — canal `ironbody_gym/actualizador`
// con solo lo que el receptor necesita:
//
// - puedeInstalarPaquetes(): el permiso POR APP de
//   «instalar apps desconocidas» (Android 8+).
// - abrirAjustesInstalacion(): la pantalla del sistema
//   donde el usuario lo concede, para esta app.
// - infoInstalada() / infoApk(ruta): paquete,
//   versionCode y SHA-256 del certificado firmante —
//   la materia del verificador (R5).
// - espacioLibreBytes(ruta): el espacio real del
//   volumen, para no empezar una descarga que no cabe.
// - instalarApk(ruta): abre el instalador del sistema
//   sobre la URI content:// del FileProvider propio.
// - tipoRed(): 'wifi' | 'datos' | 'otra' | 'ninguna' |
//   'desconocida' — la sonda de «solo Wi-Fi».
//
// Fuera de Android (tests de escritorio sin mock), el
// canal no existe: cada método degrada a su valor
// seguro documentado, nunca a una excepción.
import 'dart:async';

import 'package:flutter/services.dart';

import 'actualizador_verificacion.dart';

/// El puente completo que el controlador del receptor
/// necesita: la identidad de los APK (PuertoInfoApk) más
/// las acciones de instalación y de red. La producción
/// usa [ActualizadorNativo]; los tests, un doble.
abstract interface class PuenteActualizador implements PuertoInfoApk {
  Future<bool> puedeInstalarPaquetes();
  Future<bool> abrirAjustesInstalacion();
  Future<int?> espacioLibreBytes(String ruta);
  Future<bool> instalarApk(String ruta);
  Future<String> tipoRed();
}

/// DELTA (1.3): la ruta del APK propio tal como la lee
/// el sistema — la materia de la pre-validación (§2.2.4)
/// y del aplicador. [haySplits] descarta la vía ligera:
/// el parche se generó contra el APK único.
class RutaApkInstalada {
  final String ruta;
  final bool haySplits;

  const RutaApkInstalada({required this.ruta, required this.haySplits});
}

/// DELTA: el estado vivo de una aplicación de parche en
/// curso, tal como lo reporta el ForegroundService
/// nativo. `estado`: 'inactiva' | 'aplicando' |
/// 'terminada' | 'error' | 'cancelada'.
class ProgresoAplicacion {
  final String estado;
  final double porcentaje;
  final String? error;

  const ProgresoAplicacion({
    required this.estado,
    this.porcentaje = 0,
    this.error,
  });

  bool get aplicando => estado == 'aplicando';
  bool get terminada => estado == 'terminada';
  bool get fallida => estado == 'error';
  bool get cancelada => estado == 'cancelada';
}

/// DELTA (1.3): el puente de la vía ligera. Interfaz
/// APARTE de [PuenteActualizador] a propósito: el
/// receptor de siempre no depende de ella, y los dobles
/// de test del receptor clásico no se tocan. La
/// producción la implementa [ActualizadorNativo]; si el
/// controlador no la recibe, la vía ligera simplemente
/// no se ofrece (motivo `no_legible`).
abstract interface class PuenteDelta {
  /// La ruta del APK instalado y si viene en splits.
  /// null = no se pudo leer (la legibilidad real la
  /// acaba probando la pre-validación leyendo el
  /// archivo; sin ruta no hay vía ligera).
  Future<RutaApkInstalada?> rutaApkInstalada();

  /// Arranca la aplicación del parche dentro del
  /// ForegroundService nativo: escribe el APK
  /// reconstruido en [rutaDestino] aplicando
  /// [rutaParche] sobre [rutaOrigen], exigiendo que el
  /// tamaño final sea [tamanoDestinoBytes]. Devuelve
  /// true si el servicio arrancó; el progreso se sondea
  /// con [progresoAplicacion]. Jamás lanza.
  Future<bool> aplicarParche({
    required String rutaOrigen,
    required String rutaParche,
    required String rutaDestino,
    required int tamanoDestinoBytes,
  });

  /// El progreso vivo de la aplicación en curso.
  Future<ProgresoAplicacion> progresoAplicacion();

  /// Pide la cancelación cooperativa de la aplicación
  /// en curso (el aplicador la honra entre bloques).
  Future<void> cancelarAplicacion();
}

class ActualizadorNativo implements PuenteActualizador, PuenteDelta {
  ActualizadorNativo({MethodChannel? canal, Duration? timeoutCanal})
      : _canal = canal ?? const MethodChannel('ironbody_gym/actualizador'),
        timeoutCanal = timeoutCanal ?? const Duration(seconds: 5);

  final MethodChannel _canal;

  /// 0.3.5 · P0-5 (F3): la cota de toda espera contra
  /// el canal nativo en la ruta de descarga
  /// (proxySistema, tipoRed/sondaWifi,
  /// espacioLibreBytes). Un MethodChannel puede no
  /// contestar JAMÁS — el lado Kotlin murió, el plugin
  /// no respondió — y cada espera a pelo era capaz de
  /// aparcar la pasada entera sin desenlace ni error.
  /// Al vencer la cota, cada sonda degrada a su valor
  /// seguro de siempre (DIRECT / desconocida / null),
  /// como ante un error del canal.
  final Duration timeoutCanal;

  /// La instancia de producción (canal real).
  static final ActualizadorNativo instancia = ActualizadorNativo();

  @override
  Future<InfoApk?> infoApk(String ruta) async {
    final crudo = await _invocarMapa('infoApk', {'ruta': ruta});
    return _infoDe(crudo);
  }

  @override
  Future<InfoApk?> infoInstalada() async {
    final crudo = await _invocarMapa('infoInstalada', null);
    return _infoDe(crudo);
  }

  InfoApk? _infoDe(Map<dynamic, dynamic>? m) {
    if (m == null) return null;
    final paquete = m['paquete']?.toString() ?? '';
    final version = m['versionCode'];
    final code = version is int
        ? version
        : (version is num ? version.toInt() : int.tryParse('$version') ?? 0);
    if (paquete.isEmpty || code <= 0) return null;
    return InfoApk(
      paquete: paquete,
      versionCode: code,
      certificadoSha256: m['certificadoSha256']?.toString(),
    );
  }

  Future<Map<dynamic, dynamic>?> _invocarMapa(
      String metodo, Map<String, dynamic>? args) async {
    try {
      // F1F-12: toda espera al canal lleva la cota de la
      // casa — un Kotlin colgado degrada a null (la ruta
      // cae al motor Dart o a la completa), no aparca el
      // flujo de actualización.
      final r = await _canal
          .invokeMethod<dynamic>(metodo, args)
          .timeout(timeoutCanal);
      return r is Map ? r : null;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } on TimeoutException {
      return null;
    }
  }

  /// ¿Puede esta app abrir el instalador? En Android
  /// 7.x no existe el permiso por app y se responde
  /// true (manda el ajuste global). Sin canal (fuera de
  /// Android) también true: el instalador es la puerta
  /// real y sus errores se enseñan en la UX.
  Future<bool> puedeInstalarPaquetes() async {
    try {
      // 1.49 (A4A-24 · clase F1F-12): cota de canal
      // también aquí — un Kotlin colgado degrada al
      // mismo valor que «sin canal», no aparca el flujo.
      return await _canal
              .invokeMethod<bool>('puedeInstalarPaquetes')
              .timeout(timeoutCanal) ??
          true;
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return true;
    } on TimeoutException {
      return true;
    }
  }

  /// Abre los ajustes de «instalar apps desconocidas»
  /// para ESTA app (o los de seguridad en Android 7.x).
  Future<bool> abrirAjustesInstalacion() async {
    try {
      // 1.49 (A4A-24 · clase F1F-12): con la cota de la
      // casa, como el resto de superficies del canal.
      return await _canal
              .invokeMethod<bool>('abrirAjustesInstalacion')
              .timeout(timeoutCanal) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } on TimeoutException {
      return false;
    }
  }

  /// Espacio libre real en el volumen de [ruta]; null
  /// si no se puede medir (la descarga no se bloquea
  /// por no poder medir: el error de espacio, si llega,
  /// lo clasifica la escritura).
  Future<int?> espacioLibreBytes(String ruta) async {
    try {
      final v = await _canal
          .invokeMethod<dynamic>('espacioLibreBytes', {'ruta': ruta})
          .timeout(timeoutCanal);
      if (v is int) return v;
      if (v is num) return v.toInt();
      return null;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } on TimeoutException {
      // F3: sin respuesta en la cota = no se sabe.
      return null;
    }
  }

  /// Abre el instalador del sistema sobre el APK
  /// verificado. Devuelve false si el sistema no pudo
  /// abrirlo (sin instalador, ruta inválida): la UX lo
  /// traduce y el APK se conserva para reintentar.
  Future<bool> instalarApk(String ruta) async {
    try {
      // 1.49 (A4A-24 · clase F1F-12): sin cota, un canal
      // colgado dejaba `_instalando` puesto para siempre
      // en el controlador; con la cota degrada a false
      // (el APK se conserva y la UX lo traduce).
      return await _canal
              .invokeMethod<bool>('instalarApk', {'ruta': ruta})
              .timeout(timeoutCanal) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } on TimeoutException {
      return false;
    }
  }

  /// El tipo de red grueso, para «solo Wi-Fi» y para la
  /// telemetría (sin detalle de operador ni de señal).
  Future<String> tipoRed() async {
    try {
      return await _canal
              .invokeMethod<String>('tipoRed')
              .timeout(timeoutCanal) ??
          'desconocida';
    } on MissingPluginException {
      return 'desconocida';
    } on PlatformException {
      return 'desconocida';
    } on TimeoutException {
      // F3: sin respuesta en la cota = no se sabe
      // (la sondaWifi degrada a null, su contrato).
      return 'desconocida';
    }
  }

  /// 0.3.3 · T2: el proxy del sistema para [url], en la
  /// cadena PAC que entiende `HttpClient.findProxy`
  /// («PROXY host:puerto» o «DIRECT»). La fábrica de
  /// transporte la consulta ANTES de crear el cliente de
  /// la pasada (findProxy es síncrono; el canal no) y la
  /// hornea como cadena capturada. Sin canal o ante
  /// cualquier fallo: «DIRECT» — el puente nunca rompe
  /// la descarga por esto.
  Future<String> proxySistema(String url) async {
    try {
      return await _canal
              .invokeMethod<String>('proxySistema', {'url': url})
              .timeout(timeoutCanal) ??
          'DIRECT';
    } on MissingPluginException {
      return 'DIRECT';
    } on PlatformException {
      return 'DIRECT';
    } on TimeoutException {
      return 'DIRECT';
    }
  }

  /// 0.4.2 · §6 Paso 1: pide al servicio nativo que
  /// descargue UN tramo (la completa o el parche) a
  /// [rutaParcial], volcando su progreso en el
  /// estado.json de [rutaEstado]. True si el servicio
  /// arrancó; false ante cualquier problema — el
  /// adaptador cae entonces al motor Dart de siempre.
  Future<bool> descargaNativaIniciar({
    required String url,
    required String rutaParcial,
    required String rutaEstado,
    required int tamanoBytes,
    String? etag,
    required bool esParche,
    String? versionNombre,
  }) async {
    try {
      final ok = await _canal
          .invokeMethod<bool>(
            'descargaNativaIniciar',
            {
              'url': url,
              'rutaParcial': rutaParcial,
              'rutaEstado': rutaEstado,
              'tamanoBytes': tamanoBytes,
              'etag': etag,
              'esParche': esParche,
              'versionNombre': versionNombre,
            },
          )
          // F1F-12: cota también al arrancar el servicio.
          .timeout(timeoutCanal, onTimeout: () => null);
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  /// La foto viva de la descarga nativa (null sin canal).
  Future<Map<dynamic, dynamic>?> descargaNativaEstado() async {
    try {
      // 1.49 (A4A-23 · CRÍTICA · clase F1F-12): esta
      // superficie quedó fuera de la acotación de la
      // 1.48 — sin cota, una llamada colgada aparcaba el
      // sondeo y la espera de parada
      // (esperarParadaNativa comprueba su cota solo tras
      // el retorno) para siempre. Con la cota, el
      // TimeoutException cae en el catch de la casa y
      // degrada a null, como cualquier otro fallo.
      return await _canal
          .invokeMethod<Map<dynamic, dynamic>>('descargaNativaEstado')
          .timeout(timeoutCanal);
    } catch (_) {
      return null;
    }
  }

  Future<void> descargaNativaPausar() async {
    try {
      // 1.49 (A4A-24 · clase F1F-12): cota también en
      // pausar/cancelar — su catch ya traga el timeout.
      await _canal
          .invokeMethod<bool>('descargaNativaPausar')
          .timeout(timeoutCanal);
    } catch (_) {}
  }

  Future<void> descargaNativaCancelar() async {
    try {
      await _canal
          .invokeMethod<bool>('descargaNativaCancelar')
          .timeout(timeoutCanal);
    } catch (_) {}
  }

  /// La sonda que consume el descargador: true solo con
  /// Wi-Fi confirmado; false con datos/otra/sin red;
  /// null cuando no se sabe (no se bloquea por
  /// ignorancia, §5.5.10).
  Future<bool?> sondaWifi() async {
    final tipo = await tipoRed();
    return switch (tipo) {
      'wifi' => true,
      'datos' || 'otra' || 'ninguna' => false,
      _ => null,
    };
  }

  // ── DELTA (PuenteDelta) ────────────────────────────

  @override
  Future<RutaApkInstalada?> rutaApkInstalada() async {
    final crudo = await _invocarMapa('rutaApkInstalada', null);
    if (crudo == null) return null;
    final ruta = crudo['ruta']?.toString() ?? '';
    if (ruta.isEmpty) return null;
    return RutaApkInstalada(
      ruta: ruta,
      haySplits: crudo['haySplits'] == true,
    );
  }

  @override
  Future<bool> aplicarParche({
    required String rutaOrigen,
    required String rutaParche,
    required String rutaDestino,
    required int tamanoDestinoBytes,
  }) async {
    try {
      return await _canal
              .invokeMethod<bool>('aplicarParche', {
                'rutaOrigen': rutaOrigen,
                'rutaParche': rutaParche,
                'rutaDestino': rutaDestino,
                'tamanoDestinoBytes': tamanoDestinoBytes,
              })
              // F1F-12: cota también al aplicador delta.
              .timeout(timeoutCanal, onTimeout: () => null) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<ProgresoAplicacion> progresoAplicacion() async {
    final crudo = await _invocarMapa('progresoAplicacion', null);
    if (crudo == null) {
      return const ProgresoAplicacion(estado: 'inactiva');
    }
    final porcentaje = crudo['porcentaje'];
    return ProgresoAplicacion(
      estado: crudo['estado']?.toString() ?? 'inactiva',
      porcentaje: porcentaje is num ? porcentaje.toDouble() : 0,
      error: crudo['error']?.toString(),
    );
  }

  @override
  Future<void> cancelarAplicacion() async {
    try {
      // 1.49 (A4A-24 · clase F1F-12): cota también al
      // cancelar la aplicación del parche.
      await _canal
          .invokeMethod<bool>('cancelarAplicacion')
          .timeout(timeoutCanal);
    } on MissingPluginException {
      // Sin canal no hay aplicación en curso que cancelar.
    } on PlatformException {
      // Idem: la cancelación es cooperativa y su fallo
      // no puede tumbar el flujo.
    } on TimeoutException {
      // Idem: sin respuesta en la cota, nada que tumbar.
    }
  }
}
