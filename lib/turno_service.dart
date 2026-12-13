/// Servicio compartido de apertura/cierre de turno (v1.3.3, plan v2 +
/// auditoría ChatGPT).
///
/// Un solo lugar con las reglas del turno; lo usa el botón rápido del
/// Home. MiTurnoScreen mantiene su flujo propio hasta que se migre.
///
/// Diseño:
/// - turno_id estable (UUID v4) vincula apertura y cierre.
/// - Cierre en dos fases: cerrado_local vs cerrado_sincronizado. El
///   estado "sincronizado" SOLO se marca con evidencia positiva
///   (op en estado 'aplicada'), nunca por mera ausencia en la cola.
/// - fecha_turno con zona America/Havana (DST de Cuba calculado por
///   fecha; sin dependencia externa para no romper el build offline).
/// - Tabla local `turnos` como fuente de verdad (máquina de estados).
/// - pagos_count y total_cobrado = movimientos del DÍA del entrenador
///   (lo que devuelve miTurnoHoy), no solo de la franja que se cierra.
///   Las franjas son informativas; el cuadre es diario.
library;

import 'dart:async';
import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import 'app_log.dart';
import 'auth.dart';
import 'localdb.dart';
import 'negocio.dart';
import 'sync.dart';
import 'tiempo.dart';
import 'turnos_resolucion.dart';

// Reloj oficial (offsetHabana, ahoraHabana, isoHabana, hoyHabanaIso):
// movido a lib/tiempo.dart (v1.3.4, estándar de Argón) para evitar
// import circular (este archivo importa negocio.dart y localdb.dart).

String fechaIsoDe(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// 1.28 (M3-A8): normaliza una fecha para comparar claves
/// naturales de turno: los 10 primeros caracteres si tienen
/// forma de fecha (YYYY-MM-DD); si no, el texto recortado tal
/// cual. El respaldo de la reconciliación comparaba textos
/// CRUDOS: '2026-11-01T00:00:00' contra '2026-11-01' jamás
/// casaban y el respaldo moría en silencio.
String _normFechaTurno(String s) {
  final t = s.trim();
  if (t.length >= 10) {
    final f = t.substring(0, 10);
    if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(f)) return f;
  }
  return t;
}

/// 1.28 (M3-A8): normaliza una franja para la misma
/// comparación: minúsculas y 'mañana' → 'manana' (la grafía
/// canónica interna no lleva ñ).
String _normFranjaTurno(String s) {
  final n = s.trim().toLowerCase().replaceAll('ñ', 'n');
  // 1.50 (A9a-08): el legado 'ma' es 'manana', como ya resuelve
  // tokenFranjaTurno en turnos_resolucion.dart.
  return n == 'ma' ? 'manana' : n;
}

/// Franja del turno según la hora.
///
/// 1.23 (Delta Argón 5ª#5, decisión de Jc «sin franja de
/// noche»): se alinea a la resolución canónica de
/// turnos_resolucion (ventanaFranja: L–V mañana 6–12 y tarde
/// 14–20; sábado solo mañana 7–12; domingo sin franjas) con el
/// colchón de 45 min de la vinculación T1 aplicado a ambos
/// lados de la ventana: una apertura hasta 45 min antes del
/// inicio ya es de esa franja, y un rezagado hasta 45 min
/// después del fin sigue siendo de la suya (abrir a las 12:05
/// entre semana es la mañana rezagada, no la tarde). En los
/// huecos sin franja canónica (madrugada, mediodía entre
/// colchones, sábado por la tarde, domingo) manda el respaldo
/// por hora de PagoDiarioScreen (<12 'manana', ≥12 'tarde'):
/// un turno SIEMPRE puede abrirse. 'noche' deja de emitirse;
/// las filas 'noche' ya existentes en campo quedan como
/// histórico y no se reescriben.
String turnoIdDe(DateTime h) {
  final mins = h.hour * 60 + h.minute;
  for (final f in const ['manana', 'tarde']) {
    final v = ventanaFranja(h, f);
    if (v == null) continue;
    if (mins >= v.inicio - 45 && mins < v.fin + 45) return f;
  }
  return h.hour < 12 ? 'manana' : 'tarde';
}

/// "HH:mm" de un ISO (acepta con o sin offset), SIEMPRE en hora
/// de La Habana. 1.14 (D12): antes se usaba d.hour directo y Dart
/// convierte a la zona del TELÉFONO: un turno guardado 06:53
/// Habana se pintaba 10:53 en un teléfono con otra zona.
/// Con offset explícito (o Z) se convierte el instante a Habana
/// con aHabana(); sin offset, los dígitos ya son wall-clock
/// habanero y se usan tal cual (convertirlos desplazaría dos
/// veces: el parse ingenuo ya los deja como hora local).
String horaCorta(String iso) {
  try {
    final s = iso.trim();
    final d = DateTime.parse(s);
    final conOffset = RegExp(r'(Z|[+-]\d{2}:?\d{2})$').hasMatch(s);
    final h = conOffset ? aHabana(d) : d;
    return '${h.hour.toString().padLeft(2, '0')}:'
        '${h.minute.toString().padLeft(2, '0')}';
  } catch (_) {
    return '';
  }
}

/// 1.28 (M3-B2): resultado de una comprobación de cierres
/// contra el servidor. [ok] = false cuando la RPC no se pudo
/// completar (sin conexión, timeout, RPC ausente): en ese
/// caso ningún conteo significa nada y lo local no cambió.
typedef ResultadoComprobacionCierres = ({
  bool ok,
  int recibidos,
  int marcados,
  int sinCasar,
});

/// 1.36 H-B3 (136-791): el texto de la fase de la sync del
/// cierre para la UI. PURO. 'inactiva' no se pinta ('').
/// Las fases las publica [TurnoService] en
/// [TurnoService.fasesSyncCierre] durante prepararCierre /
/// confirmarCierre: antes los topes de 5 s/3 s y la corrida
/// que seguía en segundo plano no publicaban nada y la UI
/// no podía decir «sigue en segundo plano».
String textoFaseSyncCierre(String fase) {
  return switch (fase) {
    'sincronizando' => 'Sincronizando el cierre…',
    'segundo_plano' =>
      'La sincronización del cierre sigue en segundo plano',
    'completada' => 'Sincronización del cierre completada',
    _ => '',
  };
}

/// 1.49 (A9d-08): la escritura de las excepciones de
/// turnos, ÚNICA: serializar el mapa, encolar la op
/// «ajuste» con uuid propio y volcarlo en los ajustes
/// locales. La llevaban copiada el hub (suplencia) y el
/// calendario de excepciones; cada llamador poda antes
/// con SU criterio y conserva su aviso y su post-paso
/// (el hub dispara la sync; el calendario, no).
/// 1.50 (A9d-19): en DOS FASES, como horario_turnos
/// (P-GES-60) — FASE 1 encola la op: si falla, no se
/// guardó NADA y la excepción sube al llamador. FASE 2
/// vuelca el espejo local en su propio try: si falla, la
/// op YA viajará al servidor, así que NO es un fracaso
/// del guardado — se devuelve `espejoFallo: true` para
/// que el llamador lo avise sin revertir ni decir «no se
/// guardó».
Future<({bool espejoFallo})> persistirExcepcionesTurnos(
    Map<String, Map<String, String?>> excepciones) async {
  final mapa = <String, dynamic>{
    for (final e in excepciones.entries)
      e.key: {
        for (final f in e.value.entries) f.key: f.value,
      },
  };
  await LocalDb.instance.queueOp(
    opUuid: const Uuid().v4(),
    tipo: 'ajuste',
    payload: {'clave': 'horario_excepciones', 'valor': mapa},
  );
  var espejoFallo = false;
  try {
    final aj = await LocalDb.instance.getAjustes();
    aj['horario_excepciones'] = mapa;
    await LocalDb.instance.setAjustes(aj);
  } catch (e) {
    espejoFallo = true;
    AppLog.error('turno_service', 'excepciones_espejo_fallo',
        d: '$e');
  }
  return (espejoFallo: espejoFallo);
}

