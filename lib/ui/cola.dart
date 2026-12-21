/// Sincronización detallada: última vez, qué subió/bajó, errores
/// y cola de operaciones (con opción de cancelar las pendientes).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';

import '../comprobantes.dart';
import '../diario_sync.dart';
import '../fotos_cola.dart';
import '../errores_sync.dart';
import '../fotos_qos.dart';
import '../bloque3.dart';
import '../app_log.dart';
import '../auth.dart';
import '../cliente_protegido.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../sync.dart';
import '../tiempo.dart';
import '../tipos_operacion.dart';
import 'app_bar.dart';
import 'auditoria.dart';
import 'centro_sync.dart';
import '../modelos/incidencia.dart';
import '../vigilancia_sync.dart';
import 'componentes.dart';
import 'incidencias/detalle_incidencia.dart';
import 'incidencias_sync.dart';
import 'skeleton.dart';
import 'diseno.dart';

/// v1.4.4: título de una op consciente del payload. Para la op
/// 'ajuste' la etiqueta sale de la clave ajustada («Ajuste:
/// horario de turnos») y no del tipo genérico («Cambio de precio»).
String tituloDeOp(Map<String, dynamic> op) {
  Map<String, dynamic> payload = {};
  try {
    final raw = op['payload'];
    if (raw is String && raw.isNotEmpty) {
      payload = Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } else if (raw is Map) {
      payload = Map<String, dynamic>.from(raw);
    }
  } catch (_) {}
  return describirTipoOpConPayload('${op['tipo']}', payload);
}

/// 1.29 (Oleada 6, D-A3 · migración v68): ¿esta foto de la
/// cola es visible para el actor de la sesión? REGLA
/// DECLARADA (vive aquí, junto a su único consumidor):
/// - El dueño ve todas.
/// - Un no-dueño solo ve las fotos con SU sello
///   (fotos_cola.telegram_id = su telegram_id).
/// - Las fotos SIN sello (NULL) son las previas a v68:
///   a efectos de visibilidad son DEL DUEÑO — las ve el
///   dueño y ningún no-dueño, ni en la lista ni en los
///   contadores.
/// - Sin identidad numérica de sesión no se acredita
///   ninguna foto como propia (fail-closed).
/// Este filtro decide qué se enseña en esta pantalla
/// y, desde la 1.30 (Oleada 9, ítem 11), también qué
/// fotos puede REINTENTAR a mano cada actor
/// (reintentarFotoCola / reintentarTodasFotosCola, más
/// abajo). Lo que NO decide es la subida:
/// FotosColaService procesa la cola completa sin mirar
/// el sello — ocultar una foto a una cuenta nunca
/// detiene su subida.
/// 1.39 (G15-01): tipos de operación de DINERO a efectos
/// del descarte desde la Cola (la franja de dinero de
/// `tiposOpSensibles` de Auditoría, más entregas y
/// compras). Una op de dinero descartada es dinero que
/// nunca se aplicó: no se cancela en silencio.
const tiposOpDineroCola = <String>{
  'pago_mensual',
  'pago_mensualidad',
  'pago_diario',
  'editar_pago',
  'anular_pago',
  'editar_pago_diario',
  'anular_pago_diario',
  'gasto',
  'venta_suplemento',
  'anular_venta_suplemento',
  'inscripcion_venta_suplemento',
  // 1.39 (Hydrogen H2-03, confirmado en adjudicación): la
  // venta de servicio y el saldo de un fiado también son
  // dinero que el entrenador crea sin conexión, y el
  // reverso de la venta deshace dinero: sin estar aquí, un
  // entrenador podía descartarlos sin permiso del dueño y
  // el descarte del dueño no dejaba constancia (G15-01).
  'venta_servicio',
  'revertir_venta_servicio',
  'saldar_fiado_suplemento',
  'confirmar_entrega',
  // P-GES-14 (1.48, B02-P1): liquidar_nomina ES dinero —
  // faltaba en el set: un no-dueño podía cancelar una
  // liquidación de nómina sin verla y sin registro, aunque
  // detallesDeOp ya le componía su rama con importe.
  'liquidar_nomina',
  'liquidar_caja',
  'liquidar_entrega_efectivo',
  'anular_entrega_efectivo',
  'cobrar_reserva',
  'upsert_compra',
  'anular_compra',
  'inscribir',
};

bool esOpDineroCola(String tipo) => tiposOpDineroCola.contains(tipo);

/// P-GES-14 (1.48, B02-P17): ¿esta op fallida es un
/// DESCARTE POR DISEÑO y no un fallo de subida? Son las
/// rechazadas cuyo motivo es el descarte definitivo del
/// dueño o el rechazo por diseño de CAMPO-15 (la
/// liquidación del propio dueño, que nunca entra al
/// «pendiente a entregar»). Viven en «Qué falló» en su
/// propio grupo y NO se suman a «necesitan tu revisión»
/// ni al héroe de fallos. PURA.
bool opEsDescartePorDiseno(Map<String, dynamic> op) {
  if ('${op['estado']}' != 'rechazada') return false;
  final error = '${op['error'] ?? ''}';
  if (esDescarteDefinitivoDueno(error)) return true;
  final n = normalizarMotivoSync(error);
  return n.contains('propio dueno') && n.contains('liquid');
}

/// P-GES-14 (1.48, B02-P18): clasificación del motivo
/// ANTES de re-empujar una op en [_reenviar]: re-empujar
/// un descarte definitivo o un CAMPO-15 solo rebota con
/// el mismo motivo y borra la causa guardada. Devuelve
/// el aviso en llano si NO debe re-empujarse, o null si
/// el reenvío procede. PURA.
String? avisoNoReenviarOp(Map<String, dynamic> op) {
  final error = '${op['error'] ?? ''}';
  if (esDescarteDefinitivoDueno(error)) {
    return 'Esta operación la descartó el dueño de forma '
        'definitiva: reenviarla no la revive. Si hace '
        'falta, crea la operación de nuevo.';
  }
  final n = normalizarMotivoSync(error);
  if (n.contains('propio dueno') && n.contains('liquid')) {
    return 'No es un fallo: es la liquidación del propio '
        'dueño (CAMPO-15) y el servidor no la acepta por '
        'diseño. Reconócela para quitarla del aviso.';
  }
  return null;
}

/// 1.39 (G15-01, pura): ¿este actor puede cancelar esta
/// op desde la Cola? Las de dinero, solo el dueño (y con
/// nota y registro: ver _cancelar); las demás siguen la
/// guarda de autoría de siempre.
bool puedeCancelarOpCola({required bool esDueno, required String tipo}) =>
    esDueno || !esOpDineroCola(tipo);

/// 1.39 (G15-01, puras): el registro VISIBLE y persistente
/// de descartes de dinero (meta `descartes_dinero_cola`,
/// JSON). Vive hasta que el dueño lo reconoce; un JSON
/// ilegible se lee como registro vacío, nunca revienta.
List<Map<String, dynamic>> descartesDineroDesdeMeta(String? raw) {
  if (raw == null || raw.isEmpty) return [];
  try {
    final dec = jsonDecode(raw);
    if (dec is! List) return [];
    return [
      for (final e in dec)
        if (e is Map) Map<String, dynamic>.from(e),
    ];
  } catch (_) {
    return [];
  }
}

String descartesDineroAMeta(List<Map<String, dynamic>> lista) =>
    jsonEncode(lista);

/// A10-19·e (pura): ¿el crudo del registro de descartes es
/// ILEGIBLE (hay contenido pero no decodifica a una lista)?
/// Distinto de vacío/ausente: lo ilegible es EVIDENCIA de
/// dinero descartado que no se puede perder — antes de
/// sobrescribir el meta se guarda una copia del crudo.
bool esDescartesDineroIlegible(String? raw) {
  if (raw == null || raw.isEmpty) return false;
  try {
    return jsonDecode(raw) is! List;
  } catch (_) {
    return true;
  }
}

/// 1.39 (G15-04, pura): ¿la carga de la Cola quedó «sin
/// verificar»? Basta UNA subconsulta de lectura fallida
/// (o el fallo del filtro de protegidos) para que los
/// ceros pintados no sean hechos y la pantalla lo diga.
bool colaLecturaSinVerificar({
  required int lecturasFallidas,
  required bool filtroProtegidosFallo,
}) =>
    lecturasFallidas > 0 || filtroProtegidosFallo;

bool fotoVisibleParaActor(Map<String, dynamic> foto,
    {required bool esDueno, required int? miTelegramId}) {
  if (esDueno) return true;
  final sello = foto['telegram_id'];
  if (sello == null) return false;
  if (miTelegramId == null) return false;
  return sello == miTelegramId;
}

/// 1.30 (Oleada 9, ítem 11): reintento INDIVIDUAL de una
/// foto de la cola, con el filtro de autor del plan: para
/// el no-dueño, una fila que [fotoVisibleParaActor] no le
/// acredita (ajena, sin sello — las previas a v68 son del
/// dueño — o sin identidad de sesión, fail-closed) NO se
/// procesa: devuelve `autorizada: false` sin tocarla. El
/// dueño procesa cualquier fila: su reintento es la
/// operación de rescate. `tocadas` es el resultado del
/// UPDATE histórico (0 si la fila está 'subiendo':
/// cinturón H-01 de la 1.24 — no se le quita el lease al
/// worker).
Future<({int tocadas, bool autorizada})> reintentarFotoCola(
  Database db,
  int id, {
  required bool esDueno,
  required int? miTelegramId,
}) async {
  if (!esDueno) {
    final filas = await db.query('fotos_cola',
        columns: ['telegram_id'], where: 'id = ?', whereArgs: [id]);
    if (filas.isEmpty ||
        !fotoVisibleParaActor(filas.first,
            esDueno: false, miTelegramId: miTelegramId)) {
      return (tocadas: 0, autorizada: false);
    }
  }
  final tocadas = await db.update(
    'fotos_cola',
    {
      'estado': 'pendiente',
      'intentos': 0,
      'ultimo_error': null,
      'proximo_intento_en': null,
      'worker_id': null,
      'lease_hasta': null,
      // v1.3.10: el reintento manual salta el filtro QoS de 'original'.
      'forzar_qos': 1,
    },
    where: "id = ? AND estado != 'subiendo'",
    whereArgs: [id],
  );
  return (tocadas: tocadas, autorizada: true);
}

/// 1.30 (Oleada 9, ítem 11): reintento MASIVO de la cola
/// de fotos, con el mismo filtro de autor: el no-dueño
/// solo marca SUS filas (las selladas con su telegram_id;
/// sin identidad numérica no marca ninguna —
/// fail-closed) y el dueño marca la cola completa.
/// Devuelve cuántas FOTOS (op_uuid distintos) se marcaron
/// de verdad según la base, para que el aviso no mienta.
/// OJO: esto filtra el REINTENTO
/// manual, no el procesamiento — el servicio sigue
/// subiendo la cola completa (regla declarada en
/// [fotoVisibleParaActor]).
Future<int> reintentarTodasFotosCola(
  Database db, {
  required bool esDueno,
  required int? miTelegramId,
}) async {
  if (!esDueno && miTelegramId == null) return 0;
  final where = esDueno
      ? "estado IN ('pendiente', 'error')"
      : "estado IN ('pendiente', 'error') AND telegram_id = ?";
  final whereArgs = esDueno ? null : [miTelegramId];
  // 1.39 (G15-11): el conteo sale de la BASE en el momento
  // de tocarla (fotos = op_uuid distintos entre las filas
  // que el UPDATE va a marcar), no de la memoria de la
  // pantalla, que puede estar vieja.
  // A10-22·e: conteo y UPDATE dentro de UNA transacción:
  // sin ella, una fila que cambiara de estado entre ambas
  // operaciones haría mentir el conteo del aviso.
  return db.transaction((txn) async {
    final filas = await txn.query('fotos_cola',
        columns: ['op_uuid'], where: where, whereArgs: whereArgs);
    final fotos = <String>{
      for (final f in filas) '${f['op_uuid'] ?? ''}',
    }..remove('');
    await txn.update(
      'fotos_cola',
      {
        'estado': 'pendiente',
        'intentos': 0,
        'ultimo_error': null,
        'proximo_intento_en': null,
        'worker_id': null,
        'lease_hasta': null,
        // 1.39 (G15-11): como el reintento individual — el
        // masivo también salta la espera QoS de 'original'.
        'forzar_qos': 1,
      },
      where: where,
      whereArgs: whereArgs,
    );
    return fotos.length;
  });
}

/// 1.35 (CAMPO-9): UNA foto de la cola = el grupo de sus
/// variantes (thumb/display/original) bajo el mismo
/// `op_uuid`. La pantalla del panel enseña fotos, no
/// variantes: la fila es la foto, identificada por su
/// cliente, con el estado CONJUNTO de sus variantes y las
/// acciones (reintentar/descartar) sobre la foto entera;
/// las variantes viven dentro del detalle de la fila.
class GrupoFotoCola {
  GrupoFotoCola(this.opUuid, this.variantes,
      {this.confirmadaEnServidor = false});

  final String opUuid;
  final List<Map<String, dynamic>> variantes;

  /// FOTO-IMPL-4: la op 'foto' de esta foto consta 'aplicada'
  /// en ops_queue — el servidor confirmó el enlace. Lo rellena
  /// quien carga el panel (FotosColaService
  /// .fotosConfirmadasEnServidor vía [agruparFotosCola]); sin
  /// ese dato la foto NO se lee «subida» (ver estadoConjunto).
  final bool confirmadaEnServidor;

  int? get clienteId {
    for (final v in variantes) {
      final c = v['cliente_id'];
      if (c is num) return c.toInt();
    }
    return null;
  }

  int? get suplementoId {
    for (final v in variantes) {
      final s = v['suplemento_id'];
      if (s is num) return s.toInt();
    }
    return null;
  }

  /// 1.39 (fotos-inscripción, C1): la variante que
  /// ENLAZA la foto con su entidad es la 'display': al
  /// completarse escribe el espejo y encola la op 'foto'
  /// (SP-01) — desde ese instante la foto ESTÁ arriba y
  /// se ve en el servidor, aunque la 'original' siga
  /// esperando su puerta QoS.
  bool get displayVinculada => variantes
      .any((v) => v['tipo'] == 'display' && v['estado'] == 'completada');

  /// G-INT-02: la foto LEGADA monovariante no tiene fila
  /// 'display': su única variante completada ES la que
  /// vincula (la misma regla con la que
  /// estadoConfirmacionFoto resuelve la vinculante y con
  /// la que fotosConfirmadasEnServidor la confirma). Sin
  /// esto, una legada ya aplicada en el servidor se leía
  /// «pendiente» para siempre en la Cola aunque la ficha
  /// la diera por confirmada.
  bool get legadaVinculada =>
      !variantes.any((v) => v['tipo'] == 'display') &&
      variantes.any((v) => v['estado'] == 'completada');

  /// Estado conjunto con prioridad: error > subiendo >
  /// subida > confirmando > pendiente. Hasta la 1.38 el
  /// estado era el PEOR de las variantes: con thumb+display
  /// arriba y vinculadas, la foto se leía «pendiente»
  /// mientras la 'original' esperaba la puerta QoS — la app
  /// declaraba no-subida una foto que ya se veía en el
  /// servidor (informe 139_fotos_lentas §5-C1). La 1.39 lo
  /// corrigió leyendo 'subida' con la display vinculada.
  /// FOTO-IMPL-4 (adjudicación §2, Neon D4) afina esa
  /// corrección: displayVinculada es un hecho LOCAL (bytes
  /// arriba + op encolada), no la aplicación en el servidor
  /// — la foto solo se lee 'subida' cuando su op 'foto'
  /// consta 'aplicada' ([confirmadaEnServidor]); entre la
  /// vinculación y esa confirmación el estado honesto es
  /// 'confirmando'. La espera de la original se sigue
  /// mostrando como NOTA (originalEsperaQos), no como el
  /// estado de la foto.
  String get estadoConjunto {
    // P-GES-15 (1.48, B02-P4): la confirmada en el servidor
    // MANDA sobre el error de una variante: si la op de la
    // foto consta aplicada, la foto ESTÁ arriba aunque la
    // variante grande haya quedado en error al reintentar
    // su subida (el error es de la variante, no de la foto).
    if (confirmadaEnServidor) return 'subida';
    if (variantes.any((v) => v['estado'] == 'error')) return 'error';
    if (variantes.any((v) => v['estado'] == 'subiendo')) {
      return 'subiendo';
    }
    if (displayVinculada || legadaVinculada) {
      // A10-12·e: confirmadaEnServidor ya retornó 'subida'
      // arriba; aquí solo queda 'confirmando'.
      return 'confirmando';
    }
    return 'pendiente';
  }

  bool get algunaSubiendo => variantes.any((v) => v['estado'] == 'subiendo');

  /// 1.35 (SP-09): la variante grande ('original') sigue
  /// pendiente sin que nadie la haya forzado: está en la
  /// espera QoS de la casa (sale cuando la cola de
  /// operaciones lleva un rato vacía, o a los 15 min).
  bool get originalEsperaQos => variantes.any((v) =>
      v['tipo'] == 'original' &&
      v['estado'] == 'pendiente' &&
      ((v['forzar_qos'] as num?)?.toInt() ?? 0) != 1);

  /// Ruta para la miniatura de la fila: la de pantalla si
  /// está; si no, la miniatura; si no, la original.
  String? get rutaMiniatura {
    for (final tipo in const ['display', 'thumb', 'original']) {
      for (final v in variantes) {
        if (v['tipo'] == tipo) {
          final r = v['ruta_local'];
          if (r is String && r.isNotEmpty) return r;
        }
      }
    }
    return null;
  }

  Map<String, dynamic>? variante(String tipo) {
    for (final v in variantes) {
      if (v['tipo'] == tipo) return v;
    }
    return null;
  }

  /// El instante más antiguo del grupo (cuándo se pidió
  /// la foto), para ordenar y para «Solicitada: …».
  String? get creadoEn {
    String? menor;
    for (final v in variantes) {
      final c = v['creado_en'];
      if (c is String && (menor == null || c.compareTo(menor) < 0)) {
        menor = c;
      }
    }
    return menor;
  }
}

/// Agrupa las filas vivas de fotos_cola por `op_uuid`
/// (CAMPO-9). Las variantes de cada grupo quedan en orden
/// de presentación (thumb, display, original) y los
/// grupos, por su instante más antiguo.
List<GrupoFotoCola> agruparFotosCola(List<Map<String, dynamic>> filas,
    {Set<String> confirmadas = const {}}) {
  final porUuid = <String, List<Map<String, dynamic>>>{};
  for (final f in filas) {
    final uuid = '${f['op_uuid'] ?? ''}';
    if (uuid.isEmpty) continue;
    porUuid.putIfAbsent(uuid, () => []).add(f);
  }
  const ordenTipo = {'thumb': 0, 'display': 1, 'original': 2};
  final grupos = porUuid.entries.map((e) {
    final variantes = [...e.value]..sort((a, b) =>
        (ordenTipo[a['tipo']] ?? 9).compareTo(ordenTipo[b['tipo']] ?? 9));
    return GrupoFotoCola(e.key, variantes,
        confirmadaEnServidor: confirmadas.contains(e.key));
  }).toList();
  grupos.sort((a, b) => (a.creadoEn ?? '').compareTo(b.creadoEn ?? ''));
  return grupos;
}

/// 1.37 (137-17): filtro de fotos de clientes protegidos
/// para el rol no-dueño (la fila enseña la miniatura).
/// `protegidos == null` significa «la consulta de
/// protegidos FALLÓ»: fail-closed, no se enseña ninguna
/// foto. Antes el catch del llamador era vacío y la lista
/// quedaba solo con el filtro de autor — la foto de un
/// protegido se le enseñaba a su propio autor. Con el
/// conjunto (aunque vacío), fuera las fotos cuyo
/// cliente_id esté protegido (id entero o en texto).
/// PURO, testeable.
List<Map<String, dynamic>> filtrarFotosProtegidos(
    List<Map<String, dynamic>> fotos, Set<int>? protegidos) {
  if (protegidos == null) return <Map<String, dynamic>>[];
  return fotos.where((f) {
    final cid = f['cliente_id'];
    if (cid is int) return !protegidos.contains(cid);
    final n = int.tryParse('$cid');
    return n == null || !protegidos.contains(n);
  }).toList();
}

/// 1.37 (ASYNC-04, SYNC-05a/b adjudicado): el total ÚNICO
/// de «Qué falló» — la suma de las filas que la sección
/// nombra, ni una más ni una menos: ops fallidas, fotos de
/// la cola en error (por foto), comprobantes en error,
/// fotos de incidencias en error e incidencias LOCALES en
/// error (la cubeta que conteoTrabajoFueraCola contaba y
/// ninguna superficie nombraba). El héroe y la sección
/// salen de ESTA suma sobre las MISMAS listas cargadas:
/// una sola fuente, no pueden divergir. PURO y probado.
int totalFallidosUnificado({
  required int opsFallidas,
  required int fotosError,
  required int comprobantesError,
  required int fotosIncidenciasError,
  required int incidenciasLocalesError,
}) =>
    opsFallidas +
    fotosError +
    comprobantesError +
    fotosIncidenciasError +
    incidenciasLocalesError;

/// 1.37 (ASYNC-05, SYNC-05c adjudicado): ¿esta op está
/// 'rechazada' SIN motivo del servidor? Sin motivo,
/// `marcarOpRechazadaReconocida` devuelve false siempre
/// (no es un «rechazo explicado»): ofrecer solo
/// «Reconocer» era un botón roto. Estas filas ofrecen
/// «Cancelar» — cancelOp sí acepta el estado 'rechazada'
/// y deshace sus efectos locales. PURO y probado.
bool rechazadaSinMotivo(Map<String, dynamic> op) =>
    '${op['estado']}' == 'rechazada' && LocalDb.motivoServidorDeOp(op) == null;

/// 1.37 (ASYNC-06, SYNC-05d adjudicado): ¿esta foto de
/// incidencia en error es visible para el actor? Su sello
/// de autor es el `creada_por` de la incidencia padre (lo
/// trae LocalDb.fotosIncidenciasEnError): el dueño ve
/// todas; el no-dueño solo las de incidencias creadas por
/// él (nombre de sesión exacto). Sin sello o sin nombre de
/// sesión no se acredita ninguna (fail-closed, como
/// fotoVisibleParaActor con las fotos sin sello). PURO.
bool fotoIncidenciaVisibleParaActor(Map<String, dynamic> fila,
    {required bool esDueno, required String? miActor}) {
  if (esDueno) return true;
  final sello = '${fila['creada_por'] ?? ''}'.trim();
  final yo = (miActor ?? '').trim();
  if (sello.isEmpty || yo.isEmpty) return false;
  return sello == yo;
}

/// 1.37 (ASYNC-06): ¿este comprobante en error es visible
/// para el actor? La fila de comprobantes_pago nació SIN
/// sello de autor alguno: no había predicado de autor
/// expresable sobre ella y la regla honesta era la de las
/// fotos sin sello — lo no acreditable es del dueño y el
/// no-dueño no lo veía ni lo contaba. Su coste: el
/// entrenador tampoco veía SUS comprobantes fallidos.
/// 1.53 (enjambre de sync, D5-4 pieza 2): la fila ya trae
/// sello (creado_por, migración v81: lo estampa encolar
/// con el nombre de sesión de quien lo adjuntó) y el
/// predicado pasa a ser el de las fotos de incidencia: el
/// dueño ve todos; el no-dueño, solo los de SU sello
/// (nombre de sesión exacto). Sin sello (filas anteriores
/// a la 1.53 o encoladas sin sesión) o sin nombre de
/// sesión no se acredita ninguna (fail-closed, como
/// fotoIncidenciaVisibleParaActor). PURO.
bool comprobanteVisibleParaActor(Map<String, dynamic> fila,
    {required bool esDueno, required String? miActor}) {
  if (esDueno) return true;
  final sello = '${fila['creado_por'] ?? ''}'.trim();
  final yo = (miActor ?? '').trim();
  if (sello.isEmpty || yo.isEmpty) return false;
  return sello == yo;
}

/// 1.37 (CAMPO-G4): la ÚNICA línea de estado que queda al
/// pie de la cabecera de Sincronización, en lenguaje
/// comprensible: cuándo fue la última sincronización buena
/// y si queda algo por subir o por revisar. Sustituye al
/// bloque «Resumen y detalle» con sus tarjetas de conteos
/// («Bajados/Subidos · Total: …») y su subtítulo con flechas
/// («Atención requerida · ↓ 0 · ↑ 3»), que se contradecía
/// en la misma pantalla («↑ 3» contra «No tienes
/// operaciones por subir»: los 3 ya habían subido). Los
/// conteos crudos de diagnóstico no se reponen en ninguna
/// zona nueva. [horaCorta] es la hora ya formateada por la
/// pantalla (horaCortaHabana). PURO y probado.
///
/// G41 (AUD-CONFIRMACIONES C1): [pendientes] es SOLO lo
/// que falta por subir (pendiente + error). Las ops ya
/// enviadas que esperan confirmación NO son «por subir»
/// — decirlo era la mentira de la captura del 2026-11-30
/// (el héroe decía «Confirmación pendiente» y esta línea,
/// «2 por subir», de las mismas 2 ops ya subidas) — y se
/// dicen aparte en [esperandoConfirmacion], como ya hace
/// el héroe de la misma pantalla.
String textoLineaUltimaSync({
  required String horaCorta,
  required int pendientes,
  required int fallidos,
  int esperandoConfirmacion = 0,
}) {
  // F2F-16 (108-01): la rama «nunca sincronizado» era
  // INALCANZABLE (el llamante protegía ultimaSyncOk != null
  // y _hora nunca devuelve null): sale de aquí — ese estado
  // lo dice el HÉROE una sola vez, sin duplicar.
  final base = 'Última sincronización: $horaCorta';
  if (fallidos > 0) {
    // F2F-16 (108-03): un solo nombre del estado de
    // revisión en toda la pantalla: «requiere revisión».
    return '$base · $fallidos '
        '${fallidos == 1 ? 'requiere' : 'requieren'} revisión';
  }
  final partes = <String>[
    if (pendientes > 0) '$pendientes por subir',
    if (esperandoConfirmacion > 0)
      '$esperandoConfirmacion esperando confirmación',
  ];
  if (partes.isEmpty) return '$base · todo subido';
  return '$base · ${partes.join(' · ')}';
}

/// 1.35 (SP-05): conteos del panel POR FOTO, no por
/// variante — el estado que cuenta es el conjunto del
/// grupo (una foto con la original en error y las demás
/// subidas es UNA foto con error, no tres pendientes).
({int pendientes, int subiendo, int error}) conteosFotosPorFoto(
    List<Map<String, dynamic>> filas,
    {Set<String> confirmadas = const {}}) {
  var p = 0, s = 0, e = 0;
  for (final g in agruparFotosCola(filas, confirmadas: confirmadas)) {
    switch (g.estadoConjunto) {
      case 'error':
        e++;
      case 'subiendo':
        s++;
      case 'confirmando':
        // FOTO-IMPL-4: vinculada en el teléfono y esperando
        // la confirmación del servidor — está EN CURSO, no
        // pendiente: cuenta con las que suben.
        s++;
      case 'subida':
        // 1.39 (C1): la foto ya está arriba (display
        // vinculada); lo que quede — la original en
        // espera QoS — no la cuenta como pendiente.
        break;
      default:
        p++;
    }
  }
  return (pendientes: p, subiendo: s, error: e);
}

/// 1.35 (SP-08): la fila de foto NUNCA pinta el
/// `ultimo_error` crudo (excepciones con rutas y códigos
/// internos): se traduce por CLASE a la frase de la casa.
/// El texto crudo queda en la BD y en AppLog para el
/// detalle técnico.
String fraseErrorFoto(String? ultimoError) {
  final e = (ultimoError ?? '').trim();
  if (e.isEmpty) return 'No pudo subirse';
  // E3 (C2-03): la clase vinculación reconoce TAMBIÉN el
  // texto real que SP-01 guarda a las 24 h sin espejo
  // («La foto no pudo enlazarse: el cliente no aparece en
  // este teléfono», fotos_cola.dart): buscar solo
  // «vinculación» lo dejaba caer al genérico «No pudo
  // subirse», que es falso — los bytes SÍ subieron.
  if (e.contains('vinculación') ||
      e.contains('enlaz') ||
      e.contains('no aparece en este teléfono')) {
    return 'Llegó al servidor pero no pudo enlazarse';
  }
  // 1.39 (fotos-inscripción, T1): el candado de la foto de
  // inscripción venció — la op padre lleva >24 h sin
  // llegar a 'aplicada' en el servidor (enviada sin
  // confirmación, en revisión, en error). La causa es la
  // espera de esa confirmación, no un fallo de la foto ni
  // de la red: se dice tal cual.
  if (e.contains('sin confirmarse')) {
    return 'La inscripción sigue sin confirmarse en el servidor';
  }
  if (e.contains('archivo no existe') ||
      e.contains('archivo ilegible') ||
      e.contains('archivo cambió') ||
      e.contains('archivo del sistema')) {
    return 'El archivo ya no está en este teléfono';
  }
  if (e.contains('ID de entidad nunca resuelto')) {
    return 'No se pudo saber de quién es esta foto';
  }
  if (e.contains('SocketException') ||
      e.contains('TimeoutException') ||
      e.contains('HttpException') ||
      e.contains('ClientException') ||
      e.contains('tiempo de espera') ||
      e.contains('conexión') ||
      // F2F-16 (108-11): «red» como PALABRA — como
      // subcadena clasificaba de red errores de
      // cREDenciales o REDirect.
      RegExp(r'\bred\b').hasMatch(e)) {
    return 'La conexión falló al subirla';
  }
  return 'No pudo subirse';
}

/// 1.35 (SP-07): reintento POR FOTO — actúa sobre todas
/// las variantes del grupo (cada una pasa por
/// [reintentarFotoCola], con su filtro de autor y su
/// cinturón de 'subiendo'). Devuelve cuántas filas se
/// tocaron de verdad.
Future<int> reintentarFotoGrupoCola(
  Database db,
  String opUuid, {
  required bool esDueno,
  required int? miTelegramId,
}) async {
  // P-GES-15 (1.48, B02-P4): el reintento por grupo solo
  // toca las variantes NO completadas — antes reseteaba
  // también las 'completada' y una foto ya subida volvía
  // a subir entera, quemando red y re-ensuciando el estado
  // conjunto.
  final filas = await db.query('fotos_cola',
      columns: ['id'],
      where: "op_uuid = ? AND estado != 'completada'",
      whereArgs: [opUuid]);
  var tocadas = 0;
  for (final f in filas) {
    // A10-23·e: lectura tolerante del id, como en el resto
    // del archivo: una fila legada con el id en texto
    // tumbaba el reintento (y la pantalla) con el cast.
    final idFila = (f['id'] as num?)?.toInt() ??
        int.tryParse('${f['id'] ?? ''}');
    if (idFila == null) continue;
    final r = await reintentarFotoCola(db, idFila,
        esDueno: esDueno, miTelegramId: miTelegramId);
    tocadas += r.tocadas;
  }
  return tocadas;
}

/// 1.35 (SP-07): descarte POR FOTO — borra TODAS las
/// variantes del grupo (antes el botón borraba una sola
/// fila y la foto «descartada» reaparecía con otra
/// variante, contra lo que el diálogo prometía). La
/// variante que esté 'subiendo' no se toca (cinturón
/// H-01: no se le quita el lease al worker). Para el
/// no-dueño, TODAS las variantes deben ser visibles
/// para él (fail-closed). Devuelve las filas borradas.
///
/// G#25 (Hy4): el descarte es ATÓMICO respecto a la
/// subida — chequeo y borrado van en una transacción y
/// si CUALQUIER variante está 'subiendo' en ese momento
/// no se borra NINGUNA (devuelve -1). Antes el borrado
/// excluía solo la fila subiendo: si el worker empezaba
/// a subir una variante mientras el diálogo de
/// confirmación estaba abierto (el chequeo de la UI se
/// hizo sobre la foto pintada), el grupo quedaba partido
/// — las demás se borraban, la subiendo subía sola y el
/// snack decía «Foto descartada».
Future<int> descartarFotoGrupoCola(
  Database db,
  String opUuid, {
  required bool esDueno,
  required int? miTelegramId,
}) async {
  if (!esDueno) {
    final filas = await db.query('fotos_cola',
        columns: ['telegram_id'], where: 'op_uuid = ?', whereArgs: [opUuid]);
    if (filas.isEmpty ||
        filas.any((f) => !fotoVisibleParaActor(f,
            esDueno: false, miTelegramId: miTelegramId))) {
      return 0;
    }
  }
  return db.transaction((txn) async {
    final subiendo = await txn.query('fotos_cola',
        columns: ['id'],
        where: "op_uuid = ? AND estado = 'subiendo'",
        whereArgs: [opUuid],
        limit: 1);
    if (subiendo.isNotEmpty) return -1;
    return txn.delete('fotos_cola', where: 'op_uuid = ?', whereArgs: [opUuid]);
  });
}

/// 1.29 (Oleada 6, FA-06): etiqueta de autor para una op
/// pendiente AJENA en la vista del DUEÑO («de Duany ·
/// suben cuando él entre»): las ops de otra cuenta en
/// el mismo teléfono solo suben cuando esa cuenta entra
/// (el push firma con la sesión activa), y sin la
/// etiqueta el dueño las leía como suyas atascadas.
/// Devuelve null si la op es mía o no trae evidencia de
/// otro autor (sin firma = mía, la regla de esOpMia).
/// El nombre sale de la firma de texto de la propia op;
/// si solo trae firma numérica (o la columna
/// telegram_id), se resuelve contra [nombresPorTelegram]
/// (el directorio de usuarios del pull); si no resuelve,
/// «de otra cuenta» — nunca un nombre inventado.
String? etiquetaOpAjena(Map<String, dynamic> op,
    {required String? miActor,
    required int? miTelegramId,
    required Map<int, String> nombresPorTelegram}) {
  if (!esOpDeOtro(op, miActor: miActor, miTelegramId: miTelegramId)) {
    return null;
  }
  final firma = actorFirmaDeOp(op);
  if (firma != null && firma.trim().isNotEmpty) {
    return 'de ${firma.trim()} · suben cuando él entre';
  }
  final tid =
      actorIdNumericoDeOp(op) ?? int.tryParse('${op['telegram_id'] ?? ''}');
  final nombre = tid == null ? null : nombresPorTelegram[tid];
  if (nombre != null && nombre.trim().isNotEmpty) {
    return 'de ${nombre.trim()} · suben cuando él entre';
  }
  return 'de otra cuenta · suben cuando entre su cuenta';
}

