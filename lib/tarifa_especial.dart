/// Tarifas especiales D6 (Bloque 2 NÚCLEO, 1.10.0, Argón AMARILLO).
///
/// Modelo (ajuste 1): 1 fila por cliente_id. El selector multi-cliente
/// de Administración es solo visual: al otorgar a N clientes se crean
/// N filas, una por cliente. Una sola fila activa por (cliente_id,
/// periodo), garantizada por el índice único parcial
/// idx_tarifa_esp_unica ... WHERE activa = 1.
///
/// Sincronización: los cambios del usuario viajan por ops
/// upsert_tarifa_especial / revoke_tarifa_especial; el puente
/// publica el espejo sync_tarifas_especiales (Fase A 2026-10-25)
/// y la app lo baja a `espejo_tarifas_especiales`, que los
/// lectores de este archivo fusionan con la tabla local (el
/// espejo gana por id). F1B-01 (1.48): la siembra histórica
/// (seed_esp_145, seed_esp_70) se RETIRÓ de localdb — las
/// tarifas de Kevin y Yennifer se revocaron el 2026-12-01 y la
/// semilla nacía con la hora de instalación, ganando por
/// actualizada_ts a la revocación. Toda fila sembrada que aún
/// viva en un teléfono queda SUBORDINADA al espejo en la
/// fusión (ver fusionarTarifasEspeciales).
library;

import 'dart:convert';

import 'package:sqflite/sqflite.dart' show Transaction;
import 'package:uuid/uuid.dart';

import 'app_log.dart';
import 'localdb.dart';
import 'tiempo.dart';

/// IDs deterministas de la siembra histórica (Argón ajuste 3),
/// RETIRADA en 1.48 (F1B-01). Las constantes quedan SOLO para
/// reconocer los restos sembrados que ya viven en teléfonos en
/// campo y subordinarlos al espejo en la fusión: ninguna
/// siembra nueva usa estos ids.
const kSeedTarifaYennifer = 'seed_esp_145';
const kSeedTarifaKevin = 'seed_esp_70';

/// ¿Es [id] una fila SEMBRADA (no otorgada por el usuario ni
/// nacida en el servidor)? Las filas sembradas no tienen op ni
/// vida propia: en la fusión nunca ganan al espejo.
bool esIdSemillaTarifa(String id) =>
    id == kSeedTarifaYennifer || id == kSeedTarifaKevin;

/// DIN2-5-14 (1.49): ¿es [id] una fila sembrada LEGACY
/// (`seed_legacy_<cliente_id>`, la siembra Q2 de la columna
/// vieja `tarifa_especial_transferencia`)? Hasta esta pieza
/// NO era «semilla» a ojos de la fusión: nacía con el sello
/// de instalación y, si la revocación bajaba después de
/// sembrar, la semilla activa ganaba por `actualizada_ts`
/// en `tarifaActivaPara` y el descuento de una especial ya
/// revocada se seguía cobrando, cobro a cobro. Es la misma
/// familia que F1B-01 cerró para `seed_esp_*`.
bool esIdSemillaLegacyTarifa(String id) => id.startsWith('seed_legacy_');

/// Toda fila sembrada (histórica o legacy): en la fusión
/// nunca gana por sello a la fila del espejo con su mismo id.
bool esIdSemillaTarifaAmplia(String id) =>
    esIdSemillaTarifa(id) || esIdSemillaLegacyTarifa(id);

/// Compara dos marcas `actualizada_ts` por INSTANTE (auditoría
/// 1.21 B-14): los ISO locales llevan offset Habana y los del
/// espejo pueden venir en UTC; compararlos como texto invierte
/// el orden real en la franja del offset. Si alguno no parsea,
/// se cae a la comparación de texto.
int cmpTsTarifa(dynamic a, dynamic b) {
  final pa = DateTime.tryParse('${a ?? ''}');
  final pb = DateTime.tryParse('${b ?? ''}');
  if (pa != null && pb != null) return pa.compareTo(pb);
  return '${a ?? ''}'.compareTo('${b ?? ''}');
}

/// PURO (testeable sin BD): fusiona la tabla local de tarifas con
/// el espejo bajado (D6, Fase A 2026-10-25). El espejo gana por id
/// SALVO que la fila local sea más reciente: lo otorgado/revocado
/// en otro teléfono aparece aquí, pero un cambio local aún sin
/// subir (p. ej. una revocación offline) no lo pisa el espejo
/// viejo. Corrección del panel 1.10: antes el espejo ganaba
/// siempre y una revocación offline volvía a aparecer activa
/// hasta que la op subiera y el espejo corregido bajara. La
/// comparación va por instante (cmpTsTarifa, B-14); el espejo
/// sin ts ('') se trata como el más viejo, lo cual es
/// seguro porque las filas locales solo son propias o semillas
/// (los ids son UUID salvo las semillas idénticas).
/// Las filas inactivas del espejo SE conservan (no como en
/// recordatorios): una tarifa revocada debe seguir contando como
/// «algún registro» para que la siembra legacy no resucite. El
/// historial del espejo llega como lista JSON y se normaliza a
/// texto JSON, como lo guarda la tabla local.
///
/// F1B-01 (1.48) — SUBORDINACIÓN DE LAS SEMBRADAS: una fila
/// local sembrada (esIdSemillaTarifa) NUNCA gana por
/// actualizada_ts: si el espejo trae su id, manda el espejo
/// aunque su sello sea más viejo (la semilla nacía con la hora
/// de instalación y pisaba la revocación del servidor); y si el
/// espejo ya bajó (no vacío) y NO trae ninguna fila para ese
/// cliente, la sembrada se descarta de la fusión — el conjunto
/// del servidor es la verdad completa de las tarifas y ese
/// cliente no tiene ninguna (así se neutraliza el resto
/// sembrado en el primer pull, sin tocar la fila física). Con
/// el espejo aún vacío (ningún pull todavía) la sembrada se
/// conserva: no hay evidencia del servidor contra la que
/// subordinarla. Las filas NO sembradas no cambian de regla, y
/// una tarifa vigente en el espejo siempre sobrevive.
/// 1.49 (A5a-15): la FILA de tarifa especial (el mismo conjunto
/// de campos, en el mismo orden) se construía a mano en la
/// fusión del espejo, en el otorgar (copia inactivada y fila
/// nueva) y en el revocar desde el espejo. Un solo constructor:
/// cada llamador sigue calculando SUS valores con SUS
/// expresiones (conversiones, activa, historial y sellos
/// difieren por sitio y se pasan ya calculados); lo que se
/// unifica es el conjunto de campos, para que una clave nueva
/// no se olvide en un sitio.
Map<String, dynamic> filaTarifaEspecial({
  required String id,
  required int? clienteId,
  required String nombre,
  required double? montoEfectivo,
  required double? montoTransferencia,
  required String periodo,
  required Object? vigenteDesde,
  required Object? vigenteHasta,
  required String motivo,
  required Object? otorgadoPor,
  required int activa,
  required Object? historial,
  required String creadaTs,
  required String actualizadaTs,
}) {
  return <String, dynamic>{
    'id': id,
    'cliente_id': clienteId,
    'nombre': nombre,
    'monto_efectivo': montoEfectivo,
    'monto_transferencia': montoTransferencia,
    'periodo': periodo,
    'vigente_desde': vigenteDesde,
    'vigente_hasta': vigenteHasta,
    'motivo': motivo,
    'otorgado_por': otorgadoPor,
    'activa': activa,
    'historial': historial,
    'creada_ts': creadaTs,
    'actualizada_ts': actualizadaTs,
  };
}

