// lib/actualizador_descarga_hibrida.dart (Gestion) — porte verbatim de la canonica GymCuba (ley de paridad del actualizador)
// 0.4.2 · §6 Paso 1: el adaptador NATIVO-PRIMERO de la
// descarga. La pasada intenta mover los bytes con el
// servicio Kotlin (OkHttp, primer plano, notificación
// del sistema §E); las DECISIONES siguen siendo las del
// motor Dart de siempre — vía, verificación, aplicación,
// instalación — y cualquier fallo de la vía nativa que
// no sea un desenlace legítimo (pausa del usuario,
// corte) DELEGA la pasada al motor Dart, que la corre
// entera con su protocolo probado en campo. La vía
// nativa jamás es un callejón: es un acelerador con
// contención.
//
// Contrato de persistencia (el mismo del motor):
//  · el servicio vuelca SOLO los bytes del tramo en
//    estado.json (~500 ms / 64 KB), conservando el resto
//    de claves;
//  · los desenlaces los persiste ESTE adaptador, con las
//    mismas formas que `_pasada` del motor (pausada con
//    su motivo · error con intentos+1 y `clase:detalle` ·
//    verificando al completar la vía completa).
import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'actualizador_nativo.dart';
import 'actualizacion_app.dart';
import 'actualizador_descarga.dart';
import 'actualizador_estado.dart';

/// La costura del puente nativo para el adaptador (la
/// real usa el canal; los tests, una falsa).
abstract interface class PuenteDescargaNativa {
  Future<bool> iniciar({
    required String url,
    required String rutaParcial,
    required String rutaEstado,
    required int tamanoBytes,
    String? etag,
    required bool esParche,
    String? versionNombre,
  });

  /// {resultado, bytes, total, error, motivoPausa} o
  /// null si el canal no contesta.
  Future<Map<dynamic, dynamic>?> estado();

  Future<void> pausar();
  Future<void> cancelar();
}

class PuenteDescargaNativaReal implements PuenteDescargaNativa {
  @override
  Future<bool> iniciar({
    required String url,
    required String rutaParcial,
    required String rutaEstado,
    required int tamanoBytes,
    String? etag,
    required bool esParche,
    String? versionNombre,
  }) =>
      ActualizadorNativo.instancia.descargaNativaIniciar(
        url: url,
        rutaParcial: rutaParcial,
        rutaEstado: rutaEstado,
        tamanoBytes: tamanoBytes,
        etag: etag,
        esParche: esParche,
        versionNombre: versionNombre,
      );

  @override
  Future<Map<dynamic, dynamic>?> estado() =>
      ActualizadorNativo.instancia.descargaNativaEstado();

  @override
  Future<void> pausar() =>
      ActualizadorNativo.instancia.descargaNativaPausar();

  @override
  Future<void> cancelar() =>
      ActualizadorNativo.instancia.descargaNativaCancelar();
}

class DescargadorHibrido {
  DescargadorHibrido({
    required this.motor,
    required this.puente,
    this.sondaWifi,
    this.intervaloSondeo = const Duration(milliseconds: 400),
    this.corteSinProgreso = const Duration(seconds: 90),
    this.ventanaSello = const Duration(seconds: 10),
    bool Function()? esAndroid,
  }) : _esAndroid = esAndroid ?? (() => Platform.isAndroid);

  /// El motor Dart de siempre: el destino de toda
  /// delegación y el dueño del protocolo completo.
  final DescargadorActualizacion motor;
  final PuenteDescargaNativa puente;
  final Future<bool?> Function()? sondaWifi;
  final Duration intervaloSondeo;

  /// Sin progreso en el puente durante este tiempo, la
  /// vía nativa se da por muerta y la pasada delega.
  final Duration corteSinProgreso;