/// 1.29 (Oleada 6, FA-06): desglose por autor de las ops
/// pendientes GLOBALES (el conjunto completo de la BD,
/// no la lista reciente truncada): cuántas son de la
/// sesión actual y cuántas de otras cuentas.
/// 1.35 (SP-03 + SP-11): el desglose cubre el MISMO
/// conjunto que el total de cabecera (pendiente + enviada
/// + error, el de LocalDb.countPendingOps) — antes solo
/// contaba 'pendiente' y la línea «N · A tuyas · B de
/// otros» no cuadraba en cuanto una op entraba en error o
/// quedaba enviada. Y las ops SIN FIRMA alguna (legadas,
/// pre-sello de autor) ya no se atribuyen a la sesión
/// actual: forman una tercera clase, «sin autor conocido»
/// (esOpMia las daba por «mías» de cualquier sesión).
/// mias + deOtros + sinAutor == pendientes.length.
({int mias, int deOtros, int sinAutor}) desglosePendientesPorAutor(
    List<Map<String, dynamic>> pendientes,
    {required String? miActor,
    required int? miTelegramId}) {
  var mias = 0;
  var sinAutor = 0;
  for (final o in pendientes) {
    final sinFirma =
        actorIdNumericoDeOp(o) == null && actorFirmaDeOp(o) == null;
    if (sinFirma) {
      sinAutor++;
    } else if (esOpMia(o, miActor: miActor, miTelegramId: miTelegramId)) {
      mias++;
    }
  }
  return (
    mias: mias,
    deOtros: pendientes.length - mias - sinAutor,
    sinAutor: sinAutor
  );
}

/// v1.3.4 (detalle ampliable Bajados/Subidos): utilidades de UI
/// compartidas entre [ColaScreen] y [DetalleSyncScreen].
/// Detalles legibles del payload según el tipo de operación (v1.0.11).
/// v1.3.4: extraído de `_ColaScreenState._detallesOp` a función top-level
/// para reutilizarlo en [DetalleSyncScreen].
/// 1.50 (A10-20·e, pura): el detalle FAIL-CLOSED de una
/// op cuando la búsqueda del cliente falla — solo tipo
/// de operación, estado y fecha (de la FILA de la op, no
/// del payload) y el aviso del error. Ningún campo del
/// payload: sin comprobar el cliente, no se sabe si es
/// protegido.
List<String> detallesOpSinPayload(Map<String, dynamic> op) {
  final out = <String>[
    'Tipo: ${op['tipo'] ?? 'operación'}',
    'No se pudo comprobar el cliente de esta operación: '
        'el detalle queda oculto.',
  ];
  final estado = '${op['estado'] ?? ''}';
  if (estado.isNotEmpty && estado != 'null') {
    out.add('Estado: $estado');
  }
  final fecha = '${op['creado_en'] ?? op['ts'] ?? ''}';
  if (fecha.isNotEmpty && fecha != 'null') {
    out.add('Fecha: ${fmtFecha(fecha)}');
  }
  return out;
}

Future<List<String>> detallesDeOp(Map<String, dynamic> op) async {
  final detalles = <String>[];
  Map<String, dynamic> payload = {};
  try {
    final raw = op['payload'];
    if (raw is String && raw.isNotEmpty) {
      payload = Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } else if (raw is Map) {
      payload = Map<String, dynamic>.from(raw);
    }
  } catch (_) {}
  if (payload.isEmpty) return detalles;

  // Ronda 17 M6-H1: de un cliente protegido no se muestra
  // ningún detalle (ni nombre, ni monto, ni método).
  final cidRaw = payload['cliente_id'];
  if (cidRaw != null) {
    try {
      final c = await clientePorId(int.tryParse('$cidRaw') ?? 0);
      if (c != null && esVistaProtegida(c)) return ['Cliente protegido'];
    } catch (e) {
      // 1.50 (A10-20·e): FAIL-CLOSED como el resto de la
      // pantalla — si la búsqueda del cliente FALLA, no
      // se sabe si es protegido y NO se pinta ningún
      // campo del payload: solo tipo de operación,
      // estado, fecha y el error de búsqueda.
      AppLog.error('cola', 'detalles_op_busqueda_fallo', d: '$e');
      return detallesOpSinPayload(op);
    }
  }

  // Nombre del cliente si hay cliente_id
  Future<String?> nombreCliente(dynamic id) async {
    if (id == null) return null;
    try {
      final c = await clientePorId(int.tryParse('$id') ?? 0);
      final nombre = c?['nombre'] as String?;
      // 1.39 (GD-09): si el nombre no se resuelve, la
      // línea no sale — antes salía «ID 5», un
      // identificador crudo en una superficie de
      // decisión (el mismo criterio SL-8 que
      // nombreSuplemento: sin nombre, sin fila).
      if (nombre == null || nombre.isEmpty) {
        return null;
      }
      return nombre;
    } catch (_) {
      return null;
    }
  }

  // SL-8 (G08-6): el suplemento se nombra desde el espejo,
  // nunca por su ID crudo («ID suplemento: 5» no dice nada
  // al decidir). Si no se resuelve, la fila no sale.
  Future<String?> nombreSuplemento(dynamic id) async {
    final sid = int.tryParse('$id');
    if (sid == null) return null;
    try {
      final filas = await LocalDb.instance.mirrorPorIds('suplementos', [sid]);
      if (filas.isEmpty) return null;
      final n = '${filas.first['nombre'] ?? ''}'.trim();
      return n.isEmpty ? null : n;
    } catch (_) {
      return null;
    }
  }

  final tipo = '${op['tipo']}';
  if (tipo == 'foto') {
    final n = await nombreCliente(payload['cliente_id']);
    if (n != null) detalles.add('Cliente: $n');
  } else if (tipo == 'pago_mensual' || tipo == 'pago_diario') {
    final n = await nombreCliente(payload['cliente_id']);
    if (n != null) detalles.add('Cliente: $n');
    if (payload['monto'] != null) {
      // 1.39 (GD-10): todo monto de estos detalles va
      // con fmtMonto, como ya iban liquidar_nomina,
      // venta_suplemento y cierre_turno.
      detalles.add('Monto: ${fmtMonto(payload['monto'])} CUP');
    }
    if (payload['metodo'] != null) {
      // 20×20 T2 · S14-04: solo efectivo/transferencia
      // se nombran; un método desconocido o legado no se
      // presenta como «Transferencia»: su fila omite el
      // medio.
      final metodoNorm =
          '${payload['metodo']}'.trim().toLowerCase();
      if (metodoNorm == 'efectivo' || metodoNorm == 'transferencia') {
        detalles.add(
            'Método: ${metodoNorm == 'efectivo' ? 'Efectivo' : 'Transferencia'}');
      }
    }
    if (payload['fecha'] != null) {
      // G08-6: fecha legible de la casa, no el ISO crudo.
      detalles.add('Fecha: ${fmtFecha('${payload['fecha']}')}');
    }
  } else if (tipo == 'inscribir') {
    if (payload['nombre'] != null) {
      detalles.add('Cliente: ${payload['nombre']}');
    }
  } else if (tipo == 'editar_cliente') {
    final n = await nombreCliente(payload['cliente_id']);
    if (n != null) detalles.add('Cliente: $n');
  } else if (tipo == 'cambiar_estado') {
    final n = await nombreCliente(payload['cliente_id']);
    if (n != null) detalles.add('Cliente: $n');
    if (payload['estado'] != null) {
      detalles.add('Estado: ${payload['estado']}');
    }
  } else if (tipo == 'gasto') {
    if (payload['concepto'] != null) {
      detalles.add('${payload['concepto']}');
    }
    if (payload['monto'] != null) {
      detalles.add('Monto: ${fmtMonto(payload['monto'])} CUP');
    }
  } else if (tipo == 'confirmar_entrega') {
    // Campo 2026-11-02 (1.22): el payload de confirmar_entrega
    // NO trae 'monto': trae entrenador y las listas de ids. El
    // detalle salía VACÍO (solo fecha y estado) y el dueño no
    // podía ver qué confirmó ni por qué falló.
    if (payload['trainer_nombre'] != null) {
      detalles.add('Entrenador: ${payload['trainer_nombre']}');
    }
    if (payload['monto'] != null) {
      detalles.add('Monto: ${fmtMonto(payload['monto'])} CUP');
    }
    int nDe(String clave) => (payload[clave] as List?)?.length ?? 0;
    final partes = <String>[
      if (nDe('pago_ids') > 0)
        '${nDe('pago_ids')} '
            '${nDe('pago_ids') == 1 ? 'mensualidad' : 'mensualidades'}',
      if (nDe('pago_diario_ids') > 0) '${nDe('pago_diario_ids')} pagos diarios',
      if (nDe('suplemento_ids') > 0)
        '${nDe('suplemento_ids')} ventas de suplementos',
      if (nDe('servicio_ids') > 0) '${nDe('servicio_ids')} ventas de servicios',
      if (nDe('adelanto_ids') > 0) '${nDe('adelanto_ids')} adelantos saldados',
    ];
    if (partes.isNotEmpty) {
      detalles.add('Ítems: ${partes.join(' · ')}');
    }
    final nota = '${payload['nota'] ?? ''}'.trim();
    if (nota.isNotEmpty) detalles.add('Nota: $nota');
  } else if (tipo == 'liquidar_nomina') {
    // Campo 2026-11-02 (1.22): su detalle también salía vacío.
    if (payload['entrenador_nombre'] != null) {
      detalles.add('Entrenador: ${payload['entrenador_nombre']}');
    }
    if (payload['mes'] != null) {
      detalles.add('Mes: ${payload['mes']}');
    }
    final neto = (payload['neto'] as num?)?.toDouble();
    if (neto != null) {
      detalles.add('Neto pagado: ${fmtMonto(neto)} CUP');
    }
  } else if (tipo == 'venta_suplemento') {
    if (payload['suplemento_nombre'] != null) {
      detalles.add('Suplemento: ${payload['suplemento_nombre']}');
    }
    final cant = (payload['cantidad'] as num?) ?? 1;
    detalles.add('Cantidad: $cant');
    final total = (payload['total'] as num?) ??
        (((payload['precio'] as num?) ?? 0) * cant);
    final moneda = payload['moneda'] ?? 'CUP';
    if (total > 0) detalles.add('Total: ${fmtMonto(total)} $moneda');
    final n = await nombreCliente(payload['cliente_id']);
    if (n != null) {
      detalles.add('Cliente: $n');
    } else if (payload['comprador_nombre'] != null) {
      detalles.add('Comprador: ${payload['comprador_nombre']}');
    }
  } else if (tipo == 'crear_suplemento' || tipo == 'editar_suplemento') {
    if (payload['nombre'] != null) {
      detalles.add('Suplemento: ${payload['nombre']}');
    }
    final p = payload['precio_oficial'] ?? payload['precio'];
    if (p != null) detalles.add('Precio: ${fmtMonto(p)} USD');
  } else if (tipo == 'eliminar_suplemento') {
    // G08-6: por su nombre del espejo (o sin la fila).
    final n = await nombreSuplemento(payload['suplemento_id']);
    if (n != null) detalles.add('Suplemento: $n');
    detalles.add('Acción: Eliminar');
  } else if (tipo == 'incidencia' || tipo == 'incidencia_estado') {
    if (payload['descripcion'] != null) {
      detalles.add('Descripción: ${payload['descripcion']}');
    }
    // 1.39 (GD-09): el tipo de la incidencia se nombra
    // desde su catálogo (incidencias_tipos), nunca por
    // su clave cruda; si no se resuelve, la línea no
    // sale (criterio SL-8). El estado pasa por el
    // humanizador de la casa.
    if (payload['tipo'] != null) {
      try {
        final d = await LocalDb.instance.db;
        final filas = await d.query('incidencias_tipos',
            columns: ['nombre'],
            where: 'id = ?',
            whereArgs: ['${payload['tipo']}'],
            limit: 1);
        final n =
            filas.isEmpty ? null : '${filas.first['nombre'] ?? ''}'.trim();
        if (n != null && n.isNotEmpty) detalles.add('Tipo: $n');
      } catch (_) {}
    }
    if (payload['estado'] != null) {
      detalles
          .add('Estado: ${etiquetaEstadoIncidencia('${payload['estado']}')}');
    }
    if (payload['nota_resolucion'] != null) {
      detalles.add('Nota: ${payload['nota_resolucion']}');
    }
  } else if (tipo == 'cierre_turno') {
    if (payload['fecha'] != null) {
      // G08-6: fecha legible de la casa, no el ISO crudo.
      detalles.add('Fecha: ${fmtFecha('${payload['fecha']}')}');
    }
    if (payload['turno'] != null) {
      detalles.add('Turno: ${payload['turno']}');
    }
    final tc = payload['total_cobrado'] ?? payload['total'];
    if (tc != null) detalles.add('Total cobrado: ${fmtMonto(tc)} CUP');
  } else if (tipo == 'foto_suplemento') {
    // G08-6: por su nombre del espejo (o sin la fila).
    final n = await nombreSuplemento(payload['suplemento_id']);
    if (n != null) detalles.add('Suplemento: $n');
  } else if (tipo == 'liquidar_caja' ||
      tipo == 'venta_servicio' ||
      tipo == 'saldar_fiado_suplemento' ||
      tipo == 'cobrar_reserva' ||
      tipo == 'pago_mensualidad') {
    // A10-21·e: estas ops de DINERO no tenían rama y el
    // detalle salía VACÍO — se descartaba dinero sin ver
    // quién ni cuánto. Rama común: quién (cliente o nombre
    // del payload), cuánto (monto/total/neto) y método.
    if (tipo == 'venta_servicio' &&
        (payload['servicio_nombre'] ?? payload['nombre']) != null) {
      detalles
          .add('Servicio: ${payload['servicio_nombre'] ?? payload['nombre']}');
    }
    final n = await nombreCliente(payload['cliente_id']);
    if (n != null) {
      detalles.add('Cliente: $n');
    } else if (payload['comprador_nombre'] != null) {
      detalles.add('Comprador: ${payload['comprador_nombre']}');
    } else if (tipo != 'venta_servicio' && payload['nombre'] != null) {
      detalles.add('Cliente: ${payload['nombre']}');
    }
    final monto =
        payload['monto'] ?? payload['total'] ?? payload['neto'];
    if (monto != null) {
      detalles.add('Monto: ${fmtMonto(monto)} CUP');
    }
    if (payload['metodo'] != null) {
      // 20×20 T2 · S14-04: solo efectivo/transferencia
      // se nombran; un método desconocido o legado no se
      // presenta como «Transferencia»: su fila omite el
      // medio.
      final metodoNorm =
          '${payload['metodo']}'.trim().toLowerCase();
      if (metodoNorm == 'efectivo' || metodoNorm == 'transferencia') {
        detalles.add(
            'Método: ${metodoNorm == 'efectivo' ? 'Efectivo' : 'Transferencia'}');
      }
    }
    if (payload['fecha'] != null) {
      detalles.add('Fecha: ${fmtFecha('${payload['fecha']}')}');
    }
  }
  return detalles;
}

/// 1.39 (GD-06): la línea de contexto de una op DE
/// DINERO — «Cliente · 2.000 CUP» — compuesta desde los
/// mismos detalles que la pantalla ya resuelve
/// ([detallesDeOp], con su guarda de protegido: de un
/// cliente protegido no sale ni el nombre ni el monto).
/// Sin importe resoluble no hay contexto de DINERO —
/// salvo la entrega confirmada (S14-05), que no trae
/// monto pero sí entrenador e ítems, y también se
/// enseña. La consumen la fila
/// fallida, las recientes y el diálogo de cancelar —
/// decidir sobre dinero sin ver de quién ni cuánto era
/// el error que la adjudicación caza.
Future<String?> contextoDineroDeOp(Map<String, dynamic> op) async {
  final d = await detallesDeOp(op);
  String? persona;
  String? importe;
  String? items;
  for (final linea in d) {
    if (linea.startsWith('Cliente: ')) {
      persona ??= linea.substring('Cliente: '.length);
    } else if (linea.startsWith('Comprador: ')) {
      // F2F-16 (108-09): la venta con comprador (sin
      // cliente) también trae su persona al contexto.
      persona ??= linea.substring('Comprador: '.length);
    } else if (linea.startsWith('Entrenador: ')) {
      persona ??= linea.substring('Entrenador: '.length);
    } else if (linea.startsWith('Monto: ')) {
      importe ??= linea.substring('Monto: '.length);
    } else if (linea.startsWith('Neto pagado: ')) {
      importe ??= linea.substring('Neto pagado: '.length);
    } else if (linea.startsWith('Total cobrado: ')) {
      importe ??= linea.substring('Total cobrado: '.length);
    } else if (linea.startsWith('Total: ')) {
      importe ??= linea.substring('Total: '.length);
    } else if (linea.startsWith('Ítems: ')) {
      items ??= linea.substring('Ítems: '.length);
    }
  }
  if (importe != null) {
    return [if (persona != null) persona, importe].join(' · ');
  }
  // 20×20 T3 · S14-05: sin importe resoluble pero CON
  // persona (la entrega confirmada no trae monto en su
  // payload: trae entrenador e ítems) el contexto existe
  // igual — cancelar/descartar una entrega enseñará de
  // quién era y qué llevaba, no nada.
  if (persona != null) {
    return [persona, if (items != null) items].join(' · ');
  }
  return null;
}

/// Chip de estado para operaciones (v1.0.9.1).
/// v1.3.4: extraído de `_ColaScreenState._estadoChip` a función top-level
/// para reutilizarlo en [DetalleSyncScreen].
/// 1.25 T123 (F6-05): la etiqueta legible de un estado de
/// op, separada del chip para poder usarla en textos
/// (diálogos, subtítulos) sin pintar el estado crudo.
String etiquetaEstadoOp(String estado) => switch (estado) {
      'aplicada' => 'Confirmada',
      'rechazada' => 'Rechazada',
      'enviada' => 'Confirmación pendiente',
      'pendiente' => 'Pendiente',
      'error' => 'Falló',
      'necesita_revision' => 'Requiere revisión',
      _ => estado,
    };

/// N141-04-03: ¿la op está pausada por el candado de
/// acceso? La marca vive en `resultado_servidor` (el
/// código ACCESO_PAUSADO con el que el puente la
/// retuvo) — el mismo criterio LIKE '%ACCESO_PAUSADO%'
/// con el que LocalDb la despierta al caer el candado.
bool opPausadaPorCandado(String? resultadoServidor) =>
    resultadoServidor != null && resultadoServidor.contains('ACCESO_PAUSADO');

/// G41 (AUD-CONFIRMACIONES C3): ¿la op está en su ventana
/// de retención a punto de vencer? Una 'pendiente' cuyo
/// `proximo_reintento` cae dentro del próximo minuto no
/// está esperando conexión ni fallando: está esperando su
/// ventana de Deshacer (15 s en el cobro) y sale sola al
/// vencer (gatillos A1/A2). La comparación va por instante
/// (el sello trae su offset; [ahora] es el instante real,
/// el mismo criterio que pendientesParaEnvio). Una
/// retención lejana (la pausa del candado, +6 h) NO cuenta:
/// no sale «en unos segundos».
/// N141-04-03: la pausa del candado tampoco cuenta en
/// su ÚLTIMO minuto — vive en 'pendiente' con su
/// `proximo_reintento` y sin tocar intentos, así que al
/// acercarse el vencimiento de las +6 h heredaba esta
/// etiqueta aunque no es una ventana de Deshacer (al
/// reclamarse, lo probable es que el servidor la pause
/// otra vez). El distintivo raíz es la marca
/// ACCESO_PAUSADO ([pausadaPorCandado]), no los
/// intentos: una pausa al primer envío los lleva a 0.
bool opRetenidaPorVencer(
  String estado,
  String? proximoReintentoIso, {
  DateTime? ahora,
  bool pausadaPorCandado = false,
}) {
  if (pausadaPorCandado) return false;
  if (estado != 'pendiente' ||
      proximoReintentoIso == null ||
      proximoReintentoIso.isEmpty) {
    return false;
  }
  final vence = DateTime.tryParse(proximoReintentoIso);
  if (vence == null) return false;
  final ref = ahora ?? DateTime.now();
  return vence.isAfter(ref) &&
      vence.difference(ref) <= const Duration(seconds: 60);
}

/// G41 (C3): la etiqueta de estado nombrando la retención:
/// «Sale en unos segundos» en vez del «Pendiente» genérico
/// (o del «Se subirá cuando haya conexión» de la fila, que
/// era falso: no espera conexión, espera su ventana).
String etiquetaOpConRetencion(
  String estado, {
  required String? proximoReintentoIso,
  DateTime? ahora,
  bool pausadaPorCandado = false,
}) {
  if (opRetenidaPorVencer(estado, proximoReintentoIso,
      ahora: ahora, pausadaPorCandado: pausadaPorCandado)) {
    return 'Sale en unos segundos';
  }
  return etiquetaEstadoOp(estado);
}

/// G41 (AUD-CONFIRMACIONES C2): el texto de edad de una
/// fila de la cola. Para una op 'enviada', la edad que
/// manda es la del ENVÍO (enviada_ts), no la del encolado:
/// medirla desde creada_ts atribuía a la confirmación todo
/// el tiempo que la op pasó SIN subir (caso espina: la fila
/// decía «hace 41 minutos» cuando la op llevaba segundos
/// enviada). La fila dice los dos tiempos — dónde se quemó
/// cada tramo — y para el resto de estados conserva el
/// comportamiento de siempre (relativo al encolado; si el
/// sello no se puede leer, el sello crudo recortado).
String textoEdadOpCola({
  required String estado,
  required String creadaTs,
  required String? enviadaTs,
}) {
  final haceCreada = tiempoRelativo(creadaTs);
  if (estado == 'enviada' && enviadaTs != null && enviadaTs.isNotEmpty) {
    final haceEnviada = tiempoRelativo(enviadaTs);
    if (haceEnviada != 'Sin accesos registrados') {
      if (haceCreada == 'Sin accesos registrados') {
        return 'enviada $haceEnviada';
      }
      return 'encolada $haceCreada · enviada $haceEnviada';
    }
  }
  if (haceCreada == 'Sin accesos registrados') {
    // F2F-16 (108-12): el fallback ya no pinta el ISO en
    // UTC: si el sello se puede leer, sale su hora de La
    // Habana; si no, se dice sin hora.
    final d = DateTime.tryParse(creadaTs);
    return d == null ? 'sin hora legible' : horaCortaHabana(d);
  }
  return haceCreada;
}

/// 1.31 (Yunque A): «dd/MM HH:mm» de un sello de sincronización
/// en hora de La Habana. Los sellos se parsean en UTC y antes se
/// imprimían crudos (16:35 por las 11:35 de La Habana).
/// Conversión canónica de la casa ([aHabana]); un instante que
/// no venga en UTC no se toca. Función pura, la usa
/// [_ColaScreenState._hora].
String horaCortaHabana(DateTime? d) {
  if (d == null) return '—';
  final h = d.isUtc ? aHabana(d) : d;
  return '${h.day.toString().padLeft(2, '0')}/${h.month.toString().padLeft(2, '0')} '
      '${h.hour.toString().padLeft(2, '0')}:${h.minute.toString().padLeft(2, '0')}';
}

/// A10-24·e: cabecera del lote en Bajados, en hora de La
/// Habana como el resto de la pantalla: antes formateaba
/// el parseo UTC crudo y la hora salía desplazada 4–5 h.
String cabeceraLoteBajados(String? isoTs) {
  final d = parseFecha(isoTs);
  if (d == null) return 'Lote sin fecha registrada';
  final h = d.isUtc ? aHabana(d) : d;
  String p(int n) => n.toString().padLeft(2, '0');
  return 'Lote de ${p(h.hour)}:${p(h.minute)} del ${p(h.day)}/${p(h.month)}';
}

Widget chipEstadoOp(String estado) {
  Color color;
  IconData icono;
  final texto = etiquetaEstadoOp(estado);
  if (estado == 'aplicada') {
    color = AppColores.exito;
    icono = Icons.check_circle_rounded;
  } else if (estado == 'rechazada') {
    color = AppColores.error;
    icono = Icons.block_rounded;
  } else if (estado == 'enviada') {
    // v1.2.9+46: ámbar + etiqueta legible.
    color = AppColores.alerta;
    icono = Icons.sync_problem_rounded;
  } else if (estado == 'pendiente') {
    color = AppColores.naranja;
    icono = Icons.schedule_rounded;
  } else if (estado == 'error') {
    color = AppColores.error;
    icono = Icons.warning_amber_rounded;
  } else if (estado == 'necesita_revision') {
    // v1.3.5 (auditoría 2026-10-16): etiqueta legible en vez del código.
    color = AppColores.alerta;
    icono = Icons.rule_rounded;
  } else {
    color = AppColores.naranja;
    icono = Icons.schedule_rounded;
  }
  return ChipEstado.libre(texto: texto, color: color, icono: icono);
}

class ColaScreen extends StatefulWidget {
  const ColaScreen({super.key});
  @override
  State<ColaScreen> createState() => _ColaScreenState();
}

class _ColaScreenState extends State<ColaScreen> {
  // Ronda 17 M6-H1: actor de la sesión para filtrar ops ajenas.
  String? _miActor;
  int? _miTelegramId;
  // Ronda 17 M6-H1: dueño confirmado en la última carga
  // (fail-closed: falso hasta que _cargar lo confirme).
  bool _esDueno = false;
  // Ronda 17 M6-H2: candados anti-doble-toque en reintentos.
  final Set<String> _opsReintentando = {};
  // 1.54 (P-03): candado anti-doble-toque de la
  // acción masiva «Reintentar todos».
  bool _reintentandoTodasOps = false;
  // 1.35 (CAMPO-9): el candado anti-doble-toque del
  // reintento de fotos es por FOTO (op_uuid), no por fila.
  final Set<String> _fotosReintentando = {};
  bool _reintentandoTodasFotos = false;
  // Corrección A4-D2: ¿hay internet AHORA? (de la foto de
  // estado del motor, refrescada sin bloquear la carga).
  // Lo usa la explicación por op para no decir «No hay
  // conexión a internet» cuando quien no responde es el
  // servidor. null = aún no se sabe (traducción clásica).
  bool? _hayInternet;

  /// 1.33 (coherencia de sync, §7.2/§7.3): EL texto visible
  /// del error de corrida en esta pantalla, compuesto UNA
  /// sola vez. Si detalle() lo trae en datos (el registro
  /// 1.33: código + pierna + tablas + hora), se compone
  /// desde el código con la conectividad de AHORA — el
  /// matiz A4-D2 vive dentro del compositor —; si es un
  /// texto legado o el detalle del Diario, se conserva el
  /// camino anterior. Lo consumen el subtítulo del héroe y
  /// la banda de error: hasta la 1.32 el héroe re-traducía
  /// el mensaje persistido (y degradaba al genérico) y la
  /// banda lo pintaba crudo.
  String? get _textoErrorVisible {
    final e = _det.error;
    if (e == null || e.isEmpty) return null;
    if (_det.errorCodigo != null) {
      return textoErrorCorridaPersistido(
          codigo: _det.errorCodigo!,
          pierna: _det.errorPierna ?? '',
          tablas: _det.errorTablas,
          horaIso: _det.errorHoraIso,
          hayInternet: _hayInternet);
    }
    // Fase 1 (INT-01): sin código, el texto de detalle() ya
    // viene compuesto (el Diario, con su crudo traducido en
    // la fuente desde SYNC-04) o es el mensaje humano legado
    // de la 1.32: se pinta TAL CUAL. Re-clasificarlo aquí
    // degradaba los legados más comunes («No hay conexión a
    // internet.») al genérico mudo «Hubo un problema al
    // sincronizar», sin pierna ni causa.
    return e;
  }

  List<Map<String, dynamic>> _ops = [];
  // Cura vista sync (incidente 2026-12-21): las ops NO
  // terminales SIN truncar (LocalDb.opsPorSubir), la
  // fuente de la sección «Por subir». _ops sigue siendo
  // la ventana de recientes (con las vivas fusionadas:
  // ver _cargarInterno); esta lista conserva además las
  // de OTRO actor, que la vista agrupa rotuladas en vez
  // de ocultarlas por la autoría fail-closed.
  List<Map<String, dynamic>> _porSubir = [];
  // v1.2.5 (D15): ops bloqueadas que necesitan revisión manual.
  List<Map<String, dynamic>> _bloqueadas = [];
  // 1.37 (137-31, CAMPO-G3): las ops fallidas SIN ventana
  // (LocalDb.opsFallidas) para la sección «Qué falló»: el
  // mismo conjunto que el héroe cuenta, nombrado fila a
  // fila.
  List<Map<String, dynamic>> _fallidas = [];
  // P-GES-14 (1.48): las fallidas que son DESCARTE POR
  // DISEÑO (CAMPO-15 / definitivo): se enseñan en su
  // grupo, fuera del conteo de «necesitan tu revisión».
  List<Map<String, dynamic>> _fallidasDiseno = [];
  SyncDetalle _det = const SyncDetalle();
  // v1.12.0 (E1/E2): resumen en sencillo + retenidas en ventana
  // de edición (retenerHasta → proximo_reintento futuro).
  int _retenidas = 0;
  int _totalPendientes = 0;
  // Yunque 3 (K7-1): conteos del héroe leídos de la BD
  // (LocalDb.conteosHeroeCola), NO de la lista visible
  // truncada a 30: una op en error/rechazada/enviada empujada
  // fuera de la ventana ya no desaparece del encabezado.
  int _heroEnLimbo = 0;
  // 1.15: desglose por tipo de LO PENDIENTE (mismo conjunto que
  // _totalPendientes), contado en la BD. Antes se agrupaba la
  // lista reciente (30 ops de cualquier estado) y el desglose
  // sumaba 30 con solo 1 op en vuelo.
  Map<String, int> _desglosePendientes = {};
  String? _masAntiguaIso;
  // D-03 (1.21): guardia de reentrada de _cargar (el listener de
  // estado + pull-to-refresh + botones podían solapar cargas).
  bool _cargandoAhora = false;
  bool _recargaPendiente = false;
  // 1.39 G-A-55: la PRIMERA carga de esta pantalla terminó
  // en error sin filas cargadas: el build pinta EstadoError
  // en vez de los ceros iniciales (el héroe diría «Todo al
  // día» sobre nada). Bandera PROPIA de la cola — no es el
  // _falloCarga de DetalleSyncScreen (más abajo en este
  // archivo), que es de la pantalla de detalle.
  bool _errorPrimeraCarga = false;
  // ¿Ya aterrizó bien alguna carga? Las recargas con datos
  // no activan _errorPrimeraCarga (conservan lo pintado).
  bool _primeraCargaResuelta = false;
  // A-03 (1.21): comprobantes de pago en error (reintento
  // deliberado, patrón H-12 de fotos de incidencias).
  List<Map<String, dynamic>> _compError = [];
  // 1.36 (136-142): comprobantes pendientes de subir, para
  // los totales del héroe (fuera de ops_queue).
  int _compPendientes = 0;
  // D-12 (1.21): títulos de op memoizados al cargar —
  // tituloDeOp decodifica el payload JSON; hacerlo por op en
  // cada build era el coste real de la lista (la lista en sí
  // está acotada a las 30 ops recientes de recentOps).
  Map<String, String> _titulosOp = {};
  // 1.39 (GD-06): contextos de dinero por op (cliente ·
  // monto), memoizados al cargar como los títulos.
  Map<String, String> _contextosOp = {};
  bool _sincronizando = false;
  // SL-8 (G08-4): los bloques auxiliares de la Cola
  // (estadísticas, resumen, bloqueadas, fotos…) nacen
  // PLEGADOS tras el control «Resumen y detalle»; la
  // lista de operaciones es el contenido que manda.
  bool _auxAbierto = false;

  // 1.54 (P-06): «Ya subidas» nace plegado; un toque en
  // su cabecera despliega el historial reciente.
  bool _yaSubidasAbierto = false;

  /// G08-4: la línea que resume el estado de los bloques
  /// plegados en su control — el estado del héroe y las
  /// cifras que piden atención, para que plegar no oculte
  /// nada que haya que atender.
  String _resumenAuxiliares({
    required String tituloHeroe,
    required int totalPendiente,
    // 1.39 (GD-03): las bloqueadas que se quedan DENTRO
    // del pliegue (las que «Qué falló» no nombra) se
    // nombran en el subtítulo: plegar no oculta lo que
    // hay que atender.
    int bloqueadasDentro = 0,
  }) {
    // Cierre del lote 1.35: el subtítulo NO repite las
    // cifras de error — la sync se dice una sola vez
    // (contrato SP-06): el error de ops lo vocean sus
    // filas y el de fotos, su pastilla. Aquí quedan el
    // estado del héroe, el flujo y lo por subir.
    // 1.37 (CAMPO-G4): fuera también las flechas con
    // conteos de este subtítulo («Atención requerida ·
    // ↓ 0 · ↑ 3» se leía como trabajo por subir cuando los
    // 3 ya habían subido): quedan el estado del héroe y lo
    // por subir, sin cifras de corrida.
    return [
      tituloHeroe,
      if (totalPendiente > 0) '$totalPendiente por subir',
      if (bloqueadasDentro > 0)
        '$bloqueadasDentro '
            '${bloqueadasDentro == 1 ? 'requiere' : 'requieren'} revisión',
    ].join(' · ');
  }