List<Map<String, dynamic>> fusionarTarifasEspeciales(
    List<Map<String, dynamic>> locales,
    List<Map<String, dynamic>> espejo) {
  final porId = <String, Map<String, dynamic>>{};
  for (final l in locales) {
    porId['${l['id']}'] = Map<String, dynamic>.from(l);
  }
  for (final e in espejo) {
    final id = '${e['id'] ?? ''}';
    if (id.isEmpty) continue;
    final local = porId[id];
    if (local != null &&
        !esIdSemillaTarifaAmplia(id) &&
        cmpTsTarifa(local['actualizada_ts'], e['actualizada_ts']) > 0) {
      continue;
    }
    final hist = e['historial'];
    porId[id] = filaTarifaEspecial(
      id: id,
      clienteId: (e['cliente_id'] as num?)?.toInt(),
      nombre: '${e['nombre'] ?? ''}',
      montoEfectivo: (e['monto_efectivo'] as num?)?.toDouble(),
      montoTransferencia:
          (e['monto_transferencia'] as num?)?.toDouble(),
      periodo: '${e['periodo'] ?? 'mensual'}',
      vigenteDesde: e['vigente_desde'],
      vigenteHasta: e['vigente_hasta'],
      motivo: '${e['motivo'] ?? ''}',
      otorgadoPor: e['otorgado_por'],
      activa: e['activa'] == true || e['activa'] == 1
          ? 1
          : (e['activa'] is num ? (e['activa'] as num).toInt() : 0),
      historial: hist is String
          ? hist
          : (hist is List ? jsonEncode(hist) : '[]'),
      creadaTs: '${e['creada_ts'] ?? ''}',
      actualizadaTs: '${e['actualizada_ts'] ?? ''}',
    );
  }
  // F1B-01: descarte de la sembrada sin respaldo en el espejo.
  // Solo con espejo no vacío (ya hubo pull): si el servidor no
  // trae NINGUNA fila para el cliente de la sembrada, esa tarifa
  // no existe en el servidor (retirada) y la sembrada sale de la
  // fusión. Si el espejo SÍ trae una fila para ese cliente (la
  // misma u otra vigente), la sembrada también sale: manda la
  // del espejo, que ya está en porId con su propio id.
  if (espejo.isNotEmpty) {
    final idsEspejo = <String>{
      for (final e in espejo) '${e['id'] ?? ''}',
    };
    porId.removeWhere((id, fila) =>
        esIdSemillaTarifa(id) && !idsEspejo.contains(id));
    // DIN2-5-14: la semilla LEGACY se descarta con un
    // criterio más fino que la histórica — la fila canónica
    // `seed_legacy_<id>` nace TAMBIÉN en el servidor y baja
    // por el espejo con el mismo id, así que un pull de
    // tarifas de OTROS clientes no debe borrarla (su fila
    // del servidor puede no haber bajado aún). Solo sale
    // cuando el espejo ya habló de SU cliente: trae una
    // fila para ese cliente_id (la misma canónica —que ya
    // manda en porId—, una revocación o una especial nueva)
    // y la sembrada local no es esa fila.
    final clientesEspejo = <int>{
      for (final e in espejo)
        if ((e['cliente_id'] as num?) != null)
          (e['cliente_id'] as num).toInt(),
    };
    porId.removeWhere((id, fila) =>
        esIdSemillaLegacyTarifa(id) &&
        !idsEspejo.contains(id) &&
        clientesEspejo
            .contains((fila['cliente_id'] as num?)?.toInt() ?? -1));
  }
  return porId.values.toList();
}