/// 1.50 (A9d-22): el predicado ÚNICO de exclusión de los
/// selectores de entrenadores (patrón, calendario y
/// suplencias leían `usuarios_apk` con criterios dispares:
/// `bloqueado == true` sin `== 1` en dos sitios, `rol` sin
/// trim en otro): queda fuera quien tenga rol de mando
/// (owner/dueno/dueño/admin, con trim y minúsculas) o
/// esté bloqueado en CUALQUIER codificación del espejo
/// (true, 1, '1', 'true'). PURO.
bool usuarioApkExcluidoDeTurnos(Map<String, dynamic> m) {
  final rol = '${m['rol'] ?? ''}'.trim().toLowerCase();
  if (rol == 'owner' ||
      rol == 'dueno' ||
      rol == 'dueño' ||
      rol == 'admin') {
    return true;
  }
  final b = m['bloqueado'];
  if (b == true || b == 1) return true;
  if (b is String) {
    final t = b.trim().toLowerCase();
    if (t == 'true' || t == '1') return true;
  }
  return false;
}

class TurnoService {
  TurnoService._();
  static final TurnoService instance = TurnoService._();

  final _auth = AuthService();
  final _db = LocalDb.instance;

  // 1.36 H-B3 (136-791): fase vigente de la sync del cierre
  // y su corriente para la UI (ver textoFaseSyncCierre).
  final _fasesSyncCierreCtrl = StreamController<String>.broadcast();
  String _faseSyncCierre = 'inactiva';
  String get faseSyncCierre => _faseSyncCierre;
  Stream<String> get fasesSyncCierre => _fasesSyncCierreCtrl.stream;

  void _ponerFaseSyncCierre(String fase) {
    _faseSyncCierre = fase;
    if (!_fasesSyncCierreCtrl.isClosed) {
      _fasesSyncCierreCtrl.add(fase);
    }
  }

  /// Turno ABIERTO (abierto_local | abierto_sincronizado) del entrenador
  /// logueado para la fecha+franja actuales (hora de La Habana), o null.
  /// Solo para lógica (abrir/cerrar); la UI usa [turnoVisible].
  Future<Map<String, dynamic>?> turnoActual() async {
    final tid = _auth.telegramId;
    if (tid == null) return null;
    final ahora = ahoraHabana();
    final fecha = fechaIsoDe(ahora);
    // Autoauditoría 1.22 #1 (2026-11-03): si la franja del
    // instante no tiene el turno, se busca el abierto de HOY
    // sin franja. turnoIdDe (5-12/12-18/resto) y la franja
    // canónica de turnos_resolucion (6-12/14-20, sáb 7-12 sin
    // tarde, dom sin franja) no coinciden en los bordes: un
    // turno abierto a las 16:00 como «tarde» no se encontraba
    // a las 18:05 («noche») y el cierre de Mi Turno caía al
    // camino legado dejando el turno real abierto (el «cierre
    // de mentira» que T-08 cerraba solo cuando el reloj no
    // había cruzado de franja). Un turno abierto hoy ES el
    // turno actual, abra cuando abra.
    final exacto = await _db.turnoAbierto(fecha, turnoIdDe(ahora), tid);
    if (exacto != null) return exacto;
    return _db.turnoAbiertoDelDia(fecha, tid);
  }

  /// F1F-30: (fecha_turno, turno) de la op de apertura de
  /// un turno_id, leídos de la cola — la evidencia de qué
  /// turno era un id que ya no está en la tabla.
  Future<(String, String)?> _datosAperturaDeTurno(String turnoId) async {
    final d = await _db.db;
    // 1.49 (A9a-04): la coincidencia se resuelve en SQL con
    // json_extract (la fila más reciente, mismo orden
    // creada_ts DESC y misma comparación por texto que el
    // barrido) en vez de decodificar en Dart TODAS las ops
    // apertura_turno hasta dar con el turno.
    try {
      final filas = await d.rawQuery(
          "SELECT json_extract(payload, '\$.fecha_turno') AS f, "
          "json_extract(payload, '\$.turno') AS t "
          "FROM ops_queue WHERE tipo = 'apertura_turno' "
          "AND CAST(json_extract(payload, '\$.turno_id') AS TEXT) = ? "
          'ORDER BY creada_ts DESC LIMIT 1',
          [turnoId]);
      if (filas.isEmpty) return null;
      return ('${filas.first['f']}', '${filas.first['t']}');
    } catch (_) {
      // Sin JSON1 (no esperado): el barrido con jsonDecode
      // fila a fila de siempre, mismo resultado.
      try {
        final filas = await d.query('ops_queue',
            columns: ['payload'],
            where: "tipo = 'apertura_turno'",
            orderBy: 'creada_ts DESC');
        for (final f in filas) {
          try {
            final p =
                jsonDecode('${f['payload']}') as Map<String, dynamic>;
            if ('${p['turno_id']}' == turnoId) {
              return ('${p['fecha_turno']}', '${p['turno']}');
            }
          } catch (_) {}
        }
      } catch (_) {}
      return null;
    }
  }

  /// Último turno de hoy (cualquier estado: abierto, cerrado,
  /// cerrado, no_cerrado). Para que el Home muestre el estado
  /// real y no vuelva a ofrecer "Abrir turno" tras cerrar
  /// (auditoría ChatGPT #1).
  Future<Map<String, dynamic>?> turnoVisible() async {
    final tid = _auth.telegramId;
    if (tid == null) return null;
    final ahora = ahoraHabana();
    final fecha = fechaIsoDe(ahora);
    // Autoauditoría 1.22 #1: mismo respaldo por día que
    // turnoActual (el «último turno de hoy» de la doc de
    // ultimoTurno no puede depender de la franja del instante).
    final exacto = await _db.ultimoTurno(fecha, turnoIdDe(ahora), tid);
    if (exacto != null) return exacto;
    return _db.ultimoTurnoDelDia(fecha, tid);
  }

  /// Turnos abiertos de (fecha, franja) anteriores a la actual, sin
  /// resolver. Para la sección "Turnos pendientes" del Home
  /// (auditoría ChatGPT #2). No cambia estados.
  Future<List<Map<String, dynamic>>> turnosSinResolver() async {
    final tid = _auth.telegramId;
    if (tid == null) return [];
    final ahora = ahoraHabana();
    return _db.turnosSinResolver(tid, fechaIsoDe(ahora), turnoIdDe(ahora));
  }

  /// Abre el turno. Idempotente y canónico (auditoría ChatGPT #1):
  /// - Si ya existe un turno (abierto O cerrado) para
  ///   (fecha_turno, turno, telegram_id), se devuelve su turno_id SIN
  ///   encolar otra apertura.
  /// - Solo se encola la apertura cuando el registro es nuevo.
  /// - Al abrir un turno nuevo, los turnos sin resolver anteriores se
  ///   marcan no_cerrado (acción explícita del usuario, no automática).
  /// Retorna el turno_id canónico.
  /// [cubreA] (F9, 1.20): nombre del titular al que el que
  /// abre está cubriendo hoy (suplente); null = turno propio.
  /// Si el turno ya existía y llega un [cubreA], se actualiza
  /// la marca local y se re-encola la apertura para que el
  /// servidor la actualice también.
  Future<String> abrirTurno({String? cubreA}) async {
    final tid = _auth.telegramId;
    if (tid == null) throw StateError('sin sesión de entrenador');
    final ahora = ahoraHabana();
    final fechaTurno = fechaIsoDe(ahora);
    final turno = turnoIdDe(ahora);
    final idNuevo = const Uuid().v4();
    final horaApertura = isoHabana(ahora);

    // 1.28 (M3-A12): inserción + no_cerrado de los anteriores +
    // encolado de la apertura en UNA transacción
    // (LocalDb.abrirTurnoAtomico). Antes eran tres pasos con
    // awaits: morir entre la inserción y el marcado dejaba dos
    // turnos abiertos el mismo día. Si la transacción falla, la
    // reconciliación de huérfanas sigue siendo la red (re-encola
    // la apertura de un abierto_local sin op).
    final (canonico, creado) = await _db.abrirTurnoAtomico(
      turnoId: idNuevo,
      fechaTurno: fechaTurno,
      turno: turno,
      horaApertura: horaApertura,
      telegramId: tid,
      cubreA: cubreA,
      encolarApertura: (txn) => SyncEngine.instance.registrarAperturaTurno(
        turnoId: idNuevo,
        fechaTurno: fechaTurno,
        turno: turno,
        horaApertura: horaApertura,
        cubreA: cubreA,
        txn: txn,
      ),
    );
    if (!creado) {
      // Ya existía (abierto o cerrado): no duplicar ni
      // re-encolar — SALVO que venga una marca de suplente
      // nueva: la apertura se re-encola con ella y el
      // servidor actualiza solo ese dato.
      // F1F-31: sobre un turno CERRADO no se re-encola
      // ninguna apertura (el servidor podía reabrirlo).
      if (cubreA != null) {
        final fila =
            await _db.ultimoTurno(fechaTurno, turno, tid);
        if ('${fila?['estado'] ?? ''}'.startsWith('abierto')) {
          // 1.50 (A9a-21, ADJ-150-11 acotada): marca local y
          // re-encolado en UNA transacción (patrón de
          // actualizarCubreA); si falla, el error sube: no hay
          // éxito falso tragado por un catch vacío. La apertura
          // local ya existía y no se bloquea: solo falla la
          // marca de suplente.
          final d = await _db.db;
          await d.transaction((txn) async {
            await txn.update('turnos', {'cubre_a': cubreA},
                where: 'turno_id = ?', whereArgs: [canonico]);
            await SyncEngine.instance.registrarAperturaTurno(
              turnoId: canonico,
              fechaTurno: fechaTurno,
              turno: turno,
              horaApertura:
                  '${fila?['hora_apertura'] ?? isoHabana(ahora)}',
              cubreA: cubreA,
              txn: txn,
            );
          });
        }
      }
      return canonico;
    }
    return canonico;
  }

