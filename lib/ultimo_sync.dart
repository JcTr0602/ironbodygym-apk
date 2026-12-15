/// v1.13.0 (Bloque 4, F4 — CABLEADO REAL según
/// `entregas/CONTRATO_F4_20261024.md`): «teléfonos con sync vieja»
/// desde el espejo del servidor `public.sync_ultimo_sync`.
///
/// - Espejo tipado (NO jsonb): telegram_user_id (PK, llave de
///   merge), nombre, ultimo_sync_at (timestamptz ISO Habana con
///   offset), sync_seq (cursor del pull). Solo el puente escribe;
///   la app NUNCA escribe en este espejo.
/// - Semántica: cuenta solo la op APLICADA (un rechazo NO actualiza
///   la fecha). Usuario sin fila = nunca sincronizó → la pantalla
///   muestra «Sin registro de sync», nunca una fecha inventada.
/// - La app NO reinterpreta la zona: parsea el timestamptz tal cual
///   y muestra «hace X» desde él.
/// - Pull: GET sync_ultimo_sync?sync_seq=gt.<watermark>&order=
///   sync_seq con token authenticated; INSERT OR REPLACE por
///   telegram_user_id (ver SyncEngine._pullUltimoSync).
library;

import 'dart:convert';

import 'app_log.dart';
import 'localdb.dart';
import 'tiempo.dart';

/// Filas locales de ultimo_sync (una por usuario con historial),
/// ordenadas por nombre, CRUZADAS con los usuarios conocidos de
/// la app (meta usuarios_apk): el que no tiene fila sale también,
/// con ultimo_sync_at null, y la pantalla lo muestra como
/// «Sin registro de sync».
/// Corrección panel 1.13 (ALTO): antes se devolvían solo las
/// filas del espejo, así que un teléfono que nunca sincronizó
/// era invisible (salvo que la lista entera estuviera vacía).
/// NO usa ultimo_pull_ts ni contadores de cola (prohibido por el
/// contrato para esta pantalla).
Future<List<Map<String, dynamic>>> ultimoSyncPorTelefono() async {
  final filas = await LocalDb.instance.filasUltimoSync();
  final conFila = <int>{};
  for (final f in filas) {
    final tid = LocalDb.normalizarTelegramId(f['telegram_user_id']);
    if (tid != null) conFila.add(tid);
  }
  final todas = [...filas];
  try {
    final raw = await LocalDb.instance.getMeta('usuarios_apk');
    if (raw != null && raw.isNotEmpty) {
      for (final u in jsonDecode(raw) as List) {
        // 1.28 (M1-A11/F7): fusión POR ELEMENTO. Antes UN try
        // envolvía todo el bucle con casts duros: un solo
        // elemento sucio de usuarios_apk (p. ej. nombre que no
        // sea String) abortaba la fusión ENTERA y todos los
        // entrenadores sin fila de sync desaparecían de la
        // pantalla — la reintroducción por dato sucio del
        // defecto corregido en 1.13. Ahora el elemento sucio
        // se salta solo y los demás se fusionan igual.
        try {
          final m = Map<String, dynamic>.from(u as Map);
          final tid = LocalDb.normalizarTelegramId(m['telegram_id']);
          if (tid == null || conFila.contains(tid)) continue;
          final nombreCrudo = m['nombre']?.toString().trim() ?? '';
          final nombre = nombreCrudo.isNotEmpty
              ? nombreCrudo
              : '${m['username'] ?? ''}';
          if (nombre.isEmpty) continue;
          todas.add({
            'telegram_user_id': tid,
            'nombre': nombre,
            'ultimo_sync_at': null,
          });
        } catch (_) {
          continue;
        }
      }
    }
  } catch (e) {
    // Auditoría 1.21 A-07: este catch mudo podía reintroducir
    // la invisibilidad de entrenadores que el panel 1.13
    // corrigió (si usuarios_apk no se puede leer, esos
    // entrenadores desaparecen de la lista sin señal).
    AppLog.error('ultimo_sync', 'usuarios_apk_ilegible', d: '$e');
  }
  todas.sort((a, b) =>
      '${a['nombre'] ?? ''}'.compareTo('${b['nombre'] ?? ''}'));
  return todas;
}