/// PURO (testeable sin BD): aplica las ops pendientes de tarifas
/// SOBRE la fusión local+espejo. La op en cola tapa a la fusión
/// de SU momento: un upsert pendiente impone sus valores y un
/// revoke pendiente inactiva la fila. Al subir la op, el espejo
/// corregido baja y el overlay deja de ser necesario (la op ya
/// no está pendiente). Mismo patrón que los bonos («la op
/// pendiente lo tapa»).
///
/// DIN2-5-12 (1.49): con GUARDA DE FRESCURA — si la fila
/// fusionada trae un `actualizada_ts` POSTERIOR a la creación
/// de la op (`creada_ts`), esa fila ya no es «el espejo viejo»:
/// es un cambio MÁS NUEVO aplicado en el servidor (p. ej. el
/// dueño subió la especial en otro teléfono y sincronizó) y la
/// op pendiente es la vieja. Imponerla tapaba el espejo nuevo
/// y este teléfono seguía cobrando el importe viejo hasta que
/// alguien detectara el conflicto. La op sin `creada_ts`
/// utilizable conserva el comportamiento anterior (no hay con
/// qué comparar). La pata de servidor (si la op vieja pisa al
/// aplicarse) queda fuera de este árbol.
List<Map<String, dynamic>> aplicarOpsPendientesTarifas(
    List<Map<String, dynamic>> fusionadas,
    List<Map<String, dynamic>> ops) {
  final porId = <String, Map<String, dynamic>>{
    for (final f in fusionadas)
      '${f['id']}': Map<String, dynamic>.from(f),
  };
  const camposUpsert = [
    'cliente_id',
    'nombre',
    'monto_efectivo',
    'monto_transferencia',
    'periodo',
    'vigente_desde',
    'vigente_hasta',
    'motivo',
    'otorgado_por',
    'activa',
  ];
  for (final op in ops) {
    final tipo = '${op['tipo']}';
    if (tipo != 'upsert_tarifa_especial' &&
        tipo != 'revoke_tarifa_especial') {
      continue;
    }
    Map<String, dynamic>? p;
    try {
      final raw = op['payload'];
      p = raw is String
          ? Map<String, dynamic>.from(
              jsonDecode(raw) as Map<String, dynamic>)
          : Map<String, dynamic>.from(raw as Map);
    } catch (e) {
      // DIN2-5-16: la op de tarifa ilegible se salta, pero
      // ya no en silencio: si era una revocación, la foto
      // cobra la especial revocada y la bitácora es la
      // única forma de enterarse.
      AppLog.error('tarifas', 'op_tarifa_ilegible',
          d: 'tipo=$tipo detalle=$e');
      continue;
    }
    final id = '${p['id'] ?? ''}';
    if (id.isEmpty) continue;
    // DIN2-5-12: guarda de frescura — la fila fusionada más
    // nueva que la op manda; la op vieja no la tapa.
    final filaPrevia = porId[id];
    final tsOp = '${op['creada_ts'] ?? ''}';
    if (filaPrevia != null &&
        tsOp.isNotEmpty &&
        cmpTsTarifa(filaPrevia['actualizada_ts'], tsOp) > 0) {
      continue;
    }
    if (tipo == 'revoke_tarifa_especial') {
      final f = porId[id];
      if (f != null) f['activa'] = 0;
      continue;
    }
    final f = porId[id];
    if (f != null) {
      // 1.14 (Fix 4, corrección): otorgar una tarifa nueva
      // desactiva la previa con una escritura local DIRECTA, sin
      // encolar revoke (el servidor la inactiva al aplicar el
      // upsert nuevo). Un upsert pendiente VIEJO de esa fila no
      // debe resucitarla: con dos otorgamientos seguidos, el
      // primero seguía en cola y volvía activa a la tarifa vieja,
      // con lo que tarifaActivaPara devolvía la equivocada
      // (bloque2_test en rojo). El estado activa lo mandan las
      // escrituras locales y los revoke; el overlay solo refresca
      // valores. Si el espejo trae una desactivación más reciente
      // que la op pendiente, se muestra el espejo hasta subir.
      final estabaInactiva = ((f['activa'] as num?)?.toInt() ?? 0) == 0;
      for (final k in camposUpsert) {
        if (k == 'activa' && estabaInactiva) continue;
        if (p.containsKey(k)) f[k] = p[k];
      }
    } else {
      // Sin fila local (otorgar la escribe en la misma transacción
      // que la op, así que no debería pasar; si la fila se perdió,
      // el payload la reconstruye en vez de perder el cambio).
      porId[id] = {
        'id': id,
        for (final k in camposUpsert) k: p[k],
      };
    }
  }
  return porId.values.toList();
}

/// Tabla local + espejo fusionados, con el overlay de ops
/// pendientes encima (1.14, Fix 4). Si el espejo aún no existe
/// (BD de test mínima), se lee solo lo local.
Future<List<Map<String, dynamic>>> _todasFusionadas(
    {bool estricto = false}) async {
  final db = await LocalDb.instance.db;
  final locales = await db.query('tarifa_especial');
  List<Map<String, dynamic>> espejo = const [];
  try {
    espejo = await LocalDb.instance.allMirror('espejo_tarifas_especiales');
  } catch (e) {
    // DIN2-5-16: espejo ilegible también deja rastro (la
    // foto sale solo con lo local, como antes).
    AppLog.error('tarifas', 'espejo_ilegible', d: '$e');
    // 1.50 A5a-23: en modo ESTRICTO la fusión no verificada
    // no se devuelve como si lo estuviera: el cobro
    // (pagoDialogo) bloquea con aviso en vez de cobrar la
    // tarifa estándar a quien tiene especial (caso Kevin).
    if (estricto) rethrow;
  }
  final fusionadas = fusionarTarifasEspeciales(
      locales.map((r) => Map<String, dynamic>.from(r)).toList(), espejo);
  try {
    return aplicarOpsPendientesTarifas(
        fusionadas, await LocalDb.instance.pendingOps());
  } catch (e) {
    // DIN2-5-16 (1.49): el overlay ilegible ya no cae en
    // silencio — una revocación pendiente que no se aplica
    // a la foto cambia el precio cobrado y nadie se
    // enteraba. La fusión sin overlay se sigue devolviendo
    // (mismo comportamiento), pero queda en bitácora.
    AppLog.error('tarifas', 'overlay_ops_ilegible', d: '$e');
    if (estricto) rethrow;
    return fusionadas;
  }
}

/// Todas las filas de un cliente (activas primero, luego por
/// actualización descendente). Incluye inactivas: CUALQUIER
/// registro, activo o no, cuenta como «tiene tarifa» (ajuste 3;
/// la siembra legacy de Q2 usa la misma guarda).
Future<List<Map<String, dynamic>>> tarifasDeCliente(int clienteId,
    {bool estricto = false}) async {
  final todas = await _todasFusionadas(estricto: estricto);
  final filas = [
    for (final f in todas)
      if ((f['cliente_id'] as num?)?.toInt() == clienteId) f,
  ];
  filas.sort((a, b) {
    final aa = (a['activa'] as num?)?.toInt() ?? 0;
    final bb = (b['activa'] as num?)?.toInt() ?? 0;
    if (aa != bb) return bb.compareTo(aa);
    return cmpTsTarifa(b['actualizada_ts'], a['actualizada_ts']);
  });
  return filas;
}