  // v1.4.0: progreso visible de la sincronización manual.
  SyncProgress? _progresoSync;
  int _ultimoProgresoMs = 0;
  SyncFase? _ultimaFaseSync;
  // v1.2.9+46: contadores de la cola de fotos.
  int _fotosPendientes = 0;
  int _fotosSubiendo = 0;
  int _fotosError = 0;
  // 1.37 (D-03): la consulta de protegidos del no-dueño
  // FALLÓ en la última carga (fail-closed de 137-17): las
  // fotos quedaron ocultas y los contadores a cero, pero
  // ese cero es NO LEÍDO, no «sin fotos» — la pastilla de
  // la tarjeta lo dice («Sin verificar») en vez de pintar
  // un «Al día» falso, y tocar la tarjeta reintenta la
  // carga. Se repone en cada _cargar: si la consulta
  // vuelve, la pastilla vuelve a decir la verdad.
  bool _fotosSinVerificar = false;
  // 1.39 (G15-04): alguna subconsulta de lectura de la
  // última carga falló: los ceros que deja no son hechos.
  // El héroe pinta «Sin verificar» en vez de la calma de
  // «Todo al día» (ver colaLecturaSinVerificar).
  bool _lecturaSinVerificar = false;
  // 1.39 (G15-01): descartes de dinero aún no reconocidos
  // por el dueño (registro persistente en meta).
  List<Map<String, dynamic>> _descartesDinero = [];
  // 1.29 (Oleada 6, FA-06): desglose por autor de las
  // pendientes globales en la vista del DUEÑO (la cifra
  // de cabecera sigue siendo el total global) y el
  // directorio telegram_id → nombre para etiquetar las
  // ops ajenas sin inventar nombres.
  int _pendientesMias = 0;
  int _pendientesDeOtros = 0;
  // 1.35 (SP-11): ops del conjunto sin firma de autor
  // (legadas): tercera clase del desglose, no se atribuyen.
  int _pendientesSinAutor = 0;
  Map<int, String> _nombresPorTelegram = {};
  // v1.2.9+46: detalle de fotos pendientes/error para gestión.
  // 1.35 (CAMPO-9): el detalle son GRUPOS (una fila por foto);
  // _nombresFotos identifica cada foto por su entidad
  // ('c<clienteId>' / 's<suplementoId>' → nombre del espejo)
  // y _fotosGruposExpandidos guarda qué grupos muestran sus
  // variantes.
  List<GrupoFotoCola> _fotosGrupos = [];
  Map<String, String> _nombresFotos = {};
  final Set<String> _fotosGruposExpandidos = {};
  bool _fotosExpandido = false;
  // Pasada (Argón): la expansión pinta una VENTANA de
  // filas (12); sin ella, expandir decodificaba hasta 50
  // miniaturas en un solo frame. «Ver las restantes» la
  // abre entera, a petición.
  bool _fotosMostrarTodas = false;
  // 1.50 (B4c-03): misma ventana para las filas de ops de
  // «Qué falló» (12 + «Ver las restantes»).
  bool _fallidasMostrarTodas = false;
  // H-12 (1.20): fotos de incidencias en 'error' (tabla propia),
  // con su marca de recuperable calculada por LocalDb.
  List<Map<String, dynamic>> _fotosIncError = [];
  // 1.37 (ASYNC-04): incidencias LOCALES en 'error' de subida
  // (LocalDb.incidenciasLocalesEnError): la quinta cubeta de
  // «Qué falló», contada por conteoTrabajoFueraCola y hasta
  // hoy no nombrada en ninguna superficie.
  List<Map<String, dynamic>> _incLocalesError = [];
  bool _reintentandoFotosInc = false;
  StreamSubscription<SyncStatus>? _syncSub;
  // Yunque B (YB-SYNC-01/02): la BAJADA también se atasca, y
  // ese atasco es del propio teléfono: su tabla se nombra
  // aquí para cualquier rol (no son datos del dueño: es el
  // diagnóstico de este aparato). Lo alimenta _cargar desde
  // el rastro persistente del pull y la foto del motor.
  ({String? tabla, String? nombre, int? seq, int filas}) _atasco =
      (tabla: null, nombre: null, seq: null, filas: 0);
  String? _tablaAtrasada;

  @override
  void initState() {
    super.initState();
    _cargar();
    // v1.2.9+46 (Gemini): refresco reactivo al terminar un push/pull.
    _syncSub = SyncEngine.instance.statusStream.listen((s) {
      if (s.phase == SyncPhase.idle) _cargar();
    });
  }

  @override
  void dispose() {
    _syncSub?.cancel();
    super.dispose();
  }