  /// 1.39 (Argón M5-11): actualiza SOLO la marca de suplente
  /// del turno [turnoId] YA abierto (admite null = quitar la
  /// marca). Antes, remarcar llamaba a abrirTurno() con el
  /// reloj de AHORA: remarcar a las 12:50 abría un turno de
  /// TARDE nuevo en vez de tocar el de la mañana, y quitar
  /// la marca era imposible (abrirTurno ignora cubreA null).
  /// Aquí la fila se lee por su id, se actualiza su columna
  /// y la apertura se re-encola con los datos DE LA FILA.
  /// Límite conocido: registrarAperturaTurno omite cubre_a
  /// del payload cuando es null — la limpieza es local y el
  /// servidor conserva su semántica de re-registro.
  Future<void> actualizarCubreA(String turnoId, String? cubreA) async {
    final fila = await _db.getTurno(turnoId);
    if (fila == null) return;
    // F1F-30: solo el dueño del turno (sesión) lo muta.
    final tidSesion = _auth.telegramId;
    // 1.50 (A9a-20): sin sesión NO se muta (fail-closed): antes
    // tid == null saltaba la guarda y tocaba el turno ajeno.
    if (tidSesion == null ||
        LocalDb.normalizarTelegramId(fila['telegram_id']) != tidSesion) {
      return;
    }
    if (!'${fila['estado']}'.startsWith('abierto')) return;
    // F1F-31: escritura local y encolado en UNA transacción
    // (morir entre ambos dejaba la marca solo en local, sin
    // reenvío posible); quitar la marca también viaja
    // (registrarAperturaTurno emite el marcador de limpieza).
    final d = await _db.db;
    await d.transaction((txn) async {
      await txn.update('turnos', {'cubre_a': cubreA},
          where: 'turno_id = ?', whereArgs: [turnoId]);
      await SyncEngine.instance.registrarAperturaTurno(
        turnoId: turnoId,
        fechaTurno: '${fila['fecha_turno']}',
        turno: '${fila['turno']}',
        horaApertura: '${fila['hora_apertura']}',
        cubreA: cubreA,
        txn: txn,
      );
    });
  }

  /// Reconciliación al iniciar / al cargar el Home (auditoría #2/#3):
  /// - Ya NO marca no_cerrado automáticamente (eso solo ocurre al abrir
  ///   un turno nuevo o por acción explícita).
  /// - Re-encola aperturas huérfanas: turno en abierto_local SIN ningún
  ///   registro de op apertura_turno (ni pendiente ni aplicada). Si la
  ///   op existe como 'aplicada', se promueve a abierto_sincronizado
  ///   (evidencia positiva, nunca por ausencia en cola).
  /// - (v25, Argón P2): promueve cierres huérfanos: turno en
  ///   cerrado_local cuya op de cierre ya está 'aplicada' (el sync del
  ///   paso 3 de confirmarCierre falló y se completó después).
  // 1.28 (M3-A5): vuelo único de la reconciliación. El Home la
  // disparaba desde dos sitios (carga principal y refresco al
  // volver del fondo) y cada llamada esperaba la RPC de 12 s en
  // el camino de pintar: dos disparos solapados comparten la
  // MISMA corrida en vez de reconciliar dos veces en paralelo.
  Future<void>? _reconciliacionEnVuelo;
  Future<ResultadoComprobacionCierres>? _reconciliacionServidorEnVuelo;

  Future<void> reconciliarTurnos() {
    final enVuelo = _reconciliacionEnVuelo;
    if (enVuelo != null) return enVuelo;
    late final Future<void> corrida;
    corrida = _reconciliarTurnosInterno().whenComplete(() {
      if (identical(_reconciliacionEnVuelo, corrida)) {
        _reconciliacionEnVuelo = null;
      }
    });
    _reconciliacionEnVuelo = corrida;
    return corrida;
  }

  Future<void> _reconciliarTurnosInterno() async {
    final tid = _auth.telegramId;
    if (tid == null) return;
    try {
      final db = await _db.db;
      final abiertos = await db.query('turnos',
          where: 'telegram_id=? AND estado=?',
          whereArgs: [tid, 'abierto_local']);
      // 1.49 (A9a-05): los estados de op de TODOS los turnos
      // se leen en paralelo ANTES del bucle (lecturas puras);
      // las acciones (marcar, re-encolar) siguen en orden,
      // turno a turno, como antes.
      final estadosApertura = await Future.wait([
        for (final t in abiertos)
          _db.estadoOpTurno('apertura_turno', t['turno_id'] as String),
      ]);
      for (var i = 0; i < abiertos.length; i++) {
        final t = abiertos[i];
        final turnoId = t['turno_id'] as String;
        final estOp = estadosApertura[i];
        if (estOp == 'aplicada') {
          // 1.28 (M3-A1): marca guardada — solo si la fila sigue
          // abierto_local al escribir.
          await _db.marcarEstadoTurnoSi(turnoId, 'abierto_sincronizado',
              desde: {'abierto_local'});
        } else if (estOp == null) {
          // Sin rastro de la op: realmente huérfana → re-encolar.
          try {
            await SyncEngine.instance.registrarAperturaTurno(
              turnoId: turnoId,
              fechaTurno: '${t['fecha_turno']}',
              turno: '${t['turno']}',
              horaApertura: '${t['hora_apertura']}',
              // F9: la marca de suplente local viaja también
              // en la reconciliación de huérfanas.
              cubreA: ('${t['cubre_a'] ?? ''}'.trim().isEmpty)
                  ? null
                  : '${t['cubre_a']}'.trim(),
            );
          } catch (_) {}
        }
        // pendiente/error/enviada/necesita_revision/rechazada: se deja
        // como está; el ciclo normal de sync la procesará.
      }
      final cerrados = await db.query('turnos',
          where: 'telegram_id=? AND estado=?',
          whereArgs: [tid, 'cerrado_local']);
      final estadosCierre = await Future.wait([
        for (final t in cerrados)
          _db.estadoOpTurno('cierre_turno', t['turno_id'] as String),
      ]);
      for (var i = 0; i < cerrados.length; i++) {
        final t = cerrados[i];
        final turnoId = t['turno_id'] as String;
        final estOp = estadosCierre[i];
        if (estOp == 'aplicada') {
          await _db.marcarEstadoTurnoSi(turnoId, 'cerrado_sincronizado',
              desde: {'cerrado_local'});
        } else if (estOp == null) {
          // 1.28 (M3-A1): cierre HUÉRFANO — la fila quedó
          // cerrado_local pero su op no existe (el proceso murió
          // entre el reclamo y el encolado del cierre, hueco que
          // el reclamo atómico de confirmarCierre acota pero no
          // puede hacer imposible si el encolado mismo falla).
          // Se re-encola desde el snapshot persistido con el
          // cierre_op_uuid guardado: el servidor deduplica por
          // op_uuid, así que re-encolar es seguro.
          try {
            final uuidGuardado = t['cierre_op_uuid'] as String?;
            if (uuidGuardado != null && uuidGuardado.isNotEmpty) {
              final snap = jsonDecode('${t['cierre_snapshot'] ?? '{}'}')
                  as Map<String, dynamic>;
              await SyncEngine.instance.registrarCierreTurno(
                opUuid: uuidGuardado,
                fecha: '${t['fecha_turno']}',
                turno: '${t['turno']}',
                totalCobrado:
                    (snap['total_cobrado'] as num?)?.toDouble(),
                pagosCount: (snap['pagos_count'] as num?)?.toInt() ?? 0,
                turnoId: turnoId,
                horaApertura: t['hora_apertura'] as String?,
                horaCierre: t['hora_cierre'] as String?,
                pendientesCount:
                    (snap['pendientes_count'] as num?)?.toInt(),
                pendientesCup:
                    (snap['pendientes_cup'] as num?)?.toDouble(),
                pendientesUsd:
                    (snap['pendientes_usd'] as num?)?.toDouble(),
                revisionCount:
                    (snap['revision_count'] as num?)?.toInt(),
              );
              AppLog.info('turnos', 'cierre_huerfano_reencolado',
                  d: 'turno=$turnoId');
            }
          } catch (_) {}
        }
      }
    } catch (_) {}
    // 1.27 (caso de campo Duany, 2026-11-06): los cierres hechos
    // por OTRA persona (el dueño administrativamente en el
    // servidor) nunca bajan por los espejos — las tablas de
    // turnos son solo-dueño (RLS + tablas prohibidas al
    // entrenador) — y la lista local quedaba «sin cerrar» para
    // siempre (11 turnos fantasma en su Inicio). Se reconcilian
    // aparte contra la RPC de cierres propios. Va FUERA del try
    // anterior y con su propio catch: su fallo jamás toca la
    // reconciliación local de arriba.
    try {
      await reconciliarConServidorDe(tid);
    } catch (_) {}
  }