/// ¿Existe ALGÚN registro (activo o inactivo) para el cliente?
/// Si es true, la siembra legacy (Q2) no crea su fila: cualquier
/// registro manda sobre la columna vieja (ajuste 3: si no,
/// revocar sería imposible).
/// 1.50 A5a-36: predicado ANTI-SIEMBRA (nombre explícito):
/// mira la tabla FÍSICA y el ESPEJO por campo, SIN pasar por
/// la fusión — incluye las filas sembradas, porque su único
/// trabajo es impedir que la siembra Q2 vuelva a sembrar a
/// quien ya tiene cualquier registro. NO unificar con el
/// predicado VISIBLE ([tieneTarifaVisibleFusionada]): son
/// dos preguntas distintas y mezclarlas resucitaría
/// semillas o escondería registros solo-en-espejo.
Future<bool> tieneRegistroTarifaAntiSiembra(int clienteId) async {
  final db = await LocalDb.instance.db;
  final rows = await db.query('tarifa_especial',
      columns: ['id'],
      where: 'cliente_id=?',
      whereArgs: [clienteId],
      limit: 1);
  if (rows.isNotEmpty) return true;
  // Fase A (D6): el registro puede vivir solo en el espejo (lo
  // otorgaron en otro teléfono y aún no hay fila local).
  // M1 (cola 1.20): filtro en SQL (mirrorPorCampo) en vez de
  // decodificar el espejo entero en Dart para un any().
  try {
    final espejo = await LocalDb.instance.mirrorPorCampo(
        'espejo_tarifas_especiales', 'cliente_id', clienteId);
    return espejo.isNotEmpty;
  } catch (_) {
    return false;
  }
}

/// Nombre histórico de [tieneRegistroTarifaAntiSiembra]
/// (la siembra Q2 y la ficha lo llaman así): delega, sin
/// criterio propio — 1.50 A5a-36.
Future<bool> tieneAlgunRegistroTarifa(int clienteId) =>
    tieneRegistroTarifaAntiSiembra(clienteId);

/// 1.50 A5a-36: predicado VISIBLE (nombre explícito): lo que
/// la fusión local+espejo+overlay deja ver para el cliente,
/// con las semillas SUBORDINADAS al espejo. Es la pregunta
/// «¿tiene tarifa a efectos de cobrar/mostrar?», distinta
/// de la anti-siembra de arriba.
Future<bool> tieneTarifaVisibleFusionada(int clienteId) async {
  final todas = await _todasFusionadas();
  return todas.any(
      (f) => (f['cliente_id'] as num?)?.toInt() == clienteId);
}

/// Q2 (Argón precios, 1.20): siembra local de las tarifas
/// legacy, espejo de la del servidor (sync.py,
/// _ensure_tarifas_especiales). Cada cliente del espejo con
/// tarifa_especial_transferencia > 0 y SIN ningún registro
/// (local, espejo u op pendiente) recibe su fila determinista
/// seed_legacy_<id>: mensual, solo transferencia, sin fechas.
/// Sin op de sync: la fila canónica nace en gym.db y baja por
/// el espejo a todos los teléfonos; esta siembra cubre al
/// teléfono que actualiza la app y cobra antes del primer
/// pull que la traiga. Idempotente (INSERT OR IGNORE + la
/// guarda de «sin ningún registro»): correrla dos veces no
/// duplica ni resucita una seed revocada. Nunca lanza:
/// devuelve cuántas filas sembró (0 si algo falla).
Future<int> sembrarTarifasLegacy() async {
  try {
    final clientes = await LocalDb.instance.allMirror('clientes');
    if (clientes.isEmpty) return 0;
    final fusionadas = await _todasFusionadas();
    final conRegistro = <int>{
      for (final f in fusionadas)
        if (f['cliente_id'] is num) (f['cliente_id'] as num).toInt(),
    };
    final ts = isoHabana(ahoraHabana());
    var sembradas = 0;
    var fallos = 0;
    final db = await LocalDb.instance.db;
    await db.transaction((txn) async {
      for (final c in clientes) {
        // Auditoría 1.21 B-07: catch POR CLIENTE — antes un solo
        // catch global abortaba la siembra de todos en silencio
        // y un legacy (tipo Kevin) se cobraba a tarifa estándar.
        try {
          final cid = (c['id'] as num?)?.toInt() ?? 0;
          final legacy =
              (c['tarifa_especial_transferencia'] as num?)?.toDouble();
          if (cid <= 0 || legacy == null || legacy <= 0) continue;
          if (conRegistro.contains(cid)) continue;
          sembradas += await txn.rawInsert(
            'INSERT OR IGNORE INTO tarifa_especial '
            '(id, cliente_id, nombre, monto_efectivo, '
            'monto_transferencia, periodo, vigente_desde, '
            'vigente_hasta, motivo, otorgado_por, activa, '
            'historial, creada_ts, actualizada_ts) '
            'VALUES (?, ?, ?, NULL, ?, ?, NULL, NULL, ?, ?, 1, '
            '?, ?, ?)',
            [
              'seed_legacy_$cid',
              cid,
              '${c['nombre'] ?? ''}',
              legacy,
              'mensual',
              'legacy',
              735772141,
              jsonEncode([
                {
                  'evento': 'sembrada_legacy',
                  'en': ts,
                  'monto_transferencia': legacy,
                }
              ]),
              ts,
              ts,
            ]);
        } catch (_) {
          fallos++;
        }
      }
    });
    if (fallos > 0) {
      AppLog.error('tarifas', 'siembra_legacy_parcial',
          d: '$fallos clientes sin sembrar');
    }
    return sembradas;
  } catch (e) {
    AppLog.error('tarifas', 'siembra_legacy_fallo', d: '$e');
    return 0;
  }
}