  /// v1.3.1: permite descartar una foto pendiente (ej: sin cliente asociado).
  /// 1.35 (SP-07): el descarte es POR FOTO — borra todas
  /// las variantes del grupo (antes borraba una sola fila
  /// y la foto «descartada» reaparecía con la variante
  /// siguiente, contra lo que el diálogo prometía).
  Future<void> _cancelarFotoGrupo(GrupoFotoCola g) async {
    // 1.24 Bloque 4 (H-01, cinturón): si el worker está
    // subiendo alguna variante, no se descarta (la fila
    // desaparecería a mitad de la subida y los bytes
    // quedarían huérfanos). La UI ya no ofrece el botón
    // en ese estado; esto cubre la ventana en que la
    // foto cambió tras pintarse.
    if (g.algunaSubiendo) {
      if (mounted) {
        mostrarSnack(context, 'Esa foto se está subiendo ahora mismo',
            significado: SignificadoChip.alerta);
      }
      return;
    }
    final ok = await DialogoApp.confirmar(
      context,
      titulo: 'Descartar foto',
      mensaje: '¿Descartar esta foto? Se descartan todas '
          'sus versiones (miniatura, pantalla y original) '
          'y no se subirá al sistema.',
      aceptar: 'Sí, descartar',
      peligro: true,
      icono: Icons.delete_outline_rounded,
    );
    if (ok != true) return;
    try {
      final db = await LocalDb.instance.db;
      final n = await descartarFotoGrupoCola(db, g.opUuid,
          esDueno: _esDueno, miTelegramId: _miTelegramId);
      AppLog.info('fotos', 'descartada_manual', d: 'op=${g.opUuid} filas=$n');
      await _cargar();
      if (mounted) {
        // G#25: -1 = una variante empezó a subir durante
        // la confirmación: no se descartó nada.
        if (n < 0) {
          mostrarSnack(context, 'Esa foto se está subiendo ahora mismo',
              significado: SignificadoChip.alerta);
        } else {
          mostrarSnack(context,
              n == 0 ? 'Esa foto ya no estaba en la cola' : 'Foto descartada');
        }
      }
    } catch (e) {
      if (mounted) {
        mostrarSnack(
            context, 'No se pudo descartar la foto: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
    }
  }

  // AA2 H-4: quien llama durante una carga en curso espera a
  // que la recarga coalescida TERMINE (Completer compartido):
  // antes el Future volvía al instante y el pull-to-refresh o
  // un snack encadenado podían adelantarse a los datos.
  Completer<void>? _recargaCompleter;

  /// Corrección A4-D2: refresca [_hayInternet] desde la
  /// foto del motor (que reutiliza la suya si es fresca).
  /// Nunca lanza ni bloquea: es un dato para el texto.
  ///
  /// SYNC-12 (1.35): si la foto trae la línea sin verificar
  /// (null), el bool local NO se toca — un «no se sabe» no
  /// puede pisar el último valor conocido de la pantalla.
  Future<void> _refrescarInternet() async {
    try {
      final f = await SyncEngine.instance.fotoEstado();
      final enLinea = f.enLinea;
      if (mounted && enLinea != null && enLinea != _hayInternet) {
        setState(() => _hayInternet = enLinea);
      }
    } catch (_) {}
  }

  Future<void> _cargar() async {
    // D-03 (1.21): si ya hay una carga en curso, se marca y se
    // repite al terminar (no se solapan ni se pierde la última).
    if (_cargandoAhora) {
      _recargaPendiente = true;
      _recargaCompleter ??= Completer<void>();
      return _recargaCompleter!.future;
    }
    _cargandoAhora = true;
    try {
      await _cargarInterno();
      // 1.39 G-A-55: una carga aterrizó bien — la bandera
      // de primera carga se apaga y ya no vuelve (las
      // recargas posteriores conservan lo pintado aunque
      // fallen, como el resto de lecturas de la pantalla).
      if (!_primeraCargaResuelta) {
        _primeraCargaResuelta = true;
        if (mounted && _errorPrimeraCarga) {
          setState(() => _errorPrimeraCarga = false);
        }
      }
    } catch (e) {
      // 1.39 G-A-55: si la PRIMERA carga muere en una
      // lectura sin red (recentOps, detalle…), el error se
      // declara; antes se absorbía en la coalescencia y la
      // pantalla pintaba sus ceros iniciales como verdad.
      AppLog.error('ui', 'cola_primera_carga_fallo', d: '$e');
      if (mounted && !_primeraCargaResuelta) {
        setState(() => _errorPrimeraCarga = true);
      }
    } finally {
      _cargandoAhora = false;
      // Quien esperó durante esta carga se libera cuando la
      // recarga coalescida termina (o ya, si la pantalla se
      // cerró y la recarga no va a correr: nadie queda colgado).
      // AA3-1: la recarga va envuelta — si _cargarInterno lanza
      // en sus primeros awaits (sin try/catch propio), el error
      // no debe saltarse el complete(): el Future del que
      // espera quedaría colgado para siempre (el indicador de
      // pull-to-refresh girando sin fin).
      final espera = _recargaCompleter;
      _recargaCompleter = null;
      if (_recargaPendiente && mounted) {
        _recargaPendiente = false;
        try {
          await _cargar();
        } catch (_) {
          // La recarga falló: el error ya quedó registrado en
          // el ciclo que lo lanzó; aquí solo importa liberar
          // a quien espera.
        }
      }
      espera?.complete();
    }
  }

  Future<void> _cargarInterno() async {
    // 1.39 (G15-04): contador de subconsultas de lectura
    // fallidas de ESTA carga; >0 => «Sin verificar».
    var lecturasFallidas = 0;
    // Corrección A4-D2: la foto de internet se refresca en
    // segundo plano (nunca se espera antes de pintar: la
    // cola es 100 % local); cuando aterriza, las filas se
    // repintan con la explicación corregida.
    unawaited(_refrescarInternet());
    // Ronda 17 M6-H1: actor de la sesión (fail-closed).
    try {
      _miActor = AuthService().displayName;
      _miTelegramId = AuthService().telegramId;
    } catch (_) {
      _miActor = null;
      _miTelegramId = null;
    }
    try {
      _esDueno = AuthService().isOwner;
    } catch (_) {
      _esDueno = false;
    }
    // 1.50 (A10-13·e): NO inventar ceros. Las tres lecturas
    // base (recientes, revisión y detalle) iban sin red:
    // un fallo transitorio abortaba la carga entera y la
    // pantalla nacía con sus ceros iniciales como verdad.
    // Ahora cada BLOQUE se actualiza solo cuando su fuente
    // responde; si falla, se conserva el último estado
    // bueno de ese bloque, se anota la lectura fallida (la
    // pantalla lo señaliza «Sin verificar») y «Reintentar»
    // sigue disponible.
    var ops = _ops;
    try {
      ops = await LocalDb.instance.recentOps();
    } catch (_) {
      lecturasFallidas++;
    }
    // Cura vista sync (incidente 2026-12-21, defecto
    // (a)): las ops NO terminales se leen SIN truncar
    // (opsPorSubir) y se FUSIONAN en la ventana: la lista
    // de recientes ya no puede expulsar una op viva por
    // 30 terminales más recientes — la ventana solo
    // recorta sobre las terminales. La lista sin filtrar
    // por autor queda en _porSubir: la sección «Por
    // subir» la parte en mías / de otro actor al pintar.
    var porSubir = _porSubir;
    try {
      porSubir = await LocalDb.instance.opsPorSubir();
    } catch (_) {
      lecturasFallidas++;
    }
    if (porSubir.isNotEmpty) {
      final enVentana = {for (final o in ops) '${o['op_uuid']}'};
      final vivasFuera = porSubir
          .where((o) => !enVentana.contains('${o['op_uuid']}'))
          .toList();
      if (vivasFuera.isNotEmpty) {
        ops = [...ops, ...vivasFuera]..sort((a, b) =>
            '${b['creada_ts']}'.compareTo('${a['creada_ts']}'));
      }
    }
    var bloqueadas = _bloqueadas;
    try {
      bloqueadas = await LocalDb.instance.opsNecesitanRevision();
    } catch (_) {
      lecturasFallidas++;
    }
    // 1.37 (137-31): las fallidas sin ventana, para «Qué
    // falló»; lectura tolerante como las demás de la
    // pantalla (si falla, la sección no sale y el héroe
    // sigue contando desde su propia lectura).
    // 1.37 (ASYNC-04): si la lectura falla se conserva la
    // lista anterior — héroe y sección salen de estas
    // listas y un cero inventado los descuadraría a ambos.
    var fallidas = _fallidas;
    try {
      fallidas = await LocalDb.instance.opsFallidas();
    } catch (_) {
      lecturasFallidas++;
    }
    // A10-13·e: el detalle también por bloque — si falla,
    // se conserva el último bueno (_det).
    var det = _det;
    try {
      det = await SyncEngine.instance.detalle();
    } catch (_) {
      lecturasFallidas++;
    }
    // Yunque B (YB-SYNC-01/02): el estado de la BAJADA de
    // este teléfono (tabla atascada sin verificar y tabla
    // más atrasada), tolerante: si la lectura falla, la
    // tarjeta simplemente no sale.
    // Yunque B (YB-SYNC-01/02): el diagnóstico de la bajada
    // se enriquece EN SEGUNDO PLANO (ver _cargarBajada): la
    // cola pinta primero con sus datos locales y la tarjeta
    // llega cuando la lectura ligera termina. Esperarlo aquí
    // retrasaba toda la pantalla (y rompía su arnés).
    // v1.2.9+46: contadores y detalle de fotos.
    int fPend = 0, fSub = 0, fErr = 0;
    List<Map<String, dynamic>> fDet = [];
    // H-12 (1.20): fotos de incidencias en error (otra tabla).
    var fotosIncError = <Map<String, dynamic>>[];
    try {
      fotosIncError = await LocalDb.instance.fotosIncidenciasEnError();
    } catch (_) {
      lecturasFallidas++;
    }
    // 1.37 (ASYNC-04): incidencias locales en error de
    // subida. Tolerante como las demás: si la lectura falla
    // se conserva la lista de la carga anterior (nunca un
    // cero inventado que descuadre héroe y sección).
    var incLocalesError = _incLocalesError;
    try {
      incLocalesError = await LocalDb.instance.incidenciasLocalesEnError();
    } catch (_) {
      lecturasFallidas++;
    }
    // A-03 (1.21): comprobantes de pago en error.
    var compError = <Map<String, dynamic>>[];
    try {
      compError = await ComprobantesService.instance.comprobantesEnError();
    } catch (_) {
      lecturasFallidas++;
    }
    // 1.37 (ASYNC-06, SYNC-05d): filtro de autor para el
    // no-dueño sobre comprobantes y fotos de incidencias,
    // con el mismo criterio que las ops (esOpMia) y las
    // fotos de la cola (fotoVisibleParaActor): su héroe y
    // su sección solo nombran lo suyo. Las listas filtradas
    // son las que alimentan héroe, sección y tarjetas.
    if (!_esDueno) {
      compError = compError
          .where((c) => comprobanteVisibleParaActor(c,
              esDueno: false, miActor: _miActor))
          .toList();
      fotosIncError = fotosIncError
          .where((f) => fotoIncidenciaVisibleParaActor(f,
              esDueno: false, miActor: _miActor))
          .toList();
      incLocalesError = incLocalesError
          .where((inc) => fotoIncidenciaVisibleParaActor(inc,
              esDueno: false, miActor: _miActor))
          .toList();
    }
    // 1.36 (136-142): comprobantes aún pendientes de subir —
    // entran en el total del héroe para que no diga «Todo
    // al día» con un comprobante vivo fuera de ops_queue.
    var compPendientes = 0;
    try {
      compPendientes = await LocalDb.instance.contarComprobantesPendientes();
    } catch (_) {
      lecturasFallidas++;
    }
    // 1.29 (Oleada 6, D-A3): las filas vivas de la cola se
    // leen UNA vez, con el sello de autor (v68), y de ahí
    // salen contadores y detalle. Antes los contadores eran
    // COUNT(*) globales: un entrenador veía en la cabecera
    // las fotos de TODOS. Sin límite en la lectura: los
    // contadores del no-dueño se calculan sobre el conjunto
    // ya filtrado por autor (la lista truncada a 50 no
    // puede ser su fuente sin mentir); las filas son
    // ligeras (sin blobs) y la cola viva es corta por
    // diseño (lo completado sale de este conjunto).
    List<Map<String, dynamic>> filasFotos = [];
    try {
      final db = await LocalDb.instance.db;
      filasFotos = await db.query(
        'fotos_cola',
        columns: [
          'id',
          'op_uuid',
          'tipo',
          'cliente_id',
          'suplemento_id',
          'ruta_local',
          'estado',
          'intentos',
          'ultimo_error',
          'creado_en',
          'proximo_intento_en',
          'forzar_qos',
          'tamano_bytes',
          'telegram_id'
        ],
        where: "estado IN ('pendiente', 'subiendo', 'error')",
        orderBy: 'creado_en DESC',
      );
      // 1.39 (fotos-inscripción, C1): las variantes
      // 'completada' de ESTAS MISMAS fotos también se
      // cargan: sin ellas el grupo no puede saber que su
      // display ya subió y se vinculó, y la foto se leía
      // «pendiente» por la original en espera QoS. Una
      // foto sin ninguna variante viva no entra (está
      // subida del todo: nada que enseñar), y las
      // hermanas pasan por los mismos filtros de autor
      // y de protegidos que las vivas, fila a fila.
      final uuidsVivos = <String>{
        for (final f in filasFotos) '${f['op_uuid'] ?? ''}',
      }..remove('');
      if (uuidsVivos.isNotEmpty) {
        final hermanas = await db.query(
          'fotos_cola',
          columns: [
            'id',
            'op_uuid',
            'tipo',
            'cliente_id',
            'suplemento_id',
            'ruta_local',
            'estado',
            'intentos',
            'ultimo_error',
            'creado_en',
            'proximo_intento_en',
            'forzar_qos',
            'tamano_bytes',
            'telegram_id'
          ],
          where: "estado = 'completada' AND op_uuid IN "
              "(${List.filled(uuidsVivos.length, '?').join(',')})",
          whereArgs: uuidsVivos.toList(),
        );
        filasFotos = [...filasFotos, ...hermanas];
      }
    } catch (_) {
      lecturasFallidas++;
    }
    if (_esDueno) {
      // El dueño ve el total global, como siempre.
      // 1.35 (SP-05): conteos POR FOTO (estado conjunto del
      // grupo), no por variante.
      final conteosF = conteosFotosPorFoto(filasFotos);
      fPend = conteosF.pendientes;
      fSub = conteosF.subiendo;
      fErr = conteosF.error;
      fDet = filasFotos;
    }
    // v1.12.0 (E1/E2): totales reales (la lista visible tiene
    // límite) + retenidas + la más antigua, para el resumen en
    // sencillo y el botón «Subir ahora».
    // A10-02·e (OPT): los conteos GLOBALES solo se piden
    // para el dueño. Al no-dueño se le sobrescribían después
    // con las consultas «De» (por autor) — pedirlos era
    // trabajo tirado y, peor, si las «De» fallaban, las
    // retenidas y la antigüedad se quedaban con los valores
    // GLOBALES (de otros) en su pantalla. Sin dueño, el
    // punto de partida es lo de la carga anterior y solo
    // lo rellenan sus consultas por autor.
    var retenidas = _esDueno ? 0 : _retenidas;
    var totalPendientes = 0;
    var desglosePendientes = <String, int>{};
    String? masAntiguaIso = _esDueno ? null : _masAntiguaIso;
    if (_esDueno) {
      try {
        retenidas = await LocalDb.instance.countOpsRetenidas();
        totalPendientes = await LocalDb.instance.countPendingOps();
        desglosePendientes =
            await LocalDb.instance.conteoPendientesPorTipo();
        masAntiguaIso = await LocalDb.instance.isoOpPendienteMasAntigua();
      } catch (_) {
        lecturasFallidas++;
      }
    }
    // 1.29 (Oleada 6, FA-06): en la vista del DUEÑO, el
    // desglose por autor de las pendientes GLOBALES (la
    // cifra de cabecera NO cambia: sigue siendo el total
    // global de countPendingOps, el mismo de Salud del
    // sync) y el directorio de nombres para las etiquetas
    // de las filas. Se lee el conjunto completo de
    // pendientes (columnas ligeras), no la lista reciente
    // de 30: el desglose tiene que sumar el total.
    var pendientesMias = 0;
    var pendientesDeOtros = 0;
    var pendientesSinAutor = 0;
    var nombresPorTelegram = <int, String>{};
    if (_esDueno) {
      try {
        final db = await LocalDb.instance.db;
        // 1.35 (SP-03): el desglose se lee sobre el MISMO
        // conjunto que el total (countPendingOps: pendiente
        // + enviada + error), no solo 'pendiente'.
        final pendientes = await db.query('ops_queue',
            columns: ['op_uuid', 'tipo', 'payload', 'telegram_id'],
            where: "estado IN ('pendiente', 'enviada', 'error')");
        final desg = desglosePendientesPorAutor(pendientes,
            miActor: _miActor, miTelegramId: _miTelegramId);
        pendientesMias = desg.mias;
        pendientesDeOtros = desg.deOtros;
        pendientesSinAutor = desg.sinAutor;
        final rawDir = await LocalDb.instance.getMeta('usuarios_apk');
        if (rawDir != null && rawDir.isNotEmpty) {
          final dec = jsonDecode(rawDir);
          if (dec is List) {
            for (final e in dec) {
              if (e is Map) {
                final tid = int.tryParse('${e['telegram_id'] ?? ''}');
                final nombre = '${e['nombre'] ?? ''}'.trim();
                if (tid != null && nombre.isNotEmpty) {
                  nombresPorTelegram[tid] = nombre;
                }
              }
            }
          }
        }
      } catch (_) {
        lecturasFallidas++;
      }
    }
    // Ronda 17 M6-H1: un no-dueño solo ve sus ops (y el banner
    // cuenta solo lo suyo: exacto si la lista no se truncó en 30).
    // 1.39 (Hydrogen H1-05): la Cola juzga la autoría del
    // no-dueño con la variante que falla CERRADO
    // (esOpMiaAuditoria, la misma de _cancelar desde
    // G15-05): una op SIN firma no se le atribuye en la
    // lista, ni en los conteos (propias, retenidas,
    // antigüedad, héroe), ni al reenviar. Antes la lista y
    // los conteos usaban la variante que falla ABIERTO y
    // la misma op sin firma era «suya» para verla y
    // contarla, «sin autor conocido» para el desglose
    // (SP-03) y «no tuya» para cancelarla.
    final opsVisibles = _esDueno
        ? ops
        : ops
            .where((o) => esOpMiaAuditoria(o,
                miActor: _miActor, miTelegramId: _miTelegramId))
            .toList();
    final bloqueadasVisibles = _esDueno
        ? bloqueadas
        : bloqueadas
            .where((o) => esOpMiaAuditoria(o,
                miActor: _miActor, miTelegramId: _miTelegramId))
            .toList();
    final fallidasVisibles = _esDueno
        ? fallidas
        : fallidas
            .where((o) => esOpMiaAuditoria(o,
                miActor: _miActor, miTelegramId: _miTelegramId))
            .toList();
    // Ronda 17 M6-H1 (extensión) + 1.29 (Oleada 6, D-A3):
    // a un no-dueño, la lista Y los contadores de fotos
    // pasan por DOS filtros que se componen: (1) el de
    // AUTOR de v68 (fotoVisibleParaActor: suyas selladas;
    // las previas sin sello son del dueño y no se le
    // enseñan) y (2) el de cliente protegido vigente (la
    // fila enseña la miniatura: la foto pendiente de un
    // protegido no se muestra ni siendo de su autor).
    var fotosVisibles = fDet;
    // 1.37 (D-03): si el filtro de protegidos cae en ESTA
    // carga, la pastilla de fotos debe decirlo (ver
    // _fotosSinVerificar); nace false en cada carga.
    var filtroProtegidosFallo = false;
    if (!_esDueno) {
      var porAutor = filasFotos
          .where((f) => fotoVisibleParaActor(f,
              esDueno: false, miTelegramId: _miTelegramId))
          .toList();
      Set<int>? protegidos;
      try {
        // D-03 (1.21): solo hacen falta los clientes de las
        // fotos en juego, no el espejo entero.
        final idsFotos = <int>{
          for (final f in porAutor)
            if (f['cliente_id'] is int) f['cliente_id'] as int,
        };
        final clientes = idsFotos.isEmpty
            ? <Map<String, dynamic>>[]
            : await LocalDb.instance
                .mirrorPorIds('clientes', idsFotos.toList());
        protegidos = <int>{
          for (final c in clientes)
            if (esVistaProtegida(c)) c['id'] as int,
        };
      } catch (e) {
        // 1.37 (137-17): FAIL-CLOSED con rastro. Antes el
        // catch era vacío y la lista quedaba solo con el
        // filtro de autor: si la consulta de protegidos
        // lanzaba, la miniatura de un cliente protegido se
        // enseñaba igual. Ahora el fallo se anota y
        // protegidos queda null → el filtro no enseña
        // ninguna foto hasta que la consulta funcione.
        AppLog.error('cola', 'filtro_protegidos_fallo', d: '$e');
        protegidos = null;
        // 1.37 (D-03): el cero que deja este fallo no es
        // «sin fotos»: se marca para que la pastilla pinte
        // el estado no-leído y ofrezca el reintento.
        filtroProtegidosFallo = true;
      }
      porAutor = filtrarFotosProtegidos(porAutor, protegidos);
      fotosVisibles = porAutor;
      // 1.35 (SP-05): también aquí, conteos por foto.
      final conteosF = conteosFotosPorFoto(porAutor);
      fPend = conteosF.pendientes;
      fSub = conteosF.subiendo;
      fErr = conteosF.error;
    }
    // Ronda 17 M6-H1+H3: a un no-dueño, el banner cuenta
    // solo lo suyo (el total de BD es global).
    var totalPendientesFinal = totalPendientes;
    var desgloseFinal = desglosePendientes;
    if (!_esDueno) {
      // Respaldo (ventana): solo queda si la lectura de BD de
      // abajo lanza; el valor bueno es el de la BD sin truncar.
      final pendientesPropias =
          opsVisibles.where((o) => o['estado'] == 'pendiente');
      totalPendientesFinal = pendientesPropias.length;
      desgloseFinal = <String, int>{};
      for (final o in pendientesPropias) {
        final t = '${o['tipo']}';
        desgloseFinal[t] = (desgloseFinal[t] ?? 0) + 1;
      }
      // Yunque 3 (K7-2): el total y el desglose del entrenador
      // salen de la BD con su filtro de autor (el mismo
      // esOpMia de la lista visible), no de la ventana de 30:
      // con 35 pendientes propias entre aplicadas ajenas la
      // tarjeta decía 30.
      try {
        final propias = await LocalDb.instance.conteoPendientesPropias(
          esMia: (o) => esOpMiaAuditoria(o,
              miActor: _miActor, miTelegramId: _miTelegramId),
        );
        totalPendientesFinal = propias.total;
        desgloseFinal = propias.porTipo;
      } catch (_) {
        lecturasFallidas++;
      }
      // Yunque 4 (L7-3): la antigüedad de la más antigua y
      // las retenidas que alimentan la tarjeta, el aviso de
      // 6 h y el botón «Subir ahora» también son DEL AUTOR:
      // las lecturas globales le atribuían al entrenador la
      // op vieja retenida del dueño en el teléfono
      // compartido.
      try {
        retenidas = await LocalDb.instance.countOpsRetenidasDe(
          esMia: (o) => esOpMiaAuditoria(o,
              miActor: _miActor, miTelegramId: _miTelegramId),
        );
        masAntiguaIso = await LocalDb.instance.isoOpPendienteMasAntiguaDe(
          esMia: (o) => esOpMiaAuditoria(o,
              miActor: _miActor, miTelegramId: _miTelegramId),
        );
      } catch (_) {
        lecturasFallidas++;
      }
    }
    // Yunque 3 (K7-1): los conteos del héroe (error/enviada)
    // salen de la BD, no de _ops truncada. Para el dueño son
    // globales; para el entrenador van filtrados por el mismo
    // esOpMia. Si la lectura lanza, quedan los de la carga
    // anterior (nunca un cero inventado a mitad de sesión).
    var heroEnLimbo = _heroEnLimbo;
    try {
      final hero = await LocalDb.instance.conteosHeroeCola(
        esMia: _esDueno
            ? null
            : (o) => esOpMiaAuditoria(o,
                miActor: _miActor, miTelegramId: _miTelegramId),
      );
      heroEnLimbo = hero.enviada;
    } catch (_) {
      lecturasFallidas++;
    }
    // 1.35 (CAMPO-9): el detalle se agrupa por foto y cada
    // foto se identifica por el nombre de su entidad.
    // FOTO-IMPL-4: el conjunto de fotos cuya op de
    // vinculación ya consta 'aplicada' (confirmadas en el
    // servidor): sin ese dato, una foto vinculada solo en el
    // teléfono se leería «subida» antes de tiempo. Si la
    // lectura falla, el conjunto queda vacío y las fotos se
    // leen «Confirmando…» — el lado honesto del error.
    var confirmadasFotos = const <String>{};
    try {
      confirmadasFotos =
          await FotosColaService.instance.fotosConfirmadasEnServidor({
        for (final f in fotosVisibles) '${f['op_uuid'] ?? ''}',
      });
    } catch (_) {
      lecturasFallidas++;
    }
    final fotosGrupos =
        agruparFotosCola(fotosVisibles, confirmadas: confirmadasFotos);
    final nombresFotos = await _nombresDeFotos(fotosGrupos);
    // 1.39 (G15-01): el registro de descartes de dinero.
    // 1.39 (Hydrogen H1-02, confirmado en adjudicación): el
    // registro es SOLO del dueño — vive hasta que ÉL lo
    // reconoce y su nota es interna: un no-dueño ni lo lee
    // (la lista queda vacía para su sesión).
    var descartesDinero =
        _esDueno ? _descartesDinero : <Map<String, dynamic>>[];
    if (_esDueno) {
      try {
        descartesDinero = descartesDineroDesdeMeta(
            await LocalDb.instance.getMeta('descartes_dinero_cola'));
      } catch (_) {
        lecturasFallidas++;
      }
    }
    // 1.39 (GD-06): contextos de dinero de las filas que
    // se deciden (fallidas, bloqueadas, recientes). El
    // filtro barato por el payload crudo acota los
    // detallesDeOp a las candidatas a dinero.
    final contextosOp = <String, String>{};
    for (final op in [
      ...opsVisibles,
      ...bloqueadasVisibles,
      ...fallidasVisibles,
    ]) {
      final crudo = '${op['payload'] ?? ''}';
      // 20×20 T3 · S14-05: la entrega confirmada no trae
      // monto/neto/total en su payload — sin esta vía,
      // su contexto (entrenador e ítems) nunca se pedía.
      if (!crudo.contains('"monto"') &&
          !crudo.contains('"neto"') &&
          !crudo.contains('"total"') &&
          '${op['tipo']}' != 'confirmar_entrega') {
        continue;
      }
      try {
        final c = await contextoDineroDeOp(op);
        if (c != null) contextosOp['${op['op_uuid']}'] = c;
      } catch (_) {}
    }
    if (mounted) {
      setState(() {
        _ops = opsVisibles;
        _porSubir = porSubir;
        _bloqueadas = bloqueadasVisibles;
        // P-GES-14: la partición por diseño sale de la
        // misma lista visible: _fallidas conserva solo
        // los fallos de subida/revisión reales.
        _fallidas =
            fallidasVisibles.where((o) => !opEsDescartePorDiseno(o)).toList();
        _fallidasDiseno =
            fallidasVisibles.where(opEsDescartePorDiseno).toList();
        _det = det;
        _fotosPendientes = fPend;
        _fotosSubiendo = fSub;
        _fotosError = fErr;
        _fotosSinVerificar = filtroProtegidosFallo;
        _descartesDinero = descartesDinero;
        _lecturaSinVerificar = colaLecturaSinVerificar(
            lecturasFallidas: lecturasFallidas,
            filtroProtegidosFallo: filtroProtegidosFallo);
        _fotosGrupos = fotosGrupos;
        _nombresFotos = nombresFotos;
        _fotosIncError = fotosIncError;
        _incLocalesError = incLocalesError;
        _compError = compError;
        _compPendientes = compPendientes;
        _titulosOp = {
          for (final op in [
            ...opsVisibles,
            ...bloqueadasVisibles,
            ...fallidasVisibles,
          ])
            '${op['op_uuid']}': tituloDeOp(op),
        };
        _contextosOp = contextosOp;
        _retenidas = retenidas;
        _heroEnLimbo = heroEnLimbo;
        _totalPendientes = totalPendientesFinal;
        _desglosePendientes = desgloseFinal;
        _masAntiguaIso = masAntiguaIso;
        _pendientesMias = pendientesMias;
        _pendientesDeOtros = pendientesDeOtros;
        _pendientesSinAutor = pendientesSinAutor;
        _nombresPorTelegram = nombresPorTelegram;
      });
    }
    unawaited(_cargarBajada());
    unawaited(_evaluarVigilanciaAlCargar());
  }

  /// 1.50 (A10-07·e): la comprobación de la vigilancia se
  /// hace EXPLÍCITA al cargar la Cola: se llama a
  /// evaluarVigilanciaSync() por su efecto (las reglas M4
  /// del Centro se evalúan y sus avisos quedan registrados
  /// allí), sin guardar un conteo que nadie leía — ese
  /// conteo se escribió durante años sin que build() lo
  /// pintara jamás. evaluarVigilanciaSync nunca lanza.
  Future<void> _evaluarVigilanciaAlCargar() async {
    await evaluarVigilanciaSync();
  }

  /// 1.35 (CAMPO-9): nombres de las entidades de los
  /// grupos de fotos, desde el espejo local, para que la
  /// fila diga «Foto de <cliente>» en vez de un id. Claves
  /// 'c<clienteId>' y 's<suplementoId>'. Tolerante: sin
  /// espejo o sin nombre, la fila cae a su etiqueta por id.
  Future<Map<String, String>> _nombresDeFotos(
      List<GrupoFotoCola> grupos) async {
    final out = <String, String>{};
    try {
      // mirrorPorIds devuelve la data ya decodificada con
      // la columna 'id' garantizada.
      final idsC = grupos.map((g) => g.clienteId).whereType<int>().toSet();
      if (idsC.isNotEmpty) {
        final filas =
            await LocalDb.instance.mirrorPorIds('clientes', idsC.toList());
        for (final f in filas) {
          final id = (f['id'] as num?)?.toInt();
          final n = f['nombre'];
          if (id != null && n is String && n.trim().isNotEmpty) {
            out['c$id'] = n.trim();
          }
        }
      }
      final idsS = grupos.map((g) => g.suplementoId).whereType<int>().toSet();
      if (idsS.isNotEmpty) {
        final filas =
            await LocalDb.instance.mirrorPorIds('suplementos', idsS.toList());
        for (final f in filas) {
          final id = (f['id'] as num?)?.toInt();
          final n = f['nombre'];
          if (id != null && n is String && n.trim().isNotEmpty) {
            out['s$id'] = n.trim();
          }
        }
      }
    } catch (_) {}
    return out;
  }

  /// Yunque B (YB-SYNC-01/02): lee el diagnóstico de la
  /// BAJADA de este teléfono sin bloquear la carga de la
  /// cola: el rastro persistente del atasco
  /// ([SyncEngine.atascoSinVerificar]) y la tabla más
  /// atrasada, calculada directa de los watermarks (la foto
  /// completa del motor incluye red y no debe esperarse
  /// para pintar una pantalla local). Tolerante: si la
  /// lectura falla, la tarjeta simplemente no sale.
  Future<void> _cargarBajada() async {
    try {
      final atasco = await SyncEngine.instance.atascoSinVerificar();
      final minR = await LocalDb.instance
          .tablaMasAtrasada(excluir: {'borrados'}, esAdmin: _esDueno);
      final ss =
          int.tryParse(await LocalDb.instance.getMeta('server_seq') ?? '0') ??
              0;
      final atrasada = minR.tabla != null && ss > minR.wm
          ? SyncEngine.nombreAmigableTabla(minR.tabla!)
          : null;
      if (!mounted) return;
      if (_atasco != atasco || _tablaAtrasada != atrasada) {
        setState(() {
          _atasco = atasco;
          _tablaAtrasada = atrasada;
        });
      }
    } catch (_) {}
  }

  /// v1.2.9+46: reintenta una foto específica (resetea backoff).
  /// 1.35 (CAMPO-9/SP-07): el reintento es POR FOTO —
  /// resetea el backoff de todas sus variantes (cada una
  /// pasa por reintentarFotoCola, con su filtro de autor).
  Future<void> _reintentarFotoGrupo(GrupoFotoCola g) async {
    // Ronda 17 M6-H2: candado anti-doble-toque.
    if (_fotosReintentando.contains(g.opUuid)) return;
    _fotosReintentando.add(g.opUuid);
    try {
      final db = await LocalDb.instance.db;
      final tocadas = await reintentarFotoGrupoCola(db, g.opUuid,
          esDueno: _esDueno, miTelegramId: _miTelegramId);
      if (tocadas == 0) {
        if (mounted) {
          mostrarSnack(context, 'Esa foto se está subiendo ahora mismo',
              significado: SignificadoChip.alerta);
        }
        await _cargar();
        return;
      }
      AppLog.info('fotos', 'reintento_manual', d: 'op=${g.opUuid}');
      await _cargar();
      if (mounted) {
        mostrarSnack(context, 'Foto marcada para reintento',
            significado: SignificadoChip.exito);
      }
      // Disparar sincronización para procesarla de inmediato.
      unawaited(SyncEngine.instance.push());
    } catch (e) {
      AppLog.error('fotos', 'reintento_manual_fallo', d: 'op=${g.opUuid} · $e');
      if (mounted) {
        mostrarSnack(context, 'No se pudo reintentar: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
    } finally {
      _fotosReintentando.remove(g.opUuid);
    }
  }

  /// v1.2.9+46: reintenta todas las fotos pendientes/con error.
  Future<void> _reintentarTodasFotos() async {
    // Ronda 17 M6-H2: candado anti-doble-toque.
    if (_reintentandoTodasFotos) return;
    _reintentandoTodasFotos = true;
    try {
      final db = await LocalDb.instance.db;
      // 1.30 (Oleada 9, ítem 11): la mutación vive en
      // reintentarTodasFotosCola, con el filtro de autor:
      // el no-dueño solo marca las suyas; el dueño conserva
      // la cola completa (su reintento es el rescate).
      // 1.39 (G15-11): el aviso anuncia el conteo REAL que
      // devuelve la base (fotos marcadas), no el calculado
      // antes desde la memoria de la pantalla.
      final n = await reintentarTodasFotosCola(db,
          esDueno: _esDueno, miTelegramId: _miTelegramId);
      AppLog.info('fotos', 'reintento_manual_todas', d: 'tocadas=$n');
      await _cargar();
      if (mounted) {
        mostrarSnack(
            context,
            n == 0
                ? 'No había fotos por reintentar'
                : n == 1
                    ? '1 foto marcada para reintento'
                    : '$n fotos marcadas para reintento',
            significado:
                n == 0 ? SignificadoChip.alerta : SignificadoChip.exito);
      }
      if (n > 0) unawaited(SyncEngine.instance.push());
    } catch (e) {
      AppLog.error('fotos', 'reintento_manual_todas_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context, 'No se pudo reintentar: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
    } finally {
      _reintentandoTodasFotos = false;
    }
  }

  /// H-12 (1.20): reintento DELIBERADO de las fotos de
  /// incidencias en 'error' cuyo archivo local aún existe. Las
  /// que perdieron el archivo no se reactivan: volverían a
  /// fallar al instante y el conteo mentiría.
  Future<void> _reintentarFotosIncidencias() async {
    if (_reintentandoFotosInc) return;
    _reintentandoFotosInc = true;
    try {
      final ids = [
        for (final f in _fotosIncError)
          if (f['recuperable'] == true) '${f['id']}',
      ];
      final n = await LocalDb.instance.reactivarFotosIncidenciasError(ids);
      AppLog.info('fotos', 'reintento_incidencias_manual', d: 'reactivadas=$n');
      await _cargar();
      if (mounted) {
        // 1.39 (G15-11): un 0 no se celebra en verde.
        mostrarSnack(
            context,
            n == 0
                ? 'Ninguna foto de incidencias se pudo reintentar'
                : n == 1
                    ? 'Foto de incidencia marcada para reintento'
                    : '$n fotos de incidencias marcadas para reintento',
            significado:
                n == 0 ? SignificadoChip.alerta : SignificadoChip.exito);
      }
      SyncEngine.instance.reintentarFotosIncidencias();
    } catch (e) {
      if (mounted) {
        mostrarSnack(context, 'Sigue pendiente de subir; se reintentará solo.',
            significado: SignificadoChip.alerta);
      }
    } finally {
      _reintentandoFotosInc = false;
    }
  }

  bool _reintentandoComp = false;

  /// A-03 (1.21): reintento DELIBERADO de los comprobantes de
  /// pago en 'error' cuyo archivo sigue en el teléfono (el
  /// servicio decide; aquí solo se dispara y se reporta).
  Future<void> _reintentarComprobantes() async {
    if (_reintentandoComp) return;
    _reintentandoComp = true;
    try {
      final n = await ComprobantesService.instance.reactivarComprobantesError();
      await _cargar();
      if (mounted) {
        // 1.37 (A-01): con 0 reactivados (todos saltados por
        // archivo ausente) el aviso NO suena a éxito ni
        // anuncia «0 comprobantes marcados»: dice que
        // ninguno se pudo reintentar y por qué — esos
        // comprobantes tienen su salida en el «Descartar»
        // de su fila en «Qué falló».
        if (n == 0) {
          mostrarSnack(
              context,
              'Ningún comprobante se pudo reintentar: su '
              'archivo ya no está en este teléfono',
              significado: SignificadoChip.alerta);
        } else {
          mostrarSnack(
              context,
              n == 1
                  ? 'Comprobante marcado para reintento'
                  : '$n comprobantes marcados para reintento',
              significado: SignificadoChip.exito);
        }
      }
      unawaited(ComprobantesService.instance.procesar());
    } catch (e) {
      if (mounted) {
        mostrarSnack(context, 'Sigue pendiente de subir; se reintentará solo.',
            significado: SignificadoChip.alerta);
      }
    } finally {
      _reintentandoComp = false;
    }
  }

  // 1.39 (GD-07): fuera la tarjeta de comprobantes en
  // error que vivía en el pliegue (A-03): duplicaba las
  // filas de «Qué falló» (_filaComprobanteFallido, con su
  // mismo _reintentarComprobantes por fila). Los
  // comprobantes en error se listan y se resuelven SOLO
  // en «Qué falló».

  Future<void> _sincronizar() async {
    setState(() {
      _sincronizando = true;
      _progresoSync = null;
      _ultimaFaseSync = null;
    });
    SyncResultado? resultado;
    try {
      // v1.4.0: vibración sutil al tocar, sin bloquear la sync.
      unawaited(vibrarConfirmacion());
      // v1.2.5 (D14): "Sincronizar ahora" cancela el backoff de reintentos.
      // v1.8.0 (Frente 5): el resumen se arma con el SyncResultado
      // de ESTA corrida (run() ya no traga el «no corrió»).
      resultado = await SyncEngine.instance.run(
        forzar: true,
        onProgreso: (p) {
          // v1.4.0: throttle de setState (~150 ms) para no saturar la
          // UI — PERO los cambios de fase y el tick final pasan
          // siempre (Argón: si no, la barra se queda visualmente
          // a medias y el último mensaje nunca se anuncia).
          final esCambioFase = p.fase != _ultimaFaseSync;
          final esFinal =
              p.actual != null && p.total != null && p.actual == p.total;
          final ahoraMs = DateTime.now().millisecondsSinceEpoch;
          if (!esCambioFase && !esFinal && ahoraMs - _ultimoProgresoMs < 150) {
            return;
          }
          _ultimoProgresoMs = ahoraMs;
          _ultimaFaseSync = p.fase;
          if (mounted) setState(() => _progresoSync = p);
        },
      );
    } catch (_) {
      // El motor captura sus errores en el SyncResultado; si algo
      // escapó hasta aquí, resultado queda null y el resumen lo
      // dice como error (nunca como éxito).
      resultado = null;
    } finally {
      // A10-15·e (SOL): la bandera se suelta ANTES de la
      // recarga — el finally esperaba a _cargar() entera
      // con _sincronizando aún puesto, reteniendo el botón
      // y la guarda durante toda la relectura. El resultado
      // final es el mismo: sync, bandera libre y recarga.
      if (mounted) {
        setState(() {
          _sincronizando = false;
          _progresoSync = null;
        });
      } else {
        _sincronizando = false;
        _progresoSync = null;
      }
      await _cargar();
    }
    // Resumen post-sync (solo en sincronización manual desde aquí)
    if (mounted) _mostrarResumen(resultado);
  }

  /// F3B-43: los grupos fijos por desenlace con su
  /// conteo, en el orden de trabajo de la cola. Cada grupo
  /// se pinta siempre (también en cero: el panel es fijo),
  /// con icono+palabra — el estado nunca va solo por color.
  Widget _panelDesenlacesCola({
    required int conError,
    required int esperando,
    required int enRevision,
    required int recientes,
  }) {
    Widget grupo(IconData icono, String nombre, int conteo, Color color) {
      return Expanded(
        child: Column(
          children: [
            Icon(icono, size: 20, color: color),
            const SizedBox(height: 4),
            Text('$conteo',
                style: AppTexto.subtitulo.copyWith(
                  fontWeight: FontWeight.w800,
                  fontFeatures: const [FontFeature.tabularFigures()],
                )),
            // 1.50 (B4c-04, MATIZADA): las etiquetas del
            // panel van a UNA línea (el nombre corto
            // «Pendientes» sustituye al de dos líneas).
            Text(nombre,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: AppTexto.minuscula.copyWith(
                    color: AppColores.textoSecundario(context))),
          ],
        ),
      );
    }

    return Tarjeta(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          grupo(Icons.warning_amber_rounded, 'Con error', conError,
              AppColores.error),
          grupo(Icons.schedule_rounded, 'Pendientes', esperando,
              AppColores.alerta),
          grupo(Icons.rate_review_rounded, 'En revisión', enRevision,
              AppColores.alerta),
          grupo(Icons.history_rounded, 'Recientes', recientes,
              AppColores.textoSecundario(context)),
        ],
      ),
    );
  }

  /// v1.12.0 (E1): resumen de la cola en palabras claras.
  Widget _tarjetaColaEnSencillo() {
    if (_totalPendientes == 0) {
      // 1.33 (coherencia de sync, §7.1 de la investigación):
      // esta tarjeta solo sabe de la SUBIDA — su condición
      // es la cola de operaciones — y su frase se
      // re-etiqueta a esa verdad parcial: el «Todo está al
      // día» global desaparece de aquí (solo lo puede
      // afirmar quien componga el estado entero, como el
      // héroe o la Salud). Y si el detalle trae un error de
      // corrida vigente — la bajada rota con la subida sana
      // del caso de Jc — la tarjeta lo dice y pierde el
      // verde triunfal. 1.38: lo que dice es el ESTADO (la
      // pierna no está al día), no la causa: la causa se
      // pinta una sola vez, en la banda de alerta del
      // panel (ver la línea «Ojo:» de abajo).
      final errorVigente = _textoErrorVisible;
      // Fase 1 (SYNC-08): el aviso nombra la pierna REAL del
      // error vigente (la trae detalle()): con un error de
      // subida o de sesión, acusar a «la descarga» era decir
      // lo contrario de lo que pasó. Sin pierna conocida
      // (legado), la frase neutra no acusa a nadie.
      final avisoPierna = switch (_det.errorPierna) {
        'subida' => 'la subida no está al día',
        'bajada' || 'incidencias' => 'la descarga no está al día',
        'sesion' => 'la sesión no está al día',
        _ => 'la sincronización no está al día',
      };
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppEspacio.md),
        decoration: BoxDecoration(
          // Corte B de Argón (B-1): con error vigente la
          // tarjeta va en la superficie de ALERTA resuelta
          // por tema (con su borde), no en avisoFondo
          // sólido: sobre #92400E el texto de cuerpo en los
          // temas claros (claro/Sol) caía a 2,18:1, ilegible.
          color: errorVigente == null
              ? AppColores.exito.withValues(alpha: 0.10)
              : AppColores.alertaSuperficie(context),
          border: errorVigente == null
              ? null
              : Border.all(color: AppColores.alertaBorde(context)),
          borderRadius: BorderRadius.circular(AppRadio.md),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // F2F-17 (109-05): un solo sistema de iconos
            // (Material) en esta tarjeta — fuera la mezcla
            // ✅📷🧾⚠️ de emojis con los iconos de la app.
            const Row(
              children: [
                Icon(Icons.check_circle_rounded,
                    size: 18, color: AppColores.exito),
                SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'No tienes operaciones por subir.',
                    style: AppTexto.cuerpo,
                  ),
                ),
              ],
            ),
            // 1.35 (SP-04): con 0 operaciones pero fotos en
            // la cola, el resumen NO declara vacío total:
            // nombra las fotos (por foto, SP-05).
            if (_fotosPendientes + _fotosSubiendo > 0) ...[
              const SizedBox(height: 4),
              Row(
                children: [
                  const Icon(Icons.photo_camera_rounded,
                      size: 18, color: AppColores.info),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      // (1.36 H-B4 136-914) plural real.
                      'Además, ${_fotosPendientes + _fotosSubiendo} '
                      '${(_fotosPendientes + _fotosSubiendo) == 1 ? 'foto' : 'fotos'} por subir.',
                      style: AppTexto.cuerpo,
                    ),
                  ),
                ],
              ),
            ],
            // UI136-12: los comprobantes de transferencia
            // también se nombran — el héroe los suma a su
            // total y esta tarjeta no los mencionaba: con
            // 0 operaciones y 1 comprobante, el héroe
            // anunciaba 1 y aquí no se decía de qué.
            if (_esDueno && _compPendientes > 0) ...[
              const SizedBox(height: 4),
              Row(
                children: [
                  const Icon(Icons.receipt_long_rounded,
                      size: 18, color: AppColores.info),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Además, $_compPendientes '
                      '${_compPendientes == 1 ? 'comprobante' : 'comprobantes'} '
                      'de transferencia por subir.',
                      style: AppTexto.cuerpo,
                    ),
                  ),
                ],
              ),
            ],
            if (_fotosError > 0) ...[
              const SizedBox(height: 4),
              Row(
                children: [
                  const Icon(Icons.warning_amber_rounded,
                      size: 18, color: AppColores.error),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      // 1.39 (GD-07): la referencia direccional
                      // decía «en «Fotos», aquí abajo» cuando la
                      // tarjeta de Fotos está ARRIBA de este
                      // pliegue; y desde GD-07 las fotos en error
                      // viven en «Qué falló», que también está
                      // arriba.
                      '$_fotosError '
                      '${_fotosError == 1 ? 'foto falló' : 'fotos fallaron'} al subir — '
                      'míralas en «Qué falló», aquí arriba.',
                      style: AppTexto.cuerpo,
                    ),
                  ),
                ],
              ),
            ],
            if (errorVigente != null) ...[
              const SizedBox(height: 4),
              Text(
                // 1.38 (campo 2026-11-20, «Aquí se repite»):
                // aquí va SOLO el estado — la pierna no está
                // al día — SIN el texto de la causa. La causa
                // la dice UNA sola vez la banda de alerta de
                // este mismo panel (la tarjeta roja de abajo),
                // que pinta el mismo _textoErrorVisible:
                // repetirla aquí dejaba dos tarjetas
                // adyacentes con el mismo texto palabra por
                // palabra y la misma hora.
                '⚠️ Ojo: $avisoPierna.',
                style: AppTexto.cuerpo,
              ),
            ],
          ],
        ),
      );
    }
    // 1.15: desglose por tipo de LO PENDIENTE, contado en la BD
    // (mismo conjunto que _totalPendientes). Antes se agrupaba
    // la lista reciente (30 ops de cualquier estado) y el
    // desglose no cuadraba con el encabezado.
    final porTipo = <String, int>{};
    for (final e in _desglosePendientes.entries) {
      final t = describirTipoOp(e.key);
      porTipo[t] = (porTipo[t] ?? 0) + e.value;
    }
    final desglose = porTipo.entries
        .map((e) => '${e.value} ${e.key.toLowerCase()}')
        .join(', ');
    final masAntigua =
        _masAntiguaIso != null ? parseFecha(_masAntiguaIso) : null;
    // E3 (mismo umbral que Mi nómina, 6 h): si la operación más
    // antigua lleva 6 horas o más sin subir, aviso ámbar aquí
    // también, que es donde el entrenador viene a subir.
    final horasSinSubir = horasSinSubirDesde(_masAntiguaIso, ahoraHabana());
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppEspacio.md),
      decoration: BoxDecoration(
        color: AppColores.alerta.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppRadio.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            // ARGON-138 P4-B1 (corrección cazada por el 4.º
            // caso): el plural salía «operaciónes» — la base
            // con tilde más el sufijo «es». La palabra entera
            // por número: operación / operaciones.
            'Tienes $_totalPendientes '
            '${_totalPendientes == 1 ? 'operación' : 'operaciones'} por subir'
            '${masAntigua != null ? ' · la más antigua es de ${hace(masAntigua)}' : ''}.',
            style: AppTexto.cuerpo.copyWith(fontWeight: FontWeight.w600),
          ),
          // 1.29 (Oleada 6, FA-06): el desglose por autor
          // junto a la cifra global (solo dueño: en su
          // vista el total es el de TODAS las cuentas del
          // teléfono; el de un entrenador ya viene
          // recortado a lo suyo y no llevaría esta línea).
          if (_esDueno) ...[
            const SizedBox(height: 4),
            Text(
              // 1.35 (SP-03 + SP-11): desglose y total sobre
              // el mismo conjunto (mias + deOtros + sinAutor
              // == total) y las legadas sin firma en su clase.
              '$_totalPendientes pendientes · $_pendientesMias tuyas · '
              '$_pendientesDeOtros de otros'
              '${_pendientesSinAutor > 0 ? ' · $_pendientesSinAutor sin autor conocido' : ''}',
              style: AppTexto.secundario,
            ),
          ],
          if (desglose.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(desglose, style: AppTexto.secundario),
          ],
          if (horasSinSubir != null &&
              horasSinSubir >= kHorasAvisoSinSubir) ...[
            const SizedBox(height: 4),
            Text(
              '⚠ Llevas ${horasSinSubir.toStringAsFixed(0)} horas sin subir '
              'operaciones. Toca «Sincronizar ahora» cuando tengas conexión.',
              style: AppTexto.cuerpo.copyWith(
                  color: AppColores.alerta, fontWeight: FontWeight.w600),
            ),
          ],
          if (_retenidas > 0) ...[
            const SizedBox(height: 4),
            Text(
              '$_retenidas recién '
              '${_retenidas == 1 ? 'creada' : 'creadas'} en ventana de edición: '
              'suben solas en unos segundos, o toca «Subir ahora».',
              style: AppTexto.secundario,
            ),
          ],
          if (_fotosPendientes + _fotosSubiendo > 0) ...[
            const SizedBox(height: 4),
            Text(
              // 1.35 (SP-04/SP-05): «por subir» cuenta las
              // fotos pendientes Y las que están subiendo,
              // por foto (no por variante).
              'Además, ${_fotosPendientes + _fotosSubiendo} '
              '${(_fotosPendientes + _fotosSubiendo) == 1 ? 'foto' : 'fotos'} por subir.',
              style: AppTexto.secundario,
            ),
          ],
        ],
      ),
    );
  }

  /// 1.54 (P-03): el bloque de bloqueadas que vivía
  /// en el pliegue «Resumen y detalle», extraído a
  /// método: su sitio es la sección «Requiere
  /// atención», junto a las demás filas de fallo —
  /// una bloqueada no nombrada arriba se decide ahí,
  /// no tras un pliegue cerrado.
  Widget _bloqueBloqueadas(BuildContext context) {
    return Container(
        padding:
            const EdgeInsets.all(AppEspacio.lg),
        decoration: BoxDecoration(
          color: AppColores.error
              .withValues(alpha: 0.08),
          borderRadius:
              BorderRadius.circular(AppRadio.lg),
          border: Border.all(
              color: AppColores.error
                  .withValues(alpha: 0.3)),
        ),
        child: Column(
          crossAxisAlignment:
              CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                    Icons.warning_amber_rounded,
                    color: AppColores.error),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${_bloqueadas.length} ${_bloqueadas.length == 1 ? 'requiere' : 'requieren'} revisión',
                    style: AppTexto.titulo.copyWith(
                        color: AppColores.error),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'Estas operaciones no se pudieron enviar. '
              'No se reintentarán solas.',
              style: AppTexto.secundario,
            ),
            const SizedBox(height: 8),
            // 1.50 (B4c-12): el respaldo
            // se renderiza con la MISMA
            // fila de «Qué falló»
            // (_filaFallidaOp: contexto,
            // motivo y «Revisar»), no con
            // un ListTile propio pobre.
            for (final b in _bloqueadas)
              _filaFallidaOp(context, b),
          ],
        ),
      ),
  }


  /// Yunque B (YB-SYNC-01/02): la bajada de ESTE teléfono,
  /// en sencillo y con nombre. Si hay una tabla atascada
  /// (filas sin verificar), tarjeta roja con el paso de
  /// salida; si solo hay atraso, línea ámbar con la tabla
  /// más atrasada. Es la superficie que le faltaba al
  /// entrenador: Salud y Diagnóstico son del dueño, pero
  /// este atasco es suyo.
  Widget _tarjetaBajada() {
    final nombre = _atasco.nombre;
    if (nombre != null) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppEspacio.md),
        decoration: BoxDecoration(
          color: AppColores.error.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(AppRadio.md),
        ),
        child: Text(
          // 1.54 (P-08): fuera la jerga («tabla», «fila»,
          // «ciclo»): el texto de Neon para el atasco real
          // — qué no se pudo actualizar, que lo demás
          // sigue, y el paso de salida con el nombre.
          'No se pudieron actualizar los datos de '
          '«$nombre» en este teléfono. Lo demás sigue '
          'funcionando. Toca «Sincronizar ahora»; si '
          'sigue igual, avisa al dueño con este nombre.',
          style: AppTexto.cuerpo,
        ),
      );
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppEspacio.md),
      decoration: BoxDecoration(
        color: AppColores.alerta.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppRadio.md),
      ),
      child: Text(
        // 1.54 (P-08): el atraso se dice en llano, sin
        // «tabla» ni «cambios por bajar».
        'Faltan datos del gimnasio por actualizar '
        '($_tablaAtrasada).',
        style: AppTexto.cuerpo,
      ),
    );
  }

  /// 1.39 (GD-03): la banda del error de la última
  /// corrida, como widget propio: salió del pliegue de
  /// auxiliares al primer nivel (bajo el botón de
  /// sincronizar), donde se ve sin abrir nada.
  Widget _bandaErrorCorrida() {
    // 1.41 (pieza 3): si el desenlace vigente es un corte
    // parcial autorrecuperable, la banda va en ÁMBAR como el
    // héroe parcial — el mismo hecho no se pinta fallo rojo
    // aquí y parcial allí.
    final parcial = esCorteParcialSync(_det.errorCodigo);
    final colorBanda = parcial ? AppColores.alerta : AppColores.error;
    return Container(
      padding: const EdgeInsets.all(AppEspacio.md),
      decoration: BoxDecoration(
        color: colorBanda.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadio.md),
        border: Border.all(color: colorBanda.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Icon(parcial ? Icons.sync_rounded : Icons.warning_amber_rounded,
              size: 20, color: colorBanda),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              // 1.33: la banda pinta el MISMO texto
              // compuesto que el subtítulo del héroe
              // (_textoErrorVisible), no el error crudo
              // de detalle().
              _textoErrorVisible ?? _det.error!,
              style: AppTexto.secundario.copyWith(color: colorBanda),
            ),
          ),
        ],
      ),
    );
  }

  /// v1.12.0 (E2): el toque actúa como forzado explícito — libera
  /// lo retenido y corre la sincronización normal.
  Future<void> _subirAhora() async {
    final n = _retenidas;
    final ok = await DialogoApp.confirmar(
      context,
      titulo: 'Subir ahora',
      mensaje: 'Tienes $n operación'
          '${n == 1 ? '' : 'es'} recién creada'
          '${n == 1 ? '' : 's'} en ventana de edición. '
          '¿Subir todo ya?',
      aceptar: 'Subir todo ya',
    );
    if (ok != true || !mounted) return;
    // 1.39 (G15-05): un no-dueño solo libera SUS retenidas
    // (columna telegram_id); sin identidad numérica de sesión
    // no se libera ninguna (fail-closed) — el push normal
    // sigue su curso con lo ya elegible.
    // A10-14·e (SOL): la liberación va capturada — un fallo
    // dejaba el handler sin dueño y la UI no se enteraba.
    try {
      if (_esDueno) {
        await LocalDb.instance.liberarOpsRetenidas();
      } else if (_miTelegramId != null) {
        await LocalDb.instance
            .liberarOpsRetenidas(soloTelegramId: _miTelegramId);
      }
    } catch (e) {
      AppLog.error('sync', 'liberar_retenidas_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(
            context,
            'No se pudieron liberar las operaciones retenidas. '
            'Inténtalo de nuevo.',
            significado: SignificadoChip.error);
      }
      return;
    }
    await _cargar();
    if (mounted) _sincronizar();
  }

  // 1.39 (Argón HB01R-01): el reintento manual de bloqueadas
  // (_reintentarBloqueada, v1.2.5 D15) se retiró con sus dos
  // últimos llamadores: las filas en 'necesita_revision' ya no
  // ofrecen «Reintentar» en ninguna superficie de esta
  // pantalla. El reintento de filas en 'error' y de
  // rechazadas ordinarias sigue vivo en _reenviar.

  /// Muestra un diálogo con el resumen de la sincronización recién hecha.
  /// v1.4.0: el texto explica el resultado en lenguaje claro (todo al
  /// día, éxito parcial, error) en vez de solo mostrar los conteos.
  /// v1.8.0 (Frente 5): el resumen sale SOLO del [SyncResultado] de
  /// ESTA corrida. Antes se leía `detalle()` (contadores meta de
  /// corridas anteriores) y el diálogo salía siempre, incluso
  /// cuando el ciclo ni siquiera corrió (lock ocupado): de ahí el
  /// «Subidos 0 · Bajados 0 · Todo estaba al día» falso del reporte
  /// de campo 2026-10-23. Ahora: si no corrió, se dice en claro;
  /// si corrió y quedan pendientes, se dice cuántas y de qué tipo;
  /// «Todo estaba al día» solo con la cola vacía y sin error.
  Future<void> _mostrarResumen(SyncResultado? res) async {
    if (!mounted) return;
    // El ciclo NO corrió (u escapó una excepción): jamás éxito.
    if (res == null || !res.corrio) {
      final enCurso =
          res != null && res.motivoNoCorrio == SyncMotivoNoCorrio.enCurso;
      await showDialog(
        context: context,
        builder: (ctx) => DialogoApp(
          titulo:
              enCurso ? 'Sincronización en curso' : 'No se pudo sincronizar',
          iconoTitulo: Icons.sync_rounded,
          contenido: Text(
            enCurso
                ? 'Ya hay una sincronización en curso en este '
                    'teléfono. Espera unos segundos y vuelve a '
                    'intentarlo.'
                : res == null
                    ? 'La sincronización no se pudo completar. '
                        'Inténtalo de nuevo.'
                    : 'No hay una sesión activa para sincronizar. '
                        'Entra de nuevo e inténtalo.',
            style: AppTexto.cuerpo.copyWith(height: 1.4),
          ),
          acciones: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Entendido'),
            ),
          ],
        ),
      );
      return;
    }
    final subidos = res.subidos;
    final bajados = res.bajados;
    final error = res.error;
    final reactivadas = res.reactivadas;
    await showDialog(
      context: context,
      builder: (ctx) => DialogoApp(
        // 1.24.2 (auditoría sync M3-H05): el título sale del
        // resumen veraz del resultado — antes decía siempre
        // «Sincronización completada» aunque la corrida
        // hubiera terminado con error o parcial.
        titulo: res.resumenCorto,
        iconoTitulo: error != null && error.isNotEmpty
            ? Icons.error_outline_rounded
            : Icons.sync_rounded,
        contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _resumenFila(context, Icons.upload_rounded, 'Subidos', '$subidos'),
            const SizedBox(height: 8),
            _resumenFila(
                context, Icons.download_rounded, 'Bajados', '$bajados'),
            if (reactivadas > 0) ...[
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.refresh_rounded,
                      size: 16, color: AppColores.info),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Se reintentaron $reactivadas operaciones que '
                      'estaban atascadas.',
                      style: AppTexto.secundario,
                    ),
                  ),
                ],
              ),
            ],
            if (error != null && error.isNotEmpty) ...[
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.warning_amber_rounded,
                      size: 16, color: AppColores.error),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      error,
                      style:
                          AppTexto.secundario.copyWith(color: AppColores.error),
                    ),
                  ),
                ],
              ),
            ],
            // v1.8.0 (Frente 5): si al cerrar el ciclo queda algo
            // en la cola, el resumen lo dice con su categoría —
            // prohibido «al día» con pendientes.
            // 1.36 (136-142): también con trabajo FUERA de la
            // cola (el textoPendientes ya lo incluye).
            if (res.pendientesRestantes > 0 || res.trabajoFueraCola > 0) ...[
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.schedule_rounded,
                      size: 16, color: AppColores.alerta),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      res.textoPendientes,
                      style: AppTexto.secundario,
                    ),
                  ),
                ],
              ),
            ],
            // Yunque B (YB-TRA-01): si el conteo de la cola
            // falló, el resumen lo dice — jamás «al día».
            if (res.conteoIndeterminado &&
                (error == null || error.isEmpty)) ...[
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.warning_amber_rounded,
                      size: 16, color: AppColores.alerta),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      res.textoPendientes,
                      style: AppTexto.secundario,
                    ),
                  ),
                ],
              ),
            ],
            if (subidos == 0 &&
                bajados == 0 &&
                res.pendientesRestantes == 0 &&
                res.trabajoFueraCola == 0 &&
                !res.conteoIndeterminado &&
                (error == null || error.isEmpty))
              Padding(
                padding: const EdgeInsets.only(top: AppEspacio.md),
                child: Text(
                  'Todo estaba al día: no había nada nuevo que subir '
                  'ni bajar.',
                  style: AppTexto.secundario
                      .copyWith(color: AppColores.textoSecundario(context)),
                ),
              ),
            if (subidos == 0 &&
                bajados == 0 &&
                error != null &&
                error.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: AppEspacio.md),
                child: Text(
                  'No se pudo sincronizar. Revisa tu conexión e '
                  'inténtalo de nuevo.',
                  style: AppTexto.secundario
                      .copyWith(color: AppColores.textoSecundario(context)),
                ),
              ),
          ],
        ),
        acciones: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Entendido'),
          ),
        ],
      ),
    );
  }

  Widget _resumenFila(
      BuildContext ctx, IconData icono, String etiqueta, String valor) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Row(
          children: [
            Icon(icono,
                size: 20, color: Theme.of(ctx).colorScheme.onSurfaceVariant),
            const SizedBox(width: 8),
            Text(etiqueta, style: AppTexto.titulo),
          ],
        ),
        Text(
          valor,
          style: AppTexto.titulo.copyWith(color: AppColores.naranja),
        ),
      ],
    );
  }

  // A10-16·e (SOL): candado por op — doble toque en la
  // fila o en el detalle abría dos diálogos de detalle de
  // la MISMA op y podía lanzar dos cancelaciones.
  final Set<String> _opsDetalleAbierto = {};
  final Set<String> _opsCancelandoCola = {};

  // A10-17·e (SOL): cadena de descarte — el registro de
  // descartes de dinero (leer meta -> añadir -> guardar
  // meta) y el cancelOp corrían sin serializar: dos
  // cancelaciones de dinero a la vez se pisaban la lista
  // (una entrada se perdía) y un cancelOp fallido dejaba
  // el registro escrito sin descarte. La sección crítica
  // va encadenada: cada descarte espera al anterior.
  Future<void> _cadenaDescarte = Future<void>.value();

  Future<T> _enSerieDescarte<T>(Future<T> Function() accion) {
    final resultado = _cadenaDescarte.then((_) => accion());
    _cadenaDescarte = resultado.then<void>((_) {},
        onError: (_) {});
    return resultado;
  }

  Future<void> _cancelar(String uuid, String tipo) async {
    if (uuid.isEmpty || !_opsCancelandoCola.add(uuid)) return;
    try {
      await _cancelarReal(uuid, tipo);
    } finally {
      _opsCancelandoCola.remove(uuid);
    }
  }

  Future<void> _cancelarReal(String uuid, String tipo) async {
    // 1.39 (G15-01): una op de DINERO no la cancela un
    // no-dueño, ni siquiera la suya: descartarla es dinero
    // que nunca se aplica y eso lo decide el dueño, con
    // nota y registro visible (abajo).
    final esDinero = esOpDineroCola(tipo);
    if (!puedeCancelarOpCola(esDueno: _esDueno, tipo: tipo)) {
      mostrarSnack(
          context, 'Las operaciones de dinero solo las descarta el dueño',
          significado: SignificadoChip.alerta);
      return;
    }
    // Ronda 17 M6-H1: un no-dueño no cancela ops ajenas.
    // 1.39 (G15-05, raíz G11-02): la guarda lee también la
    // COLUMNA telegram_id de la op y juzga con la variante de
    // autoría (esOpMiaAuditoria): sin firma = NO es mía, y si
    // la lectura de la guarda LANZA se falla CERRADO (no se
    // cancela) — antes el catch continuaba hacia el diálogo
    // y el borrado (fail-open).
    if (!_esDueno) {
      try {
        final db = await LocalDb.instance.db;
        final rows = await db.query('ops_queue',
            columns: ['payload', 'telegram_id'],
            where: 'op_uuid=?',
            whereArgs: [uuid],
            limit: 1);
        if (rows.isNotEmpty) {
          final op = {
            'payload': rows.first['payload'],
            'telegram_id': rows.first['telegram_id'],
          };
          if (!esOpMiaAuditoria(op,
              miActor: _miActor, miTelegramId: _miTelegramId)) {
            if (mounted) {
              mostrarSnack(
                  context, 'Solo puedes cancelar tus propias operaciones',
                  significado: SignificadoChip.alerta);
            }
            return;
          }
        } else {
          // La op no está en la cola (ya salió o se descartó):
          // no hay nada que cancelar.
          return;
        }
      } catch (e) {
        AppLog.error('sync', 'cancelar_autoria_fallo', d: '$e');
        if (mounted) {
          mostrarSnack(
              context,
              'No se pudo comprobar de quién es la operación; '
              'no se canceló.',
              significado: SignificadoChip.alerta);
        }
        return;
      }
    }
    // Ronda 17 M6-H2: la consulta anterior es un hueco async;
    // sin mounted, el diálogo usaría un context muerto.
    if (!mounted) return;
    String? notaDescarte;
    // 1.39 (GD-06): el diálogo dice QUÉ se cancela — el
    // mismo resumen de dinero de la fila, si la op lo
    // tiene — y el efecto local explícito: cancelar
    // también borra la op de este teléfono. (Costura con
    // el Nº22 de la oleada, que reescribió _cancelar con
    // su bloqueo de dinero y su nota: el resumen y la
    // frase viven en AMBOS diálogos de esta función — en
    // el de descarte de dinero del dueño y en el genérico
    // de confirmación.)
    final contextoCancelar = _contextosOp[uuid];
    if (esDinero) {
      // 1.39 (G15-01): el dueño descarta dinero SOLO con
      // nota escrita; sin nota no hay descarte.
      notaDescarte =
          await _dialogoDescarteDinero(tipo, contexto: contextoCancelar);
      if (notaDescarte == null) return;
    } else {
      final ok = await DialogoApp.confirmar(
        context,
        titulo: 'Cancelar operación',
        mensaje: contextoCancelar == null
            ? '¿Cancelar esta operación (${_tipo(tipo)})? No se '
                'subirá al sistema y se borrará también de este '
                'teléfono.'
            : '¿Cancelar esta operación (${_tipo(tipo)})?\n\n'
                '$contextoCancelar\n\n'
                'No se subirá al sistema y se borrará también de '
                'este teléfono.',
        aceptar: 'Sí, cancelar',
        peligro: true,
        icono: Icons.cancel_rounded,
      );
      if (ok != true) return;
    }
    // P-GES-14 (1.48, B02-P16): si es dinero, el registro
    // visible (con IMPORTE) se escribe ANTES de borrar la
    // op — antes se registraba después y un fallo de
    // escritura dejaba el dinero descartado sin constancia
    // en ninguna parte. Si el registro no se puede
    // escribir, el descarte NO se hace.
    // A10-17·e (SOL): registro + cancelOp forman UNA
    // sección crítica serializada (_enSerieDescarte): dos
    // descartes de dinero concurrentes ya no se pisan la
    // lista del meta, y si cancelOp falla tras registrar,
    // la entrada recién escrita se retira (mejor esfuerzo)
    // para no dejar un descarte registrado que no ocurrió.
    final descarte = await _enSerieDescarte<({String fase, bool borrada})>(
        () async {
      if (esDinero) {
        try {
          num? importeDescarte;
          try {
            final db = await LocalDb.instance.db;
            final filas = await db.query('ops_queue',
                columns: ['payload'],
                where: 'op_uuid=?',
                whereArgs: [uuid],
                limit: 1);
            if (filas.isNotEmpty) {
              final payload = jsonDecode('${filas.first['payload']}')
                  as Map<String, dynamic>;
              final crudo =
                  payload['monto'] ?? payload['neto'] ?? payload['total'];
              if (crudo is num) importeDescarte = crudo;
            }
          } catch (_) {}
          final crudoDescartes =
              await LocalDb.instance.getMeta('descartes_dinero_cola');
          // A10-19·e: si el crudo es ilegible, su copia se
          // preserva ANTES de que esta cancelación lo
          // sobrescriba con el JSON nuevo (la evidencia del
          // descarte anterior no se pierde).
          if (esDescartesDineroIlegible(crudoDescartes)) {
            final previa = await LocalDb.instance
                .getMeta('descartes_dinero_cola_corrupto');
            if (previa == null || previa.isEmpty) {
              await LocalDb.instance.setMeta(
                  'descartes_dinero_cola_corrupto', crudoDescartes!);
            }
            AppLog.error('sync', 'descarte_dinero_crudo_ilegible',
                d: 'copia preservada en meta');
          }
          final lista = descartesDineroDesdeMeta(crudoDescartes);
          lista.add({
            'uuid': uuid,
            'tipo': tipo,
            'etiqueta': _tipo(tipo),
            'importe': importeDescarte,
            'nota': notaDescarte ?? '',
            'fecha': isoHabana(ahoraHabana()),
          });
          // F2F-17 (109-13): el registro tiene TOPE (50):
          // sin él crecía sin fin en el meta del teléfono.
          while (lista.length > 50) {
            lista.removeAt(0);
          }
          await LocalDb.instance
              .setMeta('descartes_dinero_cola', descartesDineroAMeta(lista));
        } catch (e) {
          AppLog.error('sync', 'descarte_dinero_registro_fallo', d: '$e');
          return (fase: 'registro', borrada: false);
        }
      }
      // A10-14·e (SOL): el borrado también va capturado —
      // si cancelOp lanza, el descarte NO se da por hecho.
      try {
        final b = await LocalDb.instance.cancelOp(uuid);
        return (fase: 'ok', borrada: b);
      } catch (e) {
        AppLog.error('sync', 'cancelar_op_fallo', d: '$e');
        if (esDinero) {
          // Retirada de la entrada recién registrada: el
          // descarte no ocurrió y el registro no debe
          // decir que sí.
          try {
            final lista = descartesDineroDesdeMeta(await LocalDb.instance
                .getMeta('descartes_dinero_cola'));
            final i =
                lista.lastIndexWhere((d) => '${d['uuid']}' == uuid);
            if (i >= 0) {
              lista.removeAt(i);
              await LocalDb.instance.setMeta(
                  'descartes_dinero_cola', descartesDineroAMeta(lista));
            }
          } catch (_) {}
        }
        return (fase: 'cancel', borrada: false);
      }
    });
    if (descarte.fase == 'registro') {
      if (mounted) {
        mostrarSnack(
            context,
            'No se pudo registrar el descarte: la '
            'operación no se canceló.',
            significado: SignificadoChip.error);
      }
      return;
    }
    if (descarte.fase == 'cancel') {
      if (mounted) {
        mostrarSnack(
            context,
            'No se pudo cancelar la operación. Inténtalo de nuevo.',
            significado: SignificadoChip.error);
      }
      return;
    }
    final borrada = descarte.borrada;
    // Yunque de cambios 1.31 (M3): el descarte deja rastro en
    // la bitácora (antes el DELETE era silencioso: ni tipo ni
    // uuid quedaban en ningún registro).
    AppLog.info('sync', 'op_cancelada_local',
        d: 'uuid=$uuid tipo=$tipo borrada=$borrada');
    if (!mounted) return;
    mostrarSnack(
        context,
        borrada
            ? 'Operación cancelada'
            : 'Ya no se puede cancelar (ya salió del teléfono)');
    _cargar();
  }

  /// 1.39 (G15-01): diálogo de descarte de dinero del
  /// dueño: explica que no se aplicará y exige la nota.
  /// Devuelve la nota, o null si se abandona.
  /// 1.39 (GD-06, costura de fusión): con [contexto], el
  /// diálogo repite el resumen de dinero de la fila (de
  /// quién y cuánto) y declara el efecto local — la op
  /// se borra también de este teléfono.
  Future<String?> _dialogoDescarteDinero(String tipo,
      {String? contexto}) async {
    final ctrl = TextEditingController();
    var errorNota = false;
    final nota = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => DialogoApp(
          titulo: 'Descartar operación de dinero',
          iconoTitulo: Icons.payments_rounded,
          contenido: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Esta operación (${_tipo(tipo)}) es de dinero: '
                'si la descartas, ese dinero nunca se aplicará '
                'y la operación se borrará también de este '
                'teléfono. El descarte quedará registrado en '
                'la Cola hasta que lo reconozcas.',
                style: AppTexto.cuerpo.copyWith(height: 1.4),
              ),
              if (contexto != null) ...[
                const SizedBox(height: AppEspacio.md),
                Text(contexto, style: AppTexto.titulo),
              ],
              const SizedBox(height: AppEspacio.md),
              CampoTexto(
                controller: ctrl,
                etiqueta: 'Nota del descarte (obligatoria)',
                maxLineas: 3,
                errorText: errorNota ? 'Escribe por qué se descarta.' : null,
                onChanged: (_) {
                  if (errorNota) setLocal(() => errorNota = false);
                },
              ),
            ],
          ),
          acciones: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Volver'),
            ),
            // F2F-17 (109-14): descartar dinero lleva la
            // señal de peligro de la casa (fondo de error),
            // no un botón neutro.
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColores.error,
                foregroundColor: Colors.white,
              ),
              onPressed: () {
                final t = ctrl.text.trim();
                if (t.isEmpty) {
                  setLocal(() => errorNota = true);
                  return;
                }
                Navigator.of(ctx).pop(t);
              },
              child: const Text('Descartar con nota'),
            ),
          ],
        ),
      ),
    );
    ctrl.dispose();
    return nota;
  }

  /// 1.39 (G15-01): tarjeta del registro de descartes de
  /// dinero aún no reconocidos por el dueño.
  Widget _tarjetaDescartesDinero() {
    final n = _descartesDinero.length;
    final ultimo = _descartesDinero.isNotEmpty
        ? _descartesDinero.last
        : const <String, dynamic>{};
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.payments_rounded, color: AppColores.alerta, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  n == 1
                      ? 'Se descartó 1 operación de dinero'
                      : 'Se descartaron $n operaciones de dinero',
                  style: AppTexto.titulo,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppEspacio.sm),
          Text(
            // F2F-17 (109-13): el último descarte va FECHADO.
            'Ese dinero no se aplicó. Último descarte: '
            '${ultimo['etiqueta'] ?? ''}'
            '${(ultimo['fecha'] ?? '').toString().isNotEmpty ? ' · ${fmtFecha('${ultimo['fecha']}')}' : ''}'
            '${(ultimo['nota'] ?? '').toString().isNotEmpty ? ' — «${ultimo['nota']}»' : ''}',
            style: AppTexto.secundario,
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () async {
                // 1.39 (Hydrogen H1-02): reconocer el registro
                // es del dueño; la tarjeta ni se pinta para
                // los demás, y el botón se protege igual.
                if (!_esDueno) return;
                // 1.50 (A10-18·e): la tarjeta se vacía SOLO
                // tras escritura con éxito. Antes el catch
                // era vacío y el setState vaciaba la lista
                // igual: la constancia del descarte de
                // dinero desaparecía de pantalla aunque en
                // disco seguía (y al recargar reaparecía).
                // Con fallo: error visible y la tarjeta se
                // queda — el mismo botón es el reintento.
                try {
                  await LocalDb.instance.setMeta('descartes_dinero_cola', '[]');
                } catch (e) {
                  AppLog.error('cola', 'descartes_reconocer_fallo',
                      d: '$e');
                  if (mounted) {
                    mostrarSnack(context,
                        'No se pudo marcar como entendido. '
                        'Inténtalo de nuevo.',
                        significado: SignificadoChip.error);
                  }
                  return;
                }
                if (mounted) {
                  setState(() => _descartesDinero = []);
                }
              },
              child: const Text('Entendido'),
            ),
          ),
        ],
      ),
    );
  }

  /// Icono y color por estado de operación (v1.1: sin emojis).
  IconData _iconoEstado(String estado) {
    switch (estado) {
      case 'aplicada':
        return Icons.check_circle_rounded;
      case 'enviada':
        // v1.2.9+46: ámbar = confirmación pendiente.
        return Icons.sync_problem_rounded;
      case 'rechazada':
        return Icons.block_rounded;
      case 'error':
        return Icons.warning_amber_rounded;
      default:
        return Icons.schedule_rounded;
    }
  }

  Color _colorEstado(String estado) {
    switch (estado) {
      case 'aplicada':
        return AppColores.exito;
      case 'enviada':
        // v1.2.9+46: ámbar = confirmación pendiente.
        return AppColores.alerta;
      case 'rechazada':
      case 'error':
        return AppColores.error;
      default:
        return AppColores.naranja;
    }
  }

  // La etiqueta legible del estado vive en la función
  // compartida etiquetaEstadoOp (la copia local de v1.2.9+46
  // quedó sin uso y se retiró en la 1.25 T123/F6-05).

  String _hora(DateTime? d) => horaCortaHabana(d);

  /// v1.2.9+46 (Gemini): delega al mapa centralizado.
  String _tipo(String t) => describirTipoOp(t);

  /// v1.2.9+46: tarjeta expandible con gestión completa de fotos.
  /// Muestra cada foto pendiente: miniatura, entidad, cuándo se solicitó,
  /// intentos, error exacto, y botones para reintentar una o todas.
  Widget _tarjetaFotos(BuildContext context) {
    // 1.39 (GD-07): esta tarjeta es la cola de trabajo de
    // fotos (pendientes y subiendo). Las fotos en ERROR
    // ya no cuentan ni se listan aquí: viven solo en
    // «Qué falló» (_filaFotoGrupo con estado error), que
    // es donde se deciden — contarlas también aquí las
    // presentaba dos veces.
    final total = _fotosPendientes + _fotosSubiendo;
    final gruposVisibles =
        _fotosGrupos.where((g) => g.estadoConjunto != 'error').toList();
    // 1.54 (P-05): con 1–3 fotos vivas las filas se pintan
    // DIRECTAS, sin pliegue: el entrenador confirma sus
    // fotos sin tocar nada (H-03). Con 4 o más, se pintan
    // las 2 primeras y una fila «Ver todas las fotos (K)»
    // despliega el resto. El pliegue cerrado de siempre
    // solo sobrevive como estado inicial de esa lista
    // larga.
    final kVisibles = gruposVisibles.length;
    final pocasFotos = kVisibles >= 1 && kVisibles <= 3;
    final muchasFotos = kVisibles >= 4;
    final mostrarFilas =
        kVisibles > 0 && (pocasFotos || _fotosExpandido);
    // 1.37 (D-03): el estado sin verificar no es verde ni
    // ámbar: neutro, como lo pinta salud_sync para lo no
    // leído.
    final color = _fotosSinVerificar
        ? AppColores.textoSecundario(context)
        : (total > 0 ? AppColores.alerta : AppColores.exito);
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            // 1.37 (D-03): con el filtro caído, tocar la
            // tarjeta REINTENTA la carga (la superficie ya
            // existía; no se inventa UI nueva).
            // 1.54 (P-05): la cabecera solo pliega/despliega
            // cuando hay lista larga (≥4); con 1–3 las
            // filas ya están a la vista y no hay nada que
            // plegar.
            onTap: _fotosSinVerificar
                ? () => _cargar()
                : (muchasFotos
                    ? () => setState(() => _fotosExpandido = !_fotosExpandido)
                    : null),
            borderRadius: BorderRadius.circular(AppRadio.sm),
            child: Row(
              children: [
                Icon(Icons.photo_library_rounded,
                    size: 24, color: AppColores.textoSecundario(context)),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text('Fotos', style: AppTexto.subtitulo),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 10, vertical: AppEspacio.xs),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(AppRadio.md),
                  ),
                  child: Text(
                    // 1.35 (SP-06): la pastilla contaba
                    // también las fotos CON ERROR; 1.39
                    // (GD-07) lo revierte a propósito: la
                    // foto fallida vive en «Qué falló» con
                    // su motivo y su acción, y contarla
                    // aquí la presentaba dos veces.
                    // 1.37 (D-03): con el filtro de protegidos
                    // caído, el total 0 es NO LEÍDO, no «sin
                    // fotos»: la pastilla pinta el neutro
                    // nombrado «Sin verificar» (el patrón de
                    // la casa para lo no leído), nunca un
                    // «Al día» fingido sobre fotos que no se
                    // pudieron comprobar.
                    // 1.54 (P-05): la pastilla omite
                    // cualquier contador en cero (regla de
                    // la casa: filas en cero no aparecen):
                    // fuera el «0 subiendo» de H-03.
                    _fotosSinVerificar
                        ? 'Sin verificar'
                        : (total == 0
                            ? 'Al día'
                            : (_fotosPendientes > 0 && _fotosSubiendo > 0
                                ? '$_fotosPendientes pendientes · '
                                    '$_fotosSubiendo subiendo'
                                : (_fotosPendientes > 0
                                    ? '$_fotosPendientes por subir'
                                    : '$_fotosSubiendo subiendo'))),
                    style: AppTexto.metadato
                        .copyWith(color: color, fontWeight: FontWeight.w600),
                  ),
                ),
                // 1.54 (P-05): el chevron solo existe
                // cuando hay algo que plegar (lista larga).
                if (muchasFotos)
                  Icon(
                    _fotosExpandido
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    color: AppColores.textoSecundario(context),
                  ),
              ],
            ),
          ),
          // 1.54 (P-05): lista larga sin desplegar — las
          // 2 primeras filas y la puerta a verlas todas.
          if (muchasFotos && !_fotosExpandido) ...[
            const SizedBox(height: 8),
            const Divider(height: 1),
            for (final g in gruposVisibles.take(2))
              _filaFotoGrupo(context, g),
            InkWell(
              onTap: () => setState(() => _fotosExpandido = true),
              borderRadius: BorderRadius.circular(AppRadio.sm),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Ver todas las fotos ($kVisibles)',
                        style: AppTexto.secundario.copyWith(
                            color: AppColores.textoSecundario(context),
                            fontWeight: FontWeight.w600),
                      ),
                    ),
                    Icon(Icons.expand_more_rounded,
                        color: AppColores.textoSecundario(context)),
                  ],
                ),
              ),
            ),
          ],
          if (mostrarFilas) ...[
            const SizedBox(height: 8),
            const Divider(height: 1),
            // 1.35 (CAMPO-9): una fila por FOTO (grupo de
            // variantes), no una por variante.
            // 1.39 (GD-07): solo los grupos que NO están
            // en error (gruposVisibles): los de error se
            // listan en «Qué falló».
            // 1.54 (P-05): con 1–3 fotos esta zona nace
            // pintada; con ≥4 solo tras desplegar.
            for (final g in (_fotosMostrarTodas
                ? gruposVisibles
                : gruposVisibles.take(12).toList()))
              _filaFotoGrupo(context, g),
            if (!_fotosMostrarTodas && gruposVisibles.length > 12)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => setState(() => _fotosMostrarTodas = true),
                  child:
                      Text('Ver las ${gruposVisibles.length - 12} restantes'),
                ),
              ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Reintentar todas'),
                onPressed: _reintentarTodasFotos,
              ),
            ),
          ],
          // 1.39 (GD-07): fuera la línea «N fotos
          // fallaron — toca para ver detalle»: las fotos
          // en error ya no se anuncian en esta tarjeta
          // (su sitio es «Qué falló»).
          // 1.37 (D-03): la señal y la salida del estado
          // no-leído, con la misma anatomía de la línea de
          // error de arriba.
          if (_fotosSinVerificar) ...[
            const SizedBox(height: 8),
            Text(
              'No se pudo comprobar el estado de las fotos — '
              'toca la tarjeta para reintentar',
              style: AppTexto.secundario,
            ),
          ],
        ],
      ),
    );
  }

  // 1.39 (GD-07): fuera la tarjeta de fotos de
  // incidencias en error (H-12): duplicaba las filas de
  // «Qué falló» (_filaFotoIncidenciaFallida, con su
  // motivo y su acción por fila). Esas fotos se listan y
  // se resuelven SOLO en «Qué falló»; su reintento
  // (_reintentarFotosIncidencias) sigue vivo desde allí.

  /// 1.35 (CAMPO-9): fila de UNA foto (su grupo de
  /// variantes): miniatura, identificación por su cliente,
  /// estado conjunto, cuándo se pidió y las acciones sobre
  /// la foto entera. Las variantes viven en el detalle
  /// expandible de la fila.
  Widget _filaFotoGrupo(BuildContext context, GrupoFotoCola g) {
    final estado = g.estadoConjunto;
    final ruta = g.rutaMiniatura;
    final creadoEn = DateTime.tryParse('${g.creadoEn}');
    // Identificación por la entidad: nombre del espejo si
    // se conoce; si no, la etiqueta por id de siempre.
    final String titulo;
    final cid = g.clienteId;
    final sid = g.suplementoId;
    if (cid != null) {
      final n = _nombresFotos['c$cid'];
      titulo = n != null ? 'Foto de $n' : 'Cliente $cid';
    } else if (sid != null) {
      final n = _nombresFotos['s$sid'];
      titulo = n != null ? 'Suplemento $n' : 'Suplemento $sid';
    } else {
      titulo = 'Foto sin asignar';
    }
    // 1.35 (SP-09): si lo único que queda vivo de la foto
    // es la variante grande en su espera QoS, la etiqueta
    // dice ESA verdad (espera a que la cola esté
    // tranquila), no un problema de red.
    final soloEsperaLaOriginal = estado == 'pendiente' &&
        g.originalEsperaQos &&
        g.variantes.every((v) => v['tipo'] == 'original');
    // 1.39 (C1): la foto ya está arriba (display
    // vinculada) y solo la original espera su puerta
    // QoS: el chip dice «Subida» y la espera de la
    // grande va como nota, no como estado de la foto.
    final subidaConOriginalEnEspera = estado == 'subida' && g.originalEsperaQos;
    final colorEstado = estado == 'error'
        ? AppColores.error
        : estado == 'subiendo'
            ? AppColores.info
            : estado == 'subida'
                ? AppColores.exito
                : AppColores.alerta;
    // Pasada (Argón): el TEXTO del chip (metadato, ~11 px)
    // va en el token resuelto por tema — infoTexto y sus
    // pares — no en el color de relleno.
    final textoEstado = estado == 'error'
        ? AppColores.errorTexto(context)
        : estado == 'subiendo'
            ? AppColores.infoTexto(context)
            : estado == 'subida'
                ? AppColores.exitoTexto(context)
                : AppColores.alertaTexto(context);
    // El error que se enseña es el de la primera variante
    // en error, TRADUCIDO por clase (SP-08): jamás el
    // texto crudo de la excepción.
    String? errorVisible;
    for (final v in g.variantes) {
      if (v['estado'] == 'error') {
        errorVisible = fraseErrorFoto(v['ultimo_error'] as String?);
        break;
      }
    }
    // A10-23·e: intentos con lectura tolerante (num o
    // texto): el cast directo tumbaba el build con una
    // fila legada.
    final intentos = g.variantes.fold<int>(0, (m, v) {
      final n = (v['intentos'] as num?)?.toInt() ??
          int.tryParse('${v['intentos'] ?? ''}') ??
          0;
      return n > m ? n : m;
    });
    final expandida = _fotosGruposExpandidos.contains(g.opUuid);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppEspacio.sm),
      // 1.50 (B4c-06): contenedor común de la sección — la
      // fila de foto va en la misma tarjeta (superficie,
      // borde neutro, radio 20) que las demás filas de
      // «Qué falló», no suelta sobre el fondo.
      child: Container(
        decoration: BoxDecoration(
          color: AppColores.superficie(context),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColores.borde(context)),
        ),
        padding: const EdgeInsets.all(AppEspacio.md),
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Miniatura (la variante de pantalla si está).
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadio.sm),
                child: ruta != null
                    ? Image.file(
                        File(ruta),
                        width: 48,
                        height: 48,
                        // 1.32 (S-G3/Paso 0): decodificación
                        // acotada al triple del destino.
                        cacheWidth: 144,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Container(
                          width: 48,
                          height: 48,
                          color: AppColores.fondo(context),
                          child:
                              const Icon(Icons.broken_image_rounded, size: 24),
                        ),
                      )
                    : Container(
                        width: 48,
                        height: 48,
                        color: AppColores.fondo(context),
                        child: const Icon(Icons.image_rounded, size: 24),
                      ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            titulo,
                            style: AppTexto.secundario
                                .copyWith(fontWeight: FontWeight.w600),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: AppEspacio.sm, vertical: 2),
                            decoration: BoxDecoration(
                              color: colorEstado.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(AppRadio.md),
                            ),
                            child: Text(
                              estado == 'error'
                                  ? 'Falló'
                                  : estado == 'subiendo'
                                      ? 'Subiendo'
                                      : estado == 'subida'
                                          ? 'Subida'
                                          : estado == 'confirmando'
                                              ? 'Confirmando…'
                                              : soloEsperaLaOriginal
                                                  ? 'En espera'
                                                  : 'Pendiente',
                              style: AppTexto.metadato.copyWith(
                                  color: textoEstado,
                                  fontWeight: FontWeight.w600),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      // 1.54 (P-08): fuera el «N versiones»
                      // de la fila principal — detalle
                      // técnico que no decide nada aquí;
                      // las versiones se miran con «Ver
                      // versiones» en esta misma fila.
                      'Solicitada: ${_hora(creadoEn)}'
                      '${intentos > 0 ? ' · $intentos ${intentos == 1 ? 'intento' : 'intentos'}' : ''}',
                      style: AppTexto.metadato
                          .copyWith(color: AppColores.textoSecundario(context)),
                    ),
                    if (soloEsperaLaOriginal) ...[
                      const SizedBox(height: 2),
                      Text(
                        // SP-09: la verdad de la espera QoS y
                        // cuándo sale (la puerta de la casa:
                        // cola tranquila unos minutos o la
                        // holgura de 15 min).
                        'La foto grande espera a que la cola '
                        'esté tranquila; sale sola en unos '
                        'minutos, o súbela ahora.',
                        style: AppTexto.metadato.copyWith(
                            color: AppColores.textoSecundario(context)),
                      ),
                    ],
                    if (subidaConOriginalEnEspera) ...[
                      const SizedBox(height: 2),
                      Text(
                        // 1.39 (C1): la foto YA se ve en el
                        // servidor (la display vinculó); lo
                        // único pendiente es la copia grande
                        // en su espera QoS — una nota, no el
                        // estado de la foto.
                        'La foto ya está arriba; la copia '
                        'grande sube sola cuando la cola '
                        'esté tranquila, o súbela ahora.',
                        style: AppTexto.metadato.copyWith(
                            color: AppColores.textoSecundario(context)),
                      ),
                    ],
                    if (errorVisible != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        errorVisible,
                        style:
                            AppTexto.metadato.copyWith(color: AppColores.error),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    // 1.50 (B4c-08, MATIZADA): las acciones
                    // van ETIQUETADAS bajo los metadatos —
                    // fuera los IconButton de 20 px sin
                    // etiqueta visible al final de la fila.
                    if (!g.algunaSubiendo) ...[
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: AppEspacio.sm,
                        children: [
                          TextButton.icon(
                            key: ValueKey('foto-grupo-reintentar-${g.opUuid}'),
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: Text((soloEsperaLaOriginal ||
                                    subidaConOriginalEnEspera)
                                ? 'Subir ahora'
                                : 'Reintentar'),
                            onPressed: () => _reintentarFotoGrupo(g),
                          ),
                          TextButton.icon(
                            icon: const Icon(Icons.close_rounded, size: 18),
                            label: const Text('Descartar'),
                            onPressed: () => _cancelarFotoGrupo(g),
                          ),
                          if (g.variantes.length > 1)
                            TextButton.icon(
                              icon: Icon(expandida
                                  ? Icons.expand_less_rounded
                                  : Icons.expand_more_rounded,
                                  size: 18),
                              label: Text(expandida
                                  ? 'Ocultar versiones'
                                  : 'Ver versiones'),
                              onPressed: () => setState(() {
                                if (expandida) {
                                  _fotosGruposExpandidos.remove(g.opUuid);
                                } else {
                                  _fotosGruposExpandidos.add(g.opUuid);
                                }
                              }),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              // 1.24 Bloque 4 (H-01): mientras alguna variante
              // está 'subiendo', el worker la tiene tomada:
              // sin botones de acción, solo el indicador.
              // 1.50 (B4c-08): al final de la fila solo
              // queda el indicador de subida en curso; las
              // acciones etiquetadas viven bajo los
              // metadatos y el chevron solo existe con más
              // de una variante (va en esa misma fila de
              // acciones).
              if (g.algunaSubiendo)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
            ],
          ),
          if (expandida)
            Padding(
              padding: const EdgeInsets.only(left: 56, top: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final v in g.variantes) _filaVarianteFoto(context, v),
                ],
              ),
            ),
        ],
        ),
      ),
    );
  }

  /// 1.35 (CAMPO-9): una variante dentro del detalle de su
  /// foto: nombre de la versión, su estado y — si falló —
  /// el error traducido por clase (SP-08), nunca el crudo.
  Widget _filaVarianteFoto(BuildContext context, Map<String, dynamic> v) {
    final tipo = '${v['tipo']}';
    final estado = '${v['estado']}';
    final nombre = switch (tipo) {
      'thumb' => 'Miniatura',
      'display' => 'De pantalla',
      'original' => 'Original (grande)',
      _ => tipo,
    };
    // SP-09: la original pendiente sin forzar está en la
    // espera QoS: se dice así, no como fallo de red.
    final esperaQos = estado == 'pendiente' &&
        tipo == 'original' &&
        ((v['forzar_qos'] as num?)?.toInt() ?? 0) != 1;
    final textoEstado = estado == 'error'
        ? fraseErrorFoto(v['ultimo_error'] as String?)
        : estado == 'subiendo'
            ? 'Subiendo'
            : estado == 'completada'
                // 1.39 (C1): la variante completada se
                // dice subida — antes caía al «Pendiente»
                // genérico y el detalle contradecía al
                // servidor.
                ? 'Subida'
                : esperaQos
                    ? 'Espera a que la cola esté tranquila'
                    : 'Pendiente';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Icon(
            estado == 'error'
                ? Icons.error_outline_rounded
                : estado == 'subiendo'
                    ? Icons.cloud_upload_rounded
                    : estado == 'completada'
                        ? Icons.cloud_done_rounded
                        : Icons.schedule_rounded,
            size: 16,
            color: estado == 'error'
                ? AppColores.error
                : AppColores.textoSecundario(context),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '$nombre · $textoEstado',
              style: AppTexto.metadato.copyWith(
                color: estado == 'error'
                    ? AppColores.error
                    : AppColores.textoSecundario(context),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Muestra el detalle completo de una operación al tocarla.
  Future<void> _reenviar(Map<String, dynamic> op) async {
    // A10-23·e: sin cast directo — una op legada con el
    // uuid en otro tipo tumbaba la pantalla de sync.
    final uuid = '${op['op_uuid'] ?? ''}';
    // Ronda 17 M6-H1: un no-dueño no reenvía ops ajenas.
    if (!_esDueno &&
        !esOpMiaAuditoria(op, miActor: _miActor, miTelegramId: _miTelegramId)) {
      if (mounted) {
        mostrarSnack(context, 'Solo puedes reenviar tus propias operaciones',
            significado: SignificadoChip.alerta);
      }
      return;
    }
    // P-GES-14 (1.48, B02-P18): el motivo se clasifica
    // ANTES de re-empujar — un descarte definitivo o un
    // CAMPO-15 no se re-empujan (rebotan igual y el
    // UPDATE de abajo borraría la causa guardada).
    final noReenviar = avisoNoReenviarOp(op);
    if (noReenviar != null) {
      if (mounted) {
        mostrarSnack(context, noReenviar, significado: SignificadoChip.alerta);
      }
      return;
    }
    // Ronda 17 M6-H2: candado anti-doble-toque.
    if (_opsReintentando.contains(uuid)) return;
    _opsReintentando.add(uuid);
    try {
      // v1.3.1 (E6): limpiar campos de error y disparar sync inmediatamente.
      final db = await LocalDb.instance.db;
      // UPDATE acotado: si la op cambió de estado mientras
      // tanto (p. ej. la aplicó el sync), no se resucita.
      final n = await db.update(
        'ops_queue',
        {
          'estado': 'pendiente',
          'error': null,
          'intentos': 0,
          'proximo_reintento': null,
          'codigo_error': null,
        },
        where:
            "op_uuid=? AND estado IN ('error','rechazada','necesita_revision')",
        whereArgs: [uuid],
      );
      if (n == 0) {
        if (mounted) {
          mostrarSnack(context, 'La operación ya cambió de estado',
              significado: SignificadoChip.alerta);
        }
        await _cargar();
        return;
      }
      unawaited(SyncEngine.instance.push());
      if (mounted) {
        mostrarSnack(context, 'Reenviando operación...',
            significado: SignificadoChip.info);
        _cargar();
      }
    } catch (e) {
      // A10-14·e (SOL): el reenvío fallido se dice — antes
      // el try/finally sin catch dejaba el error sin dueño.
      AppLog.error('sync', 'reenviar_op_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(
            context,
            'No se pudo reenviar la operación. Inténtalo de nuevo.',
            significado: SignificadoChip.error);
      }
    } finally {
      _opsReintentando.remove(uuid);
    }
  }

  /// 1.54 (P-03): ¿esta op entra en el «Reintentar
  /// todos» de la cabecera de «Requiere atención»? Solo
  /// las de `error` y las de revisión SIN veredicto del
  /// servidor (la cura H-08): la revisión CON veredicto
  /// jamás se re-empuja en masa (HB01R-01), y tampoco
  /// una op con aviso de no reenvío (descarte definitivo
  /// o CAMPO-15) ni, para el no-dueño, una op ajena.
  bool _opReintentableEnMasa(Map<String, dynamic> op) {
    final estado = '${op['estado']}';
    final esError = estado == 'error';
    final esRevisionSinVeredicto = estado == 'necesita_revision' &&
        '${op['resultado_servidor'] ?? ''}'.isEmpty;
    if (!esError && !esRevisionSinVeredicto) return false;
    if (avisoNoReenviarOp(op) != null) return false;
    if (!_esDueno &&
        !esOpMiaAuditoria(op,
            miActor: _miActor, miTelegramId: _miTelegramId)) {
      return false;
    }
    return true;
  }

  /// 1.54 (P-03): «Reintentar todos» — reactiva en lote
  /// las ops reintentables de «Requiere atención» (un
  /// solo push y un solo aviso, no un snack por op como
  /// haría llamar a _reenviar en bucle). El UPDATE va
  /// acotado por estado, como el de _reenviar: una op que
  /// cambió mientras tanto no se resucita.
  Future<void> _reintentarTodasOps() async {
    if (_reintentandoTodasOps) return;
    final candidatas = _fallidas.where(_opReintentableEnMasa).toList();
    if (candidatas.length < 2) return;
    _reintentandoTodasOps = true;
    try {
      final db = await LocalDb.instance.db;
      var reactivadas = 0;
      for (final op in candidatas) {
        final n = await db.update(
          'ops_queue',
          {
            'estado': 'pendiente',
            'error': null,
            'intentos': 0,
            'proximo_reintento': null,
            'codigo_error': null,
          },
          where:
              "op_uuid=? AND estado IN ('error','necesita_revision')",
          whereArgs: ['${op['op_uuid']}'],
        );
        reactivadas += n;
      }
      if (reactivadas > 0) {
        unawaited(SyncEngine.instance.push());
      }
      if (mounted) {
        mostrarSnack(
            context,
            reactivadas == 1
                ? 'Reintentando 1 operación…'
                : 'Reintentando $reactivadas operaciones…',
            significado: SignificadoChip.info);
        _cargar();
      }
    } catch (e) {
      AppLog.error('sync', 'reintentar_todas_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(
            context,
            'No se pudieron reintentar. Inténtalo de nuevo.',
            significado: SignificadoChip.error);
      }
    } finally {
      _reintentandoTodasOps = false;
    }
  }

  /// 1.39 (GD-04): puente de la Cola a la pantalla donde
  /// el dueño resuelve las incidencias (aprobar o
  /// descartar). Al volver, la Cola recarga: la op cuya
  /// incidencia se resolvió se cierra sola (GS-01) y la
  /// fila desaparece sin gesto extra.
  Future<void> _irAIncidencias() async {
    // Suite 1.39: la ruta va por RutaIron, como manda la
    // compuerta 136-288 (ninguna ruta nueva fuera de la
    // primitiva); GD-04 la había abierto con MaterialPageRoute
    // crudo y el censo lo cazó.
    await Navigator.of(context)
        .push(RutaIron(builder: (_) => const IncidenciasSyncScreen()));
    if (mounted) _cargar();
  }

  // A10-14·e (SOL): tipada Future<void> (era `void … async`,
  // un futuro sin dueño desde el onTap).
  Future<void> _verDetalle(Map<String, dynamic> op) async {
    final uuid = '${op['op_uuid']}';
    if (uuid.isEmpty ||
        _opsDetalleAbierto.contains(uuid) ||
        _opsCancelandoCola.contains(uuid)) {
      return;
    }
    _opsDetalleAbierto.add(uuid);
    try {
      await _verDetalleReal(op);
    } finally {
      _opsDetalleAbierto.remove(uuid);
    }
  }

  Future<void> _verDetalleReal(Map<String, dynamic> op) async {
    final tipo = tituloDeOp(op);
    final estado = '${op['estado']}';
    // SL-8 (G08-6): la fecha del detalle en hora de La
    // Habana y legible (fechaAbsoluta de la casa); antes
    // era el ISO cortado a 16 caracteres EN UTC: la hora
    // del servidor pintada como si fuera la local.
    final fecha = fechaAbsoluta(parseFecha('${op['creada_ts'] ?? ''}'));
    final error = '${op['error'] ?? ''}';
    // 1.28 (M1-C5): UNA sola traducción en lenguaje llano
    // (explicacionOp), la misma que enseñan la fila y el
    // bloque de bloqueadas. Sustituye la traducción
    // artesanal de 3 casos que vivía aquí: el texto técnico
    // crudo ya no llega al diálogo.
    // 1.53 (D7-1): sin veredicto del servidor guardado,
    // la op en revisión murió en este teléfono.
    final sinVeredictoServidor =
        '${op['resultado_servidor'] ?? ''}'.isEmpty;
    final expl = explicacionOp(
        estado: estado,
        error: error,
        codigoError: '${op['codigo_error'] ?? ''}',
        hayInternet: _hayInternet,
        esDueno: _esDueno,
        sinVeredictoServidor: sinVeredictoServidor);
    final mostrarExpl = error.isNotEmpty ||
        estado == 'rechazada' ||
        estado == 'necesita_revision';
    // Detalles del payload según tipo (v1.0.11)
    // D-17 (1.21): _verDetalle es fire-and-forget desde el
    // onTap; un fallo resolviendo detalles dejaba el toque sin
    // respuesta alguna. Ahora se reporta y se sigue sin detalle.
    List<String> detalles;
    try {
      detalles = await _detallesOp(op);
    } catch (e) {
      AppLog.error('cola', 'detalle_op_fallo', d: '$e');
      detalles = const [];
      if (mounted) {
        mostrarSnack(context, 'No se pudo cargar el detalle',
            significado: SignificadoChip.error);
      }
    }
    // 1.36 (136-142, C-3): el gesto de reconocer el rechazo
    // EXPLICADO — solo para una 'rechazada' que trae motivo
    // del servidor y aún no fue reconocida. Una en
    // 'necesita_revision' NO lo ofrece: espera decisión real.
    final motivoServidor = LocalDb.motivoServidorDeOp(op);
    var yaReconocida = false;
    if (estado == 'rechazada') {
      try {
        yaReconocida = (await LocalDb.instance.opsRechazadasReconocidas())
            .contains('${op['op_uuid']}');
      } catch (e) {
        // A10-14·e: el fallo se anota (antes catch mudo).
        AppLog.error('cola', 'detalle_reconocidas_fallo', d: '$e');
      }
    }
    final puedeReconocer =
        estado == 'rechazada' && motivoServidor != null && !yaReconocida;
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: tipo,
        iconoTitulo: _iconoEstado(estado),
        contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.calendar_today_rounded,
                    size: 14, color: AppColores.textoSecundario(context)),
                const SizedBox(width: 8),
                Text(fecha, style: AppTexto.secundario),
              ],
            ),
            const SizedBox(height: 8),
            // F6-05: el estado traducido (la lista ya usa el
            // chip; el diálogo enseñaba el código crudo).
            // G41 (C3): con la retención nombrada, como la fila.
            // N141-04-03: la pausa del candado no se
            // nombra como retención de Deshacer.
            Text(
                'Estado: ${etiquetaOpConRetencion(estado, proximoReintentoIso: op['proximo_reintento'] == null ? null : '${op['proximo_reintento']}', pausadaPorCandado: opPausadaPorCandado(op['resultado_servidor'] == null ? null : '${op['resultado_servidor']}'))}'),
            for (final d in detalles) ...[
              const SizedBox(height: 4),
              Text(d),
            ],
            if (mostrarExpl) ...[
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.warning_amber_rounded,
                      size: 16, color: AppColores.error),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(expl.motivo,
                        style: const TextStyle(color: AppColores.error)),
                  ),
                ],
              ),
              if (expl.accion.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text('Qué hacer: ${expl.accion}', style: AppTexto.secundario),
              ],
            ],
            if (yaReconocida) ...[
              const SizedBox(height: 8),
              Text(
                // 1.54 (P-08): fuera «bitácora» de la cara
                // del usuario: es el historial.
                'Aviso cerrado: quedó guardado en el '
                'historial y no cuenta en el aviso de '
                'sincronización.',
                style: AppTexto.secundario,
              ),
            ],
          ],
        ),
        acciones: [
          if (puedeReconocer)
            TextButton(
              onPressed: () async {
                Navigator.of(ctx).pop();
                await _reconocerRechazada(op);
              },
              child: const Text('Reconocer rechazo'),
            ),
          // 1.39 (Argón HB01R-01): con el descarte
          // DEFINITIVO del dueño no hay «Reenviar» que
          // ofrecer — _reenviar re-empuja el MISMO op_uuid
          // y el servidor lo rebota siempre con el mismo
          // motivo (HB01-02); el botón solo alimentaba el
          // ciclo reintentar → rechazada → reenviar. Las
          // salidas de esa fila son reconocer el rechazo o
          // cancelarla, como dice su explicación.
          if (estado == 'rechazada' && !esDescarteDefinitivoDueno(error)) ...[
            TextButton(
              onPressed: () async {
                Navigator.of(ctx).pop();
                await _reenviar(op);
              },
              child: const Text('Reenviar',
                  style: TextStyle(color: AppColores.naranja)),
            ),
          ],
          // 1.53 (H-08): en revisión SIN veredicto del
          // servidor no hay incidencia que revisar (la op
          // nunca llegó): la salida primaria es
          // «Reintentar» para ambos roles, como manda el
          // texto de D7. CON veredicto sigue GD-04.
          if (estado == 'necesita_revision' && sinVeredictoServidor)
            TextButton(
              onPressed: () async {
                Navigator.of(ctx).pop();
                await _reenviar(op);
              },
              child: const Text('Reintentar',
                  style: TextStyle(
                      color: AppColores.naranja, fontWeight: FontWeight.bold)),
            ),
          // 1.39 (GD-04): en el detalle, la salida
          // primaria de una op en revisión (solo dueño)
          // es «Revisar»: navega a la pantalla de
          // incidencias y la Cola recarga al volver (la
          // op resuelta se cierra sola por GS-01).
          // «Cancelar» queda como acción secundaria.
          if (estado == 'necesita_revision' &&
              !sinVeredictoServidor &&
              _esDueno)
            TextButton(
              onPressed: () async {
                Navigator.of(ctx).pop();
                await _irAIncidencias();
              },
              child: const Text('Revisar',
                  style: TextStyle(
                      color: AppColores.naranja, fontWeight: FontWeight.bold)),
            ),
          // ARGON-RESTO-C (C1): el detalle ofrece la
          // misma salida de descarte que la fila para los
          // estados cancelables — en particular
          // 'necesita_revision', que no tenía NINGUNA vía
          // de cancelación en la pantalla.
          if (estado == 'error' ||
              estado == 'necesita_revision' ||
              (estado == 'rechazada' && rechazadaSinMotivo(op)))
            TextButton(
              onPressed: () async {
                Navigator.of(ctx).pop();
                await _cancelar('${op['op_uuid']}', '${op['tipo']}');
              },
              child: const Text('Cancelar',
                  style: TextStyle(color: AppColores.error)),
            ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cerrar'),
          ),
        ],
      ),
    );
  }

  /// 1.36 (136-142, C-3): reconoce el rechazo explicado de
  /// una op: queda en bitácora y sale de la cuenta del aviso
  /// (LocalDb.marcarOpRechazadaReconocida). La op no se
  /// borra ni cambia de estado: solo deja de contar como
  /// trabajo pendiente de decisión.
  Future<void> _reconocerRechazada(Map<String, dynamic> op) async {
    // A10-14·e (SOL): la marca va capturada — si falla, se
    // dice y no se da por reconocida.
    bool ok;
    try {
      ok = await LocalDb.instance
          .marcarOpRechazadaReconocida('${op['op_uuid']}');
    } catch (e) {
      AppLog.error('sync', 'reconocer_rechazada_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(
            context,
            'No se pudo reconocer el rechazo. Inténtalo de nuevo.',
            significado: SignificadoChip.error);
      }
      return;
    }
    if (!mounted) return;
    mostrarSnack(
      context,
      ok
          // 1.54 (P-08): «bitácora» → «historial» también
          // en el aviso de confirmación.
          ? 'Rechazo reconocido: queda guardado en el '
              'historial y sale de la cuenta del aviso'
          : 'No se pudo reconocer: la operación no está '
              'rechazada con motivo del servidor',
      significado: ok ? SignificadoChip.exito : SignificadoChip.alerta,
    );
    if (ok) _cargar();
  }

  /// Detalles legibles del payload segun el tipo de operacion (v1.0.11).
  /// v1.3.4: delega en la funcion top-level [detallesDeOp].
  Future<List<String>> _detallesOp(Map<String, dynamic> op) => detallesDeOp(op);

  /// 1.37 (137-31, CAMPO-G3 + ASYNC-04): el total que la
  /// sección «Qué falló» nombra fila a fila Y el que el
  /// héroe anuncia: UNA sola fuente (totalFallidosUnificado
  /// sobre las listas cargadas, con el filtro de autor ya
  /// aplicado): ops fallidas (sin ventana) + fotos en error
  /// (por foto) + comprobantes en error + fotos de
  /// incidencias en error + incidencias locales en error.
  int get _totalFallidos => totalFallidosUnificado(
        opsFallidas: _fallidas.length,
        fotosError:
            _fotosGrupos.where((g) => g.estadoConjunto == 'error').length,
        comprobantesError: _compError.length,
        fotosIncidenciasError: _fotosIncError.length,
        incidenciasLocalesError: _incLocalesError.length,
      );

  /// 1.38 (DES-BU-04): el contenido de la puerta al Centro
  /// de sincronización, compartido por sus dos formas
  /// (tarjeta con algo que mirar, fila simple en limpio).
  Widget _filaPuertaCentro(BuildContext context) {
    return Row(
      children: [
        // Pasada (Argón): la puerta al Centro va
        // con el badge de módulo de la casa
        // (naranja), como las demás puertas.
        IconoModuloBadge.naranja(Icons.radar_rounded),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Centro de sincronización', style: AppTexto.subtitulo),
              Text(
                'Historial de corridas, qué hay en el '
                'teléfono por tabla y avisos',
                style: AppTexto.minuscula
                    .copyWith(color: AppColores.textoSecundario(context)),
              ),
            ],
          ),
        ),
        Icon(Icons.chevron_right_rounded,
            color: AppColores.textoSecundario(context)),
      ],
    );
  }

  /// 1.37 (137-31): fila de UNA op fallida en «Qué falló»:
  /// su título, su motivo y su acción en lenguaje llano
  /// (explicacionOp: la misma voz de la fila reciente, de
  /// las bloqueadas y del detalle) y la acción que le toca
  /// según su estado — reintentar/cancelar en error,
  /// cancelar en revisión (HB01R-01: la decide el dueño,
  /// re-empujarla no cambia nada), reconocer en rechazada.
  /// El toque abre el detalle de siempre.
  Widget _filaFallidaOp(BuildContext context, Map<String, dynamic> op) {
    final estado = '${op['estado']}';
    // 1.53 (D7-1): sin veredicto del servidor guardado,
    // la op en revisión murió en este teléfono.
    final sinVeredictoServidor =
        '${op['resultado_servidor'] ?? ''}'.isEmpty;
    final expl = explicacionOp(
        estado: estado,
        error: '${op['error'] ?? ''}',
        codigoError: '${op['codigo_error'] ?? ''}',
        hayInternet: _hayInternet,
        esDueno: _esDueno,
        sinVeredictoServidor: sinVeredictoServidor);
    // 1.39 (GD-06): si la op es de dinero, la fila dice
    // de quién y cuánto ANTES del motivo: el contexto va
    // en la primera línea del subtítulo.
    final ctxFila = _contextosOp['${op['op_uuid']}'];
    final textoMotivo =
        expl.accion.isEmpty ? expl.motivo : '${expl.motivo} ${expl.accion}';
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: Container(
        decoration: BoxDecoration(
          color: AppColores.superficie(context),
          borderRadius: BorderRadius.circular(AppRadio.lg),
          border: Border.all(color: AppColores.error.withValues(alpha: 0.5)),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: ListTile(
            leading: Icon(_iconoEstado(estado),
                size: 26, color: _colorEstado(estado)),
            title: Text(_titulosOp['${op['op_uuid']}'] ?? tituloDeOp(op)),
            subtitle: Text(
              ctxFila == null ? textoMotivo : '$ctxFila\n$textoMotivo',
              style: AppTexto.secundario,
            ),
            trailing: switch (estado) {
              'error' => Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Reintentar',
                      icon: const Icon(Icons.refresh_rounded,
                          color: AppColores.info),
                      onPressed: () => _reenviar(op),
                    ),
                    IconButton(
                      tooltip: 'Cancelar',
                      icon: const Icon(Icons.cancel_rounded,
                          color: AppColores.error),
                      onPressed: () =>
                          _cancelar('${op['op_uuid']}', '${op['tipo']}'),
                    ),
                  ],
                ),
              // ARGON-RESTO-C (C1) dejó «Cancelar» en esta
              // fila; 1.39 (Argón HB01R-01) retira
              // «Reintentar»: una op en revisión la decide
              // el dueño en el servidor y re-empujarla desde
              // aquí no cambia el desenlace — con la
              // incidencia pendiente el servidor devuelve el
              // mismo sobre de revisión, y si el dueño ya la
              // DESCARTÓ, el re-empuje solo voltea la fila a
              // 'rechazada' con el texto de descarte
              // definitivo y destapa el «Reenviar» del
              // detalle: un ciclo inútil contra un servidor
              // que siempre responde lo mismo. La salida de
              // la fila es descartarla en local (la misma
              // _cancelar de siempre, con su guarda de
              // autoría); el toque abre el detalle.
              // 1.39 (GD-04): para el DUEÑO, la salida
              // primaria de la fila en revisión es
              // «Revisar»: la op se resuelve aprobando o
              // descartando su incidencia, y esa pantalla
              // existía solo desde Administración — la
              // propia explicación de la fila manda allí
              // sin decir dónde estaba. «Cancelar» (el
              // descarte local) queda como salida
              // secundaria. El entrenador no resuelve
              // incidencias: su fila conserva solo
              // «Cancelar», como hasta hoy.
              // 1.53 (H-08, auditoría de la sección de sync):
              // SIN veredicto del servidor la op nunca llegó
              // al servidor — no hay incidencia que revisar y
              // el texto de D7 manda reintentarla desde esta
              // cola: «Reintentar» es la acción primaria para
              // AMBOS roles (_reenviar ya acepta el estado y
              // avisoNoReenviarOp no bloquea el caso). CON
              // veredicto manda HB01R-01: se decide en
              // Incidencias y la fila no cambia.
              'necesita_revision' => sinVeredictoServidor
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton(
                          onPressed: () => _reenviar(op),
                          child: const Text('Reintentar',
                              style: TextStyle(
                                  color: AppColores.naranja,
                                  fontWeight: FontWeight.bold)),
                        ),
                        TextButton(
                          onPressed: () =>
                              _cancelar('${op['op_uuid']}', '${op['tipo']}'),
                          child: const Text('Cancelar',
                              style: TextStyle(color: AppColores.error)),
                        ),
                      ],
                    )
                  : _esDueno
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton(
                          onPressed: () => _irAIncidencias(),
                          child: const Text('Revisar',
                              style: TextStyle(
                                  color: AppColores.naranja,
                                  fontWeight: FontWeight.bold)),
                        ),
                        TextButton(
                          onPressed: () =>
                              _cancelar('${op['op_uuid']}', '${op['tipo']}'),
                          child: const Text('Cancelar',
                              style: TextStyle(color: AppColores.error)),
                        ),
                      ],
                    )
                  : TextButton(
                      onPressed: () =>
                          _cancelar('${op['op_uuid']}', '${op['tipo']}'),
                      child: const Text('Cancelar',
                          style: TextStyle(color: AppColores.error)),
                    ),
              // 1.37 (ASYNC-05): rechazada CON motivo →
              // «Reconocer» (archiva el rechazo explicado);
              // SIN motivo → «Reconocer» no aplica (siempre
              // false) y la salida que funciona es «Cancelar».
              'rechazada' => rechazadaSinMotivo(op)
                  ? TextButton(
                      onPressed: () =>
                          _cancelar('${op['op_uuid']}', '${op['tipo']}'),
                      // F2F-18 (110-05): «Cancelar» se pinta igual en
                      // toda fila: texto en color de error.
                      child: const Text('Cancelar',
                          style: TextStyle(color: AppColores.error)),
                    )
                  : TextButton(
                      onPressed: () => _reconocerRechazada(op),
                      child: const Text('Reconocer'),
                    ),
              _ => _estadoChip(estado),
            },
            onTap: () => _verDetalle(op),
          ),
        ),
      ),
    );
  }

  /// 1.37 (137-31): fila de UN comprobante en error en
  /// «Qué falló». La fila de comprobantes_pago no guarda
  /// cliente ni monto (eso vive en la op del pago): se
  /// nombra por lo que es y cuándo se pidió, con su
  /// reintento (el de la tarjeta de comprobantes: solo
  /// reactiva los que aún tienen el archivo).
  /// 1.37 (A-01): la marca `recuperable` de
  /// comprobantesEnError decide la acción, como en la fila
  /// de la foto de incidencia (ASYNC-05): con archivo,
  /// «Reintentar»; sin archivo, «Descartar» con
  /// confirmación — el reintento de un archivo ausente no
  /// sube nada y la fila contaba para siempre.
  Widget _filaComprobanteFallido(BuildContext context, Map<String, dynamic> c) {
    final intentos = (c['intentos'] as num?)?.toInt() ?? 0;
    final recuperable = c['recuperable'] == true;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: Container(
        decoration: BoxDecoration(
          color: AppColores.superficie(context),
          borderRadius: BorderRadius.circular(AppRadio.lg),
          border: Border.all(color: AppColores.error.withValues(alpha: 0.5)),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: ListTile(
            leading: const Icon(Icons.receipt_long_rounded,
                size: 26, color: AppColores.error),
            // 1.50 (B4c-07): la fecha en el título — dos
            // comprobantes fallidos ya no son gemelos
            // indistinguibles ante el descarte.
            title: Text('Comprobante de transferencia · '
                '${horaCortaHabana(DateTime.tryParse('${c['creado_en'] ?? ''}'))}'),
            subtitle: Text(
              recuperable
                  ? 'Se pidió ${tiempoRelativo('${c['creado_en'] ?? ''}')} '
                      'y no se pudo subir.'
                      '${intentos > 0 ? ' Lleva $intentos ${intentos == 1 ? 'intento' : 'intentos'}.' : ''}'
                  : 'Se pidió ${tiempoRelativo('${c['creado_en'] ?? ''}')} '
                      'y no se pudo subir. '
                      'El archivo ya no está en este teléfono: '
                      'no se puede reintentar desde aquí.',
              style: AppTexto.secundario,
            ),
            trailing: recuperable
                ? IconButton(
                    tooltip: 'Reintentar',
                    icon: const Icon(Icons.refresh_rounded,
                        color: AppColores.info),
                    onPressed:
                        _reintentandoComp ? null : _reintentarComprobantes,
                  )
                // 1.37 (A-01): el no recuperable ya no es un
                // callejón sin salida que cuenta para
                // siempre: ofrece descarte con confirmación,
                // simétrico al de la foto de incidencia.
                : IconButton(
                    tooltip: 'Descartar',
                    icon: const Icon(Icons.delete_outline_rounded,
                        color: AppColores.error),
                    onPressed: () => _descartarComprobante(c),
                  ),
          ),
        ),
      ),
    );
  }

  /// 1.37 (A-01): descarte de un comprobante en error NO
  /// recuperable (su archivo ya no está en el teléfono):
  /// confirmación explícita y borrado solo de la fila
  /// local (el comprobante nunca llegó al servidor). Sin
  /// esta salida la fila contaba en «Qué falló» para
  /// siempre. Simétrico a _descartarFotoIncidencia.
  Future<void> _descartarComprobante(Map<String, dynamic> c) async {
    final ok = await DialogoApp.confirmar(
      context,
      titulo: 'Descartar comprobante',
      mensaje: 'El archivo de este comprobante ya no está '
          'en este teléfono y no se puede subir. '
          '¿Descartarlo? Dejará de contar como fallo.',
      aceptar: 'Sí, descartar',
      peligro: true,
      icono: Icons.delete_outline_rounded,
    );
    if (ok != true) return;
    final borrado = await ComprobantesService.instance
        .descartarComprobanteError('${c['comprobante_uuid']}');
    if (!mounted) return;
    mostrarSnack(
      context,
      borrado
          ? 'Comprobante descartado'
          : 'Ya no se pudo descartar (su estado cambió)',
      significado: borrado ? SignificadoChip.exito : SignificadoChip.alerta,
    );
    if (borrado) _cargar();
  }

  /// 1.37 (137-31): fila de UNA foto de incidencia en
  /// error en «Qué falló»: cuándo se pidió, si su archivo
  /// sigue en el teléfono (eso decide si tiene acción) y
  /// su reintento cuando lo tiene.
  Widget _filaFotoIncidenciaFallida(
      BuildContext context, Map<String, dynamic> f) {
    final recuperable = f['recuperable'] == true;
    final cuando = tiempoRelativo('${f['creado_en'] ?? ''}');
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: Container(
        decoration: BoxDecoration(
          color: AppColores.superficie(context),
          borderRadius: BorderRadius.circular(AppRadio.lg),
          border: Border.all(color: AppColores.error.withValues(alpha: 0.5)),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: ListTile(
            leading: const Icon(Icons.report_problem_rounded,
                size: 26, color: AppColores.error),
            // 1.50 (B4c-07): la fecha en el título, como
            // en el comprobante gemelo.
            title: Text('Foto de incidencia · '
                '${horaCortaHabana(DateTime.tryParse('${f['creado_en'] ?? ''}'))}'),
            subtitle: Text(
              recuperable
                  ? 'Se pidió $cuando y no se pudo subir. '
                      'El archivo sigue en este teléfono.'
                  : 'Se pidió $cuando y no se pudo subir. '
                      'El archivo ya no está en este teléfono: '
                      'no se puede reintentar desde aquí.',
              style: AppTexto.secundario,
            ),
            trailing: recuperable
                ? IconButton(
                    tooltip: 'Reintentar',
                    icon: const Icon(Icons.refresh_rounded,
                        color: AppColores.info),
                    onPressed: _reintentandoFotosInc
                        ? null
                        : _reintentarFotosIncidencias,
                  )
                // 1.37 (ASYNC-05): la no recuperable ya no es
                // un callejón sin salida que cuenta para
                // siempre: ofrece descarte con confirmación.
                : IconButton(
                    tooltip: 'Descartar',
                    icon: const Icon(Icons.delete_outline_rounded,
                        color: AppColores.error),
                    onPressed: () => _descartarFotoIncidencia(f),
                  ),
          ),
        ),
      ),
    );
  }

  /// 1.37 (ASYNC-05): descarte de una foto de incidencia en
  /// error NO recuperable (su archivo ya no está en el
  /// teléfono): confirmación explícita y borrado solo de la
  /// fila local (la foto nunca llegó al servidor). Sin esta
  /// salida la fila contaba en «Qué falló» para siempre.
  Future<void> _descartarFotoIncidencia(Map<String, dynamic> f) async {
    final ok = await DialogoApp.confirmar(
      context,
      titulo: 'Descartar foto de incidencia',
      mensaje: 'El archivo de esta foto ya no está en este '
          'teléfono y no se puede subir. ¿Descartarla? '
          'Dejará de contar como fallo.',
      aceptar: 'Sí, descartar',
      peligro: true,
      icono: Icons.delete_outline_rounded,
    );
    if (ok != true) return;
    final borrada =
        await LocalDb.instance.descartarFotoIncidenciaError('${f['id']}');
    if (!mounted) return;
    mostrarSnack(
      context,
      borrada
          ? 'Foto de incidencia descartada'
          : 'Ya no se pudo descartar (su estado cambió)',
      significado: borrada ? SignificadoChip.exito : SignificadoChip.alerta,
    );
    if (borrada) _cargar();
  }

  /// 1.38 (ARGON-137 B2): abrir el detalle de una
  /// incidencia y RECARGAR al volver. El push pelado dejaba
  /// la fila obsoleta (resuelta o reintentada en el
  /// detalle, la lista seguía enseñando el estado viejo
  /// hasta un refresco manual).
  Future<void> _abrirDetalleIncidencia(String id) async {
    await Navigator.of(context).push(
        RutaIron(builder: (_) => DetalleIncidenciaScreen(incidenciaId: id)));
    if (mounted) await _cargar();
  }

  /// 1.37 (ASYNC-04): fila de UNA incidencia LOCAL en error
  /// de subida en «Qué falló»: qué incidencia es, el motivo
  /// que la subida dejó guardado (sync_error) y su acción —
  /// abrir su detalle, donde se puede editar y volver a
  /// intentar. Es la cubeta que conteoTrabajoFueraCola
  /// contaba en `incidenciasEnError` sin nombrarla.
  Widget _filaIncidenciaLocalFallida(
      BuildContext context, Map<String, dynamic> inc) {
    final descripcion = '${inc['descripcion'] ?? ''}'.trim();
    final motivo = '${inc['sync_error'] ?? ''}'.trim();
    final cuando = tiempoRelativo('${inc['creada_en'] ?? ''}');
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: Container(
        decoration: BoxDecoration(
          color: AppColores.superficie(context),
          borderRadius: BorderRadius.circular(AppRadio.lg),
          border: Border.all(color: AppColores.error.withValues(alpha: 0.5)),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: ListTile(
            leading: const Icon(Icons.report_rounded,
                size: 26, color: AppColores.error),
            title: Text(
                descripcion.isEmpty ? 'Incidencia sin subir' : descripcion),
            subtitle: Text(
              motivo.isEmpty
                  ? 'Se creó $cuando y su subida quedó en error.'
                  // 1.39 (GD-09): el sync_error crudo no se
                  // pinta tal cual: pasa por el traductor
                  // de la casa, cuyo fallback nunca
                  // devuelve texto técnico.
                  : 'Se creó $cuando y su subida quedó en error: '
                      '${errorSyncLegible(motivo)}',
              style: AppTexto.secundario,
            ),
            trailing: TextButton(
              onPressed: () => _abrirDetalleIncidencia('${inc['id']}'),
              child: const Text('Abrir'),
            ),
            onTap: () => _abrirDetalleIncidencia('${inc['id']}'),
          ),
        ),
      ),
    );
  }

  /// Fila de UNA op en las listas de la Cola: la
  /// anatomía de las recientes (título, estado + edad,
  /// motivo si falló, etiqueta de autor, acciones),
  /// compartida por «Operaciones recientes» y por la
  /// sección «Por subir» de la cura 2026-12-21. Con
  /// [ajena] (op de otro actor en este teléfono, el
  /// grupo rotulado de «Por subir») la fila es SOLO
  /// informativa: sin contexto de dinero, sin acciones
  /// y sin detalle — acredita que la op existe y
  /// espera; no la pone en manos de otra sesión.
  Widget _filaOpReciente(BuildContext context, Map<String, dynamic> op,
      {bool ajena = false}) {
    final estado = '${op['estado']}';
    final esPendiente = estado == 'pendiente';
    final esError = estado == 'error';
    // v1.3.1 (E6): rechazada y necesita_revision también
    // son reintentables/cancelables.
    final esBloqueada =
        estado == 'rechazada' || estado == 'necesita_revision';
    final cancelable =
        !ajena && (esPendiente || esError || esBloqueada);
    // 1.39 (Argón HB01R-01): «Reintentar» ya no se
    // ofrece en revisión (la decide el dueño en el
    // servidor; re-empujar no cambia el desenlace)
    // ni en una rechazada por descarte DEFINITIVO
    // del dueño (el servidor rebota el mismo
    // op_uuid siempre). En ambos casos la fila
    // conserva «Cancelar» y el detalle.
    final puedeReintentar = esError ||
        (estado == 'rechazada' &&
            !esDescarteDefinitivoDueno('${op['error'] ?? ''}')) ||
        // 1.53 (H-08): en revisión SIN veredicto del servidor
        // la op nunca llegó al servidor y el texto de D7 manda
        // reintentarla desde esta cola — HB01R-01 solo cubre
        // las que SÍ traen veredicto (se deciden en
        // Incidencias).
        (estado == 'necesita_revision' &&
            '${op['resultado_servidor'] ?? ''}'.isEmpty);
    // v1.0.14: tiempo relativo para saber hace cuánto espera
    // G41 (C2): para 'enviada' manda el sello de
    // envío — textoEdadOpCola dice los dos tiempos.
    final textoEdad = textoEdadOpCola(
      estado: estado,
      creadaTs: '${op['creada_ts'] ?? ''}',
      enviadaTs: op['enviada_ts'] == null
          ? null
          : '${op['enviada_ts']}',
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: Container(
        decoration: BoxDecoration(
          color: AppColores.superficie(context),
          // 1.50 (B4c-05): SIN sombra (regla
          // de la casa) y borde NEUTRO radio
          // 20 — el estado lo dice el chip y
          // la primera línea del subtítulo, no
          // un borde de color por estado.
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: AppColores.borde(context),
            width: 1,
          ),
        ),
        // 1.29 (Oleada 6): Material propio y
        // transparente — el ListTile quedaba bajo
        // el DecoratedBox del Container sin un
        // Material intermedio: su tinta no se
        // pintaba y el chequeo del framework lo
        // marca como error.
        child: Material(
          type: MaterialType.transparency,
          child: ListTile(
            leading: Icon(_iconoEstado(estado),
                size: 26, color: _colorEstado(estado)),
            title: Text(_titulosOp['${op['op_uuid']}'] ??
                tituloDeOp(op)),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 1.39 (GD-06): la línea de
                // contexto de las recientes de
                // dinero (cliente · monto).
                if (!ajena && _contextosOp['${op['op_uuid']}'] != null)
                  Text(
                    _contextosOp['${op['op_uuid']}']!,
                    style: AppTexto.metadato
                        .copyWith(fontWeight: FontWeight.w600),
                  ),
                // 1.50 (B4c-05): el subtítulo
                // ABRE con estado + edad.
                Text(
                  '${etiquetaEstadoOp(estado)} · $textoEdad',
                  style: AppTexto.metadato,
                ),
                // 1.28 (M1-C5): la fila dice el MOTIVO en
                // lenguaje llano (explicacionOp), igual que
                // el bloque de bloqueadas y el detalle —
                // antes las filas rechazada/revisión no
                // enseñaban motivo alguno y las de error
                // solo el mensaje sin la acción.
                if ((esError || esBloqueada) &&
                    op['error'] != null &&
                    '${op['error']}'.isNotEmpty)
                  Builder(
                    builder: (context) {
                      final expl = explicacionOp(
                          estado: estado,
                          error: '${op['error']}',
                          codigoError:
                              '${op['codigo_error'] ?? ''}',
                          hayInternet: _hayInternet,
                          esDueno: _esDueno,
                          // 1.53 (D7-1): sin veredicto del
                          // servidor guardado, la op en
                          // revisión murió en este teléfono.
                          sinVeredictoServidor:
                              '${op['resultado_servidor'] ?? ''}'
                                  .isEmpty);
                      return Padding(
                        padding: const EdgeInsets.only(
                            top: AppEspacio.xs),
                        child: Text(
                          expl.motivo,
                          style: AppTexto.metadato.copyWith(
                              color: AppColores.error),
                        ),
                      );
                    },
                  ),
                // 1.29 (Oleada 6, FA-06): en la vista
                // del dueño, la op pendiente de OTRA
                // cuenta se etiqueta con su autor:
                // no sube con su sesión, sube cuando
                // él entre.
                if (esPendiente && _esDueno)
                  Builder(builder: (context) {
                    final et = etiquetaOpAjena(op,
                        miActor: _miActor,
                        miTelegramId: _miTelegramId,
                        nombresPorTelegram:
                            _nombresPorTelegram);
                    if (et == null) {
                      return const SizedBox.shrink();
                    }
                    return Padding(
                      padding: const EdgeInsets.only(
                          top: AppEspacio.xs),
                      child: Text(
                        et,
                        style: AppTexto.secundario.copyWith(
                            fontWeight: FontWeight.w600),
                      ),
                    );
                  }),
                if (esPendiente)
                  Padding(
                    padding: const EdgeInsets.only(
                        top: AppEspacio.xs),
                    child: Text(
                      // G41 (C3): una retenida por
                      // vencer no espera conexión —
                      // espera su ventana de Deshacer
                      // y sale sola. N141-04-03: la
                      // pausa del candado no es esa
                      // ventana, ni en su último
                      // minuto.
                      opRetenidaPorVencer(
                              estado,
                              op['proximo_reintento'] == null
                                  ? null
                                  : '${op['proximo_reintento']}',
                              pausadaPorCandado: opPausadaPorCandado(
                                  op['resultado_servidor'] ==
                                          null
                                      ? null
                                      : '${op['resultado_servidor']}'))
                          ? 'Sale en unos segundos'
                          : 'Se subirá cuando haya conexión',
                      style: AppTexto.secundario.copyWith(
                          color: AppColores.textoSecundario(
                              context)),
                    ),
                  ),
              ],
            ),
            // 1.50 (B4c-05): el chip de estado
            // NO desaparece cuando la fila es
            // cancelable: va delante de los
            // iconos de acción.
            trailing: cancelable
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _estadoChip(estado),
                      const SizedBox(width: AppEspacio.xs),
                      if (puedeReintentar)
                        IconButton(
                          tooltip: 'Reintentar',
                          icon: const Icon(
                              Icons.refresh_rounded,
                              color: AppColores.info),
                          onPressed: () => _reenviar(op),
                        ),
                      IconButton(
                        tooltip: 'Cancelar',
                        icon: const Icon(Icons.cancel_rounded,
                            color: AppColores.error),
                        onPressed: () => _cancelar(
                            '${op['op_uuid']}',
                            '${op['tipo']}'),
                      ),
                    ],
                  )
                : _estadoChip(estado),
            onTap: ajena ? null : () => _verDetalle(op),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Ronda 17 M6-H3 + Yunque 3 (K7-1): el encabezado usa los
    // totales de BD (_totalPendientes y los conteos de
    // LocalDb.conteosHeroeCola en _heroErrorOps/_heroEnLimbo),
    // no la lista visible (limit 30). Antes totalError y
    // enLimbo iteraban _ops: una op rechazada/enviada empujada
    // fuera de la ventana por 30 ops más recientes dejaba de
    // contar y el héroe decía «Todo subió» con la op fallida
    // viva en la BD.
    // 1.36 (136-142): el héroe suma TAMBIÉN lo que vive
    // fuera de ops_queue y no entraba en ningún total:
    // comprobantes en error, fotos de incidencias en error
    // (al error) y comprobantes pendientes (al pendiente).
    // Las rechazadas reconocidas ya salieron de
    // _heroErrorOps en LocalDb.conteosHeroeCola.
    // 1.37 (ASYNC-04): el héroe anuncia EXACTAMENTE el total
    // de la sección «Qué falló» (_totalFallidos, una sola
    // fuente sobre las listas cargadas): antes sumaba los
    // conteos de BD por su cuenta (_heroErrorOps + fotos +
    // comprobantes + fotos de incidencias) y la cubeta de
    // incidencias locales ni siquiera entraba — el número y
    // las filas podían divergir y una cubeta quedaba muda.
    final totalError = _totalFallidos;
    // 1.38 (DES-BU-03): una sola fila por fallo. Las ops
    // ya nombradas en «Qué falló» (el conjunto _fallidas,
    // con su motivo y su acción) no se repiten en
    // «Operaciones recientes» ni en el bloque de
    // bloqueadas del pliegue: recientes filtra por uuid y
    // el bloque solo sale si alguna bloqueada NO está ya
    // nombrada arriba (p. ej. si la lectura de fallidas
    // degradó y conservó la lista anterior).
    final uuidsFallidas = {
      for (final o in _fallidas) '${o['op_uuid']}',
    };
    // Cura vista sync (incidente 2026-12-21): la sección
    // «Por subir» sale de la lectura SIN truncar
    // (_porSubir), no de la ventana de 30. Sus ops no se
    // repiten en recientes (una sola fila por op, como
    // con las fallidas): recientes queda como historial.
    // Las ya nombradas en «Qué falló» tampoco se repiten
    // aquí (su sitio es esa sección, con motivo y acción).
    final porSubirSeccion = _porSubir
        .where((op) => !uuidsFallidas.contains('${op['op_uuid']}'))
        .toList();
    // Defecto (a): la partición por autor. Lo que la
    // autoría fail-closed ocultaba al no-dueño (ops de
    // otro actor o sin firma) se AGRUPA rotulado al
    // final de la sección, no desaparece. Para el dueño,
    // «ajena» es la op firmada por otra cuenta (la regla
    // de etiquetaOpAjena: sin firma = de la casa).
    final porSubirMias = <Map<String, dynamic>>[];
    final porSubirAjenas = <Map<String, dynamic>>[];
    for (final op in porSubirSeccion) {
      final esMia = _esDueno
          ? !esOpDeOtro(op,
              miActor: _miActor, miTelegramId: _miTelegramId)
          : esOpMiaAuditoria(op,
              miActor: _miActor, miTelegramId: _miTelegramId);
      (esMia ? porSubirMias : porSubirAjenas).add(op);
    }
    final uuidsPorSubir = {
      for (final o in porSubirSeccion) '${o['op_uuid']}',
    };
    final hayFotosPorSubir =
        _fotosPendientes + _fotosSubiendo > 0 || _fotosSinVerificar;
    final totalPorSubir =
        porSubirSeccion.length + _fotosPendientes + _fotosSubiendo;
    final recientes = _ops
        .where((op) => !uuidsFallidas.contains('${op['op_uuid']}'))
        .where((op) => !uuidsPorSubir.contains('${op['op_uuid']}'))
        .toList();
    // 1.54 (P-06): datos de «Ya subidas» — cuántas de
    // las recientes son de hoy (hora de La Habana) y la
    // última confirmada para el subtítulo de la tarjeta
    // plegada; y la edad de la op más antigua por subir,
    // que sube a la cabecera de «Por subir» (absorción
    // que P-02 necesita para retirar el pliegue).
    final hoyH = ahoraHabana();
    bool esDeHoyH(Object? iso) {
      final f = parseFecha('$iso');
      if (f == null) return false;
      final fh = aHabana(f);
      return fh.year == hoyH.year &&
          fh.month == hoyH.month &&
          fh.day == hoyH.day;
    }

    final recientesHoy = recientes
        .where((op) => esDeHoyH(op['enviada_ts'] ?? op['creada_ts']))
        .length;
    var subtituloYaSubidas = '';
    final filasYaSubidas = <Widget>[];
    if (recientes.isNotEmpty) {
      final ultima = recientes.first;
      final tituloUltima = _titulosOp['${ultima['op_uuid']}'] ??
          describirTipoOp('${ultima['tipo']}');
      final contextoUltima = _contextosOp['${ultima['op_uuid']}'];
      final fechaUltima =
          parseFecha('${ultima['enviada_ts'] ?? ultima['creada_ts'] ?? ''}');
      subtituloYaSubidas = 'Última: $tituloUltima'
          '${contextoUltima != null ? ' · $contextoUltima' : ''}'
          '${fechaUltima != null ? ' · ${_hora(fechaUltima)}' : ''}';
      bool? prevHoy;
      for (final op in recientes) {
        final esHoy = esDeHoyH(op['enviada_ts'] ?? op['creada_ts']);
        if (prevHoy == null || prevHoy != esHoy) {
          filasYaSubidas.add(Padding(
            padding: EdgeInsets.only(
                top: filasYaSubidas.isEmpty ? 0 : AppEspacio.md,
                bottom: AppEspacio.sm),
            child: Text(esHoy ? 'Hoy' : 'Anteriores',
                style: AppTexto.secundario
                    .copyWith(fontWeight: FontWeight.w700)),
          ));
          prevHoy = esHoy;
        }
        filasYaSubidas.add(_filaOpReciente(context, op));
      }
    }
    final masAntiguaPorSubir =
        _masAntiguaIso != null ? parseFecha(_masAntiguaIso) : null;
    final horasMasAntigua =
        horasSinSubirDesde(_masAntiguaIso, ahoraHabana());
    final bloqueadasYaNombradas = _bloqueadas.isNotEmpty &&
        _bloqueadas.every((b) => uuidsFallidas.contains('${b['op_uuid']}'));
    final hayRevisionSinReintento =
        _fallidas.any((o) => '${o['estado']}' == 'necesita_revision');
    // 1.54 (P-03): el orden de trabajo de «Requiere
    // atención»: primero las ops con contexto de dinero
    // (el dinero manda), luego el resto por antigüedad
    // (la más antigua primero).
    final fallidasOrdenadas = [..._fallidas]..sort((a, b) {
        final aDinero = _contextosOp['${a['op_uuid']}'] != null;
        final bDinero = _contextosOp['${b['op_uuid']}'] != null;
        if (aDinero != bDinero) return aDinero ? -1 : 1;
        return '${a['creada_ts'] ?? ''}'
            .compareTo('${b['creada_ts'] ?? ''}');
      });
    final reintentablesEnMasa =
        _fallidas.where(_opReintentableEnMasa).length;
    // v1.2.9+46 (Gemini): 'enviada' = confirmación pendiente (ámbar).
    final enLimbo = _heroEnLimbo;
    final totalPendiente =
        _totalPendientes +
            _fotosPendientes +
            _fotosSubiendo +
            // F2F-16 (108-14): el conteo de comprobantes es
            // GLOBAL (todos los actores) y un entrenador no
            // puede ver los de otros: solo entra en SU héroe
            // si es el dueño.
            (_esDueno ? _compPendientes : 0);
    final errorReciente = _det.error;
    // 1.39 (GD-03): ¿el héroe ya enseña el error de
    // corrida como su subtítulo? Solo en su tercera rama
    // (sin fallidos y sin limbo): ahí una banda separada
    // repetiría el mismo texto (la sync se dice una sola
    // vez); en las demás ramas, la banda del primer nivel
    // es la única que lo dice.
    final heroeMuestraError = totalError == 0 &&
        enLimbo == 0 &&
        errorReciente != null &&
        errorReciente.isNotEmpty;
    final bandaErrorFuera =
        !heroeMuestraError && _det.error != null && _det.error!.isNotEmpty;
    // v1.0.14: tres estados claros en vez de binario ok/error
    // v1.1: icono Material en vez de emoji
    // v1.2.9+46: cinco estados (error, limbo, error reciente, pendiente, ok)
    final String estadoSync;
    // 1.30 (Oleada D2, UI130-07): el héroe ya no es un
    // gradiente semántico: color del estado (franja e
    // icono), su fondo *Fondo y la cifra protagonista
    // del estado (null cuando no hay conteo que decir).
    final Color colorEstado;
    final Color fondoEstado;
    final int? cifraHeroe;
    final IconData iconoEstado;
    final String titulo;
    final String subtitulo;
    if (totalError > 0) {
      estadoSync = 'error';
      colorEstado = AppColores.error;
      fondoEstado = AppColores.errorFondo;
      cifraHeroe = totalError;
      iconoEstado = Icons.warning_amber_rounded;
      titulo = 'Atención requerida';
      // F2F-18 (110-14): el entrenador no resuelve incidencias:
      // el héroe no le promete «tu revisión».
      subtitulo = !_esDueno
          ? (totalError == 1
              ? '1 elemento falló: lo revisa el dueño'
              : '$totalError elementos fallaron: los revisa el dueño')
          : totalError == 1
              ? '1 elemento falló y necesita tu revisión'
              : '$totalError elementos fallaron y necesitan tu revisión';
    } else if (enLimbo > 0) {
      estadoSync = 'limbo';
      colorEstado = AppColores.alerta;
      fondoEstado = AppColores.avisoFondo;
      cifraHeroe = enLimbo;
      iconoEstado = Icons.sync_problem_rounded;
      titulo = 'Confirmación pendiente';
      subtitulo = enLimbo == 1
          ? '1 operación se envió pero no se confirmó'
          : '$enLimbo operaciones se enviaron pero no se confirmaron';
    } else if (errorReciente != null &&
        errorReciente.isNotEmpty &&
        esCorteParcialSync(_det.errorCodigo)) {
      // 1.41 (pieza 3, campo de Jc 2026-11-30): la corrida
      // se cortó a mitad (presupuesto de tiempo/red o
      // bajada incompleta) con TODAS las operaciones
      // confirmadas y lo bajado aplicado — el resto sigue
      // solo en el próximo ciclo. Eso no es un fallo: el
      // héroe lo dice en ámbar y en llano («Sincronización
      // parcial» + la frase del desenlace), no cabecea
      // «Falló la última sincronización» en rojo.
      estadoSync = 'parcial';
      colorEstado = AppColores.alerta;
      fondoEstado = AppColores.avisoFondo;
      cifraHeroe = null;
      iconoEstado = Icons.sync_rounded;
      titulo = 'Sincronización parcial';
      subtitulo = _textoErrorVisible!;
    } else if (errorReciente != null && errorReciente.isNotEmpty) {
      estadoSync = 'error';
      colorEstado = AppColores.error;
      fondoEstado = AppColores.errorFondo;
      cifraHeroe = null;
      iconoEstado = Icons.warning_amber_rounded;
      titulo = 'Falló la última sincronización';
      // v1.2.9+46: mensaje en lenguaje natural, no genérico.
      // 1.33: el texto sale de _textoErrorVisible (la
      // composición única de la pantalla): con el registro
      // 1.33 ya no se re-traduce un mensaje — se compone
      // desde el código, con su pierna, sus tablas y su
      // hora, y el matiz A4-D2 aplicado dentro.
      subtitulo = _textoErrorVisible!;
    } else if (_totalPendientes == 0 &&
        (_esDueno ? _compPendientes : 0) == 0 &&
        (_fotosPendientes + _fotosSubiendo) > 0) {
      // 1.54 (P-06): solo faltan FOTOS — los cobros y
      // registros ya subieron y el héroe lo dice tal
      // cual, no deja al entrenador con la duda de si su
      // trabajo se perdió (el escenario del incidente
      // del 2026-12-21: las inscripciones de Duany ya
      // estaban en el servidor y solo faltaban las
      // fotos).
      estadoSync = 'pendiente';
      colorEstado = AppColores.alerta;
      fondoEstado = AppColores.avisoFondo;
      cifraHeroe = _fotosPendientes + _fotosSubiendo;
      iconoEstado = Icons.schedule_rounded;
      titulo = cifraHeroe == 1
          ? '1 foto por subir'
          : '$cifraHeroe fotos por subir';
      subtitulo = 'Tus cobros y registros ya subieron'
          '${_det.ultimaSyncOk != null ? ' · Última sincronización: ${_hora(_det.ultimaSyncOk)}' : ''}';
    } else if (totalPendiente > 0) {
      estadoSync = 'pendiente';
      colorEstado = AppColores.alerta;
      fondoEstado = AppColores.avisoFondo;
      cifraHeroe = totalPendiente;
      iconoEstado = Icons.schedule_rounded;
      titulo = 'Pendiente de sincronizar';
      subtitulo = totalPendiente == 1
          ? '1 elemento esperando conexión'
          : '$totalPendiente elementos esperando conexión';
    } else if (_det.ultimaSyncOk == null) {
      // 1.32 (O2F2S, adjudicación de Argón F-3): el verde
      // «Todo al día» EXIGE un sello completo real
      // (last_sync_ok). Un teléfono que nunca completó una
      // corrida — sin error y sin pendientes, como el de la
      // incidencia Duany — no pinta verde por defecto:
      // pinta «sin confirmar», que es la verdad.
      estadoSync = 'sin_confirmar';
      colorEstado = AppColores.alerta;
      fondoEstado = AppColores.avisoFondo;
      cifraHeroe = null;
      iconoEstado = Icons.help_outline_rounded;
      titulo = 'Sin confirmar';
      subtitulo = 'Aún no se ha sincronizado en este teléfono';
    } else if (_fotosSinVerificar || _lecturaSinVerificar) {
      // 1.38 (ARGON-137 B1): la tarjeta de Fotos dice «Sin
      // verificar» (la consulta de clientes protegidos
      // falló y las fotos no se pudieron filtrar): el
      // héroe no puede proclamar «Sincronizado · Todo al
      // día» en verde a la vez. Ámbar, sin cifra: no es un
      // fallo de subida, es una verificación que no se
      // pudo hacer en esta carga.
      estadoSync = 'sin_verificar';
      colorEstado = AppColores.alerta;
      fondoEstado = AppColores.avisoFondo;
      cifraHeroe = null;
      iconoEstado = Icons.visibility_off_outlined;
      titulo = 'Sin verificar';
      subtitulo = _fotosSinVerificar
          ? 'Las fotos no se pudieron verificar en esta carga'
          // 1.50 (B4c-01): el subtítulo ya no manda a «la
          // tarjeta de fotos»: esa tarjeta es condicional
          // (GD-07) y puede no estar en pantalla.
          : 'Alguna lectura de la cola falló en esta carga: '
              'desliza para reintentar';
    } else {
      estadoSync = 'ok';
      colorEstado = AppColores.exito;
      fondoEstado = AppColores.exitoFondo;
      cifraHeroe = null;
      iconoEstado = Icons.check_circle_rounded;
      titulo = 'Sincronizado';
      subtitulo = 'Todo al día';
    }
    // 1.39 G-A-55: la primera carga falló sin filas — no
    // hay héroe que valga: error con reintento en pantalla
    // completa, como las hermanas del frente.
    if (_errorPrimeraCarga &&
        _ops.isEmpty &&
        _bloqueadas.isEmpty &&
        _fallidas.isEmpty) {
      return Scaffold(
        appBar: appBarIron( 'Sincronización'),
        body: EstadoError(
          titulo: 'No se pudo cargar la cola',
          detalle: 'No se pudo leer la cola guardada en este teléfono. Reintenta.',
          onReintentar: _cargar,
        ),
      );
    }
    // 1.50 (B4c-01): mientras la primera carga no se ha
    // resuelto, la pantalla enseña el esqueleto — antes
    // _primeraCargaResuelta se escribía pero nunca se leía
    // y el primer frame ya proclamaba «Sin operaciones
    // todavía» sin saber si las había (patrón de
    // DetalleSyncScreen).
    if (!_primeraCargaResuelta) {
      return Scaffold(
        appBar: appBarIron('Sincronización'),
        body: const Padding(
          padding: EdgeInsets.all(AppEspacio.lg),
          child: SkeletonLista(
            key: ValueKey('cola-skeleton-inicial'),
            items: 5,
          ),
        ),
      );
    }
    return Scaffold(
      appBar: appBarIron( 'Sincronización'),
      body: RefrescoIron(
        // P-7: regla de Jc (refrescoGeneralIron) — la
        // pantalla ya tiene sus botones de sincronizar;
        // el gesto sigue la misma regla que el resto.
        onRefresh: () => refrescoGeneralIron(releer: _cargar),
        child: ListView(
          padding: const EdgeInsets.all(AppEspacio.lg),
          children: [
            // 1.39 (G15-01): el registro de descartes de
            // dinero va primero: es dinero no aplicado.
            // 1.39 (Hydrogen H1-02): solo en la vista del
            // dueño (su carga ya viene vacía para los demás;
            // la guarda aquí es la segunda llave).
            if (_esDueno && _descartesDinero.isNotEmpty) ...[
              _tarjetaDescartesDinero(),
              const SizedBox(height: AppEspacio.lg),
            ],
            // Cabecera de estado visual (v1.0.14: tres estados)
            // 1.30 (Oleada D2, UI130-07): nivel 3 del
            // lenguaje único de sync — héroe NEUTRO:
            // superficie de tarjeta con borde, el color
            // del estado en una franja lateral de 4 dp y
            // en el icono sobre su fondo *Fondo; la cifra
            // del estado en grande y los textos en los
            // colores de siempre. Las acciones son los
            // botones de debajo (Sincronizar ahora / Subir
            // ahora), que no cambian.
            Container(
              decoration: BoxDecoration(
                color: Theme.of(context).cardColor,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Theme.of(context).dividerColor),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(width: 4, color: colorEstado),
                      Expanded(
                        child: Padding(
                          // 1.38 (DES-BU-04): con fallos el
                          // héroe se compacta (12 en vez de
                          // 20): la sección «Qué falló» ya
                          // explica el qué y el cómo, y la
                          // lista de trabajo gana aire.
                          padding:
                              EdgeInsets.all(estadoSync == 'error' ? 12 : 20),
                          child: Column(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(AppEspacio.md),
                                decoration: BoxDecoration(
                                  color: fondoEstado,
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  iconoEstado,
                                  size: 34,
                                  // F2F-18 (110-03): el icono va con el
                                  // color del estado sobre su fondo
                                  // *Fondo claro — blanco fijo se perdía
                                  // a pleno sol sobre errorFondo/
                                  // avisoFondo.
                                  color: colorEstado,
                                ),
                              ),
                              if (cifraHeroe != null) ...[
                                const SizedBox(height: 8),
                                Text('$cifraHeroe', style: AppTexto.display),
                              ],
                              const SizedBox(height: 8),
                              Text(
                                titulo,
                                style: AppTexto.displayPequeno,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                subtitulo,
                                style: AppTexto.cuerpo.copyWith(
                                    color: AppColores.textoSecundario(context)),
                                textAlign: TextAlign.center,
                              ),
                              // v1.0.14: guía contextual según el estado
                              if (estadoSync == 'pendiente') ...[
                                const SizedBox(height: 12),
                                Text(
                                  'Se subirán automáticamente cuando haya conexión. '
                                  'Puedes seguir trabajando sin internet.',
                                  style: AppTexto.metadato.copyWith(
                                      color:
                                          AppColores.textoSecundario(context)),
                                  textAlign: TextAlign.center,
                                ),
                              ],
                              // 1.38 (DES-BU-04): fuera el texto
                              // guía del estado error («Revisa
                              // las operaciones marcadas
                              // abajo…»): con fallidos, «Qué
                              // falló» nombra cada uno con su
                              // motivo y su acción justo
                              // debajo; el héroe solo dice el
                              // estado, una sola vez.
                              if (_sincronizando) ...[
                                const SizedBox(height: 12),
                                LinearProgressIndicator(
                                  value: (_progresoSync?.actual != null &&
                                          _progresoSync?.total != null &&
                                          _progresoSync!.total! > 0)
                                      ? _progresoSync!.actual! /
                                          _progresoSync!.total!
                                      : null,
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                      colorEstado),
                                  backgroundColor:
                                      colorEstado.withValues(alpha: 0.15),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            // F3B-43: el panel manda POR DESENLACE — los
            // cuatro grupos fijos con su conteo, en el orden
            // en que se trabaja la cola (errores primero,
            // como el héroe; «Qué falló» queda anclado como
            // primer grupo de la lista, debajo).
            _panelDesenlacesCola(
              conError: totalError,
              esperando: totalPendiente,
              enRevision: _fallidas
                  .where((o) => '${o['estado']}' == 'necesita_revision')
                  .length,
              recientes: recientes.length,
            ),
            const SizedBox(height: 16),
            // Botón sincronizar
            BotonPrimario(
              texto: _sincronizando ? 'Sincronizando…' : 'Sincronizar ahora',
              icono: Icons.sync_rounded,
              onPressed: _sincronizando ? null : _sincronizar,
            ),
            // v1.12.0 (E2): «Subir ahora» libera lo retenido por
            // retenerHasta. Solo se muestra si hay retenidas; el
            // toque pide confirmación explícita y luego corre la
            // sincronización normal (cuyo resumen dice lo que
            // realmente subió, nunca «Subida completada» en
            // silencio).
            if (_retenidas > 0 && !_sincronizando) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.rocket_launch_rounded, size: 18),
                  label: Text('Subir ahora ($_retenidas retenidas)'),
                  onPressed: _subirAhora,
                ),
              ),
            ],
            // v1.4.0: el mensaje de progreso bajo el botón
            // (dentro del botón se truncaría).
            // 1.39 (GD-08): fuera la barra indeterminada
            // que vivía aquí — al sincronizar se pintaban
            // DOS barras (esta y la determinista del
            // héroe). Queda una sola: la del héroe, con su
            // valor; aquí solo el mensaje.
            if (_sincronizando && _progresoSync != null) ...[
              const SizedBox(height: 12),
              Semantics(
                liveRegion: true,
                child: Text(
                  _progresoSync!.mensaje,
                  textAlign: TextAlign.center,
                  style: AppTexto.secundario
                      .copyWith(color: AppColores.textoSecundario(context)),
                ),
              ),
            ],
            // 1.37 (CAMPO-G4): la única línea de estado al
            // pie de la cabecera, en comprensible — cuándo
            // fue la última sincronización buena y si queda
            // algo por subir o por revisar. Sustituye al
            // bloque de conteos retirado del pliegue.
            // Sin sello de sync buena la línea no sale: el
            // héroe ya dice «Aún no se ha sincronizado…» y el
            // estado se dice una sola vez.
            if (!_sincronizando && _det.ultimaSyncOk != null) ...[
              const SizedBox(height: 10),
              Text(
                textoLineaUltimaSync(
                  horaCorta: _hora(_det.ultimaSyncOk),
                  // G41 (C1): el total del héroe incluye las
                  // 'enviada' (countPendingOps las cuenta) y
                  // esta línea no puede llamarlas «por
                  // subir»: se descuentan y se dicen aparte.
                  // En la vista del entrenador su total solo
                  // suma 'pendiente' propias — nunca incluyó
                  // enviadas y no se descuenta nada; sus
                  // enviadas (enLimbo, ya filtradas por
                  // autor) se nombran igual.
                  pendientes: totalPendiente - (_esDueno ? enLimbo : 0),
                  esperandoConfirmacion: enLimbo,
                  fallidos: totalError,
                ),
                textAlign: TextAlign.center,
                style: AppTexto.secundario
                    .copyWith(color: AppColores.textoSecundario(context)),
              ),
            ],
            // 1.39 (GD-03): la bajada atascada o atrasada
            // y la banda del error de corrida viven AQUÍ,
            // al primer nivel bajo el botón de sincronizar
            // — dentro del pliegue de auxiliares eran
            // invisibles: se trabajaba con el espejo viejo
            // creyéndolo fresco. La banda solo sale cuando
            // el héroe no está ya diciendo ese error como
            // su subtítulo (bandaErrorFuera).
            if (_atasco.nombre != null || _tablaAtrasada != null) ...[
              const SizedBox(height: 16),
              _tarjetaBajada(),
            ],
            if (bandaErrorFuera) ...[
              const SizedBox(height: 16),
              _bandaErrorCorrida(),
            ],
            const SizedBox(height: 16),
            // G08-4: la sección de la lista y el pliegue de
            // auxiliares son UN solo hijo del ListView (una
            // Column): el ListView perezoso construye el
            // hijo entero al entrar en su margen, así el
            // control de pliegue existe desde el primer
            // frame aunque la lista venga vacía.
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Cura vista sync (incidente 2026-12-21,
                // defecto (b)): «Por subir» FIJA tras el
                // héroe — lo pendiente tiene por fin un
                // lugar propio y visible, alimentado de la
                // BD sin truncar (_porSubir): todas las ops
                // no terminales, con las fotos pendientes
                // INTEGRADAS al final de la sección (la
                // tarjeta de fotos deja de vivir tras todo
                // el historial). Las de otro actor van en
                // su grupo rotulado (defecto (a)), con filas
                // solo informativas. «Operaciones recientes»
                // queda debajo como historial puro.
                // 1.54 (P-03): la sección de fallos va AHORA
                // PRIMERO, antes que «Por subir»: un fallo,
                // un rechazo o un cobro en revisión exige
                // una decisión humana; lo pendiente sube
                // solo al volver la conexión (H-01). Se
                // llama «Requiere atención» y su N es el de
                // fallos (_totalFallidos): los descartes
                // por regla van en su grupo y NO suman.
                // P-GES-14: la sección también sale cuando
                // SOLO hay descartes por diseño (su total
                // de fallos es 0 y el aviso de arriba no los
                // cuenta) o bloqueadas sin nombrar.
                if (_totalFallidos > 0 ||
                    _fallidasDiseno.isNotEmpty ||
                    (_bloqueadas.isNotEmpty &&
                        !bloqueadasYaNombradas)) ...[
                  // 1.54 (P-03): cabecera con la acción
                  // masiva cuando hay 2 o más ops
                  // reintentables (error o revisión SIN
                  // veredicto): un toque las reactiva
                  // todas. La revisión CON veredicto jamás
                  // se re-empuja (HB01R-01).
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Requiere atención · $_totalFallidos',
                          style: AppTexto.titulo,
                        ),
                      ),
                      if (reintentablesEnMasa >= 2)
                        TextButton(
                          key: const ValueKey('cola-reintentar-todos'),
                          onPressed: _reintentandoTodasOps
                              ? null
                              : _reintentarTodasOps,
                          child: const Text('Reintentar todos'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  // 1.50 (B4c-03): como las fotos (tope de
                  // 12 + botón): la sección no construye
                  // cientos de filas de golpe; el resto se
                  // despliega con el botón ANCHO de la casa.
                  for (final op in (_fallidasMostrarTodas
                      ? fallidasOrdenadas
                      : fallidasOrdenadas.take(12)))
                    _filaFallidaOp(context, op),
                  if (!_fallidasMostrarTodas && _fallidas.length > 12) ...[
                    const SizedBox(height: AppEspacio.sm),
                    SizedBox(
                      width: double.infinity,
                      child: TextButton(
                        key: const ValueKey('cola-fallidas-ver-todas'),
                        onPressed: () =>
                            setState(() => _fallidasMostrarTodas = true),
                        child: Text(
                            'Ver las ${_fallidas.length - 12} restantes'),
                      ),
                    ),
                  ],
                  // 1.54 (P-03): el respaldo de bloqueadas
                  // vive AHORA en esta sección (fusionado
                  // desde el pliegue «Resumen y detalle»):
                  // una bloqueada que las filas de arriba no
                  // nombran se decide aquí, no tras un
                  // pliegue cerrado.
                  if (_bloqueadas.isNotEmpty &&
                      !bloqueadasYaNombradas) ...[
                    const SizedBox(height: AppEspacio.sm),
                    _bloqueBloqueadas(context),
                  ],
                  // P-GES-14: los descartes por diseño van en
                  // su propio grupo, nombrados como lo que son
                  // (no son fallos de subida).
                  if (_fallidasDiseno.isNotEmpty) ...[
                    const SizedBox(height: AppEspacio.sm),
                    Text(
                      // 1.54 (P-08): el grupo se nombra
                      // corto y con su conteo, como las
                      // demás cubetas de la sección.
                      'No son fallos · ${_fallidasDiseno.length}',
                      style: AppTexto.secundario
                          .copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: AppEspacio.sm),
                    for (final op in _fallidasDiseno)
                      _filaFallidaOp(context, op),
                  ],
                  // 1.50 (B4c-06): cada cubeta lleva su
                  // subcabecera con su conteo (antes solo
                  // «Descartadas por diseño» la tenía).
                  if (_fotosGrupos.any((g) => g.estadoConjunto == 'error')) ...[
                    const SizedBox(height: AppEspacio.sm),
                    Text(
                      'Fotos · ${_fotosGrupos.where((g) => g.estadoConjunto == 'error').length}',
                      style: AppTexto.secundario
                          .copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: AppEspacio.sm),
                  ],
                  for (final g in _fotosGrupos)
                    if (g.estadoConjunto == 'error') _filaFotoGrupo(context, g),
                  if (_compError.isNotEmpty) ...[
                    const SizedBox(height: AppEspacio.sm),
                    Text(
                      'Comprobantes · ${_compError.length}',
                      style: AppTexto.secundario
                          .copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: AppEspacio.sm),
                  ],
                  for (final c in _compError)
                    _filaComprobanteFallido(context, c),
                  if (_fotosIncError.isNotEmpty) ...[
                    const SizedBox(height: AppEspacio.sm),
                    Text(
                      'Fotos de incidencias · ${_fotosIncError.length}',
                      style: AppTexto.secundario
                          .copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: AppEspacio.sm),
                  ],
                  for (final f in _fotosIncError)
                    _filaFotoIncidenciaFallida(context, f),
                  if (_incLocalesError.isNotEmpty) ...[
                    const SizedBox(height: AppEspacio.sm),
                    Text(
                      'Incidencias · ${_incLocalesError.length}',
                      style: AppTexto.secundario
                          .copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: AppEspacio.sm),
                  ],
                  for (final inc in _incLocalesError)
                    _filaIncidenciaLocalFallida(context, inc),
                  // 1.38 (DES-BU-03): la frase del bloque de
                  // bloqueadas vive aquí cuando ese bloque se
                  // pliega por duplicado: las de revisión no se
                  // reintentan solas, y se dice una sola vez,
                  // junto a sus filas.
                  if (hayRevisionSinReintento) ...[
                    const SizedBox(height: 8),
                    const Text(
                      'Las que requieren revisión no se '
                      'reintentarán solas.',
                      style: AppTexto.secundario,
                    ),
                  ],
                  const SizedBox(height: 16),
                ],
                if (porSubirSeccion.isNotEmpty || hayFotosPorSubir) ...[
                  // 1.54 (P-06): la cabecera lleva a la
                  // derecha la edad de la más antigua —
                  // neutra si es reciente, ámbar y en
                  // negrita si lleva 6 h o más sin subir
                  // (el aviso que vivía enterrado en el
                  // pliegue «Resumen y detalle», H-13).
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          totalPorSubir > 0
                              ? 'Por subir · $totalPorSubir'
                              : 'Por subir',
                          style: AppTexto.titulo,
                        ),
                      ),
                      if (masAntiguaPorSubir != null)
                        Text(
                          (horasMasAntigua != null &&
                                  horasMasAntigua >=
                                      kHorasAvisoSinSubir)
                              ? 'Lleva ${horasMasAntigua.toStringAsFixed(0)} h sin subir'
                              : 'Desde ${hace(masAntiguaPorSubir)}',
                          style: AppTexto.secundario.copyWith(
                            color: (horasMasAntigua != null &&
                                    horasMasAntigua >=
                                        kHorasAvisoSinSubir)
                                ? AppColores.alerta
                                : AppColores.textoSecundario(context),
                            fontWeight: (horasMasAntigua != null &&
                                    horasMasAntigua >=
                                        kHorasAvisoSinSubir)
                                ? FontWeight.w700
                                : null,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  for (final op in porSubirMias)
                    _filaOpReciente(context, op),
                  if (porSubirAjenas.isNotEmpty) ...[
                    if (porSubirMias.isNotEmpty)
                      const SizedBox(height: AppEspacio.sm),
                    Text(
                      // 1.54 (P-08): «actor» es jerga
                      // interna; de cara al usuario es
                      // «usuario».
                      'De otro usuario en este teléfono · '
                      '${porSubirAjenas.length}',
                      style: AppTexto.secundario
                          .copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: AppEspacio.sm),
                    for (final op in porSubirAjenas)
                      _filaOpReciente(context, op, ajena: true),
                  ],
                  if (hayFotosPorSubir) ...[
                    const SizedBox(height: AppEspacio.sm),
                    _tarjetaFotos(context),
                  ],
                  const SizedBox(height: 16),
                ],
                // 1.54 (P-06): «Ya subidas · N» — el
                // historial reciente nace PLEGADO en una
                // tarjeta (fuera el muro de 30 filas
                // abiertas, H-02/H-14): cerrada dice la
                // última confirmada con su hora; un toque
                // despliega la lista con separador
                // Hoy/Anteriores. Sin recientes se conserva
                // el vacío de siempre (adjudicación P-06).
                if (recientes.isNotEmpty) ...[
                  Tarjeta(
                    padding: EdgeInsets.zero,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        InkWell(
                          onTap: () => setState(() =>
                              _yaSubidasAbierto = !_yaSubidasAbierto),
                          child: Padding(
                            padding:
                                const EdgeInsets.all(AppEspacio.lg),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Ya subidas · ${recientes.length}'
                                        '${recientesHoy > 0 ? ' ($recientesHoy hoy)' : ''}',
                                        style: AppTexto.subtitulo,
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        subtituloYaSubidas,
                                        style: AppTexto.minuscula
                                            .copyWith(
                                                color: AppColores
                                                    .textoSecundario(
                                                        context)),
                                      ),
                                    ],
                                  ),
                                ),
                                Icon(
                                    _yaSubidasAbierto
                                        ? Icons.expand_less_rounded
                                        : Icons.expand_more_rounded,
                                    color: AppColores.textoSecundario(
                                        context)),
                              ],
                            ),
                          ),
                        ),
                        if (_yaSubidasAbierto)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                                AppEspacio.lg,
                                0,
                                AppEspacio.lg,
                                AppEspacio.lg),
                            child: Column(
                              crossAxisAlignment:
                                  CrossAxisAlignment.stretch,
                              children: filasYaSubidas,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ] else ...[
                  Text(
                    'Operaciones recientes · ${recientes.length}',
                    style: AppTexto.titulo,
                  ),
                  const SizedBox(height: 8),

                if (_ops.isEmpty)
                  // 1.50 (B4c-09): el vacío trae su siguiente
                  // paso (sincronizar), no solo la promesa de
                  // que algo aparecerá.
                  EstadoVacio(
                    ilustracion: 'assets/vacio_cable.webp',
                    icono: Icons.inbox_rounded,
                    titulo: 'Sin operaciones todavía',
                    subtitulo: 'Las operaciones pendientes aparecerán aquí.',
                    textoAccion: 'Sincronizar ahora',
                    onAccion: _sincronizando ? null : _sincronizar,
                  )
                else
                  // 1.38 (DES-BU-03): hay operaciones, pero
                  // todas las recientes ya están nombradas
                  // arriba. 1.50 (B4c-09): con la jerarquía
                  // del vacío de la casa, no una línea plana
                  // suelta. Cura 2026-12-21: el título nombra
                  // la sección que las absorbió — «Qué
                  // falló» si hay fallidas; si no, «Por
                  // subir» (las vivas ya no viven aquí).
                  EstadoVacio(
                    sinMarco: true,
                    icono: Icons.fact_check_rounded,
                    titulo: _fallidas.isNotEmpty
                        ? 'Todo está en «Requiere atención»'
                        : 'Todo está en «Por subir»',
                    subtitulo:
                        'Las recientes ya están nombradas arriba, con su motivo y su acción.',
                  ),
                  const SizedBox(height: 16),
                ],
                // Cura vista sync (2026-12-21): la tarjeta
                // de FOTOS ya no vive aquí, tras todo el
                // historial — subió a la sección «Por
                // subir», integrada tras el héroe (defecto
                // (b) del incidente). Su condición de salida
                // (GD-07: solo con fotos por subir o sin
                // verificar) la guarda aquella sección.
                // SL-8 (G08-4, VIS aprobada por Jc): la LISTA de
                // la cola manda — estadísticas, resumen en
                // sencillo, bajada, banda de error, bloqueadas y
                // la tarjeta de comprobantes van PLEGADOS tras
                // este único control, que resume su estado
                // (regla anti-regueros). Nacen plegados; ninguna
                // función se pierde: todo sigue a un toque, y la
                // puerta al Centro y el botón de sincronizar
                // quedan fuera, accesibles. La cola de FOTOS va
                // fuera del pliegue (cierre del lote: contrato
                // SP-04…SP-09).
                Tarjeta(
                  padding: EdgeInsets.zero,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      InkWell(
                        onTap: () => setState(() => _auxAbierto = !_auxAbierto),
                        child: Padding(
                          padding: const EdgeInsets.all(AppEspacio.lg),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('Resumen y detalle',
                                        style: AppTexto.subtitulo),
                                    Text(
                                      _resumenAuxiliares(
                                          tituloHeroe: titulo,
                                          // G41 (C1): el mismo
                                          // descuento que la línea
                                          // de última sync — este
                                          // subtítulo también dice
                                          // «N por subir» y tampoco
                                          // puede contar las ya
                                          // enviadas.
                                          totalPendiente: totalPendiente -
                                              (_esDueno ? enLimbo : 0),
                                          // 1.39 (GD-03): las
                                          // bloqueadas que se
                                          // quedan dentro se
                                          // nombran fuera.
                                          // 1.54 (P-03): las
                                          // bloqueadas ya no
                                          // viven dentro del
                                          // pliegue (están en
                                          // «Requiere
                                          // atención»).
                                          bloqueadasDentro: 0,
                                      style: AppTexto.minuscula.copyWith(
                                          color: AppColores.textoSecundario(
                                              context)),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(
                                  _auxAbierto
                                      ? Icons.expand_less_rounded
                                      : Icons.expand_more_rounded,
                                  color: AppColores.textoSecundario(context)),
                            ],
                          ),
                        ),
                      ),
                      ClipRect(
                        child: Align(
                          key: const ValueKey('sl8-auxiliares'),
                          alignment: Alignment.topCenter,
                          heightFactor: _auxAbierto ? 1.0 : 0.0,
                          // 1.49 (A10-03·e): con el pliegue
                          // cerrado el contenido NO se
                          // construye (antes se construía
                          // entero — tarjetas, bloqueadas,
                          // listas — y quedaba recortado a
                          // altura 0 por el Align). Cerrado
                          // pinta exactamente lo mismo: nada,
                          // a altura 0.
                          child: _auxAbierto
                              ? Padding(
                            padding: const EdgeInsets.fromLTRB(
                                AppEspacio.lg, 0, AppEspacio.lg, AppEspacio.lg),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                // 1.37 (CAMPO-G4): fuera las tarjetas de
                                // estadísticas «Bajados/Subidos · Total: …» —
                                // conteos de diagnóstico en jerga («Total:
                                // 1286» no dice 1286 qué) que además se
                                // contradecían con el resto de la pantalla.
                                // No se reponen en ninguna zona nueva; el
                                // estado se dice una sola vez y en comprensible
                                // (la línea «Última sincronización: …» bajo el
                                // botón de sincronizar, textoLineaUltimaSync).
                                // v1.12.0 (E1): la cola en sencillo — cuántas, de qué
                                // y desde cuándo (totales reales, no solo la lista
                                // visible que tiene límite). Sin operaciones, lo dice.
                                _tarjetaColaEnSencillo(),
                                // 1.39 (GD-03): la tarjeta de bajada (Yunque B,
                                // YB-SYNC-01/02) y la banda del error de corrida
                                // salieron de este pliegue al primer nivel, bajo
                                // el botón de sincronizar: aquí dentro eran
                                // invisibles con el pliegue cerrado.
                                // 1.54 (P-03): el bloque de
                                // bloqueadas salió de este pliegue
                                // a la sección «Requiere atención».
                                // 1.39 (GD-07): fuera la tarjeta de
                                // comprobantes en error de este pliegue:
                                // duplicaba las filas de «Qué falló».
                                // 1.39 (GD-08): y fuera el espaciador que la
                                // seguía, ya sin bloque al que separar: eran
                                // 16 px muertos al pie del pliegue.
                              ],
                            ),
                          )
                              : const SizedBox.shrink(),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            // 1.32 (O2F2S, Pieza 2): puerta al Centro de
            // Sincronización (historial de corridas, cobertura
            // por tabla y avisos de vigilancia, desde el
            // diario M1). La píldora del Mostrador sigue
            // abriendo ESTA pantalla; el Centro cuelga de aquí.
            // 1.38 (DES-BU-04): la puerta al Centro pesa lo
            // que pesa lo que hay que mirar: con avisos de
            // la vigilancia o un estado que no es «ok» va
            // como tarjeta-puerta de la casa; en limpio
            // (todo al día y sin avisos) se degrada a fila
            // simple sin tarjeta, y la lista de trabajo
            // sube. El destino y los textos no cambian.
            // F2F-18 (110-16): la puerta al Centro vive en UN solo
            // contenedor (Tarjeta) haya avisos o no, y va DESPUÉS
            // de la lista de trabajo (110-01): lo accionable
            // («Qué falló» y recientes) queda junto al héroe y a
            // los botones, no tras la navegación.
            Tarjeta(
              onTap: () => Navigator.of(context)
                  .push(RutaIron(builder: (_) => const CentroSyncScreen())),
              child: _filaPuertaCentro(context),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }

  /// v1.3.4: abre el detalle ampliable de las ops del último push.
  /// 1.32 (O2F2S, M1): la puerta es el DIARIO (la última
  /// corrida con ops); la meta jubilada queda como respaldo
  /// para instalaciones que aún no han corrido con el diario.
  // 1.37 (CAMPO-G4): _tarjetaStat y los abridores del
  // detalle de Bajados/Subidos salen con sus tarjetas: eran
  // las únicas puertas a esos conteos de diagnóstico. La
  // clase DetalleSyncScreen queda en el archivo (la usan
  // sus tests directos) pero ya no cuelga de esta pantalla.

  /// Chip de estado para operaciones (v1.0.9.1).
  /// v1.3.4: delega en la funcion top-level [chipEstadoOp].
  Widget _estadoChip(String estado) => chipEstadoOp(estado);
}