  /// Reconcilia la lista local con los cierres que constan en el
  /// SERVIDOR para el entrenador logueado (ver
  /// [reconciliarConServidorDe]). Sin sesión no hace nada.
  /// 1.28 (M3-A5): con vuelo único, como [reconciliarTurnos].
  /// 1.28 (M3-B2): devuelve el resultado de la comprobación
  /// para que el botón a demanda («Comprobar cierres con el
  /// servidor») enseñe su verdad; los llamadores de fondo lo
  /// ignoran, como siempre.
  Future<ResultadoComprobacionCierres> reconciliarConServidor() {
    final tid = _auth.telegramId;
    if (tid == null) {
      return Future.value(
          (ok: false, recibidos: 0, marcados: 0, sinCasar: 0));
    }
    final enVuelo = _reconciliacionServidorEnVuelo;
    if (enVuelo != null) return enVuelo;
    late final Future<ResultadoComprobacionCierres> corrida;
    corrida = reconciliarConServidorDe(tid).whenComplete(() {
      if (identical(_reconciliacionServidorEnVuelo, corrida)) {
        _reconciliacionServidorEnVuelo = null;
      }
    });
    _reconciliacionServidorEnVuelo = corrida;
    return corrida;
  }

  /// Trae los cierres PROPIOS desde el servidor: RPC
  /// `mis_cierres_turno` (SECURITY DEFINER; el servidor filtra
  /// por el telegram_id del JWT del llamante, así que un
  /// entrenador solo ve los suyos — los datos de turnos de
  /// otros no salen del servidor). Patrón de RPC de la casa
  /// (Supabase.instance.client.rpc + timeout de 12 s, como en
  /// estado_cuenta.dart y panel_comunidad.dart). Devuelve las
  /// filas crudas [{turno_id, fecha, turno}].
  Future<List<Map<String, dynamic>>> _cierresDelServidor() async {
    final res = await Supabase.instance.client
        .rpc('mis_cierres_turno')
        .timeout(const Duration(seconds: 12));
    final filas = <Map<String, dynamic>>[];
    // Yunque R3-M6-7: una respuesta que NO es una lista es un
    // fallo de contrato, no «sin cierres»: devolver [] aquí
    // hacía que la reconciliación devolviera ok:true con 0
    // recibidos (éxito disfrazado). Se lanza y la
    // reconciliación lo reporta como fallo de lectura.
    if (res is! List) {
      throw StateError('mis_cierres_turno: respuesta no es una lista');
    }
    for (final f in res) {
      if (f is Map) filas.add(Map<String, dynamic>.from(f));
    }
    return filas;
  }

  /// Núcleo de la reconciliación con el servidor, con el
  /// telegram explícito (costura de test, como
  /// [promoverTurnosConEvidencia]; [reconciliarConServidor] y
  /// [reconciliarTurnos] lo envuelven con la sesión).
  ///
  /// Por cada cierre propio que devuelve la RPC: si hay una
  /// fila local de ESTE entrenador sin resolver (abierto_local,
  /// abierto_sincronizado o no_cerrado — los tres estados que
  /// pinta [turnosSinResolver]) con ese turno_id, se marca
  /// cerrado_sincronizado. Respaldo por clave natural
  /// (fecha_turno+turno, única por entrenador): cubre el caso
  /// de que el turno_id canónico del servidor aún no se haya
  /// reconciliado localmente (Argón P1 corre por su carril).
  /// NO crea filas: un cierre sin fila local se ignora.
  ///
  /// El estado cerrado_sincronizado es honesto: el cierre YA
  /// consta en el servidor (la fila de la RPC es la evidencia
  /// positiva, el mismo criterio que la op 'aplicada' del
  /// flujo propio). El origen queda anotado en cierre_snapshot.
  /// cierre_op_uuid queda null a propósito: no hubo op local
  /// de cierre.
  ///
  /// 1.28 (M3-A8): hora_cierre queda NULL en estos cierres. La
  /// RPC no devuelve la hora del cierre administrativo y antes
  /// se rellenaba con la hora de RECONCILIAR: un dato fabricado
  /// que la auditoría silenciosa de turnos usaba para calcular
  /// duraciones, inventando «turnos cortos» que nunca
  /// ocurrieron. Cuándo y por qué se reconcilió ya lo dice el
  /// snapshot ('reconciliado_en').
  ///
  /// 1.28 (M3-A5/A8): las filas locales sin resolver se cargan
  /// UNA vez y los cierres se casan en memoria (antes: una
  /// consulta por cierre). Solo se procesan cierres con fecha
  /// >= hoy − 92 días (ventana generosa frente a los 11 turnos
  /// fantasma del caso Duany; los más viejos se omiten y se
  /// cuentan). El respaldo por clave natural compara textos
  /// NORMALIZADOS en ambos extremos (fecha: los 10 primeros
  /// caracteres con forma de fecha; franja: minúsculas y
  /// 'mañana'→'manana') y NO se aplica a una apertura local
  /// del mismo día: un cierre de hoy sin turno_id casable es
  /// presumiblemente del flujo propio, no un cierre
  /// administrativo que rescatar por la puerta de atrás. La
  /// línea de log resume recibidos/marcados/sin casar/omitidos
  /// para que el respaldo sea observable.
  ///
  /// Offline-first: NUNCA lanza. Red caída, timeout, RPC aún
  /// no desplegada o respuesta rara = no-op con log.
  /// 1.28 (M3-B2): devuelve el resultado de la comprobación
  /// para el botón a demanda; `ok == false` si la RPC falló
  /// (nada local se tocó en ese caso).
  Future<ResultadoComprobacionCierres> reconciliarConServidorDe(
    int tid, {
    Future<List<Map<String, dynamic>>> Function()? traerCierres,
  }) async {
    try {
      final cierres = await (traerCierres ?? _cierresDelServidor)();
      final db = await _db.db;
      const sinResolver =
          "estado IN ('abierto_local','abierto_sincronizado',"
          "'no_cerrado')";
      final locales = await db.query('turnos',
          where: 'telegram_id=? AND $sinResolver', whereArgs: [tid]);
      final porId = <String, Map<String, dynamic>>{
        for (final f in locales) '${f['turno_id']}': f,
      };
      final porClave = <String, Map<String, dynamic>>{};
      for (final f in locales) {
        porClave.putIfAbsent(
            '${_normFechaTurno('${f['fecha_turno']}')}|'
            '${_normFranjaTurno('${f['turno']}')}',
            () => f);
      }
      final ahora = ahoraHabana();
      final hoyIso = hoyHabanaIso();
      // Aritmética de CALENDARIO en UTC (regla de la casa: el
      // DST cubano roba una hora si se resta por Duration).
      final limiteUtc =
          DateTime.utc(ahora.year, ahora.month, ahora.day - 92);
      final limiteIso = '${limiteUtc.year.toString().padLeft(4, '0')}-'
          '${limiteUtc.month.toString().padLeft(2, '0')}-'
          '${limiteUtc.day.toString().padLeft(2, '0')}';
      var marcados = 0;
      var sinCasar = 0;
      var omitidosFecha = 0;
      for (final c in cierres) {
        final turnoIdSrv = '${c['turno_id'] ?? ''}'.trim();
        final fechaSrv = _normFechaTurno('${c['fecha'] ?? ''}');
        final franjaSrv = _normFranjaTurno('${c['turno'] ?? ''}');
        if (fechaSrv.isNotEmpty && fechaSrv.compareTo(limiteIso) < 0) {
          omitidosFecha++;
          continue;
        }
        Map<String, dynamic>? fila;
        if (turnoIdSrv.isNotEmpty) fila = porId[turnoIdSrv];
        if (fila == null &&
            fechaSrv.isNotEmpty &&
            franjaSrv.isNotEmpty &&
            fechaSrv != hoyIso) {
          fila = porClave['$fechaSrv|$franjaSrv'];
        }
        if (fila == null) {
          sinCasar++;
          continue;
        }
        // 1.28 (M3-A1): marca guardada — solo si la fila sigue
        // sin resolver al escribir (otro camino pudo cerrarla
        // en medio: no se pisa su evidencia).
        final n = await _db.marcarEstadoTurnoSi(
          '${fila['turno_id']}',
          'cerrado_sincronizado',
          desde: const {
            'abierto_local',
            'abierto_sincronizado',
            'no_cerrado'
          },
          snapshot: jsonEncode({
            'origen': 'cierre_servidor',
            'reconciliado_en': isoHabana(ahora),
            'turno_id_servidor': turnoIdSrv,
          }),
        );
        if (n > 0) {
          marcados++;
          porId.remove('${fila['turno_id']}');
          porClave.remove(
              '${_normFechaTurno('${fila['fecha_turno']}')}|'
              '${_normFranjaTurno('${fila['turno']}')}');
        } else {
          sinCasar++;
        }
      }
      AppLog.info('turnos', 'cierres_reconciliados_servidor',
          d: 'tid=$tid recibidos=${cierres.length} marcados=$marcados '
              'sin_casar=$sinCasar omitidos_fecha=$omitidosFecha');
      return (
        ok: true,
        recibidos: cierres.length,
        marcados: marcados,
        sinCasar: sinCasar,
      );
    } catch (e) {
      AppLog.aviso('turnos', 'reconciliacion_servidor_fallo', d: '$e');
      return (ok: false, recibidos: 0, marcados: 0, sinCasar: 0);
    }
  }