/// «Hace X» desde un timestamptz ISO Habana con offset, tal cual lo
/// escribe el servidor (ej. 2026-10-24T19:12:33-04:00). La
/// conversión a reloj Habana usa offsetHabana (la misma regla que
/// ahoraHabana), sin reinterpretar la zona del dispositivo.
/// null si el texto no parsea. PURO (recibe [ahora] Habana).
String? haceX(String? ultimoSyncAt, DateTime ahora) {
  if (ultimoSyncAt == null || ultimoSyncAt.isEmpty) return null;
  DateTime utc;
  try {
    utc = DateTime.parse(ultimoSyncAt).toUtc();
  } catch (_) {
    return null;
  }
  // 1.39 (Argón M4A-06): la diferencia se calcula sobre
  // INSTANTES — el del servidor (el texto trae su offset:
  // el instante es exacto) contra el de [ahora] (hora de
  // pared habanera convertida con instanteUtcDeHabana).
  // Antes se reconstruía la pared del servidor y se
  // restaban dos wall-clocks: el resultado saltaba ±1 h
  // al cruzar un cambio de hora y dependía de la zona
  // del dispositivo al reinterpretar los naive.
  final diff = instanteUtcDeHabana(ahora).difference(utc);
  if (diff.isNegative) return 'hace un momento';
  if (diff.inSeconds < 60) return 'hace un momento';
  if (diff.inMinutes < 60) {
    final m = diff.inMinutes;
    return 'hace $m min';
  }
  if (diff.inHours < 24) {
    final h = diff.inHours;
    return 'hace $h h';
  }
  final d = diff.inDays;
  return 'hace $d ${d == 1 ? 'día' : 'días'}';
}

/// Etiqueta completa de una fila para la pantalla F4, o
/// «Sin registro de sync» si no hay fila. PURO.
String etiquetaUltimoSync(Map<String, dynamic>? fila, DateTime ahora) {
  if (fila == null) return 'Sin registro de sync';
  // 1.49 (A1-27·d): un `ultimo_sync_at` ausente es null de
  // verdad, no el literal 'null' interpolado (que «funcionaba»
  // solo porque su parseo fallaba): el resultado es el mismo.
  final crudo = fila['ultimo_sync_at'];
  final hace = crudo == null ? null : haceX('$crudo', ahora);
  if (hace == null) {
    // 1.51 (A1-24·d, decisión del paquete de cierre de la
    // 1.50): un registro PRESENTE pero no parseable no es
    // «sin registro»: es un registro no válido, y la etiqueta
    // lo dice tal cual — no se finge la ausencia del dato.
    if (crudo != null && '$crudo'.isNotEmpty) return 'Registro no válido';
    return 'Sin registro de sync';
  }
  return 'Última sync: $hace';
}

// ---------------------------------------------------------------------------
// 1.23 (W5): alerta de teléfono sin sincronizar
// ---------------------------------------------------------------------------

/// Estado de un teléfono del staff según la antigüedad de su
/// última sync efectiva, medida contra la hora del SERVIDOR
/// (blindaje de Argón): el reloj del dispositivo puede estar
/// mal y fabricar alertas — u ocultarlas.
/// - atrasado: está EN TURNO y su última sync supera el
///   umbral de turno. Es la alerta que importa: puede estar
///   operando sin que su trabajo llegue al servidor.
/// - inactivo: sin turno y más de 24 h sin sincronizar.
/// - sinRegistro: nunca sincronizó (sin fila en el espejo).
/// - sinVerificar: hay registro pero NO hay hora del servidor
///   capturada para medir su antigüedad (1.28, M1-A11/F8): no
///   se afirma ni «al día» ni «atrasado» — el reloj del
///   dispositivo jamás sustituye a la referencia del servidor.
/// - registroInvalido: hay registro pero su texto NO parsea
///   como fecha (1.51, A1-24·d — decisión del paquete de
///   cierre de la 1.50: estado PROPIO, no mapeado a uno
///   existente): el dato existe y está dañado; no es «nunca
///   sincronizó» (sinRegistro) ni «no se pudo medir»
///   (sinVerificar).
enum EstadoSyncTelefono {
  alDia,
  atrasado,
  inactivo,
  sinRegistro,
  sinVerificar,
  registroInvalido
}

/// En turno, media jornada sin una sola operación aplicada ya
/// es señal de problema (la sync efectiva solo se mueve con
/// operaciones aplicadas: es el contrato F4).
const umbralAtrasoEnTurno = Duration(hours: 4);

/// Fuera de turno, el umbral del diseño W5: 24 h.
const umbralInactividad = Duration(hours: 24);

/// Clasificación PURA: trabaja con instantes UTC (la edad es
/// una diferencia de instantes; las zonas no intervienen).
/// [ahoraServidorUtc] puede ser null (aún no se capturó la
/// hora del servidor): con registro presente el resultado es
/// sinVerificar — medir la edad contra el reloj del
/// dispositivo fabricaría u ocultaría alertas (1.28, M1-A11/F8;
/// antes evaluarTelefonosSync caía a DateTime.now()).
EstadoSyncTelefono clasificarSyncTelefono({
  required String? ultimoSyncAt,
  required DateTime? ahoraServidorUtc,
  required bool enTurno,
}) {
  if (ultimoSyncAt == null || ultimoSyncAt.isEmpty) {
    return EstadoSyncTelefono.sinRegistro;
  }
  final u = DateTime.tryParse(ultimoSyncAt)?.toUtc();
  // 1.51 (A1-24·d): texto presente pero NO parseable es un
  // dato CORRUPTO, no ausente: clasifica registroInvalido,
  // su estado propio — en Salud ya no se pinta «Nunca
  // sincronizó» sobre un dato dañado como si no existiera,
  // ni se disfraza de «sin verificar».
  if (u == null) return EstadoSyncTelefono.registroInvalido;
  if (ahoraServidorUtc == null) return EstadoSyncTelefono.sinVerificar;
  var edad = ahoraServidorUtc.toUtc().difference(u);
  if (edad.isNegative) edad = Duration.zero;
  if (enTurno) {
    return edad > umbralAtrasoEnTurno
        ? EstadoSyncTelefono.atrasado
        : EstadoSyncTelefono.alDia;
  }
  return edad > umbralInactividad
      ? EstadoSyncTelefono.inactivo
      : EstadoSyncTelefono.alDia;
}