/// v1.3.4: tipo de detalle ampliable de sincronización.
enum TipoDetalleSync { subidos, bajados }

/// Etiquetas de negocio por tabla espejo (veredicto Argón A1).
const Map<String, String> kEtiquetasTablaSync = {
  'clientes': 'Clientes actualizados/creados',
  'pagos': 'Pagos de mensualidad',
  'pagos_diarios': 'Pagos diarios',
  'ventas_suplementos': 'Ventas de suplementos',
  'suplementos': 'Inventario de suplementos',
  'categorias_suplemento': 'Categorías de suplementos',
  // F2F-18 (110-18): 'turnos' y 'turnos_cierre' no comparten
  // etiqueta: una son los turnos y otra sus cierres.
  'turnos': 'Turnos',
  'turnos_cierre': 'Cierres de turno',
  'incidencias': 'Incidencias operativas',
  'liquidaciones_caja': 'Liquidaciones de caja',
  // 1.20 (FIN-21/22 de Argón): tablas nuevas de la versión.
  'suplemento_ajustes': 'Ajustes de stock de suplementos',
  'diferencias_caja': 'Diferencias de caja',
  'nomina_liquidada_snapshot': 'Fotos de nómina liquidada',
  'nomina_confirmaciones': 'Confirmaciones de nómina',
  // 1.21: candado de acceso.
  'acceso_bloqueos': 'Candado de acceso',
};