  /// Tras cada run(): promueve estados con evidencia positiva
  /// (op en 'aplicada', nunca por ausencia en cola).
  /// - abierto_local → abierto_sincronizado (apertura confirmada).
  /// - cerrado_local → cerrado_sincronizado (cierre confirmado).
  ///   (v25, Argón P2): la promoción tardía cubre el caso en que el
  ///   sync del paso 3 de confirmarCierre() falló y se completa después.
  ///   `tiene_incidencias` no bloquea la promoción: es una propiedad de
  ///   negocio independiente del estado de red.
  /// Llamar después de SyncEngine.run().
  Future<void> marcarTurnosSincronizados() async {
    final tid = _auth.telegramId;
    if (tid == null) return;
    await promoverTurnosConEvidencia(tid);
    // v1.3.3 (Argón P1): reconciliar turno_id canónicos al final.
    await reconciliarTurnoIdCanonico();
  }

  /// Núcleo de la promoción, con el telegram explícito (costura
  /// de test; [marcarTurnosSincronizados] lo envuelve con la
  /// sesión y la reconciliación canónica).
  ///
  /// 1.23 AT-13 (panel): la promoción que dispara el callback
  /// tardío de [_syncConTope] NO es global a ciegas: por CADA
  /// turno se exige la evidencia de SU op concreta
  /// ([LocalDb.estadoOpTurno] por tipo + turno_id, solo
  /// 'aplicada'; la ausencia devuelve null y no confirma).
  /// La carrera preparar→confirmar es segura: si el run de
  /// prepararCierre termina DESPUÉS de que confirmarCierre
  /// encoló el cierre, esa op sigue 'pendiente' (el run la
  /// seleccionó antes de existir o ni la vio) y el turno NO se
  /// promueve; promueve el run que de verdad la aplicó o la
  /// reconciliación del Home. Fijado por test en
  /// auditoria_total_at_123_test.dart.
  Future<void> promoverTurnosConEvidencia(int tid) async {
    try {
      final db = await _db.db;
      final abiertos = await db.query('turnos',
          columns: ['turno_id'],
          where: 'telegram_id=? AND estado=?',
          whereArgs: [tid, 'abierto_local']);
      // 1.49 (A9a-05): estados en paralelo antes del bucle;
      // las marcas siguen en orden.
      final estadosApertura = await Future.wait([
        for (final t in abiertos)
          _db.estadoOpTurno('apertura_turno', t['turno_id'] as String),
      ]);
      for (var i = 0; i < abiertos.length; i++) {
        final t = abiertos[i];
        final turnoId = t['turno_id'] as String;
        if (estadosApertura[i] == 'aplicada') {
          // 1.28 (M3-A1): marca guardada por el estado exacto
          // leído: si el turno se movió en medio, no se pisa.
          await _db.marcarEstadoTurnoSi(turnoId, 'abierto_sincronizado',
              desde: {'abierto_local'});
        }
      }
      final cerrados = await db.query('turnos',
          columns: ['turno_id'],
          where: 'telegram_id=? AND estado=?',
          whereArgs: [tid, 'cerrado_local']);
      final estadosCierre = await Future.wait([
        for (final t in cerrados)
          _db.estadoOpTurno('cierre_turno', t['turno_id'] as String),
      ]);
      for (var i = 0; i < cerrados.length; i++) {
        final t = cerrados[i];
        final turnoId = t['turno_id'] as String;
        if (estadosCierre[i] == 'aplicada') {
          await _db.marcarEstadoTurnoSi(turnoId, 'cerrado_sincronizado',
              desde: {'cerrado_local'});
        }
      }
    } catch (_) {}
  }