/// Evaluación completa de los teléfonos del staff para W5 y
/// para el Paso 0 de W2 (delta del panel del Bloque 6): parte
/// de TODAS las filas del espejo y AÑADE a quien está en turno
/// hoy pero NO tiene fila (nunca sincronizó): ese teléfono no
/// puede quedar invisible — en turno y sin registro es un
/// riesgo (sinRegistro), no una ausencia de datos.
/// [ahoraServidorUtc] debe ser la hora calibrada del servidor
/// ([ahoraServidorUltimoSync]).
Future<
    List<
        ({
          int? telegramId,
          Map<String, dynamic>? fila,
          bool enTurno,
          EstadoSyncTelefono estado,
        })>> evaluarTelefonosSync() async {
  final db = LocalDb.instance;
  final filas = await ultimoSyncPorTelefono();
  final h = ahoraHabana();
  String dos(int n) => n.toString().padLeft(2, '0');
  final enTurno = await db.telegramIdsConTurnoAbierto(
      '${h.year}-${dos(h.month)}-${dos(h.day)}');
  // 1.28 (M1-A11/F8): SIN hora del servidor capturada NO se
  // sustituye por el reloj del dispositivo (eso fabricaba u
  // ocultaba alertas, lo que el propio módulo W5 prohíbe):
  // los teléfonos con registro quedan sinVerificar.
  final ahoraSrv = await ahoraServidorUltimoSync();
  final salida = <({
    int? telegramId,
    Map<String, dynamic>? fila,
    bool enTurno,
    EstadoSyncTelefono estado,
  })>[];
  final vistos = <int>{};
  for (final f in filas) {
    final tid = LocalDb.normalizarTelegramId(f['telegram_user_id']);
    if (tid != null) vistos.add(tid);
    final estaEnTurno = tid != null && enTurno.contains(tid);
    salida.add((
      telegramId: tid,
      fila: f,
      enTurno: estaEnTurno,
      estado: clasificarSyncTelefono(
        ultimoSyncAt: f['ultimo_sync_at'] as String?,
        ahoraServidorUtc: ahoraSrv,
        enTurno: estaEnTurno,
      ),
    ));
  }
  for (final tid in enTurno) {
    if (vistos.contains(tid)) continue;
    salida.add((
      telegramId: tid,
      fila: null,
      enTurno: true,
      estado: EstadoSyncTelefono.sinRegistro,
    ));
  }
  return salida;
}

/// La hora del servidor de la última bajada del espejo
/// sync_ultimo_sync (cabecera Date, guardada por el motor en
/// la meta server_timestamp_ultimo_sync), CALIBRADA (delta
/// del panel del Bloque 6): la marca guardada no avanza sola
/// y usarla tal cual CONGELA la antigüedad (un teléfono
/// parecía «al día» para siempre hasta el próximo pull). Se
/// guarda también el instante local de recepción
/// (server_timestamp_recibido_en, UTC real) y el «ahora del
/// servidor» = marca + tiempo transcurrido desde la
/// recepción. Así la referencia avanza entre pulls sin
/// depender del reloj de pared del dispositivo (solo de su
/// avance, que es lo que un reloj desviado sí hace bien).
/// Null si aún no se ha capturado ninguna.
Future<DateTime?> ahoraServidorUltimoSync() async {
  final txt =
      await LocalDb.instance.getMeta('server_timestamp_ultimo_sync');
  if (txt == null || txt.isEmpty) return null;
  final marca = DateTime.tryParse(txt)?.toUtc();
  if (marca == null) return null;
  final recTxt = await LocalDb.instance
      .getMeta('server_timestamp_recibido_en');
  final recibido = recTxt == null || recTxt.isEmpty
      ? null
      : DateTime.tryParse(recTxt)?.toUtc();
  // F1F-33: sin testigo de recepción válido (o con
  // transcurrido negativo) NO hay hora del servidor que
  // afirmar: devolver la marca congelada dejaba teléfonos
  // «al día» para siempre. Null = sinVerificar aguas arriba.
  if (recibido == null) return null;
  final transcurrido = ahoraUtcReal().difference(recibido);
  if (transcurrido.isNegative) return null;
  return marca.add(transcurrido);
}