/// v1.3.4: detalle ampliable de un ciclo de sincronización.
/// Muestra qué se subió en el último push (con estado y motivos de
/// rechazo) o qué se bajó en el último pull (por tabla espejo).
class DetalleSyncScreen extends StatefulWidget {
  final TipoDetalleSync tipo;
  const DetalleSyncScreen({super.key, required this.tipo});

  @override
  State<DetalleSyncScreen> createState() => _DetalleSyncScreenState();
}

class _DetalleSyncScreenState extends State<DetalleSyncScreen> {
  bool _cargando = true;
  // Subidos.
  List<Map<String, dynamic>> _ops = [];
  Map<String, List<String>> _detallesPorOp = {};
  String? _pushTs;
  String? _pushDetalleTs;
  // Bajados.
  Map<String, int> _detallePull = {};
  String? _detalleTs;
  String? _pullTs;
  // 1.32 (O2F2S, M1): fuente primaria = el diario de
  // corridas; las metas de arriba quedan como respaldo para
  // instalaciones que aún no han corrido con el diario.
  List<CorridaOpSync>? _opsDiario;
  List<CorridaTablaSync>? _tablasDiario;
  String? _corridaDiarioTxt;
  // (1.36 H-B4 136-933) fallo de carga del detalle: error
  // con reintento, no el respaldo mudo.
  bool _falloCarga = false;