/// Fila activa para (cliente, periodo), o null si no hay.
Future<Map<String, dynamic>?> tarifaActivaPara(
    int clienteId, String periodo) async {
  final todas = await _todasFusionadas();
  final activas = [
    for (final f in todas)
      if ((f['cliente_id'] as num?)?.toInt() == clienteId &&
          '${f['periodo']}' == periodo &&
          ((f['activa'] as num?)?.toInt() ?? 0) == 1)
        f,
  ];
  if (activas.isEmpty) return null;
  // Si por un pull a medias hubiera dos activas (la desactivación
  // aún no bajó), gana la más reciente: el servidor inactiva la
  // previa antes de activar la nueva, en ese orden por sync_seq.
  activas.sort(
      (a, b) => cmpTsTarifa(b['actualizada_ts'], a['actualizada_ts']));
  return activas.first;
}

/// 1.28 (M4-A2/R3M4-H5): la tarifa activa de MUCHOS clientes
/// de una vez. `tarifaActivaPara` recarga TODAS las tarifas
/// fusionadas en cada llamada: resolver los precios de una
/// lista cliente a cliente eran N lecturas completas. Aquí la
/// fusión se lee UNA vez y se reparte por cliente con la
/// misma regla (activa del período; si hay dos, la más
/// reciente). Devuelve solo los clientes CON tarifa.
Future<Map<int, Map<String, dynamic>>> tarifasActivasPorCliente(
    String periodo) async {
  final todas = await _todasFusionadas();
  final porCliente = <int, List<Map<String, dynamic>>>{};
  for (final f in todas) {
    final cid = (f['cliente_id'] as num?)?.toInt();
    if (cid == null) continue;
    if ('${f['periodo']}' != periodo) continue;
    if (((f['activa'] as num?)?.toInt() ?? 0) != 1) continue;
    porCliente.putIfAbsent(cid, () => []).add(f);
  }
  return {
    for (final e in porCliente.entries)
      e.key: (e.value..sort((a, b) =>
              cmpTsTarifa(b['actualizada_ts'], a['actualizada_ts'])))
          .first,
  };
}

/// DIN2-5-15 (1.49): el DÍA DE LA HABANA de un sello de
/// vigencia de tarifa (`vigente_desde` / `vigente_hasta`).
/// Una fecha sola (`yyyy-mm-dd`) ya es el día de negocio y
/// se devuelve tal cual; un sello con hora/offset se PARSEA
/// y se lleva a su día habanero — nunca se truncan sus 10
/// primeros caracteres: `2026-12-01T02:30Z` es el 30-nov en
/// La Habana, no el 1-dic. Es el ÚNICO reloj de vigencia:
/// lo usan la revisión T14 y el motor de precio, que antes
/// truncaba y aplicaba la especial un día de más (o de
/// menos) contra lo que la pantalla decía. Sello ilegible
/// o vacío → '' (sin fecha).
String diaHabanaDeSelloTarifa(Object? crudo) {
  final s = crudo is String ? crudo : (crudo == null ? '' : '$crudo');
  if (s.isEmpty) return '';
  if (s.length == 10 && RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(s)) {
    return s;
  }
  final dt = DateTime.tryParse(s);
  if (dt == null) return '';
  final hab = aHabana(dt.toUtc());
  return '${hab.year.toString().padLeft(4, '0')}-'
      '${hab.month.toString().padLeft(2, '0')}-'
      '${hab.day.toString().padLeft(2, '0')}';
}

/// T14 (1.20): estado de revisión de una tarifa por su
/// `vigente_hasta`: 'sin_fecha' | 'vigente' | 'por_vencer'
/// (7 días o menos) | 'vencida'. La superficie de T14 es el
/// AVISO para que el dueño la renueve, la revoque o la
/// cambie; el PRECIO lo manda el motor (precio_cobro.dart):
/// una tarifa vencida NO aplica y se cobra el siguiente
/// escalón, con el aviso «Especial vencida · se aplica
/// tarifa normal» en el propio cobro. (Decisión de Jc
/// 2026-11-01, opción A, sobre la contradicción que cazó
/// Argón en FIN-2: vale el motor.)
String estadoRevisionTarifa(
    Map<String, dynamic> fila, String hoyIso) {
  // 1.36 H-C2 (136-847): el sello se PARSEA y se lleva
  // a su día de La Habana antes de comparar — antes un
  // `as String?` con un valor no-texto tumbaba la
  // revisión y un sello con hora/offset se cortaba a
  // ciegas por los 10 primeros caracteres.
  final crudo = fila['vigente_hasta'];
  final hasta = crudo is String ? crudo : null;
  if (hasta == null || hasta.isEmpty) return 'sin_fecha';
  final String h;
  if (hasta.length == 10 &&
      RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(hasta)) {
    h = hasta; // fecha sola: ya es el día de negocio
  } else {
    final dt = DateTime.tryParse(hasta);
    if (dt == null) return 'sin_fecha';
    final hab = aHabana(dt.toUtc());
    h = '${hab.year.toString().padLeft(4, '0')}-'
        '${hab.month.toString().padLeft(2, '0')}-'
        '${hab.day.toString().padLeft(2, '0')}';
  }
  if (h.compareTo(hoyIso) < 0) return 'vencida';
  DateTime? aUtc(String iso) {
    try {
      return DateTime.utc(int.parse(iso.substring(0, 4)),
          int.parse(iso.substring(5, 7)), int.parse(iso.substring(8, 10)));
    } catch (_) {
      return null;
    }
  }

  final dH = aUtc(h);
  final dHoy = aUtc(hoyIso);
  if (dH != null && dHoy != null && dH.difference(dHoy).inDays <= 7) {
    return 'por_vencer';
  }
  return 'vigente';
}