  /// 1.54 · Cura descargador (cadena A del diagnóstico
  /// de la 0.7.3 de GymCuba, paridad): la ventana del
  /// SELLO DE SESIÓN. `iniciar` devuelve true antes de
  /// que el servicio estampe la sesión nueva, así que
  /// un desenlace que FABRICA el estado del tramo
  /// (`completa`, `pausada`, `cancelada`) leído antes
  /// del primer `en_curso` de ESTA pasada es el
  /// terminal RANCIO de una sesión anterior del mismo
  /// proceso — la pasada lo ignora y sigue sondeando;
  /// solo si el servicio no estampa su `en_curso`
  /// dentro de esta ventana, la pasada falla con
  /// error visible (`nativa_sin_sello`), jamás con un
  /// desenlace falso. El sello NO cubre `error` ni los
  /// resultados desconocidos: su semántica quedó
  /// adjudicada en la 1.47/1.51 (G147-03: las clases
  /// del nativo desenlazan o delegan; HB-07: lo
  /// desconocido se sondea bajo el corte sin
  /// progreso) y un error no quema el tramo — la
  /// cadena A que el diagnóstico caza es la del
  /// `completa` que daba la pasada por hecha con el
  /// parcial a medias.
  final Duration ventanaSello;
  final bool Function() _esAndroid;

  bool _nativaEnCurso = false;

  /// 1.50 (A4A-22): la parada en curso la ordenó el
  /// VIGILANTE (pasada zombi), no el usuario — el
  /// desenlace que el servicio reporte después
  /// (pausada/cancelada) se lee como aborto zombi
  /// (error `zombi_*`), jamás como pausa de usuario.
  bool _abortoPorVigilante = false;

  /// Aborta la pasada en curso, sea de la vía que sea
  /// (el vigilante del controlador llama aquí).
  void abortarPasada() {
    motor.abortarPasada();
    if (_nativaEnCurso) {
      _abortoPorVigilante = true;
      unawaited(puente.cancelar());
    }
  }

  /// 1.47 (G147-04 · A5-03/F-02): tras pedir la parada
  /// de la vía nativa, la parada REAL se espera con
  /// cota (8 s, la de la casa): mientras el servicio
  /// siga `en_curso` nadie delega ni descarta nada
  /// sobre sus archivos — una pasada Dart o un
  /// descarte encima de un servicio vivo resucitaba
  /// la carpeta con un estado fantasma. True si paró;
  /// si el canal no contesta, no hay servicio que
  /// esperar (la reconciliación de arranque manda).
  Future<bool> esperarParadaNativa({
    Duration cota = const Duration(seconds: 8),
  }) async {
    // 1.50 (A4A-32): la cota se mide con Stopwatch, no
    // con reloj de pared (patrón F1F-07 del controlador):
    // un salto de reloj no acorta ni estira la espera.
    final reloj = Stopwatch()..start();
    while (true) {
      final info = await puente.estado();
      if (info == null) return true;
      final resultado = info['resultado']?.toString() ?? 'inactiva';
      // 1.51 · PORTE ACT (pieza 10, HB-07 adaptada): la
      // parada solo la confirman los resultados
      // TERMINALES del vocabulario del servicio o el
      // null de «sin sesión». Antes CUALQUIER texto
      // distinto de `en_curso` — uno desconocido, un
      // mapa sin la clave — confirmaba la parada y el
      // llamante delegaba/descartaba sobre un parcial
      // que el servicio podía seguir escribiendo. Lo
      // desconocido se sondea hasta la cota.
      if (resultado == 'pausada' ||
          resultado == 'completa' ||
          resultado == 'error' ||
          resultado == 'inactiva' ||
          resultado == 'cancelada') {
        return true;
      }
      if (reloj.elapsed > cota) return false;
      await Future<void>.delayed(intervaloSondeo);
    }
  }

  /// 1.54 · Cura descargador (cadena B): el resultado
  /// vivo de la sesión nativa, en crudo (null si el
  /// canal no contesta: sin canal no hay sesión).
  Future<String?> resultadoSesionNativa() async {
    final info = await puente.estado();
    if (info == null) return null;
    return info['resultado']?.toString() ?? 'inactiva';
  }

  /// 1.54 · Cura descargador (cadena B): ¿el servicio
  /// nativo está descargando AHORA? La sonda que
  /// `refrescar()` del controlador consulta antes de
  /// reconciliar una fase `descargando`/`pausada`: una
  /// sesión huérfana (el proceso murió y el servicio
  /// siguió) o reanudada desde la notificación del
  /// sistema no pasa por ninguna pasada de Dart, y sin
  /// esta sonda la reconciliación la pintaba muerta.
  Future<bool> sondaNativaEnCurso() async =>
      await resultadoSesionNativa() == 'en_curso';