  /// Reconcilia el turno_id local con el canónico del servidor
  /// (Argón P1). Para cada turno no reconciliado cuya apertura ya está
  /// 'aplicada', lee el resultado guardado por el puente: si trae
  /// {"conflicto": true, "turno_id_canonico": ...}, reescribe el PK
  /// local, actualiza las ops de cierre en cola y, si el cierre ya se
  /// había enviado desvinculado, encola una correctiva con NUEVO
  /// cierre_op_uuid (el servidor deduplica por op id: reutilizar el
  /// viejo devolvería sin_cambios sin reparar la fila).
  Future<void> reconciliarTurnoIdCanonico() async {
    final tid = _auth.telegramId;
    if (tid == null) return;
    try {
      final db = await _db.db;
      final pendientes = await db.query('turnos',
          where: 'telegram_id=? AND turno_id_reconciliado=0 AND '
              "estado IN ('abierto_sincronizado','cerrado_local',"
              "'cerrado_sincronizado')",
          whereArgs: [tid]);
      for (final t in pendientes) {
        final localId = '${t['turno_id']}';
        // Solo con evidencia positiva de la apertura.
        if (await _db.estadoOpTurno('apertura_turno', localId) !=
            'aplicada') {
          continue;
        }
        final opUuid = await _db.opUuidTurno('apertura_turno', localId);
        if (opUuid == null) {
          // Autoauditoría 1.22 #2: SIN evidencia no se marca el
          // flag irreversible. La apertura consta 'aplicada' pero
          // su op_uuid no se resolvió (la fila pudo podarse entre
          // ambas lecturas, o divergen por el fallback sin JSON1):
          // marcar reconciliado=1 aquí dejaría el turno con el id
          // local para siempre aunque el servidor hubiera asignado
          // otro canónico. Se reintenta en la próxima pasada, como
          // hace la rama ok:false de conflictoTurno justo debajo.
          continue;
        }
        // v1.3.3 (veredicto de Argón): triestado. Si la lectura FALLÓ
        // (ok: false), NO marcar reconciliado: se reintenta en la
        // próxima pasada. Solo se marca con lectura válida sin conflicto.
        final res = await SyncEngine.instance.conflictoTurno(opUuid);
        if (!res.ok) continue;
        if (res.local == null || res.canonico == null) {
          await db.update('turnos', {'turno_id_reconciliado': 1},
              where: 'turno_id=?', whereArgs: [localId]);
          continue;
        }
        final (lid, canonico) = (res.local!, res.canonico!);
        if (lid != localId) continue; // Resultado de otra vuelta; ignorar.
        // 1) Reescribir el PK local (sin FK que lo referencien).
        final ok = await _db.reconciliarTurnoIdLocal(localId, canonico);
        if (!ok) continue;
        // 2) Reescribir payload.turno_id en cierres aún en cola.
        await _db.reescribirTurnoIdEnCola(
            'cierre_turno', localId, canonico);
        // 3) Si el cierre ya se envió desvinculado (aplicada con el id
        // viejo), encolar correctiva con NUEVO cierre_op_uuid: el
        // servidor hace upsert por (entrenador, fecha, turno) y repara
        // la fila sin duplicarla.
        final estCierre =
            await _db.estadoOpTurno('cierre_turno', localId);
        if (estCierre == 'aplicada') {
          try {
            // F1F-31: la correctiva se construye desde la
            // fila RELEÍDA tras los await (la leída al inicio
            // del bucle pudo cambiar entre tanto: snapshot
            // vacío = correctiva con totales vacíos).
            final fresca = await _db.getTurno(canonico) ?? t;
            final snap = jsonDecode('${fresca['cierre_snapshot'] ?? '{}'}')
                as Map<String, dynamic>;
            final nuevoUuid = const Uuid().v4();
            await SyncEngine.instance.registrarCierreTurno(
              opUuid: nuevoUuid,
              fecha: '${fresca['fecha_turno']}',
              turno: '${fresca['turno']}',
              totalCobrado: (snap['total_cobrado'] as num?)?.toDouble(),
              pagosCount: (snap['pagos_count'] as num?)?.toInt() ?? 0,
              turnoId: canonico,
              horaApertura: fresca['hora_apertura'] as String?,
              horaCierre: fresca['hora_cierre'] as String?,
              pendientesCount:
                  (snap['pendientes_count'] as num?)?.toInt(),
              pendientesCup:
                  (snap['pendientes_cup'] as num?)?.toDouble(),
              pendientesUsd:
                  (snap['pendientes_usd'] as num?)?.toDouble(),
              revisionCount:
                  (snap['revision_count'] as num?)?.toInt(),
            );
            // 1.23 (Delta Argón 3ª#1): si el turno figuraba
            // 'cerrado_sincronizado' era por el cierre
            // DESVINCULADO (con el id viejo); la correctiva
            // recién encolada aún no está aplicada, así que el
            // estado se DEGRADA a 'cerrado_local' — la promoción
            // con evidencia lo volverá a subir cuando la
            // correctiva conste 'aplicada'. Antes se conservaba
            // 'cerrado_sincronizado' y el turno podía figurar
            // sincronizado sin estarlo si la correctiva fallaba.
            // 1.50 (A9a-22, ADJ-150-11 acotada): el estado sale
            // de la fila RELEÍDA (fresca), no de la inicial (t).
            final estadoTras =
                '${fresca['estado']}' == 'cerrado_sincronizado'
                    ? 'cerrado_local'
                    : '${fresca['estado']}';
            // 1.28 (M3-A1): marca guardada — solo si la fila del
            // canónico sigue en el estado que se leyó al
            // empezar el paso (la promoción pudo moverla en
            // medio).
            await _db.marcarEstadoTurnoSi(canonico, estadoTras,
                desde: {'${fresca['estado']}'},
                cierreOpUuid: nuevoUuid);
          } catch (_) {}
        }
        try {
          // 1.50 A9a-03 (CONSERVAR): el disparo inmediato
          // de run(forzar:true) en la rama de cierre ya
          // aplicado con correctiva se MANTIENE — no se
          // fusiona al final del bucle (las correctivas no
          // esperan; la rama es rara y el beneficio de
          // fusionar es mínimo para lo que se retrasa).
          await SyncEngine.instance.run(forzar: true);
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// Desglose honesto de lo pendiente: N ops, X CUP + Y USD (solo montos
  /// calculables con seguridad), Z en revisión, más bandera de
  /// incompletitud (auditoría ChatGPT #7): si alguna op no se pudo
  /// valorar, incompleto=true y noCalculados=N (no se presenta una suma
  /// parcial como definitiva).
  Future<Map<String, dynamic>> desglosePendientes() async {
    final uid = _auth.userId;
    // 1.23 (auditoría extra #5): el desglose del que cierra solo
    // cuenta LO SUYO: pendientes estrictamente propios (las filas
    // sin autor ya no inflan sus sumas; el push las sube igual por
    // su propio camino) y revisión solo de su usuario (la ajena
    // ensuciaba todos los cierres en teléfono compartido).
    final pendientes =
        await _db.pendientesParaEnvio(uid, forzar: true, soloPropias: true);
    final revision = await _db.opsNecesitanRevision(userId: uid);
    double cup = 0, usd = 0;
    var noCalculados = 0;
    // 1.49 S-A3 (A3a-06): precios una vez para todo el bucle.
    final preciosOpsA3a06 = await preciosVigentes();
    for (final op in pendientes) {
      try {
        cup += await montoCobradoCupOpConPrecios(op, preciosOpsA3a06);
        usd += montoCobradoUsdOp(op);
      } catch (_) {
        noCalculados++;
      }
    }
    return {
      'pendientes': pendientes,
      'count': pendientes.length,
      'cup': cup,
      'usd': usd,
      'revision': revision,
      'revisionCount': revision.length,
      'incompleto': noCalculados > 0,
      'noCalculados': noCalculados,
    };
  }

  /// Paso 1 del cierre rápido: sincroniza y reporta el estado real.
  /// 1.23 AT-13 (auditoría total de Argón): run del motor con
  /// tope de espera CORTO para el flujo de cierre. El flujo
  /// completo esperaba DOS syncs de 10 s en serie (preparar +
  /// confirmar) y sin conexión la UI se quedaba hasta 20 s en
  /// «Sincronizando…». Ahora se espera como máximo [espera]:
  /// si el run termina (bien o con error), se promueven los
  /// turnos con la evidencia que haya; si sigue vivo al
  /// vencer el tope, continúa EN SEGUNDO PLANO y al completar
  /// promueve vía [marcarTurnosSincronizados] (la promoción
  /// tardía ya es un camino previsto del diseño v25, con
  /// reconciliarTurnos como red final en el Home).
  /// Seguridad de la promoción tardía (panel AT-13): aunque
  /// este run haya seleccionado sus ops ANTES de que
  /// confirmarCierre encolara el cierre, su callback no puede
  /// promover ese turno: la promoción exige por turno su op
  /// de cierre en 'aplicada' (ver promoverTurnosConEvidencia).
  Future<void> _syncConTope(Duration espera) async {
    // 1.36 H-B3 (136-791): la fase se publica para la UI.
    _ponerFaseSyncCierre('sincronizando');
    final runFut = SyncEngine.instance.run(forzar: true);
    var termino = false;
    try {
      await runFut.timeout(espera);
      termino = true;
    } on TimeoutException {
      termino = false;
    } catch (_) {
      // Terminó con error: se promueve con lo que haya, como
      // hacía el flujo anterior tras su catch.
      termino = true;
    }
    if (termino) {
      await marcarTurnosSincronizados();
      _ponerFaseSyncCierre('completada');
    } else {
      _ponerFaseSyncCierre('segundo_plano');
      unawaited(runFut.then((_) async {
        try {
          await marcarTurnosSincronizados();
        } catch (_) {}
        _ponerFaseSyncCierre('completada');
      }).catchError((_) {}));
    }
  }

  /// No cierra nada; la UI decide (diálogo) si llamar a confirmarCierre.
  ///
  /// Retorna: {ok, turnoId, fechaTurno, turno, horaApertura,
  ///           pendientesCount, pendientesCup, pendientesUsd,
  ///           revisionCount, incompleto, noCalculados, limpio,
  ///           pagosCount}
  /// pagosCount = pagos del DÍA del entrenador desde los registros
  /// financieros (auditoría ChatGPT #6), no desde la cola.
  Future<Map<String, dynamic>> prepararCierre() async {
    final t = await turnoActual();
    if (t == null) {
      return {'ok': false, 'error': 'sin_turno_abierto'};
    }
    // Intento de subir todo lo pendiente, con tiempo límite corto para
    // no colgar el cierre sin conexión (reporte de campo v1.3.4: el
    // "Sincronizando..." se quedaba esperando timeouts de 30-120s).
    // Si no hay red, se continúa con los datos locales y el cierre queda
    // como cerrado_local hasta que el sync normal lo suba.
    // 1.23 AT-13: el tope baja a 5 s y el run sigue en segundo
    // plano si no termina (ver _syncConTope).
    await _syncConTope(const Duration(seconds: 5));
    final d = await desglosePendientes();
    final limpio = (d['count'] as int) == 0 &&
        (d['revisionCount'] as int) == 0 &&
        !(d['incompleto'] as bool);
    final pagosCount = await conteoPagosDia(_auth.telegramId);
    return {
      'ok': true,
      'turnoId': t['turno_id'],
      'fechaTurno': t['fecha_turno'],
      'turno': t['turno'],
      'horaApertura': t['hora_apertura'],
      'pendientesCount': d['count'],
      'pendientesCup': d['cup'],
      'pendientesUsd': d['usd'],
      'revisionCount': d['revisionCount'],
      'incompleto': d['incompleto'],
      'noCalculados': d['noCalculados'],
      'pagosCount': pagosCount,
      'limpio': limpio,
    };
  }

  /// Paso 2 del cierre rápido: registra el cierre.
  /// [forzado] = true cuando el usuario elige "Cerrar de todos modos".
  ///
  /// Secuencia (auditoría ChatGPT #5/#8/#12; ajustes Argón P1/P2):
  /// - Re-calcula el desglose JUSTO antes de encolar (fresco, no el del
  ///   diálogo que el usuario pudo leer durante minutos).
  /// - Genera cierre_op_uuid UNA vez y lo persiste en el turno; los
  ///   reintentos reusan el mismo UUID.
  /// - Encola cierre → sync de nuevo → marca cerrado_sincronizado SOLO
  ///   con evidencia positiva (op en 'aplicada'); si no, cerrado_local
  ///   (pendiente de confirmación). `tiene_incidencias` es independiente
  ///   del estado de red (v25, Argón P2).
  /// - Guarda cierre_snapshot JSON con lo verificado (auditoría).
  /// - Si totalCobrado no es calculable → null (no 0) + tiene_incidencias.
  /// - El dinero contado es el del día del turno (fecha_turno), no el
  ///   del momento del cierre (fix medianoche).
  Future<Map<String, dynamic>> confirmarCierre({
    required String turnoId,
    required bool forzado,
    // 1.28 (M3-B6): true SOLO desde el auto-cierre de turnos
    // olvidados. El snapshot queda rotulado como cierre
    // automático tardío (decisión de la 1.28: se mantiene
    // «cerrar lo olvidado» y se le da cara visible en Mi
    // Turno); un cierre manual forzado NO lleva la marca y
    // jamás dispara el aviso.
    bool automatico = false,
  }) async {
    final tid = _auth.telegramId;
    // Defensa en profundidad (Argón P1): el PK turno_id pudo
    // reconciliarse al canónico entre que la UI leyó el id y este punto.
    // Si no se encuentra por id, fallback a la fila visible actual.
    var actual = await _db.getTurno(turnoId);
    var idEfectivo = turnoId;
    if (actual == null) {
      // F1F-30: el fallback SOLO vale si la fila visible es
      // el MISMO turno (mismo día y franja) que el id
      // buscado — la evidencia sale de su op de apertura en
      // la cola/historial. Sin evidencia o sin coincidencia
      // NO se cierra nada: antes, un id de ayer olvidado
      // cerraba el turno abierto de hoy.
      final evidencia = await _datosAperturaDeTurno(turnoId);
      final visible = await turnoVisible();
      if (visible == null || evidencia == null) {
        return {'ok': false, 'error': 'turno_no_existe'};
      }
      if ('${visible['fecha_turno']}' != evidencia.$1 ||
          '${visible['turno']}' != evidencia.$2) {
        return {'ok': false, 'error': 'turno_no_existe'};
      }
      actual = visible;
      idEfectivo = '${actual['turno_id']}';
    }
    // F1F-30: el turno debe pertenecer al entrenador en
    // sesión (teléfono compartido: un id ajeno en vuelo no
    // se cierra con los totales de otro).
    // 1.50 (A9a-20): sin sesión tampoco se cierra (fail-closed).
    if (tid == null ||
        LocalDb.normalizarTelegramId(actual['telegram_id']) != tid) {
      return {'ok': false, 'error': 'turno_de_otro_entrenador'};
    }
    // Doble cierre del mismo turno: no hace nada.
    final est = '${actual['estado'] ?? ''}';
    if (est == 'cerrado_local' || est == 'cerrado_sincronizado') {
      return {'ok': true, 'estado': est, 'duplicado': true};
    }
    final fechaTurno = '${actual['fecha_turno']}';
    final turno = '${actual['turno']}';
    final horaApertura = actual['hora_apertura'] as String?;

    // Desglose FRESCO justo antes de confirmar (auditoría #8).
    final d = await desglosePendientes();

    final ahora = ahoraHabana();
    // 1.39 (Argón M5-06, residual c): un cierre automático
    // TARDÍO (el turno es de un día pasado) NO fabrica
    // hora_cierre: la hora real se desconoce y la
    // reconciliación con el servidor la deja NULL; tampoco
    // mete el desglose de HOY (pendientes_*) en el snapshot
    // de ayer. Los totales del día del turno (cobrado,
    // pagos_count) sí son suyos y se conservan.
    final esAutoTardio = automatico && fechaTurno != hoyHabanaIso();
    final String? horaCierre =
        esAutoTardio ? null : isoHabana(ahora);
    // Total del día del turno (auditoría #7 + fix medianoche): si no es
    // calculable → null, nunca 0.
    double? cobrado;
    var totalIncierto = false;
    try {
      final mt = await miTurnoHoy(tid, fecha: fechaTurno);
      cobrado = mt.$1;
    } catch (_) {
      cobrado = null;
      totalIncierto = true;
    }
    final pagosCount = await conteoPagosDia(tid, fecha: fechaTurno);

    // UUID estable del cierre: se genera una vez y se persiste.
    var cierreOpUuid = actual['cierre_op_uuid'] as String?;
    cierreOpUuid ??= const Uuid().v4();

    // (v25, Argón P2): el estado solo describe el ciclo de red;
    // tiene_incidencias es la propiedad de negocio.
    final tieneIncidencias = (forzado || totalIncierto) ? 1 : 0;

    // 1) RECLAMO ATÓMICO + encolado, en UNA transacción
    // (1.28, M3-A1). Antes: encolar (await) y DESPUÉS marcar
    // cerrado_local incondicionalmente — entre la lectura del
    // estado y la marca, la reconciliación con el servidor
    // podía marcar cerrado_sincronizado (cierre administrativo
    // del dueño) y el paso 2 lo pisaba, borrando la evidencia;
    // la op encolada sobrescribía después el cierre del dueño
    // en el servidor. Y dos confirmarCierre concurrentes
    // (diálogo + auto-cierre) generaban DOS op_uuid distintos
    // para el mismo turno. Ahora el UPDATE guardado ES el
    // reclamo: solo el primer llamador pasa de un estado sin
    // resolver a cerrado_local y encola con el uuid reclamado
    // (el persistido en la fila si ya existía); el segundo ve
    // 0 filas y sale como duplicado SIN encolar nada.
    final connCierre = await _db.db;
    var reclamado = false;
    await connCierre.transaction((txn) async {
      final filas = await txn.query('turnos',
          where: 'turno_id=?', whereArgs: [idEfectivo], limit: 1);
      if (filas.isEmpty) return;
      final fila = filas.first;
      final uuidFila = fila['cierre_op_uuid'] as String?;
      if (uuidFila != null && uuidFila.isNotEmpty) {
        cierreOpUuid = uuidFila;
      }
      final snapshot = jsonEncode({
        'hora_cierre': horaCierre,
        'forzado': forzado,
        // 1.28 (M3-B6): rótulo del cierre automático tardío.
        if (automatico) 'automatico': true,
        if (automatico) 'tipo_cierre': 'automatico_tardio',
        'total_cobrado': cobrado,
        'total_incierto': totalIncierto,
        'pagos_count': pagosCount,
        'pendientes_count': esAutoTardio ? null : d['count'],
        'pendientes_cup': esAutoTardio ? null : d['cup'],
        'pendientes_usd': esAutoTardio ? null : d['usd'],
        'revision_count': esAutoTardio ? null : d['revisionCount'],
        'incompleto': esAutoTardio ? null : d['incompleto'],
        'no_calculados': esAutoTardio ? null : d['noCalculados'],
        'cierre_op_uuid': cierreOpUuid,
      });
      final n = await _db.marcarEstadoTurnoSi(
        idEfectivo,
        'cerrado_local',
        desde: const {
          'abierto_local',
          'abierto_sincronizado',
          'no_cerrado'
        },
        horaCierre: horaCierre,
        cierreOpUuid: cierreOpUuid,
        snapshot: snapshot,
        tieneIncidencias: tieneIncidencias,
        txn: txn,
      );
      if (n == 0) return;
      reclamado = true;
      await SyncEngine.instance.registrarCierreTurno(
        opUuid: cierreOpUuid,
        fecha: fechaTurno,
        turno: turno,
        totalCobrado: cobrado,
        pagosCount: pagosCount,
        turnoId: idEfectivo,
        horaApertura: horaApertura,
        horaCierre: horaCierre,
        pendientesCount: esAutoTardio ? null : d['count'] as int,
        pendientesCup:
            esAutoTardio ? null : (d['cup'] as num).toDouble(),
        pendientesUsd:
            esAutoTardio ? null : (d['usd'] as num).toDouble(),
        revisionCount:
            esAutoTardio ? null : d['revisionCount'] as int,
        txn: txn,
      );
    });
    if (!reclamado) {
      // Alguien movió el turno en medio: si quedó cerrado, es
      // el duplicado de siempre; si no, no se finge un cierre.
      final re = await _db.getTurno(idEfectivo);
      final estRe = '${re?['estado'] ?? ''}';
      if (estRe == 'cerrado_local' || estRe == 'cerrado_sincronizado') {
        return {'ok': true, 'estado': estRe, 'duplicado': true};
      }
      return {'ok': false, 'error': 'cierre_en_curso'};
    }
    try {
      // M5-06 (c): el cierre tardío no sella la meta de
      // «cerrado a las…» con una hora fabricada.
      if (horaCierre != null) {
        await _db.setMeta(
            'cierre_turno_${fechaTurno}_${turno}_$tid', horaCierre);
      }
    } catch (_) {}
    // 3) Segundo sync para enviar el propio cierre, con tiempo límite
    // corto para no colgar sin conexión (ver prepararCierre).
    // 1.23 AT-13: tope de 3 s — el grueso ya subió en
    // prepararCierre; si este run no termina a tiempo, sigue
    // en segundo plano y la promoción llega por
    // marcarTurnosSincronizados/reconciliarTurnos, como ya
    // preveía el diseño v25 para la promoción tardía.
    await _syncConTope(const Duration(seconds: 3));
    // El PK pudo reconciliarse al canónico durante el run (Argón P1):
    // re-leer por clave natural antes del paso 4.
    // A9a-20 dejó tid promovido a no-null por la guarda
    // fail-closed de arriba: la relectura va directa.
    final relectura = await _db.ultimoTurno(fechaTurno, turno, tid);
    final idFinal = '${relectura?['turno_id'] ?? idEfectivo}';
    // 4) Confirmación con evidencia positiva (auditoría #5): solo
    // 'aplicada' confirma; la ausencia en cola no basta.
    // (v25, Argón P2): tiene_incidencias NO bloquea la promoción.
    String estadoFinal = 'cerrado_local';
    try {
      final estOp = await _db.estadoOpTurno('cierre_turno', idFinal);
      if (estOp == 'aplicada') {
        // 1.28 (M3-A1): promoción GUARDADA: solo si la fila
        // sigue cerrado_local. Si la reconciliación ya la
        // marcó cerrado_sincronizado, el estado reportado es
        // el real de la fila, no el que este paso intentaba.
        final n = await _db.marcarEstadoTurnoSi(
            idFinal, 'cerrado_sincronizado',
            desde: {'cerrado_local'});
        if (n > 0) {
          estadoFinal = 'cerrado_sincronizado';
        } else {
          final reFin = await _db.getTurno(idFinal);
          final estFin = '${reFin?['estado'] ?? ''}';
          if (estFin == 'cerrado_sincronizado') {
            estadoFinal = estFin;
          }
        }
      }
    } catch (_) {}
    return {
      'ok': true,
      'estado': estadoFinal,
      'tiene_incidencias': tieneIncidencias,
    };
  }

  // ----------------------------------------------------------
  // 1.28 (M3-B6): aviso del auto-cierre de un turno olvidado.
  // ----------------------------------------------------------

  /// El turno PROPIO cerrado automáticamente (snapshot con
  /// `automatico == true`, la marca que escribe
  /// [confirmarCierre] a petición del auto-cierre) más
  /// reciente que aún no se ha reconocido en Mi Turno.
  /// Devuelve la fila del turno con el snapshot decodificado
  /// bajo la clave 'snapshot'; null si no hay ninguno
  /// pendiente de avisar. Los cierres automáticos ANTERIORES
  /// a esta versión no llevan la marca: no se avisan
  /// (aceptado en el diseño de la oleada). Si el auto-cierre
  /// más reciente ya fue reconocido, los anteriores también
  /// se dan por vistos: solo importa el último olvido.
  Future<Map<String, dynamic>?> ultimoAutocierreSinAvisar() async {
    final tid = _auth.telegramId;
    if (tid == null) return null;
    try {
      final db = await _db.db;
      final filas = await db.query('turnos',
          where: "telegram_id=? AND estado IN "
              "('cerrado_local','cerrado_sincronizado')",
          whereArgs: [tid],
          orderBy: 'fecha_turno DESC, hora_cierre DESC');
      // 1.50 (A9a-24): sin límite de ventana (un cierre no
      // automático intercalado ya no tapa el automático) y el
      // acuse va POR ENTRENADOR, no en meta global.
      final avisado =
          await _db.getMeta('autocierre_avisado_id_$tid');
      for (final f in filas) {
        Map<String, dynamic> snap;
        try {
          final d = jsonDecode('${f['cierre_snapshot'] ?? '{}'}');
          if (d is! Map) continue;
          snap = Map<String, dynamic>.from(d);
        } catch (_) {
          continue;
        }
        if (snap['automatico'] != true) continue;
        if ('${f['turno_id']}' == (avisado ?? '')) return null;
        return {...f, 'snapshot': snap};
      }
    } catch (_) {}
    return null;
  }

  /// Marca el auto-cierre [turnoId] como reconocido (el
  /// entrenador pulsó «Entendido» o vio su detalle en Mi
  /// Turno): el aviso no vuelve a salir.
  Future<void> marcarAutocierreAvisado(String turnoId) async {
    try {
      // 1.50 (A9a-24): acuse por entrenador.
      final tid = _auth.telegramId;
      await _db.setMeta(
          tid == null
              ? 'autocierre_avisado_id'
              : 'autocierre_avisado_id_$tid',
          turnoId);
    } catch (_) {}
  }
}