/// T14: ¿esta tarifa pide revisión ya (vencida o por
/// vencer)? Atajo para contadores y avisos.
bool tarifaPorRevisar(Map<String, dynamic> fila, String hoyIso) {
  final e = estadoRevisionTarifa(fila, hoyIso);
  return e == 'vencida' || e == 'por_vencer';
}

/// 1.29 (Oleada 5, FA-04): cuántas tarifas ACTIVAS piden
/// revisión hoy (vencidas + por vencer en ≤ 7 días),
/// sobre la fuente fusionada (espejo + local + ops
/// pendientes) y con el predicado T14. Es LA cifra del
/// aviso de la pantalla de Tarifas y de la línea del
/// módulo «Clientes e invitados» del Panel: un número,
/// dos escaparates — si mañana cambia el criterio,
/// cambia aquí y se mueve en los dos sitios.
Future<int> contarTarifasPorRevisar() async {
  final hoy = hoyHabanaIso();
  final activas = await tarifasActivas();
  return activas.where((f) => tarifaPorRevisar(f, hoy)).length;
}

/// Todas las filas activas (para la pantalla D1 y el Panel).
Future<List<Map<String, dynamic>>> tarifasActivas() async {
  final todas = await _todasFusionadas();
  final activas = [
    for (final f in todas)
      if (((f['activa'] as num?)?.toInt() ?? 0) == 1) f,
  ];
  activas.sort((a, b) {
    final ca = (a['cliente_id'] as num?)?.toInt() ?? 0;
    final cb = (b['cliente_id'] as num?)?.toInt() ?? 0;
    if (ca != cb) return ca.compareTo(cb);
    return cmpTsTarifa(b['actualizada_ts'], a['actualizada_ts']);
  });
  return activas;
}

/// Añade un evento al historial JSON (nunca se borra: revocar es
/// inactivar con historial, no DELETE).
String historialAppend(String? historialJson, Map<String, dynamic> ev) {
  var lista = <dynamic>[];
  if (historialJson != null && historialJson.isNotEmpty) {
    try {
      final dec = jsonDecode(historialJson);
      if (dec is List) lista = List<dynamic>.from(dec);
    } catch (_) {}
  }
  lista.add(ev);
  return jsonEncode(lista);
}

/// DIN2-5-26 (1.49): validación de montos EN LA FRONTERA
/// del servicio de otorgar. Hasta esta pieza vivía solo en
/// la UI: un llamador no-UI podía guardar una especial con
/// monto 0/negativo/no finito y el motor lanzaba
/// PrecioNoDisponible DESPUÉS, al cobrar a ese cliente
/// (la familia de A5a-20). Un monto AUSENTE (null) es
/// válido: la especial puede ser solo de un método.
/// PURO, para fijarlo sin BD.
void validarMontosTarifaEspecial({
  double? montoEfectivo,
  double? montoTransferencia,
}) {
  for (final (nombre, m) in [
    ('efectivo', montoEfectivo),
    ('transferencia', montoTransferencia),
  ]) {
    if (m != null && (!m.isFinite || m <= 0)) {
      throw ArgumentError.value(
          m, nombre, 'monto de tarifa especial no válido');
    }
  }
}

/// 1.50 A5a-24: la validación COMPLETA del otorgamiento en
/// el motor (antes solo vivía en la UI: nombre/motivo
/// vacíos, ambos montos ausentes, periodo inválido y
/// fechas invertidas pasaban si el llamador no era el
/// diálogo). Las reglas son las del chequeo de la pantalla
/// (`errorValidacionTarifaEspecial`) trasladadas a los
/// valores ya parseados. PURO, para fijarlo sin BD.
void validarOtorgamientoTarifaEspecial({
  required String nombre,
  double? montoEfectivo,
  double? montoTransferencia,
  required String periodo,
  required String desde,
  String? hasta,
  required String motivo,
}) {
  validarMontosTarifaEspecial(
      montoEfectivo: montoEfectivo,
      montoTransferencia: montoTransferencia);
  if (nombre.trim().isEmpty) {
    throw ArgumentError.value(
        nombre, 'nombre', 'falta el nombre de la tarifa');
  }
  if (motivo.trim().isEmpty) {
    throw ArgumentError.value(
        motivo, 'motivo', 'falta el motivo de la tarifa');
  }
  if (montoEfectivo == null && montoTransferencia == null) {
    throw ArgumentError(
        'La tarifa especial necesita al menos un monto.');
  }
  const periodos = {'mensual', 'semanal', 'quincenal', 'diario'};
  if (!periodos.contains(periodo)) {
    throw ArgumentError.value(
        periodo, 'periodo', 'periodo de tarifa no válido');
  }
  if (DateTime.tryParse(desde.trim()) == null) {
    throw ArgumentError.value(
        desde, 'desde', 'fecha de inicio no válida');
  }
  if (hasta != null && hasta.trim().isNotEmpty) {
    if (DateTime.tryParse(hasta.trim()) == null) {
      throw ArgumentError.value(
          hasta, 'hasta', 'fecha de fin no válida');
    }
    if (hasta.trim().compareTo(desde.trim()) < 0) {
      throw ArgumentError.value(
          hasta, 'hasta', 'el fin no puede ser antes del inicio');
    }
  }
}