  /// 1.54 · Cura descargador (cadena B): retira la
  /// sesión nativa VIVA o REANUDABLE antes de que el
  /// controlador descarte una carpeta. Mientras el
  /// servicio pueda escribir en ella — o su
  /// notificación con «Reanudar» pueda relanzarlo
  /// sobre ella — borrarla deja una descarga sin
  /// supervisión capaz de resucitar la carpeta sin
  /// estado (la cadena B del diagnóstico). La parada
  /// de una sesión en curso aterriza en `pausada` con
  /// el servicio ya detenido y su notificación
  /// publicada: la cancelación sobre ESA pausada es
  /// la que retira la notificación y los parámetros
  /// guardados (la sesión queda `cancelada`). True
  /// solo cuando ya no queda sesión que pueda
  /// resucitar nada; false si la cota vence con la
  /// sesión aún viva (fail-closed: no se borra).
  Future<bool> asegurarSinSesionNativa({
    Duration cota = const Duration(seconds: 8),
  }) async {
    final reloj = Stopwatch()..start();
    while (true) {
      final resultado = await resultadoSesionNativa();
      if (resultado == null) return true;
      if (resultado != 'en_curso' && resultado != 'pausada') {
        return true;
      }
      await puente.cancelar();
      if (reloj.elapsed > cota) return false;
      await Future<void>.delayed(intervaloSondeo);
    }
  }

  Future<ResultadoDescarga> descargar({
    required AlmacenActualizacion almacen,
    required EstadoDescarga estado,
    required OfertaActualizacion oferta,
    required Future<OfertaActualizacion?> Function(OfertaActualizacion)
        renovarUrl,
    void Function(EstadoDescarga)? alProgreso,
  }) async {
    final r = await _intentarNativa(
      almacen: almacen,
      estado: estado,
      oferta: oferta,
      renovarUrl: renovarUrl,
      esParche: false,
    );
    if (r != null) return r;
    // F1F-09: al delegar, el motor recibe la foto que el
    // servicio nativo dejó EN DISCO, no la original del
    // llamador: reconciliar contra la foto vieja truncaba
    // los bytes que la vía nativa ya había bajado.
    final vigente = await almacen.leerEstado() ?? estado;
    return motor.descargar(
      almacen: almacen,
      estado: vigente,
      oferta: oferta,
      renovarUrl: renovarUrl,
      alProgreso: alProgreso,
    );
  }

  Future<ResultadoDescarga> descargarParche({
    required AlmacenActualizacion almacen,
    required EstadoDescarga estado,
    required OfertaActualizacion oferta,
    required Future<OfertaActualizacion?> Function(OfertaActualizacion)
        renovarUrl,
    required int bytesDestinoScratch,
    required int margenEspacioBytes,
    void Function(EstadoDescarga)? alProgreso,
  }) async {
    final r = await _intentarNativa(
      almacen: almacen,
      estado: estado,
      oferta: oferta,
      renovarUrl: renovarUrl,
      esParche: true,
    );
    if (r != null) return r;
    // F1F-09: misma regla en la vía parche.
    final vigente = await almacen.leerEstado() ?? estado;
    return motor.descargarParche(
      almacen: almacen,
      estado: vigente,
      oferta: oferta,
      renovarUrl: renovarUrl,
      bytesDestinoScratch: bytesDestinoScratch,
      margenEspacioBytes: margenEspacioBytes,
      alProgreso: alProgreso,
    );
  }

