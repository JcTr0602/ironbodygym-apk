/// Motor de sincronización offline-first.
///
/// Subida (push): ops de `ops_queue` -> POST /rest/v1/sync_ops (idempotente
///           por op_uuid; un 409 se trata como "ya encolada"), en lotes
///           adaptativos (base 20, baja a 10 en fallo, sube a 30/50 en
///           racha; v1.3.4 Ítem 4).
///           Luego captura en lote el estado + resultado de cada op
///           (RPC op_aplicada_con_resultado_batch o un solo GET por lote;
///           v1.3.4 Ítem 1, sin N+1) y lo guarda en
///           `ops_queue.resultado_servidor`; las rechazadas por el
///           servidor quedan 'rechazada' con el motivo en `error`.
/// Bajada (pull): espejos + borrados con sync_seq > watermark local, aplica
///           y guarda el watermark. También trae `ajustes` (precios).
/// Fotos:    las fotos de inscripciones se suben cuando la op de
///           inscripción ya fue aplicada (se conoce el cliente_id) y se
///           encolan como op tipo 'foto'.
///
/// Cadencia: pull frecuente (ver cambios de otros entrenadores),
/// push cada hora o manual.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:sqflite/sqflite.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import 'acceso_bloqueo.dart';
import 'app_log.dart';
import 'aviso_pendientes.dart';
import 'avisos_actividad.dart';
import 'auth.dart';
import 'comprobantes.dart';
import 'diagnostico_espejo.dart';
import 'diario_sync.dart';
import 'config.dart';
import 'errores_sync.dart';
import 'fotos.dart';
import 'fotos_cola.dart';
import 'huella_sync.dart';
import 'localdb.dart';
import 'perfil.dart';
import 'version_app.dart';
import 'tiempo.dart';

enum SyncPhase { idle, uploading, downloading, photos, error }

/// v1.4.0: fases del progreso visible durante la sincronización manual.
enum SyncFase { conectando, subiendo, bajando, verificando }

/// v1.4.0: objeto de progreso para feedback en vivo en la UI.
class SyncProgress {
  final SyncFase fase;
  final int? actual;
  final int? total;
  final String mensaje;

  const SyncProgress({
    required this.fase,
    this.actual,
    this.total,
    required this.mensaje,
  });
}

/// 1.28 (M1-B2): modo de una pasada del manifiesto.
/// - [completo]: se compara la tabla entera contra el
///   servidor (la pasada que garantiza detectar filas
///   BORRADAS en el servidor, que la rápida no puede ver).
/// - [rapido]: se comparan solo las filas con sync_seq
///   mayor que el de la última comprobación concluyente:
///   lo bastante para detectar la deriva común (fila nueva
///   o editada tras la última bajada) sin re-descargar
///   hashes de toda la tabla a diario.
enum ModoChequeoManifiesto { completo, rapido }

/// 1.28 (M1-B2): decide el modo de chequeo de UNA tabla.
/// Función pura (testeable sin BD ni red). La pasada es
/// completa si se fuerza, si la tabla nunca concluyó una
/// comprobación (sin seq previa), si la pasada completa
/// semanal ya venció o si una pasada rápida anterior dejó
/// la completa marcada como debida.
ModoChequeoManifiesto decidirModoChequeoManifiesto({
  required bool forzarCompleto,
  required bool haySeqPrevia,
  required bool completaVencida,
  required bool completaDebida,
}) {
  if (forzarCompleto || !haySeqPrevia || completaVencida || completaDebida) {
    return ModoChequeoManifiesto.completo;
  }
  return ModoChequeoManifiesto.rapido;
}

/// Yunque 1.34 (C3-2): ¿la pasada sella `manifiesto_completa_en`?
/// Función pura. Antes el sello avanzaba con que UNA tabla
/// concluyera en una corrida completa, aunque el resto
/// quedara `sin_verificar` por el corte de presupuesto: la
/// Salud enseñaba una «pasada completa» falsa y la política
/// semanal se daba por servida 7 días con tablas sin
/// comprobar. Ahora la completa solo se sella si TODAS las
/// tablas concluyeron (el chequeo parcial sí avanza
/// `manifiesto_chequeo_en`, fuera de este predicado).
bool manifiestoSellaCompleta({
  required bool corridaCompleta,
  required int concluyentes,
  required int sinVerificar,
}) =>
    corridaCompleta && concluyentes > 0 && sinVerificar == 0;

/// ACT-IMPL-12 (frente Actividad): ¿puede saltarse la bajada
/// del feed de actividad porque el sello local coincide con el
/// del servidor? Función pura. La igualdad de sellos sola no
/// basta como red de seguridad: si el puente dejara de publicar
/// el sello (o la columna volviera a faltar en un despliegue
/// parcial), la igualdad quedaría congelada y el feed no se
/// bajaría NUNCA. Por eso el salto exige además que el sello
/// local haya avanzado — o que el feed se haya verificado —
/// hace menos de 24 h ([ultimoAvance], guardado en la meta
/// sync_estado_actividad_seq_ts); sin marca o con la marca
/// vencida se fuerza UNA bajada, que al guardar el feed
/// refresca la marca.
/// G-INT-16: ambos valores son INSTANTES (UTC), no horas
/// de pared: la diferencia entre paredes habaneras salta
/// ±1 h en los cambios de horario de verano, y la versión
/// anterior aceptaba diferencias NEGATIVAS (marca en el
/// futuro por un reloj adelantado) como «dentro de la
/// ventana» — el feed podía quedar congelado. Ahora la
/// ventana es [0, 24 h) sobre instantes reales.
bool selloActividadPermiteSalto({
  required bool sellosIguales,
  required bool hayFeedGuardado,
  required DateTime? ultimoAvance,
  required DateTime ahora,
}) {
  if (!sellosIguales || !hayFeedGuardado) return false;
  if (ultimoAvance == null) return false;
  final dif = ahora.difference(ultimoAvance);
  return !dif.isNegative && dif < const Duration(hours: 24);
}

/// G-INT-16 (adjudicación del pase de integración): el
/// instante UTC que denota la marca guardada en
/// sync_estado_actividad_seq_ts. Las marcas NUEVAS nacen
/// de isoHabana() y traen desplazamiento explícito: su
/// parseo ya es el instante correcto. Las marcas LEGADAS
/// se guardaron con ahoraHabana().toIso8601String() —
/// hora de pared habanera SIN zona — y parsearlas a pelo
/// las reinterpretaría en la zona del aparato: se
/// interpretan como pared habanera vía
/// [instanteUtcDeHabana]. Pura, para test.
DateTime? instanteDeMarcaActividad(String? txt) {
  if (txt == null) return null;
  final t = txt.trim();
  if (t.isEmpty) return null;
  final d = DateTime.tryParse(t);
  if (d == null) return null;
  final conZona =
      t.endsWith('Z') || RegExp(r'[+-]\d{2}:?\d{2}$').hasMatch(t);
  if (conZona) return d.toUtc();
  return instanteUtcDeHabana(d);
}

/// G-INT-09 (adjudicación del pase de integración): ¿la
/// excepción es de TRANSPORTE — la red cayó — y por tanto
/// evidencia de «sin conexión»? Solo estas cuatro: el
/// socket, el timeout, el cliente HTTP y el handshake
/// TLS. Cualquier otra (programación, formato, dominio)
/// no dice nada de la red y no debe mover el memo de
/// línea de _reqAuth. Pura, para test.
bool esExcepcionDeTransporte(Object e) =>
    e is SocketException ||
    e is TimeoutException ||
    e is http.ClientException ||
    e is HandshakeException;

/// G-INT-11 (adjudicación del pase de integración): los
/// fantasmas del espejo de incidencias — ids del espejo
/// que el servidor ya no enseña y que no tienen trabajo
/// local 'pending' que los proteja. Se calcula en Dart
/// (no en un NOT IN gigante contra SQLite viejo) y los
/// nulos se filtran de los tres conjuntos: un solo null
/// en la lista de vistos anulaba el NOT IN entero en la
/// versión SQL. Pura, para test.
List<String> fantasmasIncidencias({
  required Iterable<Object?> idsEspejo,
  required Set<Object?> vistosServidor,
  required Iterable<Object?> idsPendientesLocales,
}) {
  final vistos = <String>{
    for (final v in vistosServidor)
      if (v != null) v.toString(),
  };
  final protegidos = <String>{
    for (final v in idsPendientesLocales)
      if (v != null) v.toString(),
  };
  return <String>[
    for (final v in idsEspejo)
      if (v != null &&
          !vistos.contains(v.toString()) &&
          !protegidos.contains(v.toString()))
        v.toString(),
  ];
}

/// SYNC-12 (1.35, paso 2): la novedad de la foto del motor
/// desde lecturas ya hechas. Función pura (la costura que
/// `_construirFoto` no tenía: leía LocalDb directo y su
/// fallo no era forzable en test). Si la lectura de
/// watermark/server_seq falló ([lecturaOk] = false), la
/// novedad es null — «sin verificar» — y ningún consumidor
/// puede pintarla ni como «hay cambios» ni como «al día».
/// Antes el catch dejaba el `false` inicial: la foto
/// afirmaba «sin novedades» sin haber leído nada.
bool? hayNovedadesDeFoto({
  required bool lecturaOk,
  required int watermarkMinimo,
  required int serverSeq,
}) =>
    lecturaOk ? serverSeq > watermarkMinimo : null;

/// 1.28 (M1-B2): de los (rid → sseq) que devuelve la RPC,
/// solo los posteriores a [seqPrevia] interesan en la
/// pasada rápida. Función pura.
Map<String, int> esperadosDesdeSeq(
    Map<String, int> esperados, int seqPrevia) {
  return {
    for (final e in esperados.entries)
      if (e.value > seqPrevia) e.key: e.value,
  };
}

/// Corrección A4-D1 (auditorías 1.28): presupuesto y
/// cortacircuitos de la pasada del manifiesto. Antes la
/// pasada recorría las ~40 tablas en serie y CADA bucket
/// podía quemar el timeout genérico de 60 s: con la
/// conexión «en negro» (hay ruta pero los paquetes se
/// pierden: datos congestionados o el túnel VPN a medio
/// morir) la comprobación duraba hasta ~40 min, dentro
/// del lock del ciclo en la pasada diaria y tras un
/// spinner sin salida en Salud/Reparar.
///
/// La pasada se rige ahora por dos topes, lo primero
/// que salte:
/// - [presupuesto]: tiempo total de la pasada (reloj
///   monótono, no la hora del teléfono).
/// - [maxFallosTransporte]: fallos de transporte
///   SEGUIDOS (sin ninguna respuesta HTTP): la red está
///   caída y seguir quemando timeouts tabla a tabla no
///   aporta nada.
/// Al agotarse, el resto de tablas queda «sin verificar»
/// SIN tocar la red (ver verificarManifiesto). Clase
/// pura con el reloj inyectable para los tests.

/// Ajuste Argón 1.28 (hallazgo #6): clasificación de
/// transporte de una respuesta del manifiesto. Un 5xx
/// (502/503/504 del proxy o de Cloudflare con el backend
/// caído) NO es «el servidor respondió»: para el
/// cortacircuitos cuenta como fallo de transporte, igual
/// que un corte de socket. Si reiniciara la racha, una
/// pasada con la pasarela caída quemaría los 150 s del
/// presupuesto tabla a tabla sin que el corte saltara
/// nunca. Función pura para poder probarla sin red.
bool huboRespuestaManifiesto(int statusCode) => statusCode < 500;

class CorteManifiesto {
  CorteManifiesto({
    this.presupuesto = const Duration(seconds: 150),
    this.maxFallosTransporte = 3,
    Duration Function()? reloj,
  }) : _reloj = reloj ?? _relojMonotono();

  final Duration presupuesto;
  final int maxFallosTransporte;
  final Duration Function() _reloj;
  int _fallosSeguidos = 0;

  static Duration Function() _relojMonotono() {
    final sw = Stopwatch()..start();
    return () => sw.elapsed;
  }

  /// Registra el desenlace de transporte de una tabla:
  /// true si el servidor RESPONDIÓ (la red vive y la
  /// racha se reinicia); false si la llamada murió sin
  /// respuesta útil (excepción/timeout, o un 5xx de
  /// pasarela — la clasificación vive en
  /// [huboRespuestaManifiesto], ajuste Argón 1.28 #6).
  void registrarTransporte(bool huboRespuesta) {
    if (huboRespuesta) {
      _fallosSeguidos = 0;
    } else {
      _fallosSeguidos++;
    }
  }

  /// true cuando la pasada debe dejar de tocar la red:
  /// presupuesto agotado o racha de fallos alcanzada.
  bool get agotado =>
      _reloj() >= presupuesto || _fallosSeguidos >= maxFallosTransporte;
}

class SyncStatus {
  final SyncPhase phase;
  final int pending;
  final DateTime? lastOk;
  /// v1.2.9+43: ErrorSync en vez de String crudo (blindaje anti-fugas).
  final ErrorSync? lastError;

  /// Progreso 0..1 de la fase actual (null = indeterminado).
  final double? progreso;

  /// Detalle legible del progreso, ej. "Subiendo fotos… 2 de 5".
  final String? detalle;

  /// v1.0.15: true si el servidor tiene cambios no bajados
  /// (watermark < server_seq). "Cola vacía" no basta para decir
  /// que los datos están al día.
  ///
  /// SYNC-12 (1.35): triestado — null = «sin verificar» (la
  /// lectura de watermark/server_seq falló o aún no se ha
  /// hecho). Antes era bool con default false: una lectura
  /// fallida afirmaba «sin novedades» sin haber leído nada.
  final bool? hayNovedades;

  /// v1.0.17: resumen discreto de la última sincronización,
  /// ej. "↑ 2 enviados · ↓ 3 nuevos" o "Sin cambios".
  final String? ultimoResumen;

  /// Cuándo se generó ultimoResumen (para mostrarlo solo si es reciente).
  final DateTime? ultimoResumenHora;

  // v1.2.5 (D11): tres dimensiones independientes del estado.
  /// ¿Hay conexión ahora?
  ///
  /// SYNC-12 (1.35): triestado — null = «sin verificar» (la
  /// comprobación de línea falló o aún no se ha hecho). Antes
  /// era bool con default true: la foto nacía «en línea» sin
  /// haber comprobado nada.
  final bool? enLinea;

  /// ¿Cuándo se guardó lo último en este teléfono (COMMIT local)?
  final DateTime? ultimoGuardado;

  /// ¿Cuándo confirmó el servidor lo último (ack)?
  final DateTime? ultimoSincronizado;

  /// 1.39 (Argón GSYNC-TOTAL GS-10, pata 1): la última
  /// bajada REAL de este teléfono (el instante de
  /// [SyncEngine.ultimaBajadaReal]: la más reciente entre
  /// la última sync completa buena y el último pull
  /// limpio). Es la fuente de la frescura que se enseña:
  /// `ultimoSincronizado` solo lo escribe el push limpio,
  /// así que un teléfono que solo baja enseñaba una hora
  /// vieja — o «sin sincronizar» — con el espejo fresco.
  final DateTime? ultimaBajada;

  /// 1.28 (M1-B5): la foto es UN cálculo compartido, no una
  /// recomputación por pantalla. [calculadoEn]: instante
  /// (hora Habana) en que se calculó esta foto; una foto
  /// reciente se reutiliza tal cual por quien la pida
  /// (ver SyncEngine.fotoEstado). [watermarkMinimo] y
  /// [serverSeq]: los valores que ESTA foto observó, para
  /// que el Diagnóstico y la Salud lean la foto en vez de
  /// recalcular cada uno por su cuenta.
  final DateTime? calculadoEn;
  final int watermarkMinimo;
  final int serverSeq;

  /// Yunque B (YB-SYNC-01): nombre amigable de la tabla que
  /// realiza el watermark mínimo cuando el servidor va por
  /// delante — la que retiene el «al día». El entrenador por
  /// fin puede NOMBRAR su tabla atrasada (caso Duany).
  /// null = al día o sin dato.
  final String? tablaAtrasada;

  /// Yunque B (YB-SYNC-02): nombre amigable de una tabla
  /// atascada con filas sin verificar (el rastro persistente
  /// `wm_sinverificar_<tabla>` del pull). null = ninguna.
  final String? tablaSinVerificar;

  /// 1.33 (coherencia de sync, §7.4 de la investigación):
  /// el error de corrida PERSISTIDO, en frase corta («La
  /// bajada falló»), cuando lo hay. Hasta la 1.32 la foto
  /// solo sabía de la fase en curso y de la cola de subida:
  /// una bajada fallida cerraba en fase idle y la píldora
  /// volvía a verde «Al día» al terminar la corrida — y
  /// tras reiniciar la app nacía verde contra el error
  /// persistido. [avisoSyncTs]: cuándo ocurrió el error,
  /// para el «· hace…» de la píldora. null = sin error
  /// vigente (ni registro ni tablas en rojo).
  final String? avisoSyncCorto;
  final DateTime? avisoSyncTs;

  /// SYNC-1 B-06 (pata 3): el CÓDIGO del error de corrida
  /// persistido del que nació [avisoSyncCorto] (null si el
  /// aviso vino del semáforo de bajada o de un legado sin
  /// código). Sin él, los consumidores solo veían la frase
  /// y pintaban TODO aviso como error — también
  /// `presupuesto_agotado`, que es una parada por
  /// presupuesto (ámbar de atención), no un fallo.
  final String? avisoSyncCodigo;

  /// 1.36 (136-142, E-01/C-3): trabajo vivo FUERA de la cola
  /// de subida al calcular esta foto (ops en revisión o
  /// rechazadas sin reconocer, fotos pendientes/en error,
  /// comprobantes sin subir/en error, incidencias en error —
  /// ver LocalDb.conteoTrabajoFueraCola). `pending` no lo
  /// incluye: una foto con pending == 0 y fueraCola > 0 NO
  /// está «al día». [fueraColaSinLeer]: el conteo falló — la
  /// foto no afirma «al día» tampoco (sin verificar).
  final int fueraCola;
  final bool fueraColaSinLeer;

  /// 1.39 (Argón GSYNC-PANTALLA GD-02): la descomposición
  /// de [fueraCola] para los consumidores que pintan
  /// fallo: [fueraColaFallos] es lo accionable (revisión,
  /// rechazadas sin reconocer, errores) y
  /// [fueraColaRutinarios] lo que solo espera su turno
  /// (fotos y comprobantes pendientes). El Centro pintaba
  /// el icono rojo con el total: una foto pendiente era
  /// «fallo». La frase y la cabecera conservan el total
  /// (su voz es ámbar de atención, no de fallo).
  final int fueraColaFallos;
  final int fueraColaRutinarios;

  const SyncStatus(
      {this.phase = SyncPhase.idle,
      this.pending = 0,
      this.fueraCola = 0,
      this.fueraColaSinLeer = false,
      this.fueraColaFallos = 0,
      this.fueraColaRutinarios = 0,
      this.lastOk,
      this.lastError,
      this.progreso,
      this.detalle,
      this.hayNovedades,
      this.ultimoResumen,
      this.ultimoResumenHora,
      this.enLinea,
      this.ultimoGuardado,
      this.ultimoSincronizado,
      this.ultimaBajada,
      this.calculadoEn,
      this.watermarkMinimo = 0,
      this.serverSeq = 0,
      this.tablaAtrasada,
      this.tablaSinVerificar,
      this.avisoSyncCorto,
      this.avisoSyncTs,
      this.avisoSyncCodigo});

  /// 1.49 (A1-06·a): copia con campos sustituidos. Los campos
  /// anulables usan un centinela: omitir el argumento conserva
  /// el valor y pasarlo (aunque sea null) lo sustituye. Nace
  /// para que la emisión ligera deje de copiar a mano los ~25
  /// campos (EA-2 y F1C-02 documentan olvidos reales de esa
  /// copia manual: un campo nuevo nacía en null en la foto
  /// ligera hasta la siguiente foto completa).
  static const Object _sinCambio = Object();

  SyncStatus copyWith({
    SyncPhase? phase,
    int? pending,
    int? fueraCola,
    bool? fueraColaSinLeer,
    int? fueraColaFallos,
    int? fueraColaRutinarios,
    Object? lastOk = _sinCambio,
    Object? lastError = _sinCambio,
    Object? progreso = _sinCambio,
    Object? detalle = _sinCambio,
    Object? hayNovedades = _sinCambio,
    Object? ultimoResumen = _sinCambio,
    Object? ultimoResumenHora = _sinCambio,
    Object? enLinea = _sinCambio,
    Object? ultimoGuardado = _sinCambio,
    Object? ultimoSincronizado = _sinCambio,
    Object? ultimaBajada = _sinCambio,
    Object? calculadoEn = _sinCambio,
    int? watermarkMinimo,
    int? serverSeq,
    Object? tablaAtrasada = _sinCambio,
    Object? tablaSinVerificar = _sinCambio,
    Object? avisoSyncCorto = _sinCambio,
    Object? avisoSyncTs = _sinCambio,
    Object? avisoSyncCodigo = _sinCambio,
  }) {
    T conserva<T>(Object? v, T actual) =>
        identical(v, _sinCambio) ? actual : v as T;
    return SyncStatus(
      phase: phase ?? this.phase,
      pending: pending ?? this.pending,
      fueraCola: fueraCola ?? this.fueraCola,
      fueraColaSinLeer: fueraColaSinLeer ?? this.fueraColaSinLeer,
      fueraColaFallos: fueraColaFallos ?? this.fueraColaFallos,
      fueraColaRutinarios:
          fueraColaRutinarios ?? this.fueraColaRutinarios,
      lastOk: conserva(lastOk, this.lastOk),
      lastError: conserva(lastError, this.lastError),
      progreso: conserva(progreso, this.progreso),
      detalle: conserva(detalle, this.detalle),
      hayNovedades: conserva(hayNovedades, this.hayNovedades),
      ultimoResumen: conserva(ultimoResumen, this.ultimoResumen),
      ultimoResumenHora:
          conserva(ultimoResumenHora, this.ultimoResumenHora),
      enLinea: conserva(enLinea, this.enLinea),
      ultimoGuardado: conserva(ultimoGuardado, this.ultimoGuardado),
      ultimoSincronizado:
          conserva(ultimoSincronizado, this.ultimoSincronizado),
      ultimaBajada: conserva(ultimaBajada, this.ultimaBajada),
      calculadoEn: conserva(calculadoEn, this.calculadoEn),
      watermarkMinimo: watermarkMinimo ?? this.watermarkMinimo,
      serverSeq: serverSeq ?? this.serverSeq,
      tablaAtrasada: conserva(tablaAtrasada, this.tablaAtrasada),
      tablaSinVerificar:
          conserva(tablaSinVerificar, this.tablaSinVerificar),
      avisoSyncCorto: conserva(avisoSyncCorto, this.avisoSyncCorto),
      avisoSyncTs: conserva(avisoSyncTs, this.avisoSyncTs),
      avisoSyncCodigo:
          conserva(avisoSyncCodigo, this.avisoSyncCodigo),
    );
  }

  /// v1.2.5 (D11): frase en lenguaje humano según las 3 dimensiones.
  ///
  /// SYNC-12 (1.35): con la línea sin verificar (null) y la
  /// cola vacía, la frase solo afirma lo local («guardado en
  /// este teléfono»): «sincronizado» exige línea comprobada.
  String get frase {
    if (enLinea == false && pending > 0) {
      return 'Sin conexión — $pending cambio${pending == 1 ? '' : 's'} '
          'guardado${pending == 1 ? '' : 's'} en este teléfono';
    }
    if (enLinea == false) {
      return 'Sin conexión — todo guardado en este teléfono';
    }
    if (pending > 0) {
      return '$pending cambio${pending == 1 ? '' : 's'} por enviar';
    }
    // (1.36 H-B4 136-911) con novedades por bajar o con un
    // error persistido, la frase NO afirma «sincronizado».
    final aviso = avisoSyncCorto?.trim() ?? '';
    if (aviso.isNotEmpty) return aviso;
    if (hayNovedades == true) return 'Hay novedades por bajar';
    // 1.39 (Argón GSYNC-TOTAL GS-10, pata 2): el trabajo
    // FUERA de la cola también desmiente el «sincronizado»
    // — el propio doc de la clase lo dice (pending == 0
    // con fueraCola > 0 NO está al día) y la cabecera ya
    // lo pintaba; esta frase caía al verde igual. Y sin
    // verificar (conteo ilegible o novedades sin leer)
    // solo se afirma lo local, como con la línea sin
    // verificar de SYNC-12.
    if (fueraColaSinLeer) return 'Sincronización sin verificar';
    if (fueraCola > 0) {
      return '$fueraCola por atender fuera de la cola';
    }
    if (enLinea == null || hayNovedades == null) {
      return 'Todo guardado en este teléfono';
    }
    return 'Todo guardado y sincronizado';
  }
}

/// 1.37 (ASYNC-02, SYNC-01 adjudicado): ¿dos fotos del motor
/// dicen lo MISMO en lo sustantivo? Es la guarda que rompe
/// el lazo Home↔motor: Home refresca tras cada emisión
/// `idle` y su carga termina llamando a `reemitirEstado()`;
/// si la foto re-emitida es idéntica a la vigente, publicarla
/// volvía a disparar la carga de Home y el ciclo se
/// auto-sostenía (foto completa + sonda DNS por vuelta).
/// Se comparan fase, conteos, línea, novedades, resumen,
/// aviso persistido, watermarks y el error (por código y
/// mensaje). NO se comparan `calculadoEn` ni las marcas de
/// guardado/sincronizado: son sellos de frescura, no el
/// contenido que las pantallas reaccionan. PURA y probada.
bool fotoSyncSustantivamenteIgual(SyncStatus a, SyncStatus b) {
  return a.phase == b.phase &&
      a.pending == b.pending &&
      a.fueraCola == b.fueraCola &&
      a.fueraColaFallos == b.fueraColaFallos &&
      a.fueraColaRutinarios == b.fueraColaRutinarios &&
      a.fueraColaSinLeer == b.fueraColaSinLeer &&
      a.hayNovedades == b.hayNovedades &&
      a.enLinea == b.enLinea &&
      // 1.48 (F1C-02): campos que _construirFoto rellena y las
      // superficies pintan (frescura de bajada, código ámbar/rojo
      // del aviso y su hora): sin compararlos, la foto nueva se
      // asignaba a _current pero nunca se publicaba al stream.
      a.ultimaBajada == b.ultimaBajada &&
      a.avisoSyncCodigo == b.avisoSyncCodigo &&
      a.avisoSyncTs == b.avisoSyncTs &&
      a.ultimoResumenHora == b.ultimoResumenHora &&
      a.ultimoResumen == b.ultimoResumen &&
      a.avisoSyncCorto == b.avisoSyncCorto &&
      a.watermarkMinimo == b.watermarkMinimo &&
      a.serverSeq == b.serverSeq &&
      a.tablaAtrasada == b.tablaAtrasada &&
      a.tablaSinVerificar == b.tablaSinVerificar &&
      a.progreso == b.progreso &&
      a.detalle == b.detalle &&
      a.lastOk == b.lastOk &&
      a.lastError?.codigo == b.lastError?.codigo &&
      a.lastError?.mensaje == b.lastError?.mensaje;
}

/// 1.37 (ASYNC-03, SYNC-03 adjudicado): ¿el alcance puede
/// sellarse como éxito completo? Exige la bajada del alcance
/// limpia Y el veredicto limpio del push global que el
/// alcance corre primero — la misma regla que run() y push()
/// ya aplicaban con `_ultimoPushLimpio`. PURA y probada.
bool alcanceSellableComoExito({
  required int fallidasScope,
  required bool pushLimpio,
}) =>
    fallidasScope == 0 && pushLimpio;

/// v1.2.8 (Paso 1): scopes de sincronización contextual con DAG real.
/// Corrección Gemini: separa el grafo de dependencias entre tablas
/// (integridad referencial) del catálogo de scopes (agrupación de negocio).
/// El Push SIEMPRE es global; solo el Pull se filtra por scope.
class SyncScope {
  /// Grafo real de dependencias entre tablas (FKs). Para orden topológico.
  static const Map<String, List<String>> _dependenciasTablas = {
    // v1.3.1: pagos_diarios son anónimos (sin cliente_id), no necesitan clientes.
    'pagos_diarios': [],
    'pagos': ['clientes'],
    'suplementos': ['categorias_suplemento'],
    'ventas_suplementos': ['clientes', 'suplementos'],
    'incidencias': ['incidencia_tipos'],
    'incidencia_eventos': ['incidencias'],
    // Reservas v2: la bandeja resuelve nombres desde ambos espejos.
    'reservas': ['clientes', 'suplementos'],
  };

  /// Scopes de pantalla: solo declaran sus tablas objetivo.
  /// Las dependencias se resuelven automáticamente vía _dependenciasTablas.
  /// v1.3.5 (Argón): matriz aprobada — el orden declarado es el orden
  /// de descarga (padres primero); el push siempre es global.
  static const Map<String, List<String>> _scopes = {
    'pago_diario': ['pagos_diarios'],
    'inscribir': ['clientes'],
    'buscar_cliente': ['clientes', 'pagos'],
    // Clientes / Papelera: clientes + sus pagos (un pago huérfano sin su
    // cliente es inconsistente).
    'clientes': ['clientes', 'pagos', 'pagos_diarios'],
    'papelera': ['clientes', 'pagos', 'pagos_diarios'],
    // Pagos / Cobrar: clientes primero para que el cliente exista antes
    // de insertar sus pagos y la UI resuelva nombres sin huérfanos.
    'pagos': ['clientes', 'pagos', 'pagos_diarios'],
    'cobrar': ['clientes', 'pagos', 'pagos_diarios'],
    // Suplementos: orden exacto categorías → inventario → ventas.
    // Reservas v2: la bandeja vive en esta pantalla; su espejo se
    // refresca con el mismo alcance.
    'suplementos': [
      'categorias_suplemento',
      'suplementos',
      'ventas_suplementos',
      'reservas'
    ],
    // Servicios (dosis, 2026-10-24): botes, lotes, ventas, salidas,
    // agua y compras, más el catálogo para nombrar los productos.
    // Los ajustes (precios) bajan siempre con cada pull vía sync_estado.
    'servicios': [
      'categorias_suplemento',
      'suplementos',
      'servicio_botes',
      'servicio_lotes',
      'servicio_ventas',
      'servicio_salidas',
      'servicio_agua_movimientos',
      'servicio_compras',
      'servicio_pomos', // 1.15 (v48)
    ],
    'ventas': ['ventas_suplementos'],
    'incidencias': ['incidencia_eventos'],
    'gastos': ['gastos'],
    // v1.3.6 (ítems 1B+1C): arqueo de caja e incidencias de sync.
    // v1.13.0 (G4): el arqueo también refresca servicio_ventas y
    // adelantos (antes el arqueo no veía ventas de dosis ni
    // adelantos del día y podía mostrar un cuadre viejo).
    'arqueo': [
      'liquidaciones_caja',
      'pagos',
      'pagos_diarios',
      'ventas_suplementos',
      'servicio_ventas',
      'adelantos',
    ],
    'incidencias_sync': ['incidencias_sync'],
    // 1.34 Campo 2 (P-7): la Bandeja GymPedia gana gesto
    // de refresco con su alcance propio (solicitudes,
    // borradores y permisos de la bandeja).
    'bandeja': [
      'gympedia_solicitudes',
      'espejo_gympedia_borradores',
      'permisos_bandeja'
    ],
    // v1.4.4 (v33): refresco puntual del espejo de GymPedia.
    'gympedia': ['gympedia_articulos'],
    // Biblioteca / Guía (v47): refresco puntual de fichas y equipos.
    'guia': ['guia_fichas', 'guia_equipos'],
  };

  /// Resuelve las tablas del scope en orden topológico (padres primero).
  ///
  /// H-08 (1.23): con [esAdmin] == false, las tablas del Grupo 1
  /// salen del resultado: el entrenador ni siquiera las pide por
  /// alcance (el scope «servicios», p. ej., incluye lotes,
  /// compras y pomos, que son solo del dueño). Con null (rol no
  /// informado) se conserva el comportamiento histórico.
  static List<String> resolver(String scope, {bool? esAdmin}) {
    final visitadas = <String>{};
    final resultado = <String>[];

    void resolverTopologico(String tabla) {
      if (visitadas.contains(tabla)) return;
      visitadas.add(tabla);
      for (final dep in _dependenciasTablas[tabla] ?? const []) {
        resolverTopologico(dep);
      }
      resultado.add(tabla);
    }

    for (final tabla in _scopes[scope] ?? const []) {
      resolverTopologico(tabla);
    }
    if (esAdmin == false) {
      resultado.removeWhere(
          (t) => LocalDb.tablasProhibidasEntrenador.contains(t));
    }
    return resultado;
  }
}

/// Detalle de la última sincronización (para la pantalla de Sync).
/// v1.3.0 (Gemini): separados último ciclo vs acumulado histórico.
class SyncDetalle {
  final DateTime? ultimaPull;
  final DateTime? ultimaPush;

  /// 1.32 (O2F2S, adjudicación F-3): el último sello
  /// COMPLETO de ciclo (`last_sync_ok`). El héroe de la
  /// Cola solo pinta verde si esto NO es null: un teléfono
  /// que nunca completó una corrida no está «al día» por
  /// defecto, está «sin confirmar».
  final DateTime? ultimaSyncOk;
  final int subidosUltimo;
  final int bajadosUltimo;
  final int totalSubidos;
  final int totalBajados;
  final String? error;

  /// 1.33 (coherencia de sync, §7.2/§7.3): el error de
  /// corrida en DATOS — código estable, pierna, tablas
  /// (nombres amigables) y hora ISO Habana — cuando viene
  /// del registro persistido 1.33 o del semáforo de bajada.
  /// [error] es entonces el texto compuesto UNA vez desde
  /// estos datos; una superficie que conoce su
  /// conectividad actual (el héroe de Sincronización)
  /// puede recomponerlo con ella vía
  /// textoErrorCorridaPersistido sin tocar otra fuente.
  /// [errorCodigo] null = el error, si lo hay, es un texto
  /// legado pre-1.33 o el detalle del Diario: se pinta tal
  /// cual, sin re-traducir.
  final String? errorCodigo;
  final String? errorPierna;
  final List<String> errorTablas;
  final String? errorHoraIso;
  const SyncDetalle(
      {this.ultimaPull,
      this.ultimaPush,
      this.ultimaSyncOk,
      this.subidosUltimo = 0,
      this.bajadosUltimo = 0,
      this.totalSubidos = 0,
      this.totalBajados = 0,
      this.error,
      this.errorCodigo,
      this.errorPierna,
      this.errorTablas = const [],
      this.errorHoraIso});

  /// Compatibilidad: subidos/bajados = último ciclo.
  int get subidos => subidosUltimo;
  int get bajados => bajadosUltimo;
}

/// 1.36 H-C1 (136-331): referencia de antigüedad para el
/// aviso «llevas X h sin subir cambios» de Home. Manda el
/// último push; si nunca hubo push, manda la creación de
/// la op pendiente más vieja (sin esa marca el aviso no
/// salía jamás en un teléfono que nunca subió, aunque los
/// pendientes sí se veían por el banner).
DateTime? referenciaAntiguedadPendientes(
    {DateTime? ultimaPush, DateTime? opMasVieja}) {
  return ultimaPush ?? opMasVieja;
}

/// v1.8.0 (Frente 5): por qué un ciclo de sincronización NO corrió.
/// Antes `run()` tragaba el false del lock y la UI armaba el
/// resumen con contadores meta de corridas viejas: el diálogo decía
/// «Todo estaba al día» sin haber intentado nada (bug de campo
/// 2026-10-23: dos ops pendientes durante horas y el botón
/// respondía al instante con éxito falso).
enum SyncMotivoNoCorrio { enCurso, sinSesion }

/// 21/25: resultado de una bajada completa (primitiva segura).
/// [bajados] = filas aplicadas por el pull. [pendientesAntes] =
/// ops en cola ANTES de bajar (nunca se tocan). [tablasPendientes]
/// = espejos cuya bandera de re-descarga SOBREVIVIÓ al pull: su
/// purga quedó omitida (cola no vacía, error de tabla o pull
/// caído) y el próximo ciclo la reintenta sola, sin tocar nada.
/// Vacía = bajada completa de verdad.
class BajadaCompletaResultado {
  final int bajados;
  final int pendientesAntes;
  final bool corrio;
  final List<String> tablasPendientes;

  const BajadaCompletaResultado({
    required this.bajados,
    required this.pendientesAntes,
    required this.corrio,
    required this.tablasPendientes,
  });

  /// ¿La limpieza de filas viejas quedó diferida? Solo con cola
  /// no vacía al bajar: el pull trajo lo nuevo, pero la purga
  /// (guardas H-03) no borró lo que ya no está en el servidor.
  bool get purgaDiferida => pendientesAntes > 0;
}

/// PURO (21/25, testeable sin motor): líneas de resultado de una
/// bajada completa, en lenguaje llano y sin prometer de más.
List<String> resumenBajadaCompleta(BajadaCompletaResultado r) {
  final out = <String>[];
  if (!r.corrio) {
    out.add('Ya había un ciclo en curso: la bajada completa quedó '
        'marcada y se hará en el próximo ciclo completo.');
    return out;
  }
  // (1.36 H-B4 136-914) singular/plural real, sin «(s)».
  String n(int v, String uno, String varios) => v == 1 ? uno : varios;
  out.add('Bajada completa: ${r.bajados} '
      '${n(r.bajados, 'fila nueva bajada', 'filas nuevas bajadas')}.');
  if (r.purgaDiferida) {
    out.add('La limpieza de filas viejas quedó para el próximo ciclo: '
        'había ${r.pendientesAntes} '
        '${n(r.pendientesAntes, 'operación', 'operaciones')} sin subir y la '
        'purga solo corre con la cola limpia. Nada se borró.');
  }
  if (r.tablasPendientes.isNotEmpty) {
    out.add('${r.tablasPendientes.length} '
        '${n(r.tablasPendientes.length, 'tabla reintentará sola', 'tablas reintentarán solas')} '
        'en el próximo ciclo: ${r.tablasPendientes.join(', ')}.');
  }
  if (!r.purgaDiferida && r.tablasPendientes.isEmpty) {
    out.add('Espejos reconstruidos por completo. Tus operaciones '
        'pendientes y tus datos locales no se tocaron.');
  }
  return out;
}

/// 1.32 (IMP-23): veredicto DECLARATIVO del cierre de un push.
///
/// Hasta la 1.31, «push limpio» era un contador mutable
/// (`_fallosUltimoPush`) que los consumidores leían donde
/// estuvieran: el veredicto no existía como dato, solo como
/// lectura oportunista de un acumulador. Desde la 1.32,
/// `_doPush` PUBLICA este veredicto al cerrar (una sola vez,
/// en su única salida normal) y todos los consumidores —el
/// sello «sincronizado» de run(), la limpieza de
/// `last_sync_error` y el gancho de éxito de push()— leen el
/// veredicto publicado, no el acumulador. Si el push muere con
/// excepción, NO se publica veredicto nuevo: queda el de la
/// corrida anterior y los llamadores ya tratan la excepción
/// como push no-OK por su propio cauce.
class VeredictoPush {
  /// Ops que esta corrida intentó subir y quedaron golpeadas
  /// (con bump) en `_bumpConReversion`.
  final int fallos;

  const VeredictoPush({required this.fallos});

  /// Un push limpio: ninguna op intentada quedó golpeada en
  /// ESTA corrida. Las que esperan su backoff o su ventana de
  /// Deshacer no fueron intentadas y no ensucian el veredicto
  /// (definición de A-2, sin cambio).
  bool get limpio => fallos == 0;
}

/// v1.8.0 (Frente 5): resultado REAL de una corrida del motor
/// ([SyncEngine.run], [SyncEngine.push], [SyncEngine.pull]).
/// subidos/bajados son los de ESTA corrida (confirmados por el
/// servidor / aplicados del pull), jamás leídos de la meta
/// persistida; los pendientes se cuentan de la cola al cierre.
/// La UI del resumen consume SOLO este objeto.
class SyncResultado {
  /// ¿El ciclo llegó a ejecutarse?
  final bool corrio;

  /// Si [corrio] es false, el motivo (lock ocupado por otro ciclo
  /// o sin sesión activa).
  final SyncMotivoNoCorrio? motivoNoCorrio;

  /// Ops confirmadas como aplicadas por el servidor en ESTA
  /// corrida (push + barrido de confirmación).
  final int subidos;

  /// Filas aplicadas del pull en ESTA corrida.
  final int bajados;

  /// Mensaje de error visible si la corrida falló (push o pull).
  final String? error;

  /// Ops 'enviada' atascadas reactivadas al forzar (solo run()).
  final int reactivadas;

  /// Pendientes en la cola al cierre (countPendingOps real).
  final int pendientesRestantes;

  /// De los restantes: 'enviada', esperando que el servidor
  /// confirme que las aplicó.
  final int esperandoConfirmacion;

  /// De los restantes: 'pendiente' propias aún sin enviar.
  final int porSubir;

  /// De los restantes: 'error' propias (se reintentan al
  /// sincronizar).
  final int conError;

  /// De los restantes: de OTRO usuario en este teléfono; se suben
  /// cuando esa persona inicie sesión.
  final int deOtroUsuario;

  /// 1.36 (136-142, E-01): trabajo vivo FUERA de `ops_queue`
  /// al cierre (ops en revisión/rechazadas sin reconocer,
  /// fotos pendientes/en error, comprobantes sin subir/en
  /// error, incidencias en error —
  /// LocalDb.conteoTrabajoFueraCola). Con esta cifra > 0 el
  /// resultado NO está «al día» aunque la cola de subida
  /// haya quedado vacía.
  final int trabajoFueraCola;

  /// Yunque B (YB-TRA-01): el conteo de pendientes al cierre
  /// FALLÓ (p. ej. la BD ocupada). Los conteos valen 0 pero no
  /// significan «cola vacía»: jamás «al día», jamás cancelar
  /// el aviso de pendientes, jamás dar la subida por hecha.
  final bool conteoIndeterminado;

  /// 1.50 (A1-25·a): ops pendientes contadas DENTRO del
  /// candado al arrancar el pull — la cifra que el mensaje
  /// de la bajada completa debe citar (la de fuera del
  /// candado puede no ser la que la purga H-03 vio).
  final int pendientesAlEntrar;

  /// Auditoría Definitiva (B-6): el ciclo EMPEZÓ pero perdió
  /// el lock interno a mitad (otro ciclo tomó el relevo) y se
  /// detuvo en silencio a propósito (1.28 M1-A1: no limpiar
  /// errores ni sonar éxito). Sin esta marca, el resultado
  /// salía como un ciclo corrido completo y el llamador no
  /// podía distinguir «terminó» de «fue cortado». La marca NO
  /// cambia la semántica deliberada: el ciclo cortado sigue
  /// sin sellar ni emitir éxito.
  final bool cortadoPorLock;

  const SyncResultado({
    required this.corrio,
    this.motivoNoCorrio,
    this.subidos = 0,
    this.bajados = 0,
    this.error,
    this.reactivadas = 0,
    this.pendientesRestantes = 0,
    this.esperandoConfirmacion = 0,
    this.porSubir = 0,
    this.conError = 0,
    this.deOtroUsuario = 0,
    this.trabajoFueraCola = 0,
    this.conteoIndeterminado = false,
    this.cortadoPorLock = false,
    this.pendientesAlEntrar = 0,
  });

  /// La corrida no llegó a ejecutarse: NUNCA es un éxito.
  const SyncResultado.noCorrio(SyncMotivoNoCorrio motivo)
      : corrio = false,
        motivoNoCorrio = motivo,
        subidos = 0,
        bajados = 0,
        error = null,
        reactivadas = 0,
        pendientesRestantes = 0,
        esperandoConfirmacion = 0,
        porSubir = 0,
        conError = 0,
        deOtroUsuario = 0,
        trabajoFueraCola = 0,
        conteoIndeterminado = false,
        pendientesAlEntrar = 0,
        cortadoPorLock = false;

  /// «Al día» SOLO si el ciclo corrió, no falló, la cola quedó
  /// vacía Y el conteo de la cola se pudo hacer (YB-TRA-01).
  bool get alDia =>
      corrio &&
      error == null &&
      // 1.32 (O2F2S, adjudicación de Argón F-28): un ciclo
      // CORTADO por pérdida del lock no está «al día» aunque
      // la cola haya quedado en cero — el corte pudo dejar
      // la bajada a mitad; el resumen lo dice «interrumpida».
      !cortadoPorLock &&
      !conteoIndeterminado &&
      pendientesRestantes == 0 &&
      // 1.36 (136-142): tampoco con trabajo fuera de la cola.
      trabajoFueraCola == 0;

  /// Resumen corto y VERAZ de la corrida. El «Todo estaba al día»
  /// solo aparece cuando [alDia] y no se movió nada.
  String get resumenCorto {
    if (!corrio) {
      return motivoNoCorrio == SyncMotivoNoCorrio.sinSesion
          ? 'Sin sesión activa para sincronizar'
          : 'Ya hay una sincronización en curso';
    }
    if (error != null) return 'No se pudo sincronizar';
    if (cortadoPorLock) {
      return 'Sincronización interrumpida: otro ciclo tomó el turno';
    }
    if (conteoIndeterminado) {
      return 'No se pudo verificar la cola de pendientes';
    }
    if (pendientesRestantes > 0) {
      return 'Sincronización parcial: quedan $pendientesRestantes '
          'operación${pendientesRestantes == 1 ? '' : 'es'} por sincronizar';
    }
    if (trabajoFueraCola > 0) {
      return 'Sincronización parcial: quedan $trabajoFueraCola '
          'elemento${trabajoFueraCola == 1 ? '' : 's'} por atender '
          'fuera de la cola';
    }
    if (subidos == 0 && bajados == 0) return 'Todo estaba al día';
    return 'Sincronización completada';
  }

  /// Detalle de los pendientes restantes en lenguaje claro
  /// (cadena vacía si no queda nada). Una línea por categoría con
  /// conteo, para que el usuario sepa QUÉ falta y qué hacer.
  String get textoPendientes {
    // YB-TRA-01: conteo fallido — se dice, no se disfraza de vacío.
    if (conteoIndeterminado) {
      return 'No se pudo verificar la cola de pendientes: '
          'se reintentará en la próxima sincronización.';
    }
    if (pendientesRestantes <= 0 && trabajoFueraCola <= 0) return '';
    if (pendientesRestantes <= 0) {
      return 'Quedan $trabajoFueraCola elemento'
          '${trabajoFueraCola == 1 ? '' : 's'} por atender fuera de '
          'la cola de subida (operaciones en revisión o rechazadas, '
          'fotos, comprobantes o incidencias con problema).';
    }
    final lineas = <String>[
      'Quedan $pendientesRestantes operación'
          '${pendientesRestantes == 1 ? '' : 'es'} sin sincronizar:',
    ];
    if (esperandoConfirmacion > 0) {
      lineas.add('• $esperandoConfirmacion esperando confirmación '
          'del servidor.');
    }
    if (porSubir > 0) {
      lineas.add('• $porSubir por subir desde este teléfono.');
    }
    if (conError > 0) {
      lineas.add('• $conError con error: se reintentan en la '
          'próxima sincronización.');
    }
    if (deOtroUsuario > 0) {
      lineas.add('• $deOtroUsuario de otro usuario en este '
          'teléfono: se suben cuando esa persona inicie sesión.');
    }
    if (trabajoFueraCola > 0) {
      lineas.add('• $trabajoFueraCola fuera de la cola por '
          'atender (en revisión o rechazadas, fotos, '
          'comprobantes o incidencias con problema).');
    }
    return lineas.join('\n');
  }
}

/// v1.3.8: traduce un error técnico de sincronización a lenguaje común.
/// Pedido de Jc: no mostrar ClientException/SocketException en crudo.
String errorSyncLegible(String crudo) {
  final t = crudo.toLowerCase();
  if (t.contains('failed host lookup') ||
      t.contains('no address associated with hostname') ||
      t.contains('socketexception') ||
      t.contains('network is unreachable') ||
      t.contains('connection refused')) {
    return 'Sin conexión a internet. Revisa tus datos o el Wi-Fi e intenta de nuevo.';
  }
  if (t.contains('timeoutexception') || t.contains('timed out')) {
    return 'La conexión tardó demasiado. Intenta de nuevo.';
  }
  if (t.contains('401') || t.contains('unauthorized')) {
    return 'Sesión vencida. Cierra sesión y entra de nuevo.';
  }
  if (t.contains('403') || t.contains('forbidden')) {
    return 'Sin permiso para esta operación.';
  }
  if (t.contains('404') || t.contains('not found')) {
    return 'No se encontró esta información en el servidor.';
  }
  if (t.contains('500') || t.contains('internal server error')) {
    return 'Error del servidor. Intenta más tarde.';
  }
  if (t.contains('clientexception')) {
    return 'Error de conexión. Revisa tu internet e intenta de nuevo.';
  }
  // ERR-G02 (1.36): el fallback NUNCA devuelve el texto crudo:
  // esta salida se pinta como «Motivo:» en incidencias y en
  // atención del dueño, así que lo no reconocido se dice con
  // la frase genérica de la casa. El detalle técnico queda en
  // la bitácora (AppLog) de quien capturó el error.
  return 'Hubo un problema al sincronizar. Intenta de nuevo.';
}

class SessionExpired implements Exception {
  final String message;
  SessionExpired([this.message = 'sesión vencida, entra de nuevo']);
  @override
  String toString() => message;
}

/// v1.2.9: estado tipado de subida (corrección Gemini #3).
enum EstadoSubida { subida, reintentable, permanente, permitirFallback, pausadaPorQos, sesionExpirada }

/// Yunque de Sincronización (YS-1): desenlace que corresponde a
/// un 4xx del POST de subida, decidido por
/// [SyncEngine.decisionAnte4xxPush].
///
/// - [bumpAuth]: 401/403 — la sesión falló (el caso de campo: el
///   refresco de token sin red hace que `_reqAuth` devuelva el
///   401 original). La op NO es culpable: bump sin rechazo ni
///   reversión; la reintentará el flujo de sesión.
/// - [bumpCheck]: 4xx con código PG 23514 — el CHECK de
///   sync_ops aún no conoce el tipo: bump en espera de que el
///   CHECK se amplíe, jamás rechazo definitivo.
/// - [rechazada]: 4xx de validación real del servidor: la op se
///   marca 'rechazada' con su limpieza, como hasta hoy.
/// - [bumpTransitorio]: 408/429/5xx o cualquier otro código no
///   4xx: backoff transitorio de siempre.
enum Decision4xxPush { bumpAuth, bumpCheck, rechazada, bumpTransitorio }

/// Argón (sync adaptativa, paso 3): pausa de QoS a mitad de una
/// subida TUS. No es un error: el offset ya quedó guardado tras
/// cada chunk confirmado y las claves TUS se conservan, así que
/// el próximo ciclo reanuda en el último chunk confirmado.
class _PausaQos implements Exception {}

/// Yunque R3-M3-2/3: la guarda QoS mandó parar en el PUT
/// monolítico (_subirFotoSimple), que devuelve bool y no
/// puede expresar la pausa. Los llamadores la capturan
/// ANTES de contar el intento: una pausa no es un fallo de
/// red y no quema intentos (la clase hermana _PausaQosCola
/// de fotos_cola hace el mismo papel en su cola).
class _PausaQosSimple implements Exception {}

/// v1.2.9: resultado estructurado (corrección Gemini #3).
/// 1.50 A5a-26: token de cancelación LIGERO de una subida de
/// foto en curso. El timeout de Dart NO cancela el trabajo
/// subyacente: sin token, la subida huérfana seguía
/// consumiendo red tras expirar el plazo del llamador. El
/// llamador cancela el token al vencer su plazo y el bucle
/// TUS / la vía simple lo comprueban entre chunks/intentos:
/// la subida se detiene, las claves TUS y el offset se
/// CONSERVAN (reanuda el próximo ciclo) y el resultado sale
/// como reintentable, no como subida.
class TokenCancelacionSubidaFoto {
  bool _cancelado = false;
  void cancelar() => _cancelado = true;
  bool get cancelado => _cancelado;
}

/// Cancelación pedida vía [TokenCancelacionSubidaFoto].
class _SubidaFotoCancelada implements Exception {
  const _SubidaFotoCancelada();
}

class ResultadoSubidaFoto {
  final EstadoSubida estado;
  final String? storagePath;
  final String? error;

  /// FOTO-IMPL-2 (adjudicación del frente Fotos, §1(b) y §1(f)):
  /// medición de velocidad SOLO de los PATCH de datos — bytes
  /// confirmados por la cabecera Upload-Offset de respuesta y
  /// milisegundos acumulados exclusivamente dentro de _patchAuth.
  /// La creación de la sesión TUS (_tusCrear) y la medición del
  /// offset (_tusOffset) quedan FUERA: incluirlos era la causa C3
  /// del informe 139 (una display con RTT ~1 s nacía «lenta»
  /// aunque el PATCH volara). 0/0 = sin medición (p. ej. la vía
  /// simple de respaldo, que no usa PATCH).
  final int bytesPatchConfirmados;
  final int msPatch;

  const ResultadoSubidaFoto({
    required this.estado,
    this.storagePath,
    this.error,
    this.bytesPatchConfirmados = 0,
    this.msPatch = 0,
  });

  /// Velocidad medida solo en PATCH (bytes/segundo), o null si
  /// no hubo PATCH medible en esta subida.
  double? get velocidadPatchBytesPorSeg =>
      (msPatch > 0 && bytesPatchConfirmados > 0)
          ? bytesPatchConfirmados * 1000 / msPatch
          : null;
}

/// FOTO-IMPL-2: escalera de tamaño de chunk TUS — adaptativa A
/// LA BAJA (adjudicación §1(b); la propuesta contraria, subir a
/// 512 KB, quedó refutada por aritmética: el chunk es por archivo
/// y ninguna variante supera 256 KB, así que no ahorraba ni un
/// PATCH y sí multiplicaba el riesgo de timeout).
///
/// - Techo 128 KB; piso 32 KB.
/// - Inicial según la última velocidad medida solo en PATCH:
///   ≥10 KB/s → 128 KB; 5–<10 KB/s → 64 KB; <5 KB/s → 32 KB;
///   sin medición → 128 KB.
/// - Degradación en vuelo: un PATCH que agota el timeout o corta
///   el socket baja el chunk a la mitad ANTES del siguiente
///   reintento sobre el mismo offset.
/// - Recuperación: 2 PATCH consecutivos a ≥12 KB/s suben un
///   peldaño, hasta el techo.
class EscaleraChunkFoto {
  static const int techo = 128 * 1024;
  static const int piso = 32 * 1024;
  static const int medio = 64 * 1024;
  static const double velocidadRecuperacionBytesSeg = 12 * 1024;

  static int inicial(double? bytesPorSeg) {
    if (bytesPorSeg == null) return techo;
    if (bytesPorSeg >= 10 * 1024) return techo;
    if (bytesPorSeg >= 5 * 1024) return medio;
    return piso;
  }

  static int trasFallo(int actual) {
    final mitad = actual ~/ 2;
    return mitad < piso ? piso : mitad;
  }

  static int trasRecuperacion(int actual) {
    if (actual >= techo) return techo;
    final doble = actual * 2;
    return doble > techo ? techo : doble;
  }
}

/// FOTO-IMPL-2: ¿este fallo de un PATCH degrada el chunk? Solo
/// los que hablan de un enlace que no sostiene el trozo: timeout
/// agotado o socket cortado (incluye el HttpException/
/// ClientException con que package:http envuelve el corte).
bool esFalloQueDegradaChunk(Object e) =>
    e is TimeoutException ||
    e is SocketException ||
    e is HttpException ||
    e is http.ClientException;

/// FOTO-IMPL-2: acumulador de la medición solo-PATCH que
/// _subirFotoTusCola rellena y subirFotoCola vuelca en el
/// [ResultadoSubidaFoto].
/// 1.50 (A1-17·c): tope anti-goteo del bucle TUS — número
/// máximo de vueltas del while de chunks para un cuerpo de
/// [bytesTotal] bytes: 3 vueltas por cada trozo mínimo de
/// 32 KB más 20 de margen. Holgado para un enlace lento
/// real (cada vuelta confirma al menos un trozo mínimo
/// degradado) e imposible de girar para siempre ante un
/// servidor que confirma avances de goteo.
int topeVueltasTus(int bytesTotal) =>
    3 * ((bytesTotal + 32767) ~/ 32768) + 20;

class MedicionPatchTus {
  int bytesConfirmados = 0;
  int ms = 0;
}

// ---------------------------------------------------------------------------
// v1.3.4 Ítem 1 (Argón): captura en lote del resultado del servidor (sin N+1)
// e Ítem 4: batching adaptativo. Funciones puras y públicas para que los
// tests las cubran sin red ni BD.
// ---------------------------------------------------------------------------

/// Resultado del servidor para una op, capturado en lote.
/// `estado` es el estado normalizado ('aplicada' | 'rechazada' |
/// 'necesita_revision' | 'pendiente'); `resultado` es el jsonb que el
/// puente guarda en `sync_ops.resultado` (envelope
/// {"ok":..., "resultado": {...}}); `error` el motivo de rechazo cuando
/// el RPC lo trae en columna propia.
typedef ResultadoOpServidor = ({
  String estado,
  dynamic resultado,
  String? error,
});

/// v1.3.4 Ítem 4 (Argón): tamaño de lote adaptativo para el push.
/// Base 20; en fallo de lote baja a 10; tras 3 lotes OK seguidos sube
/// a 30 y luego a 50 (tope). Estado en memoria, no persiste.
class LoteAdaptativo {
  static const int base = 20;
  static const int minimo = 10;
  static const int intermedio = 30;
  static const int maximo = 50;
  static const int rachaParaSubir = 3;

  int _tam = base;
  int _racha = 0;

  int get tam => _tam;
  int get racha => _racha;

  /// Un lote se envió bien: acumula racha y sube de nivel cada
  /// [rachaParaSubir] éxitos consecutivos (20 → 30 → 50).
  void exito() {
    _racha++;
    if (_racha >= rachaParaSubir) {
      _racha = 0;
      if (_tam < intermedio) {
        _tam = intermedio;
      } else if (_tam < maximo) {
        _tam = maximo;
      }
    }
  }

  /// Un lote falló (red, 5xx o 4xx del lote): vuelve al mínimo y la
  /// racha se pierde.
  void fallo() {
    _racha = 0;
    _tam = minimo;
  }
}

/// Argón (sync adaptativa, paso 4, 2026-10-27): escalera de tamaño
/// de página para el pull, análoga a [LoteAdaptativo]. Arranca en
/// 100 (el piso histórico seguro); una página rápida (≥ 8 KB en
/// < 3 s, incluyendo TTFB) sube al siguiente nivel (100 → 250 →
/// 500); cualquier fallo (timeout, error de socket, 429, 5xx)
/// baja un escalón (500 → 250 → 100; SYNC-OPT-04, 1.51). Una
/// página lenta o pequeña NO baja ni sube: se
/// queda. La medición usa r.body.length (caracteres tras
/// descomprimir gzip, no bytes exactos en el cable): es un proxy
/// consistente para decidir, no una medición de red exacta.
class EscaleraPaginas {
  static const int inicial = 100;
  static const int intermedio = 250;
  static const int maximo = 500;
  static const int minBytesParaMedir = 8000;
  // SYNC-1 B-07: el techo de «rápida» sube de 1,5 s a 3 s:
  // en la red real del campo (3G cubano) una página sana
  // aterriza a menudo entre 1,5 y 3 s, y con el techo viejo
  // la escalera no subía NUNCA — cada pull entero caminaba
  // a 100 filas por página. La caída ante fallo era al
  // piso (100) a la primera; desde la 1.51 (SYNC-OPT-04)
  // baja un escalón (ver fallo()).
  static const int maxMsRapida = 3000;

  int _limite = inicial;
  int get limite => _limite;

  /// Una página descargó bien: si fue rápida y con suficientes
  /// bytes, subir al siguiente nivel.
  void exito(int bytes, int ms) {
    if (bytes < minBytesParaMedir || ms >= maxMsRapida) return;
    if (_limite < intermedio) {
      _limite = intermedio;
    } else if (_limite < maximo) {
      _limite = maximo;
    }
  }

  /// Timeout, error de socket, 429 o 5xx: bajar UN escalón
  /// (500 → 250 → 100 → 100).
  ///
  /// 1.51 (SYNC-OPT-04): la caída al piso a la primera (B-07)
  /// obligaba a recorrer de nuevo 100 → 250 → 500 tras un
  /// 429 suelto en una tabla grande; la degradación gradual
  /// conserva la histéresis de subida (dos éxitos calificados
  /// para volver al máximo) sin castigar el fallo único.
  void fallo() {
    if (_limite > intermedio) {
      _limite = intermedio;
    } else if (_limite > inicial) {
      _limite = inicial;
    }
  }
}

/// S3 (panel 1.15, decisión A de Jc): tope del marcador de página
/// del pull. El marcador solo avanza hasta el último renglón bueno
/// seguido: si la fila con seq 101 no se pudo verificar y la 102
/// sí, el marcador queda en 100 para que la próxima bajada repita
/// desde 101 (la bajada es idempotente: las filas ya aplicadas se
/// detectan como sin cambios). Sin este tope, la 101 quedaba
/// saltada para siempre cuando otra posterior avanzaba el marcador.
/// Nunca retrocede bajo el inicio de la página: una fila sin seq
/// válido (o con seq anterior al cursor) no puede rebobinarlo.
int topePaginaSeguro(int paginaMax, int pageWm, int? minSinVerificar) {
  if (minSinVerificar == null) return paginaMax;
  final tope = minSinVerificar - 1;
  if (tope < pageWm) return pageWm;
  return tope < paginaMax ? tope : paginaMax;
}

/// 1.28 (M1-A8/R1M1-H1, alcance rebajado tras verificar el
/// puente): destino del SALTO del watermark al cerrar una
/// tabla. El salto a serverSeq solo es válido si la pasada
/// llegó al FIN de la tabla (página vacía o página corta:
/// [finTabla]); si la pasada se cortó por otra vía, el cursor
/// se topa al máximo REALMENTE descargado de esa tabla
/// ([tablaMax]) — el mismo arreglo que ya se aplicó a los
/// borrados en la v1.3.5. Nunca retrocede bajo el watermark
/// actual. Pura: testeable sin motor.
int topeSaltoWatermark({
  required bool finTabla,
  required int serverSeq,
  required int tablaMax,
  required int wmActual,
}) {
  final destino = finTabla ? serverSeq : tablaMax;
  return destino > wmActual ? destino : wmActual;
}

/// 1.39 (G2, adjudicación N1 nº 16): desconfianza endurecida
/// sobre el mapa `tablas_seq`. Si el server_seq avanzó desde
/// lo último confirmado en este teléfono y NINGUNA tabla del
/// dominio global (ni el entero auxiliar de las solo-admin
/// en entrenadores) alcanza ese seq, el mapa no explica el
/// avance — puede estar rancio para alguna tabla — y la
/// compuerta se apaga entera este ciclo: se pide todo como
/// hoy. Sustituye a la regla débil del diseño («dispara
/// solo si ninguna tabla viene marcada»), que enterraba
/// filas en cambios multi-tabla. Pura: testeable sin motor.
bool desconfiarDelMapaTablas({
  required int serverSeq,
  required int serverSeqLocal,
  required Map<String, int> mapa,
  required int? adminSeqMax,
  required Set<String> clavesGlobales,
}) {
  if (serverSeq <= serverSeqLocal) return false;
  var maximo = adminSeqMax ?? 0;
  for (final e in mapa.entries) {
    if (clavesGlobales.contains(e.key) && e.value > maximo) {
      maximo = e.value;
    }
  }
  return maximo < serverSeq;
}

/// 1.23 PL-7 (banco de pruebas, 2026-11-03): ¿la respuesta de una
/// página del pull es utilizable? 200 = la página cubre todo el
/// resultado; 206 = página parcial VÁLIDA: PostgREST la devuelve
/// cuando la petición lleva `Prefer: count=exact` (las tablas que
/// purgan — clientes y pagos — lo piden para H-03) y quedan
/// filas fuera del rango devuelto. Tratarla como error, como
/// hacía el chequeo del lote, aborta la bajada de esas dos
/// tablas en cuanto el resultado pasa de una página: en el
/// emulador del banco, wm_clientes y wm_pagos quedaron en 0 con
/// «bajada …: HTTP 206» y el espejo sin las últimas filas
/// (contadores de Home por debajo). Verificado en vivo contra
/// Supabase: mismo rango con count=exact → 206; sin count → 200.
/// El body de un 206 ES la página y su Content-Range trae el
/// total, que H-03 ya parsea aguas abajo.
/// SL-8 (BG-10a): validación de `creado_en` al bajar los
/// HIJOS de una incidencia (comentarios y fotos), con el
/// criterio del Fix #24 que la clase padre (Incidencia) ya
/// aplica: una fecha ausente o inválida es NULL — jamás se
/// inventa «ahora». Los hijos no lo aplicaban: el pull
/// insertaba el null crudo (la columna es NOT NULL: la
/// inserción reventaba y la pasada se congelaba) o un ''
/// en fotos, y el lector del comentario
/// (IncidenciaComentario.fromMap: tryParse ?? ahoraHabana())
/// leía esa ausencia como «hoy». Devuelve el texto ISO si
/// parsea como fecha; null en cualquier otro caso (el
/// llamador descarta la fila CON REGISTRO y avanza el
/// watermark, como los demás descartes del pull).
String? creadoEnHijoValido(dynamic v) {
  if (v == null) return null;
  final s = '$v'.trim();
  if (s.isEmpty) return null;
  return DateTime.tryParse(s) != null ? s : null;
}

bool esPaginaPullValida(int statusCode) =>
    statusCode == 200 || statusCode == 206;

/// Normaliza una fila del RPC `op_aplicada_con_resultado_batch`
/// (TABLE(op_uuid text, estado text, resultado jsonb, error text)) o del
/// GET de fallback (op_uuid, aplicada boolean, resultado) a un
/// [ResultadoOpServidor]. Desconocido + aplicada=true → 'aplicada';
/// desconocido + aplicada=false → 'pendiente' (en vuelo, no tocar).
ResultadoOpServidor normalizarFilaResultado(Map<String, dynamic> fila) {
  final crudo = '${fila['estado'] ?? ''}'.trim().toLowerCase();
  final aplicada = fila['aplicada'] == true;
  final String estado;
  switch (crudo) {
    case 'aplicada':
    case 'aplicado':
    case 'ok':
      estado = 'aplicada';
    case 'rechazada':
    case 'rechazado':
    case 'rejected':
      estado = 'rechazada';
    case 'necesita_revision':
    case 'revision':
    case 'error':
      estado = 'necesita_revision';
    default:
      // '' (GET fallback), 'pendiente', 'enviada' u otro: en vuelo.
      estado = aplicada ? 'aplicada' : 'pendiente';
  }
  // 1.23 (Push-S P-1; Argón, pasada 2 del Push — cierra H-02):
  // si el envelope dice ok=false, la op fue RECHAZADA aunque la
  // fila venga 'aplicada' (el puente marca aplicada=true para
  // no reintentarla infinitamente). Forzarlo AQUÍ unifica a
  // todos los consumidores de la normalización: antes solo
  // _aplicarEstadoServidor re-derivaba el rechazo, y otro
  // consumidor podía contar la op como aplicada. Excepción de
  // Argón: la PAUSA del candado (ok=false con codigo
  // ACCESO_PAUSADO) NO es un rechazo — la fila no se tocó y
  // _aplicarEstadoServidor la retiene por su código.
  var estadoFinal = estado;
  // 1.39 (Argón HB01-04): el sobre de REVISIÓN manda sobre la
  // degradación P-1. El GET de fallback no trae columna
  // `estado`: la fila viene aplicada=true con el sobre
  // {ok:false, necesita_revision:true} y la regla P-1 la
  // degradaba a 'rechazada' — «Qué falló» perdía la traducción
  // dedicada de H-BANCO-01 (esRevision=false) y empujaba a
  // reintentar un cobro que el dueño está revisando. La
  // bandera del sobre es la palabra del servidor: si pide
  // revisión, es revisión, venga por el RPC o por el fallback.
  if (esNecesitaRevisionServidor(fila['resultado']) &&
      estadoFinal != 'rechazada') {
    // 1.39 (Argón M4A-12): precedencia del estado
    // explícito sobre el sobre. La condición de arriba
    // era incondicional y sobrescribía incluso un
    // 'rechazada' EXPLÍCITO del RPC con el
    // 'necesita_revision' derivado del sobre — la regla
    // HB01-04 nació para el GET de fallback, donde la
    // fila no trae `estado` y el sobre es la única
    // palabra. Un rechazo explícito manda: no se
    // degrada a revisión. (El resto de precedencias —
    // HB01-04 sobre filas en forma 'aplicada' y la
    // degradación P-1 de abajo — queda como estaba
    // adjudicado.)
    estadoFinal = 'necesita_revision';
  } else if (estadoFinal == 'aplicada' &&
      esRechazoServidor(fila['resultado']) &&
      !esAccesoPausado(fila['resultado'])) {
    estadoFinal = 'rechazada';
  }
  final err = fila['error'];
  return (
    estado: estadoFinal,
    resultado: fila['resultado'],
    error: err == null ? null : '$err',
  );
}

/// 1.23 (Push-S P-4; Argón, pasada 2 del Push — nota 1): ¿una op
/// en 'enviada' debe volver a 'pendiente' por llevar demasiado
/// esperando confirmación? La comparación es por INSTANTE
/// (epoch), no por texto ISO: enviada_ts se guarda con
/// isoHabana (offset explícito), así que DateTime.tryParse
/// recupera el instante real y la hora repetida del fall-back
/// (1-nov, 01:00–02:00 dos veces) no resbala el corte como sí
/// hacía la comparación lexicográfica en SQL. Sin sello
/// (filas previas a v21) → es candidata.
///
/// 1.51 (SYNC-OPT-01 reducida): sello ILEGIBLE → también es
/// candidata. Hasta la 1.50 devolvía false y la op no la
/// rescataba NADIE (ni el destrabe F-10 ni el SQL de
/// _forzarAtascadas, cuyo strftime del texto ilegible da
/// NULL y la comparación sale falsa): limbo eterno. Ser
/// candidata NO es degradarse: la degradación sigue gateada
/// por la verificación del Paso 1 (solo se degrada la que el
/// servidor NO conoce); una edad desconocida equivale a la
/// de las filas sin sello, que ya eran candidatas.
bool enviadaDebeResetear(String? enviadaTs, int corteEpochMs) {
  if (enviadaTs == null) return true;
  final inst = DateTime.tryParse(enviadaTs);
  if (inst == null) return true;
  return inst.millisecondsSinceEpoch < corteEpochMs;
}

/// G41 (AUD-CONFIRMACIONES A1): cuánto debe esperar el
/// temporizador de vencimiento para disparar el push que
/// recoge una op retenida (la retención Deshacer del cobro
/// o un backoff). El disparo va 1 s DESPUÉS del vencimiento:
/// la op es reclamable al vencer, no un instante antes.
/// - Sin vencimiento → null (nada que armar).
/// - Vencimiento más allá del [tope] → null: la pausa del
///   candado (+6 h) no se persigue con un temporizador; la
///   despierta el desbloqueo, como hoy.
/// - Vencimiento ya pasado → null (NO disparo inmediato):
///   quien re-arma al cierre de un push no puede re-empujar
///   en el acto por una op que ese mismo push ya intentó —
///   sin conexión, la op seguiría vencida tras cada intento
///   y el temporizador giraría en caliente. Su siguiente
///   oportunidad es la de siempre (conectividad, segundo
///   plano, próximo encolado).
/// Pura: la cubren los tests sin motor ni reloj real.
Duration? demoraEmpujePorVencimiento(
  DateTime? vencimiento,
  DateTime ahora, {
  Duration tope = const Duration(minutes: 10),
}) {
  if (vencimiento == null) return null;
  final demora =
      vencimiento.difference(ahora) + const Duration(seconds: 1);
  if (demora <= Duration.zero) return null;
  if (demora > tope) return null;
  return demora;
}

/// 1.37 (ASYNC-01, SYNC-02 adjudicado): qué candidatas
/// atascadas en 'enviada' pueden degradarse a 'pendiente'
/// tras consultar al servidor. PURA y probada.
/// - Si la verificación contra el servidor NO se pudo
///   hacer ([verificada] false: la red falló), NO se
///   degrada ninguna: degradar a ciegas reabría la puerta
///   de cancelar una op que el servidor ya aplicó.
/// - La que el servidor ya resolvió (está en
///   [resueltasPorServidor]: aplicadas + terminales que el
///   barrido acaba de aplicar localmente) jamás se degrada:
///   ya no sigue en 'enviada'.
/// - La que el servidor conoce EN VUELO ([enVuelo]: su
///   estado allí es 'pendiente') tampoco: sigue 'enviada'
///   hasta que el servidor la resuelva.
/// - Solo se degrada la que el servidor NO conoce (ausente
///   de ambas listas): su POST nunca llegó y el reenvío
///   idempotente por op_uuid es seguro.
List<String> uuidsADegradarTrasVerificacion({
  required List<String> candidatas,
  required bool verificada,
  required Set<String> resueltasPorServidor,
  required Set<String> enVuelo,
}) {
  if (!verificada) return const [];
  return [
    for (final u in candidatas)
      if (!resueltasPorServidor.contains(u) && !enVuelo.contains(u)) u,
  ];
}

/// Yunque de Sincronización (YS-4, pura y probada): ¿la
/// retención de una fila de incidencias ya caducó? Una fila
/// retenida (su padre no está en local, o la fila local sigue
/// 'pending') protege su tabla topando el cursor; la retención
/// es legítima mientras el padre puede estar en camino, pero
/// no eterna: a los [dias] días la fila se aparta a la
/// cuarentena local y el cursor se libera (la política de
/// descarte del no-admin, aplicada también en admin pero sin
/// perder la fila). Sello ausente o ilegible → NO caducada
/// (dirección segura: retener).
bool retencionIncidenciaCaducada(String? desdeIso, DateTime ahora,
    {int dias = 7}) {
  if (desdeIso == null) return false;
  final desde = DateTime.tryParse(desdeIso);
  if (desde == null) return false;
  return ahora.difference(desde) >= Duration(days: dias);
}

/// YS-4: el registro de retención persistido en meta
/// (`retencion_<tabla>`): la fila que hoy topa el cursor de un
/// pull de incidencias, desde cuándo y por qué.
typedef RegistroRetencion = ({
  String id,
  int seq,
  String? desde,
  String motivo,
});

/// YS-4: estado de las retenciones de UNA pasada de un pull de
/// incidencias. El cursor sigue topado en la primera fila
/// retenida (la bandera pegajosa de siempre), pero ahora la
/// retención queda registrada y CADUCA: si la fila registrada
/// lleva más de 7 días retenida, esta pasada la aparta a la
/// cuarentena y el cursor la salta.
class _RetencionesPull {
  _RetencionesPull({this.registroPrevio})
      : descartarId = (registroPrevio != null &&
                retencionIncidenciaCaducada(
                    registroPrevio.desde, ahoraHabana()))
            ? registroPrevio.id
            : null;

  /// El registro que ya existía al abrir la pasada (si lo hay).
  final RegistroRetencion? registroPrevio;

  /// La fila cuya retención caducó: en esta pasada va a
  /// cuarentena en vez de retener.
  final String? descartarId;

  String? primeraRetenidaId;
  int primeraRetenidaSeq = 0;
  String primeraRetenidaMotivo = '';
  bool cuarentenaAplicada = false;

  bool esCuarentena(String filaId) =>
      descartarId != null && descartarId == filaId;

  void anotarRetencion(String filaId, int seq, String motivo) {
    if (primeraRetenidaId != null) return;
    primeraRetenidaId = filaId;
    primeraRetenidaSeq = seq;
    primeraRetenidaMotivo = motivo;
  }
}

/// true si el puente procesó la op pero la RECHAZÓ: la fila quedó con
/// aplicada=true pero el envelope trae ok=false (ver sync_bridge.py:
/// "se marca aplicada para no reintentarla infinitamente").
bool esRechazoServidor(dynamic resultado) {
  if (resultado is! Map) return false;
  return resultado['ok'] == false;
}

/// 1.39 (Argón HB01-04): true si el sobre del puente derivó la
/// op a REVISIÓN del dueño (H-BANCO-01: ok=false con
/// necesita_revision=true en la raíz del sobre). Es un
/// desenlace distinto del rechazo: el pago no nació, pero
/// tampoco está muerto — lo decide el dueño en su cola de
/// incidencias.
bool esNecesitaRevisionServidor(dynamic resultado) {
  if (resultado is! Map) return false;
  return resultado['necesita_revision'] == true;
}

/// 1.21 (candado, Opción B de Argón): true si el resultado es la
/// PAUSA del candado: el puente no aplicó ni rechazó la op (la
/// fila de sync_ops quedó pendiente con este código anotado) y
/// la app debe retenerla sin quemar intentos hasta el desbloqueo.
bool esAccesoPausado(dynamic resultado) {
  if (resultado is Map && resultado['codigo'] == 'ACCESO_PAUSADO') {
    return true;
  }
  return resultado is Map &&
      '${resultado['error'] ?? ''}'.contains('ACCESO_PAUSADO');
}

/// Motivo legible del rechazo: primero la columna `error` del RPC si
/// existe, si no el campo `error` del envelope. null si no hay motivo.
/// 1.24 Bloque 3 (O-5 de la auditoría de permisos): traduce
/// los códigos del evaluador de permisos del servidor a un
/// motivo legible para la cola. Sin esto, el rebote por un
/// permiso revocado (la op se encoló ANTES de que el dueño lo
/// quitara, o llegó por un camino sin guarda) se leía como un
/// código crudo: 'PERMISO_DENEGADO:can_cobrar_pagos'.
String? _motivoPermisoDenegado(String? texto) {
  if (texto == null) return null;
  const acciones = {
    'can_cobrar_pagos': 'cobrar pagos',
    'can_inscribir_clientes': 'inscribir clientes',
    'can_editar_fichas': 'editar fichas',
    'can_vender_suplementos': 'vender suplementos y servicios',
    'can_registrar_gastos': 'registrar gastos',
    'can_gestionar_turnos': 'gestionar turnos',
    'can_record_measurements': 'registrar mediciones',
    'can_generate_pin': 'generar accesos de clientes',
    'can_edit_nutrition': 'editar planes nutricionales',
  };
  for (final entrada in acciones.entries) {
    if (texto.contains('PERMISO_DENEGADO:${entrada.key}')) {
      return 'El dueño te quitó el permiso para ${entrada.value}: '
          'la operación no se aplicó.';
    }
  }
  if (texto.contains('PERMISO_DENEGADO')) {
    return 'El dueño te quitó el permiso para esta operación: '
        'no se aplicó.';
  }
  if (texto.contains('SOLO_ADMIN')) {
    return 'Esta operación solo puede hacerla el dueño: '
        'no se aplicó.';
  }
  if (texto.contains('ENTRENADOR_INACTIVO') ||
      texto.contains('ENTRENADOR_SIN_FILA')) {
    return 'Tu cuenta de entrenador no está activa en el '
        'servidor: la operación no se aplicó.';
  }
  return null;
}

String? motivoRechazo(dynamic resultado, String? errorServidor) {
  final e = errorServidor?.trim();
  final traducido = _motivoPermisoDenegado(e) ??
      _motivoPermisoDenegado(
          resultado is Map ? '${resultado['error'] ?? ''}' : null);
  if (traducido != null) return traducido;
  if (e != null && e.isNotEmpty) return e;
  if (resultado is Map) {
    final m = '${resultado['error'] ?? ''}'.trim();
    if (m.isNotEmpty) return m;
  }
  return null;
}

// ---------------------------------------------------------------------------
// v1.3.5 — Detalle ampliable "Bajados/Subidos" (veredicto de Argón,
// LUZ ÁMBAR 2026-10-16). Persistencia en tabla meta (sin migraciones,
// sin columnas nuevas en ops_queue). Funciones puras para tests.
// ---------------------------------------------------------------------------

/// Incrementa el contador de una tabla en el desglose del pull.
/// Se usa tanto para filas aplicadas (upsert) como para tombstones
/// aplicados (deleteMirror): un pull que solo trajo eliminaciones debe
/// reflejarse en el detalle de Bajados (auditoría 2026-10-16).
void contarEnDetallePull(Map<String, int> porTabla, String tabla) {
  porTabla[tabla] = (porTabla[tabla] ?? 0) + 1;
}

/// Parsea `ultimo_pull_detalle` de vuelta a mapa tabla → filas.
/// Tolerante: JSON inválido o valores raros devuelven mapa vacío.
Map<String, int> parsearDetallePull(String? json) {
  if (json == null || json.isEmpty) return {};
  try {
    final m = jsonDecode(json) as Map<String, dynamic>;
    final out = <String, int>{};
    for (final e in m.entries) {
      final v = (e.value as num?)?.toInt() ?? 0;
      if (v > 0) out[e.key] = v;
    }
    return out;
  } catch (_) {
    return {};
  }
}

// 1.49 (A1-09·a): serializarDetallePull, serializarUuidsPush y
// debeActualizarDetallePull se retiran: ningún código de
// producción los llamaba (las metas ultimo_pull_detalle /
// ultimo_push_op_uuids quedaron jubiladas en la 1.32 y el
// detalle vivo es el del Diario); solo los tests los
// mantenían vivos. parsearDetallePull / parsearUuidsPush SÍ
// viven (los lee lib/ui/cola.dart) y se quedan.

/// Parsea `ultimo_push_op_uuids` de vuelta a lista. Tolerante.
List<String> parsearUuidsPush(String? json) {
  if (json == null || json.isEmpty) return [];
  try {
    final l = jsonDecode(json) as List;
    return [for (final e in l) '$e'];
  } catch (_) {
    return [];
  }
}

/// Extrae el "núcleo" del resultado que guarda el puente: el envelope
/// es {"ok":..., "resultado": {...}} y los ids útiles (cliente_id,
/// suplemento_id, turno_id_canonico…) viven en el mapa interno.
Map<String, dynamic>? nucleoResultado(dynamic res) {
  Map<String, dynamic> comoMapa(Map m) =>
      m.map((k, v) => MapEntry('$k', v));
  if (res is Map<String, dynamic>) {
    final inner = res['resultado'];
    if (inner is Map) return comoMapa(inner);
    return res;
  }
  if (res is Map) {
    final m = comoMapa(res);
    final inner = m['resultado'];
    if (inner is Map) return comoMapa(inner);
    return m;
  }
  return null;
}

/// Extrae un id entero del resultado del servidor (acepta int o
/// string numérico). null si no está.
int? extraerIdDeResultado(dynamic res, String clave) {
  final src = nucleoResultado(res);
  if (src == null) return null;
  final v = src[clave];
  if (v == null) return null;
  return v is int ? v : int.tryParse('$v');
}

/// Analiza el resultado de una op `apertura_turno` para detectar
/// conflicto de turno_id. Lógica pura extraída de
/// [SyncEngine.conflictoTurno]: (ok:true, null, null) = lectura válida
/// sin conflicto; con local+canonico = conflicto a reconciliar.
({bool ok, String? local, String? canonico}) analizarConflictoTurno(
    dynamic res) {
  // 1.48 (F1C-01): triestado REAL (estándar de la casa: null ≠
  // fallo). Antes las cuatro salidas devolvían ok:true y un
  // resultado presente pero malformado sellaba en el llamador el
  // flag irreversible turno_id_reconciliado=1 sin evidencia.
  final src = nucleoResultado(res);
  if (src == null) return (ok: false, local: null, canonico: null);
  if (src['conflicto'] != true) {
    return (ok: true, local: null, canonico: null);
  }
  final canonico = '${src['turno_id_canonico'] ?? ''}';
  final local = '${src['turno_id'] ?? ''}';
  if (canonico.isEmpty || local.isEmpty) {
    // Conflicto declarado sin ids: resultado malformado, no una
    // lectura válida sin conflicto.
    return (ok: false, local: null, canonico: null);
  }
  if (canonico == local) {
    return (ok: true, local: null, canonico: null);
  }
  // Validar que ambos sean UUID antes de devolverlos.
  try {
    Uuid.parse(canonico);
    Uuid.parse(local);
  } catch (_) {
    return (ok: false, local: null, canonico: null);
  }
  return (ok: true, local: local, canonico: canonico);
}

/// Construye la URI del GET en lote (Opción B del Ítem 1): UN solo GET
/// con `op_uuid=in.("u1","u2",...)&select=op_uuid,aplicada,resultado`.
/// Jamás un GET por op.
Uri uriSyncOpsBatch(List<String> uuids, String base) {
  final filtro = 'in.(${uuids.map((u) => '"$u"').join(',')})';
  return Uri.parse('$base/rest/v1/sync_ops').replace(queryParameters: {
    'op_uuid': filtro,
    'select': 'op_uuid,aplicada,resultado',
  });
}

/// 1.34 Campo 2 (P-2): política de coalescencia de las
/// emisiones LIGERAS del motor. Un pull emite una por
/// tabla (~42) y un push una por lote; cada emisión cruza
/// el stream y reconstruye banner, píldora y Centro de
/// Sync en el isolate de UI — el tirón que Jc siente al
/// hacer scroll mientras la sync automática corre. La
/// política: dentro de una ventana de 250 ms solo se
/// aplica la ÚLTIMA ligera (su detalle es el vigente);
/// un cambio de fase siempre se aplica al momento. Clase
/// pura (el llamador pasa su reloj en ms): se prueba sin
/// motor ni BD.
class VentanaEmisionLigera {
  VentanaEmisionLigera([this.ventanaMs = 250]);

  static const Duration ventana = Duration(milliseconds: 250);
  final int ventanaMs;
  int _ultimaMs = -1 << 30;
  SyncPhase? _fase;

  /// ¿Toca aplicar una ligera de [fase] en [ahoraMs]?
  bool toca(int ahoraMs, SyncPhase fase) =>
      fase != _fase || ahoraMs - _ultimaMs >= ventanaMs;

  /// Registra que una ligera de [fase] se aplicó en
  /// [ahoraMs] (abre su ventana).
  void registrar(int ahoraMs, SyncPhase fase) {
    _ultimaMs = ahoraMs;
    _fase = fase;
  }
}

/// 1.34 Campo 2 (P-7, regla de Jc 2026-11-14): ¿la
/// última bajada buena es FRESCA? El gesto de
/// bajar-para-actualizar, si los datos llevan poco sin
/// actualizarse (≤10 min: el ciclo automático corre cada
/// 2 min), se limita a releer lo ya descargado; solo si
/// llevan MUCHO sin actualizarse baja datos frescos
/// primero. Función pura: se prueba sin motor.
bool syncEsFresca(DateTime? ultimaBajadaOk, DateTime ahora,
    {Duration ventana = const Duration(minutes: 10)}) {
  if (ultimaBajadaOk == null) return false;
  final d = ahora.difference(ultimaBajadaOk);
  return !d.isNegative && d <= ventana;
}

/// Resultado detallado de una sincronización por
/// alcance (ver [SyncEngine.sincronizarScopeDetallado]).
typedef ResultadoScopeDetallado = ({
  bool corrio,
  bool error,
  int bajados,
  SyncMotivoNoCorrio? motivo,
  bool cortado,
  bool parcial,
  int fallidas
});

/// 1.37 (137-14, CAMPO-G1): claves de ajustes que un pull
/// NUNCA borra por vacío — los datos para transferir del
/// negocio (las dos tarjetas, el móvil de confirmación y
/// el titular). El servidor las incluye siempre en el
/// estado, con cadena vacía si su `meta` no tuviera valor
/// en ese ciclo, y la app guardaba los ajustes por
/// REEMPLAZO TOTAL: una ventana publicada sin valores
/// dejaba los campos vacíos en el teléfono hasta el
/// próximo pull bueno, sin respaldo local (los precios no
/// lo delatan porque caen a sus defaults; los datos
/// bancarios no tienen fallback, por seguridad).
const clavesAjustesIntocablesPorVacio = <String>[
  'tarjeta_bandec',
  'tarjeta_bpa',
  'movil_confirmacion',
  'titular',
];

bool _valorAjusteVacio(Object? v) =>
    v == null || (v is String && v.trim().isEmpty);

/// 1.37 (137-14, CAMPO-G1): fusión defensiva de los
/// ajustes entrantes con los locales (PURO). Para las
/// claves de [clavesAjustesIntocablesPorVacio]: si el
/// valor entrante viene ausente o vacío y el local tiene
/// valor, se conserva el local — una cadena vacía deja
/// de ser una orden de borrado. El servidor sigue
/// mandando cuando trae valor, y TODAS las demás claves
/// conservan el reemplazo total de siempre.
Map<String, dynamic> fusionarAjustesIntocables(
    Map<String, dynamic> entrantes, Map<String, dynamic> locales) {
  final out = Map<String, dynamic>.from(entrantes);
  for (final clave in clavesAjustesIntocablesPorVacio) {
    if (!_valorAjusteVacio(out[clave])) continue;
    final local = locales[clave];
    if (!_valorAjusteVacio(local)) out[clave] = local;
  }
  return out;
}

/// 1.49 (A1-01·c): cuerpo de la compresión de fotos, apto
/// para `compute` (función de nivel superior, sin estado): la
/// MISMA política de siempre (decode + resize a 1024 px +
/// JPEG 80; ante cualquier fallo, los bytes originales), pero
/// ejecutada en un isolate secundario para no congelar el
/// principal con bitmaps de cámara de varios MB. Los bytes de
/// salida son idénticos a los de la versión síncrona.
Uint8List comprimirFotoEnIsolate(Uint8List bytes) {
  try {
    final dec = img.decodeImage(bytes);
    if (dec == null || dec.width <= 1024) return bytes;
    final chica = img.copyResize(dec, width: 1024);
    return Uint8List.fromList(img.encodeJpg(chica, quality: 80));
  } catch (_) {
    return bytes; // si falla, se intenta con la original
  }
}

class SyncEngine {
  SyncEngine._() {
    // 1.39 (Yunque Y-07): los barridos diferidos de E-2
    // no sobreviven a la sesión que los armó. Al perderse
    // la sesión — cierre deliberado o vencimiento, por
    // cualquier ruta — se cancelan aquí, con el mismo
    // enganche que PermisosEntrenador y AccesoAppCache
    // usan para limpiarse solos al perderla. Sin Supabase
    // inicializado (tests, isolates sin auth) la
    // suscripción no nace y los barridos quedan como
    // hasta ahora (se cancelan por la costura de test).
    try {
      Supabase.instance.client.auth.onAuthStateChange
          .listen((d) {
        if (d.session == null) {
          cancelarBarridosDiferidos();
          // 1.51 (SYNC-OPT-03): la memoria «servidor sin
          // columna tablas_seq» muere con la sesión — un login
          // nuevo no hereda el juicio sobre otro servidor.
          _servidorSinTablasSeq = false;
        }
      });
    } catch (_) {}
  }
  static final SyncEngine instance = SyncEngine._();

  /// Yunque de Sincronización (YS-3): tipos de op que mutan
  /// una fila de `incidencias_local`. Compartido por
  /// [_aplicarEstadoServidor] (desenlace por estados del
  /// servidor) y por [_resolverIncidenciaSiOpMuereLocal]
  /// (desenlace cuando la op muere en el teléfono y jamás
  /// llega al servidor): ambos caminos deben resolver la
  /// fila local de la incidencia, o queda en 'pending'
  /// eterno y congela el cursor del pull (H2 de la revisión
  /// de Argón al Yunque de Sync).
  static const _tiposIncidencia = {
    'incidencia',
    'crear_incidencia',
    'editar_incidencia',
    'cambiar_estado_incidencia',
  };

  final _status = StreamController<SyncStatus>.broadcast();
  Stream<SyncStatus> get statusStream => _status.stream;
  SyncStatus _current = const SyncStatus();

  /// v1.8.0 (bug de campo): último estado calculado por el motor.
  /// El stream es broadcast SIN replay: un suscriptor nuevo (p.ej.
  /// la SyncPill al volver a Home desde una ficha) no recibe nada
  /// hasta el próximo _emit, y su initialData por defecto
  /// (pending=0) pintaba «Al día» junto al badge correcto con las
  /// ops pendientes. La UI usa este getter como initialData para
  /// nacer con el dato real.
  SyncStatus get currentStatus => _current;

  /// v1.8.0: re-emite el estado actual recomputado desde la BD
  /// (pending/lastOk/novedades los recalcula el propio _emit),
  /// conservando la fase y el último error. Lo llama Home tras
  /// refrescar sus contadores desde la BD, para que la píldora y
  /// el badge nunca discrepen tras un refresco. Se lanza sin
  /// await (unawaited), como el resto de emisiones del motor.
  Future<void> reemitirEstado() async {
    // 1.37 (ASYNC-02): la re-emisión pasa por la vía con
    // frescura de [fotoEstado] (foto de <3 s se reutiliza sin
    // tocar la BD ni la red) y, si la foto nueva es
    // sustantivamente idéntica a la vigente, NO se publica
    // (ver _calcularFotoAhora): Home ya no recarga en bucle
    // por re-emisiones idénticas tras cada ciclo.
    await fotoEstado();
  }
  bool _running = false;

  /// 1.28 (M1-A1/R2M1-F1): el ciclo en curso PERDIÓ el lock de
  /// sincronización (el latido de [_conLock] no pudo renovarlo:
  /// otro isolate lo tomó). El ciclo debe DETENERSE en el
  /// próximo punto de control ([_exigirLockVivo]) en vez de
  /// seguir escribiendo como zombi junto al dueño nuevo
  /// (markOp regresando ops aplicadas, watermarks pisados,
  /// contadores RMW mezclados). Lo pone el latido; lo limpia
  /// _conLock al arrancar cada ciclo.
  bool _lockPerdido = false;

  /// 1.37 (137-20, G08-08): generación del latido. Cada
  /// ciclo de [_conLock] la incrementa al arrancar y al
  /// cerrar; un tick en vuelo captura la suya y, tras cada
  /// await, solo escribe `_lockPerdido` si su generación
  /// sigue siendo la del ciclo vivo — `latido.cancel()` no
  /// detiene un tick ya en curso, y sin esta guarda el tick
  /// rezagado de un ciclo cerrado podía marcar perdido el
  /// lock del ciclo SIGUIENTE (que ya lo había limpiado).
  int _genLatido = 0;

  /// Punto de control del ciclo zombi: si el latido detectó
  /// la pérdida del lock, aborta el ciclo en curso lanzando
  /// [_CicloSinLock] (los puntos de entrada la capturan y
  /// cierran SIN sellar éxito: el dueño nuevo ya está
  /// trabajando y el próximo ciclo reintenta lo que falte).
  void _exigirLockVivo() {
    if (_lockPerdido) throw const _CicloSinLock();
  }

  // Cliente protegido (2026-10-26, A4 Argón): se marca cuando en
  // este ciclo se descartó una op por CLIENTE_PROTEGIDO. Se consume
  // al final de cada punto de entrada (run/pull/push/
  // sincronizarScope) con un pull silencioso extra, para pisar el
  // estado optimista local sin esperar al ciclo de 2 minutos.
  bool _pullProtegidoPendiente = false;

  /// 1.51 (SYNC-OPT-02): clave de meta de la bandera DURABLE del
  /// pull protegido. Hasta la 1.50 la bandera era solo RAM: si el
  /// proceso moría entre el armado y el consumo de fin de ciclo,
  /// el remedio se perdía para siempre (el propio catch F1C-20 lo
  /// decía). La meta guarda '1' mientras el remedio siga
  /// pendiente; ausente/vacía = sin pendiente.
  static const _kMetaPullProtegidoPendiente =
      'pull_protegido_pendiente';

  /// 1.51 (SYNC-OPT-02): la rehidratación desde la meta corre
  /// UNA vez por vida del proceso (sin bucle en caliente): la
  /// bandera durable solo puede NACER de un armado, y todo
  /// armado pasa por [_armarPullProtegidoPendiente], que ya
  /// escribe la meta al momento.
  bool _pullProtegidoRehidratado = false;

  /// 1.51 (SYNC-OPT-02): setter ÚNICO de la bandera de pull
  /// protegido. Escribe la meta durable PRIMERO y la RAM
  /// después; si la escritura en meta falla, queda la RAM
  /// (comportamiento de hasta la 1.50) + log, sin abortar el
  /// flujo que armó el remedio.
  Future<void> _armarPullProtegidoPendiente(String origen) async {
    try {
      await _db.setMeta(_kMetaPullProtegidoPendiente, '1');
    } catch (e) {
      AppLog.error('sync', 'pull_protegido_armar_fallo',
          d: '$origen: $e');
    }
    _pullProtegidoPendiente = true;
  }

  /// 1.51 (SYNC-OPT-02): rehidratación monotónica al arranque —
  /// solo PONE la bandera (desde la meta durable), nunca la
  /// quita ni invoca el pull. Triestado de lectura: si leer la
  /// meta FALLA, eso no es «sin pendiente» — no se limpia nada
  /// a ciegas y la bandera de RAM queda como está.
  Future<void> _rehidratarPullProtegidoPendiente() async {
    if (_pullProtegidoRehidratado) return;
    _pullProtegidoRehidratado = true;
    final String? v;
    try {
      v = await _db.getMeta(_kMetaPullProtegidoPendiente);
    } catch (e) {
      AppLog.error('sync', 'pull_protegido_rehidratar_fallo',
          d: '$e');
      return;
    }
    if (v == '1') _pullProtegidoPendiente = true;
  }

  /// 1.51 (SYNC-OPT-02): limpieza de meta+RAM SOLO tras el
  /// éxito del pull protegido (ver [_pullSiProtegidoPendiente]).
  /// Si la limpieza de la meta falla, la siguiente vida
  /// re-ejecuta el pull una vez: es idempotente.
  Future<void> _limpiarPullProtegidoPendiente() async {
    _pullProtegidoPendiente = false;
    try {
      await _db.setMeta(_kMetaPullProtegidoPendiente, '');
    } catch (e) {
      AppLog.error('sync', 'pull_protegido_limpiar_fallo', d: '$e');
    }
  }

  /// 1.23 AT-04: mutaciones sobre un cliente EXISTENTE (su fila
  /// del espejo tiene id > 0): su reflejo optimista NO se deshace
  /// borrando filas temporales (eso solo limpia ids < 0), así que
  /// si la op muere —rechazo del servidor o bump a revisión— el
  /// espejo solo converge con el pull protegido de fin de ciclo.
  /// Fuente única desde 1.32 (H-MUERTE-3): la rama de rechazo de
  /// [_aplicarEstadoServidor] y [_bumpConReversion] comparten
  /// ESTE conjunto; antes el bump no lo consultaba y la edición
  /// falsa quedaba pintada hasta que el servidor tocara la fila
  /// por otro motivo.
  static const Set<String> _tiposMutacionClienteExistente = {
    'pago_mensual',
    'cambiar_estado',
    'editar_cliente',
    'update_cliente_sensible',
    'regalar_mes',
    'regalar_mes_cumpleanos',
    // 1.39 (Argón M4A-03): mutaciones de cliente que faltaban
    // — tipos válidos en el servidor (CHECK vivo de
    // sync_ops.tipo y puente) cuyo rechazo dejaba la pintura
    // optimista sin NINGÚN remedio: ni reversión determinista
    // ni pull protegido.
    'cuenta_casa',
    'set_cliente_protegido',
    'eliminar_cliente',
    'regalar_dias_premio',
  };

  /// 1.39 (Argón M4A-03): subconjunto de
  /// [_tiposMutacionClienteExistente] cuyo rechazo (o muerte
  /// en revisión) exige además la re-descarga FORZADA de
  /// clientes. El pull protegido es un delta por sync_seq y
  /// el manifiesto completo devuelve h=NULL para
  /// sync_clientes (la vista enmascara por rol: no hay hash
  /// de contenido honesto), así que una fila divergente con
  /// el mismo seq es invisible para ambos — sin la
  /// re-descarga desde 0, la divergencia es PERMANENTE
  /// (patrón Missail; el precedente es la restauración de
  /// suplementos de eliminar_suplemento).
  static const Set<String> _tiposMutacionClienteRedescargaForzada = {
    'cuenta_casa',
    'set_cliente_protegido',
    'eliminar_cliente',
    'regalar_dias_premio',
  };

  /// Se llama cuando el servidor rechaza la sesión (401).
  void Function()? onSessionExpired;

  /// v1.5.0 (Bloque G): gancho tras un ciclo push/pull exitoso.
  /// Lo registra main.dart (confirmar conversiones de invitados
  /// cuya op ya subió). Mismo patrón que [onSessionExpired]: el
  /// motor no conoce al consumidor y el gancho jamás bloquea ni
  /// rompe el ciclo (corre en segundo plano, con try/catch).
  Future<void> Function()? onSyncExitoso;

  /// 1.23 (sync en 2º plano, sello de Argón): gancho para
  /// arrancar el Foreground Service que drena la cola con la
  /// app en segundo plano. Lo registra main.dart
  /// (iniciarSubidaFotosForeground). El motor NO importa la
  /// pieza del FGS (evita el ciclo sync ↔ fotos_foreground) y
  /// el gancho decide por su cuenta (primer plano, debounce,
  /// si hay trabajo reclamable). Se invoca al INICIO de push(),
  /// ANTES de _conLock: el isolate de UI puede estar congelado
  /// reteniendo el sync_lock y el FGS no debe esperar a que
  /// expire para existir.
  Future<void> Function()? onArrancarSegundoPlano;

  /// SYNC-1 A-05 (pata c): aviso de éxito pedido DENTRO de
  /// un ciclo que aún no soltó el candado. El gancho
  /// (main.dart: confirmar conversiones + copia automática)
  /// no puede correr dentro: la copia en frío toma el candado
  /// de BD con reintentos de ~15 s contra el ciclo que aún lo
  /// retiene — su propia documentación lo prohíbe. Se anota
  /// y el finally de _conLock lo dispara al soltar, una sola
  /// vez aunque el ciclo lo pida varias.
  bool _avisoExitoPendienteAlSoltar = false;

  void _avisarSyncExitoso() {
    if (_running) {
      _avisoExitoPendienteAlSoltar = true;
      return;
    }
    final g = onSyncExitoso;
    if (g == null) return;
    unawaited(() async {
      try {
        await g();
      } catch (_) {}
    }());
  }

  /// Lo invoca el finally de [_conLock] con el candado YA
  /// liberado y `_running` ya en false.
  void _dispararAvisoExitoPendiente() {
    if (!_avisoExitoPendienteAlSoltar) return;
    _avisoExitoPendienteAlSoltar = false;
    _avisarSyncExitoso();
  }

  final _auth = AuthService();
  final _db = LocalDb.instance;

  /// Yunque B (YB-SYNC-03): resultado de la pasada de
  /// incidencias de la ÚLTIMA llamada a `_doPull` en esta
  /// instancia. `run()` lo lee fresco tras cada intento: si
  /// la pasada falló, la corrida NO se sella completa aunque
  /// el watermark haya alcanzado al servidor.
  bool _incidenciasOkUltimaPasada = true;
  String? _errorIncidenciasUltimaPasada;

  /// Auditoría Definitiva (A-2): ops que el ÚLTIMO `_doPush`
  /// intentó subir y no logró (golpeadas con bump en
  /// `_uploadOps`/`_uploadUnaPorUna`; el contador se suma en
  /// `_bumpConReversion`, el único embudo de esos fallos, y se
  /// reinicia al entrar en `_doPush`). El defecto: `_uploadOps`
  /// traga los fallos del POST con bumps y `_doPush` retorna
  /// NORMAL, así que `run()` creía «pushOk» y, si el pull
  /// completaba, sellaba «sincronizado» y borraba
  /// `last_sync_error` con cobros sin subir. Un push limpio es
  /// un push con CERO ops golpeadas en ESTA corrida (las que
  /// esperan su backoff o su ventana de Deshacer no fueron
  /// intentadas y no ensucian el veredicto).
  int _fallosUltimoPush = 0;

  /// 1.32 (O2F2S, adjudicación F-13): corte del último
  /// `_uploadUnaPorUna` — 'auth' si una op salió bumpAuth,
  /// 'transporte' si el fallo fue de red/timeout, null si
  /// el sub-lote corrió entero. Lo lee `_uploadOps` para
  /// abortar el push (la firma `Future<int>` de
  /// `_uploadUnaPorUna` es contrato M1-4 y no cambia).
  String? _corteUnaPorUna;

  /// 1.32 (IMP-23): el veredicto que el último `_doPush`
  /// PUBLICÓ al cerrar (ver [VeredictoPush]). Nace limpio,
  /// como nacía el contador: antes del primer push no hay
  /// nada que haya fallado.
  VeredictoPush _veredictoUltimoPush = const VeredictoPush(fallos: 0);

  /// ¿El último `_doPush` terminó sin una sola op golpeada?
  /// Lee el veredicto PUBLICADO al cierre, no el acumulador.
  bool get _ultimoPushLimpio => _veredictoUltimoPush.limpio;

  // ── 1.32 (Oleada 2 Fase 2, M1): estado del DIARIO de la
  // corrida en curso en ESTE isolate. Lo abre y lo cierra
  // `_conLock` (el embudo de los 4 puntos de entrada); las
  // fases anotan y los puntos de entrada fijan el veredicto
  // provisional con `_diarioVeredicto`. Todo el diario es
  // tolerante a fallos (M1-R5): si registrar falla, la sync
  // sigue y el hueco se declara, jamás se inventa.
  String? _diarioCorridaId;
  Stopwatch? _diarioCronometro;
  String? _diarioTipoProv;
  String? _diarioOrigenProv;
  String? _diarioEstadoProv;
  String? _diarioMotivoProv;
  String? _diarioErrorProv;
  int _diarioSubidosProv = 0;
  int _diarioBajadosProv = 0;
  final Map<String, AcumTablaDiario> _diarioTablas = {};
  final List<String> _diarioUuidsPush = [];
  int _diarioFotosSubidas = 0;
  int _diarioFotosFallidas = 0;
  int _diarioComprobantes = 0;

  /// 1.32 (Escalón 5, M5 lado app): emisor de la huella del
  /// dispositivo en `public.sync_dispositivos`. Su transporte
  /// es el `_postAuth` del motor con el timeout duro de 12 s de
  /// la pieza; el emisor traga TODO error (la tabla puede no
  /// existir aún: la crea la fase de servidor) y jamás bloquea
  /// el cierre de la corrida — se invoca con `unawaited`.
  late final HuellaSync _huella = HuellaSync(
    transporte: (url, headers, cuerpo) async {
      final r = await _postAuth(url,
          headers: headers,
          body: cuerpo,
          timeout: const Duration(seconds: 12));
      return r.statusCode;
    },
  );

  /// 1.32 (O2F2S, Pieza 4 — cierre del agujero del sello
  /// falso de la incidencia Duany; forma adjudicada por
  /// Argón, F-1/F-2): el server_seq CONFIRMADO EN ESTA
  /// CORRIDA, tal como lo devolvió `_download` en su valor
  /// de retorno (capturado FUERA del catch de `sync_estado`:
  /// si esa lectura falla, queda null y la corrida NO puede
  /// sellarse completa — el gemelo del agujero era juzgar
  /// con la meta vieja). Sin esto, `run()` comparaba la meta
  /// (0 en una instalación limpia) contra el watermark (0) y
  /// sellaba «al día» un teléfono vacío con la sesión muerta.
  int? _serverSeqConfirmadoEnCorrida;

  /// 1.51 (SYNC-OPT-03): memoria en RAM de «este servidor no
  /// tiene la columna tablas_seq» — tras el primer 400 que la
  /// nombra, la confirmación ligera va directa al select ligero
  /// y no paga el GET condenado en cada confirmación. Se
  /// olvida al perderse la sesión (el listener de auth del
  /// constructor): un login nuevo puede ser contra otro
  /// servidor.
  bool _servidorSinTablasSeq = false;

  /// 1.51 (SYNC-OPT-11): el mapa `tablas_seq` DE ESTA corrida
  /// (operación externa en curso). [_mapaLeidoEnCorrida]
  /// distingue «nadie lo leyó aún» de «leído y resultó nulo»:
  /// sin esa distinción, un mapa nulo se re-leería en cada
  /// decisión de la misma operación. Se resetea al inicio de
  /// cada operación externa (_doPull, sincronizarScope,
  /// _doPullConfirmacion) y lo puebla quien primero lo lea
  /// (_download vía [_mapaDeLaCorrida], la lectura fusionada
  /// de la confirmación, o la propia compuerta).
  ({Map<String, int> mapa, int? adminSeqMax})? _mapaTablasSeqCorrida;
  bool _mapaLeidoEnCorrida = false;

  void _resetMapaCorrida() {
    _mapaTablasSeqCorrida = null;
    _mapaLeidoEnCorrida = false;
  }

  /// 1.51 (SYNC-OPT-11): el mapa de la corrida — si nadie lo
  /// leyó en esta operación, se lee UNA vez (1 GET contra los
  /// 4 que ahorra la compuerta). SessionExpired propaga (la
  /// lee [_leerMapaTablasSeq], A1-18·a): no se disfraza de
  /// «sin mapa».
  Future<({Map<String, int> mapa, int? adminSeqMax})?>
      _mapaDeLaCorrida() async {
    if (_mapaLeidoEnCorrida) return _mapaTablasSeqCorrida;
    final lectura = await _leerMapaTablasSeq();
    _mapaTablasSeqCorrida = lectura;
    _mapaLeidoEnCorrida = true;
    return lectura;
  }

  /// 1.51 (SYNC-OPT-11): la decisión ÚNICA de bajar las
  /// incidencias, extraída de la compuerta de la confirmación
  /// ligera. Semántica OR: si ALGUNA de las 4 claves se movió
  /// (su seq del mapa supera el watermark local), bajan las 4
  /// en el orden FK de siempre. La granularidad por sub-tabla
  /// queda RECHAZADA: sin prueba de que una sub-bajada nunca
  /// deje huérfanos locales, sería una optimización nueva
  /// disfrazada de extensión. Guardas: mapa null o clave
  /// AUSENTE → bajan las 4 (el comportamiento sin compuerta
  /// de hoy es el respaldo: ante la duda, bajar).
  Future<bool> _debenBajarIncidencias(Map<String, int>? mapa) async {
    if (mapa == null) return true;
    const pares = [
      ('sync_incidencias_tipos', 'incidencias_tipos'),
      ('sync_incidencias', 'incidencias'),
      ('sync_incidencias_comentarios', 'incidencias_comentarios'),
      ('sync_incidencias_fotos', 'incidencias_fotos'),
    ];
    for (final (claveSup, tablaLocal) in pares) {
      final enMapa = mapa[claveSup];
      if (enMapa == null) return true;
      if (enMapa > await _db.getWatermarkTabla(tablaLocal)) {
        return true;
      }
    }
    return false;
  }

  /// 1.32 (O2F2S, Pieza 4): la bajada de esta corrida abortó
  /// en la guarda de JWT (sesión presente pero no vigente, o
  /// ausente). Es un estado DISTINGUIBLE del «no había
  /// novedades»: los puntos de entrada lo traducen al error
  /// visible de sesión, nunca a éxito vacío.
  bool _sinSesionEnCorrida = false;

  /// 1.45 (Avisos P-6): la bajada en curso es la LIGERA de
  /// fondo (solo tablas vigiladas). La pone pullLigeroAvisos()
  /// dentro del candado y la lee _download para su
  /// elegibilidad: es la única vía con tablasFiltro que puede
  /// contar y emitir avisos entre apps.
  bool _avisosViaLigera = false;

  /// Mensaje único del error de sesión de la Pieza 4: lo
  /// comparten el sello de `run()`, el resultado de `pull()`
  /// y el diario, para que el teléfono diga lo mismo en
  /// todas partes.
  static const String mensajeSesionInvalida =
      'La sesión no es válida: cierra sesión y entra de nuevo.';

  /// Costura de test (IMP-23): el veredicto publicado por el
  /// último cierre de push.
  VeredictoPush get veredictoUltimoPushParaTest => _veredictoUltimoPush;

  /// v1.2.9+43: cliente HTTP singleton para reutilizar conexiones TCP/TLS
  /// (Keep-Alive). Evita el handshake de 800ms-2s por cada petición.
  static final _httpClient = http.Client();

  /// v1.3.4 Ítem 4 (Argón): tamaño de lote adaptativo del push.
  /// Vive en memoria durante la sesión (no persiste).
  final _loteAdaptativo = LoteAdaptativo();

  /// FOTO-IMPL-2: última velocidad medida SOLO en PATCH
  /// (bytes/segundo) de una subida TUS de foto; alimenta el
  /// tamaño inicial de la escalera de chunk de la siguiente
  /// subida. En memoria: sin medición (arranque) la escalera
  /// nace en el techo de 128 KB.
  double? _ultimaVelocidadPatchBytesSeg;

  /// 1.39 (Fluidez E-2, adjudicación Neon F-G1): barridos de
  /// confirmación DIFERIDOS tras un push limpio. El barrido
  /// inmediato del Paso 3 corre ~0 s tras el POST y el puente
  /// aplica en su propia cadencia (sleep 55): en el caso limpio
  /// solo puede ver las ops «en vuelo». Dos barridos a 25 s y
  /// 65 s (coalescidos: cada push limpio re-arma) confirman al
  /// emisor sin esperar al pull de 2 min. Son una optimización,
  /// no un mecanismo de corrección: si el proceso muere antes,
  /// el pull/run de siempre barre las 'enviada' que queden.
  Timer? _timerBarridoDiferido1;
  Timer? _timerBarridoDiferido2;
  // G41 (AUD-CONFIRMACIONES A4): temporizadores de los
  // REARMES acotados de la cadena de confirmación (etapas
  // 3 y 4): solo nacen si tras la etapa anterior aún
  // quedan ops 'enviada' en vuelo.
  Timer? _timerBarridoDiferido3;
  Timer? _timerBarridoDiferido4;

  /// G41 (AUD-CONFIRMACIONES A1): temporizador de
  /// vencimiento de retención/backoff — el único gatillo
  /// que recoge una op retenida AL VENCER, sin depender de
  /// gestos ajenos (salir del recibo, el ciclo de 2 min,
  /// volver a primer plano). Se (re)arma desde el encolado
  /// del cobro y al cierre de cada push(); coalescido: un
  /// solo temporizador vivo, siempre para el vencimiento
  /// más próximo.
  Timer? _timerEmpujeRetencion;
  // SYNC-1 B-03: temporizadores del sondeo diferido de
  // confirmación de fotos (los de FOTO-IMPL-3, antes
  // síncronos dentro de _doPush).
  Timer? _timerSondeoFoto1;
  Timer? _timerSondeoFoto2;

  /// N141-04-01: generación de la familia de barridos y
  /// empuje diferidos (la cadena A4 y el temporizador
  /// A1). cancelarBarridosDiferidos() la incrementa: un
  /// rearme cuyo barrido estaba EN VUELO durante la
  /// cancelación (la red no se puede cancelar) detecta
  /// el cambio tras su await y no rearma — sin esta
  /// guarda, la cadena resucitaba tras la pérdida de
  /// sesión y, con otro usuario ya dentro, consultaba
  /// las 'enviada' de la sesión anterior con su token
  /// (el caso extremo de Y-07). Es el patrón de
  /// _genLatido aplicado a los diferidos.
  int _genBarridos = 0;

  /// Duraciones de los barridos diferidos de E-2 (adjudicación:
  /// dos barridos, 25 s y 65 s — con el puente actual, uno solo
  /// a 12–15 s caería antes de que el puente despierte en la
  /// mayoría de los cobros aislados).
  static const duracionBarridoDiferido1 = Duration(seconds: 25);
  static const duracionBarridoDiferido2 = Duration(seconds: 65);

  /// G41 (AUD-CONFIRMACIONES A4): instantes ABSOLUTOS
  /// (desde el armado) de los dos rearmes acotados de la
  /// cadena de confirmación: S3 queda acotado por
  /// temporizadores propios sin esperar al ciclo de
  /// bajada. Contra lo medido el 2026-11-30, el rearme de
  /// +150 s cubre el máximo del puente en horario de gym
  /// (78,4 s) con margen; el de +300 s es el último, y la
  /// cadena se detiene ahí (tope: 2 rearmes).
  static const duracionBarridoDiferido3 = Duration(seconds: 150);
  static const duracionBarridoDiferido4 = Duration(seconds: 300);

  /// FOTO-IMPL-3: esperas del sondeo corto de confirmación de
  /// las ops de foto tras el segundo _uploadOps (2 comprobaciones
  /// dentro de los 2–5 s siguientes a la subida de la op).
  static const duracionSondeoFoto1 = Duration(seconds: 2);
  static const duracionSondeoFoto2 = Duration(seconds: 3);

  /// 1.39 (Fluidez E-3, adjudicación Neon F-G2): un push en
  /// segundo plano que rebota contra el candado ya no se
  /// pierde. Si el candado es de ESTE isolate, la bandera se
  /// consume al soltarlo (finally de [_conLock]) y el push se
  /// re-dispara a los 200 ms como corrida independiente; si es
  /// de OTRO isolate (WorkManager/FGS), un único temporizador
  /// de 20 s reintenta hasta 3 veces, y solo si hay ops
  /// reclamables de verdad.
  bool _pushPendienteTrasLock = false;
  Timer? _timerReintentoLockExterno;
  int _intentosReintentoLockExterno = 0;

  /// Cadencia y tope del reintento cross-isolate de E-3.
  static const duracionReintentoLockExterno = Duration(seconds: 20);
  static const maxIntentosReintentoLockExterno = 3;

  /// v1.3.4 Ítem 1 (Argón): ¿existe el RPC
  /// `op_aplicada_con_resultado_batch`? null = aún no probado; en 404 se
  /// fija a false y se usa el GET en lote directamente (Opción B).
  bool? _rpcConResultadoOk;

  /// v1.2.9+43: timeout adaptativo basado en el tamaño del payload.
  /// Asume throughput mínimo de 2 KB/s (conexión lenta de Cuba).
  /// Rango: 20s mínimo, 120s máximo.
  Duration _timeoutPara(int bytes) {
    const base = Duration(seconds: 20);
    const throughputMinimo = 2048; // 2 KB/s
    final extra = Duration(seconds: (bytes / throughputMinimo).ceil());
    final total = base + extra;
    const maximo = Duration(seconds: 120);
    return total > maximo ? maximo : total;
  }

  String get _base => AppConfig.supabaseUrl;

  /// 1.28 (M1-C3): nombre amigable público para las
  /// pantallas de salud/diagnóstico (misma tabla que usa
  /// el progreso de la descarga).
  static String nombreAmigableTabla(String tabla) =>
      _nombreAmigable(tabla);

  /// Nombre amigable de cada tabla espejo para los mensajes de progreso.
  static String _nombreAmigable(String tabla) {
    switch (tabla) {
      case 'pagos_diarios':
        return 'pagos del día';
      case 'clientes':
        return 'clientes';
      case 'pagos':
        return 'pagos';
      case 'gastos':
        return 'gastos';
      case 'suplementos':
        return 'suplementos';
      case 'ventas_suplementos':
        return 'ventas de suplementos';
      case 'gympedia_articulos':
        return 'GymPedia';
      case 'guia_fichas':
        return 'Guía';
      case 'guia_equipos':
        return 'Equipos de la Guía';
      case 'reservas':
        return 'reservas';
      default:
        return tabla.replaceAll('_', ' ');
    }
  }

  /// Petición autenticada con reintento tras refrescar el token.
  ///
  /// Ante un HTTP 401 se intenta `refreshSession()` UNA vez y se reintenta
  /// la petición con el token nuevo; solo si el refresh funciona pero el
  /// reintento sigue dando 401 se declara la sesión vencida. Si el
  /// refresh falla (p. ej. sin internet), se devuelve la respuesta
  /// original: un fallo de red nunca expulsa al login.
  /// SYNC-1 B-06 (pata 2): TODA petición autenticada del
  /// motor pasa por aquí y deja constancia de línea en
  /// [_enLineaUltimaPeticion]: cualquier respuesta HTTP (del
  /// estado que sea) prueba que el servidor respondió; solo
  /// la excepción de transporte prueba corte. SessionExpired
  /// nace de un 401 RECIBIDO: es línea, no corte.
  /// G-INT-09: la versión anterior anotaba
  /// `e is SessionExpired` ante CUALQUIER excepción — un
  /// error de programación o de formato dentro de la
  /// clausura marcaba «sin conexión» sin serlo. Ahora el
  /// memo solo se mueve con evidencia: SessionExpired →
  /// línea; excepción de transporte → corte; el resto no
  /// dice nada de la red y el memo queda como estaba.
  Future<http.Response> _reqAuth(
      Future<http.Response> Function(String token) hacer) async {
    try {
      final r = await _reqAuthInterno(hacer);
      _anotarEnLinea(true);
      return r;
    } catch (e) {
      if (e is SessionExpired) {
        _anotarEnLinea(true);
      } else if (esExcepcionDeTransporte(e)) {
        _anotarEnLinea(false);
      }
      rethrow;
    }
  }

  Future<http.Response> _reqAuthInterno(
      Future<http.Response> Function(String token) hacer) async {
    final tokenInicial = _auth.session?.accessToken ?? '';
    var r = await hacer(tokenInicial);
    if (r.statusCode != 401) return r;
    // 1.35 (campo 1.34 nº 7): el refresco va por el pipeline
    // de sesión (AuthService.tokenTras401): serializado,
    // adopción de la persistida primero y sin re-presentar
    // a ciegas el mismo token tras un corte (C3-1
    // endurecido; el timeout de 20 s vive ahora en el
    // pipeline). Y en un isolate de fondo el pipeline NUNCA
    // refresca: devuelve null y aquí se conserva la
    // respuesta original — la corrida se difiere, como ante
    // un refresco sin red. Antes este método llamaba a
    // refreshSession() directamente y un isolate de fondo
    // podía ROTAR el token compartido a espaldas del
    // principal: la guerra de rotación del campo nº 7.
    final nuevo = await _auth.tokenTras401(tokenInicial);
    if (nuevo == null || nuevo.isEmpty) {
      return r; // sin refresco posible: no es vencimiento real
    }
    // Yunque 2.34 (A-2): el REINTENTO va FUERA del try. Dentro,
    // su propio timeout caía en el catch y se devolvía el 401
    // original disfrazado: un corte de transporte se leía como
    // sesión muerta (el bucle TUS lo convertía en
    // SessionExpired). Fuera, el timeout del reintento se
    // propaga como el de la primera petición.
    r = await hacer(nuevo);
    if (r.statusCode == 401) throw SessionExpired();
    return r;
  }

  Future<http.Response> _getAuth(Uri url,
          {Duration timeout = const Duration(seconds: 30),
          Map<String, String>? headers}) =>
      _reqAuth((t) => _httpClient.get(url, headers: {
            'apikey': AppConfig.anonKey,
            'Authorization': 'Bearer $t',
            'Accept-Encoding': 'gzip',
            ...?headers,
          }).timeout(timeout));

  Future<http.Response> _postAuth(Uri url,
          {Map<String, String>? headers,
          Object? body,
          Duration timeout = const Duration(seconds: 60)}) =>
      _reqAuth((t) => _httpClient
          .post(url,
              headers: {
                'apikey': AppConfig.anonKey,
                'Authorization': 'Bearer $t',
                'Accept-Encoding': 'gzip',
                ...?headers,
              },
              body: body)
          .timeout(timeout));

  Future<http.Response> _headAuth(Uri url,
          {Duration timeout = const Duration(seconds: 30)}) =>
      _reqAuth((t) => _httpClient.head(url, headers: {
            'apikey': AppConfig.anonKey,
            'Authorization': 'Bearer $t',
            'Tus-Resumable': '1.0.0',
          }).timeout(timeout));

  Future<http.Response> _patchAuth(Uri url,
          {required Map<String, String> headers,
          Object? body,
          Duration timeout = const Duration(seconds: 120)}) =>
      _reqAuth((t) => _httpClient
          .patch(url,
              headers: {
                'apikey': AppConfig.anonKey,
                'Authorization': 'Bearer $t',
                ...headers,
              },
              body: body)
          .timeout(timeout));

  /// Número de secuencia de emisiones: la emisión completa
  /// (no ligera) hace varios awaits antes de tocar el estado
  /// y dos emisiones solapadas podían aplicar FUERA DE ORDEN
  /// (1.28, M1-A7/R2M1-F5): la más vieja, al terminar tarde,
  /// pintaba sobre la nueva. Cada emisión toma un número al
  /// nacer; al aplicar, si ya se aplicó una MÁS NUEVA, esta
  /// se descarta.
  int _emitSeq = 0;
  int _emitAplicada = 0;

  /// 1.34 Campo 2 (P-2): ventana de coalescencia de las
  /// emisiones ligeras (ver [VentanaEmisionLigera]).
  final _ventanaLigera = VentanaEmisionLigera();
  final Stopwatch _relojEmision = Stopwatch()..start();
  Timer? _timerLigera;
  ({
    SyncPhase phase,
    ErrorSync? error,
    double? progreso,
    String? detalle,
    String? resumen,
    int seq
  })? _ligeraRetenida;

  /// ¿Toca aplicar una emisión ligera ya, o se retiene
  /// dentro de la ventana de coalescencia?
  bool _tocaAplicarLigera(SyncPhase phase) =>
      _ventanaLigera.toca(_relojEmision.elapsedMilliseconds, phase);

  /// Descarta la ligera retenida (una emisión más nueva —
  /// completa o ligera inmediata — la supersede).
  void _descartarLigeraRetenida() {
    _ligeraRetenida = null;
    _timerLigera?.cancel();
    _timerLigera = null;
  }

  /// Suelta la ligera retenida al cerrar su ventana. Si
  /// una emisión completa más nueva ya se aplicó, la
  /// retenida nace vieja y se descarta (guarda de orden).
  void _soltarLigeraRetenida() {
    _timerLigera = null;
    final r = _ligeraRetenida;
    _ligeraRetenida = null;
    if (r == null || r.seq < _emitAplicada) return;
    _aplicarLigera(r.phase,
        error: r.error,
        progreso: r.progreso,
        detalle: r.detalle,
        resumen: r.resumen,
        seqEmision: r.seq);
  }

  /// El cuerpo de la emisión ligera (antes inline en
  /// [_emit]): aplica la foto heredada y la publica.
  void _aplicarLigera(SyncPhase phase,
    {ErrorSync? error,
    double? progreso,
    String? detalle,
    String? resumen,
    required int seqEmision}) {
    _ventanaLigera.registrar(
      _relojEmision.elapsedMilliseconds, phase);
    final resL = resumen ?? _current.ultimoResumen;
    final resHoraL =
        resumen != null ? ahoraHabana() : _current.ultimoResumenHora;
    // 1.49 (A1-06·a): la copia a mano de ~25 campos queda
    // sustituida por copyWith: solo se nombran los campos que
    // la ligera SÍ cambia (fase, error, progreso, detalle y el
    // resumen con su hora); el resto se hereda por construcción.
    _current = _current.copyWith(
        phase: phase,
        lastError: error,
        progreso: progreso,
        detalle: detalle,
        ultimoResumen: resL,
        ultimoResumenHora: resHoraL);
    _emitAplicada = seqEmision;
    _status.add(_current);
  }

  /// [ligero] (auditoría 1.21 A-10): emisión de solo progreso —
  /// reutiliza los valores ya calculados de [_current] sin
  /// rehacer el conteo de pendientes, el mínimo de watermarks
  /// (~100 lecturas de meta) ni la resolución DNS. El recálculo
  /// completo queda para el inicio/fin de ciclo y reemitirEstado.
  ///
  /// 1.34 Campo 2 (P-2): las ligeras pasan por la VENTANA de
  /// coalescencia — un pull emite ~42 (una por tabla) y cada
  /// una reconstruía banner, píldora y Centro de Sync en el
  /// isolate de UI, compitiendo con el scroll. Dentro de la
  /// ventana solo se conserva la ÚLTIMA (su detalle es el
  /// vigente) y se aplica al cerrarse; un cambio de fase se
  /// aplica al momento. Las completas nunca se retienen y
  /// descartan la ligera retenida.
  void _emit(SyncPhase phase,
      {ErrorSync? error,
      double? progreso,
      String? detalle,
      String? resumen,
      bool ligero = false}) async {
    final seqEmision = ++_emitSeq;
    if (ligero) {
      if (!_tocaAplicarLigera(phase)) {
        _ligeraRetenida = (
          phase: phase,
          error: error,
          progreso: progreso,
          detalle: detalle,
          resumen: resumen,
          seq: seqEmision
        );
        _timerLigera ??=
            Timer(VentanaEmisionLigera.ventana, _soltarLigeraRetenida);
        return;
      }
      _descartarLigeraRetenida();
      _aplicarLigera(phase,
          error: error,
          progreso: progreso,
          detalle: detalle,
          resumen: resumen,
          seqEmision: seqEmision);
      return;
    }
    _descartarLigeraRetenida();
    // 1.48 (F1C-03): _emit es async void y las dos primeras
    // lecturas de _construirFoto iban sin protección: una BD
    // cerrada/bloqueada escapaba como error de zona no manejado
    // y la foto quedaba vieja sin rastro. Se traga con log, como
    // hace fotoEstado().
    SyncStatus? foto;
    try {
      foto = await _construirFoto(phase,
          error: error,
          progreso: progreso,
          detalle: detalle,
          resumen: resumen,
          seqEmision: seqEmision);
    } catch (e) {
      AppLog.error('sync', 'emit_foto_fallo', d: '$e');
      return;
    }
    if (foto == null) return;
    // 1.37 (ASYNC-02): guarda de emisión — una foto completa
    // sustantivamente idéntica a la vigente actualiza el
    // sello local pero NO se publica en el stream: publicar
    // era lo que mantenía vivo el lazo Home↔motor.
    final identica = fotoSyncSustantivamenteIgual(_current, foto);
    _current = foto;
    if (!identica) _status.add(_current);
  }

  /// Yunque B (YB-SYNC-02): el atasco «sin verificar»
  /// persistido por el pull (`wm_sinverificar_<tabla>`), si
  /// lo hay en alguna tabla del rol: tabla interna, nombre
  /// amigable, menor sync_seq fallido y nº de filas. Es la
  /// lectura que comparten la foto de estado, el veredicto
  /// de la corrida y la pantalla de Sincronización — el
  /// atasco tiene el mismo nombre en todas partes.
  Future<({String? tabla, String? nombre, int? seq, int filas})>
      atascoSinVerificar() async {
    try {
      // Yunque de cambios 1.31 (M2): el rastro se persiste para
      // TODA tabla del pull (tablasEspejo activas del rol);
      // escanear solo las de watermark dejaba fuera 5 espejos
      // (cliente_mediciones, gympedia_solicitudes,
      // permisos_bandeja, espejo_gympedia_borradores,
      // cliente_congelaciones): su atasco existía en la meta
      // pero ninguna superficie lo nombraba.
      final tablas = tablasEspejoActivasParaRol(_esAdminSeguro);
      // 1.49 (A1-01·a): las metas wm_sinverificar_* se leen en
      // UNA consulta por prefijo (metasValoresConPrefijo), no
      // una por tabla: el orden de recorrido y la primera
      // tabla con atasco que se devuelve son los mismos.
      final sinVerificar =
          await _db.metasValoresConPrefijo('wm_sinverificar_');
      for (final t in tablas) {
        final v = sinVerificar['wm_sinverificar_$t'];
        if (v == null || v.isEmpty) continue;
        int? seq;
        var filas = 0;
        for (final parte in v.split(' ')) {
          if (parte.startsWith('seq=')) {
            seq = int.tryParse(parte.substring(4));
          } else if (parte.startsWith('filas=')) {
            filas = int.tryParse(parte.substring(6)) ?? 0;
          }
        }
        return (
          tabla: t,
          nombre: nombreAmigableTabla(t),
          seq: seq,
          filas: filas
        );
      }
    } catch (_) {}
    return (tabla: null, nombre: null, seq: null, filas: 0);
  }

  /// 1.28 (M1-B5): construye la FOTO completa del estado
  /// (pendientes, última sync buena, novedades por watermark,
  /// línea, guardado/sincronizado) y la sella con
  /// [SyncStatus.calculadoEn] + los watermark/seq observados.
  /// Devuelve null si la emisión [seqEmision] quedó superada
  /// por una más nueva mientras calculaba (guarda A7): el
  /// llamador no aplica nada. Es el ÚNICO constructor de
  /// fotos completas: lo usan [_emit] y [fotoEstado], para
  /// que banner, Diagnóstico y Salud vean la MISMA foto en
  /// vez de recalcular cada uno por su cuenta.
  Future<SyncStatus?> _construirFoto(SyncPhase phase,
      {ErrorSync? error,
      double? progreso,
      String? detalle,
      String? resumen,
      required int seqEmision}) async {
    final pending = await _db.countPendingOps();
    // 1.36 (136-142): la foto cuenta TAMBIÉN el trabajo
    // fuera de la cola de subida; si el conteo falla, la
    // foto queda «sin leer» en esa pieza (jamás un 0 fingido
    // que componga un «al día»).
    var fueraColaObs = 0;
    var fueraColaSinLeerObs = false;
    var fueraColaFallosObs = 0;
    var fueraColaRutinariosObs = 0;
    try {
      final conteoObs = await _db.conteoTrabajoFueraCola();
      fueraColaObs = conteoObs.total;
      fueraColaFallosObs = conteoObs.fallos;
      fueraColaRutinariosObs = conteoObs.pendientesRutinarios;
    } catch (_) {
      fueraColaSinLeerObs = true;
    }
    final lastOk = await _ultimaOk();
    // v1.0.15: detectar si el servidor tiene cambios sin bajar.
    // SYNC-12 (1.35): si la lectura falla, la novedad queda
    // null («sin verificar») vía la costura pura — jamás el
    // false fingido de antes.
    bool? novedades;
    int wmObs = 0;
    int ssObs = 0;
    // Yunque B (YB-SYNC-01/02): nombres de la tabla que
    // retiene el mínimo y de la atascada sin verificar.
    String? atrasadaObs;
    String? sinVerificarObs;
    try {
      // v1.4.4: el cartel excluye 'borrados' del mínimo. El cursor
      // de tumbas solo avanza hasta la última tumba bajada y desde
      // el fix v1.3.5 ya no salta a server_seq; como server_seq
      // avanza con CUALQUIER cambio (una foto, un ajuste), el
      // mínimo con borrados quedaba por debajo para siempre y el
      // cartel «Hay cambios nuevos» no se apagaba nunca, aunque la
      // pantalla de Sincronización dijera «Todo al día».
      // H-08: el mínimo se mide sobre las tablas del rol (las
      // prohibidas del entrenador no lo bloquean para siempre).
      // Yunque B (YB-SYNC-01): se lee la tabla que realiza el
      // mínimo, no solo el número (mismo cálculo: delega).
      final minR = await _db.tablaMasAtrasada(
          excluir: {'borrados'}, esAdmin: _esAdminSeguro);
      final wm = minR.wm;
      final ss = int.tryParse(await _db.getMeta('server_seq') ?? '0') ?? 0;
      wmObs = wm;
      ssObs = ss;
      novedades = hayNovedadesDeFoto(
          lecturaOk: true, watermarkMinimo: wm, serverSeq: ss);
      if (novedades == true && minR.tabla != null) {
        atrasadaObs = nombreAmigableTabla(minR.tabla!);
      }
      sinVerificarObs = (await atascoSinVerificar()).nombre;
    } catch (_) {}
    // v1.0.17: conservar el último resumen salvo que se pase uno nuevo
    final res = resumen ?? _current.ultimoResumen;
    final resHora =
        resumen != null ? ahoraHabana() : _current.ultimoResumenHora;
    // v1.2.5 (D11/D12): 3 dimensiones + marcas de guardado/sincronizado.
    // SYNC-12 (1.35): si la comprobación de línea lanza, la
    // línea queda null («sin verificar»), no un true fingido.
    bool? enLinea;
    try {
      // SYNC-1 B-06 (pata 2): la evidencia de la última
      // petición manda; el lookup solo se paga una vez.
      enLinea = await _enLineaParaFoto();
    } catch (_) {}
    DateTime? guardado;
    DateTime? sincronizado;
    DateTime? bajadaReal;
    try {
      final g = await _db.getMeta('ultimo_guardado_local');
      if (g != null) guardado = DateTime.tryParse(g);
      final s = await _db.getMeta('ultimo_sincronizado');
      if (s != null) sincronizado = DateTime.tryParse(s);
      // 1.39 (GS-10 pata 1): la frescura real de bajada,
      // con el criterio único de ultimaBajadaReal().
      // 1.49 (A1-02·a): con el lastOk ya leído por esta foto.
      bajadaReal = await _ultimaBajadaRealDesde(lastOk);
    } catch (_) {}
    // 1.33 (coherencia de sync, §7.4): la foto incorpora el
    // error de corrida PERSISTIDO (registro 1.33 o, en su
    // defecto, el semáforo de bajada `wm_err_` vigente):
    // la píldora deja de poder nacer verde sobre una última
    // corrida fallida de verdad.
    String? avisoCortoObs;
    DateTime? avisoTsObs;
    // SYNC-1 B-06 (pata 3): el código viaja con la frase
    // para que el consumidor distinga una parada por
    // presupuesto (ámbar) de un fallo (rojo).
    String? avisoCodigoObs;
    try {
      final codPersistido = await _db.getMeta('last_sync_error');
      if (codPersistido != null && codPersistido.isNotEmpty) {
        if (esCodigoErrorSync(codPersistido)) {
          avisoCodigoObs = codPersistido;
          final piernaPersistida =
              await _db.getMeta('last_sync_error_pierna') ?? '';
          avisoCortoObs = textoCortoErrorCorrida(
              codigo: codPersistido, pierna: piernaPersistida);
        } else {
          // Legado pre-1.33: un mensaje humano sin código;
          // hay error vigente aunque no se sepa su pierna.
          avisoCortoObs = 'Falló la sincronización';
        }
        final tsIso = await _db.getMeta('last_sync_error_ts');
        if (tsIso != null) avisoTsObs = DateTime.tryParse(tsIso);
      } else {
        final enRojo = await _db.metasConPrefijo('wm_err_');
        if (enRojo.isNotEmpty) avisoCortoObs = 'La bajada falló';
      }
    } catch (_) {}
    // 1.28 (M1-A7/R2M1-F5): si mientras esta emisión esperaba
    // ya se aplicó una más nueva, esta llega tarde: se
    // descarta en vez de pintar su fase vieja sobre la actual.
    if (seqEmision < _emitAplicada) return null;
    _emitAplicada = seqEmision;
    return SyncStatus(
        phase: phase,
        pending: pending,
        fueraCola: fueraColaObs,
        fueraColaSinLeer: fueraColaSinLeerObs,
        fueraColaFallos: fueraColaFallosObs,
        fueraColaRutinarios: fueraColaRutinariosObs,
        lastOk: lastOk,
        lastError: error,
        progreso: progreso,
        detalle: detalle,
        hayNovedades: novedades,
        ultimoResumen: res,
        ultimoResumenHora: resHora,
        enLinea: enLinea,
        ultimoGuardado: guardado,
        ultimoSincronizado: sincronizado,
        ultimaBajada: bajadaReal,
        calculadoEn: ahoraHabana(),
        watermarkMinimo: wmObs,
        serverSeq: ssObs,
        tablaAtrasada: atrasadaObs,
        tablaSinVerificar: sinVerificarObs,
        avisoSyncCorto: avisoCortoObs,
        avisoSyncTs: avisoTsObs,
        avisoSyncCodigo: avisoCodigoObs);
  }

  /// 1.28 (M1-B5): cálculo de foto en curso, compartido por
  /// todos los llamadores concurrentes de [fotoEstado].
  Future<SyncStatus>? _fotoEnCurso;

  /// 1.28 (M1-B5): la FOTO del estado, única y compartida.
  /// Si la foto vigente tiene menos de 3 s se devuelve tal
  /// cual (sin tocar la BD); si ya hay un cálculo en curso,
  /// todos los llamadores esperan EL MISMO; si no, se
  /// calcula una foto nueva conservando fase/error/progreso
  /// actuales y se publica en el stream como cualquier
  /// emisión. Nunca lanza: ante un fallo de cálculo se
  /// devuelve la foto vigente.
  Future<SyncStatus> fotoEstado() {
    final enCurso = _fotoEnCurso;
    if (enCurso != null) return enCurso;
    final ult = _current.calculadoEn;
    // 1.50 (A1-24·a): diferencia NEGATIVA (reloj que salta
    // atrás) no es «foto fresca»: el patrón !isNegative de
    // syncEsFresca, aquí también — sin él, un salto de
    // reloj servía la foto vieja como si acabara de
    // calcularse.
    final difFoto = ult == null ? null : ahoraHabana().difference(ult);
    if (difFoto != null &&
        !difFoto.isNegative &&
        difFoto < const Duration(seconds: 3)) {
      return Future<SyncStatus>.value(_current);
    }
    late final Future<SyncStatus> f;
    f = _calcularFotoAhora().whenComplete(() {
      if (identical(_fotoEnCurso, f)) _fotoEnCurso = null;
    });
    _fotoEnCurso = f;
    return f;
  }

  Future<SyncStatus> _calcularFotoAhora() async {
    try {
      final seqEmision = ++_emitSeq;
      final foto = await _construirFoto(_current.phase,
          error: _current.lastError,
          progreso: _current.progreso,
          detalle: _current.detalle,
          seqEmision: seqEmision);
      if (foto != null) {
        // 1.37 (ASYNC-02): misma guarda que en _emit — la
        // vía de fotoEstado tampoco publica fotos idénticas.
        final identica = fotoSyncSustantivamenteIgual(_current, foto);
        _current = foto;
        if (!identica) _status.add(_current);
      }
    } catch (e) {
      // 1.49 (A1-23·a): el catch sigue tragando (la foto
      // vigente se devuelve igual), pero ya no en silencio.
      AppLog.error('sync', 'calcular_foto_fallo', d: '$e');
    }
    return _current;
  }

  /// v1.2.5 (D12): marca "guardado en este teléfono" tras un COMMIT local.
  /// Llamar solo después de confirmar la escritura, nunca optimista.
  Future<void> marcarGuardado() async {
    try {
      await _db.setMeta(
          'ultimo_guardado_local', isoHabana(ahoraHabana()));
    } catch (e) {
      AppLog.error('sync', 'marcar_guardado_fallo', d: '$e');
    }
  }

  /// v1.2.5 (D12): marca "sincronizado" cuando el servidor confirma (ack).
  /// Solo hasta el server_seq confirmado, nunca optimista.
  Future<void> marcarSincronizado() async {
    try {
      await _db.setMeta(
          'ultimo_sincronizado', isoHabana(ahoraHabana()));
    } catch (e) {
      AppLog.error('sync', 'marcar_sincronizado_fallo', d: '$e');
    }
  }

  /// SYNC-1 B-06 (pata 2): la línea según la ÚLTIMA petición
  /// real del motor (la alimenta [_reqAuth]): true si el
  /// servidor respondió, false si la petición cayó por
  /// transporte. null = en esta sesión de la app aún no se
  /// ha hecho ninguna petición.
  bool? _enLineaUltimaPeticion;

  /// Cuándo se anotó el memo de línea (instante UTC).
  /// G-INT-09: el memo tiene TTL — sin él, una app que
  /// arrancó sin internet seguía pintando «sin conexión»
  /// tras activar los datos hasta que corriera otra
  /// petición, y una que bajó bien seguía «en línea» con
  /// el modo avión puesto.
  DateTime? _enLineaUltimaPeticionEn;

  /// El TTL del memo de línea para la foto del estado.
  static const _ttlMemoEnLinea = Duration(seconds: 45);

  void _anotarEnLinea(bool v) {
    _enLineaUltimaPeticion = v;
    _enLineaUltimaPeticionEn = ahoraUtcReal();
  }

  /// G-INT-09: al volver a primer plano el memo caduca en
  /// el acto — la red pudo cambiar mientras la app dormía
  /// (datos activados, modo avión, cambio de red). Lo
  /// invoca la vuelta a primer plano de main.dart.
  void invalidarMemoEnLinea() {
    _enLineaUltimaPeticion = null;
    _enLineaUltimaPeticionEn = null;
  }

  /// La línea para la foto del estado: si el motor ya habló
  /// con el servidor en esta sesión, ESA es la evidencia —
  /// fresca y gratis. El lookup DNS de [_hayInternet]
  /// (hasta 5 s) solo se paga cuando no hay memo o el memo
  /// venció su TTL (G-INT-09), y su resultado se memoiza en
  /// el mismo campo. Antes CADA emisión de foto pagaba el
  /// lookup: con emisiones en ráfaga la UI respiraba a
  /// golpes de DNS.
  Future<bool?> _enLineaParaFoto() async {
    final memo = _enLineaUltimaPeticion;
    final en = _enLineaUltimaPeticionEn;
    // 1.50 (A1-24·a): ídem — una diferencia negativa no
    // valida el memo (patrón !isNegative de syncEsFresca).
    final difMemo = en == null ? null : ahoraUtcReal().difference(en);
    if (memo != null &&
        difMemo != null &&
        !difMemo.isNegative &&
        difMemo < _ttlMemoEnLinea) {
      return memo;
    }
    final r = await _hayInternet();
    _anotarEnLinea(r);
    return r;
  }

  /// Verifica si hay internet real resolviendo un dominio confiable.
  /// Timeout corto para no bloquear la sincronización.
  ///
  /// v1.0.14: en Cuba el DNS puede fallar solo para ciertos dominios
  /// mientras WhatsApp sigue funcionando. Ante un error de red, se verifica
  /// con google.com antes de declarar "sin conexión".
  Future<bool> _hayInternet() async {
    try {
      // (1.36 H-B4 136-913) la señal «en línea» se deduce
      // del propio servidor de sync (su host), no del DNS
      // de google.com: que Google resuelva no dice nada de
      // que ESTE servidor responda.
      final host = Uri.parse(AppConfig.supabaseUrl).host;
      final res = await InternetAddress.lookup(host)
          .timeout(const Duration(seconds: 5));
      return res.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Versión del error visible para el usuario: si parece "sin conexión"
  /// pero sí hay internet, es que el servidor no responde.
  /// v1.2.5 (D16): error visible basado en códigos estables, no en texto.
  /// El mismo fallo siempre muestra el mismo mensaje y acción.
  /// v1.2.9+43: retorna ErrorSync (no String) para blindaje anti-fugas.
  Future<ErrorSync> _describeErrorVisible(Object e, {int? httpStatus}) async {
    // Auditoría Definitiva (B-8): esta descripción solo se
    // usa para fallos de trabajo YA guardado localmente (ops
    // encoladas y espejo): la persistencia es cierta por
    // construcción y se declara, no se estima por el tipo de
    // error.
    final ec = traducirErrorSync(e,
        httpStatus: httpStatus, persistenciaConfirmada: true);
    // Sin conexión pero hay internet: el servidor no responde.
    // 1.50 (A1-03·a): la evidencia de línea sale del MEMO
    // (_enLineaParaFoto, TTL 15 s), no de un lookup DNS
    // fresco de hasta 5 s por cada error visible — en una
    // ráfaga de fallos cada descripción pagaba su lookup.
    if (ec.codigo == 'sin_conexion' &&
        (await _enLineaParaFoto()) == true) {
      return ErrorSync(
        codigo: 'servidor_no_responde',
        tipo: TipoErrorSync.transitorio,
        mensaje: 'No se pudo contactar el servidor.',
        accionTexto: 'Tus cambios están guardados en el teléfono.',
        accionBoton: AccionBoton.reintentar,
        datosGuardadosLocalmente: true,
        detalleTecnicoOculto: e.toString(),
      );
    }
    return ec;
  }

  Future<DateTime?> _ultimaOk() async {
    final v = await _db.getMeta('last_sync_ok');
    return v == null ? null : DateTime.tryParse(v);
  }

  Future<void> _marcarOk() =>
      _db.setMeta('last_sync_ok', isoHabana(ahoraHabana()));

  /// 1.35 (SP-00): EL instante de frescura de este
  /// teléfono — la última vez que los datos quedaron
  /// confirmados contra el servidor: la más reciente
  /// entre la última sync completa buena (last_sync_ok)
  /// y la última bajada limpia (ultimo_pull_ts). Lo usan
  /// el gesto ([datosFrescos]) y el cartel del
  /// Directorio: UN solo criterio, para que el cartel no
  /// grite «24 h sin bajar cambios» el mismo día en que
  /// el gesto decide «fresco, solo relee lo local».
  Future<DateTime?> ultimaBajadaReal() async {
    return _ultimaBajadaRealDesde(await _ultimaOk());
  }

  /// 1.49 (A1-02·a): el mismo cálculo con el `last_sync_ok`
  /// YA leído por el llamador (la foto lo acababa de leer y
  /// ultimaBajadaReal lo releía entero).
  Future<DateTime?> _ultimaBajadaRealDesde(DateTime? ok) async {
    final pullTs = await _db.getMeta('ultimo_pull_ts');
    final pull = pullTs == null ? null : DateTime.tryParse(pullTs);
    if (ok == null) return pull;
    if (pull == null) return ok;
    return ok.isAfter(pull) ? ok : pull;
  }

  /// 1.34 Campo 2 (P-7): ¿los datos locales están
  /// FRESCOS para la regla del gesto? Vale la más
  /// reciente de la última sync completa buena
  /// (last_sync_ok) y el último pull limpio
  /// (ultimo_pull_ts, que también sellan los alcances
  /// sin filas fallidas).
  Future<bool> datosFrescos() async {
    // 1.39 (Argón M4A-06): ultimaBajadaReal devuelve los
    // INSTANTES parseados de las metas (escritas con
    // isoHabana, con su offset): la comparación va contra
    // el instante UTC real, no contra la pared habanera
    // naive — restar un naive contra un UTC interpreta el
    // naive en la zona del DISPOSITIVO y la frescura salía
    // corrida en cualquier teléfono fuera de La Habana.
    return syncEsFresca(await ultimaBajadaReal(), ahoraUtcReal());
  }

  // ── 1.33: el error de corrida se persiste como CÓDIGO ──
  // (coherencia de sync, §7.2/§7.3 de la investigación).
  // Hasta la 1.32, `last_sync_error` guardaba el MENSAJE ya
  // traducido y la pantalla lo re-traducía, degradándolo al
  // genérico y perdiendo pierna, tablas y hora. Desde la
  // 1.33 la meta guarda el código estable y tres compañeras
  // los datos: `last_sync_error_pierna` ('subida' |
  // 'bajada' | 'incidencias' | 'sesion' | 'ciclo'),
  // `last_sync_error_tablas` (claves de tabla con la bajada
  // en rojo, separadas por coma) y `last_sync_error_ts`
  // (ISO Habana del desenlace). El texto visible lo compone
  // UNA vez textoErrorCorridaPersistido al pintar. Los
  // mensajes humanos de cada rama NO cambian: siguen
  // viviendo en el Diario (motivo/error de la corrida) y en
  // SyncResultado, que son forenses, no la foto pública.

  /// 1.49 (A1-11·a): las CUATRO claves del error de corrida,
  /// en su orden de escritura, declaradas UNA vez: persistir
  /// y limpiar las recorren desde aquí (antes cada sitio
  /// listaba las cuatro a mano y un olvido futuro habría
  /// dejado una compañera huérfana con datos de otra corrida).
  static const List<String> _clavesErrorCorrida = [
    'last_sync_error',
    'last_sync_error_pierna',
    'last_sync_error_tablas',
    'last_sync_error_ts',
  ];

  /// Persiste el error de la corrida en su forma 1.33.
  /// Fase 1 (SYNC-09): las cuatro metas se escriben en UNA
  /// transacción — secuenciales, un corte a mitad dejaba un
  /// registro híbrido (código nuevo con la pierna o la hora
  /// de la corrida anterior) que las superficies componían
  /// como si fuera un solo desenlace.
  Future<void> _persistirErrorCorrida({
    required String codigo,
    required String pierna,
    List<String> tablasClaves = const [],
  }) async {
    final valores = <String, String>{
      _clavesErrorCorrida[0]: codigo,
      _clavesErrorCorrida[1]: pierna,
      _clavesErrorCorrida[2]: tablasClaves.join(','),
      _clavesErrorCorrida[3]: isoHabana(ahoraHabana()),
    };
    final d = await _db.db;
    await d.transaction((txn) async {
      for (final clave in _clavesErrorCorrida) {
        await _db.setMeta(clave, valores[clave]!, executor: txn);
      }
    });
  }

  /// 1.50 (A1-20·a): la persistencia del error SIN poder
  /// lanzar — para las ramas de veredicto y los catch de
  /// run(). Si _persistirErrorCorrida lanzaba dentro del
  /// catch genérico de run(), la excepción escapaba de run()
  /// SIN SyncResultado (pull() ya protegía la suya en su
  /// catch de la bajada). El fallo de la persistencia queda
  /// en AppLog y la corrida sigue a su desenlace normal: el
  /// error visible de la UI lo llevan el Diario y la fase,
  /// no solo este registro. Patrón *Seguro de la casa (como
  /// _conteoPendientesSeguro).
  Future<void> _persistirErrorCorridaSeguro({
    required String codigo,
    required String pierna,
    List<String> tablasClaves = const [],
  }) async {
    try {
      await _persistirErrorCorrida(
          codigo: codigo, pierna: pierna, tablasClaves: tablasClaves);
    } catch (e) {
      AppLog.error('sync', 'persistir_error_corrida_fallo',
          d: '$codigo/$pierna: $e');
    }
  }

  /// Retira el error de corrida completo (las cuatro metas
  /// juntas: un registro a medias sería otra incoherencia).
  /// Fase 1 (SYNC-09): también en UNA transacción.
  Future<void> _limpiarErrorCorrida() async {
    final d = await _db.db;
    await d.transaction((txn) async {
      for (final clave in _clavesErrorCorrida) {
        await _db.setMeta(clave, '', executor: txn);
      }
    });
  }

  /// Fase 1 (SYNC-07): limpieza CONDICIONADA al alcance —
  /// una sync por alcance que baja bien SOLO puede retirar
  /// el error persistido si es de su pierna (bajada o
  /// incidencias) y TODAS las tablas que nombra están
  /// dentro del alcance que acaba de bajar limpio. Un
  /// alcance parcial jamás limpia a ciegas el registro
  /// global (el error de una subida rota o el de una tabla
  /// fuera del alcance sobreviven a un alcance limpio).
  /// El legado pre-1.33 (mensaje humano sin estructura) sí
  /// se retira: es el caso pegado que la simetría cura.
  Future<void> _limpiarErrorCorridaSiTablasDentroDe(
      List<String> alcance) async {
    try {
      final codigo = await _db.getMeta('last_sync_error');
      if (codigo == null || codigo.isEmpty) return;
      final pierna = await _db.getMeta('last_sync_error_pierna') ?? '';
      final tablasTxt =
          await _db.getMeta('last_sync_error_tablas') ?? '';
      final tablasError = tablasTxt
          .split(',')
          .where((t) => t.isNotEmpty)
          .toSet();
      if (!esCodigoErrorSync(codigo)) {
        // Legado humano sin pierna ni tablas fiables.
        await _limpiarErrorCorrida();
        return;
      }
      if (pierna != 'bajada' && pierna != 'incidencias') return;
      if (tablasError.isEmpty) return;
      if (tablasError.difference(alcance.toSet()).isEmpty) {
        await _limpiarErrorCorrida();
      }
    } catch (e) {
      // 1.49 (A1-23·a): sin cambio de conducta, con rastro.
      AppLog.error('sync', 'limpiar_error_corrida_fallo', d: '$e');
    }
  }

  /// Limpieza CONDICIONADA a la pierna (simetría de pull(),
  /// §7.5): una bajada limpia solo puede retirar el error
  /// cuya pierna es la bajada — jamás el de una subida que
  /// sigue rota. Un valor legado pre-1.33 (mensaje humano,
  /// sin pierna conocida) sí se retira: es exactamente el
  /// caso pegado que la simetría viene a curar.
  Future<void> _limpiarErrorCorridaSiPierna(Set<String> piernas) async {
    final actual = await _db.getMeta('last_sync_error');
    if (actual == null || actual.isEmpty) return;
    if (!esCodigoErrorSync(actual)) {
      await _limpiarErrorCorrida();
      return;
    }
    final pierna = await _db.getMeta('last_sync_error_pierna') ?? '';
    if (piernas.contains(pierna)) await _limpiarErrorCorrida();
  }

  /// Claves de tabla con la bajada en rojo AHORA (el
  /// semáforo `wm_err_` que la Salud pinta): la materia de
  /// la pierna «bajada» del error compuesto.
  Future<List<String>> _clavesTablasBajadaEnRojo() async {
    try {
      final claves = await _db.metasConPrefijo('wm_err_');
      return [
        for (final c in claves)
          if (c.length > 'wm_err_'.length)
            c.substring('wm_err_'.length),
      ];
    } catch (_) {
      return const [];
    }
  }

  // ── Diario M1: apertura/cierre dentro del candado ──────

  /// Fija el veredicto provisional de la corrida en curso.
  /// Los puntos de entrada lo llaman en sus ramas de
  /// veredicto (donde hoy deciden sellos y errores); el
  /// cierre real ocurre UNA vez, en el `finally` de
  /// `_conLock`, con el candado aún tomado.
  /// 1.49 (A1-07·a): el cierre de corrida por sesión muerta,
  /// en un solo sitio (el patrón persistir error de sesión +
  /// veredicto con el mensaje canónico estaba copiado en
  /// run/alcance/push/pull y la rama de excepción del
  /// alcance). [persistir]: la vía de bandera del alcance ya
  /// persiste el error por su cuenta y aquí solo veredicta.
  Future<void> _cerrarCorridaPorSesionMuerta(String estado,
      {int subidos = 0, int bajados = 0, bool persistir = true}) async {
    if (persistir) {
      await _persistirErrorCorrida(
          codigo: 'sesion_invalida', pierna: 'sesion');
    }
    _diarioVeredicto(estado,
        subidos: subidos,
        bajados: bajados,
        motivo: mensajeSesionInvalida,
        error: mensajeSesionInvalida);
  }

  void _diarioVeredicto(
    String estado, {
    int subidos = 0,
    int bajados = 0,
    String? motivo,
    String? error,
  }) {
    _diarioEstadoProv = estado;
    _diarioSubidosProv = subidos;
    _diarioBajadosProv = bajados;
    _diarioMotivoProv = motivo;
    _diarioErrorProv = error;
  }

  /// Abre la corrida del diario JUSTO tras adquirir el
  /// candado (la llama `_conLock`): primero cierra como
  /// 'cortada' cualquier huérfana 'en_curso' (M1-A4: es el
  /// único instante con exclusividad entre isolates) y
  /// después abre la propia. El origen 'instalacion' se
  /// deriva del terreno: la corrida arranca con el cursor
  /// global en 0.
  Future<void> _diarioAbrirEnLock({
    required String tipo,
    String? origen,
    String? disparador,
  }) async {
    _diarioCorridaId = null;
    _diarioTipoProv = null;
    _diarioOrigenProv = null;
    _diarioEstadoProv = null;
    _diarioMotivoProv = null;
    _diarioErrorProv = null;
    _diarioSubidosProv = 0;
    _diarioBajadosProv = 0;
    _diarioTablas.clear();
    _diarioUuidsPush.clear();
    _diarioFotosSubidas = 0;
    _diarioFotosFallidas = 0;
    _diarioComprobantes = 0;
    _serverSeqConfirmadoEnCorrida = null;
    _sinSesionEnCorrida = false;
    try {
      await DiarioSync.instance.cerrarHuerfanasComoCortadas();
      var org = origen ?? OrigenCorrida.automatica;
      if (org != OrigenCorrida.manual) {
        try {
          if (await _db.getWatermarkMinimo(esAdmin: _esAdminSeguro) ==
              0) {
            org = OrigenCorrida.instalacion;
          }
        } catch (_) {}
      }
      _diarioTipoProv = tipo;
      _diarioOrigenProv = org;
      _diarioCorridaId = await DiarioSync.instance.abrirCorrida(
        tipo: tipo,
        origen: org,
        disparador: disparador,
        rol: _esAdminSeguro ? 'dueno' : 'entrenador',
        // Sello síncrono: el diario anota la versión sin
        // bloquear el ciclo esperándola (ver VersionApp.sello).
        versionApp: VersionApp.sello(),
      );
      _diarioCronometro = Stopwatch()..start();
    } catch (e) {
      // M1-R5: sin diario la sync sigue; la corrida queda
      // «sin registro detallado» y la UI lo declara.
      AppLog.error('sync', 'diario_abrir_fallo', d: '$e');
      _diarioCorridaId = null;
    }
  }

  /// Progreso en vivo (tabla/página) para la foto congelada
  /// de una posible cortada. Sin espera: la escritura va por
  /// la misma conexión serializada y su fallo se traga.
  void _diarioProgreso(String tabla, int pagina) {
    final id = _diarioCorridaId;
    if (id == null) return;
    unawaited(() async {
      try {
        await DiarioSync.instance
            .anotarProgreso(id, tabla: tabla, pagina: pagina);
      } catch (_) {}
    }());
  }

  /// La foto resumida de las ops de push de la corrida,
  /// construida desde la cola al cerrar (el desenlace ya es
  /// firme: estado y resultado_servidor de cada op).
  Future<void> _diarioVolcarOps(String corridaId) async {
    if (_diarioUuidsPush.isEmpty) return;
    final uuids = _diarioUuidsPush.toSet().toList();
    final ops = <CorridaOpSync>[];
    final d = await _db.db;
    for (var i = 0; i < uuids.length; i += 400) {
      final fin = i + 400 > uuids.length ? uuids.length : i + 400;
      final chunk = uuids.sublist(i, fin);
      final filas = await d.query('ops_queue',
          columns: [
            'op_uuid',
            'tipo',
            'payload',
            'estado',
            'error',
            'resultado_servidor',
          ],
          where:
              'op_uuid IN (${List.filled(chunk.length, '?').join(',')})',
          whereArgs: chunk);
      final porUuid = {for (final f in filas) '${f['op_uuid']}': f};
      for (final u in chunk) {
        final f = porUuid[u];
        if (f == null) {
          // Ya no está en la cola: salió aplicada y la poda
          // la retiró; su desenlace conocido es «aplicada».
          ops.add(CorridaOpSync(
              opUuid: u, tipo: '', resultado: 'aplicada'));
          continue;
        }
        Map<String, dynamic> payload = {};
        try {
          final raw = f['payload'];
          if (raw is String && raw.isNotEmpty) {
            payload =
                Map<String, dynamic>.from(jsonDecode(raw) as Map);
          }
        } catch (_) {}
        final estadoOp = '${f['estado']}';
        final resultado = switch (estadoOp) {
          'aplicada' => 'aplicada',
          'rechazada' => 'rechazada',
          'necesita_revision' => 'revision',
          'error' => 'error',
          _ => 'pendiente',
        };
        String? motivo;
        if (resultado == 'rechazada' ||
            resultado == 'revision' ||
            resultado == 'error') {
          dynamic res;
          try {
            res = jsonDecode('${f['resultado_servidor'] ?? ''}');
          } catch (_) {}
          motivo = motivoRechazo(res, f['error'] as String?) ??
              (f['error'] as String?);
        }
        ops.add(CorridaOpSync(
          opUuid: u,
          tipo: '${f['tipo']}',
          resumen: resumenOpDiario('${f['tipo']}', payload),
          resultado: resultado,
          motivo: motivo,
        ));
      }
    }
    await DiarioSync.instance.volcarOps(corridaId, ops);
  }

  /// Cierra la corrida del diario (la llama el `finally` de
  /// `_conLock`, con el candado aún tomado): vuelca tablas y
  /// ops acumuladas y escribe el veredicto. Si el punto de
  /// entrada no fijó veredicto, se infiere del terreno
  /// (excepción que escapó → fallida; candado perdido →
  /// cortada; si no, parcial: corrió pero nadie puede jurar
  /// que selló).
  Future<void> _diarioCerrarEnLock({Object? errorFn}) async {
    final id = _diarioCorridaId;
    if (id == null) return;
    _diarioCorridaId = null;
    try {
      // 1.48 (F1C-05): el volcado va en su propio try: si lanza,
      // antes se llevaba el cierre de la corrida y la huella.
      // El detalle forense de esa corrida se pierde, pero la
      // corrida se cierra y el latido se emite igual.
      try {
        await DiarioSync.instance.volcarTablas(id, _diarioTablas);
        await _diarioVolcarOps(id);
      } catch (e) {
        AppLog.error('sync', 'diario_volcar_fallo', d: '$e');
      }
      final estado = _diarioEstadoProv ??
          (errorFn != null
              ? EstadoCorrida.fallida
              : _lockPerdido
                  ? EstadoCorrida.cortada
                  : EstadoCorrida.parcial);
      int? serverSeqCierre;
      int? wmMinCierre;
      try {
        serverSeqCierre = _serverSeqConfirmadoEnCorrida ??
            int.tryParse(await _db.getMeta('server_seq') ?? '');
        wmMinCierre =
            await _db.getWatermarkMinimo(esAdmin: _esAdminSeguro);
      } catch (_) {}
      await DiarioSync.instance.cerrarCorrida(
        id,
        estado: estado,
        duracionMs: _diarioCronometro?.elapsedMilliseconds ?? 0,
        subidos: _diarioSubidosProv,
        bajados: _diarioBajadosProv,
        fotosSubidas: _diarioFotosSubidas,
        fotosFallidas: _diarioFotosFallidas,
        comprobantesSubidos: _diarioComprobantes,
        serverSeq: serverSeqCierre,
        watermarkMin: wmMinCierre,
        motivoNoSello: _diarioMotivoProv,
        errorDetalle:
            _diarioErrorProv ?? (errorFn != null ? '$errorFn' : null),
      );
      // M5 (Escalón 5): la huella del dispositivo se emite
      // FUERA del camino del cierre — red con timeout de
      // 12 s que jamás retiene el candado, jamás desella la
      // corrida y jamás se ve como op por subir. Los valores
      // se capturan AHORA en parámetros: los campos prov. los
      // reutiliza la siguiente corrida.
      // 1.32 (Corte B, H-CB-1 — Argón): la emisión se
      // intenta en TODA corrida que existió (esta, con
      // id != null), ocupe plaza en el diario o no. Antes
      // solo corría si cerrarCorrida la había guardado, y
      // los chequeos automáticos vacíos (el ciclo de cada
      // 2 min) no ocupan plaza: en un teléfono en reposo el
      // latido de presencia de 30 min jamás disparaba, un
      // 'fallida' ya recuperado no se refrescaba en el
      // servidor y el reporte pendiente (M5-T) no se
      // reintentaba hasta una corrida con movimiento.
      // QUIÉN emite lo decide el freno de
      // HuellaSync.registrarCierre: aquí solo se le da la
      // oportunidad en cada cierre.
      unawaited(_huellaTrasCierre(
        corridaId: id,
        tipo: _diarioTipoProv,
        origen: _diarioOrigenProv,
        estado: estado,
        subidos: _diarioSubidosProv,
        bajados: _diarioBajadosProv,
        serverSeq: serverSeqCierre,
        watermarkMin: wmMinCierre,
      ));
    } catch (e) {
      AppLog.error('sync', 'diario_cerrar_fallo', d: '$e');
    }
  }

  /// 1.32 (Escalón 5, M5 lado app): reúne lo que la huella
  /// necesita (sesión, device_tag, conteos locales perezosos) y
  /// delega en [HuellaSync.registrarCierre], que nunca lanza.
  /// Si la propia recolección falla, se anota y se sigue: la
  /// huella es secundaria — registrar nunca frena la sync
  /// (principio del sistema de detalle).
  Future<void> _huellaTrasCierre({
    required String corridaId,
    required String? tipo,
    required String? origen,
    required String estado,
    required int subidos,
    required int bajados,
    required int? serverSeq,
    required int? watermarkMin,
  }) async {
    try {
      await _huella.registrarCierre(
        userId: _auth.userId,
        deviceTag: await deviceTag(),
        corridaId: corridaId,
        tipo: tipo ?? TipoCorrida.completa,
        origen: origen ?? OrigenCorrida.automatica,
        estado: estado,
        subidos: subidos,
        bajados: bajados,
        serverSeq: serverSeq,
        watermarkMin: watermarkMin,
        rol: _esAdminSeguro ? 'dueno' : 'entrenador',
        // Sello síncrono, como en la apertura de la corrida.
        versionApp: VersionApp.sello(),
        ahoraEpoch: ahoraUtcReal().millisecondsSinceEpoch ~/ 1000,
        obtenerConteos: () => DiarioSync.instance
            .conteosLocales(tablasEspejoActivasParaRol(_esAdminSeguro)),
      );
    } catch (e) {
      AppLog.error('sync', 'huella_tras_cierre_fallo', d: '$e');
    }
  }

  /// Costura de test (Corte B 1.32, H-CB-1): abre una
  /// corrida del diario como la abre `_conLock`, le fija
  /// el veredicto y la cierra con el cierre real, sin
  /// correr un ciclo entero (sin harness de sesión, como
  /// el resto del banco). Permite verificar qué dispara
  /// el cierre — en particular la emisión de la huella
  /// M5 — también en corridas que NO ocupan plaza.
  @visibleForTesting
  Future<void> cicloDiarioParaTest({
    required String tipo,
    String? origen,
    required String estado,
    int subidos = 0,
    int bajados = 0,
  }) async {
    await _diarioAbrirEnLock(tipo: tipo, origen: origen);
    if (_diarioCorridaId == null) return;
    _diarioVeredicto(estado, subidos: subidos, bajados: bajados);
    await _diarioCerrarEnLock();
  }

  /// 1.32 (O2F2S, adjudicación F-8): ¿alguna tabla del rol
  /// lleva ≥3 pasadas consecutivas con 404/403 teniendo
  /// sustancia local (filas o watermark)? Espejo del umbral
  /// de salud_sync (`umbralCaidaPersistenteSync` = 3; la
  /// Salud consume los mismos contadores y la pinta roja).
  /// Tolerante: ante cualquier fallo de lectura, no bloquea.
  Future<bool> _hayTablaCaidaPersistente() async {
    try {
      // 1.49 (A1-01·a): las banderas y los contadores de ciclos
      // wm_* se leen en UNA consulta por prefijo en vez de
      // hasta 3 getMeta por tabla; las decisiones (qué tabla
      // cuenta como caída persistente) no cambian.
      final metasWm = await _db.metasValoresConPrefijo('wm_');
      for (final t in tablasEspejoActivasParaRol(_esAdminSeguro)) {
        final aus = metasWm['wm_${t}_ausente'] == '1';
        final sin = metasWm['wm_${t}_sin_permiso'] == '1';
        if (!aus && !sin) continue;
        final ciclos = aus
            ? int.tryParse(metasWm['wm_${t}_ausente_ciclos'] ?? '') ?? 0
            : int.tryParse(
                    metasWm['wm_${t}_sin_permiso_ciclos'] ?? '') ??
                0;
        if (ciclos < 3) continue;
        final wm = await _db.getWatermarkTabla(t);
        if (wm > 0) return true;
        final filas = await _db.contarFilasMirror(
            t == 'incidencias' ? 'incidencias_local' : t);
        if (filas > 0) return true;
      }
    } catch (_) {}
    return false;
  }

  Future<SyncDetalle> detalle() async {
    DateTime? pull, push;
    final p1 = await _db.getMeta('last_pull_ok');
    final p2 = await _db.getMeta('last_push_ok');
    if (p1 != null) pull = DateTime.tryParse(p1);
    if (p2 != null) push = DateTime.tryParse(p2);
    var subidosUltimo =
        int.tryParse(await _db.getMeta('last_uploaded') ?? '0') ?? 0;
    var bajadosUltimo =
        int.tryParse(await _db.getMeta('last_downloaded') ?? '0') ?? 0;
    var error = await _db.getMeta('last_sync_error');
    // 1.33 (coherencia de sync, §7.1/§7.2/§7.3): el error
    // visible se compone desde UNA fuente, con prioridad:
    // (1) el registro persistido 1.33 (código + pierna +
    // tablas + hora), compuesto una sola vez aquí; (2) el
    // semáforo de bajada vigente (`wm_err_`), el mismo con
    // el que la Salud compone su estado — el héroe ya no
    // puede decir «todo al día» con la bajada en rojo
    // aunque ninguna corrida haya dejado registro; (3) el
    // detalle de la última corrida del Diario posterior al
    // último OK sellado (el relleno de la 1.32, Pieza 4e).
    // Un valor legado pre-1.33 en la meta (un mensaje
    // humano) se pinta TAL CUAL: ya es lenguaje llano y no
    // se re-traduce — esa re-traducción era la doble
    // traducción que degradaba todo al genérico.
    String? errorCodigo;
    String? errorPierna;
    var errorTablas = <String>[];
    String? errorHoraIso;
    if (error != null && error.isNotEmpty && esCodigoErrorSync(error)) {
      errorCodigo = error;
      errorPierna = await _db.getMeta('last_sync_error_pierna');
      final clavesTxt = await _db.getMeta('last_sync_error_tablas');
      final claves = <String>[
        if (clavesTxt != null)
          for (final c in clavesTxt.split(','))
            if (c.isNotEmpty) c,
      ];
      if (claves.isEmpty &&
          errorPierna == 'bajada' &&
          (errorCodigo == 'bajada_incompleta' ||
              !codigoErrorSyncConFraseCompleta(errorCodigo))) {
        // Yunque 1.34 (SYNC-11): la sustitución por el rojo
        // vigente SOLO vale para errores de bajada cuya
        // composición puede nombrar tablas. Antes corría para
        // cualquier código/pierna y le colgaba a un error de
        // sesión o de espejo las tablas rojas de OTRA corrida
        // (dato mentiroso en SyncDetalle, aunque la frase
        // completa blindara el texto visible).
        claves.addAll(await _clavesTablasBajadaEnRojo());
      }
      errorTablas = [for (final c in claves) nombreAmigableTabla(c)];
      errorHoraIso = await _db.getMeta('last_sync_error_ts');
      error = textoErrorCorridaPersistido(
          codigo: errorCodigo,
          pierna: errorPierna ?? '',
          tablas: errorTablas,
          horaIso: errorHoraIso);
    } else if (error == null || error.isEmpty) {
      final clavesRojo = await _clavesTablasBajadaEnRojo();
      if (clavesRojo.isNotEmpty) {
        errorCodigo = 'bajada_incompleta';
        errorPierna = 'bajada';
        errorTablas = [
          for (final c in clavesRojo) nombreAmigableTabla(c)
        ];
        error = textoErrorCorridaPersistido(
            codigo: errorCodigo,
            pierna: errorPierna,
            tablas: errorTablas);
      }
    }
    // 1.32 (O2F2S, M1/M3): con el diario vivo, los conteos
    // «último» son los de la ÚLTIMA CORRIDA (etiquetados con
    // su hora y origen en la UI: M3-R1 cierra el engaño del
    // 2026-10-13) y el error visible también sale de ella si
    // es posterior al último OK sellado (Pieza 4e: el héroe
    // no pinta «Todo al día» por defecto contra un error
    // persistido más nuevo que el sello).
    // 1.49 (A1-02·a, matizada): _ultimaOk se lee UNA vez y la
    // comparten la comparación con la última corrida y el
    // SyncDetalle devuelto (antes detalle() la leía dos
    // veces; entre ambas lecturas no hay escritura alguna).
    DateTime? ultimoOkLeido;
    try {
      // Los conteos «último» salen del último lote REAL de
      // cada dirección (la última corrida CON ops / CON
      // tablas), como hacían las metas jubiladas — pero con
      // su corrida identificada en el detalle (M3-R5).
      final conOps = await DiarioSync.instance.ultimaCorridaConOps();
      if (conOps != null) subidosUltimo = conOps.subidos;
      final conTablas =
          await DiarioSync.instance.ultimaCorridaConTablas();
      if (conTablas != null) bajadosUltimo = conTablas.bajados;
      final ultima = await DiarioSync.instance.ultimaCorrida();
      if (ultima != null && ultima.estado != EstadoCorrida.enCurso) {
        if ((error == null || error.isEmpty) &&
            ultima.estado != EstadoCorrida.completa) {
          final ultimoOk = ultimoOkLeido = await _ultimaOk();
          final finEpoch = ultima.finEpoch ?? ultima.inicioEpoch;
          // 1.51 (HÉROE, banco 1.50 obs. 1): el error del
          // Diario solo manda si NINGUNA corrida posterior
          // cerró completa. La comparación vieja era solo
          // contra el sello, y las automáticas completas
          // 0/0 se borran del Diario (corridaSinPlaza): la
          // fallida quedaba como «última» perpetua y ni la
          // corrida manual completa ni la racha de chequeos
          // vacíos la enterraban — héroe rojo contra la
          // banda verde. El cierre completo posterior (de
          // cualquier origen, guardado o chequeo vacío)
          // demuestra recuperación y entierra el error PARA
          // EL HÉROE; el rastro forense queda en el Diario,
          // que es su sitio. SYNC-04 no se toca: sin cierre
          // completo posterior, el fallo post-sello se
          // sigue pintando.
          final cierreCompleto =
              await DiarioSync.instance.ultimoCierreCompletoEpoch();
          final enterradoPorCompleta =
              cierreCompleto != null && cierreCompleto > finEpoch;
          if (!enterradoPorCompleta &&
              (ultimoOk == null ||
                  finEpoch * 1000 > ultimoOk.millisecondsSinceEpoch)) {
            // Fase 1 (SYNC-04): el errorDetalle del Diario
            // es FORENSE — las corridas que mueren sin
            // veredicto guardan ahí la excepción cruda, y
            // Centro de sincronización y el panel la
            // pintaban verbatim. Si el texto parece técnico
            // crudo, se compone AQUÍ con el traductor de la
            // casa; el motivoNoSello (texto que el motor ya
            // compuso en lenguaje llano) se conserva tal
            // cual.
            final detalleDiario = ultima.errorDetalle;
            if (detalleDiario != null &&
                pareceTextoTecnicoCrudo(detalleDiario)) {
              error = describirErrorCorrida(detalleDiario);
            } else {
              error = detalleDiario ?? ultima.motivoNoSello;
            }
          }
        }
      }
    } catch (_) {}
    return SyncDetalle(
      ultimaPull: pull,
      ultimaPush: push,
      ultimaSyncOk: ultimoOkLeido ?? await _ultimaOk(),
      subidosUltimo: subidosUltimo,
      bajadosUltimo: bajadosUltimo,
      totalSubidos:
          int.tryParse(await _db.getMeta('total_subidos') ?? '0') ?? 0,
      totalBajados:
          int.tryParse(await _db.getMeta('total_bajados') ?? '0') ?? 0,
      error: error,
      errorCodigo: errorCodigo,
      errorPierna: errorPierna,
      errorTablas: errorTablas,
      errorHoraIso: errorHoraIso,
    );
  }

  void _sesionVencida() {
    unawaited(_sesionVencidaEncadenada());
  }

  /// Salida por sesión vencida detectada por el motor.
  /// Historia: A-3 (cierre 1.23) purgaba los datos sensibles
  /// y esperaba la purga antes de cerrar, para que en un
  /// teléfono compartido el siguiente login no pintara sobre
  /// la purga en vuelo del usuario anterior.
  /// 1.32 (O2F2S, adjudicación F-5 + ampliación de la
  /// síntesis total): esa purga destruía las ops AÚN SIN
  /// SUBIR del entrenador cuya sesión murió sola — trabajo
  /// real (cobros, inscripciones) que ningún re-login podía
  /// recuperar. La salida de vencimiento ahora retira SOLO
  /// la sesión local (AuthService.retirarSesionLocal, sin
  /// purga y sin la ruta signOut que la arrastra): la BD
  /// queda intacta y al entrar de nuevo las ops se suben.
  /// El cierre DELIBERADO conserva su purga (signOut).
  /// La firma pública no cambia: los llamadores siguen sin
  /// esperar nada.
  /// 1.50 (A1-16·a): coalescencia de la salida por sesión
  /// vencida — la doble detección (p. ej. _doPush relanza y
  /// run() captura) disparaba la cadena DOS veces: doble
  /// aviso y doble limpieza para un solo vencimiento.
  bool _sesionVencidaEnCurso = false;

  Future<void> _sesionVencidaEncadenada() async {
    if (_sesionVencidaEnCurso) return;
    _sesionVencidaEnCurso = true;
    try {
      await _encadenarSalidaSesionVencida();
    } finally {
      _sesionVencidaEnCurso = false;
    }
  }

  Future<void> _encadenarSalidaSesionVencida() async {
    try {
      await _auth.retirarSesionLocal();
    } catch (_) {
      // Un fallo al retirar la sesión local no puede impedir
      // que la UI reciba el aviso de sesión vencida; sin
      // esta protección la app quedaba en una sesión zombi
      // hasta cerrarla a mano (2ª auditoría 1.23).
    }
    // 1.39 (Argón M4A-02): las anotaciones de refresco sin
    // escritura (H-03) pertenecían a la sesión que acaba de
    // vencer: se vacían en RAM y en la meta durable. Sin
    // esto, el primer drenado de la sesión NUEVA disparaba
    // la RPC de estado contra clientes anotados bajo otro
    // rol — para el entrenador entrante pueden venir
    // enmascarados y el refresco no es remedio suyo.
    _refrescoSinEscrituraPendientes.clear();
    try {
      await _db.vaciarRefrescosSinEscrituraPendientes();
    } catch (_) {}
    // 1.50 (A1-16·a): el callback de la UI va protegido
    // como todos los demás pasos de la cadena — si lanza,
    // no puede tumbar la salida ni dejar la cadena a
    // medias con una excepción sin atrapar.
    try {
      onSessionExpired?.call();
    } catch (e) {
      AppLog.error('sync', 'sesion_vencida_callback_fallo', d: '$e');
    }
  }

  /// v1.4.0: emite progreso de forma segura: un fallo en el callback
  /// de la UI jamás debe romper la sincronización.
  void _emitirProgreso(void Function(SyncProgress)? cb, SyncProgress p) {
    if (cb == null) return;
    try {
      cb(p);
    } catch (_) {}
  }

  /// v1.4.0: reactiva las ops atascadas en 'enviada' (>2 min sin
  /// confirmación del servidor) devolviéndolas a 'pendiente' para
  /// reintento idempotente. Devuelve cuántas se reactivaron.
  /// Solo se llama al forzar (botón manual) y bajo el lock de [run],
  /// para no competir con un push en curso.
  Future<int> _forzarAtascadas({
    Future<Map<String, ResultadoOpServidor>> Function(List<String> uuids)?
        verificar,
  }) async {
    try {
      final db = await _db.db;
      // 1.28 (M1-A8/R1M1-H3): el corte va por INSTANTE (epoch
      // ENTERO vía strftime, que honra el offset del texto),
      // no lexicográfico: en la hora repetida del fall-back,
      // el texto ISO con -04:00 ordena DESPUÉS que el de
      // -05:00 y una op recién enviada parecía llevar 1 h
      // atascada (o una vieja, ninguno). Es el mismo patrón
      // que pendientesParaEnvio ya usa para su filtro (A-05).
      // El instante de corte sale del reloj real (DateTime.now),
      // como en pendientesParaEnvio (AA2 H-1): es un instante,
      // no una fecha de negocio.
      final corteEpoch =
          DateTime.now().millisecondsSinceEpoch ~/ 1000 - 120;
      // Argón P1#3: no reactivar ops de otro usuario en este teléfono
      // (el conteo anunciado debe coincidir con lo que esta corrida
      // realmente puede enviar, que ya filtra por usuario).
      // Lectura tolerante (patrón de countPendingOpsNoFoto):
      // sin sesión legible no hay filtro de autor que aplicar.
      String? uidF;
      try {
        uidF = _auth.userId;
      } catch (_) {}
      final filtroF =
          uidF == null ? '' : ' AND (user_id = ? OR user_id IS NULL)';
      final argsF = <Object?>[corteEpoch, if (uidF != null) uidF];
      // 1.51 (SYNC-OPT-01 reducida): el término IS NULL del
      // CAST caza el sello ILEGIBLE (strftime de un texto no
      // parseable da NULL y `NULL < ?` salía falso: la vía
      // manual tampoco rescataba esas ops, paridad con
      // enviadaDebeResetear). El término no degrada a ciegas:
      // la candidata pasa por la misma verificación de
      // siempre antes de degradarse.
      const filtroTiempo =
          "estado = 'enviada' AND (enviada_ts IS NULL OR "
          "CAST(strftime('%s', enviada_ts) AS INTEGER) IS NULL OR "
          "CAST(strftime('%s', enviada_ts) AS INTEGER) < ?)";
      final filasPrevias = await db.query('ops_queue',
          columns: ['op_uuid'],
          where: '$filtroTiempo$filtroF',
          whereArgs: argsF);
      if (filasPrevias.isEmpty) return 0;
      final candidatas = [
        for (final f in filasPrevias) '${f['op_uuid']}',
      ];
      // 1.37 (ASYNC-01, SYNC-02 adjudicado): ANTES de degradar
      // se verifica contra el servidor con el barrido de
      // confirmación de siempre. La degradación a ciegas
      // devolvía a 'pendiente' — y por tanto a CANCELABLE —
      // ops que el servidor ya había aplicado: cancelarlas
      // deshacía el efecto local y el servidor conservaba el
      // cobro (divergencia de dinero creada por la app). El
      // barrido aplica localmente lo que el servidor ya
      // decidió; solo se degrada la que el servidor no conoce
      // (ver uuidsADegradarTrasVerificacion). Si la
      // verificación no se pudo hacer, no se degrada ninguna.
      final barrido = await barridoConfirmacion(verificar: verificar);
      final aDegradar = uuidsADegradarTrasVerificacion(
        candidatas: candidatas,
        verificada: barrido.verificada,
        resueltasPorServidor: barrido.uuids.toSet(),
        enVuelo: barrido.enVuelo.toSet(),
      );
      if (aDegradar.isEmpty) return 0;
      // 1.48 (F1C-04): la degradación se trocea a 400 uuids por
      // UPDATE (el patrón de _diarioVolcarOps): un solo IN (...)
      // con miles de variables revienta en SQLite antiguos y el
      // catch general devolvía 0 sin degradar ninguna.
      // La degradación exige que la op SIGA en 'enviada' con
      // el corte vencido: entre la lectura y aquí el barrido
      // pudo resolverla (queda fuera por su nuevo estado).
      var degradadas = 0;
      for (var i = 0; i < aDegradar.length; i += 400) {
        final lote = aDegradar.sublist(
            i, i + 400 > aDegradar.length ? aDegradar.length : i + 400);
        final marcas = List.filled(lote.length, '?').join(',');
        degradadas += await db.update(
          'ops_queue',
          {'estado': 'pendiente', 'error': null},
          where: '$filtroTiempo AND op_uuid IN ($marcas)',
          whereArgs: [corteEpoch, ...lote],
        );
      }
      return degradadas;
    } catch (e) {
      // 1.49 (A1-23·a): el 0 se sigue devolviendo, con rastro.
      AppLog.error('sync', 'forzar_atascadas_fallo', d: '$e');
      return 0;
    }
  }

  /// 1.37 (ASYNC-01): costura pública de [_forzarAtascadas]
  /// para tests (mismo patrón que [barridoConfirmacion]):
  /// [verificar] sustituye la lectura en lote del servidor.
  Future<int> reactivarAtascadasVerificadas({
    Future<Map<String, ResultadoOpServidor>> Function(List<String> uuids)?
        verificar,
  }) =>
      _forzarAtascadas(verificar: verificar);

  /// Ciclo completo: push + pull (botón "Sincronizar ahora", al entrar).
  /// Repite el pull hasta que el watermark alcance al server_seq
  /// (pueden llegar cambios nuevos mientras se descarga).
  /// v1.2.5 (D14): [forzar] cancela el backoff ("Sincronizar ahora").
  /// v1.4.0: [onProgreso] callback opcional para feedback en vivo en la UI.
  /// v1.8.0 (Frente 5): devuelve el [SyncResultado] REAL de la
  /// corrida — si corrió o no (y por qué), subidos/bajados de ESTA
  /// corrida, error y pendientes restantes al cierre. Antes
  /// devolvía solo las reactivadas y tragaba el «no corrió» del
  /// lock: la UI rellenaba el hueco con contadores meta viejos y
  /// anunciaba «Todo estaba al día» sin haber sincronizado.
  /// SYNC-1 B-02: sonda de SOLO LECTURA del lock de SQLite
  /// entre isolates: true si la meta `sync_lock` trae un
  /// sello vigente (la misma regla de adquirirSyncLock:
  /// menos de [LocalDb.syncLockTimeoutMs] de edad y no más
  /// de esa ventana en el futuro). La usa la espera del
  /// run(forzar) para no rebotar contra un ciclo del
  /// Foreground Service que está a punto de soltar. Un
  /// error de lectura se lee como «no ocupado»: la espera
  /// es una cortesía, no una compuerta.
  Future<bool> _syncLockOcupadoPorOtro() async {
    try {
      final v = await _db.getMeta('sync_lock');
      if (v == null || v.isEmpty) return false;
      final ts = int.tryParse(v.split(':').first);
      if (ts == null) return false;
      final ahora = ahoraUtcReal().millisecondsSinceEpoch;
      return ahora - ts < LocalDb.syncLockTimeoutMs &&
          ts - ahora <= LocalDb.syncLockTimeoutMs;
    } catch (_) {
      return false;
    }
  }

  Future<SyncResultado> run({
    bool forzar = false,
    void Function(SyncProgress)? onProgreso,
    // 1.31 (campo 2026-11-09): el ciclo de ARRANQUE lleva
    // presupuesto total + cortacircuitos (la clase de
    // A4-D1, la misma del manifiesto): en red «en negro» el
    // pull dejaba de quemar timeouts tabla a tabla durante
    // minutos robándole el enlace a todo lo demás. Los
    // ciclos normales/manuales no llevan corte: corren
    // hasta completar o fallar de verdad.
    bool esArranque = false,
  }) async {
    final corteArranque = esArranque
        ? CorteManifiesto(
            presupuesto: const Duration(seconds: 60),
            maxFallosTransporte: 3)
        : null;
    // 1.34 Campo 2 (P-9, evidencia S19 de la Jornada 2):
    // la corrida MANUAL también lleva presupuesto — UNO
    // solo, GLOBAL y compartido por push, pull (tablas +
    // borrados + incidencias) y los reintentos del pull.
    // Antes la corrida manual no tenía corte en ninguna
    // pierna: contra una red colgada, el peor caso medido
    // era ~65–75 min solo de pull (3 intentos × ~25 min)
    // más la subida sin tope. 4 min acotan el gesto sin
    // estrangular un enlace lento pero vivo (las tablas
    // son páginas pequeñas; una corrida sana en 3G cabe).
    // El cortacircuitos de 3 fallos de transporte es el
    // mismo de siempre (lo alimenta _download por tabla).
    // Lo aplicado hasta el corte queda aplicado
    // (watermarks por tabla) y lo pendiente espera al
    // próximo ciclo: la idempotencia por op_uuid no se
    // toca. El manifiesto conserva SU corte propio de
    // 150 s (corre solo tras una corrida completa y una
    // vez al día; compartirle un presupuesto ya agotado
    // lo marcaría «intento fallido» hasta mañana).
    // El arranque conserva intacto su corte de 60 s.
    final corteManual = esArranque
        ? null
        : CorteManifiesto(
            presupuesto: const Duration(minutes: 4),
            maxFallosTransporte: 3);
    final cortePull = corteArranque ?? corteManual;
    var corteAgotadoCorrida = false;
    // v1.3.1 (E1): si es manual y hay un ciclo en curso, esperar hasta 30s.
    // SYNC-1 B-02: la espera mira TAMBIÉN el lock de SQLite:
    // _running es una bandera EN RAM de ESTE isolate — un
    // ciclo del Foreground Service (otro isolate) la dejaba
    // en false y el «Sincronizar ahora» entraba directo a
    // _conLock, rebotaba «en curso» y el usuario se quedaba
    // sin su sync aunque el otro ciclo terminara a los dos
    // segundos. La sonda lee la meta sync_lock (la misma
    // vigencia de 3 min de adquirirSyncLock), sin tocarla.
    if (forzar) {
      var espera = 0;
      while (espera < 30 &&
          (_running || await _syncLockOcupadoPorOtro())) {
        await Future.delayed(const Duration(seconds: 1));
        espera++;
      }
    }
    var reactivadas = 0;
    var subidos = 0;
    var bajados = 0;
    String? errorCorrida;
    // Auditoría Definitiva (B-6): marca de corte por lock.
    var cortadoPorLock = false;
    final noCorrio = await _conLock(() async {
      try {
        // v1.4.0: al forzar, reactivar ops atascadas en 'enviada' antes del push.
        if (forzar) {
          reactivadas = await _forzarAtascadas();
          if (reactivadas > 0) {
            _emitirProgreso(
                onProgreso,
                SyncProgress(
                    fase: SyncFase.verificando,
                    mensaje:
                        'Reintentando $reactivadas operaciones pendientes...'));
          }
        }
        // v1.3.3: reportar versión de la app (throttle interno; barato).
        unawaited(_auth.reportAppVersion());
        // v1.2.9+47: errores de push y pull por separado (Gemini).
        String? errPush;
        String? errPull;
        // 1.33: junto al mensaje (que sigue alimentando el
        // Diario y el resultado) se conserva el ErrorSync
        // clasificado: su CÓDIGO es lo que se persiste como
        // error de corrida (ver _persistirErrorCorrida).
        ErrorSync? errPushSync;
        ErrorSync? errPullSync;
        var pushOk = false;
        try {
          _emitirProgreso(
              onProgreso,
              const SyncProgress(
                  fase: SyncFase.subiendo,
                  mensaje: 'Subiendo operaciones...'));
          subidos = await _doPush(
              forzar: forzar, onProgreso: onProgreso, corte: cortePull);
          // (1.39, GS-06 sub-pieza i: en arranque cortePull
          // ES el corte de 60 s — antes el push de arranque
          // recibía corteManual, null por construcción en
          // arranque, y subía SIN presupuesto contra una red
          // en negro; en manual cortePull == corteManual y
          // nada cambia. Push y pull comparten el MISMO
          // presupuesto de la corrida, como en la manual.)
          // Auditoría Definitiva (A-2): «no lanzó» ya no basta
          // para dar el push por bueno: _uploadOps traga los
          // fallos del POST con bumps y _doPush retorna normal
          // con las ops golpeadas. El push solo es OK si no
          // dejó ni una op golpeada en esta corrida.
          pushOk = _ultimoPushLimpio;
        } catch (e) {
          // 1.39 (Argón GSYNC-TOTAL GS-03, pata 2): la sesión
          // muerta y la pérdida del lock NO se tragan como un
          // fallo de push más: suben a los `on SessionExpired`
          // / `on _CicloSinLock` de run(), que cierran la
          // corrida por su vía. Tragarlos aquí ejecutaba el
          // barrido y la pierna de perfil como ciclo zombi y
          // dejaba el on SessionExpired exterior inalcanzable.
          if (e is SessionExpired || e is _CicloSinLock) rethrow;
          final descPush = await _describeErrorVisible(e);
          errPush = descPush.mensaje;
          errPushSync = descPush;
          AppLog.error('sync', 'push_fallo', d: '$e');
        }
        // v1.8.0 (Frente 5, punto E): si el push murió ANTES de su
        // barrido interno (p. ej. falló la red a mitad del push),
        // la confirmación de las ops que el servidor ya aplicó no
        // queda rehén de ese fallo: barrido directo, tolerante
        // (si también falla la red, no se marca nada).
        if (!pushOk) {
          try {
            subidos += (await barridoConfirmacion()).confirmadas;
          } catch (_) {}
        }
        // 1.28 (M1-A1): punto de control del ciclo zombi —
        // si el push perdió el lock, no se sigue al pull.
        _exigirLockVivo();
        // v1.2.4: perfil (móvil/carnet) que no pudo subirse sin conexión.
        // Argón Acceso #5 (residual): con el candado vigente
        // para un no-dueño, el perfil TAMPOCO sube (es un canal
        // de escritura directo a Supabase que no pasa por
        // ops_queue ni por la puerta ACCESO_PAUSADO del
        // servidor). Las ops de la cola ya se retienen solas
        // (+6 h sin quemar intentos) y las fotos quedan FUERA
        // del candado por decisión S2 del diseño.
        try {
          if (AccesoBloqueoService.instance.vigente.value == null ||
              AuthService().isOwner) {
            await PerfilService.instance.sincronizarSiPendiente();
          }
        } catch (e) {
          // X1-02: ni siquiera el intento de la pierna de perfil
          // muere en silencio (el fallo de la subida en sí lo
          // registra PerfilService como perfil_sync_fallo).
          AppLog.error('perfil', 'perfil_pendiente_fallo', d: '$e');
        }
        // Pull repetido: si llegan cambios durante la descarga, seguir.
        bool completo = false;
        // 1.32 (O2F2S, F-2 adjudicado): foto del último intento
        // para diagnosticar tras el bucle si el ÚNICO motivo de
        // no sellar fue el espejo de clientes vacío (reacción:
        // forzar su re-descarga con mensaje propio).
        var ultimoWmCorrida = 0;
        var ultimosLegiblesCorrida = 0;
        // 1.50 (A1-04·a): avance POR INTENTO registrado
        // (bitácora + meta durable). La recomendada NO es
        // abortar por falta de progreso: el bucle conserva
        // sus 3 intentos con el presupuesto de 4 min y el
        // cortacircuitos de la corrida; lo que faltaba era
        // PODER VER cuánto avanzó cada intento para no
        // diagnosticar a ciegas un bucle que gira.
        final avanceIntentos = <Map<String, Object?>>[];
        for (var i = 0; i < 3; i++) {
          final bajadosAntesIntento = bajados;
          // 1.28 (M1-A1): cada intento de pull verifica que el
          // ciclo sigue siendo el dueño del lock.
          _exigirLockVivo();
          // 1.34 Campo 2 (P-9): con el presupuesto de la
          // corrida agotado no se abre otro intento de pull
          // (cada intento nuevo volvería a quemar timeouts
          // tabla a tabla contra la misma red muerta).
          if (cortePull != null && cortePull.agotado) {
            corteAgotadoCorrida = true;
            break;
          }
          try {
            // v1.8.0: sumar lo bajado en CADA intento (un intento
            // que avanza el watermark y falla después ya bajó
            // filas reales).
            bajados += await _doPull(corte: cortePull);
          } catch (e) {
            // 1.28 (M1-A1): la pérdida del lock no es un fallo
            // de pull reintentable: aborta el ciclo entero.
            // 1.39 (GS-03, pata 2): la sesión muerta tampoco:
            // sube al `on SessionExpired` de run() en vez de
            // quemar los 3 intentos del bucle como fallos de
            // bajada genéricos.
            if (e is SessionExpired || e is _CicloSinLock) rethrow;
            final descPull = await _describeErrorVisible(e);
            errPull = descPull.mensaje;
            errPullSync = descPull;
            AppLog.error(
                'sync', 'pull_fallo', d: 'intento=$i error=$e');
            avanceIntentos.add({
              'intento': i + 1,
              'bajados': bajados - bajadosAntesIntento,
              'error': '$e',
            });
            continue;
          }
          // 1.32 (O2F2S, Pieza 4): sin sesión válida no hay
          // más intentos que valgan: la bajada abortó en la
          // guarda de JWT y repetirla solo quema refrescos.
          if (_sinSesionEnCorrida) break;
          // H-08: «completo» se juzga con las tablas del rol.
          // Yunque B (YB-SYNC-03): y con la pasada de
          // incidencias de ESTE intento — su fallo ya no se
          // sella en verde aunque el watermark alcance.
          // 1.32 (O2F2S, Pieza 4a en su forma ADJUDICADA por
          // Argón, F-1/F-2): el juicio exige EN POSITIVO el
          // server_seq confirmado EN ESTA CORRIDA (devuelto
          // por la bajada, fuera de su catch) y un espejo de
          // clientes con filas legibles. Sin la lectura, la
          // meta vale 0 en una instalación limpia y el juicio
          // viejo comparaba 0 ≥ 0: el sello falso de la
          // incidencia Duany.
          final wm = await _db.getWatermarkMinimo(esAdmin: _esAdminSeguro);
          ultimoWmCorrida = wm;
          var legibles = 0;
          try {
            legibles = (await _db.conteoMirrorLegible('clientes')).legibles;
          } catch (_) {}
          ultimosLegiblesCorrida = legibles;
          // 1.48 (F1C-09): la señal de corrupción del espejo
          // (mirror_corruptas_<tabla>, que mantiene allMirror)
          // entra en el juicio: con filas corruptas no hay
          // sello aunque todo lo demás pase. La traducción a
          // forzar_redescarga ya corre al cierre (A-6) y cura
          // en el ciclo siguiente.
          var espejoSinCorruptas = true;
          try {
            final senalesC =
                await _db.metasValoresConPrefijo('mirror_corruptas_');
            final activasC =
                tablasEspejoActivasParaRol(_esAdminSeguro).toSet();
            espejoSinCorruptas = !senalesC.entries.any((e) =>
                (int.tryParse(e.value) ?? 0) > 0 &&
                activasC.contains(
                    e.key.replaceFirst('mirror_corruptas_', '')));
          } catch (_) {}
          final completoIntento = cicloCompleto(
              serverSeqConfirmado: _serverSeqConfirmadoEnCorrida,
              watermarkMinimo: wm,
              clientesLegibles: legibles > 0,
              incidenciasOk: _incidenciasOkUltimaPasada,
              espejoSinCorruptas: espejoSinCorruptas);
          avanceIntentos.add({
            'intento': i + 1,
            'bajados': bajados - bajadosAntesIntento,
            'watermark': wm,
            'legibles': legibles,
            'completo': completoIntento,
          });
          AppLog.info('sync', 'pull_intento',
              d: 'intento=${i + 1} '
                  'bajados=${bajados - bajadosAntesIntento} '
                  'wm=$wm legibles=$legibles '
                  'completo=$completoIntento');
          if (completoIntento) {
            completo = true;
            break;
          }
        }
        // A1-04·a: el avance por intento queda durable
        // para el diagnóstico (última corrida).
        try {
          await _db.setMeta(
              'diag_pull_intentos', jsonEncode(avanceIntentos));
        } catch (_) {}
        // v1.2.9+47: guardar estados separados (Gemini: manejar los 3 casos).
        await _db.setMeta('last_push_error', errPush ?? '');
        await _db.setMeta('last_pull_error', errPull ?? '');
        // 1.32 (O2F2S, Pieza 4b en su forma ADJUDICADA, F-2):
        // el sello ya quedó prohibido dentro de cicloCompleto
        // (condición positiva: sin clientes legibles no hay
        // «completo»). Aquí solo se DIAGNOSTICA ese caso — el
        // ciclo alcanzó el watermark confirmado y las
        // incidencias pasaron, pero el espejo de clientes
        // quedó vacío — para reaccionar con mensaje propio y
        // forzar la re-descarga de clientes en el próximo
        // ciclo. Se evalúa antes de la cadena de veredictos.
        final ssConfVeredicto = _serverSeqConfirmadoEnCorrida;
        final espejoVacioBloquea = !completo &&
            pushOk &&
            !_sinSesionEnCorrida &&
            ssConfVeredicto != null &&
            ssConfVeredicto > 0 &&
            ultimoWmCorrida >= ssConfVeredicto &&
            _incidenciasOkUltimaPasada &&
            ultimosLegiblesCorrida == 0;
        // 1.32 (O2F2S, adjudicación F-8): una tabla que antes
        // bajaba bien y lleva ≥3 pasadas con 404/403 tampoco
        // sella «completo» en silencio eterno (la Salud la
        // pinta roja; aquí el ciclo queda parcial con el
        // motivo visible).
        final tablaCaidaBloquea = completo &&
            pushOk &&
            !_sinSesionEnCorrida &&
            await _hayTablaCaidaPersistente();
        // v1.3.1 (E3): solo registrar error real, nunca un estado
        // informativo que la UI interpreta como fallo.
        // Auditoría Definitiva (A-2): el sello «sincronizado» y
        // la limpieza del error exigen TAMBIÉN un push limpio —
        // antes esta rama mandaba sola y sellaba en verde un
        // ciclo cuya subida había fallado con bumps (el error
        // quedaba borrado y el aviso de éxito sonaba igual).
        if (_sinSesionEnCorrida) {
          // 1.32 (O2F2S, Pieza 4a): la sesión no es válida —
          // error VISIBLE y persistido, jamás éxito vacío.
          // Es el desenlace que la incidencia Duany no tuvo:
          // su teléfono selló «al día» con la sesión muerta.
          errorCorrida = mensajeSesionInvalida;
          await _cerrarCorridaPorSesionMuerta(
              subidos > 0 || bajados > 0
                  ? EstadoCorrida.parcial
                  : EstadoCorrida.fallida,
              subidos: subidos,
              bajados: bajados);
        } else if (espejoVacioBloquea) {
          const msgEspejoVacio =
              'El teléfono quedó sin clientes aunque el servidor '
              'tiene datos: se forzará la re-descarga de clientes '
              'en el próximo ciclo.';
          await _db.setMeta('forzar_redescarga_clientes', '1');
          await _persistirErrorCorridaSeguro(
              codigo: 'espejo_vacio', pierna: 'bajada');
          errorCorrida = msgEspejoVacio;
          _diarioVeredicto(EstadoCorrida.parcial,
              subidos: subidos,
              bajados: bajados,
              motivo: msgEspejoVacio,
              error: msgEspejoVacio);
        } else if (tablaCaidaBloquea) {
          // 1.32 (F-8): sin sello completo con una tabla
          // caída de forma persistente; el detalle vive en
          // la Salud de sincronización (rojo con su nota).
          const msgCaida =
              'Una tabla que antes bajaba bien lleva varias '
              'pasadas sin aparecer en el servidor. Revisa la '
              'Salud de la sincronización.';
          await _persistirErrorCorridaSeguro(
              codigo: 'tabla_caida',
              pierna: 'bajada',
              tablasClaves: await _clavesTablasBajadaEnRojo());
          errorCorrida = msgCaida;
          _diarioVeredicto(EstadoCorrida.parcial,
              subidos: subidos,
              bajados: bajados,
              motivo: msgCaida,
              error: msgCaida);
        } else if (corteAgotadoCorrida && !completo) {
          // 1.34 Campo 2 (P-9): la corrida se detuvo por su
          // presupuesto global, no por un fallo de una pierna:
          // el veredicto lo dice con su nombre. Lo bajado
          // quedó aplicado (watermarks por tabla) y lo
          // pendiente sigue en su sitio para el próximo
          // ciclo; el sello de sync buena NO avanza.
          const msgCorte = 'La sincronización se detuvo al '
              'agotar su presupuesto de tiempo y red; lo que '
              'bajó quedó aplicado y el resto seguirá en el '
              'próximo ciclo.';
          await _persistirErrorCorridaSeguro(
              codigo: 'presupuesto_agotado', pierna: 'ciclo');
          errorCorrida = msgCorte;
          _diarioVeredicto(EstadoCorrida.parcial,
              subidos: subidos,
              bajados: bajados,
              motivo: msgCorte,
              error: msgCorte);
        } else if (completo && pushOk) {
          await _marcarOk();
          await _limpiarErrorCorrida();
          // v1.3.4 (Ítem 6 Capa 1, Argón): reconciliación silenciosa
          // diaria por manifiesto: 1 vez/día, solo con la cola limpia;
          // nunca bloquea ni lanza.
          // 1.28 (M1-A2/MANIFIESTO-SF): se ESPERA dentro del
          // candado (antes salía con unawaited y seguía corriendo
          // tras liberarse el lock, comparando contra un espejo
          // en movimiento: divergencias falsas y re-descargas
          // caras). Dentro del ciclo, el espejo está quieto y el
          // latido mantiene el lock vivo; es 1 vez al día.
          // SYNC-1 B-01: pero NO en el arranque ni en la sync
          // manual interactiva (forzar): la pasada completa
          // son 44 tablas × 8 buckets = 352 POST a la RPC
          // dentro del candado, y en esas dos vías el usuario
          // está ESPERANDO el ciclo (el arranque con su
          // presupuesto de 60 s lo quemaba entero en hashes).
          // La diaria sigue corriendo en los run() ordinarios
          // (el ciclo programado/de fondo), y la vía bajo
          // demanda queda viva en comprobarManifiestoAhora
          // (Salud/Reparar). Compromiso asumido: si un
          // teléfono solo sincronizara a mano, la diaria se
          // retrasa hasta su próximo ciclo ordinario — la
          // semanal forzada de verificarManifiesto y el
          // botón de Salud cubren ese hueco.
          if (!esArranque && !forzar) {
            await manifiestoDiarioSiToca();
          }
          _diarioVeredicto(EstadoCorrida.completa,
              subidos: subidos, bajados: bajados);
        } else if (completo) {
          // Auditoría Definitiva (A-2): la bajada SÍ alcanzó el
          // watermark, pero la subida dejó ops golpeadas (o
          // lanzó): el ciclo NO se sella ni limpia el error —
          // queda el motivo de la subida para la UI y el sello
          // last_sync_ok no avanza con trabajo sin enviar.
          final msgPushSucio = errPush ??
              'La descarga terminó, pero la subida dejó '
                  'operaciones sin enviar; se reintentarán en '
                  'el próximo ciclo.';
          // 1.33: sin excepción clasificada (ops golpeadas
          // sin lanzar), el código es el del desenlace.
          await _persistirErrorCorridaSeguro(
              codigo: errPushSync?.codigo ?? 'subida_incompleta',
              pierna: 'subida');
          errorCorrida = msgPushSucio;
          _diarioVeredicto(EstadoCorrida.parcial,
              subidos: subidos,
              bajados: bajados,
              motivo: msgPushSucio,
              error: msgPushSucio);
        } else if (errPush != null) {
          await _persistirErrorCorridaSeguro(
              codigo: errPushSync?.codigo ?? 'desconocido',
              pierna: 'subida');
          // B-8: el fallo es de la SUBIDA de ops ya encoladas:
          // los datos están guardados en el teléfono por
          // construcción — se declara la persistencia real.
          // SYNC-1 A-05 (pata a): se emite el error YA
          // clasificado (errPushSync, el ErrorSync de la
          // descripción del push): antes se RE-traducía el
          // mensaje humano (errPush es descPush.mensaje, un
          // texto ya traducido) y la fase de error podía decir
          // otra cosa que el registro persistido de arriba,
          // como si fueran dos fallos distintos. La traducción
          // queda solo de respaldo para el caso sin clasificar.
          _emit(SyncPhase.error,
              error: errPushSync ??
                  traducirErrorSync(errPush,
                      persistenciaConfirmada: true));
          errorCorrida = errPush;
          _diarioVeredicto(EstadoCorrida.fallida,
              subidos: subidos,
              bajados: bajados,
              motivo: errPush,
              error: errPush);
          // SYNC-1 A-05 (pata b): ya NO hay return temprano —
          // como el catch genérico, el error se deja ver 2 s y
          // la corrida cae a la cola común de abajo (idle con
          // resumen, pull protegido y refresco sin-escritura).
          // El return saltaba los tres: un rechazo que pedía
          // pull protegido en una corrida con la subida rota
          // no se pisaba hasta el ciclo siguiente.
          await Future.delayed(const Duration(seconds: 2));
        } else if (errPull != null) {
          await _persistirErrorCorridaSeguro(
              codigo: errPullSync?.codigo ?? 'desconocido',
              pierna: 'bajada',
              tablasClaves: await _clavesTablasBajadaEnRojo());
          errorCorrida = errPull;
          _diarioVeredicto(
              subidos > 0 || bajados > 0
                  ? EstadoCorrida.parcial
                  : EstadoCorrida.fallida,
              subidos: subidos,
              bajados: bajados,
              motivo: errPull,
              error: errPull);
        } else if (!_incidenciasOkUltimaPasada) {
          // Yunque B (YB-SYNC-03): la bajada principal llegó
          // al watermark pero la pasada de incidencias falló
          // en los intentos: la corrida no es completa y el
          // veredicto lo dice con su nombre (el sello
          // last_sync_ok no se escribe y el error queda para
          // la UI; el detalle técnico vive en
          // last_pull_incidencias_error y en los wm_err_ de
          // cada tabla de incidencias).
          const msgIncidencias = 'La descarga de incidencias '
              'falló; se reintentará en el próximo ciclo.';
          AppLog.error('sync', 'corrida_incidencias_fallo',
              d: _errorIncidenciasUltimaPasada ?? '');
          await _persistirErrorCorridaSeguro(
              codigo: 'descarga_incidencias', pierna: 'incidencias');
          errorCorrida = msgIncidencias;
          _diarioVeredicto(EstadoCorrida.parcial,
              subidos: subidos,
              bajados: bajados,
              motivo: msgIncidencias,
              error: msgIncidencias);
        } else if (!pushOk) {
          // 1.48 (F1C-10): DOBLE fallo sin excepciones (push
          // sucio + pull incompleto): las ramas de push exigen
          // completo o errPush y la cadena caía al else final,
          // que registraba solo la bajada (y last_push_error ya
          // se había escrito '' arriba): soporte perseguía la
          // pierna equivocada. Aquí el veredicto nombra AMBAS
          // piernas y el rastro de la subida no se borra.
          const msgDoble = 'La subida dejó operaciones sin '
              'enviar y la descarga quedó incompleta; ambas se '
              'reintentarán en el próximo ciclo.';
          await _db.setMeta('last_push_error',
              'La subida dejó operaciones sin enviar');
          await _persistirErrorCorridaSeguro(
              codigo: 'bajada_incompleta',
              pierna: 'bajada',
              tablasClaves: await _clavesTablasBajadaEnRojo());
          errorCorrida = msgDoble;
          _diarioVeredicto(EstadoCorrida.parcial,
              subidos: subidos,
              bajados: bajados,
              motivo: msgDoble,
              error: msgDoble);
        } else {
          // 1.28 (M1-A7/R1M1-H2): push OK y pull SIN
          // excepciones pero INCOMPLETO (el watermark no
          // alcanzó al server_seq tras los 3 intentos): NO se
          // sella OK. Antes este camino marcaba _marcarOk y
          // borraba last_sync_error igual que un ciclo
          // completo, y el sello «última sync buena» mentía
          // con la descarga a medias. Los sellos estrictos de
          // _doPull (last_pull_ok/ultimo_pull_ts) no se tocan:
          // ellos ya solo se escriben con la bajada limpia.
          // Yunque B (YB-SYNC-02): si el atasco tiene nombre
          // (tabla con filas sin verificar), el veredicto lo
          // dice: «incompleta» a secas no le servía a nadie
          // para saber QUÉ tabla quedó clavada.
          final atasco = await atascoSinVerificar();
          final msgIncompleto = 'La descarga quedó incompleta; '
              'se reintentará en el próximo ciclo.'
              '${atasco.nombre != null ? ' Tabla atascada: ${atasco.nombre}.' : ''}';
          // 1.33: el registro persiste el código con las
          // tablas de la bajada en rojo (la atascada sin
          // verificar se sigue nombrando en el mensaje
          // forense de aquí arriba y en el Diario).
          await _persistirErrorCorridaSeguro(
              codigo: 'bajada_incompleta',
              pierna: 'bajada',
              tablasClaves: await _clavesTablasBajadaEnRojo());
          // 1.51 (HÉROE, complemento de la adjudicación del
          // banco 1.50): a ESTA rama solo se llega con la
          // subida limpia y SIN excepciones de bajada — el
          // transporte quedó probado de punta a punta y el
          // residuo es de aplicación (filas sin verificar),
          // no de conexión. El sello SÍ avanza (sin sello ≠
          // sin conexión: «Última sincronización» ya no se
          // queda pintando el día anterior tras un «Todo
          // estaba al día»), pero el error persistido NO se
          // limpia: el héroe sigue nombrando la tabla
          // atascada. Las demás ramas sin sello conservan
          // su diseño deliberado (corte P-9, incidencias
          // YB-SYNC-03, subida sucia A-2, espejo vacío y
          // tabla caída F-8 no pasan por aquí).
          await _marcarOk();
          errorCorrida = msgIncompleto;
          _diarioVeredicto(EstadoCorrida.parcial,
              subidos: subidos,
              bajados: bajados,
              motivo: msgIncompleto,
              error: msgIncompleto);
        }
        // v1.0.17: resumen discreto de lo que realmente cambió.
        // v1.8.0: sale de los conteos de ESTA corrida (los que
        // devuelve _doPush/_doPull), no de la meta: last_downloaded
        // no lo escribe el pull silencioso y last_uploaded podía
        // ser de otra corrida.
        final resumen = (subidos == 0 && bajados == 0)
            ? 'Sin cambios'
            : [
                if (subidos > 0) '↑ $subidos enviado${subidos == 1 ? '' : 's'}',
                if (bajados > 0) '↓ $bajados nuevo${bajados == 1 ? '' : 's'}',
              ].join(' · ');
        _emit(SyncPhase.idle, resumen: resumen);
        // Cliente protegido (2026-10-26, A4): ídem que en pull().
        // 1.39 (Argón M4A-05): con el corte de la corrida
        // agotado, el drenado H-03 tampoco quema viajes
        // (anotaciones durables: el próximo ciclo las retoma).
        await _drenarProtegidoYRefresco(
            corteAgotado: cortePull?.agotado == true);
        // v1.5.0 (Bloque G): ciclo completo sin error de push →
        // avisar al gancho (confirmación de conversiones).
        // Auditoría Definitiva (A-2): el gancho de éxito solo
        // suena si la corrida cerró SIN error registrado —
        // antes se disparaba en todas las ramas que no salían
        // por el return temprano, también con la subida sucia
        // o la bajada incompleta.
        if (errorCorrida == null) _avisarSyncExitoso();
      } on _CicloSinLock {
        // 1.28 (M1-A1): ciclo zombi detenido — no es un error
        // del usuario ni se sella nada: el dueño nuevo del
        // lock está sincronizando y lo que falte lo retoma el
        // próximo ciclo.
        cortadoPorLock = true;
        AppLog.aviso('sync', 'ciclo_detenido_sin_lock');
        _emit(SyncPhase.idle);
        errorCorrida = 'La sincronización se interrumpió '
            'porque otro proceso tomó el relevo; se reintentará '
            'en el próximo ciclo.';
        _diarioVeredicto(EstadoCorrida.cortada,
            subidos: subidos,
            bajados: bajados,
            motivo: errorCorrida);
      } on SessionExpired {
        _sesionVencida();
        // Fase 1 (SYNC-06): la sesión expirada EN VUELO
        // también persiste su código en el registro — esta
        // rama cerraba la corrida solo en el Diario y el
        // error de sesión no existía para píldora ni héroe
        // (el sello de _doPull cubre la expiración detectada
        // en la bajada; la que vuela en la subida o entre
        // fases solo pasaba por aquí).
        await _persistirErrorCorridaSeguro(
            codigo: 'sesion_invalida', pierna: 'sesion');
        _emit(SyncPhase.idle);
        errorCorrida = 'La sesión venció. Entra de nuevo.';
        _diarioVeredicto(EstadoCorrida.fallida,
            subidos: subidos,
            bajados: bajados,
            motivo: errorCorrida,
            error: errorCorrida);
      } catch (e) {
        final errSync = await _describeErrorVisible(e);
        await _persistirErrorCorridaSeguro(
            codigo: errSync.codigo, pierna: 'ciclo');
        _emit(SyncPhase.error, error: errSync);
        errorCorrida = errSync.mensaje;
        _diarioVeredicto(EstadoCorrida.fallida,
            subidos: subidos,
            bajados: bajados,
            motivo: errSync.mensaje,
            error: errSync.mensaje);
        await Future.delayed(const Duration(seconds: 2));
        _emit(SyncPhase.idle);
      }
    },
        tipoCorrida: TipoCorrida.completa,
        origenCorrida:
            esArranque ? OrigenCorrida.automatica : OrigenCorrida.manual,
        disparadorCorrida: esArranque ? 'arranque' : 'boton');
    if (noCorrio != null) {
      return SyncResultado.noCorrio(noCorrio);
    }
    // S2: fotos fuera del candado (ver _lanzarFotosIncidencias).
    _lanzarFotosIncidencias();
    // A-6: autocura del espejo corrupto al cerrar el ciclo.
    await _marcarRedescargaPorCorruptas();
    // Pendientes al cierre, contados de la cola real: el resumen
    // de la UI se construye con esto y jamás dirá «al día» si
    // queda algo por sincronizar.
    final conteo = await _conteoPendientesSeguro();
    final fueraCola = await _conteoFueraColaSeguro();
    return SyncResultado(
      corrio: true,
      subidos: subidos,
      bajados: bajados,
      error: errorCorrida,
      reactivadas: reactivadas,
      pendientesRestantes: conteo.total,
      esperandoConfirmacion: conteo.esperandoConfirmacion,
      porSubir: conteo.porSubir,
      conError: conteo.conError,
      deOtroUsuario: conteo.deOtroUsuario,
      trabajoFueraCola: fueraCola.total,
      conteoIndeterminado:
          conteo.indeterminado || fueraCola.indeterminado,
      cortadoPorLock: cortadoPorLock,
    );
  }

  /// Auditoría Definitiva (A-6): traduce la señal de
  /// corrupción del espejo en la orden de re-descarga que el
  /// pull ya consume. `allMirror` mantiene la meta
  /// `mirror_corruptas_<tabla>` con el conteo de filas cuyo
  /// JSON no decodifica; hasta hoy esa señal solo pintaba el
  /// semáforo de Salud: el manifiesto compara solo `sync_seq`,
  /// así que una fila dañada con el seq correcto no divergía
  /// jamás y la corrupción era eterna. Aquí, al cerrar el
  /// ciclo, cada tabla señalada de la lista canónica recibe
  /// `forzar_redescarga_<tabla>` y el próximo pull la re-baja
  /// entera: la fila vuelve con datos frescos (autocura).
  /// Nunca lanza: es un cierre, no un paso del ciclo.
  Future<void> _marcarRedescargaPorCorruptas() async {
    try {
      final senales =
          await _db.metasValoresConPrefijo('mirror_corruptas_');
      for (final e in senales.entries) {
        final n = int.tryParse(e.value) ?? 0;
        if (n <= 0) continue;
        final tabla =
            e.key.replaceFirst('mirror_corruptas_', '');
        if (!tablasEspejo.contains(tabla)) continue;
        await _db.setMeta('forzar_redescarga_$tabla', '1');
        AppLog.aviso('sync', 'espejo_corrupto_redescarga',
            d: 'tabla=$tabla filas=$n');
      }
    } catch (_) {}
  }

  /// Costura de test (A-6): el consumidor de autocura sin
  /// tener que correr un ciclo entero.
  @visibleForTesting
  Future<void> marcarRedescargaPorCorruptasParaTest() =>
      _marcarRedescargaPorCorruptas();

  /// Conteo de pendientes al cierre de una corrida.
  /// Yunque B (YB-TRA-01): TRIESTADO. Antes, ante cualquier
  /// error devolvía ceros y el resultado decía «Todo estaba
  /// al día», el push cancelaba el aviso de pendientes y
  /// WorkManager daba la subida por hecha: error ≠ cero
  /// (regla de la casa). Ahora el fallo se marca
  /// [indeterminado], queda en el registro y los consumidores
  /// lo tratan como «no se sabe: reintentar».
  Future<
      ({
        int total,
        int esperandoConfirmacion,
        int porSubir,
        int conError,
        int deOtroUsuario,
        bool indeterminado
      })> _conteoPendientesSeguro() async {
    try {
      String? uid;
      try {
        uid = _auth.userId;
      } catch (_) {}
      final c = await _db.conteoPendientesSync(uid);
      return (
        total: c.esperandoConfirmacion +
            c.porSubir +
            c.conError +
            c.deOtroUsuario,
        esperandoConfirmacion: c.esperandoConfirmacion,
        porSubir: c.porSubir,
        conError: c.conError,
        deOtroUsuario: c.deOtroUsuario,
        indeterminado: false,
      );
    } catch (e) {
      AppLog.error('sync', 'conteo_pendientes_fallo', d: '$e');
      return (
        total: 0,
        esperandoConfirmacion: 0,
        porSubir: 0,
        conError: 0,
        deOtroUsuario: 0,
        indeterminado: true,
      );
    }
  }

  /// 1.36 (136-142): el conteo de trabajo fuera de la cola
  /// para el [SyncResultado], con la misma disciplina que
  /// [_conteoPendientesSeguro]: si la lectura falla, el
  /// resultado sale con conteoIndeterminado — jamás un
  /// «al día» sobre un cero fingido.
  Future<({int total, bool indeterminado})>
      _conteoFueraColaSeguro() async {
    try {
      final c = await _db.conteoTrabajoFueraCola();
      return (total: c.total, indeterminado: false);
    } catch (e) {
      AppLog.error('sync', 'conteo_fuera_cola_fallo', d: '$e');
      return (total: 0, indeterminado: true);
    }
  }

  /// v1.2.8 (Paso 1): sincroniza solo las tablas del scope (pull parcial).
  /// El Push NO se filtra por scope (corrección Gemini): siempre es global
  /// para no violar FKs en el servidor.
  /// 1.22 GY-06: devuelve si el ciclo CORRIÓ sin error (para
  /// que la UI no anuncie «actualizado» cuando no hubo
  /// conexión o el lock estaba ocupado).
  /// 1.22 (campo, botón Recargar de Servicios): resultado
  /// DETALLADO — la UI distingue «corrió y actualizó»,
  /// «corrió sin cambios», «NO corrió» (lock ocupado o sin
  /// sesión, con el motivo) y «corrió con error». Antes
  /// Servicios infería el éxito comparando ultimo_pull_ts y
  /// todo lo que no fuera un ciclo completo y exitoso se
  /// anunciaba como «Sin conexión», también cuando el ciclo
  /// ni siquiera corrió porque ya había uno en curso.
  Future<ResultadoScopeDetallado> sincronizarScopeDetallado(
      String scope) async {
    // 1.51 (SYNC-OPT-11): operación externa — el mapa de la
    // corrida nace limpio.
    _resetMapaCorrida();
    // H-08: el alcance también se intersecta con el rol.
    final tablas = SyncScope.resolver(scope, esAdmin: _esAdminSeguro);
    if (tablas.isEmpty) {
      return (
        corrio: false,
        error: false,
        bajados: 0,
        motivo: null,
        cortado: false,
        parcial: false,
        fallidas: 0
      );
    }
    var errorEnCiclo = false;
    // Auditoría Definitiva (B-6): marca de corte por lock.
    var cortadoScope = false;
    var bajadosScope = 0;
    // 1.34 Campo 2 (P-7/T-3): las filas fallidas del
    // alcance viven fuera del cierre para que el
    // RESULTADO las declare (antes el alcance parcial se
    // anunciaba «Sincronizado» y devolvía error=false).
    var fallidasScope = 0;
    // 1.37 (ASYNC-03, SYNC-03 adjudicado): el veredicto del
    // push global del alcance, leído tras _doPush como ya
    // hacen run() y push(). Sin él, una subida golpeada con
    // la bajada limpia sellaba «Sincronizado» y disparaba el
    // gancho de éxito sobre una premisa falsa.
    var pushLimpioScope = true;
    // 1.39 (Argón M4A-01): la bajada del alcance confirmó el
    // cursor del servidor en esta corrida (se calcula dentro
    // del candado, del valor de retorno de _download).
    var seqScopeOk = true;
    final noCorrioScope = await _conLock(() async {
      // 1.39 (Argón M4A-05): la bajada del alcance también
      // lleva el corte global de la casa (4 min / 3 fallos
      // de transporte): sus bloques de cola (borrados de
      // GymPedia/Guía, estado de ops) paginaban sin tope.
      final corteScope = CorteManifiesto(
          presupuesto: const Duration(minutes: 4),
          maxFallosTransporte: 3);
      try {
        // Push global primero (nunca filtrado por scope).
        await _doPush();
        pushLimpioScope = _ultimoPushLimpio;
        // Pull solo de las tablas del scope.
        _emit(SyncPhase.downloading);
        // v1.3.1 (B5): las incidencias usan métodos dedicados, no _download.
        const tablasIncidencias = {
          'incidencia_tipos',
          'incidencias',
          'incidencia_eventos',
        };
        var n = 0;
        if (tablas.any(tablasIncidencias.contains)) {
          // Panel campo Recargar (2026-11-03): los conteos de
          // la rama de incidencias también alimentan n (antes
          // bajados salía 0 aunque bajaran incidencias).
          // 1.48 (F1C-08): los pulls de incidencias del alcance
          // corren con el MISMO corte que la bajada (antes solo
          // _download lo recibía y las cuatro sub-bajadas
          // paginaban sin presupuesto).
          // 1.51 (SYNC-OPT-11): compuerta del mapa, como en el
          // pull completo — orden corte→mapa (con el corte
          // agotado ni el GET del mapa se paga) y el mapa es el
          // de la corrida (si nadie lo leyó en esta operación,
          // se lee una vez). SessionExpired al leerlo propaga
          // a la rama de sesión del alcance, sin sub-bajadas
          // y sin avance de watermarks.
          if (!corteScope.agotado) {
            final lecturaCorrida = await _mapaDeLaCorrida();
            if (await _debenBajarIncidencias(lecturaCorrida?.mapa)) {
              n += await _pullTiposIncidencia(corte: corteScope);
              n += await _pullIncidencias(corte: corteScope);
              n += await _pullIncidenciasComentarios(
                  corte: corteScope);
              n += await _pullIncidenciasFotos(corte: corteScope);
            } else {
              AppLog.info('sync', 'incidencias_scope_saltadas_mapa',
                  d: 'alcance=$scope: el mapa no trae novedad');
            }
          }
          // Argón 1.21 (pregunta 1): NO se llama a
          // _pullIncidenciasHistorial(): la tabla
          // sync_incidencias_historial no existe en Supabase y
          // cada ciclo quemaba un GET condenado a 404. La UI
          // sigue mostrando el historial LOCAL
          // (incidencias_historial); el puente conserva
          // incidencia_eventos en gym.db como bitácora.
        }
        // Tablas normales vía _download.
        final tablasNormales =
            tablas.where((t) => !tablasIncidencias.contains(t)).toList();
        // (El desglose por tabla de la corrida vive en el
        // diario desde M1: resScope.porTabla ya no alimenta
        // ninguna meta.)
        // 1.39 (Argón M4A-01): el server_seq confirmado de
        // la bajada del alcance, del VALOR DE RETORNO de
        // _download (null si la lectura de sync_estado
        // falló). Solo hay confirmación que exigir cuando el
        // alcance bajó tablas normales: un alcance de solo
        // incidencias no pasa por _download en su bajada.
        int? seqScope;
        if (tablasNormales.isNotEmpty) {
          final resScope = await _download(
              tablasFiltro: tablasNormales, corte: corteScope);
          n += resScope.aplicadas;
          fallidasScope = resScope.fallidas;
          seqScope = resScope.serverSeqConfirmado;
        }
        seqScopeOk = tablasNormales.isEmpty ||
            (seqScope != null && seqScope > 0);
        // 1.39 (Argón M4A-01): con la sesión muerta la bajada
        // no ocurrió (_download vuelve con 0/0 y seq null):
        // el alcance corta como _doPull — sin sellos, sin
        // resumen de éxito y con el error de sesión.
        final sesionMuertaScope = _sinSesionEnCorrida;
        // 1.28 (M1-A7/R1M1-H5): los sellos del alcance siguen
        // la MISMA regla que _doPull (M3-H03): solo con la
        // bajada limpia (fallidas == 0). Antes se escribían
        // sin mirar las filas fallidas del alcance.
        // 1.39 (M4A-01): y con sesión viva y cursor
        // confirmado, como el sello de _doPull.
        if (fallidasScope == 0 && !sesionMuertaScope && seqScopeOk) {
          await _db.setMeta('last_pull_scope_ok', isoHabana(ahoraHabana()));
        }
        bajadosScope = n;
        // v1.3.1 (E5): scope sync es manual, siempre refleja el ciclo real.
        await _db.setMeta('last_downloaded', '$n');
        await _db.setMeta('last_scope', scope);
        // (1.32: total_bajados ya no se acumula aquí — la meta
        // jubilada ultimo_pull_detalle salió con M1; el diario
        // es la fuente del detalle y de los conteos.)
        final tsPullScope = isoHabana(ahoraHabana());
        // 1.28 (M1-A7/R1M1-H5): ultimo_pull_ts también se
        // sella solo con la bajada del alcance limpia.
        // 1.35 (SP-00): y solo si el alcance incluye
        // CLIENTES — el sello global significa «el
        // Directorio bajó completo»; un alcance de
        // papelera o servicios no puede prometer eso.
        if (fallidasScope == 0 &&
            !sesionMuertaScope &&
            seqScopeOk &&
            tablas.contains('clientes')) {
          await _db.setMeta('ultimo_pull_ts', tsPullScope);
        }
        // v1.3.5: resumen con nombre amigable del alcance (no claves técnicas).
        final nombreScope = {
          'papelera': 'papelera',
          'clientes': 'clientes',
          'pagos': 'pagos',
          'cobrar': 'cobros',
          'suplementos': 'suplementos',
          'servicios': 'servicios',
          'arqueo': 'arqueo de caja', // v1.3.6
          'incidencias_sync': 'incidencias de sync', // v1.3.6
        }[scope] ?? scope;
        // 1.37 (ASYNC-03): el resumen «Sincronizado» exige
        // TAMBIÉN el push limpio; con la subida golpeada el
        // resumen lo dice, aunque la bajada viniera limpia.
        _emit(SyncPhase.idle,
            resumen: sesionMuertaScope
                ? mensajeSesionInvalida
                : fallidasScope > 0
                    ? 'Bajada parcial de $nombreScope: '
                        '$fallidasScope filas no bajaron'
                    : !pushLimpioScope
                        ? 'La subida dejó operaciones sin subir '
                            'en $nombreScope'
                        : !seqScopeOk
                            ? 'La bajada no confirmó el cursor '
                                'del servidor en $nombreScope'
                            : n == 0
                                ? 'Sin cambios en $nombreScope'
                                : 'Sincronizado: $nombreScope ($n)');
        // Cliente protegido (2026-10-26, A4): el alcance no trae
        // todas las tablas; el pull extra garantiza que el espejo
        // del cliente quede pisado aunque el alcance no lo cubra.
        // 1.39 (Argón M4A-05): con el corte agotado, el
        // drenado H-03 tampoco quema viajes.
        await _drenarProtegidoYRefresco(corteAgotado: corteScope.agotado);
        // Fase 1 (SYNC-07): el alcance entra en el registro
        // único, como los demás puntos de entrada. Con filas
        // fallidas persiste su bajada_incompleta y el gancho
        // de éxito NO suena (sonaba incondicional: las
        // conversiones y la republicación corrían sobre una
        // bajada del alcance a medias); limpio, el gancho
        // corre y la limpieza es la condicionada al alcance
        // (un alcance parcial no limpia a ciegas el registro
        // global).
        if (sesionMuertaScope) {
          // 1.39 (Argón M4A-01): con la sesión muerta el
          // alcance corta como _doPull/pull: el error de
          // sesión se persiste, el resultado declara error
          // y ni la limpieza ni el gancho corren.
          errorEnCiclo = true;
          await _persistirErrorCorrida(
              codigo: 'sesion_invalida', pierna: 'sesion');
        } else if (fallidasScope > 0) {
          await _persistirErrorCorrida(
              codigo: 'bajada_incompleta',
              pierna: 'bajada',
              tablasClaves: tablasNormales);
        } else if (!pushLimpioScope) {
          // 1.37 (ASYNC-03): la bajada vino limpia pero la
          // SUBIDA dejó ops golpeadas: el error se persiste
          // desde esta vía (antes no se persistía), el
          // registro previo no se limpia y el gancho de
          // éxito NO suena.
          await _persistirErrorCorrida(
              codigo: 'subida_incompleta', pierna: 'subida');
        } else if (!seqScopeOk) {
          // 1.39 (Argón M4A-01): bajada limpia pero sin el
          // cursor confirmado (sync_estado falló): tampoco
          // es éxito — error persistido, sin limpieza y sin
          // gancho, como en pull().
          await _persistirErrorCorrida(
              codigo: 'bajada_incompleta',
              pierna: 'bajada',
              tablasClaves: tablasNormales);
        } else {
          await _limpiarErrorCorridaSiTablasDentroDe(tablas);
          // v1.5.0 (Bloque G): el push del alcance es global → el
          // gancho de fin de sync también corre aquí.
          _avisarSyncExitoso();
        }
        // 1.32 (O2F2S, M1): veredicto del alcance en el diario.
        // 1.37 (ASYNC-03): «completa» exige también el push
        // limpio, como en run() y push().
        // 1.39 (M4A-01): con la sesión muerta la corrida del
        // alcance es fallida, y «completa» exige además el
        // cursor confirmado de la bajada.
        if (sesionMuertaScope) {
          await _cerrarCorridaPorSesionMuerta(EstadoCorrida.fallida,
              bajados: bajadosScope, persistir: false);
        } else {
          final alcanceCompleto = alcanceSellableComoExito(
                  fallidasScope: fallidasScope,
                  pushLimpio: pushLimpioScope) &&
              seqScopeOk;
          _diarioVeredicto(
              alcanceCompleto
                  ? EstadoCorrida.completa
                  : EstadoCorrida.parcial,
              bajados: bajadosScope,
              motivo: alcanceCompleto
                  ? null
                  : fallidasScope > 0
                      ? 'Alcance con $fallidasScope filas fallidas'
                      : !pushLimpioScope
                          ? 'Alcance con la subida incompleta'
                          : 'La bajada no confirmó el cursor '
                              'del servidor');
        }
      } on _CicloSinLock {
        // 1.28 (M1-A1): mismo cierre silencioso que push/pull.
        // Perder el candado a mitad del alcance NO es un error
        // visible (el catch genérico pintaría «Instance of
        // '_CicloSinLock'»): el ciclo se corta, no se sella
        // nada y el proceso relevo sigue con el suyo.
        // B-6: el cierre silencioso se mantiene (deliberado),
        // pero el resultado lo DECLARA en su marca `cortado`.
        cortadoScope = true;
        _diarioVeredicto(EstadoCorrida.cortada, bajados: bajadosScope);
        _emit(SyncPhase.idle);
      } on SessionExpired {
        // SYNC-1 A-08: el alcance NO capturaba la expiración
        // que VUELA (la de _doPush/_uploadOps o la de los
        // pulls de incidencias vía _getAuth): caía en el
        // catch genérico, que la traducía como error
        // desconocido y — lo grave — nunca llamaba a
        // _sesionVencida(): la sesión muerta no cerraba la
        // sesión local ni mandaba al login. La vía de la
        // bandera _sinSesionEnCorrida cubre la muerte SIN
        // lanzar (la bajada que vuelve 0/0); esta rama es su
        // espejo para la que lanza, igual que en run().
        errorEnCiclo = true;
        _sesionVencida();
        await _persistirErrorCorrida(
            codigo: 'sesion_invalida', pierna: 'sesion');
        _emit(SyncPhase.idle);
        await _cerrarCorridaPorSesionMuerta(EstadoCorrida.fallida,
            bajados: bajadosScope, persistir: false);
      } catch (e) {
        errorEnCiclo = true;
        final errSync = await _describeErrorVisible(e);
        // Fase 1 (SYNC-07): el alcance que lanza también
        // deja su código en el registro (antes solo vivía
        // en el Diario y en la emisión fugaz de la fase).
        await _persistirErrorCorrida(
            codigo: errSync.codigo, pierna: 'ciclo');
        _emit(SyncPhase.error, error: errSync);
        _diarioVeredicto(EstadoCorrida.fallida,
            bajados: bajadosScope,
            motivo: errSync.mensaje,
            error: errSync.mensaje);
        await Future.delayed(const Duration(seconds: 2));
        _emit(SyncPhase.idle);
      }
    },
        tipoCorrida: TipoCorrida.scope,
        origenCorrida: OrigenCorrida.manual,
        disparadorCorrida: 'alcance:$scope');
    // S2: fotos fuera del candado (ver _lanzarFotosIncidencias).
    if (noCorrioScope == null) _lanzarFotosIncidencias();
    return (
      corrio: noCorrioScope == null,
      error: errorEnCiclo,
      bajados: bajadosScope,
      motivo: noCorrioScope,
      cortado: cortadoScope,
      // 1.37 (ASYNC-03): parcial también si el push del
      // alcance dejó ops golpeadas (sincronizarScope, el
      // llamador booleano, ya no anuncia éxito en ese caso).
      // 1.39 (M4A-01): y si la bajada no confirmó el cursor.
      // 1.48 (F1C-08): y si el ciclo se CORTÓ por lock — antes
      // el corte no tocaba ninguna de las tres señales y el
      // wrapper booleano devolvía true contra su contrato.
      parcial: cortadoScope ||
          fallidasScope > 0 ||
          !pushLimpioScope ||
          !seqScopeOk,
      fallidas: fallidasScope,
    );
  }

  /// Compatibilidad GY-06: true solo si el ciclo corrió
  /// sin error (ver sincronizarScopeDetallado).
  Future<bool> sincronizarScope(String scope) async {
    final r = await sincronizarScopeDetallado(scope);
    // P-7/T-3: una bajada parcial tampoco es un éxito
    // completo para los llamadores booleanos.
    return r.corrio && !r.error && !r.parcial;
  }

  /// ¿Hay sesión activa? Defensivo: si el acceso a la sesión
  /// lanza (p. ej. Supabase sin inicializar en tests), se lee como
  /// «sin sesión» — fail-closed, nunca como sesión válida.
  bool get _haySesion {
    try {
      return _auth.loggedIn;
    } catch (_) {
      return false;
    }
  }

  /// Ejecuta [fn] con el lock de sincronización entre isolates.
  /// Retorna null si el ciclo CORRIÓ; si no corrió, el
  /// [SyncMotivoNoCorrio] (v1.8.0, Frente 5: antes retornaba false
  /// y los llamadores lo tragaban — así nacía el resumen falso
  /// «Todo estaba al día» sin haber intentado sincronizar).
  /// NOTA: Solo los 4 puntos de entrada públicos (run, push, pull,
  /// sincronizarScope) usan _conLock. Los métodos internos (_doPush,
  /// _doPull, _download) NUNCA lo adquieren, así evitan auto-bloqueo.
  /// La bandera _running evita reentrada en el mismo isolate.
  /// v1.3-r3: el lock lleva owner UUID para evitar race condition al
  /// liberar (un isolate rezagado no desmonta el lock de otro activo).
  /// v1.8.0: latido — mientras el ciclo corre, el timestamp del
  /// lock se renueva cada minuto; si el proceso muere, el latido
  /// cesa y el lock se puede robar al vencer la ventana de
  /// expiración (ver LocalDb.syncLockTimeoutMs).
  Future<SyncMotivoNoCorrio?> _conLock(
    Future<void> Function() fn, {
    String tipoCorrida = TipoCorrida.completa,
    String? origenCorrida,
    String? disparadorCorrida,
    // 1.39 (GS-09a): un invitado que no es una corrida de
    // sync (la comprobación de manifiesto de Reparar) toma
    // el candado SIN abrir corrida en el Diario: el Diario
    // es la historia de las corridas, no del candado.
    bool registrarEnDiario = true,
  }) async {
    if (_running) return SyncMotivoNoCorrio.enCurso;
    if (!_haySesion) return SyncMotivoNoCorrio.sinSesion;
    // 1.23: barrera de mantenimiento (importación de respaldo
    // en curso): ningún isolate arranca un ciclo mientras el
    // archivo de la base se está reemplazando.
    if (await _db.mantenimientoActivo()) {
      return SyncMotivoNoCorrio.enCurso;
    }
    // 1.32 (O2F2S, adjudicación F-24): barrera de purga —
    // con una purga de datos sensibles en curso (señal
    // persistida de LocalDb.purgarDatosSensibles), ningún
    // ciclo arranca: escribiría sobre filas a mitad de
    // borrar.
    if (await _db.purgaEnCursoActiva()) {
      return SyncMotivoNoCorrio.enCurso;
    }
    // Lock persistente: protege contra Workmanager en otro isolate.
    final owner = await _db.adquirirSyncLock();
    if (owner == null) return SyncMotivoNoCorrio.enCurso;
    _running = true;
    _lockPerdido = false;
    // 1.37 (137-20): este ciclo es la generación viva del
    // latido; al cerrar (finally) la generación avanza y
    // cualquier tick en vuelo queda invalidado.
    final genLatido = ++_genLatido;
    // 1.28 (M1-A1/R2M1-F1): el latido RESPETA el bool de la
    // renovación. Antes el Future<bool> se descartaba: si el
    // lock expiraba a mitad de un ciclo largo (red lenta) y
    // otro isolate lo tomaba, AMBOS ciclos escribían a la vez
    // hasta que el primero terminaba — el «ciclo zombi». Al
    // detectar la pérdida se marca _lockPerdido y los puntos
    // de control del ciclo (_exigirLockVivo) lo detienen.
    final latido = Timer.periodic(const Duration(seconds: 60),
        (_) async {
      // 1.50 (A1-15·a): el cuerpo del tick va envuelto — un
      // lanzamiento de purgaEnCursoActiva/renovarSyncLock era
      // una excepción de zona periódica sin dueño. Con el
      // try/catch el fallo queda en AppLog y el latido sigue
      // su cadencia; el ciclo se juzga en sus puntos de
      // control de siempre.
      try {
        if (_lockPerdido) return;
        // 1.37 (137-20): tick de un ciclo ya cerrado (o de
        // uno anterior): no escribe nada.
        if (genLatido != _genLatido) return;
        // 1.32 (F-24): si una purga de datos sensibles
        // arrancó con este ciclo en vuelo, el ciclo se
        // detiene en su próximo punto de control
        // (_exigirLockVivo) en vez de seguir escribiendo
        // sobre lo que la purga está borrando.
        if (await _db.purgaEnCursoActiva()) {
          if (genLatido != _genLatido) return;
          _lockPerdido = true;
          AppLog.error('sync', 'sync_ciclo_abortado_purga',
              d: 'purga de datos sensibles en curso: '
                  'el ciclo se detiene');
          return;
        }
        if (!await _db.renovarSyncLock(owner)) {
          if (genLatido != _genLatido) return;
          _lockPerdido = true;
          AppLog.error('sync', 'sync_lock_perdido',
              d: 'el ciclo se detiene: otro proceso tomó el relevo');
        }
      } catch (e) {
        AppLog.error('sync', 'sync_latido_fallo', d: '$e');
      }
    });
    Object? errorFn;
    try {
      // 1.32 (O2F2S, M1): el diario abre y cierra DENTRO del
      // candado — la apertura cierra antes las huérfanas
      // 'en_curso' como 'cortada' (M1-A4) y el cierre vuelca
      // conteos y veredicto antes de soltar el candado, para
      // que el relevo jamás vea una corrida a medio cerrar.
      if (registrarEnDiario) {
        await _diarioAbrirEnLock(
          tipo: tipoCorrida,
          origen: origenCorrida,
          disparador: disparadorCorrida,
        );
      }
      await fn();
      return null;
    } catch (e) {
      errorFn = e;
      rethrow;
    } finally {
      if (registrarEnDiario) {
        await _diarioCerrarEnLock(errorFn: errorFn);
      }
      // 1.37 (137-20): invalidar el tick en vuelo antes de
      // cancelar — cancel() no detiene el que ya corre.
      _genLatido++;
      latido.cancel();
      _running = false;
      // 1.50 (A1-14·a): la liberación va protegida — si lanza,
      // los efectos de después (re-disparo del push pendiente
      // y aviso de éxito pendiente) deben correr IGUAL y la
      // excepción no debe enmascarar el resultado del ciclo.
      // El lock tiene su propio relevo por expiración: una
      // liberación fallida no deja el candado tomado para
      // siempre.
      try {
        await _db.liberarSyncLock(owner);
      } catch (e) {
        AppLog.error('sync', 'sync_liberar_lock_fallo', d: '$e');
      }
      // 1.39 (Fluidez E-3): con el candado YA liberado, un push
      // en segundo plano que rebotó contra ESTA corrida se
      // re-dispara (a 200 ms) como corrida independiente.
      _consumirPushPendienteTrasLock();
      // SYNC-1 A-05 (pata c): el aviso de éxito que el ciclo
      // pidió dentro del candado sale AHORA, ya liberado —
      // el gancho (conversiones + copia automática) jamás
      // corre reteniendo el sync_lock.
      _dispararAvisoExitoPendiente();
    }
  }

  /// 1.23 (auditoría extra P3, delta panel M2): disparo de push
  /// en segundo plano con el error CONSUMIDO — la política
  /// compartida de «encolé algo, empuja cuando puedas» de las
  /// pantallas que no pueden esperar la red. Antes cada sitio
  /// hacía `unawaited(push())` dentro de un try/catch: el catch
  /// solo veía errores SÍNCRONOS de la invocación y el fallo
  /// asíncrono del Future quedaba como error no manejado de
  /// zona (antes de P3, el `await` sí lo absorbía el catch).
  /// Aquí el fallo se traga a propósito: la cola conserva las
  /// ops y el sync reintenta por sus vías (programado, FGS, al
  /// volver a primer plano). NO usar donde el llamador necesite
  /// el resultado o el error de la corrida (p. ej. WorkManager).
  void pushEnSegundoPlano() {
    unawaited(() async {
      try {
        final res = await push();
        if (res.corrio) {
          // 1.39 (Fluidez E-3): un push que SÍ corre resetea el
          // contador de reintentos cross-isolate.
          _intentosReintentoLockExterno = 0;
        } else if (res.motivoNoCorrio != null) {
          // 1.39 (Fluidez E-3): el rebote ya no se descarta en
          // silencio — se reintenta en breve por su vía (ver
          // _alRebotarPushEnSegundoPlano).
          _alRebotarPushEnSegundoPlano(res.motivoNoCorrio!);
        }
      } catch (_) {
        // Consumido a propósito (política del método): la cola
        // conserva las ops y el sync reintenta por sus vías.
        // Un fallo de este disparo NO lleva ni AppLog: su
        // único ruido útil ya lo dejó la propia corrida.
      }
    }());
  }

  /// G41 (AUD-CONFIRMACIONES A2): invoca el gancho de
  /// arranque del FGS con la misma forma que el inicio de
  /// [push] (sin esperar, con el error consumido). Existe
  /// para los encolados críticos que NO llaman a push() al
  /// nacer — el cobro con preview: su op nace retenida 15 s
  /// y, sin este disparo, el único drenador de fondo (el
  /// FGS, tick de 5 s) no nacía hasta que algo empujara.
  /// El gancho decide por su cuenta (solo primer plano,
  /// debounce de 400 ms, solo si hay trabajo — la retenida
  /// cuenta en su conteo por estado): invocarlo nunca
  /// arranca nada que no toque.
  void arrancarSegundoPlanoSiToca() {
    final gancho = onArrancarSegundoPlano;
    if (gancho == null) return;
    unawaited(() async {
      try {
        await gancho();
      } catch (_) {}
    }());
  }

  /// G41 (AUD-CONFIRMACIONES A1): (re)arma el temporizador
  /// de vencimiento para el `proximo_reintento` futuro más
  /// próximo de la cola (retención Deshacer del cobro o
  /// backoff por fallo). Al vencer (+1 s) dispara
  /// [pushEnSegundoPlano], que recoge la op ya reclamable;
  /// el cierre de ese push re-arma para el siguiente
  /// vencimiento que quede. Coalescido: cada llamada
  /// cancela el temporizador anterior y deja como mucho
  /// uno vivo. Es una optimización de recogida — si la
  /// lectura de la cola falla, no se arma nada y los
  /// gatillos de siempre (ciclo de 2 min, vuelta a primer
  /// plano, WorkManager) siguen cubriendo.
  ///
  /// Sin el gancho de segundo plano conectado no se arma
  /// nada: ese gancho lo conecta SOLO main() al arrancar,
  /// antes de que exista pantalla alguna, y es la marca de
  /// que el motor está ensamblado en la app real. Armar
  /// temporizadores en un motor desnudo (una prueba que
  /// maneja pantallas con el singleton a pelo, otro
  /// anfitrión) dejaría empujes diferidos sin supervisión —
  /// y de hecho rompió las jornadas de cobro, que terminaban
  /// con el temporizador de 15 s pendiente.
  Future<void> programarEmpujeAlVencerRetencion() async {
    if (onArrancarSegundoPlano == null) return;
    // N141-04-01: la generación al entrar. Esta función
    // corre FUERA de _conLock y arma tras un await de
    // BD: si la sesión cae en ese hueco, la cancelación
    // ya pasó y el temporizador nacería igual, disparando
    // en la sesión siguiente o sin sesión.
    final gen = _genBarridos;
    try {
      String? uid;
      try {
        uid = _auth.userId;
      } catch (_) {}
      final vence = await _db.proximoVencimientoReintento(uid);
      if (gen != _genBarridos) return;
      final demora = demoraEmpujePorVencimiento(vence, DateTime.now());
      _cancelarEmpujeRetencion();
      if (demora == null) return;
      _timerEmpujeRetencion = Timer(demora, () {
        _timerEmpujeRetencion = null;
        pushEnSegundoPlano();
      });
    } catch (_) {
      // Silencioso por diseño (ver el doc de arriba).
    }
  }

  void _cancelarEmpujeRetencion() {
    _timerEmpujeRetencion?.cancel();
    _timerEmpujeRetencion = null;
  }

  /// Costura de test (G41 A1): arma el temporizador de
  /// vencimiento con una demora y una acción inyectadas,
  /// sin pasar por la cola real.
  @visibleForTesting
  void armarEmpujeRetencionParaTest(
      Duration demora, void Function() accion) {
    _cancelarEmpujeRetencion();
    _timerEmpujeRetencion = Timer(demora, accion);
  }

  /// Costura de test (G41 A1): cancela el temporizador de
  /// vencimiento armado (el singleton sobrevive a la suite).
  @visibleForTesting
  void cancelarEmpujeRetencionParaTest() {
    _cancelarEmpujeRetencion();
  }

  /// Solo subida (cada hora o manual).
  /// v1.8.0 (Frente 5): devuelve el [SyncResultado] de la corrida
  /// (o el «no corrió» si el lock/sesión lo impidió). Si el push
  /// falla, la excepción se propaga COMO ANTES: los llamadores que
  /// la esperaban (p. ej. Workmanager, que reintenta la tarea)
  /// conservan su comportamiento.
  /// [desdeForeground]: la corrida la está haciendo el propio
  /// Foreground Service (1.23, sync en 2º plano): el drenado de
  /// fotos NO se salta por «el servicio ya corre» (el que corre
  /// es este) y no se intenta arrancar el FGS de nuevo.
  /// [esperarIncidencias]: las fotos de incidencias se suben
  /// ESPERADAS dentro del candado, al final de la tubería
  /// (ops → fotos → comprobantes → 2º uploadOps → incidencias):
  /// en un isolate de fondo (WorkManager/FGS) el disparo
  /// unawaited de siempre moriría al retornar el callback.
  Future<SyncResultado> push({
    bool desdeForeground = false,
    bool esperarIncidencias = false,
    // 1.39 (G3, adjudicación N1): con false (el nuevo
    // comportamiento del ciclo horario), tras la subida
    // corre la confirmación LIGERA (_doPullConfirmacion)
    // en vez del pull completo. Los llamadores que
    // necesitan el espejo ajeno al instante (cierres de
    // turno y flujos críticos) piden pullCompleto: true y
    // conservan el comportamiento de hoy, intacto.
    bool pullCompleto = false,
  }) async {
    // Sello de Argón: el arranque del FGS va AQUÍ, al inicio y
    // antes del candado — nunca en la capa de BD. El gancho
    // decide (solo primer plano, con debounce, si hay trabajo
    // reclamable); desde fondo no se arranca nada.
    if (!desdeForeground) {
      final gancho = onArrancarSegundoPlano;
      if (gancho != null) {
        unawaited(() async {
          try {
            await gancho();
          } catch (_) {}
        }());
      }
    }
    var subidos = 0;
    var bajados = 0;
    // 1.50 (A1-13·a): la marca de sesión muerta se captura
    // DENTRO del candado (como sinSesionPull en pull()):
    // leerla fuera, al construir el resultado tras los
    // conteos, es una carrera — la siguiente corrida del
    // mismo isolate ya pudo reiniciarla y este resultado
    // declararía (u ocultaría) la sesión de OTRA corrida.
    var sinSesionPush = false;
    // Auditoría Definitiva (B-6): marca de corte por lock.
    var cortadoPorLock = false;
    final noCorrio = await _conLock(() async {
      // 1.39 (Argón M4A-05): el pull silencioso del push lleva
      // el mismo corte global de la casa (4 min / 3 fallos de
      // transporte, el de la corrida manual de run()): hasta
      // hoy bajaba SIN corte y contra una red colgada quemaba
      // timeouts tabla a tabla y en todos los bloques de cola.
      final cortePushPull = CorteManifiesto(
          presupuesto: const Duration(minutes: 4),
          maxFallosTransporte: 3);
      // 1.28 (M1-A1): si el ciclo pierde el lock a mitad, se
      // detiene en silencio (sin limpiar errores ni gancho de
      // éxito): el dueño nuevo está trabajando.
      try {
        subidos = await _doPush(desdeForeground: desdeForeground);
      } on _CicloSinLock {
        cortadoPorLock = true;
        _diarioVeredicto(EstadoCorrida.cortada,
            subidos: subidos, bajados: bajados);
        return;
      } on SessionExpired {
        // SYNC-1 A-10: la propagación al llamador se conserva
        // (WorkManager reintenta: «COMO ANTES»), pero el error
        // de la corrida SÍ se persiste antes de relanzar —
        // hasta hoy esta vía no dejaba rastro en el registro
        // y la píldora/héroe no veían la sesión muerta que el
        // push horario acababa de sufrir.
        await _persistirErrorCorrida(
            codigo: 'sesion_invalida', pierna: 'sesion');
        rethrow;
      } catch (e) {
        // SYNC-1 A-10: ídem para el fallo genérico de la
        // subida: persistir su código (pierna 'subida') y
        // relanzar sin cambiar la propagación de siempre.
        await _persistirErrorCorrida(
            codigo: (await _describeErrorVisible(e)).codigo,
            pierna: 'subida');
        rethrow;
      }
      // v1.0.17: pull silencioso tras el push para actualizar el watermark.
      // Sin esto, el server_seq avanza por las ops propias y el banner
      // muestra "Hay cambios nuevos" aunque no haya nada que bajar.
      // 1.32 (O2F2S, adjudicación de Argón F-6): el pull va
      // PRIMERO y su desenlace manda sobre la limpieza del
      // error — antes el push limpio borraba last_sync_error
      // ANTES del pull y el catch del pull tragaba todo: un
      // push horario limpio podía borrar el error de una
      // bajada muerta sin que nadie lo viera. Ahora: si el
      // pull lanza, el error queda VISIBLE (meta + AppLog);
      // el borrado por push limpio solo ocurre con el pull
      // del mismo ciclo verificado.
      var pullVerificado = false;
      try {
        // 1.39 (G3): pull completo solo si el llamador lo
        // pidió; si no, confirmación ligera (estado +
        // borrados/incidencias marcados por la compuerta).
        bajados = pullCompleto
            ? await _doPull(silencioso: true, corte: cortePushPull)
            : await _doPullConfirmacion(corte: cortePushPull);
        // G#39 (Hy4): «verificado» exige el server_seq
        // confirmado EN ESTA corrida, el mismo estándar
        // positivo de run()/cicloCompleto — un pull que
        // vuelve sin confirmar el cursor (p. ej. la
        // lectura de sync_estado vacía) no se da por
        // verificado aunque no haya lanzado ni falte
        // sesión: la subida confirma las ops, pero la
        // bajada no puede anunciarse como confirmada.
        pullVerificado = !_sinSesionEnCorrida &&
            _serverSeqConfirmadoEnCorrida != null &&
            _serverSeqConfirmadoEnCorrida! > 0;
      } on _CicloSinLock {
        // 1.48 (F1C-06): un corte de relevo NO es un fallo de
        // bajada: antes el catch genérico lo persistía como tal
        // (pisando el registro que lee la píldora) y la corrida
        // seguía declarándose no cortada. Se corta como en
        // _doPush: veredicto cortada y salida del ciclo.
        cortadoPorLock = true;
        _diarioVeredicto(EstadoCorrida.cortada,
            subidos: subidos, bajados: bajados);
        return;
      } catch (e) {
        AppLog.error('sync', 'push_pull_silencioso_fallo', d: '$e');
        try {
          // 1.33: también aquí se persiste el CÓDIGO con su
          // pierna — el gesto F-6 (dejar el error visible)
          // se conserva, en la forma nueva.
          await _persistirErrorCorrida(
              codigo: (await _describeErrorVisible(e)).codigo,
              pierna: 'bajada',
              tablasClaves: await _clavesTablasBajadaEnRojo());
        } catch (_) {}
      }
      // v1.0.14: limpiar error viejo si el push tuvo éxito.
      // Auditoría Definitiva (A-2): el éxito se juzga por el
      // resultado REAL de la subida (cero ops golpeadas), no
      // por «_doPush retornó»: con ops vivas golpeadas el
      // error NO se limpia y el gancho de éxito no suena.
      // 1.32 (F-6): y solo si el pull del ciclo se verificó.
      if (_ultimoPushLimpio && pullVerificado) {
        // 1.39 (G3, adjudicación N1 nº 22): con confirmación
        // ligera la limpieza es SOLO por pierna (subida/
        // sesión) — la limpieza total de hoy borraba también
        // un error de BAJADA vigente que la confirmación
        // ligera no verificó (regresión F-6 confirmada por
        // Neon). Con pullCompleto, la limpieza total de
        // siempre.
        if (pullCompleto) {
          await _limpiarErrorCorrida();
        } else {
          await _limpiarErrorCorridaSiPierna(
              const {'subida', 'sesion'});
        }
      } else if (!_ultimoPushLimpio && pullVerificado) {
        // Fase 1 (SYNC-03): el push SUCIO QUE NO LANZA (ops
        // golpeadas, o la cola de fotos/comprobantes fallando
        // vía _fallosUltimoPush) también persiste su código:
        // hasta ahora solo el push que lanzaba dejaba rastro,
        // y la píldora podía nacer verde «Al día» con la cola
        // de fotos rota y la de ops ya a cero. Solo con el
        // pull verificado: si el pull lanzó, el error de
        // bajada que su catch persistió manda y no se pisa.
        await _persistirErrorCorrida(
            codigo: 'subida_incompleta', pierna: 'subida');
      }
      // Cliente protegido (2026-10-26, A4): ídem que en pull().
      // 1.39 (Argón M4A-05): con el corte del ciclo agotado,
      // el drenado H-03 tampoco quema viajes: las anotaciones
      // son durables y el próximo ciclo las retoma.
      await _drenarProtegidoYRefresco(
          corteAgotado: cortePushPull.agotado);
      // 1.23: cierre de la tubería del drenado de fondo — las
      // fotos de incidencias, esperadas (ver el doc de arriba).
      if (esperarIncidencias) {
        await _subirFotosIncidenciasConGuarda();
      }
      // v1.5.0 (Bloque G): push exitoso → gancho de fin de sync.
      // G#39: el gancho (conversiones y republicación en
      // main vía _trasSyncExitosa) tampoco suena sin la
      // bajada verificada con el cursor confirmado.
      if (_ultimoPushLimpio && pullVerificado) _avisarSyncExitoso();
      // 1.32 (O2F2S, M1): veredicto de la corrida de push —
      // con la sesión muerta el pull silencioso no pudo
      // confirmar nada: la corrida queda parcial con su
      // motivo, no «completa».
      if (_sinSesionEnCorrida) {
        // 1.48 (F1C-07): la vía de BANDERA también persiste el
        // error de sesión, como run()/pull()/el alcance y la
        // propia rama de excepción de este push() — antes solo
        // anotaba el diario y, con el registro previo limpio, la
        // UI seguía enseñando «al día» con la sesión muerta.
        await _cerrarCorridaPorSesionMuerta(EstadoCorrida.parcial,
            subidos: subidos, bajados: bajados);
      } else if (_ultimoPushLimpio && pullVerificado) {
        _diarioVeredicto(EstadoCorrida.completa,
            subidos: subidos, bajados: bajados);
      } else if (_ultimoPushLimpio) {
        // G#39: subida limpia pero bajada sin confirmar
        // el cursor: la corrida es parcial, no completa.
        _diarioVeredicto(EstadoCorrida.parcial,
            subidos: subidos,
            bajados: bajados,
            motivo: 'La bajada no confirmó el cursor del servidor');
      } else {
        _diarioVeredicto(
            subidos == 0 && bajados == 0
                ? EstadoCorrida.fallida
                : EstadoCorrida.parcial,
            subidos: subidos,
            bajados: bajados,
            motivo: 'La subida dejó operaciones sin enviar');
      }
      // 1.50 (A1-13·a): captura de la marca DENTRO del
      // candado, al cerrar el ciclo (patrón sinSesionPull).
      sinSesionPush = _sinSesionEnCorrida;
    },
        tipoCorrida: TipoCorrida.soloPush,
        origenCorrida: OrigenCorrida.automatica,
        disparadorCorrida:
            desdeForeground ? 'segundo_plano' : 'ciclo');
    if (noCorrio != null) return SyncResultado.noCorrio(noCorrio);
    // G41 (AUD-CONFIRMACIONES A1): si la corrida dejó ops
    // retenidas (retención Deshacer o backoff), el
    // temporizador de vencimiento queda armado para su
    // vencimiento más próximo: la recogida no espera al
    // siguiente ciclo ni a un gesto del usuario.
    unawaited(programarEmpujeAlVencerRetencion());
    // S2: fotos fuera del candado (ver _lanzarFotosIncidencias).
    // Con esperarIncidencias ya corrieron dentro: no relanzar.
    if (!esperarIncidencias) _lanzarFotosIncidencias();
    final conteo = await _conteoPendientesSeguro();
    final fueraColaPush = await _conteoFueraColaSeguro();
    final resultado = SyncResultado(
      corrio: true,
      subidos: subidos,
      bajados: bajados,
      // 1.48 (F1C-07): el resultado también declara la sesión
      // muerta detectada por bandera en esta corrida.
      // 1.50 (A1-13·a): se lee la captura de DENTRO del
      // candado (sinSesionPush), no la bandera viva.
      error: sinSesionPush ? mensajeSesionInvalida : null,
      pendientesRestantes: conteo.total,
      esperandoConfirmacion: conteo.esperandoConfirmacion,
      porSubir: conteo.porSubir,
      conError: conteo.conError,
      deOtroUsuario: conteo.deOtroUsuario,
      trabajoFueraCola: fueraColaPush.total,
      conteoIndeterminado:
          conteo.indeterminado || fueraColaPush.indeterminado,
      cortadoPorLock: cortadoPorLock,
    );
    // Sello de Argón (fusión 1+4): un push que deja la cola
    // propia en cero CANCELA el aviso de pendientes que el
    // cortacircuitos del FGS hubiera dejado programado.
    // YB-TRA-01: con el conteo indeterminado NO se cancela:
    // no se sabe si la cola quedó vacía de verdad.
    if (resultado.porSubir == 0 &&
        resultado.conError == 0 &&
        !resultado.conteoIndeterminado) {
      unawaited(AvisoPendientesSync.cancelar());
    }
    return resultado;
  }

  /// Lógica interna de subida (sin guard _running).
  /// P0 (2026-10-08): propaga la excepción para que run() no marque
  /// "sincronizado" si el push falló por dentro.
  /// v1.8.0 (Frente 5): devuelve las ops confirmadas como aplicadas
  /// en ESTA corrida (el dato que alimenta [SyncResultado]; antes
  /// el resumen se reconstruía de la meta y podía ser de otra
  /// corrida).
  Future<int> _doPush(
      {bool forzar = false,
      bool desdeForeground = false,
      void Function(SyncProgress)? onProgreso,
      // 1.34 Campo 2 (P-9): presupuesto compartido de la
      // corrida (solo lo pasa run() en corridas manuales).
      CorteManifiesto? corte}) async {
    // v1.2.9+46 (AppLog): inicio de push.
    AppLog.info('sync', 'push_ini');
    // Auditoría Definitiva (A-2): el veredicto de limpieza de
    // ESTE push nace en cero; los bumps de la corrida lo
    // ensucian vía _bumpConReversion.
    _fallosUltimoPush = 0;
    try {
      _emit(SyncPhase.uploading);
      // 1.28 (M1-A5/R2M1-F2): el reset masivo de 'uploading'
      // que vivía aquí se ELIMINÓ. Devolvía TODAS las filas a
      // 'retry' sin mirar reclamos: anulaba el claim atómico
      // de subirFotosIncidencias y, entre isolates, el UI
      // reseteaba la foto que el FGS estaba subiendo y la
      // subía EN PARALELO (dos ops registrar_foto_incidencia
      // con UUID distinto: la idempotencia por op_uuid no
      // deduplicaba, y los intentos se quemaban al doble).
      // El rescate de huérfanas vive ahora en el propio
      // worker, respetando el lease (reclamada_en).
      // v1.13.0 (G3, Fase D): los COBROS van primero. Antes las
      // fotos de incidencias subían ANTES de _uploadOps y podían
      // retener cobros hasta 30 min en red lenta. Desde 1.15 (S2,
      // decisión de Jc: las fotos no deben retrasar cobros) las
      // fotos ya NO viven en _doPush: push()/run()/
      // sincronizarScope() las lanzan con _lanzarFotosIncidencias
      // al soltar el candado, sin esperarlas.
      // 1.24.2 (auditoría sync M1-F3): foto de la cola al
      // entrar — los sellos de éxito del final la contrastan
      // con lo aplicado para no sellar un push que falló entero.
      var pendientesAlEntrar = 0;
      try {
        pendientesAlEntrar = await _db.countPendingOps();
      } catch (_) {}
      final resPush1 = await _uploadOps(forzar: forzar, corte: corte);
      var totalOps = resPush1.aplicadas;
      final uuidsPush = <String>[...resPush1.uuids];
      AppLog.info('sync', 'ops_enviadas', d: 'n=$totalOps');
      // 1.32 (O2F2S, adjudicación F-9, de R2#1): si la
      // subida abortó por AUTH, el ciclo NO sigue a fotos/
      // comprobantes NI dispara el segundo _uploadOps: con
      // la sesión rechazada todo lo demás repite el mismo
      // 401 y cada op quemaba dos intentos por ciclo camino
      // a la reversión automática de sus efectos.
      final abortadoPorAuth = resPush1.abortadoPorAuth;
      // 1.39 (Argón M4A-12): el aborto por TRANSPORTE se
      // separa del de AUTH. Las puertas de abajo (fotos,
      // comprobantes, segundo intento) se cierran ante
      // cualquiera de los dos — con la red caída repetirían
      // el mismo fallo — pero la bitácora dice la causa
      // verdadera: antes, todo corte del una-por-una (F-13)
      // se logueaba como aborto por auth.
      final abortadoPush =
          abortadoPorAuth || resPush1.abortadoPorTransporte;
      if (abortadoPorAuth) {
        AppLog.aviso('sync', 'push_abortado_auth_salta_fotos');
      } else if (resPush1.abortadoPorTransporte) {
        AppLog.aviso(
            'sync', 'push_abortado_transporte_salta_fotos');
      }
      // v1.2.9+46: las fotos SIEMPRE se suben en cada sincronización,
      // como en v1.2.3. La puerta de ahorro de datos se eliminó por
      // orden de Jc (2026-10-13): hacía que las fotos nunca se intentaran.
      // El rótulo «Subiendo fotos…» SOLO se emite si la cola tiene
      // fotos de verdad (reporte de campo de Jc 2026-10-21: salía
      // también en syncs de solo texto y confundía).
      var hayFotos = false;
      try {
        hayFotos =
            await FotosColaService.instance.contarPendientes() > 0;
      } catch (_) {}
      if (hayFotos) {
        _emitirProgreso(
            onProgreso,
            const SyncProgress(
                fase: SyncFase.subiendo, mensaje: 'Subiendo fotos...'));
        _emit(SyncPhase.photos);
      }
      // v1.5 (v32): el flujo legado de fotos se retiró; la
      // cola persistente (fotos_cola) es el único camino y la
      // migración v32 drenó lo que quedara en fotos_pendientes.
      // v1.2.9+42 (Gemini): procesarCola protegido + segundo _uploadOps
      // para enviar las ops de vinculación generadas por las fotos.
      // v1.3.2 (Argón #18): si el Foreground Service ya está procesando
      // fotos, no duplicar el trabajo (carrera entre isolates).
      int fotosSubidas = 0;
      try {
        // 1.50 (A1-22·a): la sonda del servicio en primer
        // plano lleva timeout — un canal que nunca responde
        // colgaba el ciclo indefinidamente CON EL LOCK
        // TOMADO; ahora cae en el catch de la guarda y el
        // ciclo sigue su curso.
        final fgCorriendo = await FlutterForegroundTask
            .isRunningService
            .timeout(const Duration(seconds: 5));
        // 1.23 (sello de Argón): si el que corre ES el propio
        // FGS (desdeForeground), la guarda no salta el drenado
        // — saltarlo dejaba al servicio girando sin hacer su
        // trabajo principal.
        // 1.32 (F-9): con el push abortado por auth, tampoco.
        // 1.39 (M4A-12): ni abortado por transporte.
        // SYNC-1 B-02 intentó RETIRAR esta guarda (el FGS
        // puede estar vivo sin drenar y las fotos esperaban);
        // la integración INT-CORR-G la RESTAURA por
        // adjudicación: sin ella, el drenado dentro del push
        // rompe el guión de campo yunque_campo_g2_red por dos
        // vías — la foto compite dentro del push que confirma
        // su cobro padre y la cadena de confirmación post-push
        // pierde su barrido — y el test dirigido de la pata
        // (corr_sync1_b02) solo fija su contrato de FUENTE,
        // no el comportamiento. El objetivo de B-02 (no
        // esperar a un FGS en reposo) queda pendiente de una
        // señal real de «FGS drenando» (p. ej. heartbeat en
        // meta), pieza nueva fuera de esta integración. La
        // pata 2 de B-02 (espera del run(forzar) sobre el
        // lock de SQLite) SÍ queda integrada.
        if (!abortadoPush && (!fgCorriendo || desdeForeground)) {
          try {
            // 1.32 (F-25): la cola recibe el punto de
            // control del ciclo (lock vivo) por iteración.
            // 1.39 (GS-06 sub-pieza ii): y el presupuesto
            // de la corrida — sin él, el drenado de fotos
            // sostenía el ciclo más allá del corte de
            // push/pull contra una red en negro.
            fotosSubidas = await FotosColaService.instance
                .procesarCola(
                    lockVivo: () => !_lockPerdido,
                    corte: corte,
                    // SYNC-1 B-03: este drenado corre DENTRO
                    // del push que acaba de hablar con el
                    // servidor (y abortadoPush ya lo salta
                    // ante aborto auth/transporte): la red
                    // está verificada por el propio ciclo y
                    // la cola no paga el HEAD de _hayRed.
                    redYaVerificada: true);
          } catch (e) {
            debugPrint('ERROR procesarCola falló: $e');
            AppLog.error('sync', 'cola_fotos_fallo', d: '$e');
            // 1.32 (O2F2S, adjudicación F-14): el fallo de la
            // cola de fotos ENSUCIA el veredicto del push —
            // antes la corrida podía limpiar el error y sonar
            // a éxito con las fotos atascadas.
            _fallosUltimoPush++;
          }
        }
        AppLog.info('sync', 'cola_fotos', d: 'subidas=$fotosSubidas');
      } catch (e) {
        // La GUARDA del FGS no se pudo evaluar (canal
        // ausente): no es un fallo de la cola de fotos y no
        // ensucia el veredicto (F-14 va sobre procesarCola).
        AppLog.error('sync', 'cola_fotos_guarda_fallo', d: '$e');
      }
      // F1 (1.20): comprobantes de pagos por transferencia
      // pendientes de subida (servicio propio, tras las fotos).
      try {
        // 1.32 (F-9): abortado por auth ⇒ ni se intentan.
        // 1.39 (M4A-12): ni abortado por transporte.
        // 1.32 (F-25): con el punto de control del ciclo.
        final compSubidos = abortadoPush
            ? 0
            : await ComprobantesService.instance.procesar(
                lockVivo: () => !_lockPerdido, corte: corte);
        // (1.39, GS-06 sub-pieza ii: la tanda de
        // comprobantes honra el mismo presupuesto.)
        // 1.32 (O2F2S, M1): conteo para la corrida del diario.
        _diarioComprobantes = compSubidos;
        if (compSubidos > 0) {
          AppLog.info('sync', 'comprobantes',
              d: 'subidos=$compSubidos');
        }
      } catch (e) {
        AppLog.error('sync', 'comprobantes_fallo', d: '$e');
        // 1.32 (F-14): ídem fotos — los comprobantes son la
        // evidencia de los pagos por transferencia; su fallo
        // no puede convivir con un sello de éxito pleno.
        _fallosUltimoPush++;
      }
      // Si se subieron fotos y se generaron ops de vinculación,
      // vaciar ops_queue hacia Supabase de inmediato.
      // Argón (sync adaptativa, paso 3): también si quedó
      // CUALQUIER op pendiente (no solo si subieron fotos): un
      // cobro encolado a mitad del ciclo —o una foto pausada
      // por QoS, que deja fotosSubidas en 0— no espera al
      // próximo ciclo.
      var pendientesTrasFotos = 0;
      try {
        pendientesTrasFotos = await _db.countPendingOps();
      } catch (_) {}
      // 1.28 (M1-A1): punto de control del ciclo zombi antes
      // de la segunda subida (las fotos pudieron tardar).
      _exigirLockVivo();
      // 1.32 (F-9): abortado por auth ⇒ NO hay segundo
      // intento en este ciclo (era el doble golpe de R2#1).
      // 1.39 (M4A-12): tampoco abortado por transporte.
      if (!abortadoPush &&
          (fotosSubidas > 0 || pendientesTrasFotos > 0)) {
        // v1.2.9+46 (Gemini): sumar al total para last_uploaded.
        final resPush2 = await _uploadOps(forzar: forzar, corte: corte);
        totalOps += resPush2.aplicadas;
        uuidsPush.addAll(resPush2.uuids);
      }
      // FOTO-IMPL-3 (adjudicación §1(d), Atajo 2b de Neon):
      // SONDEO CORTO de confirmación de las ops de foto. La op
      // 'foto'/'foto_suplemento' que la display encoló al
      // vincular salió en el segundo _uploadOps, pero su
      // confirmación («aplicada») normalmente se enteraba en
      // el barrido del ciclo SIGUIENTE: la foto quedaba
      // «confirmando» minutos. Si quedan ops de foto en
      // 'enviada', se comprueba 2 veces en los 2–5 s
      // siguientes si el puente ya las aplicó (el mismo
      // _syncOpStatus del barrido, en lote). Si no quedan, el
      // sondeo no cuesta ni un viaje.
      if (!abortadoPush) {
        try {
          if (await _hayOpsFotoEnviadas()) {
            // SYNC-1 B-03: el sondeo ya NO espera dentro del
            // ciclo — los 2+3 s síncronos retenían el candado
            // y alargaban cada push con fotos en confirmación.
            // Las mismas dos sondas (a los 2 s y a los 5 s)
            // se arman como temporizadores diferidos y corren
            // por la vía con candado de A-02: si un ciclo está
            // en curso al disparar, la sonda no corre (ese
            // ciclo confirma por su cauce) y si toma el
            // candado, aplica _syncOpStatus como antes.
            _armarSondeoFotoDiferido();
          }
        } catch (e) {
          // El sondeo es una aceleración, no una condición del
          // push: su fallo no tumba el ciclo (la confirmación
          // llega por el barrido de siempre).
          AppLog.error('sync', 'sondeo_foto_fallo', d: '$e');
        }
      }
      // 1.24.2 (auditoría sync M1-F3): last_push_ok SOLO si el
      // push no fue un fallo total (había trabajo, no se aplicó
      // nada y el trabajo sigue ahí). Antes se sellaba siempre
      // y «sincronizado hace X» mentía tras un corte de red.
      // 1.48 (F1C-13): el conteo al salir es TRIESTADO — antes
      // un fallo de countPendingOps dejaba el centinela 0, que
      // se leía como «cola vacía» y sellaba last_push_ok y
      // marcarSincronizado justo en el caso que la compuerta
      // 1.24.2 nació para cazar. Sin dato no hay sello.
      int? pendientesAlSalir;
      try {
        pendientesAlSalir = await _db.countPendingOps();
      } catch (e) {
        AppLog.error('sync', 'push_conteo_salida_fallo', d: '$e');
      }
      final pushFalloTotal = pendientesAlEntrar > 0 &&
          totalOps == 0 &&
          (pendientesAlSalir == null || pendientesAlSalir > 0);
      final conteoSalidaOk = pendientesAlSalir != null;
      // 1.32 (O2F2S, adjudicación F-15, residual de R1#3A):
      // un push PARCIAL (algunas aplicadas, otras golpeadas)
      // NO sella last_push_ok pleno: el sello exige cero
      // fallos en la corrida — si no, «última subida buena»
      // mentía sobre un push a medias.
      final pushLimpio = _fallosUltimoPush == 0 && conteoSalidaOk;
      if (!pushFalloTotal && pushLimpio) {
        await _db.setMeta('last_push_ok', isoHabana(ahoraHabana()));
      }
      // v1.3.0: acumulativo (no solo última sincronización).
      final prevSubidos =
          int.tryParse(await _db.getMeta('total_subidos') ?? '0') ?? 0;
      await _db.setMeta(
          'total_subidos', '${prevSubidos + totalOps}');
      await _db.setMeta('last_uploaded', '$totalOps');
      // (1.32, O2F2S: las metas ultimo_push_op_uuids /
      // ultimo_push_detalle_ts quedaron JUBILADAS con M1 —
      // las ops de la corrida viven en el diario; ultimo_push_ts
      // se conserva como sello de la última subida.)
      await _db.setMeta('ultimo_push_ts', isoHabana(ahoraHabana()));
      // v1.2.5 (D12): el servidor confirmó (ack real, no optimista).
      // 1.24.2: con fallo total de push tampoco se sella
      // ultimo_sincronizado (misma compuerta que last_push_ok).
      // 1.32 (F-15): la misma compuerta exige push limpio.
      if (!pushFalloTotal && pushLimpio) {
        await marcarSincronizado();
      }
      _emit(SyncPhase.idle);
      // v1.2.9+46 (AppLog): push completo.
      AppLog.info('sync', 'push_fin', d: 'ops=$totalOps fotos=$fotosSubidas');
      // 1.32 (O2F2S, M1): el diario anota las ops de ESTA
      // corrida (su foto se construye al cerrar, con el
      // desenlace ya firme en la cola) y los conteos de
      // fotos: subidas y las que quedaron sin subir.
      if (_diarioCorridaId != null) {
        _diarioUuidsPush.addAll(uuidsPush);
        _diarioFotosSubidas = fotosSubidas;
        try {
          _diarioFotosFallidas =
              await FotosColaService.instance.contarPendientes();
        } catch (_) {}
      }
      // 1.32 (IMP-23): PUBLICACIÓN del veredicto al cierre —
      // la única escritura del veredicto, en la única salida
      // normal de _doPush. Las salidas por excepción no
      // publican (ver la doc de VeredictoPush).
      _veredictoUltimoPush = VeredictoPush(fallos: _fallosUltimoPush);
      return totalOps;
    } on SessionExpired {
      _sesionVencida();
      _emit(SyncPhase.idle);
      // v1.2.9+46 (AppLog): caída de sesión.
      AppLog.error('sync', 'sesion_vencida');
      rethrow;
    } catch (e) {
      _emit(SyncPhase.error, error: await _describeErrorVisible(e));
      // v1.2.9+46 (AppLog): fallo del push.
      AppLog.error('sync', 'push_fallo', d: '$e');
      await Future.delayed(const Duration(seconds: 2));
      _emit(SyncPhase.idle);
      rethrow;
    }
  }

  /// Solo bajada (frecuente: ver cambios de otros entrenadores).
  /// v1.8.0 (Frente 5): devuelve el [SyncResultado] de la corrida
  /// (o el «no corrió»); si el pull falla, la excepción se propaga
  /// como antes.
  Future<SyncResultado> pull(
      {String tipoCorrida = TipoCorrida.soloPull,
      CorteManifiesto? corte}) async {
    var bajados = 0;
    // 1.32 (O2F2S): la marca de sesión muerta se captura
    // DENTRO del candado (fuera, la siguiente corrida del
    // mismo isolate podría ya haberla reiniciado).
    var sinSesionPull = false;
    // Fase 1 (SYNC-02/SYNC-05): el error de ESTE pull cuando
    // la bajada llegó sin lanzar pero incompleta (incidencias
    // rotas o tabla atascada): viaja en el SyncResultado,
    // capturado dentro del candado como sinSesionPull.
    String? errorPull;
    // Auditoría Definitiva (B-6): marca de corte por lock.
    var cortadoPorLock = false;
    // A1-25·a: conteo de ops DENTRO del candado.
    var pendientesDentroLock = 0;
    final noCorrio = await _conLock(() async {
      try {
        pendientesDentroLock = await _db.countPendingOps();
      } catch (_) {}
      // v1.0.12: cierre remoto de sesión (el dueño lo forzó)
      await _verificarCierreForzado();
      // 1.50 (A1-17·a): si el cierre forzado ejecutó la purga/
      // signOut, la sesión ya no vive y la bajada NO corre —
      // la misma guarda que pullLigeroAvisos ya tenía. Sin
      // ella, si la purga fallaba a mitad (la función traga
      // la excepción), el pull seguía bajando datos con el
      // token vivo de un entrenador expulsado.
      if (!AuthService().loggedIn) return;
      // 1.39 (Argón M4A-05): pull() baja CON corte — sin uno
      // del llamador, el global de la casa (4 min / 3 fallos
      // de transporte, el de la corrida manual de run()),
      // construido aquí para que su reloj arranque con el
      // ciclo ya dueño del lock. Hasta hoy pull() no pasaba
      // ninguno: contra una red colgada, la bajada quemaba
      // timeouts tabla a tabla y en los bloques de cola.
      final cortePull = corte ??
          CorteManifiesto(
              presupuesto: const Duration(minutes: 4),
              maxFallosTransporte: 3);
      // 1.28 (M1-A1): pérdida del lock a mitad del pull →
      // cierre sin gancho de éxito (ver push()).
      try {
        bajados = await _doPull(corte: cortePull);
      } on _CicloSinLock {
        cortadoPorLock = true;
        _diarioVeredicto(EstadoCorrida.cortada, bajados: bajados);
        return;
      } catch (e) {
        // 1.33 (coherencia de sync, §7.3): la bajada que
        // lanza deja el error PERSISTIDO en su forma nueva
        // (código + pierna + tablas), no solo la excepción
        // volando — un pull lanzado era una vía por la que
        // el error de bajada ni siquiera llegaba a la meta.
        // El contrato de propagación NO cambia: se relanza
        // tal cual (bajadaCompleta() y el cierre de la
        // corrida en el Diario se apoyan en él).
        try {
          await _persistirErrorCorrida(
              codigo: (await _describeErrorVisible(e)).codigo,
              pierna: 'bajada',
              tablasClaves: await _clavesTablasBajadaEnRojo());
        } catch (_) {}
        rethrow;
      }
      // 1.15 (caso c): verificación silenciosa si hay ops
      // 'enviada' cuya confirmación pudo perderse. Silenciosa de
      // verdad: un fallo aquí no rompe el pull (el barrido ya es
      // triestado y el próximo ciclo reintenta).
      try {
        await barridoSiHayEnviadas();
      } catch (_) {}
      // Cliente protegido (2026-10-26, A4): si en este pull se
      // descartó una op por CLIENTE_PROTEGIDO, un pull silencioso
      // extra pisa el estado optimista local.
      // 1.39 (Argón M4A-05): con el corte agotado, el drenado
      // H-03 tampoco quema viajes (anotaciones durables: el
      // próximo ciclo las retoma).
      await _drenarProtegidoYRefresco(corteAgotado: cortePull.agotado);
      // 1.32 (O2F2S, Pieza 4a): con la sesión muerta la
      // bajada no ocurrió — el resultado lo DECLARA (antes
      // este camino devolvía éxito vacío y el gancho de
      // éxito sonaba igual). El error queda persistido para
      // la pantalla y para el diario.
      if (_sinSesionEnCorrida) {
        sinSesionPull = true;
        await _cerrarCorridaPorSesionMuerta(EstadoCorrida.fallida,
            bajados: bajados);
      } else {
        // Fase 1 (SYNC-02 + SYNC-05): el veredicto de pull()
        // mira la bajada ENTERA, como run() — la pasada de
        // incidencias Y el atasco sin verificar de la bajada
        // principal. Hasta ahora las incidencias solo
        // alimentaban el Diario: con ellas rotas pull()
        // devolvía éxito, sonaba el gancho (conversiones,
        // republicación, copia semanal sobre una bajada a
        // medias) y el registro quedaba intacto; y con la
        // principal atascada sellaba «completa» igual,
        // porque _doPull devuelve bajados sin lanzar aunque
        // resDownload.fallidas > 0 (el atasco persistido es
        // la señal que run() sí consulta).
        if (!_incidenciasOkUltimaPasada) {
          const msgIncidencias = 'La descarga de incidencias '
              'falló; se reintentará en el próximo ciclo.';
          errorPull = msgIncidencias;
          await _persistirErrorCorrida(
              codigo: 'descarga_incidencias', pierna: 'incidencias');
          _diarioVeredicto(EstadoCorrida.parcial,
              bajados: bajados,
              motivo: msgIncidencias,
              error: msgIncidencias);
        } else {
          final atascoPull = await atascoSinVerificar();
          if (atascoPull.tabla != null) {
            final msgAtasco = 'La descarga quedó incompleta; '
                'se reintentará en el próximo ciclo.'
                '${atascoPull.nombre != null ? ' Tabla atascada: ${atascoPull.nombre}.' : ''}';
            errorPull = msgAtasco;
            await _persistirErrorCorrida(
                codigo: 'bajada_incompleta',
                pierna: 'bajada',
                tablasClaves: await _clavesTablasBajadaEnRojo());
            _diarioVeredicto(EstadoCorrida.parcial,
                bajados: bajados,
                motivo: msgAtasco,
                error: msgAtasco);
          } else if (_serverSeqConfirmadoEnCorrida == null ||
              _serverSeqConfirmadoEnCorrida! <= 0) {
            // 1.39 (Argón M4A-01): la bajada corrió pero NO
            // confirmó el cursor del servidor (la lectura de
            // sync_estado falló): no es un pull exitoso —
            // sin gancho de éxito, sin limpieza del error
            // persistido y con la corrida parcial, el mismo
            // juicio que push() aplica desde G#39.
            const msgSeqPull = 'La descarga no confirmó el '
                'cursor del servidor; se reintentará en el '
                'próximo ciclo.';
            errorPull = msgSeqPull;
            await _persistirErrorCorrida(
                codigo: 'bajada_incompleta',
                pierna: 'bajada',
                tablasClaves: await _clavesTablasBajadaEnRojo());
            _diarioVeredicto(EstadoCorrida.parcial,
                bajados: bajados,
                motivo: msgSeqPull,
                error: msgSeqPull);
          } else {
            // v1.5.0 (Bloque G): pull exitoso (trae los
            // resultados de las ops) → gancho de fin de sync.
            _avisarSyncExitoso();
            // 1.33 (coherencia de sync, §7.5): SIMETRÍA de
            // limpieza — un pull con la bajada limpia limpia
            // el error persistido igual que run()/push();
            // hasta la 1.32 pull() no lo limpiaba NUNCA y una
            // bajada ya curada dejaba el error viejo pegado
            // hasta el próximo ciclo completo. La limpieza
            // es de SU pierna: la bajada, las incidencias y
            // la sesión resuelta; un error de subida o de
            // ciclo general sobrevive a un pull limpio (no
            // es suyo).
            // 1.39 (GS-07, pieza ii): con una tabla del rol
            // en caída persistente (≥3 pasadas 404/403 con
            // sustancia local), la pierna 'bajada' NO se
            // limpia: run() sí consultaba la caída antes de
            // sellar, pero este pull limpio de los 2 min
            // borraba el error persistido que la señalaba y
            // la tabla caída quedaba invisible.
            final caidaPersistente =
                await _hayTablaCaidaPersistente();
            await _limpiarErrorCorridaSiPierna(caidaPersistente
                ? const {'incidencias', 'sesion'}
                : const {'bajada', 'incidencias', 'sesion'});
            _diarioVeredicto(EstadoCorrida.completa,
                bajados: bajados);
          }
        }
      }
    },
        tipoCorrida: tipoCorrida,
        origenCorrida: OrigenCorrida.automatica,
        disparadorCorrida: 'ciclo');
    if (noCorrio != null) return SyncResultado.noCorrio(noCorrio);
    final conteo = await _conteoPendientesSeguro();
    final fueraColaPull = await _conteoFueraColaSeguro();
    return SyncResultado(
      corrio: true,
      bajados: bajados,
      error: sinSesionPull ? mensajeSesionInvalida : errorPull,
      pendientesRestantes: conteo.total,
      esperandoConfirmacion: conteo.esperandoConfirmacion,
      porSubir: conteo.porSubir,
      conError: conteo.conError,
      deOtroUsuario: conteo.deOtroUsuario,
      trabajoFueraCola: fueraColaPull.total,
      conteoIndeterminado:
          conteo.indeterminado || fueraColaPull.indeterminado,
      cortadoPorLock: cortadoPorLock,
      pendientesAlEntrar: pendientesDentroLock,
    );
  }

  /// 1.45 (Avisos entre apps, P-6 + E-1/E-1b): bajada LIGERA
  /// de fondo — solo las tablas vigiladas (pagos y clientes),
  /// para que la tarea horaria detecte actividad de otros
  /// autores sin la app abierta. La guarda E-1b vive aquí:
  /// sin semilla de ambas tablas, con alguna marca en 0 o con
  /// una bandera de re-descarga/purga pendiente sobre una
  /// vigilada, NO corre (la bajada completa normal cubrirá el
  /// hueco cuando la app se use). Devuelve true si corrió.
  /// Nunca lanza: la tarea de fondo traga el resultado.
  Future<bool> pullLigeroAvisos() async {
    try {
      if (!AuthService().loggedIn) return false;
      if (!await AvisosActividad.instance.semillasCompletas()) {
        return false;
      }
      for (final t in tablasVigiladasAvisos) {
        if (await _db.getWatermarkTabla(t) <= 0) return false;
        if (await _db.getMeta('forzar_redescarga_$t') == '1') {
          return false;
        }
        if (await _db.getMeta('purga_v144_$t') == '1') return false;
      }
    } catch (_) {
      return false;
    }
    var corrio = false;
    try {
      // El Diario lo abre y lo cierra _conLock con el tipo y
      // el disparador dados; aquí solo corre la bajada y se
      // deja el veredicto.
      final noCorrio = await _conLock(
        () async {
          _avisosViaLigera = true;
          try {
            // 1.48 (F1C-11): la vía ligera horaria también honra
            // el cierre forzado del dueño — antes solo corría en
            // pull() y un entrenador expulsado seguía recibiendo
            // pagos/clientes frescos mientras no abriera la app.
            // Si el cierre se ejecutó, la sesión ya no vive y la
            // bajada no corre.
            await _verificarCierreForzado();
            if (!AuthService().loggedIn) return;
            final r = await _download(
                tablasFiltro: tablasVigiladasAvisos);
            _diarioVeredicto(
              r.fallidas == 0
                  ? EstadoCorrida.completa
                  : EstadoCorrida.parcial,
              bajados: r.aplicadas,
            );
            corrio = true;
          } finally {
            _avisosViaLigera = false;
          }
        },
        tipoCorrida: TipoCorrida.soloPull,
        disparadorCorrida: 'fondo_avisos',
      );
      if (noCorrio != null) corrio = false;
    } catch (_) {
      corrio = false;
    }
    return corrio;
  }

  /// 21/25: PRIMITIVA SEGURA de bajada completa. Reconstruye los
  /// espejos desde cero SIN borrar nada antes y SIN tocar la cola:
  /// 1. Marca `forzar_redescarga_<tabla>` en los espejos DEL
  ///    ROL (la lista canónica filtrada por
  ///    `tablasEspejoActivasParaRol`, no una copia a mano;
  ///    1.39 GS-07 i: las prohibidas del rol no se marcan).
  /// 2. Corre el pull completo: cada tabla se re-descarga desde
  ///    0 y se aplica por upsert. Si el pull cae a mitad, los
  ///    datos viejos quedan intactos (nunca se borra primero) y
  ///    las banderas sobreviven para el próximo ciclo.
  /// 3. La purga de filas que ya no están en el servidor solo
  ///    corre con las guardas H-03 (pasada completa + cola limpia
  ///    + serverSeq estable): con ops pendientes, el pull trae lo
  ///    nuevo pero NO purga, y el resultado lo dice.
  /// NO toca ops_queue (ni las sube ni las borra), fotos_cola,
  /// borradores de GymPedia, envios_transferencia ni prefs: solo
  /// metas de re-descarga y espejos. Si el pull lanza, la
  /// excepción se propaga y las banderas quedan para reintentar.
  Future<BajadaCompletaResultado> bajadaCompleta() async {
    final pendientesAntes = await _db.countPendingOps();
    // 1.39 (Argón GSYNC-TOTAL GS-07, pieza i): solo las
    // tablas DEL ROL — en un teléfono de entrenador, las
    // prohibidas nunca se descargan ni consumen la bandera:
    // marcarlas las dejaba «desfasadas» para siempre en
    // Reparar (capturarAtascos contaba las metas en crudo).
    final activas = tablasEspejoActivasParaRol(_esAdminSeguro);
    for (final t in activas) {
      await _db.setMeta('forzar_redescarga_$t', '1');
    }
    // 1.32 (O2F2S, M1): la corrida se registra con su tipo
    // propio (es forense: queda exenta de la poda por
    // cantidad como última bajada completa).
    final res = await pull(tipoCorrida: TipoCorrida.bajadaCompleta);
    // 1.50 (A1-25·a): el resultado cita la cifra contada
    // DENTRO del candado (la que vio la purga), no la de
    // antes de entrar — entre ambas la cola pudo drenarse
    // y el mensaje mentía sobre la purga diferida. El
    // contrato de conteo (countPendingOps) no cambia; si
    // el pull no corrió, vale la cifra previa.
    final pendientesParaMensaje =
        res.corrio ? res.pendientesAlEntrar : pendientesAntes;
    // Misma vista que el bucle de descarga: solo cuentan las
    // banderas con valor no vacío (metasConPrefijo filtra '').
    final conBandera =
        await _db.metasConPrefijo('forzar_redescarga_');
    final restantes = [
      for (final t in activas)
        if (conBandera.contains('forzar_redescarga_$t')) t,
    ];
    return BajadaCompletaResultado(
      bajados: res.bajados,
      pendientesAntes: pendientesParaMensaje,
      corrio: res.corrio,
      tablasPendientes: restantes,
    );
  }

  /// Si el dueño forzó el cierre, cierra sesión local (v1.0.12).
  Future<void> _verificarCierreForzado() async {
    try {
      final user = _auth.session?.user;
      final fc = user?.userMetadata?['forzar_cierre'];
      if (fc == null) return;
      final ultimo =
          int.tryParse(await _db.getMeta('forzar_cierre_visto') ?? '0') ?? 0;
      final marca = fc is int ? fc : int.tryParse('$fc') ?? 0;
      if (marca > ultimo) {
        // 1.48 (F1C-12): actuar primero, marcar al final (patrón
        // GS-11a). Antes la marca `forzar_cierre_visto` se
        // persistía ANTES de purgar/cerrar: un fallo transitorio
        // en ese hueco anulaba la expulsión para siempre. Ahora
        // la marca solo se escribe tras purgar y cerrar sesión;
        // si algo falla, queda rastro y el próximo pull reintenta.
        await LocalDb.purgaAlCerrarSesion();
        await _auth.signOut();
        await _db.setMeta('forzar_cierre_visto', '$marca');
        onSessionExpired?.call();
      }
    } catch (e) {
      AppLog.error('sync', 'cierre_forzado_fallo', d: '$e');
    }
  }

  /// H-08 (1.23): rol leído a prueba de contexto sin Supabase
  /// inicializado (tests sin sesión, isolates de diagnóstico):
  /// los getters de auth revientan con assert si la instancia
  /// no existe (lección 1.14 de tests), y ningún punto nuevo de
  /// H-08 puede tumbar un flujo que antes no tocaba auth. Sin
  /// sesión legible se asume NO admin: el corte conservador
  /// (menos tablas, mínimo de watermarks más corto). En la app
  /// real Supabase siempre está inicializado antes de sync.
  bool get _esAdminSeguro {
    try {
      return _auth.isAdmin;
    } catch (_) {
      return false;
    }
  }

  /// H-08 (1.23): borra las metas derivadas de sync_estado que
  /// un no-admin no debe conservar en el teléfono (usuarios APK
  /// y el feed global de actividad con montos). La llaman la
  /// purga de transición y el resync por cambio de huella (la
  /// identidad cambió: el directorio anterior es de OTRA
  /// sesión y el pull de estado de este mismo ciclo lo
  /// repuebla con el de la sesión nueva).
  Future<void> _limpiarMetasEstadoNoAdmin() async {
    await _db.borrarMeta('usuarios_apk');
    await _limpiarMetasActividadNoAdmin();
  }

  /// 1.29 (Oleada 4 · adopción del directorio): borra SOLO las
  /// metas de actividad global (con montos; solo las consume
  /// el Panel del dueño). El directorio `usuarios_apk` ya NO se
  /// borra en el pull: desde la pieza de servidor «gastos
  /// propias» (2026-11-07), la vista sync_estado entrega a
  /// cada entrenador SOLO su propia entrada (recorte por JWT
  /// en el servidor), así que el directorio que llega es el
  /// que el teléfono puede y debe guardar tal cual — sin él,
  /// D-A1 no puede resolver el nombre canónico del propio
  /// entrenador y sus gastos sincronizados quedan ocultos
  /// (fail-closed) en su propio teléfono.
  Future<void> _limpiarMetasActividadNoAdmin(
      {DatabaseExecutor? txn}) async {
    // 1.50 (A1-19·a): con ejecutor, los borrados corren
    // DENTRO de la transacción del llamador (borrarMeta no
    // admite ejecutor: se borra por la propia transacción).
    Future<void> borrar(String k) => txn != null
        ? txn.delete('meta', where: 'k=?', whereArgs: [k]).then((_) {})
        : _db.borrarMeta(k);
    await borrar('sync_estado_actividad');
    await borrar('sync_estado_actividad_serie');
    // 1.39 (G1, adjudicación N1 nº 6): el sello también se
    // borra — si quedara, un admin posterior heredaría una
    // compuerta cerrada sobre un feed que ya no está.
    await borrar('sync_estado_actividad_seq');
    // ACT-IMPL-12: la marca de avance del sello muere con él.
    await borrar('sync_estado_actividad_seq_ts');
  }

  /// 1.29 (Oleada 4): aplica la fila de sync_estado (ajustes,
  /// directorio de usuarios y actividad) a las metas locales.
  /// Extraído del pull como costura testeable (el GET va por
  /// un cliente HTTP no inyectable): el pull lo llama con la
  /// fila recibida y los tests lo invocan directo con la
  /// sesión fijada.
  ///
  /// Regla de rol: los AJUSTES se guardan siempre. El
  /// DIRECTORIO se guarda TAL COMO LLEGA para todo rol — el
  /// servidor es la autoridad del recorte (admin: completo;
  /// entrenador: solo su entrada) y la app NO re-filtra. La
  /// ACTIVIDAD global (con montos) solo se guarda al admin;
  /// al no-admin se le limpian las metas de actividad que una
  /// sesión anterior hubiera dejado, pero NUNCA el directorio.
  Future<void> aplicarEstadoServidor(Map<String, dynamic> fila) async {
    // 1.50 (A1-19·a): TODA la aplicación corre en UNA
    // transacción — antes ajustes, directorio y actividad
    // se escribían en awaits sueltos y un corte a mitad
    // dejaba una foto mezclada (ajustes nuevos con
    // directorio viejo). El patrón executor ya existía en
    // la casa (setMeta/setAjustes/getAjustes lo admiten).
    final d = await _db.db;
    await d.transaction((txn) async {
      if (fila['ajustes'] is Map) {
        final entrantes =
            Map<String, dynamic>.from(fila['ajustes'] as Map);
        // 1.37 (137-14, CAMPO-G1): fusión defensiva — las
        // claves bancarias/titular no se borran por un pull
        // vacío (ver fusionarAjustesIntocables).
        final locales = await _db.getAjustes(txn: txn);
        await _db.setAjustes(
            fusionarAjustesIntocables(entrantes, locales),
            executor: txn);
      }
      // v1.0.12: lista de usuarios APK (directorio). 1.29: para
      // TODO rol, tal como llega (ver el doc de arriba).
      if (fila['usuarios'] is List) {
        await _db.setMeta('usuarios_apk', jsonEncode(fila['usuarios']),
            executor: txn);
      }
      if (_esAdminSeguro) {
        // v1.0.15: feed de actividad reciente (solo dueño).
        if (fila['actividad'] is List) {
          await _db.setMeta(
              'sync_estado_actividad', jsonEncode(fila['actividad']),
              executor: txn);
        }
      } else {
        await _limpiarMetasActividadNoAdmin(txn: txn);
      }
    });
  }

  /// 1.39 (G2, adjudicación N1): lectura SEPARADA y tolerante
  /// del mapa `tablas_seq` de la vista (MAX(sync_seq) vivo
  /// por tabla, autoridad Postgres: la función
  /// sync_tablas_seq() + el subconjunto de secuencia propia
  /// calculado al vuelo por la vista). Devuelve el mapa por
  /// nombre de tabla de Supabase y, para no-admin, el entero
  /// auxiliar `__admin_seq_max` ya extraído del mapa. null si
  /// el servidor no lo expone (400: la columna no existe) o
  /// la fila no lo trae (el puente aún no lo publica): sin
  /// mapa, TODO se comporta como hoy.
  /// 1.51 (SYNC-OPT-03): parser del mapa `tablas_seq` crudo,
  /// extraído y COMPARTIDO entre [_leerMapaTablasSeq] (que no
  /// cambia de contrato: otros llamantes lo usan) y la lectura
  /// fusionada [_leerEstadoYMapaConfirmacion]. null si el
  /// crudo no es un mapa (la columna no vino o el puente aún
  /// no la publica).
  static ({Map<String, int> mapa, int? adminSeqMax})?
      _parsearMapaTablasSeq(Object? crudo) {
    if (crudo is! Map) return null;
    final mapa = <String, int>{};
    int? adminSeqMax;
    for (final e in crudo.entries) {
      final v = enteroTolerante(e.value);
      if (v == null) continue;
      if (e.key == '__admin_seq_max') {
        adminSeqMax = v;
      } else {
        mapa['${e.key}'] = v;
      }
    }
    return (mapa: mapa, adminSeqMax: adminSeqMax);
  }

  Future<({Map<String, int> mapa, int? adminSeqMax})?>
      _leerMapaTablasSeq() async {
    try {
      final r = await _getAuth(Uri.parse(
          '$_base/rest/v1/sync_estado?id=eq.1&select=tablas_seq'));
      if (r.statusCode != 200) return null;
      final rows = jsonDecode(r.body) as List;
      if (rows.isEmpty) return null;
      return _parsearMapaTablasSeq(rows.first['tablas_seq']);
    } on SessionExpired {
      // 1.50 (A1-18·a): la sesión expirada NO es «sin mapa»:
      // tragarla devolvía null y la confirmación podía salir
      // pullVerificado=true saltándose la compuerta de
      // borrados/incidencias con la sesión muerta. Se relanza
      // para que la corrida la juzgue como sesión, como en el
      // resto del motor; cualquier otro error sigue siendo
      // «sin mapa» (comportamiento de hoy).
      rethrow;
    } catch (_) {
      return null;
    }
  }

  /// 1.39 (G2, adjudicación N1 nº 14): ¿puede la compuerta
  /// saltar [tabla] en esta pasada? Solo si el mapa dice que
  /// no hay nada más nuevo que el cursor Y ninguna excepción
  /// aplica. Las excepciones mandan sobre el mapa:
  /// - secuencia propia (su seq es otro dominio: H-02);
  /// - reseteada o en purga en esta corrida;
  /// - `wm_err_<t>` o `wm_sinverificar_<t>` no vacíos;
  /// - `forzar_redescarga_<t> == '1'`.
  /// Tabla AUSENTE del mapa: solo se salta con cursor 0 y
  /// cero filas locales (con cursor o filas, no se salta:
  /// no cegar F-8 ni los olvidos tipo A-01). Y con cursor 0
  /// y servidor en 0, si el espejo guarda filas CONFIRMADAS
  /// tampoco se salta (guarda tipo F-7: que la pasada normal
  /// juzgue con su maquinaria H-02/F-7).
  Future<bool> _tablaSaltableG2(
    String tabla,
    String supTabla,
    int cursor, {
    required Map<String, int> mapa,
    required Set<String> tablasReseteadas,
    required Set<String> tablasPurga,
  }) async {
    if (tablasConSecuenciaPropia.contains(tabla)) return false;
    if (tablasReseteadas.contains(tabla) ||
        tablasPurga.contains(tabla)) {
      return false;
    }
    try {
      final err = await _db.getMeta('wm_err_$tabla');
      if (err != null && err.isNotEmpty) return false;
      final sinVer = await _db.getMeta('wm_sinverificar_$tabla');
      if (sinVer != null && sinVer.isNotEmpty) return false;
      if (await _db.getMeta('forzar_redescarga_$tabla') == '1') {
        return false;
      }
    } catch (_) {
      return false;
    }
    final seqMapa = mapa[supTabla];
    if (seqMapa == null) {
      if (cursor > 0) return false;
      try {
        return await _db.contar(tabla) == 0;
      } catch (_) {
        return false;
      }
    }
    if (seqMapa > cursor) return false;
    if (cursor == 0 && seqMapa == 0) {
      try {
        if (await _db.contarMirrorConfirmadas(tabla) > 0) {
          return false;
        }
      } catch (_) {
        return false;
      }
    }
    return true;
  }

  /// H-08 (1.23): purga de transición por rol, UNA sola vez
  /// (meta `migracion_h08_rol_v123`). Los teléfonos de entrenador
  /// que ya corren la app traen en su espejo datos que con el
  /// RLS nuevo ya no podrían bajar (gastos, lotes, cierres…):
  /// esta purga los destruye en el propio teléfono la primera
  /// vez que la 1.23 sincroniza como no-admin. Pasos:
  /// (a) fuera las filas CONFIRMADAS (sync_seq > 0) de las
  ///     tablas del Grupo 1 — ops_queue y filas optimistas
  ///     (sync_seq 0/NULL) jamás se tocan —;
  /// (b) liquidaciones_caja e incidencias_sync (Grupo 2, fuera
  ///     de tablasPurgables): fuera lo confirmado + watermark
  ///     de la tabla a 0, para que el servidor las repueble solo
  ///     con las filas del propio entrenador;
  /// (c) re-descarga forzada de clientes y pagos: bajan de nuevo
  ///     ya ENMASCARADOS por las vistas del servidor (sin
  ///     teléfono ni pagado_por de otros);
  /// (d) fuera las metas de sync_estado que exponen el negocio;
  /// (e) VACUUM forense único (ver LocalDb.vacuumForenseH08).
  /// La meta de transición se marca cuando los BORRADOS tienen
  /// éxito. A-2 (cierre 1.23): el VACUUM ya NO es compuerta de
  /// la meta — si falla (teléfono casi lleno, WAL retenido), la
  /// transición quedaba sin marcar y cada pull repetía los
  /// borrados y volvía a fijar las re-descargas forzadas
  /// (clientes y pagos completos, para siempre). Ahora el
  /// VACUUM fallido deja solo la meta `h08_vacuum_pendiente`,
  /// que se reintenta en syncs posteriores SIN repetir borrados
  /// ni re-fijar re-descargas (ver _reintentarVacuumH08Pendiente).
  /// Un fallo de BORRADO sí deja la meta sin marcar y el
  /// próximo sync reintenta la transición entera.
  /// Nunca lanza: una purga fallida no puede tumbar el pull.
  /// Devuelve true si la migración quedó completa (o no tocaba
  /// correrla en este rol).
  Future<bool> purgaTransicionH08SiToca({required bool esAdmin}) async {
    if (esAdmin) return true; // el dueño conserva todo su espejo
    try {
      if (await _db.getMeta('migracion_h08_rol_v123') == '1') {
        // Transición ya hecha: solo quedan los rezagos de una
        // sola vez (VACUUM forense pendiente y reparación de
        // pomos D-01), cada uno con su propia meta.
        await _reintentarVacuumH08Pendiente();
        await _repararPomosH08SiToca();
        return true;
      }
      final g1 = await _db.borrarEspejosConfirmados(
          LocalDb.tablasProhibidasEntrenador.toList());
      if (g1.fallos.isNotEmpty) {
        AppLog.error('sync', 'h08_transicion_fallos',
            d: 'grupo1=${g1.fallos.join(',')}');
        return false;
      }
      const grupo2FueraDePurga = ['liquidaciones_caja', 'incidencias_sync'];
      final g2 = await _db.borrarEspejosConfirmados(grupo2FueraDePurga);
      if (g2.fallos.isNotEmpty) {
        AppLog.error('sync', 'h08_transicion_fallos',
            d: 'grupo2=${g2.fallos.join(',')}');
        return false;
      }
      // 1.32 (F-19, ampliación de síntesis): los watermarks
      // de AMBOS grupos ya volvieron a 0 dentro de la
      // transacción de borrarEspejosConfirmados (antes este
      // llamador solo reseteaba el grupo 2 y el grupo 1 se
      // fiaba de las banderas de re-descarga de abajo).
      await _db.setMeta('forzar_redescarga_clientes', '1');
      await _db.setMeta('forzar_redescarga_pagos', '1');
      await _limpiarMetasEstadoNoAdmin();
      // A-2: los borrados tuvieron éxito → la transición queda
      // marcada AQUÍ, pase lo que pase con el VACUUM.
      await _db.setMeta('migracion_h08_rol_v123', '1');
      // Con la lista corregida (D-01), servicio_pomos nunca se
      // purgó en esta transición: la reparación no le toca.
      await _db.setMeta('h08_reparar_pomos_v1', '1');
      if (!await _db.vacuumForenseH08()) {
        // Sin VACUUM lo borrado queda legible en páginas libres,
        // pero la transición NO se repite: queda solo el
        // reintento del propio VACUUM en syncs posteriores.
        await _db.setMeta('h08_vacuum_pendiente', '1');
        AppLog.aviso('sync', 'h08_transicion_vacuum_pendiente');
      }
      AppLog.info('sync', 'h08_transicion_ok',
          d: 'borradas=${g1.borradas + g2.borradas}');
      return true;
    } catch (e) {
      AppLog.error('sync', 'h08_transicion_fallo', d: '$e');
      return false;
    }
  }

  /// A-2 (cierre 1.23): reintento del VACUUM forense de la
  /// transición H-08 cuando quedó pendiente. Solo corre si la
  /// meta `h08_vacuum_pendiente` está puesta; al lograrlo la
  /// limpia. No repite borrados ni re-fija re-descargas: el
  /// archivo se reescribe y nada más. Nunca lanza.
  Future<void> _reintentarVacuumH08Pendiente() async {
    try {
      if (await _db.getMeta('h08_vacuum_pendiente') != '1') return;
      if (await _db.vacuumForenseH08()) {
        await _db.borrarMeta('h08_vacuum_pendiente');
        AppLog.info('sync', 'h08_vacuum_pendiente_ok');
      } else {
        AppLog.aviso('sync', 'h08_vacuum_pendiente_reintento_fallo');
      }
    } catch (e) {
      AppLog.error('sync', 'h08_vacuum_pendiente_fallo', d: '$e');
    }
  }

  /// D-01 (cierre 1.23): reparación única de los teléfonos que
  /// corrieron la transición H-08 con la lista vieja, que SÍ
  /// purgaba `servicio_pomos`. Esas filas quedaron por debajo
  /// del watermark local, así que el pull normal jamás las
  /// re-trae: se resetea el watermark de la tabla a 0 UNA vez
  /// (meta `h08_reparar_pomos_v1`) y la próxima descarga la
  /// repuebla entera. Nunca lanza.
  Future<void> _repararPomosH08SiToca() async {
    try {
      if (await _db.getMeta('h08_reparar_pomos_v1') == '1') return;
      await _db.setWatermarkTabla('servicio_pomos', 0);
      await _db.setMeta('h08_reparar_pomos_v1', '1');
      AppLog.info('sync', 'h08_pomos_reparacion_watermark');
    } catch (e) {
      AppLog.error('sync', 'h08_pomos_reparacion_fallo', d: '$e');
    }
  }

  /// H-08 (1.23): huella del dueño actual del espejo —
  /// `"${userId}_${rol}_$telegramId"`. Si cambia (otro usuario
  /// u otro rol en el MISMO teléfono), el espejo local pertenece
  /// a otra persona y no puede heredarse.
  String get huellaEspejoActual {
    final rol = _auth.isOwner
        ? 'dueno'
        : (_auth.isAdmin ? 'admin' : 'entrenador');
    return '${_auth.userId ?? 'anon'}_${rol}_${_auth.telegramId ?? 0}';
  }

  /// H-08 (1.23): resync limpio si la huella del espejo cambió.
  /// - Sin huella guardada: se registra la actual y no se toca
  ///   nada (primera corrida; la purga de transición cubre los
  ///   teléfonos que ya traen datos de otro rol).
  /// - Huella igual: nada.
  /// - Huella distinta y el rol nuevo NO es admin: borrado
  ///   INMEDIATO de lo confirmado, aunque haya ops pendientes
  ///   (delta Argón H1: posponerlo dejaba el espejo del dueño
  ///   legible por el entrenador hasta que la cola se vaciara;
  ///   las ops pendientes viven en ops_queue y sus reflejos
  ///   locales tienen sync_seq == 0, que el borrado respeta).
  ///   De paso caen las metas de estado de no-admin.
  /// - Huella distinta, rol nuevo admin y cola CON pendientes:
  ///   se POSPONE sin tocar nada (las ops sin subir son del
  ///   usuario que las creó; en run() el push ya tuvo su
  ///   oportunidad antes de este chequeo y el próximo ciclo
  ///   reintenta; un admin no expone nada al esperar).
  /// - Huella distinta y cola vacía: fuera TODAS las filas
  ///   confirmadas (sync_seq > 0) de los espejos, watermarks de
  ///   las 39 a 0, huella actualizada — el _download que sigue
  ///   repuebla con las tablas del nuevo rol. Las filas
  ///   optimistas locales tampoco se tocan aquí (sync_seq 0).
  /// - Huella «anon_*» (sin sesión) contra una huella real
  ///   guardada: jamás dispara el borrado (delta Argón H2).
  /// Nunca lanza. Devuelve (resyncHecho, pospuesto).
  Future<({bool resyncHecho, bool pospuesto})> resyncEspejoSiCambioHuella(
      String huellaActual) async {
    try {
      final guardada = await _db.getMeta('espejo_owner_fingerprint');
      if (guardada == null) {
        await _db.setMeta('espejo_owner_fingerprint', huellaActual);
        return (resyncHecho: false, pospuesto: false);
      }
      if (guardada == huellaActual) {
        return (resyncHecho: false, pospuesto: false);
      }
      // Delta Argón H2: una huella degradada por falta de sesión
      // ('anon_entrenador_0') no es un cambio de usuario: nunca
      // borra contra una huella real guardada.
      if (huellaActual.startsWith('anon_')) {
        AppLog.aviso('sync', 'h08_resync_huella_anon');
        return (resyncHecho: false, pospuesto: true);
      }
      // Delta Argón H1: la postergación por cola ocupada solo
      // vale si el rol nuevo es admin (ver el doc de arriba).
      if (_esAdminSeguro && await _db.countPendingOps() > 0) {
        AppLog.aviso('sync', 'h08_resync_pospuesto_cola');
        return (resyncHecho: false, pospuesto: true);
      }
      // 1.32 (O2F2S, adjudicación F-19): ni con el rol nuevo
      // entrenador se borran las filas tocadas por ops
      // VIVAS — el subconjunto exceptuado las conserva y la
      // re-bajada las fusiona (guarda F-18).
      final excluirF19 = <String, Set<int>>{};
      try {
        final vc = await _db.clientesConOpViva();
        if (vc.isNotEmpty) excluirF19['clientes'] = vc;
        final vp = await _db.pagosConOpViva();
        if (vp.isNotEmpty) excluirF19['pagos'] = vp;
      } catch (_) {}
      final r = await _db.borrarEspejosConfirmados(tablasEspejo,
          excluirIds: excluirF19);
      if (r.fallos.isNotEmpty) {
        AppLog.error('sync', 'h08_resync_fallos',
            d: r.fallos.join(','));
        return (resyncHecho: false, pospuesto: true);
      }
      // 1.32 (F-19, ampliación de síntesis): los watermarks
      // ya volvieron a 0 DENTRO de la transacción de
      // borrarEspejosConfirmados — aquí ya no se compensan.
      if (!_esAdminSeguro) {
        await _limpiarMetasEstadoNoAdmin();
      }
      // 1.39 (Argón M4A-02): el resync por huella también
      // vacía las anotaciones de refresco sin escritura
      // (RAM y durable): eran del rol anterior y el espejo
      // acaba de re-bajarse por las vías normales.
      _refrescoSinEscrituraPendientes.clear();
      try {
        await _db.vaciarRefrescosSinEscrituraPendientes();
      } catch (_) {}
      await _db.setMeta('espejo_owner_fingerprint', huellaActual);
      AppLog.info('sync', 'h08_resync_ok', d: 'borradas=${r.borradas}');
      return (resyncHecho: true, pospuesto: false);
    } catch (e) {
      AppLog.error('sync', 'h08_resync_fallo', d: '$e');
      return (resyncHecho: false, pospuesto: true);
    }
  }

  /// Lógica interna de bajada (sin guard _running).
  /// Si [silencioso] es true, no emite fases de progreso (pull de
  /// mantenimiento tras un push; el usuario no pidió ver el proceso).
  /// v1.8.0 (Frente 5): devuelve las filas aplicadas en ESTA
  /// corrida (mismo conteo que alimentaba last_downloaded).
  /// 1.39 (G3, adjudicación N1 nº 21/22/24): confirmación
  /// LIGERA tras el push — sustituye al pull completo que
  /// push() hacía en cada ciclo horario. Lee el estado con
  /// el select ligero `server_seq,ajustes,usuarios` (sin
  /// `actividad`, desde el día 1, sin depender de G1),
  /// aplica ajustes y directorio por la costura de siempre
  /// y fija `_serverSeqConfirmadoEnCorrida` en memoria
  /// (estándar G#39 intacto), pero NO escribe la meta
  /// `server_seq` al alza: esa meta solo la avanzan pull()/
  /// run() junto con los watermarks (la afirmación contraria
  /// del diseño era FALSA: el cartel de novedades se juzga
  /// serverSeq > watermarkMinimo, y subir la meta sin bajar
  /// las tablas lo apagaría sin haber bajado nada).
  ///
  /// Borrados e incidencias SOLO si la compuerta de G2 los
  /// marca (su seq del mapa supera el cursor local):
  /// - incidencias: corren sus 4 bajadas dedicadas, como en
  ///   el alcance de sincronizarScope;
  /// - borrados (las 3 claves): su bajada vive dentro de
  ///   _download, sin método propio — si alguna se movió,
  ///   la confirmación ESCALA al pull completo de hoy
  ///   (las lápidas no se negocian por un atajo nuevo).
  /// Sin mapa (servidor viejo) no se marca nada: la
  /// confirmación es solo el estado, y el pull de los 2 min
  /// cubre el resto como hoy.
  ///
  /// Declarado (nº 24): una op puede quedar `enviada` hasta
  /// el próximo pull() (≤2 min), porque _syncOpStatus solo
  /// corre al cierre de _download.
  ///
  /// G41 (AUD-CONFIRMACIONES A5): la declaración anterior
  /// ya no es entera: este viaje AHORA también confirma
  /// las ops (ver el cuerpo). Una op puede seguir
  /// `enviada` si el puente aún no la aplicó cuando este
  /// viaje pasa — entonces la cazan los barridos diferidos
  /// con rearmes (A4) o el pull de siempre.
  Future<int> _doPullConfirmacion({CorteManifiesto? corte}) async {
    // 1.51 (SYNC-OPT-11): operación externa — el mapa de la
    // corrida nace limpio y la lectura fusionada lo puebla.
    _resetMapaCorrida();
    if (!await _jwtVigente()) {
      // Mismo juicio que _download: transporte ≠ sesión
      // muerta (F-5); sesión muerta = marca y cero.
      if (_jwtFalloFueTransporte) {
        throw StateError(
            'Sin conexión para confirmar la sesión; se reintenta luego');
      }
      _sinSesionEnCorrida = true;
      _serverSeqConfirmadoEnCorrida = null;
      return 0;
    }
    int? seqConfirmado;
    // 1.51 (SYNC-OPT-03): lectura ÚNICA fusionada (estado +
    // mapa en un viaje). El mapa de la compuerta sale de ESTA
    // fila; ya no hay segundo GET a sync_estado.
    final lectura = await _leerEstadoYMapaConfirmacion();
    // 1.51 (SYNC-OPT-11): la lectura fusionada puebla el mapa
    // de la corrida (leído, aunque resulte nulo).
    _mapaTablasSeqCorrida = lectura.mapa;
    _mapaLeidoEnCorrida = true;
    final fila = lectura.fila;
    if (fila != null) {
      await aplicarEstadoServidor(fila);
      seqConfirmado = enteroTolerante(fila['server_seq']);
    }
    _serverSeqConfirmadoEnCorrida =
        (seqConfirmado != null && seqConfirmado > 0)
            ? seqConfirmado
            : null;
    if (_serverSeqConfirmadoEnCorrida == null) {
      // 1.48 (F1C-14): aunque el estado no confirme seq, las
      // ops SÍ se confirman en este viaje (lo que anuncia
      // G41): antes el return temprano dejaba _syncOpStatus
      // condicionado a que sync_estado respondiera 200 con
      // server_seq > 0 en ese instante, y las ops quedaban
      // 'enviada' hasta el barrido del próximo pull.
      await _syncOpStatus();
      return 0;
    }
    // G41 (AUD-CONFIRMACIONES A5): la confirmación ligera
    // confirma también LAS OPS. Hasta hoy este viaje leía
    // el estado y el mapa pero no preguntaba por las ops
    // en 'enviada': su desenlace solo llegaba al cierre de
    // la bajada completa o por los barridos diferidos, y un
    // push con éxito no programaba ninguna comprobación
    // inmediata del resultado de sus propias ops.
    // _syncOpStatus es el mismo batch en lote del barrido,
    // se autoprotege (sin 'enviada' vuelve sin red; su
    // fallo queda en AppLog y no tumba esta confirmación)
    // y no toca `server_seq`: la guarda G3 nº 21 queda
    // intacta. Va ANTES de la compuerta: si los borrados
    // escalan a pull completo, la bajada barre de nuevo al
    // cierre, sin daño; si no escalan, las ops ya quedaron
    // confirmadas en este mismo viaje.
    await _syncOpStatus();
    // Compuerta de borrados e incidencias, con el mapa de la
    // lectura fusionada (SYNC-OPT-03). Sin mapa (servidor
    // viejo o fila sin la columna) no se marca nada, como hoy.
    final lecturaMapa = lectura.mapa;
    if (lecturaMapa == null) return 0;
    final mapa = lecturaMapa.mapa;
    Future<bool> marcada(String claveSup, String tablaLocal) async {
      final enMapa = mapa[claveSup];
      if (enMapa == null) return false;
      return enMapa > await _db.getWatermarkTabla(tablaLocal);
    }

    if (await marcada('sync_borrados', 'borrados') ||
        await marcada('sync_gympedia_borrados', 'gympedia_borrados') ||
        await marcada('sync_guia_borrados', 'guia_borrados')) {
      // Las lápidas se movieron: pull completo, como hoy.
      return _doPull(silencioso: true, corte: corte);
    }
    var bajados = 0;
    // 1.51 (SYNC-OPT-11): la decisión es la del helper único
    // (semántica OR; clave ausente en mapa presente → bajan,
    // el respaldo seguro). Orden del pliego: el corte agotado
    // se juzga PRIMERO — si ya salta, ni la decisión se paga.
    if (corte != null && corte.agotado) return 0;
    if (await _debenBajarIncidencias(mapa)) {
      bajados += await _pullTiposIncidencia(corte: corte);
      bajados += await _pullIncidencias(corte: corte);
      bajados += await _pullIncidenciasComentarios(corte: corte);
      bajados += await _pullIncidenciasFotos(corte: corte);
    }
    return bajados;
  }

  /// 1.51 (SYNC-OPT-03): lectura ÚNICA de la confirmación
  /// ligera — estado (server_seq, ajustes, usuarios) y mapa
  /// `tablas_seq` en UN viaje a sync_estado. La fusión ingenua
  /// rompería la tolerancia al servidor viejo (un 400 por la
  /// columna ausente tumbaría también el estado), así que:
  /// - 400 Y el error NOMBRA `tablas_seq` → respaldo al select
  ///   ligero de siempre, con mapa=null, y se memoriza en RAM
  ///   «este servidor no tiene la columna» (reset al perderse
  ///   la sesión) para no pagar el GET fallido en cada
  ///   confirmación. Coste en servidor viejo: los mismos 2 GET
  ///   de hoy, sin regresión.
  /// - 400 sin nombrarla → fallo real: NO hay respaldo ciego
  ///   (fila=null, como un estado no confirmado de hoy).
  /// - SessionExpired propaga sin respaldo (A1-18·a intacto).
  /// Devuelve la fila cruda (o null) y el mapa parseado con el
  /// parser compartido [_parsearMapaTablasSeq] (o null).
  Future<
      ({
        Map<String, dynamic>? fila,
        ({Map<String, int> mapa, int? adminSeqMax})? mapa
      })> _leerEstadoYMapaConfirmacion() async {
    if (_servidorSinTablasSeq) {
      final r = await _getAuth(Uri.parse('$_base/rest/v1/sync_estado'
          '?id=eq.1&select=server_seq,ajustes,usuarios'));
      if (r.statusCode != 200) return (fila: null, mapa: null);
      final rows = jsonDecode(r.body) as List;
      if (rows.isEmpty) return (fila: null, mapa: null);
      return (
        fila: Map<String, dynamic>.from(rows.first as Map),
        mapa: null
      );
    }
    final r = await _getAuth(Uri.parse('$_base/rest/v1/sync_estado'
        '?id=eq.1&select=server_seq,ajustes,usuarios,tablas_seq'));
    if (r.statusCode == 400 && r.body.contains('tablas_seq')) {
      _servidorSinTablasSeq = true;
      AppLog.aviso('sync', 'confirmacion_sin_tablas_seq',
          d: 'el servidor no expone tablas_seq: respaldo al '
              'select ligero y memoria en RAM');
      final rl = await _getAuth(Uri.parse('$_base/rest/v1/sync_estado'
          '?id=eq.1&select=server_seq,ajustes,usuarios'));
      if (rl.statusCode != 200) return (fila: null, mapa: null);
      final rowsL = jsonDecode(rl.body) as List;
      if (rowsL.isEmpty) return (fila: null, mapa: null);
      return (
        fila: Map<String, dynamic>.from(rowsL.first as Map),
        mapa: null
      );
    }
    if (r.statusCode != 200) return (fila: null, mapa: null);
    final rows = jsonDecode(r.body) as List;
    if (rows.isEmpty) return (fila: null, mapa: null);
    final fila = Map<String, dynamic>.from(rows.first as Map);
    return (fila: fila, mapa: _parsearMapaTablasSeq(fila['tablas_seq']));
  }

  Future<int> _doPull(
      {bool silencioso = false, CorteManifiesto? corte}) async {
    // 1.51 (SYNC-OPT-11): operación externa — el mapa de la
    // corrida nace limpio; _download lo puebla y la compuerta
    // de incidencias lo reutiliza.
    _resetMapaCorrida();
    // v1.2.9+47 (AppLog): instrumentación del pull.
    AppLog.info('sync', 'pull_ini');
    // H-08 (1.23): preparación del espejo por rol ANTES de bajar.
    // En run() el push ya corrió antes de este punto (la cola
    // tuvo su oportunidad de vaciarse). Ambos pasos se tragan
    // sus errores: jamás pueden tumbar el pull.
    // Delta Argón H2: sin JWT vigente la preparación NO corre —
    // sin sesión, huellaEspejoActual degrada a 'anon_entrenador_0'
    // y un «cambio de huella» ficticio podía destruir el espejo
    // del dueño antes de que _download abortara por JWT. El
    // chequeo vivía solo dentro de _download; aquí protege los
    // dos pasos destructivos (la descarga conserva el suyo).
    // Delta Argón H1: el orden se invierte — PRIMERO el resync
    // por huella (si el rol nuevo no es admin, borra lo
    // confirmado del anterior de inmediato) y DESPUÉS la purga
    // de transición, para que sus banderas forzar_redescarga_*
    // queden puestas tras el resync y la descarga de este mismo
    // ciclo las honre.
    try {
      if (await _jwtVigente()) {
        await resyncEspejoSiCambioHuella(huellaEspejoActual);
        await purgaTransicionH08SiToca(esAdmin: _esAdminSeguro);
      } else {
        AppLog.aviso('sync', 'h08_prep_sin_jwt');
      }
    } catch (e) {
      AppLog.error('sync', 'h08_preparacion_fallo', d: '$e');
    }
    try {
      if (!silencioso) _emit(SyncPhase.downloading);
      final resDownload =
          await _download(silencioso: silencioso, corte: corte);
      // 1.32 (O2F2S, F-1 adjudicado): el server_seq confirmado
      // de ESTA corrida se toma del VALOR DE RETORNO de la
      // bajada — capturado fuera del catch de sync_estado —
      // nunca de la meta, que puede ser vieja o valer 0.
      _serverSeqConfirmadoEnCorrida = resDownload.serverSeqConfirmado;
      final n = resDownload.aplicadas;
      // 1.32 (O2F2S, Pieza 4a): la bajada abortó por sesión
      // no válida — cero filas y NINGÚN sello de bajada buena.
      // El llamador (run/pull) traduce la marca a error
      // visible; aquí, además, la pasada de incidencias no
      // se intenta (moriría igual contra la misma guarda).
      if (_sinSesionEnCorrida) {
        _incidenciasOkUltimaPasada = true;
        _errorIncidenciasUltimaPasada = null;
        _emit(SyncPhase.idle);
        return 0;
      }
      // Yunque B (YB-TRA-10): esta bajada acaba de procesar
      // acceso_bloqueos; si su marca de error quedó limpia,
      // el espejo del candado vuelve a ser fiable tras una
      // importación y se levanta la marca que esta dejó.
      try {
        if (await _db.getMeta(kMetaCandadoTrasImportar) == '1') {
          final errBloq = await _db.getMeta('wm_err_acceso_bloqueos');
          if (errBloq == null || errBloq.isEmpty) {
            await _db.setMeta(kMetaCandadoTrasImportar, '');
            AppLog.info('sync', 'candado_tras_importar_verificado');
          }
        }
      } catch (_) {}
      // v1.3.0: acumulativo para bajados.
      final prevBajados =
          int.tryParse(await _db.getMeta('total_bajados') ?? '0') ?? 0;
      await _db.setMeta('total_bajados', '${prevBajados + n}');
      // (1.32, O2F2S: las metas ultimo_pull_detalle /
      // ultimo_pull_detalle_ts quedaron JUBILADAS con M1 —
      // el desglose por tabla vive en el diario de corridas;
      // ultimo_pull_ts se conserva como sello estricto.)
      // 1.35 (corrección E3, C1-02): el sello ESTRICTO
      // (ultimo_pull_ts) YA NO se escribe aquí. La bajada
      // principal limpia no basta: la pasada de incidencias
      // va DESPUÉS de este punto y, si fallaba, la frescura
      // quedaba sellada igual (ultimaBajadaReal toma el
      // máximo de last_pull_ok y ultimo_pull_ts) con el
      // canal de incidencias roto — y en 1.35 también sellan
      // los ciclos silenciosos. El sello estricto se escribe
      // más abajo, junto a last_pull_ok, con la condición
      // completa (incidenciasOk && fallidas == 0). Aquí solo
      // queda el sello parcial de la bajada principal.
      if (resDownload.fallidas > 0 && resDownload.aplicadas > 0) {
        // 1.35 (SP-00): bajada PARCIAL con filas aplicadas:
        // se sella aparte (ultimo_pull_parcial_ts) para que
        // el cartel diga la verdad entera — la última
        // bajada COMPLETA sigue siendo la del sello
        // estricto, pero cambios sí bajaron en esta.
        await _db.setMeta(
            'ultimo_pull_parcial_ts', isoHabana(ahoraHabana()));
      }
      // v1.3.0: pull de incidencias (tipos → incidencias, orden por FK).
      // Fix #11 (Sol): si falla, no se marca last_pull_ok general.
      var incidenciasOk = true;
      // 1.34 Campo 2 (P-9): con el presupuesto de la corrida
      // agotado, la pasada de incidencias ni se intenta (sus
      // 4 sub-bajadas quemarían timeouts contra la misma
      // red): queda como no-ok con su motivo, y el veredicto
      // de la corrida lo nombra por el corte, no por fallo.
      if (corte != null && corte.agotado) {
        incidenciasOk = false;
        _errorIncidenciasUltimaPasada =
            'presupuesto de la corrida agotado';
        AppLog.aviso('sync', 'incidencias_omitidas_corte');
        await _db.setMeta('last_pull_incidencias_error',
            'presupuesto de la corrida agotado');
      }
      try {
        if (incidenciasOk) {
        // 1.51 (SYNC-OPT-11): compuerta del mapa — el orden es
        // corte→mapa (el corte agotado ya saltó arriba, sin
        // leer el mapa) y el mapa es el de la corrida (lo
        // pobló _download: sin segundo GET). Sin novedades no
        // bajan; mapa null o clave ausente → bajan las 4 (el
        // comportamiento de hoy es el respaldo). SessionExpired
        // al leer el mapa propaga por el `on SessionExpired`
        // de abajo, sin avance de watermarks.
        final lecturaCorrida = await _mapaDeLaCorrida();
        final bajanIncidencias =
            await _debenBajarIncidencias(lecturaCorrida?.mapa);
        if (!bajanIncidencias) {
          AppLog.info('sync', 'incidencias_saltadas_mapa',
              d: 'el mapa de la corrida no trae novedad en '
                  'ninguna de las 4 claves');
        }
        if (bajanIncidencias) {
        await _pullTiposIncidencia(corte: corte);
        await _pullIncidencias(corte: corte);
        // Argón A2: pull de tablas hijas de incidencias.
        await _pullIncidenciasComentarios(corte: corte);
        await _pullIncidenciasFotos(corte: corte);
        }
        // Argón 1.21 (pregunta 1): sin _pullIncidenciasHistorial
        // (tabla inexistente en Supabase, 404 perpetuo).
        await _db.setMeta('last_pull_incidencias_ok',
            isoHabana(ahoraHabana()));
        // 1.48 (F1C-15): el éxito también LIMPIA el error de la
        // pasada anterior (como last_pull_ultimo_sync_error):
        // antes last_pull_incidencias_error quedaba escrito para
        // siempre tras la recuperación, un rastro obsoleto.
        await _db.setMeta('last_pull_incidencias_error', '');
        }
      } on _CicloSinLock {
        // 1.48 (F1C-06): las excepciones de CONTROL no son un
        // fallo de incidencias: relanzar (patrón expreso de
        // run(): «no es un fallo de pull reintentable»).
        rethrow;
      } on SessionExpired {
        rethrow;
      } catch (e) {
        incidenciasOk = false;
        // Yunque B (YB-SYNC-03): el error de ESTA pasada,
        // fresco para el veredicto de la corrida.
        _errorIncidenciasUltimaPasada = '$e';
        AppLog.error(
            'sync', 'pull_incidencias_fallo', d: '$e');
        await _db.setMeta(
            'last_pull_incidencias_error', '$e');
      }
      // Yunque B (YB-SYNC-03): la corrida (run) juzga su
      // sello con ESTA pasada, no solo con el watermark.
      _incidenciasOkUltimaPasada = incidenciasOk;
      if (incidenciasOk) _errorIncidenciasUltimaPasada = null;
      // 1.32 (O2F2S, M1): las 4 tablas de incidencias entran
      // al diario con su watermark de cierre y su estado:
      // la marca wm_err_<tabla> de la pasada manda; sin
      // marca, el veredicto global de la pasada.
      if (_diarioCorridaId != null) {
        for (final t in tablasIncidencias) {
          final errT = await _db.getMeta('wm_err_$t');
          final acum = _diarioTablas.putIfAbsent(
              t, () => AcumTablaDiario());
          acum.wmDespues = await _db.getWatermarkTabla(t);
          acum.estado = (errT != null && errT.isNotEmpty)
              ? EstadoTablaDiario.fallida
              : (incidenciasOk
                  ? EstadoTablaDiario.ok
                  : EstadoTablaDiario.fallida);
        }
      }

      // Fix #11: solo marcar OK si todo (incl. incidencias) funcionó.
      // 1.24.2: y sin filas fallidas en la bajada principal.
      // 1.39 (Argón M4A-01): y con el server_seq CONFIRMADO en
      // esta corrida — el mismo estándar positivo de
      // run()/push() (G#39). Si la lectura de sync_estado
      // falló, la bajada pudo traer filas, pero la frescura
      // NO se sella sobre una confirmación ausente.
      final seqConfirmadaPull = _serverSeqConfirmadoEnCorrida != null &&
          _serverSeqConfirmadoEnCorrida! > 0;
      if (incidenciasOk && resDownload.fallidas == 0 && seqConfirmadaPull) {
        await _db.setMeta(
            'last_pull_ok', isoHabana(ahoraHabana()));
        // E3 (C1-02): el sello estricto de frescura vive
        // AQUÍ, con la condición completa — es el que
        // Buscar presenta como «Actualizado» (1.24.2) y el
        // que SP-00 extendió a los ciclos silenciosos:
        // bajada principal limpia Y pasada de incidencias
        // sana. Antes se escribía tras la bajada principal,
        // antes de saber si las incidencias bajaron.
        await _db.setMeta('ultimo_pull_ts', isoHabana(ahoraHabana()));
        // 1.23 (W1): testigo del diagnóstico de espejo vacío —
        // cuántos clientes dejó esta bajada buena. Una bajada
        // que llega vacía NO lo pisa (registrarTestigoClientes
        // solo guarda conteos positivos): si lo pisara, el
        // propio fallo borraría su evidencia. Un fallo aquí no
        // puede tumbar el pull: es solo telemetría.
        try {
          // 1.28 (M1-A3/R3M1-F1): el testigo cuenta filas
          // LEGIBLES, como la evaluación del W1 (antes contaba
          // crudo y la variante corrupción quedaba ciega).
          await registrarTestigoClientes(
              (await _db.conteoMirrorLegible('clientes')).legibles);
        } catch (e) {
          AppLog.error('sync', 'w1_testigo_fallo', d: '$e');
        }
      }
      // E3 (C1-02): bajada principal limpia pero la pasada
      // de incidencias falló (o el corte la dejó sin
      // intentar), con filas aplicadas: sello PARCIAL — la
      // frescura estricta no avanza, pero el cartel puede
      // decir que cambios sí bajaron en esta corrida.
      if (!incidenciasOk &&
          resDownload.fallidas == 0 &&
          resDownload.aplicadas > 0) {
        await _db.setMeta(
            'ultimo_pull_parcial_ts', isoHabana(ahoraHabana()));
      }
      // v1.13.0 (F4, CONTRATO_F4_20261024): pull del espejo
      // sync_ultimo_sync (una fila por usuario). No bloquea
      // last_pull_ok: es informativo y la pantalla degrada a
      // «Sin registro de sync» si la tabla aún no existe (SQL_113
      // sin ejecutar → 404 tolerado dentro de _pullUltimoSync).
      // 1.39 (Argón M4A-05): con el corte de la corrida
      // agotado, el espejo informativo de último sync no
      // quema un viaje más (es informativo y no bloquea
      // ningún sello: la pantalla degrada a «Sin registro»).
      if (corte?.agotado == true) {
        AppLog.aviso('sync', 'pull_ultimo_sync_omitido_corte');
      } else {
        try {
          await _pullUltimoSync();
          await _db.setMeta('last_pull_ultimo_sync_error', '');
        } catch (e) {
          AppLog.error('sync', 'pull_ultimo_sync_fallo', d: '$e');
          await _db.setMeta('last_pull_ultimo_sync_error', '$e');
        }
      }
      // v1.3.1 (E5): el pull silencioso del push no pisa el contador.
      if (!silencioso) {
        await _db.setMeta('last_downloaded', '$n');
      }
      _emit(SyncPhase.idle);
      return n;
    } on SessionExpired {
      _sesionVencida();
      _emit(SyncPhase.idle);
      rethrow;
    } catch (e) {
      AppLog.error('sync', 'pull_fallo', d: '$e');
      _emit(SyncPhase.error, error: await _describeErrorVisible(e));
      await Future.delayed(const Duration(seconds: 2));
      _emit(SyncPhase.idle);
      rethrow;
    }
  }

  /// 1.15 (S1.7, pura y probada): ¿corresponde barrer tras el paso 2
  /// del push? Se barre si había ops 'enviada' anteriores o si algún
  /// envío pudo ser aceptado; NO se barre tras fallos inequívocos de
  /// red sin ops previamente enviadas; NUNCA se omite el barrido
  /// cuando el resultado del POST es ambiguo (timeout, 5xx: el
  /// servidor pudo haber aceptado). Sin POST ni fallo, se mantiene
  /// el barrido heredado (inocuo: el barrido es triestado y no
  /// marca nada si la lectura falla).
  static bool debeBarrerTrasPush({
    required bool habiaEnviadas,
    required bool algunEnvioAceptado,
    required bool resultadoAmbiguo,
    required bool falloInequivoco,
  }) {
    if (habiaEnviadas || algunEnvioAceptado || resultadoAmbiguo) {
      return true;
    }
    if (falloInequivoco) return false;
    return true;
  }

  /// 1.39 (Fluidez E-1, adjudicación Neon F-G1): ¿una op de la
  /// lista de envío entra en la verificación del Paso 1 de
  /// [_uploadOps]? Solo las que tienen historia de envío
  /// (intentos > 0 o marca de enviada): para una op que NUNCA
  /// salió, la verificación solo puede decir «el servidor no la
  /// conoce» — su propio desenlace — y cuesta 1 RTT antes de que
  /// el cobro salga. Si un POST anterior sí llegó (muerte del
  /// proceso entre el POST y el marcado local), el reenvío es
  /// idempotente por op_uuid (on_conflict ignore-duplicates en
  /// la subida y applied_ops en el puente): no hay doble
  /// aplicación posible.
  static bool opEntraEnVerificacionPaso1(Map<String, dynamic> op) =>
      ((op['intentos'] as num?)?.toInt() ?? 0) > 0 ||
      op['enviada_ts'] != null;

  /// 1.39 (Fluidez E-1): la lista EXACTA de UUIDs que el Paso 1
  /// de [_uploadOps] verifica: las ops de envío con historia y
  /// SIEMPRE las candidatas al destrabe F-10 (su degradación a
  /// 'pendiente' espera a esta confirmación: sin ella, una op
  /// que el servidor ya aplicó quedaría cancelable en el
  /// teléfono).
  static List<String> uuidsVerificacionPaso1(
          List<Map<String, dynamic>> ops,
          List<Map<String, dynamic>> candidatas) =>
      [
        for (final o in ops)
          if (opEntraEnVerificacionPaso1(o)) o['op_uuid'] as String,
        for (final o in candidatas) o['op_uuid'] as String,
      ];

  /// 1.39 (Fluidez E-2, adjudicación Neon F-G1, pura y probada):
  /// ¿el desenlace del push es el CASO LIMPIO que sustituye el
  /// barrido inmediato del Paso 3 por los barridos diferidos de
  /// 25/65 s? Exige envío aceptado, sin 'enviada' previas, sin
  /// ambigüedad y sin fallo inequívoco: el barrido inmediato
  /// tras un POST limpio solo puede ver las ops «en vuelo»
  /// (el puente aplica en su propia cadencia), pero con
  /// previas, ambigüedad o aborto es la red de seguridad
  /// F-10/S1.7 y queda intacto.
  static bool confirmacionDiferidaTrasPush({
    required bool habiaEnviadas,
    required bool algunEnvioAceptado,
    required bool resultadoAmbiguo,
    required bool falloInequivoco,
  }) =>
      algunEnvioAceptado &&
      !habiaEnviadas &&
      !resultadoAmbiguo &&
      !falloInequivoco;

  /// Yunque de Sincronización (YS-1, pura y probada): qué hacer
  /// con una op cuyo POST de subida devolvió [statusCode] con
  /// [cuerpo] de respuesta. Es la tabla que blinda la familia
  /// YS-2/NEW-1: antes, la rama 4xx de `_uploadUnaPorUna` marcaba
  /// 'rechazada' TODO 4xx sin salvavidas 23514, y un 401 nacido
  /// de un refresco de token imposible (sin red, `_reqAuth`
  /// devuelve el 401 original indistinguible de un rechazo)
  /// quemaba la op y revertía su cobro; como el camino en lote
  /// derivaba TODO 4xx al una-por-una, un solo corte de red
  /// durante el refresco podía quemar la cola entera en un
  /// ciclo. Ahora 401/403 se clasifican auth (la misma clase que
  /// `clasificarError` ya les daba) y van al bump seguro: la op
  /// queda en 'error' sin backoff ni reversión, a la espera del
  /// flujo de sesión.
  static Decision4xxPush decisionAnte4xxPush(
      int statusCode, String cuerpo) {
    if (statusCode == 401 || statusCode == 403) {
      return Decision4xxPush.bumpAuth;
    }
    if (statusCode == 408 || statusCode == 429 || statusCode >= 500) {
      return Decision4xxPush.bumpTransitorio;
    }
    if (statusCode >= 400 && statusCode < 500) {
      if (cuerpo.contains('23514')) return Decision4xxPush.bumpCheck;
      return Decision4xxPush.rechazada;
    }
    return Decision4xxPush.bumpTransitorio;
  }

  /// 1.39 (Fluidez E-2): arma (o re-arma) los dos barridos
  /// diferidos tras un push limpio. Coalescido: un push limpio
  /// nuevo cancela los temporizadores anteriores. Cada disparo
  /// corre [barridoSiHayEnviadas]: si un pull/run ya confirmó
  /// las ops, no quedan 'enviada' y el barrido es un no-op sin
  /// red. El barrido NO escribe la meta `server_seq` al alza ni
  /// toca `_doPullConfirmacion` (guarda G3 nº 21 intacta): solo
  /// aplica estados de ops vía [barridoConfirmacion].
  ///
  /// G41 (AUD-CONFIRMACIONES A4): la cadena ya no muere en
  /// el segundo barrido. Si tras el de +65 s aún quedan ops
  /// en vuelo, se rearma UN barrido a +150 s y, si aún
  /// quedan, otro a +300 s (tope: 2 rearmes). Antes, una op
  /// cuyo puente tardó más que el segundo barrido — el p90
  /// en horario de gym (60,4 s) cae justo tras él — quedaba
  /// en «Confirmación pendiente» hasta el pull de 2 min
  /// aunque ya estuviera aplicada.
  void _armarBarridosDiferidosConfirmacion() {
    _armarCadenaBarridosConfirmacion(
      primero: duracionBarridoDiferido1,
      segundo: duracionBarridoDiferido2,
      tercero: duracionBarridoDiferido3,
      cuarto: duracionBarridoDiferido4,
    );
  }

  /// G41 (A4): la cadena de barridos de confirmación con
  /// sus cuatro instantes absolutos desde el armado. Las
  /// etapas 1 y 2 se arman siempre; la 3 solo nace si la 2
  /// dejó ops en vuelo, y la 4 si la 3 también (los
  /// temporizadores de rearme esperan la DIFERENCIA hasta
  /// su instante absoluto). Coalescida como E-2: re-armar
  /// cancela toda la cadena anterior.
  void _armarCadenaBarridosConfirmacion({
    required Duration primero,
    required Duration segundo,
    required Duration tercero,
    required Duration cuarto,
  }) {
    _cancelarTimersBarridoConfirmacion();
    // N141-04-01: la generación de ESTA cadena. Si la
    // sesión cae mientras un barrido espera la red,
    // cancelarBarridosDiferidos() la invalida y el
    // rearme no nace aunque el barrido vuelva con saldo.
    // 1.49 (A1-17·b): armar una cadena NUEVA también avanza
    // la generación: una cadena vieja aún en vuelo (await de
    // red) quedaba con la MISMA gen que la nueva y podía
    // rearmar su etapa 3/4 sobre ella, dejando un timer
    // huérfano. Ahora la vieja nace superada.
    final gen = ++_genBarridos;
    Future<void> disparar(int etapa) async {
      var quedan = false;
      try {
        quedan = await _barridoDiferidoConfirmacion();
      } catch (_) {
        // Silencioso por diseño (como los barridos de E-2):
        // sin saldo fiable no se rearma; el pull/run de
        // siempre confirma las 'enviada' que queden.
        return;
      }
      if (gen != _genBarridos) return;
      if (!quedan) return;
      if (etapa == 2) {
        final demora =
            tercero > segundo ? tercero - segundo : Duration.zero;
        _timerBarridoDiferido3 =
            Timer(demora, () => unawaited(disparar(3)));
      } else if (etapa == 3) {
        final demora =
            cuarto > tercero ? cuarto - tercero : Duration.zero;
        _timerBarridoDiferido4 =
            Timer(demora, () => unawaited(disparar(4)));
      }
      // Etapa 4: tope de la cadena (2 rearmes). Lo que
      // quede lo barre el ciclo de siempre.
    }

    _timerBarridoDiferido1 =
        Timer(primero, () => unawaited(disparar(1)));
    _timerBarridoDiferido2 =
        Timer(segundo, () => unawaited(disparar(2)));
  }

  void _cancelarTimersBarridoConfirmacion() {
    _timerBarridoDiferido1?.cancel();
    _timerBarridoDiferido2?.cancel();
    _timerBarridoDiferido3?.cancel();
    _timerBarridoDiferido4?.cancel();
    _timerBarridoDiferido1 = null;
    _timerBarridoDiferido2 = null;
    _timerBarridoDiferido3 = null;
    _timerBarridoDiferido4 = null;
  }

  /// SYNC-1 A-02 (auditoría Neon 4, CONFIRMADA): el barrido
  /// diferido corría FUERA del candado — a los 25/65 s del
  /// push, sus timers aplicaban estados del servidor y
  /// escribían en la BD mientras un run/pull del ciclo de
  /// 2 min podía estar a mitad de camino (dos escritores sin
  /// serializar sobre las mismas filas). Ahora corre POR
  /// _conLock sin abrir corrida en el Diario (precedente
  /// GS-09a): si un ciclo está en curso, el barrido no corre
  /// (ese ciclo barre solo al confirmar) y si toma el
  /// candado, tras el barrido consume también el pull
  /// protegido y el refresco sin-escritura pendientes — el
  /// barrido puede ser justo el desenlace que los pidió.
  /// Devuelve si tras el barrido aún quedan ops sin
  /// confirmar en local (el saldo que la cadena de A4 usa
  /// para decidir el rearme). Si el candado lo tiene un
  /// ciclo en curso, el barrido no corre y devuelve false:
  /// ese ciclo barre solo al confirmar (doctrina A-02).
  Future<bool> _barridoDiferidoConfirmacion() async {
    var quedan = false;
    await _conLock(() async {
      await barridoSiHayEnviadas();
      // G41 (A4): el saldo tras barrer — lectura local sin
      // red sobre el mismo conjunto que dispara el barrido.
      quedan = (await _db.opsEnviadasOSospechosas()).isNotEmpty;
      await _drenarProtegidoYRefresco();
    }, registrarEnDiario: false);
    return quedan;
  }

  /// Costura de test (SYNC-1 A-02): arma los barridos
  /// diferidos con la acción REAL de producción y duraciones
  /// cortas inyectadas (las de producción, 25/65 s, harían el
  /// test inviable; la costura E-2 inyecta la acción entera y
  /// no prueba la de producción).
  /// G41 (A4): la costura arma la CADENA completa: [tercero]
  /// y [cuarto] son los instantes absolutos de los rearmes.
  @visibleForTesting
  void armarBarridosDiferidosConfirmacionParaTest({
    Duration primero = const Duration(milliseconds: 60),
    Duration segundo = const Duration(milliseconds: 200),
    Duration tercero = const Duration(milliseconds: 400),
    Duration cuarto = const Duration(milliseconds: 600),
  }) {
    _armarCadenaBarridosConfirmacion(
      primero: primero,
      segundo: segundo,
      tercero: tercero,
      cuarto: cuarto,
    );
  }

  /// SYNC-1 B-03: arma las dos sondas diferidas de
  /// confirmación de las ops de foto (a los 2 s y a los
  /// 5 s del push, las duraciones de FOTO-IMPL-3).
  /// Coalescido como los barridos: un push nuevo con fotos
  /// en confirmación re-arma las sondas.
  void _armarSondeoFotoDiferido() {
    _armarSondeoFoto(
      primero: duracionSondeoFoto1,
      segundo: duracionSondeoFoto1 + duracionSondeoFoto2,
    );
  }

  void _armarSondeoFoto({
    required Duration primero,
    required Duration segundo,
  }) {
    _timerSondeoFoto1?.cancel();
    _timerSondeoFoto2?.cancel();
    Future<void> disparar() async {
      try {
        await _sondeoFotoDiferido();
      } catch (_) {
        // Silencioso por diseño (como los barridos): la
        // confirmación llega por el barrido de siempre.
      }
    }

    _timerSondeoFoto1 = Timer(primero, () => unawaited(disparar()));
    _timerSondeoFoto2 = Timer(segundo, () => unawaited(disparar()));
  }

  /// SYNC-1 B-03: la sonda diferida corre POR _conLock sin
  /// Diario (la vía de A-02): si un ciclo está en curso, no
  /// corre — ese ciclo confirma por su cauce — y si toma el
  /// candado, comprueba primero en local si quedan ops de
  /// foto 'enviada' (sin red si ya confirmaron) y aplica
  /// _syncOpStatus como hacía el sondeo síncrono.
  /// G-INT-13: _syncOpStatus aplica estados de TODAS las
  /// ops 'enviada', no solo las de foto: si confirma el
  /// rechazo de una mutación de cliente, enciende el pull
  /// protegido o anota un refresco sin-escritura — y la
  /// sonda debe CONSUMIRLOS al salir, como hace el barrido
  /// diferido de A-02. Sin esto, los datos optimistas
  /// quedaban sin revertir hasta un ciclo posterior.
  Future<void> _sondeoFotoDiferido() async {
    await _conLock(() async {
      if (!await _hayOpsFotoEnviadas()) return;
      await _syncOpStatus();
      await _drenarProtegidoYRefresco();
    }, registrarEnDiario: false);
  }

  /// Costura de test (SYNC-1 B-03): arma las sondas con la
  /// acción REAL y duraciones cortas inyectadas.
  @visibleForTesting
  void armarSondeoFotoDiferidoParaTest({
    Duration primero = const Duration(milliseconds: 60),
    Duration segundo = const Duration(milliseconds: 200),
  }) {
    _armarSondeoFoto(primero: primero, segundo: segundo);
  }

  /// SYNC-1 B-03: cancela las sondas de foto armadas (la
  /// pérdida de sesión las cancela con los barridos: son
  /// optimizaciones de confirmación de la sesión que
  /// empujó).
  void cancelarSondeoFoto() {
    _timerSondeoFoto1?.cancel();
    _timerSondeoFoto2?.cancel();
    _timerSondeoFoto1 = null;
    _timerSondeoFoto2 = null;
  }

  void _armarBarridosDiferidos({
    required Future<void> Function() accion,
    required Duration primero,
    required Duration segundo,
  }) {
    _timerBarridoDiferido1?.cancel();
    _timerBarridoDiferido2?.cancel();
    Future<void> disparar() async {
      try {
        await accion();
      } catch (_) {
        // Silencioso por diseño: el barrido diferido es una
        // optimización de confirmación; si falla, las ops
        // quedan 'enviada' y el pull/run de siempre las
        // confirma por su cauce.
      }
    }

    _timerBarridoDiferido1 = Timer(primero, () => unawaited(disparar()));
    _timerBarridoDiferido2 = Timer(segundo, () => unawaited(disparar()));
  }

  /// Costura de test (Fluidez E-2): arma los barridos diferidos
  /// con una acción inyectable y las duraciones de producción.
  @visibleForTesting
  void armarBarridosDiferidosParaTest(Future<void> Function() accion) {
    _armarBarridosDiferidos(
      accion: accion,
      primero: duracionBarridoDiferido1,
      segundo: duracionBarridoDiferido2,
    );
  }

  /// 1.39 (Yunque Y-07): cancela los barridos diferidos
  /// de E-2 que estén armados. La invoca la pérdida de
  /// sesión (suscripción del constructor): un barrido es
  /// una optimización de confirmación de LA sesión que
  /// empujó; con la sesión muerta no marca nada
  /// (triestado) y en el caso extremo consultaría los
  /// UUID de la sesión anterior con el token del
  /// siguiente usuario del teléfono. Cancelar sin nada
  /// armado es un no-op.
  void cancelarBarridosDiferidos() {
    // N141-04-01: la generación avanza ANTES de cancelar
    // — los temporizadores armados caen abajo, y los
    // barridos EN VUELO (await de red en curso) quedan
    // invalidados: al volver no rearman nada.
    _genBarridos++;
    // G41 (A4): la cancelación cubre la cadena entera
    // (también los rearmes 3/4 si ya nacieron).
    _cancelarTimersBarridoConfirmacion();
    // G41 (AUD-CONFIRMACIONES A1): el temporizador de
    // vencimiento es la misma clase de optimización de la
    // sesión que empujó/encoló: cae con ella.
    _cancelarEmpujeRetencion();
    // SYNC-1 B-03: las sondas de foto son la misma clase de
    // optimización de la sesión que empujó: caen con ella.
    cancelarSondeoFoto();
  }

  /// Costura de test (Fluidez E-2): cancela los barridos
  /// diferidos armados (el singleton sobrevive a la suite).
  @visibleForTesting
  void cancelarBarridosDiferidosParaTest() {
    cancelarBarridosDiferidos();
  }

  /// 1.39 (Fluidez E-3): consume la bandera de push rebotado
  /// contra el candado de este isolate. La llama el finally de
  /// [_conLock] con el candado YA liberado: el push encadenado
  /// nace como corrida `solo_push` independiente (nunca dentro
  /// de la corrida que soltó: contaminaría su tipo, su
  /// contrato de resultado y sus presupuestos). Devuelve si
  /// había bandera. Los rebotes repetidos se coalescen en la
  /// propia bandera (un bool): diez rebotes arman un solo push.
  bool _consumirPushPendienteTrasLock() {
    if (!_pushPendienteTrasLock) return false;
    _pushPendienteTrasLock = false;
    Timer(const Duration(milliseconds: 200), pushEnSegundoPlano);
    return true;
  }

  /// 1.39 (Fluidez E-3): desenlace de un push en segundo plano
  /// que NO corrió. `enCurso` con una corrida propia en vuelo
  /// → bandera (el finally de [_conLock] la consume al soltar);
  /// `enCurso` sin corrida propia → el candado lo tiene otro
  /// isolate: temporizador externo. `sinSesion` → nada: sin
  /// sesión no hay nada que reintentar. (El motivo `enCurso`
  /// también nace de las barreras de mantenimiento/purga con
  /// `_running == false`: el temporizador externo las trata
  /// como rebote cross-isolate, inocuo por su tope ×3 y porque
  /// al disparar exige reclamables reales.)
  void _alRebotarPushEnSegundoPlano(SyncMotivoNoCorrio motivo) {
    if (motivo != SyncMotivoNoCorrio.enCurso) return;
    if (_running) {
      _pushPendienteTrasLock = true;
    } else {
      _armarReintentoLockExterno();
    }
  }

  void _armarReintentoLockExterno() {
    if (_timerReintentoLockExterno != null) return;
    if (_intentosReintentoLockExterno >=
        maxIntentosReintentoLockExterno) {
      return;
    }
    _timerReintentoLockExterno = Timer(duracionReintentoLockExterno,
        () {
      _timerReintentoLockExterno = null;
      unawaited(_dispararReintentoLockExterno());
    });
  }

  /// El temporizador externo solo empuja si AHORA hay ops
  /// reclamables de verdad (el predicado exacto de
  /// [LocalDb.hayOpsReclamablesAhora], espejo de
  /// `pendientesParaEnvio`): una op en su ventana de Deshacer o
  /// en backoff NO dispara nada — con el conteo crudo
  /// `porSubir`, la red encadenaría un push completo tras cada
  /// rebote y cada pull (trampa verificada en la adjudicación).
  Future<void> _dispararReintentoLockExterno() async {
    _intentosReintentoLockExterno++;
    try {
      String? uid;
      try {
        uid = _auth.userId;
      } catch (_) {}
      if (await _db.hayOpsReclamablesAhora(uid)) {
        pushEnSegundoPlano();
      }
    } catch (_) {
      // Silencioso: el reintento es una red de seguridad, no
      // una corrida; el ciclo programado de siempre sigue.
    }
  }

  /// Costura de test (Fluidez E-3): registra un rebote como lo
  /// haría [pushEnSegundoPlano] con el resultado ya conocido.
  @visibleForTesting
  void registrarRebotePushParaTest(SyncMotivoNoCorrio motivo) =>
      _alRebotarPushEnSegundoPlano(motivo);

  /// Costura de test (Fluidez E-3): fija si hay una corrida en
  /// vuelo en este isolate, para simular el rebote intra-isolate
  /// sin montar una corrida real.
  @visibleForTesting
  set corriendoParaTest(bool v) => _running = v;

  /// Costura de test (Fluidez E-3).
  @visibleForTesting
  bool get pushPendienteTrasLockParaTest => _pushPendienteTrasLock;

  /// Costura de test (Fluidez E-3).
  @visibleForTesting
  bool get reintentoLockExternoArmadoParaTest =>
      _timerReintentoLockExterno != null;

  /// Costura de test (Fluidez E-3).
  @visibleForTesting
  int get intentosReintentoLockExternoParaTest =>
      _intentosReintentoLockExterno;

  /// Costura de test (Fluidez E-3): consume la bandera como el
  /// finally de [_conLock].
  @visibleForTesting
  bool consumirPushPendienteTrasLockParaTest() =>
      _consumirPushPendienteTrasLock();

  /// Costura de test (Fluidez E-3): dispara ya el reintento
  /// externo (sin esperar los 20 s) y cancela su temporizador.
  @visibleForTesting
  Future<void> dispararReintentoLockExternoParaTest() async {
    _timerReintentoLockExterno?.cancel();
    _timerReintentoLockExterno = null;
    await _dispararReintentoLockExterno();
  }

  /// Costura de test (Fluidez E-3): deja la maquinaria de
  /// reintentos como nueva entre casos (el singleton
  /// sobrevive a la suite).
  @visibleForTesting
  void limpiarReintentosPushParaTest() {
    _pushPendienteTrasLock = false;
    _timerReintentoLockExterno?.cancel();
    _timerReintentoLockExterno = null;
    _intentosReintentoLockExterno = 0;
  }

  /// 1.15 (caso c): verificación silenciosa del pull — solo barre
  /// cuando existen ops que salieron alguna vez. Ops 'pendiente'
  /// que nunca salieron o 'error' NO disparan el barrido (no hay
  /// nada que confirmar en el servidor).
  /// 1.23 (Push-S P-5): el criterio se amplía a las 'pendiente'
  /// con enviada_ts (opsEnviadasOSospechosas): son las que el
  /// reset de atascadas devolvió a 'pendiente' y cuyo POST pudo
  /// haber sido aceptado antes de morir el ciclo.
  Future<
      ({
        int confirmadas,
        List<String> uuids,
        bool verificada,
        List<String> enVuelo
      })> barridoSiHayEnviadas({
    Future<Map<String, ResultadoOpServidor>> Function(List<String> uuids)?
        verificar,
  }) async {
    final enviadas = await _db.opsEnviadasOSospechosas();
    if (enviadas.isEmpty) {
      return (
        confirmadas: 0,
        uuids: <String>[],
        verificada: true,
        enVuelo: <String>[]
      );
    }
    return barridoConfirmacion(verificar: verificar);
  }

  /// v1.8.0 (Frente 5, punto E): barrido de confirmación — verifica
  /// contra el servidor TODAS las ops locales no terminales
  /// (incluidas las 'enviada' cuya confirmación se perdió: el caso
  /// de campo de confirmar_entrega, aplicada por el puente a las
  /// 11:42 y aún «pendiente» en el teléfono a las 12:34) y aplica
  /// localmente el estado que el servidor ya decidió.
  ///
  /// Era el paso 3 de [_uploadOps]; se extrajo para poder invocarlo
  /// también cuando el push muere antes de llegar a él (run() lo
  /// hace si el push falla) y para probarlo sin red: [verificar]
  /// es el seam de testeo, mismo patrón que
  /// [manifiestoDiarioSiToca]; en producción se usa
  /// [_resultadosOpsBatch].
  ///
  /// TRIESTADO (veredicto de Argón): si la lectura en lote falla,
  /// no se marca NADA y se reintenta en la próxima pasada.
  /// Devuelve cuántas ops quedaron confirmadas como aplicadas y
  /// los UUIDs procesados en la pasada (aplicadas + terminales,
  /// para el detalle del lote, como el paso 3 original).
  ///
  /// 1.37 (ASYNC-01): el resultado declara además si la
  /// verificación contra el servidor SÍ se pudo hacer
  /// ([verificada]: false si la lectura en lote lanzó) y qué
  /// ops el servidor conoce aún EN VUELO ([enVuelo]: su
  /// estado allí es 'pendiente' sin pausa). Es lo que
  /// [_forzarAtascadas] necesita para no degradar a ciegas.
  Future<
      ({
        int confirmadas,
        List<String> uuids,
        bool verificada,
        List<String> enVuelo
      })> barridoConfirmacion({
    Future<Map<String, ResultadoOpServidor>> Function(List<String> uuids)?
        verificar,
  }) async {
    var confirmadas = 0;
    final uuids = <String>[];
    final enVuelo = <String>[];
    var verificada = true;
    // 1.48 (F1C-18): el barrido filtra por el usuario de la
    // sesión, como el envío — antes trabajaba sobre
    // unappliedOps() sin filtro y el cierre desde espejo podía
    // cerrar una op AJENA (p. ej. en necesita_revision) durante
    // la sesión equivocada. Sin sesión legible no hay filtro
    // que aplicar (lectura tolerante, patrón de
    // _forzarAtascadas).
    String? uidBarrido;
    try {
      uidBarrido = _auth.userId;
    } catch (_) {}
    final sinConfirmar = [
      for (final o in await _db.unappliedOps())
        if (uidBarrido == null ||
            o['user_id'] == null ||
            '${o['user_id']}' == '$uidBarrido')
          o
    ];
    if (sinConfirmar.isEmpty) {
      return (
        confirmadas: confirmadas,
        uuids: uuids,
        verificada: verificada,
        enVuelo: enVuelo
      );
    }
    // 1.39 (Argón GSYNC-TOTAL GS-01, bloqueante): las ops en
    // 'necesita_revision' cuya incidencia YA resolvió el dueño
    // se cierran desde el espejo local ANTES de preguntar al
    // servidor — su respuesta para esas ops es estructuralmente
    // invariable ('necesita_revision' para siempre, porque el
    // RPC deriva el estado de sync_ops.resultado y nadie lo
    // reescribe al resolver). Las cerradas salen de la consulta
    // en lote: ya son terminales.
    final cierreEspejo = await _cerrarOpsRevisionDesdeEspejo(sinConfirmar);
    confirmadas += cierreEspejo.confirmadas;
    uuids.addAll(cierreEspejo.uuids);
    final restantes = [
      for (final o in sinConfirmar)
        if (!cierreEspejo.cerradas.contains(o['op_uuid'] as String)) o
    ];
    if (restantes.isEmpty) {
      return (
        confirmadas: confirmadas,
        uuids: uuids,
        verificada: verificada,
        enVuelo: enVuelo
      );
    }
    Map<String, ResultadoOpServidor> confirmados = {};
    try {
      confirmados = await (verificar ?? _resultadosOpsBatch)(
          [for (final o in restantes) o['op_uuid'] as String]);
    } on SessionExpired {
      // 1.50 (A1-13·b): ídem en el barrido — la sesión
      // muerta se relanza, no se traga como «no verificada»
      // para seguir trabajando contra ella.
      rethrow;
    } catch (e) {
      verificada = false;
      debugPrint('WARN confirmación batch falló, se reintenta luego: $e');
      // 1.32 (O2F2S, adjudicación F-14, de R1#6D): el fallo
      // de verificación del barrido deja RASTRO VISIBLE
      // (AppLog + meta), no solo debugPrint — las ops quedan
      // en limbo 'enviada' y alguien debe poder ver por qué.
      AppLog.error('sync', 'barrido_confirmacion_fallo', d: '$e');
      try {
        await _db.setMeta('ultimo_barrido_fallo',
            '${isoHabana(ahoraHabana())}|$e');
      } catch (_) {}
    }
    for (final op in restantes) {
      final uuid = op['op_uuid'] as String;
      final rec = confirmados[uuid];
      // SA-01 (auditoría sync 1.21): una op PAUSADA por el
      // candado llega normalizada como 'pendiente' (el puente
      // no la marca aplicada) pero su resultado trae el código
      // ACCESO_PAUSADO: debe llegar a _aplicarEstadoServidor
      // para retenerse +6 h; si se salta como 'pendiente' a
      // secas, se re-POSTea en cada ciclo y el despertar por
      // desbloqueo no la encuentra.
      if (rec == null) {
        continue;
      }
      if (rec.estado == 'pendiente' &&
          !esAccesoPausado(rec.resultado)) {
        // 1.37 (ASYNC-01): el servidor la conoce EN VUELO —
        // se anota para que nadie la degrade a 'pendiente'
        // (volvería a ser cancelable sin haberse resuelto).
        enVuelo.add(uuid);
        continue;
      }
      if (await _aplicarEstadoServidor(op, rec)) {
        // 1.23 (Push-S P-3): marcar la incidencia sincronizada y
        // limpiar la fila optimista viven dentro de
        // _aplicarEstadoServidor (antes solo este llamador los
        // hacía; el paso 1 de _uploadOps confirmaba sin ellos).
        confirmadas++;
        uuids.add(uuid);
      } else if (esTerminalParaDetalle(rec)) {
        // v1.3.5 (Argón ajuste 2): rechazada o en revisión en este
        // ciclo: va al detalle del lote con su motivo en rojo.
        uuids.add(uuid);
      }
    }
    return (
      confirmadas: confirmadas,
      uuids: uuids,
      verificada: verificada,
      enVuelo: enVuelo
    );
  }

  /// 1.39 (Argón GSYNC-TOTAL GS-01, BLOQUEANTE): cierra en local
  /// las ops en 'necesita_revision' cuya incidencia ya resolvió
  /// el dueño. El mecanismo del defecto: el RPC vivo
  /// `op_aplicada_con_resultado_batch` deriva el estado SOLO de
  /// `sync_ops.resultado`, y nadie reescribe esa fila cuando la
  /// incidencia se aprueba o se descarta — el barrido preguntaba
  /// cada ciclo y el servidor respondía «necesita_revision» para
  /// siempre, así que el teléfono de origen nunca volvía a
  /// «Al día» sin que el entrenador descartara a mano una op que
  /// el dueño ya había decidido. El espejo `incidencias_sync`
  /// SÍ baja la resolución (el puente re-secuencia la fila al
  /// resolverla): este cruce aplica el desenlace reutilizando
  /// [_aplicarEstadoServidor] con un resultado sintético fiel —
  /// aprobada → 'aplicada'; descartada → 'rechazada' con el
  /// motivo definitivo HB01R-01 que el propio servidor sella
  /// (sync.py, apply_operations), para que la Cola lo explique
  /// como descarte del dueño y no como rechazo corregible.
  /// Nunca lanza: un espejo ilegible deja las ops como están y
  /// el barrido sigue su curso normal contra el servidor.
  Future<
      ({
        int confirmadas,
        List<String> uuids,
        Set<String> cerradas
      })> _cerrarOpsRevisionDesdeEspejo(
      List<Map<String, dynamic>> ops) async {
    var confirmadas = 0;
    final uuids = <String>[];
    final cerradas = <String>{};
    final enRevision = [
      for (final o in ops)
        if (o['estado'] == 'necesita_revision') o
    ];
    if (enRevision.isEmpty) {
      return (confirmadas: confirmadas, uuids: uuids, cerradas: cerradas);
    }
    List<Map<String, dynamic>> espejo;
    try {
      // 1.49 (A1-05·b): solo las filas resueltas de ESTAS ops,
      // no la tabla entera (ver LocalDb.incidenciasSyncResueltasDeOps).
      espejo = await _db.incidenciasSyncResueltasDeOps(
          [for (final o in enRevision) '${o['op_uuid'] ?? ''}']);
    } catch (_) {
      return (confirmadas: confirmadas, uuids: uuids, cerradas: cerradas);
    }
    // Resolución vigente por op_uuid: una op engendra UNA
    // incidencia; si hubiera más de una fila resuelta, manda
    // la de mayor sync_seq (la re-secuenciada al resolver).
    final resueltas = <String, Map<String, dynamic>>{};
    final seqDe = <String, int>{};
    for (final fila in espejo) {
      final estado = '${fila['estado'] ?? ''}';
      if (estado != 'aprobada' && estado != 'descartada') continue;
      final opUuid = '${fila['op_uuid'] ?? ''}';
      if (opUuid.isEmpty) continue;
      final seq = (fila['sync_seq'] as num?)?.toInt() ?? 0;
      if (seq >= (seqDe[opUuid] ?? -1)) {
        resueltas[opUuid] = fila;
        seqDe[opUuid] = seq;
      }
    }
    if (resueltas.isEmpty) {
      return (confirmadas: confirmadas, uuids: uuids, cerradas: cerradas);
    }
    for (final op in enRevision) {
      final uuid = op['op_uuid'] as String;
      final fila = resueltas[uuid];
      if (fila == null) continue;
      final ResultadoOpServidor rec;
      if (fila['estado'] == 'aprobada') {
        rec = (
          estado: 'aplicada',
          resultado: {
            'ok': true,
            'resultado': {
              'cierre_por_incidencia': 'aprobada',
              'incidencia_id': '${fila['id'] ?? ''}',
            },
          },
          error: null,
        );
      } else {
        // El texto exacto que el servidor sella al descartar
        // (HB01R-01): esDescarteDefinitivoDueno lo reconoce.
        const motivo = 'operación descartada por el dueño: el '
            'descarte es definitivo y no se puede re-aplicar';
        rec = (
          estado: 'rechazada',
          resultado: {
            'ok': false,
            'error': motivo,
            'cierre_por_incidencia': 'descartada',
            'incidencia_id': '${fila['id'] ?? ''}',
          },
          error: motivo,
        );
      }
      // 1.50 (A1-14·b + A1-16·c): aislamiento por op y
      // `cerradas` SOLO si la aplicación corrió — antes el
      // uuid entraba en cerradas incondicionalmente tras la
      // llamada y, si esta lanzaba, el barrido entero caía
      // y la op quedaba además excluida de la consulta al
      // servidor sin haberse cerrado.
      bool aplicadaOp;
      try {
        aplicadaOp = await _aplicarEstadoServidor(op, rec);
      } catch (e) {
        AppLog.error('sync', 'cierre_espejo_aplicar_fallo',
            d: '$uuid: $e');
        continue;
      }
      if (aplicadaOp) {
        confirmadas++;
        uuids.add(uuid);
      } else if (esTerminalParaDetalle(rec)) {
        uuids.add(uuid);
      }
      cerradas.add(uuid);
    }
    return (confirmadas: confirmadas, uuids: uuids, cerradas: cerradas);
  }

  // -- subida ----------------------------------------------------------

  String? _deviceTagCache;

  /// H-09 (1.20): etiqueta de ESTA instalación para la auditoría
  /// de sync_ops. Antes era la constante 'apk-android' en los dos
  /// caminos de subida: dos aparatos con la misma cuenta eran
  /// indistinguibles en el servidor. Ahora es `apk-<uuid>` con un
  /// UUID v4 generado UNA vez y persistido en la meta local
  /// `device_tag_id` (única fuente: los dos caminos llaman aquí).
  ///
  /// Es un identificador DECLARATIVO de auditoría: no autoriza
  /// nada ni decide atribución (la autoría sigue siendo la
  /// persona, por su cuenta). Limitación conocida: una copia o
  /// restauración de los datos de la app conserva el mismo id, y
  /// dos instalaciones clonadas compartirían etiqueta.
  Future<String> deviceTag() async {
    final cache = _deviceTagCache;
    if (cache != null) return cache;
    var id = await _db.getMeta('device_tag_id');
    if (id == null || id.isEmpty) {
      id = const Uuid().v4();
      await _db.setMeta('device_tag_id', id);
    }
    return _deviceTagCache = 'apk-$id';
  }

  /// Devuelve la cantidad de ops que quedaron aplicadas.
  ///
  /// Envío en lote (punto 19): varias ops por petición PostgREST
  /// (bulk + on_conflict para idempotencia), menos viajes de ida y vuelta
  /// con conexiones de alta latencia.
  Future<
      ({
        int aplicadas,
        List<String> uuids,
        bool abortadoPorAuth,
        bool abortadoPorTransporte
      })>
  _uploadOps({bool forzar = false, CorteManifiesto? corte}) async {
    var aplicadas = 0;
    // v1.3.5 (detalle Subidos): UUIDs confirmados en esta corrida, para
    // que el detalle liste exactamente lo que cuenta last_uploaded.
    final uuids = <String>[];
    // 1.15 (S1.7): estado previo y resultado del paso 2, para decidir
    // si corresponde el barrido del paso 3 (ver debeBarrerTrasPush).
    // Se captura ANTES de la reactivación de 'enviada' > 2 min: una
    // op que ya había salido sigue contando como "previamente
    // enviada" aunque el reset la devuelva a 'pendiente'.
    var habiaEnviadas = false;
    // 1.49 (A1-04·b): la lista de 'enviada' se lee UNA vez y
    // la comparten el cálculo de habiaEnviadas y el de
    // candidatasReset (entre ambas lecturas no hay ninguna
    // escritura: solo se fijaba _corteUnaPorUna en null).
    List<Map<String, dynamic>>? enviadasLeidas;
    try {
      // 1.48 (F1C-18): el conteo también filtra por usuario
      // (las 'enviada' ajenas no son historia de envío de
      // esta sesión).
      final uidEnvio = _auth.userId;
      enviadasLeidas = await _db.opsByEstado('enviada');
      habiaEnviadas = enviadasLeidas.any((o) =>
          uidEnvio == null ||
          o['user_id'] == null ||
          '${o['user_id']}' == '$uidEnvio');
    } catch (_) {}
    // F-13: el corte del una-por-una es de ESTA corrida.
    _corteUnaPorUna = null;
    var algunEnvioAceptado = false;
    var resultadoAmbiguo = false;
    var falloInequivoco = false;
    // 1.32 (O2F2S, adjudicación F-10, de R3#1 — CRÍTICA): el
    // destrabe de 'enviada' viejas se INVIERTE. Antes la
    // degradación a 'pendiente' se escribía EN DISCO antes
    // de confirmar nada: si el servidor YA había aplicado
    // la op (un cobro real), quedaba 'pendiente' =
    // CANCELABLE por el usuario en el teléfono mientras el
    // servidor conservaba el cargo. Ahora:
    //   (1) las candidatas se calculan SIN escribir nada;
    //   (2) el Paso 1 de confirmación corre sobre
    //       pendientes + candidatas;
    //   (3) solo se degrada la candidata AUSENTE del lote
    //       (el servidor confirmó no conocerla); la que el
    //       servidor tiene en vuelo sigue 'enviada'; la
    //       aplicada/terminal la resuelve el bucle de
    //       aplicación. Si la confirmación FALLA por red,
    //       no se degrada NINGUNA.
    // El cálculo de candidatas conserva las reglas de
    // siempre: corte por INSTANTE en Dart
    // (enviadaDebeResetear; la comparación lexicográfica
    // vieja resbalaba en la hora repetida del fall-back) y
    // nunca ops de otro usuario (user_id NULL sí: previas
    // a la atribución por usuario).
    final candidatasReset = <Map<String, dynamic>>[];
    try {
      final corteMs = ahoraUtcReal()
          .subtract(const Duration(minutes: 2))
          .millisecondsSinceEpoch;
      final uidR = _auth.userId;
      for (final op in enviadasLeidas ?? await _db.opsByEstado('enviada')) {
        final duenio = op['user_id'];
        if (uidR != null && duenio != null && '$duenio' != '$uidR') {
          continue;
        }
        if (enviadaDebeResetear(op['enviada_ts'] as String?, corteMs)) {
          candidatasReset.add(op);
        }
      }
    } catch (_) {}
    // v1.0.16: solo subir las ops del usuario actual. Las de otro
    // usuario quedan en espera hasta que su dueño vuelva a entrar.
    // v1.2.5 (D14): respeta el backoff de reintentos.
    final uid = _auth.userId;
    final ops = await _db.pendientesParaEnvio(uid, forzar: forzar);
    final ajenas = await _db.countOpsAjenas(uid);
    if (ajenas > 0) {
      _emit(SyncPhase.uploading,
          detalle: '$ajenas cambios de otro usuario en espera…');
    }
    // 1) las ya aplicadas se marcan sin reenviar
    // v1.3.4 (Argón Ítem 1): verificación en lote CON resultado, sin N+1.
    // Opción A (preferida): RPC op_aplicada_con_resultado_batch;
    // Opción B (fallback): un solo GET por lote con op_uuid=in.(...).
    // Si la verificación falla (red), se reenvía todo: el POST es
    // idempotente por op_uuid. (F-10: las CANDIDATAS al
    // destrabe entran en esta misma verificación y su
    // degradación espera a su resultado.)
    // 1.39 (Fluidez E-1): la verificación solo pregunta por las
    // ops con historia de envío y por las candidatas — ver
    // uuidsVerificacionPaso1. Una op nunca enviada no gasta el
    // RTT: su desenlace aquí sería siempre «se envía».
    final porEnviar = <Map<String, dynamic>>[];
    Map<String, ResultadoOpServidor> estados = {};
    // 1.51 (SYNC-OPT-05): la verificación del Paso 1 vive en
    // _verificarPaso1 (UN reintento inmediato ante fallo
    // no-sesión; ver su doc). SessionExpired se relanza desde
    // ahí (A1-13·b intacto).
    final paso1 = await _verificarPaso1(
        uuidsVerificacionPaso1(ops, candidatasReset),
        corte: corte);
    estados = paso1.estados;
    final verificacionOk = paso1.ok;
    // (3) F-10: el destrabe, SOLO con la confirmación en la
    // mano. Las candidatas que el bucle de aplicación debe
    // procesar (degradadas y aplicadas/terminales) se
    // suman a su lista; las que el servidor tiene en vuelo
    // quedan 'enviada' intactas.
    final candidatasAlBucle = <Map<String, dynamic>>[];
    if (candidatasReset.isNotEmpty) {
      final aDegradar = <String>[];
      for (final op in candidatasReset) {
        final uuid = op['op_uuid'] as String;
        if (!verificacionOk) {
          // La confirmación falló por red: NO se degrada
          // ninguna — quedan 'enviada' (no cancelables) y
          // el próximo ciclo reintenta la confirmación.
          continue;
        }
        final rec = estados[uuid];
        if (rec == null) {
          // El servidor confirmó NO conocerla: el destrabe
          // es seguro y la op vuelve al flujo de envío.
          aDegradar.add(uuid);
          candidatasAlBucle.add(op);
        } else if (rec.estado == 'pendiente' &&
            !esAccesoPausado(rec.resultado)) {
          // El servidor la tiene EN VUELO: sigue 'enviada';
          // ni se degrada ni se reenvía en este ciclo.
          continue;
        } else {
          // Aplicada o terminal en el servidor: la resuelve
          // el bucle de aplicación, sin degradar.
          candidatasAlBucle.add(op);
        }
      }
      if (aDegradar.isNotEmpty) {
        try {
          final db = await _db.db;
          final marcas = List.filled(aDegradar.length, '?').join(',');
          await db.update(
            'ops_queue',
            {'estado': 'pendiente', 'error': null},
            where: "estado = 'enviada' AND op_uuid IN ($marcas)",
            whereArgs: aDegradar,
          );
        } catch (_) {}
      }
    }
    for (final op in [...ops, ...candidatasAlBucle]) {
      final uuid = op['op_uuid'] as String;
      final rec = estados[uuid];
      if (rec != null &&
          rec.estado == 'pendiente' &&
          !esAccesoPausado(rec.resultado) &&
          '${op['estado']}' == 'pendiente') {
        // 1.48 (F1C-17): simetría con el destrabe F-10 — si el
        // servidor ya tiene la op EN VUELO, una op local en
        // 'pendiente' tampoco se re-POSTea en este ciclo: antes
        // se reenviaba y cada fallo ambiguo del lote la bumpeaba
        // vía _bumpConReversion, quemando su cupo de intentos
        // mientras el puente la procesaba. Ni se envía ni se
        // bumpea: el próximo ciclo la verifica de nuevo.
        continue;
      }
      if (rec == null ||
          (rec.estado == 'pendiente' &&
              !esAccesoPausado(rec.resultado))) {
        // Sin evidencia del servidor (o aún en vuelo): se reenvía.
        // SA-01: la excepción es la op PAUSADA (código en el
        // resultado): no se reenvía, se retiene vía
        // _aplicarEstadoServidor.
        porEnviar.add(op);
        continue;
      }
      // 1.50 (A1-14·b + A1-16·c): aislamiento POR OP — una
      // op venenosa al aplicar su estado no aborta la
      // confirmación de las demás del Paso 1: el fallo va a
      // bitácora y el bucle sigue.
      bool aplicadaOp;
      try {
        aplicadaOp = await _aplicarEstadoServidor(op, rec);
      } catch (e) {
        AppLog.error('sync', 'paso1_aplicar_estado_fallo',
            d: '$uuid: $e');
        continue;
      }
      if (aplicadaOp) {
        aplicadas++;
        uuids.add(uuid);
      } else if (esTerminalParaDetalle(rec)) {
        // v1.3.5 (Argón ajuste 2): la op fue rechazada o pide revisión
        // en este ciclo: va al detalle del lote con su motivo en rojo,
        // aunque no sume al contador de aplicadas.
        uuids.add(uuid);
      }
    }
    // SA-02 (auditoría sync 1.21): un payload corrupto en la cola
    // envenenaba el push ENTERO para siempre: el jsonDecode del
    // cuerpo del lote iba fuera del try y el FormatException
    // abortaba cada ciclo sin marcar ninguna op. Ahora cada
    // payload se valida ANTES de lotear: el corrupto va a
    // 'necesita_revision' con su motivo (visible en la cola) y
    // las demás ops siguen su curso.
    final porEnviarSanos = <Map<String, dynamic>>[];
    for (final op in porEnviar) {
      try {
        jsonDecode(op['payload'] as String);
        porEnviarSanos.add(op);
      } catch (_) {
        const motivoCorrupto = 'El contenido de esta operación '
            'está dañado en el teléfono (no se pudo leer). '
            'Revisión manual.';
        // 1.50 (A1-10·b): la muerte por payload corrupto en
        // ESTA vía (la viva: la prevalidación corre antes de
        // lotear) también limpia los efectos locales ANTES
        // del marcado terminal, con el patrón DIN-B-03 —
        // antes solo marcaba y resolvía la incidencia, y el
        // optimismo/entrega/suplemento de la op quedaba
        // pintado (la limpieza gemela vive en la rama
        // «corrupto» del una-por-una, inalcanzable desde el
        // flujo real porque el lote ya llega saneado). Si la
        // limpieza falla, la op NO se marca: queda viva y
        // reintentable, y el fallo va a bitácora.
        try {
          await _limpiarSiMuereEnRevision(op);
        } catch (e) {
          AppLog.error('sync', 'prevalidacion_limpieza_fallo',
              d: '${op['op_uuid']}: $e');
          // No entra en porEnviarSanos (su payload no se
          // puede lotear) ni se marca: queda 'pendiente' en
          // la cola y el próximo ciclo reintenta la limpieza.
          continue;
        }
        await _db.markOp(op['op_uuid'] as String, 'necesita_revision',
            error: motivoCorrupto);
        // 1.48 (F1C-16): la muerte local por payload corrupto
        // también resuelve su fila de incidencia — las demás
        // muertes locales pasan por
        // _resolverIncidenciaSiOpMuereLocal, pero ese extrae el
        // id DEL PAYLOAD (ilegible aquí por definición). La fila
        // local guarda su op_uuid (v22): se resuelve por esa vía.
        await _resolverIncidenciaPorOpUuid(op, motivo: motivoCorrupto);
      }
    }
    porEnviar
      ..clear()
      ..addAll(porEnviarSanos);
    // 2) envío en lotes adaptativos (v1.3.4 Ítem 4, Argón): base 20,
    // baja a 10 en fallo de lote, sube a 30 y luego a 50 en racha de
    // 3 lotes OK. Commit local de avance entre lote y lote (markOp /
    // bumpOp por lote, no todo al final).
    // NOTA: gzip en subida DESCARTADO (Supabase devuelve HTTP 400).
    final tagLote = await deviceTag();
    var i = 0;
    // YS-1: un 401/403 del lote aborta el push de esta corrida
    // (las ops ya salieron con su bump auth; seguir lotando solo
    // repetiría el mismo fallo de sesión contra cada lote).
    var abortarPush = false;
    // 1.39 (Argón M4A-12): la CAUSA del aborto se registra
    // aparte. F-13 levanta abortarPush ante CUALQUIER corte
    // del una-por-una (auth o transporte) y el retorno
    // histórico lo traducía todo a abortadoPorAuth: el
    // llamador saltaba fotos/segundo intento y logueaba
    // «aborto por auth» también cuando lo que cayó fue la
    // red. Esta bandera marca solo el bump auth DEL LOTE;
    // la causa del una-por-una viaja en _corteUnaPorUna.
    var abortoAuthLote = false;
    while (i < porEnviar.length) {
      // 1.34 Campo 2 (P-9): presupuesto global de la corrida
      // — agotado, no se abre un lote nuevo; las ops que
      // quedan siguen pendientes (idempotencia por op_uuid
      // intacta) y salen en el próximo ciclo.
      if (corte?.agotado ?? false) {
        AppLog.aviso('sync', 'push_corte_presupuesto',
            d: 'quedan=${porEnviar.length - i}');
        break;
      }
      // 1.32 (O2F2S, adjudicación F-25): punto de control
      // por lote — si el ciclo perdió el lock (o arrancó
      // una purga, F-24), se detiene aquí en vez de seguir
      // enviando como zombi junto al dueño nuevo.
      _exigirLockVivo();
      final tam = _loteAdaptativo.tam;
      final fin =
          (i + tam < porEnviar.length) ? i + tam : porEnviar.length;
      final lote = porEnviar.sublist(i, fin);
      _emit(SyncPhase.uploading,
          detalle: 'Enviando tus cambios… $fin de ${porEnviar.length}',
          progreso: fin / porEnviar.length,
          ligero: true);
      final body = jsonEncode([
        for (final op in lote)
          {
            'op_uuid': op['op_uuid'],
            'device_tag': tagLote,
            'tipo': op['tipo'],
            'payload': jsonDecode(op['payload'] as String),
          }
      ]);
      var loteOk = false;
      try {
        // v1.2.9+43: timeout adaptativo según tamaño del lote
        final r = await _postAuth(
            Uri.parse('$_base/rest/v1/sync_ops?on_conflict=op_uuid'),
            headers: {
              'Content-Type': 'application/json',
              // duplicados se fusionan: idempotente por op_uuid
              'Prefer': 'resolution=ignore-duplicates,return=minimal',
            },
            body: body,
            timeout: _timeoutPara(utf8.encode(body).length));
        if (r.statusCode == 200 ||
            r.statusCode == 201 ||
            r.statusCode == 204 ||
            r.statusCode == 409) {
          // 409 = ya encolada (idempotente)
          // 1.50 (A1-12·b): el marcado 'enviada' va en su
          // PROPIO try: un fallo LOCAL (disco/BD) tras un
          // POST ya aceptado NO puede caer en el catch del
          // lote, que bumpeaba TODO el lote quemando
          // intentos y revirtiendo ops que el servidor sí
          // aceptó. Sin marca, la op queda como estaba y el
          // Paso 1 del próximo ciclo la confirma contra el
          // servidor (el POST es idempotente por op_uuid).
          try {
            for (final op in lote) {
              await _db.markOp(op['op_uuid'] as String, 'enviada');
            }
          } catch (e) {
            AppLog.error('sync', 'mark_enviada_lote_fallo', d: '$e');
          }
          loteOk = true;
          algunEnvioAceptado = true;
        } else if (r.statusCode >= 400 && r.statusCode < 500) {
          // Yunque de Sincronización (YS-1): un 401/403 del lote
          // es un fallo de SESIÓN, no de las ops: derivarlo al
          // una-por-una repetiría el mismo 401 op a op (y antes
          // de YS-1 cada una salía 'rechazada' con su cobro
          // revertido: un corte de red durante el refresco
          // quemaba la cola entera en un ciclo). Bump auth del
          // lote completo y fin del push por esta corrida; el
          // barrido se omite por fallo inequívoco, como ya
          // decide debeBarrerTrasPush con falloInequivoco.
          if (decisionAnte4xxPush(r.statusCode, r.body) ==
              Decision4xxPush.bumpAuth) {
            falloInequivoco = true;
            abortarPush = true;
            abortoAuthLote = true; // M4A-12: causa auth
            for (final op in lote) {
              await _bumpConReversion(op, 'HTTP ${r.statusCode}',
                  httpStatus: r.statusCode);
            }
          } else if (await _uploadUnaPorUna(lote, corte: corte) > 0) {
            // error de cliente: reintenta op por op para aislar la
            // culpable en vez de atascar el lote entero
            // Yunque R3-M1-4: si el fallback aceptó ALGUNA op, el
            // envío sí funcionó: se contabiliza como aceptado
            // (antes el lote caía a 10 igualmente y, con un
            // servidor que rechaza lotes pero acepta
            // individuales, el push vivía en el mínimo + N POSTs).
            algunEnvioAceptado = true;
            loteOk = true;
          }
        } else {
          // 1.15 (S1.7): 5xx es AMBIGUO (el servidor pudo haber
          // aceptado antes de fallar): el barrido NO se omite.
          resultadoAmbiguo = true;
          // v1.2.5 (D14/D15): clasifica y aplica backoff o revisión.
          for (final op in lote) {
            await _bumpConReversion(op, 'HTTP ${r.statusCode}',
                httpStatus: r.statusCode);
          }
        }
      } catch (e) {
        if (e is SessionExpired) rethrow;
        // 1.15 (S1.7): un timeout es ambiguo (el POST pudo llegar);
        // cualquier otro fallo de transporte es inequívoco.
        if (e is TimeoutException) {
          resultadoAmbiguo = true;
        } else {
          falloInequivoco = true;
        }
        for (final op in lote) {
          await _bumpConReversion(op, e);
        }
      }
      // 1.32 (O2F2S, F-13): si el una-por-una cortó (auth o
      // transporte), el push de esta corrida aborta igual
      // que con el bumpAuth del propio lote.
      if (_corteUnaPorUna != null) {
        abortarPush = true;
        falloInequivoco = true;
      }
      // Ítem 4: el lote cuenta como éxito solo si el POST del lote
      // completo fue aceptado; cualquier otro desenlace baja a 10.
      if (loteOk) {
        _loteAdaptativo.exito();
      } else {
        _loteAdaptativo.fallo();
      }
      i = fin;
      if (abortarPush) break;
    }
    // 3) segunda pasada: confirmar en lote (sin N+1) y capturar el
    // resultado del servidor en ops_queue.resultado_servidor.
    // v1.8.0 (Frente 5): extraído a [barridoConfirmacion] — mismo
    // comportamiento, ahora reutilizable fuera del push y testeable
    // sin red.
    // 1.15 (S1.7): el barrido se omite SOLO tras fallos inequívocos
    // sin ops previamente enviadas; en cualquier otro caso corre.
    // 1.39 (Fluidez E-2): en el CASO LIMPIO (envío aceptado, sin
    // enviadas previas, sin ambigüedad ni fallo inequívoco) el
    // barrido inmediato se SUSTITUYE por los diferidos de 25/65 s:
    // el inmediato solo puede ver las ops «en vuelo» porque el
    // puente aplica en su propia cadencia. En cualquier otro
    // desenlace el inmediato queda intacto (red F-10/S1.7).
    // La decisión es POR LLAMADA: el segundo _uploadOps de
    // _doPush (el de las ops de vinculación de fotos) ve las
    // recién enviadas como «previas» y conserva su barrido
    // inmediato de siempre — que a su vez solo las verá «en
    // vuelo» si el puente aún no aplicó; la confirmación que
    // caza el ✓ es la de los diferidos.
    if (debeBarrerTrasPush(
      habiaEnviadas: habiaEnviadas,
      algunEnvioAceptado: algunEnvioAceptado,
      resultadoAmbiguo: resultadoAmbiguo,
      falloInequivoco: falloInequivoco,
    )) {
      if (confirmacionDiferidaTrasPush(
        habiaEnviadas: habiaEnviadas,
        algunEnvioAceptado: algunEnvioAceptado,
        resultadoAmbiguo: resultadoAmbiguo,
        falloInequivoco: falloInequivoco,
      )) {
        _armarBarridosDiferidosConfirmacion();
      } else {
        // 1.32 (F-25): también antes del barrido de
        // confirmación — es el tramo largo que quedaba sin
        // punto de control tras los lotes.
        _exigirLockVivo();
        final barrido = await barridoConfirmacion();
        aplicadas += barrido.confirmadas;
        // 1.48 (F1C-18): sin duplicados — una op en revisión
        // del paso 1 ya sumó su uuid y el barrido la procesa
        // otra vez en el mismo ciclo; el retorno debe reflejar
        // exactamente lo procesado, una vez por op.
        uuids.addAll(
            barrido.uuids.where((u) => !uuids.contains(u)));
      }
    }
    // Argón B1: marcar tipos y comentarios como synced tras push.
    if (aplicadas > 0) {
      try {
        await _db.marcarTiposComentariosSincronizados();
      } catch (_) {}
    }
    // 1.32 (O2F2S, adjudicación F-9): el llamador necesita
    // saber si el push abortó por AUTH — con la sesión
    // rechazada, _doPush no debe seguir a fotos/
    // comprobantes ni disparar el segundo intento (cada
    // ciclo quemaba DOS veces los intentos de las ops).
    // 1.39 (Argón M4A-12): las causas van SEPARADAS.
    // abortarPush a secas mezclaba el bump auth del lote
    // con el corte de transporte de F-13, y todo salía
    // etiquetado «auth». Ahora: auth = bump del lote o
    // corte 'auth' del una-por-una; transporte = corte
    // 'transporte' del una-por-una.
    return (
      aplicadas: aplicadas,
      uuids: uuids,
      abortadoPorAuth: abortoAuthLote || _corteUnaPorUna == 'auth',
      abortadoPorTransporte: _corteUnaPorUna == 'transporte'
    );
  }

  /// Yunque de Sincronización (YS-3, H2 de la revisión de
  /// Argón): resuelve la fila local de una incidencia cuya op
  /// MUERE EN EL TELÉFONO (4xx directo de PostgREST o
  /// agotamiento de intentos): esa op nunca llega a
  /// `sync_ops`, así que [_aplicarEstadoServidor] jamás la
  /// procesará y, sin esta resolución, su fila quedaría en
  /// `sync_estado='pending'` para siempre — y el pull de
  /// incidencias congela su cursor ante cualquier 'pending'.
  /// Devuelve true si la op era de incidencia y su fila quedó
  /// resuelta (la resolución también marca la op en la misma
  /// transacción, vía [LocalDb.resolverOpIncidenciaRechazada]:
  /// el llamador NO debe marcarla otra vez).
  Future<bool> _resolverIncidenciaSiOpMuereLocal(
      Map<String, dynamic> op,
      {required bool revision, required String motivo}) async {
    // 1.32 (IMP-23, cierre de IMP-5): el comentario es el
    // cuarto tipo vivo — su fila vive en incidencias_comentarios
    // y se resuelve SIN tocar la incidencia padre.
    if ('${op['tipo']}' == 'agregar_comentario_incidencia') {
      String? comentarioId;
      try {
        final pl = jsonDecode(op['payload'] as String);
        comentarioId = pl['id'] as String?;
      } catch (_) {}
      if (comentarioId == null) return false;
      await _db.resolverComentarioIncidenciaRechazado('${op['op_uuid']}',
          comentarioId: comentarioId, motivo: motivo, revision: revision);
      return true;
    }
    if (!_tiposIncidencia.contains('${op['tipo']}')) return false;
    String? incidenciaId;
    try {
      final pl = jsonDecode(op['payload'] as String);
      incidenciaId = (pl['id'] ?? pl['incidencia_id']) as String?;
    } catch (_) {}
    if (incidenciaId == null) return false;
    await _db.resolverOpIncidenciaRechazada('${op['op_uuid']}',
        incidenciaId: incidenciaId, motivo: motivo, revision: revision);
    return true;
  }

  /// 1.48 (F1C-16): resuelve la fila local de una op de
  /// incidencia cuyo payload es ILEGIBLE, buscando su id por
  /// `op_uuid` en la tabla local (columna v22) en vez de
  /// extraerlo del payload. Sin fila o sin tipo de incidencia,
  /// no hace nada: la op ya quedó en revisión por el llamador.
  Future<void> _resolverIncidenciaPorOpUuid(Map<String, dynamic> op,
      {required String motivo}) async {
    try {
      final uuid = '${op['op_uuid']}';
      final esComentario =
          '${op['tipo']}' == 'agregar_comentario_incidencia';
      if (!esComentario && !_tiposIncidencia.contains('${op['tipo']}')) {
        return;
      }
      final db = await _db.db;
      final tabla = esComentario
          ? 'incidencias_comentarios'
          : 'incidencias_local';
      final filas = await db.query(tabla,
          columns: ['id'], where: 'op_uuid=?', whereArgs: [uuid]);
      if (filas.isEmpty) return;
      final id = '${filas.first['id']}';
      if (esComentario) {
        await _db.resolverComentarioIncidenciaRechazado(uuid,
            comentarioId: id, motivo: motivo, revision: true);
      } else {
        await _db.resolverOpIncidenciaRechazada(uuid,
            incidenciaId: id, motivo: motivo, revision: true);
      }
    } catch (e) {
      AppLog.error('sync', 'resolver_incidencia_opuuid_fallo', d: '$e');
    }
  }

  /// Costura de test (H2): ejerce [_bumpConReversion] sin red.
  @visibleForTesting
  Future<void> bumpConReversionParaTest(Map<String, dynamic> op,
          Object error,
          {int? httpStatus}) =>
      _bumpConReversion(op, error, httpStatus: httpStatus);

  /// Costura de test (1.32, H-MUERTE-3): lee la bandera de pull
  /// protegido AT-04 sin consumirla (el consumo real lo hace
  /// [_pullSiProtegidoPendiente] al final del ciclo).
  @visibleForTesting
  bool get pullProtegidoPendienteParaTest => _pullProtegidoPendiente;

  /// Costura de test (1.32, H-MUERTE-3): limpia la bandera entre
  /// casos (el singleton del motor sobrevive a la suite).
  /// 1.51 (SYNC-OPT-02): también reinicia la rehidratación —
  /// combinada con la meta intacta, simula la MUERTE del
  /// proceso (una vida nueva sobre la misma BD).
  @visibleForTesting
  void limpiarPullProtegidoParaTest() {
    _pullProtegidoPendiente = false;
    _pullProtegidoRehidratado = false;
  }

  /// Costura de test (1.51, SYNC-OPT-02): arma el remedio por
  /// el setter único de producción.
  @visibleForTesting
  Future<void> armarPullProtegidoParaTest(String origen) =>
      _armarPullProtegidoPendiente(origen);

  /// Costura de test (1.51, SYNC-OPT-02): rehidrata la bandera
  /// desde la meta durable, como el primer consumo de una vida.
  @visibleForTesting
  Future<void> rehidratarPullProtegidoParaTest() =>
      _rehidratarPullProtegidoPendiente();

  /// Costura de test (1.51, SYNC-OPT-02): consume el remedio
  /// como el fin de ciclo real.
  @visibleForTesting
  Future<void> consumirPullProtegidoParaTest() =>
      _pullSiProtegidoPendiente();

  /// Costura de test (1.51, SYNC-OPT-03): ejerce la
  /// confirmación ligera contando peticiones en el transporte.
  @visibleForTesting
  Future<int> doPullConfirmacionParaTest({CorteManifiesto? corte}) =>
      _doPullConfirmacion(corte: corte);

  /// Costura de test (1.51, SYNC-OPT-11): ejerce el pull
  /// completo contando GET por endpoint en el transporte.
  @visibleForTesting
  Future<int> doPullParaTest(
          {bool silencioso = true, CorteManifiesto? corte}) =>
      _doPull(silencioso: silencioso, corte: corte);

  /// Costura de test (1.51, SYNC-OPT-03): olvida la memoria
  /// «servidor sin tablas_seq» entre casos.
  @visibleForTesting
  void olvidarServidorSinTablasSeqParaTest() {
    _servidorSinTablasSeq = false;
  }

  /// Costura de test (H2): ejerce
  /// [_resolverIncidenciaSiOpMuereLocal] contra la BD.
  @visibleForTesting
  Future<bool> resolverIncidenciaSiOpMuereLocalParaTest(
          Map<String, dynamic> op,
          {required bool revision, required String motivo}) =>
      _resolverIncidenciaSiOpMuereLocal(op,
          revision: revision, motivo: motivo);

  /// Reintenta un lote op por op: la que falle con 4xx se marca
  /// 'rechazada' (definitiva y visible en la cola) y NO bloquea a las
  /// demás. Los fallos de red siguen siendo transitorios (reintento).
  /// 1.24.1 (Argón G-10b): bumpOp + red de reversión. Si el
  /// bump deja la op en 'necesita_revision' (transitorio o
  /// auth agotados, o error permanente directo), la op nunca
  /// llegó al servidor y _aplicarEstadoServidor jamás la
  /// procesará: el vencimiento optimista de un pago_mensual
  /// quedaba pintado para siempre (patrón Missail por la
  /// puerta lateral). Aquí se revierte en el acto, igual que
  /// hace el camino de estados del servidor.
  Future<void> _bumpConReversion(Map<String, dynamic> op, Object error,
      {int? httpStatus}) async {
    // Auditoría Definitiva (A-2): esta op fue intentada y no
    // subió — el push en curso ya no es limpio (ver
    // [_fallosUltimoPush]).
    _fallosUltimoPush++;
    final uuid = '${op['op_uuid']}';
    // 1.48 (DIN-B-03): patrón GS-11a, como en el 4xx del
    // fallback y en _aplicarEstadoServidor — la limpieza de la
    // muerte corre ANTES del marcado terminal, no después bajo
    // un catch (_) que lo tragaba todo. El estado terminal lo
    // decide bumpOp con dos entradas deterministas (intentos
    // actuales + clase del error), así que se PREDICE con las
    // mismas entradas (_bumpDejaraEnRevision) y, si la op va a
    // revisión, se limpia primero y se marca al final. Si la
    // limpieza previa FALLA, no hay bump: la op queda viva y
    // reintentable y el fallo queda en bitácora (antes, una
    // limpieza que lanzaba tras el bump dejaba la recogida
    // local descontando para siempre en ese teléfono). La
    // resolución de la fila de incidencia NO va en la limpieza
    // previa: marca la propia op dentro de su transacción
    // (resolverOpIncidenciaRechazada), así que sigue tras el
    // bump, como su resolución atómica manda.
    var limpiezaHecha = false;
    if (await _bumpDejaraEnRevision(uuid, error,
        httpStatus: httpStatus)) {
      try {
        await _limpiarSiMuereEnRevision(op);
        limpiezaHecha = true;
      } catch (e) {
        AppLog.error('sync', 'bump_limpieza_previa_fallo',
            d: '$uuid: $e');
        return;
      }
    }
    await _db.bumpOp(uuid, error, httpStatus: httpStatus);
    try {
      if (await _db.estadoOp(uuid) == 'necesita_revision') {
        if (!limpiezaHecha) {
          // Respaldo: la predicción no coincidió con el bump
          // (p. ej. la fila cambió entre la lectura y el
          // marcado). Se limpia ahora, el comportamiento
          // anterior a DIN-B-03, antes que no limpiar nunca.
          await _limpiarSiMuereEnRevision(op);
        }
        // YS-3 (H2 de la revisión de Argón): si la op era de
        // incidencia, su fila local también se resuelve aquí:
        // esta op jamás llegará a _aplicarEstadoServidor y su
        // fila quedaría en 'pending' eterno, congelando el
        // cursor del pull de incidencias.
        await _resolverIncidenciaSiOpMuereLocal(op,
            revision: true,
            motivo: 'La subida falló repetidamente y la '
                'operación quedó en revisión ($error).');
      }
    } catch (e) {
      // DIN-B-03: el catch ya no traga en silencio: el fallo
      // queda en bitácora y la op, ya terminal, conserva la
      // salida del embudo resolverEfectosOpMuerta al
      // descartarla el dueño.
      AppLog.error('sync', 'bump_limpieza_fallo', d: '$uuid: $e');
    }
  }

  /// 1.48 (DIN-B-03): ¿dejará el próximo bumpOp a esta op en
  /// 'necesita_revision'? Réplica exacta de la decisión de
  /// [LocalDb.bumpOp] con sus mismas entradas: solo ops vivas
  /// ('pendiente'/'enviada'/'error', la guarda M1-A1), y
  /// transitorio/auth solo al agotar [maxIntentosTransitorio]
  /// (la BD bloqueada un instante cuenta como transitorio,
  /// GS-08); todo lo demás es revisión directa. 1.53 (D7-2):
  /// el fallo de transporte sin contacto con el servidor
  /// nunca es revisión (el intento no se quema).
  Future<bool> _bumpDejaraEnRevision(String uuid, Object error,
      {int? httpStatus}) async {
    final estado = await _db.estadoOp(uuid);
    if (estado != 'pendiente' && estado != 'enviada' && estado != 'error') {
      return false;
    }
    final ec = clasificarError(error, httpStatus: httpStatus);
    // 1.53 (D7-2): réplica de la regla nueva de bumpOp — sin
    // contacto con el servidor el intento no se quema y la op
    // NUNCA va a revisión por este bump: no hay limpieza que
    // correr ni reflejo que revertir.
    if (falloSinContactoServidor(ec, httpStatus: httpStatus)) {
      return false;
    }
    final intentos = (await _db.intentosOp(uuid) ?? 0) + 1;
    if (ec.tipo == TipoErrorSync.transitorio || ec.codigo == 'bd_bloqueada') {
      return intentos >= maxIntentosTransitorio;
    }
    if (ec.tipo == TipoErrorSync.auth) {
      return intentos >= maxIntentosTransitorio;
    }
    return true;
  }

  /// 1.48 (DIN-B-03): la limpieza COMPLETA de una op que muere
  /// en revisión por bump (extraída de _bumpConReversion, que
  /// ahora la invoca ANTES del marcado terminal). 1.24.2
  /// (auditoría sync M1-F1): no solo el vencimiento de
  /// pago_mensual (que era lo único que la 1.24.1 revertía
  /// aquí): optimista fuera, entrega de efectivo deshecha y
  /// reposición revertida, espejo de la rama de revisión de
  /// _aplicarEstadoServidor.
  Future<void> _limpiarSiMuereEnRevision(Map<String, dynamic> op) async {
    final uuid = '${op['op_uuid']}';
    if ('${op['tipo']}' == 'pago_mensual') {
      await _revertirVencimientoOptimista(op);
    }
    await _limpiarOptimistaDeOp(op);
    if ('${op['tipo']}' == 'liquidar_entrega_efectivo') {
      await _db.eliminarEntregaEfectivoPorOp(uuid);
    }
    await _restaurarEntregaSiAnulacion(op);
    if (op['tipo'] == 'reponer_lote') {
      try {
        final p = jsonDecode(op['payload'] as String) as Map<String, dynamic>;
        await _db.revertirOptimismoReponerLote(p, opUuid: uuid);
      } catch (_) {}
    }
    if (op['tipo'] == 'eliminar_suplemento') {
      // 1.30 (Oleada 4, §5.3 punto 4): la op nunca llegó al
      // servidor y quedó en revisión: la purga optimista se
      // restaura igual que en _aplicarEstadoServidor.
      await _marcarRestauracionSuplemento();
    }
    // 1.32 (H-MUERTE-3): la muerte por bump de una MUTACIÓN
    // sobre cliente existente pide el mismo pull protegido
    // AT-04 que la rama de rechazo del servidor. Sin la
    // bandera, el cambio optimista (p. ej. un editar_cliente
    // que jamás llegó al servidor) quedaba pintado hasta
    // que la fila cambiara en el servidor por otro motivo.
    if (_tiposMutacionClienteExistente.contains('${op['tipo']}')) {
      await _armarPullProtegidoPendiente('limpiar_si_muere_revision');
    }
    // 1.39 (Argón M4A-03): para el subconjunto sin otro
    // remedio, la muerte en revisión pide además la
    // re-descarga forzada de clientes (el delta no trae
    // una fila cuyo seq no avanzó).
    if (_tiposMutacionClienteRedescargaForzada.contains('${op['tipo']}')) {
      await _marcarRestauracionClientes();
    }
  }

  /// Yunque R3-M1-4: devuelve cuántas ops dejó en 'enviada'
  /// (aceptadas por el servidor): el llamador alimenta con
  /// eso la contabilidad del lote adaptativo. Antes el
  /// éxito del fallback no se contabilizaba y el tamaño de
  /// lote caía a 10 aunque todas las individuales salieran.
  Future<int> _uploadUnaPorUna(List<Map<String, dynamic>> lote,
      {CorteManifiesto? corte}) async {
    var aceptadas = 0;
    // F-13: el corte de ESTA pasada nace limpio.
    _corteUnaPorUna = null;
    final tag = await deviceTag();
    for (final op in lote) {
      // SYNC-1 A-04 (auditoría Neon 4, CONFIRMADA): el camino
      // op a op era el único tramo del push sin guarda de lock
      // vivo ni corte de manifiesto: con el lock perdido a
      // mitad de un fallback largo, seguía POSTeando y marcando
      // ops fuera del ciclo dueño del candado, y con el corte
      // agotado quemaba el presupuesto op a op. El corte se
      // anota en _corteUnaPorUna ('corte'/'lock': el llamador
      // aborta el push sin etiquetarlo auth/transporte) y la
      // SessionExpired del POST sigue su curso por el catch.
      if (corte != null && corte.agotado) {
        _corteUnaPorUna = 'corte';
        break;
      }
      try {
        _exigirLockVivo();
      } on _CicloSinLock {
        _corteUnaPorUna = 'lock';
        break;
      }
      final uuid = op['op_uuid'] as String;
      // SA-02: el cuerpo se construye DENTRO del try: un payload
      // corrupto marca solo a su op, no aborta el resto del lote.
      String body;
      try {
        body = jsonEncode({
          'op_uuid': uuid,
          'device_tag': tag,
          'tipo': op['tipo'],
          'payload': jsonDecode(op['payload'] as String),
        });
      } catch (_) {
        // 1.48 (DIN-B-03): esta era la ÚNICA rama de muerte de
        // una op que marcaba el estado terminal SIN limpiar:
        // una entrega de efectivo con el payload corrupto
        // quedaba descontando en el libro local (o la anulación
        // optimista sin restaurar) hasta que el dueño resolviera
        // la op a mano. Ahora corre la misma limpieza por
        // tipo+uuid que el 4xx (optimista fuera, entrega
        // eliminada, anulación restaurada — ninguna de las tres
        // decodifica el payload dañado) y el marcado terminal va
        // AL FINAL (GS-11a). Si la limpieza falla, la op NO se
        // marca: queda viva para reintentarla en el próximo
        // ciclo y el fallo queda en bitácora.
        try {
          await _limpiarOptimistaDeOp(op);
          if ('${op['tipo']}' == 'liquidar_entrega_efectivo') {
            await _db.eliminarEntregaEfectivoPorOp(uuid);
          }
          await _restaurarEntregaSiAnulacion(op);
        } catch (e) {
          AppLog.error('sync', 'payload_corrupto_limpieza_fallo',
              d: '$uuid: $e');
          continue;
        }
        await _db.markOp(uuid, 'necesita_revision',
            error: 'El contenido de esta operación está dañado en '
                'el teléfono (no se pudo leer). Revisión manual.');
        continue;
      }
      try {
        final r = await _postAuth(
            Uri.parse('$_base/rest/v1/sync_ops?on_conflict=op_uuid'),
            headers: {
              'Content-Type': 'application/json',
              'Prefer': 'resolution=ignore-duplicates,return=minimal',
            },
            body: body,
            // 1.39 (GS-06 sub-pieza iv): el camino op a op
            // heredaba el timeout genérico de 60 s; el de
            // lote ya escala con el tamaño (_timeoutPara).
            timeout: _timeoutPara(utf8.encode(body).length));
        if (r.statusCode == 200 ||
            r.statusCode == 201 ||
            r.statusCode == 204 ||
            r.statusCode == 409) {
          // 1.50 (A1-12·b): ídem en el una-por-una — el
          // markOp tras el POST aceptado va protegido: si
          // el marcado local falla, el catch de fuera NO
          // bumpea una op que el servidor ya aceptó; la
          // confirmación del próximo ciclo la resuelve.
          try {
            await _db.markOp(uuid, 'enviada');
          } catch (e) {
            AppLog.error('sync', 'mark_enviada_fallo',
                d: '$uuid: $e');
          }
          aceptadas++;
        } else if (r.statusCode == 429 ||
            r.statusCode == 408 ||
            r.statusCode >= 500) {
          // v1.2.5 (D14): transitorios con backoff, no se marcan rechazadas.
          await _bumpConReversion(op, 'HTTP ${r.statusCode}',
              httpStatus: r.statusCode);
        } else if (r.statusCode >= 400 && r.statusCode < 500) {
          // v1.13.0 (G3, Fase D): conservar el body (antes se
          // descartaba y la cola solo decía el código). Salvavidas
          // 23514: violación del CHECK de sync_ops (el servidor aún
          // no conoce el tipo) NUNCA es 'rechazada' definitiva: queda
          // en reintento para cuando el CHECK se amplíe.
          final cuerpo = r.body.length > 500
              ? r.body.substring(0, 500)
              : r.body;
          // Yunque de Sincronización (YS-1): la decisión ante el
          // 4xx sale de la función pura. Un 401/403 (el 401 que
          // _reqAuth devuelve cuando el refresco de token falló
          // por red, o un 403 tras refresco válido) JAMÁS llega
          // al markOp('rechazada') de abajo ni revierte nada:
          // bump auth y la op sobrevive en 'error' hasta que el
          // flujo de sesión la reintente.
          final decision = decisionAnte4xxPush(r.statusCode, cuerpo);
          if (decision == Decision4xxPush.bumpAuth) {
            await _bumpConReversion(op, 'HTTP ${r.statusCode}',
                httpStatus: r.statusCode);
            // 1.32 (O2F2S, adjudicación F-13, de R3#9): ante
            // bumpAuth el sub-lote CORTA — seguir op a op
            // repetiría el mismo 401/403 contra cada una,
            // quemando un intento por op por un único fallo
            // de sesión común (el camino por lote ya cortaba
            // desde YS-1; este no).
            _corteUnaPorUna = 'auth';
            break;
          } else if (decision == Decision4xxPush.bumpCheck) {
            await _bumpConReversion(op,
                'CHECK del servidor aún no conoce este tipo (23514): '
                'en espera de ampliación',
                httpStatus: r.statusCode);
          } else {
            final motivoRechazo4xx =
                'El servidor la rechazó (HTTP ${r.statusCode}). '
                '$cuerpo Revisa los datos o cancela la operación.';
            // 1.24.1 (Argón G-10a): un 4xx de PostgREST nunca
            // llega a sync_ops, así que _aplicarEstadoServidor
            // jamás procesa esta op: la limpieza del rechazo
            // se hace AQUÍ, espejo de la de aquel camino —
            // optimista fuera, vencimiento revertido si es
            // pago_mensual y entrega de efectivo deshecha.
            // 1.39 (GS-11a): las limpiezas van ANTES del
            // marcado terminal (el marcado cierra el bloque):
            // morir entre el markOp y una limpieza la perdía
            // para siempre, como en _aplicarEstadoServidor.
            await _limpiarOptimistaDeOp(op);
            if ('${op['tipo']}' == 'pago_mensual') {
              await _revertirVencimientoOptimista(op);
            }
            // 1.50 (A1-11·b, residuo de F1B-07): el candado
            // anual del regalo de cumpleaños también se
            // revierte en ESTA rama 4xx directa — las ramas
            // de _aplicarEstadoServidor ya lo hacían y esta
            // quedaba fuera: el regalo rechazado por 4xx
            // dejaba la meta sellada como si se hubiera
            // regalado.
            if ('${op['tipo']}' == 'regalar_mes_cumpleanos') {
              try {
                await _db.revertirMetaRegaloCumpleDeOp(op);
              } catch (_) {}
            }
            if ('${op['tipo']}' == 'liquidar_entrega_efectivo') {
              await _db.eliminarEntregaEfectivoPorOp(uuid);
            }
            await _restaurarEntregaSiAnulacion(op);
            if (op['tipo'] == 'reponer_lote') {
              // Revierte el optimismo local de la reposición.
              try {
                final p =
                    jsonDecode(op['payload'] as String) as Map<String, dynamic>;
                await _db.revertirOptimismoReponerLote(p, opUuid: uuid);
              } catch (_) {}
            }
            if ('${op['tipo']}' == 'eliminar_suplemento') {
              // 1.30 (Oleada 4, §5.3 punto 4): espejo del camino
              // de estados (G-10a) — esta op nunca llegó a
              // sync_ops y _aplicarEstadoServidor jamás la
              // procesará: la restauración de la purga se marca
              // aquí.
              await _marcarRestauracionSuplemento();
            }
            // SYNC-1 A-04: los dos remedios que esta rama NO
            // tenía y los otros dos caminos sí (AT-04 en
            // _aplicarEstadoServidor y H-MUERTE-3/M4A-03 en
            // _bumpConReversion): el rechazo 4xx de una
            // MUTACIÓN sobre cliente existente pide el pull
            // protegido de fin de ciclo que pisa el espejo con
            // la verdad del servidor — sin la bandera, el
            // cambio optimista (limpiarOptimista solo borra
            // filas temporales id<0) quedaba pintado para
            // siempre — y el subconjunto sin otro remedio pide
            // además la re-descarga forzada de clientes.
            if (_tiposMutacionClienteExistente
                .contains('${op['tipo']}')) {
              await _armarPullProtegidoPendiente(
                  'upload_unaporuna_rechazo');
            }
            if (_tiposMutacionClienteRedescargaForzada
                .contains('${op['tipo']}')) {
              await _marcarRestauracionClientes();
            }
            // 1.39 (GS-11a): EL MARCADO TERMINAL, AL FINAL.
            // YS-3 (H2 de la revisión de Argón): si la op es de
            // incidencia, la resolución marca la op Y resuelve
            // su fila local en una transacción — esta op nunca
            // llega a sync_ops y _aplicarEstadoServidor jamás
            // la procesará; sin esto la fila quedaba en
            // 'pending' eterno. Para el resto de tipos, el
            // marcado es el de siempre.
            final incidenciaResuelta =
                await _resolverIncidenciaSiOpMuereLocal(op,
                    revision: false, motivo: motivoRechazo4xx);
            if (!incidenciaResuelta) {
              await _db.markOp(uuid, 'rechazada',
                  error: motivoRechazo4xx);
            }
          }
        } else {
          await _bumpConReversion(op, 'HTTP ${r.statusCode}',
              httpStatus: r.statusCode);
        }
      } catch (e) {
        if (e is SessionExpired) rethrow;
        await _bumpConReversion(op, e);
        // 1.32 (O2F2S, F-13): un fallo de TRANSPORTE también
        // corta el sub-lote: con la red muerta, encadenar 50
        // esperas en serie quema un intento por op por el
        // mismo fallo común. Esta op ya gastó el suyo; el
        // resto queda intacto para el próximo ciclo.
        _corteUnaPorUna = 'transporte';
        break;
      }
    }
    return aceptadas;
  }

  /// 1.51 (SYNC-OPT-05): la verificación del Paso 1 de
  /// [_uploadOps] con UN reintento inmediato.
  ///
  /// Hasta la 1.50, un fallo no-sesión de [_resultadosOpsBatch]
  /// marcaba la verificación como fallida y el lote entero se
  /// re-POSTeaba (~10 KB por lote de 50) por un tropiezo
  /// transitorio de una consulta pequeña. Ahora: exactamente
  /// UN reintento, inmediato (0 ms: el primer intento ya pagó
  /// su timeout; una pausa comería presupuesto de la corrida
  /// sin añadir información) y con techo duro de 1.
  ///
  /// Guardas:
  /// - [SessionExpired] se relanza en cualquier intento, sin
  ///   reintento ni re-POST (A1-13·b): la sesión muerta no es
  ///   un fallo de verificación más.
  /// - Conjunto vacío: ni verificación ni reintento (las ops
  ///   nunca enviadas no pagan este viaje, Fluidez E-1).
  /// - Corte de la corrida agotado tras el primer fallo: no
  ///   hay reintento; el llamador conserva el comportamiento
  ///   seguro (sin evidencia no se degrada ninguna candidata)
  ///   y el re-POST de pendientes queda bajo la guarda de
  ///   corte que el propio bucle de lotes ya aplica.
  /// - Si fallan los dos intentos: ok=false y el llamador
  ///   hace lo de siempre (reenviar; el POST es idempotente
  ///   por op_uuid).
  ///
  /// [_resultadosOpsBatch] NO cambia: su caída interna
  /// RPC→GET cuenta como UN paso lógico (si el GET de
  /// respaldo responde, la verificación es buena al primer
  /// paso y no hay reintento).
  Future<({bool ok, Map<String, ResultadoOpServidor> estados})>
      _verificarPaso1(
    List<String> uuids, {
    CorteManifiesto? corte,
    Future<Map<String, ResultadoOpServidor>> Function(List<String>)?
        verificar,
  }) async {
    if (uuids.isEmpty) {
      return (ok: true, estados: const <String, ResultadoOpServidor>{});
    }
    final fn = verificar ?? _resultadosOpsBatch;
    try {
      return (ok: true, estados: await fn(uuids));
    } on SessionExpired {
      rethrow;
    } catch (e) {
      if (corte != null && corte.agotado) {
        debugPrint('WARN verificación batch falló y el corte de '
            'la corrida está agotado: sin reintento (OPT-05): $e');
        return (ok: false, estados: const <String, ResultadoOpServidor>{});
      }
      try {
        return (ok: true, estados: await fn(uuids));
      } on SessionExpired {
        rethrow;
      } catch (e2) {
        debugPrint('WARN verificación batch falló en 2 intentos, '
            'se reenvía todo: $e2');
        return (ok: false, estados: const <String, ResultadoOpServidor>{});
      }
    }
  }

  /// Costura de test de [_verificarPaso1] (mismo patrón que
  /// [barridoConfirmacion]): el caso del corte agotado no es
  /// guionizable desde el transporte porque el corte de
  /// push()/run() nace fresco en cada corrida.
  Future<({bool ok, Map<String, ResultadoOpServidor> estados})>
      verificarPaso1ParaTest(
    List<String> uuids, {
    CorteManifiesto? corte,
    required Future<Map<String, ResultadoOpServidor>> Function(
            List<String>)
        verificar,
  }) =>
          _verificarPaso1(uuids, corte: corte, verificar: verificar);

  /// v1.3.4 Ítem 1 (Argón): captura en lote del estado + resultado del
  /// servidor, SIN N+1.
  ///
  /// Opción A (preferida): RPC `op_aplicada_con_resultado_batch` que
  /// devuelve TABLE(op_uuid text, estado text, resultado jsonb,
  /// error text). Si el RPC no existe (404) se recuerda en la sesión y
  /// se usa la Opción B directamente.
  ///
  /// Opción B (fallback): UN solo GET por lote con
  /// `op_uuid=in.("u1","u2",...)&select=op_uuid,aplicada,resultado`
  /// (jamás un GET por op).
  ///
  /// Lanza si la lectura falla: el llamador respeta el triestado y no
  /// marca nada con lectura inválida.
  Future<Map<String, ResultadoOpServidor>> _resultadosOpsBatch(
      List<String> uuids) async {
    final out = <String, ResultadoOpServidor>{};
    if (uuids.isEmpty) return out;

    void agregar(dynamic fila) {
      if (fila is Map) {
        final m = fila.map((k, v) => MapEntry('$k', v));
        final uuid = '${m['op_uuid'] ?? ''}';
        if (uuid.isNotEmpty) out[uuid] = normalizarFilaResultado(m);
      }
    }

    // Opción A: RPC con resultado en lote.
    if (_rpcConResultadoOk != false) {
      var rpcOk = true;
      try {
        const maxPorLote = 100;
        for (var i = 0; i < uuids.length; i += maxPorLote) {
          final fin = (i + maxPorLote < uuids.length)
              ? i + maxPorLote
              : uuids.length;
          final r = await _postAuth(
            Uri.parse('$_base/rest/v1/rpc/op_aplicada_con_resultado_batch'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'p_uuids': uuids.sublist(i, fin)}),
            timeout: const Duration(seconds: 20),
          );
          if (r.statusCode == 404) {
            // El RPC no existe: a la Opción B, y no reintentarlo en
            // esta sesión.
            _rpcConResultadoOk = false;
            rpcOk = false;
            break;
          }
          if (r.statusCode != 200) {
            throw StateError(
                'RPC op_aplicada_con_resultado_batch: ${r.statusCode}');
          }
          final List<dynamic> rows = jsonDecode(r.body);
          for (final row in rows) {
            agregar(row);
          }
        }
        if (rpcOk) {
          _rpcConResultadoOk = true;
          return out;
        }
      } catch (e) {
        if (e is SessionExpired) rethrow;
        debugPrint('WARN RPC con resultado falló, fallback a GET batch: $e');
      }
    }
    // Opción B: un GET por lote (nunca uno por op). La policy
    // "ver propias ops" deja ver solo las del usuario actual.
    const maxPorGet = 40;
    for (var i = 0; i < uuids.length; i += maxPorGet) {
      final fin =
          (i + maxPorGet < uuids.length) ? i + maxPorGet : uuids.length;
      final r = await _getAuth(uriSyncOpsBatch(uuids.sublist(i, fin), _base),
          timeout: const Duration(seconds: 20));
      if (r.statusCode != 200) {
        throw StateError('GET batch sync_ops: ${r.statusCode}');
      }
      final List<dynamic> rows = jsonDecode(r.body);
      for (final row in rows) {
        agregar(row);
      }
    }
    return out;
  }

  /// Aplica a la cola local el estado que reportó el servidor para una op.
  /// Guarda el JSON del resultado en `ops_queue.resultado_servidor`.
  /// Retorna true si la op quedó 'aplicada' (para el contador del push).
  ///
  /// v1.3.5 (Argón ajuste 2): [esTerminalParaDetalle] indica si la op
  /// llegó a un estado final que debe aparecer en el detalle del lote
  /// (aplicada, rechazada o necesita_revision). 'pendiente' no es final.
  static bool esTerminalParaDetalle(ResultadoOpServidor rec) {
    if (rec.estado == 'rechazada' || rec.estado == 'necesita_revision') {
      return true;
    }
    // 'aplicada' con rechazo del puente se marca como rechazada.
    if (rec.estado == 'aplicada' && esRechazoServidor(rec.resultado)) {
      return true;
    }
    return rec.estado == 'aplicada';
  }

  /// Cliente protegido (2026-10-26, A4 Argón): si hay un pull
  /// pendiente por un rechazo que exige refrescar el espejo
  /// (CLIENTE_PROTEGIDO, o 1.23 AT-04: mutación rechazada sobre
  /// un cliente existente), lo ejecuta ahora (silencioso, dentro
  /// del lock del ciclo en curso: _doPull nunca adquiere el lock,
  /// así que no hay auto-bloqueo). Solo corre cuando hubo un
  /// rechazo real, así que el costo es despreciable.
  /// 1.49 (A1-10·a): la pareja protegido→refresco que cierra
  /// cada ciclo y cada barrido, en un solo sitio (estaba
  /// copiada en 6 sitios — run, alcance, push, pull y los dos
  /// barridos — y los barridos ni siquiera llevaban la guarda
  /// de corte que los ciclos sí). [corteAgotado]: el refresco
  /// H-03 no quema viajes con el corte agotado; el pull
  /// protegido va siempre.
  Future<void> _drenarProtegidoYRefresco(
      {bool corteAgotado = false}) async {
    await _pullSiProtegidoPendiente();
    if (!corteAgotado) {
      await _refrescarClientesSinEscrituraPendientes();
    }
  }

  Future<void> _pullSiProtegidoPendiente() async {
    // 1.51 (SYNC-OPT-02): rehidratación al arranque — si una
    // vida anterior armó el remedio y murió antes de consumir,
    // la meta durable lo trae de vuelta en este primer consumo
    // de la vida (una sola vez por vida; no invoca nada por sí
    // misma, solo pone la bandera).
    await _rehidratarPullProtegidoPendiente();
    if (!_pullProtegidoPendiente) return;
    _pullProtegidoPendiente = false;
    try {
      await _doPull(silencioso: true);
      if (_sinSesionEnCorrida ||
          (_serverSeqConfirmadoEnCorrida ?? 0) <= 0) {
        // _doPull no siempre relanza la sesión muerta: la
        // bajada la marca en la corrida y vuelve con 0. Y un
        // pull sin server_seq confirmado (la lectura de
        // sync_estado cayó por red) tampoco es éxito del
        // remedio — es el estándar M4A-01 de la casa: sin
        // confirmación no se sella nada. No se limpia ni la
        // meta ni la RAM: el próximo ciclo lo reintenta.
        _pullProtegidoPendiente = true;
        AppLog.aviso('sync', 'pull_protegido_sin_confirmar',
            d: 'sinSesion=$_sinSesionEnCorrida '
                'seq=${_serverSeqConfirmadoEnCorrida}');
        return;
      }
      // 1.51 (SYNC-OPT-02): SOLO el éxito del pull protegido
      // limpia meta+RAM. Muerte a mitad → la meta sigue en '1'
      // y la siguiente vida lo re-ejecuta una vez (idempotente).
      await _limpiarPullProtegidoPendiente();
    } on SessionExpired {
      // La sesión ya la procesó el propio _doPull
      // (_sesionVencida + rethrow). 1.51 (SYNC-OPT-02): la
      // sesión muerta NO limpia ni cuenta como remedio — la
      // meta durable queda intacta y la bandera se re-arma en
      // RAM para que el remedio sobreviva a la reautenticación
      // dentro de esta misma vida.
      _pullProtegidoPendiente = true;
    } catch (e) {
      // 1.48 (F1C-20): la bandera se consumía ANTES de ejecutar
      // y el catch lo silenciaba todo: si el pull caía por red,
      // el remedio del rechazo protegido no se reintentaba
      // jamás. Se re-arma y queda rastro; el próximo ciclo lo
      // retoma. 1.51 (SYNC-OPT-02): la meta durable tampoco se
      // toca — el fallo no es éxito.
      _pullProtegidoPendiente = true;
      AppLog.error('sync', 'pull_protegido_fallo', d: '$e');
    }
  }

  /// 1.38 (H-BANCO-01, c2′ de la adjudicación del 2026-11-21):
  /// tipos que pintan `pagado_hasta` optimista al encolarse y
  /// cuyo cierre 'aplicada' puede ser SIN ESCRITURA en el
  /// servidor. Sin reconciliar al cerrar, el espejo conserva
  /// el vencimiento fantasma para siempre: ningún delta lo
  /// trae, porque la fila del servidor no cambió.
  static const _tiposPintanPagadoHasta = {
    'pago_mensual',
    'regalar_mes_cumpleanos',
    'regalar_mes',
    'regalar_dias_premio',
    'congelar_extender',
  };

  /// Clientes cuyo cierre sin-escritura necesita el refresco
  /// puntual (red de seguridad de Argón): el resultado no
  /// trajo el `pagado_hasta`, o el cierre es `casa_sin_cargo`
  /// y hay entidades más allá del vencimiento (el propio
  /// flag Casa). Se drena al final del ciclo, junto al pull
  /// protegido.
  ///
  /// 1.39 (Argón H-03, pata 1): este conjunto de RAM es solo
  /// la foto en caliente del conjunto DURABLE que vive en
  /// meta ([LocalDb.refrescosSinEscrituraPendientes]): la
  /// anotación persiste al nacer y el drenado sale del
  /// conjunto solo cuando el refresco se consuma. La RAM
  /// sola perdía clientes ante cualquier corte a mitad de
  /// ciclo, con la op ya terminal.
  final Set<int> _refrescoSinEscrituraPendientes = <int>{};

  /// 1.51 (SYNC-OPT-06): memoria en RAM de «este servidor no
  /// expone obtener_estado_clientes» — tras el primer 404
  /// PGRST202, el drenado va directo a la vía individual
  /// transitoria sin reintentar la batch en cada ciclo. Vive
  /// lo que la vida del proceso (un despliegue de servidor se
  /// recoge al reiniciar la app).
  bool _rpcBatchClientesAusente = false;

  /// Costura de test: clientes con refresco puntual pendiente
  /// (mismo patrón que [pullProtegidoPendienteParaTest]).
  Set<int> get refrescoSinEscrituraPendientesParaTest =>
      Set.unmodifiable(_refrescoSinEscrituraPendientes);

  /// Costura de test: drena ahora la red de seguridad (el
  /// drenado real corre al final de cada ciclo de sync).
  Future<void> drenarRefrescosSinEscrituraParaTest() =>
      _refrescarClientesSinEscrituraPendientes();

  /// Costura de test (1.51, SYNC-OPT-06): limpia el conjunto
  /// de RAM y la memoria de batch ausente entre casos (el
  /// singleton del motor sobrevive a la suite).
  @visibleForTesting
  void limpiarRefrescosSinEscrituraParaTest() {
    _refrescoSinEscrituraPendientes.clear();
    _rpcBatchClientesAusente = false;
  }

  /// Reconciliación de un cierre 'aplicada' sin escritura:
  /// vía principal determinista desde el resultado (cero
  /// viajes, [LocalDb.reconciliarPagadoHastaSinEscrituraDeOp])
  /// y, cuando el resultado no trae el campo o el cierre es
  /// de Casa, anota el cliente para el refresco puntual de
  /// fin de ciclo. Nunca lanza: la op ya es terminal y queda
  /// el remedio manual de siempre si algo falla.
  /// 1.48 (F1C-19): anota el refresco puntual (red de
  /// seguridad) extrayendo el cliente del payload de la op —
  /// la vía de respaldo cuando el resultado del servidor no
  /// trae el desenlace o la reconciliación determinista falla.
  Future<void> _anotarRefrescoDesdePayload(
      Map<String, dynamic> op) async {
    try {
      final p = jsonDecode(op['payload'] as String);
      final cid = int.tryParse('${(p as Map)['cliente_id']}');
      if (cid == null) return;
      _refrescoSinEscrituraPendientes.add(cid);
      try {
        await _db.anotarRefrescoSinEscrituraPendiente(cid);
      } catch (_) {}
    } catch (_) {}
  }

  Future<void> _reconciliarCierreSinEscritura(
      Map<String, dynamic> op, ResultadoOpServidor rec) async {
    try {
      if (!_tiposPintanPagadoHasta.contains('${op['tipo']}')) return;
      final sobre = rec.resultado;
      // 1.48 (F1C-19): resultado ausente o malformado ya no
      // sale en silencio — la op se confirma igual justo
      // después y ningún barrido la reprocesa, así que el
      // pagado_hasta optimista quedaba fantasma permanente.
      // Se anota el refresco puntual de la red de seguridad.
      if (sobre is! Map) {
        await _anotarRefrescoDesdePayload(op);
        return;
      }
      final resCrudo = sobre['resultado'];
      if (resCrudo is! Map) {
        await _anotarRefrescoDesdePayload(op);
        return;
      }
      final res = Map<String, dynamic>.from(resCrudo);
      final sinEscritura = res['duplicado'] == true ||
          res['casa_sin_cargo'] == true ||
          res['sin_cambios'] == true;
      if (!sinEscritura) return;
      final desenlace =
          await _db.reconciliarPagadoHastaSinEscrituraDeOp(op, res);
      // 1.39 (Argón HB01-08a): 'ajeno' también enciende el pull
      // protegido de ESTE ciclo. El núcleo ya dejó pedida la
      // re-descarga completa por meta (el remedio persistente),
      // pero sin la bandera en memoria la convergencia esperaba
      // a un ciclo posterior — la asimetría con
      // _revertirVencimientoOptimista, que sí la enciende al
      // detectar esta misma procedencia ajena.
      if (desenlace == 'ajeno') {
        await _armarPullProtegidoPendiente(
            'reconciliar_cierre_ajeno');
      }
      // 1.38 Yunque A-1 (cinturón): 'omitido' con marca
      // sin-escritura también anota el refresco puntual —
      // omitido significa que la reconciliación determinista
      // no pudo pisar la pintura (p. ej. sin sello/valor
      // optimista reconocible); la red de seguridad es el
      // único remedio que queda para no dejar fantasma.
      if (desenlace == 'sin_dato' ||
          desenlace == 'omitido' ||
          // 1.50 (A2-18·C): un fallo de BD tampoco deja
          // fantasma: se anota el refresco (reintento del
          // próximo ciclo), como el omitido.
          desenlace == 'error_bd' ||
          res['casa_sin_cargo'] == true) {
        try {
          final p = jsonDecode(op['payload'] as String);
          final cid = int.tryParse('${(p as Map)['cliente_id']}');
          if (cid != null) {
            _refrescoSinEscrituraPendientes.add(cid);
            // 1.39 (Argón H-03): la anotación nace DURABLE
            // en meta en el mismo acto; si el proceso muere
            // antes del drenado de fin de ciclo, el próximo
            // arranque la reanuda desde la meta.
            try {
              await _db.anotarRefrescoSinEscrituraPendiente(cid);
            } catch (_) {}
          }
        } catch (_) {}
      }
    } catch (e) {
      // 1.48 (F1C-19): una excepción de la reconciliación
      // determinista tampoco deja el fantasma sin remedio:
      // cae a la misma red de seguridad.
      AppLog.error('sync', 'reconciliar_cierre_fallo', d: '$e');
      await _anotarRefrescoDesdePayload(op);
    }
  }

  /// Drena los refrescos puntuales anotados por los cierres
  /// sin-escritura: RPC `obtener_estado_cliente` +
  /// [LocalDb.refrescarMirrorCliente] (que ya trae la guarda
  /// de no pisar si queda cualquier op no terminal para ese
  /// cliente). Es la misma ruta que usa la ficha al verificar
  /// contra el servidor. Cada cliente va con su propia red:
  /// un fallo deja el espejo como está.
  ///
  /// 1.51 (SYNC-OPT-06, parte app): la obtención es por la RPC
  /// batch `obtener_estado_clientes` en lotes de 50 (la
  /// singular queda como vía transitoria SOLO si el servidor
  /// no expone la batch); la aplicación sigue por id y en
  /// orden, con estas mismas reglas.
  ///
  /// 1.39 (Argón H-03, pata 1): el conjunto de trabajo es la
  /// UNIÓN del durable (meta) y el de RAM, así que el primer
  /// drenado tras un arranque reanuda lo que una vida
  /// anterior del proceso dejó a medias. Nadie sale del
  /// conjunto por un fallo: error de red, timeout, HTTP≠200,
  /// respuesta ilegible o `refrescarMirrorCliente` en false
  /// (otra op no terminal en vuelo) dejan al cliente
  /// anotado para el próximo ciclo. Un cliente sale SOLO
  /// cuando su refresco se consuma (la RPC respondió y el
  /// espejo quedó pisado). Ni siquiera el «la RPC devuelve
  /// null» (el cliente no existe en el servidor) retira la
  /// anotación: es la lectura literal de la red — el coste
  /// de un falso positivo sería perder el remedio del
  /// vencimiento fantasma, y el de quedarse es un viaje por
  /// ciclo hasta que el espejo se resuelva por otra vía.
  Future<void> _refrescarClientesSinEscrituraPendientes() async {
    // 1.39 (Argón M4A-02): con la sesión ya muerta en esta
    // corrida el drenado NO dispara — la RPC iría contra
    // una sesión vencida y las anotaciones se vacían con
    // ella (ver _sesionVencidaEncadenada).
    if (_sinSesionEnCorrida) return;
    Set<int> ids;
    try {
      ids = <int>{
        ...await _db.refrescosSinEscrituraPendientes(),
        ..._refrescoSinEscrituraPendientes,
      };
    } catch (_) {
      ids = <int>{..._refrescoSinEscrituraPendientes};
    }
    if (ids.isEmpty) return;
    _refrescoSinEscrituraPendientes.addAll(ids);
    // 1.50 (A1-16·b): presupuesto TOTAL del drenado — cada
    // cliente puede quemar hasta 20 s de RPC y el conjunto
    // no tenía techo: con muchos anotados, un drenado
    // comía el ciclo entero. Al agotarse, el resto queda
    // anotado (durable + RAM) para el próximo ciclo.
    final relojDrenado = Stopwatch()..start();
    const presupuestoDrenado = Duration(seconds: 60);
    // 1.51 (SYNC-OPT-06, parte app): la OBTENCIÓN va por la
    // RPC batch `obtener_estado_clientes` en lotes de 50; la
    // APLICACIÓN sigue por id y en orden, con las mismas
    // reglas de siempre (ver _aplicarRefrescoCliente y
    // _cerrarIntentoRefresco). La RPC de servidor la despliega
    // otro carril: contra un servidor sin ella (404 PGRST202),
    // esta vida degrada a la vía individual transitoria dentro
    // del mismo presupuesto.
    final lista = ids.toList();
    var viaIndividual = _rpcBatchClientesAusente;
    var i = 0;
    while (i < lista.length) {
      if (relojDrenado.elapsed > presupuestoDrenado) {
        AppLog.aviso('sync', 'refresco_sin_escritura_presupuesto',
            d: 'drenado cortado por presupuesto; el resto '
                'queda anotado para el próximo ciclo');
        return;
      }
      // 1.39 (Argón M4A-02): si el ciclo perdió el lock a
      // mitad del drenado, el bucle se corta aquí en
      // silencio — el relevo drena en su propio ciclo y
      // los clientes restantes SIGUEN anotados (nadie sale
      // sin refresco consumado). No se lanza _CicloSinLock:
      // no todos los llamadores del drenado envuelven su
      // cierre en esa captura.
      if (_lockPerdido) return;
      if (!viaIndividual) {
        final lote = lista.skip(i).take(50).toList();
        Map<String, dynamic>? mapaLote;
        try {
          final r = await _postAuth(
            Uri.parse(
                '$_base/rest/v1/rpc/obtener_estado_clientes'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'p_ids': lote}),
            timeout: const Duration(seconds: 20),
          );
          if (r.statusCode == 200) {
            final dec = jsonDecode(r.body);
            if (dec is Map) {
              mapaLote = Map<String, dynamic>.from(dec);
            }
          } else if (_esRpcInexistente(r)) {
            // App nueva contra servidor viejo: SOLO este
            // desenlace abre la vía individual transitoria
            // (y se memoriza en RAM para esta vida).
            _rpcBatchClientesAusente = true;
            viaIndividual = true;
            AppLog.aviso('sync', 'refresco_batch_ausente',
                d: 'el servidor no expone '
                    'obtener_estado_clientes: vía individual '
                    'transitoria en este drenado');
            continue;
          }
        } on SessionExpired {
          // Sesión muerta contra el lote: no se aplicó nada
          // de él — ni se aplica ni se retira lo no procesado.
          _sinSesionEnCorrida = true;
          _sesionVencida();
          AppLog.error('sync',
              'refresco_sin_escritura_sesion_expirada',
              d: 'drenado cortado: la sesión venció en un lote');
          return;
        } catch (_) {}
        if (mapaLote == null) {
          // Fallo de lote (timeout/red/5xx): NO caer a la vía
          // individual — reproduciría la serie que la batch
          // existe para evitar. Todos quedan anotados y el
          // drenado se detiene.
          AppLog.aviso('sync', 'refresco_batch_fallo',
              d: 'lote de ${lote.length} caído; el drenado se '
                  'detiene y todos quedan anotados');
          return;
        }
        for (final cid in lote) {
          if (_lockPerdido) return;
          final ap =
              await _aplicarRefrescoCliente(cid, mapaLote['$cid']);
          await _cerrarIntentoRefresco(cid,
              resuelto: ap.resuelto, bloqueado: ap.bloqueado);
        }
        i += lote.length;
        continue;
      }
      // Vía individual transitoria (solo con la batch ausente
      // en el servidor): la obtención de siempre, cliente a
      // cliente, dentro del mismo presupuesto.
      final cid = lista[i];
      Object? resIndividual;
      var respondio = false;
      try {
        final r = await _postAuth(
          Uri.parse('$_base/rest/v1/rpc/obtener_estado_cliente'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'p_id': cid}),
          timeout: const Duration(seconds: 20),
        );
        if (r.statusCode == 200) {
          respondio = true;
          resIndividual = jsonDecode(r.body);
        }
      } on SessionExpired {
        // 1.39 (Argón M4A-02): la sesión venció a mitad del
        // drenado — se marca la corrida, se procesa el
        // vencimiento y el bucle se corta: lo no procesado ni
        // se aplica ni sale del conjunto.
        _sinSesionEnCorrida = true;
        _sesionVencida();
        AppLog.error('sync', 'refresco_sin_escritura_sesion_expirada',
            d: 'drenado cortado: la sesión venció a mitad');
        return;
      } catch (_) {}
      final ap = respondio
          ? await _aplicarRefrescoCliente(cid, resIndividual)
          : (resuelto: false, bloqueado: false);
      await _cerrarIntentoRefresco(cid,
          resuelto: ap.resuelto, bloqueado: ap.bloqueado);
      i++;
    }
  }

  /// 1.51 (SYNC-OPT-06): ¿la respuesta de PostgREST dice «esta
  /// función no existe»? (404 con código PGRST202 o el nombre
  /// de la función en el mensaje). Es el ÚNICO desenlace que
  /// abre la vía individual transitoria del drenado.
  bool _esRpcInexistente(http.Response r) {
    if (r.statusCode != 404) return false;
    return r.body.contains('PGRST202') ||
        r.body.contains('obtener_estado_clientes') ||
        r.body.toLowerCase().contains('does not exist');
  }

  /// 1.51 (SYNC-OPT-06): aplica UNA entrada de estado (de la
  /// RPC singular o de la batch: misma forma) al espejo de
  /// [cid]. Devuelve si el refresco se consumó y si lo bloqueó
  /// una op local no terminal. La RPC devuelve null sin lanzar
  /// cuando el cliente no existe en el servidor: nada que
  /// refrescar (y tampoco se retira la anotación).
  Future<({bool resuelto, bool bloqueado})> _aplicarRefrescoCliente(
      int cid, Object? res) async {
    if (res == null) return (resuelto: false, bloqueado: false);
    final data = res is Map ? Map<String, dynamic>.from(res) : null;
    if (data == null) return (resuelto: false, bloqueado: false);
    final dataJson = jsonEncode(data['data'] ?? data);
    // 1.39 (Argón M4A-02): lectura tolerante del seq — el cast
    // duro `(as num?)` reventaba si el seq llegaba como texto y
    // el catch genérico dejaba al cliente anotado para
    // siempre, sin rastro.
    final refrescado = await _db.refrescarMirrorCliente(
        cid, dataJson, enteroTolerante(data['sync_seq']) ?? 0);
    if (!refrescado) return (resuelto: false, bloqueado: true);
    try {
      await _db.actualizarFtsCliente(cid, dataJson, null);
    } catch (_) {}
    return (resuelto: true, bloqueado: false);
  }

  /// 1.51 (SYNC-OPT-06): el cierre de UN intento de refresco,
  /// compartido por la vía batch y la individual: consumado →
  /// sale del conjunto (RAM + durable) y se limpia su contador;
  /// bloqueado por op local → sin conteo ni caducidad
  /// (A1-16·b); resto → caducidad larga F1C-21 (30 intentos).
  Future<void> _cerrarIntentoRefresco(int cid,
      {required bool resuelto, required bool bloqueado}) async {
    if (resuelto) {
      _refrescoSinEscrituraPendientes.remove(cid);
      try {
        await _db.quitarRefrescoSinEscrituraPendiente(cid);
        await _db.setMeta('refresco_intentos_$cid', '');
      } catch (_) {}
    } else if (bloqueado) {
      // A1-16·b: sin conteo de intento ni caducidad — la op
      // local viva manda; cuando llegue a terminal, el
      // próximo drenado juzga el estado de verdad.
      AppLog.info('sync', 'refresco_sin_escritura_bloqueado_op',
          d: 'cliente=$cid: op local no terminal en vuelo');
    } else {
      // 1.48 (F1C-21): caducidad LARGA de la anotación, sin
      // tocar la regla H-03 de no retirar ante la primera
      // señal — un cliente imposible (la RPC devuelve null
      // para siempre) quemaba un POST de hasta 20 s en CADA
      // ciclo, para siempre. Tras 30 drenados sin consumar,
      // la anotación se retira con rastro; el remedio manual
      // (re-descarga) sigue existiendo.
      try {
        final intentos = (int.tryParse(
                    await _db.getMeta('refresco_intentos_$cid') ??
                        '') ??
                0) +
            1;
        if (intentos >= 30) {
          _refrescoSinEscrituraPendientes.remove(cid);
          await _db.quitarRefrescoSinEscrituraPendiente(cid);
          await _db.setMeta('refresco_intentos_$cid', '');
          AppLog.aviso('sync', 'refresco_sin_escritura_caducado',
              d: 'cliente=$cid intentos=$intentos');
        } else {
          await _db.setMeta('refresco_intentos_$cid', '$intentos');
        }
      } catch (_) {}
    }
  }

  Future<bool> _aplicarEstadoServidor(
      Map<String, dynamic> op, ResultadoOpServidor rec) async {
    final uuid = op['op_uuid'] as String;
    // 1.21 (candado, Opción B): pausa del servidor — va PRIMERO
    // que cualquier estado: la op vuelve a 'pendiente' con el
    // próximo intento a +6 h (red de seguridad de Argón CD-01;
    // el despertar normal es el desbloqueo) SIN tocar intentos:
    // no es un error ni un rechazo. El resultado se guarda para
    // que despertarOpsPausadas encuentre la op por su código.
    if (esAccesoPausado(rec.resultado)) {
      await _db.retenerOpPausada(
          uuid,
          isoHabana(
              ahoraHabana().add(const Duration(hours: 6))));
      await _guardarResultadoServidor(uuid, rec.resultado);
      return false;
    }
    // Yunque de Sincronización (YS-3): el id de la incidencia
    // se extrae UNA vez para las TRES ramas con desenlace: la
    // rama aplicada lo marca 'synced' (vía confirmarOpAplicada)
    // y las ramas rechazada/necesita_revision lo RESUELVEN
    // (vía resolverOpIncidenciaRechazada). Antes la extracción
    // vivía solo dentro de la rama aplicada y un rechazo
    // dejaba la fila local en 'pending' para siempre (IMP-5
    // residuo A).
    const tiposIncidencia = _tiposIncidencia;
    String? incidenciaId;
    if (tiposIncidencia.contains('${op['tipo']}')) {
      try {
        final pl = jsonDecode(op['payload'] as String);
        incidenciaId = (pl['id'] ?? pl['incidencia_id']) as String?;
      } catch (_) {}
    }
    // 1.32 (IMP-23, cierre de IMP-5): el comentario extrae SU
    // id (el de la fila en incidencias_comentarios), no el de
    // la incidencia padre: su rechazo/revisión resuelve la
    // fila del comentario y deja la padre intacta.
    String? comentarioId;
    if ('${op['tipo']}' == 'agregar_comentario_incidencia') {
      try {
        final pl = jsonDecode(op['payload'] as String);
        comentarioId = pl['id'] as String?;
      } catch (_) {}
    }
    String? resultadoJsonYS3;
    if (rec.resultado != null) {
      try {
        resultadoJsonYS3 = jsonEncode(rec.resultado);
      } catch (_) {}
    }
    final rechazadaPorPuente = esRechazoServidor(rec.resultado);
    if (rec.estado == 'aplicada' && !rechazadaPorPuente) {
      // 1.23 (Push-S P-3; Argón, pasada 2 del Push — H-01 Alta):
      // los efectos laterales de la confirmación viven AQUÍ y
      // no en los llamadores. El barrido los hacía, pero el
      // paso 1 de _uploadOps y _syncOpStatus confirmaban SIN
      // ellos: una op aplicada cuyo POST sufrió timeout (y cuyo
      // barrido inmediato falló) se confirmaba en el ciclo
      // siguiente con su fila optimista (id negativo) viva —
      // venta o categoría DUPLICADA al bajar la fila real — y
      // la incidencia nunca quedaba marcada sincronizada.
      // 1.28 (M1-A4/R2M1-F4): los cuatro efectos van ahora en
      // UNA transacción (LocalDb.confirmarOpAplicada): morir
      // entre el markOp y la limpieza dejaba el duplicado
      // permanente, porque la purga solo borra sync_seq > 0.
      // El incidenciaId viene extraído arriba (YS-3): la
      // extracción no es solo del tipo legado 'incidencia':
      // los tipos vivos (crear/editar/cambiar_estado) también
      // llevan el id en el payload ('id' o 'incidencia_id'), y
      // sin extraerlo la fila local no se marcaba sincronizada
      // en esta ruta (la cubría solo el barrido estacionario
      // de comentarios).
      final tablaOptimista =
          '${op['tipo']}' == 'inscripcion_venta_suplemento'
              ? 'ventas_suplementos'
              : '${op['tipo']}' == 'crear_categoria'
                  ? 'categorias_suplemento'
                  : null;
      String? resultadoJson;
      if (rec.resultado != null) {
        try {
          resultadoJson = jsonEncode(rec.resultado);
        } catch (_) {}
      }
      // 1.38 (H-BANCO-01, c2′): un cierre 'aplicada' puede ser
      // SIN ESCRITURA (duplicado heurístico, casa_sin_cargo,
      // sin_cambios del regalo): el servidor no escribió nada
      // y el vencimiento optimista quedaría fantasma para
      // siempre. Se reconcilia desde el propio resultado
      // ANTES de confirmar: si el proceso muriera entre la
      // confirmación y la reconciliación, la op ya sería
      // terminal y la reconciliación se perdería; antes de
      // confirmar, la op sigue en vuelo y el siguiente
      // barrido la reprocesa (la reconciliación es
      // idempotente por sus guardas).
      await _reconciliarCierreSinEscritura(op, rec);
      await _db.confirmarOpAplicada(
        uuid,
        resultadoJson: resultadoJson,
        incidenciaId: incidenciaId,
        tablaOptimista: tablaOptimista,
      );
      // SYNC-1 B-03: si la op confirmada CREA la entidad
      // (cliente o suplemento), sus fotos pueden estar
      // dormidas en un diferimiento (+2 min / escalera del
      // candado) aunque la entidad ya existe en el
      // servidor: se despiertan en el acto (ver
      // FotosColaService.despertarFotosDeOp). G-INT-01:
      // despertar solo limpia el diferimiento; el drenado
      // lo hace el paso guardado de _doPush o el FGS,
      // nunca un disparo suelto desde la confirmación.
      // Es una aceleración sobre la confirmación ya
      // sellada: su fallo no la toca.
      final tipoOpConfirmada = '${op['tipo']}';
      if (tipoOpConfirmada == 'crear_cliente' ||
          tipoOpConfirmada == 'crear_suplemento') {
        try {
          await FotosColaService.instance.despertarFotosDeOp(uuid);
        } catch (_) {}
      }
      return true;
    }
    if (rec.estado == 'rechazada' ||
        (rec.estado == 'aplicada' && rechazadaPorPuente)) {
      // F1B-07: si la op muerta es un regalo de cumpleaños, su
      // candado anual local se revierte aquí también (la vía del
      // servidor no pasaba por el embudo de cancelOp).
      if ('${op['tipo']}' == 'regalar_mes_cumpleanos') {
        try {
          await _db.revertirMetaRegaloCumpleDeOp(op);
        } catch (_) {}
      }
      // 1.24 Bloque 2: reversión DETERMINISTA del vencimiento
      // optimista de pago_mensual (su bloque completo vive
      // aquí desde 1.39; antes corría al final de la rama).
      // El payload ya trae 'pagado_hasta_anterior' (contrato
      // P1#4 del preview): se restaura el espejo en el acto,
      // sin depender del pull protegido de AT-04 (delta por
      // sync_seq: si el pago rebotó, la fila del cliente en
      // el servidor no cambió, su seq no avanzó y ese pull
      // puede no traerla nunca — el vencimiento falso quedaba
      // pegado, patrón Missail).
      // 1.39 (nota menor de Argón a HB01-08): la reversión va
      // ANTES de resolver/marcar la op, el mismo orden que
      // HB01-08b fijó en la rama de revisión y que la rama
      // aplicada guarda con su reconciliación antes de
      // confirmar. Si el proceso muriera entre el marcado
      // 'rechazada' y la reversión, la op ya sería terminal,
      // ningún barrido la reprocesaría y el vencimiento
      // falso quedaría pintado; antes del marcado la op
      // sigue en vuelo y el siguiente barrido repite el
      // desenlace entero (la reversión es idempotente por
      // su doble guarda valor+identidad). Orden puro: la
      // reversión solo toca el espejo de clientes y sus
      // metas; los pasos que siguen tocan ops_queue,
      // incidencias, entregas y suplementos.
      if ('${op['tipo']}' == 'pago_mensual') {
        await _revertirVencimientoOptimista(op);
      }
      // 1.39 (Argón GSYNC-TOTAL GS-11a): el marcado
      // terminal de la op va AL FINAL de la rama (tras
      // todas las limpiezas), con el mismo patrón que
      // HB01-08b fijó para la reversión de pago_mensual:
      // si el proceso muere entre el marcado y una
      // limpieza, la op ya es terminal, ningún barrido la
      // reprocesa y la limpieza se pierde para siempre
      // (entrega fantasma descontando, venta optimista
      // eterna). Antes del marcado, la op sigue en vuelo
      // y el siguiente barrido repite el desenlace entero
      // (las limpiezas son idempotentes).
      // 1.15 (fix4): la fila optimista (id negativo) también se limpia
      // cuando la op es RECHAZADA, no solo cuando es aplicada: si no,
      // una venta al fiado o una categoría rechazada quedaba fantasma
      // en el teléfono (el pull nunca trae la fila real).
      await _limpiarOptimistaDeOp(op);
      if ('${op['tipo']}' == 'liquidar_entrega_efectivo') {
        // Panel delta Luna ALTO (= kTipoOpLiquidarEntrega en
        // bloque2_resto.dart:68; literal aquí como el resto de
        // tipos en este archivo): una liquidación rechazada
        // dejaba la fila local en entregas_efectivo descontando
        // el pendiente para siempre — el push traga errores y
        // la fila no es optimista de espejo. Solo en rechazo:
        // la fila aplicada se conserva (es el libro local).
        await _db.eliminarEntregaEfectivoPorOp(uuid);
      }
      await _restaurarEntregaSiAnulacion(op);
      // Cliente protegido (2026-10-26, A4): el pull de fin de
      // ciclo pisa el estado optimista local (p. ej. un pago que
      // la pantalla ya dio por aplicado).
      final motivo = motivoRechazo(rec.resultado, rec.error) ?? '';
      if (motivo.contains('CLIENTE_PROTEGIDO') ||
          (rec.error ?? '').contains('CLIENTE_PROTEGIDO')) {
        await _armarPullProtegidoPendiente('cliente_protegido');
      }
      // 1.23 AT-04 (auditoría total de Argón): el rechazo de
      // una MUTACIÓN sobre un cliente EXISTENTE (fila id > 0)
      // no revertía el cambio optimista: limpiarOptimista solo
      // borra filas temporales (id < 0), así que un pago_mensual
      // rechazado dejaba el pagado_hasta falso pegado hasta que
      // el servidor tocara esa fila por otro motivo. Para estos
      // tipos, el mismo pull silencioso de fin de ciclo pisa el
      // espejo con la verdad del servidor.
      if (_tiposMutacionClienteExistente.contains('${op['tipo']}')) {
        await _armarPullProtegidoPendiente(
            'aplicar_estado_mutacion');
      }
      // 1.39 (Argón M4A-03): el subconjunto sin otro remedio
      // pide además la re-descarga forzada de clientes.
      if (_tiposMutacionClienteRedescargaForzada
          .contains('${op['tipo']}')) {
        await _marcarRestauracionClientes();
      }
      if ('${op['tipo']}' == 'eliminar_suplemento') {
        // 1.30 (Oleada 4, §5.3 punto 4): si el servidor rechaza
        // el borrado en cascada (su guarda de ventas manda sobre
        // lo que el espejo veía), los espejos purgados en local
        // se restauran en el acto con la re-descarga focalizada.
        await _marcarRestauracionSuplemento();
      }
      // (La reversión del vencimiento de pago_mensual ya
      // corrió ARRIBA, antes de resolver/marcar la op —
      // 1.39, nota menor de HB01-08.)
      if (op['tipo'] == 'reponer_lote') {
        // Revierte el optimismo local de la reposición.
        try {
          final p =
              jsonDecode(op['payload'] as String) as Map<String, dynamic>;
          await _db.revertirOptimismoReponerLote(p, opUuid: uuid);
        } catch (_) {}
      }
      // 1.39 (GS-11a): EL MARCADO TERMINAL, AL FINAL —
      // con todas las limpiezas ya hechas, morir aquí ya
      // no pierde ninguna.
      if (comentarioId != null) {
        // 1.32 (IMP-23): el rechazo del comentario resuelve
        // SU fila, no la de la incidencia padre.
        await _db.resolverComentarioIncidenciaRechazado(uuid,
            comentarioId: comentarioId,
            motivo: motivoRechazo(rec.resultado, rec.error) ??
                'El servidor rechazó la operación.',
            resultadoJson: resultadoJsonYS3,
            revision: false);
      } else if (incidenciaId != null) {
        // YS-3: el rechazo también resuelve la fila local de
        // la incidencia, en la misma transacción que el
        // marcado de la op (antes quedaba 'pending' eterna y
        // congelaba el cursor del pull de incidencias).
        await _db.resolverOpIncidenciaRechazada(uuid,
            incidenciaId: incidenciaId,
            motivo: motivoRechazo(rec.resultado, rec.error) ??
                'El servidor rechazó la operación.',
            resultadoJson: resultadoJsonYS3,
            revision: false);
      } else {
        await _marcarRechazadaServidor(uuid, rec);
      }
      return false;
    }
    if (rec.estado == 'necesita_revision') {
      // F1B-07: la revisión también es muerte del regalo a efectos
      // del candado anual local.
      if ('${op['tipo']}' == 'regalar_mes_cumpleanos') {
        try {
          await _db.revertirMetaRegaloCumpleDeOp(op);
        } catch (_) {}
      }
      // 1.24 Bloque 2: en revisión el pago TAMPOCO está aplicado:
      // el vencimiento optimista no debe quedarse pintado como si
      // fuera real. Si el dueño aprueba la op en el servidor, la
      // fila del cliente cambia, su seq avanza y el pull trae el
      // vencimiento verdadero.
      // 1.39 (Argón HB01-08b): la reversión va ANTES de marcar la
      // op terminal (resolver/markOp de abajo) — el mismo orden
      // que la rama aplicada guarda con su reconciliación antes
      // de confirmarOpAplicada. Si el proceso muriera entre el
      // markOp y la reversión, la op ya sería terminal, ningún
      // barrido la reprocesaría y el vencimiento falso quedaría
      // pintado; antes del markOp la op sigue en vuelo y el
      // siguiente barrido repite el desenlace entero.
      if ('${op['tipo']}' == 'pago_mensual') {
        await _revertirVencimientoOptimista(op);
      }
      // 1.39 (GS-11a): el marcado terminal va AL FINAL
      // de la rama, tras las limpiezas (ver la nota en la
      // rama de rechazo).
      // (La reversión del vencimiento de pago_mensual ya corrió
      // ARRIBA, antes del markOp — 1.39 HB01-08b.)
      // 1.24.2 (auditoría sync M1-F1): la revisión limpia el
      // dinero optimista IGUAL que el rechazo — hasta hoy solo
      // se revertía el vencimiento de pago_mensual: una
      // liquidación en revisión dejaba su fila descontando el
      // «pendiente a entregar», una venta quedaba fantasma en
      // el espejo y una reposición no se deshacía.
      await _limpiarOptimistaDeOp(op);
      if ('${op['tipo']}' == 'liquidar_entrega_efectivo') {
        await _db.eliminarEntregaEfectivoPorOp(uuid);
      }
      await _restaurarEntregaSiAnulacion(op);
      if (op['tipo'] == 'reponer_lote') {
        try {
          final p =
              jsonDecode(op['payload'] as String) as Map<String, dynamic>;
          await _db.revertirOptimismoReponerLote(p, opUuid: uuid);
        } catch (_) {}
      }
      if (_tiposMutacionClienteRedescargaForzada
          .contains('${op['tipo']}')) {
        // 1.39 (Argón M4A-03): en revisión la mutación tampoco
        // está aplicada — la pintura optimista se restaura con
        // la re-descarga forzada de clientes, igual que en el
        // rechazo (precedente 1.24.2). Si el dueño aprueba la
        // op en el servidor, la fila cambia allí y el pull la
        // trae.
        await _marcarRestauracionClientes();
      }
      if ('${op['tipo']}' == 'eliminar_suplemento') {
        // 1.30 (Oleada 4, §5.3 punto 4): en revisión el borrado
        // tampoco está aplicado — la purga optimista se restaura
        // igual que en el rechazo (precedente 1.24.2: la revisión
        // limpia el optimismo igual). Si el dueño aprueba la op
        // en el servidor, la cascada se aplica allí y el pull
        // trae los borrados.
        await _marcarRestauracionSuplemento();
      }
      // 1.39 (GS-11a): EL MARCADO TERMINAL, AL FINAL.
      if (comentarioId != null) {
        // 1.32 (IMP-23): la revisión del comentario resuelve
        // SU fila, no la de la incidencia padre.
        await _db.resolverComentarioIncidenciaRechazado(uuid,
            comentarioId: comentarioId,
            motivo: motivoRechazo(rec.resultado, rec.error) ??
                'El servidor pidió revisión manual de esta operación.',
            resultadoJson: resultadoJsonYS3,
            revision: true);
      } else if (incidenciaId != null) {
        // YS-3: la revisión también resuelve la fila local
        // (mismo desenlace terminal visible que el rechazo).
        await _db.resolverOpIncidenciaRechazada(uuid,
            incidenciaId: incidenciaId,
            motivo: motivoRechazo(rec.resultado, rec.error) ??
                'El servidor pidió revisión manual de esta operación.',
            resultadoJson: resultadoJsonYS3,
            revision: true);
      } else {
        await _db.markOp(uuid, 'necesita_revision',
            error: motivoRechazo(rec.resultado, rec.error) ??
                'El servidor pidió revisión manual de esta operación.');
        await _guardarResultadoServidor(uuid, rec.resultado);
      }
      return false;
    }
    return false; // 'pendiente' u otro: en vuelo, no tocar.
  }

  /// 1.24 Bloque 2: restaura el `pagado_hasta` del espejo al valor
  /// que traía ANTES del cobro optimista. El núcleo (doble guarda
  /// valor+identidad A-3/YS-5 y limpieza condicional del sello)
  /// vive desde 1.32 en LocalDb
  /// ([LocalDb.revertirVencimientoOptimistaDeOp]) para que el
  /// embudo de muerte local de `cancelOp` (H-MUERTE-1) aplique
  /// LA MISMA reversión; aquí solo se traduce su señal de
  /// «procedencia ajena» al pull protegido en memoria de este
  /// ciclo (el núcleo ya dejó pedida la re-descarga completa
  /// por meta, el remedio persistente).
  Future<void> _revertirVencimientoOptimista(
      Map<String, dynamic> op) async {
    if (await _db.revertirVencimientoOptimistaDeOp(op)) {
      await _armarPullProtegidoPendiente(
          'revertir_vencimiento_ajeno');
    }
  }

  /// Costura de test (Auditoría Definitiva A-3): expone la
  /// reversión del vencimiento optimista para verificar la
  /// guarda de procedencia contra la BD real.
  @visibleForTesting
  Future<void> revertirVencimientoOptimistaParaTest(
          Map<String, dynamic> op) =>
      _revertirVencimientoOptimista(op);

  /// 1.30 (Oleada 4, §5.3 punto 4): marca la restauración de los
  /// espejos purgados por un eliminar_suplemento que el servidor
  /// NO aplicó (rechazo o revisión). La purga local de la cascada
  /// es optimista y un pull delta jamás traería las filas de
  /// vuelta (en el servidor no cambiaron: su sync_seq no avanzó
  /// — patrón Missail), así que se fuerza la re-descarga COMPLETA
  /// y focalizada de las 5 tablas de la cascada y se pide el pull
  /// silencioso de fin de ciclo (el mismo gancho de
  /// CLIENTE_PROTEGIDO): el suplemento vuelve a verse en el acto,
  /// con sus pomos, botes, lotes y reservas. Las banderas
  /// sobreviven si ese pull cae a mitad: el siguiente ciclo
  /// reintenta la re-descarga.
  Future<void> _marcarRestauracionSuplemento() async {
    // 1.48 (F1C-22): las cinco banderas se escriben en UNA
    // transacción — antes eran cinco setMeta secuenciales y
    // una muerte a mitad dejaba un subconjunto marcado: las
    // tablas no marcadas no vuelven por delta (su sync_seq no
    // avanzó) y el suplemento reaparecía incompleto.
    final d = await _db.db;
    await d.transaction((txn) async {
      for (final t in const [
        'suplementos',
        'servicio_pomos',
        'servicio_botes',
        'servicio_lotes',
        'reservas',
      ]) {
        await _db.setMeta('forzar_redescarga_$t', '1', executor: txn);
      }
    });
    await _armarPullProtegidoPendiente('restauracion_suplemento');
  }

  /// 1.39 (Argón M4A-03): marca la restauración del espejo
  /// de clientes tras el rechazo/revisión de una mutación
  /// de [_tiposMutacionClienteRedescargaForzada]: la fila
  /// del servidor no cambió (su seq no avanzó) y ni el
  /// delta del pull protegido ni el manifiesto (h=NULL en
  /// sync_clientes) pueden traerla de vuelta, así que se
  /// fuerza la re-descarga COMPLETA de clientes y se pide
  /// el pull silencioso de fin de ciclo, el mismo remedio
  /// que [_marcarRestauracionSuplemento]. La bandera
  /// sobrevive si ese pull cae a mitad.
  Future<void> _marcarRestauracionClientes() async {
    await _db.setMeta('forzar_redescarga_clientes', '1');
    await _armarPullProtegidoPendiente('restauracion_clientes');
  }

  /// Marca una op como rechazada por el SERVIDOR (el puente la procesó
  /// con ok=false, o el RPC la reportó 'rechazada'). El motivo va a la
  /// columna `error` (convención ya usada en `_uploadUnaPorUna`) y el
  /// JSON completo a `resultado_servidor`.
  Future<void> _marcarRechazadaServidor(
      String uuid, ResultadoOpServidor rec) async {
    final motivo = motivoRechazo(rec.resultado, rec.error) ??
        'El servidor rechazó la operación.';
    await _db.markOp(uuid, 'rechazada', error: motivo);
    await _guardarResultadoServidor(uuid, rec.resultado);
  }

  /// Guarda el JSON del resultado del servidor en la caché local
  /// (`ops_queue.resultado_servidor`). Solo escribe; nunca borra.
  Future<void> _guardarResultadoServidor(
      String uuid, dynamic resultado) async {
    if (resultado == null) return;
    try {
      final s = jsonEncode(resultado);
      final db = await _db.db;
      await db.update('ops_queue', {'resultado_servidor': s},
          where: 'op_uuid=?', whereArgs: [uuid]);
    } catch (_) {}
  }

  /// Lee `resultado_servidor` de la cola local.
  /// TRIESTADO: (ok:false) = falló la lectura (no usar el valor);
  /// (ok:true, valor:null) = sin caché (el llamador decide el fallback).
  ///
  /// 1.39 (Argón M4A-04, defensa en profundidad): la caché
  /// solo vale si la op quedó APLICADA. Las ramas de
  /// rechazo y de revisión TAMBIÉN guardan
  /// resultado_servidor (ahí viven el motivo y el detalle
  /// del servidor), así que leerlo sin mirar el estado
  /// fabricaría ids/confirmaciones de una op que el
  /// servidor no aplicó. Con otro estado se devuelve
  /// «sin caché» y el llamador cae a su GET de siempre.
  Future<({bool ok, String? valor})> _leerResultadoLocal(String uuid) async {
    try {
      final db = await _db.db;
      final rows = await db.query('ops_queue',
          columns: ['resultado_servidor', 'estado'],
          where: 'op_uuid=?',
          whereArgs: [uuid],
          limit: 1);
      if (rows.isEmpty) return (ok: true, valor: null);
      if (rows.first['estado'] != 'aplicada') {
        return (ok: true, valor: null);
      }
      return (ok: true, valor: rows.first['resultado_servidor'] as String?);
    } catch (_) {
      return (ok: false, valor: null);
    }
  }

  /// 1.37 (H4-B1): si la op muerta (rechazo, revisión o 4xx)
  /// es una ANULACIÓN de recogida, la fila local del libro
  /// se restaura desde el espejo: la anulación escribió su
  /// forma anulada en local al encolarse, pero el servidor
  /// la mantiene viva — el espejo es la verdad. Es el
  /// movimiento simétrico de eliminarEntregaEfectivoPorOp
  /// para la entrega rechazada, y se llama en los mismos
  /// sitios de limpieza.
  Future<void> _restaurarEntregaSiAnulacion(
      Map<String, dynamic> op) async {
    if ('${op['tipo']}' != 'anular_entrega_efectivo') return;
    // 1.48 (F1C-22): si la restauración no puede hacerse (el
    // payload no trae entrega_op_uuid o la restauración lanza),
    // queda el remedio PERSISTENTE de sus vecinas: forzar la
    // re-descarga de las entregas y pedir el pull protegido —
    // antes el catch vacío la dejaba en su forma anulada
    // optimista en ese teléfono, sin log ni reintento.
    var restaurada = false;
    try {
      final p = jsonDecode(op['payload'] as String)
          as Map<String, dynamic>;
      final entregaUuid = '${p['entrega_op_uuid'] ?? ''}';
      if (entregaUuid.isNotEmpty) {
        await _db.restaurarEntregaEfectivoDesdeEspejo(entregaUuid);
        restaurada = true;
      }
    } catch (e) {
      AppLog.error('sync', 'restaurar_entrega_fallo', d: '$e');
    }
    if (!restaurada) {
      try {
        await _db.setMeta(
            'forzar_redescarga_espejo_entregas_efectivo', '1');
        await _db.setMeta(
            'forzar_redescarga_espejo_entregas_efectivo_usd', '1');
      } catch (_) {}
      await _armarPullProtegidoPendiente('restauracion_entregas');
    }
  }

  /// Limpia la entrada optimista temporal de una op aplicada (el
  /// registro real llega por el pull) para no duplicar en el historial.
  Future<void> _limpiarOptimistaDeOp(Map<String, dynamic> op) async {
    final uuid = op['op_uuid'] as String;
    if ('${op['tipo']}' == 'inscripcion_venta_suplemento') {
      await _db.limpiarOptimista('ventas_suplementos', uuid);
    } else if ('${op['tipo']}' == 'crear_categoria') {
      // v1.2.1: la categoría real llega por el pull; sin esto la
      // fila temporal (id negativo) queda duplicada.
      await _db.limpiarOptimista('categorias_suplemento', uuid);
    }
  }

  /// v1.2.9: wrapper público para la cola de fotos.
  /// Auditoría 1.21 A-04: TRIESTADO como conflictoTurno —
  /// (ok:false) = la lectura FALLÓ (red/HTTP): el llamador
  /// difiere y NO concluye ausencia; (ok:true, id:null) = el
  /// servidor respondió y aún no hay id (op sin aplicar o sin
  /// ese dato); (ok:true, id) = resuelto. Antes todo era un
  /// int? ambiguo (regla de la casa: prohibido en sync.dart).
  Future<({bool ok, int? id})> clienteDeOp(String uuid) =>
      _clienteDeOp(uuid);

  /// v1.2.9: wrapper público para la cola de fotos.
  Future<({bool ok, int? id})> suplementoDeOp(String uuid) =>
      _suplementoDeOp(uuid);

  Future<({bool ok, int? id})> _clienteDeOp(String uuid) async {
    // v1.3.4 Ítem 1: caché local primero; GET solo si no hay caché.
    final cache = await _leerResultadoLocal(uuid);
    if (cache.ok && cache.valor != null) {
      try {
        // La caché que llega aquí es de una op APLICADA
        // (_leerResultadoLocal filtra por estado desde
        // M4A-04; las ramas de rechazo/revisión también
        // guardan resultado_servidor y no deben leerse
        // como confirmación): el servidor tiene exactamente
        // este mismo resultado, el GET no aportaría nada.
        return (
          ok: true,
          id: extraerIdDeResultado(jsonDecode(cache.valor!), 'cliente_id')
        );
      } catch (_) {
        // Caché corrupta: cae al GET.
      }
    }
    try {
      final r = await _getAuth(
          Uri.parse('$_base/rest/v1/sync_ops?op_uuid=eq.$uuid'
              '&select=resultado'),
          timeout: const Duration(seconds: 20));
      if (r.statusCode != 200) return (ok: false, id: null);
      final rows = jsonDecode(r.body) as List;
      if (rows.isEmpty) return (ok: true, id: null);
      return (
        ok: true,
        id: extraerIdDeResultado(rows.first['resultado'], 'cliente_id')
      );
    } catch (_) {
      return (ok: false, id: null);
    }
  }

  /// v1.3.3 (Argón P1): lee el resultado de una op `apertura_turno` para
  /// detectar conflicto de turno_id. TRIESTADO (veredicto de Argón):
  /// - (ok: false, ...): falló la lectura (local o red). El
  ///   llamador NO debe marcar turno_id_reconciliado: reintenta luego.
  /// - (ok: true, local: null, canonico: null): lectura válida SIN
  ///   conflicto. El llamador SÍ marca turno_id_reconciliado.
  /// - (ok: true, local, canonico): conflicto válido a reconciliar.
  ///
  /// v1.3.4 (Ítem 1): lee `resultado_servidor` local PRIMERO; el GET a
  /// /rest/v1/sync_ops queda solo como fallback si la caché es NULL
  /// (o está corrupta).
  Future<({bool ok, String? local, String? canonico})> conflictoTurno(
      String opUuid) async {
    final cache = await _leerResultadoLocal(opUuid);
    // Lectura local FALLIDA → ok:false sin intentar el GET.
    if (!cache.ok) return (ok: false, local: null, canonico: null);
    if (cache.valor != null) {
      dynamic res;
      try {
        res = jsonDecode(cache.valor!);
      } catch (_) {
        res = null; // caché corrupta → fallback al GET
      }
      if (res != null) return analizarConflictoTurno(res);
    }
    try {
      final r = await _getAuth(
          Uri.parse('$_base/rest/v1/sync_ops?op_uuid=eq.$opUuid'
              '&select=resultado'),
          timeout: const Duration(seconds: 20));
      if (r.statusCode != 200) return (ok: false, local: null, canonico: null);
      final rows = jsonDecode(r.body) as List;
      if (rows.isEmpty) return (ok: false, local: null, canonico: null);
      return analizarConflictoTurno(rows.first['resultado']);
    } catch (_) {
      return (ok: false, local: null, canonico: null);
    }
  }

  /// v1.2.1 fix auditoría Gemini: resuelve el suplemento_id creado por
  /// una op `crear_suplemento` leyendo el resultado que guarda el puente.
  /// v1.3.4 Ítem 1: caché local primero; GET solo si no hay caché.
  Future<({bool ok, int? id})> _suplementoDeOp(String uuid) async {
    final cache = await _leerResultadoLocal(uuid);
    if (cache.ok && cache.valor != null) {
      try {
        return (
          ok: true,
          id: extraerIdDeResultado(
              jsonDecode(cache.valor!), 'suplemento_id')
        );
      } catch (_) {
        // Caché corrupta: cae al GET.
      }
    }
    try {
      final r = await _getAuth(
          Uri.parse('$_base/rest/v1/sync_ops?op_uuid=eq.$uuid'
              '&select=resultado'),
          timeout: const Duration(seconds: 20));
      if (r.statusCode != 200) return (ok: false, id: null);
      final rows = jsonDecode(r.body) as List;
      if (rows.isEmpty) return (ok: true, id: null);
      return (
        ok: true,
        id: extraerIdDeResultado(rows.first['resultado'], 'suplemento_id')
      );
    } catch (_) {
      return (ok: false, id: null);
    }
  }

  // -- bajada ------------------------------------------------------------
  /// Aplica una fila del pull al espejo local según el esquema de la tabla.
  /// Retorna true si la fila cambió (para métricas honestas).
  ///
  /// v1.2.5-rev6: turnos_cierre usa id TEXT (UUID) y columnas planas en
  /// Supabase; en rev5 el pull pedía `id,data,sync_seq`, respondía 400 y
  /// se omitía silenciosamente (el admin nunca veía cierres remotos).
  /// v1.2.7 (Paso 1 Gemini): prepara los datos de una fila mirror sin
  /// escribir a la BD. Devuelve {'id', 'dataJson', 'esTexto'} o null si
  /// la fila es inválida. La escritura se hace en batch transaccional.
  /// v1.3.6 (v28): normaliza un campo que puede llegar como Map (jsonb de
  /// PostgREST), String (JSON ya serializado) o null. Devuelve String
  /// JSON o null, para guardar homogéneo en el espejo.
  String? _jsonONulo(dynamic v) {
    if (v == null) return null;
    if (v is String) return v;
    try {
      return jsonEncode(v);
    } catch (_) {
      return '$v';
    }
  }

  /// 1.28 (M1-A9/R3M1-F3): entero TOLERANTE para los valores
  /// que llegan del servidor (sync_seq, ids): num → toInt,
  /// String numérico → parseo, cualquier otra cosa → null.
  /// Es el patrón que el pull de borrados ya usaba (rawSeq) y
  /// que faltaba en tres sitios con cast duro `as int?`: un
  /// sync_seq como String/double lanzaba TypeError y, según
  /// el sitio, dejaba el serverSeq sin guardar ese ciclo o la
  /// página entera sin aplicar jamás (re-descarga eterna de
  /// la misma página). Pura: testeable sin motor.
  static int? enteroTolerante(dynamic v) {
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v.trim());
    return null;
  }

  /// 1.49 (A1-07·b): contrato ÚNICO de las tablas espejo
  /// PLANAS del pull: las columnas que el select pide al
  /// servidor (sin 'sync_seq', que se añade al armar el
  /// select) y que `_prepararFilaMirror` copia al JSON local,
  /// en este orden. Antes el contrato vivía declarado DOS
  /// veces a mano (el switch de select de `_download` y las
  /// listas de llaves del conversor) y la divergencia ya
  /// costó pérdidas silenciosas documentadas (G-08: las 7
  /// columnas de turnos_cierre que faltaban en una de las
  /// dos listas; H-06: llaves que el conversor no copiaba).
  /// La primera columna es la llave de la fila en el espejo
  /// ('id'; 'op_uuid' en las entregas; 'telegram_id' en
  /// permisos_bandeja). Las tablas con documento jsonb
  /// ('id,data') no van aquí: su contrato no es una lista
  /// de columnas.
  static const Map<String, List<String>> columnasContratoPlano = {
    // 1.44 (G-01/G-04/G-06/G-09): categoria, metodo, nota
    // y la marca de anulación viajan en el espejo.
    'gastos': [
      'id', 'fecha', 'concepto', 'monto', 'registrado_por',
      'categoria', 'metodo', 'nota', 'anulado',
      'anulado_motivo', 'anulado_por', 'anulado_en',
    ],
    // 1.24.1 (Argón G-08): las 19 del contrato E-01 (las 12
    // de siempre + turno_id, hora_apertura, hora_cierre,
    // pendientes_count, pendientes_cup, pendientes_usd,
    // revision_count). 'diferencia' NO es una de ellas: se
    // calcula en el lector, no viaja en el espejo.
    'turnos_cierre': [
      'id', 'entrenador_id', 'entrenador_nombre', 'telegram_id',
      'fecha', 'turno', 'total_cobrado', 'total_esperado',
      'pagos_count', 'nota', 'cerrado_en', 'turno_id',
      'hora_apertura', 'hora_cierre', 'pendientes_count',
      'pendientes_cup', 'pendientes_usd', 'revision_count',
    ],
    // v1.3.6 (v28): esquemas planos con id TEXT (UUID);
    // op_ids / payload son jsonb y el conversor los
    // normaliza a String JSON con _jsonONulo.
    'liquidaciones_caja': [
      'id', 'entrenador_telegram_id', 'entrenador_nombre',
      'monto_esperado', 'monto_entregado', 'saldo_arrastre',
      'moneda', 'estado', 'op_ids', 'creada_por', 'creada_en',
      'nota',
    ],
    'incidencias_sync': [
      'id', 'op_uuid', 'tipo', 'payload', 'error',
      'dispositivo', 'user_id', 'creada_en', 'estado',
      'resuelta_por', 'resuelta_en', 'nota_resolucion',
    ],
    // v1.12.0 (Bloque 3, F3/F4): espejos planos con id TEXT
    // (contrato servidor 59f2ffd). En adelanto, op_uuid es
    // la llave exacta de deduplicación de la op en vuelo
    // (1.30, S-130-2); en relleno, las columnas exactas de
    // FB-09 (1.29); en vistos, las planas de GEN-10 (1.30).
    'solicitudes_adelanto': [
      'id', 'entrenador_telegram_id', 'entrenador_nombre',
      'entrenador', 'monto', 'motivo', 'estado', 'creado_en',
      'resuelto_en', 'resuelto_por', 'resuelto_por_nombre',
      'motivo_resolucion', 'destino_resolucion', 'op_uuid',
    ],
    'solicitudes_relleno': [
      'id', 'entrenador_telegram_id', 'entrenador_nombre',
      'entrenador', 'suplemento_id', 'suplemento_nombre',
      'estado', 'motivo_cierre', 'creado_en', 'resuelto_en',
      'dosis_al_pedir',
    ],
    'avisos_entrenadores': [
      'id', 'titulo', 'mensaje', 'modo', 'activo',
      'vigente_desde', 'vigente_hasta',
      'destinatario_telegram_id', 'creado_por', 'creada_ts',
      'actualizada_ts',
    ],
    'avisos_vistos': [
      'id', 'aviso_id', 'telegram_id', 'nombre', 'visto_en',
      'descartado',
    ],
    // Fase A 2026-10-25 (A4): bonos manuales — si algún día
    // llegara con columna 'data' JSON, el conversor la usa
    // tal cual; si no, copia estas columnas (la llave es
    // bono_uuid; 'id' no viaja en el JSON local).
    // H-06 (1.19): 'eliminada' incluida — sin ella un bono
    // borrado en el servidor seguía vivo en la app.
    'nomina_bonos': [
      'id', 'bono_uuid', 'mes', 'entrenador', 'monto', 'nota',
      'creado_en', 'eliminada',
    ],
    // Fase A 2026-10-25 (A4 + pulls 1.10/1.11): columnas
    // exactas del puente (publicar_tarifas_especiales,
    // publicar_entregas_efectivo, publicar_recordatorio_
    // config en sync_bridge.py). En las entregas la llave
    // es op_uuid y 'moneda' viaja desde 1.38 (la gemela USD
    // pide el MISMO contrato: 13 columnas idénticas).
    // H-06 (1.19): op_ids_json y resto_sin_ids incluidos.
    'espejo_tarifas_especiales': [
      'id', 'cliente_id', 'nombre', 'periodo',
      'monto_efectivo', 'monto_transferencia', 'vigente_desde',
      'vigente_hasta', 'motivo', 'otorgado_por', 'activa',
      'historial', 'creada_ts', 'actualizada_ts',
    ],
    'espejo_entregas_efectivo': [
      'op_uuid', 'entrenador_telegram_id', 'monto_entregado',
      'fecha_habana', 'autor_dueno_id', 'movimiento',
      'creada_ts', 'op_ids_json', 'resto_sin_ids', 'moneda',
    ],
    'espejo_entregas_efectivo_usd': [
      'op_uuid', 'entrenador_telegram_id', 'monto_entregado',
      'fecha_habana', 'autor_dueno_id', 'movimiento',
      'creada_ts', 'op_ids_json', 'resto_sin_ids', 'moneda',
    ],
    // 1.24.2 (auditoría sync M2): 'frecuencia' incluida —
    // sin ella todo recordatorio recurrente llegaba
    // degradado a disparo único (patrón G-08).
    // 1.28 (A5-D1): 'pausada_hasta' igual — la pausa con
    // fecha solo existía en el teléfono que la fijó.
    'espejo_recordatorio_config': [
      'id', 'titulo', 'tipo', 'alcance', 'target_key',
      'dias_anticipacion', 'fecha_fija', 'frecuencia',
      'pausada_hasta', 'activa', 'creado_por',
      'disparado_en_fecha_habana', 'creada_ts',
      'actualizada_ts',
    ],
    // Bandeja (1.19, v49): plano SIN columna 'data' y con
    // telegram_id como PK (el default 'id,data,sync_seq'
    // daba 400 y la tabla jamás bajaba).
    'permisos_bandeja': ['telegram_id', 'otorgado_en'],
  };

  /// 1.49 (A1-07·b): select del pull para una tabla plana
  /// del contrato: sus columnas + 'sync_seq'. Produce
  /// EXACTAMENTE la misma cadena que los literales que
  /// sustituye en el switch de `_download`.
  static String selectContratoPlano(String tabla) =>
      '${columnasContratoPlano[tabla]!.join(',')},sync_seq';

  /// 1.49 (A1-07·b): copia al JSON local las columnas del
  /// contrato plano de [tabla] desde la fila cruda [m], en
  /// el orden del contrato. Si [idSustituto] viene, sella
  /// con él la PRIMERA columna (la llave): el conversor
  /// pone ahí su id ya normalizado en vez del crudo.
  Map<String, dynamic> _copiaContratoPlano(
      String tabla, Map<String, dynamic> m,
      {Object? idSustituto}) {
    final cols = columnasContratoPlano[tabla]!;
    return <String, dynamic>{
      for (var i = 0; i < cols.length; i++)
        cols[i]:
            i == 0 && idSustituto != null ? idSustituto : m[cols[i]],
    };
  }

  Map<String, dynamic>? _prepararFilaMirror(
      String tabla, Map<String, dynamic> m) {
    if (tabla == 'turnos_cierre') {
      final id = '${m['id'] ?? ''}';
      if (id.isEmpty) return null;
      // 1.49 (A1-07·b): las columnas salen del contrato
      // único (antes la lista vivía aquí Y en el select).
      final data = _copiaContratoPlano(tabla, m, idSustituto: id);
      return {'id': id, 'dataJson': jsonEncode(data), 'esTexto': true};
    }
    // v1.3.6 (v28): tablas planas con id TEXT (UUID). jsonb de Postgres
    // (op_ids, payload) llega como Map: se normaliza a String JSON.
    if (tabla == 'liquidaciones_caja' || tabla == 'incidencias_sync') {
      final id = '${m['id'] ?? ''}';
      if (id.isEmpty) return null;
      // 1.49 (A1-07·b): columnas del contrato único; las
      // dos jsonb (op_ids / payload) se normalizan a String
      // JSON con _jsonONulo, como antes (la reasignación
      // conserva la posición de la llave en el mapa).
      final data = _copiaContratoPlano(tabla, m, idSustituto: id);
      if (tabla == 'liquidaciones_caja') {
        data['op_ids'] = _jsonONulo(m['op_ids']);
      } else {
        data['payload'] = _jsonONulo(m['payload']);
      }
      return {'id': id, 'dataJson': jsonEncode(data), 'esTexto': true};
    }
    // v1.4.4 (v33): GymPedia — espejo con id TEXT (slug) y la fila
    // entera en 'data' (jsonb de sync_gympedia, como suplementos).
    // Biblioteca / Guía (v47): guia_fichas tiene la misma forma
    // (id TEXT = slug, documento en `data`).
    // Bandeja (1.19, v49): gympedia_solicitudes (id uuid → TEXT)
    // y espejo_gympedia_borradores (id TEXT = slug) tienen la
    // misma forma id + data.
    if (tabla == 'gympedia_articulos' ||
        tabla == 'guia_fichas' ||
        tabla == 'gympedia_solicitudes' ||
        tabla == 'espejo_gympedia_borradores' ||
        // H-05 (1.19): mediciones del cliente. El espejo es jsonb
        // (data lleva la fila entera, como los servicios); sin esta
        // rama, la tabla caía al genérico de id entero y toda fila
        // se descartaba (id TEXT → 0 → null).
        // 1.20 (F5/T22/T5): misma forma (id TEXT + data jsonb);
        // sin esta rama les pasaba lo mismo (auditoría 1.21, A-01).
        tabla == 'cliente_mediciones' ||
        tabla == 'suplemento_ajustes' ||
        tabla == 'nomina_liquidada_snapshot' ||
        tabla == 'nomina_confirmaciones' ||
        // 1.24.1 (Argón G-09): E-02 y aperturas — id TEXT
        // ('YYYY-MM|entrenador' y UUID) con data jsonb, la
        // misma forma. Sin esta rama caían al fallback de id
        // entero: TypeError por fila, watermark topado en la
        // primera fila y espejos vacíos para siempre.
        tabla == 'nomina_liquidada' ||
        tabla == 'turnos_apertura' ||
        tabla == 'diferencias_caja' ||
        // Congelación 0.5: id TEXT (uuid) + data jsonb.
        tabla == 'cliente_congelaciones' ||
        // 1.21: candado de acceso (id TEXT + data jsonb).
        tabla == 'acceso_bloqueos') {
      final id = '${m['id'] ?? ''}';
      if (id.isEmpty) return null;
      final rawData = m['data'];
      final Map<String, dynamic> data;
      if (rawData is Map) {
        data = Map<String, dynamic>.from(rawData);
      } else if (rawData is String) {
        try {
          data = Map<String, dynamic>.from(jsonDecode(rawData) as Map);
        } catch (_) {
          return null;
        }
      } else {
        return null;
      }
      data['id'] = id;
      return {'id': id, 'dataJson': jsonEncode(data), 'esTexto': true};
    }
    // Biblioteca / Guía (v47): equipos — la fila del espejo trae
    // equipo_id como PK (no `id`) y el documento en `data` (que ya
    // incluye equipoId por D-1). La PK local es `id` con ese valor.
    if (tabla == 'guia_equipos') {
      final id = '${m['equipo_id'] ?? ''}';
      if (id.isEmpty) return null;
      final rawData = m['data'];
      final Map<String, dynamic> data;
      if (rawData is Map) {
        data = Map<String, dynamic>.from(rawData);
      } else if (rawData is String) {
        try {
          data = Map<String, dynamic>.from(jsonDecode(rawData) as Map);
        } catch (_) {
          return null;
        }
      } else {
        return null;
      }
      data['equipoId'] = id;
      return {'id': id, 'dataJson': jsonEncode(data), 'esTexto': true};
    }
    // Bandeja (1.19, v49): espejo plano sin columna 'data'.
    // La PK local es el telegram_id como TEXT; el JSON local se
    // arma con las columnas exactas del espejo.
    if (tabla == 'permisos_bandeja') {
      final id = '${m['telegram_id'] ?? ''}';
      if (id.isEmpty) return null;
      // 1.49 (A1-07·b): el resto de columnas sale del
      // contrato único (telegram_id conserva su valor crudo
      // en su llave, como antes; el id sellado es su String).
      final data = <String, dynamic>{
        'id': id,
        ..._copiaContratoPlano(tabla, m),
      };
      return {'id': id, 'dataJson': jsonEncode(data), 'esTexto': true};
    }
    // v1.12.0 (Bloque 3, F3/F4): espejos planos con id TEXT (UUID).
    // Contrato servidor 59f2ffd: sin columna 'data'; el JSON local
    // se arma con las columnas exactas del espejo.
    if (tabla == 'solicitudes_adelanto' ||
        tabla == 'solicitudes_relleno' ||
        tabla == 'avisos_entrenadores' ||
        tabla == 'avisos_vistos') {
      final id = '${m['id'] ?? ''}';
      if (id.isEmpty) return null;
      // 1.49 (A1-07·b): las columnas exactas de cada tabla
      // salen del contrato único (ver columnasContratoPlano:
      // FB-09 en relleno, op_uuid de deduplicación en
      // adelanto, GEN-10 en vistos, destinatario en avisos).
      final data = _copiaContratoPlano(tabla, m, idSustituto: id);
      return {'id': id, 'dataJson': jsonEncode(data), 'esTexto': true};
    }
    // Fase A 2026-10-25 (A4 + pulls 1.10/1.11): espejos planos
    // con id TEXT (mismo patrón que solicitudes_adelanto). Las
    // tablas locales se llaman espejo_* porque el nombre corto
    // ya lo ocupan las tablas de trabajo locales.
    if (tabla == 'espejo_tarifas_especiales' ||
        tabla == 'espejo_entregas_efectivo' ||
        tabla == 'espejo_entregas_efectivo_usd' ||
        tabla == 'espejo_recordatorio_config') {
      final id = tabla == 'espejo_entregas_efectivo' ||
              tabla == 'espejo_entregas_efectivo_usd'
          ? '${m['op_uuid'] ?? ''}'
          : '${m['id'] ?? ''}';
      if (id.isEmpty) return null;
      // 1.49 (A1-07·b): las columnas salen del contrato
      // único. En las entregas, el JSON local lleva además
      // 'id' (la llave op_uuid) delante, como antes.
      final data = <String, dynamic>{
        if (tabla == 'espejo_entregas_efectivo' ||
            tabla == 'espejo_entregas_efectivo_usd')
          'id': id,
        ..._copiaContratoPlano(tabla, m, idSustituto: id),
      };
      // ARGON-USD-APP (espejo USD): en la gemela la moneda
      // se SELLA a 'USD' — por contrato del servidor toda
      // fila suya es USD; sellarla aquí hace imposible que
      // una fila suya se lea CUP aunque el payload viniera
      // sin la clave. (La reasignación conserva la posición
      // de 'moneda', la última del contrato.)
      if (tabla == 'espejo_entregas_efectivo_usd') {
        data['moneda'] = 'USD';
      }
      return {'id': id, 'dataJson': jsonEncode(data), 'esTexto': true};
    }
    // Fase A 2026-10-25 (A4): espejo de bonos manuales. Contrato
    // para el servidor (ver nomina_bonos.dart): vista plana con
    // bono_uuid como llave; si algún día llegara con columna
    // 'data' JSON, se usa tal cual.
    if (tabla == 'nomina_bonos') {
      final rawData = m['data'];
      final Map<String, dynamic> data;
      if (rawData is Map) {
        data = Map<String, dynamic>.from(rawData);
      } else {
        // 1.49 (A1-07·b): las columnas planas salen del
        // contrato único (todas menos la primera, 'id',
        // que en esta tabla no viaja en el JSON: la llave
        // es bono_uuid). H-06 (1.19): 'eliminada' incluida.
        data = {
          for (final col
              in columnasContratoPlano['nomina_bonos']!.skip(1))
            col: m[col],
        };
      }
      final uuid = '${data['bono_uuid'] ?? m['id'] ?? ''}';
      if (uuid.isEmpty) return null;
      data['bono_uuid'] = uuid;
      data['id'] = uuid;
      return {'id': uuid, 'dataJson': jsonEncode(data), 'esTexto': true};
    }
    // 1.28 (M1-A9/R3M1-F3): id tolerante — un id que llegue
    // como texto en una tabla sin rama propia ya no descarta
    // TODAS sus filas (el TypeError anterior caía aquí).
    final id = enteroTolerante(m['id']) ?? 0;
    if (id == 0) return null;
    // gastos usa columnas planas en Supabase (sin 'data' JSON)
    final Map<String, dynamic> data;
    if (tabla == 'gastos') {
      // 1.49 (A1-07·b): las columnas salen del contrato
      // único; la marca de anulación se sella a bool como
      // antes (la reasignación conserva su posición). Una
      // fila vieja sin los campos nuevos se lee con los
      // defaults de siempre (Otros/efectivo/sin nota/no
      // anulado) en los lectores del espejo.
      data = _copiaContratoPlano(tabla, m, idSustituto: id);
      data['anulado'] = m['anulado'] == true;
    } else {
      final rawData = m['data'];
      if (rawData is! Map) return null;
      data = Map<String, dynamic>.from(rawData);
      // FIX (Gemini auditoría funcional): inyectar id siempre, porque
      // los lectores del mirror solo decodifican la columna data.
      data['id'] = id;
      if (tabla == 'clientes') {
        // FIX: default 'activo' si viene null (todo cliente sin estado
        // explícito se considera activo).
        data['estado'] ??= 'activo';
      }
    }
    return {'id': id, 'dataJson': jsonEncode(data), 'esTexto': false};
  }

  /// Devuelve la cantidad de filas nuevas bajadas.
  ///
  /// Invariante del watermark: solo avanza al final del ciclo, después de
  /// aplicar todos los cambios. Si algo falla a mitad, el watermark no se
  /// mueve y la próxima bajada re-aplica (idempotente) desde el mismo
  /// punto. No hay ningún camino donde el watermark avance sin aplicar.
  /// 1.14 (Fix 3): ¿se consume la bandera `forzar_redescarga_<tabla>`
  /// tras el pull de esa tabla? Reglas:
  /// - Sin reseteo forzado, no hay nada que consumir.
  /// - Si la tabla no purga (espejo de solo lectura), el reseteo
  ///   completo ya es la reparación: se consume.
  /// - Si la tabla purga pero su purga ni corrió (cola sucia al
  ///   arrancar el pull), la bandera sobrevive para el próximo
  ///   ciclo; consumirla perdería la reparación pendiente.
  /// - Si la purga corrió, solo se consume cuando validó.
  /// H-03 (1.19): decisión de purga por reconciliación, extraída a
  /// función pura para poder probarla sin un motor de sync. Una
  /// purga solo borra filas locales cuando se cumplen TODAS:
  /// 1. viable: sin ops pendientes y serverSeq confirmado (el
  ///    chequeo de sync_estado no falló y ss2 == serverSeq; un null
  ///    en cualquiera invalida).
  /// 2. pasadaCompleta: el bucle terminó en página vacía (la tabla
  ///    se recorrió entera desde el cursor 0).
  /// 3. Conteo coherente: si PostgREST confirmó el total, el total
  ///    debe ser exactamente lo visto; si no, la pasada está
  ///    incompleta y no se purga.
  /// 4. Conjunto fiable: se vio al menos un id, o no hay nada local
  ///    que borrar, o el conteo confirmó que la tabla está vacía
  ///    en el servidor. El vacío SIN confirmación ya no basta en
  ///    ninguna tabla (antes bastaba en las no troncales).
  /// 5. Anti-wipe: con 5+ filas locales y menos de la mitad vista,
  ///    solo se purga si el conteo confirma que lo visto es todo.
  ///    En el peor caso se retrasa la purga un ciclo, nunca se
  ///    borra a ciegas.
  /// 6. Vacío total (1.23, Argón Pull H-01 — BLOQUEANTE): con 0
  ///    ids vistos y filas locales, NUNCA se purga una tabla
  ///    troncal (ni con conteo confirmado en 0: un 200 [] con
  ///    Content-Range */0 puede ser RLS evaluado con contexto
  ///    degradado, no la verdad; en producción esas tablas
  ///    jamás tienen 0 filas reales). En el resto de purgables,
  ///    0 vistos con 5+ locales tampoco borra en automático.
  static const Set<String> tablasTroncales = {
    'clientes',
    'pagos',
    'pagos_diarios',
    'suplementos',
    'categorias_suplemento',
    'ventas_suplementos',
  };

  static bool purgaPermitida({
    required bool viable,
    required bool pasadaCompleta,
    required int idsVistos,
    required int filasLocales,
    required bool conteoConfirmado,
    required int? totalServidor,
    required bool esTroncal,
  }) {
    if (!viable || !pasadaCompleta) return false;
    if (idsVistos == 0 && filasLocales > 0) {
      if (esTroncal) return false;
      if (filasLocales >= 5) return false;
    }
    if (conteoConfirmado && totalServidor != idsVistos) return false;
    final conjuntoFiable = idsVistos > 0 ||
        filasLocales == 0 ||
        (conteoConfirmado && totalServidor == 0);
    if (!conjuntoFiable) return false;
    if (filasLocales >= 5 && idsVistos * 2 < filasLocales) {
      if (!(conteoConfirmado && totalServidor == idsVistos)) return false;
    }
    return true;
  }

  /// H-08 (1.23): guarda anti-espejo-vacío EXPLÍCITA en el punto
  /// exacto del borrado (ajuste de Argón para H-08, cinturón y
  /// tirantes sobre purgaPermitida, que ya es más estricta con
  /// las troncales): en clientes o suplementos, un conjunto del
  /// servidor VACÍO contra un espejo local con sustancia (>10
  /// filas) jamás autoriza la purga. Un gimnasio real nunca pasa
  /// de ~160 clientes a 0 de un ciclo a otro: ese 200 [] es una
  /// lectura degradada (RLS sin contexto, JWT a medio refrescar),
  /// no la verdad. Pura: testeable sin motor.
  static bool purgaVacioProhibidaH08({
    required String tabla,
    required int idsVistos,
    required int filasLocales,
  }) =>
      (tabla == 'clientes' || tabla == 'suplementos') &&
      idsVistos == 0 &&
      filasLocales > 10;

  static bool banderaRedescargaSeConsume({
    required bool esPurgable,
    required bool fueReseteada,
    required bool entroEnPurga,
    required bool purgaValidada,
    bool redescargaCompleta = false,
  }) {
    if (!fueReseteada) return false;
    if (!esPurgable) return true;
    // 1.28 (M1-A2/C-R2M1-H2): si la re-descarga forzada se
    // APLICÓ completa en esta pasada, la bandera cumplió su
    // cometido y se consume AUNQUE la purga no haya validado
    // (p. ej. porque el server_seq se movió durante la
    // pasada). Antes la bandera quedaba pinzada y la tabla se
    // re-descargaba desde 0 en CADA pull en horario de gym.
    // La purga no se pierde: el manifiesto diario vuelve a
    // marcar divergencia si el espejo no cuadra.
    if (redescargaCompleta) return true;
    if (!entroEnPurga) return false;
    return purgaValidada;
  }

  // Argón (sync adaptativa, paso 1, 2026-10-27): piso histórico
  // seguro de paginación. El bucle de cada tabla SOLO se detiene
  // con 0 filas o menos del piso, NUNCA con menos del límite
  // pedido: si el servidor topa en silencio por debajo del límite,
  // el bucle sigue pidiendo páginas hasta el final real. Con
  // límite 100 el piso no cambia nada (100 == límite); su efecto
  // es blindar la subida futura del límite (paso 4). El piso es
  // 100 porque el servidor siempre entregó hasta 100 filas: si
  // topase por debajo, la app ya perdería filas hoy.
  static const int kPisoPagina = 100;

  /// 21/25: lista canónica de espejos que baja el pull. Única
  /// fuente de verdad: la usa `_download` por defecto y la
  /// primitiva `bajadaCompleta` para marcar la re-descarga de
  /// TODAS (nunca una lista duplicada a mano, que se desfasaría).
  static const List<String> tablasEspejo = [
    'clientes',
    'pagos',
    'pagos_diarios',
    'gastos',
    'categorias_suplemento', // v1.2.1 (orden topológico, Argón paso 2)
    'suplementos',
    'ventas_suplementos',
    'turnos_cierre', // v1.2.5-rev5
    'turnos_apertura', // v1.8.0 (v39): espejo para la Auditoría
    'adelantos', // v1.8.0 (v40)
    'nomina_liquidada', // v1.8.0 (v40)
    'liquidaciones_caja', // v1.3.6 (v28, ítem 1B)
    'incidencias_sync', // v1.3.6 (v28, ítem 1C)
    'gympedia_articulos', // v1.4.4 (v33)
    'guia_fichas', // Biblioteca / Guía (v47)
    'guia_equipos', // Biblioteca / Guía (v47)
    'reservas', // Reservas v2 (v34)
    // v1.8.0 (v38): servicios por dosis.
    'servicio_botes',
    'servicio_lotes',
    'servicio_ventas',
    'servicio_salidas',
    'servicio_agua_movimientos',
    'servicio_compras',
    'servicio_pomos', // 1.15 (v48)
    // v1.12.0 (Bloque 3, F3/F4): si la tabla sync_* aún no existe
    // en Supabase, el pull la marca ausente y la omite (mismo
    // patrón que los servicios en v1.8.0).
    'solicitudes_adelanto',
    'solicitudes_relleno', // 1.29 (Oleada 4, FB-09)
    'avisos_entrenadores',
    // 1.30 (D2, GEN-10): vistos de avisos (solo-dueño: el pull
    // lo salta para entrenadores vía tablasProhibidasEntrenador
    // y la RPC/RLS lo deniegan en el servidor).
    'avisos_vistos',
    // Fase A 2026-10-25 (A4 + pulls 1.10/1.11): mismo patrón de
    // tabla ausente (el puente ya publica las tres de Fase A;
    // sync_nomina_bonos la publica cuando el servidor la tenga).
    'nomina_bonos',
    'espejo_tarifas_especiales',
    'espejo_entregas_efectivo',
    // ARGON-USD-APP (espejo USD): la gemela USD del espejo
    // de entregas — mismo patrón de tabla ausente (si el
    // despliegue del servidor no la tuviera, 404 tolerado).
    'espejo_entregas_efectivo_usd',
    'espejo_recordatorio_config',
    // H-05 (1.19): mediciones (espejo jsonb del puente, 1.15
    // M5b-02). El espejo local existe desde v42 y el wm está
    // sembrado en 0: sin entrar en todasTablas, jamás bajaba.
    'cliente_mediciones',
    // Bandeja GymPedia (1.19, v49): mismo patrón de tabla
    // ausente (el puente las publica cuando el SQL v2.2 corra).
    'gympedia_solicitudes',
    'permisos_bandeja',
    'espejo_gympedia_borradores',
    // 1.20 (F5/T22/T5): ajustes de stock, foto de liquidación y
    // confirmaciones de nómina, expedientes de diferencia de
    // caja. Estaban en supTablas y con el wm sembrado en 0 pero
    // FALTABAN en esta lista: el pull nunca las pedía y las
    // tres funciones quedaban inertes (auditoría 1.21, A-01;
    // mismo olvido que H-05 con cliente_mediciones). El test
    // espejos_paridad_test vigila que mapa y lista no vuelvan
    // a divergir.
    'suplemento_ajustes',
    'nomina_liquidada_snapshot',
    'nomina_confirmaciones',
    'diferencias_caja',
    // 1.21: candado de acceso. Registrado desde el primer día
    // en las tres listas y en la rama de id TEXT (lección A-01:
    // un espejo fuera de alguna no baja nunca).
    'acceso_bloqueos',
    // Congelación 0.5: solicitudes de congelación (SOLO dueño:
    // RLS es_dueno() en el espejo + denegación en el manifiesto
    // + tablasProhibidasEntrenador; los motivos pueden traer
    // datos de salud y jamás llegan al teléfono del staff).
    'cliente_congelaciones',
  ];

  /// Yunque B (YB-SYNC-06): tablas cuya sync_seq es una
  /// secuencia POR TABLA, no la global: su watermark jamás se
  /// compara contra el server_seq global — ni para el salto
  /// del pull (H-02: saltar las congelaría para siempre), ni
  /// en el mínimo global, ni en el semáforo de la Salud
  /// (compararlas las pintaba en ámbar eterno en un teléfono
  /// sano). Fuente única: `_download` usa este mismo conjunto.
  /// Las 4 de incidencias van aquí por el mismo motivo: su
  /// pull corre por vistas propias con su propia secuencia.
  static const Set<String> tablasConSecuenciaPropia = {
    'gympedia_solicitudes',
    'permisos_bandeja',
    'espejo_gympedia_borradores',
    'cliente_congelaciones',
    'incidencias_tipos',
    'incidencias',
    'incidencias_comentarios',
    'incidencias_fotos',
    // 1.39 (Argón M4A-08): el espejo de incidencias TAMBIÉN
    // es de secuencia propia — el manifiesto lo nombra
    // 'incidencias_mirror' (tablasManifiesto mapea
    // sync_incidencias → incidencias_mirror) y el conjunto
    // solo traía 'incidencias': su sello del manifiesto se
    // escribía en escala GLOBAL y la guarda F-21 no se le
    // aplicaba. Su watermark de pull vive bajo
    // 'incidencias' (ver la guarda en verificarManifiesto).
    'incidencias_mirror',
  };

  /// 1.32 (Corte B, H-CB-5 — Hydrogen B-2): fragmento de
  /// cota de la foto confirmada (AP-1) para la petición de
  /// bajada de [tabla]: `&sync_seq=lte.<serverSeq>` o ''.
  /// FUNCIÓN PURA, para probarla sin red.
  ///
  /// Las tablas de [tablasConSecuenciaPropia] NUNCA se
  /// acotan por el serverSeq global: su sync_seq es un
  /// BIGSERIAL por tabla, incomparable con el global —
  /// acotarlas ocultaría filas válidas en cuanto un
  /// entorno nuevo tuviera el global por debajo de la
  /// secuencia propia (hoy es inocuo solo porque el
  /// global va por ~212k). Es la misma incomparabilidad
  /// por la que su watermark nunca salta a serverSeq
  /// (H-02). OJO: `sync_borrados` NO pasa por aquí — las
  /// tumbas comparten la secuencia global por diseño y
  /// su cota en el bucle de borrados es correcta.
  static String cotaFotoParaTabla(String tabla, int? serverSeq) {
    if (serverSeq == null) return '';
    if (tablasConSecuenciaPropia.contains(tabla)) return '';
    return '&sync_seq=lte.$serverSeq';
  }

  /// Yunque B (YB-SYNC-03): las 4 tablas de incidencias bajan
  /// por su propio camino dentro de `_doPull` (fuera de
  /// `tablasEspejo`), y cada sub-pull ya persiste su
  /// `wm_err_<tabla>`. La Salud y el Diagnóstico las listan
  /// aparte para que un fallo suyo tenga semáforo y nombre.
  static const List<String> tablasIncidencias = [
    'incidencias_tipos',
    'incidencias',
    'incidencias_comentarios',
    'incidencias_fotos',
  ];

  /// Fase 1 (SYNC-01): las claves de las pasadas de BORRADOS
  /// (tumbas del espejo, GymPedia y Guía). No son tablas
  /// espejo — no tienen filas locales que contar — pero sí
  /// persisten su error en `wm_err_<clave>`, y el escaneo de
  /// detalle() las cuenta como bajada en rojo. Esta es la
  /// lista canónica que Salud consume para mirar el MISMO
  /// conjunto: sin ella, un fallo solo en borrados dejaba a
  /// Salud diciendo «al día» mientras píldora y héroe
  /// decían «la bajada falló».
  static const List<String> clavesBorrados = [
    'borrados',
    'gympedia_borrados',
    'guia_borrados',
  ];

  /// Yunque B (YB-SYNC-03): el sello «completo» de una
  /// corrida exige AMBAS cosas: el watermark mínimo alcanzó
  /// al servidor Y la pasada de incidencias de ESTA corrida
  /// no falló. FUNCIÓN PURA. Antes solo mandaba el watermark
  /// y un 400/500 persistente de incidencias quedaba sellado
  /// en verde para siempre (las tablas de incidencias no
  /// están en tablasConWatermark).
  ///
  /// 1.32 (O2F2S, adjudicación de Argón F-1/F-2): la forma
  /// adjudicada exige además, EN POSITIVO, el server_seq
  /// confirmado EN ESTA CORRIDA (el valor que `_download`
  /// devuelve fuera de su catch; null o 0 = «sin confirmar»,
  /// jamás sello) y un espejo de clientes con filas legibles
  /// (esta app es monocliente: el servidor tiene clientes;
  /// una instalación virgen antes de su primer pull bueno
  /// recibe «sin confirmar», que es lo correcto). La forma
  /// negativa original («server_seq guardado > 0 ⇒
  /// prohibido») nunca se disparaba en el teléfono de Duany
  /// porque su meta nunca se escribió.
  static bool cicloCompleto({
    required int? serverSeqConfirmado,
    required int watermarkMinimo,
    required bool clientesLegibles,
    required bool incidenciasOk,
    // 1.48 (F1C-09): un espejo con filas corruptas señaladas
    // (mirror_corruptas_<tabla> > 0) no sella «completo»:
    // basta un cliente legible para que clientesLegibles pase
    // mientras otro cliente no aparece en el Directorio.
    bool espejoSinCorruptas = true,
  }) =>
      serverSeqConfirmado != null &&
      serverSeqConfirmado > 0 &&
      watermarkMinimo >= serverSeqConfirmado &&
      clientesLegibles &&
      incidenciasOk &&
      espejoSinCorruptas;

  /// H-08 (1.23, capa 3 del diseño de Argón): espejos que un rol
  /// puede tener en el teléfono. Admin/dueño: las 39. Entrenador:
  /// las 39 menos las 12 del Grupo 1
  /// (LocalDb.tablasProhibidasEntrenador) — no las pide al
  /// servidor y no cuentan en su salud de sincronización. El
  /// corte real es el RLS de Supabase; esto ahorra la descarga y
  /// hace imposible que el dato prohibido se re-espeje local.
  /// `nomina_bonos` SÍ baja para el entrenador (Grupo 2: corte
  /// por fila en el servidor; su pantalla Mi Nómina la lee).
  static List<String> tablasEspejoActivasParaRol(bool esAdmin) =>
      esAdmin
          ? tablasEspejo
          : [
              for (final t in tablasEspejo)
                if (!LocalDb.tablasProhibidasEntrenador.contains(t)) t,
            ];

  /// 1.32 (O2F2S, F-5 adjudicado): el último chequeo de JWT
  /// falló por TRANSPORTE (sin respuesta del servidor de
  /// auth), no por rechazo. La guarda de `_download` lo
  /// distingue: sin confirmación por red la bajada falla
  /// como un fallo de red cualquiera — jamás como «sesión
  /// no válida» (offline en Cuba no es sesión muerta).
  bool _jwtFalloFueTransporte = false;

  /// H-08 (1.23): ¿hay un JWT utilizable AHORA? Si el de la
  /// sesión venció, se intenta UN refresco (el mismo camino que
  /// _reqAuth, pero verificado ANTES de cualquier descarga o
  /// purga, no a mitad del bucle).
  ///
  /// 1.32 (O2F2S, F-5 adjudicado, R1#7A): ante «vencido por
  /// reloj» se intenta el refresco y juzga la RESPUESTA DEL
  /// SERVIDOR, no el `isExpired` local: con el reloj
  /// adelantado >1 h (la vida del access token), hasta un
  /// token recién emitido «nacía vencido» para el reloj
  /// local y la guarda devolvía falso para siempre.
  Future<bool> _jwtVigente() async {
    _jwtFalloFueTransporte = false;
    final ses = _auth.session;
    if (ses == null) return false;
    if (!ses.isExpired) return true;
    // 1.35 (campo 1.34 nº 7): el refresco va por el pipeline
    // de sesión (AuthService.asegurarSesion): serializado,
    // adopción de la persistida primero y sin re-presentar
    // a ciegas tras un corte (C3-1 endurecido; el timeout
    // de 20 s vive en el pipeline). El desenlace juzga la
    // RESPUESTA DEL SERVIDOR, no el reloj del teléfono: si
    // concedió sesión, el token vale. Y en un isolate de
    // fondo el pipeline no refresca jamás: su «diferida» se
    // clasifica como transporte (la bajada se difiere; la
    // sesión no se toca).
    final r = await _auth.asegurarSesion();
    switch (r) {
      case ResultadoRefresco.vigente:
      case ResultadoRefresco.renovada:
        return true;
      case ResultadoRefresco.rechazada:
        // El servidor de auth RECHAZÓ el refresco: sesión
        // muerta de verdad (refresh rotado/revocado).
        return false;
      case ResultadoRefresco.transporte:
      case ResultadoRefresco.diferida:
        // Sin respuesta: no hay confirmación posible, pero
        // tampoco hay rechazo — queda marcado como
        // transporte para que la guarda no lo vista de
        // sesión muerta.
        _jwtFalloFueTransporte = true;
        return false;
      case ResultadoRefresco.sinSesion:
        // 1.48 (F1C-23): sinSesion NO es transporte — el
        // pipeline declara que no hay sesión, y apilarlo con
        // transporte hacía que _download y
        // _doPullConfirmacion lanzaran «sin conexión» en vez
        // de seguir la vía de sesión muerta (_sinSesionEnCorrida):
        // sin señal de sesión muerta ni expulsión ordenada.
        // Devuelve false SIN la marca de transporte.
        return false;
    }
  }

  /// 1.32 (O2F2S, adjudicación F-18): fusión de la fila del
  /// servidor con las llaves OPTIMISTAS locales cuando la
  /// entidad tiene una op viva: clientes → `pagado_hasta`
  /// y `ultimo_pago_op_uuid`; pagos → `anulado`. Sin op
  /// viva (o ante cualquier fallo de lectura) devuelve la
  /// fila del servidor intacta: la guarda nunca rompe la
  /// bajada, solo deja de pisar lo que aún no se confirmó.
  ///
  /// 1.39 (caza G-B, G-B-06): la guarda original cubría
  /// solo esas llaves base y dejaba fuera otras con op
  /// viva y reflejo optimista cuyo pisado sí mueve dinero
  /// o privacidad. Se añaden LLAVES EXACTAS acotadas por
  /// el TIPO de op viva de la entidad (mapa id → tipos):
  /// clientes — `estado` (cambiar_estado/eliminar_cliente),
  /// la familia `cuenta_casa` (cuenta_casa), `protegido`
  /// (set_cliente_protegido) y `pagado_hasta`
  /// (update_cliente_sensible); pagos — `monto`/`fecha`/
  /// `metodo` (editar_pago). Las exactas mandan con el
  /// estado local INCLUIDA la ausencia (copiar-o-borrar):
  /// la «copiar si está» de las base no puede preservar
  /// una llave que el reflejo quitó (la limpieza de
  /// `pagado_hasta` resucitaba con el valor del servidor).
  /// Las llaves de editar_cliente quedan fuera a
  /// propósito: su ventana está adjudicada en ASYNC-09.
  Future<String> _fusionarOptimistaF18(String tabla, Object id,
      String dataJsonServidor,
      Map<int, Set<String>> vivasPorTipo) async {
    final idInt = id is int ? id : int.tryParse('$id');
    if (idInt == null || !vivasPorTipo.containsKey(idInt)) {
      return dataJsonServidor;
    }
    try {
      final d = await _db.db;
      final rows = await d.query(tabla,
          columns: ['data'],
          where: 'id = ?',
          whereArgs: [idInt],
          limit: 1);
      if (rows.isEmpty) return dataJsonServidor;
      final localRaw = rows.first['data'];
      if (localRaw is! String) return dataJsonServidor;
      final local = jsonDecode(localRaw);
      final servidor = jsonDecode(dataJsonServidor);
      if (local is! Map || servidor is! Map) return dataJsonServidor;
      final fusion = Map<String, dynamic>.from(servidor);
      var toco = false;
      final tipos = vivasPorTipo[idInt] ?? const <String>{};
      // Llaves base (F-18 original): copiar si la fila
      // local las trae.
      // 1.39 (Argón GSYNC-TOTAL GS-05, pata 2): las base
      // TAMBIÉN se acotan por el tipo de op viva — antes se
      // copiaban para CUALQUIER op del cliente/pago, y el
      // escenario era determinista, no una carrera: un
      // editar_cliente vivo sin conexión + un cobro de otro
      // teléfono hacían que la bajada fusionara el
      // pagado_hasta VIEJO local sobre el nuevo del servidor
      // (y el manifiesto no rescata clientes: h NULL). Solo
      // los tipos que mutan vencimiento conservan las base
      // de clientes, y solo anular_pago la de pagos.
      const tiposVencimientoCliente = {
        'pago_mensual',
        'regalar_mes',
        'regalar_mes_cumpleanos',
        'regalar_dias_premio',
        'congelar_extender',
        'update_cliente_sensible',
      };
      final llavesBase = tabla == 'clientes'
          ? (tipos.any(tiposVencimientoCliente.contains)
              ? const ['pagado_hasta', 'ultimo_pago_op_uuid']
              : const <String>[])
          : (tipos.contains('anular_pago')
              ? const ['anulado']
              : const <String>[]);
      for (final k in llavesBase) {
        if (local.containsKey(k)) {
          fusion[k] = local[k];
          toco = true;
        }
      }
      // Llaves exactas (1.39, G-B-06): manda el estado
      // local, incluida la ausencia.
      final llavesExactas = <String>[
        if (tabla == 'clientes') ...[
          if (tipos.contains('cambiar_estado') ||
              tipos.contains('eliminar_cliente'))
            'estado',
          if (tipos.contains('cuenta_casa')) ...[
            'cuenta_casa',
            'cuenta_casa_motivo',
            'cuenta_casa_en',
            'cuenta_casa_por',
          ],
          if (tipos.contains('set_cliente_protegido')) 'protegido',
          if (tipos.contains('update_cliente_sensible'))
            'pagado_hasta',
        ] else if (tabla == 'pagos') ...[
          if (tipos.contains('editar_pago')) ...[
            'monto',
            'fecha',
            'metodo',
          ],
        ],
      ];
      for (final k in llavesExactas) {
        if (local.containsKey(k)) {
          if (!fusion.containsKey(k) || fusion[k] != local[k]) {
            toco = true;
          }
          fusion[k] = local[k];
        } else if (fusion.containsKey(k)) {
          fusion.remove(k);
          toco = true;
        }
      }
      return toco ? jsonEncode(fusion) : dataJsonServidor;
    } catch (e) {
      // 1.48 (F1C-24): la política fail-open se respeta (la
      // guarda nunca rompe la bajada), pero ya no es SILENCIOSA:
      // un fallo persistente (JSON corrupto de esa fila) pisaba
      // el reflejo optimista de un cobro vivo en cada pull sin
      // que nadie pudiera ver por qué. Log + meta de rastro.
      AppLog.error('sync', 'fusion_f18_fallo',
          d: 'tabla=$tabla id=$idInt e=$e');
      try {
        await _db.setMeta('fusion_f18_ultimo_fallo',
            '${isoHabana(ahoraHabana())}|$tabla|$idInt|$e');
      } catch (_) {}
      return dataJsonServidor;
    }
  }

  /// Costura de test (1.39, GS-05): expone la fusión F18
  /// para verificar la acotación por tipo de las llaves
  /// base contra la BD real (mismo patrón que
  /// [revertirVencimientoOptimistaParaTest]).
  @visibleForTesting
  Future<String> fusionarOptimistaF18ParaTest(String tabla, Object id,
          String dataJsonServidor, Map<int, Set<String>> vivasPorTipo) =>
      _fusionarOptimistaF18(tabla, id, dataJsonServidor, vivasPorTipo);

  Future<
      ({
        int aplicadas,
        Map<String, int> porTabla,
        int fallidas,
        int? serverSeqConfirmado
      })> _download(
      {bool silencioso = false,
      List<String>? tablasFiltro,
      // 1.31: corte del ciclo de arranque (presupuesto +
      // cortacircuitos de transporte, clase A4-D1). Null en
      // ciclos normales: la bajada corre completa.
      CorteManifiesto? corte}) async {
    // v1.2.8 (Paso 1): si se pasa tablasFiltro (scope), solo esas tablas.
    // H-08 (1.23): sin filtro explícito, el pull completo pide
    // solo las tablas activas del rol (el entrenador ni gasta
    // datos en las 12 prohibidas; el corte real es el RLS).
    final tablas =
        tablasFiltro ?? tablasEspejoActivasParaRol(_esAdminSeguro);
    // H-08 (1.23, guarda de Argón): con la sesión caída o el JWT
    // vencido sin refresco posible, PostgREST puede responder
    // 200 con [] (RLS evaluado sin contexto) y la purga leería
    // un espejo «vacío» como verdad — la sospecha principal del
    // incidente del espejo vacío del 2026-10-30. Sin JWT válido
    // no se descarga NI se purga nada: el ciclo se salta entero
    // y el próximo reintenta con la sesión sana.
    if (!await _jwtVigente()) {
      AppLog.aviso('sync', 'pull_sin_jwt_valido');
      // 1.32 (O2F2S, F-5 adjudicado): si el chequeo falló por
      // TRANSPORTE (sin red para confirmar la sesión), esto
      // NO es una sesión muerta: la bajada se cae como un
      // fallo de red cualquiera — visible y reintentable —
      // y nadie queda sellado ni expulsado por estar offline.
      if (_jwtFalloFueTransporte) {
        throw StateError(
            'Sin conexión para confirmar la sesión; se reintenta luego');
      }
      // 1.32 (O2F2S, Pieza 4a): la guarda YA NO es un éxito
      // vacío silencioso: la corrida queda marcada con
      // sesión no válida y el llamador la traduce a error
      // visible y persistido (la incidencia Duany selló
      // «al día» en ESTE camino).
      _sinSesionEnCorrida = true;
      return (
        aplicadas: 0,
        porTabla: const <String, int>{},
        fallidas: 0,
        serverSeqConfirmado: null
      );
    }
    // v1.2.5 (D19): si el manifiesto marcó algún ámbito divergente,
    // re-descarga completa desde cero en este ciclo.
    // v1.2.5-rev5 (Gemini): reseteo GRANULAR por tabla, no nuclear global.
    // Cada flag 'forzar_redescarga_<tabla>' hace que solo esa tabla se
    // re-descargue desde 0; las demás usan el watermark global normal.
    // v1.3.5 (Argón): en pull con alcance, SOLO se evalúan/consumen los
    // flags de las tablas presentes en tablasFiltro. Los flags de tablas
    // fuera del alcance quedan intactos para el próximo pull completo.
    final tablasReseteadas = <String>{};
    try {
      final flags = await _db.metasConPrefijo('forzar_redescarga_');
      for (final k in flags) {
        final tablaFlag = k.replaceFirst('forzar_redescarga_', '');
        if (tablas.contains(tablaFlag)) {
          tablasReseteadas.add(tablaFlag);
          // v1.3.6 (Argón): NO limpiar el flag aquí. Se limpia al final
          // exitoso de cada tabla (ver abajo): si el pull cae a mitad de
          // tabla, el flag sobrevive y el próximo ciclo reintenta la
          // re-descarga completa.
        }
      }
    } catch (_) {}
    // v1.4.4: purga por reconciliación (arreglo del «dinero
    // fantasma», decisión de Jc: sanar SOLO al actualizar, sin
    // pasos manuales). Al re-descargar una tabla COMPLETA con la
    // cola de ops limpia, las filas locales que ya no están en el
    // servidor se borran (LocalDb.purgarMirrorAusentes, solo filas
    // con sync_seq > 0: las optimistas locales nunca se tocan).
    // Disparo único al actualizar: la primera descarga de la
    // versión programa la purga de todas las tablas purgables;
    // los reseteos por manifiesto la repiten a futuro.
    // H-02 (1.19): espejos con secuencia PROPIA de Postgres (los 3
    // de bandeja, triggers v2.2): su sync_seq NO es el serverSeq
    // global, así que su watermark NUNCA salta a serverSeq (el salto
    // dejaría todas sus filas futuras por debajo del marcador y
    // jamás se descargarían). Su wm avanza solo por página (al
    // máximo seq de la tabla). Tampoco entran en tablasConWatermark
    // de LocalDb: un mínimo global no puede compararse con
    // secuencias por tabla (mismo motivo por el que 'borrados' se
    // excluye del cartel de novedades).
    // Yunque B (YB-SYNC-06): fuente única en la clase
    // (tablasConSecuenciaPropia); antes este conjunto vivía
    // solo aquí y la Salud no podía conocerlo.
    const tablasSecuenciaPropia = SyncEngine.tablasConSecuenciaPropia;
    const tablasPurgables = {
      'clientes',
      'pagos',
      'pagos_diarios',
      'suplementos',
      'ventas_suplementos',
      'categorias_suplemento',
      'gympedia_articulos',
      'turnos_apertura', // v1.8.0: espejo del servidor, sin filas locales
      'adelantos', // v1.8.0: espejo del servidor, sin filas locales
      'nomina_liquidada', // v1.8.0: ídem
      'reservas', // Reservas v2: la proyección es completa, purgar es seguro
      // v1.8.0: servicios — la app nunca inserta filas optimistas en
      // estos espejos (las ventas viven en ops_queue hasta que el
      // servidor las confirma), así que purgar ausentes es seguro.
      'servicio_botes',
      'servicio_lotes',
      'servicio_ventas',
      'servicio_salidas',
      'servicio_agua_movimientos',
      'servicio_compras',
      'servicio_pomos', // 1.15 (v48): sin filas optimistas (ver arriba)
      // Bandeja (1.19, v49): la app nunca inserta filas optimistas
      // en estos espejos (las solicitudes, permisos y borradores
      // viajan por ops hasta que el servidor los confirma), así
      // que purgar ausentes es seguro. permisos_bandeja ADEMÁS
      // necesita la purga: una revocación borra la fila del
      // espejo y solo la purga la hace llegar al teléfono.
      'gympedia_solicitudes',
      'permisos_bandeja',
      'espejo_gympedia_borradores',
      // H-05 (1.19): mediciones. La purga solo borra filas con
      // sync_seq > 0 (purgarMirrorAusentes), así que las filas
      // optimistas locales nunca se tocan. OJO: NO va en
      // tablasSecuenciaPropia: su sync_seq es el global, no una
      // secuencia por tabla como los 3 espejos de bandeja.
      'cliente_mediciones',
      // Congelación 0.5: la app nunca inserta filas optimistas
      // en este espejo (todo viaja por RPC), purgar es seguro.
      'cliente_congelaciones',
    };
    try {
      // Programación idempotente por tabla (panel v1.4.4): la
      // marca nace AUSENTE (null), pasa a '1' y al completarse la
      // purga queda ''. Sin meta global: un cierre a mitad de la
      // programación no deja tablas olvidadas para siempre.
      // 1.49 (A1-01·b): las marcas purga_v144_* se leen en
      // UNA consulta por prefijo (con valores vacíos: null y
      // '' son estados distintos del protocolo) y el mapa se
      // mantiene al día con lo que la propia programación
      // escribe, en vez de un getMeta por tabla y por fase.
      final marcasPurga =
          await _db.metasCrudasConPrefijo('purga_v144_');
      for (final t in tablasPurgables) {
        if (!marcasPurga.containsKey('purga_v144_$t')) {
          await _db.setMeta('purga_v144_$t', '1');
          marcasPurga['purga_v144_$t'] = '1';
        }
      }
    } catch (_) {}
    final tablasPurga = <String>{};
    try {
      if (await _db.countPendingOps() == 0) {
        for (final t in tablas) {
          if (!tablasPurgables.contains(t)) continue;
          if (tablasReseteadas.contains(t) ||
              await _db.getMeta('purga_v144_$t') == '1') {
            tablasPurga.add(t);
            // Su pasada debe ser COMPLETA (desde 0) para que el
            // conjunto de ids sea el universo de la tabla.
            tablasReseteadas.add(t);
          }
        }
      }
    } catch (_) {}
    // 1.45 (Avisos entre apps, P-1): elegibilidad de ESTA
    // bajada para contar actividad de otros autores. Reglas
    // (DISENO §3.1.1 + E-1b/E-5a): bajada completa o la vía
    // ligera de fondo; jamás con una tabla vigilada reseteada
    // o en purga en esta corrida (sus filas re-bajadas
    // parecerían nuevas) ni con el mínimo de marcas en 0
    // (instalación). La pre-existencia por fila (existia) es
    // la verdad primaria; esto es la segunda capa. Las
    // corridas de alcance (tablasFiltro sin vía ligera) nunca
    // cuentan ni emiten.
    var avisosActivo = false;
    var avisosEnFondo = false;
    final avisosTocados = <String>{};
    Map<String, ({int tid, double resto})>? avisosFotoAntAntes;
    int? avisosMiTid;
    if (tablasVigiladasAvisos.any(tablas.contains)) {
      try {
        avisosMiTid = AuthService().telegramId;
        final reseteadaVigilada = tablasReseteadas
            .any((t) => tablasVigiladasAvisos.contains(t));
        if (avisosMiTid != null && !reseteadaVigilada) {
          if (_avisosViaLigera) {
            avisosActivo = true;
            avisosEnFondo = true;
          } else if (tablasFiltro == null &&
              await _db.getWatermarkMinimo(esAdmin: _esAdminSeguro) >
                  0) {
            avisosActivo = true;
          }
        }
        // P-3: la foto de anticipadas va ANTES de bajar (solo
        // dueño; la comparación se hace al cerrar la corrida).
        if (avisosActivo && _esAdminSeguro) {
          avisosFotoAntAntes =
              await AvisosActividad.instance.fotoAnticipadas();
        }
      } catch (_) {
        avisosActivo = false;
      }
    }
    // ajustes + server_seq (para verificación de sincronización)
    int? serverSeq;
    // 1.39 (G2, adjudicación N1 nº 16): el server_seq que este
    // teléfono ya tenía confirmado ANTES de esta lectura — la
    // desconfianza endurecida del mapa lo compara contra el
    // que llega. Se captura antes de que el bloque de estado
    // sobrescriba la meta.
    var serverSeqLocalPrevio = 0;
    try {
      serverSeqLocalPrevio =
          int.tryParse(await _db.getMeta('server_seq') ?? '') ?? 0;
    } catch (_) {}
    // Argón (sync adaptativa, paso 2a): fecha del servidor de la
    // última página exitosa del pull. Se captura en el bucle
    // principal y en el de borrados; el bloque de cierre la usa
    // en vez de un GET extra a sync_estado.
    String? ultimoDateHdr;
    // Argón (sync adaptativa, paso 4): escalera de páginas de
    // este pull (por sesión, no por tabla): arranca en 100.
    final escalera = EscaleraPaginas();
    // 1.39 (G1 Piso A, adjudicación N1 nº 2/3/5): sello de
    // actividad. Lectura SEPARADA y tolerante, nunca en el
    // select principal: con un servidor sin la columna,
    // PostgREST daría 400 y tumbaría server_seq/ajustes con
    // él. 400, o 200 sin la clave o con NULL (el puente aún
    // no lo publica), = comportamiento de hoy: el feed se
    // pide en el select principal como siempre. Solo admin:
    // el feed es solo del dueño.
    int? selloActividadServidor;
    var saltarActividad = false;
    if (_esAdminSeguro) {
      try {
        final ra = await _getAuth(Uri.parse(
            '$_base/rest/v1/sync_estado?id=eq.1'
            '&select=actividad_seq'));
        if (ra.statusCode == 200) {
          final rowsA = jsonDecode(ra.body) as List;
          if (rowsA.isNotEmpty) {
            selloActividadServidor =
                enteroTolerante(rowsA.first['actividad_seq']);
          }
        }
      } catch (_) {}
      if (selloActividadServidor != null) {
        try {
          final local = int.tryParse(
              await _db.getMeta('sync_estado_actividad_seq') ?? '');
          final feedGuardado =
              await _db.getMeta('sync_estado_actividad');
          // La compuerta exige además la meta de actividad
          // presente y no vacía (nº 6): sin feed guardado no
          // hay nada que saltar aunque los sellos coincidan.
          // ACT-IMPL-12: y que el sello local no lleve más de
          // 24 h sin avanzar (red de seguridad ante un puente
          // que dejara de publicar el sello: la igualdad sola
          // congelaría el feed para siempre).
          final avanceTxt =
              await _db.getMeta('sync_estado_actividad_seq_ts');
          saltarActividad = selloActividadPermiteSalto(
            sellosIguales: local == selloActividadServidor,
            hayFeedGuardado:
                feedGuardado != null && feedGuardado.isNotEmpty,
            // G-INT-16: la comparación es entre INSTANTES:
            // la marca se interpreta con su zona (o como
            // pared habanera si es legada) y el ahora es el
            // UTC real — fuera la resta de paredes, que
            // saltaba ±1 h con el horario de verano y
            // aceptaba marcas en el futuro.
            ultimoAvance: instanteDeMarcaActividad(avanceTxt),
            ahora: ahoraUtcReal(),
          );
        } catch (_) {}
      }
    }
    try {
      final r = await _getAuth(Uri.parse('$_base/rest/v1/sync_estado?id=eq.1'
          '&select=server_seq,ajustes,usuarios'
          '${saltarActividad ? '' : ',actividad'}'));
      // v1.2.9+47 (AppLog): estado del servidor.
      AppLog.info('sync', 'pull_estado', d: 'http=${r.statusCode}');
      if (r.statusCode == 200) {
        // 1.39 (G2, adjudicación N1 nº 15): la hora del
        // servidor también se captura de ESTA respuesta —
        // hasta hoy solo se tomaba de las páginas de tablas
        // y de borrados, y un ciclo que salta tablas podía
        // quedarse sin hora remota y caer a la del equipo.
        ultimoDateHdr ??= r.headers['date'];
        final rows = jsonDecode(r.body) as List;
        if (rows.isNotEmpty) {
          // 1.29 (Oleada 4): ajustes + directorio + actividad,
          // en la costura extraída y testeable. El DIRECTORIO se
          // guarda tal como llega para todo rol: desde la pieza
          // de servidor «gastos propias» la vista lo recorta por
          // JWT (al entrenador solo le baja su propia entrada),
          // y sin él D-A1 no resuelve su nombre canónico. La
          // actividad global con montos sigue siendo solo del
          // dueño (H-08): al no-admin se le limpian esas metas,
          // nunca el directorio.
          await aplicarEstadoServidor(
              Map<String, dynamic>.from(rows.first as Map));
          // 1.39 (G1): el sello local avanza DESPUÉS de
          // guardar el feed, y solo si el feed venía en la
          // respuesta (la misma condición con la que la
          // costura lo guarda). Se guarda el sello de la
          // lectura previa: si el feed avanzó entre las dos
          // lecturas, el próximo ciclo lo re-baja (una
          // bajada de más, nunca una de menos).
          if (!saltarActividad &&
              selloActividadServidor != null &&
              rows.first['actividad'] is List) {
            try {
              await _db.setMeta('sync_estado_actividad_seq',
                  '$selloActividadServidor');
              // ACT-IMPL-12: la marca del último avance del
              // sello. También se refresca cuando el
              // sello no cambió de valor pero el feed se bajó
              // por la red de las 24 h: esa bajada ES la
              // verificación que rearma la ventana.
              // G-INT-16: la marca nace con isoHabana()
              // (desplazamiento explícito): denota un
              // INSTANTE inequívoco en cualquier zona del
              // aparato, no una pared sin zona.
              await _db.setMeta('sync_estado_actividad_seq_ts',
                  isoHabana(ahoraHabana()));
            } catch (_) {}
          }
          if (_esAdminSeguro) {
            // v1.4.1 (Pieza 7, D3): serie diaria agregada de 30 días.
            // La columna puede no existir aún en sync_estado (el select
            // la pide igual: PostgREST respondería 400 y el bloque
            // entero fallaría... por eso va en su PROPIA lectura).
            // 1.39 (G1, adjudicación N1 nº 4): la serie se pide
            // si cambió el sello O si la última fecha guardada
            // no es hoy (Habana) — la serie se mueve con el
            // CALENDARIO aunque no haya actividad nueva (el
            // puente la recalcula en cada downlink y la UI
            // descarta la que no termina en hoy/ayer). Con el
            // feed saltado el sello no cambió por definición;
            // sin feed saltado se pide como hoy.
            var pedirSerie = true;
            if (saltarActividad) {
              try {
                final guardada =
                    await _db.getMeta('sync_estado_actividad_serie');
                var ultimaFecha = '';
                if (guardada != null && guardada.isNotEmpty) {
                  final lista = jsonDecode(guardada);
                  if (lista is List &&
                      lista.isNotEmpty &&
                      lista.last is Map) {
                    ultimaFecha =
                        '${(lista.last as Map)['fecha'] ?? ''}';
                  }
                }
                pedirSerie = ultimaFecha != hoyHabanaIso();
              } catch (_) {
                pedirSerie = true;
              }
            }
            if (pedirSerie) {
              try {
                final rs = await _getAuth(Uri.parse(
                    '$_base/rest/v1/sync_estado?id=eq.1'
                    '&select=actividad_serie'));
                if (rs.statusCode == 200) {
                  final rowsS = jsonDecode(rs.body) as List;
                  if (rowsS.isNotEmpty &&
                      rowsS.first['actividad_serie'] is List) {
                    await _db.setMeta('sync_estado_actividad_serie',
                        jsonEncode(rowsS.first['actividad_serie']));
                  }
                }
              } catch (_) {}
            }
            // 1.39 (optimización sync, adjudicación N1 nº 18):
            // conteos publicados por el servidor («total
            // publicado» del Centro). La columna de la vista
            // viva se llama `conteos` — la app pedía
            // `conteos_espejo`, que NO existe: PostgREST
            // respondía 400 en cada ciclo y la meta jamás se
            // poblaba. Lectura SEPARADA y tolerante como la de
            // actividad_serie (un 400 aquí no tumba la lectura
            // de server_seq) y SOLO admin: la vista recorta
            // `conteos` a NULL para no-admin, y la guarda
            // ahorra el viaje. La meta local conserva su
            // nombre histórico `conteos_espejo_publicados`.
            try {
              final rc = await _getAuth(Uri.parse(
                  '$_base/rest/v1/sync_estado?id=eq.1'
                  '&select=conteos'));
              if (rc.statusCode == 200) {
                final rowsC = jsonDecode(rc.body) as List;
                if (rowsC.isNotEmpty && rowsC.first['conteos'] is Map) {
                  await _db.setMeta('conteos_espejo_publicados',
                      jsonEncode(rowsC.first['conteos']));
                }
              }
            } catch (_) {}
          }
          // 1.28 (M1-A9/R3M1-F3): cast tolerante — con `as int?`
          // un server_seq como String/double lanzaba, el catch
          // general lo tragaba y ajustes/usuarios ya guardados
          // quedaban sin su meta de server_seq ese ciclo.
          serverSeq = enteroTolerante(rows.first['server_seq']);
          if (serverSeq != null) {
            await _db.setMeta('server_seq', '$serverSeq');
          }
        }
      }
    } catch (e) {
      AppLog.error('sync', 'pull_estado_fallo', d: '$e');
    }
    // (La lectura de conteos publicados vive arriba, dentro de
    // la guarda de admin junto a actividad_serie — 1.39,
    // adjudicación N1 nº 18.)

    // 1.32 (O2F2S, adjudicación F-18): guarda de ops vivas
    // del commit por página — entidades con una op local
    // aún sin confirmar. Mientras la op viva, la fila del
    // servidor se fusiona con las llaves optimistas locales
    // en vez de pisarlas (el camino puntual
    // refrescarMirrorCliente ya lo hacía; el camino por
    // páginas no tenía red).
    // 1.39 (G-B-06): los conjuntos planos pasaron a MAPAS
    // por tipo de op (la fusión acota sus llaves exactas
    // por tipo), y el cálculo inicial se complementa con
    // un RECÁLCULO POR PÁGINA antes de fusionar cada
    // página (ver la segunda pasada): esta foto de la
    // apertura no ve las ops encoladas durante la bajada.
    var vivasClientesF18 = const <int, Set<String>>{};
    var vivasPagosF18 = const <int, Set<String>>{};
    try {
      if (tablas.contains('clientes')) {
        vivasClientesF18 = await _db.clientesOpsVivasPorTipo();
      }
      if (tablas.contains('pagos')) {
        vivasPagosF18 = await _db.pagosOpsVivasPorTipo();
      }
    } catch (_) {}

    // v1.2.5-rev6 (Gemini #16): watermarks por tabla. Cada espejo tiene su
    // propio cursor (`wm_<tabla>`); el fallo de una tabla no bloquea a
    // las demás ni obliga a re-descargar todo.
    final erroresTablas = <String>[];
    // v1.2.5 (D20): métricas honestas por ámbito.
    var vistas = 0;
    var aplicadas = 0;
    var sinCambios = 0;
    var fallidas = 0;
    // v1.3.5 (detalle Bajados): filas aplicadas por tabla espejo.
    final porTabla = <String, int>{};
    // (tablas ya definidas arriba para el reseteo granular por alcance)
    const supTablas = {
      'clientes': 'sync_clientes',
      'pagos': 'sync_pagos',
      'pagos_diarios': 'sync_pagos_diarios',
      'gastos': 'sync_gastos',
      'suplementos': 'sync_suplementos',
      'ventas_suplementos': 'sync_ventas_suplementos',
      // v1.2.1: si el servidor no tiene la tabla, el pull la omite.
      'categorias_suplemento': 'sync_categorias_suplemento',
      // v1.2.5-rev5: cierres sincronizados (si no existe, se omite).
      'turnos_cierre': 'sync_turnos_cierre',
      // v1.8.0 (v39): aperturas sincronizadas (Auditoría por
      // persona; la tabla existe en Supabase desde v1.3.3).
      'turnos_apertura': 'sync_turnos_apertura',
      'suplemento_ajustes': 'sync_suplemento_ajustes',
      // v1.8.0 (v40): adelantos (si la oleada SQL no está, se omite).
      'adelantos': 'sync_adelantos',
      'nomina_liquidada': 'sync_nomina_liquidada',
      // T22 (1.20, v56): foto de liquidación con desglose y
      // confirmaciones de recepción (si el SQL T22 no está,
      // se omiten como ausentes).
      'nomina_liquidada_snapshot': 'sync_nomina_liquidada_snapshot',
      'nomina_confirmaciones': 'sync_nomina_confirmaciones',
      'diferencias_caja': 'sync_diferencias_caja',
      'acceso_bloqueos': 'sync_acceso_bloqueos',
      // v1.3.6 (v28): arqueo de caja e incidencias de sync.
      'liquidaciones_caja': 'sync_liquidaciones_caja',
      'incidencias_sync': 'sync_incidencias_sync',
      // v1.4.4 (v33): espejo de artículos GymPedia.
      'gympedia_articulos': 'sync_gympedia',
      // Bandeja GymPedia (1.19, v49): espejos que publica el puente
      // (si la oleada SQL no está, se omiten como ausentes).
      'gympedia_solicitudes': 'sync_gympedia_solicitudes',
      'permisos_bandeja': 'sync_permisos_bandeja',
      'espejo_gympedia_borradores': 'sync_gympedia_borradores',
      // Biblioteca / Guía (v47): espejos que publica el puente
      // (si la oleada SQL no está, se omiten como ausentes).
      'guia_fichas': 'sync_guia_ejercicios',
      'guia_equipos': 'sync_equipos_guia',
      // Reservas v2 (v34): proyección que publica el puente.
      'reservas': 'sync_reservas',
      // v1.8.0 (v38): servicios por dosis (si la tabla sync_* aún no
      // existe en Supabase, el pull la marca ausente y la omite).
      'servicio_botes': 'sync_servicio_botes',
      'servicio_lotes': 'sync_servicio_lotes',
      'servicio_ventas': 'sync_servicio_ventas',
      'servicio_salidas': 'sync_servicio_salidas',
      'servicio_agua_movimientos': 'sync_servicio_agua_movimientos',
      'servicio_compras': 'sync_servicio_compras',
      // 1.15 (v48): espejo de pomos (SQL pomos PARTE A).
      'servicio_pomos': 'sync_servicio_pomos',
      // v1.12.0 (Bloque 3, F3/F4): espejos nuevos del puente
      // (contrato servidor 59f2ffd: esquemas PLANOS, sin columna
      // 'data' — ver la rama de select abajo y _prepararFilaMirror).
      'solicitudes_adelanto': 'sync_solicitudes_adelanto',
      'solicitudes_relleno': 'sync_solicitudes_relleno',
      'avisos_entrenadores': 'sync_avisos_entrenadores',
      'avisos_vistos': 'sync_avisos_vistos',
      'cliente_congelaciones': 'sync_cliente_congelaciones',
      // Fase A 2026-10-25 (A4 + pulls 1.10/1.11): espejos planos
      // del puente (columnas exactas en la rama de select y en
      // _prepararFilaMirror). Los nombres locales llevan el
      // prefijo espejo_ porque las tablas de trabajo locales
      // (tarifa_especial, entregas_efectivo, recordatorio_config)
      // ya ocupan el nombre corto.
      'nomina_bonos': 'sync_nomina_bonos',
      'espejo_tarifas_especiales': 'sync_tarifas_especiales',
      // H-05 (1.19): el puente publica este espejo (verificado en
      // sync_bridge.py: el genérico lo incluye y el espejo es jsonb).
      'cliente_mediciones': 'sync_cliente_mediciones',
      'espejo_entregas_efectivo': 'sync_entregas_efectivo',
      // ARGON-USD-APP (espejo USD): la tabla gemela del
      // servidor (partición por moneda de IBG-USD-SRV #2);
      // su watermark local es el suyo (wm_<tabla>), jamás
      // el del espejo CUP.
      'espejo_entregas_efectivo_usd': 'sync_entregas_efectivo_usd',
      'espejo_recordatorio_config': 'sync_recordatorio_config',
    };
    // 1.39 (G2, adjudicación N1): mapa de secuencias por
    // tabla (autoridad Postgres) y desconfianza endurecida.
    // Sin mapa (servidor viejo) o con desconfianza, la
    // compuerta queda apagada y el bucle pide todo como hoy.
    Map<String, int>? mapaTablasSeq;
    var desconfiarG2 = false;
    if (serverSeq != null) {
      // 1.51 (SYNC-OPT-11): el mapa sale de la corrida (si la
      // compuerta o la confirmación ya lo leyeron en esta
      // operación, no se paga un segundo GET).
      final lecturaMapa = await _mapaDeLaCorrida();
      if (lecturaMapa != null) {
        mapaTablasSeq = lecturaMapa.mapa;
        desconfiarG2 = desconfiarDelMapaTablas(
          serverSeq: serverSeq,
          serverSeqLocal: serverSeqLocalPrevio,
          mapa: lecturaMapa.mapa,
          adminSeqMax: lecturaMapa.adminSeqMax,
          clavesGlobales: {
            ...supTablas.values,
            'sync_borrados',
            'sync_gympedia_borrados',
            'sync_guia_borrados',
          },
        );
        if (desconfiarG2) {
          AppLog.aviso('sync', 'pull_g2_desconfianza',
              d: 'serverSeq=$serverSeq local=$serverSeqLocalPrevio: '
                  'el mapa no explica el avance; se pide todo');
        }
      }
    }
    var ti = 0;
    // 1.31: tablas que el corte del arranque dejó sin
    // intentar (el cierre no les estampa «ok»: no se sabe).
    final noIntentadas = <String>{};
    // 1.36 (136-917): tablas cuya pasada dejó filas FALLIDAS
    // sin error de transporte (el conversor las rechazó): su
    // nombre no entra en erroresTablas, pero su bajada NO fue
    // limpia y el cierre no les estampa «ok» (ni el global).
    final tablasConFallidas = <String>{};
    // 1.48 (F1C-25): tablas cuya pasada quedó «sin verificar»
    // (caso F-7): el cierre no les estampa last_remote_sync_ok
    // ni alimenta el sello global con ellas.
    final tablasSinVerificar = <String>{};
    for (final tabla in tablas) {
      // 1.28 (M1-A1): punto de control del ciclo zombi entre
      // tablas (fuera del try por tabla: no debe quedar
      // registrado como error de ESA tabla).
      _exigirLockVivo();
      // 1.31 (campo 2026-11-09): corte del ciclo de arranque
      // — agotado el presupuesto o la racha de fallos de
      // transporte, el resto de tablas NO toca la red: la
      // bajada se declara incompleta (el throw del cierre)
      // y el próximo ciclo (el temporizador de 2 min, ya sin
      // corte) reintenta con la red que haya entonces.
      if (corte != null && corte.agotado) {
        AppLog.aviso('sync', 'pull_corte_arranque',
            d: 'corte tras $ti de ${tablas.length} tablas');
        erroresTablas.add('arranque: corte por presupuesto o '
            'red caída (tras $ti tablas)');
        noIntentadas.addAll(tablas.skip(ti));
        break;
      }
      ti++;
      // Ajuste preventivo Gemini (veredicto final): si un scope futuro
      // incluye una tabla no declarada en supTablas, saltarla en vez de
      // pedir a .../rest/v1/null.
      final supTabla = supTablas[tabla];
      if (supTabla == null) continue;
      if (!silencioso) {
        _emit(SyncPhase.downloading,
            detalle:
                'Descargando ${_nombreAmigable(tabla)}… $ti de ${tablas.length}',
            progreso: ti / (tablas.length + 1),
            ligero: true);
      }
      // v1.2.5-rev6: cursor propio de la tabla. Si el manifiesto la marcó
      // divergente, se resetea a 0 (re-descarga solo ella).
      var cursor = await _db.getWatermarkTabla(tabla);
      if (tablasReseteadas.contains(tabla)) {
        // 1.23 (Argón Pull H-05): el reset vive SOLO en la
        // variable hasta que la primera página comitea. Antes
        // se escribía wm=0 en disco antes del primer HTTP: si
        // la descarga moría ahí, el cursor quedaba destruido
        // en 0 sin haber bajado nada (y el mínimo global caía
        // a 0 acusando un sync que nunca ocurrió).
        cursor = 0;
      }
      // 1.39 (G2, adjudicación N1 nº 13-15): compuerta por
      // tabla. Si el mapa (autoridad Postgres, calculado al
      // leer) dice que la tabla no tiene nada más nuevo que
      // el cursor local y ninguna excepción aplica, la tabla
      // se SALTA: su wm avanza a serverSeq (sin ese avance,
      // cicloCompleto no cerraría nunca — nº 13) y el diario
      // la anota sinCambios, jamás noIntentada (nº 15). Las
      // de secuencia propia y los borrados NUNCA se saltan
      // ni avanzan a serverSeq (invariante H-02).
      if (mapaTablasSeq != null &&
          !desconfiarG2 &&
          serverSeq != null &&
          await _tablaSaltableG2(tabla, supTabla, cursor,
              mapa: mapaTablasSeq,
              tablasReseteadas: tablasReseteadas,
              tablasPurga: tablasPurga)) {
        if (cursor < serverSeq) {
          await _db.setWatermarkTabla(tabla, serverSeq);
        }
        if (_diarioCorridaId != null) {
          final acum = _diarioTablas.putIfAbsent(
              tabla, () => AcumTablaDiario());
          acum.wmAntes ??= cursor;
          acum.wmDespues = serverSeq;
          acum.estado = EstadoTablaDiario.sinCambios;
        }
        AppLog.info('sync', 'pull_tabla_saltada_g2',
            d: '$tabla wm=$cursor seqMapa=${mapaTablasSeq[supTabla]}');
        continue;
      }
      var pageWm = cursor;
      var tablaMax = cursor;
      // S3 (panel 1.15, decisión A de Jc): si alguna página de
      // esta tabla quedó con filas sin verificar, la pasada NO
      // fue completa: no se purga ni se fuerza el marcador a
      // serverSeq al cierre (ambos asumirían una pasada completa
      // y saltarían las filas pendientes).
      var tablaConSinVerificar = false;
      // H-03 (1.19): invariantes de purga. pasadaCompleta solo es
      // true si el bucle terminó con una página vacía (prueba de
      // que recorrió la tabla entera); totalServidor es el conteo
      // exacto de PostgREST (Content-Range) de la PRIMERA página
      // (en páginas siguientes el filtro cambia y el conteo ya no
      // es el total de la tabla).
      var pasadaCompleta = false;
      // 1.28 (M1-A8/R1M1-H1): la pasada llegó al FIN de la
      // tabla (página vacía o página corta). Solo entonces el
      // salto del watermark a serverSeq es válido (ver
      // topeSaltoWatermark); pasadaCompleta sigue siendo la
      // noción ESTRICTA de la purga (solo página vacía, H-03).
      var finTabla = false;
      var conteoConfirmado = false;
      int? totalServidor;
      var esPrimeraPagina = true;
      // 1.49 (A1-01·b): estado de las marcas wm_<tabla>_ausente
      // / _sin_permiso leído UNA vez al entrar a la tabla y
      // mantenido en memoria durante la pasada: la limpieza
      // por página solo escribe si la marca estaba puesta
      // (antes: 4 setMeta por respuesta de página, también con
      // la tabla ya limpia) y el cierre lee estas variables en
      // vez de releer las metas. La pasada corre bajo el lock
      // de sync: nadie más escribe estas claves mientras tanto.
      var marcaAusente = await _db.getMeta('wm_${tabla}_ausente') == '1';
      var marcaSinPermiso =
          await _db.getMeta('wm_${tabla}_sin_permiso') == '1';
      // v1.4.4: ids vistos en la pasada completa (purga).
      final recolectarPurga = tablasPurga.contains(tabla);
      final idsPurga = <Object>{};
      // Panel Terra #4: fallidas DE ESTA TABLA (no el contador
      // global del pull: una fila mala en otra tabla no debe
      // bloquear la purga de esta).
      var fallidasTabla = 0;
      // Yunque B (YB-SYNC-02): el menor sync_seq sin verificar
      // de TODA la pasada (el de página se reinicia por página):
      // es el rastro que se persiste al cerrar la tabla.
      int? minSinVerificarTabla;
      // 1.32 (O2F2S, M1): foto por tabla del diario — deltas
      // contra los acumuladores globales al entrar a la tabla.
      final dVistasIni = vistas;
      final dAplicadasIni = aplicadas;
      final dSinCambiosIni = sinCambios;
      var paginasTabla = 0;
      try {
        while (true) {
          // 1.32 (F-25): punto de control por página — un
          // ciclo que perdió el lock (o con una purga en
          // curso, F-24) no sigue comiteando páginas.
          _exigirLockVivo();
          // gastos y turnos_cierre tienen esquema plano en Supabase
          // (sin columna 'data' JSON).
          final select = switch (tabla) {
            'gastos' =>
              // 1.49 (A1-07·b): la lista sale del contrato
              // único (columnasContratoPlano).
              selectContratoPlano('gastos'),
            'turnos_cierre' =>
              // 1.49 (A1-07·b): la lista sale del contrato
              // único (las 19 de E-01, ver el contrato).
              selectContratoPlano('turnos_cierre'),
            'liquidaciones_caja' =>
              selectContratoPlano('liquidaciones_caja'),
            'incidencias_sync' =>
              selectContratoPlano('incidencias_sync'),
            'solicitudes_adelanto' =>
              selectContratoPlano('solicitudes_adelanto'),
            'solicitudes_relleno' =>
              selectContratoPlano('solicitudes_relleno'),
            'avisos_entrenadores' =>
              selectContratoPlano('avisos_entrenadores'),
            'avisos_vistos' =>
              selectContratoPlano('avisos_vistos'),
            'nomina_bonos' => selectContratoPlano('nomina_bonos'),
            'espejo_tarifas_especiales' =>
              selectContratoPlano('espejo_tarifas_especiales'),
            'espejo_entregas_efectivo' =>
              selectContratoPlano('espejo_entregas_efectivo'),
            // ARGON-USD-APP (espejo USD): la gemela pide el
            // MISMO select que el espejo CUP (contrato del
            // servidor, IBG-USD-SRV): 13 columnas idénticas,
            // moneda incluida.
            'espejo_entregas_efectivo_usd' =>
              selectContratoPlano('espejo_entregas_efectivo_usd'),
            'espejo_recordatorio_config' =>
              // 1.49 (A1-07·b): la lista sale del contrato
              // único ('frecuencia' de M2 y 'pausada_hasta'
              // de A5-D1 viven en el contrato).
              selectContratoPlano('espejo_recordatorio_config'),
            // Bandeja (1.19, v49): permisos_bandeja es plano SIN
            // columna 'data' y con telegram_id como PK (el default
            // 'id,data,sync_seq' daba 400 y la tabla jamás bajaba).
            'permisos_bandeja' => selectContratoPlano('permisos_bandeja'),
            'guia_equipos' => 'equipo_id,data,sync_seq',
            _ => 'id,data,sync_seq',
          };
          // v1.2.9+47 (AppLog): medir latencia del lote.
          // Argón (sync adaptativa, paso 4): la latencia y los
          // bytes ya medidos aquí alimentan la escalera de
          // páginas (no una medición nueva).
          final t0 = DateTime.now();
          http.Response? rTmp;
          try {
            // 1.32 (O2F2S, síntesis AP-1): la aplicación de
            // filas se ACOTA a la foto confirmada leída al
            // inicio de la corrida (serverSeq de sync_estado).
            // El downlink publica las tablas en llamadas
            // separadas y el server_seq global solo al final:
            // sin cota, durante la ventana de publicación un
            // teléfono aplicaba filas a medio publicar (un
            // cliente nuevo visible SIN su pago: parecía
            // vencido). Lo que quede por encima de la foto
            // baja en la corrida siguiente, cuando la foto
            // lo cubra. Sin foto (la lectura de sync_estado
            // falló) no hay cota — y la corrida no sella
            // (F-1/F-2).
            rTmp = await _getAuth(
                Uri.parse(
                    '$_base/rest/v1/$supTabla?select=$select'
                    '&sync_seq=gt.$pageWm'
                    '${cotaFotoParaTabla(tabla, serverSeq)}'
                    '&order=sync_seq.asc'
                    '&limit=${escalera.limite}'),
                // H-03: solo las tablas que purgan piden el conteo
                // exacto (cuesta un COUNT(*) por página en el
                // servidor; el resto no lo necesita).
                // 1.49 (A1-03·b): y solo en la PRIMERA página: el
                // total solo se consume ahí (esPrimeraPagina); en
                // las siguientes el COUNT se pagaba y se desechaba.
                headers: (recolectarPurga && esPrimeraPagina)
                    ? {'Prefer': 'count=exact'}
                    : null);
          } catch (_) {
            // Timeout/socket: escalera a 100 y mismo error por tabla.
            escalera.fallo();
            rethrow;
          }
          final r = rTmp;
          final latencia =
              DateTime.now().difference(t0).inMilliseconds;
          // v1.2.9+47 (AppLog): log por lote.
          AppLog.info('sync', 'pull_lote',
              d: '$tabla wm=$pageWm http=${r.statusCode} '
                  'bytes=${r.body.length} ms=$latencia');
          if (r.statusCode == 400) {
            // SB-04 (auditoría sync 1.21): un 400 NO es «tabla
            // ausente» — es un error de CONTRATO (columna pedida
            // que no existe, deriva de esquema). Antes se toleraba
            // como ausente y el espejo quedaba congelado PARA
            // SIEMPRE sin error visible (así murió guia_equipos).
            // Ahora falla visible y reintentable: no se marca
            // ausente, no avanza el cursor y el ciclo siguiente
            // lo vuelve a intentar.
            AppLog.error('sync', 'pull_tabla_400',
                d: '$tabla http=400 (error de contrato)');
            throw Exception(
                'bajada $tabla: HTTP 400 (error de contrato)');
          }
          if (r.statusCode == 404) {
            AppLog.aviso('sync', 'pull_tabla_ausente',
                d: '$tabla http=${r.statusCode}');
            // v1.2.1: la tabla no existe en Supabase o el rol no puede
            // leerla (p. ej. sync_turnos_cierre antes de aplicar v116,
            // sync_gastos para entrenadores). Se omite sin abortar el
            // resto del pull.
            // v1.2.5-rev6: NO se avanza el cursor (las filas que aparezcan
            // después —p. ej. al aplicar v116— pueden tener sync_seq
            // antiguos y se perderían). Se marca "ausente" para que no
            // bloquee el "sincronizado"; al reaparecer se baja desde el
            // cursor real.
            marcaAusente = true;
            await _db.setMeta('wm_${tabla}_ausente', '1');
            // 1.32 (O2F2S, adjudicación F-8): contador de
            // pasadas consecutivas ausente — al llegar al
            // umbral, la Salud escala a rojo y run() deja de
            // sellar en silencio (una tabla que bajaba bien
            // y desaparece es regresión, no despliegue).
            final ciclosAus = (int.tryParse(await _db
                        .getMeta('wm_${tabla}_ausente_ciclos') ??
                    '0') ??
                0);
            await _db.setMeta(
                'wm_${tabla}_ausente_ciclos', '${ciclosAus + 1}');
            break;
          }
          // La tabla existe y responde: limpiar marca de ausente.
          // 1.49 (A1-01·b): solo si estaba puesta.
          if (marcaAusente) {
            marcaAusente = false;
            await _db.setMeta('wm_${tabla}_ausente', '');
            await _db.setMeta('wm_${tabla}_ausente_ciclos', '');
          }
          // v1.3.1 (Argón pull): 403 = falta GRANT SELECT a nivel de tabla.
          // (Si fuera RLS filtrando filas, PostgREST devuelve 200 con [].)
          // Entrenador: se marca sin_permiso y no bloquea el mínimo.
          // Dueño: es un error grave de permisos, debe fallar visible.
          if (r.statusCode == 403) {
            if (!_auth.isOwner) {
              AppLog.aviso('sync', 'pull_tabla_sin_permiso',
                  d: '$tabla http=403');
              marcaSinPermiso = true;
              await _db.setMeta('wm_${tabla}_sin_permiso', '1');
              // 1.32 (F-8): contador de pasadas sin permiso.
              final ciclosSin = (int.tryParse(await _db.getMeta(
                          'wm_${tabla}_sin_permiso_ciclos') ??
                      '0') ??
                  0);
              await _db.setMeta('wm_${tabla}_sin_permiso_ciclos',
                  '${ciclosSin + 1}');
              break;
            }
            AppLog.error('sync', 'pull_tabla_403_dueno', d: '$tabla');
            throw Exception(
                'bajada $tabla: HTTP 403 (revisar GRANT SELECT en Supabase)');
          }
          // La tabla responde con permiso: limpiar marca de sin_permiso.
          // 1.49 (A1-01·b): solo si estaba puesta.
          if (marcaSinPermiso) {
            marcaSinPermiso = false;
            await _db.setMeta('wm_${tabla}_sin_permiso', '');
            await _db.setMeta('wm_${tabla}_sin_permiso_ciclos', '');
          }
          // Argón (sync adaptativa, paso 4): 429/5xx son fallos
          // de transporte, no "tabla ausente" ni "sin permiso":
          // bajar la escalera a 100 y fallar esta tabla (el
          // bucle sigue con las demás, como antes).
          if (r.statusCode == 429 ||
              (r.statusCode >= 500 && r.statusCode < 600)) {
            escalera.fallo();
            AppLog.error('sync', 'pull_tabla_429_5xx',
                d: '$tabla http=${r.statusCode}');
            throw Exception('bajada $tabla: HTTP ${r.statusCode}');
          }
    if (!esPaginaPullValida(r.statusCode)) {
            // v1.2.9+47 (AppLog): fallo HTTP con fragmento sanitizado.
            final frag = r.body.length > 200
                ? r.body.substring(0, 200)
                : r.body;
            AppLog.error('sync', 'pull_lote_fallo',
                d: '$tabla http=${r.statusCode} '
                    'body=${frag.replaceAll('\n', ' ')}');
            throw Exception(
                'bajada $tabla: HTTP ${r.statusCode}');
          }
          final rows = jsonDecode(r.body) as List;
          // H-03: conteo exacto de la primera página. PostgREST con
          // Prefer: count=exact devuelve Content-Range "a-b/total"
          // (o "*/total"). Solo la primera página vale: su filtro
          // es sync_seq > 0 en tablas que purgan (cursor reseteado),
          // o sea, toda la tabla.
          if (esPrimeraPagina) {
            esPrimeraPagina = false;
            final rango = r.headers['content-range'];
            if (rango != null) {
              final partes = rango.split('/');
              if (partes.length == 2) {
                final total = int.tryParse(partes[1]);
                if (total != null) {
                  totalServidor = total;
                  conteoConfirmado = true;
                }
              }
            }
          }
          // Argón (sync adaptativa, paso 2a): guardar la fecha del
          // servidor de esta página para el cierre del pull.
          final dateHdrPagina = r.headers['date'];
          if (dateHdrPagina != null) ultimoDateHdr = dateHdrPagina;
          // Argón (sync adaptativa, paso 4): página exitosa →
          // alimentar la escalera (bytes + latencia ya medidos).
          // Panel 1.15 (Terra MEDIO, S1): medir BYTES reales, no
          // caracteres: con no-ASCII, r.body.length subestima y
          // la escalera sube más lento de lo debido.
          escalera.exito(r.bodyBytes.length, latencia);
          // v1.2.9+47 (AppLog): lote OK.
          AppLog.info('sync', 'pull_lote_ok',
              d: '$tabla filas=${rows.length}');
          if (rows.isEmpty) {
            // H-03: página vacía = la tabla se recorrió entera.
            // Es la única salida que acredita una pasada completa.
            pasadaCompleta = true;
            finTabla = true;
            break;
          }
          // 1.32 (O2F2S, M1): página con filas del diario.
          paginasTabla++;
          // v1.2.7 (Paso 1 Gemini): commit atómico por página.
          // Se preparan las filas primero (sin escribir), luego en una sola
          // transacción se hace batch insert + actualización del watermark.
          // Si la página falla, no se avanza el cursor y se reintenta limpio.
          final opsPagina = <Map<String, dynamic>>[];
          // 1.39 (fluidez F-G4): filas EQUIVALENTES de la
          // página (eco canónico: difieren como texto, no en
          // valores). No se reescriben, pero su sync_seq se
          // repone DENTRO del commit de esta página — en la
          // ruta de lote nadie escribía el seq por fila, y
          // sin reponerlo una fila optimista nacida con seq 0
          // quedaría invisible para el manifiesto y las
          // purgas para siempre.
          final equivalentesPagina = <Map<String, dynamic>>[];
          var paginaMax = pageWm;
          // S3 (panel 1.15, decisión A de Jc): menor seq de la
          // página que quedó SIN verificar (fallo en la 1ª o 2ª
          // pasada). El marcador se topa a ese valor menos 1
          // antes del commit (ver topePaginaSeguro).
          int? minSinVerificar;
          // Argón (sync adaptativa, paso 2b): primera pasada sin
          // tocar la BD: preparar todas las filas de la página.
          // La verificación contra el espejo va en la segunda
          // pasada, en una sola consulta (ver abajo).
          final prepsPagina = <Map<String, dynamic>>[];
          for (final row in rows) {
            vistas++;
            // S3: el seq se iza fuera del try porque el catch no
            // puede ver variables declaradas dentro de él; sin
            // esto, una fila que fallara aquí no toparía el
            // marcador y quedaría saltada (ver topePaginaSeguro).
            var seqEnCurso = 0;
            try {
              final m = Map<String, dynamic>.from(row as Map);
              // 1.28 (M1-A9/R3M1-F3): seq tolerante — con el
              // cast duro, una deriva sistemática del tipo
              // dejaba la tabla sin completar NUNCA una pasada
              // (cada fila lanzaba y la página se re-pedía
              // para siempre).
              final seq = enteroTolerante(m['sync_seq']) ?? 0;
              seqEnCurso = seq;
              final prep = _prepararFilaMirror(tabla, m);
              // H-01 (1.19): la llave de purga sale del conversor,
              // no de la columna cruda: en permisos_bandeja la PK
              // es telegram_id, en guia_equipos equipo_id, en
              // entregas op_uuid y en bonos bono_uuid. Con m['id']
              // crudo el conjunto quedaba vacío y la purga borraba
              // el 100% de la tabla local recién descargada.
              if (recolectarPurga && prep != null) {
                idsPurga.add(prep['id'] as Object);
              }
              if (prep != null) {
                prepsPagina.add({
                  'id': prep['id'],
                  'dataJson': prep['dataJson'],
                  'seq': seq,
                  'esTexto': prep['esTexto'],
                });
              } else {
                // Panel Terra #4: una fila que no se pudo preparar
                // NO es "sin cambios": su contraparte local no está
                // en idsPurga y la purga la borraría. Se cuenta como
                // fallida y se topa el marcador (igual que en el
                // catch): el watermark no la salta y la purga de
                // esta tabla queda bloqueada en el cierre.
                fallidas++;
                fallidasTabla++;
                // 1.23 (Argón Pull H-03): una fila con seq <= 0
                // (nulo/corrupto) no puede topar el marcador,
                // pero su fallo SÍ marca la tabla sin verificar:
                // sin esto, la pasada se cerraba como completa y
                // la tabla podía purgar/saltar con una fila rota.
                if (seqEnCurso <= 0) tablaConSinVerificar = true;
                final minActual = minSinVerificar;
                if (seqEnCurso > 0 &&
                    (minActual == null || seqEnCurso < minActual)) {
                  minSinVerificar = seqEnCurso;
                }
              }
            } catch (_) {
              fallidas++;
              fallidasTabla++;
              if (seqEnCurso <= 0) tablaConSinVerificar = true;
              // S3: la fila que falló en la 1ª pasada también
              // topa el marcador (si otra posterior avanzara,
              // la saltaría para siempre).
              final minActual = minSinVerificar;
              if (seqEnCurso > 0 &&
                  (minActual == null || seqEnCurso < minActual)) {
                minSinVerificar = seqEnCurso;
              }
            }
          }
          // Argón (sync adaptativa, paso 2b): segunda pasada. UNA
          // consulta para toda la página (antes era una por fila).
          // Sin escrituras entre ambas pasadas, el resultado es
          // idéntico al de las llamadas sueltas. Si el lote falla,
          // se cae a las llamadas sueltas de siempre (misma
          // semántica de fallos por fila).
          Map<Object, Map<String, dynamic>> verifs;
          try {
            verifs = await _db.verificarCambiosMirror(tabla, prepsPagina);
          } catch (_) {
            verifs = {};
            for (final p in prepsPagina) {
              try {
                verifs[p['id'] as Object] =
                    await _db.verificarCambioMirror(
                        tabla, p['id'], p['dataJson']);
              } catch (_) {
                fallidas++;
                // 1.23 (Argón Pull H-03): este catch olvidaba
                // fallidasTabla — la fila quedaba sin verificar
                // pero la purga de la tabla no se bloqueaba.
                fallidasTabla++;
                if ((p['seq'] as int) <= 0) {
                  tablaConSinVerificar = true;
                }
              }
            }
          }
          // 1.39 (G-B-06): recálculo por página de la
          // guarda F-18 para la tabla en curso. El cálculo
          // inicial de la bajada es una foto de la
          // apertura: una op encolada DURANTE una bajada
          // larga (el usuario sigue trabajando con la app
          // abierta) no existía en esa foto y su reflejo
          // quedaba pisado por esta misma página al
          // comitear. Recalcular justo antes de fusionar
          // la página la mete en la guarda; si el
          // recálculo falla, manda el mapa anterior (la
          // guarda nunca rompe la bajada).
          if (tabla == 'clientes') {
            try {
              vivasClientesF18 =
                  await _db.clientesOpsVivasPorTipo();
            } catch (_) {}
          } else if (tabla == 'pagos') {
            try {
              vivasPagosF18 = await _db.pagosOpsVivasPorTipo();
            } catch (_) {}
          }
          var aplicadasPagina = 0;
          for (final p in prepsPagina) {
            final verif = verifs[p['id'] as Object];
            if (verif == null) {
              // S3: fila sin verificar (el lote y la suelta
              // fallaron) → topa el marcador, como en la 1ª
              // pasada. Sin esto, la fila posterior que sí se
              // verificó avanzaba paginaMax y la saltaba.
              final seqP = p['seq'] as int;
              // 1.23 (Argón Pull H-03): seq <= 0 sin verificar
              // también marca la tabla (no puede topar, pero
              // tampoco puede cerrar como completa).
              if (seqP <= 0) tablaConSinVerificar = true;
              final minActual = minSinVerificar;
              if (seqP > 0 &&
                  (minActual == null || seqP < minActual)) {
                minSinVerificar = seqP;
              }
              continue;
            }
            // La secuencia solo avanza para filas con verificación
            // (una fila cuya verificación falló no avanza, igual
            // que antes cuando el await lanzaba dentro del try).
            final seqP = p['seq'] as int;
            if (seqP > paginaMax) paginaMax = seqP;
            if (seqP > tablaMax) tablaMax = seqP;
            // v1.2.5 (D20): cuenta aplicadas vs sin cambios de verdad.
            // v1.2.7 fix Gemini: capturar oldFoto ANTES del batch.
            if (verif['cambio'] as bool) {
              // 1.32 (O2F2S, F-18): con op viva de la
              // entidad, la fila del servidor se fusiona
              // con las llaves optimistas locales antes de
              // entrar a la página (no se pisan).
              var dataJsonFila = p['dataJson'] as String;
              if (tabla == 'clientes' && vivasClientesF18.isNotEmpty) {
                dataJsonFila = await _fusionarOptimistaF18(
                    tabla, p['id'], dataJsonFila, vivasClientesF18);
              } else if (tabla == 'pagos' &&
                  vivasPagosF18.isNotEmpty) {
                dataJsonFila = await _fusionarOptimistaF18(
                    tabla, p['id'], dataJsonFila, vivasPagosF18);
              }
              opsPagina.add({
                'id': p['id'],
                'dataJson': dataJsonFila,
                'seq': seqP,
                'esTexto': p['esTexto'],
                'oldFoto': verif['oldFoto'],
              });
              // 1.48 (F1C-28): el conteo va a la página y solo
              // se vuelca a aplicadas/detalle TRAS el commit de
              // la transacción de página — antes se contaba en
              // el bucle de fusión y una transacción fallida
              // dejaba filas «bajadas» que nunca entraron (y se
              // contaban otra vez al ciclo siguiente).
              aplicadasPagina++;
            } else {
              sinCambios++;
              // 1.39 (fluidez F-G4): la fila equivalente
              // cuenta como sin_cambio (su métrica en
              // sync_corrida_tablas) y NO pasa por la fusión
              // F-18 — equivalencia significa que las llaves
              // que F-18 protege ya coinciden en valor — pero
              // su sync_seq se repone en el commit de abajo.
              if (verif['equivalente'] == true) {
                equivalentesPagina.add({'id': p['id'], 'seq': seqP});
              }
            }
          }
          // S3 (decisión A de Jc): topar el marcador al último
          // renglón bueno seguido ANTES del commit, porque el
          // commit guarda paginaMax como wm de la página. La
          // tabla queda marcada incompleta para el cierre (sin
          // purga ni salto a serverSeq, ver abajo).
          if (minSinVerificar != null) {
            tablaConSinVerificar = true;
            // Yunque B (YB-SYNC-02): el mínimo de la pasada
            // entera, para el rastro persistente del cierre.
            final minT = minSinVerificarTabla;
            if (minT == null || minSinVerificar < minT) {
              minSinVerificarTabla = minSinVerificar;
            }
            paginaMax = topePaginaSeguro(paginaMax, pageWm, minSinVerificar);
          }
          // Commit atómico: filas + watermark de la página juntos.
          if (opsPagina.isNotEmpty ||
              equivalentesPagina.isNotEmpty ||
              paginaMax > pageWm) {
            final d = await _db.db;
            await d.transaction((txn) async {
              final batch = txn.batch();
              for (final op in opsPagina) {
                if (tabla == 'suplementos') {
                  // v1.3.1 (B2): preservar ultimo_precio local en el pull.
                  // INSERT OR REPLACE borraría la columna; usar UPSERT.
                  // v1.4.6 (v35): poblar también la columna moneda
                  // desde el JSON (fallback 'CUP' si no la trae).
                  var monedaOp = 'CUP';
                  try {
                    monedaOp = LocalDb.monedaDe(
                        jsonDecode(op['dataJson'] as String)
                            as Map<String, dynamic>);
                  } catch (_) {}
                  batch.rawInsert(LocalDb.sqlUpsertSuplementoPull,
                      [op['id'], op['dataJson'], op['seq'], monedaOp]);
                } else {
                  // v1.3.4 (ítem 2): para 'pagos' incluye las 4 columnas
                  // indexadas extraídas del JSON (LocalDb.filaParaBatchMirror);
                  // el resto de las tablas queda igual que antes.
                  batch.insert(
                      tabla,
                      LocalDb.filaParaBatchMirror(tabla, op['id'] as Object,
                          op['dataJson'] as String, op['seq'] as int),
                      conflictAlgorithm: ConflictAlgorithm.replace);
                }
              }
              // noResult: true evita instanciar objetos en memoria (Gemini).
              await batch.commit(noResult: true);
              // 1.39 (fluidez F-G4): reposición del sync_seq
              // de las filas equivalentes, en ESTE commit de
              // página (ni antes ni en otra pasada: la fila y
              // la marca avanzan juntas). La guarda
              // `sync_seq < ?` hace la reposición monótona:
              // jamás retrocede un seq ya confirmado.
              for (final eq in equivalentesPagina) {
                await txn.rawUpdate(
                    'UPDATE $tabla SET sync_seq = ? '
                    'WHERE id = ? AND sync_seq < ?',
                    [eq['seq'], eq['id'], eq['seq']]);
              }
              // 1.39 (Argón M4B-04): la página reescribió el
              // espejo: el memo de conteo legible de la tabla
              // queda invalidado.
              LocalDb.invalidarMemoConteoLegible(tabla);
              // v1.2.7 fix Gemini: usar insert con replace, no update.
              // update asume que la fila existe; en instalación nueva o
              // tabla nueva, no afectaría filas y el watermark se perdería.
              // v1.2.9+36 (hotfix): columnas correctas k/v (era clave/valor,
              // lo que hacía fallar la transacción y el pull no guardaba nada).
              await txn.insert(
                'meta',
                {'k': 'wm_$tabla', 'v': '$paginaMax'},
                conflictAlgorithm: ConflictAlgorithm.replace,
              );
              // 1.28 (M1-A3/R2M1-F9): el FTS de clientes se
              // actualiza DENTRO de la transacción de la
              // página. Antes iba después del commit: si la
              // app moría entre ambos, el espejo quedaba con
              // el nombre nuevo y el índice con el viejo (y la
              // sonda de IDs no lo veía; ahora la sonda
              // también compara contenido, como segunda red).
              // 1.32 (fluidez, Paso 0 G2b): el mantenimiento va
              // EN BLOQUE por página (LocalDb.
              // actualizarFtsClientesBloque), no fila a fila:
              // el bucle medía 1.880,9 ms al poblar el padrón
              // de 2.225 clientes.
              if (tabla == 'clientes') {
                await _db.actualizarFtsClientesBloque([
                  for (final op in opsPagina)
                    (
                      id: op['id'] as int,
                      dataJson: op['dataJson'] as String,
                      oldFoto: op['oldFoto'] as String?,
                    ),
                ], txn: txn);
              }
            });
            for (final op in opsPagina) {
              // v1.3.3: invalidar caché si cambió la foto del suplemento
              // (el pull no pasa por upsertMirror, usa el batch directo).
              if (tabla == 'suplementos') {
                final oldFoto = op['oldFoto'] as String?;
                if (oldFoto != null && oldFoto.isNotEmpty) {
                  try {
                    final nuevo = (jsonDecode(op['dataJson'] as String)
                            as Map<String, dynamic>)['foto_storage']
                        as String?;
                    if (oldFoto != nuevo) {
                      // 1.33: invalidación segura entre
                      // variantes (mismo criterio que clientes).
                      await FotoCache.instance
                          .invalidarCambioFoto(oldFoto, nuevo);
                    }
                  } catch (_) {}
                }
              }
            }
            // 1.32 (H-NULL-3): la página ya quedó aplicada; si
            // alguna fila entró con sus columnas dedicadas en
            // NULL por fallo de extracción, el contador se
            // vuelca a app_log (antes el fallo era invisible).
            await _db.registrarAnomaliasExtraccionBatch();
          }
          // 1.48 (F1C-28): commit hecho — ahora sí cuentan.
          if (aplicadasPagina > 0) {
            aplicadas += aplicadasPagina;
            for (var iC = 0; iC < aplicadasPagina; iC++) {
              contarEnDetallePull(porTabla, tabla);
            }
          }
          // 1.32 (O2F2S, M1): progreso en vivo del diario —
          // la página ya comiteó (tabla/página en curso).
          if (_diarioCorridaId != null) {
            _diarioProgreso(tabla, paginasTabla);
          }
          // 1.45 (Avisos P-1): la página YA comiteó — las
          // filas con cambio alimentan el acumulador con su
          // prueba de pre-existencia (existia, E-5b). Se lee
          // la fila CRUDA del servidor (prepsPagina), no la
          // fusionada F-18: el autor es un hecho del servidor.
          if (avisosActivo &&
              tablasVigiladasAvisos.contains(tabla) &&
              avisosMiTid != null) {
            final nuevas = <({
              Object id,
              Map<String, dynamic> fila,
              bool existia
            })>[];
            for (final p in prepsPagina) {
              final verif = verifs[p['id'] as Object];
              if (verif == null || verif['cambio'] != true) continue;
              try {
                nuevas.add((
                  id: p['id'] as Object,
                  fila: jsonDecode(p['dataJson'] as String)
                      as Map<String, dynamic>,
                  existia: verif['existia'] == true,
                ));
              } catch (_) {}
            }
            if (nuevas.isNotEmpty) {
              avisosTocados.addAll(await AvisosActividad.instance
                  .registrarFilas(tabla, nuevas, miTid: avisosMiTid));
            }
          }
          // S3: si el tope impidió avanzar (la fila sin verificar
          // sigue siendo la primera pendiente), no re-pedir la
          // misma página en este ciclo: el próximo ciclo reintenta
          // desde el tope. Sin esto, una fila que falla siempre
          // dejaría el pull girando sobre la misma página llena.
          // Costo conocido de la opción A: mientras el fallo no se
          // resuelve, las páginas posteriores a la fila esperan
          // (el pull vuelve, la app funciona, y los fallos
          // pasajeros se recuperan en el ciclo siguiente).
          if (paginaMax <= pageWm) {
            // Panel Terra #8: página que no avanzó el cursor =
            // pasada estancada. Se aborta la tabla sin purgar
            // (pasadaCompleta queda false) y se registra.
            AppLog.info('sync', 'pull_estancado',
                d: '$tabla pageWm=$pageWm paginaMax=$paginaMax');
            break;
          }
          // H-03: en tablas que purgan NO se corta por página corta:
          // una página corta no prueba el final (el servidor podría
          // haber topado en silencio). Se sigue hasta la página
          // vacía, que es la prueba real. En el resto de tablas se
          // mantiene el corte actual (una petición menos por tabla).
          // 1.28 (M1-A8): la página corta marca fin de tabla
          // para el salto del watermark (no para la purga).
          if (rows.length < kPisoPagina && !recolectarPurga) {
            finTabla = true;
            break;
          }
          pageWm = paginaMax;
        }
      } catch (e) {
        // 404/400 ya se manejan con break arriba (tabla no existe).
        // Otro error: el cursor de esta tabla no avanza y reintenta en
        // el próximo ciclo; las demás tablas no se bloquean.
        // v1.2.7: el watermark ya se actualiza por página dentro de la
        // transacción atómica, no hace falta actualización final.
        // v1.2.9+47 (AppLog): fallo por tabla.
        AppLog.error(
            'sync', 'pull_tabla_fallo', d: '$tabla error=$e');
        erroresTablas.add('$tabla: $e');
        // v1.3.1 (Argón pull): guardar el error por tabla para el
        // diagnóstico (el last_pull_error global se pierde).
        final errTxt = '$e';
        await _db.setMeta('wm_err_$tabla',
            errTxt.length > 200 ? errTxt.substring(0, 200) : errTxt);
      }
      // 1.31: el desenlace de ESTA tabla alimenta el
      // cortacircuitos del arranque (sin error registrado =
      // el servidor respondió, la racha se reinicia; con
      // error = la llamada murió sin respuesta útil).
      if (corte != null) {
        corte.registrarTransporte(
            !erroresTablas.any((e) => e.startsWith('$tabla:')));
      }
      // 1.45 (Avisos P-1, E-5e): semilla POR TABLA — solo
      // tras una pasada completa y sin errores de ESTA tabla
      // (con ella, el espejo refleja la tabla entera y lo que
      // llegue después es genuinamente nuevo).
      if (tablasVigiladasAvisos.contains(tabla) &&
          pasadaCompleta &&
          fallidasTabla == 0 &&
          !tablaConSinVerificar &&
          !erroresTablas.any((e) => e.startsWith('$tabla:'))) {
        try {
          await AvisosActividad.instance.plantarSemilla(tabla);
        } catch (_) {}
      }
      // Yunque B (YB-SYNC-02): si la pasada dejó filas sin
      // verificar, el atasco se PERSISTE (menor sync_seq
      // fallido + cuántas filas): hasta hoy vivía solo en la
      // variable en memoria y la tabla quedaba clavada sin
      // nombre en ningún panel (la Salud la pintaba ámbar,
      // como un atraso cualquiera). Con pasada limpia el
      // rastro se borra: el atasco se curó solo.
      if (tablaConSinVerificar) {
        tablasSinVerificar.add(tabla);
        await _db.setMeta('wm_sinverificar_$tabla',
            'seq=${minSinVerificarTabla ?? ''} filas=$fallidasTabla');
        AppLog.error('sync', 'pull_sin_verificar',
            d: '$tabla seq=${minSinVerificarTabla ?? '-'} '
                'filas=$fallidasTabla');
      } else if (!erroresTablas.any((e) => e.startsWith('$tabla:'))) {
        await _db.setMeta('wm_sinverificar_$tabla', '');
      }
      // FIX (Gemini auditoría funcional BUG 3): si la tabla se descargó
      // sin errores, sincronizar su watermark con serverSeq. Evita que
      // getWatermarkMinimo() devuelva un cursor viejo de una tabla
      // inactiva y cause "Sincronización incompleta" eterno.
      // v1.3.1 (Argón pull r2): NO forzar si la tabla quedó marcada como
      // ausente o sin_permiso (el break no lanza excepción, así que no
      // está en erroresTablas). Si se forzara, al recuperar el permiso
      // o crearse la tabla el teléfono no descargaría el historial.
      // S3: tampoco si la pasada quedó incompleta (filas sin
      // verificar): la purga asumiría un conjunto completo y el
      // salto a serverSeq desharía el tope del marcador en el
      // mismo ciclo. La tabla reintenta desde el tope en el
      // próximo ciclo.
      // 1.49 (A1-01·b): el estado mantenido durante la pasada
      // (antes se releían ambas metas aquí).
      final ausente = marcaAusente;
      final sinPermiso = marcaSinPermiso;
      if (serverSeq != null &&
          !ausente &&
          !sinPermiso &&
          !tablaConSinVerificar &&
          !erroresTablas.any((e) => e.startsWith('$tabla:'))) {
        // v1.3.1 (Argón pull): la tabla completó sin errores: limpiar
        // su error guardado.
        await _db.setMeta('wm_err_$tabla', '');
        // v1.13.0 (G4, Fase D): la bandera forzar_redescarga_<tabla>
        // YA NO se consume aquí (antes se borraba antes de validar
        // la purga: si la purga se omitía, la re-descarga forzada
        // se perdía para siempre). Se consume DESPUÉS del bloque
        // de purga de abajo, solo si la purga validó (o si la tabla
        // no purga). Si la purga se omite, la bandera sobrevive
        // para el próximo ciclo.
        // v1.4.4: purga por reconciliación de esta tabla. Solo con
        // la pasada completa y sin errores (este bloque) y con las
        // revalidaciones del panel: (a) la cola de ops sigue vacía
        // AHORA (pudo aparecer una op durante la descarga); (b) el
        // server_seq no cambió durante la pasada (la foto del
        // servidor es la misma de principio a fin); (c) no se purga
        // contra un conjunto vacío en las tablas troncales
        // (clientes/pagos/suplementos nunca están vacías en
        // producción: un 200 [] ahí es lectura rota, no verdad).
        // Si algo no se cumple, la marca queda y se reintenta en
        // el próximo ciclo.
        // v1.13.0 (G4): la bandera forzar_redescarga_<tabla> se
        // consume solo si la purga validó (o la tabla no purga).
        var purgaValidada = true;
        if (tablasPurga.contains(tabla)) {
          // 1.50 (A1-02·b): las puertas LOCALES baratas van
          // ANTES del GET de re-confirmación: sin ops
          // pendientes y sin filas fallidas de esta tabla.
          // Antes se pagaba el RTT de sync_estado por tabla
          // purgable aunque una puerta local ya vetara la
          // purga. La re-confirmación (la guarda deliberada
          // de la foto estable) no cambia: solo se alcanza
          // cuando lo local ya dejó pasar.
          final filasLocales = await _db.contar(tabla);
          var viable = await _db.countPendingOps() == 0 &&
              fallidasTabla == 0;
          if (viable) {
            try {
              final r2 = await _getAuth(Uri.parse(
                  '$_base/rest/v1/sync_estado?id=eq.1'
                  '&select=server_seq'));
              if (r2.statusCode == 200) {
                final rows2 = jsonDecode(r2.body) as List;
                // 1.28 (M1-A9): cast tolerante también aquí.
                final ss2 = rows2.isNotEmpty
                    ? enteroTolerante(rows2.first['server_seq'])
                    : null;
                // H-03: ss2 null invalida explícitamente. serverSeq
                // ya viene garantizado no null por el bloque exterior
                // (la purga solo se intenta si hay serverSeq).
                if (ss2 == null || ss2 != serverSeq) {
                  viable = false;
                }
              } else {
                viable = false;
              }
            } catch (_) {
              viable = false;
            }
          }
          // Panel Terra #4: la puerta de fallidas ya se
          // aplicó arriba, antes del GET (A1-02·b).
          purgaValidada = purgaPermitida(
                viable: viable,
                pasadaCompleta: pasadaCompleta,
                idsVistos: idsPurga.length,
                filasLocales: filasLocales,
                conteoConfirmado: conteoConfirmado,
                totalServidor: totalServidor,
                esTroncal: tablasTroncales.contains(tabla),
              ) &&
              // H-08: la guarda anti-espejo-vacío manda aunque
              // todo lo demás valide (ver purgaVacioProhibidaH08).
              !purgaVacioProhibidaH08(
                tabla: tabla,
                idsVistos: idsPurga.length,
                filasLocales: filasLocales,
              );
          if (purgaValidada) {
            // 1.32 (F-22, ampliación de síntesis): la puerta
            // solo autoriza una purga mayoritaria con el
            // conteo del servidor CONFIRMADO e igual a los
            // ids vistos — ese es el flag explícito que la
            // primitiva exige para pasar su umbral relativo.
            final borradas = await _db.purgarMirrorAusentes(
                tabla, idsPurga,
                permitirMayoriaConfirmada: conteoConfirmado &&
                    totalServidor == idsPurga.length);
            if (borradas.isNotEmpty) {
              AppLog.info('sync', 'purga_reconciliacion',
                  d: '$tabla borradas=${borradas.length}');
            }
            // YS-7: la primitiva pudo abortar por intersección
            // sospechosa (lo registra en meta porque localdb
            // no escribe en bitácora); se traslada aquí y se
            // limpia.
            final sospechosa = await _db
                .getMeta('purga_interseccion_sospechosa_$tabla');
            if (sospechosa != null && sospechosa.isNotEmpty) {
              AppLog.aviso('sync', 'purga_interseccion_sospechosa',
                  d: '$tabla $sospechosa');
              await _db.setMeta(
                  'purga_interseccion_sospechosa_$tabla', '');
            }
            // F-22 (ampliación): mismo traslado para el
            // aborto por umbral relativo de la primitiva.
            final umbral = await _db
                .getMeta('purga_umbral_relativo_$tabla');
            if (umbral != null && umbral.isNotEmpty) {
              AppLog.aviso('sync', 'purga_umbral_relativo',
                  d: '$tabla $umbral');
              await _db.setMeta('purga_umbral_relativo_$tabla', '');
            }
            await _db.setMeta('purga_v144_$tabla', '');
          } else {
            AppLog.aviso('sync', 'purga_omitida',
                d: '$tabla viable=$viable completa=$pasadaCompleta '
                    'conteo=$conteoConfirmado/$totalServidor '
                    'vistos=${idsPurga.length} locales=$filasLocales');
          }
        }
        // 1.14 (Fix 3): la bandera solo se consume si la purga
        // validó o si la tabla no purga. Si la tabla purga pero su
        // purga ni corrió (la cola no estaba limpia al arrancar el
        // pull y por eso no entró en tablasPurga), la bandera
        // SOBREVIVE: consumirla aquí perdía la re-descarga forzada
        // y el fantasma (caso 196) quedaba para siempre hasta otro
        // toque manual de Reparar.
        if (banderaRedescargaSeConsume(
          esPurgable: tablasPurgables.contains(tabla),
          fueReseteada: tablasReseteadas.contains(tabla),
          entroEnPurga: tablasPurga.contains(tabla),
          purgaValidada: purgaValidada,
          // 1.28 (M1-A2/C-R2M1-H2): la pasada de esta tabla
          // fue completa (página vacía, H-03) y sin errores
          // (este bloque solo corre en ese caso): la
          // re-descarga forzada se aplicó.
          redescargaCompleta: pasadaCompleta,
        )) {
          await _db.setMeta('forzar_redescarga_$tabla', '');
        }
        final wmActual = await _db.getWatermarkTabla(tabla);
        // 1.28 (M1-A8/R1M1-H1): el destino del salto se topa
        // al máximo realmente descargado si la pasada no
        // llegó al fin de la tabla (topeSaltoWatermark).
        final destinoSalto = topeSaltoWatermark(
          finTabla: finTabla,
          serverSeq: serverSeq,
          tablaMax: tablaMax,
          wmActual: wmActual,
        );
        if (wmActual < destinoSalto) {
          // v1.3.1 (Argón pull): NO forzar el watermark si la tabla es
          // troncal, el cursor estaba en 0 y el servidor devolvió 0
          // filas. En producción esas tablas nunca están vacías:
          // forzar aquí escondería un RLS roto que devuelve 200 con
          // [] y se perdería el historial al corregirlo.
          // 1.23 (Argón Pull H-02): la condición ya no exige que la
          // tabla local esté vacía — el conteo se evaluaba DESPUÉS
          // de la purga y bastaba 1 fila optimista superviviente
          // para saltar el cursor a serverSeq con tablaMax == 0,
          // dejando el espejo ciego para siempre. Si se pidió la
          // tabla troncal desde 0 y no bajó ni una fila, el cursor
          // no avanza, haya lo que haya en local.
          var forzar = true;
          if (cursor == 0 &&
              tablaMax == 0 &&
              tablasTroncales.contains(tabla)) {
            // H-BANCO-138-1 (banco 1.38): la guarda H-02 solo
            // tiene sentido con la vista COMPLETA (admin): ahí
            // una troncal vacía sí es señal de RLS degradado.
            // La vista del entrenador es parcial POR DISEÑO
            // (RLS: pagos_diarios y ventas_suplementos solo
            // traen lo suyo) y puede estar legítimamente vacía:
            // congelar el cursor ahí dejaba el watermark mínimo
            // en 0 y la bajada sin sellar PARA SIEMPRE en toda
            // instalación fresca de entrenador (el banco lo
            // cazó: «Sin confirmar» + «descarga incompleta» en
            // cada ciclo, sin tabla nombrada). Con vista de rol
            // el salto procede: lo que el rol gane después nace
            // con sync_seq nuevo, y el manifiesto diario caza
            // cualquier divergencia de conteo con re-descarga.
            if (_esAdminSeguro) {
              forzar = false;
              // SIN marca wm_sinverificar a propósito: el
              // veredicto de pull() (1.33, §7.5) lee el atasco
              // persistido, y esta congelación nació invisible
              // a ese veredicto — marcarla convertiría en
              // «bajada incompleta» de pull() un escenario que
              // el contrato adjudicado da por limpio (lo cazó
              // fix_sync133_coherencia_test al primer intento).
              // El nombre de la tabla congelada ya lo da
              // tablaMasAtrasada (es la que realiza el mínimo).
              AppLog.aviso('sync', 'pull_wm_no_forzado',
                  d: '$tabla cursor=0 servidor=0');
            } else {
              AppLog.info('sync', 'pull_wm_vacio_legitimo_rol',
                  d: '$tabla cursor=0 servidor=0 (vista de rol)');
            }
          } else if (cursor == 0 && tablaMax == 0) {
            // 1.32 (O2F2S, adjudicación F-7, de R1#10B): la
            // guarda se EXTIENDE fuera de las troncales —
            // una pasada COMPLETA desde 0 (reset por
            // manifiesto/divergencia o primera bajada) que
            // no vio NI UNA fila mientras el espejo local
            // SÍ tiene filas no es «la tabla está vacía»:
            // es un 200 [] sospechoso (RLS degradado con JWT
            // válido). El watermark NO salta a serverSeq (el
            // rango oculto se perdería para siempre) y la
            // tabla queda «sin verificar» en la corrida.
            // Las pasadas DELTA normales no entran aquí (su
            // cursor no es 0): una tabla tranquila devuelve
            // [] legítimamente y su avance por salto es el
            // mecanismo sano de siempre.
            final localesF7 = await _db.contar(tabla);
            if (localesF7 > 0) {
              forzar = false;
              tablaConSinVerificar = true;
              tablasSinVerificar.add(tabla);
              // La persistencia de la marca (bloque YB-SYNC-02
              // de arriba) ya corrió en ESTA pasada: la rama
              // F-7 nace en el bloque del salto, DESPUÉS de
              // ella, así que escribe la meta aquí mismo — si
              // no, la bandera solo viviría en el diario y la
              // Salud jamás vería el atasco.
              await _db.setMeta('wm_sinverificar_$tabla',
                  'pasada completa vacía con $localesF7 '
                  'filas locales (F-7)');
              AppLog.aviso('sync', 'pull_wm_salto_bloqueado_f7',
                  d: '$tabla locales=$localesF7 servidor=0');
            }
          }
          if (forzar && !tablasSecuenciaPropia.contains(tabla)) {
            // 1.28 (M1-A8): se escribe el DESTINO topado, no
            // el serverSeq crudo.
            await _db.setWatermarkTabla(tabla, destinoSalto);
            // v1.2.9+47 (AppLog): watermark persistido.
            AppLog.info('sync', 'pull_wm_guardado',
                d: '$tabla $wmActual->$destinoSalto');
          } else if (tablasSecuenciaPropia.contains(tabla)) {
            // H-02: sin salto. El wm de estas tablas avanza solo
            // por página (al máximo seq propio de la tabla); saltar
            // a serverSeq las congelaría para siempre.
            AppLog.info('sync', 'pull_wm_sin_salto',
                d: '$tabla secuencia propia, wm queda $wmActual');
          }
        }
      }
      // 1.36 (136-917): la pasada con filas fallidas queda
      // registrada para el cierre de sellos (ver la
      // declaración de tablasConFallidas).
      if (fallidasTabla > 0) tablasConFallidas.add(tabla);
      // 1.32 (O2F2S, M1): la tabla entra al diario con los
      // deltas de ESTA pasada (la acumulación entre intentos
      // de la misma corrida la hace el cierre, vía
      // volcarTablas). Ausente/sin permiso salen de las marcas
      // que la propia pasada dejó.
      if (_diarioCorridaId != null) {
        final estadoErrTabla =
            erroresTablas.any((e) => e.startsWith('$tabla:'));
        final acum = _diarioTablas.putIfAbsent(
            tabla, () => AcumTablaDiario());
        acum.recibidas += vistas - dVistasIni;
        acum.aplicadas += aplicadas - dAplicadasIni;
        acum.sinCambio += sinCambios - dSinCambiosIni;
        acum.fallidas += fallidasTabla;
        acum.paginas += paginasTabla;
        acum.wmAntes ??= cursor;
        acum.wmDespues = await _db.getWatermarkTabla(tabla);
        final ausenteD = await _db.getMeta('wm_${tabla}_ausente') == '1';
        final sinPermisoD =
            await _db.getMeta('wm_${tabla}_sin_permiso') == '1';
        acum.estado = (estadoErrTabla || acum.fallidas > 0)
            ? EstadoTablaDiario.fallida
            : tablaConSinVerificar
                ? EstadoTablaDiario.sinVerificar
                : (ausenteD || sinPermisoD)
                    ? EstadoTablaDiario.ausente
                    : (acum.aplicadas == 0 && acum.sinCambio == 0)
                        ? EstadoTablaDiario.sinCambios
                        : EstadoTablaDiario.ok;
      }
      // v1.2.9+47 (AppLog): tabla completa.
      AppLog.info('sync', 'pull_tabla_fin', d: tabla);
    }
    // 1.32 (O2F2S, M1): tumbas aplicadas en esta pasada, por
    // tabla destino (se vuelcan al diario al final, M1-A6).
    final tumbasPorTabla = <String, int>{};
    // borrados (tombstones)
    // INVARIANTE (auditoría 2026-10-16): los tombstones SIEMPRE se procesan
    // completos, nunca filtrados por categoría. wm_borrados es un cursor
    // global único; si un futuro pull con alcance (soloTablas) lo filtrara,
    // adelantaría el cursor por encima de eliminaciones pendientes de
    // otras categorías y se perderían para siempre (misma clase de bug
    // que el salto a serverSeq corregido en v27).
    if (!silencioso) {
      _emit(SyncPhase.downloading,
          detalle: 'Descargando eliminados…',
          progreso: tablas.length / (tablas.length + 1),
          ligero: true);
    }
    // v1.2.5-rev6: los borrados también llevan cursor propio.
    var cursorBorrados = await _db.getWatermarkTabla('borrados');
    var pageWm = cursorBorrados;
    var borradosMax = cursorBorrados;
    var borradosOk = true;
    // 1.39 (Argón M4A-07): filas de borrado que fallaron en
    // ESTA pasada (el catch por fila las topa y el cursor no
    // las salta: se reintentan solas). El conteo manda sobre
    // la limpieza de wm_err_borrados al cierre: un atasco
    // así era invisible en Salud porque la meta se limpiaba
    // igual y nadie dejaba AppLog.
    var filasBorradoFallidas = 0;
    // H-BANCO-138-1: la PRIMERA página de tumbas se intenta
    // siempre, aunque el corte de la corrida esté agotado.
    // Las tumbas son la cola de seguridad de la bajada (un
    // cliente que el dueño borró debe dejar de ser cobrable)
    // y van ÚLTIMAS en _download: con la red hostil del campo,
    // el cortacircuitos compartido saltaba durante el bucle de
    // tablas y las eliminaciones quedaban sin intentarse ciclo
    // tras ciclo (en el banco: Bajados 0 y el cliente borrado
    // seguía vivo en el Directorio con el servidor convergido).
    // El coste de la exención está acotado: una sola petición
    // por ciclo; las páginas siguientes sí honran el corte.
    var primeraPaginaBorrados = true;
    try {
      while (true) {
        // 1.31: con el corte del arranque agotado, la pasada
        // de borrados tampoco toca la red (la bajada ya se
        // declaró incompleta en el bucle de tablas) — salvo la
        // primera página (H-BANCO-138-1, arriba).
        if (!primeraPaginaBorrados && corte != null && corte.agotado) {
          break;
        }
        primeraPaginaBorrados = false;
        // AP-1: los tombstones comparten la secuencia
        // global y la misma ventana de publicación — la
        // misma cota de la foto confirmada que en el bucle
        // de tablas (una tumba por encima de la foto
        // borraría algo que la foto aún declara vivo; el
        // cursor solo avanza al máximo aplicado, como
        // siempre).
        final r = await _getAuth(Uri.parse('$_base/rest/v1/sync_borrados'
            '?select=entidad,entidad_id,sync_seq'
            '&sync_seq=gt.$pageWm'
            '${serverSeq != null ? '&sync_seq=lte.$serverSeq' : ''}'
            '&order=sync_seq.asc&limit=100'));
        // v1.3.1 (Argón pull): mismo tratamiento que las tablas de datos.
        // SB-04: 400 = error de contrato, no «ausente»: queda
        // registrado y la pasada de borrados se marca fallida
        // (borradosOk=false aguas abajo); 404 sí es ausente.
        if (r.statusCode == 400) {
          AppLog.error('sync', 'pull_borrados_400',
              d: 'borrados http=400 (error de contrato)');
          borradosOk = false;
          // Yunque B (YB-SYNC-04): el 400 de borrados se trata
          // como el de una tabla de datos — deja su wm_err_
          // (el Diagnóstico lo pinta desde ahí: antes salía
          // «OK») y suma a erroresTablas para que _download
          // lance y la corrida NO selle last_pull_ok con las
          // eliminaciones paradas para siempre.
          await _db.setMeta('wm_err_borrados',
              'HTTP 400 (error de contrato en sync_borrados)');
          erroresTablas.add('borrados: HTTP 400 (error de contrato)');
          break;
        }
        if (r.statusCode == 404) {
          await _db.setMeta('wm_borrados_ausente', '1');
          break;
        }
        await _db.setMeta('wm_borrados_ausente', '');
        if (r.statusCode == 403) {
          if (!_auth.isOwner) {
            AppLog.aviso(
                'sync', 'pull_tabla_sin_permiso', d: 'borrados http=403');
            await _db.setMeta('wm_borrados_sin_permiso', '1');
            break;
          }
          throw Exception(
              'bajada borrados: HTTP 403 (revisar GRANT SELECT en Supabase)');
        }
        await _db.setMeta('wm_borrados_sin_permiso', '');
    if (r.statusCode != 200) {
          throw Exception('bajada borrados: HTTP ${r.statusCode}');
        }
        final rows = jsonDecode(r.body) as List;
        final dateHdrBorrados = r.headers['date'];
        if (dateHdrBorrados != null) ultimoDateHdr = dateHdrBorrados;
        if (rows.isEmpty) break;
        // 1.23 (Argón Pull H-06): cada fila va en su propio
        // try/catch con tope de cursor — si una revienta, las
        // demás de la página se procesan y el cursor se topa a
        // (seq de la mala - 1); sin esto, una sola fila mala
        // abortaba la pasada entera y congelaba todas las
        // eliminaciones futuras en cada pull.
        int? minBorradoFallido;
        for (final row in rows) {
          // Panel Pull-S M-01: TODA la decodificación va dentro
          // del try — `row as Map`, Map.from y el parseo de
          // sync_seq también revientan con un payload anómalo
          // (un sync_seq como texto lanzaba ANTES del catch y
          // congelaba la pasada entera, el mismo fallo que el
          // cast de entidad_id). seq se declara fuera para que
          // el catch pueda topar el cursor con ella.
          var seq = 0;
          try {
            final m = Map<String, dynamic>.from(row as Map);
            final rawSeq = m['sync_seq'];
            seq = rawSeq is num
                ? rawSeq.toInt()
                : int.tryParse('${rawSeq ?? ''}') ?? 0;
            // El máximo de la página se anota al DECODIFICAR la
            // fila, no al completar su trabajo: si el trabajo
            // revienta a mitad (p. ej. la constancia local), el
            // tope de después necesita el máximo visto para
            // cortar en (seq fallido - 1); anotarlo al final del
            // cuerpo dejaba el máximo en el cursor y el tope no
            // podía expresarse.
            if (seq > borradosMax) borradosMax = seq;
            final entidad = '${m['entidad'] ?? ''}';
          const mapaEntidades = {
            'clientes': 'clientes',
            'pagos': 'pagos',
            'suplementos': 'suplementos',
            'ventas_suplementos': 'ventas_suplementos',
            // v1.2.1: categorías de suplementos
            'categorias_suplemento': 'categorias_suplemento',
            'categoria_suplemento': 'categorias_suplemento',
            // v1.2.5-rev6: cierres (id TEXT)
            'turnos_cierre': 'turnos_cierre',
            // 1.31 (C-NEW-3, yunque de app): sync.py SÍ
            // emite tombstones note_delete de estas seis
            // entidades y el mapa no las conocía: caían en
            // borrados_entidad_desconocida y la fila
            // fantasma vivía en el espejo hasta el
            // manifiesto. Sus ids son enteros, como el
            // resto de la rama.
            'pagos_diarios': 'pagos_diarios',
            'reservas': 'reservas',
            'servicio_ventas': 'servicio_ventas',
            'servicio_lotes': 'servicio_lotes',
            'servicio_botes': 'servicio_botes',
            'servicio_pomos': 'servicio_pomos',
          };
          final tabla = mapaEntidades[entidad];
          if (tabla == null) {
            // v1.2.5-rev6: entidad desconocida. Antes caía en
            // 'pagos_diarios' por defecto y podía borrar un pago real.
            // Ahora se registra y se avanza sin borrar nada.
            await _db.setMeta('borrados_entidad_desconocida', entidad);
          } else if (tabla == 'turnos_cierre') {
            // 1.39 (Argón M4A-07): borrado condicionado por
            // el seq de la tumba, como GymPedia/Guía.
            await _db.deleteMirrorTexto(tabla, '${m['entidad_id'] ?? ''}',
                seqTumba: seq);
            // v1.3.5 (auditoría 2026-10-16): los borrados también cuentan
            // en porTabla para que el detalle de Bajados refleje un pull
            // que solo trajo eliminaciones (si no, n queda en 0 y la UI
            // muestra "Sin cambios" aunque sí hubo borrados).
            // Argón 2026-10-16: aplicadas++ para que debeActualizarDetallePull(n)
            // no bloquee el guardado de ultimo_pull_detalle en _doPull.
            aplicadas++;
            contarEnDetallePull(porTabla, tabla);
            tumbasPorTabla[tabla] = (tumbasPorTabla[tabla] ?? 0) + 1;
          } else {
            // 1.23 (Argón Pull H-06): parseo defensivo — el id
            // puede llegar como texto desde PostgREST; el cast
            // directo (as int?) lanzaba TypeError y congelaba
            // TODOS los tombstones posteriores en cada ciclo.
            final rawEntidadId = m['entidad_id'];
            final entidadIdBorrado = rawEntidadId is num
                ? rawEntidadId.toInt()
                : int.tryParse('${rawEntidadId ?? ''}') ?? -1;
            // 1.39 (Argón M4A-07): borrado condicionado por
            // el seq de la tumba — una fila recreada tras la
            // tumba (seq mayor) sobrevive, como en
            // GymPedia/Guía.
            await _db.deleteMirror(tabla, entidadIdBorrado,
                seqTumba: seq);
            // v1.12.0 (B4): el tombstone BORRA la fila del espejo, así
            // que sin un registro local sería imposible distinguir
            // «cliente eliminado» de «cliente aún sin bajar». Se deja
            // constancia (fecha en que este teléfono procesó la baja)
            // para que el estado B4 sea exacto en adelante. NO cambia
            // la semántica del borrado: la fila sigue eliminada.
            if (entidad == 'clientes' && entidadIdBorrado >= 0) {
              await _db.registrarClienteEliminadoVisto(entidadIdBorrado);
            }
            // v1.3.5 (auditoría 2026-10-16): ver comentario arriba.
            aplicadas++;
            contarEnDetallePull(porTabla, tabla);
            tumbasPorTabla[tabla] = (tumbasPorTabla[tabla] ?? 0) + 1;
          }
          } catch (e) {
            // 1.39 (Argón M4A-07): el fallo por fila ya no es
            // mudo — queda en bitácora y cuenta para no
            // limpiar wm_err_borrados al cierre del bloque.
            filasBorradoFallidas++;
            AppLog.error('sync', 'pull_borrado_fila_fallo',
                d: 'seq=$seq: $e');
            if (minBorradoFallido == null ||
                seq < minBorradoFallido) {
              minBorradoFallido = seq;
            }
          }
        }
        borradosMax =
            topePaginaSeguro(borradosMax, pageWm, minBorradoFallido);
        // S3 (espejo de la guarda de las tablas de datos; 2ª
        // auditoría 1.23): si el tope impidió avanzar — la primera
        // fila de la página falló — no re-pedir la misma página en
        // este ciclo: el bucle giraría para siempre sobre ella
        // reteniendo el sync_lock y re-descargándola sin pausa.
        // El cursor no avanzó más allá de la fila mala (tope), así
        // que el próximo ciclo la reintenta desde el mismo punto.
        if (borradosMax <= pageWm) {
          AppLog.info('sync', 'pull_estancado',
              d: 'borrados pageWm=$pageWm borradosMax=$borradosMax');
          break;
        }
        if (rows.length < kPisoPagina) break;
        pageWm = borradosMax;
      }
    } catch (e) {
      borradosOk = false;
      erroresTablas.add('borrados: $e');
      // v1.3.1 (Argón pull): error por tabla para el diagnóstico.
      final errTxt = '$e';
      await _db.setMeta('wm_err_borrados',
          errTxt.length > 200 ? errTxt.substring(0, 200) : errTxt);
    }
    // v1.3.1 (Argón pull r2): no avanzar si quedó ausente o sin_permiso
    // (mismo motivo que en el bucle principal).
    final borradosAusente =
        await _db.getMeta('wm_borrados_ausente') == '1';
    final borradosSinPermiso =
        await _db.getMeta('wm_borrados_sin_permiso') == '1';
    if (borradosOk && !borradosAusente && !borradosSinPermiso) {
      // 1.39 (Argón M4A-07): con filas fallidas la meta de
      // error NO se limpia — describe el atasco (el cursor
      // quedó topado antes de la fila mala y el próximo
      // ciclo la reintenta; Salud lo ve mientras tanto).
      if (filasBorradoFallidas == 0) {
        await _db.setMeta('wm_err_borrados', '');
      } else {
        await _db.setMeta('wm_err_borrados',
            '$filasBorradoFallidas fila(s) de borrado sin '
            'aplicar; se reintentan en el próximo ciclo');
      }
      // v1.3.5 (fix): NUNCA saltar el cursor a serverSeq. El puente sube
      // los tombstones a Supabase de forma asíncrona; si un pull no
      // encuentra nada nuevo y saltamos a serverSeq, los tombstones que
      // el puente suba después (con sync_seq menor) quedan invisibles
      // para siempre (bug 2026-10-16: IDs 179/178/160 nunca se borraron
      // en la app aunque estaban en sync_borrados). Solo se avanza al
      // máximo realmente descargado y aplicado.
      if (borradosMax > cursorBorrados) {
        await _db.setWatermarkTabla('borrados', borradosMax);
      }
    }
    // 1.48 (F1C-26): los fallos POR FILA de borrados alimentan
    // el conteo de fallidas de la bajada — antes solo vivían en
    // wm_err_borrados y el pull devolvía fallidas: 0 con una
    // tumba atascada (el cliente borrado seguía vivo y cobrable
    // bajo un «sincronizado OK» del diario y del sello global).
    fallidas += filasBorradoFallidas;
    // v1.4.4 (v33): tombstones de GymPedia. Viven en su propia tabla
    // (sync_gympedia_borrados) porque el id es TEXT (slug) y no cabe
    // en sync_borrados.entidad_id (bigint). Cursor propio en meta;
    // jamás salta a server_seq: solo avanza al máximo aplicado.
    // Tolerante a fallos: GymPedia nunca rompe el pull principal.
    if (tablas.contains('gympedia_articulos')) {
      try {
        final cursorGb =
            int.tryParse(await _db.getMeta('wm_gympedia_borrados') ?? '0') ??
                0;
        var gbMax = cursorGb;
        // 1.39 (Argón M4A-05): como en sync_borrados, la
        // primera página se intenta siempre (H-BANCO-138-1)
        // y las siguientes honran el corte de la corrida —
        // hasta hoy este bucle paginaba sin tope.
        var primeraPaginaGb = true;
        while (true) {
          if (!primeraPaginaGb && corte != null && corte.agotado) {
            break;
          }
          primeraPaginaGb = false;
          final r = await _getAuth(Uri.parse(
              '$_base/rest/v1/sync_gympedia_borrados?select=id,sync_seq'
              '&sync_seq=gt.$gbMax&order=sync_seq.asc&limit=100'));
          // v1.12.0 (G2): como en _download, una tabla ausente (404)
          // marca su flag para que getWatermarkMinimo no la evalúe
          // (si no, el mínimo quedaría clavado en 0 para siempre).
          if (r.statusCode == 404) {
            await _db.setMeta('wm_gympedia_borrados_ausente', '1');
            break;
          }
          // Yunque B (YB-SYNC-05): el 400 ya NO se disfraza de
          // «tabla ausente» (esa categoría los paneles la
          // ignoran a propósito): es un error de contrato y
          // queda en su meta de error + bitácora. Y cualquier
          // otro código ≠200 (429/500…) tampoco se omite en
          // silencio: se registra igual antes de cortar.
          if (r.statusCode == 400) {
            AppLog.error('sync', 'pull_gympedia_borrados_400',
                d: 'http=400 (error de contrato)');
            await _db.setMeta('wm_err_gympedia_borrados',
                'HTTP 400 (error de contrato)');
            break;
          }
          if (r.statusCode != 200) {
            AppLog.error('sync', 'pull_gympedia_borrados_http',
                d: 'http=${r.statusCode}');
            await _db.setMeta('wm_err_gympedia_borrados',
                'HTTP ${r.statusCode}');
            break;
          }
          await _db.setMeta('wm_gympedia_borrados_ausente', '');
          await _db.setMeta('wm_err_gympedia_borrados', '');
          final rows = jsonDecode(r.body) as List;
          if (rows.isEmpty) break;
          final gbMaxAntesPagina = gbMax;
          var paginaCortada = false;
          for (final row in rows) {
            final m = Map<String, dynamic>.from(row as Map);
            final slug = '${m['id'] ?? ''}';
            // 1.48 (F1C-27): parseo TOLERANTE del seq (como
            // sync_borrados M-01 y las tablas de datos M1-A9):
            // el cast duro lanzaba TypeError si el seq llegaba
            // como texto y la excepción subía al catch externo,
            // que no persistía el cursor: cada ciclo reventaba
            // en la misma fila y las posteriores nunca se
            // aplicaban.
            final seq = enteroTolerante(m['sync_seq']) ?? 0;
            // Fila inválida (panel 2026-10-21): el cursor SOLO
            // avanza sobre filas aplicadas; ante una inválida se
            // corta la página sin saltarla.
            if (slug.isEmpty || seq <= 0) {
              paginaCortada = true;
              break;
            }
            // Borrado condicionado por seq: una republicación más
            // nueva que la tumba sobrevive.
            // 1.48 (F1C-27): try POR FILA — un fallo al aplicar
            // corta la página y el cursor alcanzado SÍ se
            // persiste tras el bucle.
            try {
              await _db.gympediaAplicarTumba(slug, seq);
            } catch (e) {
              AppLog.error('sync', 'gympedia_tumba_fila_fallo',
                  d: 'slug=$slug seq=$seq: $e');
              paginaCortada = true;
              break;
            }
            aplicadas++;
            contarEnDetallePull(porTabla, 'gympedia_articulos');
            tumbasPorTabla['gympedia_articulos'] =
                (tumbasPorTabla['gympedia_articulos'] ?? 0) + 1;
            if (seq > gbMax) gbMax = seq;
          }
          if (paginaCortada || rows.length < kPisoPagina) break;
          // 1.49 (A1-18·b, matizada): guarda de estancamiento —
          // una página ENTERA que no avanza el cursor solo es
          // posible si el servidor ignora el filtro gt.$gbMax;
          // sin esta guarda el bucle pedía la misma página para
          // siempre (el corte por páginas no la cubre: cada
          // respuesta es «válida»). Se corta y queda en la meta
          // de error, como cualquier otro fallo de la vía.
          if (gbMax <= gbMaxAntesPagina) {
            AppLog.error('sync', 'pull_gympedia_borrados_sin_avance',
                d: 'cursor=$gbMax pagina=${rows.length}');
            await _db.setMeta('wm_err_gympedia_borrados',
                'La página de tumbas no avanza (cursor $gbMax)');
            break;
          }
        }
        if (gbMax > cursorGb) {
          await _db.setMeta('wm_gympedia_borrados', '$gbMax');
        }
      } catch (e) {
        // Yunque B (YB-SYNC-05): fuera el catch mudo — el
        // fallo de las tumbas queda en la bitácora y en su
        // meta de error (la pasada sigue siendo tolerante:
        // GymPedia no rompe el pull principal).
        AppLog.error('sync', 'pull_gympedia_borrados_fallo', d: '$e');
        try {
          final errTxt = '$e';
          await _db.setMeta('wm_err_gympedia_borrados',
              errTxt.length > 200 ? errTxt.substring(0, 200) : errTxt);
        } catch (_) {}
      }
    }
    // Biblioteca / Guía (v47): tombstones de fichas. Misma forma
    // que GymPedia (tabla propia sync_guia_borrados, cursor propio
    // en meta, jamás salta a server_seq, tolerante a fallos).
    if (tablas.contains('guia_fichas')) {
      try {
        final cursorGuia =
            int.tryParse(await _db.getMeta('wm_guia_borrados') ?? '0') ??
                0;
        var guiaMax = cursorGuia;
        // 1.39 (Argón M4A-05): ídem GymPedia — primera
        // página siempre (H-BANCO-138-1), el resto honra
        // el corte de la corrida.
        var primeraPaginaGuia = true;
        while (true) {
          if (!primeraPaginaGuia &&
              corte != null &&
              corte.agotado) {
            break;
          }
          primeraPaginaGuia = false;
          final r = await _getAuth(Uri.parse(
              '$_base/rest/v1/sync_guia_borrados?select=id,sync_seq'
              '&sync_seq=gt.$guiaMax&order=sync_seq.asc&limit=100'));
          if (r.statusCode == 404) {
            await _db.setMeta('wm_guia_borrados_ausente', '1');
            break;
          }
          // Yunque B (YB-SYNC-05): ídem GymPedia — 400 =
          // contrato (meta de error + bitácora), nunca
          // «ausente»; el resto de códigos ≠200 se registran.
          if (r.statusCode == 400) {
            AppLog.error('sync', 'pull_guia_borrados_400',
                d: 'http=400 (error de contrato)');
            await _db.setMeta(
                'wm_err_guia_borrados', 'HTTP 400 (error de contrato)');
            break;
          }
          if (r.statusCode != 200) {
            AppLog.error('sync', 'pull_guia_borrados_http',
                d: 'http=${r.statusCode}');
            await _db.setMeta(
                'wm_err_guia_borrados', 'HTTP ${r.statusCode}');
            break;
          }
          await _db.setMeta('wm_guia_borrados_ausente', '');
          await _db.setMeta('wm_err_guia_borrados', '');
          final rows = jsonDecode(r.body) as List;
          if (rows.isEmpty) break;
          final guiaMaxAntesPagina = guiaMax;
          var paginaCortada = false;
          for (final row in rows) {
            final m = Map<String, dynamic>.from(row as Map);
            final slug = '${m['id'] ?? ''}';
            // 1.48 (F1C-27): parseo tolerante + try por fila,
            // ídem GymPedia.
            final seq = enteroTolerante(m['sync_seq']) ?? 0;
            if (slug.isEmpty || seq <= 0) {
              paginaCortada = true;
              break;
            }
            try {
              await _db.guiaAplicarTumba(slug, seq);
            } catch (e) {
              AppLog.error('sync', 'guia_tumba_fila_fallo',
                  d: 'slug=$slug seq=$seq: $e');
              paginaCortada = true;
              break;
            }
            aplicadas++;
            contarEnDetallePull(porTabla, 'guia_fichas');
            tumbasPorTabla['guia_fichas'] =
                (tumbasPorTabla['guia_fichas'] ?? 0) + 1;
            if (seq > guiaMax) guiaMax = seq;
          }
          if (paginaCortada || rows.length < kPisoPagina) break;
          // 1.49 (A1-18·b): la misma guarda de estancamiento
          // que en GymPedia, en su bucle gemelo.
          if (guiaMax <= guiaMaxAntesPagina) {
            AppLog.error('sync', 'pull_guia_borrados_sin_avance',
                d: 'cursor=$guiaMax pagina=${rows.length}');
            await _db.setMeta('wm_err_guia_borrados',
                'La página de tumbas no avanza (cursor $guiaMax)');
            break;
          }
        }
        if (guiaMax > cursorGuia) {
          await _db.setMeta('wm_guia_borrados', '$guiaMax');
        }
      } catch (e) {
        // Yunque B (YB-SYNC-05): ídem GymPedia — sin catch mudo.
        AppLog.error('sync', 'pull_guia_borrados_fallo', d: '$e');
        try {
          final errTxt = '$e';
          await _db.setMeta('wm_err_guia_borrados',
              errTxt.length > 200 ? errTxt.substring(0, 200) : errTxt);
        } catch (_) {}
      }
    }
    // Argón v1.3.0: bajadas viejas v1.2.4/v1.2.5 DESACTIVADAS.
    // Ahora se usan _pullTiposIncidencia(), _pullIncidencias(),
    // _pullIncidenciasComentarios(), _pullIncidenciasHistorial().
    // 1.23 (Argón Pull H-04): sello, estado de ops y stats se
    // persisten AUNQUE alguna tabla haya fallado, ANTES del
    // throw. Antes el throw saltaba todo: las filas comiteadas
    // por las tablas sanas desaparecían de los contadores para
    // siempre (sus cursores ya avanzaron; no vuelven a bajar)
    // y el panel mostraba «0 bajados» con la BD ya actualizada.
    // v1.2.5 (D17): marca por ámbito con HORA DEL SERVIDOR (header Date),
    // no del dispositivo (D18: el reloj local puede estar mal).
    // Argón (sync adaptativa, paso 2a): la fecha ya viene en las
    // respuestas del propio pull (ultimoDateHdr); se elimina el GET
    // extra a sync_estado al cierre. horaServidor solo alimenta
    // last_remote_sync_ok (metadato), no marcas ni decisiones. Si
    // ningún pull tuvo éxito, se cae al mismo respaldo de siempre
    // (hora del dispositivo).
    try {
      final dateHdr = ultimoDateHdr;
      final horaServidor = dateHdr != null
          ? HttpDate.parse(dateHdr).toIso8601String()
          // Ajuste A2 (Argón delta 3-9): isoHabana lleva el offset
          // explícito de La Habana; ahoraHabana().toUtc() aplicaba
          // la zona del teléfono y corría la hora fuera de Cuba.
          : isoHabana(ahoraHabana());
      for (final tabla in tablas) {
        // 1.23 (Argón Pull H-05): el sello «ok» solo va a las
        // tablas que completaron sin error, sin estar ausentes
        // y sin falta de permiso; antes se estampaban TODAS,
        // incluidas las que dieron 403/404.
        // 1.31: ni a las que el corte del arranque no intentó.
        // 1.36 (136-917): ni a las que dejaron filas fallidas
        // en el conversor (fallidasTabla > 0 sin error de
        // transporte: su nombre no está en erroresTablas pero
        // su bajada no fue limpia).
        if (noIntentadas.contains(tabla)) continue;
        if (tablasConFallidas.contains(tabla)) continue;
        // 1.48 (F1C-25): ni a las declaradas «sin verificar»
        // en esta pasada (caso F-7) — antes el bucle de sellos
        // nunca miraba esa marca y estampaba ok sobre ellas.
        if (tablasSinVerificar.contains(tabla)) continue;
        if (erroresTablas.any((e) => e.startsWith('$tabla:'))) {
          continue;
        }
        if (await _db.getMeta('wm_${tabla}_ausente') == '1') continue;
        if (await _db.getMeta('wm_${tabla}_sin_permiso') == '1') {
          continue;
        }
        await _db.setMeta('last_remote_sync_ok_$tabla', horaServidor);
      }
      // 1.36 (136-917): el sello GLOBAL solo nace de una
      // bajada COMPLETA y limpia: con errores por tabla, con
      // tablas no intentadas (corte) o con filas fallidas, el
      // global NO se escribe — antes se estampaba igual,
      // dentro del mismo try que los sellos por tabla, y un
      // lector del global veía «ok» sobre una bajada rota.
      if (erroresTablas.isEmpty &&
          noIntentadas.isEmpty &&
          tablasSinVerificar.isEmpty &&
          fallidas == 0) {
        await _db.setMeta('last_remote_sync_ok', horaServidor);
      }
    } catch (_) {}
    // Sincronizar estado final de operaciones enviadas (aplicada/rechazada)
    // 1.39 (Argón M4A-05): con el corte agotado tampoco se
    // quema este viaje — los estados de las ops se confirman
    // en el próximo ciclo (el barrido de enviadas y el push
    // conservan sus propias vías).
    if (corte?.agotado != true) {
      await _syncOpStatus();
    }
    // 1.32 (O2F2S, M1-A6): las tumbas se vuelcan al diario —
    // se suman a la fila de su tabla destino (vistas no,
    // aplicadas SÍ: su fila ya contaba ahí vía aplicadas++)
    // y queda la pseudo-fila 'sync_borrados' con el total y
    // el cursor de la pasada. Corre antes del throw: la
    // foto parcial de una bajada incompleta es la más útil.
    if (_diarioCorridaId != null) {
      var totalTumbas = 0;
      for (final e in tumbasPorTabla.entries) {
        totalTumbas += e.value;
        final acum = _diarioTablas.putIfAbsent(
            e.key, () => AcumTablaDiario());
        acum.tumbas += e.value;
      }
      final acumB = _diarioTablas.putIfAbsent(
          'sync_borrados', () => AcumTablaDiario());
      acumB.recibidas += totalTumbas;
      acumB.aplicadas += totalTumbas;
      acumB.wmAntes = cursorBorrados;
      acumB.wmDespues = await _db.getWatermarkTabla('borrados');
      // 1.48 (F1C-26): con filas de borrado fallidas la
      // pseudo-fila del diario tampoco sale «ok».
      acumB.estado = borradosOk && filasBorradoFallidas == 0
          ? EstadoTablaDiario.ok
          : EstadoTablaDiario.fallida;
    }
    // v1.2.5 (D20): resumen honesto, no "todo bien".
    await _db.setMeta(
        'last_download_stats',
        jsonEncode({
          'vistas': vistas,
          'aplicadas': aplicadas,
          'sinCambios': sinCambios,
          'fallidas': fallidas,
        }));
    // v1.2.9+47 (AppLog): pull completo.
    AppLog.info('sync', 'pull_fin',
        d: 'vistas=$vistas aplicadas=$aplicadas '
            'sinCambios=$sinCambios fallidas=$fallidas');
    // 1.45 (Avisos P-2/P-3): cierre de la corrida de avisos —
    // delta de anticipadas (solo dueño) y emisión por autor.
    // Corre aunque OTRAS tablas hayan fallado: lo comiteado
    // en pagos/clientes es real. Jamás tumba la bajada.
    if (avisosActivo && avisosMiTid != null) {
      try {
        if (_esAdminSeguro && avisosFotoAntAntes != null) {
          final despues =
              await AvisosActividad.instance.fotoAnticipadas();
          avisosTocados.addAll(await AvisosActividad.instance
              .aplicarDeltaAnticipadas(avisosFotoAntAntes, despues,
                  miTid: avisosMiTid));
        }
        await AvisosActividad.instance.cerrarCorrida(
          tocados: avisosTocados,
          miTid: avisosMiTid,
          esAdmin: _esAdminSeguro,
          enFondo: avisosEnFondo,
        );
      } catch (_) {}
    }
    if (erroresTablas.isNotEmpty) {
      // Alguna tabla falló: las demás ya guardaron su progreso en sus
      // cursores propios; se reporta para que run() reintente solo lo
      // pendiente.
      throw Exception('bajada incompleta: ${erroresTablas.first}');
    }
    // 1.24.2 (auditoría sync M1-F3/M3-H03): fallidas sale en el
    // resultado — los sellos de «pull OK» lo consultan para no
    // anunciar una bajada limpia cuando hubo filas rechazadas
    // por el conversor (la clase del incidente G-09).
    // 1.32 (O2F2S, F-1 adjudicado): el server_seq confirmado
    // viaja EN EL RETORNO, fuera del catch de la lectura de
    // sync_estado — si esa lectura falló, llega null y el
    // llamador no puede sellar «completo» con la meta vieja.
    return (
      aplicadas: aplicadas,
      porTabla: porTabla,
      fallidas: fallidas,
      serverSeqConfirmado: serverSeq
    );
  }

  /// v1.3.4 (Ítem 6 Capa 1, veredicto de Argón): reconciliación
  /// silenciosa diaria por manifiesto.
  ///
  /// Ejecuta [verificarManifiesto] como máximo 1 vez al día y SOLO con
  /// ops_queue limpia (sin pendientes). Si el manifiesto detecta
  /// divergencia, [verificarManifiesto] ya setea la meta
  /// `forzar_redescarga_<tabla>`, que el próximo pull consume
  /// (re-descarga granular desde 0 de la tabla afectada).
  ///
  /// v1.13.0 (G4): la verificación solo se SELLA (meta
  /// ultimo_manifiesto = hoy) cuando el resultado es ≥ 0. Un -1
  /// (RPC ausente o red caída) NO sella: antes sellaba siempre y la
  /// verificación quedaba muda un día entero tras un fallo.
  /// 1.28 (M1-A2/MANIFIESTO-SF): vuelo único del manifiesto
  /// en este isolate: dos disparos solapados (run + arranque,
  /// p. ej.) comparten la MISMA corrida en vez de verificar
  /// dos veces en paralelo contra el espejo.
  Future<void>? _manifiestoEnCurso;

  Future<void> manifiestoDiarioSiToca({
    Future<int> Function()? verificar,
  }) {
    final enCurso = _manifiestoEnCurso;
    if (enCurso != null) return enCurso;
    late final Future<void> corrida;
    corrida = _manifiestoDiarioSiTocaInterno(verificar: verificar)
        .whenComplete(() {
      if (identical(_manifiestoEnCurso, corrida)) {
        _manifiestoEnCurso = null;
      }
    });
    _manifiestoEnCurso = corrida;
    return corrida;
  }

  Future<void> _manifiestoDiarioSiTocaInterno({
    Future<int> Function()? verificar,
  }) async {
    try {
      final hoy = hoyHabanaIso();
      if (await _db.getMeta('ultimo_manifiesto') == hoy) return;
      // 1.28 (M3-A10): un intento FALLIDO hoy acota el reintento
      // a UNA vez al día. Antes, ante un −1 global (p. ej. un
      // dato sucio que tumba la RPC) la verificación se repetía
      // en CADA ciclo de sync, martilleando la red y la batería
      // sin posibilidad de concluir. El marcador es APARTE de
      // ultimo_manifiesto: un fallo NUNCA se sella como OK
      // (preocupación G4 de la v1.13 intacta — Salud sigue
      // mostrando la tabla como «sin verificar»).
      if (await _db.getMeta('manifiesto_intento_fallido') == hoy) {
        return;
      }
      if (await _db.countPendingOps() > 0) return; // cola no limpia
      final divergentes = await (verificar ?? verificarManifiesto)();
      if (divergentes < 0) {
        // Verificación no concluyente (RPC ausente o red caída):
        // NO sella como OK; se anota el intento y se reintenta
        // mañana.
        await _db.setMeta('manifiesto_intento_fallido', hoy);
        AppLog.aviso('sync', 'manifiesto_no_concluyente', d: 'dia=$hoy');
        return;
      }
      // 1.28 (M1-A2/MANIFIESTO-SF): si entraron ops DURANTE la
      // verificación, el espejo ya no es la foto que se
      // comparó: no se sella (el próximo ciclo reintenta).
      if (await _db.countPendingOps() > 0) return;
      await _db.setMeta('ultimo_manifiesto', hoy);
      AppLog.info('sync', 'manifiesto_diario',
          d: 'divergentes=$divergentes dia=$hoy');
    } catch (e) {
      // Defensiva: la reconciliación jamás debe tumbar el sync/arranque.
      AppLog.error('sync', 'manifiesto_fallo', d: '$e');
    }
  }

  /// Mapa del manifiesto: tabla en Supabase → tabla local del
  /// espejo. La divergencia setea `forzar_redescarga_<local>`,
  /// que _download consume POR TABLA (cursor a 0 y re-descarga
  /// completa de solo esa tabla, en el pull completo o en el
  /// scope que la incluya). Los nombres locales deben ser los
  /// del espejo (los de `supTablas` en _download), no los de
  /// Supabase.
  ///
  /// 1.27 (campo Duany 2026-11-06): entran las 5 tablas de
  /// servicios. Sin ellas, un espejo de servicios desfasado
  /// (el de Duany quedó sin su fila de `servicio_pomos` y la
  /// app le decía «sin pomo activo») nunca divergía en el
  /// manifiesto y jamás se autocuraba: el chequeo diario solo
  /// vigilaba las 8 tablas de arriba. La RPC filtra por rol
  /// en el servidor (ventas/salidas: solo las filas del
  /// propio telegram_id; pomos/botes/agua: legibles por todo
  /// el staff, como en su RLS).
  static const Map<String, String> tablasManifiesto = {
    'sync_clientes': 'clientes',
    'sync_pagos': 'pagos',
    'sync_pagos_diarios': 'pagos_diarios',
    'sync_gastos': 'gastos',
    'sync_suplementos': 'suplementos',
    'sync_ventas_suplementos': 'ventas_suplementos',
    'sync_categorias_suplemento': 'categorias_suplemento',
    'sync_incidencias': 'incidencias_mirror',
    'sync_servicio_pomos': 'servicio_pomos',
    'sync_servicio_ventas': 'servicio_ventas',
    'sync_servicio_salidas': 'servicio_salidas',
    'sync_servicio_botes': 'servicio_botes',
    'sync_servicio_agua_movimientos': 'servicio_agua_movimientos',
    // 1.28 (M1-A2/C-R1M3-H3): lotes y compras también bajan
    // (supTablas) y son purgables, pero no se vigilaban: un
    // lote fantasma o ausente (servicios.dart lee el espejo
    // servicio_lotes) no divergía nunca. Si la RPC
    // sync_manifiesto no conociera una tabla, quedaría
    // «sin verificar» (ver verificarManifiesto) sin envenenar
    // el sello del resto. 1.32 (Oleada 2, Fase 0 — corrección
    // de la adjudicación syncdet_): la RPC viva SÍ conoce
    // sync_servicio_lotes y sync_servicio_compras (están en
    // su allowlist y en su rama genérica; el puente SÍ las
    // publica). La afirmación anterior de este comentario
    // (1.30: «las ÚNICAS que la RPC sigue sin conocer — no
    // existen como tabla sync_*») era FALSA y llegó a inducir
    // a error a una revisión externa (H-9 de syncdet_); se
    // corrige aquí para que el comentario no vuelva a mentir.
    'sync_servicio_lotes': 'servicio_lotes',
    'sync_servicio_compras': 'servicio_compras',
    // 1.28 (M1-B1): la autocura cubre TODOS los espejos que
    // baja el pull (las 39 de tablasEspejo/supTablas) +
    // incidencias_mirror histórica = 40 entradas. Antes una
    // tabla fuera del mapa divergía en silencio para
    // siempre (el caso Duany de la 1.27 nació así). Las
    // tablas que la RPC aún no conozca quedan «sin
    // verificar» sin envenenar el sello (M1-A2). 1.30
    // (Oleada 1, 2026-11-08): el allowlist de sync_manifiesto
    // YA cubre las 40 tablas sync_* que existen (28 previas +
    // las 12 del plan: turnos_cierre, liquidaciones_caja,
    // acceso_bloqueos, incidencias_sync, permisos_bandeja,
    // avisos_entrenadores, solicitudes_adelanto,
    // solicitudes_relleno, nomina_bonos, tarifas_especiales,
    // entregas_efectivo, recordatorio_config), cada una con
    // el filtro de su RLS (manifiesto ≡ RLS) y el token
    // canónico de la RPC; gastos verifica también para el
    // entrenador (filtro por nombre canónico). El inventario
    // queda fijado por test/manifiesto_130_test.dart. El skip
    // por rol sigue mandando: las prohibidas del entrenador
    // (LocalDb.tablasProhibidasEntrenador, por nombre local)
    // se saltan en su teléfono.
    'sync_turnos_cierre': 'turnos_cierre',
    'sync_turnos_apertura': 'turnos_apertura',
    'sync_suplemento_ajustes': 'suplemento_ajustes',
    'sync_adelantos': 'adelantos',
    'sync_nomina_liquidada': 'nomina_liquidada',
    'sync_nomina_liquidada_snapshot': 'nomina_liquidada_snapshot',
    'sync_nomina_confirmaciones': 'nomina_confirmaciones',
    'sync_diferencias_caja': 'diferencias_caja',
    'sync_acceso_bloqueos': 'acceso_bloqueos',
    'sync_liquidaciones_caja': 'liquidaciones_caja',
    'sync_incidencias_sync': 'incidencias_sync',
    'sync_gympedia': 'gympedia_articulos',
    'sync_gympedia_solicitudes': 'gympedia_solicitudes',
    'sync_permisos_bandeja': 'permisos_bandeja',
    'sync_gympedia_borradores': 'espejo_gympedia_borradores',
    'sync_guia_ejercicios': 'guia_fichas',
    'sync_equipos_guia': 'guia_equipos',
    'sync_reservas': 'reservas',
    'sync_solicitudes_adelanto': 'solicitudes_adelanto',
    'sync_solicitudes_relleno': 'solicitudes_relleno',
    'sync_avisos_entrenadores': 'avisos_entrenadores',
    // 1.30 (D2, GEN-10): vistos de avisos; la RPC lo admite
    // solo para el dueño (allowlist 43 tras el SQL GEN-10).
    'sync_avisos_vistos': 'avisos_vistos',
    // Congelación 0.5: la RPC sync_manifiesto lo admite solo
    // para el dueño (allowlist 44 tras el SQL de la pieza).
    'sync_cliente_congelaciones': 'cliente_congelaciones',
    'sync_nomina_bonos': 'nomina_bonos',
    'sync_tarifas_especiales': 'espejo_tarifas_especiales',
    'sync_cliente_mediciones': 'cliente_mediciones',
    'sync_entregas_efectivo': 'espejo_entregas_efectivo',
    // 1.39 (H-11): la gemela USD entra al manifiesto — la
    // tanda de servidor de la 1.39 ya la admite en la RPC
    // viva sync_manifiesto (lista blanca 44 → 45 y rama USD
    // clon de la CUP, desplegada y verificada en vivo).
    'sync_entregas_efectivo_usd': 'espejo_entregas_efectivo_usd',
    'sync_recordatorio_config': 'espejo_recordatorio_config',
  };

  /// 1.28 (M1-B2): días entre pasadas COMPLETAS del
  /// manifiesto. Entre medias, la pasada diaria es rápida
  /// (solo filas posteriores al seq de la última
  /// comprobación concluyente de cada tabla).
  static const int diasEntreManifiestosCompletos = 7;

  /// v1.2.5 (D19): verificación por manifiesto (buckets sensibles al rol).
  ///
  /// Pide al servidor los (id, sync_seq) por bucket y compara contra el
  /// espejo local. Si falta una fila o el servidor tiene sync_seq mayor,
  /// el bucket diverge y se fuerza su re-descarga.
  /// Retorna la cantidad de buckets divergentes (0 = todo coincide).
  /// v1.13.0 (G4): retorna -1 si la verificación NO fue concluyente:
  /// antes devolvía 0 y manifiestoDiarioSiToca sellaba el día como si
  /// todo coincidiera, escondiendo el fallo.
  ///
  /// 1.28 (M1-A2): la conclusividad ahora es POR TABLA
  /// (C-R2M1-H4): una tabla que la RPC no conoce (400/404) o
  /// que falla a mitad queda «sin verificar» — registrada en
  /// la meta manifiesto_sin_verificar y en bitácora — pero NO
  /// envenena el sello de las demás para siempre (antes el -1
  /// global hacía repetir la verificación ENTERA en cada
  /// ciclo de sync, ~104 POST + una query por fila, sin
  /// sellar jamás). El -1 se reserva al fallo GLOBAL: si
  /// NINGUNA tabla concluyó, no se sella (la RPC no existe o
  /// la red cayó: reintentar es lo correcto).
  /// 1.28 (M1-B2): comprobación COMPLETA a petición (la
  /// usan la pantalla de Salud y el Reparar guiado): fuerza
  /// el modo completo en todas las tablas, sin esperar a la
  /// pasada diaria ni a la semanal. Devuelve el nº de
  /// tablas divergentes (con su bandera ya puesta) o -1 si
  /// NINGUNA concluyó. Solo lee y marca banderas: curar es
  /// trabajo del próximo pull (que las consume).
  /// SYNC-1 A-11: corre BAJO EL CANDADO, como la de
  /// Reparar (GS-09a solo había envuelto aquella y esta
  /// quedaba a pelo): solapada con un pull en vuelo, su
  /// foto (rid, sseq) puede salir a mitad de página y
  /// declarar una divergencia falsa que se «cura»
  /// re-descargando la tabla. Si el candado está tomado
  /// (o no hay sesión), NO corre solapada: devuelve -1, el
  /// «no concluyente» que Salud ya entiende; y si el
  /// candado se pierde A MITAD de la pasada, la guarda por
  /// tabla de verificarManifiesto la corta y también sale
  /// -1.
  Future<int> comprobarManifiestoAhora() =>
      _comprobarManifiestoBajoCandado('salud_manifiesto_difiere');

  /// G-INT-15 (adjudicación del pase de integración): el
  /// cuerpo ÚNICO de las dos comprobaciones de manifiesto
  /// bajo demanda — [comprobarManifiestoAhora] y
  /// [comprobarManifiestoParaReparar] solo difieren en el
  /// código de registro cuando el candado no está
  /// disponible. La captura de [_CicloSinLock] → -1 vive
  /// AQUÍ y vale para ambas: la vía de Reparar no la
  /// tenía y dependía de que su llamador la atrapara
  /// (reparar_sync.dart lo hace, pero el contrato del
  /// método no lo garantizaba).
  Future<int> _comprobarManifiestoBajoCandado(
      String codigoLog) async {
    var divergentes = -1;
    final noCorrio = await _conLock(
      () async {
        try {
          divergentes =
              await verificarManifiesto(forzarCompleta: true);
        } on _CicloSinLock {
          // El ciclo dueño del candado expiró a mitad de
          // la comprobación: lo leído ya no es una foto
          // fiable → no concluyente.
          divergentes = -1;
        }
      },
      registrarEnDiario: false,
    );
    if (noCorrio != null) {
      AppLog.aviso('sync', codigoLog,
          d: 'candado no disponible ($noCorrio): la '
              'comprobación no corre solapada con un ciclo');
      return -1;
    }
    return divergentes;
  }

  /// 1.39 (Argón GSYNC-TOTAL GS-09a): la comprobación que
  /// invoca Reparar, bajo el candado del ciclo. (La de
  /// [comprobarManifiestoAhora] corría a pelo hasta SYNC-1
  /// A-11, que la envolvió igual que esta.) Si el candado
  /// está tomado (u no hay sesión), NO corre solapada:
  /// devuelve -1, el «no concluyente» que Reparar ya
  /// entiende.
  Future<int> comprobarManifiestoParaReparar() =>
      _comprobarManifiestoBajoCandado('reparar_manifiesto_difiere');

  /// 1.28 (M1-B2): la pasada ordinaria compara por
  /// DIFERENCIA (modo rápido por tabla: solo filas con
  /// sseq > la última comprobación concluyente) y la
  /// completa — la que también detecta filas borradas en
  /// el servidor — corre una vez por semana
  /// ([diasEntreManifiestosCompletos]), o cuando una tabla
  /// la debe (la rápida halló algo raro) o se fuerza con
  /// [forzarCompleta] (ver [comprobarManifiestoAhora]).
  /// Metas por tabla: manifiesto_seq_<local> (server_seq
  /// observado en su última concluyente),
  /// manifiesto_tabla_<local> (ok|divergente, para la
  /// Salud), manifiesto_debida_<local>; globales:
  /// manifiesto_completa_en (última corrida completa por
  /// política: forzada o semanal) y manifiesto_chequeo_en
  /// (última corrida con ≥1 concluyente).
  ///
  /// Nota honesta de alcance: el ahorro de RED completo
  /// exige que la RPC acepte un parámetro p_desde_seq
  /// (SQL pendiente, ver informe M1-BC); hoy la RPC sigue
  /// devolviendo los buckets y el filtro se aplica al
  /// comparar — el ahorro local (consultas al espejo) y la
  /// semántica de modos ya son los definitivos.
  Future<int> verificarManifiesto(
      {int nBuckets = 8, bool forzarCompleta = false}) async {
    const tablas = tablasManifiesto;
    var divergentes = 0;
    var concluyentes = 0;
    final sinVerificar = <String>[];
    // 1.28 (M1-A2, matiz de rol sobre C-R1M3-H3): las tablas
    // prohibidas para el entrenador (servicio_lotes y
    // servicio_compras: de sus filas se deriva el conteo de
    // dosis que el entrenador NO debe ver) no se verifican en
    // su teléfono: no tiene espejo que curar y no debe pedir
    // ni los hashes al servidor. Como en el pull
    // (tablasEspejoActivasParaRol): se saltan en silencio, no
    // cuentan como «sin verificar». Para el dueño sí entran.
    final esAdmin = _esAdminSeguro;
    final serverSeqActual =
        int.tryParse(await _db.getMeta('server_seq') ?? '0') ?? 0;
    final completaEnTxt = await _db.getMeta('manifiesto_completa_en');
    final completaEn =
        completaEnTxt == null ? null : DateTime.tryParse(completaEnTxt);
    final completaVencida = completaEn == null ||
        // 1.39 (Argón M4A-06): completaEn es el INSTANTE
        // parseado de la meta (escrita con isoHabana, con
        // su offset): se compara contra el instante UTC
        // real. Contra la pared naive, la resta dependía
        // de la zona del dispositivo.
        ahoraUtcReal().difference(completaEn) >=
            const Duration(days: diasEntreManifiestosCompletos);
    // La corrida es «completa por política» (sella
    // manifiesto_completa_en) solo si se forzó o venció la
    // semanal; que UNA tabla vaya completa por no tener seq
    // previa o deberla no adelanta el reloj semanal.
    final corridaCompleta = forzarCompleta || completaVencida;
    // Corrección A4-D1: presupuesto + cortacircuitos de
    // la pasada (ver CorteManifiesto). La pasada diaria
    // corre dentro del lock del ciclo: este tope es
    // también el máximo que un sync forzado del usuario
    // puede quedar esperando por su culpa.
    final corte = CorteManifiesto();
    for (final entry in tablas.entries) {
      // SYNC-1 A-11: guarda de lock vivo por tabla. Fuera
      // de un ciclo (_lockPerdido en false) es inocua; dentro
      // de uno, una pasada que perdió el candado deja de
      // fotografiar espejos que otro proceso está moviendo
      // en vez de declarar divergencias falsas tabla a tabla.
      _exigirLockVivo();
      if (!esAdmin &&
          LocalDb.tablasProhibidasEntrenador.contains(entry.value)) {
        continue;
      }
      final local = entry.value;
      if (corte.agotado) {
        // Sin red ni tiempo: la tabla queda «sin
        // verificar» SIN quemar un timeout entero, y lo
        // mismo harán las siguientes.
        sinVerificar.add(local);
        try {
          await _db.setMeta('manifiesto_tabla_$local', 'sin_verificar');
        } catch (_) {}
        continue;
      }
      // 1.50 (A1-15·c): las lecturas locales por tabla van
      // en try: un fallo de BD en UNA tabla la deja «sin
      // verificar» y la pasada SIGUE con las demás — antes
      // el fallo abortaba la pasada entera y ninguna tabla
      // más se verificaba en ese ciclo.
      int? seqPrevia;
      late ModoChequeoManifiesto modo;
      int? desdeSeqF21;
      try {
        final seqPreviaTxt = await _db.getMeta('manifiesto_seq_$local');
        seqPrevia =
            seqPreviaTxt == null ? null : int.tryParse(seqPreviaTxt);
        final debida = await _db.getMeta('manifiesto_debida_$local') == '1';
        modo = decidirModoChequeoManifiesto(
            forzarCompleto: forzarCompleta,
            haySeqPrevia: seqPrevia != null,
            completaVencida: completaVencida,
            completaDebida: debida);
        desdeSeqF21 =
            modo == ModoChequeoManifiesto.rapido ? seqPrevia : null;
        if (desdeSeqF21 != null &&
            tablasConSecuenciaPropia.contains(local)) {
          final wmPropiaF21 = local == 'incidencias_mirror'
              ? await _db.getWatermarkTabla('incidencias')
              : await _db.getWatermarkTabla(local);
          if (desdeSeqF21 > wmPropiaF21) desdeSeqF21 = null;
        }
      } catch (e) {
        AppLog.error('sync', 'manifiesto_lectura_tabla_fallo',
            d: '$local: $e');
        sinVerificar.add(local);
        try {
          await _db.setMeta('manifiesto_tabla_$local', 'sin_verificar');
        } catch (_) {}
        continue;
      }
      // (La derivación de desdeSeqF21 — F-21 pieza i,
      // M4A-08 y A1-07·c — vive ahora dentro del try de
      // lecturas de arriba, A1-15·c.)
      final r = await _verificarTablaManifiesto(entry.key, local, nBuckets,
          desdeSeq: desdeSeqF21, corte: corte);
      corte.registrarTransporte(r.huboRespuesta);
      if (!r.concluyente) {
        sinVerificar.add(local);
        try {
          await _db.setMeta('manifiesto_tabla_$local', 'sin_verificar');
        } catch (_) {}
        continue;
      }
      concluyentes++;
      try {
        await _db.setMeta(
            'manifiesto_tabla_$local', r.divergente ? 'divergente' : 'ok');
        // 1.32 (F-21 pieza i): las tablas de secuencia
        // propia sellan contra SU escala (el máximo sseq
        // visto en esta comprobación), no contra el
        // server_seq global — con el sello global, su
        // seqPrevia quedaba en una escala ajena y la
        // pasada rápida filtraba sin criterio.
        // 1.48 (F1C-29): en secuencia propia el sello nunca
        // retrocede — max(seqPrevia, maxSseq): una pasada
        // rápida tranquila devolvía maxSseq 0 y sellaba 0, y
        // la siguiente pasada iba con desdeSeq=0 oscilando
        // para siempre (fantasmas solo detectables en la
        // completa semanal).
        final seqSello = tablasConSecuenciaPropia.contains(local)
            ? (seqPrevia != null && seqPrevia > r.maxSseq
                ? seqPrevia
                : r.maxSseq)
            : serverSeqActual;
        await _db.setMeta('manifiesto_seq_$local', '$seqSello');
        if (modo == ModoChequeoManifiesto.completo) {
          await _db.setMeta('manifiesto_debida_$local', '');
        }
      } catch (_) {}
      if (r.divergente) {
        divergentes++;
        if (modo == ModoChequeoManifiesto.rapido) {
          // La rápida halló algo raro: la pasada completa
          // de la tabla queda DEBIDA para la siguiente
          // comprobación (la rápida no ve borrados).
          try {
            await _db.setMeta('manifiesto_debida_$local', '1');
          } catch (_) {}
        }
      }
    }
    try {
      await _db.setMeta(
          'manifiesto_sin_verificar', sinVerificar.join(','));
      if (concluyentes > 0) {
        await _db.setMeta(
            'manifiesto_chequeo_en', isoHabana(ahoraHabana()));
        // Yunque 1.34 (C3-2): el sello de completa lo decide
        // manifiestoSellaCompleta (todas concluyentes o no
        // hay sello); el chequeo sí avanza con ≥1 concluyente.
        if (manifiestoSellaCompleta(
            corridaCompleta: corridaCompleta,
            concluyentes: concluyentes,
            sinVerificar: sinVerificar.length)) {
          await _db.setMeta(
              'manifiesto_completa_en', isoHabana(ahoraHabana()));
        }
      }
    } catch (_) {}
    if (sinVerificar.isNotEmpty) {
      AppLog.aviso('sync', 'manifiesto_tablas_sin_verificar',
          d: sinVerificar.join(','));
    }
    if (concluyentes == 0) return -1;
    return divergentes;
  }

  /// Verificación del manifiesto de UNA tabla. Devuelve si
  /// fue concluyente y si divergió (con la bandera
  /// forzar_redescarga_<local> ya puesta en ese caso).
  /// [desdeSeq] (1.28, M1-B2): pasada rápida — solo se
  /// comparan las filas del servidor con sseq mayor que
  /// [desdeSeq] (la última comprobación concluyente de la
  /// tabla); null = pasada completa.
  Future<
      ({
        bool concluyente,
        bool divergente,
        bool huboRespuesta,
        int maxSseq
      })> _verificarTablaManifiesto(
          String supTabla, String localTabla, int nBuckets,
          {bool reintentoSaturacion = false,
          int? desdeSeq,
          CorteManifiesto? corte}) async {
    var divergente = false;
    // 1.32 (F-21): máximo sseq visto en la comprobación
    // (sello en escala propia de las tablas con secuencia
    // propia) y total esperado acumulado (detección de
    // fantasmas en pasada completa).
    var maxSseqVisto = 0;
    var esperadosTotal = 0;
    for (var b = 0; b < nBuckets; b++) {
      // 1.50 (A1-14·c): el corte se consulta TAMBIÉN dentro
      // del bucle de buckets — antes solo se miraba entre
      // tablas y una tabla saturada (recursión a 64 buckets
      // × 12 s de timeout) podía retener el lock ~13 min
      // contra lo que el propio CorteManifiesto promete.
      // Con el corte agotado la tabla queda no concluyente
      // y la pasada pasa a la siguiente.
      if (corte?.agotado ?? false) {
        return (
          concluyente: false,
          divergente: divergente,
          huboRespuesta: true,
          maxSseq: maxSseqVisto
        );
      }
      try {
        final r =
            await _postAuth(Uri.parse('$_base/rest/v1/rpc/sync_manifiesto'),
                headers: {'Content-Type': 'application/json'},
                body: jsonEncode({
                  'p_tabla': supTabla,
                  'p_bucket': b,
                  'p_n_buckets': nBuckets,
                }),
                // Corrección A4-D1: timeout PROPIO de esta
                // ruta (12 s, el de las RPC de pantalla) en
                // vez del genérico de 60 s: es una lectura
                // de hashes en serie, no una mutación.
                timeout: const Duration(seconds: 12));
        if (r.statusCode == 404 || r.statusCode == 400) {
          // La RPC no conoce esta tabla (o no existe): tabla
          // sin verificar; el resto del manifiesto sigue.
          return (
            concluyente: false,
            divergente: divergente,
            huboRespuesta: huboRespuestaManifiesto(r.statusCode),
            maxSseq: maxSseqVisto
          );
        }
        if (r.statusCode != 200) {
          // SB-06 (auditoría sync 1.21): un 401/403/429/5xx en
          // un bucket NO es «sin divergencia»: es verificación
          // NO concluyente (como el error de red).
          // Ajuste Argón 1.28 (hallazgo #6): un 5xx de
          // pasarela (502/503/504 con el backend caído) SÍ
          // cuenta como fallo de transporte para el
          // cortacircuitos — huboRespuestaManifiesto solo
          // da true por debajo de 500.
          return (
            concluyente: false,
            divergente: divergente,
            huboRespuesta: huboRespuestaManifiesto(r.statusCode),
            maxSseq: maxSseqVisto
          );
        }
        final decoded = jsonDecode(r.body);
        if (decoded is! List) {
          return (
            concluyente: false,
            divergente: divergente,
            huboRespuesta: true,
            maxSseq: maxSseqVisto
          );
        }
        final rows = decoded;
        // v1.2.5-rev2 (ChatGPT): protocolo de saturación. La RPC devuelve
        // hasta 2001 filas; MÁS de 2000 = truncado.
        // 1.28 (M1-A2/C-R1M3-H6): antes el bucket saturado se
        // marcaba divergente SIN comparar — con 8 buckets, el
        // espejo del agua diverge para siempre al pasar de
        // ~16 000 filas visibles y se re-descarga a diario.
        // Ahora la tabla se re-verifica con 8× buckets (el
        // umbral efectivo sube a ~128 000 filas); solo si AÚN
        // así satura se marca divergente sin comparar
        // (dirección segura).
        if (rows.length > 2000) {
          if (!reintentoSaturacion) {
            return await _verificarTablaManifiesto(
                supTabla, localTabla, nBuckets * 8,
                reintentoSaturacion: true,
                desdeSeq: desdeSeq,
                corte: corte);
          }
          divergente = true;
          await _db.setMeta('forzar_redescarga_$localTabla', '1');
          continue;
        }
        // 1.28 (M1-A2): comparación POR LOTE — una sola
        // consulta local por bucket (seqsFilasMirror) en vez
        // de una por fila (R3M1-F2: el coste diario crecía
        // con la tabla), y casts TOLERANTES (MANIFIESTO-DS):
        // un rid/sseq con el tipo derivado ya no tumba el
        // bucket entero vía excepción.
        var esperados = <String, int>{};
        for (final row in rows) {
          if (row is! Map) continue;
          final rid = row['rid']?.toString();
          if (rid == null || rid.isEmpty) continue;
          esperados[rid] = enteroTolerante(row['sseq']) ?? 0;
        }
        // 1.48 (F1C-29): el máximo sseq se calcula sobre el
        // mapa SIN filtrar — antes se filtraba primero por
        // esperadosDesdeSeq y una pasada rápida tranquila
        // (todo ≤ desdeSeq) daba maxSseq 0 concluyente.
        for (final v in esperados.values) {
          if (v > maxSseqVisto) maxSseqVisto = v;
        }
        // 1.28 (M1-B2): en la pasada rápida solo cuentan
        // las filas posteriores a la última concluyente.
        if (desdeSeq != null) {
          esperados = esperadosDesdeSeq(esperados, desdeSeq);
        }
        if (desdeSeq == null) esperadosTotal += esperados.length;
        final locales =
            await _db.seqsFilasMirror(localTabla, esperados.keys.toList());
        var coincide = true;
        for (final e in esperados.entries) {
          final localSeq = locales[e.key];
          // Falta local o el servidor tiene versión más nueva.
          if (localSeq == null || localSeq < e.value) {
            coincide = false;
            break;
          }
        }
        if (!coincide) {
          divergente = true;
          // Fuerza re-descarga del ámbito en el próximo pull.
          await _db.setMeta('forzar_redescarga_$localTabla', '1');
        }
      } on _CicloSinLock {
        // 1.48 (F1C-06): excepción de control, no error de red.
        rethrow;
      } on SessionExpired {
        rethrow;
      } catch (_) {
        // Error de red: tabla NO concluyente (antes ignoraba
        // el bucket y se sellaba el día como si coincidiera).
        // Corrección A4-D1: cuenta como fallo de transporte
        // para el cortacircuitos (huboRespuesta: false): la
        // llamada murió sin que el servidor respondiera
        // nada. Ajuste Argón 1.28 (hallazgo #6): un 5xx de
        // pasarela comparte ese mismo desenlace.
        return (
          concluyente: false,
          divergente: divergente,
          huboRespuesta: false,
          maxSseq: maxSseqVisto
        );
      }
    }
    // 1.32 (O2F2S, adjudicación F-21 piezas ii y iii): en
    // pasada COMPLETA, el conteo también juzga — filas
    // confirmadas locales que el servidor NO enumera son
    // fantasmas (la comparación por fila solo ve las que
    // el servidor sí enumera), y un esperado VACÍO con
    // espejo poblado no es «ok»: es divergente y fuerza
    // re-descarga. (En pasada rápida un esperado vacío es
    // el caso normal —nada nuevo— y no se juzga.)
    if (desdeSeq == null) {
      try {
        final confLocal = await _db.contarMirrorConfirmadas(localTabla);
        if (confLocal > esperadosTotal) {
          divergente = true;
          await _db.setMeta('forzar_redescarga_$localTabla', '1');
        }
      } catch (_) {}
    }
    return (
      concluyente: true,
      divergente: divergente,
      huboRespuesta: true,
      maxSseq: maxSseqVisto
    );
  }

  /// v1.2.5 (D18): verifica que el reloj del dispositivo no esté muy
  /// desfasado respecto al servidor. El orden SIEMPRE es por server_seq
  /// (nunca por hora local); esto solo avisa si el desfase es grande.
  /// Retorna el desfase en minutos (null si no se pudo medir).
  Future<int?> verificarReloj() async {
    try {
      final r = await _getAuth(
          Uri.parse('$_base/rest/v1/sync_estado?id=eq.1&select=server_seq'));
      final dateHdr = r.headers['date'];
      if (dateHdr == null) {
        // 1.36 (136-917): sin cabecera Date NO se pudo medir:
        // se deja la marca de medición fallida y NO se toca
        // reloj_desfasado_min (ver el catch).
        await _db.setMeta('reloj_medicion_fallo', '1');
        return null;
      }
      final serverTime = HttpDate.parse(dateHdr);
      final diffMin =
          DateTime.now().toUtc().difference(serverTime).inMinutes.abs();
      if (diffMin > 5) {
        await _db.setMeta('reloj_desfasado_min', '$diffMin');
      } else {
        await _db.setMeta('reloj_desfasado_min', '');
      }
      // Medición buena: la marca de fallo se limpia — el
      // '' de reloj_desfasado_min vuelve a significar
      // «medido y sin desfase», no un resto viejo.
      await _db.setMeta('reloj_medicion_fallo', '');
      return diffMin;
    } catch (_) {
      // 1.36 (136-917): la medición FALLÓ (sin red, sesión,
      // cabecera ilegible). Antes se devolvía null sin dejar
      // rastro: el reloj_desfasado_min anterior sobrevivía y
      // sus lectores no podían distinguir «sin desfase» de
      // «no se pudo medir» — un '' viejo se leía como un
      // reloj comprobado sano. Ahora el fallo deja SU marca
      // (reloj_medicion_fallo) y el desfase guardado queda
      // como lo que es: la última medición BUENA, no una
      // afirmación fresca.
      try {
        await _db.setMeta('reloj_medicion_fallo', '1');
      } catch (_) {}
      return null;
    }
  }

  /// v1.3.3: encola la apertura de turno para sincronizar.
  /// El turno_id (UUID estable generado al abrir) vincula apertura y
  /// cierre aunque lleguen al servidor fuera de orden. Idempotente en
  /// el servidor por (entrenador, fecha_turno, turno).
  Future<String> registrarAperturaTurno({
    required String turnoId,
    required String fechaTurno,
    required String turno,
    required String horaApertura,
    String? cubreA,
    // 1.28 (M3-A12): ejecutor inyectable — la apertura atómica
    // encola DENTRO de la transacción que inserta el turno.
    DatabaseExecutor? txn,
  }) async {
    final id = const Uuid().v4();
    await _db.queueOp(
      opUuid: id,
      tipo: 'apertura_turno',
      payload: {
        'id': id,
        'turno_id': turnoId,
        'fecha_turno': fechaTurno,
        'turno': turno,
        'hora_apertura': horaApertura,
        if (cubreA != null) 'cubre_a': cubreA,
        // F1F-31: quitar la marca de suplente VIAJA — antes
        // el null se omitía y el servidor conservaba la
        // marca para siempre. Marcador explícito de
        // limpieza para que el puente la borre.
        if (cubreA == null) 'cubre_a': null,
        if (cubreA == null) 'cubre_a_limpiado': true,
        'telegram_id': _auth.telegramId,
      },
      txn: txn,
    );
    return id;
  }

  /// v1.2.5-rev5 (Gemini): encola el cierre de turno para sincronizar.
  /// El puente lo publica a sync_turnos_cierre; el admin ve el historial
  /// de todos los entrenadores. La marca local en meta se mantiene para
  /// el estado inmediato sin esperar la red.
  /// v1.2.5-rev6: incluye telegram_id (fallback si el servidor no puede
  /// resolverlo del dispositivo; los pagos se atribuyen por telegram_id).
  /// v1.3.3: parámetros opcionales del flujo rápido de cierre (turno_id
  /// estable, horas, desglose de pendientes). Solo viajan si no son null.
  Future<String> registrarCierreTurno({
    required String fecha,
    required String turno,
    double? totalCobrado,
    double? totalEsperado,
    required int pagosCount,
    String? nota,
    String? turnoId,
    String? horaApertura,
    String? horaCierre,
    int? pendientesCount,
    double? pendientesCup,
    double? pendientesUsd,
    int? revisionCount,
    // v1.3.3 (auditoría ChatGPT #12): UUID estable para reintentos. Si se
    // provee, se reusa en vez de generar uno nuevo (idempotencia local).
    String? opUuid,
    // 1.28 (M3-A1): ejecutor inyectable — confirmarCierre encola
    // el cierre DENTRO de la transacción que reclama el turno.
    DatabaseExecutor? txn,
  }) async {
    // v1.3.3 (auditoría ChatGPT #7): totalCobrado null = "no calculable",
    // se OMITE del payload (no se envía 0). El servidor lo guarda NULL.
    final id = opUuid ?? const Uuid().v4();
    await _db.queueOp(
      opUuid: id,
      tipo: 'cierre_turno',
      payload: {
        'id': id,
        'fecha': fecha,
        'turno': turno,
        if (totalCobrado != null) 'total_cobrado': totalCobrado,
        'total_esperado': totalEsperado,
        'pagos_count': pagosCount,
        'nota': nota,
        'telegram_id': _auth.telegramId,
        if (turnoId != null) 'turno_id': turnoId,
        if (horaApertura != null) 'hora_apertura': horaApertura,
        if (horaCierre != null) 'hora_cierre': horaCierre,
        if (pendientesCount != null) 'pendientes_count': pendientesCount,
        if (pendientesCup != null) 'pendientes_cup': pendientesCup,
        if (pendientesUsd != null) 'pendientes_usd': pendientesUsd,
        if (revisionCount != null) 'revision_count': revisionCount,
      },
      txn: txn,
    );
    return id;
  }

  /// v1.2.5: registra un evento de auditoría local (hash encadenado) y
  /// encola la op 'auditoria' para el registro autoritativo del puente.
  /// "Quién hizo qué": acciones sensibles del dominio.
  Future<String> registrarAuditoria({
    required String accion,
    required String objetoTipo,
    required String objetoId,
    Map<String, dynamic>? detalle,
  }) async {
    if (accion.trim().isEmpty) throw ArgumentError('acción vacía');
    final actorId = _auth.userId ?? _auth.username;
    final actorNombre = _auth.displayName;
    // v1.2.5: dispositivo_id estable por instalación (perfil.dart).
    final dispositivoId = await _db.getMeta('device_id') ?? 'desconocido';
    // Auditoría Definitiva (C-2): los tres pasos (insert del
    // evento, lectura de sus hashes, encolado de la op) van en
    // UNA transacción: antes eran tres awaits separados y una
    // muerte del proceso en medio dejaba el evento local SIN su
    // op — la auditoría nunca salía del teléfono y nadie lo
    // notaba (no hay barrido regenerador). El núcleo En de
    // auditoriaInsert conserva dentro de esta transacción la
    // propiedad anti-bifurcación de la cadena de hashes.
    // El hash previo/propio viajan para verificación cruzada en servidor.
    // 1.28 (M1-A6/R2M1-F3): se leen de LA FILA RECIÉN INSERTADA,
    // por su id. Antes se tomaba auditoriaPendientes(limit: 1)
    // — que devuelve la pendiente MÁS VIEJA — y el firstWhere
    // caía al orElse en la práctica siempre: la op viajaba con
    // el id/acción nuevos pero los hashes de OTRA auditoría, y
    // la cadena no validaba en el servidor (falsa señal de
    // manipulación sobre un registro íntegro).
    final d = await _db.db;
    late String id;
    await d.transaction((txn) async {
      id = await _db.auditoriaInsertEn(
        txn,
        actorId: actorId,
        actorNombre: actorNombre,
        accion: accion.trim(),
        objetoTipo: objetoTipo,
        objetoId: objetoId,
        detalle: detalle,
        dispositivoId: dispositivoId,
      );
      final propia = await _db.auditoriaPorId(id, txn: txn);
      await _db.queueOp(
        txn: txn,
        opUuid: const Uuid().v4(),
        tipo: 'auditoria',
        payload: {
          'id': id,
          'accion': accion.trim(),
          'objeto_tipo': objetoTipo,
          'objeto_id': objetoId,
          'detalle': detalle,
          'hash_previo': propia?['hash_previo'],
          'hash_propio': propia?['hash_propio'],
        },
      );
    });
    return id;
  }

  /// Marca las auditorías como sincronizadas tras confirmar el servidor.
  Future<void> confirmarAuditorias(List<String> ids) async {
    for (final id in ids) {
      await _db.marcarAuditoriaSincronizada(id);
    }
  }

  /// Baja el estado final de las ops enviadas (el puente las marca como
  /// aplicada/rechazada en Supabase). Actualiza la cola local.
  /// v1.3.4 (Argón, veredicto final): ANTES hacía un GET individual por cada
  /// op en 'enviada' pidiendo select=estado,error — columnas que NO existen
  /// en sync_ops (las reales son aplicada,resultado) → HTTP 400 en cada
  /// llamada, N+1, y nunca guardaba resultado_servidor. Ahora reutiliza
  /// _resultadosOpsBatch + _aplicarEstadoServidor (igual que el paso 3 de
  /// _uploadOps): un solo viaje por lote y captura del resultado.
  /// FOTO-IMPL-3: ¿queda alguna op de foto ('foto' o
  /// 'foto_suplemento') en 'enviada', esperando confirmación
  /// del servidor? Es la condición del sondeo corto tras el
  /// segundo _uploadOps: sin ops de foto en vuelo, el sondeo
  /// no se arma.
  Future<bool> _hayOpsFotoEnviadas() async {
    final enviadas = await _db.opsByEstado('enviada');
    return enviadas.any((o) =>
        o['tipo'] == 'foto' || o['tipo'] == 'foto_suplemento');
  }

  Future<void> _syncOpStatus() async {
    try {
      final enviadas = await _db.opsByEstado('enviada');
      if (enviadas.isEmpty) return;
      // 1.50 (A1-14·b + A1-16·c): uuid TOLERANTE (una fila
      // con op_uuid de tipo inesperado ya no tumba la
      // pasada entera vía cast) y aislamiento por op al
      // aplicar: una op venenosa no aborta la confirmación
      // de las demás en esta vía.
      final confirmados = await _resultadosOpsBatch([
        for (final o in enviadas)
          if ('${o['op_uuid'] ?? ''}'.isNotEmpty) '${o['op_uuid']}'
      ]);
      for (final op in enviadas) {
        final rec = confirmados['${op['op_uuid'] ?? ''}'];
        // SA-01: la op pausada también pasa (ver barridoConfirmacion).
        if (rec == null ||
            (rec.estado == 'pendiente' &&
                !esAccesoPausado(rec.resultado))) {
          continue;
        }
        try {
          await _aplicarEstadoServidor(op, rec);
        } catch (e) {
          AppLog.error('sync', 'sync_op_status_op_fallo',
              d: '${op['op_uuid']}: $e');
        }
      }
    } catch (e) {
      // No bloquea la sincronización si falla — pero Yunque B
      // (YB-SYNC-08): tampoco es mudo. Sin este registro, una
      // deriva de contrato en la confirmación dejaba las ops
      // en 'enviada' para siempre sin ninguna pista local.
      AppLog.error('sync', 'sync_op_status_fallo', d: '$e');
    }
  }

  // -- fotos -------------------------------------------------------------
  /// Reduce la foto a máx. 1024px de ancho (JPEG 80) antes de subirla.
  /// Las fotos de cámara a resolución completa (varios MB) no terminan
  /// de subir con conexiones lentas; así quedan en ~150-300 KB.
  /// Sube la foto de un suplemento al bucket y devuelve su storage_path
  /// (`suplementos/<uuid>.jpg`), o null si falla. La op `foto_suplemento`
  /// enlaza esa ruta en el servidor.
  Future<String?> subirFotoSuplemento(String opUuid, Uint8List bytes) async {
    final comprimida = await _comprimirFoto(bytes);
    final path = 'suplementos/$opUuid.jpg';
    // Argón P1#2 (auditoría sync 2026-10-29): vía subirFotoCola
    // (TUS con claves por variante, 403 permanente y pausa QoS por
    // chunk) en vez del TUS legado sin pausa ni 403 permanente.
    // Claves con sufijo _supl para no chocar con las de fotos_cola.
    final res = await subirFotoCola(
      opUuid: opUuid,
      tipo: 'supl',
      objectPath: path,
      bytes: comprimida,
      claveTusLoc: 'tus_loc_${opUuid}_supl',
      claveTusOffset: 'tus_offset_${opUuid}_supl',
      // FOTO-IMPL-3: la sonda por chunk de una subida de foto
      // usa el conteo de la puerta de fotos (sin 'enviada',
      // adjudicación §1(d)), igual que en fotos_cola.
      debePausarPorCobro: () async =>
          await _db.countPendingOpsBloqueantesFoto() > 0,
    );
    if (res.estado == EstadoSubida.subida) return path;
    // Argón P1#2 (adaptado, 2026-10-29): el fallback PUT monolítico
    // solo se permite ante permitirFallback. Ante pausadaPorQos
    // (entró un cobro, QoS) o permanente (403) NO se dispara PUT:
    // violaría la pausa y reintentaría un fallo definitivo.
    // Ante reintentable tampoco: el reintento lo gestiona la cola
    // (TUS reanuda en el offset guardado), no un PUT monolítico.
    // 1.50 (A1-05·c): ante permitirFallback YA NO se repite el
    // PUT simple: subirFotoCola lo intentó DENTRO (su rama
    // tus==null corre _subirFotoSimple con sus 2 intentos) y
    // solo devuelve permitirFallback cuando ese PUT falló —
    // repetirlo aquí eran 4 intentos PUT en el camino de fallo
    // donde bastan 2, con el mismo resultado visible (null).
    if (res.estado != EstadoSubida.permitirFallback) return null;
    return null;
  }

  /// v1.2.9: subida para la cola persistente (fotos_cola).
  /// Envuelve _subirFotoTus con claves compuestas op_uuid+tipo (Gemini #1)
  /// y política de fallback estricta (Luna #2, Gemini).
  /// 1.49 (A1-12·c): LA sonda QoS fail-closed, en un solo
  /// sitio (había tres copias con el mismo log sonda_qos_fallo
  /// y solo cambiaba la excepción de pausa de cada vía): si la
  /// sonda dice pausar — o ELLA MISMA falla — se lanza la
  /// pausa que fabrica [alPausar].
  Future<void> _exigirSondaQos(Future<bool> Function()? sonda,
      Object Function() alPausar) async {
    if (sonda == null) return;
    var pausar = false;
    try {
      pausar = await sonda();
    } catch (e) {
      AppLog.error('sync', 'sonda_qos_fallo', d: '$e');
      pausar = true;
    }
    if (pausar) throw alPausar();
  }

  /// 1.49 (A1-11·c): las claves de una sesión TUS se
  /// guardan y se descartan SIEMPRE juntas y en este orden
  /// (había ≥8 sitios escribiendo la tripleta a mano y el
  /// olvido de _path en una rama ya ocurrió: F-27).
  Future<void> _guardarSesionTus(String claveLoc, String clavePath,
      String claveOffset, String location, String path) async {
    await _db.setMeta(claveLoc, location);
    await _db.setMeta(clavePath, path);
    await _db.setMeta(claveOffset, '0');
  }

  /// La tripleta de descarte: loc '', offset '0', path ''.
  Future<void> _descartarSesionTus(
      String claveLoc, String clavePath, String claveOffset) async {
    await _db.setMeta(claveLoc, '');
    await _db.setMeta(claveOffset, '0');
    await _db.setMeta(clavePath, '');
  }

  Future<ResultadoSubidaFoto> subirFotoCola({
    required String opUuid,
    required String tipo,
    required String objectPath,
    required Uint8List bytes,
    required String claveTusLoc,
    required String claveTusOffset,
    // Argón (sync adaptativa, paso 3): si devuelve true antes de
    // un chunk, la subida se pausa (ver _PausaQos).
    Future<bool> Function()? debePausarPorCobro,
    // 1.50 A5a-26: cancelación real de la subida subyacente.
    TokenCancelacionSubidaFoto? tokenCancelacion,
  }) async {
    if (bytes.isEmpty) {
      return const ResultadoSubidaFoto(
        estado: EstadoSubida.permanente,
        error: 'archivo vacío',
      );
    }
    if (tokenCancelacion?.cancelado ?? false) {
      return const ResultadoSubidaFoto(
        estado: EstadoSubida.reintentable,
        error: 'subida cancelada antes de empezar',
      );
    }
    // FOTO-IMPL-2: la medición solo-PATCH de esta subida; se
    // vuelca en el resultado y alimenta la escalera de chunk
    // de la siguiente (misma señal, dos consumidores: la
    // escalera y la puerta QoS de fotos_cola).
    final medicion = MedicionPatchTus();
    void registrarMedicion() {
      if (medicion.ms > 0 && medicion.bytesConfirmados > 0) {
        _ultimaVelocidadPatchBytesSeg =
            medicion.bytesConfirmados * 1000 / medicion.ms;
      }
    }

    try {
      final tus = await _subirFotoTusCola(
        claveTusLoc: claveTusLoc,
        claveTusOffset: claveTusOffset,
        objectPath: objectPath,
        bytes: bytes,
        debePausarPorCobro: debePausarPorCobro,
        medicion: medicion,
        tokenCancelacion: tokenCancelacion,
      );
      registrarMedicion();
      if (tus == true) {
        // Corrección Gemini #6: limpiar claves TUS exactas tras éxito.
        await _descartarSesionTus(
            claveTusLoc, '${claveTusLoc}_path', claveTusOffset);
        return ResultadoSubidaFoto(
          estado: EstadoSubida.subida,
          storagePath: objectPath,
          bytesPatchConfirmados: medicion.bytesConfirmados,
          msPatch: medicion.ms,
        );
      }
      // tus == false: fallo reintentable (el offset quedó guardado).
      // tus == null: TUS no disponible → fallback permitido.
      if (tus == null) {
        bool ok;
        try {
          ok = await _subirFotoSimple(objectPath, bytes,
              debePausarPorCobro: debePausarPorCobro,
              tokenCancelacion: tokenCancelacion);
        } on _PausaQosSimple {
          // Yunque R3-M3-3: pausa en el PUT de respaldo =
          // pausadaPorQos (el llamador no cuenta intento),
          // no permitirFallback: antes la pausa reclasificada
          // quemaba un intento por ciclo en fotos_cola y en
          // comprobantes, y a los 5/10 topes la fila caía a
          // 'error' sin un solo fallo de red.
          return const ResultadoSubidaFoto(
            estado: EstadoSubida.pausadaPorQos,
          );
        }
        if (ok) {
          // Luna #3: tras fallback PUT exitoso, invalidar estado TUS
          // para que un reintento no reanude el upload viejo.
          await _descartarSesionTus(
              claveTusLoc, '${claveTusLoc}_path', claveTusOffset);
          return ResultadoSubidaFoto(
            estado: EstadoSubida.subida,
            storagePath: objectPath,
          );
        }
        return const ResultadoSubidaFoto(
          estado: EstadoSubida.permitirFallback,
          // Yunque R3-M3-3: la pausa ya no llega aquí (sale
          // como pausadaPorQos más arriba): esto es solo fallo.
          error: 'TUS no disponible y PUT falló',
        );
      }
      return ResultadoSubidaFoto(
        estado: EstadoSubida.reintentable,
        error: 'TUS falló, se reintentará',
        bytesPatchConfirmados: medicion.bytesConfirmados,
        msPatch: medicion.ms,
      );
    } on _PausaQos {
      // Argón (sync adaptativa, paso 3): pausa, no error. NO se
      // limpian las claves TUS: loc/path/offset quedan para
      // reanudar en el próximo ciclo.
      return const ResultadoSubidaFoto(
        estado: EstadoSubida.pausadaPorQos,
      );
    } on _TusPermanente catch (e) {
      // Luna #1: 403/permisos es PERMANENTE, no reintentable.
      // Limpiar estado TUS para no dejar basura.
      // 1.32 (F-27): también la clave _path, como ya hacen
      // las ramas de éxito y de fallback PUT — sin esto el
      // _path viejo sobrevivía y el próximo intento creía
      // reanudar un upload ya descartado.
      await _descartarSesionTus(
          claveTusLoc, '${claveTusLoc}_path', claveTusOffset);
      return ResultadoSubidaFoto(
        estado: EstadoSubida.permanente,
        error: e.message,
      );
    } on SessionExpired {
      // 401: refresh sesión (no fallback a PUT).
      // Yunque 1.36 (C2-02): además se dispara el cierre
      // de sesión — sin esto, la foto quemaba intento tras
      // intento como un fallo de red ordinario con la
      // sesión ya muerta y la UI nunca recibía el aviso.
      // 1.39 (Argón GSYNC-TOTAL GS-03, pata 4): el desenlace
      // tiene estado PROPIO (sesionExpirada), no
      // 'reintentable': el despachador de la cola aborta el
      // ciclo SIN quemar intentos — con 'reintentable' cada
      // foto restante de la cola quemaba un intento contra
      // la misma sesión muerta hasta caer a 'error'.
      _sesionVencida();
      return const ResultadoSubidaFoto(
        estado: EstadoSubida.sesionExpirada,
        error: 'sesión expirada',
      );
    } on _SubidaFotoCancelada {
      // 1.50 A5a-26: cancelación pedida por el llamador (su
      // plazo venció): la subida se detuvo entre chunks, las
      // claves TUS y el offset se conservan para reanudar y
      // el desenlace es reintentable, nunca «subida».
      return const ResultadoSubidaFoto(
        estado: EstadoSubida.reintentable,
        error: 'subida cancelada por plazo vencido',
      );
    } catch (e) {
      return ResultadoSubidaFoto(
        estado: EstadoSubida.reintentable,
        error: '$e',
      );
    }
  }

  /// v1.2.9: variante de _subirFotoTus que acepta claves compuestas.
  /// Correcciones Luna (auditoría pre-Gemini):
  /// - 403 → permanente (no reintentable).
  /// - Validación estricta del offset de respuesta.
  /// - offset > bytes.length → descartar URL y crear nueva (no reset a 0).
  /// - Claves TUS atadas al objectPath (validar antes de reanudar).
  /// Retorna: true=subida, false=reintentable, null=TUS no disponible,
  /// lanza _TusPermanente en 403/permisos, lanza _PausaQos si
  /// [debePausarPorCobro] pide pausar antes de un chunk.
  Future<bool?> _subirFotoTusCola({
    required String claveTusLoc,
    required String claveTusOffset,
    required String objectPath,
    required Uint8List bytes,
    Future<bool> Function()? debePausarPorCobro,
    // FOTO-IMPL-2: acumulador de la medición solo-PATCH.
    MedicionPatchTus? medicion,
    // 1.50 A5a-26.
    TokenCancelacionSubidaFoto? tokenCancelacion,
  }) async {
    // Luna #11: atar las claves al objectPath.
    // 1.32 (O2F2S, adjudicación F-27): la clave guarda
    // 'ruta|tamaño' — una foto re-tomada en la misma ruta
    // con otro tamaño NO puede reanudar el upload TUS de
    // la anterior (offset y location serían de otros
    // bytes): el guardado debe coincidir en ambas cosas.
    final claveTusPath = '${claveTusLoc}_path';
    final pathEsperado = '$objectPath|${bytes.length}';
    final pathGuardado = await _db.getMeta(claveTusPath);

    String? location = await _db.getMeta(claveTusLoc);
    if (location != null && location.isEmpty) location = null;
    // Luna #6: normalizar offset local (no negativos, no mayor que bytes).
    var offset = int.tryParse(await _db.getMeta(claveTusOffset) ?? '0') ?? 0;
    if (offset < 0) offset = 0;
    if (offset > bytes.length) offset = bytes.length;

    // Si el path guardado no coincide, descartar estado TUS viejo.
    if (location != null && pathGuardado != pathEsperado) {
      location = null;
      offset = 0;
    }

    // 1.39 (Argón M4A-10): la sonda QoS va ANTES de crear
    // o medir la sesión TUS. _tusCrear/_tusOffset ya
    // gastan red, y si un cobro está esperando, la subida
    // pausaría en el primer chunk de todos modos — la
    // sesión creada quedaba huérfana hasta el próximo
    // ciclo. Misma semántica fail-closed de 137-18 que el
    // chequeo por chunk: si la sonda falla, se pausa.
    await _exigirSondaQos(debePausarPorCobro, () => _PausaQos());

    if (location == null) {
      location = await _tusCrear(objectPath, bytes.length);
      if (location == null) return null; // TUS no disponible
      await _guardarSesionTus(claveTusLoc,
          claveTusPath, claveTusOffset, location, pathEsperado);
      offset = 0;
    } else {
      final remoto = await _tusOffset(location);
      if (remoto == -2) {
        // SA-06 (auditoría sync 1.21): no se pudo averiguar el
        // offset real del servidor: NO se sigue con el offset
        // local guardado (puede no coincidir y dar por subida
        // una foto que el servidor no tiene completa). Es un
        // fallo reintentable: el próximo ciclo vuelve a medir.
        return false;
      }
      if (remoto == -1) {
        location = await _tusCrear(objectPath, bytes.length);
        if (location == null) return null;
        await _guardarSesionTus(claveTusLoc,
            claveTusPath, claveTusOffset, location, pathEsperado);
        offset = 0;
      } else if (remoto >= 0) {
        // Fix Gemini (dead code): verificar ANTES de truncar.
        // Si remoto > bytes.length, el servidor tiene un upload con
        // offset mayor (URL reciclada). Descartar y crear nueva.
        if (remoto > bytes.length) {
          await _db.setMeta(claveTusLoc, '');
          await _db.setMeta(claveTusOffset, '0');
          location = await _tusCrear(objectPath, bytes.length);
          if (location == null) return null;
          await _db.setMeta(claveTusLoc, location);
          await _db.setMeta(claveTusPath, pathEsperado);
          offset = 0;
        } else {
          offset = remoto;
          if (offset < 0) offset = 0;
        }
      }
    }

    // FOTO-IMPL-2 (adjudicación §1(b)): chunk adaptativo A LA
    // BAJA con techo de 128 KB — el tamaño inicial sale de la
    // última velocidad medida solo en PATCH y el tamaño se
    // mueve en vuelo (degradación por timeout/socket y
    // recuperación por PATCH rápidos seguidos). Sustituye al
    // chunk fijo de 128 KB de la v1.3.2: en un enlace de menos
    // de ~6,4 KB/s un chunk entero no cabía en el plazo viejo
    // de 20 s y la subida moría sin avanzar ni un trozo.
    var chunk =
        EscaleraChunkFoto.inicial(_ultimaVelocidadPatchBytesSeg);
    var patchRapidosSeguidos = 0;
    // 1.48 (F1C-30): vueltas del bucle sin progreso real
    // (Upload-Offset de respuesta == offset enviado).
    var vueltasSinProgreso = 0;
    // A1-17·c: contador anti-goteo de vueltas del bucle.
    final topeVueltas = topeVueltasTus(bytes.length);
    var vueltas = 0;
    while (offset < bytes.length) {
      // 1.50 A5a-26: cancelación entre chunks — el offset ya
      // quedó guardado tras el chunk anterior.
      if (tokenCancelacion?.cancelado ?? false) {
        throw const _SubidaFotoCancelada();
      }
      vueltas++;
      if (vueltas > topeVueltas) {
        AppLog.error('sync', 'tus_tope_vueltas',
            d: 'vueltas=$vueltas tope=$topeVueltas '
                'offset=$offset/${bytes.length}');
        return false;
      }
      // Argón (sync adaptativa, paso 3): preempción por cobro.
      // Antes de cada chunk de 128 KB, si entró trabajo
      // transaccional (un cobro), pausar: el offset ya quedó
      // guardado tras el chunk anterior y las claves TUS se
      // conservan, así que el próximo ciclo reanuda sin
      // re-subir nada.
      // 1.37 (137-18, 07-8): un fallo del propio chequeo
      // PAUSA esta foto (fail-closed acotado a una foto):
      // antes el catch dejaba `pausar = false` y el chunk
      // subía con la sonda rota, sin rastro. Pausar no
      // pierde nada — el offset y las claves se conservan
      // y el próximo ciclo reanuda.
      await _exigirSondaQos(debePausarPorCobro, () => _PausaQos());
      var okChunk = false;
      for (var intento = 0; intento < 3 && !okChunk; intento++) {
        // Fix Gemini: delay entre reintentos (caídas de torre en Cuba).
        if (intento > 0) {
          await Future.delayed(Duration(milliseconds: 400 * intento));
        }
        // FOTO-IMPL-2: el fin se calcula POR INTENTO con el
        // chunk vigente: si el intento anterior degradó la
        // escalera, el reintento sale con el trozo ya achicado
        // sobre el MISMO offset.
        final fin =
            (offset + chunk < bytes.length) ? offset + chunk : bytes.length;
        // FOTO-IMPL-2: el cronómetro envuelve SOLO el PATCH —
        // ni la creación de la sesión ni el HEAD de offset
        // contaminan la velocidad (causa C3 del informe 139).
        final relojPatch = Stopwatch()..start();
        try {
          final r = await _patchAuth(
            Uri.parse(location),
            headers: {
              'Tus-Resumable': '1.0.0',
              'Content-Type': 'application/offset+octet-stream',
              'Upload-Offset': '$offset',
            },
            body: bytes.sublist(offset, fin),
            // FOTO-IMPL-2: 30 s fijos por chunk. Con 32 KB a
            // 2,5 KB/s el trozo tarda 12,8 s + RTT (holgado);
            // con 128 KB exige ~4,4 KB/s, cubierto por la
            // degradación en vuelo. (El comentario histórico
            // de la v1.3.2 decía que 15 s «cortaría chunks de
            // 128 KB a ~85 KB/s»: yerra 10× — 131.072/15 son
            // ≈8,5 KB/s; corregido por la adjudicación §1(b).)
            timeout: const Duration(seconds: 30),
          );
          relojPatch.stop();
          if (r.statusCode == 204 || r.statusCode == 200) {
            // Luna #5: validación estricta del offset de respuesta.
            final nuevoOffset =
                int.tryParse(r.headers['upload-offset'] ?? '');
            if (nuevoOffset == null ||
                nuevoOffset < offset ||
                nuevoOffset > bytes.length) {
              // Respuesta inválida: tratar como error de chunk.
              okChunk = false;
              patchRapidosSeguidos = 0;
            } else {
              // FOTO-IMPL-2: medición solo-PATCH — bytes
              // confirmados por el Upload-Offset de respuesta
              // y tiempo exclusivo del PATCH.
              final confirmados = nuevoOffset - offset;
              // 1.48 (F1C-30): offset confirmado == enviado
              // con cuerpo no vacío = CERO progreso: la rama
              // lo aceptaba como éxito y el while reenviaba el
              // mismo chunk para siempre (la rama 409 del
              // propio archivo ya trataba este caso como bucle
              // en vacío). Dos vueltas sin progreso salen como
              // reintentable, con las claves TUS conservadas.
              if (confirmados == 0) {
                vueltasSinProgreso++;
                if (vueltasSinProgreso >= 2) return false;
              } else {
                vueltasSinProgreso = 0;
              }
              final msPatch = relojPatch.elapsedMilliseconds;
              if (medicion != null && confirmados > 0) {
                medicion.bytesConfirmados += confirmados;
                medicion.ms += msPatch;
              }
              // Recuperación de la escalera: 2 PATCH
              // consecutivos a ≥12 KB/s suben un peldaño.
              final velPatch = confirmados * 1000 /
                  (msPatch < 1 ? 1 : msPatch);
              if (velPatch >=
                  EscaleraChunkFoto.velocidadRecuperacionBytesSeg) {
                patchRapidosSeguidos++;
                if (patchRapidosSeguidos >= 2) {
                  chunk = EscaleraChunkFoto.trasRecuperacion(chunk);
                  patchRapidosSeguidos = 0;
                }
              } else {
                patchRapidosSeguidos = 0;
              }
              offset = nuevoOffset;
              okChunk = true;
            }
          } else if (r.statusCode == 401) {
            // SYNC-1 A-01 (auditoría Neon 4, CONFIRMADA): un 401
            // que DEVUELVE _patchAuth es, por construcción de
            // _reqAuth, el caso «sin refresco posible»
            // (tokenTras401 null): _reqAuth lo devuelve tal cual
            // a propósito y el cierre de sesión real lo decide
            // SOLO él (lanza SessionExpired cuando el refresco
            // funcionó y el reintento da 401; esa excepción se
            // propaga por el catch de abajo vía rethrow).
            // Convertir este 401 en SessionExpired expulsaba al
            // login en mitad del turno cuando el refresco fallaba
            // por RED, no por sesión muerta. Aquí: foto
            // reintentable con las claves TUS conservadas; el
            // próximo ciclo reanuda la subida.
            return false;
          } else if (r.statusCode == 404 || r.statusCode == 410) {
            // v1.3.1 (Argón r2): limpiar también claveTusPath para no
            // dejar estado huérfano.
            await _descartarSesionTus(
                claveTusLoc, claveTusPath, claveTusOffset);
            return false;
          } else if (r.statusCode == 409) {
            // SYNC-1 A-07 (auditoría Neon 4, CONFIRMADA): un 409
            // NO prueba que la sesión TUS esté muerta: tras un
            // timeout, el chunk anterior pudo aterrizar entero
            // y el conflicto es de OFFSET (el reintento salió
            // con el offset viejo), no de sesión. Antes se
            // limpiaban las claves sin preguntar y la subida
            // volvía a cero — con fotos grandes en 3G, nunca
            // terminaba. Se consulta el offset remoto y se
            // adopta: la sesión solo se descarta si el servidor
            // dice que no existe (-1) o si su offset es
            // imposible (> total); si no se pudo averiguar
            // (-2), reintentable SIN limpiar (filosofía SA-06).
            final remoto409 = await _tusOffset(location);
            if (remoto409 == -1 || remoto409 > bytes.length) {
              await _descartarSesionTus(
                  claveTusLoc, claveTusPath, claveTusOffset);
              return false;
            }
            if (remoto409 == -2) return false;
            if (remoto409 == offset) {
              // El servidor confirma el offset que acabamos de
              // enviar y aun así conflicta: adoptar no mueve
              // nada y el bucle giraría en vacío. Reintentable
              // sin limpiar (no es muerte probada).
              return false;
            }
            offset = remoto409;
            patchRapidosSeguidos = 0;
            okChunk = true;
          } else if (r.statusCode == 400 || r.statusCode == 412) {
            // v1.3.1 (Argón): URL TUS muerta (offset inválido, precondición
            // fallida). Limpiar claves para que el próximo ciclo empiece
            // desde 0 en vez de reintentar contra la URL muerta en bucle.
            await _descartarSesionTus(
                claveTusLoc, claveTusPath, claveTusOffset);
            return false;
          } else if (r.statusCode == 403) {
            // Luna #1: 403 es PERMANENTE (RLS/permisos), no reintentable.
            throw _TusPermanente('403 Forbidden en subida TUS');
          }
        } catch (e) {
          relojPatch.stop();
          if (e is SessionExpired || e is _TusPermanente) rethrow;
          // FOTO-IMPL-2: degradación en vuelo — si el PATCH
          // agotó el timeout o el socket se cortó, el chunk
          // baja a la mitad (piso 32 KB) ANTES del siguiente
          // reintento sobre el mismo offset.
          if (esFalloQueDegradaChunk(e)) {
            chunk = EscaleraChunkFoto.trasFallo(chunk);
          }
          // SYNC-1 A-07 (segunda pata): tras un timeout/socket,
          // el chunk pudo aterrizar ENTERO en el servidor
          // aunque la respuesta se perdiera — reintentar a
          // ciegas sobre el offset local provoca el 409 de la
          // rama de arriba. Si quedan reintentos, se consulta
          // el offset remoto y se adopta (misma regla que en
          // el 409: -1 o imposible ⇒ sesión muerta, claves
          // fuera; -2 ⇒ se reintenta con el offset local).
          patchRapidosSeguidos = 0;
          okChunk = false;
          if (esFalloQueDegradaChunk(e) && intento < 2) {
            final remotoTrasFallo = await _tusOffset(location);
            if (remotoTrasFallo == -1 ||
                remotoTrasFallo > bytes.length) {
              await _descartarSesionTus(
                  claveTusLoc, claveTusPath, claveTusOffset);
              return false;
            }
            if (remotoTrasFallo >= 0) {
              offset = remotoTrasFallo;
              // El chunk «perdido» había aterrizado entero:
              // no queda nada por enviar de esta foto.
              if (offset >= bytes.length) okChunk = true;
            }
          }
        }
      }
      if (!okChunk) {
        await _db.setMeta(claveTusOffset, '$offset');
        return false;
      }
      await _db.setMeta(claveTusOffset, '$offset');
    }
    return true;
  }

  /// 1.49 (A1-01·c): la compresión corre en un isolate
  /// secundario vía `compute` (ver comprimirFotoEnIsolate):
  /// mismos bytes de salida, mismo protocolo de subida; el
  /// isolate principal ya no se congela segundos ni retiene
  /// el bitmap grande mientras comprime.
  Future<Uint8List> _comprimirFoto(Uint8List bytes) =>
      compute(comprimirFotoEnIsolate, bytes);

  /// Costura de test (H16): la política común de compresión
  /// que reciben las fotos de incidencias antes de subir.
  @visibleForTesting
  Future<Uint8List> comprimirFotoParaTest(Uint8List bytes) =>
      _comprimirFoto(bytes);

  /// Crea una subida tus reanudable. Devuelve la URL de subida o null
  /// si tus no está disponible / fue rechazada.
  Future<String?> _tusCrear(String objectPath, int length) async {
    String meta(String k, String v) => '$k ${base64Encode(utf8.encode(v))}';
    try {
      final r = await _postAuth(
        Uri.parse('$_base/storage/v1/upload/resumable'),
        headers: {
          'Tus-Resumable': '1.0.0',
          'Upload-Length': '$length',
          // v1.2.4: permite re-subir (resincronizar) sin chocar con 409.
          'x-upsert': 'true',
          'Upload-Metadata': [
            meta('filename', objectPath.split('/').last),
            meta('bucketName', AppConfig.bucketFotos),
            meta('objectName', objectPath),
            // Fix Gemini: MIME correcto según extensión.
            meta('contentType', objectPath.endsWith('.webp')
                ? 'image/webp'
                : 'image/jpeg'),
          ].join(','),
        },
        timeout: const Duration(seconds: 30),
      );
      if (r.statusCode != 200 && r.statusCode != 201) {
        // v1.2.9+46: loguear el código real para diagnóstico.
        AppLog.aviso('fotos', 'tus_rechazado',
            d: 'path=$objectPath status=${r.statusCode} body=${r.body.length > 200 ? r.body.substring(0, 200) : r.body}');
        // 1.48 (F1C-30): un 403 al CREAR la sesión es
        // permanente, como en la rama PATCH — antes devolvía
        // null («TUS no disponible») y el llamador caía al PUT
        // simple contra el mismo bucket, quemando otro 403 y
        // devolviendo reintentable: un fallo de permisos se
        // disfrazaba de reintentable y quemaba ciclos de cola.
        if (r.statusCode == 403) {
          throw _TusPermanente('403 Forbidden creando sesión TUS');
        }
        return null;
      }
      final loc = r.headers['location'];
      if (loc == null || loc.isEmpty) {
        AppLog.aviso('fotos', 'tus_sin_location', d: 'path=$objectPath');
        return null;
      }
      return loc.startsWith('http') ? loc : '$_base$loc';
    } on SessionExpired {
      // Auditoría Definitiva (B-3): la sesión vencida NO es
      // «TUS no disponible»: tragarla aquí hacía que
      // _subirFotoTusCola devolviera null y subirFotoCola
      // cayera al PUT simple con la MISMA sesión vencida, en
      // vez de tomar su rama SessionExpired (cierre ordenado
      // de la sesión). Se relanza intacta.
      rethrow;
    } catch (e) {
      // v1.2.9+46: loguear la excepción real.
      AppLog.aviso('fotos', 'tus_excepcion', d: 'path=$objectPath error=$e');
      return null;
    }
  }

  /// Cuánto ya se subió según el servidor: >=0 offset, -1 no existe,
  /// -2 no se pudo averiguar.
  Future<int> _tusOffset(String location) async {
    try {
      final r = await _headAuth(Uri.parse(location));
      if (r.statusCode == 404 || r.statusCode == 410) return -1;
      // 1.50 (A1-18·c): 400/405 son DETERMINISTAS — la
      // sesión TUS está muerta (método no admitido o
      // petición inválida para esa sesión): se devuelve
      // -1 («no existe») para que el llamador la descarte
      // y cree una nueva / caiga al fallback, en vez del
      // -2 reintentable que la medía para siempre sin
      // descartarla jamás.
      if (r.statusCode == 400 || r.statusCode == 405) return -1;
      if (r.statusCode != 200) return -2;
      return int.tryParse(r.headers['upload-offset'] ?? '') ?? -2;
    } on SessionExpired {
      // Auditoría Definitiva (B-3): ídem que en _tusCrear — el
      // -2 («no se pudo averiguar») es para fallos de red, no
      // para una sesión vencida, que debe subir hasta la rama
      // SessionExpired de subirFotoCola.
      rethrow;
    } catch (_) {
      return -2;
    }
  }

  /// Método simple (un solo PUT): respaldo si tus no está disponible.
  /// 1.28 (M4-A16/R1M4-M7): la guarda QoS se consulta antes
  /// de CADA intento — este PUT monolítico era la única vía
  /// de subida que no cedía ante un cobro pendiente.
  /// 1.39 (GS-06 sub-pieza iii): el peor caso baja de
  /// 120 s × 3 a 45 s × 2 — es el RESPALDO de TUS, no la vía
  /// principal, y contra una red en negro sostenía el ciclo
  /// hasta 6 minutos por foto. Yunque R3-M3-2/3: si la guarda manda parar,
  /// LANZA _PausaQosSimple en vez de devolver false: con el
  /// bool, la pausa era indistinguible del fallo y cada
  /// pausa quemaba un intento en los llamadores (a los 5,
  /// la foto de incidencia caía a 'error' sin un solo fallo
  /// de red; en el fallback de subirFotoCola reclasificaba
  /// la pausa como permitirFallback reintentable).
  Future<bool> _subirFotoSimple(String path, Uint8List bytes,
      {Future<bool> Function()? debePausarPorCobro,
      // 1.50 A5a-26.
      TokenCancelacionSubidaFoto? tokenCancelacion}) async {
    // v1.2.4 (Hark): antes no se enviaba el cuerpo y quedaban fotos de 0 bytes.
    if (bytes.isEmpty) return false;
    // Fix Gemini: MIME correcto según extensión del path.
    final mime = path.endsWith('.webp') ? 'image/webp' : 'image/jpeg';
    for (var intento = 0; intento < 2; intento++) {
      // 1.50 A5a-26: cancelada antes de gastar otro intento.
      if (tokenCancelacion?.cancelado ?? false) return false;
      // 1.37 (A-02): la misma guarda fail-closed de 137-18
      // que envuelve la sonda en el bucle TUS. Sin ella, un
      // fallo de la propia sonda subía por el catch genérico
      // de subirFotoCola como `reintentable` — quemando
      // intentos de fotos_cola por un fallo que no es de la
      // foto — y no dejaba AppLog. Con la guarda: AppLog
      // `sonda_qos_fallo` y pausa (_PausaQosSimple), la
      // misma semántica que en la vía principal.
      await _exigirSondaQos(
          debePausarPorCobro, () => _PausaQosSimple());
      try {
        final r = await _postAuth(
            Uri.parse('$_base/storage/v1/object/'
                '${AppConfig.bucketFotos}/$path'),
            headers: {
              'Content-Type': mime,
              'x-upsert': 'true',
            },
            body: bytes,
            // 1.39 (GS-06 iii): 45 s (eran 120 s).
            timeout: const Duration(seconds: 45));
        if (r.statusCode == 200 || r.statusCode == 201) return true;
        // v1.2.9+46: loguear el código real para diagnóstico.
        AppLog.aviso('fotos', 'put_rechazado',
            d: 'path=$path intento=$intento status=${r.statusCode} '
                'body=${r.body.length > 200 ? r.body.substring(0, 200) : r.body}');
        // 1.50 (A1-19·c): el 403 es PERMANENTE en esta vía
        // también — la misma clasificación que la vía TUS
        // (_TusPermanente) aplica en este archivo: es RLS/
        // permisos, no un fallo transitorio, y reintentarlo
        // al instante solo quema otro 403. Se devuelve false
        // sin segundo intento; los llamadores ya tratan el
        // false como «no subida» (la fila queda en 'retry'
        // para el próximo ciclo, como ante cualquier false).
        if (r.statusCode == 403) return false;
      } on SessionExpired {
        // 136-07 (reconciliación): como _tusCrear y _tusOffset
        // (Auditoría Definitiva B-3), la sesión vencida NO se
        // traga como un false más: se relanza para que el
        // llamador la trate como lo que es y no reintente la
        // subida simple ni el fallback PUT con la misma
        // sesión muerta.
        rethrow;
      } catch (e) {
        // v1.2.9+46: loguear la excepción real.
        AppLog.aviso('fotos', 'put_excepcion',
            d: 'path=$path intento=$intento error=$e');
      }
      // 1.50 (A1-19·c): backoff breve entre intentos — antes
      // el segundo intento salía pegado al primero contra el
      // mismo fallo transitorio.
      if (intento < 1) {
        await Future.delayed(const Duration(seconds: 2));
      }
    }
    return false;
  }

  /// v1.2.1 fix auditoría Gemini: sube una foto pendiente de suplemento
  /// y encola la op `foto_suplemento` para que el puente la vincule.
  /// v1.3.0: Pull de tipos de incidencia (antes que incidencias, por FK).
  /// Fix #11 (Sol): no silenciar errores; lanzar para que el pull
  /// exterior no marque last_pull_ok.
  /// v1.13.0 (F4, CONTRATO_F4_20261024): pull del espejo tipado
  /// `sync_ultimo_sync` (una fila por usuario: dueño + entrenadores).
  /// Watermark = MAX(sync_seq) local (0 si vacío); GET con
  /// `sync_seq=gt.<watermark>&order=sync_seq`; INSERT OR REPLACE por
  /// telegram_user_id (idempotente ante re-pulls). 404 = el
  /// espejo aún no existe (SQL_113 sin ejecutar): se tolera y se
  /// devuelve 0 sin romper el pull. SB-04: 400 ya NO se tolera
  /// (es error de contrato, no ausencia): se lanza como los
  /// demás errores y el llamador lo registra en meta.
  Future<int> _pullUltimoSync() async {
    final wm = await _db.watermarkUltimoSync();
    final r = await _getAuth(Uri.parse(
        '$_base/rest/v1/sync_ultimo_sync?sync_seq=gt.$wm&order=sync_seq'));
    if (r.statusCode == 404) return 0;
    if (r.statusCode != 200) {
      throw Exception('sync_ultimo_sync HTTP ${r.statusCode}');
    }
    final rows = jsonDecode(r.body) as List;
    await _db.upsertUltimoSync(rows);
    // 1.23 (W5): la cabecera Date de ESTA respuesta es la hora
    // del servidor: se guarda como referencia para medir la
    // antigüedad de cada teléfono contra el reloj del servidor
    // y no contra el del dispositivo (que puede estar mal y
    // fabricar —u ocultar— alertas). Es telemetría: un fallo
    // aquí no tumba el pull.
    try {
      final dateHdr = r.headers['date'];
      if (dateHdr != null) {
        // 1.28 (M1-A4/R2M1-F8): la pareja (marca del servidor +
        // instante local de recepción, con el que W5 CALIBRA
        // el avance entre pulls) se guarda en UNA transacción:
        // en dos pasos, morir entre ambos dejaba marca nueva
        // con recepción vieja y el «ahora del servidor» saltaba
        // adelante (un teléfono atrasado se veía al día).
        await _db.guardarCalibracionServidor(
            HttpDate.parse(dateHdr).toUtc().toIso8601String(),
            ahoraUtcReal().toIso8601String());
      }
    } catch (e) {
      AppLog.error('sync', 'w5_server_ts_fallo', d: '$e');
    }
    return rows.length;
  }

  /// 1.50 (A1-23·c): guardar el error por tabla SIN que
  /// un segundo fallo enmascare la causa: si el propio
  /// setMeta del catch lanza (BD llena), su excepción
  /// sustituía a la original antes del rethrow y el
  /// diagnóstico perdía el motivo real. El guardado es
  /// best-effort; la causa la lleva el rethrow.
  Future<void> _guardarErrorTablaSeguro(String clave, Object e) async {
    try {
      final errTxt = '$e';
      await _db.setMeta(clave,
          errTxt.length > 200 ? errTxt.substring(0, 200) : errTxt);
    } catch (_) {}
  }

  Future<int> _pullTiposIncidencia({CorteManifiesto? corte}) async {
    var wm =
        await _db.getWatermarkTabla('incidencias_tipos');
    var total = 0;
    try {
      // 1.28 (M1-A8/R1M1-H4): paginación real. Antes UNA sola
      // página de 100 y el resto quedaba rezagado en silencio
      // hasta que algo cruzara el cursor (tras una restauración
      // con >100 incidencias/tipos/comentarios, el rezago era
      // permanente sin señal). Ahora se sigue hasta página
      // corta o vacía, como _download; si el cursor no avanzó
      // (conflicto/huérfano que lo congela a propósito), se
      // corta y el próximo ciclo reintenta desde ahí.
      // 1.32 (O2F2S, adjudicación F-20): cursor de paginación
      // de la corrida separado del watermark persistido
      // (uniforme en los 4 pulls de incidencias).
      var cursorCorrida = wm;
      while (true) {
      // SYNC-1 A-06: guarda de lock vivo y corte por página
      // (la misma en los 4 pulls de incidencias: paginaban
      // sin ningún punto de control — con el lock perdido a
      // mitad de pasada seguían escribiendo espejos fuera del
      // ciclo dueño, y sin corte quemaban el presupuesto
      // página a página).
      _exigirLockVivo();
      if (corte != null && corte.agotado) break;
      final r = await _getAuth(Uri.parse(
          '$_base/rest/v1/sync_incidencias_tipos?sync_seq=gt.$cursorCorrida'
          '&order=sync_seq&limit=100'));
     
    if (r.statusCode != 200) {
        throw Exception(
            'pull_tipos_incidencia HTTP ${r.statusCode}');
      }
      final rows = jsonDecode(r.body) as List;
      if (rows.isEmpty) break;
      final d = await _db.db;
      var maxSeq = wm;
      await d.transaction((txn) async {
        for (final row in rows) {
          final m =
              Map<String, dynamic>.from(row as Map);
          final seq =
              (m['sync_seq'] as num?)?.toInt() ?? 0;
          if (seq > maxSeq) maxSeq = seq;
          await txn.insert(
              'incidencias_tipos_mirror', {
            'id': m['id'],
            'nombre': m['nombre'],
            'icono': m['icono'],
            'color': m['color'],
            'activo':
                (m['activo'] == true || m['activo'] == 1) ? 1 : 0,
            'orden':
                (m['orden'] as num?)?.toInt() ??
                    0,
            'actualizada_en':
                m['actualizada_en'],
            'plantilla_descripcion':
                m['plantilla_descripcion'],
            'sync_seq': seq,
          },
              conflictAlgorithm:
                  ConflictAlgorithm.replace);
          final local = await txn.query(
              'incidencias_tipos',
              where: 'id = ?',
              whereArgs: [m['id']]);
          if (local.isEmpty) {
            await txn
                .insert('incidencias_tipos', {
              'id': m['id'],
              'nombre': m['nombre'],
              'icono': m['icono'],
              'color': m['color'],
              'activo':
                  (m['activo'] == true || m['activo'] == 1) ? 1 : 0,
              'orden': (m['orden'] as num?)
                      ?.toInt() ??
                  0,
              'actualizado_en':
                  m['actualizada_en'],
              'plantilla_descripcion':
                  m['plantilla_descripcion'],
              'sync_estado': 'synced',
            });
          } else if (local.first['sync_estado'] ==
              'synced') {
            await txn.update(
                'incidencias_tipos', {
              'nombre': m['nombre'],
              'icono': m['icono'],
              'color': m['color'],
              'activo':
                  (m['activo'] == true || m['activo'] == 1) ? 1 : 0,
              'orden': (m['orden'] as num?)
                      ?.toInt() ??
                  0,
              'actualizado_en':
                  m['actualizada_en'],
              'plantilla_descripcion':
                  m['plantilla_descripcion'],
            },
                where: 'id = ?',
                whereArgs: [m['id']]);
          }
        }
        // Ajuste Argón 1.28 (hallazgo #1): núcleo con
        // ejecutor explícito — dentro de la transacción
        // jamás se entra por el getter db.
        await _db.setWatermarkTablaEn(
            txn, 'incidencias_tipos', maxSeq);
      });
        total += rows.length;
        if (rows.length < 100 || maxSeq <= cursorCorrida) break;
        cursorCorrida = maxSeq;
        wm = maxSeq;
      }
      AppLog.info('sync', 'pull_tipos_ok', d: 'n=$total');
      // v1.3.1 (Argón pull r2): limpiar error por tabla.
      await _db.setMeta('wm_err_incidencias_tipos', '');
      return total;
    } catch (e) {
      AppLog.error(
          'sync', 'pull_tipos_fallo', d: '$e');
      // v1.3.1 (Argón pull r2): guardar error por tabla para el diagnóstico.
      await _guardarErrorTablaSeguro('wm_err_incidencias_tipos', e);
      // Argón B2: rethrow para que pull() detecte el fallo.
      rethrow;
    }
  }

  /// v1.3.0: Pull de incidencias con OCC por version.
  /// Fix #11 (Sol): no silenciar errores HTTP.
  /// YS-4: lee el registro de retención de [tabla] desde meta
  /// (`retencion_<tabla>`). JSON ausente o dañado → sin
  /// registro (la retención volverá a nacer si la fila sigue
  /// retenida: se pierde el reloj, nunca una fila).
  Future<RegistroRetencion?> _leerRetencionIncidencia(
      String tabla) async {
    try {
      final crudo = await _db.getMeta('retencion_$tabla');
      if (crudo == null || crudo.isEmpty) return null;
      final m = jsonDecode(crudo) as Map<String, dynamic>;
      final id = '${m['id'] ?? ''}';
      if (id.isEmpty) return null;
      return (
        id: id,
        seq: (m['seq'] as num?)?.toInt() ?? 0,
        desde: m['desde'] as String?,
        motivo: '${m['motivo'] ?? ''}',
      );
    } catch (_) {
      return null;
    }
  }

  /// YS-4: abre la contabilidad de retenciones de una pasada:
  /// si la fila registrada lleva > 7 días retenida, esta
  /// pasada la tratará como caducada (cuarentena).
  Future<_RetencionesPull> _abrirRetencionesPull(String tabla) async {
    return _RetencionesPull(
        registroPrevio: await _leerRetencionIncidencia(tabla));
  }

  /// YS-4: cierra la contabilidad tras la pasada.
  ///
  /// - Si se apartó una fila a cuarentena: el registro se
  ///   borra y la caducidad queda en bitácora.
  /// - Si hubo una (nueva) primera retenida: se registra con
  ///   su reloj empezando hoy — salvo que el registro ya fuera
  ///   de ESA fila: su reloj sigue corriendo desde el primer
  ///   día.
  /// - Si no hubo retención y el cursor ya pasó la fila
  ///   registrada: la retención terminó (el padre llegó o la
  ///   fila se resolvió) y el registro se borra.
  /// - H4 (revisión de Argón al Yunque de Sync): si la
  ///   pasada llegó al FIN DEL FLUJO ([finDeFlujo]: la
  ///   consulta desde el watermark devolvió página vacía o
  ///   corta) sin retener nada, la fila registrada ya no
  ///   puede reaparecer — fue borrada en el servidor — y el
  ///   registro se borra aunque el cursor no la haya pasado
  ///   (sin esto la meta quedaba colgada para siempre,
  ///   ocupando el hueco único de retención).
  Future<void> _cerrarRetencionesPull(
      String tabla, _RetencionesPull ret, int wmFinal,
      {bool finDeFlujo = false}) async {
    try {
      if (ret.cuarentenaAplicada) {
        await _db.setMeta('retencion_$tabla', '');
        AppLog.error('sync', 'incidencia_retenida_caducada',
            d: '$tabla/${ret.descartarId}: retenida desde '
                '${ret.registroPrevio?.desde ?? '?'} (> 7 días); '
                'fila apartada a incidencias_cuarentena y '
                'cursor liberado');
      }
      final retenida = ret.primeraRetenidaId;
      if (retenida != null) {
        final previa = ret.registroPrevio;
        if (previa == null || previa.id != retenida) {
          await _db.setMeta(
              'retencion_$tabla',
              jsonEncode({
                'id': retenida,
                'seq': ret.primeraRetenidaSeq,
                'desde': isoHabana(ahoraHabana()),
                'motivo': ret.primeraRetenidaMotivo,
              }));
        }
      } else if (!ret.cuarentenaAplicada) {
        final previa = ret.registroPrevio;
        if (previa != null &&
            (finDeFlujo || previa.seq <= wmFinal)) {
          await _db.setMeta('retencion_$tabla', '');
        }
      }
    } catch (_) {}
  }

  /// Costura de test (YS-4): la fila que una pasada de [tabla]
  /// apartaría hoy a cuarentena por retención caducada, o
  /// null si ninguna.
  @visibleForTesting
  Future<String?> descartarIdRetencionParaTest(String tabla) async {
    final ret = await _abrirRetencionesPull(tabla);
    return ret.descartarId;
  }

  /// Costura de test (YS-4): cierra una pasada simulada con
  /// los desenlaces dados y deja la contabilidad aplicada.
  @visibleForTesting
  Future<void> cerrarRetencionParaTest(
    String tabla, {
    String? retenidaId,
    int retenidaSeq = 0,
    String motivo = '',
    bool cuarentenaAplicada = false,
    bool finDeFlujo = false,
    required int wmFinal,
  }) async {
    final ret = await _abrirRetencionesPull(tabla);
    if (retenidaId != null) {
      ret.anotarRetencion(retenidaId, retenidaSeq, motivo);
    }
    ret.cuarentenaAplicada = cuarentenaAplicada;
    await _cerrarRetencionesPull(tabla, ret, wmFinal,
        finDeFlujo: finDeFlujo);
  }

  Future<int> _pullIncidencias({CorteManifiesto? corte}) async {
    var wm =
        await _db.getWatermarkTabla('incidencias');
    // 1.39 (Argón M4A-08): consumidor de la bandera del
    // manifiesto. _verificarTablaManifiesto pone
    // forzar_redescarga_incidencias_mirror al divergir
    // sync_incidencias, pero nadie la leía (el espejo no
    // pasa por _download, que es quien consume las demás
    // banderas): la divergencia de incidencias no se
    // autocuraba nunca. Con la bandera, esta pasada
    // re-baja desde 0 por la paginación normal; la
    // bandera se limpia solo si la pasada llega al fin
    // del flujo (la disciplina de _download).
    var forzarCompletaIncidencias = false;
    try {
      forzarCompletaIncidencias = await _db
              .getMeta('forzar_redescarga_incidencias_mirror') ==
          '1';
    } catch (_) {}
    if (forzarCompletaIncidencias) wm = 0;
    var total = 0;
    // YS-4: contabilidad de retenciones de esta pasada.
    final ret = await _abrirRetencionesPull('incidencias');
    // H4: ¿la pasada alcanzó el fin del flujo del servidor?
    var finDeFlujo = false;
    // 1.32 (O2F2S, adjudicación F-20): cursor de paginación
    // de la CORRIDA, separado del watermark persistido. La
    // pasada sigue bajando páginas con su cursor propio
    // aunque una fila quede retenida; el persistido queda
    // topado en la primera retenida de la corrida (el
    // congelamiento pasa a ser de toda la pasada, no solo
    // de la página: si no, la página siguiente saltaría por
    // encima de la retenida y su copia jamás bajaría).
    var cursorCorrida = wm;
    var huboConflictoCorrida = false;
    // SYNC-1 A-06: ids que el servidor muestra en ESTA pasada.
    // Solo se consumen si la pasada es la forzada completa
    // (wm=0) y llega limpia al fin del flujo: alimentan la
    // purga de fantasmas del espejo (ver la cola del método).
    final vistosServidor = <Object?>{};
    try {
      // 1.28 (M1-A8/R1M1-H4): paginación real (ver
      // _pullTiposIncidencia): seguir hasta página corta/vacía.
      while (true) {
      // SYNC-1 A-06: guarda de lock vivo y corte por página.
      // Al cortar por corte, finDeFlujo queda en false y la
      // bandera de re-descarga sobrevive sola para el próximo
      // ciclo (su disciplina de siempre).
      _exigirLockVivo();
      if (corte != null && corte.agotado) break;
      final r = await _getAuth(Uri.parse(
          '$_base/rest/v1/sync_incidencias?sync_seq=gt.$cursorCorrida'
          '&order=sync_seq&limit=100'));
     
    if (r.statusCode != 200) {
        throw Exception(
            'pull_incidencias HTTP ${r.statusCode}');
      }
      final rows = jsonDecode(r.body) as List;
      if (rows.isEmpty) {
        finDeFlujo = true; // H4: nada sobre el watermark.
        break;
      }
      final d = await _db.db;
      var maxSeq = wm;
      // F-20: máximo visto en la página (alimenta el cursor
      // de la corrida; el persistido sigue a maxSeq, topado).
      var maxSeqPagina = cursorCorrida;
      await d.transaction((txn) async {
        for (final row in rows) {
          final m =
              Map<String, dynamic>.from(row as Map);
          final seq =
              (m['sync_seq'] as num?)?.toInt() ?? 0;
          // SYNC-1 A-06: toda fila que el servidor enseña
          // cuenta como vista (también las privadas saltadas
          // y las retenidas: existen en el servidor).
          vistosServidor.add(m['id']);
          if (seq > maxSeqPagina) maxSeqPagina = seq;
          // Argón 1.21 AR-C01 (defensa en profundidad, mismo
          // criterio que _pullIncidenciasComentarios v1.3.1
          // Alto #3): si la RLS de sync_incidencias dejara pasar
          // una privada a un no-admin, jamás se materializa en
          // local ni en mirror; el watermark avanza como con una
          // fila aplicada (no es un conflicto).
          if (m['visibilidad'] == 'privada' && !_auth.isAdmin) {
            // 1.48 (F1C-31): la rama privada también EVACÚA la
            // copia ya materializada — antes hacía continue sin
            // borrar y, al estar el id en vistosServidor, la
            // purga de fantasmas la protegía: una incidencia
            // pasada a privada seguía legible en el teléfono
            // del entrenador (la UI lee incidencias_local).
            await txn.delete('incidencias_mirror',
                where: 'id = ?', whereArgs: [m['id']]);
            await txn.delete('incidencias_local',
                where: 'id = ?', whereArgs: [m['id']]);
            if (!huboConflictoCorrida && seq > maxSeq) maxSeq = seq;
            continue;
          }
          // Argón 1.21 (pregunta 6): el servidor acepta
          // 'en_revision' por retrocompatibilidad, pero la UI
          // trabaja con 4 estados; se normaliza al bajar para
          // que la incidencia no quede atrapada en un estado
          // sin transiciones en la app.
          if (m['estado'] == 'en_revision') {
            m['estado'] = 'en_proceso';
          }
          final local = await txn.query(
              'incidencias_local',
              where: 'id = ?',
              whereArgs: [m['id']]);
          if (local.isNotEmpty &&
              local.first['sync_estado'] ==
                  'pending') {
            // YS-4: si ESTA fila lleva retenida > 7 días, su
            // copia del servidor se aparta a cuarentena y el
            // cursor la salta (la fila local sigue 'pending':
            // su op manda, no el pull). Si no, retención
            // normal registrada.
            if (ret.esCuarentena('${m['id']}')) {
              await _db.guardarCuarentenaIncidenciaEn(txn,
                  tabla: 'incidencias',
                  filaId: '${m['id']}',
                  seq: seq,
                  payloadJson: jsonEncode(m),
                  motivo: 'conflicto_local_pendiente',
                  retenidaDesde: ret.registroPrevio?.desde,
                  caducadaEn: isoHabana(ahoraHabana()));
              ret.cuarentenaAplicada = true;
              // H10 (revisión de Argón al Yunque de Sync): el
              // avance respeta la bandera pegajosa, como la
              // rama normal — si OTRA fila de esta página quedó
              // retenida antes (seq menor), el cursor NO salta
              // por encima de ella: la apartada ya quedó en
              // cuarentena (inserción idempotente) y se
              // re-pedirá cuando la retenida se resuelva.
              // 1.32 (F-20): la bandera ahora es de la CORRIDA
              // entera (huboConflictoCorrida), no de la página.
              if (!huboConflictoCorrida && seq > maxSeq) maxSeq = seq;
              continue;
            }
            // Argón: congelar avance de maxSeq ante conflicto,
            // pero seguir aplicando las demás filas.
            huboConflictoCorrida = true;
            ret.anotarRetencion(
                '${m['id']}', seq, 'conflicto_local_pendiente');
            continue;
          }
          if (!huboConflictoCorrida &&
              seq > maxSeq) {
            maxSeq = seq;
          }
          final vRemota =
              (m['version'] as num?)?.toInt() ?? 1;
          final vLocal = local.isEmpty
              ? 0
              : ((local.first['version'] as num?)
                      ?.toInt() ??
                  1);
          if (vRemota > vLocal) {
            if (local.isNotEmpty) {
              // Argón: actualizar también el mirror para no dejarlo
              // desactualizado.
              await txn.insert(
                  'incidencias_mirror',
                  {
                    'id': m['id'],
                    'tipo': m['tipo'] ?? 'sync',
                    'entidad': m['entidad'],
                    'entidad_id':
                        (m['entidad_id'] as num?)?.toInt(),
                    'visibilidad':
                        m['visibilidad'] ?? 'compartida',
                    'tipo_id': m['tipo_id'],
                    'descripcion': m['descripcion'],
                    'detalle': _detalleIncidenciaTexto(m['detalle']),
                    'estado':
                        m['estado'] ?? 'pendiente',
                    'asignado_a': m['asignado_a'],
                    'prioridad': m['prioridad'],
                    'fecha_limite':
                        m['fecha_limite'],
                    'ubicacion': m['ubicacion'],
                    'creada_por': m['creada_por'],
                    'creada_en': m['creada_en'],
                    'resuelta_por':
                        m['resuelta_por'],
                    'resuelta_en':
                        m['resuelta_en'],
                    'nota_resolucion':
                        m['nota_resolucion'],
                    'version': vRemota,
                    'actualizada_en':
                        m['actualizada_en'],
                    'sync_seq': seq,
                  },
                  conflictAlgorithm:
                      ConflictAlgorithm.replace);
              await txn.update(
                  'incidencias_local', {
                'entidad': m['entidad'],
                'entidad_id':
                    (m['entidad_id'] as num?)?.toInt(),
                'visibilidad':
                    m['visibilidad'] ?? 'compartida',
                'tipo_id': m['tipo_id'],
                'descripcion':
                    m['descripcion'],
                'detalle': _detalleIncidenciaTexto(m['detalle']),
                'estado':
                    m['estado'] ?? 'pendiente',
                'asignado_a': m['asignado_a'],
                'prioridad': m['prioridad'],
                'fecha_limite':
                    m['fecha_limite'],
                'ubicacion': m['ubicacion'],
                'resuelta_por':
                    m['resuelta_por'],
                'resuelta_en':
                    m['resuelta_en'],
                'nota_resolucion':
                    m['nota_resolucion'],
                'version': vRemota,
                'actualizado_en':
                    m['actualizada_en'],
                'sync_estado': 'synced',
              },
                  where: 'id = ?',
                  whereArgs: [m['id']]);
            } else {
              final vals = {
                'id': m['id'],
                'tipo': m['tipo'] ?? 'sync',
                'entidad': m['entidad'],
                'entidad_id':
                    (m['entidad_id'] as num?)?.toInt(),
                'visibilidad':
                    m['visibilidad'] ?? 'compartida',
                'tipo_id': m['tipo_id'],
                'descripcion':
                    m['descripcion'],
                'detalle': _detalleIncidenciaTexto(m['detalle']),
                'estado':
                    m['estado'] ?? 'pendiente',
                'asignado_a': m['asignado_a'],
                'prioridad':
                    m['prioridad'] ?? 'media',
                'fecha_limite':
                    m['fecha_limite'],
                'ubicacion': m['ubicacion'],
                'creada_por':
                    m['creada_por'],
                'creada_en':
                    m['creada_en'],
                'resuelta_por':
                    m['resuelta_por'],
                'resuelta_en':
                    m['resuelta_en'],
                'nota_resolucion':
                    m['nota_resolucion'],
                'version': vRemota,
              };
              await txn.insert(
                  'incidencias_mirror',
                  {
                    ...vals,
                    'actualizada_en':
                        m['actualizada_en'],
                    'sync_seq': seq,
                  },
                  conflictAlgorithm:
                      ConflictAlgorithm.replace);
              // Sol #7: materializar también en local (synced)
              // para que las FK de fotos/comentarios funcionen.
              await txn.insert(
                  'incidencias_local',
                  {
                    ...vals,
                    'sync_estado': 'synced',
                  },
                  conflictAlgorithm:
                      ConflictAlgorithm.replace);
            }
          } else if (vRemota <= vLocal && local.isNotEmpty) {
            // 1.39 (Argón M4A-08): misma versión en local y
            // en el servidor, pero el ESPEJO puede no tener
            // la fila — una incidencia creada en local con
            // version=1 nunca entraba al espejo porque las
            // dos ramas de población vivían dentro de
            // vRemota > vLocal. Se puebla el espejo con el
            // dato del servidor; el local NO se toca (su
            // versión ya es la vigente).
            // 1.50 (A1-22·c): la rama cubre también
            // vRemota < vLocal con local NO pendiente (el
            // pendiente se retuvo arriba): no había rama y
            // el espejo quedaba sin poblar — el manifiesto
            // veía la fila ausente/vieja, forzaba
            // re-descarga y la re-descarga volvía a no
            // poblarla: bucle de divergencia. Poblar el
            // espejo con el dato del SERVIDOR (su versión
            // manda en el espejo) rompe el bucle sin tocar
            // el local.
            await txn.insert(
                'incidencias_mirror',
                {
                  'id': m['id'],
                  'tipo': m['tipo'] ?? 'sync',
                  'entidad': m['entidad'],
                  'entidad_id':
                      (m['entidad_id'] as num?)?.toInt(),
                  'visibilidad':
                      m['visibilidad'] ?? 'compartida',
                  'tipo_id': m['tipo_id'],
                  'descripcion': m['descripcion'],
                  'detalle':
                      _detalleIncidenciaTexto(m['detalle']),
                  'estado': m['estado'] ?? 'pendiente',
                  'asignado_a': m['asignado_a'],
                  'prioridad': m['prioridad'],
                  'fecha_limite': m['fecha_limite'],
                  'ubicacion': m['ubicacion'],
                  'creada_por': m['creada_por'],
                  'creada_en': m['creada_en'],
                  'resuelta_por': m['resuelta_por'],
                  'resuelta_en': m['resuelta_en'],
                  'nota_resolucion': m['nota_resolucion'],
                  'version': vRemota,
                  'actualizada_en': m['actualizada_en'],
                  'sync_seq': seq,
                },
                conflictAlgorithm: ConflictAlgorithm.replace);
          }
        }
        // Ajuste Argón 1.28 (hallazgo #1): ver
        // _pullTiposIncidencia.
        await _db.setWatermarkTablaEn(txn, 'incidencias', maxSeq);
      });
        total += rows.length;
        if (rows.length < 100 || maxSeqPagina <= cursorCorrida) {
          // H4: página corta = no quedan filas sobre el
          // watermark: fin del flujo.
          if (rows.length < 100) finDeFlujo = true;
          break;
        }
        // F-20: la corrida sigue paginando con su cursor; el
        // persistido solo recoge lo comiteado (topado en la
        // primera retenida por huboConflictoCorrida).
        cursorCorrida = maxSeqPagina;
        wm = maxSeq;
      }
      AppLog.info('sync', 'pull_inc_ok', d: 'n=$total');
      // v1.3.1 (Argón pull r2): limpiar error por tabla.
      await _db.setMeta('wm_err_incidencias', '');
      // 1.39 (Argón M4A-08): la bandera del manifiesto se
      // limpia solo con la re-descarga consumida hasta el
      // fin del flujo; si la pasada se cortó (conflicto,
      // página retenida), sobrevive para el próximo ciclo.
      // SYNC-1 A-06: la condición gana !huboConflictoCorrida
      // — su propio comentario ya lo prometía («si la pasada
      // se cortó (conflicto…)») pero el código limpiaba la
      // bandera también con conflicto: la re-descarga se daba
      // por consumida sin haber visto el flujo entero limpio.
      if (forzarCompletaIncidencias &&
          finDeFlujo &&
          !huboConflictoCorrida) {
        // SYNC-1 A-06 (purga de fantasmas): el pull solo hace
        // upsert — una incidencia BORRADA en el servidor no
        // desaparecía jamás del espejo local. Con la pasada
        // forzada completa limpia (desde 0, fin del flujo,
        // sin conflictos), lo que el espejo tenga y el
        // servidor ya no enseñe es un fantasma: se borra,
        // protegiendo las filas con trabajo local pendiente
        // (su op manda, no el espejo).
        // 1.48 (F1C-32): la bandera solo se consume si la
        // purga corrió bien — antes _purgarFantasmasIncidencias
        // tragaba su propio fallo («nunca lanza») y el llamador
        // limpiaba la bandera igual: los fantasmas quedaban y
        // ninguna pasada completa futura los purgaba.
        final purgaOk =
            await _purgarFantasmasIncidencias(vistosServidor);
        if (purgaOk) {
          await _db.setMeta(
              'forzar_redescarga_incidencias_mirror', '');
        }
      }
      return total;
    } catch (e) {
      AppLog.error(
          'sync', 'pull_inc_fallo', d: '$e');
      // v1.3.1 (Argón pull r2): guardar error por tabla para el diagnóstico.
      await _guardarErrorTablaSeguro('wm_err_incidencias', e);
      // Argón B2: rethrow para que pull() detecte el fallo.
      rethrow;
    } finally {
      // H11 (revisión de Argón al Yunque de Sync): el cierre
      // de retenciones va en finally. Cada página comitea por
      // separado (watermark y cuarentena dentro de su
      // transacción): si la petición de la página siguiente
      // lanza por red, el cierre debe correr igual, con el
      // watermark vigente al fallar — si no, la retención
      // anotada en una página ya comiteada nunca se persiste
      // (su reloj de 7 días no empieza) y una cuarentena ya
      // aplicada no limpia su meta ni deja bitácora.
      // _cerrarRetencionesPull es defensiva (try/catch
      // propio): segura en un finally.
      await _cerrarRetencionesPull('incidencias', ret, wm,
          finDeFlujo: finDeFlujo);
    }
  }

  /// SYNC-1 A-06: purga de fantasmas de `incidencias_mirror`
  /// tras una pasada forzada completa limpia de
  /// [_pullIncidencias]: borra del espejo las filas que el
  /// servidor ya no enseña (borradas aguas arriba), salvo las
  /// que tengan trabajo local 'pending' en `incidencias_local`
  /// (su op manda y su copia no es un fantasma). Con el
  /// conjunto visto vacío, el espejo entero es fantasma
  /// (misma protección). Nunca lanza: la purga es autocura,
  /// no un paso del que dependa la pasada.
  /// G-INT-11: los sobrantes se calculan en Dart
  /// ([fantasmasIncidencias]) y se borran en lotes de ≤500.
  /// La versión anterior armaba un DELETE con un '?' por
  /// cada id visto: con ≥1.000 incidencias vistas, un
  /// SQLite anterior a 3.32 (límite de 999 variables) hacía
  /// fallar la purga en CADA pasada completa y los
  /// fantasmas nunca se limpiaban en ese aparato.
  /// 1.48 (F1C-32): devuelve true si la purga corrió sin
  /// fallos — el llamador solo consume la bandera de
  /// re-descarga con la purga hecha.
  Future<bool> _purgarFantasmasIncidencias(
      Set<Object?> vistosServidor) async {
    try {
      final d = await _db.db;
      final espejo =
          await d.query('incidencias_mirror', columns: ['id']);
      final pendientes = await d.query('incidencias_local',
          columns: ['id'], where: "sync_estado = 'pending'");
      final sobrantes = fantasmasIncidencias(
        idsEspejo: espejo.map((f) => f['id']),
        vistosServidor: vistosServidor,
        idsPendientesLocales: pendientes.map((f) => f['id']),
      );
      // 1.48 (F1C-31): la purga también limpia incidencias_local
      // — la UI lee ESA tabla, no el espejo: un fantasma solo
      // borrado del espejo seguía visible en la lista para
      // siempre, con sus hijos satisfaciendo los chequeos de
      // padre de los pulls hijos. Solo filas 'synced' (las
      // 'pending' están protegidas: su op manda).
      final localesSynced = await d.query('incidencias_local',
          columns: ['id'], where: "sync_estado = 'synced'");
      final idsPendientes =
          pendientes.map((f) => '${f['id']}').toSet();
      // FIX-A06: la comparación va en TEXTO, como en
      // fantasmasIncidencias (G-INT-11). vistosServidor trae
      // los ids del JSON del servidor (int: 1) y las tablas
      // incidencias_local/incidencias_mirror tienen id TEXT
      // (la fila vuelve como String: '1'): con contains()
      // crudo, int 1 != String '1' y la fila VIVA del
      // servidor se clasificaba fantasma y se purgaba del
      // espejo y del local en la misma pasada que la bajó.
      final vistosTxt = <String>{
        for (final v in vistosServidor)
          if (v != null) v.toString(),
      };
      final sobrantesLocal = <Object?>[
        for (final f in localesSynced)
          if (!vistosTxt.contains('${f['id']}') &&
              !idsPendientes.contains('${f['id']}'))
            '${f['id']}',
      ];
      final aBorrar = <Object?>{
        ...sobrantes,
        ...sobrantesLocal,
      }.toList();
      for (var i = 0; i < aBorrar.length; i += 500) {
        final lote = aBorrar.sublist(i,
            i + 500 > aBorrar.length ? aBorrar.length : i + 500);
        final marcas = List.filled(lote.length, '?').join(',');
        await d.delete('incidencias_mirror',
            where: 'id IN ($marcas)', whereArgs: lote);
        await d.delete('incidencias_local',
            where: "id IN ($marcas) AND sync_estado = 'synced'",
            whereArgs: lote);
        // Hijos del fantasma: sin padre, no deben seguir
        // satisfaciendo los chequeos de los pulls hijos.
        await d.delete('incidencias_comentarios',
            where: 'incidencia_id IN ($marcas)', whereArgs: lote);
        await d.delete('incidencias_fotos',
            where: 'incidencia_id IN ($marcas)', whereArgs: lote);
      }
      return true;
    } catch (e) {
      AppLog.error('sync', 'purga_fantasmas_incidencias', d: '$e');
      return false;
    }
  }

  /// Argón A2: descarga comentarios de incidencias desde Supabase.
  Future<int> _pullIncidenciasComentarios({CorteManifiesto? corte}) async {
    var wm = await _db.getWatermarkTabla(
        'incidencias_comentarios');
    var total = 0;
    // YS-4: contabilidad de retenciones de esta pasada.
    final ret =
        await _abrirRetencionesPull('incidencias_comentarios');
    // H4: ¿la pasada alcanzó el fin del flujo del servidor?
    var finDeFlujo = false;
    // 1.32 (O2F2S, adjudicación F-20): cursor de la corrida
    // separado del persistido + congelamiento por corrida
    // (ver _pullIncidencias).
    var cursorCorrida = wm;
    var huboHuerfanoCorrida = false;
    try {
      // 1.28 (M1-A8/R1M1-H4): paginación real (ver
      // _pullTiposIncidencia): seguir hasta página corta/vacía.
      while (true) {
      // SYNC-1 A-06: guarda de lock vivo y corte por página.
      _exigirLockVivo();
      if (corte != null && corte.agotado) break;
      final r = await _getAuth(Uri.parse(
          '$_base/rest/v1/sync_incidencias_comentarios?sync_seq=gt.$cursorCorrida'
          '&order=sync_seq&limit=100'));
      if (r.statusCode == 404) return total; // Argón: tabla no desplegada
    if (r.statusCode != 200) {
        throw Exception(
            'pull_inc_comentarios HTTP ${r.statusCode}');
      }
      final rows = jsonDecode(r.body) as List;
      if (rows.isEmpty) {
        finDeFlujo = true; // H4: nada sobre el watermark.
        break;
      }
      final d = await _db.db;
      var maxSeq = wm;
      // F-20: máximo visto en la página (cursor de corrida).
      var maxSeqPagina = cursorCorrida;
      await d.transaction((txn) async {
        for (final row in rows) {
          final m =
              Map<String, dynamic>.from(
                  row as Map);
          final seq =
              (m['sync_seq'] as num?)
                      ?.toInt() ??
                  0;
          if (seq > maxSeqPagina) maxSeqPagina = seq;
          // v1.3.1 (Alto #3, corrección Argón): descartar comentarios
          // privados en teléfonos no-dueño. OJO: actualizar maxSeq ANTES
          // del continue para que el watermark avance — si no, el cursor
          // se congela en este registro para siempre.
          // 1.32 (F-20): el avance respeta el congelamiento
          // de la corrida — si una huérfana quedó retenida
          // antes, ni el descarte salta por encima de ella
          // (se re-descarta en la próxima pasada, sin costo).
          final esPrivado = m['es_privado'] == true || m['es_privado'] == 1;
          if (esPrivado && !_auth.isAdmin) {
            if (!huboHuerfanoCorrida && seq > maxSeq) maxSeq = seq;
            continue;
          }
          // v1.3.1 (C3): verificar que el padre exista (FK con PRAGMA ON).
          final padre = await txn.query('incidencias_local',
              columns: ['id'],
              where: 'id = ?',
              whereArgs: [m['incidencia_id']],
              limit: 1);
          if (padre.isEmpty) {
            // v1.3.1 (Alto #3, corrección Argón): si el usuario no es dueño
            // y el padre no está en local, es una incidencia privada que el
            // servidor debió filtrar. NO retener el watermark (congelaría el
            // pull para siempre); avanzar el cursor y descartar.
            if (!_auth.isAdmin) {
              // F-20: tampoco este descarte salta una retenida
              // previa de la corrida.
              if (!huboHuerfanoCorrida && seq > maxSeq) maxSeq = seq;
              continue;
            }
            // YS-4: huérfana retenida > 7 días → cuarentena y
            // el cursor la salta (su padre nunca llegó; la
            // fila no se pierde: queda apartada e inspeccionable).
            if (ret.esCuarentena('${m['id']}')) {
              await _db.guardarCuarentenaIncidenciaEn(txn,
                  tabla: 'incidencias_comentarios',
                  filaId: '${m['id']}',
                  seq: seq,
                  payloadJson: jsonEncode(m),
                  motivo: 'padre_ausente',
                  retenidaDesde: ret.registroPrevio?.desde,
                  caducadaEn: isoHabana(ahoraHabana()));
              ret.cuarentenaAplicada = true;
              // H10: sin saltar una huérfana retenida antes en
              // la misma página (ver _pullIncidencias).
              // 1.32 (F-20): la bandera es de la corrida.
              if (!huboHuerfanoCorrida && seq > maxSeq) maxSeq = seq;
              continue;
            }
            huboHuerfanoCorrida = true;
            ret.anotarRetencion('${m['id']}', seq, 'padre_ausente');
            continue;
          }
          // BG-10a: creado_en validado con el criterio del
          // Fix #24 (ver creadoEnHijoValido). Sin fecha
          // válida la fila se descarta CON REGISTRO y el
          // watermark avanza (mismo patrón que el descarte
          // de privadas de arriba): guardarla era romper la
          // inserción (columna NOT NULL) o dejar que el
          // lector la leyera como «hoy».
          final creadoEnOk = creadoEnHijoValido(m['creado_en']);
          if (creadoEnOk == null) {
            AppLog.error('sync', 'pull_hijo_sin_fecha',
                d: 'tabla=incidencias_comentarios '
                    'id=${m['id']} creado_en=${m['creado_en']}');
            // 1.39 (Argón M4A-12): este descarte es POR
            // CURSOR (el watermark avanza y la fila no
            // vuelve), NO una retención: anotarlo robaba
            // el hueco único de anotarRetencion a una
            // retención real posterior de la misma
            // pasada, que perdía su reloj de
            // caducidad/cuarentena. La visibilidad del
            // descarte queda en la bitácora de arriba.
            if (!huboHuerfanoCorrida && seq > maxSeq) maxSeq = seq;
            continue;
          }
          if (!huboHuerfanoCorrida && seq > maxSeq) maxSeq = seq;
          await txn.insert(
            'incidencias_comentarios',
            {
              'id': m['id'],
              'incidencia_id':
                  m['incidencia_id'],
              'texto': m['texto'],
              'creado_por': m['creado_por'],
              'creado_en': creadoEnOk,
              'sync_estado': 'synced',
            },
            conflictAlgorithm:
                ConflictAlgorithm.replace,
          );
        }
        // Ajuste Argón 1.28 (hallazgo #1): ver
        // _pullTiposIncidencia.
        await _db.setWatermarkTablaEn(
            txn, 'incidencias_comentarios', maxSeq);
      });
        total += rows.length;
        if (rows.length < 100 || maxSeqPagina <= cursorCorrida) {
          // H4: página corta = fin del flujo (ver
          // _pullIncidencias).
          if (rows.length < 100) finDeFlujo = true;
          break;
        }
        // F-20: cursor de corrida / persistido topado.
        cursorCorrida = maxSeqPagina;
        wm = maxSeq;
      }
      // v1.3.1 (Argón pull r2): limpiar error por tabla.
      await _db.setMeta('wm_err_incidencias_comentarios', '');
      return total;
    } catch (e) {
      AppLog.error(
          'sync', 'pull_inc_com_fallo',
          d: '$e');
      // v1.3.1 (Argón pull r2): guardar error por tabla para el diagnóstico.
      await _guardarErrorTablaSeguro('wm_err_incidencias_comentarios', e);
      rethrow;
    } finally {
      // H11: cierre de retenciones garantizado (ver
      // _pullIncidencias).
      await _cerrarRetencionesPull(
          'incidencias_comentarios', ret, wm,
          finDeFlujo: finDeFlujo);
    }
  }

  /// AA3 H2: el detalle baja como jsonb (Map si es objeto, String si
  /// es texto); la columna local es TEXT: el objeto se guarda como su
  /// JSON y el texto tal cual.
  String? _detalleIncidenciaTexto(dynamic v) {
    if (v == null) return null;
    if (v is String) return v;
    if (v is Map || v is List) return jsonEncode(v);
    return v.toString();
  }

  /// AA3 H7: descarga las fotos de incidencias. El puente las publica
  /// (sync_incidencias_fotos) y la pantalla de detalle ya sabe
  /// mostrarlas vía FotoCache desde storage_path, pero ningún pull las
  /// bajaba: una foto solo se veía en el teléfono que la tomó.
  /// Mismo patrón que comentarios: padre ausente = incidencia no
  /// visible en este teléfono (no-dueño descarta y avanza; dueño
  /// retiene el cursor para no perderla).
  Future<int> _pullIncidenciasFotos({CorteManifiesto? corte}) async {
    var wm =
        await _db.getWatermarkTabla('incidencias_fotos');
    var total = 0;
    // YS-4: contabilidad de retenciones de esta pasada.
    final ret = await _abrirRetencionesPull('incidencias_fotos');
    // H4: ¿la pasada alcanzó el fin del flujo del servidor?
    var finDeFlujo = false;
    // 1.32 (O2F2S, adjudicación F-20): cursor de la corrida
    // separado del persistido + congelamiento por corrida
    // (ver _pullIncidencias).
    var cursorCorrida = wm;
    var huboHuerfanoCorrida = false;
    try {
      // 1.28 (M1-A8/R1M1-H4): paginación real (ver
      // _pullTiposIncidencia): seguir hasta página corta/vacía.
      while (true) {
      // SYNC-1 A-06: guarda de lock vivo y corte por página.
      _exigirLockVivo();
      if (corte != null && corte.agotado) break;
      final r = await _getAuth(Uri.parse(
          '$_base/rest/v1/sync_incidencias_fotos?sync_seq=gt.$cursorCorrida'
          '&order=sync_seq&limit=100'));
      if (r.statusCode == 404) return total; // tabla no desplegada
      if (r.statusCode != 200) {
        throw Exception(
            'pull_inc_fotos HTTP ${r.statusCode}');
      }
      final rows = jsonDecode(r.body) as List;
      if (rows.isEmpty) {
        finDeFlujo = true; // H4: nada sobre el watermark.
        break;
      }
      final d = await _db.db;
      var maxSeq = wm;
      // F-20: máximo visto en la página (cursor de corrida).
      var maxSeqPagina = cursorCorrida;
      await d.transaction((txn) async {
        for (final row in rows) {
          final m =
              Map<String, dynamic>.from(row as Map);
          final seq =
              (m['sync_seq'] as num?)?.toInt() ?? 0;
          if (seq > maxSeqPagina) maxSeqPagina = seq;
          final padre = await txn.query('incidencias_local',
              columns: ['id'],
              where: 'id = ?',
              whereArgs: [m['incidencia_id']],
              limit: 1);
          if (padre.isEmpty) {
            if (!_auth.isAdmin) {
              // F-20: el descarte no salta una retenida
              // previa de la corrida.
              if (!huboHuerfanoCorrida && seq > maxSeq) maxSeq = seq;
              continue;
            }
            // YS-4: huérfana retenida > 7 días → cuarentena y
            // el cursor la salta.
            if (ret.esCuarentena('${m['id']}')) {
              await _db.guardarCuarentenaIncidenciaEn(txn,
                  tabla: 'incidencias_fotos',
                  filaId: '${m['id']}',
                  seq: seq,
                  payloadJson: jsonEncode(m),
                  motivo: 'padre_ausente',
                  retenidaDesde: ret.registroPrevio?.desde,
                  caducadaEn: isoHabana(ahoraHabana()));
              ret.cuarentenaAplicada = true;
              // H10: sin saltar una huérfana retenida antes en
              // la misma página (ver _pullIncidencias).
              // 1.32 (F-20): la bandera es de la corrida.
              if (!huboHuerfanoCorrida && seq > maxSeq) maxSeq = seq;
              continue;
            }
            huboHuerfanoCorrida = true;
            ret.anotarRetencion('${m['id']}', seq, 'padre_ausente');
            continue;
          }
          // BG-10a: mismo criterio que en comentarios —
          // el `?? ''` histórico guardaba una fecha vacía
          // que los lectores trataban como «sin fecha =
          // hoy». Sin fecha válida: descarte con registro
          // y el watermark avanza.
          final creadoEnFotoOk =
              creadoEnHijoValido(m['creado_en'] ?? m['creada_en']);
          if (creadoEnFotoOk == null) {
            AppLog.error('sync', 'pull_hijo_sin_fecha',
                d: 'tabla=incidencias_fotos '
                    'id=${m['id']} creado_en=${m['creado_en']}');
            // 1.39 (Argón M4A-12): descarte POR CURSOR,
            // no retención — sin anotarRetencion (ver el
            // gemelo de comentarios): el hueco único de
            // la pasada es para retenciones reales.
            if (!huboHuerfanoCorrida && seq > maxSeq) maxSeq = seq;
            continue;
          }
          if (!huboHuerfanoCorrida && seq > maxSeq) maxSeq = seq;
          await txn.insert(
            'incidencias_fotos',
            {
              'id': m['id'],
              'incidencia_id': m['incidencia_id'],
              'local_path': '',
              'storage_path': m['storage_path'],
              'tipo': m['tipo'] ?? 'evidencia',
              'sync_estado': 'synced',
              'creado_en': creadoEnFotoOk,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
        // Ajuste Argón 1.28 (hallazgo #1): ver
        // _pullTiposIncidencia.
        await _db.setWatermarkTablaEn(
            txn, 'incidencias_fotos', maxSeq);
      });
        total += rows.length;
        if (rows.length < 100 || maxSeqPagina <= cursorCorrida) {
          // H4: página corta = fin del flujo (ver
          // _pullIncidencias).
          if (rows.length < 100) finDeFlujo = true;
          break;
        }
        // F-20: cursor de corrida / persistido topado.
        cursorCorrida = maxSeqPagina;
        wm = maxSeq;
      }
      await _db.setMeta('wm_err_incidencias_fotos', '');
      return total;
    } catch (e) {
      AppLog.error('sync', 'pull_inc_fotos_fallo', d: '$e');
      await _guardarErrorTablaSeguro('wm_err_incidencias_fotos', e);
      rethrow;
    } finally {
      // H11: cierre de retenciones garantizado (ver
      // _pullIncidencias).
      await _cerrarRetencionesPull('incidencias_fotos', ret, wm,
          finDeFlujo: finDeFlujo);
    }
  }

  /// Argón A2: descarga historial de incidencias desde Supabase.
  Future<void> _pullIncidenciasHistorial() async {
    // 1.36 (136-919): esta era la única sub-bajada de
    // incidencias SIN el patrón de sus hermanas (comentarios
    // y fotos): traía UNA sola página de 100 (todo historial
    // posterior quedaba invisible para siempre, con el
    // watermark clavado), no registraba su error en
    // wm_err_incidencias_historial (Salud no podía pintarla)
    // y su contabilidad de retenciones solo se cerraba en
    // los caminos felices (el catch re-lanzaba sin cerrar:
    // las retenciones de la pasada se perdían). Ahora:
    // paginación con cursor de corrida hasta página corta,
    // wm_err_ como las demás y cierre en finally (H11).
    // Sigue SIN llamarse desde _doPull (decisión Argón 1.21:
    // la tabla no está desplegada en Supabase); la función
    // queda correcta para cuando se reactive.
    var wm = await _db.getWatermarkTabla(
        'incidencias_historial');
    // YS-4: contabilidad de retenciones de esta pasada.
    final ret =
        await _abrirRetencionesPull('incidencias_historial');
    // H4: ¿la pasada alcanzó el fin del flujo del servidor?
    var finDeFlujo = false;
    // F-20: cursor de la corrida separado del persistido +
    // congelamiento por corrida (ver _pullIncidencias).
    var cursorCorrida = wm;
    var huboHuerfanoCorrida = false;
    try {
      while (true) {
        final r = await _getAuth(Uri.parse(
            '$_base/rest/v1/sync_incidencias_historial?sync_seq=gt.$cursorCorrida'
            '&order=sync_seq&limit=100'));
        if (r.statusCode == 404) {
          return; // Argón: tabla no desplegada
        }
        if (r.statusCode != 200) {
          throw Exception(
              'pull_inc_historial HTTP ${r.statusCode}');
        }
        final rows = jsonDecode(r.body) as List;
        if (rows.isEmpty) {
          finDeFlujo = true; // H4: nada sobre el watermark.
          break;
        }
        final d = await _db.db;
        var maxSeq = wm;
        // F-20: máximo visto en la página (cursor de corrida).
        var maxSeqPagina = cursorCorrida;
        await d.transaction((txn) async {
          for (final row in rows) {
            final m =
                Map<String, dynamic>.from(
                    row as Map);
            final seq =
                (m['sync_seq'] as num?)
                        ?.toInt() ??
                    0;
            if (seq > maxSeqPagina) maxSeqPagina = seq;
            // v1.3.1 (C3): verificar que el padre exista (FK con PRAGMA ON).
            final padreH = await txn.query('incidencias_local',
                columns: ['id'],
                where: 'id = ?',
                whereArgs: [m['incidencia_id']],
                limit: 1);
            if (padreH.isEmpty) {
              // YS-4: huérfana retenida > 7 días → cuarentena y
              // el cursor la salta (este pull no distingue por
              // rol: la caducidad es su única salida, como
              // especifica la pieza).
              if (ret.esCuarentena('${m['id']}')) {
                await _db.guardarCuarentenaIncidenciaEn(txn,
                    tabla: 'incidencias_historial',
                    filaId: '${m['id']}',
                    seq: seq,
                    payloadJson: jsonEncode(m),
                    motivo: 'padre_ausente',
                    retenidaDesde: ret.registroPrevio?.desde,
                    caducadaEn: isoHabana(ahoraHabana()));
                ret.cuarentenaAplicada = true;
                // H10: sin saltar una huérfana retenida antes en
                // la misma corrida (ver _pullIncidencias).
                if (!huboHuerfanoCorrida && seq > maxSeq) {
                  maxSeq = seq;
                }
                continue;
              }
              huboHuerfanoCorrida = true;
              ret.anotarRetencion(
                  '${m['id']}', seq, 'padre_ausente');
              continue;
            }
            if (!huboHuerfanoCorrida && seq > maxSeq) {
              maxSeq = seq;
            }
            await txn.insert(
              'incidencias_historial',
              {
                'id': m['id'],
                'incidencia_id':
                    m['incidencia_id'],
                'campo': m['campo'],
                'valor_anterior':
                    m['valor_anterior'],
                'valor_nuevo': m['valor_nuevo'],
                'cambiado_por':
                    m['cambiado_por'],
                'cambiado_en': m['cambiado_en'],
              },
              conflictAlgorithm:
                  ConflictAlgorithm.replace,
            );
          }
          // Ajuste Argón 1.28 (hallazgo #1): ver
          // _pullTiposIncidencia.
          await _db.setWatermarkTablaEn(
              txn, 'incidencias_historial', maxSeq);
        });
        if (rows.length < 100 || maxSeqPagina <= cursorCorrida) {
          // H4: página corta = fin del flujo (ver
          // _pullIncidencias).
          if (rows.length < 100) finDeFlujo = true;
          break;
        }
        // F-20: cursor de corrida / persistido topado.
        cursorCorrida = maxSeqPagina;
        wm = maxSeq;
      }
      // v1.3.1 (Argón pull r2): limpiar error por tabla.
      await _db.setMeta('wm_err_incidencias_historial', '');
    } catch (e) {
      AppLog.error(
          'sync', 'pull_inc_hist_fallo',
          d: '$e');
      // v1.3.1 (Argón pull r2): guardar error por tabla para
      // el diagnóstico, como las demás sub-bajadas.
      await _guardarErrorTablaSeguro('wm_err_incidencias_historial', e);
      rethrow;
    } finally {
      // H11: cierre de retenciones garantizado (ver
      // _pullIncidencias).
      await _cerrarRetencionesPull(
          'incidencias_historial', ret, wm,
          finDeFlujo: finDeFlujo);
    }
  }

  /// v1.3.0: Worker de fotos de incidencias (desacoplado).
  /// Se llama con unawaited() tras el push de metadatos.
  /// Fix #13 (Sol): claim atómico, encolado antes de marcar synced,
  /// y reintentos con backoff en vez de 'error' permanente.
  /// S2 (panel 1.15, decisión de Jc: las fotos no deben retrasar
  /// cobros): las fotos de incidencias suben FUERA del candado de
  /// sync. Antes vivían dentro de _doPush: un cobro nuevo que
  /// llegaba mientras subían fotos esperaba al candado y al
  /// siguiente disparo. Ahora los puntos de entrada las lanzan al
  /// soltar el candado, sin esperarlas. El guard evita dos
  /// subidas en paralelo (el siguiente disparo recoge lo que
  /// quede); se pone en síncrono antes del primer await para que
  /// dos lanzadores en el mismo bloque no entren a la vez (la
  /// lección del mutex de liquidación R4: un await antes de
  /// enlazar rompe la exclusión). Las ops
  /// registrar_foto_incidencia que produce se recogen en el push
  /// siguiente, igual que antes. Las fotos_cola (TUS) no se
  /// tocan: ya ceden por QoS.
  bool _fotosIncidenciasEnCurso = false;

  /// H-12 (1.20): disparo público del worker de fotos de
  /// incidencias para la pantalla de la Cola (reintento manual
  /// tras reactivar las filas en 'error'). Mismo guard
  /// anti-paralelo que el disparo interno.
  void reintentarFotosIncidencias() => _lanzarFotosIncidencias();

  void _lanzarFotosIncidencias() {
    unawaited(_subirFotosIncidenciasConGuarda());
  }

  /// La subida de fotos de incidencias con el guard
  /// anti-paralelo, ESPERABLE: la usan push(esperarIncidencias)
  /// desde los isolates de fondo, donde el disparo unawaited
  /// moriría al retornar el callback sin terminar la subida.
  Future<void> _subirFotosIncidenciasConGuarda() async {
    if (_fotosIncidenciasEnCurso) return;
    _fotosIncidenciasEnCurso = true;
    try {
      await subirFotosIncidencias();
    } on SessionExpired {
      // Yunque 1.36 (C2-02): la SessionExpired que
      // _subirFotoSimple relanza (136-07) ya no se traga
      // el catch genérico: se dispara el cierre de sesión.
      // El lote se aborta a mitad a propósito: con la
      // sesión muerta, las fotos restantes fallarían
      // igual; quedan en su cola para la próxima corrida
      // con sesión viva.
      _sesionVencida();
      AppLog.error('sync', 'fotos_incidencias_sesion_expirada',
          d: 'lote abortado por sesión expirada');
    } catch (e) {
      debugPrint('WARN subirFotosIncidencias falló: $e');
      AppLog.error('sync', 'fotos_incidencias_fallo', d: '$e');
    } finally {
      _fotosIncidenciasEnCurso = false;
    }
  }

  /// Yunque de Sincronización (YS-2, H1-residual de la
  /// revisión de Argón): anota en bitácora, una vez por
  /// corrida del worker que la invoca, las ops en error
  /// EXENTAS de la puerta de la Regla de Hierro (dormidas en
  /// su backoff o envenenadas): el atasco queda visible en
  /// Salud, no silencioso. La exención vive dentro del
  /// conteo ([LocalDb.countPendingOpsNoFoto]) y la comparten
  /// todas las puertas; la ANOTACIÓN sale de CADA worker de
  /// fotos — este, comprobantes y la cola de fotos — como
  /// promete el diseño en localdb: una ventana en la que
  /// solo corran los otros dos ya no deja el intervalo sin
  /// rastro. Defensiva: jamás rompe al worker que la llama.
  Future<void> anotarOpsExentasPuerta() async {
    try {
      final exentas = await _db.opsExentasPuerta();
      if (exentas.isNotEmpty) {
        AppLog.info('sync', 'puerta_ops_exenta',
            d: '${exentas.length} ops en error fuera de la '
                'puerta: ${exentas.map((e) => '${e['tipo']} '
                    '(${e['intentos']} intentos)').join(', ')}');
      }
    } catch (_) {}
  }

  Future<void> subirFotosIncidencias() async {
    final d = await _db.db;
    // 1.28 (M1-A5/R2M1-F2): rescate de reclamos HUÉRFANOS
    // (proceso muerto a mitad de subida) respetando el lease:
    // solo vuelven a 'retry' las 'uploading' cuyo reclamo
    // tenga más de 10 min o no exista. Un reclamo vivo de
    // OTRO isolate jamás se pisa.
    try {
      await _db.rescatarFotosIncidenciasAtascadas();
    } catch (e) {
      // 1.37 (137-21, 08-2): el fallo del rescate se
      // registra — tragárselo sin AppLog dejaba las
      // huérfanas sin rescatar y sin rastro.
      AppLog.error('sync', 'rescate_huerfanas_incidencias_fallo',
          d: '$e');
    }
    // YS-2: anotación de las ops exentas de la puerta, una
    // vez por corrida de este worker (helper compartido:
    // también lo invocan comprobantes y la cola de fotos).
    await anotarOpsExentasPuerta();
    final pendientes = await d.query(
        'incidencias_fotos',
        where: "sync_estado IN ('pending', 'retry')",
        whereArgs: [],
        limit: 5);
    for (final f in pendientes) {
      // Argón P1#1 (auditoría sync 2026-10-29): las fotos de
      // incidencias ceden ante ops_queue como el resto de fotos:
      // si entró un cobro mientras tanto, no se reclama otra foto.
      if (await _db.countPendingOpsNoFoto() > 0) {
        AppLog.aviso('sync', 'foto_inc_pausa_qos',
            d: 'ops pendientes, cediendo red');
        break;
      }
      final fid = '${f['id']}';
      // Claim atómico: solo si sigue en pending/retry.
      // 1.28 (M1-A5): el claim estampa su lease (reclamada_en)
      // para que el rescate no lo confunda con una huérfana.
      final reclamadas = await d.update(
          'incidencias_fotos',
          {
            'sync_estado': 'uploading',
            'reclamada_en': isoHabana(ahoraHabana()),
            'intentos':
                ((f['intentos'] as num?)?.toInt() ?? 0) + 1,
          },
          where: "id = ? AND sync_estado IN ('pending', 'retry')",
          whereArgs: [fid]);
      if (reclamadas == 0) continue; // otro worker la tomó
      try {
        final incidenciaId =
            '${f['incidencia_id']}';
        final localPath =
            '${f['local_path']}';
        final storagePath =
            'incidencias/$incidenciaId/$fid.jpg';
        final file = File(localPath);
        if (!await file.exists()) {
          // Archivo perdido: marcar error definitivo.
          await d.update(
              'incidencias_fotos',
              {'sync_estado': 'error', 'reclamada_en': null},
              where: 'id = ?',
              whereArgs: [fid]);
          continue;
        }
        // H16 (revisión de Argón al Yunque de Sync): la
        // foto se comprime con la política común (máx.
        // 1024 px, JPEG 80) ANTES de subir, como las fotos
        // de clientes — esta vía subía el archivo CRUDO de
        // cámara (varios MB) por el PUT monolítico, y en
        // datos móviles lentos la subida casi siempre
        // moría tras agotar los reintentos y los 5 intentos
        // de la fila. (La migración del transporte a la
        // cola reanudable TUS queda fuera de este lote:
        // mejora diferida, ver el informe de correcciones.)
        final bytes =
            await _comprimirFoto(await file.readAsBytes());
        // Corrección A1-D1 (auditoría 1 de la 1.28): esta
        // subida monolítica era la ÚNICA que no recibía la
        // guarda QoS — durante su PUT (y sus 3 reintentos
        // internos de hasta 120 s) un cobro encolado no la
        // pausaba, violando «las fotos nunca compiten con
        // los cobros». Mismo callback que suplementos (:6375)
        // y que el respaldo de la cola (:6422): la guarda se
        // re-consulta antes de CADA intento dentro de
        // _subirFotoSimple, y si manda parar la foto queda
        // en 'retry' sin quemar el intento de red.
        var ok = false;
        var pausadaQos = false;
        try {
          ok = await _subirFotoSimple(
              storagePath, bytes,
              debePausarPorCobro: () async =>
                  await _db.countPendingOpsNoFoto() > 0);
        } on _PausaQosSimple {
          // Yunque R3-M3-2: la pausa NO es un fallo: la foto
          // vuelve a 'retry' y el lote cede la red, como hace
          // la guarda previa por archivo al inicio del bucle.
          // 1.39 (Argón M4A-10): además se REVIERTE el +1
          // del claim al pausar — R3-M3-2 lo dejaba contar
          // como «el intento de este ciclo» y la aritmética
          // cerraba mal: 4 pausas QoS + 1 fallo real =
          // intentos >= 5 = 'error' definitivo sin haber
          // fallado 5 subidas.
          pausadaQos = true;
        }
        if (pausadaQos) {
          await d.update(
              'incidencias_fotos',
              {
                'sync_estado': 'retry',
                'reclamada_en': null,
                // M4A-10: la pausa no consume cupo — la
                // fila vuelve al contador que traía antes
                // del claim de este ciclo.
                'intentos':
                    (f['intentos'] as num?)?.toInt() ?? 0,
              },
              where: 'id = ?',
              whereArgs: [fid]);
          AppLog.aviso('sync', 'foto_inc_pausa_qos',
              d: 'pausa a mitad de subida; sin quemar intento');
          break;
        }
        if (ok) {
          // Fix #13: encolar metadatos ANTES de marcar synced,
          // todo en una transacción.
          await d.transaction((txn) async {
            await txn.insert('ops_queue', {
              'op_uuid': const Uuid().v4(),
              'tipo': 'registrar_foto_incidencia',
              'payload': jsonEncode({
                'id': fid,
                'incidencia_id': incidenciaId,
                'storage_path': storagePath,
                'tipo': '${f['tipo']}',
              }),
              'estado': 'pendiente',
              'creada_ts':
                  isoHabana(ahoraHabana()), // v1.3.4 (Argón)
              'user_id': AuthService().userId,
              'telegram_id': AuthService().telegramId,
            });
            await txn.update(
                'incidencias_fotos', {
              'storage_path': storagePath,
              'sync_estado': 'synced',
              'reclamada_en': null,
            },
                where: 'id = ?',
                whereArgs: [fid]);
          });
          AppLog.info('sync',
              'foto_inc_ok', d: fid);
        } else {
          // Reintentable: volver a pending (con límite).
          final intentos =
              ((f['intentos'] as num?)?.toInt() ?? 0) + 1;
          await d.update(
              'incidencias_fotos',
              {
                'sync_estado':
                    intentos >= 5 ? 'error' : 'retry',
                'reclamada_en': null,
              },
              where: 'id = ?',
              whereArgs: [fid]);
          AppLog.error('sync',
              'foto_inc_http', d: 'fallo subida');
        }
      } catch (e) {
        // 1.39 (Argón M4A-10): la sesión expirada NO se
        // traga en este catch — _subirFotoSimple la relanza
        // a propósito (136-07) para que la guarda
        // (_subirFotosIncidenciasConGuarda) dispare el
        // cierre de sesión; sin este rethrow, su handler
        // era código muerto para esta vía y el bucle seguía
        // marcando fotos contra la sesión muerta.
        if (e is SessionExpired) {
          // 1.48 (F1C-33): antes de relanzar, la foto en curso
          // se libera como en la pausa QoS — antes quedaba en
          // 'uploading' con lease y solo la rescataba el
          // barrido de huérfanas a los 10 min, invisible al
          // worker tras un re-login rápido y con el intento
          // del claim ya quemado. La expiración no es fallo de
          // la foto: el +1 del claim también se revierte.
          try {
            await d.update(
                'incidencias_fotos',
                {
                  'sync_estado': 'retry',
                  'reclamada_en': null,
                  'intentos': (f['intentos'] as num?)?.toInt() ?? 0,
                },
                where: 'id = ?',
                whereArgs: [fid]);
          } catch (_) {}
          rethrow;
        }
        // Terra #13: respetar límite de intentos también en catch.
        final intentosCatch =
            ((f['intentos'] as num?)?.toInt() ?? 0) + 1;
        await d.update(
            'incidencias_fotos',
            {
              'sync_estado':
                  intentosCatch >= 5 ? 'error' : 'retry',
              'reclamada_en': null,
            },
            where: 'id = ?',
            whereArgs: [fid]);
        AppLog.error(
            'sync', 'foto_inc_fallo', d: '$e');
      }
    }
  }

}

/// 1.28 (M1-A1/R2M1-F1): el ciclo perdió el lock de
/// sincronización a mitad (lo tomó otro isolate). Los puntos
/// de control del motor la lanzan para DETENER el ciclo
/// zombi; los puntos de entrada la capturan y cierran sin
/// sellar éxito (el trabajo restante lo retoma el dueño
/// nuevo o el próximo ciclo).
class _CicloSinLock implements Exception {
  const _CicloSinLock();
  @override
  String toString() => 'ciclo detenido: lock de sync perdido';
}

/// v1.2.9: excepción para errores TUS permanentes (Luna #1).
/// Se distingue de los reintentables para no hacer retry infinito.
class _TusPermanente implements Exception {
  final String message;
  _TusPermanente(this.message);
  @override
  String toString() => message;
}