/// Otorga (o re-otorga) una tarifa a UN cliente, en UNA transacción:
/// inactiva la fila activa previa del mismo (cliente, periodo) y
/// crea la nueva. El índice único parcial exige este orden: primero
/// inactivar, luego insertar, en la misma transacción (si no, el
/// segundo INSERT violaría idx_tarifa_esp_unica).
///
/// [otroMetodoPrevio] lo pasa la UI: al re-otorgar, el formulario
/// pre-carga el valor que ya tenía el otro método (ajuste 1); si la
/// UI no lo pasa, el método no mencionado queda null (decisión del
/// dueño en el formulario, no un arrastre silencioso).
///
/// Devuelve el id de la fila nueva. Encola upsert_tarifa_especial.
Future<String> otorgarTarifaEspecial({
  required int clienteId,
  required String nombre,
  double? montoEfectivo,
  double? montoTransferencia,
  String periodo = 'mensual',
  String? vigenteDesde,
  String? vigenteHasta,
  required String motivo,
  int? otorgadoPor,
}) async {
  final db = await LocalDb.instance.db;
  final id = const Uuid().v4();
  final ts = isoHabana(ahoraHabana());
  final desde = vigenteDesde ?? hoyHabanaIso();
  // Corrección panel 1.10 (MEDIO): una previa activa que solo vive
  // en el espejo (otorgada en otro teléfono) también debe dejar de
  // mostrarse activa aquí. El servidor ya la inactiva al aplicar
  // este upsert, así que NO se encola un revoke extra (si el
  // upsert se rechazara, la vieja quedaría revocada por error):
  // basta una copia local inactiva, que la fusión respeta por ser
  // más reciente que el espejo viejo.
  final fusionadasPrevias = await _todasFusionadas();
  await db.transaction((txn) async {
    await _otorgarTarifaEnTxn(
      txn,
      fusionadasPrevias: fusionadasPrevias,
      id: id,
      ts: ts,
      clienteId: clienteId,
      nombre: nombre,
      montoEfectivo: montoEfectivo,
      montoTransferencia: montoTransferencia,
      periodo: periodo,
      desde: desde,
      vigenteHasta: vigenteHasta,
      motivo: motivo,
      otorgadoPor: otorgadoPor,
    );
  });
  return id;
}

/// Núcleo de [otorgarTarifaEspecial] DENTRO de una transacción
/// ya abierta (Delta Argón 3ª-O3): el otorgamiento múltiple lo
/// reutiliza para N clientes con UNA lectura fusionada y UNA
/// transacción, en vez de N lecturas completas + N
/// transacciones. [fusionadasPrevias] la calcula el llamador
/// una sola vez; las previas LOCALES se leen del propio txn
/// (ven el estado intra-transacción); las del espejo se filtran
/// de la lectura única por cliente.
Future<void> _otorgarTarifaEnTxn(
  Transaction txn, {
  required List<Map<String, dynamic>> fusionadasPrevias,
  required String id,
  required String ts,
  required int clienteId,
  required String nombre,
  double? montoEfectivo,
  double? montoTransferencia,
  required String periodo,
  required String desde,
  String? vigenteHasta,
  required String motivo,
  int? otorgadoPor,
}) async {
  // DIN2-5-26: la frontera valida antes de tocar la BD
  // (vale para el otorgamiento simple y el múltiple, que
  // comparten este núcleo).
  // 1.50 A5a-24: la validación completa (nombre, motivo,
  // al menos un monto, periodo y fechas), no solo montos.
  validarOtorgamientoTarifaEspecial(
      nombre: nombre,
      montoEfectivo: montoEfectivo,
      montoTransferencia: montoTransferencia,
      periodo: periodo,
      desde: desde,
      hasta: vigenteHasta,
      motivo: motivo);
  final previasEspejo = [
    for (final f in fusionadasPrevias)
      if ((f['cliente_id'] as num?)?.toInt() == clienteId &&
          '${f['periodo']}' == periodo &&
          ((f['activa'] as num?)?.toInt() ?? 0) == 1)
        f,
  ];
    final previas = await txn.query('tarifa_especial',
        where: 'cliente_id=? AND periodo=? AND activa=1',
        whereArgs: [clienteId, periodo]);
    // F1F-27: ids ya inactivados por ESTE bucle — el bucle
    // de espejo no vuelve a appendar el evento sobre ellos.
    final inactivadasLocal = <String>{};
    for (final p in previas) {
      final hist = historialAppend(p['historial'] as String?, {
        'evento': 'inactivada_por_nueva',
        'en': ts,
        'nueva_id': id,
      });
      await txn.update(
          'tarifa_especial',
          {'activa': 0, 'historial': hist, 'actualizada_ts': ts},
          where: 'id=?',
          whereArgs: [p['id']]);
      inactivadasLocal.add('${p['id']}');
    }
    for (final f in previasEspejo) {
      final fid = '${f['id']}';
      final yaLocal = await txn.query('tarifa_especial',
          where: 'id=?', whereArgs: [fid]);
      final hist = historialAppend(f['historial'] as String?, {
        'evento': 'inactivada_por_nueva',
        'en': ts,
        'nueva_id': id,
      });
      if (yaLocal.isNotEmpty) {
        // (1.36 H-A2 136-846) la copia local de la previa del
        // espejo YA existe: se ACTUALIZA a inactiva con su
        // historial y sello, no se salta — con el continue, la
        // copia quedaba activa=1 en local y dos tarifas del
        // mismo período convivían como vigentes. El historial
        // se appenda sobre el de la copia LOCAL.
        // F1F-27: si el bucle local YA inactivó esta fila en
        // esta misma pasada, su evento ya está appendado:
        // no se appenda por segunda vez.
        final yaInactivada = inactivadasLocal.contains(fid);
        final histLocal = yaInactivada
            ? (yaLocal.first['historial'] as String?)
            : historialAppend(yaLocal.first['historial'] as String?, {
                'evento': 'inactivada_por_nueva',
                'en': ts,
                'nueva_id': id,
              });
        await txn.update(
            'tarifa_especial',
            {'activa': 0, 'historial': histLocal, 'actualizada_ts': ts},
            where: 'id=?',
            whereArgs: [fid]);
        continue;
      }
      await txn.insert(
          'tarifa_especial',
          filaTarifaEspecial(
            id: fid,
            clienteId: clienteId,
            nombre: '${f['nombre'] ?? ''}',
            montoEfectivo: (f['monto_efectivo'] as num?)?.toDouble(),
            montoTransferencia:
                (f['monto_transferencia'] as num?)?.toDouble(),
            periodo: periodo,
            vigenteDesde: f['vigente_desde'],
            vigenteHasta: f['vigente_hasta'],
            motivo: '${f['motivo'] ?? ''}',
            otorgadoPor: (f['otorgado_por'] as num?)?.toInt(),
            activa: 0,
            historial: hist,
            creadaTs: '${f['creada_ts'] ?? ts}',
            actualizadaTs: ts,
          ));
    }
    await txn.insert(
        'tarifa_especial',
        filaTarifaEspecial(
          id: id,
          clienteId: clienteId,
          nombre: nombre,
          montoEfectivo: montoEfectivo,
          montoTransferencia: montoTransferencia,
          periodo: periodo,
          vigenteDesde: desde,
          vigenteHasta: vigenteHasta,
          motivo: motivo,
          otorgadoPor: otorgadoPor,
          activa: 1,
          historial: jsonEncode([
            {'evento': 'otorgada', 'en': ts, 'motivo': motivo}
          ]),
          creadaTs: ts,
          actualizadaTs: ts,
        ));
    await LocalDb.instance.queueOp(
      opUuid: const Uuid().v4(),
      tipo: 'upsert_tarifa_especial',
      payload: {
        'id': id,
        'cliente_id': clienteId,
        'nombre': nombre,
        'monto_efectivo': montoEfectivo,
        'monto_transferencia': montoTransferencia,
        'periodo': periodo,
        'vigente_desde': desde,
        'vigente_hasta': vigenteHasta,
        'motivo': motivo,
        'otorgado_por': otorgadoPor,
        'activa': 1,
      },
      txn: txn,
    );
}