  /// La pasada por la vía nativa. Null = «no corrió o su
  /// desenlace lo debe producir el motor Dart» (la
  /// delegación corre la pasada entera).
  Future<ResultadoDescarga?> _intentarNativa({
    required AlmacenActualizacion almacen,
    required EstadoDescarga estado,
    required OfertaActualizacion oferta,
    required Future<OfertaActualizacion?> Function(OfertaActualizacion)
        renovarUrl,
    required bool esParche,
  }) async {
    if (!_esAndroid()) return null;
    var vigente = esParche
        ? await almacen.reconciliarParche(estado)
        : await almacen.reconciliar(estado);
    final total = esParche
        ? (oferta.parche?.tamanoBytes ?? 0)
        : vigente.sizeBytes;
    if (total <= 0) return null;
    int bytesDe(EstadoDescarga e) =>
        esParche ? e.parcheDownloadedBytes : e.downloadedBytes;
    EstadoDescarga conBytes(EstadoDescarga e, int n) => esParche
        ? e.copyWith(parcheDownloadedBytes: n)
        : e.copyWith(downloadedBytes: n);

    // Ya está entera: el desenlace es el del motor.
    if (bytesDe(vigente) >= total) return null;

    // «Solo Wi-Fi» antes de gastar un byte (la misma
    // puerta del motor, con su persistencia).
    if (vigente.wifiOnly && sondaWifi != null) {
      final wifi = await sondaWifi!();
      if (wifi == false) {
        vigente = await _persistir(
            almacen,
            vigente.copyWith(
              fase: FaseDescarga.pausada,
              motivoPausa: MotivoPausaDescarga.wifi.name,
            ));
        return ResultadoDescarga(
            descargados: bytesDe(vigente),
            pausa: MotivoPausaDescarga.wifi);
      }
    }

    // URL viva o renovación (§5.5.2): si la renovación no
    // produce una URL viva, el motor produce el desenlace
    // canónico (renovacionFallida) — delegación.
    var of = oferta;
    final urlInicial =
        esParche ? of.parche?.urlDescarga : of.urlDescarga;
    final viva = esParche
        ? (of.parche?.urlVivaEn(DateTime.now().toUtc()) ?? false)
        : of.urlVivaEn(DateTime.now().toUtc());
    if (!viva || urlInicial == null) {
      final renovada = await renovarUrl(of);
      if (renovada == null || renovada.releaseId != of.releaseId) {
        return null;
      }
      final vivaR = esParche
          ? (renovada.parche?.urlVivaEn(DateTime.now().toUtc()) ??
              false)
          : renovada.urlVivaEn(DateTime.now().toUtc());
      if (!vivaR) return null;
      // F1F-10: la renovación debe conservar la IDENTIDAD
      // completa del objeto (tamaño/SHA y, en su tramo,
      // los del parche), no solo el releaseId: si el
      // servidor sustituyó el objeto bajo el mismo id, el
      // motor produce el desenlace canónico — aquí no se
      // arranca el servicio con tamaño viejo y URL nueva.
      final identidadOk = renovada.tamanoBytes == of.tamanoBytes &&
          renovada.sha256 == of.sha256 &&
          (!esParche ||
              (renovada.parche != null &&
                  of.parche != null &&
                  renovada.parche!.tamanoBytes ==
                      of.parche!.tamanoBytes &&
                  renovada.parche!.sha256 == of.parche!.sha256));
      if (!identidadOk) return null;
      of = renovada;
    }
    final url = esParche ? of.parche!.urlDescarga! : of.urlDescarga!;
    final etag = esParche ? of.parche?.etag : of.etag;
    final parcial = esParche ? almacen.parcheParcial : almacen.parcial;
    final rutaEstado =
        p.join(almacen.directorio.path, 'estado.json');

    // La fase persistida pasa a `descargando` ANTES de
    // arrancar el servicio: si el proceso muere a mitad,
    // la reconciliación de arranque la deja pausada con
    // su progreso (la regla de siempre).
    vigente = await _persistir(
        almacen,
        vigente.copyWith(
          fase: FaseDescarga.descargando,
          limpiarMotivoPausa: true,
          limpiarError: true,
        ));

    final arranco = await puente.iniciar(
      url: url,
      rutaParcial: parcial.path,
      rutaEstado: rutaEstado,
      tamanoBytes: total,
      etag: etag,
      esParche: esParche,
      versionNombre: of.version,
    );
    if (!arranco) {
      // Sin servicio no hay vía nativa: el estado vuelve
      // a pausada y el motor corre la pasada.
      await _persistir(
          almacen, vigente.copyWith(fase: FaseDescarga.pausada));
      return null;
    }
    _nativaEnCurso = true;
    try {
      // 1.54 · Cura descargador (cadena A): el sello de
      // la sesión. Hasta ver el primer `en_curso` de
      // ESTA pasada, ningún desenlace que fabrique el
      // estado del tramo (`completa`/`pausada`/
      // `cancelada`) se acepta: el estado nativo es un
      // objeto global del proceso y `iniciar` contestó
      // antes de que el servicio procesara el intent,
      // así que uno leído en esa ventana es el de una
      // sesión ANTERIOR (en Gestión, una pasada previa
      // del propio actualizador en el mismo proceso).
      // Aceptar el `completa` rancio daba la pasada
      // por hecha con el parcial a medias: la
      // verificación quemaba el parche y condenaba a
      // la vía completa. `error` y lo desconocido
      // quedan fuera del sello (ver ventanaSello).
      var sellada = false;
      final relojSello = Stopwatch()..start();
      var ultimoBytes = bytesDe(vigente);
      // A4A-32: el corte sin progreso se mide con un
      // Stopwatch que se reinicia en cada avance de
      // bytes — la diferencia de reloj de pared quedaba
      // a merced de un salto de reloj (NTP/manual).
      final relojAvance = Stopwatch()..start();
      // 1.51 · PORTE ACT (pieza 10, HB-06 + etapa 2
      // cura 2, adaptadas): el avance que renueva el
      // reloj es superar el MÁXIMO de bytes visto en la
      // pasada, no cualquier cambio — una regresión
      // (el servicio reinicia su rango: 8 MB → 0 → 8 MB)
      // renovaba el reloj como si hubiera progreso neto
      // y el corte sin progreso no llegaba nunca. Con
      // una excepción de UN solo uso: el reinicio de
      // rango sano (el servicio, ante un 200 con
      // offset, borra el parcial y re-baja desde 0) —
      // su crecimiento monótono desde el suelo nuevo
      // renueva el reloj una pasada; la segunda
      // regresión agota el crédito y el bucle de
      // reinicios vuelve a morir por sin progreso.
      var maximoBytes = ultimoBytes;
      var sueloReinicio = -1;
      var maximoReinicio = 0;
      var reinicioUsado = false;
      while (true) {
        await Future<void>.delayed(intervaloSondeo);
        final info = await puente.estado();
        if (info == null) {
          // El canal murió: se pide la parada y se
          // ESPERA (G147-04) antes de delegar — el
          // motor no corre sobre un servicio que quizá
          // sigue vivo. Si la cota vence sin parada,
          // la pasada cierra con error recuperable en
          // vez de pisar los archivos del servicio.
          await puente.cancelar();
          if (!await esperarParadaNativa()) {
            return ResultadoDescarga(
              descargados: ultimoBytes,
              error: ClaseErrorDescarga.timeoutInactividad,
              detalle: 'nativa_sin_parada',
            );
          }
          return null;
        }
        final resultado = info['resultado']?.toString() ?? 'inactiva';
        if (resultado == 'en_curso') sellada = true;
        if (!sellada &&
            (resultado == 'completa' ||
                resultado == 'pausada' ||
                resultado == 'cancelada')) {
          if (_abortoPorVigilante) {
            // La parada la ordenó el vigilante: su
            // desenlace (pausada/cancelada) sí es de
            // ESTA pasada — el sello queda puesto y el
            // desenlace se procesa como siempre.
            sellada = true;
          } else if (relojSello.elapsed > ventanaSello) {
            // El servicio nunca estampó su sesión: la
            // pasada falla con error VISIBLE, jamás con
            // el desenlace rancio. Se pide la parada y
            // se espera la real (G147-04) antes de
            // persistir nada sobre sus archivos.
            await puente.cancelar();
            if (!await esperarParadaNativa()) {
              return ResultadoDescarga(
                descargados: ultimoBytes,
                error: ClaseErrorDescarga.timeoutInactividad,
                detalle: 'nativa_sin_parada',
              );
            }
            final enDiscoS = await almacen.leerEstado() ?? vigente;
            final finS = enDiscoS.copyWith(
              fase: FaseDescarga.error,
              intentos: enDiscoS.intentos + 1,
              ultimoError: 'timeoutInactividad:nativa_sin_sello',
              limpiarMotivoPausa: true,
            );
            await _persistir(almacen, finS);
            return ResultadoDescarga(
              descargados: bytesDe(enDiscoS),
              error: ClaseErrorDescarga.timeoutInactividad,
              detalle: 'nativa_sin_sello',
            );
          } else {
            // Lectura pre-sello: se ignora ENTERA (ni su
            // desenlace ni sus bytes alimentan el
            // progreso) y se sigue sondeando.
            continue;
          }
        }
        final bytesInfo = info['bytes'];
        final bytes = bytesInfo is num ? bytesInfo.toInt() : ultimoBytes;
        // PORTE ACT HB-06: avance = superar el máximo
        // (con el crédito de un reinicio, ver la siembra).
        if (bytes > maximoBytes) {
          maximoBytes = bytes;
          // Superar el máximo global cierra el reinicio
          // en curso (el crédito queda gastado igual).
          sueloReinicio = -1;
          relojAvance.reset();
        } else if (bytes < ultimoBytes) {
          // REGRESIÓN: el servicio reinició su rango.
          if (sueloReinicio < 0 && !reinicioUsado) {
            sueloReinicio = bytes;
            maximoReinicio = bytes;
            reinicioUsado = true;
            relojAvance.reset();
          } else {
            // Segunda regresión (o regresión dentro del
            // reinicio): el crédito se agota y vuelve a
            // mandar el máximo global.
            sueloReinicio = -1;
          }
        } else if (sueloReinicio >= 0 && bytes > maximoReinicio) {
          // Crecimiento monótono dentro del reinicio
          // acreditado: progreso del servicio.
          maximoReinicio = bytes;
          relojAvance.reset();
        }
        ultimoBytes = bytes;
        switch (resultado) {
          case 'en_curso':
            if (relojAvance.elapsed > corteSinProgreso) {
              // Servicio mudo: se cancela, se espera la
              // parada real (G147-04) y delega; si la
              // cota vence, error recuperable sin pisar
              // los archivos del servicio.
              await puente.cancelar();
              if (!await esperarParadaNativa()) {
                return ResultadoDescarga(
                  descargados: ultimoBytes,
                  error: ClaseErrorDescarga.timeoutInactividad,
                  detalle: 'nativa_sin_parada',
                );
              }
              return null;
            }
            continue;
          case 'completa':
            var fin = conBytes(vigente, total);
            if (!esParche) {
              fin = fin.copyWith(
                fase: FaseDescarga.verificando,
                limpiarMotivoPausa: true,
              );
            }
            await _persistir(almacen, fin);
            return ResultadoDescarga(
                descargados: total, completa: true);
          case 'cancelada':
            // 1.50 (A4A-22): la cancelación tiene su
            // propio desenlace — antes caía en el
            // `default` y DELEGABA al motor, que podía
            // reanudar lo que el usuario acababa de
            // cancelar. Si la parada la ordenó el
            // vigilante, el desenlace es el error zombi.
            if (_abortoPorVigilante) {
              final enDiscoC = await almacen.leerEstado() ?? vigente;
              final finC = enDiscoC.copyWith(
                fase: FaseDescarga.error,
                intentos: enDiscoC.intentos + 1,
                ultimoError: 'timeoutInactividad:zombi_nativa',
                limpiarMotivoPausa: true,
              );
              await _persistir(almacen, finC);
              return ResultadoDescarga(
                descargados: bytesDe(enDiscoC),
                error: ClaseErrorDescarga.timeoutInactividad,
                detalle: 'zombi_nativa',
              );
            }
            final enDiscoU = await almacen.leerEstado() ?? vigente;
            final finU = enDiscoU.copyWith(
              fase: FaseDescarga.ofrecida,
              limpiarMotivoPausa: true,
              limpiarError: true,
            );
            await _persistir(almacen, finU);
            return ResultadoDescarga(
                descargados: bytesDe(finU), cancelada: true);
          case 'pausada':
            // A4A-22: si la parada la ordenó el vigilante,
            // esta «pausa» no es del usuario: es el aborto
            // zombi y su desenlace es el error zombi.
            if (_abortoPorVigilante) {
              final enDiscoZ = await almacen.leerEstado() ?? vigente;
              final finZ = enDiscoZ.copyWith(
                fase: FaseDescarga.error,
                intentos: enDiscoZ.intentos + 1,
                ultimoError: 'timeoutInactividad:zombi_nativa',
                limpiarMotivoPausa: true,
              );
              await _persistir(almacen, finZ);
              return ResultadoDescarga(
                descargados: bytesDe(enDiscoZ),
                error: ClaseErrorDescarga.timeoutInactividad,
                detalle: 'zombi_nativa',
              );
            }
            final motivoTxt = info['motivoPausa']?.toString();
            final motivo = motivoTxt == 'corte'
                ? MotivoPausaDescarga.corte
                : MotivoPausaDescarga.usuario;
            final enDisco = await almacen.leerEstado() ?? vigente;
            final fin = (enDisco.fase == FaseDescarga.descargando
                    ? enDisco.copyWith(fase: FaseDescarga.pausada)
                    : enDisco)
                .copyWith(motivoPausa: motivo.name);
            await _persistir(almacen, fin);
            return ResultadoDescarga(
                descargados: bytesDe(fin), pausa: motivo);
          case 'error':
            final crudo = info['error']?.toString() ?? '';
            final clase = crudo.split(':').first;
            // 1.47 (G147-03 · A5-02): las clases que el
            // servicio ya clasifica de verdad son
            // desenlace TERMINAL de la pasada, con la
            // misma forma que produce el motor Dart
            // (error con intentos+1 y `clase:detalle`):
            // sinEspacio (de siempre) y las nuevas del
            // nativo — timeoutInactividad, flujoVacio y
            // sinConexion. Hasta la 1.46 el nativo ni
            // las emitía (todo era «corte») y el
            // híbrido delegaba sinConexion al motor,
            // que repetía la pasada entera contra el
            // mismo muro antes de enseñar el error.
            const clasesTerminales =
                <String, ClaseErrorDescarga>{
              'sinEspacio': ClaseErrorDescarga.sinEspacio,
              'timeoutInactividad':
                  ClaseErrorDescarga.timeoutInactividad,
              'flujoVacio': ClaseErrorDescarga.flujoVacio,
              'sinConexion': ClaseErrorDescarga.sinConexion,
            };
            final claseTerminal = clasesTerminales[clase];
            if (claseTerminal != null) {
              // F1F-09: la rama terminal también parte de
              // la foto EN DISCO (como la de pausa): la
              // foto previa sobrescribía los bytes de la
              // pasada nativa y la siguiente reconciliación
              // truncaba el parcial.
              final enDisco = await almacen.leerEstado() ?? vigente;
              final fin = enDisco.copyWith(
                fase: FaseDescarga.error,
                intentos: enDisco.intentos + 1,
                ultimoError: crudo,
                limpiarMotivoPausa: true,
              );
              await _persistir(almacen, fin);
              return ResultadoDescarga(
                descargados: bytesDe(enDisco),
                error: claseTerminal,
                detalle: crudo,
              );
            }
            // http / urlCaducada / etagCambiado /
            // rangoInvalido: el motor produce el
            // desenlace canónico (renueva, descarta,
            // reintenta) — delegación.
            return null;
          default:
            // 1.51 · PORTE ACT (HB-07, la otra pata): un
            // resultado DESCONOCIDO no es un desenlace —
            // antes delegaba al motor al instante, que
            // corría sobre los archivos de un servicio
            // que podía seguir vivo y escribiendo. Lo
            // desconocido se sondea como `en_curso`,
            // bajo el mismo corte sin progreso: si el
            // servicio no avanza ni se aclara, la pasada
            // cancela, espera la parada real y delega.
            if (relojAvance.elapsed > corteSinProgreso) {
              await puente.cancelar();
              if (!await esperarParadaNativa()) {
                return ResultadoDescarga(
                  descargados: ultimoBytes,
                  error: ClaseErrorDescarga.timeoutInactividad,
                  detalle: 'nativa_sin_parada',
                );
              }
              return null;
            }
            continue;
        }
      }
    } finally {
      _nativaEnCurso = false;
      _abortoPorVigilante = false;
    }
  }

  Future<EstadoDescarga> _persistir(
      AlmacenActualizacion almacen, EstadoDescarga e) async {
    // F1F-10: se devuelve el estado con el sello de disco.
    return almacen.guardarEstado(e);
  }
}