  Future<void> _recargar() async {
    setState(() {
      _cargando = true;
      _falloCarga = false;
    });
    try {
      if (widget.tipo == TipoDetalleSync.subidos) {
        await _cargarSubidos();
      } else {
        await _cargarBajados();
      }
    } catch (e) {
      AppLog.error('cola', 'detalle_sync_carga_fallo', d: '$e');
      if (mounted) {
        setState(() {
          _cargando = false;
          _falloCarga = true;
        });
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _recargar();
  }

  /// Cabecera de la corrida del diario (hora Habana).
  String _txtCorrida(CorridaSync c) {
    final h = aHabana(c.inicio);
    String p(int n) => n.toString().padLeft(2, '0');
    // 1.36 H-C2 (136-921): el detalle de «última
    // corrida» dice su desenlace cuando no fue completa
    // — una cortada no se presenta como una normal.
    final desenlace = switch (c.estado) {
      EstadoCorrida.cortada => ' · interrumpida',
      EstadoCorrida.parcial => ' · parcial',
      EstadoCorrida.fallida => ' · fallida',
      _ => '',
    };
    return 'Corrida de ${p(h.hour)}:${p(h.minute)} '
        'del ${p(h.day)}/${p(h.month)}$desenlace';
  }

  Future<void> _cargarSubidos() async {
    // 1.32 (O2F2S, M1): diario primero.
    try {
      final corrida = await DiarioSync.instance.ultimaCorridaConOps();
      if (corrida != null) {
        final opsD = await DiarioSync.instance.opsDe(corrida.id);
        if (opsD.isNotEmpty) {
          if (!mounted) return;
          setState(() {
            _opsDiario = opsD;
            _corridaDiarioTxt = _txtCorrida(corrida);
            // P-GES-15 (B02-P19): la fuente que no manda
            // se limpia — sin esto, una recarga posterior
            // que cayera al respaldo pintaba el diario
            // VIEJO de la carga anterior.
            _ops = [];
            _detallesPorOp = {};
            _cargando = false;
          });
          return;
        }
      }
    } catch (_) {}
    final uuids = parsearUuidsPush(
        await LocalDb.instance.getMeta('ultimo_push_op_uuids'));
    final ts = await LocalDb.instance.getMeta('ultimo_push_ts');
    final detalleTs = await LocalDb.instance.getMeta('ultimo_push_detalle_ts');
    final ops = await LocalDb.instance.opsPorUuids(uuids);
    // D-17 (1.21): los detalles se resuelven en paralelo, no
    // en serie op a op (las latencias se sumaban).
    final detallesListas = await Future.wait([
      for (final op in ops) detallesDeOp(op),
    ]);
    final detalles = <String, List<String>>{
      for (var i = 0; i < ops.length; i++)
        '${ops[i]['op_uuid']}': detallesListas[i],
    };
    if (!mounted) return;
    setState(() {
      _ops = ops;
      _detallesPorOp = detalles;
      _pushTs = ts;
      _pushDetalleTs = detalleTs;
      // P-GES-15 (B02-P19): fuera el diario de la carga
      // anterior — esta recarga manda el respaldo.
      _opsDiario = null;
      _cargando = false;
    });
  }

  Future<void> _cargarBajados() async {
    // 1.32 (O2F2S, M1): diario primero.
    try {
      final corrida = await DiarioSync.instance.ultimaCorridaConTablas();
      if (corrida != null) {
        final tablasD = await DiarioSync.instance.tablasDe(corrida.id);
        if (tablasD.isNotEmpty) {
          if (!mounted) return;
          setState(() {
            _tablasDiario = tablasD;
            _corridaDiarioTxt = _txtCorrida(corrida);
            _detallePull = {};
            _cargando = false;
          });
          return;
        }
      }
    } catch (_) {}
    final detalle = parsearDetallePull(
        await LocalDb.instance.getMeta('ultimo_pull_detalle'));
    final detalleTs = await LocalDb.instance.getMeta('ultimo_pull_detalle_ts');
    final pullTs = await LocalDb.instance.getMeta('ultimo_pull_ts');
    if (!mounted) return;
    setState(() {
      _detallePull = detalle;
      _detalleTs = detalleTs;
      _pullTs = pullTs;
      // P-GES-15 (B02-P19): fuera el diario viejo.
      _tablasDiario = null;
      _cargando = false;
    });
  }

  /// dd/MM HH:mm, '—' si no hay fecha.
  /// Yunque B (YB-CLI-02): los sellos se guardan con
  /// isoHabana (offset explícito) y parseFecha los devuelve
  /// como instante UTC: imprimirlos crudos enseñaba la hora
  /// UTC (4–5 h por delante). Se delega en horaCortaHabana,
  /// la conversión canónica de esta misma pantalla.
  String _fmtHora(String? iso) => horaCortaHabana(parseFecha(iso));

  /// HH:mm, '—' si no hay fecha.
  /// Yunque B (YB-CLI-02): misma conversión a La Habana.
  String _fmtHoraCorta(String? iso) {
    // A10-11·e: delega en horaCortaHabana (dd/MM HH:mm) y
    // se queda con su HH:mm — antes reimplementaba la
    // conversión a La Habana a mano.
    final s = horaCortaHabana(parseFecha(iso));
    return s == '—' ? s : s.substring(6);
  }

  /// Banner «sin cambios en el último chequeo» compartido
  /// (A10-11·e): Subidos y Bajados pintaban la misma
  /// carcasa con solo la primera frase distinta.
  Widget _bannerLoteAnterior({
    required String frase,
    required String? tsChequeo,
    required String? tsDetalle,
  }) {
    return Container(
      margin: const EdgeInsets.only(
          bottom: AppEspacio.md, top: AppEspacio.sm),
      padding: const EdgeInsets.all(AppEspacio.md),
      decoration: BoxDecoration(
        color: AppColores.info.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadio.md),
        border:
            Border.all(color: AppColores.info.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          const Icon(Icons.info_rounded,
              size: 20, color: AppColores.info),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '$frase (${_fmtHoraCorta(tsChequeo)}). Mostrando datos '
              'del lote anterior (${_fmtHoraCorta(tsDetalle)}).',
              style: AppTexto.minuscula,
            ),
          ),
        ],
      ),
    );
  }

  /// Motivo de rechazo legible para una op rechazada.
  String _motivoOp(Map<String, dynamic> op) {
    dynamic res;
    try {
      res = jsonDecode('${op['resultado_servidor'] ?? ''}');
    } catch (_) {
      res = null;
    }
    final motivo = motivoRechazo(res, op['error'] as String?);
    // Yunque 1.36 exhaustivo (EA-3): el motivo pasa por el
    // mismo filtro que las demás superficies de esta pantalla
    // (explicacionOp): un texto técnico crudo jamás se pinta
    // verbatim; el motivo de negocio en español sí pasa.
    if (motivo != null && motivo.isNotEmpty) {
      return pareceTextoTecnicoCrudo(motivo)
          ? explicacionOp(estado: 'rechazada', error: motivo).motivo
          : motivo;
    }
    final err = op['error'] as String?;
    if (err != null && err.isNotEmpty) {
      return pareceTextoTecnicoCrudo(err)
          ? explicacionOp(estado: 'rechazada', error: err).motivo
          : err;
    }
    return 'Rechazada por el servidor';
  }

  /// 1.50 (B4c-09): el vacío del detalle distingue el TIPO
  /// de registro y ofrece recargar — antes las cuatro
  /// pestañas decían lo mismo y no había salida.
  Widget _placeholder({String tipo = 'registros'}) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.inbox_rounded,
              size: 48, color: AppColores.textoSecundario(context)),
          const SizedBox(height: 12),
          Text(
            'Sin $tipo en este ciclo',
            style: AppTexto.subtitulo
                .copyWith(color: AppColores.textoSecundario(context)),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            key: const ValueKey('detalle-sync-vacio-recargar'),
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('Recargar'),
            onPressed: _recargar,
          ),
        ],
      ),
    );
  }

  Widget _buildSubidos() {
    if (_ops.isEmpty) return _placeholder(tipo: 'operaciones subidas');
    // v1.3.5 (Argón ajuste 1): si el último chequeo no envió nada,
    // se muestra el lote anterior con nota informativa.
    final pushTs = _pushTs ?? '';
    final detTs = _pushDetalleTs ?? '';
    final mostrarBanner =
        pushTs.isNotEmpty && detTs.isNotEmpty && pushTs != detTs;
    // 1.34 Campo 2 (P-6): builder — antes la pestaña
    // construía TODAS las tarjetas de golpe (ListView con
    // children y spread del lote entero).
    return ListView.builder(
      padding: const EdgeInsets.all(AppEspacio.lg),
      itemCount: 2 + _ops.length,
      itemBuilder: (ctx, i) {
        if (i == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: AppEspacio.xs),
            child: Text(
              'Lote de ${_fmtHora(_pushDetalleTs ?? _pushTs)}',
              style: AppTexto.subtitulo,
            ),
          );
        }
        if (i == 1) {
          return mostrarBanner
              ? _bannerLoteAnterior(
                  frase: 'Sin envíos en el último chequeo',
                  tsChequeo: _pushTs,
                  tsDetalle: _pushDetalleTs)

              : const SizedBox(height: 12);
        }
        return _tarjetaOp(_ops[i - 2]);
      },
    );
  }

  Widget _tarjetaOp(Map<String, dynamic> op) {
    final estado = '${op['estado']}';
    final detalles = _detallesPorOp['${op['op_uuid']}'] ?? [];
    final textoDetalles =
        // F2F-18 (110-18): sin detalles se dice en llano, nunca el UUID.
        detalles.isEmpty ? 'Operación sin detalle' : detalles.join(' · ');
    return Card(
      // 1.50 (B4c-10): la tarjeta del detalle va con la
      // forma de la casa (elevation 0 + radio 20), como el
      // resto de tarjetas de la app.
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: AppColores.borde(context)),
      ),
      margin: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: ListTile(
        title: Text(tituloDeOp(op)),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(textoDetalles),
            // v1.3.5 (auditoría 2026-10-16): el motivo también se muestra
            // para necesita_revision, no solo rechazada.
            if (estado == 'rechazada' || estado == 'necesita_revision')
              Padding(
                padding: const EdgeInsets.only(top: AppEspacio.xs),
                child: Text(
                  _motivoOp(op),
                  style: AppTexto.minuscula.copyWith(
                      color: estado == 'rechazada'
                          ? AppColores.error
                          : AppColores.alerta),
                ),
              ),
          ],
        ),
        trailing: chipEstadoOp(estado),
      ),
    );
  }

  Widget _buildBajados() {
    final entradas = _detallePull.entries.toList();
    if (entradas.isEmpty) return _placeholder(tipo: 'registros bajados');
    // A10-24·e: la cabecera sale de cabeceraLoteBajados
    // (hora de La Habana), no del parseo UTC crudo.
    final cabecera = cabeceraLoteBajados(_detalleTs);
    final pullTs = _pullTs ?? '';
    final detTs = _detalleTs ?? '';
    final mostrarBanner =
        pullTs.isNotEmpty && detTs.isNotEmpty && pullTs != detTs;
    // P-6: builder, como _buildSubidos.
    return ListView.builder(
      padding: const EdgeInsets.all(AppEspacio.lg),
      itemCount: 2 + entradas.length,
      itemBuilder: (ctx, i) {
        if (i == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: AppEspacio.xs),
            child: Text(cabecera, style: AppTexto.subtitulo),
          );
        }
        if (i == 1) {
          return mostrarBanner
              ? _bannerLoteAnterior(
                  frase: 'Sin cambios en el último chequeo',
                  tsChequeo: _pullTs,
                  tsDetalle: _detalleTs)

              : const SizedBox(height: 12);
        }
        final e = entradas[i - 2];
        return Card(
          // 1.50 (B4c-10): forma única de la casa en las
          // tarjetas del detalle (elevation 0 + radio 20).
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: AppColores.borde(ctx)),
          ),
          margin: const EdgeInsets.only(bottom: AppEspacio.sm),
          child: ListTile(
            leading: const Icon(Icons.download_rounded, color: AppColores.info),
            // F2F-19 (111-04): nombre amigable siempre, como en la
            // variante de diario — nunca la clave cruda de la tabla.
            title: Text(kEtiquetasTablaSync[e.key] ??
                SyncEngine.nombreAmigableTabla(e.key)),
            // F2F-19 (111-05): la cifra lleva su etiqueta («recibidas»).
            // 1.50 (B4c-10): columna de cifra FIJA y
            // tabular, igual en las dos gramáticas de fila.
            trailing: SizedBox(
              width: 120,
              child: Text(
                '${e.value} ${e.value == 1 ? 'recibida' : 'recibidas'}',
                textAlign: TextAlign.right,
                style: AppTexto.subtitulo.copyWith(
                  color: AppColores.info,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// 1.32 (O2F2S, M1): Subidos desde el DIARIO — las ops de
  /// la última corrida con ops, con su desenlace y motivo.
  Widget _buildSubidosDiario() {
    final ops = _opsDiario!;
    if (ops.isEmpty) return _placeholder(tipo: 'operaciones subidas');
    String estadoChip(String resultado) => switch (resultado) {
          'aplicada' => 'aplicada',
          'rechazada' => 'rechazada',
          'revision' => 'necesita_revision',
          'error' => 'error',
          _ => 'pendiente',
        };
    // P-6: builder, como las demás pestañas del detalle.
    return ListView.builder(
      padding: const EdgeInsets.all(AppEspacio.lg),
      itemCount: 1 + ops.length,
      itemBuilder: (ctx, i) {
        if (i == 0) {
          // (1.36 H-B4 136-933) cabecera solo si hay texto.
          if ((_corridaDiarioTxt ?? '').isEmpty) {
            return const SizedBox.shrink();
          }
          return Padding(
            padding: const EdgeInsets.only(bottom: AppEspacio.sm),
            child: Text(_corridaDiarioTxt!, style: AppTexto.subtitulo),
          );
        }
        final op = ops[i - 1];
        return Card(
          // 1.50 (B4c-10): forma única de la casa en las
          // tarjetas del detalle (elevation 0 + radio 20).
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: AppColores.borde(ctx)),
          ),
          margin: const EdgeInsets.only(bottom: AppEspacio.sm),
          child: ListTile(
            // F2F-19 (111-15): icono de dirección (subida), como el
            // de bajada en la otra pestaña.
            leading:
                const Icon(Icons.upload_rounded, color: AppColores.info),
            title: Text(op.resumen ?? describirTipoOp(op.tipo)),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // (1.36 H-B4 136-933) el tipo no se
                // repite cuando el título ya lo dice.
                if (op.resumen != null &&
                    op.resumen != describirTipoOp(op.tipo))
                  Text(describirTipoOp(op.tipo)),
                if (op.motivo != null && op.motivo!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: AppEspacio.xs),
                    child: Text(
                      op.motivo!,
                      style: AppTexto.minuscula.copyWith(
                          // F2F-19 (111-08): rechazada y error van en
                          // color de error; la revisión, en alerta.
                          color: (op.resultado == 'rechazada' ||
                                  op.resultado == 'error')
                              ? AppColores.error
                              : AppColores.alerta),
                    ),
                  ),
              ],
            ),
            trailing: chipEstadoOp(estadoChip(op.resultado)),
          ),
        );
      },
    );
  }

  /// 1.32 (O2F2S, M1): Bajados desde el DIARIO — por tabla:
  /// nuevas (aplicadas), vistas y eliminadas (tumbas).
  Widget _buildBajadosDiario() {
    // P-GES-15 (1.48, B02-P19): las tablas de SOLO VISTAS
    // también se listan — antes el filtro las hacía
    // invisibles y la corrida parecía no haberlas tocado;
    // se cuentan como «Recibido sin cambio».
    final tablas = _tablasDiario!
        .where((t) => t.aplicadas > 0 || t.tumbas > 0 || t.recibidas > 0)
        .toList();
    if (tablas.isEmpty) return _placeholder(tipo: 'tablas bajadas');
    // 1.50 (B4c-11): las tablas recibidas SIN cambio ya no
    // ocupan una tarjeta entera cada una simulando trabajo:
    // se resumen en UNA línea al final («N tablas recibidas
    // sin cambios»); las tarjetas son solo para las que
    // trajeron novedad.
    final conCambio =
        tablas.where((t) => t.aplicadas > 0 || t.tumbas > 0).toList();
    final sinCambio = tablas.length - conCambio.length;
    // P-6: builder, como las demás pestañas del detalle.
    return ListView.builder(
      padding: const EdgeInsets.all(AppEspacio.lg),
      itemCount: 1 + conCambio.length + (sinCambio > 0 ? 1 : 0),
      itemBuilder: (ctx, i) {
        if (i == 0) {
          if ((_corridaDiarioTxt ?? '').isEmpty) {
            return const SizedBox.shrink();
          }
          return Padding(
            padding: const EdgeInsets.only(bottom: AppEspacio.sm),
            child: Text(_corridaDiarioTxt!, style: AppTexto.subtitulo),
          );
        }
        if (i == conCambio.length + 1) {
          return Padding(
            key: const ValueKey('bajados-resumen-sin-cambio'),
            padding: const EdgeInsets.only(top: AppEspacio.sm),
            child: Text(
              sinCambio == 1
                  ? '1 tabla recibida sin cambios'
                  : '$sinCambio tablas recibidas sin cambios',
              style: AppTexto.secundario,
            ),
          );
        }
        final t = conCambio[i - 1];
        return Card(
          // 1.50 (B4c-10): forma única de la casa en las
          // tarjetas del detalle (elevation 0 + radio 20).
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: AppColores.borde(ctx)),
          ),
          margin: const EdgeInsets.only(bottom: AppEspacio.sm),
          child: ListTile(
            leading: const Icon(Icons.download_rounded, color: AppColores.info),
            title: Text(kEtiquetasTablaSync[t.tabla] ??
                SyncEngine.nombreAmigableTabla(t.tabla)),
            // (1.36 H-B4 136-933) las «vistas» también
            // se cuentan (recibidas sin cambio).
            subtitle: (t.recibidas > 0 || t.tumbas > 0)
                ? Text([
                    // F2F-19 (111-06): con sujeto — recibidas del
                    // servidor y eliminadas en el servidor.
                    if (t.recibidas > 0)
                      '${t.recibidas} ${t.recibidas == 1 ? 'recibida' : 'recibidas'}',
                    if (t.tumbas > 0)
                      '${t.tumbas} ${t.tumbas == 1 ? 'eliminada en el servidor' : 'eliminadas en el servidor'}',
                  ].join(' · '))
                : null,
            // P-GES-15: sin aplicadas ni eliminadas, la
            // tabla se rotula «Recibido sin cambio» en
            // vez de un «0» que parece un fallo.
            trailing: (t.aplicadas == 0 && t.tumbas == 0)
                ? Text(
                    'Recibido sin cambio',
                    style: AppTexto.minuscula.copyWith(color: AppColores.info),
                  )
                : SizedBox(
                    // 1.50 (B4c-10): misma columna fija
                    // tabular que en _buildBajados.
                    width: 120,
                    child: Text(
                      // F2F-19 (111-05): la cifra se lee sola: «N aplicadas».
                      '${t.aplicadas} ${t.aplicadas == 1 ? 'aplicada' : 'aplicadas'}',
                      textAlign: TextAlign.right,
                      style: AppTexto.subtitulo.copyWith(
                        color: AppColores.info,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final esSubidos = widget.tipo == TipoDetalleSync.subidos;
    return Scaffold(
      appBar: appBarIron(
        esSubidos ? 'Detalle de subidos' : 'Detalle de bajados',
        acciones: [
          // (1.36 H-B4 136-933) recarga manual del detalle.
          IconButton(
            tooltip: 'Recargar',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _cargando ? null : _recargar,
          ),
        ],
      ),
      body: _cargando
          // 1.25 T114: esqueleto con la forma de la lista.
          ? const Padding(
              padding: EdgeInsets.all(AppEspacio.lg),
              child: SkeletonLista(items: 4))
          : _falloCarga
              ? EstadoError(
                  titulo: 'No se pudo cargar el detalle',
                  // F2F-19 (111-13): el error nombra el detalle,
                  // no «diario» también para las variantes sin diario.
                  detalle: 'La lectura del detalle falló en este '
                      'teléfono. Reinténtalo.',
                  onReintentar: _recargar,
                )
              : esSubidos
                  ? (_opsDiario != null
                      ? _buildSubidosDiario()
                      : _buildSubidos())
                  : (_tablasDiario != null
                      ? _buildBajadosDiario()
                      : _buildBajados()),
    );
  }
}