/// Otorga la MISMA tarifa a varios clientes (selector visual 1..N de
/// Administración): una fila por cliente.
/// 1.23 (Delta Argón 3ª-O3): UNA lectura fusionada y UNA
/// transacción para todos (antes: una lectura completa y una
/// transacción POR cliente vía [otorgarTarifaEspecial]).
/// Todo o nada: si un cliente falla, no se otorga a ninguno.
/// Devuelve los ids creados, en el orden de [clienteIds].
Future<List<String>> otorgarTarifaEspecialMulti({
  required List<int> clienteIds,
  required String nombre,
  double? montoEfectivo,
  double? montoTransferencia,
  String periodo = 'mensual',
  String? vigenteDesde,
  String? vigenteHasta,
  required String motivo,
  int? otorgadoPor,
}) async {
  if (clienteIds.isEmpty) return const [];
  final db = await LocalDb.instance.db;
  final ts = isoHabana(ahoraHabana());
  final desde = vigenteDesde ?? hoyHabanaIso();
  final fusionadasPrevias = await _todasFusionadas();
  final ids = <String>[];
  await db.transaction((txn) async {
    for (final cid in clienteIds) {
      final id = const Uuid().v4();
      ids.add(id);
      await _otorgarTarifaEnTxn(
        txn,
        fusionadasPrevias: fusionadasPrevias,
        id: id,
        ts: ts,
        clienteId: cid,
        nombre: nombre,
        montoEfectivo: montoEfectivo,
        montoTransferencia: montoTransferencia,
        periodo: periodo,
        desde: desde,
        vigenteHasta: vigenteHasta,
        motivo: motivo,
        otorgadoPor: otorgadoPor,
      );
    }
  });
  return ids;
}

/// Revoca una tarifa: activa = 0 + historial, NUNCA DELETE.
/// Encola revoke_tarifa_especial. La fila queda como registro:
/// la siembra legacy no la resucita ni crea otra (Q2).
Future<void> revocarTarifaEspecial({
  required String id,
  required String motivo,
}) async {
  final db = await LocalDb.instance.db;
  final ts = isoHabana(ahoraHabana());
  // Corrección panel 1.10 (BLOQUEANTE): antes, si la tarifa solo
  // vivía en el espejo (otorgada en otro teléfono), esta función
  // retornaba sin encolar nada y la UI se cerraba sin error, pero
  // la tarifa seguía activa en el servidor. Ahora se crea una
  // copia local inactiva y SÍ se encola la revocación; el servidor
  // la aplica aunque en este teléfono no hubiera fila local.
  // Solo si el id no existe ni local ni en el espejo se retorna
  // (id inexistente de verdad, no una tarifa del espejo).
  final fusionadas = await _todasFusionadas();
  final filaEspejo = fusionadas.firstWhere((f) => '${f['id']}' == id,
      orElse: () => <String, dynamic>{});
  await db.transaction((txn) async {
    final rows =
        await txn.query('tarifa_especial', where: 'id=?', whereArgs: [id]);
    if (rows.isEmpty) {
      if (filaEspejo.isEmpty) return;
      final hist = historialAppend(filaEspejo['historial'] as String?, {
        'evento': 'revocada',
        'en': ts,
        'motivo': motivo,
      });
      await txn.insert(
          'tarifa_especial',
          filaTarifaEspecial(
            id: id,
            clienteId:
                (filaEspejo['cliente_id'] as num?)?.toInt() ?? 0,
            nombre: '${filaEspejo['nombre'] ?? ''}',
            montoEfectivo:
                (filaEspejo['monto_efectivo'] as num?)?.toDouble(),
            montoTransferencia:
                (filaEspejo['monto_transferencia'] as num?)?.toDouble(),
            periodo: '${filaEspejo['periodo'] ?? 'mensual'}',
            vigenteDesde: filaEspejo['vigente_desde'],
            vigenteHasta: filaEspejo['vigente_hasta'],
            motivo: '${filaEspejo['motivo'] ?? ''}',
            otorgadoPor:
                (filaEspejo['otorgado_por'] as num?)?.toInt(),
            activa: 0,
            historial: hist,
            creadaTs: '${filaEspejo['creada_ts'] ?? ts}',
            actualizadaTs: ts,
          ));
    } else {
      final hist = historialAppend(rows.first['historial'] as String?, {
        'evento': 'revocada',
        'en': ts,
        'motivo': motivo,
      });
      await txn.update(
          'tarifa_especial',
          {'activa': 0, 'historial': hist, 'actualizada_ts': ts},
          where: 'id=?',
          whereArgs: [id]);
    }
    await LocalDb.instance.queueOp(
      opUuid: const Uuid().v4(),
      tipo: 'revoke_tarifa_especial',
      payload: {'id': id, 'motivo': motivo, 'activa': 0},
      txn: txn,
    );
  });
}
