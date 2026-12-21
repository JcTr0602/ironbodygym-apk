/// Lógica de negocio en el teléfono (espejo de ironbody/db/clientes.py).
///
/// Trabaja sobre los mapas decodificados del espejo `clientes`.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'app_log.dart';
import 'auth.dart';
import 'cobro_parcial.dart';
import 'cliente_protegido.dart';
import 'congelaciones_gestion.dart';
import 'entrenador_identidad.dart';
import 'localdb.dart';
import 'adelantos.dart';
import 'sync.dart';
import 'tiempo.dart';
import 'tipos_pago.dart';
import 'turnos_resolucion.dart';

/// Dashboard 1.19 (Q7 Argón): umbral de stock de pomos de agua
/// (y de dosis, vía S1) a partir del cual el medidor se pone en
/// rojo. Argón lo propuso en 10 con fundamento (media caja de
/// 20–24, ~1 turno de alta demanda); Jc aún no lo confirmó, pero
/// al vivir en UNA constante se cambia en segundos si dice otro
/// número. S1 (servicios.dart) ya lo usa en vez de su 10 a mano.
const int kUmbralStockPomosAgua = 10;

final _reTildesNorm = RegExp('[áéíóúüñ]');

/// 1.50 (A3a-02): el regex de «no dígito» compilado UNA
/// vez — se creaba por fila/campo en búsqueda, carnet y
/// duplicados (decenas de compilaciones por barrido).
final _reNoDigito = RegExp(r'[^0-9]');
const _sinTildeNorm = {
  'á': 'a',
  'é': 'e',
  'í': 'i',
  'ó': 'o',
  'ú': 'u',
  'ü': 'u',
  'ñ': 'n',
};

/// 1.49 S-A3 (A3a-01): una sola pasada con [replaceAllMapped]
/// en vez de un `replaceAll` por carácter (7 recorridos y 7
/// cadenas intermedias por nombre, y esto se invoca por
/// comparación al ordenar). Mismos operandos y mismo resultado.
String _norm(String s) => s
    .toLowerCase()
    .trim()
    .replaceAllMapped(_reTildesNorm, (m) => _sinTildeNorm[m[0]]!);

/// Orden alfabético de personas/productos para TODAS las listas
/// (v1.4.3): comparar el nombre CRUDO con compareTo manda las
/// minúsculas tras las mayúsculas (un cliente inscrito como
/// «alberto prueba» quedaba al final de la lista, tras la Z).
/// Se ordena por el nombre VISIBLE normalizado (minúsculas, sin
/// tildes) calculado aquí mismo — NO se usa ningún `nombre_norm`
/// cacheado que venga en el mapa: puede estar obsoleto o no
/// corresponder al nombre actual (panel de código 2026-10-21).
/// Desempate por id: orden total y estable entre ejecuciones.
int compararPorNombre(Map<String, dynamic> a, Map<String, dynamic> b) {
  final c = _norm('${a['nombre'] ?? ''}')
      .compareTo(_norm('${b['nombre'] ?? ''}'));
  if (c != 0) return c;
  // Desempate por id (orden de registro): total y estable,
  // sin volver a introducir el sesgo mayúsculas/minúsculas.
  return _idOrdenable(a).compareTo(_idOrdenable(b));
}

/// Id tolerante para desempatar: acepta num o texto numérico;
/// cualquier otra cosa vale 0.
int _idOrdenable(Map<String, dynamic> m) {
  final v = m['id'];
  if (v is num) return v.toInt();
  return int.tryParse('${v ?? ''}') ?? 0;
}

String _hoyIso() {
  final n = ahoraHabana();
  return '${n.year.toString().padLeft(4, '0')}-'
      '${n.month.toString().padLeft(2, '0')}-'
      '${n.day.toString().padLeft(2, '0')}';
}

String _hace(int dias) {
  // 1.28 (M4-A3/R1M4-B4): aritmética de CALENDARIO en UTC.
  // Restar un Duration al wall-clock habanero cruzaba el
  // retroceso de hora y podía devolver las 23:xx del día
  // anterior: la ventana «hace N días» se corría un día.
  final h = ahoraHabana();
  final d = DateTime.utc(h.year, h.month, h.day)
      .subtract(Duration(days: dias));
  return '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
}

/// v1.3.8: días de atraso entre pagado_hasta y hoy (formato YYYY-MM-DD).
/// Retorna 0 si la fecha es inválida o futura.
/// Yunque B (YB-CLI-05): la resta se hace entre días UTC
/// (vía fechaIsoEstricta, como diasRestantes) — con
/// medianoches locales, un atraso que cruzaba el cambio de
/// hora de marzo se contaba un día menos y la bandeja
/// agrupaba mal («Vencido hace 7 días» en el subgrupo 1–7
/// cuando eran 8).
int _diasAtraso(String pagadoHasta, String hoyIso) {
  final ph = fechaIsoEstricta(pagadoHasta);
  final hoy = fechaIsoEstricta(hoyIso);
  if (ph == null || hoy == null) return 0;
  final d = hoy.difference(ph).inDays;
  return d > 0 ? d : 0;
}

/// Ejecuta [fn] capturando errores de SQLite. Si la BD falla (I/O,
/// bloqueada, corrupta), retorna [fallback] en vez de propagar la
/// excepción a la UI. (v1.3: auditoría Gemini 2026-10-12)
///
/// ⚠️ NO usar en funciones financieras (ingresos, cobros, pendientes).
/// Un fallback de 0.0 haría pensar que no hay dinero. Esas funciones
/// deben propagar el error para que la UI muestre "Error cargando datos".
Future<T> conBdSegura<T>(Future<T> Function() fn, T fallback) async {
  try {
    return await fn();
  } catch (_) {
    return fallback;
  }
}

Future<List<Map<String, dynamic>>> _activos() async {
  // NOTA (auditoría Gemini): NO usar conBdSegura aquí. Si la BD falla,
  // la excepción debe propagarse para que la UI muestre "Error cargando"
  // en vez de una lista vacía que parece "no hay clientes".
  return LocalDb.instance.mirrorPorEstado('clientes', 'activo');
}

/// 1.28 (M4-A2): lectura pública del padrón activo para
/// pantallas que derivan VARIAS listas de la misma foto
/// (Listas): una sola lectura y `activosPre` compartido en
/// todas las consultas, en vez de releer el padrón entero
/// una vez por pestaña.
Future<List<Map<String, dynamic>>> clientesActivos() => _activos();

/// v1.7.0: ¿el cliente (mapa del espejo) es Cuenta a la Casa?
/// Delega en el punto único de verdad de LocalDb.
bool esCuentaCasa(Map<String, dynamic> c) => LocalDb.cuentaCasaDe(c);

/// 1.39 (Argón M1-05): el universo del denominador de
/// «Tu mes» («X % de N activos») — el MISMO del que puede
/// salir el numerador: activos sin cuentas de prueba
/// (decisión de Jc 2026-11-22: los contadores de la
/// principal no cuentan el entorno de prueba) y sin
/// Cuentas a la Casa (nunca pagan mensualidad por regla:
/// con ellas dentro, el % tenía un techo estructural
/// menor que 100 y el «de N activos» quedaba inflado).
/// PURO: opera sobre la foto ya leída del padrón.
int conteoActivosCobrables(List<Map<String, dynamic>> activos) =>
    activos
        .where((c) => !esClienteDePrueba(c) && !esCuentaCasa(c))
        .length;

/// 1.28 (M4-A17/R3M4-H10): nombre VISIBLE de un cliente. Una
/// fila sin nombre (o con el literal 'null' de una
/// interpolación vieja) se pintaba como «null» en el título
/// de la ficha y en las filas de Buscar: aquí cae a
/// «Sin nombre».
String nombreVisibleCliente(Map<String, dynamic> c) {
  final n = '${c['nombre'] ?? ''}'.trim();
  if (n.isEmpty || n.toLowerCase() == 'null') return 'Sin nombre';
  return n;
}

/// v1.7.0: payload EXACTO de la op `cuenta_casa` (contrato con el
/// servidor B2): {cliente_id, activar, motivo?} — el motivo solo
/// viaja si no está vacío. Función pura para fijarlo con tests.
Map<String, dynamic> payloadOpCuentaCasa({
  required int clienteId,
  required bool activar,
  String? motivo,
}) {
  final m = (motivo ?? '').trim();
  return {
    'cliente_id': clienteId,
    'activar': activar,
    if (m.isNotEmpty) 'motivo': m,
  };
}

/// v1.8.0: payload EXACTO de la op `eliminar_cliente` (contrato
/// con el servidor): {cliente_id, definitivo: true, modo} con
/// modo 'todo' | 'conservar'. El servidor trata un modo ausente o
/// desconocido como 'todo' (compatibilidad con APKs viejas);
/// aquí siempre se envía explícito. Función pura para fijarlo
/// con tests, como [payloadOpCuentaCasa].
Map<String, dynamic> payloadOpEliminarCliente({
  required int clienteId,
  required String modo,
}) {
  return {
    'cliente_id': clienteId,
    'definitivo': true,
    'modo': modo == 'conservar' ? 'conservar' : 'todo',
  };
}

/// v1.8.0: ¿el cliente (mapa del espejo) es la cáscara de una
/// baja conservando estadísticas? Delega en el punto único de
/// verdad de LocalDb. Toda lista/conteo de PERSONAS lo excluye;
/// los historiales de dinero NO usan este filtro (la cáscara
/// sostiene los pagos/ventas anónimos y se muestra como
/// «Cliente eliminado»).
bool esClienteEliminado(Map<String, dynamic> c) =>
    LocalDb.esEliminadoDe(c);

/// v1.7.0: predicado compuesto de Argón para COMPUERTAS de acceso
/// y UI de estado (nunca para contabilidad/nómina, que miran pagos
/// reales): el cliente tiene acceso vigente si es Cuenta a la Casa
/// O su `pagado_hasta` no ha vencido a [hoyIso] ('YYYY-MM-DD').
bool accesoEfectivoVigente(Map<String, dynamic> c, String hoyIso) {
  if (esCuentaCasa(c)) return true;
  // 1.50 (A3a-20): lectura tolerante única (pagadoHastaTexto),
  // sin cast duro — un pagado_hasta no-texto no tumba la lista.
  final ph = pagadoHastaTexto(c['pagado_hasta']);
  return ph != null && ph.compareTo(hoyIso) >= 0;
}

/// Búsqueda por nombre (usa nombre_norm si viene en el espejo).
/// v1.2.5 (A24): búsqueda tolerante.
/// - Insensible a tildes/mayúsculas (vía _norm).
/// - Multi-token: todos los tokens deben aparecer (en cualquier orden).
/// - Teléfonos: solo dígitos, coincidencia por cualquier tramo
///   del número en ambas vías (136-16, decisión de Jc
///   2026-11-18; ej. "1577" encuentra "58191577").
/// v1.2.5-rev6 (Gemini #5): ya no carga todo el padrón ni corre Levenshtein
/// sobre él en el hilo UI. La vía rápida FTS trae solo las filas pedidas
/// por id; la tolerancia a typos corre en un isolate sobre candidatos
/// acotados (misma inicial que algún token de la búsqueda).

/// 1.50 (A3a-27): «activo» para las vías de [buscarClientes]
/// con la regla de mirrorPorEstado que la vía de carnet ya
/// aplica vía _activos(): estado 'activo' O estado ausente
/// (legado sin estado = activo). Antes, teléfono/FTS/typos
/// exigían el literal y un cliente legado sin estado era
/// visible en listas pero invisible al buscar (riesgo de
/// duplicado al inscribir).
bool _esActivoBuscable(Map<String, dynamic> c) =>
    c['estado'] == 'activo' || c['estado'] == null;

Future<List<Map<String, dynamic>>> buscarClientes(String q) async {
  final nq = _norm(q);
  if (nq.isEmpty) return [];
  final db = LocalDb.instance;
  final porId = <int, Map<String, dynamic>>{};
  Future<void> cargarPorIds(List<int> ids) async {
    for (final c in await db.mirrorPorIds('clientes', ids)) {
      final id = c['id'] as int?;
      if (id != null) porId[id] = c;
    }
  }

  // Si la query es numérica, buscar por teléfono primero (vía FTS).
  // v1.3 (auditoría Gemini): criterio refinado —
  // - Cadena estrictamente numérica de 3+ dígitos (permite tramos como "581")
  // - O contiene un segmento que empieza con 5 o 6 de 3+ dígitos (móviles Cuba)
  // Evita falsos positivos con "calle 42" pero preserva la búsqueda
  // por teléfono (por cualquier tramo desde 136-16).
  // Yunque 1.36 (C9-01): la puerta baja de 4 a 3 para
  // casar con la vía de localdb (que acepta ≥3 en FTS y
  // en el respaldo LIKE): con la puerta en 4, un tramo
  // de 3 dígitos nunca llegaba a la vía de teléfono y la
  // decisión 136-16 quedaba cortada a mitad de camino.
  final digitos = q.replaceAll(_reNoDigito, '');
  final esSoloDigitos = RegExp(r'^\d{3,}$').hasMatch(q.trim());
  final tienePrefijoMovil =
      (digitos.startsWith('5') || digitos.startsWith('6')) &&
          digitos.length >= 3;
  final esNumerica = esSoloDigitos || tienePrefijoMovil;
  if (esNumerica) {
    final ids = await db.buscarClientesFtsIds(digitos, porTelefono: true);
    await cargarPorIds(ids);
    // Yunque Exhaustivo 1.35 (C-1): la vía telefónica casa por la
    // columna FTS `telefonos`, un dato invisible para el entrenador:
    // un protegido jamás sale por esta vía para un no-dueño
    // (esVistaProtegida devuelve false para el dueño: su búsqueda
    // no cambia). Antes, teclear el número de un protegido en el
    // Directorio confirmaba a qué cliente pertenece.
    final porTel = porId.values
        .where((c) => _esActivoBuscable(c) && !esVistaProtegida(c))
        .toList();
    if (porTel.isNotEmpty) {
      porTel.sort(compararPorNombre);
      return porTel;
    }
    // Sin match por teléfono, se sigue a la vía por carnet.
  }
  // Yunque Exhaustivo 1.35 (C-4): vía por carnet. El Directorio
  // promete «Nombre, carnet o teléfono» pero el índice FTS no tiene
  // columna de carnet: un carnet completo devolvía «Sin resultados»
  // con salida a inscribir (riesgo de duplicado). Coincidencia
  // EXACTA sobre los dígitos normalizados del carnet guardado —
  // nada de prefijos: los 6 primeros dígitos son la fecha de
  // nacimiento y casarían con medio padrón. El carnet es un
  // identificador invisible para el entrenador: el protegido
  // tampoco sale por esta vía para un no-dueño.
  if (digitos.length >= 6) {
    final porCarnet = (await _activos())
        .where((c) =>
            '${c['carnet'] ?? ''}'.replaceAll(_reNoDigito, '') ==
                digitos &&
            !esVistaProtegida(c))
        .toList();
    if (porCarnet.isNotEmpty) {
      porCarnet.sort(compararPorNombre);
      return porCarnet;
    }
    // Sin match por carnet, se sigue a la búsqueda por nombre.
  }
  // Vía rápida por FTS5 (índice SQLite, no bloquea la UI).
  final ftsIds = await db.buscarClientesFtsIds(nq);
  await cargarPorIds(ftsIds);
  final vistos = <int>{};
  final resultado = <Map<String, dynamic>>[];
  for (final id in ftsIds) {
    final c = porId[id];
    if (c != null && _esActivoBuscable(c)) {
      resultado.add(c);
      vistos.add(id);
    }
  }
  // Yunque Exhaustivo 1.35 (C-1, puerta trasera): el MATCH FTS
  // de la vía por nombre no filtra por columna y un token de
  // dígitos puede casar la columna `telefonos`: el protegido se
  // filtra también del resultado de esta vía.
  // 1.39 (G1-01, nº30 del consolidado): la puerta deja de ser
  // «solo si la consulta parece numérica» — una consulta MIXTA
  // («ana 1577») o un fijo con espacios no activaba esNumerica
  // y el FTS devolvía al protegido a un no-dueño. Regla única:
  // el protegido se filtra SIEMPRE de esta vía (esVistaProtegida
  // es falso para el dueño: su búsqueda no cambia).
  resultado.removeWhere((c) => esVistaProtegida(c));
  if (resultado.length >= 5) {
    resultado.sort(compararPorNombre);
    return resultado;
  }
  // Tolerancia a typos: en un isolate, solo sobre candidatos acotados
  // (misma inicial que algún token), no sobre todo el padrón.
  final tokens =
      nq.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
  final iniciales = tokens.map((t) => t[0]).toSet();
  final candIds = await db.buscarClientesCandidatos(iniciales);
  final nuevosIds = candIds.where((i) => !vistos.contains(i)).toList();
  await cargarPorIds(nuevosIds);
  final rankeados = await compute(_typoFallbackAislado, {
    'candidatos': [
      for (final id in nuevosIds)
        if (porId[id] != null && _esActivoBuscable(porId[id]!))
          {
            'id': id,
            'nombre': '${porId[id]!['nombre']}',
            'nombre_norm': (porId[id]!['nombre_norm'] as String?) ??
                _norm('${porId[id]!['nombre']}'),
          }
    ],
    'vistos': vistos.toList(),
    'tokens': tokens,
  });
  final resto = [
    for (final id in rankeados) porId[id],
  ]
      .whereType<Map<String, dynamic>>()
      .where((c) => _esActivoBuscable(c))
      // C-1 + 1.39 (G1-01): la tolerancia a typos también es vía
      // por nombre: el protegido no entra por ella NUNCA para un
      // no-dueño, sea la consulta numérica, mixta o de nombre.
      .where((c) => !esVistaProtegida(c))
      // 1.39 (G1-04, nº74 del consolidado): el fallback
      // tipográfico MARCA sus filas como aproximadas — copia
      // con la marca, sin tocar la fila del padrón compartida.
      // El Directorio las pinta tras los exactos y bajo el
      // rótulo «Coincidencias aproximadas»: un aproximado junto
      // al cobro rápido de fila era cobrar al equivocado.
      .map((c) => Map<String, dynamic>.of(c)..['aproximado'] = true)
      .toList();
  return [...resultado, ...resto];
}

/// Tolerancia a typos para [buscarClientes]. Corre en un isolate (vía
/// compute): recibe mapas simples y devuelve los ids rankeados.
/// Debe ser función de nivel superior (requisito de compute).
List<int> _typoFallbackAislado(Map<String, dynamic> args) {
  final candidatos =
      (args['candidatos'] as List).cast<Map<String, dynamic>>();
  final vistos = (args['vistos'] as List).cast<int>().toSet();
  final tokens = (args['tokens'] as List).cast<String>();
  final porNombre = {for (final c in candidatos) c['id'] as int: c};
  final scored = <int, int>{};
  for (final c in candidatos) {
    final id = c['id'] as int;
    if (vistos.contains(id)) continue;
    final norm = '${c['nombre_norm']}';
    final palabras = norm.split(RegExp(r'\s+'));
    var ok = true;
    var score = 0;
    for (final t in tokens) {
      if (norm.contains(t)) {
        if (palabras.any((p) => p.startsWith(t))) score += 2;
        continue;
      }
      final umbral = t.length >= 6 ? 2 : (t.length >= 4 ? 1 : 0);
      var mejor = 999;
      for (final p in palabras) {
        // A3a-09: la distancia nunca baja de la diferencia de
        // longitudes: si ya supera el umbral, ni se calcula
        // (el veredicto de la palabra no cambia).
        if ((t.length - p.length).abs() > umbral) continue;
        final d = _levenshtein(t, p);
        if (d < mejor) mejor = d;
      }
      if (mejor <= umbral) {
        score += 1;
        continue;
      }
      ok = false;
      break;
    }
    if (ok) scored[id] = score;
  }
  final ids = scored.keys.toList();
  ids.sort((a, b) {
    final s = scored[b]!.compareTo(scored[a]!);
    if (s != 0) return s;
    return '${porNombre[a]!['nombre']}'
        .compareTo('${porNombre[b]!['nombre']}');
  });
  return ids;
}

/// Distancia de Levenshtein (para typos en búsqueda).
int _levenshtein(String a, String b) {
  if (a == b) return 0;
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;
  // Solo necesitamos la fila anterior. 1.49 S-A3 (A3a-09):
  // filas preasignadas y mínimo sin lista temporal por celda
  // (antes: una lista + un reduce por celda). Mismo resultado.
  var prev = List<int>.generate(b.length + 1, (i) => i);
  var curr = List<int>.filled(b.length + 1, 0);
  for (var i = 1; i <= a.length; i++) {
    curr[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final costo = a[i - 1] == b[j - 1] ? 0 : 1;
      var m = prev[j] + 1; // borrado
      final ins = curr[j - 1] + 1; // inserción
      if (ins < m) m = ins;
      final sub = prev[j - 1] + costo; // sustitución
      if (sub < m) m = sub;
      curr[j] = m;
    }
    final tmp = prev;
    prev = curr;
    curr = tmp;
  }
  return prev[b.length];
}

/// Clientes al día: activos con pagado_hasta >= hoy (no vencidos).
/// v1.2.1: para el filtro "Al día" del resumen.
/// Es el PREDICADO DE ACCESO (>= hoy; la Casa siempre): no
/// confundir con la pestaña de listas, que usa
/// [clientesAlDiaPestana] para no duplicar clientes.
Future<List<Map<String, dynamic>>> clientesAlDia(
    {List<Map<String, dynamic>>? activosPre}) async {
  final hoy = _hoyIso();
  final rows = activosPre ?? await _activos();
  // v1.7.0: predicado compuesto (UI de estado): la Cuenta a la
  // Casa está siempre al día, aunque su pagado_hasta sea NULL.
  final res = rows.where((c) => accesoEfectivoVigente(c, hoy)).toList();
  res.sort(compararPorNombre);
  return res;
}

/// «Al día» de la PESTAÑA de listas (1.25 T03): los al día
/// que NO vencen hoy ni dentro de la ventana «por vencer»
/// de la casa (7 días; 20×20 S02-122 — antes esta partición
/// excluía solo 3 días, la excepción de Listas). Antes la
/// pestaña pintaba el predicado de acceso entero y el
/// mismo cliente salía a la vez en «Hoy», en «Por vencer»
/// y en «Al día», con los conteos sumando de más. Cada
/// cliente sale en UNA sola pestaña; la Casa (que nunca
/// vence) queda en «Al día», como manda el predicado.
///
/// 1.36 (136-241): el cliente EN PAUSA (congelación en
/// curso) vive TAMBIÉN en esta pestaña, tenga la fecha que
/// tenga: su vencimiento no corre, no es moroso en ninguna
/// otra pestaña y sin este rescate el del dueño vencido en
/// pausa no estaba en NINGUNA (la suma de las pestañas no
/// llegaba al padrón). La fila lo dice con su chip de pausa
/// (Listas pasa `enPausa`). En el teléfono del entrenador el
/// conjunto de pausas viene vacío por diseño (espejo
/// solo-dueño) y esta rama no añade a nadie.
Future<List<Map<String, dynamic>>> clientesAlDiaPestana(
    {List<Map<String, dynamic>>? activosPre}) async {
  // 1.28 (M4-A2): [activosPre] permite derivarla de la MISMA
  // foto del padrón que las demás pestañas de Listas.
  final rows = activosPre ?? await _activos();
  final alDia = await clientesAlDia(activosPre: rows);
  // A3a-05: la foto de pausas se lee UNA vez y se comparte
  // con los lectores hermanos (antes: una consulta por lector
  // más la propia de abajo).
  final congelados = await _congeladosEnCurso();
  final excluidos = <int>{
    for (final c in await vencenHoy(
        activosPre: rows, congeladosPre: congelados))
      if (c['id'] != null) (c['id'] as num).toInt(),
    for (final c in await porVencer(
        dias: kVentanaPorVencerDias,
        activosPre: rows,
        congeladosPre: congelados))
      if (c['id'] != null) (c['id'] as num).toInt(),
  };
  // 1.39 (G1-02, nº73 del consolidado): las cuentas de prueba
  // quedan FUERA de esta pestaña con el mismo criterio de
  // vencenHoy/atrasados (H-08) — la base venía de clientesAlDia
  // sin el filtro y la cuenta de prueba vigente caía en
  // «Al día». Aplica a la base Y a la rama de pausados.
  final base = alDia
      .where((c) =>
          !esClienteDePrueba(c) &&
          !excluidos.contains((c['id'] as num?)?.toInt()))
      .toList();
  if (congelados.isEmpty) return base;
  final idsBase = {
    for (final c in base) (c['id'] as num?)?.toInt(),
  };
  final pausados = rows
      .where((c) =>
          !esClienteDePrueba(c) &&
          _enPausa(c, congelados) &&
          !idsBase.contains((c['id'] as num?)?.toInt()) &&
          !excluidos.contains((c['id'] as num?)?.toInt()))
      .toList()
    ..sort(compararPorNombre);
  return [...base, ...pausados];
}

/// 1.36 (136-237): LA definición de la cifra de Vencimientos
/// que pinta la pastilla del pilar — «por avisar»: los que
/// vencen HOY (avisados o no: hoy aún se les puede cobrar)
/// más los atrasados de AMBAS bandas (con fecha y sin
/// fecha) que aún NO tienen aviso vigente. Vive aquí, en la
/// capa de datos, para que toda superficie que enseñe «la»
/// cifra de vencimientos consuma la misma fórmula; las
/// pestañas cuentan su propio conjunto (cada una el suyo,
/// rotulado) y la insignia del dock de Mostrador es OTRO
/// agregado (urgencias de toda la casa: atrasados +
/// incidencias + atención) que se declara donde se pinta.
/// PURO: testeable sin BD.
int conteoPastillaVencimientos({
  required List<Map<String, dynamic>> vencenHoyLista,
  required List<Map<String, dynamic>> atrasadosLista,
  required Set<int> avisadosVigentes,
  required bool Function(Map<String, dynamic>) visible,
}) {
  int idDe(Map<String, dynamic> c) => (c['id'] as num?)?.toInt() ?? -1;
  final hoy = vencenHoyLista.where(visible).length;
  final atrasadosSinAvisar = atrasadosLista
      .where((c) => visible(c) && !avisadosVigentes.contains(idDe(c)))
      .length;
  return hoy + atrasadosSinAvisar;
}

/// La cifra de la pastilla, leída del espejo: las MISMAS
/// funciones que alimentan Listas y su mismo filtro de
/// protegidos (antes vivía en pilar_clientes.dart; la
/// fórmula única es [conteoPastillaVencimientos]).
Future<int> conteoInsigniaVencimientosDatos() async {
  final activos = await clientesActivos();
  // A3a-05: una sola foto de pausas para los tres lectores y
  // sin sorts internos: aquí solo se CUENTA (el orden de las
  // listas no entra en conteoPastillaVencimientos).
  final congelados = await _congeladosEnCurso();
  final hoy = await vencenHoy(
      activosPre: activos, congeladosPre: congelados, ordenar: false);
  final m30 = await atrasados(
      masDe30: false,
      activosPre: activos,
      congeladosPre: congelados,
      ordenar: false);
  final p30 = await atrasados(
      masDe30: true,
      activosPre: activos,
      congeladosPre: congelados,
      ordenar: false);
  final avisados = await LocalDb.instance.avisadosVigentesConFecha();
  return conteoPastillaVencimientos(
    vencenHoyLista: hoy,
    atrasadosLista: [...m30, ...p30],
    avisadosVigentes: avisados.keys.toSet(),
    visible: (c) => !esVistaProtegida(c),
  );
}

/// Congelación 0.5 · Yunque B (YB-FLU-01): clientes con la
/// pausa aprobada EN CURSO ahora. Un cliente en pausa NO está
/// vencido ni es moroso en NINGÚN listado: la exclusión vive
/// AQUÍ, dentro de los predicados centrales, y no pantalla a
/// pantalla (la bandeja ya lo hacía por su cuenta; Listas,
/// Home, Dashboard, Admin, Mi Día y Cuentas por cobrar salían
/// sin ella). El conjunto sale del espejo solo-dueño: en el
/// teléfono de un entrenador viene vacío por diseño y sus
/// listados no cambian.
Future<Set<int>> _congeladosEnCurso() async => (await CongelacionesService
        .instance
        .idsCongeladosEnCurso(ahoraHabana()))
    .datos;

bool _enPausa(Map<String, dynamic> c, Set<int> congelados) =>
    congelados.contains((c['id'] as num?)?.toInt());

/// Vencen exactamente hoy.
/// v1.7.0: la Cuenta a la Casa queda FUERA (nunca vence; no es un
/// vencimiento cobrable ni entra en recordatorios de cobro).
/// 1.23 (Delta Argón 4ª#2): [activosPre] permite reutilizar una
/// lectura del padrón ya hecha por el llamador (avisosWhatsappHoy
/// llamaba a _activos() 4 veces, una por sección).
/// 1.39 (H-08, decisión de Jc 2026-11-22): las cuentas de prueba
/// quedan FUERA con el mismo criterio de las bandejas de avisos
/// ([esClienteDePrueba]) — esta función alimenta el contador
/// «Vencen hoy» de la principal y una cuenta del entorno de
/// prueba vencida hoy no es un vencimiento real que contar.
Future<List<Map<String, dynamic>>> vencenHoy(
    {List<Map<String, dynamic>>? activosPre,
    Set<int>? congeladosPre,
    bool ordenar = true}) async {
  final hoy = _hoyIso();
  final rows = activosPre ?? await _activos();
  // 1.49 S-A3 (A3a-05): [congeladosPre] comparte la foto de
  // pausas entre lectores hermanos y [ordenar] permite a un
  // llamador que solo CUENTA saltarse el sort. Por defecto,
  // comportamiento idéntico al histórico.
  final congelados = congeladosPre ?? await _congeladosEnCurso();
  final res = rows
      .where((c) =>
          !esCuentaCasa(c) &&
          !esClienteDePrueba(c) &&
          !_enPausa(c, congelados) &&
          (pagadoHastaTexto(c['pagado_hasta'])) == hoy)
      .toList();
  if (ordenar) res.sort(compararPorNombre);
  return res;
}

/// Atrasados: masDe30=false -> 1..30 días (incluye sin pagado_hasta);
/// masDe30=true -> más de 30 días.
Future<List<Map<String, dynamic>>> atrasados(
    {required bool masDe30,
    List<Map<String, dynamic>>? activosPre,
    Set<int>? congeladosPre,
    bool ordenar = true}) async {
  final hoy = _hoyIso();
  final limite = _hace(30);
  final rows = activosPre ?? await _activos();
  final congelados = congeladosPre ?? await _congeladosEnCurso();
  List<Map<String, dynamic>> res;
  // v1.7.0: la Cuenta a la Casa queda FUERA de atrasados en ambas
  // ramas (su pagado_hasta puede ser NULL o viejo sin que deba
  // nada: excluirla explícitamente, no por accidente del filtro).
  // Yunque B (YB-FLU-01): el cliente en pausa tampoco es
  // atrasado, en ninguna de las dos ramas.
  // 1.39 (H-08, decisión de Jc 2026-11-22): las cuentas de
  // prueba tampoco, en ninguna de las dos ramas y con el mismo
  // criterio de las bandejas de avisos ([esClienteDePrueba]) —
  // esta función alimenta los contadores «Atrasados» (≤30 y
  // >30) de la principal.
  if (masDe30) {
    res = rows.where((c) {
      if (esCuentaCasa(c)) return false;
      if (esClienteDePrueba(c)) return false;
      if (_enPausa(c, congelados)) return false;
      final ph = pagadoHastaTexto(c['pagado_hasta']);
      return ph != null && ph.compareTo(limite) < 0;
    }).toList();
  } else {
    res = rows.where((c) {
      if (esCuentaCasa(c)) return false;
      if (esClienteDePrueba(c)) return false;
      if (_enPausa(c, congelados)) return false;
      final ph = pagadoHastaTexto(c['pagado_hasta']);
      return ph == null ||
          (ph.compareTo(hoy) < 0 && ph.compareTo(limite) >= 0);
    }).toList();
  }
  if (ordenar) {
    res.sort((a, b) =>
        ('${a['pagado_hasta']}'.compareTo('${b['pagado_hasta']}')));
  }
  return res;
}

Future<Map<String, dynamic>?> clientePorId(int id) async {
  final rows = await LocalDb.instance.mirrorPorIds('clientes', [id]);
  return rows.isEmpty ? null : rows.first;
}

/// 1.39 (G7-03, nº 45): dígitos del carnet de una fila del
/// espejo (la normalización de la casa: solo dígitos, sobre el
/// valor completo). PURO.
String carnetDigitosDe(Map<String, dynamic> c) =>
    '${c['carnet'] ?? ''}'.replaceAll(_reNoDigito, '');

/// 1.39 (G7-03, nº 45): ¿la fila VIVA releída del espejo sigue
/// siendo recuperable desde la Papelera? Solo si existe y su
/// estado sigue siendo 'inactivo' (ni activa ya, ni cáscara
/// eliminada): la foto en memoria con la que se abrió el
/// diálogo no manda — un pull pudo aplicar la lápida o
/// reactivarla mientras el diálogo estaba abierto. PURO.
bool filaVivaSigueEnPapelera(Map<String, dynamic>? viva) {
  if (viva == null) return false;
  if (esClienteEliminado(viva)) return false;
  return '${viva['estado'] ?? ''}' == 'inactivo';
}

/// 1.39 (G7-03, nº 45): ¿ya existe OTRO cliente VIGENTE con
/// el mismo carnet normalizado (valor completo)? Reactivar
/// al de la Papelera en ese caso crearía dos fichas vigentes
/// con el mismo carnet y pisaría al titular en la unicidad
/// del servidor. Carnet vacío no bloquea (no hay
/// identificador que duplicar). PURO.
/// 1.39 (Hydrogen H2-04, confirmado en adjudicación):
/// «vigente» incluye al CONGELADO — su membresía está en
/// pausa, no dada de baja: su carnet sigue ocupado y al
/// descongelar habría dos fichas activas con el mismo
/// carnet. La redacción original solo contaba 'activo'.
bool otroActivoConMismoCarnet(
    List<Map<String, dynamic>> clientes, int id, String? carnet) {
  final dc = (carnet ?? '').replaceAll(_reNoDigito, '');
  if (dc.isEmpty) return false;
  for (final c in clientes) {
    if ((c['id'] as num?)?.toInt() == id) continue;
    if (esClienteEliminado(c)) continue;
    final est = c['estado'];
    if (!(est == 'activo' || est == 'congelado' || est == null)) {
      continue;
    }
    if (carnetDigitosDe(c) == dc) return true;
  }
  return false;
}

/// 1.39 (G7-03, nº 45): barrido vivo para la Papelera — relee
/// el padrón vigente y dice si otro vigente ya lleva
/// [carnet].
/// 1.39 (Hydrogen H2-04): el barrido mira activos Y
/// congelados; con solo _activos() el congelado ni siquiera
/// llegaba a la función pura. _activos() no se toca: su
/// significado («solo estado activo») manda en todo el
/// padrón.
Future<bool> hayOtroActivoConCarnet(int id, String? carnet) async {
  if ((carnet ?? '').replaceAll(_reNoDigito, '').isEmpty) {
    return false;
  }
  final vigentes = <Map<String, dynamic>>[
    ...await _activos(),
    ...await LocalDb.instance
        .mirrorPorEstado('clientes', 'congelado'),
  ];
  return otroActivoConMismoCarnet(vigentes, id, carnet);
}

/// Últimos pagos de un cliente (del espejo `pagos`).
///
/// v1.3.4 (B1): usa la columna indexada `cliente_id` (idx_pagos_cliente,
/// migración v26) en vez de `mirrorFiltrado` (json_extract → full scan).
/// Mantiene el fallback de filas con columna NULL del patrón de
/// [LocalDb.pagosCortesiaClienteAnio].
Future<List<Map<String, dynamic>>> pagosDe(int clienteId,
    {int limit = 10}) async {
  final d = await LocalDb.instance.db;
  final res = <Map<String, dynamic>>[];
  // 1.32 (H-NULL-2): SIN LIMIT en SQL. El tope se aplicaba sobre
  // la columna `fecha` ANTES de unir el fallback: con más de
  // `limit` pagos, una fila cuya columna fecha quedó NULL (o
  // desfasada del día de negocio) salía del «top» por el ORDER
  // BY de la columna aunque su fecha del JSON fuera la más
  // reciente. El volumen por cliente es acotado: se trae todo,
  // se une con el fallback y el límite se aplica al final, tras
  // ordenar (mismo arreglo que ya cerraba la función).
  final rows = await d.rawQuery(
      'SELECT id, data FROM pagos WHERE cliente_id = ?', [clienteId]);
  for (final r in rows) {
    try {
      res.add({
        ...jsonDecode(r['data'] as String) as Map<String, dynamic>,
        'id': r['id'],
      });
    } catch (e) {
      // 1.50 (A3a-22): la fila ilegible se salta igual que
      // antes, pero con señal (patrón B-07), no en silencio.
      AppLog.error('negocio', 'pagos_de_fila_ilegible', d: '$e');
    }
  }
  // Fallback: filas con columna cliente_id NULL cuyo JSON sí trae el
  // cliente (backfill incompleto o fila escrita por camino viejo).
  final nulos = await d.rawQuery(
      'SELECT id, data FROM pagos WHERE cliente_id IS NULL');
  final vistos = res.map((p) => p['id']).toSet();
  for (final r in nulos) {
    if (vistos.contains(r['id'])) continue;
    try {
      final p = jsonDecode(r['data'] as String) as Map<String, dynamic>;
      if (LocalDb.normalizarTelegramId(p['cliente_id']) == clienteId) {
        res.add({...p, 'id': r['id']});
      }
    } catch (e) {
      // 1.50 (A3a-22): salto con señal, como el bucle principal.
      AppLog.error('negocio', 'pagos_de_fila_ilegible', d: '$e');
    }
  }
  // 1.32 (H-NULL-2): se ordena por el DÍA DE NEGOCIO (Habana) de
  // la fecha del JSON, no por su texto crudo: '2026-11-01T02:30Z'
  // es 31-oct en Cuba y compite como 2026-10-31, no como
  // «noviembre». Desempate por id descendente (el servidor
  // asigna ids crecientes: el mayor es el más reciente) para un
  // orden total y estable entre días iguales.
  res.sort((a, b) {
    final da = fechaNegocioHabana('${a['fecha'] ?? ''}');
    final db2 = fechaNegocioHabana('${b['fecha'] ?? ''}');
    final c = db2.compareTo(da);
    if (c != 0) return c;
    return ((b['id'] as num?) ?? 0).compareTo((a['id'] as num?) ?? 0);
  });
  return res.take(limit).toList();
}

/// Totales de POR VIDA de los pagos reales de un cliente
/// (1.25 T14): el «Resumen 360» de la ficha contaba solo
/// los últimos 10 pagos que carga el historial y los
/// presentaba como totales. Mismo universo que [pagosDe]
/// (con su fallback de columna NULL), sin recorte y sin
/// cortesías (la cortesía no es un pago).
Future<({int n, double total})> totalesPagosCliente(
    int clienteId) async {
  final todos = await pagosDe(clienteId, limit: 100000);
  // Yunque 4 (L5-1): el overlay de anulación de la casa
  // (regla escrita en esPagoAnulado) — este lector quedó
  // fuera y el «de por vida» sumaba el pago anulado hasta
  // que el pull retiraba la fila borrada por el servidor.
  // Sin pagos no hay nada anulable: se ahorra la consulta
  // (la cadena de carga de la ficha es secuencial y cada
  // salto cuenta al abrirla).
  final anuladosCola = todos.isEmpty
      ? const <int>{}
      : await LocalDb.instance.pagosAnuladosEnCola();
  var n = 0;
  var total = 0.0;
  for (final p in todos) {
    if (p['metodo'] == 'cortesia') continue;
    if (esPagoAnulado(p, anuladosCola)) continue;
    n++;
    total += (p['monto'] as num?)?.toDouble() ?? 0;
  }
  return (n: n, total: total);
}

String fmtFecha(String? iso) {
  // 1.28 (M4-A3): fecha ilegible o inventada → '—'. Antes se
  // partía el string sin comprobar: '2026/11/05' lanzaba
  // RangeError en pleno build (ficha inabrible, rejilla de
  // fotos rota) y '05-11-2026' se pintaba cruzada como
  // 2026/11/05.
  final d = fechaIsoEstricta(iso);
  if (d == null) return '—';
  String dos(int n) => n.toString().padLeft(2, '0');
  return '${dos(d.day)}/${dos(d.month)}/${d.year}';
}

/// 1.39 (GC-03): la forma CORTA de [fmtFecha] — dd/mm, sin
/// año — para los sitios donde la fecha compite por una
/// sola línea (el chip de estado de la fila de cliente):
/// con el año, la píldora recortaba la fecha con elipsis
/// de forma sistemática a 360 dp junto al botón de cobro
/// (Directorio, Agregar pago). El año vive en la ficha,
/// que pinta [fmtFecha] completa. Fecha ilegible → '—',
/// como [fmtFecha].
String fmtFechaCorta(String? iso) {
  final d = fechaIsoEstricta(iso);
  if (d == null) return '—';
  String dos(int n) => n.toString().padLeft(2, '0');
  return '${dos(d.day)}/${dos(d.month)}';
}

/// "2026-12-27" → "27 de diciembre" (formato de los mensajes de
/// cumpleaños/regalo; sin año, como en ficha y Cumpleaños).
String fechaLargaCorta(String? iso) {
  if (iso == null || iso.length < 10) return '—';
  const meses = [
    '',
    'enero',
    'febrero',
    'marzo',
    'abril',
    'mayo',
    'junio',
    'julio',
    'agosto',
    'septiembre',
    'octubre',
    'noviembre',
    'diciembre',
  ];
  // 1.28 (M4-A3): parser estricto — DateTime.parse normalizaba
  // fechas inventadas ('2026-02-31' → «3 de marzo»).
  final d = fechaIsoEstricta(iso);
  if (d == null) return '—';
  return '${d.day} de ${meses[d.month]}';
}

/// Regalo de cumpleaños del año en curso guardado al regalar
/// (meta `regalo_cumple_<id>_<año>` = {'anterior': iso,
/// 'nuevo': iso}); null si este año aún no se ha regalado.
Future<Map<String, dynamic>?> regaloCumpleDelAnio(
    int clienteId) async {
  final anio = '${ahoraHabana().year}';
  final crudo = await LocalDb.instance
      .getMeta('regalo_cumple_${clienteId}_$anio');
  if (crudo != null && crudo.isNotEmpty) {
    try {
      final m = jsonDecode(crudo);
      if (m is Map && m['nuevo'] != null) {
        return Map<String, dynamic>.from(m);
      }
    } catch (_) {}
  }
  // Argón Clientes #7: respaldo en el espejo de pagos (la meta
  // local no existe si el regalo se hizo en OTRO teléfono o
  // tras reinstalar: sin respaldo, felicitar desde aquí salía
  // pelado aunque el regalo constaba en los pagos). El
  // «anterior» NO se reconstruye restando 30 días: si el
  // cliente estaba vencido, el regalo sumó desde hoy y esa
  // resta inventa una fecha falsa; sin meta, anterior = null
  // y el mensaje omite la línea «Vencía el».
  try {
    Map<String, dynamic>? mejor;
    for (final p in await LocalDb.instance
        .pagosCortesiaClienteAnio(clienteId, anio)) {
      if (mejor == null ||
          '${p['fecha']}'.compareTo('${mejor['fecha']}') > 0) {
        mejor = p;
      }
    }
    if (mejor != null) {
      final nuevo = '${mejor['pagado_hasta'] ?? ''}';
      if (nuevo.isNotEmpty) {
        return {'anterior': null, 'nuevo': nuevo};
      }
    }
  } catch (_) {}
  return null;
}

/// ── P-GES-86 (Gestión 1.48): regalo por OCURRENCIA, criterio
/// ÚNICO compartido por la pantalla de Cumpleaños y la ficha.
///
/// Antes cada superficie juzgaba «ya regalado» a su manera y
/// con clave de AÑO CIVIL (`regalo_cumple_<id>_<año>`): una
/// ocurrencia a caballo entre diciembre y enero (cumple el
/// 2-ene, regalado el 30-dic) cambiaba de clave al cambiar el
/// año y la MISMA ocurrencia podía regalarse dos veces.
/// Ahora la identidad del regalo es la fecha de la ocurrencia
/// (`regalo_cumple_<id>_<AAAA-MM-DD de la celebración>`), las
/// claves legadas por año se siguen LEYENDO (nunca se pierde
/// un candado ya escrito) y el criterio vive SOLO aquí.

/// Clave del candado de UNA ocurrencia de cumpleaños.
String claveRegaloCumpleOcurrencia(int clienteId, String ocurrenciaIso) =>
    'regalo_cumple_${clienteId}_$ocurrenciaIso';

/// ISO (AAAA-MM-DD) de una fecha de celebración.
String ocurrenciaIsoDe(DateTime fecha) =>
    '${fecha.year.toString().padLeft(4, '0')}-'
    '${fecha.month.toString().padLeft(2, '0')}-'
    '${fecha.day.toString().padLeft(2, '0')}';

/// Ocurrencia que manda «ahora» para una fila de cliente: la
/// celebración vigente en el ciclo actual — la próxima desde
/// [hoy] menos 30 días, para que un regalo dado unos días
/// DESPUÉS del cumpleaños siga atado a ESA ocurrencia y no a
/// la del año siguiente. Null si la fila no trae nacimiento.
DateTime? ocurrenciaCumpleVigente(
    Map<String, dynamic> c, DateTime hoy) {
  final nac = fechaNacDeFila(c);
  if (nac == null) return null;
  final referencia =
      DateTime.utc(hoy.year, hoy.month, hoy.day).subtract(
          const Duration(days: 30));
  return proximoCumple(nac.month, nac.day, referencia);
}

/// Años cuyas claves LEGADAS (`regalo_cumple_<id>_<año>`)
/// pueden guardar el candado de [ocurrenciaIso]: el año de la
/// ocurrencia y, en los bordes dic/ene, el año en que el
/// regalo pudo ESCRIBIRSE con el código viejo (que clavaba el
/// año civil del día del regalo).
List<int> aniosLegadosRegaloCumple(String ocurrenciaIso) {
  final f = DateTime.tryParse(ocurrenciaIso);
  if (f == null) return const [];
  final anios = <int>{f.year};
  if (f.month == 1) anios.add(f.year - 1); // regalado en diciembre
  if (f.month == 12) anios.add(f.year + 1); // regalado tarde, en enero
  return anios.toList();
}

/// Núcleo del criterio ÚNICO de «ya regalado» para una
/// ocurrencia. Devuelve los datos del regalo
/// ({'anterior': …, 'nuevo': …}) o null si esta ocurrencia
/// aún no se regaló. LANZA si una lectura falla: quien decide
/// usa [regaloCumpleOcurrenciaAplicado] (triestado) y nunca
/// interpreta un error como «no regalado».
Future<Map<String, dynamic>?> _regaloCumpleOcurrenciaNucleo(
    int clienteId, String ocurrenciaIso) async {
  final db = LocalDb.instance;
  // 1) Candado por ocurrencia (la clave nueva).
  final crudo =
      await db.getMeta(claveRegaloCumpleOcurrencia(clienteId, ocurrenciaIso));
  final deMeta = _datosRegaloCumple(crudo);
  if (deMeta != null) return deMeta;
  // 2) Candados legados por año civil (escritos por versiones
  //    anteriores): se leen, no se reescriben.
  for (final anio in aniosLegadosRegaloCumple(ocurrenciaIso)) {
    final legado =
        await db.getMeta('regalo_cumple_${clienteId}_$anio');
    final datos = _datosRegaloCumple(legado);
    if (datos != null) return datos;
  }
  // 3) Respaldo en el espejo de pagos (regalo hecho en otro
  //    teléfono o tras reinstalar): una cortesía cuenta SOLO
  //    si su día de negocio cae en la ventana de ESTA
  //    ocurrencia (±45 días), no «cualquiera del año» — dos
  //    ocurrencias distintas nunca comparten respaldo.
  final ocurrencia = DateTime.tryParse(ocurrenciaIso);
  if (ocurrencia != null) {
    final anios = <int>{
      ocurrencia.year,
      for (final a in aniosLegadosRegaloCumple(ocurrenciaIso)) a,
    };
    Map<String, dynamic>? mejor;
    for (final anio in anios) {
      for (final p
          in await db.pagosCortesiaClienteAnio(clienteId, '$anio')) {
        final dia = DateTime.tryParse(
            fechaNegocioHabana('${p['fecha'] ?? ''}'));
        if (dia == null) continue;
        if (dia.difference(ocurrencia).inDays.abs() > 45) continue;
        if (mejor == null ||
            '${p['fecha']}'.compareTo('${mejor['fecha']}') > 0) {
          mejor = p;
        }
      }
    }
    if (mejor != null) {
      final nuevo = '${mejor['pagado_hasta'] ?? ''}';
      if (nuevo.isNotEmpty) return {'anterior': null, 'nuevo': nuevo};
    }
  }
  return null;
}

Map<String, dynamic>? _datosRegaloCumple(String? crudo) {
  if (crudo == null || crudo.isEmpty) return null;
  try {
    final m = jsonDecode(crudo);
    if (m is Map && m['nuevo'] != null) {
      return Map<String, dynamic>.from(m);
    }
  } catch (_) {}
  return null;
}

/// Datos del regalo de UNA ocurrencia, o null si no se ha
/// regalado (o si la lectura falló: para PINTAR, la ficha no
/// distingue; para DECIDIR se usa el triestado de abajo).
Future<Map<String, dynamic>?> regaloCumpleDeOcurrencia(
    int clienteId, String ocurrenciaIso) async {
  try {
    return await _regaloCumpleOcurrenciaNucleo(clienteId, ocurrenciaIso);
  } catch (_) {
    return null;
  }
}

/// Triestado del candado por ocurrencia: true = ya regalado,
/// false = no regalado, null = NO SE PUDO COMPROBAR (el
/// llamador bloquea la aplicación: jamás se regala sobre un
/// «no regalado» inventado). Es EL criterio que comparten la
/// pantalla de Cumpleaños y la ficha (P-GES-86).
Future<bool?> regaloCumpleOcurrenciaAplicado(
    int clienteId, String ocurrenciaIso) async {
  try {
    return await _regaloCumpleOcurrenciaNucleo(clienteId, ocurrenciaIso) !=
        null;
  } catch (_) {
    return null;
  }
}

/// Mensaje de cumpleaños CUANDO el mes ya se regaló este año:
/// mismo cuerpo que componen la ficha y la pantalla de
/// Cumpleaños al regalar (regalo + vencía + nuevo vencimiento).
/// Corrección de campo 1.21 (2026-11-02): la felicitación sola
/// (botón Felicitar y aviso de la Bandeja) salía sin mencionar
/// el regalo ya aplicado ni la nueva fecha; desde ahora, si el
/// regalo existe, TODAS las felicitaciones lo anuncian.
String mensajeCumpleConRegalo({
  required String nombre,
  required String? anteriorIso,
  required String nuevoIso,
}) {
  final buf = StringBuffer()
    ..writeln(
        '📩 Mensaje enviado por el sistema de gestión de Iron Body Gym:')
    ..writeln('¡Feliz cumpleaños, *$nombre*! 🎂🎉')
    ..writeln('Te hemos regalado 1 mensualidad por tu día.');
  if (anteriorIso != null && anteriorIso.length >= 10) {
    buf.writeln('📅 Vencía el: *${fechaLargaCorta(anteriorIso)}*');
    buf.writeln(
        '✅ Nuevo vencimiento: *${fechaLargaCorta(nuevoIso)}*');
    buf.writeln('¡A seguir dándole duro! — Iron Body Gym 💪🔥');
  } else {
    buf.writeln('✅ Válida hasta el: *${fechaLargaCorta(nuevoIso)}*');
    buf.writeln('¡Te esperamos para entrenar! — Iron Body Gym 💪🔥');
  }
  // Yunque 1.34 (C6-3): el regalo de cumpleaños usa el
  // formato de EXCEPCIÓN de Jc (2026-11-01): apertura 📩 y
  // cierre 📲, NO la línea automática común — como ya hacía
  // el _mensajeRegalo de la ficha. Esta función canónica
  // (bandeja y pantalla de Cumpleaños) había quedado con la
  // línea común: dos formatos para el mismo regalo.
  buf.write('📲 _Si vas a responder, escríbenos al 58191577._');
  return buf.toString();
}

/// Etiqueta legible del periodo de un pago: Mensualidad, Semana, etc.
/// Con [detallado] en true incluye el detalle de meses/días
/// ("3 meses", "Personalizado (15 días)").
String etiquetaPeriodo(Map<String, dynamic> p,
    {bool detallado = false}) {
  final periodo = '${p['periodo'] ?? 'mensual'}';
  switch (periodo) {
    case 'semanal':
      return 'Semana';
    case 'quincenal':
      return 'Quincena';
    case 'personalizado':
      if (!detallado) return 'Personalizado';
      final dias = (p['dias'] as num?)?.toInt() ?? 0;
      return 'Personalizado ($dias días)';
    default:
      if (!detallado) return 'Mensualidad';
      final meses = (p['meses'] as num?)?.toInt() ?? 1;
      return meses == 1 ? 'Mensualidad' : '$meses meses';
  }
}

/// true si [remota] es una versión semántica superior a [actual].
/// Compara por componentes numéricos: 1.1.10 > 1.1.2.
/// Ignora build metadata (+xxx) y trata pre-releases (1.2.3-beta) como
/// inferiores a la versión final (1.2.3).
bool esVersionMayor(String remota, String actual) {
  // Quita build metadata (+...) y separa pre-release (-...)
  String nucleo(String v) => v.split('+').first;
  String? preRelease(String v) {
    final n = nucleo(v);
    final idx = n.indexOf('-');
    return idx >= 0 ? n.substring(idx + 1) : null;
  }

  List<int> partes(String v) => nucleo(v)
      .split('-')
      .first
      .split('.')
      .map((p) => int.tryParse(p.replaceAll(_reNoDigito, '')) ?? 0)
      .toList();
  final r = partes(remota);
  final a = partes(actual);
  for (var i = 0; i < r.length || i < a.length; i++) {
    final rv = i < r.length ? r[i] : 0;
    final av = i < a.length ? a[i] : 0;
    if (rv != av) return rv > av;
  }
  // Núcleos iguales: una pre-release es menor que la final.
  final rPre = preRelease(remota);
  final aPre = preRelease(actual);
  if (rPre == null && aPre != null) return true;
  if (rPre != null && aPre == null) return false;
  return false;
}

/// Tiempo relativo legible: "hace 2 horas", "ayer", etc. (v1.0.14)
String tiempoRelativo(String? iso) {
  if (iso == null || iso.isEmpty) return 'Sin accesos registrados';
  try {
    // FIN-15 de Argón (1.20): pared Habana, no la zona del
    // teléfono (mismo blindaje que hace() en tiempo.dart).
    final parseado = DateTime.parse(iso);
    final dt = parseado.isUtc ? aHabana(parseado) : parseado;
    final ahora = ahoraHabana();
    final diff = ahora.difference(dt);
    if (diff.isNegative) return 'ahora mismo';
    if (diff.inMinutes < 1) return 'ahora mismo';
    if (diff.inMinutes < 60) {
      final m = diff.inMinutes;
      return 'hace $m minuto${m == 1 ? '' : 's'}';
    }
    if (diff.inHours < 24) {
      final h = diff.inHours;
      return 'hace $h hora${h == 1 ? '' : 's'}';
    }
    if (diff.inDays == 1) return 'ayer';
    if (diff.inDays < 7) {
      final d = diff.inDays;
      return 'hace $d día${d == 1 ? '' : 's'}';
    }
    if (diff.inDays < 30) {
      final s = (diff.inDays / 7).floor();
      return 'hace $s semana${s == 1 ? '' : 's'}';
    }
    if (diff.inDays < 365) {
      final me = (diff.inDays / 30).floor();
      return 'hace $me mes${me == 1 ? '' : 'es'}';
    }
    final a = (diff.inDays / 365).floor();
    return 'hace $a año${a == 1 ? '' : 's'}';
  } catch (_) {
    return 'Sin accesos registrados';
  }
}

/// Formato de montos en CUP para UI. Los cálculos con división (costo
/// por dosis, margen medio) producen artefactos binarios como
/// 3119.9999999999995 o 1133.3333333333335; sin redondeo se imprimían
/// tal cual en Estadísticas (2026-10-31). Regla: redondeo a centavos
/// y sin ceros de más (3120, 1133.33, 271.11); los enteros se ven
/// igual que antes.
/// 1.36 (136-309/318): compañera de composición de
/// [fmtMonto] — cifra y moneda unidas con ESPACIO DURO
/// (U+00A0): en un párrafo que envuelve, el importe y su
/// moneda nunca se parten entre líneas. Toda cadena de
/// importe compuesta se compone por aquí.
String fmtMontoConMoneda(dynamic m, String moneda) =>
    '${fmtMonto(m)}\u00A0$moneda';

/// 1.49 S-A3 (A3a-12): descomposición en centavos COMPARTIDA
/// por [fmtMonto] y [fmtMontoEditable] (antes duplicada en
/// ambas): (signo, entero, decimales) o null si la entrada no
/// es un número finito. Cada función conserva SU marcador de
/// inválido ('—' al pintar, '' en el campo editable).
({String signo, int entero, int dec})? _partesCentavos(dynamic m) {
  final num? entrada =
      m is num ? m : (m is String ? num.tryParse(m.trim()) : null);
  if (entrada == null) return null;
  final v = entrada.toDouble();
  if (v.isNaN || v.isInfinite) return null;
  // Auditoría 1.21 B-15: componer el texto desde los CENTAVOS
  // enteros en vez de volver a double — (2.675 * 100).round()/100
  // daba 2.67 por el artefacto binario de 2.675.
  final centavos = (v * 100).round();
  return (
    signo: centavos < 0 ? '-' : '',
    entero: centavos.abs() ~/ 100,
    dec: centavos.abs() % 100,
  );
}

/// Decimales cortos de la casa: dos dígitos sin ceros finales
/// ('50' → '5', '05' → '05', '33' → '33'). Compartido A3a-12.
String _decimalesCortos(int dec) {
  var decS = dec.toString().padLeft(2, '0');
  while (decS.endsWith('0')) {
    decS = decS.substring(0, decS.length - 1);
  }
  return decS;
}

String fmtMonto(dynamic m) {
  if (m == null) return '—';
  // Mini Terra (MEDIO): aceptar texto numérico en vez de reventar
  // con TypeError; lo no numérico cae al marcador '—'.
  final partes = _partesCentavos(m);
  if (partes == null) return '—';
  final signo = partes.signo;
  final entero = partes.entero;
  final dec = partes.dec;
  // 1.39 G-E-01: formato de la casa — miles agrupados de 3 en 3
  // con '.' y decimales con ',': 20800 → «20.800»,
  // 1133.33 → «1.133,33», 100.5 → «100,5».
  final enteroTxt = entero.toString();
  final buf = StringBuffer();
  for (var i = 0; i < enteroTxt.length; i++) {
    if (i > 0 && (enteroTxt.length - i) % 3 == 0) buf.write('.');
    buf.write(enteroTxt[i]);
  }
  final enteroFmt = buf.toString();
  if (dec == 0) return '$signo$enteroFmt';
  return '$signo$enteroFmt,${_decimalesCortos(dec)}';
}

/// 1.39 (Argón M2-01): el monto CRUDO para precargar un
/// campo EDITABLE: mismos centavos que [fmtMonto] pero SIN
/// agrupar miles — el texto resultante siempre se puede
/// volver a parsear con [parseMontoEditable]. Precargar
/// con fmtMonto («2.000») y re-parsear como decimal
/// convertía 2.000 CUP en 2.0 al editar un pago sin tocar
/// el monto: corrupción de dinero cazada por Argón.
String fmtMontoEditable(dynamic m) {
  // A3a-12: misma descomposición en centavos que fmtMonto
  // (_partesCentavos); aquí el inválido es '' y no se agrupan
  // miles (el texto debe re-parsearse, M2-01).
  final partes = _partesCentavos(m);
  if (partes == null) return '';
  if (partes.dec == 0) return '${partes.signo}${partes.entero}';
  return '${partes.signo}${partes.entero},${_decimalesCortos(partes.dec)}';
}

/// 1.39 (Argón M2-10): los pagos de un cliente con la
/// COLA fusionada. Un pago recién cobrado sin conexión
/// vive solo en ops_queue (su fila de espejo nace con el
/// pull): quien lee solo el espejo — como hacía el estado
/// de cuenta con mirrorFiltrado — omite el pago que el
/// pagado_hasta optimista ya refleja. La fusión sigue el
/// patrón del lector de recibos: ops pago_mensual
/// pendientes del cliente cuyo op_uuid aún no bajó al
/// espejo, marcadas es_optimista.
Future<List<Map<String, dynamic>>> pagosDeConCola(
    int clienteId) async {
  final espejo = await pagosDe(clienteId, limit: 100000);
  final uuidsEspejo = <String>{
    for (final p in espejo)
      if (p['op_uuid'] != null) '${p['op_uuid']}',
  };
  final out = [...espejo];
  for (final op in await LocalDb.instance.pendingOpsLectura()) {
    final tipoOp = '${op['tipo']}';
    // F1A-19 (1.48): también la mensualidad transportada por
    // inscribir / inscripcion_venta_suplemento (antes la fusión solo
    // admitía pago_mensual y el estado de cuenta de una inscripción
    // offline enseñaba vigencia activa con la sección Pagos vacía).
    if (tipoOp == 'inscribir' ||
        tipoOp == 'inscripcion_venta_suplemento') {
      if (uuidsEspejo.contains('${op['op_uuid']}')) continue;
      try {
        final payload =
            jsonDecode(op['payload'] as String) as Map<String, dynamic>;
        final cli = payload['cliente'];
        final cliMap = cli is Map<String, dynamic> ? cli : null;
        final cidOp = LocalDb.normalizarTelegramId(
            payload['cliente_id'] ?? cliMap?['id'] ?? cliMap?['cliente_id']);
        if (cidOp != clienteId) continue;
        final fechaOp = '${payload['fecha'] ?? ''}'.length >= 10
            ? '${payload['fecha']}'
            : '${op['creada_ts'] ?? ''}';
        out.add({
          'cliente_id': clienteId,
          'fecha': fechaOp.length >= 10
              ? fechaOp.substring(0, 10)
              : fechaOp,
          'periodo': '${cliMap?['periodo'] ?? payload['periodo'] ?? 'mensual'}',
          'meses': (cliMap?['meses'] as num?)?.toInt() ??
              (payload['meses'] as num?)?.toInt() ??
              1,
          if ((cliMap?['dias'] as num?) != null ||
              (payload['dias'] as num?) != null)
            'dias': (cliMap?['dias'] as num?)?.toInt() ??
                (payload['dias'] as num?)?.toInt(),
          'monto': (cliMap?['monto'] as num?)?.toDouble() ??
              (payload['monto'] as num?)?.toDouble() ??
              0,
          'metodo': '${payload['metodo_pago'] ?? payload['metodo'] ?? cliMap?['metodo'] ?? 'efectivo'}',
          if (payload['base'] != null) 'base': payload['base'],
          'op_uuid': op['op_uuid'],
          'es_optimista': true,
          'es_inscripcion': true,
        });
      } catch (_) {}
      continue;
    }
    if (tipoOp != 'pago_mensual') continue;
    if (uuidsEspejo.contains('${op['op_uuid']}')) continue;
    try {
      final payload =
          jsonDecode(op['payload'] as String) as Map<String, dynamic>;
      if (LocalDb.normalizarTelegramId(payload['cliente_id']) !=
          clienteId) {
        continue;
      }
      out.add({
        ...payload,
        'op_uuid': op['op_uuid'],
        'es_optimista': true,
        if ((payload['fecha'] as String? ?? '').length < 10 &&
            '${op['creada_ts'] ?? ''}'.length >= 10)
          'fecha': '${op['creada_ts']}'.substring(0, 10),
      });
    } catch (_) {}
  }
  // El mismo orden que pagosDe: día de negocio Habana
  // descendente, desempate por id descendente.
  out.sort((a, b) {
    final da = fechaNegocioHabana('${a['fecha'] ?? ''}');
    final db2 = fechaNegocioHabana('${b['fecha'] ?? ''}');
    final c = db2.compareTo(da);
    if (c != 0) return c;
    return ((b['id'] as num?) ?? 0).compareTo((a['id'] as num?) ?? 0);
  });
  return out;
}

/// 1.39 (Argón M2-04): días que compra un pago según su
/// período — espejo de `_dias_periodo` del servidor
/// (mensual 30×meses, semanal 7, quincenal 15, diario 1,
/// personalizado sus días). Tolerante: un período
/// desconocido o unos días inválidos caen a la mensualidad
/// en vez de reventar la ficha (el servidor levanta error;
/// aquí el cálculo es un reflejo optimista local).
int diasQueCompraPago(Map<String, dynamic> p) {
  final mesesCrudo = (p['meses'] as num?)?.toInt() ?? 1;
  final meses = mesesCrudo < 1 ? 1 : mesesCrudo;
  switch ('${p['periodo'] ?? 'mensual'}') {
    case 'semanal':
      return 7;
    case 'quincenal':
      return 15;
    case 'diario':
      return 1;
    case 'personalizado':
      final d = (p['dias'] as num?)?.toInt();
      return (d != null && d >= 1) ? d : 30 * meses;
    default:
      return 30 * meses;
  }
}

/// 1.39 (Argón M2-04): la cadena canónica de pagado_hasta
/// (la del servidor, `cadena_pagado_hasta`) replayada sobre
/// filas de pagos LOCALES: orden (fecha, id); por pago,
/// base explícita de la fila si la trae y si no
/// max(cobertura acumulada, fecha); más los días de su
/// período. La fecha de inscripción NO siembra (opción A
/// de Jc, 2026-11-13). Los anulados no cuentan (el
/// servidor los borra; aquí se excluyen por su marca).
/// Null si no queda ningún pago vivo con fecha legible.
String? cadenaPagadoHastaLocal(List<Map<String, dynamic>> pagos) {
  // F1A-02 (1.48): el día es el de NEGOCIO Habana (fechaNegocioHabana),
  // no el substring crudo: una fecha timestamp UTC entraba un día tarde.
  String fechaDe(Map<String, dynamic> p) =>
      fechaNegocioHabana(p['fecha']);

  final vivos = pagos
      .where((p) => p['anulado'] != 1 && p['anulado'] != true)
      .toList()
    ..sort((a, b) {
      final c = fechaDe(a).compareTo(fechaDe(b));
      if (c != 0) return c;
      return ((a['id'] as num?)?.toInt() ?? 0)
          .compareTo((b['id'] as num?)?.toInt() ?? 0);
    });
  String? hasta;
  // F1A-02: bases alcanzables por la propia cadena viva (fechas de
  // pagos vivos y coberturas que la cadena va produciendo). Una base
  // explícita que no es alcanzable así — con predecesores vivos en la
  // cadena — nació de un pago ya anulado/ausente: se ignora y manda
  // max(cobertura, fecha), como si la fila no la trajera. Sin
  // predecesores no hay forma de probar que sea huérfana: se honra
  // (contrato histórico «la base explícita de la fila manda»).
  final alcanzables = <String>{for (final p in vivos) fechaDe(p)};
  var conPredecesor = false;
  for (final p in vivos) {
    final f = fechaDe(p);
    if (fechaIsoEstricta(f) == null) continue;
    final baseCruda = '${p['base'] ?? ''}';
    final baseExplicita =
        baseCruda.length >= 10 ? baseCruda.substring(0, 10) : '';
    final baseValida = baseExplicita.isNotEmpty &&
        fechaIsoEstricta(baseExplicita) != null &&
        (!conPredecesor || alcanzables.contains(baseExplicita));
    final base = baseValida
        ? baseExplicita
        : (hasta != null && hasta.compareTo(f) > 0 ? hasta : f);
    hasta = sumarDiasIso(base, diasQueCompraPago(p));
    alcanzables.add(hasta);
    conPredecesor = true;
  }
  return hasta;
}

/// 1.39 (Argón M2-04): tras encolar anular_pago /
/// editar_pago, el espejo del pago ya refleja el cambio
/// (reflejo atómico de queueOp) pero clientes.pagado_hasta
/// quedaba FANTASMA hasta el pull: la ficha seguía «AL
/// DÍA» y un cobro inmediato apilaba sobre el pago
/// anulado. Esto recomputa el vencimiento local con la
/// cadena canónica y lo escribe en el espejo del cliente;
/// el pull posterior lo confirma o lo corrige. Devuelve
/// el nuevo pagado_hasta (null = sin pagos vivos).
Future<String?> recomputarPagadoHastaLocal(int clienteId) async {
  // F1A-01 (1.48): recomputar sobre espejo + cola (pagosDeConCola):
  // con pagosDe (solo espejo), anular/editar un pago pisaba la
  // extensión optimista de un pago_mensual aún sin sincronizar.
  final pagos = await pagosDeConCola(clienteId);
  final hasta = cadenaPagadoHastaLocal(pagos);
  if (hasta == null) {
    await LocalDb.instance
        .updateMirrorBasico(clienteId, {'pagado_hasta': null});
  } else {
    await LocalDb.instance.updateMirrorPagadoHasta(clienteId, hasta);
  }
  return hasta;
}

/// 1.39 (Argón M2-01): parseo inverso de [fmtMonto] /
/// [fmtMontoEditable]. En el formato de la casa '.' agrupa
/// miles y ',' es el decimal: «2.000» vale 2000 y
/// «1.133,33» vale 1133.33. Un punto que NO agrupa en
/// grupos de 3 se lee como decimal tecleado («2.5»).
double? parseMontoEditable(String texto) {
  var t = texto.trim();
  if (t.isEmpty) return null;
  if (t.contains(',')) {
    t = t.replaceAll('.', '').replaceAll(',', '.');
  } else if (RegExp(r'^-?\d{1,3}(\.\d{3})+$').hasMatch(t)) {
    t = t.replaceAll('.', '');
  }
  final v = double.tryParse(t);
  if (v == null || !v.isFinite) return null;
  return v;
}

/// 1.42 INV-BANDEJA (F3 + X5): parseo de un monto TECLEADO en
/// campos de DINERO donde un separador de miles mal leído
/// cuesta dinero real (confirmar un pago App Plus, fijar
/// precios en Administración). La regla que [parseMontoEditable]
/// no cubre: «1,000» vale MIL, no uno — un único separador
/// (coma o punto) seguido de exactamente 3 dígitos, con la
/// parte entera de 1–3 dígitos y sin cero a la izquierda, es
/// separador de MILES. Con ambos separadores, el último es el
/// decimal y el otro es miles («1.000,50» y «1,000.50» valen
/// 1000.5). Grupos repetidos solo valen como miles si cada
/// grupo tras el primero trae 3 dígitos; cualquier otra forma
/// rara devuelve null (inválido VISIBLE, nunca un 1 silencioso).
/// Función pura.
double? parsearMontoTeclado(String texto) {
  final t = texto.trim().replaceAll(RegExp(r'\s'), '');
  if (t.isEmpty) return null;
  final conComa = t.contains(',');
  final conPunto = t.contains('.');
  String normal;
  if (conComa && conPunto) {
    normal = t.lastIndexOf(',') > t.lastIndexOf('.')
        ? t.replaceAll('.', '').replaceAll(',', '.')
        : t.replaceAll(',', '');
  } else if (conComa || conPunto) {
    final sep = conComa ? ',' : '.';
    final partes = t.split(sep);
    if (partes.length == 2 &&
        partes[1].length == 3 &&
        partes[0].isNotEmpty &&
        partes[0].length <= 3 &&
        !partes[0].startsWith('0')) {
      normal = partes.join();
    } else if (partes.length > 2) {
      if (partes.first.isEmpty ||
          partes.first.length > 3 ||
          partes.skip(1).any((p) => p.length != 3)) {
        return null;
      }
      normal = partes.join();
    } else {
      // YUNQUE 1.42 (D-04, aplicado parcial): un único
      // separador con MÁS de 3 dígitos detrás no es miles
      // (3) ni decimal (≤3, p. ej. «0,500» = 0,5, fijado
      // por el test de F3/X5): es forma rara y devuelve
      // null VISIBLE — antes «1,0000» caía al parseo
      // decimal y devolvía 1,0 en silencio, contra la
      // especificación de esta función.
      if (partes.length == 2 && partes[1].length > 3) {
        return null;
      }
      normal = t.replaceAll(',', '.');
    }
  } else {
    normal = t;
  }
  final v = double.tryParse(normal);
  if (v == null || !v.isFinite) return null;
  return v;
}

/// v1.4.6: línea «Cobró: …» del historial de pagos de la ficha
/// del cliente. `registrado_por` ya viaja en el espejo de pagos
/// (también en las filas optimistas locales aún sin sincronizar).
/// 1.23 (backlog de campo): si falta o viene vacío NO se muestra
/// nada (cadena vacía) — las filas viejas sin cobrador quedan
/// como siempre, sin una línea «No registrado» que no aporta.
String textoCobradoPor(dynamic registradoPor) {
  final s = '${registradoPor ?? ''}'.trim();
  return s.isEmpty ? '' : 'Cobró: $s';
}

/// Nuevo pagado_hasta estimado si se pagan `meses` hoy.
/// Regla del servidor: max(pagado_hasta actual, hoy) + meses*30 días.
String previewHasta(String? pagadoHasta, int meses) =>
    previewHastaDias(pagadoHasta, 30 * meses);

/// Nuevo pagado_hasta estimado sumando `dias` exactos.
///
/// v1.0.14: la base es lo más lejano entre el pagado_hasta actual y la
/// fecha del pago (no "hoy"). Así, si el cliente paga por adelantado,
/// los días restantes no se pierden.
///
/// v1.3.2: parámetro `base` explícito ("siguió viniendo"). Si el cliente
/// estaba vencido y siguió entrenando, el período nuevo se cuenta desde
/// 1.24 Bloque 2 (auditoría de reloj, hallazgo 4): suma `dias`
/// a una fecha de negocio 'AAAA-MM-DD' con aritmética UTC pura,
/// inmune al DST de la zona del teléfono. Sumar un Duration a un
/// DateTime de pared puede caer a las 23:00 del día anterior si
/// en la ventana hay un retroceso de reloj, y la fecha derivada
/// se corre un día (ventanas de «por vencer» que perdían el día
/// límite). Mismo patrón que previewHastaDias ya usaba.
String sumarDiasIso(String fechaIso, int dias) {
  // 1.28 (M4-A3): entrada ilegible → se devuelve SIN tocar
  // (patrón de mesSiguiente). Antes int.parse lanzaba y el
  // llamador (p. ej. el preview de un vale de Premios) lo
  // convertía en un «no se pudo» permanente.
  final base = fechaIsoEstricta(fechaIso);
  if (base == null) return fechaIso;
  final d = base.add(Duration(days: dias));
  return '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
}

/// el vencimiento anterior, no desde hoy.
String previewHastaDias(String? pagadoHasta, int dias,
    {String? fechaPago, String? base}) {
  final fp = fechaPago ?? _hoyIso();
  var b = base ??
      ((pagadoHasta != null && pagadoHasta.compareTo(fp) > 0)
          ? pagadoHasta
          : fp);
  // 1.28 (M4-A3): una base ilegible (pagado_hasta legado mal
  // formado) ya no lanza: se cae a la fecha del pago/hoy, que
  // es la otra base legítima del cálculo. v1.3.2 (Argón #3):
  // la suma va en UTC para que el DST no reste un día.
  if (fechaIsoEstricta(b) == null) b = fp;
  return sumarDiasIso(b, dias);
}

/// Pendiente a entregar salvo entrega EXPLÍCITA. 1.24 Bloque 1
/// (A P-4 de la auditoría pre-1.24): con `entregado = NULL` la
/// versión anterior devolvía false y el dinero desaparecía del
/// pendiente sin que nadie lo entregara (mecanismo candidato de
/// la incidencia «entregado solo» de Gabriel). La convención
/// segura: NULL, 0 y false son pendiente; solo 1/true es
/// entregado — el efectivo jamás se da por rendido sin dato.
bool esPendiente(dynamic v) => v != 1 && v != true;

/// v1.2.4 (Hark): texto de un total de venta con su equivalente en la
/// otra moneda cuando se conoce la tasa (CUP por 1 USD). Regla única para
/// venta, inscripción+venta, venta rápida e historial.
/// v1.8.1 (pedido de Jc 2026-10-23): comprobante de compra de
/// suplemento para WhatsApp, embellecido: emojis funcionales,
/// negritas de WhatsApp, separadores y — si la compra llevó
/// la promo del mes gratis — la NUEVA fecha de vencimiento del
/// cliente (calculada con previewHasta, la misma regla del
/// servidor: max(vencimiento actual, hoy) + 30 días).
/// Función pura: la pantalla solo le pasa los datos.
String textoComprobanteCompra({
  required String nombreProducto,
  required int cantidad,
  required double precio,
  required String moneda,
  required double total,
  required String nombreComprador,
  required String fechaIso,
  bool conPromo = false,
  String? nuevoVencimientoIso,
  bool esFiado = false,
  // 13/25: método y vendedor del recibo completo. Opcionales
  // para no romper a los llamadores viejos: si vienen vacíos,
  // la línea no sale (jamás se inventa un método ni un vendedor).
  String? metodo,
  String? vendedor,
}) {
  // 1.36 H-C3 (136-1048, GF-084): fecha validada con
  // fechaIsoEstricta/fmtFecha; una fecha vacía, corta o
  // inválida cae a «—» (antes substring(0,10) reventaba
  // con fechas cortas y el comprobante entero se perdía).
  String fechaBonita(String iso) {
    final d = fechaIsoEstricta(iso);
    return d == null ? '—' : fmtFecha(iso);
  }

  final buf = StringBuffer()
    ..writeln('🏋️ *IRON BODY GYM* 🏋️')
    ..writeln('🧾 *Comprobante de compra*')
    ..writeln('━━━━━━━━━━━━━━━')
    ..writeln('💊 *Producto:* $nombreProducto')
    ..writeln('🔢 *Cantidad:* $cantidad')
    ..writeln('💵 *Precio:* ${precio.toStringAsFixed(2)} $moneda')
    ..writeln('━━━━━━━━━━━━━━━')
    ..writeln('💰 *TOTAL: ${total.toStringAsFixed(2)} $moneda*')
    ..writeln('━━━━━━━━━━━━━━━')
    ..writeln('👤 *Comprador:* $nombreComprador');
  final metodoTxt = (metodo ?? '').trim();
  if (metodoTxt.isNotEmpty) {
    buf.writeln('💳 *Método:* ${metodoTxt[0].toUpperCase()}'
        '${metodoTxt.substring(1)}');
  }
  final vendedorTxt = (vendedor ?? '').trim();
  if (vendedorTxt.isNotEmpty) {
    buf.writeln('🧑‍🏫 *Vendedor:* $vendedorTxt');
  }
  buf.writeln('📅 *Fecha:* ${fechaBonita(fechaIso)}');
  if (esFiado) {
    buf.writeln('📝 *Estado:* Fiado (pendiente de pago)');
  }
  if (conPromo) {
    buf
      ..writeln('')
      ..writeln('🎁 *¡Promoción aplicada!*')
      ..writeln('✅ 1 mes de mensualidad *GRATIS* sumado a tu cuenta.');
    if (nuevoVencimientoIso != null) {
      buf.writeln(
          '🗓️ *Tu nueva fecha de vencimiento:* ${fechaBonita(nuevoVencimientoIso)}');
    }
  }
  buf
    ..writeln('━━━━━━━━━━━━━━━')
    ..writeln('💪 ¡Gracias por tu compra! A seguir entrenando.');
  // Yunque 1.34 (C6-4): la regla de Jc (2026-11-01) — todo
  // mensaje que la app compone sola cierra con la línea
  // automática; el comprobante de compra no la llevaba.
  buf.write(lineaMensajeAutomatico);
  return buf.toString().trim();
}

String textoTotalVenta(double total, String moneda, double? tasa) {
  final hayTasa = tasa != null && tasa > 0;
  if (moneda == 'USD') {
    // v1.3.1 (Medio #6): si la tasa es 1.0 o menor es la normalización por
    // defecto (tasa no indicada), no mostrar equivalencia falsa "≈ 1 CUP".
    final mostrarCup = hayTasa && tasa > 1.0;
    // Ronda 3-9 #7: equivalencia redondeada a decenas como el resto
    // de la app (precioOficialEn), no truncada a la unidad.
    final cup = precioOficialEn('CUP', total, tasa);
    return '${total.toStringAsFixed(2)} USD'
        '${mostrarCup && cup != null ? ' (≈ ${cup.toStringAsFixed(0)} CUP)' : ''}';
  }
  // ARG136-06: la rama CUP exige lo mismo que la USD —
  // tasa > 1.0. Con la tasa centinela 1.0 («no indicada»)
  // enseñaba una equivalencia falsa «≈ 2000.00 USD».
  return '${total.toStringAsFixed(0)} $moneda'
      '${hayTasa && tasa > 1.0 && moneda == 'CUP' ? ' (≈ ${(total / tasa).toStringAsFixed(2)} USD)' : ''}';
}

/// Precio oficial (USD) expresado en la moneda de la venta.
/// En CUP se convierte con la tasa y se redondea a la decena.
double? precioOficialEn(String moneda, double oficialUsd, double? tasa) {
  if (moneda == 'USD') return oficialUsd;
  if (tasa == null || tasa <= 0 || !tasa.isFinite) return null;
  return ((oficialUsd * tasa) / 10).round() * 10.0;
}

/// Monto en CUP de una venta de suplemento (0 si es en USD u otra moneda).
/// Las ventas en USD se reportan por separado y no entran a los totales CUP.
double totalVentaCup(Map<String, dynamic> v) {
  // Autoauditoría 1.22 #1: moneda nula = CUP, como en
  // idsPendientesEntrega y PagoPendiente. Antes una venta
  // legada sin moneda aparecía entregable pero sumaba 0 al
  // pendiente (asimetría entre la lista y el total).
  // Autoauditoría 1.22 #2 (D2-09): la comparación pasa por el
  // normalizador canónico (LocalDb.monedaDe: trim + mayúsculas,
  // ausente = CUP). Con la comparación exacta, una fila legada
  // con moneda 'usd'/'cup' en minúsculas sumaba 0 en AMBOS
  // totales mientras Historial y Cuentas por cobrar la contaban
  // como CUP: tres cifras distintas para la misma venta.
  if (LocalDb.monedaDe(v) != 'CUP') return 0;
  // A3a-12: el núcleo sin filtro ya vive en
  // totalVentaRegistrado; la gemela solo pone su moneda.
  return totalVentaRegistrado(v);
}

/// Total REGISTRADO de una venta de suplemento, en su propia
/// moneda: prefiere la columna `total` si la fila la trae y
/// solo cae a precio×cantidad si falta. Es la regla de
/// [totalVentaCup]/[totalVentaUsd] sin el filtro de moneda.
/// La usa Cuentas por cobrar (Yunque 1.34, C4-3), que antes
/// recalculaba cantidad×precio en sus totales, en el cobro y
/// en la fila: una venta creada fuera de la app con el total
/// ajustado se mostraba y se SALDABA por otro monto.
double totalVentaRegistrado(Map<String, dynamic> v) {
  final total = (v['total'] as num?)?.toDouble();
  if (total != null) return total;
  final precio = (v['precio'] as num?)?.toDouble() ?? 0;
  final cant = (v['cantidad'] as num?)?.toInt() ?? 0;
  return precio * cant;
}

/// Yunque 2.34 (D-3): predicado ÚNICO de «vencido cobrable»
/// de la ficha. La ficha tenía TRES versiones: el cuerpo
/// excluía la pausa nueva pero no el congelado legado, la
/// barra compacta no excluía ninguna (ofrecía «Renovar»
/// mientras pintaba «En pausa ❄ · el vencimiento no corre»)
/// y el flujo de renovación no tenía guarda. En pausa el
/// vencimiento NO corre: no hay nada cobrable. PURO.
bool clienteVencidoCobrable({
  required bool esCasa,
  required bool pausado,
  required int? dias,
}) =>
    !esCasa && !pausado && dias != null && dias < 0;

/// Yunque 2.34 (E-1): predicado CANÓNICO de fiado pendiente
/// con la forma tolerante de la casa (un flag vale si es 1 o
/// true; el servidor puede entregar bool). Vivía como copia
/// local en Cuentas por cobrar mientras
/// LocalDb.fiadoPendienteDeCliente repetía la comprobación
/// con cast estricto: una venta con `es_fiado` en bool true
/// era deuda en una superficie e invisible en la otra (no
/// avisaba al enviar el cliente a la Papelera). LocalDb no
/// importa este archivo (capas): replica la forma tolerante
/// en línea con un comentario que apunta aquí.
bool esFiadoPendienteVenta(Map<String, dynamic> v) {
  // F1B-12: flag tolerante ÚNICO compartido con localdb
  // (LocalDb.flagTol, que también acepta las formas textuales).
  final esFiado = LocalDb.flagTol(v['es_fiado']);
  if (!esFiado) return false;
  final saldado = LocalDb.flagTol(v['fiado_saldado']);
  return !saldado;
}

/// Ventas de suplementos en CUP del espejo local.
/// Argón P3#2 (parte fiados, REAL): una venta al fiado sin saldar no es
/// ingreso ni pendiente a entregar hasta saldarse, así que queda fuera
/// aquí (y, por tanto, en pendienteEntrega/pendienteArqueo, que usan
/// este helper). Las ventas anuladas NO se filtran: el servidor las
/// borra con DELETE + tombstone, no quedan filas marcadas en el espejo.
/// 1.49 (A5a-02/A5d-07): con [diaDesde]/[diaHasta] la fuente
/// es la ventana de días de negocio (mirrorPorFecha, que
/// ensancha ±1 día y filtra fino por fechaNegocioHabana) en
/// vez del historial completo: los lectores acotados a un
/// día o a una ventana de cierres (Caja del día, Historial
/// de caja) ya filtraban en Dart sobre la lista entera.
/// Sin ventana, la lectura de siempre. El conjunto devuelto
/// para la ventana es el mismo que el filtro en Dart del
/// llamador dejaba pasar: moneda por monedaDe y fuera el
/// fiado sin saldar, como en la vía completa.
Future<List<Map<String, dynamic>>> ventasSuplementosCup(
    {String? diaDesde, String? diaHasta, int? registradoPor}) async {
  final out = <Map<String, dynamic>>[];
  // v61 (P1): filtro por la columna `moneda` (normalizada con
  // monedaDe al poblar, el mismo criterio de la autoauditoría
  // 1.22 #1/#2 en totalVentaCup); el fiado sin saldar no tiene
  // columna y sigue en Dart.
  final enVentana = diaDesde != null && diaHasta != null;
  final fuente = enVentana
      ? await LocalDb.instance.mirrorPorFecha(
          'ventas_suplementos', 'fecha', diaDesde, diaHasta)
      : await LocalDb.instance.ventasSuplementosPorFiltro(
          moneda: 'CUP', registradoPor: registradoPor);
  for (final v in fuente) {
    if (enVentana && LocalDb.monedaDe(v) != 'CUP') continue;
    if (!_esFiadoSinSaldar(v)) {
      out.add(v);
    }
  }
  return out;
}

/// True si la venta es al fiado y aún no está saldada.
/// 1.50 (A3a-19): marcas con la tolerancia única de la casa
/// (LocalDb.flagTol: 1/true/'1'/'true'), como
/// esFiadoPendienteVenta — una marca en texto ya no diverge
/// entre Cuentas por cobrar y los totales de caja.
bool _esFiadoSinSaldar(Map<String, dynamic> v) {
  final esFiado = LocalDb.flagTol(v['es_fiado']);
  final saldado = LocalDb.flagTol(v['fiado_saldado']);
  return esFiado && !saldado;
}

/// corr139-dinero (G10-01/G5-02): venta de suplementos anulada en
/// el espejo (misma marca que leen la comparativa y el resumen de
/// compras: `anulada` 1/true, `anulado` o estado 'anulada').
/// PURO. Aunque el comentario de ventasSuplementosCup diga que el
/// servidor borra las anuladas, el espejo SÍ puede traer filas
/// marcadas y los lectores de pendiente no deben contarlas.
bool esVentaSuplementoAnulada(Map<String, dynamic> v) {
  // 1.50 (A3a-19): marcas con LocalDb.flagTol (también '1'/'true').
  return LocalDb.flagTol(v['anulada']) ||
      LocalDb.flagTol(v['anulado']) ||
      '${v['estado'] ?? ''}' == 'anulada';
}

/// corr139-dinero (G5-02): venta de suplementos cobrada por
/// transferencia — ese dinero va a la cuenta del dueño, nunca es
/// efectivo en gaveta ni «Pendiente a entregar». Sin método
/// (filas legado) se asume efectivo, como en cobradoHoyPorMetodo.
/// PURO.
/// F1A-03 (1.48): lectura filtrada ÚNICA de ventas CUP vivas —
/// ventasSuplementosCup() sin las anuladas (guarda canónica
/// esVentaSuplementoAnulada). Todo agregado/conteo que suma
/// ingreso lee por aquí, para que ningún lector futuro nazca
/// sin la guarda (los lectores de pendiente conservan además
/// sus guardas propias por categoría).
Future<List<Map<String, dynamic>>> ventasSuplementosCupVivas() async =>
    (await ventasSuplementosCup())
        .where((v) => !esVentaSuplementoAnulada(v))
        .toList();

bool esVentaSuplementoTransferencia(Map<String, dynamic> v) =>
    '${v['metodo'] ?? 'efectivo'}'.trim().toLowerCase() ==
    'transferencia';

/// Monto en USD de una venta de suplemento (0 si es en CUP u otra moneda).
/// Las ventas en USD se reportan por separado y no entran a los totales CUP.
double totalVentaUsd(Map<String, dynamic> v) {
  // D2-09: normalizada (ver totalVentaCup).
  if (LocalDb.monedaDe(v) != 'USD') return 0;
  // A3a-12: mismo núcleo compartido que la gemela CUP.
  return totalVentaRegistrado(v);
}

/// Ventas de suplementos en USD del espejo local.
/// Igual que en CUP: fuera las ventas al fiado sin saldar (Argón P3#2).
Future<List<Map<String, dynamic>>> ventasSuplementosUsd(
    {String? diaDesde, String? diaHasta, int? registradoPor}) async {
  final out = <Map<String, dynamic>>[];
  // v61 (P1): por la columna `moneda`, como ventasSuplementosCup.
  // 1.49 (A5a-02/A5d-07): ventana opcional, como en la CUP.
  final enVentana = diaDesde != null && diaHasta != null;
  final fuente = enVentana
      ? await LocalDb.instance.mirrorPorFecha(
          'ventas_suplementos', 'fecha', diaDesde, diaHasta)
      : await LocalDb.instance.ventasSuplementosPorFiltro(
          moneda: 'USD', registradoPor: registradoPor);
  for (final v in fuente) {
    if (enVentana && LocalDb.monedaDe(v) != 'USD') continue;
    if (!_esFiadoSinSaldar(v)) {
      out.add(v);
    }
  }
  return out;
}

/// Monto en USD que representa una op encolada (0 si no aplica).
/// Cuenta las ventas de suplementos en USD aún no sincronizadas.
double _montoUsdOp(Map<String, dynamic> op) {
  final tipo = '${op['tipo']}';
  Map<String, dynamic> payload;
  try {
    payload = jsonDecode(op['payload'] as String) as Map<String, dynamic>;
  } catch (_) {
    return 0;
  }
  // ACT-IMPL-8 (H5.5): el saldo de un fiado en USD. El
  // payload de saldar_fiado_suplemento trae monto y moneda
  // desde la 1.15 V2 (payloadSaldarFiado), así que la op se
  // valora sin leer el espejo; antes valía 0 en USD y 0 en
  // CUP (su gemela CUP exige la fila del espejo) y la fila
  // en cola salía sin monto hasta sincronizar.
  if (tipo == 'saldar_fiado_suplemento') {
    if ('${payload['moneda'] ?? 'CUP'}'.toUpperCase() != 'USD') {
      return 0;
    }
    // F1A-20 (1.48): guarda de método de su gemela CUP — un saldo
    // cobrado por transferencia NO es USD a entregar (va al banco).
    if ('${payload['metodo'] ?? 'efectivo'}' != 'efectivo') return 0;
    return (payload['monto'] as num?)?.toDouble() ?? 0;
  }
  Map<String, dynamic>? venta;
  if (tipo == 'venta_suplemento') {
    venta = payload;
  } else if (tipo == 'inscripcion_venta_suplemento') {
    final v = payload['venta'];
    if (v is Map<String, dynamic>) venta = v;
  }
  if (venta == null) return 0;
  // (M2-A A9) moneda por el normalizador canónico.
  if (LocalDb.monedaDe(venta) != 'USD') return 0;
  // Auditoría 1.22 #5 (X5): un fiado NO es cobro ni pendiente —
  // su gemela CUP (montoEfectivoOp / montoCobradoCupOp) lo
  // anula y el espejo también (_esFiadoSinSaldar); esta vía de
  // cola era la única sin el filtro: una venta USD al fiado
  // registrada offline inflaba el «USD a entregar» y el KPI
  // cobrado hasta que el sync la sustituía por el espejo.
  if (venta['es_fiado'] == 1 || venta['es_fiado'] == true) return 0;
  final precio = (venta['precio'] as num?)?.toDouble() ?? 0;
  final cant = (venta['cantidad'] as num?)?.toInt() ?? 0;
  return precio * cant;
}

/// Precios vigentes (del espejo de ajustes).
Future<Map<String, double>> preciosVigentes() async {
  final aj = await LocalDb.instance.getAjustes();
  // Corrección A2-D2: TODOS los importes con el lector
  // tolerante (la nota de la auditoría pedía normalizar
  // 'mensualidad' junto a la fuente de menores; el resto
  // de claves comparte el mismo blob editable fuera de la
  // app y el mismo riesgo de llegar como texto).
  return {
    'mensual': montoAjusteTolerante(aj['mensualidad']) ?? 2000,
    // (M2-A A6) fuente ÚNICA del precio de menores: el tipo
    // 'menores' del blob manda; la clave fija es respaldo.
    'menores': precioMenoresDesdeAjustes(aj),
    'transfer': montoAjusteTolerante(aj['transferencia']) ?? 2500,
    'diario': montoAjusteTolerante(aj['pago_diario']) ?? 200,
    'semanal': montoAjusteTolerante(aj['pago_semanal']) ?? 600,
    'quincenal': montoAjusteTolerante(aj['pago_quincenal']) ?? 1200,
  };
}

/// v1.3.2 (Argón #4) + Fase A 2026-10-25 (A1): método de un pago
/// diario del espejo. Las filas viejas (sin columna/método en el
/// JSON) son efectivo: la UI de diarios siempre fue solo efectivo
/// y el método explícito solo existe desde esta versión. Una fila
/// con método distinto de 'efectivo' NO es pendiente a entregar.
bool esPagoDiarioEfectivo(Map<String, dynamic> d) {
  final m = d['metodo'];
  if (m == null) return true;
  return '$m' == 'efectivo';
}

/// 1.49 (A3a-11): LA tarifa de mensualidad de una op
/// encolada, única para las gemelas [montoEfectivoOp]
/// (pendiente en efectivo) y [montoCobradoCupOpConPrecios]
/// (KPI cobrado): cada una copiaba el cuerpo con sus
/// variantes y la divergencia era cuestión de tiempo.
/// Los modos son EXPLÍCITOS, no implícitos:
/// - [esCasa]: Cuenta a la Casa → 0 (la vía cobrado la
///   pasa; la de efectivo la corta en sus llamadores —
///   inscribir con cuenta_casa ni llega a la tarifa).
/// - [soloEfectivo]: vía del pendiente — un método que no
///   sea efectivo vale 0 y la tarifa base es la de
///   efectivo; la vía cobrado valora la transferencia con
///   su tarifa propia.
/// El orden de guardas es el de AMBAS copias: Casa, método
/// (soloEfectivo), monto real del payload (1.15 M2e-02:
/// manda sobre la tarifa estándar — cubre especiales,
/// como los 1000 en efectivo de Kevin), periodos sin
/// tarifa propia (personalizado / tipo: → solo vale el
/// monto real, ya descartado arriba), tarifas por
/// periodo, menores y tarifa base por método.
double _tarifaMensualidadOp(
  Map<String, double> pr, {
  required String periodo,
  required int meses,
  required String metodo,
  required double? montoManual,
  required String? tipoId,
  required bool esCasa,
  required bool soloEfectivo,
}) {
  if (esCasa) return 0;
  if (soloEfectivo && metodo != 'efectivo') return 0;
  if (montoManual != null) return montoManual;
  if (periodo == 'personalizado') return 0;
  if (periodo.startsWith('tipo:')) return 0;
  if (periodo == 'semanal') return pr['semanal']!;
  if (periodo == 'quincenal') return pr['quincenal']!;
  if (tipoId == 'menores') return pr['menores']! * meses;
  final unit = (!soloEfectivo && metodo == 'transferencia')
      ? pr['transfer']!
      : pr['mensual']!;
  return unit * meses;
}

/// Monto en efectivo que representa una op encolada (0 si no aplica).
/// Solo cuenta lo que el entrenador cobró en efectivo y aún no entrega.
/// Pública (sin guion bajo) para poder testearla sin BD: los tests
/// le pasan ops falsas y un mapa de precios.
double montoEfectivoOp(
    Map<String, dynamic> op, Map<String, double> pr) {
  final tipo = '${op['tipo']}';
  Map<String, dynamic> payload;
  try {
    payload = jsonDecode(op['payload'] as String) as Map<String, dynamic>;
  } catch (_) {
    return 0;
  }
  // v1.3.2 (Argón #4): si ya está entregado (dueño), no suma al pendiente.
  if (payload['entregado'] == true || payload['entregado'] == 1) {
    return 0;
  }
  // 1.49 (A3a-11): la tarifa vive en _tarifaMensualidadOp
  // (modo soloEfectivo, sin guarda Casa: aquí la Casa se
  // corta en cada llamador, como antes).
  double mensualidad(String periodo, int meses, String metodo,
          double? montoManual, String? tipoId) =>
      _tarifaMensualidadOp(pr,
          periodo: periodo,
          meses: meses,
          metodo: metodo,
          montoManual: montoManual,
          tipoId: tipoId,
          esCasa: false,
          soloEfectivo: true);

  if (tipo == 'pago_mensual') {
    return mensualidad(
        '${payload['periodo'] ?? 'mensual'}',
        (payload['meses'] as num?)?.toInt() ?? 1,
        '${payload['metodo'] ?? 'efectivo'}',
        (payload['monto'] as num?)?.toDouble(),
        payload['tipo_id'] as String?);
  }
  if (tipo == 'inscribir') {
    // Yunque B (YB-DIN-01): la inscripción de una Cuenta a la
    // Casa no cobra nada: su payload no trae dinero, solo la
    // marca cuenta_casa. Sin este corte caía en los defaults
    // y se valoraba como una mensualidad de 2000 a entregar.
    if (payload['cuenta_casa'] == 1 || payload['cuenta_casa'] == true) {
      return 0;
    }
    // v1.3.9 (Bug 2): si fue por transferencia no es efectivo a entregar.
    if ('${payload['metodo_pago'] ?? 'efectivo'}' == 'transferencia') return 0;
    return mensualidad(
        '${payload['periodo'] ?? 'mensual'}',
        (payload['meses'] as num?)?.toInt() ?? 1,
        'efectivo',
        (payload['monto'] as num?)?.toDouble(),
        payload['tipo_id'] as String?);
  }
  if (tipo == 'pago_diario') {
    // 1.14 (D17): un diario por transferencia no es efectivo a
    // entregar. Sin método (ops viejas) se asume efectivo, como
    // la UI de diarios, que hoy es solo efectivo.
    if ('${payload['metodo'] ?? 'efectivo'}' != 'efectivo') return 0;
    // Auditoría 1.21 B-10: si el payload trae el total cobrado,
    // manda el snapshot — valorar al precio VIGENTE revalúa
    // dinero ya cobrado si el dueño cambia el precio del diario
    // con ops en cola.
    final totalOp = (payload['total'] as num?)?.toDouble();
    if (totalOp != null) return totalOp;
    final cant = (payload['cantidad'] as num?)?.toInt() ?? 0;
    return cant * pr['diario']!;
  }
  // v1.3.2 (Argón #4): ventas de suplementos en CUP suman al pendiente.
  // 1.15 (M2e-01, verificado: mismo hueco que montoCobradoCupOp):
  // un fiado no es efectivo en mano, no suma al pendiente.
  if (tipo == 'venta_suplemento') {
    // (M2-A A9) moneda por el normalizador canónico.
    if (LocalDb.monedaDe(payload) != 'CUP') return 0;
    if (payload['es_fiado'] == 1 || payload['es_fiado'] == true) return 0;
    final cant = (payload['cantidad'] as num?)?.toDouble() ?? 0;
    final precio = (payload['precio'] as num?)?.toDouble() ?? 0;
    return cant * precio;
  }
  // v1.8.0: venta de servicio en efectivo suma al pendiente (Casa y
  // transferencia no; el reverso encolado no se neta aquí — se neta al
  // espejarse la fila de reverso en servicio_ventas, como con las
  // anulaciones de suplementos).
  if (tipo == 'venta_servicio') {
    if (payload['casa'] == true) return 0;
    if ('${payload['metodo'] ?? 'efectivo'}' != 'efectivo') return 0;
    final cant = (payload['cantidad'] as num?)?.toDouble() ?? 0;
    final precio = (payload['precio_unitario'] as num?)?.toDouble() ?? 0;
    return cant * precio;
  }
  if (tipo == 'inscripcion_venta_suplemento') {
    // Fase A 2026-10-25 (hallazgo A): la pantalla ya envía el
    // método real en 'metodo_pago' (commit 15db85f); leerlo como
    // hace 'inscribir'. Una inscripción+venta por transferencia
    // va directo a la cuenta del dueño y NO suma al pendiente en
    // efectivo: ni la mensualidad ni la venta. Sin método (ops
    // viejas) se asume efectivo, como antes.
    final metodoPago = '${payload['metodo_pago'] ?? 'efectivo'}';
    double t = 0;
    final c = payload['cliente'];
    if (c is Map<String, dynamic>) {
      t += mensualidad(
          '${c['periodo'] ?? 'mensual'}',
          (c['meses'] as num?)?.toInt() ?? 1,
          metodoPago,
          (c['monto'] as num?)?.toDouble(),
          c['tipo_id'] as String?);
    }
    final v = payload['venta'];
    if (v is Map<String, dynamic>) {
      // 1.23 (Delta Argón 3ª#6): la guarda de fiado que sí tenía
      // la rama venta_suplemento faltaba aquí — un suplemento
      // fiado dentro de la inscripción no es efectivo en mano.
      if (v['es_fiado'] == 1 || v['es_fiado'] == true) {
        // fiado: la venta no suma; la mensualidad ya sumó arriba.
      } else if (metodoPago == 'efectivo' &&
          LocalDb.monedaDe(v) == 'CUP') {
        final cant = (v['cantidad'] as num?)?.toDouble() ?? 0;
        final precio = (v['precio'] as num?)?.toDouble() ?? 0;
        t += cant * precio;
      }
    }
    return t;
  }
  // 1.15 V2: cobro de un fiado. Espejo de montoCobradoCupOp para el
  // pendiente CUP: SOLO el efectivo suma (la transferencia va
  // directo a la cuenta del dueño y no queda por entregar).
  // Sin 'metodo' (ops viejas, anteriores al selector de la 1.15)
  // se asume efectivo, igual que el servidor. El monto y la
  // moneda viajan en el payload desde la 1.15: esta función es
  // síncrona y no puede leer la venta del espejo (eso lo hace
  // montoCobradoCupOp); una op vieja sin monto vale 0 aquí y el
  // pull la confirma en el espejo.
  if (tipo == 'saldar_fiado_suplemento') {
    if ('${payload['metodo'] ?? 'efectivo'}' != 'efectivo') return 0;
    if (LocalDb.monedaDe(payload) != 'CUP') {
      return 0;
    }
    return (payload['monto'] as num?)?.toDouble() ?? 0;
  }
  return 0;
}
/// Suma lo cobrado en efectivo según [montoEfectivoOp].
Future<double> montoEfectivoOps(List<Map<String, dynamic>> ops) async {
  final pr = await preciosVigentes();  double total = 0;
  for (final op in ops) {
    total += montoEfectivoOp(op, pr);
  }
  return total;
}

/// 1.15 (M2e-02): ¿el cliente del espejo es Cuenta a la Casa? Sin
/// fila, sin id interpretable o sin espejo legible → false (se
/// conserva el comportamiento viejo, no se rompe el KPI).
Future<bool> _esCuentaCasaEspejo(dynamic clienteId) async {
  final id =
      clienteId is num ? clienteId.toInt() : int.tryParse('$clienteId');
  if (id == null || id <= 0) return false;
  try {
    final filas = await LocalDb.instance.mirrorPorIds('clientes', [id]);
    if (filas.isEmpty) return false;
    final casa = filas.first['cuenta_casa'];
    return casa == 1 || casa == true;
  } catch (e) {
    // Auditoría 1.21 B-07: el fallo degradaba en silencio a
    // «no Casa» y el pago sumaba a precio completo en el KPI.
    // Se conserva el false (no romper el KPI) pero queda señal.
    AppLog.error('negocio', 'casa_espejo_fallo', d: '$e');
    return false;
  }
}

/// Ronda 3-9 #2 (CRÍTICO): ¿el pago es de una Cuenta a la Casa?
/// Casa nunca suma en ingresos ni paga comisión, aunque tenga
/// pagos registrados (p. ej. pagó antes de pasar a Casa). Se
/// comprueba la marca propia de la fila y el conjunto de
/// cuentas Casa (una sola lectura por llamada que suma).
bool _esPagoCasa(Map<String, dynamic> p, Set<int> casas) {
  if (p['casa'] == 1 || p['casa'] == true) return true;
  final cid = p['cliente_id'];
  if (cid is num) return casas.contains(cid.toInt());
  if (cid is String) {
    final n = int.tryParse(cid);
    if (n != null) return casas.contains(n);
  }
  return false;
}

/// Fachada pública de [_esPagoCasa] para los lectores de
/// dinero de otros módulos (ARG136-02: el reporte C5 de
/// bloque2_resto la necesita sin duplicar la regla).
bool esPagoCasa(Map<String, dynamic> p, Set<int> casas) =>
    _esPagoCasa(p, casas);

/// 1.23 (auditoría extra #6): ¿este pago del espejo está anulado
/// a efectos de dinero? Dos fuentes, cualquiera basta:
/// - la marca del propio JSON (`anulado`): la pone la marca
///   optimista al encolar `anular_pago` (o el servidor el día que
///   la traiga; hoy el servidor BORRA la fila al anular).
/// - [anuladosEnCola]: ids con anulación viva en la cola de este
///   teléfono (LocalDb.pagosAnuladosEnCola). Es la fuente que
///   SOBREVIVE a un pull previo a la aplicación de la op, porque
///   el pull reescribe `data` pero nunca toca ops_queue.
/// Los lectores que SUMAN dinero deben saltar estas filas: sin
/// esto, un pago anulado seguía contando en ingresos, caja y
/// nómina hasta que el pull retiraba la fila del espejo.
bool esPagoAnulado(Map<String, dynamic> p, Set<int> anuladosEnCola) {
  // F1E-01: la réplica de auditoría y esta función comparten
  // contrato: el flag también vale como texto '1'.
  if (p['anulado'] == 1 || p['anulado'] == true || p['anulado'] == '1') {
    return true;
  }
  final id = p['id'];
  if (id is num) return anuladosEnCola.contains(id.toInt());
  if (id is String) {
    final n = int.tryParse(id);
    if (n != null) return anuladosEnCola.contains(n);
  }
  return false;
}

/// PURO (1.38 · ARGON-137 M4): la parte de SUPLEMENTO de
/// una op inscripcion_venta_suplemento, valorada EXACTO
/// como la valora montoCobradoCupOp en su rama compuesta:
/// 0 si no hay venta, si es fiada o si no es en CUP; si
/// no, cantidad × precio. El suplemento se cobra SIEMPRE
/// en efectivo (D-04: «el suplemento se cobra aparte, en
/// efectivo»), aunque la inscripción vaya por
/// transferencia — por eso Pago lo desglosa en su propio
/// cobro en efectivo en vez de imputarlo al método de la
/// inscripción.
double suplementoDeInscripcionVentaOp(
    Map<String, dynamic> payload) {
  final v = payload['venta'];
  if (v is! Map<String, dynamic>) return 0;
  if (v['es_fiado'] == 1 || v['es_fiado'] == true) return 0;
  if (LocalDb.monedaDe(v) != 'CUP') return 0;
  final cant = (v['cantidad'] as num?)?.toDouble() ?? 0;
  final precio = (v['precio'] as num?)?.toDouble() ?? 0;
  return cant * precio;
}

/// v1.3.3: monto en CUP cobrado que representa una op encolada.
/// Como [montoEfectivoOp] pero SIN filtrar por método de pago ni por
/// entrega: para el KPI "Total cobrado" de Actividad reciente.
/// Sigue la misma regla de precios que el servidor (_precio_metodo).
Future<double> montoCobradoCupOp(Map<String, dynamic> op) async {
  final pr = await preciosVigentes();
  return montoCobradoCupOpConPrecios(op, pr);
}

/// ACT-IMPL-18: la misma valoración con los precios YA
/// leídos: quien valora MUCHAS ops seguidas (la fusión de
/// Actividad) lee los precios UNA vez y los pasa, en vez de
/// releerlos por op. Mismo cuerpo, mismos resultados.
///
/// ACT-153 R-03: la valoración EN LOTE — quien valora la
/// cola entera puede precargar, con DOS lecturas del espejo,
/// el conjunto de clientes Casa ([casasPrecargadas]) y las
/// ventas a saldar ([ventasPrecargadas]) y pasarlo: la
/// función deja de leer el espejo por op (antes: una lectura
/// por cobro para la guarda Casa y una por saldo de fiado).
/// Con el parámetro presente, la ausencia en el conjunto o
/// en el mapa ES la respuesta (sin fila = no Casa / venta
/// inexistente = 0), con la misma normalización de id que
/// [_esCuentaCasaEspejo] (num o texto; ≤0 o ilegible = no).
/// Sin el parámetro, el comportamiento de siempre: lectura
/// por op. Los demás llamadores no cambian.
Future<double> montoCobradoCupOpConPrecios(
    Map<String, dynamic> op, Map<String, double> pr,
    {Set<int>? casasPrecargadas,
    Map<int, Map<String, dynamic>>? ventasPrecargadas}) async {
  final tipo = '${op['tipo']}';
  Map<String, dynamic> payload;
  try {
    payload =
        jsonDecode(op['payload'] as String) as Map<String, dynamic>;
  } catch (_) {
    return 0;
  }

  // R-03: la guarda Casa resuelta contra la precarga cuando
  // viene; si no, la lectura por op de siempre.
  Future<bool> esCasaDe(dynamic clienteId) async {
    final precargadas = casasPrecargadas;
    if (precargadas != null) {
      final id =
          clienteId is num ? clienteId.toInt() : int.tryParse('$clienteId');
      return id != null && id > 0 && precargadas.contains(id);
    }
    return _esCuentaCasaEspejo(clienteId);
  }

  // 1.49 (A3a-11): la tarifa vive en _tarifaMensualidadOp
  // (modo cobrado: valora transferencia con su tarifa y
  // aplica la guarda Casa que cada llamador resuelve).
  double mensualidad(String periodo, int meses, String metodo,
          double? montoManual, String? tipoId,
          {bool esCasa = false}) =>
      _tarifaMensualidadOp(pr,
          periodo: periodo,
          meses: meses,
          metodo: metodo,
          montoManual: montoManual,
          tipoId: tipoId,
          esCasa: esCasa,
          soloEfectivo: false);

  if (tipo == 'pago_mensual' || tipo == 'pago' || tipo == 'mensual') {
    return mensualidad(
        '${payload['periodo'] ?? 'mensual'}',
        (payload['meses'] as num?)?.toInt() ?? 1,
        '${payload['metodo'] ?? 'efectivo'}',
        (payload['monto'] as num?)?.toDouble(),
        payload['tipo_id'] as String?,
        esCasa: payload['casa'] == true ||
            await esCasaDe(payload['cliente_id']));
  }
  if (tipo == 'inscribir') {
    // v1.3.9 (Bug 2): usar el método de pago del payload (fallback 'efectivo'
    // para ops viejas). El precio por transferencia difiere del efectivo.
    return mensualidad(
        '${payload['periodo'] ?? 'mensual'}',
        (payload['meses'] as num?)?.toInt() ?? 1,
        '${payload['metodo_pago'] ?? 'efectivo'}',
        (payload['monto'] as num?)?.toDouble(),
        payload['tipo_id'] as String?,
        // Yunque B (YB-DIN-01): la marca que el payload Casa
        // real trae es cuenta_casa (sin casa ni cliente_id):
        // sin ella, esCasa salía false y se contaban 2000.
        esCasa: payload['cuenta_casa'] == 1 ||
            payload['cuenta_casa'] == true ||
            payload['casa'] == true ||
            await esCasaDe(payload['cliente_id']));
  }
  if (tipo == 'pago_diario' || tipo == 'diario') {
    // B-10 (1.21): snapshot del payload antes que precio vigente.
    final totalOp = (payload['total'] as num?)?.toDouble();
    if (totalOp != null) return totalOp;
    final cant = (payload['cantidad'] as num?)?.toInt() ?? 0;
    return cant * pr['diario']!;
  }
  if (tipo == 'venta_suplemento') {
    if ('${payload['moneda'] ?? 'CUP'}'.toUpperCase() != 'CUP') return 0;
    // 1.15 (M2e-01): un fiado no es cobro: no hay dinero en mano.
    if (payload['es_fiado'] == 1 || payload['es_fiado'] == true) return 0;
    final cant = (payload['cantidad'] as num?)?.toDouble() ?? 0;
    final precio = (payload['precio'] as num?)?.toDouble() ?? 0;
    return cant * precio;
  }
  if (tipo == 'saldar_fiado_suplemento') {
    // 1.15 (M2e-01): la op no trae monto (solo venta_id + fecha):
    // se lee la venta del espejo. Sin fila (aún no sincronizada
    // la venta original) no se puede valorar: 0, el pull lo
    // confirmará. Solo CUP entra al KPI CUP.
    final ventaId = (payload['venta_id'] as num?)?.toInt();
    if (ventaId == null) return 0;
    try {
      // ACT-153 R-03: con la precarga, la venta sale del
      // mapa (ausente = sin fila = 0, como la lectura por
      // op); sin ella, la lectura del espejo de siempre.
      Map<String, dynamic>? v;
      final precargadas = ventasPrecargadas;
      if (precargadas != null) {
        v = precargadas[ventaId];
        if (v == null) return 0;
      } else {
        final filas = await LocalDb.instance
            .mirrorPorIds('ventas_suplementos', [ventaId]);
        if (filas.isEmpty) return 0;
        v = filas.first;
      }
      // (M2-A A9) monedaDe: ausente = CUP, como totalVentaCup —
      // la comparación exacta devolvía 0 para una venta legada
      // sin moneda que su gemela CUP sí valora.
      if (LocalDb.monedaDe(v) != 'CUP') return 0;
      // F1A-03: una venta anulada no se valora al saldar su fiado.
      if (esVentaSuplementoAnulada(v)) return 0;
      return totalVentaCup(v);
    } catch (_) {
      return 0;
    }
  }
  if (tipo == 'inscripcion_venta_suplemento') {
    // 1.14 (D17): el precio de la mensualidad sigue el método real
    // (Fase A lo envía en 'metodo_pago'). Antes se forzaba
    // 'efectivo' y una inscripción+venta por transferencia se
    // infravaloraba (2000 en vez de 2500) en el desglose de
    // pendientes y en Actividad. La venta sí se suma con cualquier
    // método: esto es total cobrado, no solo efectivo.
    final metodoPago = '${payload['metodo_pago'] ?? 'efectivo'}';
    double t = 0;
    final c = payload['cliente'];
    if (c is Map<String, dynamic>) {
      t += mensualidad(
          '${c['periodo'] ?? 'mensual'}',
          (c['meses'] as num?)?.toInt() ?? 1,
          metodoPago,
          (c['monto'] as num?)?.toDouble(),
          c['tipo_id'] as String?,
          // ACT-IMPL-8 (H5.6): la rama compuesta ignoraba la
          // Cuenta a la Casa y sumaba una mensualidad que no
          // se cobró; pago_mensual e inscribir sí pasan la
          // marca (payload y espejo), esta también.
          esCasa: c['cuenta_casa'] == 1 ||
              c['cuenta_casa'] == true ||
              c['casa'] == true ||
              payload['cuenta_casa'] == 1 ||
              payload['cuenta_casa'] == true ||
              await esCasaDe(
                  c['cliente_id'] ?? payload['cliente_id']));
    }
    final v = payload['venta'];
    if (v is Map<String, dynamic>) {
      // 1.23 (Delta Argón 3ª#6): guarda de fiado, espejo de la de
      // montoEfectivoOp — lo fiado no es cobrado aunque viaje
      // dentro de una inscripción.
      if (v['es_fiado'] == 1 || v['es_fiado'] == true) {
        // fiado: no suma al total cobrado.
      } else if (LocalDb.monedaDe(v) == 'CUP') {
        final cant = (v['cantidad'] as num?)?.toDouble() ?? 0;
        final precio = (v['precio'] as num?)?.toDouble() ?? 0;
        t += cant * precio;
      }
    }
    return t;
  }
  // v1.8.0: venta de servicio cobrada (cualquier método; Casa = 0
  // porque su precio snapshot es 0).
  if (tipo == 'venta_servicio') {
    if (payload['casa'] == true) return 0;
    final cant = (payload['cantidad'] as num?)?.toDouble() ?? 0;
    final precio = (payload['precio_unitario'] as num?)?.toDouble() ?? 0;
    return cant * precio;
  }
  return 0;
}

/// v1.3.3: monto en USD cobrado que representa una op encolada
/// (ventas de suplementos). Para el KPI "Total cobrado" de Actividad.
double montoCobradoUsdOp(Map<String, dynamic> op) => _montoUsdOp(op);

/// Cierre 1.23 (D-02): ¿la venta de una op `saldar_fiado_suplemento`
/// ya figura saldada en el espejo? Al saldar, la UI marca la fila
/// espejo en la misma transacción que encola la op
/// (LocalDb.marcarFiadoSaldado: es_fiado=0 y fecha del cobro),
/// pero la fila conserva el op_uuid de la VENTA original — el
/// cruce B-03 por uuidsEspejo no descarta la op de saldo y los
/// lectores que suman espejo + cola (cobradoHoyPorMetodo,
/// miTurnoHoy, pendienteEntrega) contaban el mismo cobro dos
/// veces. El criterio es el del propio bucle espejo: la venta ya
/// no es «fiado sin saldar» (es_fiado=0, o fiado_saldado=1 si el
/// pull ya confirmó el saldo). Sin fila en el espejo, o si sigue
/// al fiado (un pull previo a la aplicación de la op reescribe
/// el JSON con es_fiado=1), la op aporta como siempre.
Future<bool> _fiadoDeOpYaSaldadoEnEspejo(
    Map<String, dynamic> payload) async {
  final ventaId = (payload['venta_id'] as num?)?.toInt();
  if (ventaId == null) return false;
  try {
    final filas = await LocalDb.instance
        .mirrorPorIds('ventas_suplementos', [ventaId]);
    if (filas.isEmpty) return false;
    return !_esFiadoSinSaldar(filas.first);
  } catch (_) {
    return false;
  }
}

/// 1.49 (A3a-04): LA foto única de entradas de los lectores
/// de pendiente. [resumenPendienteEntrega] compone
/// pendienteEntrega + pendienteEntregaUsd + pendienteArqueo
/// y cada lector releía por su cuenta espejo, cola y
/// anulados: tres fotos del mismo instante que podían
/// divergir si un sync aterrizaba entre lector y lector.
/// La foto carga UNA vez cada lista compartida y los tres
/// lectores la consumen (parámetro fotoPre, opcional: sin
/// foto cada lector lee como siempre). Los filtros y
/// operandos de cada lector NO cambian: solo la fuente de
/// las listas, que es la misma consulta con los mismos
/// argumentos. Lo que cada lector lee por su cuenta y no
/// se comparte (preciosVigentes, adelantosEnPendiente y
/// contribucionLibroC1, que ya reciben cubiertosPre) queda
/// como estaba.
class FotoPendiente {
  const FotoPendiente({
    required this.pagos,
    required this.diarios,
    required this.ventasCup,
    required this.ventasUsd,
    required this.servicios,
    required this.liquidaciones,
    required this.opsPendientes,
    required this.anuladosCola,
  });

  /// Espejo `pagos` del entrenador (mirrorFiltrado por
  /// telegram_user_id, la consulta de ambos lectores CUP).
  final List<Map<String, dynamic>> pagos;

  /// Espejo `pagos_diarios` del entrenador (sin precorte
  /// crudo: _diariosEspejoDe, A3a-21).
  final List<Map<String, dynamic>> diarios;

  /// ventasSuplementosCup() tal cual (espejo + overlay).
  final List<Map<String, dynamic>> ventasCup;

  /// ventasSuplementosUsd() tal cual.
  final List<Map<String, dynamic>> ventasUsd;

  /// servicioVentasPorFiltro(responsable + efectivo), la
  /// consulta de pendienteEntrega y pendienteArqueo.
  final List<Map<String, dynamic>> servicios;

  /// Espejo `liquidaciones_caja` entero (los lectores lo
  /// recorren filtrando por entrenador en Dart).
  final List<Map<String, dynamic>> liquidaciones;

  /// pendingOpsLectura() tal cual.
  final List<Map<String, dynamic>> opsPendientes;

  /// pagosAnuladosEnCola() tal cual.
  final Set<int> anuladosCola;
}

/// 1.50 (A3a-21): diarios del espejo de UN entrenador SIN el
/// precorte SQL por `registrado_por` crudo — doctrina F1A-22
/// (la de diariosDeHoy): mirrorFiltrado compara el valor crudo
/// del JSON y un id que viajó como texto no casaba con el
/// entero, infracuenta la gaveta. Se lee la tabla y se filtra
/// en Dart con normalizarTelegramId.
Future<List<Map<String, dynamic>>> _diariosEspejoDe(
    int? telegramId) async {
  final todos = await LocalDb.instance.allMirror('pagos_diarios');
  if (telegramId == null) return todos;
  return todos
      .where((d) =>
          LocalDb.normalizarTelegramId(d['registrado_por']) ==
          telegramId)
      .toList();
}

Future<FotoPendiente> _cargarFotoPendiente(int telegramId) async {
  final db = LocalDb.instance;
  return FotoPendiente(
    pagos: await db
        .mirrorFiltrado('pagos', {'telegram_user_id': telegramId}),
    diarios: await _diariosEspejoDe(telegramId),
    ventasCup: await ventasSuplementosCup(),
    ventasUsd: await ventasSuplementosUsd(),
    servicios: await db.servicioVentasPorFiltro(
        responsableId: telegramId, metodo: 'efectivo'),
    liquidaciones: await db.allMirror('liquidaciones_caja'),
    opsPendientes: await db.pendingOpsLectura(),
    anuladosCola: await db.pagosAnuladosEnCola(),
  );
}

/// 1.49 (A3a-10): LA suma de arrastres de liquidaciones
/// parciales de un entrenador, por moneda — el bucle que
/// pendienteEntrega (solo CUP), pendienteEntregaUsd (solo
/// USD), pendienteArqueo (ambas), arrastreVivoCup y
/// arrastreVivoUsd copiaban con variantes de moneda. La
/// moneda sale del normalizador canónico (M2-A A9), como
/// en cada copia: USD a su cubo y todo lo demás al CUP.
/// El orden de suma por moneda es el del recorrido, así
/// que cada cifra sale idéntica a la de su copia.
({double cup, double usd}) _arrastresParcialesDe(
    List<Map<String, dynamic>> liquidaciones, int telegramId) {
  var cup = 0.0;
  var usd = 0.0;
  for (final l in liquidaciones) {
    if (LocalDb.normalizarTelegramId(l['entrenador_telegram_id']) !=
        telegramId) {
      continue;
    }
    if ((l['estado'] as String?) != 'parcial') continue;
    final arrastre = (l['saldo_arrastre'] as num?)?.toDouble() ?? 0;
    if (LocalDb.monedaDe(l) == 'USD') {
      usd += arrastre;
    } else {
      cup += arrastre;
    }
  }
  return (cup: cup, usd: usd);
}

/// Dinero en efectivo que el entrenador logueado aún no le entrega al dueño.
///
/// Regla del servidor (ronda 14): efectivo registrado por entrenador queda
/// `entregado=0`; transferencia o registros del dueño quedan entregados.
/// Cuando el dueño confirma en el bot, el espejo se actualiza y esto baja solo.
/// Incluye las operaciones encoladas aún no sincronizadas (son del
/// entrenador logueado por definición).
/// v1.8.0: adelantos vivos que descuentan del pendiente del
/// entrenador DE TURNO (A2 de Argón): salieron de su gaveta en
/// efectivo y ya no están en su mano. Los reversos llevan el
/// monto en negativo y netan solos. (Los registrados en ESTE
/// teléfono aún sin sincronizar no están en el espejo: el
/// pendiente los refleja al llegar el espejo, como el resto.)
Future<double> adelantosEnPendiente(int? telegramId,
    {bool incluirEnCola = true}) async {
  if (telegramId == null) return 0;
  // Panel 1.8.0 (Claude): con overlay de ops encoladas en ESTE
  // teléfono, como el resto del pendiente: registrar el adelanto
  // lo descuenta al momento en este mismo equipo.
  // (M2-A A2) [incluirEnCola] = false SOLO para la foto del
  // arqueo (`pendienteArqueo`): el monto_esperado de la
  // liquidación solo puede descontar adelantos que el servidor
  // ya conoce (están en el espejo y viajan en op_ids); uno
  // registrado en cola aún sin espejo no tiene id que listar y
  // el servidor lo rechazaría como descuadre. El total en mano
  // (pendienteEntrega y demás) sigue con la foto completa.
  return sumaAdelantosPendientes(
    espejo: await LocalDb.instance.allMirror('adelantos'),
    opsPendientes: await LocalDb.instance.pendingOpsLectura(),
    telegramId: telegramId,
    normalizarTid: LocalDb.normalizarTelegramId,
    incluirRegistrosEnCola: incluirEnCola,
  );
}

Future<double> pendienteEntrega(int? telegramId,
    {Set<String>? cubiertosPre, FotoPendiente? fotoPre}) async {
  if (telegramId == null) return 0;
  // CAMPO-15: el dueño no se entrega efectivo a sí mismo:
  // su pendiente es 0 por regla, nazca como nazca su fila.
  if (AuthService.esDelDueno(telegramId)) return 0;
  double total = 0;
  // H2 (Argón caja): excluir lo ya liquidado en los 4 bucles
  // espejo, igual que hace pendienteArqueo. Sin esto, en la
  // ventana pre-pull (espejo aún sin marcar) lo liquidado se
  // contaba dos veces: la entrega decía 1000 y el arqueo 600.
  // (M2-A A11) [cubiertosPre]: ids ya decodificados por el
  // llamador (cierre de mes) — se reutilizan aquí y en el libro.
  final cubiertos = cubiertosPre ?? await idsLiquidados(telegramId);
  // 1.23 (auditoría extra #6): lo anulado (o con anulación en
  // cola) no es pendiente a entregar.
  // 1.49 (A3a-04): con fotoPre, los anulados vienen de la foto.
  final anuladosCola =
      fotoPre?.anuladosCola ?? await LocalDb.instance.pagosAnuladosEnCola();
  // Auditoría 1.21 B-03: op_uuid ya presentes en el espejo. En la
  // ventana push→pull (el pull bajó el pago pero la op sigue en
  // la cola), sin este cruce el mismo cobro se sumaba DOS veces:
  // una por el espejo y otra por la op pendiente. Mismo patrón
  // que sumaAdelantosPendientes (FIN-09).
  final uuidsEspejo = <String>{};
  void notaUuid(Map<String, dynamic> fila) {
    final u = fila['op_uuid'];
    if (u != null) uuidsEspejo.add('$u');
  }

  // v1.3-r3 (Gemini): filtrar por telegram_user_id en SQL primero.
  // 1.49 (A3a-04): con fotoPre, la lista es la de la foto
  // (la misma consulta mirrorFiltrado con el mismo filtro).
  for (final p in fotoPre?.pagos ??
      await LocalDb.instance
          .mirrorFiltrado('pagos', {'telegram_user_id': telegramId})) {
    notaUuid(p);
    if (esPagoAnulado(p, anuladosCola)) continue;
    if (cubiertos.contains('pagos:${p['id']}')) continue;
    if ((p['metodo'] as String?) == 'efectivo' &&
        esPendiente(p['entregado'])) {
      total += (p['monto'] as num?)?.toDouble() ?? 0;
    }
  }
  for (final d in fotoPre?.diarios ??
      await _diariosEspejoDe(telegramId)) {
    notaUuid(d);
    if (cubiertos.contains('pagos_diarios:${d['id']}')) continue;
    if (esPendiente(d['entregado']) && esPagoDiarioEfectivo(d)) {
      total += (d['total'] as num?)?.toDouble() ?? 0;
    }
  }
  // Ventas de suplementos en CUP en efectivo pendientes de entregar.
  for (final v in fotoPre?.ventasCup ?? await ventasSuplementosCup()) {
    notaUuid(v);
    if (cubiertos.contains('ventas_suplementos:${v['id']}')) continue;
    // corr139-dinero nº7/nº8 (G5-02/G10-01): transferencia no es
    // efectivo en gaveta; anulada ya no es dinero.
    if (esVentaSuplementoTransferencia(v)) continue;
    if (esVentaSuplementoAnulada(v)) continue;
    if (LocalDb.normalizarTelegramId(v['registrado_por']) == telegramId &&
        esPendiente(v['entregado'])) {
      total += totalVentaCup(v);
    }
  }
  // v1.8.0: ventas de servicios en efectivo pendientes (las filas de
  // reverso llevan cantidad negativa y netan solas; Casa queda fuera
  // por su entregado=1 en el servidor, y se excluye por si acaso).
  // v61 (P1): lectura por columnas (responsable + método); casa y
  // entregado no tienen columna y siguen en Dart. notaUuid sigue
  // viendo cada fila devuelta ANTES de los filtros residuales, y
  // las filas fuera de la consulta (otro responsable o método no
  // efectivo) no aportan a la suma por la vía de ops:
  // montoEfectivoOp devuelve 0 para venta_servicio no efectiva y
  // la gaveta de otro se descarta por beneficiario.
  for (final v in fotoPre?.servicios ??
      await LocalDb.instance.servicioVentasPorFiltro(
          responsableId: telegramId, metodo: 'efectivo')) {
    notaUuid(v);
    // Ítems 8/10: la gaveta es del RESPONSABLE del efectivo.
    final resp =
        LocalDb.normalizarTelegramId(v['responsable_efectivo_id']) ??
            LocalDb.normalizarTelegramId(v['registrado_por']);
    if (cubiertos.contains('servicio_ventas:${v['id']}')) continue;
    if (resp == telegramId &&
        (v['metodo'] as String?) == 'efectivo' &&
        LocalDb.intTol(v['casa']) != 1 &&
        esPendiente(v['entregado'])) {
      total += ((v['precio_unitario'] as num?)?.toDouble() ?? 0) *
          ((v['cantidad'] as num?)?.toDouble() ?? 0);
    }
  }
  final pr = await preciosVigentes();
  for (final op in fotoPre?.opsPendientes ??
      await LocalDb.instance.pendingOpsLectura()) {
    // B-03: si la op ya bajó al espejo, su dinero ya se sumó en
    // los bucles de arriba; contarla otra vez sería duplicar.
    if (uuidsEspejo.contains('${op['op_uuid']}')) continue;
    // 1.15 V6: para cada op venta_servicio, UN solo beneficiario:
    // responsable_efectivo_id del payload si viene; si no,
    // el autor (op['telegram_id']). Comparar con telegramId y
    // llamar a montoEfectivoOp una sola vez (sin este desvío, la
    // venta a nombre de otro se atribuía al autor y el pendiente
    // del responsable quedaba corto, o se contaba dos veces).
    // Demás tipos de op conservan el filtro por autor.
    if ('${op['tipo']}' == 'venta_servicio') {
      Map<String, dynamic>? pay;
      try {
        pay = jsonDecode(op['payload'] as String)
            as Map<String, dynamic>;
      } catch (_) {
        pay = null;
      }
      final resp = pay == null
          ? null
          : LocalDb.normalizarTelegramId(
              pay['responsable_efectivo_id']);
      final benef =
          resp ?? LocalDb.normalizarTelegramId(op['telegram_id']);
      if (benef != telegramId) continue;
      total += montoEfectivoOp(op, pr);
      continue;
    }
    // 1.15-turnos (#7): la cola del teléfono es de SU dueño: sin
    // este filtro se sumaba al pendiente de cualquier entrenador.
    if (op['telegram_id'] != telegramId) continue;
    // Cierre 1.23 (D-02): fiado ya saldado en el espejo — el
    // bucle de ventas de arriba ya sumó la venta (es_fiado=0
    // tras marcarFiadoSaldado) y la op de saldo conserva otro
    // op_uuid, así que el cruce B-03 no la descarta: sin este
    // corte el mismo cobro se contaba dos veces en el pendiente.
    if ('${op['tipo']}' == 'saldar_fiado_suplemento') {
      Map<String, dynamic>? payloadSaldo;
      try {
        payloadSaldo = jsonDecode(op['payload'] as String)
            as Map<String, dynamic>;
      } catch (_) {
        payloadSaldo = null;
      }
      if (payloadSaldo != null &&
          await _fiadoDeOpYaSaldadoEnEspejo(payloadSaldo)) {
        continue;
      }
    }
    total += montoEfectivoOp(op, pr);
  }
  // v1.8.0: los adelantos de su gaveta ya salieron de su mano.
  total -= await adelantosEnPendiente(telegramId);
  // Argón Dinero #1: el libro C1 (entregas parciales confirmadas
  // en el bot) también resta, igual que en pendienteArqueo y en
  // pendientePorEntrenador. Sin esto, tras una entrega parcial
  // por el bot, el arqueo bajaba pero la tarjeta del entrenador
  // le seguía exigiendo el total entero. (No se excluyen los
  // ids cubiertos de los bucles de arriba a propósito:
  // contribucionLibroC1 ya descuenta resto + ids aún sin
  // marcar, con el invariante anti-doble-descuento.)
  total -= await contribucionLibroC1(telegramId,
      liquidadosPre: cubiertos);
  // H2 (Argón caja): el arrastre de parciales SÍ entra aquí, igual
  // que en pendienteArqueo y _pendiente_c1_servidor. Sin esto, tras
  // una parcial el arqueo mostraba 400 y la entrega mostraba 0.
  // 1.49 (A3a-10): la suma sale de _arrastresParcialesDe (solo
  // el cubo CUP aquí), sobre la lista de la foto o el espejo.
  total += _arrastresParcialesDe(
          fotoPre?.liquidaciones ??
              await LocalDb.instance.allMirror('liquidaciones_caja'),
          telegramId)
      .cup;
  // H3 de pendienteArqueo, también aquí: un pendiente negativo
  // no significa nada (adelantos/C1 por encima de lo cobrado).
  return total < 0 ? 0.0 : total;
}

/// USD que el entrenador logueado aún no le entrega al dueño.
///
/// Decisión de Jc (2026-10-10): las ventas de suplementos en USD también
/// entran al pendiente ("USD a entregar"), separado del CUP.
/// Incluye las operaciones encoladas aún no sincronizadas.
Future<double> pendienteEntregaUsd(int? telegramId,
    {Set<String>? cubiertosPre, FotoPendiente? fotoPre}) async {
  if (telegramId == null) return 0;
  // CAMPO-15: el dueño tampoco se debe USD a sí mismo.
  if (AuthService.esDelDueno(telegramId)) return 0;
  double total = 0;
  // H2 (Argón caja): misma regla que en CUP: excluir lo ya
  // liquidado y sumar el arrastre de parciales USD.
  final cubiertos = cubiertosPre ?? await idsLiquidados(telegramId);
  final uuidsEspejo = <String>{};
  // 1.49 (A3a-04): con fotoPre, la lista es la de la foto.
  for (final v in fotoPre?.ventasUsd ?? await ventasSuplementosUsd()) {
    final u = v['op_uuid'];
    if (u != null) uuidsEspejo.add('$u');
    if (cubiertos.contains('ventas_suplementos:${v['id']}')) continue;
    // corr139-dinero nº7/nº8 (G5-02/G10-01): misma regla que CUP.
    if (esVentaSuplementoTransferencia(v)) continue;
    if (esVentaSuplementoAnulada(v)) continue;
    if (LocalDb.normalizarTelegramId(v['registrado_por']) == telegramId &&
        esPendiente(v['entregado'])) {
      total += totalVentaUsd(v);
    }
  }
  for (final op in fotoPre?.opsPendientes ??
      await LocalDb.instance.pendingOpsLectura()) {
    // 1.15-turnos (#7): igual que en CUP, la cola es de su dueño.
    if (op['telegram_id'] != telegramId) continue;
    if (uuidsEspejo.contains('${op['op_uuid']}')) continue; // B-03
    // 1.50 (A3a-17): la guarda D-02 de la gemela CUP — un fiado
    // USD ya saldado en el espejo no se cuenta dos veces hasta
    // el pull (la venta ya entró por el bucle de espejo).
    if ('${op['tipo']}' == 'saldar_fiado_suplemento') {
      Map<String, dynamic>? payloadSaldo;
      try {
        payloadSaldo = jsonDecode(op['payload'] as String)
            as Map<String, dynamic>;
      } catch (_) {
        payloadSaldo = null;
      }
      if (payloadSaldo != null &&
          await _fiadoDeOpYaSaldadoEnEspejo(payloadSaldo)) {
        continue;
      }
    }
    total += _montoUsdOp(op);
  }
  // 1.38 (recogida USD): el libro C1 en USD también resta,
  // solo su moneda (contribucionLibroC1 con moneda 'USD'),
  // igual que el CUP resta el suyo en pendienteEntrega. Sin
  // esta resta, una recogida USD — normal o anticipada —
  // jamás bajaba el pendiente USD: el servidor ya lo netea
  // así desde su pieza.
  total -= await contribucionLibroC1(telegramId,
      moneda: 'USD', liquidadosPre: cubiertos);
  // 1.49 (A3a-10): arrastre USD de _arrastresParcialesDe,
  // sobre la lista de la foto o el espejo.
  total += _arrastresParcialesDe(
          fotoPre?.liquidaciones ??
              await LocalDb.instance.allMirror('liquidaciones_caja'),
          telegramId)
      .usd;
  // H3 de pendienteEntrega, también aquí: el piso es 0 y el
  // exceso recogido se enseña como «Recogido sin aplicar»,
  // nunca como un pendiente negativo.
  return total < 0 ? 0.0 : total;
}

/// v1.0.15: total pendiente a recoger por el dueño.
/// Suma lo que todos los entrenadores tienen pendiente de entregar.
/// Con `excluirTelegramId` se omiten los cobros hechos por esa persona
/// (el dueño no tiene nada que recogerse a sí mismo).
Future<double> pendienteRecoger({int? excluirTelegramId}) async {
  // 1.15 (H4): el total ES la suma del detalle por entrenador. Antes
  // sumaba los ítems brutos sin restar libro C1, liquidaciones
  // parciales ni arrastre, y quedaba inflado tras una parcial. Así
  // el total y el detalle nunca divergen (misma fuente: el espejo).
  // 1.39 (Argón M1-01, BLOQUEANTE): la suma pone PISO 0 por
  // entrenador, como pendienteEntrega y el agregado de arqueo. El
  // detalle conserva los saldos negativos a propósito (Panel
  // Terra #4: un adelanto o una recogida anticipada por encima
  // de los cobros es información — «Recogido sin aplicar» — en
  // la pantalla por persona), pero ese negativo NO puede
  // descontar el efectivo real que otro entrenador tiene en la
  // mano: con la suma en bruto, el «Por recoger» de la
  // principal restaba la anticipada de uno del pendiente del
  // otro y podía llegar a esconder el módulo con dinero en la
  // calle.
  double total = 0;
  for (final e in await pendientePorEntrenador(
      excluirTid: excluirTelegramId)) {
    final v = (e['total'] as num?)?.toDouble() ?? 0;
    if (v > 0) total += v;
  }
  return total;
}

/// v1.1.2: total USD pendiente a recoger por el dueño.
/// Suma las ventas de suplementos en USD que los entrenadores
/// tienen pendiente de entregar.
Future<double> pendienteRecogerUsd({int? excluirTelegramId}) async {
  // 1.15 (H4, misma regla que el total CUP): suma del detalle por
  // entrenador, para incluir el arrastre USD de parciales.
  // 1.39 (Argón M1-01): el mismo piso 0 por entrenador que el
  // total CUP — una recogida anticipada en USD de un entrenador
  // no descuenta las ventas USD pendientes de otro.
  double total = 0;
  for (final e in await pendientePorEntrenador(
      excluirTid: excluirTelegramId)) {
    final v = (e['total_usd'] as num?)?.toDouble() ?? 0;
    if (v > 0) total += v;
  }
  return total;
}

// =====================================================================
// v1.3.6 (ítems 1B+1C): arqueo de caja e incidencias de sync.
// =====================================================================

/// IDs de operaciones ya incluidas en alguna liquidación (por entrenador).
/// Se usa para no contar dos veces: un pago en op_ids de una liquidación
/// ya está saldado aunque su fila espejo aún no traiga entregado=1
/// (ventana entre pulls de tablas distintas).
Future<Set<String>> idsLiquidados(int telegramId) async {
  final cubiertos = <String>{};
  for (final l
      in await LocalDb.instance.allMirror('liquidaciones_caja')) {
    if (LocalDb.normalizarTelegramId(l['entrenador_telegram_id']) !=
        telegramId) {
      continue;
    }
    try {
      final raw = l['op_ids'];
      final opIds = raw is String
          ? jsonDecode(raw) as Map<String, dynamic>
          : Map<String, dynamic>.from(raw as Map);
      for (final tabla in [
        'pagos',
        'pagos_diarios',
        'ventas_suplementos',
        // 1.15-turnos: el servidor liquida también servicios; sin
        // esta clave, un servicio liquidado contaba dos veces en
        // la ventana pre-pull (espejo aún sin marcar).
        'servicio_ventas',
      ]) {
        for (final x in (opIds[tabla] as List?) ?? const []) {
          // (M2-A A9) id normalizado: el JSON decodificado puede
          // traer 185.0 y la clave 'pagos:185.0' jamás casaba con
          // la 'pagos:185' de los demás lectores (el ítem se
          // contaba dos veces). idsCubiertosLibroC1 ya lo hacía.
          final id = SyncEngine.enteroTolerante(x);
          if (id != null) cubiertos.add('$tabla:$id');
        }
      }
    } catch (e) {
      // B-07 (1.21): una liquidación con op_ids ilegible se
      // ignoraba en silencio y sus ítems reaparecían como
      // pendientes (doble liquidación a la vista). Señal en
      // bitácora; el servidor sigue protegiendo el dinero.
      AppLog.error('negocio', 'liquidacion_opids_ilegible', d: '$e');
    }
  }
  return cubiertos;
}

/// PURO (1.37 H4-B1): los ids que cubre una fila del libro
/// C1, por tabla; null si la fila es LEGADO (sin op_ids: el
/// servidor la trata restando su monto entero) o si el
/// json no se puede leer.
Map<String, List<int>>? idsDeFilaEntregaC1(
    Map<String, dynamic> fila) {
  final raw = fila['op_ids_json'];
  if (raw == null) return null;
  try {
    final doc = raw is String ? jsonDecode(raw) : raw;
    if (doc is! Map || doc.isEmpty) return null;
    final out = <String, List<int>>{};
    for (final t in const [
      'pagos',
      'pagos_diarios',
      'ventas_suplementos',
      'servicio_ventas',
    ]) {
      final l = doc[t];
      // 1.48 (DIN-B-04): ids TOLERANTES, como ya hacía
      // idsLiquidados — un id en texto ("501") o en double
      // (501.0) es el mismo id; antes el `x is num` lo
      // descartaba en silencio y la recogida no cubría ese
      // cobro en este lector (aunque sí en el de liquidados).
      final ids = <int>[];
      if (l is List) {
        for (final x in l) {
          final id = SyncEngine.enteroTolerante(x);
          if (id != null) ids.add(id);
        }
      }
      out[t] = ids;
    }
    return out;
  } catch (_) {
    return null;
  }
}

/// PURO (1.37 H4-B1): ¿la fila del libro es una recogida ya
/// ANULADA? La forma es exacta: monto vivo, resto 0 y las
/// 4 listas vacías. Una fila VIVA nunca la tiene (monto =
/// marcado + resto > 0 obliga a alguna lista no vacía o a
/// resto ≠ 0), y el legado tampoco (su op_ids ausente lo
/// distingue: ver idsDeFilaEntregaC1).
bool entregaC1Anulada(Map<String, dynamic> fila) {
  final monto = (fila['monto_entregado'] as num?)?.toDouble() ?? 0;
  if (monto <= 0) return false;
  final resto = (fila['resto_sin_ids'] as num?)?.toDouble() ?? 0;
  if (resto.abs() > 0.01) return false;
  final ids = idsDeFilaEntregaC1(fila);
  if (ids == null) return false;
  return ids.values.every((l) => l.isEmpty);
}

/// PURO (1.37 H4-B1): ¿la fila es una recogida viva que se
/// puede anular?
bool entregaC1Anulable(Map<String, dynamic> fila) {
  final monto = (fila['monto_entregado'] as num?)?.toDouble() ?? 0;
  return monto > 0 && !entregaC1Anulada(fila);
}

/// PURO (1.38 · ARGON-137 A1): ¿la fila es una recogida
/// EXACTA (resto 0, con ids) que el libro aún no consumió
/// en una liquidación? Es el estado al que llega la
/// recogida por el 100 % cuando el servidor marca sus ids
/// entregados: la contribución del libro cae a 0 y, sin
/// esta señal, el entrenador desaparecía de «Pendiente a
/// recoger» con su «Anular recogida» dentro — la recogida
/// quedaba inanulable desde la UI. Si TODOS sus ids ya los
/// consumió una liquidación, la recogida quedó gastada
/// por un cierre y el servidor rechazaría la anulación:
/// no cuenta. Que los ids estén efectivamente marcados se
/// deduce del invariante de contribucionLibroC1 (un id
/// cubierto sin marcar sumaría su monto a la
/// contribución): este predicado solo se consulta cuando
/// la contribución ya es ≈ 0.
bool filaRecogidaExactaAplicada(Map<String, dynamic> fila,
    {required Set<String> liquidados}) {
  if (!entregaC1Anulable(fila)) return false;
  final resto = (fila['resto_sin_ids'] as num?)?.toDouble() ?? 0;
  if (resto.abs() > 0.01) return false;
  final ids = idsDeFilaEntregaC1(fila);
  if (ids == null) return false;
  var total = 0;
  var consumidos = 0;
  for (final e in ids.entries) {
    for (final id in e.value) {
      total++;
      if (liquidados.contains('${e.key}:$id')) consumidos++;
    }
  }
  if (total == 0) return false;
  return consumidos < total;
}

/// IDs cubiertos por el libro C1 de un entrenador, como
/// 'tabla:id'. Fusiona el libro local con el espejo (un teléfono
/// que no registró la entrega la ve por el espejo). Las filas sin
/// op_ids (legado) no cubren ids concretos: restan por monto.
/// 1.38 (recogida USD): [moneda] separa el libro por moneda,
/// como el `_ids_cubiertos_libro` del servidor — una fila solo
/// cubre ids contra el pendiente DE SU MONEDA (sin clave de
/// moneda en la fila = 'CUP', el libro anterior a la pieza).
Future<Set<String>> idsCubiertosLibroC1(int? telegramId,
    {String moneda = 'CUP'}) async {
  final cubiertos = <String>{};
  if (telegramId == null) return cubiertos;
  // ARGON-USD-APP 3.2: normalización a la entrada, como
  // en contribucionLibroC1.
  moneda = moneda.trim().toUpperCase() == 'USD' ? 'USD' : 'CUP';
  void agregar(dynamic raw) {
    if (raw == null) return;
    try {
      final doc = raw is String ? jsonDecode(raw) : raw;
      if (doc is! Map) return;
      for (final e in doc.entries) {
        final ids = e.value;
        if (ids is! List) continue;
        for (final x in ids) {
          // 1.48 (DIN-B-04): enteroTolerante en vez del cast
          // `(x as num?)` — un id en texto lanzaba dentro del
          // try y abortaba la FILA ENTERA de la recogida, no
          // solo ese id.
          final id = SyncEngine.enteroTolerante(x);
          if (id != null) cubiertos.add('${e.key}:$id');
        }
      }
    } catch (_) {}
  }

  // 1.37 (H4-B1): uuids con anulación local viva. La
  // anulación escribe su forma en la fila LOCAL al
  // encolarse; el espejo aún trae la recogida viva hasta
  // que el servidor la aplique y baje. Sin esta guarda, la
  // unión local+espejo seguiría contando los ids de una
  // recogida ya anulada en este teléfono.
  final anuladasLocales = <String>{};
  // 1.48 (DIN-B-02): el espejo se lee PRIMERO para conocer
  // los uuids que YA bajaron en forma anulada (anulación
  // aplicada en el servidor desde otro teléfono o el bot).
  // Sin esta simetría, la fila local viva de ese uuid seguía
  // aportando sus ids como cubiertos: contribucionLibroC1
  // ya dejaba ganar al espejo anulado (la contribución caía
  // a 0), pero el FIFO no podía volver a seleccionar el
  // cobro restaurado en este teléfono.
  final espejo = <Map<String, dynamic>>[];
  final anuladasEspejo = <String>{};
  try {
    for (final e in await LocalDb.instance.allMirrorEntregas()) {
      if (LocalDb.normalizarTelegramId(e['entrenador_telegram_id']) !=
          telegramId) {
        continue;
      }
      espejo.add(e);
      if (entregaC1Anulada(e)) {
        final uuid = '${e['op_uuid'] ?? e['id'] ?? ''}';
        if (uuid.isNotEmpty) anuladasEspejo.add(uuid);
      }
    }
  } catch (_) {}
  try {
    final d = await LocalDb.instance.db;
    final locales = await d.query('entregas_efectivo',
        where: 'entrenador_telegram_id = ?', whereArgs: [telegramId]);
    for (final f in locales) {
      if (entregaC1Anulada(f)) {
        final uuid = '${f['op_uuid'] ?? ''}';
        if (uuid.isNotEmpty) anuladasLocales.add(uuid);
      }
      // 1.38: solo cubren los ids de las filas de ESTA moneda.
      if (LocalDb.monedaDe(f) != moneda) continue;
      // DIN-B-02: si el espejo ya trae este uuid anulado, la
      // fila local viva NO cubre: sus ids vuelven a ser
      // seleccionables por el FIFO.
      final uuid = '${f['op_uuid'] ?? ''}';
      if (anuladasEspejo.contains(uuid)) continue;
      agregar(f['op_ids_json']);
    }
  } catch (_) {}
  try {
    for (final e in espejo) {
      final uuid = '${e['op_uuid'] ?? e['id'] ?? ''}';
      if (anuladasLocales.contains(uuid)) continue;
      if (LocalDb.monedaDe(e) != moneda) continue;
      agregar(e['op_ids_json']);
    }
  } catch (_) {}
  return cubiertos;
}

/// Cuánto resta el libro C1 al pendiente de un entrenador, con
/// marca (1.15-turnos, mecanismo único). Por fila: el resto sin
/// ids MÁS el monto de los ids cubiertos que SIGUEN sin marcar
/// (si un id se marca después por otra vía, su monto deja de
/// restarse aquí porque ya salió del pendiente por entregado=1 o
/// por estar en otra liquidación: el invariante impide el doble
/// descuento en cualquier orden de marcado). Las filas viejas sin
/// op_ids restan su monto entero (legado).
/// 1.38 (recogida USD): [moneda] separa por moneda, como el
/// `_contribucion_libro` del servidor: solo cuentan las filas
/// del libro DE ESA MONEDA y los montos marcados se leen de las
/// fuentes de esa moneda (en USD, solo ventas de suplementos
/// USD; pagos, diarios y servicios son instrumentos CUP y en
/// una fila USD no pueden venir ids suyos — el servidor los
/// rechaza). Sin clave de moneda en la fila = 'CUP'.
Future<double> contribucionLibroC1(int? telegramId,
    {Set<String>? liquidadosPre, String moneda = 'CUP'}) async {
  if (telegramId == null) return 0;
  // ARGON-USD-APP 3.2: la moneda se normaliza a la
  // entrada (el criterio de monedaDe): un llamador con
  // 'usd' o ' USD ' no puede obtener un cero silencioso.
  moneda = moneda.trim().toUpperCase() == 'USD' ? 'USD' : 'CUP';
  // Filas fusionadas local + espejo (por op_uuid, como el libro).
  final porUuid = <String, Map<String, dynamic>>{};
  try {
    final d = await LocalDb.instance.db;
    final locales = await d.query('entregas_efectivo',
        where: 'entrenador_telegram_id = ?', whereArgs: [telegramId]);
    for (final f in locales) {
      if (LocalDb.monedaDe(f) != moneda) continue;
      final uuid = '${f['op_uuid'] ?? ''}';
      if (uuid.isNotEmpty) {
        porUuid[uuid] = Map<String, dynamic>.from(f);
      }
    }
  } catch (e) {
    // 1.50 (A3a-22): patrón B-07 — se degrada igual que antes
    // (la fuente local aporta 0), pero el fallo ya no es mudo.
    AppLog.error('negocio', 'libro_c1_locales_fallo', d: '$e');
  }
  try {
    for (final e
        in await LocalDb.instance.allMirrorEntregas()) {
      if (LocalDb.normalizarTelegramId(e['entrenador_telegram_id']) !=
          telegramId) {
        continue;
      }
      // 1.38: el espejo de otra moneda no descuenta de esta.
      if (LocalDb.monedaDe(e) != moneda) continue;
      final uuid = '${e['op_uuid'] ?? e['id'] ?? ''}';
      if (uuid.isEmpty) continue;
      // 1.37 (H4-B1): excepción a «el espejo gana» — si la
      // fila LOCAL está en forma ANULADA y la del espejo
      // aún no, gana la local (la anulación deja de restar
      // en el acto, como el registro es local primero). El
      // veredicto del servidor lo resuelve: si aplica, el
      // espejo baja anulado; si rechaza o la op se
      // descarta, la fila local se restaura desde el
      // espejo y la sombra termina.
      final localPrevia = porUuid[uuid];
      if (localPrevia != null &&
          entregaC1Anulada(localPrevia) &&
          !entregaC1Anulada(e)) {
        continue;
      }
      porUuid[uuid] = {
        'op_uuid': uuid,
        'monto_entregado':
            (e['monto_entregado'] as num?)?.toDouble() ?? 0,
        'op_ids_json': e['op_ids_json'],
        'resto_sin_ids': e['resto_sin_ids'],
      };
    }
  } catch (e) {
    // 1.50 (A3a-22): patrón B-07 — degrada igual, con señal.
    AppLog.error('negocio', 'libro_c1_espejo_fallo', d: '$e');
  }
  // 1.23 (Delta Argón 4ª#1B): sin entregas C1 (ni locales ni de
  // espejo) la contribución es 0 por construcción — el bucle
  // final itera porUuid. Retorno temprano ANTES de escanear las
  // cuatro tablas de marcados, que es el caso común (la mayoría
  // de los pendientes se leen sin ninguna entrega registrada).
  if (porUuid.isEmpty) return 0;
  // Estado de marcado actual (espejo + liquidaciones).
  // (M2-A A11) el llamador que ya decodificó los ids liquidados
  // los pasa y se ahorra la segunda decodificación.
  final liquidados = liquidadosPre ?? await idsLiquidados(telegramId);
  bool marcado(String tabla, int id) {
    if (liquidados.contains('$tabla:$id')) return true;
    return false;
  }

  // 1.38: los mapas de marcados son de LA MONEDA pedida. En
  // USD solo existen ventas de suplementos USD (los demás
  // mapas quedan vacíos: una fila USD no puede traer ids de
  // pagos/diarios/servicios, el servidor los rechaza).
  final esUsd = moneda == 'USD';
  final pagosMarcados = <int, double>{};
  // (M2-A A3) un pago con anulación en cola ya salió del total
  // (todos los totales lo excluyen): si el libro lo siguiera
  // restando, el mismo pago bajaría el pendiente DOS veces.
  // Marcado -1 = cubierto por el libro pero ya no resta.
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  if (!esUsd) {
    for (final p in await LocalDb.instance
        .mirrorFiltrado('pagos', {'telegram_user_id': telegramId})) {
      final id = (p['id'] as num?)?.toInt();
      if (id != null) {
        pagosMarcados[id] = (esPendiente(p['entregado']) &&
                !esPagoAnulado(p, anuladosCola))
            ? (p['monto'] as num?)?.toDouble() ?? 0
            : -1;
      }
    }
  }
  final diariosMarcados = <int, double>{};
  if (!esUsd) {
    for (final d in await LocalDb.instance.allMirror('pagos_diarios')) {
      if (LocalDb.normalizarTelegramId(d['registrado_por']) != telegramId) {
        continue;
      }
      final id = (d['id'] as num?)?.toInt();
      if (id != null) {
        diariosMarcados[id] = esPendiente(d['entregado'])
            ? (d['total'] as num?)?.toDouble() ?? 0
            : -1;
      }
    }
  }
  final supMarcados = <int, double>{};
  for (final v
      in await (esUsd ? ventasSuplementosUsd() : ventasSuplementosCup())) {
    if (LocalDb.normalizarTelegramId(v['registrado_por']) != telegramId) {
      continue;
    }
    final id = (v['id'] as num?)?.toInt();
    if (id == null) continue;
    // 1.48 (DIN-B-01): las mismas guardas que aplican las bases
    // (pendienteEntrega/pendienteEntregaUsd/pendienteArqueo): una
    // venta ANULADA o cobrada por TRANSFERENCIA nunca es efectivo
    // pendiente de entregar; si el espejo la trae marcada y una
    // recogida la cubre, sin esta guarda el libro la restaba del
    // pendiente una segunda vez (la base ya la había excluido).
    // Marcado -1 = cubierto por el libro pero ya no resta.
    supMarcados[id] = (esPendiente(v['entregado']) &&
            !esVentaSuplementoAnulada(v) &&
            !esVentaSuplementoTransferencia(v))
        ? (esUsd ? totalVentaUsd(v) : totalVentaCup(v))
        : -1;
  }
  final servMarcados = <int, double>{};
  if (!esUsd) {
    // v61 (P1): por la columna del responsable (con su fallback).
    for (final v in await LocalDb.instance
        .servicioVentasPorFiltro(responsableId: telegramId)) {
      final resp =
          LocalDb.normalizarTelegramId(v['responsable_efectivo_id']) ??
              LocalDb.normalizarTelegramId(v['registrado_por']);
      if (resp != telegramId) continue;
      final id = (v['id'] as num?)?.toInt();
      if (id == null) continue;
      servMarcados[id] = esPendiente(v['entregado'])
          ? ((v['precio_unitario'] as num?)?.toDouble() ?? 0) *
              ((v['cantidad'] as num?)?.toDouble() ?? 0)
          : -1;
    }
  }

  double total = 0;
  for (final f in porUuid.values) {
    final monto = (f['monto_entregado'] as num?)?.toDouble() ?? 0;
    final raw = f['op_ids_json'];
    Map? doc;
    try {
      doc = raw == null
          ? null
          : (raw is String ? jsonDecode(raw) : raw) as Map?;
    } catch (_) {
      doc = null;
    }
    if (doc == null || doc.isEmpty) {
      total += monto;
      continue;
    }
    // H1 (Argón caja, caso explícito): un doc con 4 listas VACÍAS
    // no es "vacío": su resto_sin_ids SÍ resta (es la entrega
    // parcial sin ids). Su extinción ya no depende de la marca de
    // ids sino del consumo en _op_liquidar_caja, que lo pone a 0
    // al liquidar.
    total += (f['resto_sin_ids'] as num?)?.toDouble() ?? 0;
    for (final e in doc.entries) {
      final tabla = '${e.key}';
      final ids = e.value;
      if (ids is! List) continue;
      for (final x in ids) {
        // 1.48 (DIN-B-04): enteroTolerante — este cast iba
        // FUERA de todo try: un id en texto rompía el cálculo
        // del pendiente ENTERO del entrenador.
        final id = SyncEngine.enteroTolerante(x);
        if (id == null || marcado(tabla, id)) continue;
        switch (tabla) {
          case 'pagos':
            final m = pagosMarcados[id];
            if (m != null && m >= 0) total += m;
            break;
          case 'pagos_diarios':
            final m = diariosMarcados[id];
            if (m != null && m >= 0) total += m;
            break;
          case 'ventas_suplementos':
            final m = supMarcados[id];
            if (m != null && m >= 0) total += m;
            break;
          case 'servicio_ventas':
            final m = servMarcados[id];
            if (m != null && m >= 0) total += m;
            break;
        }
      }
    }
  }
  return total;
}
/// solo filas espejo con sync_seq, IGNORANDO ops_queue. Es la base del
/// monto_esperado de una liquidación: lo que el servidor ya vio.
/// Incluye el saldo de arrastre de liquidaciones parciales.
Future<({double cup, double usd})> _pendienteArqueoCrudo(
    int? telegramId,
    {Set<String>? cubiertosPre, FotoPendiente? fotoPre}) async {
  if (telegramId == null) return (cup: 0.0, usd: 0.0);
  // CAMPO-15: sin arqueo del dueño — la hoja «Liquidar
  // Arqueo» nunca tiene nada suyo que confirmar.
  if (AuthService.esDelDueno(telegramId)) {
    return (cup: 0.0, usd: 0.0);
  }
  final cubiertos = cubiertosPre ?? await idsLiquidados(telegramId);
  // 1.23 (auditoría extra #6): lo anulado no entra al arqueo.
  // 1.49 (A3a-04): con fotoPre, los anulados vienen de la foto.
  final anuladosCola =
      fotoPre?.anuladosCola ?? await LocalDb.instance.pagosAnuladosEnCola();
  var cup = 0.0;
  var usd = 0.0;
  for (final p in fotoPre?.pagos ??
      await LocalDb.instance
          .mirrorFiltrado('pagos', {'telegram_user_id': telegramId})) {
    if (esPagoAnulado(p, anuladosCola)) continue;
    if (cubiertos.contains('pagos:${p['id']}')) continue;
    if ((p['metodo'] as String?) == 'efectivo' &&
        esPendiente(p['entregado'])) {
      cup += (p['monto'] as num?)?.toDouble() ?? 0;
    }
  }
  for (final d in fotoPre?.diarios ??
      await _diariosEspejoDe(telegramId)) {
    if (cubiertos.contains('pagos_diarios:${d['id']}')) continue;
    // Fase A 2026-10-25 (A1): solo efectivo (sin método = efectivo
    // legacy); una transferencia nunca es pendiente a entregar.
    if (esPendiente(d['entregado']) && esPagoDiarioEfectivo(d)) {
      cup += (d['total'] as num?)?.toDouble() ?? 0;
    }
  }
  for (final v in fotoPre?.ventasCup ?? await ventasSuplementosCup()) {
    if (LocalDb.normalizarTelegramId(v['registrado_por']) != telegramId) {
      continue;
    }
    if (cubiertos.contains('ventas_suplementos:${v['id']}')) continue;
    // corr139-dinero nº7/nº8 (G5-02/G10-01): transferencia y
    // anuladas fuera del arqueo.
    if (esVentaSuplementoTransferencia(v)) continue;
    if (esVentaSuplementoAnulada(v)) continue;
    if (esPendiente(v['entregado'])) cup += totalVentaCup(v);
  }
  for (final v in fotoPre?.ventasUsd ?? await ventasSuplementosUsd()) {
    if (LocalDb.normalizarTelegramId(v['registrado_por']) != telegramId) {
      continue;
    }
    if (cubiertos.contains('ventas_suplementos:${v['id']}')) continue;
    if (esVentaSuplementoTransferencia(v)) continue;
    if (esVentaSuplementoAnulada(v)) continue;
    if (esPendiente(v['entregado'])) usd += totalVentaUsd(v);
  }
  // v1.8.0: ventas de servicios en efectivo (CUP) pendientes de
  // arqueo; los reversos (cantidad negativa) netan solos.
  // 1.15-turnos: la gaveta es del RESPONSABLE (igual que en
  // pendienteEntrega), no de quien registró la venta.
  // v61 (P1): por columnas (responsable + método); casa y
  // entregado siguen en Dart.
  for (final v in fotoPre?.servicios ??
      await LocalDb.instance.servicioVentasPorFiltro(
          responsableId: telegramId, metodo: 'efectivo')) {
    final resp =
        LocalDb.normalizarTelegramId(v['responsable_efectivo_id']) ??
            LocalDb.normalizarTelegramId(v['registrado_por']);
    if (resp != telegramId) {
      continue;
    }
    if (cubiertos.contains('servicio_ventas:${v['id']}')) continue;
    if ((v['metodo'] as String?) == 'efectivo' &&
        LocalDb.intTol(v['casa']) != 1 &&
        esPendiente(v['entregado'])) {
      cup += ((v['precio_unitario'] as num?)?.toDouble() ?? 0) *
          ((v['cantidad'] as num?)?.toDouble() ?? 0);
    }
  }
  // v1.8.0: adelantos vivos de su gaveta (A2) — descuentan.
  // (M2-A A2) SOLO los del espejo: un adelanto registrado en
  // cola aún sin espejo no tiene id que listar en op_ids y el
  // servidor no lo descuenta de su esperado (su fórmula resta
  // solo los adelantos LISTADOS); descontarlo aquí hacía
  // rechazar la liquidación por descuadre. Descontará en la
  // siguiente, ya espejado y listado. El total en mano
  // (pendienteEntrega) no cambia: sigue con la foto completa.
  cup -= await adelantosEnPendiente(telegramId, incluirEnCola: false);
  // 1.15-turnos (#2, mecanismo único): el libro C1 ya descontó
  // lo que cubre; el arqueo no vuelve a contar esos montos.
  // (La resta con marca vive en bloque2_resto.)
  cup -= await contribucionLibroC1(telegramId,
      liquidadosPre: cubiertos);
  // 1.38 (ARGON-USD-APP 3.1): el libro USD también resta
  // del arqueo, solo de SU moneda — sin esta resta, una
  // recogida USD ya registrada no bajaba el esperado y la
  // liquidación USD nacía descuadrada contra el servidor
  // (que sí netea su libro por moneda).
  usd -= await contribucionLibroC1(telegramId,
      moneda: 'USD', liquidadosPre: cubiertos);
  // Saldo de arrastre de liquidaciones parciales (sin partir ops).
  // 1.49 (A3a-10): la suma sale de _arrastresParcialesDe
  // (ambas monedas), sobre la lista de la foto o el espejo.
  final arrastresArq = _arrastresParcialesDe(
      fotoPre?.liquidaciones ??
          await LocalDb.instance.allMirror('liquidaciones_caja'),
      telegramId);
  cup += arrastresArq.cup;
  usd += arrastresArq.usd;
  // H3 (Argón caja): suelo 0 en el retorno. Con adelantos que
  // superan lo cobrado, la resta daba negativo (-200) y el diálogo
  // de Arqueo mostraba un "pendiente" negativo; el servidor ya
  // tenía max(0.0, ...) y rechazaba esperado < 0.
  // El suelo 0 de H3 lo aplica el envoltorio público
  // [pendienteArqueo]; este cuerpo devuelve el saldo
  // CRUDO para que la señal de sobre-entrega exista
  // (DIN2-3-10: el negativo moría en el suelo y ningún
  // consumidor podía verlo).
  return (cup: cup, usd: usd);
}

/// El pendiente de arqueo de la casa, con el suelo 0 de
/// H3 (Argón caja): con adelantos que superan lo cobrado,
/// la resta daba negativo y el diálogo de Arqueo mostraba
/// un «pendiente» negativo; el servidor ya tenía
/// max(0.0, ...) y rechazaba esperado < 0.
Future<({double cup, double usd})> pendienteArqueo(int? telegramId,
    {Set<String>? cubiertosPre, FotoPendiente? fotoPre}) async {
  final r = await _pendienteArqueoCrudo(telegramId,
      cubiertosPre: cubiertosPre, fotoPre: fotoPre);
  return (cup: r.cup < 0 ? 0.0 : r.cup, usd: r.usd < 0 ? 0.0 : r.usd);
}

/// DIN2-3-10 (1.49): el saldo de arqueo SIN suelo — un
/// resultado NEGATIVO es una SOBRE-ENTREGA (o una doble
/// aplicación): dinero entregado de más que el suelo 0
/// ocultaba y que compensaba en silencio un faltante
/// posterior. Los consumidores de «cuánto falta» siguen
/// con [pendienteArqueo]; esta lectura es la SEÑAL.
Future<({double cup, double usd})> saldoArqueoCrudo(int? telegramId,
        {Set<String>? cubiertosPre, FotoPendiente? fotoPre}) =>
    _pendienteArqueoCrudo(telegramId,
        cubiertosPre: cubiertosPre, fotoPre: fotoPre);

/// 1.26.1 (Cobrar Parcial): saldo de arrastre vivo CUP de
/// un entrenador — lo que quedó debiendo de liquidaciones
/// parciales anteriores sin estar atado a ningún pago
/// concreto. Es la cabeza de la cola FIFO del compositor.
Future<double> arrastreVivoCup(int telegramId) async {
  // 1.49 (A3a-10): el cubo CUP de _arrastresParcialesDe.
  return _arrastresParcialesDe(
          await LocalDb.instance.allMirror('liquidaciones_caja'),
          telegramId)
      .cup;
}

/// 1.38 (recogida USD): espejo de [arrastreVivoCup] en USD —
/// el saldo de arrastre vivo de liquidaciones parciales USD
/// de un entrenador. Lo consume la fórmula del exceso
/// «Recogido sin aplicar» en USD (la contribución del libro
/// USD descuenta primero contra la lista visible y contra
/// este arrastre; solo lo que sobra es exceso).
Future<double> arrastreVivoUsd(int telegramId) async {
  // 1.49 (A3a-10): el cubo USD de _arrastresParcialesDe.
  return _arrastresParcialesDe(
          await LocalDb.instance.allMirror('liquidaciones_caja'),
          telegramId)
      .usd;
}

/// 1.26.1 (Cobrar Parcial): todos los entrenadores con
/// arrastre CUP vivo: telegram_id → (total, nombre). Un
/// entrenador puede deber SOLO arrastre (un parcial
/// cubrió todos sus pagos): no aparece en la lista de
/// pagos pendientes y, sin esto, su saldo sería
/// invisible en la pantalla del dueño.
Future<Map<int, ({double total, String nombre})>>
    arrastresVivosCup() async {
  final res = <int, ({double total, String nombre})>{};
  for (final l
      in await LocalDb.instance.allMirror('liquidaciones_caja')) {
    final tid =
        LocalDb.normalizarTelegramId(l['entrenador_telegram_id']);
    if (tid == null) continue;
    // CAMPO-15: el arrastre del dueño no crea entrada (su
    // efectivo nunca fue pendiente; una parcial histórica
    // suya no lo resucita como deudor).
    if (AuthService.esDelDueno(tid)) continue;
    if ((l['estado'] as String?) != 'parcial') continue;
    // (M2-A A9) moneda por el normalizador canónico.
    if (LocalDb.monedaDe(l) == 'USD') continue;
    final saldo = (l['saldo_arrastre'] as num?)?.toDouble() ?? 0;
    if (saldo <= 0) continue;
    final prev = res[tid];
    final nombre = (l['entrenador_nombre'] as String?) ?? '';
    res[tid] = (
      total: (prev?.total ?? 0) + saldo,
      nombre: nombre.isNotEmpty ? nombre : (prev?.nombre ?? ''),
    );
  }
  res.removeWhere((_, v) => v.total <= 0.01);
  return res;
}

/// 1.39 (Argón M3B-02): espejo de [arrastresVivosCup] en
/// USD — todos los entrenadores con arrastre USD vivo.
/// Sin él, quien debía SOLO arrastre USD no recibía
/// tarjeta en «Pendiente a recoger» (el barrido de
/// sintéticas solo miraba el CUP) y su saldo quedaba
/// invisible aunque el héroe de la pantalla sí lo sumaba.
Future<Map<int, ({double total, String nombre})>>
    arrastresVivosUsd() async {
  final res = <int, ({double total, String nombre})>{};
  for (final l
      in await LocalDb.instance.allMirror('liquidaciones_caja')) {
    final tid =
        LocalDb.normalizarTelegramId(l['entrenador_telegram_id']);
    if (tid == null) continue;
    // CAMPO-15: el arrastre del dueño no crea entrada.
    if (AuthService.esDelDueno(tid)) continue;
    if ((l['estado'] as String?) != 'parcial') continue;
    // (M2-A A9) moneda por el normalizador canónico.
    if (LocalDb.monedaDe(l) != 'USD') continue;
    final saldo = (l['saldo_arrastre'] as num?)?.toDouble() ?? 0;
    if (saldo <= 0) continue;
    final prev = res[tid];
    final nombre = (l['entrenador_nombre'] as String?) ?? '';
    res[tid] = (
      total: (prev?.total ?? 0) + saldo,
      nombre: nombre.isNotEmpty ? nombre : (prev?.nombre ?? ''),
    );
  }
  res.removeWhere((_, v) => v.total <= 0.01);
  return res;
}

/// 1.26.1 (Cobrar Parcial): filas del pendiente CUP en
/// efectivo de un entrenador en orden FIFO (fecha, luego
/// id), con los MISMOS filtros que idsPendienteArqueo:
/// sin anulados en cola, sin cubiertos por liquidaciones
/// ni por el libro C1, solo efectivo pendiente de
/// entrega. Es la materia prima del compositor puro
/// (lib/cobro_parcial.dart).
Future<List<FilaCobro>> filasPendientesCupFifo(int telegramId) async {
  // CAMPO-15: el dueño no tiene filas cobrables a sí mismo.
  if (AuthService.esDelDueno(telegramId)) return [];
  final cubiertos = await idsLiquidados(telegramId);
  final cubiertosLibro = await idsCubiertosLibroC1(telegramId);
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  final filas = <FilaCobro>[];
  DateTime fechaDe(Map<String, dynamic> r) {
    // 1.48 (DIN-B-04): la regla única de la casa
    // (parseParedHabana, lib/tiempo.dart): con zona → convertir
    // a pared habanera; ingenuo → sus dígitos YA son pared. El
    // tryParse + aHabana incondicional anterior interpretaba un
    // sello ingenuo primero en la zona del DISPOSITIVO: fuera
    // de La Habana, una mezcla de sellos ingenuos y con Z
    // desplazaba el orden FIFO unas horas.
    return parseParedHabana('${r['creada_en'] ?? r['fecha'] ?? ''}') ??
        DateTime.fromMillisecondsSinceEpoch(0);
  }

  for (final p in await LocalDb.instance
      .mirrorFiltrado('pagos', {'telegram_user_id': telegramId})) {
    if (esPagoAnulado(p, anuladosCola)) continue;
    if (cubiertos.contains('pagos:${p['id']}')) continue;
    if (cubiertosLibro.contains('pagos:${p['id']}')) continue;
    if ((p['metodo'] as String?) == 'efectivo' &&
        esPendiente(p['entregado'])) {
      final id = (p['id'] as num?)?.toInt();
      if (id != null) {
        filas.add(FilaCobro(
            tabla: 'pagos',
            id: id,
            monto: (p['monto'] as num?)?.toDouble() ?? 0,
            fecha: fechaDe(p)));
      }
    }
  }
  for (final d in await _diariosEspejoDe(telegramId)) {
    if (cubiertos.contains('pagos_diarios:${d['id']}')) continue;
    if (cubiertosLibro.contains('pagos_diarios:${d['id']}')) {
      continue;
    }
    if (esPendiente(d['entregado']) && esPagoDiarioEfectivo(d)) {
      final id = (d['id'] as num?)?.toInt();
      if (id != null) {
        filas.add(FilaCobro(
            tabla: 'pagos_diarios',
            id: id,
            monto: (d['total'] as num?)?.toDouble() ?? 0,
            fecha: fechaDe(d)));
      }
    }
  }
  for (final v in await ventasSuplementosCup()) {
    if (LocalDb.normalizarTelegramId(v['registrado_por']) !=
        telegramId) {
      continue;
    }
    if (cubiertos.contains('ventas_suplementos:${v['id']}')) {
      continue;
    }
    if (cubiertosLibro.contains('ventas_suplementos:${v['id']}')) {
      continue;
    }
    // 1.50 (A3a-16): las guardas que aplican TODOS los lectores
    // hermanos — una venta por transferencia no es efectivo
    // cobrable y una anulada no se cobra.
    if (esVentaSuplementoTransferencia(v)) continue;
    if (esVentaSuplementoAnulada(v)) continue;
    if (esPendiente(v['entregado'])) {
      final id = (v['id'] as num?)?.toInt();
      if (id != null) {
        filas.add(FilaCobro(
            tabla: 'ventas_suplementos',
            id: id,
            monto: totalVentaCup(v),
            fecha: fechaDe(v)));
      }
    }
  }
  for (final v in await LocalDb.instance.servicioVentasPorFiltro(
      responsableId: telegramId, metodo: 'efectivo')) {
    final resp =
        LocalDb.normalizarTelegramId(v['responsable_efectivo_id']) ??
            LocalDb.normalizarTelegramId(v['registrado_por']);
    if (resp != telegramId) continue;
    if (cubiertos.contains('servicio_ventas:${v['id']}')) continue;
    if (cubiertosLibro.contains('servicio_ventas:${v['id']}')) {
      continue;
    }
    if ((v['metodo'] as String?) == 'efectivo' &&
        LocalDb.intTol(v['casa']) != 1 &&
        esPendiente(v['entregado'])) {
      final id = (v['id'] as num?)?.toInt();
      if (id != null) {
        filas.add(FilaCobro(
            tabla: 'servicio_ventas',
            id: id,
            monto: ((v['precio_unitario'] as num?)?.toDouble() ?? 0) *
                ((v['cantidad'] as num?)?.toDouble() ?? 0),
            fecha: fechaDe(v),
            // G#4 (Hy4): la pareja del reverso, para que
            // el compositor netee venta+reverso juntas.
            reversoDe: (v['reverso_de'] as num?)?.toInt()));
      }
    }
  }
  filas.sort((a, b) {
    final c = a.fecha.compareTo(b.fecha);
    return c != 0 ? c : a.id.compareTo(b.id);
  });
  return filas;
}

/// 1.26.1 (Cobrar Parcial): la foto del pendiente
/// liquidable de un entrenador — filas FIFO + arrastre +
/// total (arrastre + suma de filas). En el mundo limpio
/// de las guardas H11 (sin adelantos vivos ni resto C1)
/// el total coincide con pendienteArqueo().cup; la
/// pantalla cruza ambas cifras antes de abrir la hoja y
/// otra vez antes de encolar (Punto D de Argón).
Future<({List<FilaCobro> filas, double arrastre, double total})>
    fotoCobroParcial(int telegramId) async {
  final filas = await filasPendientesCupFifo(telegramId);
  final arrastre = await arrastreVivoCup(telegramId);
  final total =
      arrastre + filas.fold(0.0, (a, f) => a + f.monto);
  return (filas: filas, arrastre: arrastre, total: total);
}

/// Resumen reconciliado del pendiente de un entrenador
/// (1.25 T05): LA función que consumen las pantallas.
///
/// - total: lo que el entrenador tiene en la mano
///   (pendienteEntrega/pendienteEntregaUsd: espejo + cola
///   local). Es la cifra de Hub, Mi Turno, Detalle y
///   Pendiente.
/// - confirmado: lo que el servidor ya vio
///   (pendienteArqueo), la base de la liquidación — una
///   liquidación no puede cubrir operaciones que el
///   servidor aún no conoce.
///
/// Las dos cifras son legítimas pero responden a preguntas
/// distintas; el defecto era enseñarlas con el mismo
/// nombre y sin puente. Quien enseña el confirmado (el
/// Arqueo) enseña también el total desde este resumen, y
/// la diferencia queda explicada: es lo sin sincronizar.
Future<
    ({
      double cupTotal,
      double cupConfirmado,
      double usdTotal,
      double usdConfirmado
    })> resumenPendienteEntrega(int? telegramId) async {
  if (telegramId == null) {
    return (
      cupTotal: 0.0,
      cupConfirmado: 0.0,
      usdTotal: 0.0,
      usdConfirmado: 0.0
    );
  }
  // CAMPO-15: del dueño los tres lectores devuelven 0 sin
  // leer nada; el resumen sale directo, sin cargar la foto.
  if (AuthService.esDelDueno(telegramId)) {
    return (
      cupTotal: 0.0,
      cupConfirmado: 0.0,
      usdTotal: 0.0,
      usdConfirmado: 0.0
    );
  }
  // 1.49 (A3a-04): foto única — los cubiertos y las listas
  // compartidas se leen UNA vez y los tres lectores
  // componen sobre la misma foto (antes cada uno releía
  // espejo, cola y libro por su cuenta).
  final cubiertos = await idsLiquidados(telegramId);
  final foto = await _cargarFotoPendiente(telegramId);
  final arq = await pendienteArqueo(telegramId,
      cubiertosPre: cubiertos, fotoPre: foto);
  return (
    cupTotal: await pendienteEntrega(telegramId,
        cubiertosPre: cubiertos, fotoPre: foto),
    cupConfirmado: arq.cup,
    usdTotal: await pendienteEntregaUsd(telegramId,
        cubiertosPre: cubiertos, fotoPre: foto),
    usdConfirmado: arq.usd,
  );
}

/// IDs que componen el pendiente confirmado (para op_ids de la liquidación).
Future<Map<String, List<int>>> idsPendienteArqueo(int? telegramId,
    {String moneda = 'CUP', Set<String>? cubiertosPre}) async {
  final res = <String, List<int>>{
    'pagos': [],
    'pagos_diarios': [],
    'ventas_suplementos': [],
    'servicio_ventas': [], // v1.8.0 (el servidor la lee con este nombre)
    'adelantos': [], // v1.8.0: la liquidación los saca del pendiente
  };
  if (telegramId == null) return res;
  // CAMPO-15: al dueño no se le ofrecen ids para liquidar.
  if (AuthService.esDelDueno(telegramId)) return res;
  // corr139-dinero nº5 (G5-01, BLOQUEANTE): normalizar la moneda
  // a la entrada y PASARLA al libro C1 — sin esto, al liquidar
  // en USD la lista de ids se filtraba contra el libro CUP, las
  // ventas USD ya cubiertas viajaban y la liquidación rebotaba
  // descuadrada en el servidor.
  moneda = moneda.trim().toUpperCase() == 'USD' ? 'USD' : 'CUP';
  final cubiertos = cubiertosPre ?? await idsLiquidados(telegramId);
  // 1.15-turnos (#2): ids ya cubiertos por el libro C1.
  final cubiertosLibro =
      await idsCubiertosLibroC1(telegramId, moneda: moneda);
  // 1.23 (auditoría extra #6): un pago anulado no se ofrece
  // para liquidar (su dinero ya no está en la gaveta).
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  final esUsd = moneda == 'USD';
  for (final p in await LocalDb.instance
      .mirrorFiltrado('pagos', {'telegram_user_id': telegramId})) {
    if (esUsd) continue; // los pagos siempre son CUP
    if (esPagoAnulado(p, anuladosCola)) continue;
    if (cubiertos.contains('pagos:${p['id']}')) continue;
    if (cubiertosLibro.contains('pagos:${p['id']}')) continue;
    if ((p['metodo'] as String?) == 'efectivo' &&
        esPendiente(p['entregado'])) {
      final id = (p['id'] as num?)?.toInt();
      if (id != null) res['pagos']!.add(id);
    }
  }
  for (final d in await _diariosEspejoDe(telegramId)) {
    if (esUsd) continue; // los pagos diarios siempre son CUP
    if (cubiertos.contains('pagos_diarios:${d['id']}')) continue;
    if (cubiertosLibro.contains('pagos_diarios:${d['id']}')) continue;
    // Fase A 2026-10-25 (A1): solo efectivo (sin método = efectivo
    // legacy); una transferencia no entra en op_ids de liquidación.
    if (esPendiente(d['entregado']) && esPagoDiarioEfectivo(d)) {
      final id = (d['id'] as num?)?.toInt();
      if (id != null) res['pagos_diarios']!.add(id);
    }
  }
  final ventas = esUsd ? await ventasSuplementosUsd() : await ventasSuplementosCup();
  for (final v in ventas) {
    // corr139-dinero nº7/nº8 (G5-02/G10-01): una venta por
    // transferencia no es efectivo a liquidar y una anulada
    // ya no es dinero en gaveta: ninguna viaja en los ids.
    if (esVentaSuplementoTransferencia(v)) continue;
    if (esVentaSuplementoAnulada(v)) continue;
    if (LocalDb.normalizarTelegramId(v['registrado_por']) != telegramId) {
      continue;
    }
    if (cubiertos.contains('ventas_suplementos:${v['id']}')) continue;
    if (cubiertosLibro.contains('ventas_suplementos:${v['id']}')) {
      continue;
    }
    if (esPendiente(v['entregado'])) {
      final id = (v['id'] as num?)?.toInt();
      if (id != null) res['ventas_suplementos']!.add(id);
    }
  }
  if (!esUsd) {
    // v61 (P1): por columnas (responsable + método, abajo); el
    // resto de guardas sigue en Dart.
    for (final v in await LocalDb.instance.servicioVentasPorFiltro(
        responsableId: telegramId, metodo: 'efectivo')) {
      final resp =
          LocalDb.normalizarTelegramId(v['responsable_efectivo_id']) ??
              LocalDb.normalizarTelegramId(v['registrado_por']);
      if (resp != telegramId) {
        continue;
      }
      if (cubiertos.contains('servicio_ventas:${v['id']}')) continue;
      // 1.15-turnos (#2): un id cubierto por el libro C1 no se
      // ofrece para liquidar (el libro ya descontó su monto).
      if (cubiertosLibro.contains('servicio_ventas:${v['id']}')) {
        continue;
      }
      if ((v['metodo'] as String?) == 'efectivo' &&
          LocalDb.intTol(v['casa']) != 1 &&
          esPendiente(v['entregado'])) {
        final id = (v['id'] as num?)?.toInt();
        if (id != null) res['servicio_ventas']!.add(id);
      }
    }
    // v1.8.0: adelantos vivos de su gaveta (en_pendiente=1 ya
    // codifica «aún no liquidados»: no hace falta el filtro de
    // cubiertos, que mira las liquidaciones por op_ids).
    // (M2-A A2) La lista sale de la MISMA decisión por fila que
    // el monto que descuenta pendienteArqueo
    // (adelantosEspejoQueDescuentan: overlay de correcciones y
    // anulaciones en cola). Antes se listaba el espejo crudo:
    // una corrección hacia dentro dejaba el id fuera (el
    // esperado descontaba y el servidor rechazaba por
    // descuadre), una hacia fuera o una anulación en cola lo
    // dejaba dentro (el servidor ya lo veía en otra gaveta o
    // anulado: mismo rechazo).
    for (final e in adelantosEspejoQueDescuentan(
      espejo: await LocalDb.instance.allMirror('adelantos'),
      opsPendientes: await LocalDb.instance.pendingOpsLectura(),
      telegramId: telegramId,
      normalizarTid: LocalDb.normalizarTelegramId,
    )) {
      res['adelantos']!.add(e.id);
    }
  }
  return res;
}

/// Entrenadores con pendiente de arqueo: [{telegram_id, nombre, cup, usd}].
/// Solo para el dueño.
Future<List<Map<String, dynamic>>> entrenadoresConPendiente() async {
  final porEntrenador = <int, Map<String, dynamic>>{};
  Future<void> acumular(int? tid, String? nombre, double cup, double usd) async {
    if (tid == null || (cup <= 0 && usd <= 0)) return;
    final e = porEntrenador.putIfAbsent(
        tid, () => {'telegram_id': tid, 'nombre': nombre ?? '—', 'cup': 0.0, 'usd': 0.0});
    e['cup'] = (e['cup'] as double) + cup;
    e['usd'] = (e['usd'] as double) + usd;
    if (nombre != null && nombre.isNotEmpty && e['nombre'] == '—') {
      e['nombre'] = nombre;
    }
  }

  // Se itera por entrenador conocido: los que tienen pagos/ventas.
  // 1.23 (Delta Argón 4ª#1A): snapshot de UNA pasada por tabla —
  // antes pagos_diarios se leía 2 veces, ventas_suplementos 3
  // (Cup + Usd + nombres) y servicio_ventas 2, y el nombre de cada
  // entrenador costaba un mirrorFiltrado('pagos') extra por
  // entrenador. tids y nombres salen de las mismas listas; los
  // MONTOS no cambian: siguen viniendo de pendienteArqueo(tid).
  final tids = <int>{};
  final nombresPago = <int, String>{};
  for (final p in await LocalDb.instance.pagosPorFiltro(metodo: 'efectivo')) {
    final tid = LocalDb.normalizarTelegramId(p['telegram_user_id']);
    if (tid == null) continue;
    tids.add(tid);
    final n = p['registrado_por'] as String?;
    if (n != null && n.isNotEmpty) {
      nombresPago.putIfAbsent(tid, () => n);
    }
  }
  final nombresDiarios = <int, String>{};
  for (final d in await LocalDb.instance.allMirror('pagos_diarios')) {
    final tid = LocalDb.normalizarTelegramId(d['registrado_por']);
    if (tid == null) continue;
    tids.add(tid);
    final n = d['registrado_por_nombre'] as String?;
    if (n != null && n.isNotEmpty) {
      nombresDiarios.putIfAbsent(tid, () => n);
    }
  }
  final nombresSupl = <int, String>{};
  for (final v in await LocalDb.instance.allMirror('ventas_suplementos')) {
    final tid = LocalDb.normalizarTelegramId(v['registrado_por']);
    if (tid == null) continue;
    tids.add(tid);
    final n = v['registrado_por_nombre'] as String?;
    if (n != null && n.isNotEmpty) {
      nombresSupl.putIfAbsent(tid, () => n);
    }
  }
  // 1.49 S-A3 (A3a-15): fuera el mapa nombresServ — se
  // declaraba y se leía como respaldo, pero su bucle nunca
  // insertaba (F1A-14 lo prohibió): siempre vacío, el
  // respaldo nunca resolvía nada.
  for (final v in await LocalDb.instance.allMirror('servicio_ventas')) {
    // 1.15 (Panel A1): el responsable del efectivo, no quien registró.
    final tid =
        LocalDb.normalizarTelegramId(v['responsable_efectivo_id']) ??
            LocalDb.normalizarTelegramId(v['registrado_por']);
    if (tid != null) tids.add(tid);
    // F1A-14 (1.48): `registrado_por_nombre` es el nombre de quien
    // REGISTRÓ, no el del responsable: NO se guarda bajo el tid del
    // responsable (pintaba al dueño como nombre del entrenador en
    // la hoja de liquidar). El nombre del responsable se resuelve
    // por tid desde el directorio canónico (abajo).
  }
  for (final l in await LocalDb.instance.allMirror('liquidaciones_caja')) {
    final tid = LocalDb.normalizarTelegramId(l['entrenador_telegram_id']);
    if (tid != null) tids.add(tid);
  }
  // CAMPO-15: el dueño nunca es una fila de esta lista (la
  // que alimenta la hoja «Liquidar Arqueo»): su fila «Jc»
  // con pendiente fue el defecto de campo.
  tids.remove(AuthService.telegramIdDueno);
  // F1A-14: el nombre manda desde el directorio canónico por tid.
  final canonPend = await nombresCanonEntrenadores();
  // Nombre de cada entrenador (del primer pago/venta que aparezca).
  for (final tid in tids) {
    // 1.15 (Panel A1): nombres también desde diarios, suplementos
    // y servicios (un entrenador sin pagos no salía con nombre).
    final nombre = canonPend[tid] ??
        nombresPago[tid] ??
        nombresDiarios[tid] ??
        nombresSupl[tid];
    final pend = await pendienteArqueo(tid);
    await acumular(tid, nombre, pend.cup, pend.usd);
  }
  // (1.36 H-B4 136-1054) el orden convierte el USD con la
  // tasa vigente de ajustes: sumar cup+usd a pelo trataba
  // 1 USD como 1 CUP y un entrenador con dólares quedaba
  // por debajo de otro con menos dinero real. Sin tasa
  // leíble, el criterio explícito es CUP primero y USD
  // como desempate (nunca mezclados).
  final aj = await LocalDb.instance.getAjustes();
  final tasa = montoAjusteTolerante(aj['tasa_usd']) ?? 0;
  double totalOrd(Map<String, dynamic> e) {
    final cup = e['cup'] as double;
    final usd = e['usd'] as double;
    return tasa > 0 ? cup + usd * tasa : cup;
  }

  final lista = porEntrenador.values.toList()
    ..sort((a, b) {
      final c = totalOrd(b).compareTo(totalOrd(a));
      if (c != 0) return c;
      return (b['usd'] as double).compareTo(a['usd'] as double);
    });
  return lista;
}

/// Historial de liquidaciones de un entrenador (más recientes primero).
Future<List<Map<String, dynamic>>> liquidacionesDeEntrenador(
    int telegramId) async {
  final res = <Map<String, dynamic>>[];
  for (final l
      in await LocalDb.instance.allMirror('liquidaciones_caja')) {
    if (LocalDb.normalizarTelegramId(l['entrenador_telegram_id']) ==
        telegramId) {
      res.add(l);
    }
  }
  res.sort((a, b) =>
      '${b['creada_en']}'.compareTo('${a['creada_en']}'));
  return res;
}

/// (M2-A A1) ¿Ya hay una liquidación EN COLA (sin sincronizar)
/// para este entrenador y moneda? Cada llamada a
/// [crearLiquidacion] acuñaba un UUID fresco: el doble toque (la
/// guarda del Arqueo llegaba tras el diálogo de confirmación) o
/// la re-confirmación desde Pendiente encolaban DOS liquidar_caja
/// sobre el mismo pendiente; el servidor aplicaba la primera y
/// dejaba la segunda como diferencia falsa en el expediente. La
/// guarda vive en el servicio (todas las vías pasan por aquí) y
/// escanea la cola, que es la foto que importa: una liquidación
/// ya sincronizada sale en el espejo y su pendiente ya bajó.
/// 1.49 S-A3 (A3a-14): el escaneo de la cola en busca de la
/// liquidación de (entrenador, moneda) vive en UN sitio;
/// [liquidacionEnCola] y [uuidLiquidacionEnCola] eran el
/// mismo bucle con dos salidas.
Future<Map<String, dynamic>?> _liquidacionEnColaOp(
    int entrenadorTelegramId, String moneda) async {
  final monedaNorm = moneda.trim().toUpperCase();
  for (final op in await LocalDb.instance.pendingOpsLectura()) {
    if ('${op['tipo']}' != 'liquidar_caja') continue;
    try {
      final p = jsonDecode(op['payload'] as String) as Map<String, dynamic>;
      if (LocalDb.normalizarTelegramId(p['entrenador_telegram_id']) !=
          entrenadorTelegramId) {
        continue;
      }
      final m = '${p['moneda'] ?? 'CUP'}'.trim().toUpperCase();
      if (m == monedaNorm) return op;
    } catch (_) {}
  }
  return null;
}

Future<bool> liquidacionEnCola(
        int entrenadorTelegramId, String moneda) async =>
    await _liquidacionEnColaOp(entrenadorTelegramId, moneda) != null;

/// Crea una liquidación de caja (solo dueño). Encola la op `liquidar_caja`
/// con UUID idempotente y dispara el push en segundo plano.
/// Devuelve el UUID de la liquidación.
Future<String> crearLiquidacion({
  required int entrenadorTelegramId,
  required String entrenadorNombre,
  required double montoEsperado,
  required double montoEntregado,
  required Map<String, List<int>> opIds,
  String moneda = 'CUP',
  String? nota,
  bool abrirExpediente = false,
  String? explicacionExpediente,
}) async {
  if (!AuthService().isOwner) {
    throw Exception('Solo el dueño puede liquidar caja');
  }
  // CAMPO-15: ni el propio dueño puede liquidarse a sí
  // mismo — su efectivo nunca fue pendiente a entregar.
  if (AuthService.esDelDueno(entrenadorTelegramId)) {
    throw Exception('El dueño no se liquida a sí mismo: '
        'el efectivo que él recoge no es pendiente a '
        'entregar.');
  }
  // Autoauditoría 1.22 #2 (D2-08): NaN no es < 0 ni supera lo
  // esperado (comparaciones falsas): sin el chequeo de finito,
  // una liquidación NaN viajaba en el payload.
  // DIN2-1-20 (1.49): normalización a centavos en el
  // borde, una sola vez y explícita — los importes
  // nacen de pads de 2 decimales y de sumas del
  // espejo; sin esto, un importe con más decimales se
  // guardaba crudo mientras la UI lo enseñaba
  // redondeado (deriva de centavos por operación).
  if (!montoEsperado.isFinite || !montoEntregado.isFinite) {
    throw Exception('Montos inválidos');
  }
  // La normalización va DESPUÉS del chequeo de finito:
  // round() sobre NaN/infinito lanzaría otro error.
  montoEsperado = (montoEsperado * 100).round() / 100;
  montoEntregado = (montoEntregado * 100).round() / 100;
  if (montoEsperado < 0 || montoEntregado < 0) {
    throw Exception('Montos no pueden ser negativos');
  }
  // DIN2-1-03 (1.49): red de motor de la regla P-GES-19 —
  // entregado 0 con esperado positivo convierte TODO el
  // pendiente en arrastre sin que entre un billete; ninguna
  // vía (Detalle, Pendiente, hoja) puede encolarlo.
  if (montoEntregado == 0 && montoEsperado > 0) {
    throw Exception('No se puede entregar 0 con pendiente: '
        'registra el importe realmente entregado.');
  }
  if (montoEntregado - montoEsperado > 0.01) {
    throw Exception('Lo entregado no puede superar lo esperado');
  }
  // (M2-A A1) una liquidación por entrenador+moneda en vuelo:
  // la segunda encolada sobre el mismo pendiente es siempre un
  // duplicado (doble toque o doble vía), nunca una segunda
  // liquidación legítima — la legítima espera a que la primera
  // sincronice y el pendiente se recalcule.
  if (await liquidacionEnCola(entrenadorTelegramId, moneda)) {
    throw Exception(
        'Ya hay una liquidación de este entrenador en cola de '
        'sincronización: espera a que sincronice antes de '
        'liquidar de nuevo.');
  }
  final liqId = const Uuid().v4();
  final db = LocalDb.instance;
  // F1A-17 (1.48): comprobación + encolado en UNA transacción
  // (patrón atómico de P-GES-06): dos invocaciones concurrentes
  // ya no pueden encolar dos liquidar_caja del mismo pendiente.
  final dLiq = await db.db;
  await dLiq.transaction((txn) async {
    final enCola = await txn.query('ops_queue',
        columns: ['payload'],
        where: "tipo = 'liquidar_caja' AND estado IN "
            "('pendiente', 'enviada', 'error')");
    for (final op in enCola) {
      // A3a-25: sin try que trague — un payload ilegible
      // aborta el encolado (fail-closed, dinero).
      final pl = payloadCandidataAntiDuplicado(
          op['payload'], 'liquidación de caja');
      if (LocalDb.normalizarTelegramId(
              pl['entrenador_telegram_id']) ==
          entrenadorTelegramId &&
          '${pl['moneda'] ?? 'CUP'}'.trim().toUpperCase() ==
              moneda.trim().toUpperCase()) {
        throw Exception(
            'Ya hay una liquidación de este entrenador en cola de '
            'sincronización: espera a que sincronice antes de '
            'liquidar de nuevo.');
      }
    }
    await db.queueOp(
    txn: txn,
    opUuid: liqId,
    tipo: 'liquidar_caja',
    payload: {
      'liquidacion_id': liqId,
      'entrenador_telegram_id': entrenadorTelegramId,
      'entrenador_nombre': entrenadorNombre,
      'monto_esperado': montoEsperado,
      'monto_entregado': montoEntregado,
      'moneda': moneda,
      'op_ids': opIds,
      if (nota != null && nota.isNotEmpty) 'nota': nota,
      // T5 (1.20): marca del dueño para abrir el expediente
      // de diferencia EN la misma op (el servidor lo crea
      // en su transacción, solo si hay diferencia real).
      if (abrirExpediente) 'abrir_expediente': true,
      if (abrirExpediente &&
          explicacionExpediente != null &&
          explicacionExpediente.trim().isNotEmpty)
        'explicacion': explicacionExpediente.trim(),
      'creada_en': isoHabana(ahoraHabana()),
    },
    );
  });
  // Push en segundo plano; el pull silencioso posterior trae la fila
  // espejo (invariante 1C: _download inmediato tras el 200 OK).
  unawaited(SyncEngine.instance.push().then((_) {}, onError: (_) {}));
  return liqId;
}

/// (M2-BC B2) Deshacer una liquidación RECIÉN creada: borra su
/// op `liquidar_caja` de la cola si y solo si sigue en el
/// teléfono (estado pendiente/error: nunca subió). Es el patrón
/// del Deshacer del cobro y de la venta de servicios: la
/// comprobación y el borrado van en UNA transacción y se lee y
/// se borra SOLO por txn (leer por LocalDb.instance.db dentro
/// de una transacción bloquea sqflite). Si la op ya se aplicó,
/// NO se toca nada y devuelve false: una liquidación confirmada
/// por el servidor jamás se «deshace» en local a la ligera (su
/// corrección es otra liquidación/expediente, no un borrado).
/// El expediente de diferencia, si la op lo abría, nace en el
/// servidor con la MISMA op: borrarla lo borra todo atómico.
/// P-GES-25 (1.48): meta con la FOTO de la última op
/// deshecha (su fila entera + el objetivo nombrado + la
/// hora). Deshacer deja de ser un borrado sin rastro: la
/// reversión es RECUPERABLE con [restaurarUltimaOpDeshecha]
/// mientras la op no haya vuelto a la cola por otra vía.
const kMetaUltimaOpDeshecha = 'ultima_op_deshecha';

/// Guarda la foto de la op [opUuid] antes de deshacerla.
/// [objetivo] nombra lo que se deshace («la liquidación de
/// X (7.500 CUP)», «el cobro de 4.000 CUP»): la recuperación
/// y los avisos lo dicen con ese nombre, no con un uuid.
Future<bool> guardarFotoOpDeshecha(String opUuid, String objetivo) async {
  try {
    final d = await LocalDb.instance.db;
    final rows = await d.query('ops_queue',
        where: 'op_uuid = ?', whereArgs: [opUuid], limit: 1);
    if (rows.isEmpty) return false;
    await LocalDb.instance.setMeta(
        kMetaUltimaOpDeshecha,
        jsonEncode({
          'fila': rows.first,
          'objetivo': objetivo,
          'hora': isoHabana(ahoraHabana()),
        }));
    return true;
  } catch (_) {
    return false;
  }
}

/// DIN2-5-14 (1.49): invalida la foto de la op [opUuid] si
/// es la que vive en meta — se usa cuando el borrado de la
/// op tocó 0 filas (un push la subió entre la foto y el
/// borrado): sin esto, la foto de una op que SÍ subió
/// quedaba viva y un «Recuperar» posterior la resucitaba
/// duplicada contra el servidor. Solo borra si el uuid de
/// la foto coincide; otra foto más nueva no se toca.
Future<void> invalidarFotoOpDeshecha(String opUuid) async {
  try {
    final crudo = await LocalDb.instance.getMeta(kMetaUltimaOpDeshecha);
    if (crudo == null || crudo.isEmpty) return;
    final snap = jsonDecode(crudo) as Map<String, dynamic>;
    final fila = Map<String, dynamic>.from(snap['fila'] as Map);
    if ('${fila['op_uuid'] ?? ''}' != opUuid) return;
    await LocalDb.instance.setMeta(kMetaUltimaOpDeshecha, '');
  } catch (_) {}
}

/// Devuelve a la cola la última op deshecha, tal cual
/// estaba (su estado de cola se conserva; 1.50 A3a-24: un
/// estado que no sea pendiente/error se REHÚSA, no se
/// normaliza — esa op ya subió). Si la op ya volvió a la cola
/// por otra vía, NO se duplica: devuelve ok=false con el
/// objetivo para que la pantalla lo diga.
Future<({bool ok, String objetivo})> restaurarUltimaOpDeshecha() async {
  try {
    final crudo = await LocalDb.instance.getMeta(kMetaUltimaOpDeshecha);
    if (crudo == null || crudo.isEmpty) return (ok: false, objetivo: '');
    final snap = jsonDecode(crudo) as Map<String, dynamic>;
    final fila = Map<String, dynamic>.from(snap['fila'] as Map);
    final objetivo = '${snap['objetivo'] ?? 'la operación'}';
    final uuid = '${fila['op_uuid'] ?? ''}';
    if (uuid.isEmpty) return (ok: false, objetivo: objetivo);
    final d = await LocalDb.instance.db;
    final existe = await d.query('ops_queue',
        columns: ['op_uuid'],
        where: 'op_uuid = ?',
        whereArgs: [uuid],
        limit: 1);
    if (existe.isNotEmpty) return (ok: false, objetivo: objetivo);
    // DIN2-2-07 (1.49): si la foto es una liquidación y YA
    // hay otra liquidación en cola para el mismo
    // entrenador y moneda (una re-liquidación cubrió los
    // mismos ids mientras tanto), resucitarla encolaría
    // un duplicado sobre el mismo pendiente — la misma
    // guarda liquidacionEnCola de crearLiquidacion. Se
    // rehúsa y la foto se CONSERVA (no se borra la meta):
    // cuando la otra liquidación sincronice, recuperar
    // podrá juzgarse de nuevo.
    if ('${fila['tipo']}' == 'liquidar_caja') {
      try {
        final p = jsonDecode('${fila['payload'] ?? ''}')
            as Map<String, dynamic>;
        final tidFoto = LocalDb.normalizarTelegramId(
            p['entrenador_telegram_id']);
        final monedaFoto = '${p['moneda'] ?? 'CUP'}';
        if (tidFoto != null &&
            await liquidacionEnCola(tidFoto, monedaFoto)) {
          return (ok: false, objetivo: objetivo);
        }
      } catch (_) {
        // Payload ilegible: la op restaurada la juzgará el
        // servidor por su op_uuid (deduplica, verificado en
        // la 1.48); no se bloquea la recuperación por esto.
      }
    }
    // 1.50 (A3a-24): una foto cuyo estado NO es pendiente/
    // error es una op que ya subió (enviada/aplicada): no se
    // normaliza a 'pendiente' ni se reencola — sería un
    // duplicado contra el servidor. Se rehúsa y la foto
    // envenenada se descarta.
    if (fila['estado'] != 'pendiente' && fila['estado'] != 'error') {
      await LocalDb.instance.setMeta(kMetaUltimaOpDeshecha, '');
      return (ok: false, objetivo: objetivo);
    }
    await d.insert('ops_queue', fila);
    await LocalDb.instance.setMeta(kMetaUltimaOpDeshecha, '');
    // DIN2-2-08 (1.49): la op restaurada EMPUJA, como los
    // demás motores de dinero — sin push quedaba dormida
    // en el teléfono hasta el siguiente ciclo de sync.
    unawaited(SyncEngine.instance.push().then((_) {}, onError: (_) {}));
    return (ok: true, objetivo: objetivo);
  } catch (_) {
    return (ok: false, objetivo: '');
  }
}

Future<bool> deshacerLiquidacion(String opUuid) async {
  // P-GES-25 (1.48): antes de borrar, la foto de la op —
  // la liquidación deshecha se puede recuperar.
  var objetivo = 'la liquidación';
  try {
    final filasFoto = await LocalDb.instance.db.then((d) => d.query(
        'ops_queue',
        columns: ['payload'],
        where: 'op_uuid = ?',
        whereArgs: [opUuid],
        limit: 1));
    if (filasFoto.isNotEmpty) {
      final p = jsonDecode(filasFoto.first['payload'] as String)
          as Map<String, dynamic>;
      final nombre = '${p['entrenador_nombre'] ?? ''}'.trim();
      final monto = (p['monto_entregado'] as num?)?.toDouble();
      final moneda = '${p['moneda'] ?? 'CUP'}';
      objetivo = 'la liquidación'
          '${nombre.isNotEmpty ? ' de $nombre' : ''}'
          '${monto != null ? ' (${fmtMonto(monto)} $moneda)' : ''}';
    }
  } catch (_) {}
  // 1.50 (A3a-24): el bool de la foto MANDA, como en cobros
  // (DIN2-5-14) — sin foto no hay red de recuperación y no se
  // deshace; y si la transacción no borra (la op ya subió o
  // no es liquidación), la foto se invalida: dejarla viva
  // permitiría «recuperar» una op que el servidor ya tiene.
  final fotoOk = await guardarFotoOpDeshecha(opUuid, objetivo);
  if (!fotoOk) return false;
  final raw = await LocalDb.instance.db;
  try {
    final ok = await raw.transaction((txn) async {
      final rows = await txn.query('ops_queue',
          columns: ['tipo', 'estado'],
          where: 'op_uuid = ?',
          whereArgs: [opUuid]);
      if (rows.isEmpty) throw StateError('deshacer: sin op');
      if ('${rows.first['tipo']}' != 'liquidar_caja') {
        throw StateError('deshacer: no es liquidación');
      }
      final estado = '${rows.first['estado']}';
      if (estado != 'pendiente' && estado != 'error') {
        throw StateError('deshacer: ya sincronizada');
      }
      final n = await txn.delete('ops_queue',
          where: "op_uuid = ? AND estado IN ('pendiente','error')",
          whereArgs: [opUuid]);
      if (n == 0) throw StateError('deshacer: borrado en 0');
      return true;
    });
    return ok;
  } on StateError {
    // 1.50 (A3a-24): no se deshizo — la foto no puede quedar
    // viva (restaurar resucitaría una op que sigue en cola o
    // que ya subió: duplicado contra el servidor).
    await invalidarFotoOpDeshecha(opUuid);
    return false;
  }
}

/// (M2-BC B2) UUID de la liquidación EN COLA de un
/// entrenador+moneda (la pareja de [liquidacionEnCola], que
/// solo dice si existe): la UI lo necesita para ofrecer el
/// Deshacer y el sello «Liquidado» mientras la op no sube.
Future<String?> uuidLiquidacionEnCola(
    int entrenadorTelegramId, String moneda) async {
  // A3a-14: delega en el escaneo único _liquidacionEnColaOp.
  final op = await _liquidacionEnColaOp(entrenadorTelegramId, moneda);
  return op == null ? null : '${op['op_uuid']}';
}

/// (M2-BC B1) Texto del resumen de una liquidación, listo para
/// enviar por WhatsApp al entrenador (constancia para ambas
/// partes): qué entregó, qué quedó de arrastre y de qué pagos
/// salió (conteo por categoría de los op_ids liquidados). Es
/// PURO: se compone ANTES de encolar la liquidación, con la
/// misma foto que viaja en la op.
String resumenLiquidacionTexto({
  required String nombre,
  required DateTime fecha,
  required String moneda,
  required double esperado,
  required double entregado,
  required Map<String, List<int>> opIds,
  String? nota,
}) {
  const etiquetas = {
    'pagos': 'mensualidades',
    'pagos_diarios': 'pagos diarios',
    'ventas_suplementos': 'ventas de suplementos',
    'servicio_ventas': 'servicios',
    'adelantos': 'adelantos saldados',
  };
  String dos(int n) => n.toString().padLeft(2, '0');
  final f = '${dos(fecha.day)}/${dos(fecha.month)}/${fecha.year}';
  final diferencia = esperado - entregado;
  final partes = <String>[
    for (final e in etiquetas.entries)
      if ((opIds[e.key]?.length ?? 0) > 0)
        '${opIds[e.key]!.length} ${e.value}',
  ];
  final buf = StringBuffer()
    ..writeln('🧾 *Liquidación de caja — Iron Body Gym*')
    ..writeln('Entrenador: $nombre')
    ..writeln('Fecha: $f')
    ..writeln('Esperado: ${fmtMonto(esperado)} $moneda')
    ..writeln('Entregado: ${fmtMonto(entregado)} $moneda')
    ..writeln(diferencia > 0.01
        ? 'Queda de arrastre: ${fmtMonto(diferencia)} $moneda'
        : 'Sin diferencia: todo entregado.')
    ..write(partes.isEmpty
        ? 'Salió del saldo de arrastre anterior.'
        : 'Salió de: ${partes.join(' · ')}.');
  if (nota != null && nota.trim().isNotEmpty) {
    buf.write('\nNota: ${nota.trim()}');
  }
  return buf.toString();
}

/// (M2-BC B5) TODAS las liquidaciones del espejo, más
/// recientes primero: la materia prima de la vista única
/// «Últimas liquidaciones» (el historial por entrenador de
/// [liquidacionesDeEntrenador] sigue siendo el detalle).
Future<List<Map<String, dynamic>>> todasLasLiquidaciones() async {
  final res = <Map<String, dynamic>>[
    ...await LocalDb.instance.allMirror('liquidaciones_caja'),
  ];
  res.sort((a, b) =>
      '${b['creada_en']}'.compareTo('${a['creada_en']}'));
  return res;
}

/// (M2-BC B3) Umbrales de la alerta de pendiente acumulado
/// del Panel: un entrenador «lleva días sin entregar» cuando
/// su pago pendiente más viejo pasa de [kDiasAlertaPendiente]
/// días o el monto pasa de [kMontoAlertaPendienteCup] /
/// [kMontoAlertaPendienteUsd]. Decisión de esta oleada (el
/// estudio no fijaba cifras): 3 días o 5 000 CUP o 100 USD.
const int kDiasAlertaPendiente = 3;
const double kMontoAlertaPendienteCup = 5000;
const double kMontoAlertaPendienteUsd = 100;

/// (M2-BC B3) ¿El pendiente de un entrenador merece la fila
/// de urgencia en «Hoy hay que…»? PURO.
bool pendienteAcumuladoEnAlerta({
  required int dias,
  required double cup,
  required double usd,
}) =>
    dias >= kDiasAlertaPendiente ||
    cup >= kMontoAlertaPendienteCup ||
    usd >= kMontoAlertaPendienteUsd;

/// 1.39 (G-A-44): ids de incidencias cuya decisión (aprobar
/// o descartar) ya se ENCOLÓ en este teléfono y sigue en
/// cola (pendiente/enviada/error). aprobar/descartar solo
/// encolan la op: el espejo sigue diciendo 'pendiente'
/// hasta que el servidor la aplique y baje el cambio, y sin
/// esta marca la incidencia volvía a ofrecerse accionable
/// (el dueño podía encolar después la decisión contraria).
Future<Set<String>> incidenciasSyncConDecisionEnCola() async {
  final ids = <String>{};
  for (final op in await LocalDb.instance.pendingOpsLectura()) {
    if (op['tipo'] != 'aprobar_incidencia_sync' &&
        op['tipo'] != 'descartar_incidencia_sync') {
      continue;
    }
    try {
      final p = jsonDecode(op['payload'] as String)
          as Map<String, dynamic>;
      final id = '${p['incidencia_id'] ?? ''}';
      if (id.isNotEmpty) ids.add(id);
    } catch (_) {}
  }
  return ids;
}

/// Incidencias de sync pendientes de revisión (solo dueño).
/// 1.39 (G-A-44): las que ya tienen una decisión encolada en
/// este teléfono salen de Pendientes (su decisión va
/// enviada; si la op sale de la cola sin aplicarse —p. ej.
/// rechazada— y el espejo sigue 'pendiente', reaparecen).
Future<List<Map<String, dynamic>>> incidenciasSyncPendientes() async {
  final conDecision = await incidenciasSyncConDecisionEnCola();
  final res = <Map<String, dynamic>>[];
  for (final i in await LocalDb.instance.allMirror('incidencias_sync')) {
    if ((i['estado'] as String?) == 'pendiente' &&
        !conDecision.contains('${i['id']}')) {
      res.add(i);
    }
  }
  res.sort((a, b) => '${a['creada_en']}'.compareTo('${b['creada_en']}'));
  return res;
}

/// 1.39 (G11-04): los ÚNICOS estados válidos de
/// incidencias_sync.estado. «Resueltas» son solo aprobada y
/// descartada: cualquier otro valor es una fila corrupta y no
/// se cuela como resuelta.
const kEstadosResueltosSync = <String>{'aprobada', 'descartada'};

bool esEstadoResolucionSyncValido(String? estado) =>
    estado != null && kEstadosResueltosSync.contains(estado);

/// Historial de incidencias de sync ya resueltas (solo dueño).
Future<List<Map<String, dynamic>>> incidenciasSyncResueltas() async {
  final res = <Map<String, dynamic>>[];
  for (final i in await LocalDb.instance.allMirror('incidencias_sync')) {
    if (esEstadoResolucionSyncValido(i['estado'] as String?)) {
      res.add(i);
    }
  }
  res.sort((a, b) => '${b['creada_en']}'.compareTo('${a['creada_en']}'));
  return res;
}

/// 1.50 (A3a-25): decodifica el payload de una op CANDIDATA
/// en un chequeo anti-duplicado. Fail-closed: si no se
/// puede leer, NO se sigue como si no hubiera duplicado
/// (antes el catch tragaba el payload ilegible y el bucle
/// encolaba el duplicado): se aborta con un error
/// accionable que nombra la operación pendiente ilegible.
Map<String, dynamic> payloadCandidataAntiDuplicado(
    Object? crudo, String contexto) {
  try {
    final pl = jsonDecode(crudo as String);
    if (pl is Map<String, dynamic>) return pl;
  } catch (_) {}
  throw Exception(
      'Hay una operación pendiente ilegible en la cola '
      '($contexto): no se puede descartar un duplicado. '
      'Revisa la cola en Salud y vuelve a intentarlo.');
}

/// Aprueba una incidencia: el servidor aplica la op original a su tabla
/// destino. Solo dueño.
/// F1A-17 (1.48): decisión de incidencia atómica — la
/// comprobación de «ya hay decisión en cola» y el encolado van
/// en UNA transacción (patrón P-GES-06), no en dos pasos.
Future<void> _encolarDecisionIncidencia(
    String tipo, Map<String, dynamic> payload) async {
  final db = LocalDb.instance;
  final d = await db.db;
  await d.transaction((txn) async {
    final enCola = await txn.query('ops_queue',
        columns: ['payload'],
        where: "tipo IN ('aprobar_incidencia_sync', "
            "'descartar_incidencia_sync') AND estado IN "
            "('pendiente', 'enviada', 'error')");
    for (final op in enCola) {
      // A3a-25: mismo fail-closed — el payload ilegible de
      // una candidata aborta, no se traga.
      final pl = payloadCandidataAntiDuplicado(
          op['payload'], 'decisión de incidencia');
      if ('${pl['incidencia_id'] ?? ''}' ==
          '${payload['incidencia_id'] ?? ''}') {
        throw Exception(
            'Ya hay una decisión en cola para esta incidencia');
      }
    }
    await db.queueOp(
      txn: txn,
      opUuid: const Uuid().v4(),
      tipo: tipo,
      payload: payload,
    );
  });
}

Future<void> aprobarIncidenciaSync(String incidenciaId) async {
  if (!AuthService().isOwner) {
    throw Exception('Solo el dueño puede aprobar incidencias');
  }
  // 1.39 (G11-04): guarda en la ACCIÓN, no solo en la lista —
  // si ya hay una decisión encolada para esta incidencia, no
  // cabe una segunda (ni contradictoria) para la misma.
  if ((await incidenciasSyncConDecisionEnCola()).contains(incidenciaId)) {
    throw Exception(
        'Ya hay una decisión en cola para esta incidencia');
  }
  await _encolarDecisionIncidencia(
      'aprobar_incidencia_sync', {'incidencia_id': incidenciaId});
  unawaited(SyncEngine.instance.push().then((_) {}, onError: (_) {}));
}

/// Descarta una incidencia de sync. Solo dueño.
Future<void> descartarIncidenciaSync(String incidenciaId,
    {String? nota}) async {
  if (!AuthService().isOwner) {
    throw Exception('Solo el dueño puede descartar incidencias');
  }
  // 1.39 (G11-04): misma guarda que aprobar.
  if ((await incidenciasSyncConDecisionEnCola()).contains(incidenciaId)) {
    throw Exception(
        'Ya hay una decisión en cola para esta incidencia');
  }
  await _encolarDecisionIncidencia('descartar_incidencia_sync', {
    'incidencia_id': incidenciaId,
    if (nota != null && nota.isNotEmpty) 'nota': nota,
  });
  unawaited(SyncEngine.instance.push().then((_) {}, onError: (_) {}));
}

/// F1A-08 (1.48): lectura tolerante ÚNICA de pagado_hasta — la fila
/// del espejo puede traerlo como no-texto (GF-085 lo corrigió en el
/// estado de cuenta y el cast duro `as String?` seguía vivo en
/// porVencer/mensajeWaSegunEstado, tumbando la superficie entera).
String? pagadoHastaTexto(dynamic v) => v == null ? null : '$v';

/// Días restantes de vigencia (negativo si vencido, null si sin pagos).
int? diasRestantes(String? pagadoHasta) {
  // 1.28 (M4-A3): fecha ilegible o inventada → null («sin
  // pagos»), nunca una excepción en pleno build ni un «al día»
  // fantasma: antes int.parse lanzaba con texto no numérico y
  // DateTime.utc(2026, 13, 1) normalizaba el mes 13 a enero
  // del año siguiente. v1.3.2 (Argón post-fix): la fecha se
  // extrae tal cual y se compara en UTC (nada de .toUtc()
  // previo, que por la noche restaba 1 día a todas).
  final ph = fechaIsoEstricta(pagadoHasta);
  if (ph == null) return null;
  final hoy = ahoraHabana();
  final hoyDia = DateTime.utc(hoy.year, hoy.month, hoy.day);
  return ph.difference(hoyDia).inDays;
}

/// Texto de estado de mensualidad para listas.
String textoEstado(String? pagadoHasta) {
  final d = diasRestantes(pagadoHasta);
  if (d == null) return 'Sin pagos registrados';
  if (d < 0) return 'Vencido hace ${-d} día${-d == 1 ? '' : 's'}';
  if (d == 0) return 'Vence hoy';
  return '$d día${d == 1 ? '' : 's'} restantes';
}

/// Lista de clientes activos. Si `q` está vacío devuelve TODOS ordenados
/// por nombre; si no, filtra por nombre, carnet o teléfono.
Future<List<Map<String, dynamic>>> listaClientes([String q = '']) async {
  final nq = _norm(q);
  final digitos =
      q.replaceAll(_reNoDigito, ''); // para carnet/teléfono
  final rows = await _activos();
  List<Map<String, dynamic>> res;
  if (nq.isEmpty && digitos.isEmpty) {
    res = rows;
  } else {
    res = rows.where((c) {
      // 1.36 H-C3 (136-1049, GF-086): se filtra por el
      // _norm(nombre) CALCULADO: el nombre_norm cacheado
      // podía quedar obsoleto al renombrar y el cliente
      // renombrado no aparecía por su nombre nuevo.
      final norm = _norm('${c['nombre'] ?? ''}');
      if (nq.isNotEmpty && norm.contains(nq)) return true;
      // Cliente protegido (2026-10-26, Protegido 2 H1): al
      // protegido solo se llega por nombre; los dígitos (carnet,
      // teléfono) no lo encuentran para un no-dueño.
      if (esVistaProtegida(c)) return false;
      if (digitos.isNotEmpty) {
        for (final k in ['telefono', 'movil', 'carnet']) {
          final v = '${c[k] ?? ''}'.replaceAll(_reNoDigito, '');
          if (v.contains(digitos)) return true;
        }
      }
      return false;
    }).toList();
  }
  res.sort(compararPorNombre);
  return res;
}

/// Clientes que vencen en los próximos `dias` (incluye hoy).
Future<List<Map<String, dynamic>>> porVencer(
    {int dias = 3,
    List<Map<String, dynamic>>? activosPre,
    Set<int>? congeladosPre}) async {
  final hoy = _hoyIso();
  // 1.24 B2: límite por aritmética de fecha pura (sumarDiasIso),
  // no por Duration sobre el wall-clock.
  final limIso = sumarDiasIso(hoy, dias);
  final rows = activosPre ?? await _activos();
  final congelados = congeladosPre ?? await _congeladosEnCurso();
  final res = rows.where((c) {
    // F1A-11: la ruta por defecto tampoco lista cuentas de prueba.
    if (esClienteDePrueba(c)) return false;
    // v1.7.0: la Cuenta a la Casa nunca está «por vencer».
    if (esCuentaCasa(c)) return false;
    // Yunque B (YB-FLU-01): ni el cliente en pausa.
    if (_enPausa(c, congelados)) return false;
    final ph = pagadoHastaTexto(c['pagado_hasta']);
    // v1.3.7: excluye los que vencen hoy (tienen su propio segmento).
    return ph != null &&
        ph.compareTo(hoy) > 0 &&
        ph.compareTo(limIso) <= 0;
  }).toList();
  res.sort((a, b) => '${a['pagado_hasta']}'.compareTo('${b['pagado_hasta']}'));
  return res;
}

// =====================================================================
// v1.3.6 (ítem 1A): bandeja "Avisos WhatsApp de Hoy".
// =====================================================================

/// Línea de cierre de los mensajes que la app compone para
/// WhatsApp (decisión de Jc, 2026-11-01): aclara que los envía el
/// sistema de gestión automático, no una persona. No dice «no
/// respondas»: en los avisos de vencimiento el cliente responde
/// para pedir los datos de transferencia y eso sí lo atiende
/// una persona. Ampliación del mismo día (Jc): si el cliente va
/// a responder de alguna forma, debe hacerlo al 58191577, que es
/// el número de Jc (los avisos pueden salir desde el teléfono de
/// un entrenador, pero la respuesta la atiende él).
const String lineaMensajeAutomatico =
    '\n\n🤖 _Mensaje automático de nuestro sistema de gestión; '
    'no lo envía una persona. Si vas a responder, escríbenos '
    'al 58191577._';

/// Mensaje de entrega del PIN de acceso a la app de
/// Clientes. Yunque 1.34 (C6-4): UNA sola fuente — vivía
/// duplicado en el modal de PIN y en Control de acceso, y
/// ninguna de las dos copias cerraba con la línea automática
/// de la regla de Jc (2026-11-01).
String mensajePinAcceso({
  required String nombre,
  required String telefono8,
  required String pin,
}) =>
    'Hola $nombre, tu acceso a Iron Body App:\n'
    'Teléfono: $telefono8\n'
    'PIN: $pin\n'
    'Descarga la app y entra con estos datos.'
    '$lineaMensajeAutomatico';

/// 1.24.2: textos de aviso de vencimiento por WhatsApp — fuente
/// única que comparten la bandeja de avisos y los avisos directos
/// desde Buscar (botón en la fila y selección múltiple).
String mensajeWaVencido(String nombre) =>
    'Hola $nombre 👋, te escribe Iron Body Gym 🏋️.\n'
    '⏰ Tu mensualidad está vencida. Puedes renovarla pasando por '
    'el gym 🏋️ o por transferencia 💸 (respóndenos y te pasamos '
    'los datos). ¡Te esperamos para seguir entrenando! 💪'
    '$lineaMensajeAutomatico';

String mensajeWaVenceHoy(String nombre) =>
    'Hola $nombre 👋, te escribe Iron Body Gym 🏋️.\n'
    '📅 Tu mensualidad vence hoy. Puedes renovarla pasando por '
    'el gym 🏋️ o por transferencia 💸 (respóndenos y te pasamos '
    'los datos). ¡Te esperamos! 💪'
    '$lineaMensajeAutomatico';

String mensajeWaPorVencer(String nombre, String fechaCorta) =>
    'Hola $nombre 👋, te escribe Iron Body Gym 🏋️.\n'
    '📅 Tu mensualidad vence el $fechaCorta. ¡No olvides renovar '
    'a tiempo! Puedes hacerlo pasando por el gym 🏋️ o por '
    'transferencia 💸 (respóndenos y te pasamos los datos). 💪'
    '$lineaMensajeAutomatico';

/// 1.36 (136-251): el texto del que NUNCA pagó — no está
/// «vencido» ni «por vencer»: no consta su primer pago.
/// Antes el sin-fecha caía en el texto de vencido (y en
/// Listas, en «está por vencer»): las dos cosas falsas.
String mensajeWaSinFecha(String nombre) =>
    'Hola $nombre 👋, te escribe Iron Body Gym 🏋️.\n'
    '📋 Aún no consta tu primer pago de mensualidad. Cuando '
    'quieras empezar (o seguir) entrenando, puedes hacerlo '
    'pasando por el gym 🏋️ o por transferencia 💸 '
    '(respóndenos y te pasamos los datos). ¡Te esperamos! 💪'
    '$lineaMensajeAutomatico';

/// El mensaje de aviso que corresponde al estado del cliente:
/// sin fecha (nunca pagó), vencido, vence hoy o por vencer.
String mensajeWaSegunEstado(Map<String, dynamic> c) {
  // 1.36 H-C3 (136-1050, GF-087): nombre VISIBLE de la casa
  // (nunca '' ni el literal 'null' al cliente).
  final nombre = nombreVisibleCliente(c);
  final d = diasRestantes(pagadoHastaTexto(c['pagado_hasta']));
  if (d == null) return mensajeWaSinFecha(nombre);
  if (d < 0) return mensajeWaVencido(nombre);
  if (d == 0) return mensajeWaVenceHoy(nombre);
  final ph = '${c['pagado_hasta']}';
  final fechaCorta = ph.length >= 10
      ? '${ph.substring(8, 10)}/${ph.substring(5, 7)}'
      : ph;
  return mensajeWaPorVencer(nombre, fechaCorta);
}

/// 1.29 (Oleada 4, FB-10): mensaje de WhatsApp para avisar
/// desde la tarjeta de un recordatorio debido (PURO). Reusa
/// las fuentes únicas de la casa: el vencimiento sale de
/// mensajeWaSegunEstado con la fila del cliente (sin fila,
/// el de «vence hoy» con el nombre del debido) y el
/// cumpleaños es el mismo texto de la bandeja de avisos,
/// con la línea de mensaje automático de siempre.
String mensajeWaRecordatorio({
  required String tipo,
  required Map<String, dynamic>? cliente,
  required String nombre,
}) {
  final nom = nombre.trim().isNotEmpty
      ? nombre.trim()
      : '${cliente?['nombre'] ?? 'Cliente'}'.trim();
  if (tipo == 'cumpleanos') {
    return '¡Feliz cumpleaños, $nom! 🎂\n'
        'De parte de todo el equipo de Iron Body Gym, '
        'que tengas un día excelente 💪$lineaMensajeAutomatico';
  }
  if (cliente != null) return mensajeWaSegunEstado(cliente);
  return mensajeWaVenceHoy(nom);
}

/// 1.29 (Oleada 4, FB-10): URL wa.me de un aviso (PURO),
/// mismo patrón que la bandeja y las campañas.
String urlWaRecordatorio(String telefonoWa, String mensaje) =>
    'https://wa.me/$telefonoWa?text=${Uri.encodeComponent(mensaje)}';

/// 1.29 (Oleada 6, FB-19): mensaje de WhatsApp al APROBAR
/// un vale de Premios (PURO): el premio aplicado y el
/// NUEVO vencimiento ya calculado, con la línea de
/// mensaje automático de siempre. Enviarlo es un toque
/// humano desde la bandeja; aquí solo se compone.
String mensajeWaValeAprobado({
  required String nombre,
  required int premioDias,
  required String? nuevoHastaIso,
}) {
  final nom = nombre.trim().isEmpty ? 'Cliente' : nombre.trim();
  final hasta = (nuevoHastaIso ?? '').trim();
  return '🎉 ¡Felicidades, $nom! Tu premio de $premioDias día${premioDias == 1 ? '' : 's'} '
      'de mensualidad gratis ya se aplicó en Iron Body Gym.'
      '${hasta.isEmpty ? '' : ' Tu nuevo vencimiento es el ${fmtFecha(hasta)}.'}'
      '$lineaMensajeAutomatico';
}

/// 1.29 (Oleada 6, FB-19): mensaje de WhatsApp al RECHAZAR
/// un vale de Premios (PURO): lleva el motivo que el dueño
/// escribió al rechazar, tal cual.
String mensajeWaValeRechazado({
  required String nombre,
  required String motivo,
}) {
  final nom = nombre.trim().isEmpty ? 'Cliente' : nombre.trim();
  // 1.36 H-C3 (136-1057, GF-094): sin motivo no se pinta
  // «Motivo:» vacío.
  final mot = motivo.trim();
  return 'Hola, $nom. Revisamos tu vale de premio en '
      'Iron Body Gym y no pudimos aprobarlo.'
      '${mot.isEmpty ? '' : ' Motivo: $mot'}'
      '$lineaMensajeAutomatico';
}

/// Yunque 3 (K5-7): cliente_id provisional de un aviso
/// compuesto desde una op SIN cliente en el servidor (la
/// inscripción nueva: el id lo asigna el servidor al aplicar
/// la op). Negativo derivado determinista del op_uuid
/// (FNV-1a truncado): distinto por op — la clave de atendido
/// de la bandeja es `tipo_cliente_id` y dos inscripciones del
/// mismo día no pueden compartir provisional — y jamás un id
/// real (los del servidor son positivos). PURO.
int clienteIdProvisionalOp(String opUuid) {
  var h = 0x811c9dc5;
  for (final u in opUuid.codeUnits) {
    h = ((h ^ u) * 0x01000193) & 0x3fffffff;
  }
  return -1 - h;
}

/// 1.38 (decisión de Jc 2026-11-20, «claro excluyelas, eso
/// solo es para tu entorno de prueba»): ids del padrón que
/// son cuentas del entorno de prueba del banco, NO clientes:
/// 238 «Laura López Lopez» (cuenta de prueba de Jc),
/// 239 «Banco de Pruebas» y 241 «Banco Pago».
const kIdsClientesPrueba = {238, 239, 241};

/// ¿El cliente (mapa del espejo) es una cuenta del entorno
/// de prueba? Verdadero si su id está en [kIdsClientesPrueba]
/// (la 238 tiene un teléfono de aspecto normal: sin la regla
/// por id saldría en los avisos) o si su teléfono o móvil
/// cae en los rangos de banco 500000xx / 510000xx — así las
/// cuentas futuras del entorno nacen ya excluidas sin tocar
/// la lista. PURO.
///
/// Alcance: bandejas de avisos y lecturas de exhibición
/// que listan clientes como reales, y — desde la 1.39
/// (H-08, decisión de Jc 2026-11-22) — los contadores de
/// vencimiento de la principal vía [vencenHoy] y [atrasados].
/// El Directorio, la ficha, la caja y la nómina NO se
/// filtran: Jc necesita ver y operar estas cuentas cuando
/// prueba.
bool esClienteDePrueba(Map<String, dynamic> c) {
  final id = (c['id'] as num?)?.toInt();
  if (id != null && kIdsClientesPrueba.contains(id)) return true;
  for (final k in const ['telefono', 'movil']) {
    var d = '${c[k] ?? ''}'.replaceAll(_reNoDigito, '');
    if (d.length == 10 && d.startsWith('53')) d = d.substring(2);
    if (d.length == 8 &&
        (d.startsWith('500000') || d.startsWith('510000'))) {
      return true;
    }
  }
  return false;
}

/// 1.39 (G10-08, nº 87): ids del espejo que son cuentas de
/// prueba (mismo predicado esClienteDePrueba), para los
/// contadores y desgloses que cruzan pagos/ventas por
/// cliente_id sin tener la fila del cliente a mano.
Future<Set<int>> idsClientesDePrueba() async {
  final ids = <int>{};
  for (final c in await LocalDb.instance.allMirror('clientes')) {
    if (!esClienteDePrueba(c)) continue;
    final id = (c['id'] as num?)?.toInt();
    if (id != null) ids.add(id);
  }
  return ids;
}

/// Arma la bandeja de avisos de WhatsApp del día: cumpleañeros, vencen hoy,
/// por vencer (3 días) y recibos de pagos de hoy. Cada mapa trae:
/// tipo, cliente_id, nombre, telefono, detalle y mensaje (texto pre-rellenado
/// para wa.me).
///
/// Privacidad: los recibos se filtran por el entrenador logueado (si no es
/// dueño); las secciones por cliente son las mismas que ya ve en Listas.
Future<List<Map<String, dynamic>>> avisosWhatsappHoy() async {
  final esDueno = AuthService().isOwner;
  final tid = AuthService().telegramId;
  final hoy = hoyHabanaIso();
  final avisos = <Map<String, dynamic>>[];
  // 1.23 (Delta Argón 4ª#2): UNA sola lectura del padrón para las
  // cuatro secciones por cliente (antes cada una llamaba a
  // _activos() por su cuenta: 4 lecturas completas del espejo).
  // 1.38: la lectura sale ya sin las cuentas de prueba
  // (esClienteDePrueba): cubre vencido, vence hoy, por vencer,
  // cumpleaños y el mapa de clientes de los recibos del espejo.
  // Los recibos resueltos fuera de esta lectura (fallback por
  // id) y la rama de cola se chequean aparte, abajo.
  final activos = (await _activos())
      .where((c) => !esClienteDePrueba(c))
      .toList();

  // Congelación 0.5 (M2/M5): un cliente con la pausa aprobada
  // EN CURSO no recibe avisos de vencimiento (vencido, vence
  // hoy y por vencer salen; el cumpleaños NO se toca: es
  // social, no de cobro). El conjunto sale del espejo
  // solo-dueño: en el teléfono de un entrenador viene vacío
  // por diseño y sus secciones no cambian.
  final congeladosHoy = (await CongelacionesService.instance
          .idsCongeladosEnCurso(ahoraHabana()))
      .datos;

  // 1.36 H-C3 (136-1050, GF-087): nombre visible de la casa.
  String nombreDe(Map<String, dynamic> c) => nombreVisibleCliente(c);
  // 1.32 (H-CAMPO-1, familia teléfono efectivo): el teléfono
  // del aviso es el EFECTIVO (movil primero, regla FB-01): con
  // el crudo, el cliente migrado (carnet en `telefono`, número
  // en `movil`) salía como «Sin teléfono» y su aviso era
  // inenviable desde la bandeja aunque su ficha muestra el
  // número. La bandeja normaliza al clasificar/enviar, así
  // que la forma wa.me del efectivo es compatible.
  String telDe(Map<String, dynamic> c) => telefonoEfectivoWa(c);

  // 1.49 S-A3 (A3a-13): el mapa del aviso se compone en UN
  // sitio (antes el mismo literal de 7 claves repetido en las
  // 6 secciones; [extra] lleva las claves propias de una
  // sección, hoy solo dias_atraso de vencidos). Mismas claves,
  // mismos valores, mismo orden de inserción.
  Map<String, dynamic> avisoWa({
    required String tipo,
    required int clienteId,
    required String nombre,
    required String telefono,
    required dynamic fotoStorage,
    required String detalle,
    required String mensaje,
    Map<String, dynamic>? extra,
  }) =>
      {
        'tipo': tipo,
        'cliente_id': clienteId,
        'nombre': nombre,
        'telefono': telefono,
        'foto_storage': fotoStorage,
        if (extra != null) ...extra,
        'detalle': detalle,
        'mensaje': mensaje,
      };

  // 0) Vencidos (1-30 días de atraso). Van primero: son los que más
  // dinero representan (v1.3.8, 1C: Vencidos > Vencen hoy > Por vencer
  // > Recibos > Cumpleaños).
  // 1.36 (136-238): la banda +30d TAMBIÉN es «vencido» de la
  // Bandeja — antes solo entraba la de 1–30 y los más graves
  // no existían en la superficie del día. El subgrupo de la
  // bandeja se deriva de dias_atraso (31+ cae en su tramo).
  // 1.36 (136-251): el sin-fecha lleva SU texto (nunca pagó),
  // no el de vencido.
  final idsVencidos = <int>{};
  for (final c in [
    ...await atrasados(masDe30: false, activosPre: activos),
    ...await atrasados(masDe30: true, activosPre: activos),
  ]) {
    // 1.15 (H5): el filtro de protegido vive en la función, no solo
    // en la pantalla: un no-dueño nunca ve avisos de protegidos,
    // llame quien llame (hoy la bandeja y el contador son del dueño,
    // pero la función no debe fiarse de eso).
    if (esVistaProtegida(c, esDueno: esDueno)) continue;
    final cid = (c['id'] as num?)?.toInt() ?? 0;
    if (congeladosHoy.contains(cid)) continue;
    idsVencidos.add(cid);
    final ph = '${c['pagado_hasta'] ?? ''}';
    final dias = _diasAtraso(ph, hoy);
    final sinFecha = c['pagado_hasta'] == null;
    avisos.add(avisoWa(
      tipo: 'vencido',
      clienteId: cid,
      nombre: nombreDe(c),
      telefono: telDe(c),
      // 1.30 (Oleada D6, UI130-28): la foto viaja con el
      // aviso para el avatar de la bandeja.
      fotoStorage: c['foto_storage'],
      // v1.13.0 (Bloque 4): días de atraso numéricos para los
      // subgrupos de la bandeja (1–7 / 8–30 días).
      extra: {'dias_atraso': dias},
      detalle: sinFecha
          ? 'Sin fecha de vencimiento · nunca pagó'
          : dias > 0
              ? 'Vencido hace $dias día${dias == 1 ? '' : 's'}'
              : 'Mensualidad vencida',
      mensaje: sinFecha
          ? mensajeWaSinFecha(nombreDe(c))
          : mensajeWaVencido(nombreDe(c)),
    ));
  }

  // 2) Vencen hoy.
  final idsVenceHoy = <int>{};
  for (final c in await vencenHoy(activosPre: activos)) {
    if (esVistaProtegida(c, esDueno: esDueno)) continue;
    final cid = (c['id'] as num?)?.toInt() ?? 0;
    if (congeladosHoy.contains(cid)) continue;
    idsVenceHoy.add(cid);
    avisos.add(avisoWa(
      tipo: 'vence_hoy',
      clienteId: cid,
      nombre: nombreDe(c),
      telefono: telDe(c),
      fotoStorage: c['foto_storage'],
      detalle: 'Su mensualidad vence hoy',
      mensaje: mensajeWaVenceHoy(nombreDe(c)),
    ));
  }

  // 3) Por vencer (próximos 3 días, sin los que vencen hoy).
  for (final c in await porVencer(dias: 3, activosPre: activos)) {
    if (esVistaProtegida(c, esDueno: esDueno)) continue;
    final cid = (c['id'] as num?)?.toInt() ?? 0;
    if (congeladosHoy.contains(cid)) continue;
    if (idsVenceHoy.contains(cid)) continue;
    final ph = '${c['pagado_hasta'] ?? ''}';
    final fechaCorta =
        ph.length >= 10 ? '${ph.substring(8, 10)}/${ph.substring(5, 7)}' : ph;
    avisos.add(avisoWa(
      tipo: 'por_vencer',
      clienteId: cid,
      nombre: nombreDe(c),
      telefono: telDe(c),
      fotoStorage: c['foto_storage'],
      detalle: 'Vence el $fechaCorta',
      mensaje: mensajeWaPorVencer(nombreDe(c), fechaCorta),
    ));
  }

  // 4) Recibos de pagos de hoy.
  // (1.36 H-A2 136-1052, GF-089) un pago ANULADO — o con la
  // anulación aún en cola — no genera recibo: la bandeja
  // ofrecía enviar el recibo de un cobro ya deshecho.
  final anuladosColaRecibos =
      await LocalDb.instance.pagosAnuladosEnCola();
  // F1A-18 (1.48): fail-closed sin identidad resuelta — un
  // no-dueño con telegramId nulo NO compone recibos de nadie
  // (antes caía al espejo completo sin filtro de entrenador).
  final sinIdentidad = !esDueno && tid == null;
  final pagosHoy = sinIdentidad
      ? const <Map<String, dynamic>>[]
      : (!esDueno && tid != null)
          ? await LocalDb.instance.pagosPorDiaYEntrenador(hoy, tid)
          : await LocalDb.instance
              .mirrorFiltrado('pagos', {'fecha': hoy});
  // Nombres de clientes: se arman desde la lectura única del
  // padrón activo; un recibo de un cliente fuera de ese padrón
  // (p. ej. desactivado tras pagar) se resuelve puntual por id.
  final clientes = <int, Map<String, dynamic>>{};
  for (final c in activos) {
    final cid = (c['id'] as num?)?.toInt();
    if (cid != null) clientes[cid] = c;
  }
  Future<Map<String, dynamic>?> clienteDeRecibo(int cid) async {
    final c = clientes[cid];
    if (c != null) return c;
    final filas = await LocalDb.instance.mirrorPorIds('clientes', [cid]);
    if (filas.isEmpty) return null;
    clientes[cid] = filas.first;
    return filas.first;
  }

  // uuids de los pagos de hoy ya reflejados en el espejo: la cola
  // de abajo no debe duplicarlos (ventana push→pull, B-03).
  final uuidsPagosEspejo = <String>{
    for (final p in pagosHoy)
      if (p['op_uuid'] != null) '${p['op_uuid']}',
  };
  for (final p in pagosHoy) {
    // (136-1052) anulado o con anulación en cola: sin recibo.
    if (esPagoAnulado(p, anuladosColaRecibos)) continue;
    final cid = (p['cliente_id'] as num?)?.toInt() ?? 0;
    // 1.38: pago de una cuenta de prueba conocida por id: sin
    // recibo aunque su fila ya no esté en el espejo.
    if (kIdsClientesPrueba.contains(cid)) continue;
    final c = await clienteDeRecibo(cid);
    // 1.15 (H5): recibo de un protegido tampoco sale para no-dueño.
    // Panel delta Luna ALTO: sin cliente en el espejo no se puede
    // saber si es protegido: para no-dueño el recibo se omite
    // (fail-closed; antes salía «Cliente $cid» + monto + cobrador).
    // El dueño lo sigue viendo como «Cliente $cid».
    if (!esDueno && c == null) continue;
    if (c != null && esVistaProtegida(c, esDueno: esDueno)) continue;
    // 1.38: recibo de una cuenta de prueba, tampoco — para
    // TODOS los roles (a diferencia del fail-closed de
    // protegidos): el cliente pudo salir de `activos` (p. ej.
    // desactivado tras pagar) y este fallback por id lo
    // resolvería igualmente.
    if (c != null && esClienteDePrueba(c)) continue;
    final nombre = c != null ? nombreDe(c) : 'Cliente $cid';
    final monto = (p['monto'] as num?)?.toDouble() ?? 0;
    if (monto <= 0) continue;
    // 20×20 T3 · M07-03: sin cobrador conocido, la línea
    // «Cobrado por:» no sale vacía (la rama de cola ya lo
    // omitía; el espejo la imprimía siempre).
    final cobradoPorRecibo =
        (p['registrado_por'] ?? '').toString().trim();
    avisos.add({
      'tipo': 'recibo',
      'cliente_id': cid,
      'nombre': nombre,
      'telefono': c != null ? telDe(c) : '',
      'foto_storage': c?['foto_storage'],
      'detalle': 'Recibo: ${fmtMonto(monto)} CUP',
      'mensaje': '*Iron Body Gym* — Recibo\n'
          'Cliente: $nombre\n'
          'Monto: ${fmtMonto(monto)} CUP\n'
          'Fecha: $hoy\n'
          '${cobradoPorRecibo.isEmpty ? '' : 'Cobrado por: $cobradoPorRecibo\n'}$lineaMensajeAutomatico'.trim(),
    });
  }

  // 4b) Recibos de cobros de hoy AÚN en la cola (1.23, Delta
  // Argón 5ª#2): un cobro offline no bajaba al espejo hasta
  // sincronizar y su recibo no aparecía en la bandeja, justo
  // cuando el entrenador quiere enviarlo. Se fusionan las ops
  // pago_mensual/inscribir de hoy que el espejo aún no refleja
  // (descarte por op_uuid, B-03), con las mismas reglas de
  // privacidad que los recibos del espejo.
  //
  // Yunque 3 (K5-6): el «Cobrado por» de esta rama se resuelve
  // a NOMBRE desde el directorio canónico (usuarios_apk →
  // nombresCanonEntrenadores), como los demás lectores de la
  // cola; antes salía el telegram_id numérico crudo en el
  // recibo que se envía al cliente. Si el id no resuelve y la
  // op es del propio teléfono, vale el nombre de la sesión; si
  // ninguna fuente da nombre, la línea se OMITE — nunca el id.
  final nombresCola = await nombresCanonEntrenadores();
  String cobradoPorDe(Map<String, dynamic> op) {
    final opTid = LocalDb.normalizarTelegramId(op['telegram_id']);
    final delDirectorio =
        opTid != null ? (nombresCola[opTid] ?? '') : '';
    if (delDirectorio.isNotEmpty) return delDirectorio;
    if (opTid != null && opTid == tid) {
      return AuthService().displayName.trim();
    }
    return '';
  }

  // 1.49 S-A3 (A3a-06): precios leídos UNA vez para
  // todo el bucle (antes: preciosVigentes() por op).
  final preciosOpsA3a06 = await preciosVigentes();
  for (final op in await LocalDb.instance.pendingOpsLectura()) {
    // F1A-18: sin identidad resuelta, tampoco recibos de la cola.
    if (sinIdentidad) break;
    final tipo = '${op['tipo']}';
    if (tipo != 'pago_mensual' && tipo != 'inscribir') continue;
    if (uuidsPagosEspejo.contains('${op['op_uuid']}')) continue;
    // Sin dueño, la bandeja solo muestra recibos del entrenador
    // logueado (misma regla que pagosPorDiaYEntrenador arriba).
    if (!esDueno &&
        tid != null &&
        LocalDb.normalizarTelegramId(op['telegram_id']) != tid) {
      continue;
    }
    try {
      final payload =
          jsonDecode(op['payload'] as String) as Map<String, dynamic>;
      // (136-1052) si el pago de esta op ya tiene una
      // anulación en cola, su recibo tampoco se compone.
      final pagoIdOp = (payload['pago_id'] as num?)?.toInt();
      if (pagoIdOp != null && anuladosColaRecibos.contains(pagoIdOp)) {
        continue;
      }
      var fechaOp = (payload['fecha'] as String?) ?? '';
      if (fechaOp.length < 10) {
        fechaOp = '${op['creada_ts'] ?? ''}';
      }
      if (fechaOp.length < 10 ||
          fechaNegocioHabana(fechaOp) != hoy) {
        continue;
      }
      final monto = await montoCobradoCupOpConPrecios(op, preciosOpsA3a06);
      if (monto <= 0) continue;
      final cobradoPor = cobradoPorDe(op);
      final lineaCobrado =
          cobradoPor.isEmpty ? '' : '\nCobrado por: $cobradoPor';
      if (tipo == 'inscribir') {
        // 1.38: la inscripción en cola no trae id real (lo
        // asigna el servidor), así que la exclusión de prueba
        // se caza por el teléfono/móvil del payload (rangos de
        // banco): una inscripción del entorno de prueba aún
        // sin sincronizar no genera recibo en la bandeja.
        if (esClienteDePrueba({
          'telefono': payload['telefono'],
          'movil': payload['movil'],
        })) {
          continue;
        }
        // Yunque 3 (K5-7): la op de inscripción NO trae
        // cliente_id (lo asigna el servidor al aplicar), así
        // que exigirlo descartaba en silencio TODO recibo de
        // inscripción por esta vía. El recibo se compone del
        // propio payload (nombre, teléfono, precio vía
        // montoCobradoCupOp) con un cliente_id provisional
        // NEGATIVO derivado del op_uuid: distinto por op (la
        // clave de atendido de la bandeja es tipo+cliente_id
        // y dos inscripciones no pueden chocar) y sin
        // colisionar con ningún id real. El cliente nuevo no
        // puede ser protegido (la marca la pone el dueño sobre
        // un cliente ya existente), así que componer sin espejo
        // no abre la vía que el fail-closed de abajo cierra
        // para los pagos.
        final nombrePayload = '${payload['nombre'] ?? ''}'.trim();
        final nombreInsc =
            nombrePayload.isEmpty ? 'Cliente nuevo' : nombrePayload;
        avisos.add({
          'tipo': 'recibo',
          'cliente_id': clienteIdProvisionalOp('${op['op_uuid'] ?? ''}'),
          'nombre': nombreInsc,
          // (1.36 H-B4 136-1053) el payload COMPLETO:
          // telefonoEfectivoWa mira movil primero y el
          // payload de inscripción puede traer el número
          // en `movil` (con solo `telefono` el aviso del
          // migrado salía sin número).
          'telefono': telefonoEfectivoWa(
              {'telefono': payload['telefono'], 'movil': payload['movil']}),
          'foto_storage': null,
          'detalle': 'Recibo: ${fmtMonto(monto)} CUP',
          'mensaje': '*Iron Body Gym* — Recibo\n'
              'Cliente: $nombreInsc\n'
              'Monto: ${fmtMonto(monto)} CUP\n'
              'Fecha: $hoy'
              '$lineaCobrado$lineaMensajeAutomatico'
                  .trim(),
        });
        continue;
      }
      final cid = (payload['cliente_id'] as num?)?.toInt() ?? 0;
      if (cid <= 0) continue;
      // 1.38: id de prueba conocido: fuera sin resolver espejo.
      if (kIdsClientesPrueba.contains(cid)) continue;
      final c = await clienteDeRecibo(cid);
      if (!esDueno && c == null) continue;
      if (c != null && esVistaProtegida(c, esDueno: esDueno)) continue;
      // 1.38: pago en cola de una cuenta de prueba: sin recibo
      // (el id ya la caza si está en la lista; el predicado
      // cubre también la resuelta por el fallback de espejo).
      if (c != null && esClienteDePrueba(c)) continue;
      final nombre = c != null ? nombreDe(c) : 'Cliente $cid';
      avisos.add({
        'tipo': 'recibo',
        'cliente_id': cid,
        'nombre': nombre,
        'telefono': c != null ? telDe(c) : '',
        'foto_storage': c?['foto_storage'],
        'detalle': 'Recibo: ${fmtMonto(monto)} CUP',
        'mensaje': '*Iron Body Gym* — Recibo\n'
            'Cliente: $nombre\n'
            'Monto: ${fmtMonto(monto)} CUP\n'
            'Fecha: $hoy'
            '$lineaCobrado$lineaMensajeAutomatico'
                .trim(),
      });
    } catch (_) {}
  }

  // 5) Cumpleaños hoy (AL FINAL: la prioridad documentada
  // en la sección 0 es Vencidos > Vencen hoy > Por vencer
  // > Recibos > Cumpleaños; el bloque vivía en 2ª posición
  // y la lista salía en otro orden — 1.36 H-B4 136-1059).
  // 1.49 S-A3 (A3a-07): los regalos de cumpleaños se resuelven
  // en paralelo (Future.wait conserva el orden de la lista);
  // antes, un await secuencial por cumpleañero. Los recibos
  // externos ya comparten caché por id en clienteDeRecibo.
  final cumplesHoy = [
    for (final c in await cumpleanosProximos(dias: 0, activosPre: activos))
      if (!esVistaProtegida(c, esDueno: esDueno) &&
          (c['_dias_para'] as int?) == 0)
        c,
  ];
  final regalosCumple = await Future.wait([
    for (final c in cumplesHoy)
      // 1.50 (A3a-26): criterio ÚNICO por ocurrencia
      // (P-GES-86), como cumpleanos.dart y ficha.dart — la
      // clave por año civil anunciaba mal el regalo en el
      // borde diciembre/enero; el DelAnio queda de respaldo
      // si la fila no trae nacimiento computable.
      () async {
        final cid = (c['id'] as num?)?.toInt() ?? 0;
        final ocurrencia = ocurrenciaCumpleVigente(c, ahoraHabana());
        return ocurrencia != null
            ? await regaloCumpleDeOcurrencia(
                cid, ocurrenciaIsoDe(ocurrencia))
            : await regaloCumpleDelAnio(cid);
      }(),
  ]);
  for (var i = 0; i < cumplesHoy.length; i++) {
    final c = cumplesHoy[i];
    // Corrección de campo 1.21: si el mes de cumpleaños YA se
    // regaló este año, el aviso anuncia el regalo con las dos
    // fechas (antes salía el saludo pelado y el cliente no se
    // enteraba del regalo por este mensaje).
    final cidCumple = (c['id'] as num?)?.toInt() ?? 0;
    final regalo = regalosCumple[i];
    avisos.add(avisoWa(
      tipo: 'cumple',
      clienteId: cidCumple,
      nombre: nombreDe(c),
      telefono: telDe(c),
      fotoStorage: c['foto_storage'],
      detalle: regalo != null
          ? 'Cumple ${c['_cumple']} años · Mes regalado 🎁'
          : 'Cumple ${c['_cumple']} años',
      mensaje: regalo != null
          ? mensajeCumpleConRegalo(
              nombre: nombreDe(c),
              anteriorIso: regalo['anterior'] as String?,
              nuevoIso: '${regalo['nuevo']}',
            )
          : '¡Feliz cumpleaños, ${nombreDe(c)}! 🎂\n'
              'De parte de todo el equipo de Iron Body Gym, '
              'que tengas un día excelente 💪$lineaMensajeAutomatico',
    ));
  }

  return avisos;
}

/// W8 (1.20): texto del recibo de UN pago — el mismo
/// formato del recibo de la bandeja, pero para cualquier
/// fecha (no solo hoy). Lo usa la ficha para reenviar el
/// recibo de un pago del historial.
///
/// 1.31 (Yunque A, aprobado por Jc): plantilla embellecida
/// (🧾/🏋️/━ y un emoji por dato) con la línea NUEVA
/// «✅ Vigente hasta»: el llamador pasa el `pagado_hasta`
/// resultante en [vigenteHastaIso]; sin fecha, la línea no
/// sale. El cierre automático 🤖 de siempre no cambia.
String textoReciboPago({
  required String nombre,
  required num monto,
  required String metodo,
  required String fechaIso,
  required String cobradoPor,
  String? vigenteHastaIso,
}) {
  // 1.36 H-C3 (136-1057, GF-094): un método desconocido se
  // rotula «Otros», no «Efectivo» (un recibo no puede
  // afirmar un método que no fue).
  // 20×20 T3 · M07-04: «promo» se rotula «Promoción»,
  // como en el estado de cuenta — no «Otros».
  final metodoTxt = metodo == 'transferencia'
      ? 'Transferencia'
      : metodo == 'cortesia'
          ? 'Cortesía (regalo)'
          : metodo == 'promo'
              ? 'Promoción'
              : metodo == 'efectivo'
                  ? 'Efectivo'
                  : 'Otros';
  final vigente = (vigenteHastaIso ?? '').trim();
  final lineaVigente = vigente.isEmpty
      ? ''
      : '✅ Vigente hasta: ${fmtFecha(vigente)}\n';
  // M07-03: sin cobrador, la línea no sale vacía.
  final lineaCobradoPor = cobradoPor.trim().isEmpty
      ? ''
      : '🙋 Cobrado por: $cobradoPor\n';
  return ('🧾 *Recibo de pago*\n'
          '🏋️ *Iron Body Gym*\n'
          '━━━━━━━━━━━━\n'
          '👤 Cliente: $nombre\n'
          '💵 Monto: ${fmtMonto(monto)} CUP\n'
          '💳 Método: $metodoTxt\n'
          '📆 Fecha: ${fmtFecha(fechaIso)}\n'
          '$lineaVigente'
          '$lineaCobradoPor'
          '${lineaMensajeAutomatico.trim()}')
      .trim();
}

/// P-GES-05 (1.48): desenlace de la comprobación de duplicado
/// reciente. «No se pudo comprobar» NUNCA colapsa con «no
/// hay»: antes opRecienteParecida devolvía null tanto si la
/// lectura de la cola fallaba como si de verdad no había
/// ninguna parecida, y el llamador seguía como si hubiera
/// comprobado.
enum EstadoParecida { parecida, sinParecida, noVerificable }

/// P-GES-05: resultado completo de [buscarOpRecienteParecida].
class ResultadoParecida {
  final EstadoParecida estado;

  /// La op que coincide (solo con estado = parecida).
  final Map<String, dynamic>? op;

  /// Su payload decodificado (para enseñar qué coincide).
  final Map<String, dynamic>? payload;

  /// Por qué no se pudo verificar (solo con noVerificable):
  /// 'lectura' (la cola no se pudo leer) o 'payload_ilegible'
  /// (había ops recientes del tipo que no se pudieron leer:
  /// no se puede afirmar que no haya una parecida).
  final String? motivoNoVerificable;

  const ResultadoParecida(this.estado,
      {this.op, this.payload, this.motivoNoVerificable});
}

/// P-GES-05: resumen en llano de los campos que coinciden en
/// el payload de una op parecida, para que el diálogo enseñe
/// QUÉ coincide (y el usuario juzgue si es la misma operación
/// o una distinta que se le parece).
String resumenCoincidenciaParecida(Map<String, dynamic> payload) {
  final partes = <String>[];
  void agrega(String etiqueta, Object? v) {
    if (v == null) return;
    final s = '$v'.trim();
    if (s.isEmpty || s == 'null') return;
    partes.add('$etiqueta: $s');
  }

  agrega('cliente', payload['cliente_id']);
  agrega('monto', payload['monto']);
  agrega('precio', payload['precio']);
  agrega('cantidad', payload['cantidad']);
  agrega('suplemento', payload['suplemento_id']);
  agrega('método', payload['metodo_pago'] ?? payload['metodo']);
  agrega('periodo', payload['periodo']);
  return partes.join(' · ');
}

/// P-GES-05 (1.48): la comprobación de duplicado con
/// desenlace triestado. Misma ventana y misma normalización
/// de hora que la T16 original; lo nuevo es que el fallo de
/// lectura y el payload ilegible se DEVUELVEN como
/// noVerificable en vez de disfrazarse de «sin parecida».
Future<ResultadoParecida> buscarOpRecienteParecida({
  required String tipo,
  required bool Function(Map<String, dynamic> payload) coincide,
  int minutos = 10,
}) async {
  final List<Map<String, dynamic>> ops;
  try {
    final d = await LocalDb.instance.db;
    ops = await d.query('ops_queue',
        where: "tipo = ? AND estado IN ('pendiente', 'enviada')",
        whereArgs: [tipo],
        orderBy: 'creada_ts DESC',
        limit: 50);
  } catch (e) {
    AppLog.error('negocio', 'parecida_no_verificable', d: '$e');
    return const ResultadoParecida(EstadoParecida.noVerificable,
        motivoNoVerificable: 'lectura');
  }
  final ahora = ahoraHabana();
  var huboIlegible = false;
  for (final op in ops) {
    final creada = DateTime.tryParse('${op['creada_ts'] ?? ''}');
    // 1.50 (A3a-23): una creada_ts ilegible también es «no
    // verificable» (contrato fail-closed P-GES-05): sin fecha
    // no se puede afirmar que la op quede fuera de la ventana.
    if (creada == null) {
      huboIlegible = true;
      continue;
    }
    // FIN-08/FIN-13 de Argón (1.20, CRÍTICO): creada_ts lleva
    // offset (isoHabana) y tryParse la devuelve en UTC, mientras
    // ahoraHabana() es reloj de pared naive. Compararlas
    // directo solo acierta si la zona del teléfono es Habana;
    // con cualquier otra zona (o en tests), la ventana se
    // desplazaba horas y el detector nunca disparaba. Se
    // normaliza a pared Habana, como hace() en tiempo.dart.
    final fHab = creada.isUtc ? aHabana(creada) : creada;
    if (ahora.difference(fHab).inMinutes.abs() > minutos) {
      continue;
    }
    try {
      final crudo = op['payload'];
      final payload = crudo is String
          ? Map<String, dynamic>.from(jsonDecode(crudo) as Map)
          : Map<String, dynamic>.from(crudo as Map);
      if (coincide(payload)) {
        return ResultadoParecida(EstadoParecida.parecida,
            op: op, payload: payload);
      }
    } catch (_) {
      // P-GES-05: un payload ilegible NO se salta en silencio:
      // si ninguna otra op coincide, la comprobación queda
      // «no verificable» (fail-closed para quien lo exija).
      huboIlegible = true;
      continue;
    }
  }
  if (huboIlegible) {
    return const ResultadoParecida(EstadoParecida.noVerificable,
        motivoNoVerificable: 'payload_ilegible');
  }
  return const ResultadoParecida(EstadoParecida.sinParecida);
}

/// T16 (1.20): busca en la cola una op CASI idéntica
/// creada hace pocos minutos (doble toque, reintento con
/// mala conexión, entrar «solo a ver» y registrar de
/// nuevo). [coincide] recibe el payload DECODIFICADO de
/// cada op reciente del mismo tipo y decide si es «la
/// misma» operación. Devuelve la op o null. Solo mira
/// pendientes/enviadas de los últimos [minutos]: es la
/// señal fiable sin conexión (el espejo puede ir detrás).
/// P-GES-05: queda como envoltorio del triestado para los
/// llamadores antiguos; los nuevos usan
/// [buscarOpRecienteParecida], que distingue «no verificable».
Future<Map<String, dynamic>?> opRecienteParecida({
  required String tipo,
  required bool Function(Map<String, dynamic> payload) coincide,
  int minutos = 10,
}) async {
  final r = await buscarOpRecienteParecida(
      tipo: tipo, coincide: coincide, minutos: minutos);
  return r.estado == EstadoParecida.parecida ? r.op : null;
}

/// F7 (1.20): foto del mes por entrenador para la
/// comparativa lado a lado — cobros, ventas de
/// suplementos, dosis/servicios e inscripciones de cada
/// vendedor en el mes [prefijo] ('YYYY-MM'). Atribución
/// por nombre (registrado_por_nombre), salvo los servicios,
/// que van al responsable efectivo (venta «a nombre de»),
/// como en rankingEntrenadores. Las ventas anuladas y los
/// fiados sin saldar no cuentan; los reversos de servicios
/// restan; la Casa cuenta como actividad de dosis pero no
/// como dinero. Devuelve una
/// fila por entrenador con actividad, ordenada por total
/// movido en CUP (cobros + ventas CUP + dosis).
Future<List<Map<String, dynamic>>> comparativaEntrenadores(
    String prefijo) async {
  // 1.25 T86: la agrupación es por IDENTIDAD
  // (telegram_id), no por nombre visible: dos personas
  // con el mismo nombre ya no se mezclan y un cambio de
  // nombre no abre una fila nueva. El nombre visible de
  // la fila con ID es el canónico de usuarios_apk.
  final canon86 = await nombresCanonEntrenadores();
  final tidPorNombre86 = {
    for (final e in canon86.entries)
      e.value.trim().toLowerCase(): e.key,
  };
  final porClave = <String, Map<String, dynamic>>{};
  Map<String, dynamic> filaDe(Map<String, dynamic> r) {
    final clave =
        claveIdentidadEntrenador(r, tidPorNombre: tidPorNombre86);
    return porClave.putIfAbsent(
        clave,
        () {
          final tid = clave.startsWith('tid:')
              ? int.tryParse(clave.substring(4))
              : null;
          return {
            'nombre': (tid != null ? canon86[tid] : null) ??
                nombreEntrenadorDeFila(r),
            'telegram_id': tid,
            'cobros_n': 0,
            'cobros_monto': 0.0,
            'ventas_n': 0,
            'ventas_cup': 0.0,
            'ventas_usd': 0.0,
            'dosis_n': 0,
            'dosis_monto': 0.0,
            'inscripciones': 0,
          };
        });
  }

  // Argón Dinero #11: Casa no es cobro de nadie (ingresosMes
  // ya lo excluye con la misma regla).
  final casasComp = await LocalDb.instance.idsCuentasCasa();
  // 1.23 (2ª auditoría): la comparativa también salta anulados
  // (ingresosMes, su global, ya lo hace desde B-1).
  final anuladosColaComp =
      await LocalDb.instance.pagosAnuladosEnCola();
  for (final p in await LocalDb.instance.pagosDelMes(prefijo)) {
    if (_esPagoCasa(p, casasComp)) continue;
    if (esPagoAnulado(p, anuladosColaComp)) continue;
    final f = filaDe(p);
    f['cobros_n'] = (f['cobros_n'] as int) + 1;
    f['cobros_monto'] = (f['cobros_monto'] as double) +
        ((p['monto'] as num?)?.toDouble() ?? 0);
  }
  // Argón Dinero #11: los pagos diarios también son cobros del
  // entrenador; sin este bucle, un entrenador de puros diarios
  // puntuaba por debajo sin haber cobrado menos.
  // 1.49 S-A3 (A3a-08): precorte por ventana del mes en SQL
  // (mirrorPorFecha, con su ventana ensanchada ±1 día) en vez
  // de traer TODO el historial de pagos_diarios y filtrar en
  // Dart; el chequeo mesHabanaDe se queda como residual exacto,
  // el mismo patrón del bucle de ventas de abajo.
  final ultimoDiaComp = sumarDiasIso('${mesSiguiente(prefijo)}-01', -1);
  for (final d in await LocalDb.instance.mirrorPorFecha(
      'pagos_diarios', 'fecha', '$prefijo-01', ultimoDiaComp)) {
    if (mesHabanaDe(d['fecha']) != prefijo) continue;
    final f = filaDe(d);
    f['cobros_n'] = (f['cobros_n'] as int) + 1;
    f['cobros_monto'] = (f['cobros_monto'] as double) +
        ((d['total'] as num?)?.toDouble() ?? 0);
  }
  // v61 (P1): precorte por la columna fecha (prefijo del mes);
  // el chequeo mesHabanaDe se queda como residual exacto y
  // anulada/fiado siguen en Dart (sin columna).
  for (final v in await LocalDb.instance
      .ventasSuplementosPorFiltro(fechaPrefijo: prefijo)) {
    if (mesHabanaDe(v['fecha']) != prefijo) continue;
    // 1.50 (A3a-18): predicado canónico de anulada (también
    // cubre `anulado` y estado 'anulada', no solo `anulada`).
    if (esVentaSuplementoAnulada(v)) continue;
    // FIN-13 de Argón (1.20): un fiado sin saldar no es dinero
    // cobrado — el resto de negocio.dart lo excluye de los
    // totales (ventasSuplementosCup/Usd); la comparativa igual.
    if (_esFiadoSinSaldar(v)) continue;
    final f = filaDe(v);
    f['ventas_n'] = (f['ventas_n'] as int) + 1;
    final monto = (v['total'] as num?)?.toDouble() ??
        ((v['precio'] as num?)?.toDouble() ?? 0) *
            ((v['cantidad'] as num?)?.toDouble() ?? 0);
    // 1.36 H-C3 (136-1056, GF-093): moneda normalizada con
    // LocalDb.monedaDe, no igualdad cruda ('usd'/' USD' se
    // contaban como CUP).
    if (LocalDb.monedaDe(v) == 'USD') {
      f['ventas_usd'] = (f['ventas_usd'] as double) + monto;
    } else {
      f['ventas_cup'] = (f['ventas_cup'] as double) + monto;
    }
  }
  // FIN-13 de Argón (1.20): los servicios se atribuyen al
  // RESPONSABLE efectivo (venta «a nombre de»), no a quien la
  // tecleó — mismo criterio A3 de rankingEntrenadores: mapa
  // id->nombre sembrado desde usuarios_apk y los nombres
  // vistos en las propias filas; si el responsable no resuelve
  // a nombre, la clave es su id, nunca el registrador.
  final porIdServ = <int, String>{};
  try {
    final rawApk = await LocalDb.instance.getMeta('usuarios_apk');
    if (rawApk != null && rawApk.isNotEmpty) {
      for (final u in jsonDecode(rawApk) as List) {
        final m = Map<String, dynamic>.from(u as Map);
        final tid = LocalDb.normalizarTelegramId(m['telegram_id']);
        final nom = '${m['nombre'] ?? m['username'] ?? ''}';
        if (tid != null && nom.isNotEmpty) porIdServ[tid] = nom;
      }
    }
  } catch (_) {}
  final serviciosMes = <Map<String, dynamic>>[];
  // v61 (P1): precorte por la columna fecha; mesHabanaDe queda
  // como residual exacto.
  for (final s in await LocalDb.instance
      .servicioVentasPorFiltro(fechaPrefijo: prefijo)) {
    if (mesHabanaDe(s['fecha']) != prefijo) continue;
    serviciosMes.add(s);
    final rid = LocalDb.normalizarTelegramId(s['registrado_por']);
    final rnom = '${s['registrado_por_nombre'] ?? ''}'.trim();
    if (rid != null && rnom.isNotEmpty) {
      porIdServ.putIfAbsent(rid, () => rnom);
    }
  }
  for (final s in serviciosMes) {
    final respId =
        LocalDb.normalizarTelegramId(s['responsable_efectivo_id']) ??
            LocalDb.normalizarTelegramId(s['registrado_por']);
    // T86: el servicio se atribuye por ID del
    // responsable (porIdServ ya resolvía su nombre; la
    // fila ahora se abre por su telegram_id).
    final f = respId != null
        ? filaDe({
            'telegram_user_id': respId,
            'registrado_por_nombre': porIdServ[respId] ?? '',
          })
        : filaDe(s);
    final cant = (s['cantidad'] as num?)?.toInt() ?? 0;
    final monto =
        ((s['precio_unitario'] as num?)?.toDouble() ?? 0) *
            ((s['cantidad'] as num?)?.toDouble() ?? 0);
    // Auditoría 1.21 B-01: las filas reverso YA traen cantidad
    // NEGATIVA del servidor (misma convención que textoEstadoCuenta
    // y pendienteEntrega): se suma con su signo natural. Aplicar un
    // −1 extra volvía el reverso positivo y la dosis revertida
    // aportaba el doble en vez de cero.
    f['dosis_n'] = (f['dosis_n'] as int) + cant;
    if (LocalDb.intTol(s['casa']) != 1) {
      f['dosis_monto'] = (f['dosis_monto'] as double) + monto;
    }
  }
  for (final cl in await LocalDb.instance.allMirror('clientes')) {
    if (esClienteEliminado(cl)) continue;
    if (mesHabanaDe(cl['fecha_inscripcion']) == prefijo) {
      final f = filaDe(cl);
      f['inscripciones'] = (f['inscripciones'] as int) + 1;
    }
  }
  final lista = porClave.values.toList();
  for (final f in lista) {
    f['total_cup'] = (f['cobros_monto'] as double) +
        (f['ventas_cup'] as double) +
        (f['dosis_monto'] as double);
  }
  lista.sort((a, b) =>
      (b['total_cup'] as double).compareTo(a['total_cup'] as double));
  return lista;
}

/// T24 (1.20): estado de cuenta del cliente en texto
/// plano — vigencia, últimos pagos, compras y deuda —
/// SIN notas internas ni datos de gestión. Es el texto
/// que la pantalla de estado de cuenta muestra, copia o
/// envía por WhatsApp. Las listas llegan sin ordenar; el
/// texto muestra las 10 más recientes de cada bloque.
String textoEstadoCuenta({
  required Map<String, dynamic> cliente,
  required List<Map<String, dynamic>> pagos,
  required List<Map<String, dynamic>> ventas,
  required List<Map<String, dynamic>> servicios,
  required Map<String, double> fiadoPendiente,
  String? plusResidualTexto,
  required String hoyIso,
  // F1A-07 (1.48): ids con anulación viva en cola (el llamador los
  // lee de LocalDb.pagosAnuladosEnCola): un pago anulado no se
  // lista ni suma en el texto que recibe el cliente.
  Set<int> anuladosEnCola = const {},
}) {
  final b = StringBuffer()
    ..writeln('*Iron Body Gym* — Estado de cuenta')
    ..writeln('Cliente: ${nombreVisibleCliente(cliente)}')
    ..writeln('Fecha: ${fmtFecha(hoyIso)}')
    ..writeln()
    ..writeln('*Vigencia*');
  // 1.36 (136-325, GF-085): la fila del espejo puede traer
  // cuenta_casa como bool/texto y pagado_hasta como no-texto;
  // el cast duro tumbaba el estado de cuenta entero.
  final casaRaw = cliente['cuenta_casa'];
  final casa = casaRaw == true ||
      casaRaw == 1 ||
      '${casaRaw ?? ''}'.trim() == '1';
  final hastaRaw = cliente['pagado_hasta'];
  final hasta = hastaRaw == null ? null : '$hastaRaw';
  if (casa) {
    b.writeln('Cuenta a la Casa: sin vencimiento.');
  } else if (hasta == null || hasta.isEmpty) {
    b.writeln('Sin pagos registrados todavía.');
  } else {
    // 1.21 (hallazgo de la suite): los días se calculan contra
    // hoyIso — la fecha del propio texto — y no contra el reloj:
    // diasRestantes() usa el hoy real, y el estado de cuenta
    // podía encabezar una fecha y contar los días de otra.
    // Misma aritmética de fechas puras (UTC sin horas) que
    // diasRestantes.
    int? dias;
    if (hasta.length >= 10 && hoyIso.length >= 10) {
      try {
        final hp =
            hoyIso.substring(0, 10).split('-').map(int.parse).toList();
        final pp =
            hasta.substring(0, 10).split('-').map(int.parse).toList();
        dias = DateTime.utc(pp[0], pp[1], pp[2])
            .difference(DateTime.utc(hp[0], hp[1], hp[2]))
            .inDays;
      } catch (_) {
        dias = null;
      }
    }
    if (dias == null) {
      b.writeln('Activo hasta el ${fmtFecha(hasta)}.');
    } else if (dias > 1) {
      b.writeln(
          'Activo hasta el ${fmtFecha(hasta)} (quedan $dias días).');
    } else if (dias == 1) {
      b.writeln(
          'Activo hasta el ${fmtFecha(hasta)} (queda 1 día).');
    } else if (dias == 0) {
      b.writeln('Vence hoy, ${fmtFecha(hasta)}.');
    } else if (dias == -1) {
      b.writeln('Venció ayer, ${fmtFecha(hasta)}.');
    } else {
      b.writeln(
          'Venció el ${fmtFecha(hasta)} (hace ${-dias} días).');
    }
  }
  if (plusResidualTexto != null && plusResidualTexto.isNotEmpty) {
    b.writeln('Plus: $plusResidualTexto');
  }

  List<Map<String, dynamic>> recientes(
      List<Map<String, dynamic>> l) {
    final copia = [...l]..sort((a, b) =>
        '${b['fecha'] ?? ''}'.compareTo('${a['fecha'] ?? ''}'));
    return copia;
  }

  // 1.36 H-C3 (136-1060, GF-097): la cortesía SÍ aparece en
  // el estado de cuenta, rotulada «Cortesía» (antes se
  // filtraba fuera y el mes gratis no dejaba rastro en el
  // texto que recibe el cliente; su monto es 0 y no altera
  // el total).
  final pagosOrd = recientes(pagos)
      .where((p) => !esPagoAnulado(p, anuladosEnCola))
      .toList();
  b
    ..writeln()
    ..writeln('*Pagos* (${pagosOrd.length})');
  if (pagosOrd.isEmpty) {
    b.writeln('Sin pagos registrados.');
  } else {
    var totalPagos = 0.0;
    for (final p in pagosOrd) {
      totalPagos += (p['monto'] as num?)?.toDouble() ?? 0;
    }
    for (final p in pagosOrd.take(10)) {
      // Auditoría 1.21 B-08: un pago promo (mes gratis por compra)
      // se etiquetaba «Efectivo · 0 CUP» — un cobro que no existió.
      // F1A-07: un método ausente o desconocido se rotula «Otros»,
      // nunca «Efectivo» (como ya hace textoReciboPago).
      final metodo = switch ('${p['metodo'] ?? ''}') {
        'efectivo' => 'Efectivo',
        'transferencia' => 'Transferencia',
        'promo' => 'Promoción',
        'cortesia' => 'Cortesía',
        _ => 'Otros',
      };
      b.writeln('• ${fmtFecha(p['fecha'] as String?)} · '
          '$metodo · ${fmtMonto(p['monto'])} CUP');
    }
    if (pagosOrd.length > 10) {
      b.writeln('… y ${pagosOrd.length - 10} pagos más.');
    }
    b.writeln('Total pagado: ${fmtMonto(totalPagos)} CUP');
  }

  final ventasOrd = recientes(ventas)
      // 20×20 T3 · M07-02: el filtro usa el predicado
      // CANÓNICO esVentaSuplementoAnulada (cubre también
      // `anulado` con flagTol y estado 'anulada') — el
      // crudo `anulada != 1/true` dejaba aparecer una
      // venta anulada por estado en el estado de cuenta.
      .where((v) => !esVentaSuplementoAnulada(v))
      .toList();
  b
    ..writeln()
    ..writeln('*Compras de suplementos* (${ventasOrd.length})');
  if (ventasOrd.isEmpty) {
    b.writeln('Sin compras registradas.');
  } else {
    for (final v in ventasOrd.take(10)) {
      final nombre =
          '${v['suplemento_nombre'] ?? v['nombre'] ?? 'Suplemento'}';
      final monto = (v['total'] as num?)?.toDouble() ??
          ((v['precio'] as num?)?.toDouble() ?? 0) *
              ((v['cantidad'] as num?)?.toDouble() ?? 0);
      b.writeln('• ${fmtFecha(v['fecha'] as String?)} · '
          '$nombre x${v['cantidad'] ?? 1} · '
          '${fmtMonto(monto)} ${v['moneda'] ?? 'CUP'}');
    }
    if (ventasOrd.length > 10) {
      b.writeln('… y ${ventasOrd.length - 10} compras más.');
    }
  }

  final servOrd = recientes(servicios);
  var dosis = 0;
  var importeServ = 0.0;
  for (final s in servOrd) {
    // FIN-13 de Argón (1.20): los reversos NO se saltan — su
    // cantidad viene negativa del servidor y netea la venta
    // original (antes, una dosis revertida se seguía cobrando
    // en el estado de cuenta).
    if ('${s['tipo']}' != 'agua_suelta') {
      dosis += (s['cantidad'] as num?)?.toInt() ?? 0;
    }
    if (LocalDb.intTol(s['casa']) != 1) {
      importeServ +=
          ((s['precio_unitario'] as num?)?.toDouble() ?? 0) *
              ((s['cantidad'] as num?)?.toDouble() ?? 0);
    }
  }
  b
    ..writeln()
    ..writeln('*Servicios*');
  if (servOrd.isEmpty) {
    b.writeln('Sin servicios registrados.');
  } else {
    b.writeln('$dosis dosis en total · '
        '${fmtMonto(importeServ)} CUP en servicios.');
  }

  final debeCup = fiadoPendiente['CUP'] ?? 0;
  final debeUsd = fiadoPendiente['USD'] ?? 0;
  if (debeCup > 0 || debeUsd > 0) {
    b
      ..writeln()
      ..writeln('*Deuda pendiente (fiado)*');
    if (debeCup > 0) b.writeln('${fmtMonto(debeCup)} CUP');
    if (debeUsd > 0) b.writeln('${fmtMonto(debeUsd)} USD');
  }
  b.write(lineaMensajeAutomatico);
  return b.toString().trim();
}

/// F5 (1.20): motivos válidos de un ajuste de stock de
/// suplemento (lista cerrada, la misma del servidor).
const kMotivosAjusteStock = [
  'merma',
  'regalo',
  'error_conteo',
  'roto',
  'vencido',
  'otro',
];

/// Etiqueta visible de un motivo de ajuste de stock.
String etiquetaMotivoAjuste(String motivo) {
  switch (motivo) {
    case 'merma':
      return 'Merma';
    case 'regalo':
      return 'Regalo';
    case 'error_conteo':
      return 'Error de conteo';
    case 'roto':
      return 'Roto / dañado';
    case 'vencido':
      return 'Vencido';
    default:
      return 'Otro';
  }
}

/// F5 (1.20): ajusta el stock de un suplemento a
/// [nuevoStock] dejando el motivo registrado. Optimista:
/// el espejo se actualiza en la misma transacción que
/// encola la op; el servidor guarda el movimiento
/// (antes/después/motivo/autor) y lo publica al espejo de
/// ajustes. Solo dueño (el servidor también lo exige).
Future<void> ajustarStockSuplemento({
  required int suplementoId,
  required int nuevoStock,
  required String motivo,
  String? nota,
  // 1.49 DIN2-4-13 (b): stock que el dueño contó/confirmó en la
  // UI. Si se pasa, dentro de la transacción se relee el vigente
  // y un conteo pisado entre la foto y la confirmación REBOTA en
  // vez de resucitar/borrar unidades con el valor viejo.
  int? stockEsperado,
}) async {
  // F1A-17 (1.48): la guarda de rol vive en el SERVICIO, no solo
  // en el menú que lo invoca (defensa en profundidad).
  if (!AuthService().isOwner) {
    throw Exception('Solo el dueño puede ajustar el stock');
  }
  if (nuevoStock < 0) throw Exception('Stock inválido');
  if (!kMotivosAjusteStock.contains(motivo)) {
    throw Exception('Motivo de ajuste inválido');
  }
  final db = LocalDb.instance;
  final ajusteId = const Uuid().v4();
  final d = await db.db;
  await d.transaction((txn) async {
    // DIN2-4-13 (b): relectura del vigente DENTRO de la
    // transacción (mismo patrón TOCTOU de registrarVentaSuplemento).
    if (stockEsperado != null) {
      final rows = await txn.query('suplementos',
          columns: ['data'],
          where: 'id = ?',
          whereArgs: [suplementoId],
          limit: 1);
      if (rows.isEmpty) throw Exception('Suplemento no encontrado');
      final data = jsonDecode(rows.first['data'] as String)
          as Map<String, dynamic>;
      final vigente = (data['stock'] as num?)?.toInt();
      if (vigente != stockEsperado) {
        throw Exception(
            'El stock cambió mientras ajustabas (ahora es '
            '$vigente, contaste $stockEsperado). Vuelve a contar '
            'antes de ajustar.');
      }
    }
    await db.actualizarSuplemento(
        suplementoId, {'stock': nuevoStock}, txn);
    await db.queueOp(
      opUuid: const Uuid().v4(),
      tipo: 'ajustar_stock_suplemento',
      payload: {
        'id': ajusteId,
        'suplemento_id': suplementoId,
        'nuevo_stock': nuevoStock,
        'motivo': motivo,
        if (nota != null && nota.trim().isNotEmpty)
          'nota': nota.trim(),
      },
      txn: txn,
    );
  });
  // FIN-13 de Argón (1.20): faltaba el disparo de subida (las
  // demás acciones lo hacen); el ajuste quedaba en cola hasta
  // que otra acción sincronizara.
  unawaited(SyncEngine.instance.push().then((_) {}, onError: (_) {}));
}

/// Clientes inactivos (papelera de reciclaje).
/// v1.8.0: la cáscara (estado='eliminado') NO es papelera: ya
/// está eliminada y no se puede restaurar ni re-borrar desde
/// aquí (candado 4 de Argón).
Future<List<Map<String, dynamic>>> clientesInactivos() async {
  // 1.23 (Delta Argón 3ª-O1): con el vocabulario de estados de
  // la app (activo/inactivo/eliminado, y sin estado = activo),
  // «no activo y no eliminado» es exactamente estado='inactivo':
  // el filtro baja a SQL vía mirrorPorEstado en vez de decodificar
  // el padrón entero. El filtro de eliminados se conserva como
  // defensa (con esta consulta no puede venir ninguno).
  final filas = await LocalDb.instance
      .mirrorPorEstado('clientes', 'inactivo');
  final res = filas.where((c) => !esClienteEliminado(c)).toList();
  res.sort(compararPorNombre);
  return res;
}

/// Agrupa clientes activos por quién los inscribió (para el dueño).
Future<Map<String, List<Map<String, dynamic>>>> clientesPorEntrenador() async {
  final rows = await _activos();
  final mapa = <String, List<Map<String, dynamic>>>{};
  for (final c in rows) {
    final quien = '${c['registrado_por_nombre'] ?? '—'}';
    mapa.putIfAbsent(quien, () => []).add(c);
  }
  for (final l in mapa.values) {
    l.sort(compararPorNombre);
  }
  return mapa;
}

/// Nº de clientes distintos con al menos un pago con fecha en el mes
/// calendario actual (espejo `pagos`).
/// v1.3.3: excluye pagos con monto 0 (regalos de cumpleaños, promos) para
/// que no inflen el conteo que alimenta la comisión de entrenadores.
///
/// ⚠ Yunque B (YB-DIN-04): esto es un conteo CONTABLE (todo pago
/// del mes con monto > 0, incluidos semanal/quincenal y cortos),
/// NO la definición de «pagaron el mes» de la nómina. La
/// definición ÚNICA para Home, Panel, Nómina y listados es
/// `NominaCalc.clientesQuePagaronElMes` (solo mensualidades,
/// con la excepción de vencimiento dentro del propio mes —
/// decisión de Jc, Panel 1.6.0). NO usar esta función para
/// nómina ni KPIs de «pagaron»: discreparía de Home el mismo
/// mes. Se conserva con su sentido contable por decisión
/// registrada; sus únicos consumidores vivos son los tests
/// del overlay de anulaciones y de Casa.
Future<int> pagosRealizadosMes() async {
  final n = ahoraHabana();
  final pref = '${n.year.toString().padLeft(4, '0')}-'
      '${n.month.toString().padLeft(2, '0')}';
  final ids = <int>{};
  // Ronda 3-9 #2: Casa nunca cuenta como cliente pagado.
  final casas = await LocalDb.instance.idsCuentasCasa();
  // 1.23 (auditoría extra #6): un pago con anulación viva no
  // cuenta como «pagó el mes» aunque el espejo aún lo traiga.
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  // v1.3.4 (B2): filtro fecha LIKE 'yyyy-MM%' por columna indexada (v26).
  // El chequeo en Dart se conserva para las filas del fallback con
  // columna fecha NULL.
  for (final p in await LocalDb.instance.pagosPorFiltro(fechaPrefijo: pref)) {
    if (esPagoAnulado(p, anuladosCola)) continue;
    final f = p['fecha'] as String?;
    if (f != null && fechaNegocioHabana(f).startsWith(pref)) {
      // v1.3.3: los regalos/promos (monto 0) no cuentan como pago cobrado.
      if ((p['monto'] as num? ?? 0) <= 0) continue;
      // Yunque B (YB-DIN-04): parseo tolerante con la misma
      // semántica que NominaCalc.idTolerante (num o texto,
      // también '10.0') — el cast duro `as int?` descartaba en
      // silencio un cliente_id llegado como texto/double por
      // JSON. Inline a propósito: negocio no importa
      // nomina_calc (ciclo documentado en tipos_pago).
      final rawCid = p['cliente_id'];
      final int? cid = rawCid is num
          ? rawCid.toInt()
          : rawCid is String
              ? (int.tryParse(rawCid.trim()) ??
                  double.tryParse(rawCid.trim())?.toInt())
              : null;
      if (cid != null && !_esPagoCasa(p, casas)) ids.add(cid);
    }
  }
  return ids.length;
}

/// Teléfono cubano válido: 8 dígitos empezando con 5 o 6.
/// v1.2.9+46 (Gemini): ETECSA asigna móviles 6xx; pero se mantiene
/// restricción a 5/6 para no admitir fijos ni combinaciones inválidas.
/// 1.25 Panel 9: foto «antes» de una edición de cliente,
/// para el registro antes → después de la Auditoría. Solo
/// entran los campos editables presentes en [payload] cuyo
/// valor difiere del de [anterior] (diff mínimo: sin cambio
/// real, sin foto). Viaja como clave 'antes' dentro del
/// payload de editar_cliente; el servidor la ignora (su
/// handler lee solo las claves que conoce) y la Auditoría
/// la presenta.
Map<String, dynamic> antesEdicionCliente(
    Map<String, dynamic>? anterior, Map<String, dynamic> payload) {
  if (anterior == null) return const {};
  const campos = [
    'nombre',
    'telefono',
    'carnet',
    'sexo',
    'notas',
    'pagado_hasta',
  ];
  final antes = <String, dynamic>{};
  for (final c in campos) {
    if (!payload.containsKey(c)) continue;
    // 1.36 H-C3 (136-1069, GF-108): null y '' NO se funden:
    // se compara con containsKey + valor crudo, para que
    // «antes no tenía» y «antes tenía vacío» no se
    // confundan en el historial de la edición.
    final tenia = anterior.containsKey(c);
    if (!tenia || '${anterior[c]}' != '${payload[c]}') {
      antes[c] = anterior[c];
    }
  }
  return antes;
}

/// 1.44 (números internacionales, fase 1): ¿es un
/// número INTERNACIONAL en la forma de almacenamiento
/// de la casa — dígitos completos con código de país,
/// sin «+» (la convención que estrenó la ficha de Yami
/// Martinez, cliente 247: 17869255074 en `movil`)?
/// E.164 simplificado: 9–15 dígitos, sin cero inicial y
/// SIN empezar por 53 — el 53 es Cuba y sus formas ya
/// las juzga la regla cubana; un «internacional» que
/// empieza por 53 sería un cubano mal tecleado, no un
/// extranjero.
/// F1A-12 (1.48): forma de carnet cubano — 11 dígitos cuyos 6
/// primeros son una fecha de nacimiento válida (AAMMDD). Un carnet
/// que empieza por 9 (nacidos en los 90) cumplía la forma
/// «internacional» y salía como número wa.me del cliente migrado.
bool esFormaCarnetCubano(String digitos) {
  final d = digitos.replaceAll(_reNoDigito, '');
  if (d.length != 11) return false;
  final yy = int.tryParse(d.substring(0, 2));
  final mm = int.tryParse(d.substring(2, 4));
  final dd = int.tryParse(d.substring(4, 6));
  if (yy == null || mm == null || dd == null) return false;
  if (mm < 1 || mm > 12 || dd < 1) return false;
  const diasMes = [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
  if (mm == 2 && dd == 29) {
    // Bisiesto en 19YY o en 20YY basta para dar la forma por válida.
    return yy % 4 == 0;
  }
  return dd <= diasMes[mm - 1];
}

bool esTelefonoInternacional(String v) {
  final d = v.replaceAll(_reNoDigito, '');
  if (d.length < 9 || d.length > 15) return false;
  if (d.startsWith('0') || d.startsWith('53')) return false;
  // F1A-12: un carnet cubano nunca es un teléfono internacional.
  if (esFormaCarnetCubano(d)) return false;
  return true;
}

bool validarTelefono(String v) {
  final d = v.replaceAll(_reNoDigito, '');
  if (d.length == 8 && (d.startsWith('5') || d.startsWith('6'))) {
    return true;
  }
  // 1.44 (fase 1): el internacional completo también es
  // un teléfono válido para registrar y editar — hasta
  // la 1.43 ni se podía teclear en la ficha.
  return esTelefonoInternacional(d);
}

/// Normaliza un teléfono cubano para wa.me (v1.3.3, Argón spec 3):
/// quita todo lo no numérico; 8 dígitos empezando con 5/6 → antepone
/// 53; 10 dígitos empezando con 535/536 → tal cual (veredicto de Argón:
/// un 53XXXXXXXX genérico podría ser un fijo de La Habana o un error).
/// Retorna '' si no es un móvil cubano válido.
/// 1.44 (fase 1): un internacional guardado (código de
/// país + número) ya ES su forma wa.me: va tal cual.
String normalizarTelefonoWaMe(String tel) {
  final t = tel.replaceAll(_reNoDigito, '');
  if (t.length == 8 && (t.startsWith('5') || t.startsWith('6'))) {
    return '53$t';
  }
  if (t.length == 10 && (t.startsWith('535') || t.startsWith('536'))) {
    return t;
  }
  if (esTelefonoInternacional(t)) return t;
  return '';
}

/// 1.29 (Oleada 3, FB-01 · D-B1-02): el teléfono EFECTIVO de un
/// cliente, ÚNICA regla de la app: el móvil primero — en los
/// clientes migrados el celular vive en `movil` y `telefono`
/// puede traer el carnet u otro dato — y `telefono` después.
/// Forma wa.me ('53' + 8 dígitos); '' si ninguno de los dos
/// campos normaliza a un móvil válido. Antes esta regla vivía
/// solo dentro de la ficha y Buscar/Listas miraban `telefono`
/// a pelo: al migrado se le pintaba el carnet como teléfono y
/// sus avisos salían (o no) al número equivocado.
String telefonoEfectivoWa(Map<String, dynamic> c) {
  for (final campo in const ['movil', 'telefono']) {
    final v = normalizarTelefonoWaMe('${c[campo] ?? ''}');
    if (v.isNotEmpty) return v;
  }
  return '';
}

/// 1.29 (Oleada 3, FB-01): el teléfono efectivo en forma local
/// (los 8 dígitos) para pintar; '—' si no hay válido.
/// 1.44 (fase 1): un internacional se pinta COMPLETO
/// con su «+» — recortarlo a 8 dígitos pintaría el
/// número de otra persona.
String telefonoEfectivoLocal(Map<String, dynamic> c) {
  final wa = telefonoEfectivoWa(c);
  if (wa.isEmpty) return '—';
  if (wa.length == 10 && wa.startsWith('53')) return wa.substring(2);
  if (wa.length == 8) return wa;
  return '+$wa';
}

/// 1.29 (Oleada 3, FB-07): sanitiza un teléfono TECLEADO o
/// PEGADO a su forma de almacenamiento (la regla
/// de la casa: en `clientes.telefono` el cubano vive en
/// 8 dígitos limpios; el 53 es solo para enlaces wa.me
/// y la UI). Acepta «+53 5819 1577» y «5819 1577»;
/// devuelve null si no es un móvil cubano válido
/// (8 dígitos empezando en 5/6, con o sin prefijo 53).
/// 1.44 (fase 1): el INTERNACIONAL se guarda COMPLETO
/// (código de país + número, sin «+») — es la forma que
/// el servidor ya acepta (8–15 dígitos) y la que wa.me
/// necesita; recortarlo a 8 destruiría el número.
String? sanitizarTelefono(String crudo) {
  var d = crudo.replaceAll(_reNoDigito, '');
  if (d.length == 10 && d.startsWith('53')) d = d.substring(2);
  return validarTelefono(d) ? d : null;
}

/// Carnet — el formato NUNCA bloquea (1.37.1;
/// RECTIFICACIÓN de Jc 2026-11-20: «por esa tontería no
/// pueden fallar las inscripciones»). Sustituye al
/// contrato único de la 1.37 (decisión de Jc 2026-11-19,
/// fila SRV-02: solo 6 dígitos, u 11 con fecha AAMMDD
/// real), que en su primer día rebotó una inscripción
/// real (Elaine Silva Isnagas, carnet de 10 dígitos). La
/// regla nueva, la misma en el servidor y en la app: el
/// carnet se guarda TAL CUAL (limpio de no-dígitos, como
/// ya hacía el guardado) y si no son 6/11 o la fecha no
/// existe, queda solo un aviso «conviene revisarlo» en
/// el resultado de la op — la inscripción no rebota.
/// Por tanto esto ya no es una puerta de formato:
/// cualquier valor con dígitos es válido para inscribir
/// y para editar (la guarda de edición por formato,
/// E-03 de la 1.37, desaparece con la rectificación).
/// La unicidad sobre el valor completo la sigue
/// guardando el servidor. La fecha dudosa de los 6
/// primeros dígitos se sigue juzgando aparte con aviso
/// sin bloquear ([carnetFechaInvalida], decisión de Jc
/// 2026-10-22). El CI del invitado conserva su puerta
/// propia ([validarCarnetInvitado11]), que no es esta.
bool validarCarnet(String v) {
  return v.replaceAll(_reNoDigito, '').isNotEmpty;
}

/// Edad calculada desde el carnet (los 6 primeros dígitos = AAMMDD).
/// Argón #7A-4: [fechaNacDeCarnet] es la única fuente de verdad (hace
/// round-trip con DateTime); el parseo manual aceptaba fechas
/// inexistentes como el 31 de febrero.
int? edadDeCarnet(String? carnet) {
  final nac = fechaNacDeCarnet(carnet);
  if (nac == null) return null;
  final hoy = ahoraHabana();
  var edad = hoy.year - nac.year;
  if (hoy.month < nac.month ||
      (hoy.month == nac.month && hoy.day < nac.day)) {
    edad--;
  }
  return edad < 0 || edad > 120 ? null : edad;
}

/// Fecha de nacimiento desde el carnet (6 primeros dígitos = AAMMDD).
DateTime? fechaNacDeCarnet(String? carnet) {
  final d = (carnet ?? '').replaceAll(_reNoDigito, '');
  if (d.length < 6) return null;
  final hoy = ahoraHabana();
  var anio = int.tryParse(d.substring(0, 2)) ?? 0;
  final mes = int.tryParse(d.substring(2, 4)) ?? 0;
  final dia = int.tryParse(d.substring(4, 6)) ?? 0;
  if (mes < 1 || mes > 12 || dia < 1 || dia > 31) return null;
  anio += (anio <= hoy.year % 100) ? 2000 : 1900;
  try {
    final f = DateTime(anio, mes, dia);
    if (f.month != mes || f.day != dia) return null;
    return f;
  } catch (_) {
    return null;
  }
}

/// v1.5.0 (Bloque G, decisión de Jc 2026-10-22): ¿los dígitos del
/// carnet NO forman una fecha AAMMDD real? La UI avisa en el momento
/// («esa fecha no existe, revísala») SIN bloquear el guardado: el
/// error típico es teclear día/mes invertidos (ej. «122303», mes 23).
///
/// Única fuente de verdad: [fechaNacDeCarnet]. Con menos de 6
/// dígitos no hay fecha que juzgar → no avisa (no se exige ninguna
/// longitud: ni 11 ni 6 rígidos; el formulario no cambia).
bool carnetFechaInvalida(String? carnet) {
  final d = (carnet ?? '').replaceAll(_reNoDigito, '');
  if (d.length < 6) return false;
  return fechaNacDeCarnet(carnet) == null;
}

/// Q5 (cola 1.20): ¿el carnet parece un teléfono pegado por
/// error en el campo equivocado? Dos señales: coincide con el
/// teléfono del formulario, o tiene exactamente 8 dígitos y
/// empieza en 5 (todo móvil cubano). La UI avisa SIN bloquear
/// (puede ser un carnet real de 11 con esos dígitos dentro:
/// por eso solo se juzga la igualdad y el patrón exacto de
/// 8 dígitos, no subcadenas).
bool carnetPareceTelefono(String? carnet, {String? telefono}) {
  final d = (carnet ?? '').replaceAll(_reNoDigito, '');
  if (d.isEmpty) return false;
  final t = (telefono ?? '').replaceAll(_reNoDigito, '');
  if (t.isNotEmpty && d == t) return true;
  // FIN-29 de Argón (1.20): los móviles cubanos válidos
  // empiezan en 5 o en 6 (validarTelefono acepta ambos).
  return d.length == 8 &&
      (d.startsWith('5') || d.startsWith('6'));
}

/// True si el carnet indica menos de 18 años (precio reducido).
/// B1 (cola 1.20): delega en [edadDeCarnet] (única fuente de la
/// edad; antes duplicaba el cálculo y un nacimiento futuro
/// daba «menor» con edad negativa: ahora edad inválida = no
/// menor, como cualquier carnet sin fecha válida).
bool esMenor(String? carnet) {
  final edad = edadDeCarnet(carnet);
  return edad != null && edad < 18;
}

/// PURO (auditoría 1.22 #5, F4): próxima fecha de CELEBRACIÓN de
/// un cumpleaños nacido el (mesNac, diaNac) a partir de [hoyDia]
/// (UTC, solo fecha). Pasa por [mesDiaCumple] explícito: antes
/// cumpleanosProximos construía DateTime.utc(año, 2, 29) y se
/// fiaba de la normalización implícita de Dart (29-feb → 1-mar);
/// el resultado era el mismo, pero era la única vía frágil ante
/// un refactor a parseo estricto.
DateTime proximoCumple(int mesNac, int diaNac, DateTime hoyDia) {
  final cel = mesDiaCumple(mesNac, diaNac, hoyDia.year);
  var proximo = DateTime.utc(hoyDia.year, cel.mes, cel.dia);
  if (proximo.isBefore(hoyDia)) {
    final cel2 = mesDiaCumple(mesNac, diaNac, hoyDia.year + 1);
    proximo = DateTime.utc(hoyDia.year + 1, cel2.mes, cel2.dia);
  }
  return proximo;
}

/// Yunque Exhaustivo 1.35 (C-5): fecha de nacimiento de una fila
/// del espejo de clientes, con precedencia: 'fecha_nacimiento'
/// (la clave de la proyección del servidor) → 'fecha_nac' (la que
/// ya leía esCumpleanosHoy en bloque2_resto) → carnet. Parseo
/// ESTRICTO de las claves de fecha: debe ser 'YYYY-MM-DD' con una
/// fecha real (round-trip por DateTime, como fechaNacDeCarnet) y
/// con año, porque el llamador calcula '_cumple' con él. Una
/// clave presente pero inválida NO tapa a la siguiente fuente:
/// se cae al carnet, que es el comportamiento de siempre. Con
/// solo carnet, el resultado es idéntico al anterior.
DateTime? fechaNacDeFila(Map<String, dynamic> c) {
  for (final clave in const ['fecha_nacimiento', 'fecha_nac']) {
    final v = '${c[clave] ?? ''}'.trim();
    if (v.length < 10) continue;
    final f = DateTime.tryParse(v.substring(0, 10));
    if (f == null) continue;
    // Round-trip: DateTime.tryParse normaliza fechas imposibles
    // (2026-02-31 → marzo); una fecha que no vuelve igual no es
    // una fecha real y no sirve.
    final iso = '${f.year.toString().padLeft(4, '0')}-'
        '${f.month.toString().padLeft(2, '0')}-'
        '${f.day.toString().padLeft(2, '0')}';
    if (iso != v.substring(0, 10)) continue;
    return f;
  }
  return fechaNacDeCarnet('${c['carnet'] ?? ''}');
}

/// Clientes que cumplen años en los próximos [dias] (incluye hoy).
/// Cada mapa trae '_dias_para' (días que faltan) y '_cumple' (edad que cumple).
Future<List<Map<String, dynamic>>> cumpleanosProximos(
    {int dias = 7, List<Map<String, dynamic>>? activosPre}) async {
  final hoy = ahoraHabana();
  // #2 (Argón cumpleaños): días en UTC. Con medianoche local, el
  // día del cambio de hora (25 h en Cuba el 1-nov) daba
  // difference() de 23 h → inDays 0 para un salto de 1 día.
  final hoyDia = DateTime.utc(hoy.year, hoy.month, hoy.day);
  final rows = activosPre ?? await _activos();
  final res = <Map<String, dynamic>>[];
  for (final c in rows) {
    // C-5: la fecha sale del helper único (proyección del
    // servidor primero, carnet al final), no solo del carnet.
    final nac = fechaNacDeFila(c);
    if (nac == null) continue;
    final proximo = proximoCumple(nac.month, nac.day, hoyDia);
    final falta = proximo.difference(hoyDia).inDays;
    if (falta <= dias) {
      res.add({
        ...c,
        '_dias_para': falta,
        '_cumple': proximo.year - nac.year,
        // v1.4.6: la tarjeta de cumpleaños (cumpleanos.dart) lee '_dia' y
        // '_fecha_cumple' en AMBAS pestañas; sin estas claves la de
        // «Próximos 7 días» mostraba «Día 0» y «null · Cumple …».
        // AA3 F-C1: día y fecha de la CELEBRACIÓN (proximo), no del
        // nacimiento: un 29-feb celebra el 1-mar en año no bisiesto y
        // la tarjeta debe decir «Día 1 · 01/03», no «Día 29 · 29/02».
        '_dia': proximo.day,
        '_fecha_cumple':
            '${proximo.day.toString().padLeft(2, '0')}/${proximo.month.toString().padLeft(2, '0')}',
      });
    }
  }
  res.sort(
      (a, b) => (a['_dias_para'] as int).compareTo(b['_dias_para'] as int));
  return res;
}

/// Mes y día en que se celebra un cumpleaños en [anio].
/// Regla 29-feb → 1-mar en todos lados: en año no bisiesto el
/// cumple se celebra el 1 de marzo (no un 29/02 inexistente).
({int mes, int dia}) mesDiaCumple(int mesNac, int diaNac, int anio) {
  if (mesNac == 2 && diaNac == 29 && !esAnioBisiesto(anio)) {
    return (mes: 3, dia: 1);
  }
  return (mes: mesNac, dia: diaNac);
}

/// Clientes que cumplen años en el mes actual.
/// Cada mapa trae '_dia' (día del mes), '_fecha_cumple' (DD/MM),
/// '_cumple' (edad que cumple) y '_paso' (true si ya pasó este mes).
/// Ordenados por día del mes.
Future<List<Map<String, dynamic>>> cumpleanosDelMes() {
  final hoy = ahoraHabana();
  return cumpleanosDelMesAnio(mes: hoy.month, anio: hoy.year);
}

/// 1.41 (pieza 1): clientes que cumplen años en un mes y año
/// DADOS — la misma composición que [cumpleanosDelMes] (mismo
/// helper de fecha, misma celebración 29-feb → 1-mar, mismo
/// orden) con el calendario elegido: '_cumple' es la edad que
/// cumplen ESE año y '_paso' se juzga contra hoy (un mes
/// pasado entero ya pasó; uno futuro, nada ha pasado; el mes
/// en curso conserva la regla de siempre, día a día).
Future<List<Map<String, dynamic>>> cumpleanosDelMesAnio(
    {required int mes, required int anio}) async {
  final hoy = ahoraHabana();
  final rows = await _activos();
  final esMesEnCurso = mes == hoy.month && anio == hoy.year;
  final mesYaPaso =
      anio < hoy.year || (anio == hoy.year && mes < hoy.month);
  final res = <Map<String, dynamic>>[];
  for (final c in rows) {
    // C-5: mismo helper único que cumpleanosProximos.
    final nac = fechaNacDeFila(c);
    if (nac == null) continue;
    final celeb = mesDiaCumple(nac.month, nac.day, anio);
    final mesCumple = celeb.mes;
    final dia = celeb.dia;
    if (mesCumple != mes) continue;
    final etiqueta =
        '${dia.toString().padLeft(2, '0')}/${mes.toString().padLeft(2, '0')}';
    res.add({
      ...c,
      '_dia': dia,
      '_fecha_cumple': etiqueta,
      '_cumple': anio - nac.year,
      '_paso': mesYaPaso || (esMesEnCurso && dia < hoy.day),
    });
  }
  // 1.36 H-C3 (136-1072, GF-111): próximos primero y
  // pasados AL FINAL (antes el orden por día enterraba los
  // que vienen tras los que ya pasaron).
  res.sort((a, b) {
    final pa = a['_paso'] == true ? 1 : 0;
    final pb = b['_paso'] == true ? 1 : 0;
    if (pa != pb) return pa.compareTo(pb);
    return (a['_dia'] as int).compareTo(b['_dia'] as int);
  });
  return res;
}

/// Posibles duplicados al inscribir (nombre parecido, carnet o teléfono igual).
///
/// 1.35 (DEC-2, decisión de Jc): con [incluirNoActivos] el
/// barrido mira también el padrón inactivo y el congelado, no
/// solo el activo — inscribir a alguien que ya existe dormido
/// creaba un cliente gemelo. La edición de la ficha NO lo
/// activa: su bloqueo sigue mirando solo activos, como hoy.
Future<List<Map<String, dynamic>>> posiblesDuplicados(
    {required String nombre,
    String? carnet,
    String? telefono,
    bool incluirNoActivos = false}) async {
  final rows = incluirNoActivos
      ? <Map<String, dynamic>>[
          ...await _activos(),
          ...await LocalDb.instance
              .mirrorPorEstado('clientes', 'inactivo'),
          ...await LocalDb.instance
              .mirrorPorEstado('clientes', 'congelado'),
        ]
      : await _activos();
  final nn = _norm(nombre);
  final dc = (carnet ?? '').replaceAll(_reNoDigito, '');
  final dt = (telefono ?? '').replaceAll(_reNoDigito, '');
  final res = <Map<String, dynamic>>[];
  for (final c in rows) {
    final cn = (c['nombre_norm'] as String?) ?? _norm('${c['nombre']}');
    var motivo = '';
    final rc =
        '${c['carnet'] ?? ''}'.replaceAll(_reNoDigito, '');
    if (dc.isNotEmpty && rc == dc) {
      motivo = 'mismo carnet';
    } else if (dt.isNotEmpty &&
        ('${c['telefono'] ?? ''}'.replaceAll(_reNoDigito, '') == dt ||
            '${c['movil'] ?? ''}'.replaceAll(_reNoDigito, '') == dt)) {
      motivo = 'mismo teléfono';
    } else if (dc.length >= 6 &&
        rc.length >= 6 &&
        dc.substring(0, 6) == rc.substring(0, 6) &&
        dc != rc) {
      // Argón lote 4 MEDIO: un carnet de 6 dígitos re-inscrito
      // contra un registro de 11 no producía ningún aviso (la
      // comparación exacta fallaba). Misma fecha de nacimiento =
      // aviso 'posible duplicado', NUNCA bloqueo duro: dos personas
      // nacidas el mismo día comparten AAMMDD (regla de la casa).
      motivo = 'misma fecha de carnet';
    } else if (nn.isNotEmpty &&
        // Argón #7A-3: un nombre_norm vacío hace que
        // nn.contains('') sea true y marque a todos los legados
        // sin nombre como 'nombre parecido'.
        cn.isNotEmpty &&
        (cn.contains(nn) || nn.contains(cn))) {
      motivo = 'nombre parecido';
    }
    if (motivo.isNotEmpty) {
      res.add({...c, '_motivo': motivo});
    }
  }
  return res;
}

/// 1.35 (DEC-2): coletilla de estado para el aviso de
/// duplicado — un duplicado dormido se dice dormido, para
/// que quien inscribe sepa que ese cliente ya existe aunque
/// no esté activo.
String coletillaEstadoDuplicado(Map<String, dynamic> fila) {
  final e = (fila['estado'] as String?) ?? 'activo';
  return switch (e) {
    'inactivo' => ' · está inactivo',
    'congelado' => ' · está congelado',
    _ => '',
  };
}

/// Yunque 1.37 (E-02, ALTA): ¿el carnet tecleado bloquea la
/// INSCRIPCIÓN por duplicado exacto? Contrato único de carnet
/// aprobado por Jc (2026-11-19): la unicidad es sobre el
/// VALOR COMPLETO — un carnet de 6 dígitos idéntico al de otro
/// cliente bloquea igual que el de 11 (el servidor en vivo ya
/// lo rechaza; sin este bloqueo la inscripción pasaba en la
/// app y rebotaba en sync). [dups] viene de
/// [posiblesDuplicados], cuyo motivo 'mismo carnet' solo nace
/// de la igualdad exacta de los dígitos normalizados:
/// compartir solo la fecha (6 contra un 11 que empieza igual)
/// produce 'misma fecha de carnet', que es aviso y NO entra
/// aquí. Lo usan Inscribir y la inscripción con venta de
/// suplemento, las dos altas de cliente.
/// 1.39 (G2-01): la puerta de longitud 6/11 se retira — la
/// rectificación de Jc (2026-11-20) manda que el FORMATO
/// nunca rechaza pero la UNICIDAD es sobre el valor completo
/// con CUALQUIER longitud: un duplicado exacto de 10 dígitos
/// (caso real: 0809062234) no bloqueaba ni al inscribir ni
/// al editar y quedaba gemelo o rebotaba en sync. Solo el
/// carnet vacío no bloquea por esta vía.
bool carnetBloqueaInscripcion(
    String carnetDigitos, List<Map<String, dynamic>> dups) {
  if (carnetDigitos.isEmpty) return false;
  return dups.any((d) => d['_motivo'] == 'mismo carnet');
}

/// Decisión de bloqueo al editar (panel Luna sobre #7B-3):
/// posiblesDuplicados devuelve UN motivo por cliente con prioridad
/// carnet > teléfono, así que una fila que coincide en carnet de 6
/// dígitos Y en teléfono llegaba con motivo 'mismo carnet' y el filtro
/// de _editar no veía el teléfono duplicado. Esta función decide por
/// los datos crudos, no por el motivo: 'teléfono' si el teléfono
/// coincide, 'carnet' si el carnet (valor completo, cualquier
/// longitud desde la 1.39 G2-01) es idéntico al de
/// OTRO cliente, null si no bloquea. Yunque 1.37 (E-02): la
/// regla vieja («el carnet de 6 nunca bloquea») quedó derogada
/// por el contrato único aprobado por Jc — la unicidad es
/// sobre el valor completo, como en el servidor; compartir
/// solo la FECHA (un 6 contra un 11 que empieza igual) sigue
/// sin bloquear, porque los valores completos difieren. La
/// exclusión del propio cliente va arriba (misma fila → null).
String? motivoBloqueoEdicion(Map<String, dynamic> fila, int clienteId,
    String carnetDigitos, String telDigitos) {
  // 1.36 H-C3 (136-1069, GF-108): comparación de ids
  // normalizada (la fila puede traer el id como texto).
  if (LocalDb.normalizarTelegramId(fila['id']) == clienteId) {
    return null;
  }
  // 1.39 (G2-01): teléfono/móvil/carnet de la fila se leen de
  // forma TOLERANTE ('${v ?? ''}'): el espejo puede traer el
  // valor como número y el cast 'as String?' reventaba o
  // anulaba la comparación.
  if (telDigitos.isNotEmpty &&
      (('${fila['telefono'] ?? ''}')
                  .replaceAll(_reNoDigito, '') ==
              telDigitos ||
          ('${fila['movil'] ?? ''}')
                  .replaceAll(_reNoDigito, '') ==
              telDigitos)) {
    return 'teléfono';
  }
  // Panel 1.15 (Terra MEDIO, R1): el bloqueo por carnet NO se fía
  // del motivo precomputado de posiblesDuplicados: compara el
  // carnet normalizado de la fila contra el introducido.
  // Yunque 1.37 (E-02): la comparación vale para el valor
  // completo de 6 u 11 dígitos (antes exigía 11 y el de 6
  // pasaba, contra el contrato aprobado y el servidor).
  // 1.39 (G2-01): vale para CUALQUIER longitud no vacía — la
  // unicidad es sobre el valor completo, sin puerta de
  // formato (ver carnetBloqueaInscripcion).
  if (carnetDigitos.isNotEmpty &&
      ('${fila['carnet'] ?? ''}')
              .replaceAll(_reNoDigito, '') ==
          carnetDigitos) {
    return 'carnet';
  }
  // Respaldo: fila sin columnas de teléfono pero con el motivo.
  if (fila['_motivo'] == 'mismo teléfono') return 'teléfono';
  return null;
}

  /// Overlay de ops pago_diario encoladas sobre una lista
  /// del espejo para UNA fecha (Argón Dinero #10: el
  /// reporte por fecha no lo aplicaba y un diario recién
  /// registrado sin sincronizar no salía en su reporte).
  Future<void> _overlayDiariosPendientes(
      List<Map<String, dynamic>> res, String fechaIso,
      {int? soloTelegramId}) async {
  // Ops pendientes de pago_diario (aún no en mirror)
  // FIX (Gemini BUG 6): incluir 'enviada' — si solo se filtra 'pendiente',
  // el pago desaparece de la pantalla en cuanto se sube pero antes de
  // que el pull descargue el mirror confirmado.
  final db = await LocalDb.instance.db;
  final opsPendientes = await db.query(
    'ops_queue',
    columns: ['op_uuid', 'payload', 'telegram_id'],
    where: "tipo = 'pago_diario' AND estado IN ('pendiente', 'enviada')",
  );
  // Claves de negocio ya en mirror para deduplicar
  final clavesMirror = <String>{};
  for (final d in res) {
    // v1.2.7 fix Gemini ronda 2: misma estructura que la clave del op
    // (incluir hora) o la deduplicación nunca coincidiría.
    final hora = (d['hora'] as String?) ??
        (d['creado_en'] as String?) ??
        (d['creada_ts'] as String?) ??
        '';
    clavesMirror.add(
        "${d['fecha']}|$hora|${d['turno']}|${d['cantidad']}|${d['registrado_por']}");
  }
  final pr = await preciosVigentes();
  // 1.36 H-C3 (136-1061, GF-098): «Tú» solo si la op es del
  // usuario ACTUAL (antes toda op sin nombre se rotulaba
  // «Tú» también en la vista del dueño sobre ops ajenas) y
  // los payloads ilegibles se bitacoran con contador (antes
  // el catch los descartaba en silencio).
  // (cierre de Aplica-136): la lectura va blindada — sin
  // Supabase inicializado (tests puros de esta función,
  // isolates sin sesión) Supabase.instance LANZA y tumbaría
  // todo el overlay, no solo el rótulo; sin identidad no hay
  // «Tú», que es lo conservador (cazado por diarios_gabriel).
  int? miTidOverlay;
  try {
    miTidOverlay = AuthService().telegramId;
  } catch (_) {
    miTidOverlay = null;
  }
  var ilegiblesOverlay = 0;
  for (final op in opsPendientes) {
    try {
      final payload =
          jsonDecode(op['payload'] as String) as Map<String, dynamic>;
      final fecha = fechaNegocioHabana(payload['fecha']);
      if (fecha != fechaIso) continue;
      // v1.2.7 fix Gemini: incluir hora/timestamp para no colapsar
      // pagos legítimos idénticos (misma tarifa, mismo turno).
      final hora = (payload['hora'] as String?) ??
          (payload['creado_en'] as String?) ??
          (payload['creada_ts'] as String?) ??
          '';
      // v1.3.1: registrado_por antes de armar la clave.
      payload['registrado_por'] ??= op['telegram_id'];
      // v1.3.6 (Argón): NO asumir que toda ops_queue es del usuario
      // actual. Verificar registrado_por del payload contra el filtro
      // (un entrenador pudo cambiar de cuenta antes de sincronizar).
      if (soloTelegramId != null &&
          LocalDb.normalizarTelegramId(payload['registrado_por']) !=
              soloTelegramId) {
        continue;
      }
      final clave =
          "$fecha|$hora|${payload['turno']}|${payload['cantidad']}|${payload['registrado_por']}";
      if (clavesMirror.contains(clave)) continue; // ya en mirror
      // 2026-10-27 (bug Gabriel): NO añadir la clave pendiente al
      // conjunto. Dos pagos pendientes legítimos (mismo turno,
      // misma cantidad, mismo entrenador, mismo segundo) colapsaban
      // a uno solo porque isoHabana() trunca creado_en a segundos.
      // Cada op_uuid es un pago distinto: los pendientes nunca se
      // deduplican entre sí; el conjunto solo trae claves del mirror.
      payload['op_uuid'] = op['op_uuid'];
      payload['es_optimista'] = true;
      // Normalizar campos que la UI espera del mirror
      if (payload['registrado_por_nombre'] == null &&
          miTidOverlay != null &&
          LocalDb.normalizarTelegramId(payload['registrado_por']) ==
              miTidOverlay) {
        payload['registrado_por_nombre'] = 'Tú';
      }
      // v1.3.1: calcular total si no viene en el payload.
      if (payload['total'] == null) {
        final cant = (payload['cantidad'] as num?)?.toInt() ?? 0;
        payload['total'] = cant * (pr['diario'] ?? 200);
      }
      res.add(payload);
    } catch (_) {
      ilegiblesOverlay++;
    }
  }
  if (ilegiblesOverlay > 0) {
    AppLog.error('negocio', 'overlay_diarios_ilegibles',
        d: 'n=$ilegiblesOverlay fecha=$fechaIso');
  }

  }

/// Pagos diarios de hoy (del espejo).
/// v1.2.7 (A1): incluye ops en cola (optimistic UI) además del mirror.
/// Los pendientes llevan flag 'es_optimista' para la UI.
/// Deduplicación por clave de negocio (fecha+turno+cantidad+registrado_por)
/// — la solución definitiva con op_uuid requiere migración en servidor.
Future<List<Map<String, dynamic>>> diariosDeHoy(
    {int? soloTelegramId}) async {
  final hoy = _hoyIso();
  // F1A-22 (1.48): SIN precorte SQL por registrado_por crudo — el
  // SQL comparaba el JSON crudo y un registrado_por en texto no
  // casaba con el entero; se lee el día completo y se filtra en
  // Dart con normalizarTelegramId (verificación de abajo).
  final todos = await LocalDb.instance.allMirror('pagos_diarios');
  final res = todos.where((d) {
    if ((d['fecha'] as String?) != hoy) return false;
    // v1.3.6 (Argón): verificación de normalización post-SQL.
    if (soloTelegramId != null &&
        LocalDb.normalizarTelegramId(d['registrado_por']) !=
            soloTelegramId) {
      return false;
    }
    return true;
  }).toList();

  await _overlayDiariosPendientes(res, hoy,
      soloTelegramId: soloTelegramId);
  res.sort(compararDiarios);
  return res;
}

/// v1.0.15: pagos diarios de una fecha específica (para reporte).
Future<List<Map<String, dynamic>>> diariosDeFecha(
    String fechaIso, {int? soloTelegramId}) async {
  // F1A-22 (1.48): sin precorte SQL por registrado_por crudo;
  // día completo y filtro Dart normalizado (verificación de abajo).
  final todos = await LocalDb.instance.allMirror('pagos_diarios');
  final res = todos.where((d) {
    if ((d['fecha'] as String?) != fechaIso) return false;
    if (soloTelegramId != null &&
        LocalDb.normalizarTelegramId(d['registrado_por']) !=
            soloTelegramId) {
      return false;
    }
    return true;
  }).toList();
  await _overlayDiariosPendientes(res, fechaIso,
      soloTelegramId: soloTelegramId);
  res.sort(compararDiarios);
  return res;
}

/// Orden de la lista de diarios (1.36 H-C3, 136-1071,
/// GF-110): por nombre y, a igual nombre, desempate por
/// hora y op_uuid — el orden es estable entre recargas y
/// dos pagos del mismo entrenador no saltan de sitio.
/// PURO.
int compararDiarios(Map<String, dynamic> a, Map<String, dynamic> b) {
  final n = '${b['registrado_por_nombre']}'
      .compareTo('${a['registrado_por_nombre']}');
  if (n != 0) return n;
  final ha = '${a['hora'] ?? a['creado_en'] ?? a['creada_ts'] ?? ''}';
  final hb = '${b['hora'] ?? b['creado_en'] ?? b['creada_ts'] ?? ''}';
  final h = ha.compareTo(hb);
  if (h != 0) return h;
  return '${a['op_uuid'] ?? ''}'.compareTo('${b['op_uuid'] ?? ''}');
}

/// v1.3.2: resumen mensual de pagos diarios.
/// Agrupa por turno y por entrenador. Solo pagos diarios (las
/// mensualidades tienen sus propios reportes).
/// Retorna {porTurno, porEntrenador, porDia, total}.
Future<Map<String, dynamic>> resumenMensualDiarios(
    int year, int month, {int? soloTelegramId}) async {
  // F1A-22 (1.48): sin precorte SQL por registrado_por crudo;
  // lectura completa y filtro Dart normalizado (verificación
  // posterior de esta misma función). El dueño pasa null y ve todo.
  final todos = await LocalDb.instance.allMirror('pagos_diarios');
  // 1.36 H-C3 (136-1066, GF-105): el resumen mensual aplica
  // el MISMO overlay de diarios pendientes que diariosDeHoy
  // (antes leía solo el espejo y un diario offline no salía
  // en su mes hasta sincronizar). Se aplica por día sobre
  // las filas del mes y las filas optimistas se agregan a la
  // misma agregación.
  final filasMes = <Map<String, dynamic>>[...todos];
  {
    final porDiaFilas = <String, List<Map<String, dynamic>>>{};
    for (final d in filasMes) {
      final dia = fechaNegocioHabana(d['fecha']);
      if (dia.isEmpty) continue;
      final partes = dia.split('-');
      if (partes.length < 3) continue;
      if (int.tryParse(partes[0]) != year ||
          int.tryParse(partes[1]) != month) {
        continue;
      }
      porDiaFilas.putIfAbsent(dia, () => []).add(d);
    }
    // corr139-dinero nº24 (G5-07): sembrar TAMBIÉN los días del
    // mes que solo tienen diarios en cola (sin ninguna fila del
    // espejo): sin esta siembra el overlay de abajo nunca los
    // visitaba y su total no entraba al resumen mensual.
    try {
      final dbCola = await LocalDb.instance.db;
      final opsCola = await dbCola.query(
        'ops_queue',
        columns: ['payload'],
        where:
            "tipo = 'pago_diario' AND estado IN ('pendiente', 'enviada')",
      );
      for (final op in opsCola) {
        try {
          final payload =
              jsonDecode(op['payload'] as String) as Map<String, dynamic>;
          final dia = fechaNegocioHabana(payload['fecha']);
          if (dia.isEmpty) continue;
          final partes = dia.split('-');
          if (partes.length < 3) continue;
          if (int.tryParse(partes[0]) != year ||
              int.tryParse(partes[1]) != month) {
            continue;
          }
          porDiaFilas.putIfAbsent(dia, () => []);
        } catch (_) {}
      }
    } catch (_) {}
    for (final e in porDiaFilas.entries) {
      final antes = e.value.length;
      await _overlayDiariosPendientes(e.value, e.key,
          soloTelegramId: soloTelegramId);
      for (var i = antes; i < e.value.length; i++) {
        filasMes.add(e.value[i]);
      }
    }
  }
  final porTurno = {
    'mañana': {'cantidad': 0.0, 'total': 0.0},
    'tarde': {'cantidad': 0.0, 'total': 0.0},
    'noche': {'cantidad': 0.0, 'total': 0.0},
  };
  final porEntrenador = <String, Map<String, double>>{};
  final porDia = <String, double>{};
  for (final d in filasMes) {
    // v1.3.6 (Argón): verificación de normalización post-SQL. El
    // mirrorFiltrado compara el valor crudo del JSON; si registrado_por
    // viene como String y soloTelegramId es int (o viceversa), el SQL
    // puede no matchear. Esta verificación garantiza el filtro.
    if (soloTelegramId != null &&
        LocalDb.normalizarTelegramId(d['registrado_por']) !=
            soloTelegramId) {
      continue;
    }
    // 1.23 AT-07: día de negocio (Habana), no el corte crudo.
    final dia = fechaNegocioHabana(d['fecha']);
    if (dia.isEmpty) continue;
    final partes = dia.split('-');
    if (partes.length < 3) continue;
    if (int.tryParse(partes[0]) != year ||
        int.tryParse(partes[1]) != month) {
      continue;
    }
    final total = (d['total'] as num?)?.toDouble() ?? 0;
    final cantidad = (d['cantidad'] as num?)?.toDouble() ?? 0;
    final t = '${d['turno'] ?? 'mañana'}'.toLowerCase();
    final key =
        t == 'tarde' ? 'tarde' : t == 'noche' ? 'noche' : 'mañana';
    porTurno[key]!['total'] = porTurno[key]!['total']! + total;
    porTurno[key]!['cantidad'] =
        porTurno[key]!['cantidad']! + cantidad;
    final quien = '${d['registrado_por_nombre'] ?? '—'}';
    final g = porEntrenador.putIfAbsent(
        quien, () => {'total': 0.0, 'cantidad': 0.0});
    g['total'] = g['total']! + total;
    g['cantidad'] = g['cantidad']! + cantidad;
    porDia[dia] = (porDia[dia] ?? 0) + total;
  }
  return {
    'porTurno': porTurno,
    'porEntrenador': porEntrenador,
    'porDia': porDia,
    'total': porDia.values.fold(0.0, (a, b) => a + b),
  };
}
/// v1.3.2 (Argón #11): substring seguro para fechas.
/// Retorna los primeros N caracteres o el string completo si es más corto.
String fechaCorta(dynamic v, int n) {
  final s = '$v';
  return s.length >= n ? s.substring(0, n) : s;
}

/// v1.3.2 (Argón): turnos sin reporte explícito en pagos_diarios.
/// Se basa SOLO en el campo `turno` declarado, no en la hora de pagos
/// sueltos (evita falsos positivos: un pago de mensualidad por la tarde
/// no implica que el turno mañana reportó su caja).
/// Retorna la lista de turnos esperados sin registro ('mañana', 'tarde').
/// v1.3.9 (Bug 3, Argón): filtro por día de la semana + exigibilidad por hora.
/// - Domingo: gym cerrado → siempre [].
/// - Sábado: solo se evalúa 'mañana' (7am-12pm); 'tarde' jamás.
/// - Lunes-viernes: 'mañana' exigible desde las 12:30, 'tarde' desde las 20:30
///   (30 min de gracia tras el cierre; hora de La Habana).
/// - Fechas pasadas (anteriores a hoy): todo turno laborable no reportado
///   es exigible sin importar la hora actual.
Future<List<String>> turnosSinReporte(String fechaIso,
    {int? soloTelegramId}) async {
  // v1.3.2 (Argón #15): para hoy usar diariosDeHoy (incluye la cola
  // optimista offline); normalizar 'manana'; cruzar con turnos_cierre
  // (un turno cerrado sin pagos diarios también cuenta como reportado).
  // v1.3.6: propagar el filtro por entrenador.
  final datos = fechaIso == _hoyIso()
      ? await diariosDeHoy(soloTelegramId: soloTelegramId)
      : await diariosDeFecha(fechaIso, soloTelegramId: soloTelegramId);
  final turnos = datos
      .map((d) =>
          '${d['turno'] ?? ''}'.toLowerCase().replaceAll('manana', 'mañana'))
      .toSet();
  try {
    final cierres = await LocalDb.instance.allMirror('turnos_cierre');
    for (final c in cierres) {
      // 1.36 H-C3 (136-1062, GF-099): con filtro de
      // entrenador, un cierre AJENO no marca su turno como
      // reportado (misma normalización de
      // registrado_por/telegram_id que el resto).
      if (soloTelegramId != null &&
          LocalDb.normalizarTelegramId(
                  c['registrado_por'] ?? c['telegram_id']) !=
              soloTelegramId) {
        continue;
      }
      if (fechaNegocioHabana(c['fecha']) == fechaIso) {
        turnos.add('${c['turno'] ?? ''}'
            .toLowerCase()
            .replaceAll('manana', 'mañana'));
      }
    }
  } catch (_) {}
  // v1.3.9 (Bug 3): día de la semana de la fecha evaluada.
  final fecha = DateTime.tryParse(fechaIso);
  final dow = fecha?.weekday ?? 7; // 1=lunes … 7=domingo
  if (dow == DateTime.sunday) return []; // Gym cerrado.
  final esHoy = fechaIso == _hoyIso();
  // Turnos laborables según el día.
  final esperados = <String>[
    'mañana',
    if (dow != DateTime.saturday) 'tarde', // Sábado: solo mañana.
  ];
  if (!esHoy) {
    // Fecha pasada: todo lo no reportado es exigible.
    return esperados.where((t) => !turnos.contains(t)).toList();
  }
  // Hoy: exigir solo si ya pasó la hora de cierre + 30 min de gracia.
  final ahora = ahoraHabana();
  final horaNum = ahora.hour + ahora.minute / 60.0;
  final mananaExigible = horaNum >= 12.5;
  final tardeExigible = horaNum >= 20.5;
  return [
    if (!turnos.contains('mañana') && mananaExigible) 'mañana',
    if (!turnos.contains('tarde') &&
        tardeExigible &&
        dow != DateTime.saturday)
      'tarde',
  ];
}

/// v1.0.15: resumen de pagos diarios por turno para una fecha.
/// Devuelve {mañana: {cantidad, total}, tarde: {cantidad, total}}.
Future<Map<String, Map<String, double>>> resumenDiarioPorTurno(
    String fechaIso, {int? soloTelegramId}) async {
  // v1.3.1: para hoy, incluir pagos optimistas en cola.
  // v1.3.6: propagar el filtro por entrenador.
  final datos = fechaIso == _hoyIso()
      ? await diariosDeHoy(soloTelegramId: soloTelegramId)
      : await diariosDeFecha(fechaIso, soloTelegramId: soloTelegramId);
  final res = {
    'mañana': {'cantidad': 0.0, 'total': 0.0},
    'tarde': {'cantidad': 0.0, 'total': 0.0},
    'noche': {'cantidad': 0.0, 'total': 0.0},
  };
  for (final d in datos) {
    final turno = '${d['turno'] ?? 'mañana'}'.toLowerCase();
    final key = turno == 'tarde'
        ? 'tarde'
        : turno == 'noche'
            ? 'noche'
            : 'mañana';
    res[key]!['cantidad'] =
        res[key]!['cantidad']! + ((d['cantidad'] as num?)?.toDouble() ?? 0);
    res[key]!['total'] =
        res[key]!['total']! + ((d['total'] as num?)?.toDouble() ?? 0);
  }
  return res;
}

/// v1.0.15: totales de pagos diarios de los últimos N días.
/// Devuelve lista de {fecha, total} ordenada cronológicamente.
Future<List<Map<String, dynamic>>> totalesDiariosUltimos(
    int dias) async {
  final todos = await LocalDb.instance.allMirror('pagos_diarios');
  // 1.36 H-C3 (136-1064, GF-102): días por aritmética de
  // fecha pura (sumarDiasIso), no subtract(Duration) sobre
  // la pared Habana (un cambio de hora oficial desplazaba
  // el día calculado).
  final hoyIso = _hoyIso();
  final fechas = <String>[
    for (var i = dias - 1; i >= 0; i--) sumarDiasIso(hoyIso, -i),
  ];
  final enVentana = fechas.toSet();
  // 1.39 (G-B-04): el MISMO overlay de diarios pendientes que
  // diariosDeHoy/diariosDeFecha y que el resumen mensual
  // (136-1066/GF-105) — antes esta serie sumaba solo el
  // espejo y la barra de hoy del Reporte de Pago Diario
  // excluía los diarios aún en cola, contradiciendo el total
  // del día de la misma pantalla. Se agrupa el espejo por
  // día de la ventana y el overlay deduplica contra esas
  // filas (misma clave de negocio que diariosDeFecha).
  final porDiaFilas = <String, List<Map<String, dynamic>>>{
    for (final f in fechas) f: <Map<String, dynamic>>[],
  };
  for (final d in todos) {
    final dia = fechaNegocioHabana(d['fecha']);
    if (dia.isNotEmpty && enVentana.contains(dia)) {
      porDiaFilas[dia]!.add(d);
    }
  }
  final porFecha = <String, double>{};
  for (final fecha in fechas) {
    final filas = porDiaFilas[fecha]!;
    await _overlayDiariosPendientes(filas, fecha);
    var total = 0.0;
    for (final d in filas) {
      total += (d['total'] as num?)?.toDouble() ?? 0;
    }
    porFecha[fecha] = total;
  }
  final res = <Map<String, dynamic>>[];
  for (final fecha in fechas) {
    res.add({'fecha': fecha, 'total': porFecha[fecha] ?? 0.0});
  }
  return res;
}

/// Yunque B (YB-TRA-08): ops NO calculadas por la última
/// suma de caja del día ejecutada (miTurnoHoy,
/// conteoPagosDia o cobradoHoyPorMetodo): su bucle de ops
/// pendientes envuelve cada op en try/catch y una op con el
/// payload ilegible desaparecía del total EN SILENCIO — el
/// cuadre salía corto y nadie sabía qué faltaba. Ahora cada
/// suma anota su conteo aquí y lo registra en AppLog, el
/// mismo patrón que desglosePendientes() con su
/// incompleto/noCalculados. Las pantallas lo leen tras
/// calcular (ver el getter) para no presentar una suma
/// parcial como definitiva.
int _noCalculadasCaja = 0;

/// Ops no calculadas por la última suma de caja del día.
int get noCalculadasCaja => _noCalculadasCaja;

/// 1.36 H-C3 (136-1067, GF-106): conteos por ORIGEN: un
/// cálculo ya no sobrescribe el aviso de otro (antes un
/// global único dejaba solo el último y una suma incompleta
/// quedaba tapada por la siguiente completa).
final _noCalculadasPorOrigen = <String, int>{};

void _registrarNoCalculadasCaja(int n, String origen) {
  _noCalculadasPorOrigen[origen] = n;
  _noCalculadasCaja =
      _noCalculadasPorOrigen.values.fold(0, (a, b) => a + b);
  if (n > 0) {
    AppLog.error('negocio', 'suma_caja_incompleta',
        d: '$origen n=$n');
  }
}

/// Resumen del turno del entrenador: (cobrado hoy, pendiente a entregar).
/// [fecha] opcional (YYYY-MM-DD): si se omite usa hoy. El cierre de
/// turno la fija a fecha_turno para que el dinero contado coincida con
/// el día que declara el payload aunque se cierre pasada la medianoche
/// (fix medianoche, Argón).
Future<(double, double)> miTurnoHoy(int? telegramId, {String? fecha}) async {
  if (telegramId == null) return (0.0, 0.0);
  final hoy = fecha ?? _hoyIso();
  double cobrado = 0;
  // B-03 (1.21): uuids ya espejados, para no recontar la op.
  final uuidsEspejo = <String>{};
  void notaUuid(Map<String, dynamic> fila) {
    final u = fila['op_uuid'];
    if (u != null) uuidsEspejo.add('$u');
  }

  // v1.3.4 (ítem 2): lectura indexada (fecha, telegram_user_id) en vez
  // de allMirror('pagos') + filtro en Dart. Incluye fallback para filas
  // con columnas NULL.
  // 1.23 (auditoría extra #6): lo anulado no es cobrado del día.
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  // ARG136-03 (a): la Casa tampoco es cobrado del turno.
  // (La nota original afirmaba que cobradoHoyPorMetodo ya
  // la excluía y no era cierto: se alineó en el Yunque de
  // cambios 1.36, C1-02.)
  final casas = await LocalDb.instance.idsCuentasCasa();
  for (final p in await LocalDb.instance.pagosPorDiaYEntrenador(hoy, telegramId)) {
    notaUuid(p);
    if (esPagoAnulado(p, anuladosCola)) continue;
    if (_esPagoCasa(p, casas)) continue;
    cobrado += (p['monto'] as num?)?.toDouble() ?? 0;
  }
  for (final d in await LocalDb.instance.allMirror('pagos_diarios')) {
    notaUuid(d);
    if (LocalDb.normalizarTelegramId(d['registrado_por']) == telegramId &&
        fechaNegocioHabana(d['fecha']) == hoy) {
      cobrado += (d['total'] as num?)?.toDouble() ?? 0;
    }
  }
  for (final v in await ventasSuplementosCup()) {
    notaUuid(v);
    // 1.50 (A3a-18): una venta anulada no es cobrado del turno
    // (guarda canónica, como en el resto de lectores).
    if (esVentaSuplementoAnulada(v)) continue;
    if (LocalDb.normalizarTelegramId(v['registrado_por']) == telegramId &&
        fechaNegocioHabana(v['fecha']) == hoy) {
      cobrado += totalVentaCup(v);
    }
  }
  // Argón P3#2-turno (REAL): las ventas de Servicios del espejo también
  // son cobrado del día; sin este bucle, al sincronizar el "Cobrado hoy"
  // perdía las dosis y el agua. _servicioVentasNetas() ya excluye Casa
  // y reversos; la gaveta es del responsable del efectivo.
  // 1.49 (A3b-01): este llamador queda SIN ventana a propósito:
  // el bucle llama notaUuid() sobre TODAS las filas (también las
  // de otros días) para el cruce B-03 con la cola — una ventana
  // dejaría fuera uuids de filas espejadas y una op venta_servicio
  // sin fecha en el payload podría contarse dos veces.
  for (final v in await _servicioVentasNetas()) {
    notaUuid(v);
    final resp = LocalDb.normalizarTelegramId(v['responsable_efectivo_id']) ??
        LocalDb.normalizarTelegramId(v['registrado_por']);
    if (resp != telegramId) continue;
    if (fechaNegocioHabana(v['fecha']) == hoy) {
      cobrado += _montoServicioVenta(v);
    }
  }
  // v1.3.1: incluir ops pendientes de hoy en cobrado (offline).
  // (B-03: el conjunto uuidsEspejo se llenó en los bucles espejo
  // de arriba; aquí solo se consulta.)
  // Argón Dinero #3: los bucles del espejo suman TODOS los
  // métodos (cobrado = total vendido), pero este bucle sumaba
  // solo el efectivo (montoEfectivoOp): un cobro por
  // transferencia sin sincronizar NO aparecía en «Cobrado hoy»
  // y saltaba de golpe al sincronizar. Ahora suma el cobrado
  // total de la op (montoCobradoCupOp, con los montos reales
  // del payload), igual que el espejo. Y si el payload no trae
  // fecha raíz, se usa la fecha de creación de la op.
  var noCalculadasTurno = 0;
  // 1.49 S-A3 (A3a-06): precios leídos UNA vez para
  // todo el bucle (antes: preciosVigentes() por op).
  final preciosOpsA3a06 = await preciosVigentes();
  for (final op in await LocalDb.instance.pendingOpsLectura()) {
    // ARG136-03 (b): en las ops venta_servicio el
    // beneficiario es el responsable del efectivo del
    // payload (si viene), no el autor — el mismo desvío
    // 1.15 V6 de pendienteEntrega: una venta del dueño «a
    // nombre de» un entrenador suma al turno de ESE
    // entrenador. Demás tipos: filtro por autor, como
    // siempre.
    if ('${op['tipo']}' == 'venta_servicio') {
      Map<String, dynamic>? pay;
      try {
        pay = jsonDecode(op['payload'] as String)
            as Map<String, dynamic>;
      } catch (_) {
        pay = null;
      }
      final benef = (pay == null
              ? null
              : LocalDb.normalizarTelegramId(
                  pay['responsable_efectivo_id'])) ??
          LocalDb.normalizarTelegramId(op['telegram_id']);
      if (benef != telegramId) continue;
    } else if (op['telegram_id'] != telegramId) {
      continue;
    }
    if (uuidsEspejo.contains('${op['op_uuid']}')) continue;
    try {
      final payload =
          jsonDecode(op['payload'] as String) as Map<String, dynamic>;
      var fecha = (payload['fecha'] as String?) ?? '';
      if (fecha.length < 10) {
        fecha = '${op['creada_ts'] ?? ''}';
      }
      if (fechaNegocioHabana(fecha) != hoy) {
        continue;
      }
      // Cierre 1.23 (D-02): si el espejo ya refleja el saldo de
      // este fiado, el bucle espejo de ventas ya sumó la venta;
      // sumar también la op contaría el cobro dos veces.
      if ('${op['tipo']}' == 'saldar_fiado_suplemento' &&
          await _fiadoDeOpYaSaldadoEnEspejo(payload)) {
        continue;
      }
      cobrado += await montoCobradoCupOpConPrecios(op, preciosOpsA3a06);
    } catch (_) {
      // Yunque B (YB-TRA-08): contada, no tragada.
      noCalculadasTurno++;
    }
  }
  _registrarNoCalculadasCaja(noCalculadasTurno, 'miTurnoHoy');
  final pendiente = await pendienteEntrega(telegramId);
  return (cobrado, pendiente);
}

/// Conteo de pagos del DÍA de un entrenador (no solo de la franja):
/// espejo (pagos, pagos_diarios, ventas) + ops pendientes de hoy.
/// Misma cobertura que miTurnoHoy() pero contando registros en vez de
/// sumar montos. Para el pagos_count del cierre de turno (auditoría
/// ChatGPT #6): NO se calcula sobre la cola después de sincronizar,
/// porque tras un sync exitoso daría 0 aunque hubo pagos.
/// NOTA: pagos_count y total_cobrado son movimientos del DÍA del
/// entrenador (lo que devuelve miTurnoHoy), no solo de la franja que
/// se cierra. Las franjas del gym son informativas; el cuadre es diario.
/// NOTA (decisión Jc 2026-10-30): los fiados CUENTAN como registros
/// en pagos_count (la pantalla muestra «Operaciones»), aunque su
/// dinero no sume en miTurnoHoy hasta saldarse. Contar registros no
/// es sumar montos, por diseño: un fiado es una operación del día,
/// no un cobro recibido.
/// [fecha] opcional (YYYY-MM-DD): si se omite usa hoy. Ver [miTurnoHoy].
Future<int> conteoPagosDia(int? telegramId, {String? fecha}) async {
  if (telegramId == null) return 0;
  final hoy = fecha ?? _hoyIso();
  var n = 0;
  // B-03 (1.21): uuids ya espejados (ventana push→pull).
  final uuidsEspejo = <String>{};
  void notaUuid(Map<String, dynamic> fila) {
    final u = fila['op_uuid'];
    if (u != null) uuidsEspejo.add('$u');
  }
  // v1.3.4 (ítem 2): lectura indexada (fecha, telegram_user_id) en vez
  // de allMirror('pagos') + filtro en Dart. El descarte de 'cortesia'
  // sigue en Dart: en SQL, `metodo != 'cortesia'` excluiría también los
  // NULL, y la semántica vieja los contaba (Argón spec 1: solo el
  // metodo 'cortesia' explícito se excluye).
  // 1.23 (auditoría extra #6): un pago anulado tampoco cuenta
  // como operación del día (misma regla que miTurnoHoy).
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  // Yunque 1.36 (C1-01): la Casa tampoco es operación del
  // cierre (miTurnoHoy la excluye del cobrado desde
  // ARG136-03; su nota dejó esta alineación pendiente).
  final casasConteo = await LocalDb.instance.idsCuentasCasa();
  for (final p in await LocalDb.instance.pagosPorDiaYEntrenador(hoy, telegramId)) {
    notaUuid(p);
    if (esPagoAnulado(p, anuladosCola)) continue;
    if (_esPagoCasa(p, casasConteo)) continue;
    // v1.3.3 (Argón spec 1): los regalos de cumpleaños (metodo
    // 'cortesia', monto 0) no cuentan como cobro: no inflan el
    // pagos_count del cierre ni generan comisión.
    if ((p['metodo'] as String?) == 'cortesia') continue;
    // (M2-A A9) tampoco las promos (metodo 'promo', monto 0):
    // el otro contador del cierre ya las excluía y este no —
    // dos cifras del mismo día se contradecían.
    if ((p['metodo'] as String?) == 'promo') continue;
    n++;
  }
  for (final d in await LocalDb.instance.allMirror('pagos_diarios')) {
    notaUuid(d);
    if (LocalDb.normalizarTelegramId(d['registrado_por']) == telegramId &&
        fechaNegocioHabana(d['fecha']) == hoy) {
      n++;
    }
  }
  // v61 (P1): este bucle NO se precorta por columnas a propósito:
  // notaUuid debe ver los uuids de TODAS las filas para el dedupe
  // de ops pendientes (B-03); precortar por registrado/fecha
  // cambiaría ese conjunto (p. ej. un fiado saldado reescribe la
  // fecha del espejo y su op seguiría contando por la cola).
  for (final v in await LocalDb.instance.allMirror('ventas_suplementos')) {
    notaUuid(v);
    // F1A-03 (F1-04-05): una venta anulada no es operación del día.
    if (esVentaSuplementoAnulada(v)) continue;
    if (LocalDb.normalizarTelegramId(v['registrado_por']) == telegramId &&
        fechaNegocioHabana(v['fecha']) == hoy) {
      n++;
    }
  }
  // Argón P3#2-turno (REAL): las ventas de Servicios del espejo también
  // cuentan como cobros del día (mismo filtro que en miTurnoHoy).
  for (final v in await _servicioVentasNetas()) {
    final resp = LocalDb.normalizarTelegramId(v['responsable_efectivo_id']) ??
        LocalDb.normalizarTelegramId(v['registrado_por']);
    notaUuid(v);
    if (resp != telegramId) continue;
    if (fechaNegocioHabana(v['fecha']) == hoy) {
      n++;
    }
  }
  // 1.23 (Delta Argón 3ª#5): antes este bucle leía pendingOps()
  // (incluye las 'enviada', que el espejo aún no refleja pero el
  // push ya mandó: podían contarse dos veces o perderse según la
  // ventana) y contaba solo si montoEfectivoOp > 0, que devuelve
  // 0 para transferencias y ventas en USD: el conteo del cierre
  // salía corto frente a lo que miTurnoHoy sí sumaba. Ahora:
  // pendingOpsLectura() + fallback a creada_ts si el payload no
  // trae fecha (mismo criterio que miTurnoHoy).
    var noCalculadasConteo = 0;
  // 1.49 S-A3 (A3a-06): precios leídos UNA vez para
  // todo el bucle (antes: preciosVigentes() por op).
  final preciosOpsA3a06 = await preciosVigentes();
  for (final op in await LocalDb.instance.pendingOpsLectura()) {
    // Yunque 1.36 (C1-01): en las ops venta_servicio el
    // beneficiario es el responsable del efectivo del
    // payload (si viene), no el autor — el mismo desvío
    // ARG136-03 (b) de miTurnoHoy. Demás tipos: por autor.
    if ('${op['tipo']}' == 'venta_servicio') {
      Map<String, dynamic>? pay;
      try {
        pay = jsonDecode(op['payload'] as String)
            as Map<String, dynamic>;
      } catch (_) {
        pay = null;
      }
      final benef = (pay == null
              ? null
              : LocalDb.normalizarTelegramId(
                  pay['responsable_efectivo_id'])) ??
          LocalDb.normalizarTelegramId(op['telegram_id']);
      if (benef != telegramId) continue;
    } else if (op['telegram_id'] != telegramId) {
      continue;
    }
    if (uuidsEspejo.contains('${op['op_uuid']}')) continue;
    try {
      final payload =
          jsonDecode(op['payload'] as String) as Map<String, dynamic>;
      var fechaOp = (payload['fecha'] as String?) ?? '';
      if (fechaOp.length < 10) {
        fechaOp = '${op['creada_ts'] ?? ''}';
      }
      if (fechaNegocioHabana(fechaOp) != hoy) continue;
      // Cierre 1.23 (D-02, 2ª auditoría): el mismo guard de
      // miTurnoHoy — si el espejo ya refleja el saldo de este
      // fiado, el bucle espejo de ventas ya contó la venta con
      // su fecha reescrita a hoy; contar también la op de saldo
      // (otro op_uuid: el descarte B-03 no la caza) duplicaría
      // el registro en el conteo del cierre.
      if ('${op['tipo']}' == 'saldar_fiado_suplemento' &&
          await _fiadoDeOpYaSaldadoEnEspejo(payload)) {
        continue;
      }
      // Predicado de conteo (registros, no dinero): cuenta si la
      // op cobró algo en CUP (cualquier método) o en USD. Y por
      // la regla de Jc de arriba, un fiado CUENTA como registro
      // aunque montoCobradoCupOp devuelva 0 (no hay dinero aún):
      // se detecta por su marca en el payload, no por el monto.
      var cuenta = (await montoCobradoCupOpConPrecios(op, preciosOpsA3a06)) > 0 ||
          montoCobradoUsdOp(op) > 0;
      if (!cuenta) {
        final tipo = '${op['tipo']}';
        if (tipo == 'venta_suplemento' &&
            (payload['es_fiado'] == 1 || payload['es_fiado'] == true)) {
          cuenta = true;
        } else if (tipo == 'inscripcion_venta_suplemento') {
          final v = payload['venta'];
          if (v is Map<String, dynamic> &&
              (v['es_fiado'] == 1 || v['es_fiado'] == true)) {
            cuenta = true;
          }
        }
      }
      if (cuenta) n++;
    } catch (_) {
      // Yunque B (YB-TRA-08): contada, no tragada.
      noCalculadasConteo++;
    }
  }
  _registrarNoCalculadasCaja(noCalculadasConteo, 'conteoPagosDia');
  return n;
}

/// Desglose del pendiente: (mensualidades, diarios, servicios).
/// post-1.8.0 (ítem 10): los servicios son las ventas en efectivo de
/// SU gaveta (responsable del efectivo, ítem 8) aún sin entregar.
Future<
    (
      List<Map<String, dynamic>>,
      List<Map<String, dynamic>>,
      List<Map<String, dynamic>>,
      List<Map<String, dynamic>>
    )> detallePendiente(int? telegramId) async {
  final mens = <Map<String, dynamic>>[];
  final diarios = <Map<String, dynamic>>[];
  final servicios = <Map<String, dynamic>>[];
  // Argón Dinero #12: las ventas de suplementos en efectivo
  // también componen el pendiente (pendienteEntrega las suma);
  // sin esta cuarta lista, el desglose de Mi Turno/Pendiente
  // nunca cuadraba con su propio encabezado.
  final suplementos = <Map<String, dynamic>>[];
  // CAMPO-15: el desglose del dueño es vacío por regla.
  if (telegramId == null || AuthService.esDelDueno(telegramId)) {
    return (mens, diarios, servicios, suplementos);
  }
  // Argón 1.21 AR-01: excluir lo ya absorbido por una
  // liquidación de caja, igual que pendienteEntrega y
  // pendienteArqueo. Sin este cruce, en la ventana entre
  // tablas del pull el desglose de Mi Turno listaba cobros
  // ya liquidados que el total superior ya descontaba.
  final cubiertos = await idsLiquidados(telegramId);
  // 1.23 (auditoría extra #6): el desglose tampoco lista lo
  // anulado (cuadra con pendienteEntrega/pendienteArqueo).
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  // 1.39 G8-03 (consolidado nº11): las mensualidades de Casa
  // tampoco son pendiente (la exención de Casa es la
  // mensualidad; las VENTAS a Casa sí suman y no se tocan).
  final casasPend = await LocalDb.instance.idsCuentasCasa();
  // v1.3.4 (B2): filtro por columnas indexadas (v26);
  // 'entregado' no tiene columna y sigue filtrándose en Dart.
  for (final p in await LocalDb.instance
      .pagosPorFiltro(telegramId: telegramId, metodo: 'efectivo')) {
    if (esPagoAnulado(p, anuladosCola)) continue;
    if (_esPagoCasa(p, casasPend)) continue;
    if (cubiertos.contains('pagos:${p['id']}')) continue;
    if (esPendiente(p['entregado'])) {
      mens.add(p);
    }
  }
  for (final d in await LocalDb.instance.allMirror('pagos_diarios')) {
    if (cubiertos.contains('pagos_diarios:${d['id']}')) continue;
    if (LocalDb.normalizarTelegramId(d['registrado_por']) == telegramId &&
        esPendiente(d['entregado']) &&
        esPagoDiarioEfectivo(d)) {
      diarios.add(d);
    }
  }
  // 1.39 G8-03: los servicios salen de _servicioVentasNetas()
  // (fuera reversos, originales reversados y Casa), no de la
  // lectura cruda por columnas: un servicio reversado seguía
  // listado como pendiente hasta que el pull lo retiraba.
  for (final v in await _servicioVentasNetas()) {
    final resp =
        LocalDb.normalizarTelegramId(v['responsable_efectivo_id']) ??
            LocalDb.normalizarTelegramId(v['registrado_por']);
    if (cubiertos.contains('servicio_ventas:${v['id']}')) continue;
    if (resp == telegramId &&
        (v['metodo'] as String?) == 'efectivo' &&
        LocalDb.intTol(v['casa']) != 1 &&
        esPendiente(v['entregado'])) {
      servicios.add(v);
    }
  }
  for (final v in await ventasSuplementosCup()) {
    if (cubiertos.contains('ventas_suplementos:${v['id']}')) continue;
    // 1.39 G8-03: una venta anulada/reversada no es pendiente
    // (overlay equivalente al neteo de servicios).
    // 1.39 (Hydrogen H2-02, confirmado en adjudicación): esta
    // era la ÚNICA lectora de pendiente sin los predicados
    // canónicos — el chequeo en línea solo veía `anulada` y
    // dejaba pasar la marca `anulado`, el estado 'anulada' y
    // TODAS las ventas por transferencia, que nunca son
    // «pendiente a entregar» (ese dinero va a la cuenta del
    // dueño): el desglose listaba cobros que su propio
    // encabezado (pendienteEntrega) ya excluía.
    if (esVentaSuplementoTransferencia(v)) continue;
    if (esVentaSuplementoAnulada(v)) continue;
    if (LocalDb.normalizarTelegramId(v['registrado_por']) !=
        telegramId) {
      continue;
    }
    if (esPendiente(v['entregado'])) {
      suplementos.add(v);
    }
  }
  mens.sort((a, b) => '${b['fecha']}'.compareTo('${a['fecha']}'));
  diarios.sort((a, b) => '${b['fecha']}'.compareTo('${a['fecha']}'));
  servicios.sort((a, b) => '${b['fecha']}'.compareTo('${a['fecha']}'));
  suplementos.sort(
      (a, b) => '${b['fecha']}'.compareTo('${a['fecha']}'));
  return (mens, diarios, servicios, suplementos);
}

/// Historial diario del entrenador: lista de días con lo cobrado,
/// desglose por método y detalle de operaciones. Del espejo local.
/// Cada día: {fecha, cobrado, efectivo, transferencia, ops}.
Future<List<Map<String, dynamic>>> historialTurno(int? telegramId,
    {int dias = 30}) async {
  if (telegramId == null) return [];
  final nombres = <int, String>{};
  for (final c in await LocalDb.instance.allMirror('clientes')) {
    // 1.36 H-C3 (136-1069, GF-108): id normalizado con
    // (num?)?.toInt() (un id texto/double tumbaba el cast).
    final id = LocalDb.normalizarTelegramId(c['id']);
    if (id != null) nombres[id] = '${c['nombre'] ?? ''}';
  }
  final porDia = <String, Map<String, dynamic>>{};
  // 1.49 S-A3 (A3b-04): las ops se guardan con el monto NUMÉRICO
  // y el fmtMonto se aplica SOLO a los días que salen (antes se
  // formateaba cada op histórica y el take(dias) final tiraba
  // casi todo ese texto). La forma devuelta no cambia.
  void suma(String fecha, double monto, String metodo,
      String etiqueta) {
    final e = porDia.putIfAbsent(fecha, () => {
          'fecha': fecha,
          'cobrado': 0.0,
          'efectivo': 0.0,
          'transferencia': 0.0,
          'ops': <({String etiqueta, double monto})>[],
        });
    e['cobrado'] = (e['cobrado'] as double) + monto;
    if (metodo == 'transferencia') {
      e['transferencia'] = (e['transferencia'] as double) + monto;
    } else {
      e['efectivo'] = (e['efectivo'] as double) + monto;
    }
    (e['ops'] as List<({String etiqueta, double monto})>)
        .add((etiqueta: etiqueta, monto: monto));
  }

  // 1.23 (2ª auditoría): un pago anulado no es cobro del turno.
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  // 1.39 G8-03 (nº11): Casa y cortesías/promos tampoco son
  // cobro del turno (conteoPagosDia, justo encima, ya los
  // excluía; este historial no). Solo mensualidades: las
  // VENTAS a Casa sí suman (rectificación de Jc 2026-11-23).
  final casasTurno = await LocalDb.instance.idsCuentasCasa();
  // v1.3.4 (B2): filtro por columna indexada telegram_user_id (v26).
  for (final p in await LocalDb.instance.pagosPorFiltro(telegramId: telegramId)) {
    if (esPagoAnulado(p, anuladosCola)) continue;
    if (_esPagoCasa(p, casasTurno)) continue;
    final metodoTurno = '${p['metodo'] ?? ''}';
    if (metodoTurno == 'cortesia' || metodoTurno == 'promo') {
      continue;
    }
    final dia = fechaNegocioHabana(p['fecha']);
    if (dia.isEmpty) continue;
    final cid = LocalDb.normalizarTelegramId(p['cliente_id']);
    final quien = nombres[cid] ?? 'Cliente $cid';
    final metodo = '${p['metodo'] ?? 'efectivo'}';
    suma(dia, (p['monto'] as num?)?.toDouble() ?? 0,
        metodo, '$quien · ${p['periodo'] ?? 'mensual'} ($metodo)');
  }
  for (final d in await LocalDb.instance.allMirror('pagos_diarios')) {
    if (LocalDb.normalizarTelegramId(d['registrado_por']) != telegramId) continue;
    final diaD = fechaNegocioHabana(d['fecha']);
    if (diaD.isEmpty) continue;
    suma(diaD, (d['total'] as num?)?.toDouble() ?? 0,
        // Argón Dinero #11: método real (un diario por
        // transferencia no engorda el efectivo del día).
        esPagoDiarioEfectivo(d) ? 'efectivo' : 'transferencia',
        'Diario ${d['turno'] ?? ''} x${d['cantidad'] ?? '?'}');
  }
  // Argón P3#2-turno (REAL): las ventas de Servicios del espejo también
  // entran al historial, agrupadas por su propio día (no solo hoy).
  for (final v in await _servicioVentasNetas()) {
    final resp = LocalDb.normalizarTelegramId(v['responsable_efectivo_id']) ??
        LocalDb.normalizarTelegramId(v['registrado_por']);
    if (resp != telegramId) continue;
    final diaV = fechaNegocioHabana(v['fecha']);
    if (diaV.isEmpty) continue;
    final metodo = '${v['metodo'] ?? 'efectivo'}';
    suma(diaV, _montoServicioVenta(v), metodo,
        'Servicio x${v['cantidad'] ?? '?'} ($metodo)');
  }
  // Yunque 4 (L7-1): las ventas de SUPLEMENTOS también entran —
  // miTurnoHoy las suma al «Cobrado hoy» y este desglose las
  // omitía (efectivo+transferencia ≠ cobrado hoy en cuanto
  // había una venta en el día). Gaveta por registrado_por, la
  // misma atribución de miTurnoHoy; el fiado sin saldar queda
  // fuera por el propio helper.
  // 1.50 (A3b-21): el método es el REAL de la fila
  // (esVentaSuplementoTransferencia), no 'efectivo' fijo.
  for (final v in await ventasSuplementosCupVivas()) {
    if (LocalDb.normalizarTelegramId(v['registrado_por']) !=
        telegramId) {
      continue;
    }
    final diaS = fechaNegocioHabana(v['fecha']);
    if (diaS.isEmpty) continue;
    suma(
        diaS,
        totalVentaCup(v),
        esVentaSuplementoTransferencia(v)
            ? 'transferencia'
            : 'efectivo',
        'Venta de suplemento');
  }
  final lista = porDia.values.toList()
    ..sort((a, b) => '${b['fecha']}'.compareTo('${a['fecha']}'));
  // A3b-04: materializar el texto de monto solo en los días
  // devueltos, con la misma forma de siempre.
  return [
    for (final d in lista.take(dias))
      {
        ...d,
        'ops': <Map<String, String>>[
          for (final o in d['ops'] as List<({String etiqueta, double monto})>)
            {'etiqueta': o.etiqueta, 'monto': fmtMonto(o.monto)},
        ],
      },
  ];
}

/// Última entrega confirmada por Jc: el pago con entregado=1 más reciente
/// del entrenador. {fecha, monto} o null si nunca hubo.
Future<Map<String, dynamic>?> ultimaEntregaConfirmada(
    int? telegramId) async {
  if (telegramId == null) return null;
  String? fecha;
  double monto = 0;
  // 1.39 G8-03 (nº11): una «entrega» es EFECTIVO entregado en
  // mano: fuera transferencias, anulados y Casa — antes la
  // fila más reciente mandaba aunque fuera una cortesía o
  // una transferencia, y la fecha/monto salían de ella.
  final anuladosEntrega =
      await LocalDb.instance.pagosAnuladosEnCola();
  final casasEntrega = await LocalDb.instance.idsCuentasCasa();
  // v1.3.4 (B2): filtro por columna indexada telegram_user_id (v26);
  // 'entregado' no tiene columna y sigue filtrándose en Dart.
  for (final p in await LocalDb.instance.pagosPorFiltro(telegramId: telegramId)) {
    if (esPendiente(p['entregado'])) continue;
    if ('${p['metodo'] ?? 'efectivo'}' != 'efectivo') continue;
    if (esPagoAnulado(p, anuladosEntrega)) continue;
    if (_esPagoCasa(p, casasEntrega)) continue;
    final f = p['fecha'] as String?;
    if (f != null && (fecha == null || f.compareTo(fecha) > 0)) {
      fecha = f;
      monto = (p['monto'] as num?)?.toDouble() ?? 0;
    }
  }
  for (final d in await LocalDb.instance.allMirror('pagos_diarios')) {
    if (LocalDb.normalizarTelegramId(d['registrado_por']) != telegramId) continue;
    if (esPendiente(d['entregado'])) continue;
    if (!esPagoDiarioEfectivo(d)) continue;
    final f = d['fecha'] as String?;
    if (f != null && (fecha == null || f.compareTo(fecha) > 0)) {
      fecha = f;
      monto = (d['total'] as num?)?.toDouble() ?? 0;
    }
  }
  if (fecha == null) return null;
  return {'fecha': fecha, 'monto': monto};
}

/// Saludo según la hora del día (mejora 1 del Home).
String saludoHora() {
  final h = ahoraHabana().hour;
  if (h >= 5 && h < 12) return 'Buenos días';
  if (h >= 12 && h < 18) return 'Buenas tardes';
  return 'Buenas noches';
}

/// Turno actual: Mañana (5-12), Tarde (12-18), Noche (resto).
/// Mejora 11 del Home.
String turnoActual() {
  final h = ahoraHabana().hour;
  if (h >= 5 && h < 12) return 'Mañana';
  if (h >= 12 && h < 18) return 'Tarde';
  return 'Noche';
}

String _isoDia(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// Total cobrado ayer (mensualidades + diarios). Mejora 7 del Home.
Future<double> cobradoAyer() async {
  // F1A-15 (1.48): ayer por aritmética de calendario ISO.
  final ayer = sumarDiasIso(_hoyIso(), -1);
  double total = 0;
  // Ronda 3-9 #7: servicios del día. Casa nunca suma (extensión
  // del #2: misma clase de bug que las 9 funciones ordenadas).
  final casas = await LocalDb.instance.idsCuentasCasa();
  // corr139-dinero nº20 (G10-08): lo anulado no es cobrado ayer
  // (sus hermanas ingresosHoy/resumenSemanal ya lo filtraban).
  final anuladosColaAyer =
      await LocalDb.instance.pagosAnuladosEnCola();
  // 1.50 (A3b-28): las cuentas de prueba tampoco son cobrado
  // de ayer (idsClientesDePrueba, como en pagosEntreFechas y
  // el resto de hermanas).
  final pruebaAyer = await idsClientesDePrueba();
  for (final p in await LocalDb.instance
      .mirrorPorFecha('pagos', 'fecha', ayer, ayer)) {
    if (_esPagoCasa(p, casas)) continue;
    if (esPagoAnulado(p, anuladosColaAyer)) continue;
    if (pruebaAyer.contains((p['cliente_id'] as num?)?.toInt())) {
      continue;
    }
    total += (p['monto'] as num?)?.toDouble() ?? 0;
  }
  for (final d in await LocalDb.instance
      .mirrorPorFecha('pagos_diarios', 'fecha', ayer, ayer)) {
    total += (d['total'] as num?)?.toDouble() ?? 0;
  }
  for (final v in await ventasSuplementosCup()) {
    if (esVentaSuplementoAnulada(v)) continue;
    if (fechaNegocioHabana(v['fecha']) == ayer) {
      total += totalVentaCup(v);
    }
  }
  for (final v in await _servicioVentasNetas()) {
    if (fechaNegocioHabana(v['fecha']) == ayer) {
      total += _montoServicioVenta(v);
    }
  }
  return total;
}

/// Antigüedad en días del cobro pendiente más viejo sin entregar.
/// Si telegramId es null, considera todos (vista del dueño).
/// Mejora 14 del Home.
Future<int?> antiguedadPendiente({int? telegramId}) async {
  DateTime? masVieja;
  void considera(String? fecha) {
    final diaNeg = fechaNegocioHabana(fecha);
    if (diaNeg.isEmpty) return;
    try {
      final f = DateTime.parse(diaNeg);
      if (masVieja == null || f.isBefore(masVieja!)) {
        masVieja = f;
      }
    } catch (_) {}
  }

  // (1.36 H-A2 136-1068) las MISMAS guardas del pendiente
  // canónico: sin ellas, la antigüedad la marcaba un cobro
  // anulado, de Casa, del dueño (CAMPO-15: nunca pendiente) o
  // ya liquidado/libro C1, y el Home avisaba de una deuda que
  // la pantalla de Pendiente no conoce.
  final anuladosColaA = await LocalDb.instance.pagosAnuladosEnCola();
  final casasA = await LocalDb.instance.idsCuentasCasa();
  final liquidadosCacheA = <int, Set<String>>{};
  final libroCacheA = <int, Set<String>>{};
  Future<bool> cubierto(int? tid, String clave) async {
    if (tid == null) return false;
    final liq = liquidadosCacheA[tid] ??= await idsLiquidados(tid);
    if (liq.contains(clave)) return true;
    final lib = libroCacheA[tid] ??= await idsCubiertosLibroC1(tid);
    return lib.contains(clave);
  }

  // v1.3.4 (B2): filtro por columnas indexadas (v26);
  // 'entregado' no tiene columna y sigue filtrándose en Dart.
  for (final p in await LocalDb.instance
      .pagosPorFiltro(metodo: 'efectivo', telegramId: telegramId)) {
    if (!esPendiente(p['entregado'])) continue;
    if (esPagoAnulado(p, anuladosColaA)) continue;
    if (_esPagoCasa(p, casasA)) continue;
    final tidP = LocalDb.normalizarTelegramId(
        p['telegram_user_id'] ?? p['registrado_por']);
    if (tidP != null && AuthService.esDelDueno(tidP)) continue;
    if (await cubierto(tidP, 'pagos:${p['id']}')) continue;
    considera(p['fecha'] as String?);
  }
  for (final d in await LocalDb.instance.allMirror('pagos_diarios')) {
    if (!esPendiente(d['entregado'])) continue;
    if (!esPagoDiarioEfectivo(d)) continue;
    final tidD = LocalDb.normalizarTelegramId(d['registrado_por']);
    if (telegramId != null && tidD != telegramId) {
      continue;
    }
    if (tidD != null && AuthService.esDelDueno(tidD)) continue;
    if (await cubierto(tidD, 'pagos_diarios:${d['id']}')) continue;
    considera(d['fecha'] as String?);
  }
  // F1A-09 (1.48): las otras dos categorías del pendiente canónico
  // (servicios y suplementos) también fijan la antigüedad — un
  // entrenador que solo retiene una venta de suplemento o servicio
  // no disparaba la alerta del Home.
  for (final v in await _servicioVentasNetas()) {
    if (!esPendiente(v['entregado'])) continue;
    if ('${v['metodo'] ?? 'efectivo'}' != 'efectivo') continue;
    final tidS = LocalDb.normalizarTelegramId(
            v['responsable_efectivo_id']) ??
        LocalDb.normalizarTelegramId(v['registrado_por']);
    if (telegramId != null && tidS != telegramId) continue;
    if (tidS != null && AuthService.esDelDueno(tidS)) continue;
    if (await cubierto(tidS, 'servicio_ventas:${v['id']}')) continue;
    considera(v['fecha'] as String?);
  }
  for (final v in await ventasSuplementosCupVivas()) {
    if (!esPendiente(v['entregado'])) continue;
    if (esVentaSuplementoTransferencia(v)) continue;
    final tidV = LocalDb.normalizarTelegramId(v['registrado_por']);
    if (telegramId != null && tidV != telegramId) continue;
    if (tidV != null && AuthService.esDelDueno(tidV)) continue;
    if (await cubierto(tidV, 'ventas_suplementos:${v['id']}')) {
      continue;
    }
    considera((v['creada_en'] ?? v['fecha']) as String?);
  }
  if (masVieja == null) return null;
  // F1A-15: diferencia entre FECHAS (UTC), no entre instantes
  // locales: cruzar un cambio de hora no mueve la antigüedad.
  final hoy = ahoraHabana();
  return DateTime.utc(hoy.year, hoy.month, hoy.day)
      .difference(DateTime.utc(
          masVieja!.year, masVieja!.month, masVieja!.day))
      .inDays;
}

/// Últimas entregas confirmadas (ops `confirmar_entrega` aplicadas),
/// ordenadas por fecha descendente. {fecha, entrenador}.
/// Mejora 12 del Home.
Future<List<Map<String, dynamic>>> entregasRecientes(
    {int limite = 3}) async {
  // A3b-03: el tipo se filtra en SQL (opsByEstadoYTipo); el
  // orden final y el take(limite) son los de siempre.
  final ops = await LocalDb.instance
      .opsByEstadoYTipo('aplicada', 'confirmar_entrega');
  final lista = <Map<String, dynamic>>[];
  for (final op in ops) {
    Map<String, dynamic> payload = {};
    try {
      payload = Map<String, dynamic>.from(
          jsonDecode('${op['payload'] ?? '{}'}') as Map);
    } catch (_) {}
    lista.add({
      'fecha': '${op['creada_ts'] ?? ''}',
      'trainer_id': payload['trainer_telegram_id'],
      // v1.2.1: nombre del entrenador (puede faltar en ops antiguas).
      'trainer_nombre': payload['trainer_nombre'],
    });
  }
  lista.sort((a, b) =>
      '${b['fecha']}'.compareTo('${a['fecha']}'));
  return lista.take(limite).toList();
}

/// Total entregado (confirmado) hoy por el dueño.
/// Usa `entregado_ts` (fecha real de confirmación que guarda el servidor),
/// no la fecha del pago. Incluye mensualidades y pagos diarios.
Future<double> entregadoHoy() async {
  final hoy = _isoDia(ahoraHabana());
  double total = 0;
  // 1.23 (auditoría extra #6): un pago anulado no suma como
  // entregado aunque conservara la marca de entrega.
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  // 1.39 (G-F-01): el filtro `entregado_ts` ya tiene columna
  // indexada (`entregado_dia`, v78, patrón v26): la lectura va
  // por ella (con el fallback de filas de columna NULL unido
  // en el propio lector) y el filtro fino en Dart conserva el
  // criterio exacto de siempre. pagos_diarios sigue en
  // escaneo completo a propósito: es la tabla vigilada de
  // G-F-05 (crece por días, no por clientes; sin columna de
  // entrega y sin cambio de esquema para ella).
  // (136-1068) Casa tampoco suma como entregado (extensión
  // de la guarda canónica; su monto es 0, pero la cifra no
  // debe depender de eso).
  final casasE = await LocalDb.instance.idsCuentasCasa();
  for (final p in await LocalDb.instance.pagosEntregadosEnDia(hoy)) {
    if (esPagoAnulado(p, anuladosCola)) continue;
    if (_esPagoCasa(p, casasE)) continue;
    if (_diaEntrega(p) == hoy) {
      total += (p['monto'] as num?)?.toDouble() ?? 0;
    }
  }
  for (final d in await LocalDb.instance.allMirror('pagos_diarios')) {
    if (_diaEntrega(d) == hoy) {
      total += (d['total'] as num?)?.toDouble() ?? 0;
    }
  }
  return total;
}

/// Día (ISO yyyy-MM-dd, hora local) en que se confirmó la entrega,
/// o '' si el pago sigue pendiente o no trae marca de entrega.
String _diaEntrega(Map<String, dynamic> p) {
  final ts = '${p['entregado_ts'] ?? ''}';
  if (ts.isEmpty) return '';
  try {
    // FIN-15 de Argón (1.20): el día de la entrega es el de
    // La Habana, no el de la zona del teléfono.
    final parseado = DateTime.parse(ts);
    return _isoDia(parseado.isUtc ? aHabana(parseado) : parseado);
  } catch (_) {
    return '';
  }
}

/// Resumen de la semana actual: cobrado total y clientes nuevos.
/// Mejora 16 del Home.
Future<Map<String, dynamic>> resumenSemanal() async {
  final hoy = ahoraHabana();
  // F1A-15: el lunes por aritmética de calendario ISO, sin
  // restar Duration de 24 h al wall-clock.
  final inicio = sumarDiasIso(_hoyIso(), -(hoy.weekday - 1));
  double cobrado = 0;
  // Ronda 3-9 #7: servicios de la semana. Casa nunca suma
  // (extensión del #2, misma clase de bug).
  final casas = await LocalDb.instance.idsCuentasCasa();
  // 1.23 (auditoría extra #6): lo anulado no es cobrado semanal.
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  // v1.3.4 (B2): filtro fecha >= inicio por columna indexada (v26).
  // El chequeo en Dart se conserva para las filas del fallback con
  // columna fecha NULL.
  for (final p in await LocalDb.instance.pagosPorFiltro(fechaDesde: inicio)) {
    if (_esPagoCasa(p, casas)) continue;
    if (esPagoAnulado(p, anuladosCola)) continue;
    if (fechaNegocioHabana(p['fecha']).compareTo(inicio) >= 0) {
      cobrado += (p['monto'] as num?)?.toDouble() ?? 0;
    }
  }
  for (final d in await LocalDb.instance.allMirror('pagos_diarios')) {
    if (fechaNegocioHabana(d['fecha']).compareTo(inicio) >= 0) {
      cobrado += (d['total'] as num?)?.toDouble() ?? 0;
    }
  }
  // corr139-dinero nº20 (G10-08): la semana también cobra
  // suplementos (el Panel sí los cuenta; sin este bucle las dos
  // cifras de «la semana» no cuadraban). ventasSuplementosCup
  // ya excluye el fiado sin saldar; aquí se excluye la anulada.
  for (final v in await ventasSuplementosCupVivas()) {
    if (esVentaSuplementoAnulada(v)) continue;
    if (fechaNegocioHabana(v['fecha']).compareTo(inicio) >= 0) {
      cobrado += totalVentaCup(v);
    }
  }
  for (final v in await _servicioVentasNetas()) {
    if (fechaNegocioHabana(v['fecha']).compareTo(inicio) >= 0) {
      cobrado += _montoServicioVenta(v);
    }
  }
  var nuevos = 0;
  for (final c in await LocalDb.instance.allMirror('clientes')) {
    if (esClienteEliminado(c)) continue; // v1.8.0: no es persona
    // 1.50 (A3b-28): un alta de prueba no es un cliente nuevo
    // (esClienteDePrueba, como en nuevosEsteMes).
    if (esClienteDePrueba(c)) continue;
    // 1.36 H-C3 (136-1065, GF-104): fuente canónica única
    // de alta (fechaAltaCliente), la misma de nuevosEsteMes.
    final f = fechaAltaCliente(c);
    if (f.isNotEmpty && f.compareTo(inicio) >= 0) {
      nuevos++;
    }
  }
  return {'cobrado': cobrado, 'nuevos': nuevos};
}

/// Última actividad por actor desde el feed de actividad.
/// {actor: DateTime}. Mejora 13 del Home.
Future<Map<String, DateTime>> ultimaActividadPorActor() async {
  final mapa = <String, DateTime>{};
  final raw = await LocalDb.instance.getMeta('sync_estado_actividad');
  if (raw == null || raw.isEmpty) return mapa;
  try {
    for (final a in jsonDecode(raw) as List) {
      final m = Map<String, dynamic>.from(a as Map);
      final actor = '${m['actor'] ?? ''}';
      final ts = '${m['ts'] ?? ''}';
      if (actor.isEmpty || ts.isEmpty) continue;
      try {
        final f = DateTime.parse(ts);
        final prev = mapa[actor];
        if (prev == null || f.isAfter(prev)) mapa[actor] = f;
      } catch (_) {}
    }
  } catch (_) {}
  return mapa;
}

/// Desglose del pendiente del entrenador cobrado hoy.
/// {mensualidades: total, diarios: total, n}. Mejora 20 del Home.
Future<Map<String, dynamic>> pendienteDetalleHoy(
    int? telegramId) async {
  final hoy = _isoDia(ahoraHabana());
  double mens = 0, diar = 0;
  var n = 0;
  // 1.23 (2ª auditoría): el detalle no puede sumar más que el
  // total canónico (pendienteEntrega): fuera pagos anulados.
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  // (M2-A A2) ni lo ya liquidado ni lo cubierto por el libro
  // C1: el detalle sumaba dinero ya entregado por el bot.
  // F1A-06 (1.48): en vista global (telegramId null) los conjuntos
  // se resuelven POR EL ENTRENADOR DE CADA ÍTEM (antes quedaban
  // vacíos y lo ya entregado hoy volvía a sumar en el desglose).
  final liqCacheHoy = <int, Set<String>>{};
  final libroCacheHoy = <int, Set<String>>{};
  Future<Set<String>> liquidadosDeHoy(int? tid) async {
    if (tid == null) return const <String>{};
    return liqCacheHoy[tid] ??= await idsLiquidados(tid);
  }

  Future<Set<String>> libroDeHoy(int? tid) async {
    if (tid == null) return const <String>{};
    return libroCacheHoy[tid] ??= await idsCubiertosLibroC1(tid);
  }
  // (136-1068) Casa y dueño fuera también aquí: en la vista
  // global (telegramId null) el desglose sumaba el efectivo
  // del dueño, que el pendiente canónico jamás cuenta
  // (CAMPO-15), y mensualidades de cuentas a la Casa.
  final casasHoy = await LocalDb.instance.idsCuentasCasa();
  for (final p in await LocalDb.instance
      .pagosPorDiaMetodo(hoy, 'efectivo', telegramId)) {
    if (!esPendiente(p['entregado'])) continue;
    if (esPagoAnulado(p, anuladosCola)) continue;
    if (_esPagoCasa(p, casasHoy)) continue;
    final tidH = LocalDb.normalizarTelegramId(
        p['telegram_user_id'] ?? p['registrado_por']);
    if (tidH != null && AuthService.esDelDueno(tidH)) continue;
    if ((await liquidadosDeHoy(tidH)).contains('pagos:${p['id']}')) {
      continue;
    }
    if ((await libroDeHoy(tidH)).contains('pagos:${p['id']}')) continue;
    mens += (p['monto'] as num?)?.toDouble() ?? 0;
    n++;
  }
  for (final d in await LocalDb.instance.allMirror('pagos_diarios')) {
    if (!esPendiente(d['entregado'])) continue;
    // (M2-A) un diario por transferencia no es efectivo por
    // entregar: este bucle lo sumaba como pendiente del día.
    if (!esPagoDiarioEfectivo(d)) continue;
    final tidDiarioPre = LocalDb.normalizarTelegramId(d['registrado_por']);
    final tidDiario = tidDiarioPre;
    // 1.49 S-A3 (A3b-06): los filtros baratos de la fila
    // (dueño, entrenador pedido y fecha) van ANTES de resolver
    // liquidados/libro de su entrenador: antes se resolvían
    // los conjuntos de entrenadores cuyas filas se descartaban
    // justo después. Mismos predicados, mismo resultado.
    // (136-1068) el diario del dueño tampoco es pendiente.
    if (tidDiario != null && AuthService.esDelDueno(tidDiario)) {
      continue;
    }
    if (telegramId != null && tidDiario != telegramId) {
      continue;
    }
    if (fechaNegocioHabana(d['fecha']) != hoy) {
      continue;
    }
    if ((await liquidadosDeHoy(tidDiarioPre))
        .contains('pagos_diarios:${d['id']}')) {
      continue;
    }
    if ((await libroDeHoy(tidDiarioPre))
        .contains('pagos_diarios:${d['id']}')) {
      continue;
    }
    diar += (d['total'] as num?)?.toDouble() ?? 0;
    n++;
  }
  return {'mensualidades': mens, 'diarios': diar, 'n': n};
}

/// Total cobrado por el entrenador en el mes calendario actual.
Future<double> cobradoMes(int? telegramId) async {
  if (telegramId == null) return 0;
  final n = ahoraHabana();
  final pref = '${n.year.toString().padLeft(4, '0')}-'
      '${n.month.toString().padLeft(2, '0')}';
  // Ajuste A1 (Argón delta 3-9): Casa nunca suma, tampoco aquí.
  final casas = await LocalDb.instance.idsCuentasCasa();
  // 1.23 (2ª auditoría): B-1 dejó el gemelo global con overlay
  // y este sin él: un pago anulado seguía sumando en la ficha
  // del entrenador mientras el Dashboard ya lo había bajado.
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  double t = 0;
  for (final p
      in await LocalDb.instance.pagosMesPorEntrenador(telegramId, pref)) {
    if (_esPagoCasa(p, casas)) continue;
    if (esPagoAnulado(p, anuladosCola)) continue;
    t += (p['monto'] as num?)?.toDouble() ?? 0;
  }
  for (final d in await LocalDb.instance.allMirror('pagos_diarios')) {
    if (LocalDb.normalizarTelegramId(d['registrado_por']) != telegramId) continue;
    if (fechaNegocioHabana(d['fecha']).startsWith(pref)) {
      t += (d['total'] as num?)?.toDouble() ?? 0;
    }
  }
  for (final v in await ventasSuplementosCupVivas()) {
    if (LocalDb.normalizarTelegramId(v['registrado_por']) != telegramId) continue;
    if (fechaNegocioHabana(v['fecha']).startsWith(pref)) {
      t += totalVentaCup(v);
    }
  }
  // Ronda 3-9 #7: servicios del mes del entrenador (la gaveta es
  // del responsable del efectivo, no del autor del registro).
  for (final v in await _servicioVentasNetas()) {
    final resp = LocalDb.normalizarTelegramId(v['responsable_efectivo_id']) ??
        LocalDb.normalizarTelegramId(v['registrado_por']);
    if (resp != telegramId) continue;
    if (fechaNegocioHabana(v['fecha']).startsWith(pref)) {
      t += _montoServicioVenta(v);
    }
  }
  return t;
}

/// Dashboard por rol (v1.2): ingresos de hoy de un entrenador.
/// Suma pagos/pagos_diarios/ventas CUP de hoy donde telegram_user_id
/// o registrado_por == telegramId. Sigue el patrón de cobradoMes.
Future<double> ingresosHoyPorEntrenador(int? telegramId) async {
  if (telegramId == null) return 0;
  final hoy = _hoyIso();
  // Ajuste A1 (Argón delta 3-9): Casa nunca suma, tampoco aquí.
  final casas = await LocalDb.instance.idsCuentasCasa();
  // 1.23 (auditoría extra #6): lo anulado no es ingreso.
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  double t = 0;
  for (final p in await LocalDb.instance
      .pagosPorDiaYEntrenador(hoy, telegramId)) {
    if (_esPagoCasa(p, casas)) continue;
    if (esPagoAnulado(p, anuladosCola)) continue;
    t += (p['monto'] as num?)?.toDouble() ?? 0;
  }
  for (final d in await LocalDb.instance.allMirror('pagos_diarios')) {
    if (LocalDb.normalizarTelegramId(d['registrado_por']) != telegramId) continue;
    if (fechaNegocioHabana(d['fecha']) == hoy) {
      t += (d['total'] as num?)?.toDouble() ?? 0;
    }
  }
  for (final v in await ventasSuplementosCupVivas()) {
    if (LocalDb.normalizarTelegramId(v['registrado_por']) != telegramId) continue;
    if (fechaNegocioHabana(v['fecha']) == hoy) {
      t += totalVentaCup(v);
    }
  }
  // Ronda 3-9 #7: servicios de hoy del entrenador.
  for (final v in await _servicioVentasNetas()) {
    final resp = LocalDb.normalizarTelegramId(v['responsable_efectivo_id']) ??
        LocalDb.normalizarTelegramId(v['registrado_por']);
    if (resp != telegramId) continue;
    if (fechaNegocioHabana(v['fecha']) == hoy) {
      t += _montoServicioVenta(v);
    }
  }
  return t;
}

/// Dashboard por rol (v1.2): ingresos últimos 7 días de un entrenador.
Future<double> ingresosSemanaPorEntrenador(int? telegramId) async {
  if (telegramId == null) return 0;
  // 1.50 (A3b-23): la ventana se calcula con aritmética de
  // calendario (sumarDiasIso sobre _hoyIso), como todas sus
  // hermanas — restar Duration(days: 6) al instante de pared
  // cruzaba mal el día DST de 23/25 h.
  final hoyIso = _hoyIso();
  final desdeIso = sumarDiasIso(hoyIso, -6);
  // Ajuste A1 (Argón delta 3-9): Casa nunca suma, tampoco aquí.
  final casas = await LocalDb.instance.idsCuentasCasa();
  // 1.23 (auditoría extra #6): lo anulado no es ingreso.
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  double t = 0;
  for (final p in await LocalDb.instance
      .pagosRangoPorEntrenador(telegramId, desdeIso, hoyIso)) {
    if (_esPagoCasa(p, casas)) continue;
    if (esPagoAnulado(p, anuladosCola)) continue;
    t += (p['monto'] as num?)?.toDouble() ?? 0;
  }
  for (final d in await LocalDb.instance.allMirror('pagos_diarios')) {
    if (LocalDb.normalizarTelegramId(d['registrado_por']) != telegramId) continue;
    final dia = fechaNegocioHabana(d['fecha']);
    if (dia.isNotEmpty) {
      if (dia.compareTo(desdeIso) >= 0 && dia.compareTo(hoyIso) <= 0) {
        t += (d['total'] as num?)?.toDouble() ?? 0;
      }
    }
  }
  for (final v in await ventasSuplementosCupVivas()) {
    if (LocalDb.normalizarTelegramId(v['registrado_por']) != telegramId) continue;
    final dia = fechaNegocioHabana(v['fecha']);
    if (dia.isNotEmpty) {
      if (dia.compareTo(desdeIso) >= 0 && dia.compareTo(hoyIso) <= 0) {
        t += totalVentaCup(v);
      }
    }
  }
  // Ronda 3-9 #7: servicios de la semana del entrenador.
  for (final v in await _servicioVentasNetas()) {
    final resp = LocalDb.normalizarTelegramId(v['responsable_efectivo_id']) ??
        LocalDb.normalizarTelegramId(v['registrado_por']);
    if (resp != telegramId) continue;
    final dia = fechaNegocioHabana(v['fecha']);
    if (dia.isNotEmpty) {
      if (dia.compareTo(desdeIso) >= 0 && dia.compareTo(hoyIso) <= 0) {
        t += _montoServicioVenta(v);
      }
    }
  }
  return t;
}

/// Dashboard por rol (v1.2): desglose por método del mes de un entrenador.
/// Claves: 'efectivo', 'transferencia', 'suplementos'.
Future<Map<String, double>> ingresosPorMetodoEntrenador(
    int? telegramId) async {
  if (telegramId == null) {
    return {
      'efectivo': 0,
      'transferencia': 0,
      'sin_metodo_valido': 0,
      'suplementos': 0,
      'servicios': 0
    };
  }
  final n = ahoraHabana();
  final pref = '${n.year.toString().padLeft(4, '0')}-'
      '${n.month.toString().padLeft(2, '0')}';
  // Ajuste A1 (Argón delta 3-9): Casa nunca suma, tampoco aquí.
  final casas = await LocalDb.instance.idsCuentasCasa();
  // 1.23 (2ª auditoría): overlay de anulados, como el global.
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  double suplementos = 0, servicios = 0;
  // A3b-22: desglose por método por el cajón canónico.
  final cajA = CajonesMetodoPago();
  double efectivo = 0, transferencia = 0;
  for (final p
      in await LocalDb.instance.pagosMesPorEntrenador(telegramId, pref)) {
    if (_esPagoCasa(p, casas)) continue;
    if (esPagoAnulado(p, anuladosCola)) continue;
    final m = (p['monto'] as num?)?.toDouble() ?? 0;
    cajA.sumar(p['metodo'], m);
  }
  efectivo = cajA.efectivo;
  transferencia = cajA.transferencia;
  for (final d in await LocalDb.instance.allMirror('pagos_diarios')) {
    if (LocalDb.normalizarTelegramId(d['registrado_por']) != telegramId) continue;
    if (fechaNegocioHabana(d['fecha']).startsWith(pref)) {
      // (M2-A A5) un diario por transferencia NO es efectivo:
      // este desglose lo sumaba entero a efectivo.
      if (esPagoDiarioEfectivo(d)) {
        efectivo += (d['total'] as num?)?.toDouble() ?? 0;
      } else {
        transferencia += (d['total'] as num?)?.toDouble() ?? 0;
      }
    }
  }
  for (final v in await ventasSuplementosCupVivas()) {
    if (LocalDb.normalizarTelegramId(v['registrado_por']) != telegramId) continue;
    if (fechaNegocioHabana(v['fecha']).startsWith(pref)) {
      suplementos += totalVentaCup(v);
    }
  }
  // Ronda 3-9 #7: servicios del mes del entrenador, en su propio
  // bucket como en el desglose global.
  for (final v in await _servicioVentasNetas()) {
    final resp = LocalDb.normalizarTelegramId(v['responsable_efectivo_id']) ??
        LocalDb.normalizarTelegramId(v['registrado_por']);
    if (resp != telegramId) continue;
    if (fechaNegocioHabana(v['fecha']).startsWith(pref)) {
      servicios += _montoServicioVenta(v);
    }
  }
  return {
    'efectivo': efectivo,
    'transferencia': transferencia,
    // A3b-22: cajón separado, visible y reconciliable.
    'sin_metodo_valido': cajA.sinMetodoValido,
    'suplementos': suplementos,
    'servicios': servicios
  };
}

/// Dashboard por rol (v1.2): desglose por tipo del mes de un entrenador.
/// Claves: 'mensual', 'diario', 'suplementos'.
Future<Map<String, double>> ingresosPorTipoEntrenador(
    int? telegramId) async {
  if (telegramId == null) {
    return {'mensual': 0, 'diario': 0, 'suplementos': 0, 'servicios': 0};
  }
  final n = ahoraHabana();
  final pref = '${n.year.toString().padLeft(4, '0')}-'
      '${n.month.toString().padLeft(2, '0')}';
  // Ajuste A1 (Argón delta 3-9): Casa nunca suma, tampoco aquí.
  final casas = await LocalDb.instance.idsCuentasCasa();
  // 1.23 (2ª auditoría): overlay de anulados, como el global.
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  double mensual = 0, diario = 0, suplementos = 0, servicios = 0;
  for (final p
      in await LocalDb.instance.pagosMesPorEntrenador(telegramId, pref)) {
    if (_esPagoCasa(p, casas)) continue;
    if (esPagoAnulado(p, anuladosCola)) continue;
    mensual += (p['monto'] as num?)?.toDouble() ?? 0;
  }
  for (final d in await LocalDb.instance.allMirror('pagos_diarios')) {
    if (LocalDb.normalizarTelegramId(d['registrado_por']) != telegramId) continue;
    if (fechaNegocioHabana(d['fecha']).startsWith(pref)) {
      diario += (d['total'] as num?)?.toDouble() ?? 0;
    }
  }
  for (final v in await ventasSuplementosCupVivas()) {
    if (LocalDb.normalizarTelegramId(v['registrado_por']) != telegramId) continue;
    if (fechaNegocioHabana(v['fecha']).startsWith(pref)) {
      suplementos += totalVentaCup(v);
    }
  }
  // Ronda 3-9 #7: servicios del mes del entrenador, en su propio
  // bucket como en el desglose global.
  for (final v in await _servicioVentasNetas()) {
    final resp = LocalDb.normalizarTelegramId(v['responsable_efectivo_id']) ??
        LocalDb.normalizarTelegramId(v['registrado_por']);
    if (resp != telegramId) continue;
    if (fechaNegocioHabana(v['fecha']).startsWith(pref)) {
      servicios += _montoServicioVenta(v);
    }
  }
  return {
    'mensual': mensual,
    'diario': diario,
    'suplementos': suplementos,
    'servicios': servicios
  };
}

/// Dashboard por rol (v1.2): mejor y peor día del mes de un entrenador.
/// Misma estructura que mejorPeorDia: {'mejor': {'dia', 'monto'},
/// 'peor': {'dia', 'monto'}}.
Future<Map<String, Map<String, dynamic>>> mejorPeorDiaEntrenador(
    int? telegramId) async {
  if (telegramId == null) return {};
  final n = ahoraHabana();
  final pref = '${n.year.toString().padLeft(4, '0')}-'
      '${n.month.toString().padLeft(2, '0')}';
  final porDia = <String, double>{};
  // Ajuste A1 (Argón delta 3-9): Casa nunca suma, tampoco aquí.
  final casas = await LocalDb.instance.idsCuentasCasa();
  // 1.23 (2ª auditoría): overlay de anulados, como el global.
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  for (final p
      in await LocalDb.instance.pagosMesPorEntrenador(telegramId, pref)) {
    if (_esPagoCasa(p, casas)) continue;
    if (esPagoAnulado(p, anuladosCola)) continue;
    final dia = fechaNegocioHabana(p['fecha']);
    if (dia.isNotEmpty) {
      porDia[dia] =
          (porDia[dia] ?? 0) + ((p['monto'] as num?)?.toDouble() ?? 0);
    }
  }
  for (final d in await LocalDb.instance.allMirror('pagos_diarios')) {
    if (LocalDb.normalizarTelegramId(d['registrado_por']) != telegramId) continue;
    final f = '${d['fecha'] ?? ''}';
    final dia = fechaNegocioHabana(f);
    if (dia.startsWith(pref)) {
      porDia[dia] =
          (porDia[dia] ?? 0) + ((d['total'] as num?)?.toDouble() ?? 0);
    }
  }
  for (final v in await ventasSuplementosCupVivas()) {
    if (LocalDb.normalizarTelegramId(v['registrado_por']) != telegramId) continue;
    final f = '${v['fecha'] ?? ''}';
    final dia = fechaNegocioHabana(f);
    if (dia.startsWith(pref)) {
      porDia[dia] = (porDia[dia] ?? 0) + totalVentaCup(v);
    }
  }
  // Ronda 3-9 #7: servicios del mes del entrenador en mejor/peor día.
  for (final v in await _servicioVentasNetas()) {
    final resp = LocalDb.normalizarTelegramId(v['responsable_efectivo_id']) ??
        LocalDb.normalizarTelegramId(v['registrado_por']);
    if (resp != telegramId) continue;
    final f = '${v['fecha'] ?? ''}';
    final dia = fechaNegocioHabana(f);
    if (dia.startsWith(pref)) {
      porDia[dia] = (porDia[dia] ?? 0) + _montoServicioVenta(v);
    }
  }
  if (porDia.isEmpty) return {};
  // 20×20 T2 · M07-08: un día que netea a CERO (ventas
  // y reversos que se cancelan) no es «mejor» ni «peor»
  // día de nada: se excluye de la elección; si todos
  // netean a cero, no hay mejor/peor que reportar.
  final diasConMovimiento =
      porDia.entries.where((e) => e.value != 0).toList();
  if (diasConMovimiento.isEmpty) return {};
  var mejor = diasConMovimiento.first;
  var peor = diasConMovimiento.first;
  for (final e in diasConMovimiento) {
    if (e.value > mejor.value) mejor = e;
    if (e.value < peor.value) peor = e;
  }
  return {
    'mejor': {'dia': mejor.key, 'monto': mejor.value},
    'peor': {'dia': peor.key, 'monto': peor.value},
  };
}

/// Pendiente a entregar agrupado por entrenador (vista del admin).
/// Lista de {id, nombre, total, n} ordenada por total desc.
/// Con `excluirTid` se omite a ese entrenador (el dueño no se lista
/// a sí mismo en "pendiente a recoger").
///
/// Detalle de cada movimiento pendiente de un entrenador (v1.0.16).
/// Lista de {tipo, ...} donde tipo es 'pago' o 'diario':
/// - pago: {pago_id, cliente_id, cliente_nombre, monto, fecha, periodo,
///          metodo, meses, dias, es_inscripcion}
/// - diario: {diario_id, fecha, turno, cantidad, total, nota}
Future<List<Map<String, dynamic>>> detallePendienteEntrenador(
    int tid) async {
  // CAMPO-15: el dueño no tiene detalle de pendiente.
  if (AuthService.esDelDueno(tid)) return [];
  final items = <Map<String, dynamic>>[];
  // Autoauditoría 1.22 #1: fuera los ítems ya cubiertos por
  // una liquidación/arqueo C1 (idsLiquidados, la misma fuente
  // de pendienteArqueo): su fila espejo sigue sin marcar
  // hasta que el servidor aplica, y la lista los mostraba
  // como pendientes cuando la cabecera canónica (T-01) ya
  // no los contaba — la lista sumaba MÁS que el total.
  final liquidados = await idsLiquidados(tid);
  // (M2-A A2) y fuera lo cubierto por el libro C1: el total lo
  // resta vía contribucionLibroC1 y esta lista lo seguía
  // mostrando como pendiente (la lista sumaba MÁS que el
  // total, como pasaba con los liquidados en la 1.22).
  final cubiertosLibro = await idsCubiertosLibroC1(tid);
  // Mapa cliente_id -> {nombre, fecha_inscripcion} (una sola pasada)
  final clientes = <int, Map<String, String>>{};
  for (final c in await LocalDb.instance.allMirror('clientes')) {
    final id = (c['id'] as num?)?.toInt();
    if (id == null) continue;
    clientes[id] = {
      'nombre': '${c['nombre'] ?? 'Cliente $id'}',
      'fecha_inscripcion': '${c['fecha_inscripcion'] ?? ''}',
    };
  }
  // 1.23 (2ª auditoría): el detalle no lista como pendiente lo
  // que el total (pendienteEntrega) ya excluye por anulado.
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  // F1A-04 (1.48): Casa fuera de pagos (el desglose canónico
  // detallePendiente ya la excluía; este detalle no).
  final casasDetalle = await LocalDb.instance.idsCuentasCasa();
  for (final p
      in await LocalDb.instance.pagosEfectivoPorEntrenador(tid)) {
    if (!esPendiente(p['entregado'])) continue;
    if (esPagoAnulado(p, anuladosCola)) continue;
    if (_esPagoCasa(p, casasDetalle)) continue;
    if (liquidados.contains('pagos:${p['id']}')) continue;
    if (cubiertosLibro.contains('pagos:${p['id']}')) continue;
    final cid = (p['cliente_id'] as num?)?.toInt() ?? 0;
    final cli = clientes[cid];
    final fecha = '${p['fecha'] ?? ''}';
    items.add({
      'tipo': 'pago',
      'pago_id': (p['id'] as num?)?.toInt(),
      'cliente_id': cid,
      'cliente_nombre': cli?['nombre'] ?? 'Cliente $cid',
      'monto': (p['monto'] as num?)?.toDouble() ?? 0,
      'fecha': fecha,
      'periodo': '${p['periodo'] ?? 'mensual'}',
      'metodo': '${p['metodo'] ?? 'efectivo'}',
      'meses': (p['meses'] as num?)?.toInt() ?? 1,
      'dias': (p['dias'] as num?)?.toInt() ?? 0,
      // inscripción si el pago coincide con la fecha de inscripción
      'es_inscripcion':
          cli != null && (cli['fecha_inscripcion'] ?? '').isNotEmpty && fecha.startsWith(cli['fecha_inscripcion']!),
    });
  }
  for (final d in await LocalDb.instance.allMirror('pagos_diarios')) {
    if (!esPendiente(d['entregado'])) continue;
    if (liquidados.contains('pagos_diarios:${d['id']}')) continue;
    if (cubiertosLibro.contains('pagos_diarios:${d['id']}')) continue;
    if (!esPagoDiarioEfectivo(d)) continue;
    if (LocalDb.normalizarTelegramId(d['registrado_por']) != tid) continue;
    items.add({
      'tipo': 'diario',
      'diario_id': (d['id'] as num?)?.toInt(),
      'fecha': '${d['fecha'] ?? ''}',
      'turno': '${d['turno'] ?? ''}',
      'cantidad': (d['cantidad'] as num?)?.toInt() ?? 0,
      'total': (d['total'] as num?)?.toDouble() ?? 0,
      'nota': '${d['nota'] ?? ''}',
    });
  }
  // v1.3.1 (UI2): ventas de suplementos pendientes del entrenador.
  // v61 (P1): precorte por la columna registrado_por; entregado,
  // liquidados y fiado siguen en Dart.
  for (final s in await LocalDb.instance
      .ventasSuplementosPorFiltro(registradoPor: tid)) {
    if (!esPendiente(s['entregado'])) continue;
    if (liquidados.contains('ventas_suplementos:${s['id']}')) {
      continue;
    }
    if (cubiertosLibro.contains('ventas_suplementos:${s['id']}')) {
      continue;
    }
    // Auditoría 1.21 B-05: un fiado sin saldar no es dinero por
    // entregar (misma regla que los totales en ventasSuplementosCup).
    if (_esFiadoSinSaldar(s)) continue;
    // corr139-dinero nº7/nº8 (G5-02/G10-01): el detalle sigue a
    // los totales — transferencia y anuladas fuera.
    if (esVentaSuplementoTransferencia(s)) continue;
    if (esVentaSuplementoAnulada(s)) continue;
    if (LocalDb.normalizarTelegramId(s['registrado_por']) != tid) continue;
    // (M2-A A9) moneda por el normalizador canónico.
    final moneda = LocalDb.monedaDe(s);
    items.add({
      'tipo': 'suplemento',
      'suplemento_id': (s['id'] as num?)?.toInt(),
      'fecha': '${s['creada_en'] ?? s['fecha'] ?? ''}',
      'suplemento_nombre': '${s['suplemento_nombre'] ?? ''}',
      'cantidad': (s['cantidad'] as num?)?.toInt() ?? 1,
      'total': moneda == 'USD' ? totalVentaUsd(s) : totalVentaCup(s),
      'moneda': moneda,
      'nota': '${s['nota'] ?? ''}',
    });
  }
  // post-1.8.0 (ítem 10): servicios en efectivo de SU gaveta — la
  // gaveta es del RESPONSABLE del efectivo (ítem 8), no de quien
  // registró; sin la columna se cae a registrado_por. Los reversos
  // traen cantidad negativa y netean en el total.
  // v61 (P1): por columnas (responsable + método); el chequeo
  // '${s['metodo']}' se queda como residual exacto.
  for (final s in await LocalDb.instance.servicioVentasPorFiltro(
      responsableId: tid, metodo: 'efectivo')) {
    if (!esPendiente(s['entregado'])) continue;
    if (liquidados.contains('servicio_ventas:${s['id']}')) continue;
    if (cubiertosLibro.contains('servicio_ventas:${s['id']}')) continue;
    if ('${s['metodo']}' != 'efectivo') continue;
    if ((LocalDb.intTol(s['casa']) ?? 0) == 1) continue;
    final resp =
        LocalDb.normalizarTelegramId(s['responsable_efectivo_id']) ??
            LocalDb.normalizarTelegramId(s['registrado_por']);
    if (resp != tid) continue;
    items.add({
      'tipo': 'servicio',
      'servicio_id': (s['id'] as num?)?.toInt(),
      'fecha': '${s['fecha'] ?? ''}',
      'servicio_tipo': '${s['tipo'] ?? ''}',
      'cantidad': (s['cantidad'] as num?)?.toInt() ?? 1,
      'total': ((s['precio_unitario'] as num?)?.toDouble() ?? 0) *
          ((s['cantidad'] as num?)?.toDouble() ?? 0),
      'moneda': 'CUP',
      'cliente_nombre': '${s['cliente_nombre'] ?? ''}',
      'nota': '',
    });
  }
  items.sort((a, b) =>
      '${b['fecha']}'.compareTo('${a['fecha']}'));
  return items;
}

/// v1.3.0 (Pendiente v2): lista PLANA de pagos individuales pendientes.
/// Para agrupar en Dart con procesarPendientes().
Future<List<Map<String, dynamic>>> pagosPendientesDetalle(
    {int? excluirTid}) async {
  final lista = <Map<String, dynamic>>[];
  // CAMPO-15: el dueño queda fuera SIEMPRE, además del
  // excluirTid del llamador — su efectivo no es pendiente
  // a entregar y sus filas no se listan para liquidar.
  bool excluido(int tid) =>
      tid == excluirTid || AuthService.esDelDueno(tid);
  // 1.23 S2-2: las mismas guardas de liquidados que
  // detallePendienteEntrenador — tras un arqueo C1 offline, la
  // vista agrupada revivía cobros ya liquidados porque aquí
  // no se filtraba. Caché por entrenador: idsLiquidados
  // recorre liquidaciones_caja entera en cada llamada.
  final liquidadosCache = <int, Set<String>>{};
  Future<Set<String>> liquidadosDe(int tid) async =>
      liquidadosCache[tid] ??= await idsLiquidados(tid);
  // (M2-A A2) la misma exclusión para el libro C1, con su
  // caché: el total resta lo entregado por el bot y la lista
  // lo seguía ofreciendo como pendiente.
  final libroCache = <int, Set<String>>{};
  Future<Set<String>> libroDe(int tid) async =>
      libroCache[tid] ??= await idsCubiertosLibroC1(tid);
  // 1.23 S2-3: nombre por telegram_id desde usuarios_apk (la
  // misma fuente que el ranking FIN-13), para rotular cada
  // grupo por su RESPONSABLE del efectivo y no por quien
  // registró la venta.
  final nombresPorTid = <int, String>{};
  try {
    final rawApk = await LocalDb.instance.getMeta('usuarios_apk');
    if (rawApk != null && rawApk.isNotEmpty) {
      for (final u in jsonDecode(rawApk) as List) {
        final m = Map<String, dynamic>.from(u as Map);
        final t = LocalDb.normalizarTelegramId(m['telegram_id']);
        final nom = '${m['nombre'] ?? m['username'] ?? ''}';
        if (t != null && nom.isNotEmpty) nombresPorTid[t] = nom;
      }
    }
  } catch (_) {}

  // 1.23 (2ª auditoría): fuera anulados, como en el total —
  // S2-2 añadió aquí el filtro de liquidados y omitió este.
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  // F1A-04 (1.48): Casa fuera de pagos, como en el canónico.
  final casasPlano = await LocalDb.instance.idsCuentasCasa();
  for (final p
      in await LocalDb.instance.pagosEfectivoPorEntrenador(null)) {
    if (!esPendiente(p['entregado'])) continue;
    if (esPagoAnulado(p, anuladosCola)) continue;
    if (_esPagoCasa(p, casasPlano)) continue;
    final tid = LocalDb.normalizarTelegramId(p['telegram_user_id']);
    if (tid == null) continue;
    if (excluido(tid)) continue;
    if ((await liquidadosDe(tid)).contains('pagos:${p['id']}')) {
      continue;
    }
    if ((await libroDe(tid)).contains('pagos:${p['id']}')) {
      continue;
    }
    lista.add({
      'id': p['id'],
      'monto': (p['monto'] as num?)?.toDouble() ?? 0,
      // (M2-A A9) moneda normalizada para la partición de la UI.
      'moneda': LocalDb.monedaDe(p),
      'creada_en': p['creada_en'] ?? p['fecha'],
      'tipo': 'mensual',
      'descripcion': 'Mensualidad',
      // 1.50 (A3b-33): nombre CANÓNICO por tid (nombresPorTid,
      // como ya hacían los servicios) — el registrado_por
      // crudo dejaba que una fila vieja sobrescribiera el
      // nombre del grupo en procesarPendientes.
      'entrenador_nombre': nombresPorTid[tid] ??
          '${p['registrado_por'] ?? 'Entrenador $tid'}',
      'trainer_telegram_id': tid,
    });
  }
  for (final d in await LocalDb.instance.allMirror('pagos_diarios')) {
    if (!esPendiente(d['entregado'])) continue;
    if (!esPagoDiarioEfectivo(d)) continue;
    final tid = LocalDb.normalizarTelegramId(d['registrado_por']);
    if (tid == null) continue;
    if (excluido(tid)) continue;
    if ((await liquidadosDe(tid))
        .contains('pagos_diarios:${d['id']}')) {
      continue;
    }
    if ((await libroDe(tid)).contains('pagos_diarios:${d['id']}')) {
      continue;
    }
    lista.add({
      'id': d['id'],
      'monto': (d['total'] as num?)?.toDouble() ?? 0,
      'moneda': 'CUP',
      'creada_en': d['fecha'],
      'tipo': 'diario',
      'descripcion': 'Pago diario',
      // 1.50 (A3b-33): nombre canónico por tid, como arriba.
      'entrenador_nombre': nombresPorTid[tid] ??
          '${d['registrado_por_nombre'] ?? 'Entrenador $tid'}',
      'trainer_telegram_id': tid,
    });
  }
  // v1.3.1 (B1): ventas de suplementos pendientes de entrega.
  for (final s in await LocalDb.instance.allMirror('ventas_suplementos')) {
    if (!esPendiente(s['entregado'])) continue;
    if (_esFiadoSinSaldar(s)) continue; // B-05 (1.21): fiado ≠ entregable
    // corr139-dinero nº7/nº8 (G5-02/G10-01): como en los totales.
    if (esVentaSuplementoTransferencia(s)) continue;
    if (esVentaSuplementoAnulada(s)) continue;
    final tid = LocalDb.normalizarTelegramId(s['registrado_por']);
    if (tid == null) continue;
    if (excluido(tid)) continue;
    if ((await liquidadosDe(tid))
        .contains('ventas_suplementos:${s['id']}')) {
      continue;
    }
    if ((await libroDe(tid))
        .contains('ventas_suplementos:${s['id']}')) {
      continue;
    }
    // (M2-A A9) moneda por el normalizador canónico.
    final moneda = LocalDb.monedaDe(s);
    final monto = moneda == 'USD' ? totalVentaUsd(s) : totalVentaCup(s);
    lista.add({
      'id': s['id'],
      'monto': monto,
      'moneda': moneda,
      'creada_en': s['creada_en'] ?? s['fecha'],
      'tipo': 'suplemento',
      'descripcion': 'Venta suplemento: ${s['suplemento_nombre'] ?? ''}',
      // 1.50 (A3b-33): nombre canónico por tid, como arriba.
      'entrenador_nombre': nombresPorTid[tid] ??
          '${s['registrado_por_nombre'] ?? 'Entrenador $tid'}',
      'trainer_telegram_id': tid,
    });
  }
  // post-1.8.0 (ítem 10): servicios en efectivo pendientes, por
  // RESPONSABLE del efectivo (ítem 8) con fallback a registrado_por.
  // v61 (P1): precorte por la columna metodo (el entrenador varía
  // por fila: no hay un único responsable que empujar); el resto
  // de guardas sigue en Dart y la lista se ordena al final.
  for (final s in await LocalDb.instance
      .servicioVentasPorFiltro(metodo: 'efectivo')) {
    if (!esPendiente(s['entregado'])) continue;
    if ('${s['metodo']}' != 'efectivo') continue;
    if ((LocalDb.intTol(s['casa']) ?? 0) == 1) continue;
    final tid =
        LocalDb.normalizarTelegramId(s['responsable_efectivo_id']) ??
            LocalDb.normalizarTelegramId(s['registrado_por']);
    if (tid == null) continue;
    if (excluido(tid)) continue;
    if ((await liquidadosDe(tid))
        .contains('servicio_ventas:${s['id']}')) {
      continue;
    }
    if ((await libroDe(tid))
        .contains('servicio_ventas:${s['id']}')) {
      continue;
    }
    final cant = (s['cantidad'] as num?)?.toInt() ?? 1;
    // S2-3: el rótulo es el RESPONSABLE del efectivo (tid),
    // resuelto en usuarios_apk; el nombre de quien registró
    // solo vale cuando el registrador ES el responsable.
    final nombreResp = nombresPorTid[tid] ??
        (LocalDb.normalizarTelegramId(s['registrado_por']) == tid
            ? '${s['registrado_por_nombre'] ?? 'Entrenador $tid'}'
            : 'Entrenador $tid');
    lista.add({
      'id': s['id'],
      'monto': ((s['precio_unitario'] as num?)?.toDouble() ?? 0) * cant,
      'moneda': 'CUP',
      'creada_en': s['fecha'],
      'tipo': 'servicio',
      // 1.31 (Mejoras · nombres únicos): «Dosis», «Dosis con
      // agua», «Agua» también en el pendiente a entregar.
      'descripcion': switch ('${s['tipo']}') {
        'dosis_con_agua' => 'Dosis con agua',
        'agua_suelta' => 'Agua',
        _ => 'Dosis',
      },
      'entrenador_nombre': nombreResp,
      'trainer_telegram_id': tid,
    });
  }
  // Orden descendente por fecha.
  lista.sort((a, b) =>
      '${b['creada_en']}'.compareTo('${a['creada_en']}'));
  return lista;
}

/// v1.3.0 (Pendiente v2): confirma entrega por lista de IDs.
/// Gemini: IDs separados por tipo para evitar colisión.
/// Fix #14 (Sol): confirmar entrega actualiza los mirrors en BD
/// (no solo listas en memoria) en la misma transacción que encola la op.
/// Así el optimismo persiste al salir/volver a la pantalla.
/// 1.36 H-C3 (136-1072, GF-111): devuelve los ids EFECTIVAMENTE
/// marcados por categoría, para que la UI pueda decir qué se
/// confirmó (antes Future<void>: la pantalla no sabía el
/// resultado de su propia confirmación).
Future<Map<String, List<int>>> confirmarEntregaPorIds({
  required List<int> mensualIds,
  required List<int> diarioIds,
  List<int> suplementoIds = const [],
  List<int> servicioIds = const [],
  // Argón Dinero #2: adelantos de gaveta que esta entrega
  // salda (el servidor pone en_pendiente=0 y cierra la pareja
  // de reversos, como hace la liquidación).
  List<int> adelantoIds = const [],
  required String entrenadorNombre,
  int? trainerTelegramId,
  String? nota,
}) async {
  final db = LocalDb.instance;
  final d = await db.db;
  final opUuid = const Uuid().v4();
  // v1.3.4: timestamp canónico de La Habana (con offset -05:00), no UTC.
  final ahora = isoHabana(ahoraHabana());

  /// 1.49 (A3b-05): lectura por LOTES de filas espejo por
  /// id — antes revalidar (fuera de transacción), el filtro
  /// de suplementos y marcarEntregados hacían UNA query por
  /// id (el N+1 doble de esta función). Devuelve
  /// id → texto `data` de las filas EXISTENTES; quien llama
  /// recorre SU lista en el orden original y aplica el
  /// mismo predicado de siempre, así el conjunto elegido y
  /// el orden de `marcados` quedan idénticos. Lotes de 400
  /// ids para no chocar con el tope de variables de SQLite.
  Future<Map<int, String>> filasPorIds(
      DatabaseExecutor ex, String tabla, List<int> ids) async {
    final res = <int, String>{};
    for (var i = 0; i < ids.length; i += 400) {
      final fin = i + 400 > ids.length ? ids.length : i + 400;
      final lote = ids.sublist(i, fin);
      final marks = List.filled(lote.length, '?').join(',');
      final rows = await ex.query(tabla,
          columns: ['id', 'data'],
          where: 'id IN ($marks)',
          whereArgs: lote);
      for (final r in rows) {
        res[(r['id'] as num).toInt()] = r['data'] as String;
      }
    }
    return res;
  }

  /// Marca como entregado actualizando el JSON data (las tablas espejo
  /// solo tienen id, data, sync_seq — no hay columna 'entregado').
  final marcados = <String, List<int>>{};
  Future<void> marcarEntregados(
      Transaction txn, String tabla, List<int> ids) async {
    // A3b-05: una sola lectura por lotes; el recorrido y
    // las escrituras (una por fila, con su propio JSON) no
    // cambian.
    final filas = await filasPorIds(txn, tabla, ids);
    for (final id in ids) {
      final texto = filas[id];
      if (texto == null) continue;
      (marcados[tabla] ??= []).add(id);
      final data = Map<String, dynamic>.from(jsonDecode(texto));
      data['entregado'] = 1;
      data['entregado_ts'] = ahora;
      await txn.update(
        tabla,
        {'data': jsonEncode(data)},
        where: 'id = ?',
        whereArgs: [id],
      );
    }
  }

  // Autoauditoría 1.22 #1 (2026-11-03): las ventas de
  // suplementos que viajan se filtran por moneda AQUÍ, en la
  // función que encola (defensa en profundidad): la 1B lo puso
  // en idsPendientesEntrega y en la pantalla por día, pero
  // «Cobrar todo» remezcla los días CUP+USD y esta función
  // encolaba exactamente los ids recibidos — la op volvía a
  // rebotar ENTERA en el servidor (moneda='CUP') y ningún
  // ítem se confirmaba. Mismo criterio que idsPendientesEntrega:
  // sin moneda = legado CUP; el USD se liquida por liquidar_caja.
  var suplementoIdsCup = suplementoIds;
  // F1A-04 (1.48): revalidación con los predicados canónicos de
  // TODAS las categorías antes de marcar/encolar (antes solo los
  // suplementos se revalidaban, y sin transferencia): ids
  // duplicados, ya entregados, anulados, Casa o por transferencia
  // no se marcan ni viajan en la op.
  var mensualIdsVal = mensualIds.toSet().toList();
  var diarioIdsVal = diarioIds.toSet().toList();
  var servicioIdsVal = servicioIds.toSet().toList();
  final anuladosConf = await LocalDb.instance.pagosAnuladosEnCola();
  final casasConf = await LocalDb.instance.idsCuentasCasa();
  Future<List<int>> revalidar(DatabaseExecutor ex, String tabla,
      List<int> ids, bool Function(Map<String, dynamic>) ok) async {
    if (ids.isEmpty) return ids;
    // A3b-05: una sola lectura por lotes (filasPorIds); el
    // predicado se aplica recorriendo la lista original en
    // su orden, como cuando se leía fila a fila.
    final filas = await filasPorIds(ex, tabla, ids);
    final buenos = <int>[];
    for (final id in ids) {
      final texto = filas[id];
      if (texto == null) continue;
      try {
        final data = Map<String, dynamic>.from(jsonDecode(texto));
        if (ok(data)) buenos.add(id);
      } catch (_) {}
    }
    return buenos;
  }

  await d.transaction((txn) async {
    // 1.50 (A3b-18): la revalidación lee DENTRO de la
    // transacción que marca y encola (antes leía fuera con
    // `d`: ventana TOCTOU entre revalidar y commit, mientras
    // suplementos ya revalidaba dentro). Mismos predicados.
    mensualIdsVal = await revalidar(txn, 'pagos', mensualIdsVal, (data) =>
        esPendiente(data['entregado']) &&
        !esPagoAnulado(data, anuladosConf) &&
        !_esPagoCasa(data, casasConf) &&
        '${data['metodo'] ?? 'efectivo'}' == 'efectivo');
    diarioIdsVal = await revalidar(txn, 'pagos_diarios', diarioIdsVal,
        (data) =>
            esPendiente(data['entregado']) && esPagoDiarioEfectivo(data));
    servicioIdsVal = await revalidar(txn, 'servicio_ventas', servicioIdsVal,
        (data) =>
            esPendiente(data['entregado']) &&
            '${data['metodo'] ?? 'efectivo'}' == 'efectivo' &&
            // 1.50 (A3a-20): intTol — un casa bool/texto ya no
            // lanza TypeError y descarta servicios válidos.
            (LocalDb.intTol(data['casa']) ?? 0) != 1);
    if (suplementoIds.isNotEmpty) {
      final noCup = <int>{};
      // A3b-05: lectura por lotes; el recorrido sigue la
      // lista original en su orden con los mismos cortes.
      final filasSup =
          await filasPorIds(txn, 'ventas_suplementos', suplementoIds);
      for (final id in suplementoIds) {
        final texto = filasSup[id];
        if (texto == null) continue;
        try {
          final data = jsonDecode(texto) as Map<String, dynamic>;
          // (M2-A A9) moneda por el normalizador canónico.
          if (LocalDb.monedaDe(data) != 'CUP') {
            noCup.add(id);
          }
          // corr139-dinero nº8 (G10-01): revalidar la anulación
          // al confirmar — una venta anulada tras componer la
          // lista no se marca entregada ni viaja en la op.
          if (esVentaSuplementoAnulada(data)) {
            noCup.add(id);
          }
          // F1A-04: tampoco una venta por transferencia.
          if (esVentaSuplementoTransferencia(data)) {
            noCup.add(id);
          }
          // F1A-04: ni una ya entregada o fiada sin saldar.
          if (!esPendiente(data['entregado']) ||
              _esFiadoSinSaldar(data)) {
            noCup.add(id);
          }
        } catch (_) {}
      }
      if (noCup.isNotEmpty) {
        suplementoIdsCup = [
          for (final id in suplementoIds)
            if (!noCup.contains(id)) id,
        ];
      }
    }
    // 1. Marcar mirrors como entregados (optimismo persistente).
    await marcarEntregados(txn, 'pagos', mensualIdsVal);
    await marcarEntregados(txn, 'pagos_diarios', diarioIdsVal);
    await marcarEntregados(txn, 'ventas_suplementos', suplementoIdsCup);
    await marcarEntregados(txn, 'servicio_ventas', servicioIdsVal);
    // 1b. Los adelantos saldados salen del pendiente vivo también
    // en el espejo local (en_pendiente=0 en su JSON).
    // 1.50 (A3b-20, residuo de F1A-04): los adelantos se
    // DEDUPLICAN y se REVALIDAN como las demás categorías —
    // antes cerraban tal como llegaban del llamante (sin mirar
    // en_pendiente/método/gaveta ni el overlay de la cola) y
    // el payload viajaba con la lista cruda. La revalidación
    // es la de la selección (idsPendientesEntrega): vivo
    // (en_pendiente), no anulado en cola, y con el origen
    // EFECTIVO (corrección en cola manda) en caja_turno +
    // efectivo + gaveta de este entrenador.
    var adelantoIdsVal = adelantoIds.toSet().toList();
    final filasAdel =
        await filasPorIds(txn, 'adelantos', adelantoIdsVal);
    if (adelantoIdsVal.isNotEmpty) {
      final overlay = overlayAdelantosEnCola(
          await LocalDb.instance.pendingOpsLectura(txn: txn));
      bool adelantoCerrable(int id) {
        final texto = filasAdel[id];
        if (texto == null) return false;
        final Map<String, dynamic> data;
        try {
          data = Map<String, dynamic>.from(jsonDecode(texto));
        } catch (e) {
          // 1.50 (A3b-19): la fila de adelanto CORRUPTA se
          // salta y su pago queda pendiente — pero AVISANDO
          // de su identificador (AppLog.error): antes un
          // jsonDecode sin red en este bucle reventaba la
          // transacción entera y no se confirmaba NINGUNA
          // categoría; el resto se confirma sin ella.
          AppLog.error('negocio', 'adelanto_corrupto_omitido',
              d: 'adelanto id=$id: $e');
          return false;
        }
        if (!flagToleranteF1D(data['en_pendiente'])) return false;
        if (overlay.anuladosEnCola.contains(id)) return false;
        bool gavetaOk(Object? crudo) =>
            trainerTelegramId == null ||
            LocalDb.normalizarTelegramId(crudo) == trainerTelegramId;
        final corr = overlay.correcciones[id];
        if (corr != null) {
          return '${corr['nuevo_origen'] ?? ''}' == 'caja_turno' &&
              '${data['metodo'] ?? 'efectivo'}' == 'efectivo' &&
              gavetaOk(corr['descuenta_a'] ?? data['descuenta_a']);
        }
        return '${data['origen'] ?? 'caja_turno'}' == 'caja_turno' &&
            '${data['metodo'] ?? 'efectivo'}' == 'efectivo' &&
            gavetaOk(data['descuenta_a'] ??
                data['entrenador_telegram_id']);
      }

      adelantoIdsVal = [
        for (final id in adelantoIdsVal)
          if (adelantoCerrable(id)) id,
      ];
    }
    // A3b-05: lectura por lotes, mismo recorrido y escrituras.
    for (final id in adelantoIdsVal) {
      final texto = filasAdel[id];
      if (texto == null) continue;
      // A3b-19: decodificación con red también aquí — una
      // fila ilegible se salta con aviso, nunca revienta la
      // confirmación de las demás categorías.
      final Map<String, dynamic> data;
      try {
        data = Map<String, dynamic>.from(jsonDecode(texto));
      } catch (e) {
        AppLog.error('negocio', 'adelanto_corrupto_omitido',
            d: 'adelanto id=$id (cierre): $e');
        continue;
      }
      data['en_pendiente'] = 0;
      (marcados['adelantos'] ??= []).add(id);
      await txn.update(
        'adelantos',
        {'data': jsonEncode(data)},
        where: 'id = ?',
        whereArgs: [id],
      );
    }
    // 2. Encolar la op en la misma transacción.
    await txn.insert('ops_queue', {
      'op_uuid': opUuid,
      'tipo': 'confirmar_entrega',
      'payload': jsonEncode({
        'trainer_nombre': entrenadorNombre,
        // Argón B3: incluir trainer_telegram_id.
        if (trainerTelegramId != null)
          'trainer_telegram_id': trainerTelegramId,
        if (nota != null && nota.isNotEmpty) 'nota': nota,
        'pago_ids': mensualIdsVal,
        'pago_diario_ids': diarioIdsVal,
        'suplemento_ids': suplementoIdsCup,
        // Ítem 10 (Argón): la confirmación va SIEMPRE por lista de
        // ids explícita — también «confirmar todo»: la pantalla
        // empaqueta los ids que está mostrando, nunca una orden
        // ciega por categoría o por entrenador.
        'servicio_ids': servicioIdsVal,
        // Argón Dinero #2: el servidor cierra estos adelantos.
        // 1.50 (A3b-20): viaja la lista REVALIDADA, no la cruda.
        if (adelantoIdsVal.isNotEmpty) 'adelanto_ids': adelantoIdsVal,
      }),
      'estado': 'pendiente',
      'creada_ts': ahora,
      'user_id': AuthService().userId,
      'telegram_id': AuthService().telegramId,
    });
  });
  return marcados;
}

/// Pendiente de entregar por entrenador (vista del dueño).
///
/// Devuelve filas {id, nombre, total (CUP), total_usd, n} ordenadas
/// por CUP descendente (desempate: USD descendente). `n` cuenta
/// TODOS los movimientos pendientes, incluidos los de USD.
///
/// Fuentes: SOLO el espejo (lo ya sincronizado). La vista del
/// entrenador (pendienteEntrega/pendienteEntregaUsd) suma además SU
/// cola local sin sincronizar, que en el teléfono del dueño no
/// existe; sobre lo sincronizado ambas vistas coinciden exactamente
/// (misma regla: esPendiente + normalizarTelegramId + totalVenta*).
/// El USD faltaba aquí hasta 2026-10-21 (panel): el dueño no veía
/// los dólares pendientes de cada entrenador, solo el total global.
Future<List<Map<String, dynamic>>> pendientePorEntrenador(
    {int? excluirTid}) async {
  // CAMPO-15: el dueño queda fuera SIEMPRE, además del
  // excluirTid del llamador — nunca es una fila de
  // «pendiente a recoger» (no se recoge a sí mismo).
  bool excluido(int tid) =>
      tid == excluirTid || AuthService.esDelDueno(tid);
  final mapa = <int, Map<String, dynamic>>{};
  Map<String, dynamic> entrada(int id, String nombre) =>
      mapa.putIfAbsent(id, () => {
            'id': id,
            'nombre': nombre,
            'total': 0.0,
            'total_usd': 0.0,
            'n': 0,
          });
  // Yunque 1.36 (C5-01): la entrada nace con el nombre
  // de la PRIMERA fila que suma; si ese nombre era un
  // respaldo débil (el genérico «Entrenador <tid>» o el
  // tid crudo) y una fila posterior del mismo entrenador
  // trae el nombre real, la entrada lo adopta: la cadena
  // de nombrePend es «la mejor disponible», no «la
  // primera disponible». Un nombre real guardado nunca
  // se degrada.
  bool esNombreDebil(String n, int id) =>
      n.isEmpty || n == 'Entrenador $id' || int.tryParse(n) != null;
  void mejoraNombre(Map<String, dynamic> e, int id, String nombre) {
    if (esNombreDebil('${e['nombre']}', id) &&
        !esNombreDebil(nombre, id)) {
      e['nombre'] = nombre;
    }
  }

  void suma(int id, String nombre, double monto) {
    final e = entrada(id, nombre);
    mejoraNombre(e, id, nombre);
    e['total'] = (e['total'] as double) + monto;
    e['n'] = (e['n'] as int) + 1;
  }

  void sumaUsd(int id, String nombre, double monto) {
    final e = entrada(id, nombre);
    mejoraNombre(e, id, nombre);
    e['total_usd'] = (e['total_usd'] as double) + monto;
    e['n'] = (e['n'] as int) + 1;
  }

  // F1A-06 (1.48): un ítem cubierto por el libro C1 suma su importe
  // (que al final se resta vía contribucionLibroC1, como siempre)
  // pero NO cuenta en `n` ni fija la fecha más vieja: el conteo y
  // los «días sin entregar» no se inflan con dinero ya entregado.
  void sumaSoloImporte(int id, String nombre, double monto,
      {bool usd = false}) {
    final e = entrada(id, nombre);
    mejoraNombre(e, id, nombre);
    if (usd) {
      e['total_usd'] = (e['total_usd'] as double) + monto;
    } else {
      e['total'] = (e['total'] as double) + monto;
    }
  }

  final libroPorTidP = <int, Set<String>>{};
  Future<Set<String>> libroDeP(int tid) async {
    var st = libroPorTidP[tid];
    if (st == null) {
      st = await idsCubiertosLibroC1(tid);
      libroPorTidP[tid] = st;
    }
    return st;
  }

  // 1.36 H-C3 (136-1070, GF-109): MISMA resolución de nombre
  // que el detalle (pagosPendientesDetalle): directorio
  // usuarios_apk por tid primero; el nombre de la fila solo
  // como respaldo y nunca el id crudo como «nombre» de las
  // mensualidades (antes salía «123456»).
  final nombresPorTid = <int, String>{};
  try {
    final rawApk = await LocalDb.instance.getMeta('usuarios_apk');
    if (rawApk != null && rawApk.isNotEmpty) {
      for (final u in jsonDecode(rawApk) as List) {
        final m = Map<String, dynamic>.from(u as Map);
        final t = LocalDb.normalizarTelegramId(m['telegram_id']);
        final nom = '${m['nombre'] ?? m['username'] ?? ''}';
        if (t != null && nom.isNotEmpty) nombresPorTid[t] = nom;
      }
    }
  } catch (_) {}
  String nombrePend(int tid, Map<String, dynamic> fila) =>
      nombresPorTid[tid] ??
      (('${fila['registrado_por_nombre'] ?? ''}'.isNotEmpty)
          ? '${fila['registrado_por_nombre']}'
          // Integración 1.36: la cadena canónica de
          // nombreEntrenadorDeFila (entrenador_identidad)
          // respalda con registrado_por antes de caer al
          // genérico — H-C3 lo saltaba y el resumen decía
          // «Entrenador <tid>» donde el detalle decía el
          // nombre (contrato de campo 1.35).
          : (('${fila['registrado_por'] ?? ''}'.isNotEmpty)
              ? '${fila['registrado_por']}'
              : 'Entrenador $tid'));

  // (M2-BC B3) fecha (día de calendario) del ítem pendiente
  // más viejo por entrenador: la alerta de pendiente
  // acumulado del Panel («lleva N días sin entregar») la
  // necesita. Se alimenta en los mismos bucles que suman.
  final masViejaPorTid = <int, DateTime>{};
  void registraFecha(int tid, Object? cruda) {
    // Corrección A2-D6 (auditorías 1.28): la fecha pasa
    // por las puertas estrictas de la casa — tryParse a
    // secas normalizaba las imposibles ('2026-02-31' →
    // 3 de marzo) y el «lleva N días» del Panel se
    // desviaba; fechaNegocioHabana devuelve '' ante una
    // fecha inventada y fechaIsoEstricta entrega el día
    // UTC.
    final dia = fechaIsoEstricta(fechaNegocioHabana(cruda));
    if (dia == null) return;
    final prev = masViejaPorTid[tid];
    if (prev == null || dia.isBefore(prev)) masViejaPorTid[tid] = dia;
  }

  // 1.15 (Panel A1): excluir lo ya liquidado (misma regla que
  // pendienteArqueo): un ítem en otra liquidación no vuelve a contar.
  // Caché por entrenador para no repetir la consulta por ítem.
  final cubiertosPorTid = <int, Set<String>>{};
  Future<Set<String>> cubiertosDe(int tid) async {
    var s = cubiertosPorTid[tid];
    if (s == null) {
      s = await idsLiquidados(tid);
      cubiertosPorTid[tid] = s;
    }
    return s;
  }

  // 1.23 (2ª auditoría): la vista agrupada tampoco suma un
  // pago con anulación viva (su total debe coincidir con el
  // de la vista del entrenador sobre lo mismo).
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  // F1A-04 (1.48): Casa fuera de pagos, como en el canónico.
  final casasPorEntrenador = await LocalDb.instance.idsCuentasCasa();
  for (final p
      in await LocalDb.instance.pagosEfectivoPorEntrenador(null)) {
    if (!esPendiente(p['entregado'])) continue;
    if (esPagoAnulado(p, anuladosCola)) continue;
    if (_esPagoCasa(p, casasPorEntrenador)) continue;
    final tid = LocalDb.normalizarTelegramId(p['telegram_user_id']);
    if (tid == null) continue;
    if (excluido(tid)) continue;
    if ((await cubiertosDe(tid)).contains('pagos:${p['id']}')) continue;
    final montoP = (p['monto'] as num?)?.toDouble() ?? 0;
    if ((await libroDeP(tid)).contains('pagos:${p['id']}')) {
      sumaSoloImporte(tid, nombrePend(tid, p), montoP);
      continue;
    }
    registraFecha(tid, p['fecha']);
    suma(tid, nombrePend(tid, p), montoP);
  }
  for (final d in await LocalDb.instance.allMirror('pagos_diarios')) {
    if (!esPendiente(d['entregado'])) continue;
    // Solo efectivo (sin método = efectivo legacy); una transferencia
    // no entra al pendiente de entrega.
    if (!esPagoDiarioEfectivo(d)) continue;
    final tid = LocalDb.normalizarTelegramId(d['registrado_por']);
    if (tid == null) continue;
    if (excluido(tid)) continue;
    if ((await cubiertosDe(tid)).contains('pagos_diarios:${d['id']}')) {
      continue;
    }
    final montoD = (d['total'] as num?)?.toDouble() ?? 0;
    if ((await libroDeP(tid)).contains('pagos_diarios:${d['id']}')) {
      sumaSoloImporte(tid, nombrePend(tid, d), montoD);
      continue;
    }
    registraFecha(tid, d['fecha']);
    suma(tid, nombrePend(tid, d), montoD);
  }
  // Gemini: incluir ventas de suplementos en CUP pendientes.
  for (final v in await ventasSuplementosCup()) {
    if (!esPendiente(v['entregado'])) continue;
    // corr139-dinero nº7/nº8 (G5-02/G10-01): el pendiente a
    // recoger solo suma efectivo y ventas vivas.
    if (esVentaSuplementoTransferencia(v)) continue;
    if (esVentaSuplementoAnulada(v)) continue;
    final tid = LocalDb.normalizarTelegramId(v['registrado_por']);
    if (tid == null) continue;
    if (excluido(tid)) continue;
    if ((await cubiertosDe(tid))
        .contains('ventas_suplementos:${v['id']}')) {
      continue;
    }
    if ((await libroDeP(tid)).contains('ventas_suplementos:${v['id']}')) {
      sumaSoloImporte(tid, nombrePend(tid, v), totalVentaCup(v));
      continue;
    }
    registraFecha(tid, v['creada_en']);
    suma(tid, nombrePend(tid, v),
        totalVentaCup(v));
  }
  // USD: misma regla que pendienteEntregaUsd sobre el espejo
  // (ventas USD pendientes del entrenador). Crea la entrada aunque
  // el entrenador no tenga nada en CUP.
  for (final v in await ventasSuplementosUsd()) {
    if (!esPendiente(v['entregado'])) continue;
    if (esVentaSuplementoTransferencia(v)) continue;
    if (esVentaSuplementoAnulada(v)) continue;
    final tid = LocalDb.normalizarTelegramId(v['registrado_por']);
    if (tid == null) continue;
    if (excluido(tid)) continue;
    if ((await cubiertosDe(tid))
        .contains('ventas_suplementos:${v['id']}')) {
      continue;
    }
    if ((await libroDeP(tid)).contains('ventas_suplementos:${v['id']}')) {
      sumaSoloImporte(tid, nombrePend(tid, v), totalVentaUsd(v),
          usd: true);
      continue;
    }
    registraFecha(tid, v['creada_en']);
    sumaUsd(tid, nombrePend(tid, v),
        totalVentaUsd(v));
  }
  // post-1.8.0 (ítem 10): servicios en efectivo pendientes, por
  // RESPONSABLE del efectivo (ítem 8) con fallback a registrado_por.
  // v61 (P1): precorte por la columna metodo; el entrenador varía
  // por fila y el resto de guardas sigue en Dart.
  for (final v in await LocalDb.instance
      .servicioVentasPorFiltro(metodo: 'efectivo')) {
    if (!esPendiente(v['entregado'])) continue;
    if ('${v['metodo']}' != 'efectivo') continue;
    if ((LocalDb.intTol(v['casa']) ?? 0) == 1) continue;
    final tid =
        LocalDb.normalizarTelegramId(v['responsable_efectivo_id']) ??
            LocalDb.normalizarTelegramId(v['registrado_por']);
    if (tid == null) continue;
    if (excluido(tid)) continue;
    if ((await cubiertosDe(tid)).contains('servicio_ventas:${v['id']}')) {
      continue;
    }
    final montoS = ((v['precio_unitario'] as num?)?.toDouble() ?? 0) *
        ((v['cantidad'] as num?)?.toDouble() ?? 0);
    if ((await libroDeP(tid)).contains('servicio_ventas:${v['id']}')) {
      sumaSoloImporte(tid, nombrePend(tid, v), montoS);
      continue;
    }
    registraFecha(tid, v['fecha']);
    suma(tid, nombrePend(tid, v), montoS);
  }
  // 1.15 (Panel A1): descuentos y arrastre (misma regla que
  // pendienteArqueo): adelantos en pendiente y libro C1 restan; el
  // saldo de arrastre de liquidaciones parciales suma. Sin nada
  // pendiente, la entrada desaparece (igual que en Arqueo).
  final arrastrePorTid = <int, ({double cup, double usd})>{};
  for (final l in await LocalDb.instance.allMirror('liquidaciones_caja')) {
    final tid = LocalDb.normalizarTelegramId(l['entrenador_telegram_id']);
    if (tid == null || (l['estado'] as String?) != 'parcial') continue;
    final a = (l['saldo_arrastre'] as num?)?.toDouble() ?? 0;
    final cur = arrastrePorTid.putIfAbsent(tid, () => (cup: 0.0, usd: 0.0));
    // (M2-A A9) moneda por el normalizador canónico.
    if (LocalDb.monedaDe(l) == 'USD') {
      arrastrePorTid[tid] = (cup: cur.cup, usd: cur.usd + a);
    } else {
      arrastrePorTid[tid] = (cup: cur.cup + a, usd: cur.usd);
    }
  }
  // Panel Terra #3: el arrastre solo también crea entrada. Sin
  // esto, un entrenador con todos sus ítems cubiertos por una
  // liquidación parcial y solo arrastre desaparecía del panel.
  for (final entry in arrastrePorTid.entries) {
    if (entry.value.cup == 0 && entry.value.usd == 0) continue;
    // CAMPO-15: ni por arrastre entra el dueño al mapa.
    if (excluido(entry.key)) continue;
    entrada(entry.key, 'Entrenador ${entry.key}');
  }
  for (final e in mapa.values) {
    final tid = e['id'] as int;
    // (M2-A A11) el libro reutiliza los ids liquidados ya
    // decodificados por la caché de esta misma función.
    e['total'] = (e['total'] as double) -
        await adelantosEnPendiente(tid) -
        await contribucionLibroC1(tid,
            liquidadosPre: await cubiertosDe(tid)) +
        (arrastrePorTid[tid]?.cup ?? 0);
    // ARGON-USD-APP 3.3: el total USD resta SU libro,
    // igual que el total resta el suyo — sin la resta, el
    // agrupado (y pendienteRecogerUsd, que lo suma)
    // enseñaba el pendiente USD inflado tras cualquier
    // recogida USD, divergiendo de pendienteEntregaUsd.
    e['total_usd'] = (e['total_usd'] as double) -
        await contribucionLibroC1(tid,
            moneda: 'USD', liquidadosPre: await cubiertosDe(tid)) +
        (arrastrePorTid[tid]?.usd ?? 0);
  }
  // Panel Terra #4: solo ceros EXACTOS se eliminan. Con <= 0, un
  // saldo negativo (adelanto mayor que cobros) quedaba oculto y es
  // información financiera que el dueño debe ver.
  mapa.removeWhere((_, e) =>
      (e['total'] as double) == 0 && (e['total_usd'] as double) == 0);
  // (M2-BC B3) antigüedad del pendiente por entrenador: días
  // de calendario desde su ítem más viejo hasta hoy (Habana).
  // Sin ítems con fecha (solo arrastre), queda 0: el arrastre
  // no trae fecha de pago en esta foto.
  final hoyA = ahoraHabana();
  final hoyUtc = DateTime.utc(hoyA.year, hoyA.month, hoyA.day);
  for (final e in mapa.values) {
    final mv = masViejaPorTid[e['id']];
    e['dias_pendiente'] =
        mv == null ? 0 : hoyUtc.difference(mv).inDays;
    e['fecha_mas_vieja'] = mv?.toIso8601String().substring(0, 10);
  }
  final l = mapa.values.toList()
    ..sort((a, b) {
      final c = (b['total'] as double).compareTo(a['total'] as double);
      if (c != 0) return c;
      return (b['total_usd'] as double)
          .compareTo(a['total_usd'] as double);
    });
  return l;
}

/// Dashboard 1.19 (veredicto Argón Gmail_2-14, H1–H6 + Q1–Q6).
/// Agregados del bloque «Hoy hay que…» y del balance: viven en
/// negocio.dart para que la UI no escanee espejos (H2/Q6).
///
/// Corrección a Q6: Argón pedía derivar «vencen hoy» de LA MISMA
/// llamada `porVencer(dias: 3)`, pero eso es imposible por
/// contrato: `porVencer` EXCLUYE a los que vencen hoy
/// (`ph.compareTo(hoy) > 0`, v1.3.7 — tienen su propio segmento
/// en Listas y en la bandeja de avisos). Cambiarlo rompería esas
/// dos poblaciones. En vez de una segunda consulta,
/// `vencimientosResumen` hace UNA sola lectura de activos y
/// particiona ambos grupos con las mismas reglas.

/// Dashboard 1.19 (H2 Argón), antes `_detalleDia` en la UI: el
/// detalle de ingresos de un día, con las mismas reglas de neteo
/// que la UI tenía (reversos de servicio fuera, originales
/// reversados fuera, Casa fuera). Los diarios y las ventas de
/// servicio se filtran EN SQL con `mirrorPorFecha` (el espejo de
/// servicio_ventas tiene índice de expresión sobre fecha, v51);
/// los pagos usan la columna indexada `fecha` (v1.3.4).
Future<
    ({
      double efectivo,
      double transferencia,
      double diario,
      double suplementos,
      double servicios,
      double sinMetodoValido,
      double total,
      int movimientos,
    })> resumenIngresosDia(String fechaIso) async {
  double diario = 0;
  double suplementos = 0, servicios = 0;
  // A3b-22: cajón canónico por método de los pagos.
  final cajB = CajonesMetodoPago();
  int n = 0;
  // 1.23 (2ª auditoría): un pago anulado no suma ni cuenta
  // como movimiento del día (misma regla que AT-12 aplicó a
  // cortesía/promo en este mismo bucle).
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  // Corrección A1-D3 (auditoría 1 de la 1.28): los pagos de
  // Cuentas a la Casa quedan FUERA, como en la foto de las
  // barras del gráfico (ingresosPorDia): sin esto, la burbuja
  // del día sumaba la Casa y su total no cuadraba con la
  // barra que el dueño acababa de tocar.
  final casas = await LocalDb.instance.idsCuentasCasa();
  for (final p in await LocalDb.instance.pagosDelDia(fechaIso)) {
    if (esPagoAnulado(p, anuladosCola)) continue;
    if (_esPagoCasa(p, casas)) continue;
    final m = (p['monto'] as num?)?.toDouble() ?? 0;
    cajB.sumar(p['metodo'], m);
    // 1.23 AT-12 (auditoría total de Argón): cortesía (regalo
    // de cumpleaños) y promo (mes gratis por compra) NO son
    // cobros — monto 0 — y no cuentan como «movimientos» del
    // día; el contador los inflaba. Misma regla que
    // conteoPagosDia (spec 1 de Argón, 1.3.3). El dinero no
    // cambia: esos pagos suman 0 en su bucket.
    final metodoP = '${p['metodo'] ?? ''}';
    if (metodoP != 'cortesia' && metodoP != 'promo') n++;
  }
  for (final d in await LocalDb.instance
      .mirrorPorFecha('pagos_diarios', 'fecha', fechaIso, fechaIso)) {
    diario += (d['total'] as num?)?.toDouble() ?? 0;
    n++;
  }
  for (final v in await ventasSuplementosCupVivas()) {
    if (fechaNegocioHabana(v['fecha']) == fechaIso) {
      suplementos += totalVentaCup(v);
      n++;
    }
  }
  final ventasServ = await LocalDb.instance
      .mirrorPorFecha('servicio_ventas', 'fecha', fechaIso, fechaIso);
  // G#10 (Hy4): el conjunto de revertidas es GLOBAL (todas
  // las filas del espejo), como en ingresosPorDia: el
  // reverso lleva la fecha de su creación, así que un
  // reverso de mañana debe excluir la venta de hoy; con el
  // conjunto solo del día, la venta revertida seguía
  // sumando en su día para siempre.
  final reversadasServ = <int>{
    for (final v in await LocalDb.instance.allMirror('servicio_ventas'))
      // 1.50 (A3b-29): intTol, como en _servicioVentasNetas.
      if (LocalDb.intTol(v['reverso_de']) != null)
        LocalDb.intTol(v['reverso_de'])!,
  };
  for (final v in ventasServ) {
    if (LocalDb.intTol(v['reverso_de']) != null) continue;
    final idServ = (v['id'] as num?)?.toInt();
    if (idServ != null && reversadasServ.contains(idServ)) continue;
    if (LocalDb.intTol(v['casa']) == 1) continue;
    servicios += ((v['precio_unitario'] as num?)?.toDouble() ?? 0) *
        ((v['cantidad'] as num?)?.toInt() ?? 0);
    n++;
  }
  return (
    efectivo: cajB.efectivo,
    transferencia: cajB.transferencia,
    // A3b-22: cajón separado — no suma a efectivo; SÍ
    // forma parte del total del día (es dinero cobrado
    // cuyo método no se conoce, reconciliable aparte).
    sinMetodoValido: cajB.sinMetodoValido,
    diario: diario,
    suplementos: suplementos,
    servicios: servicios,
    total: cajB.efectivo +
        cajB.transferencia +
        cajB.sinMetodoValido +
        diario +
        suplementos +
        servicios,
    movimientos: n,
  );
}

/// Dashboard 1.19 (Q6 Argón, corregida — ver nota de la sección):
/// por vencer (mañana..+`dias`, SIN hoy) y vencen hoy, en UNA sola
/// lectura de activos y con las mismas reglas de `porVencer` y
/// `vencenHoy` (Casa fuera de ambos; orden por pagado_hasta).
/// Yunque de cambios 1.31 (M1): la exclusión de la pausa
/// aprobada EN CURSO (YB-FLU-01) entra también aquí — los
/// conteos «por vencer» y «vencen hoy» del Dashboard salen de
/// esta partición y un pausado NO vence hoy ni está por vencer
/// para el panel del dueño, igual que en los predicados.
Future<
    ({
      List<Map<String, dynamic>> porVencer,
      List<Map<String, dynamic>> vencenHoy,
    })> vencimientosResumen({int dias = 3}) async {
  final hoy = _hoyIso();
  // 1.24 B2: límite por aritmética de fecha pura (sumarDiasIso).
  final limIso = sumarDiasIso(hoy, dias);
  final congelados = await _congeladosEnCurso();
  return partirVencimientos(
      filas: await _activos(),
      hoy: hoy,
      limIso: limIso,
      congelados: congelados);
}

/// Dashboard 1.19, PURO: la partición de `vencimientosResumen`.
/// Casa fuera de ambos grupos; en pausa aprobada en curso
/// ([congelados]) fuera de ambos grupos; sin `pagado_hasta`
/// fuera; hoy exacto → vencenHoy; (hoy, limIso] → porVencer.
({
  List<Map<String, dynamic>> porVencer,
  List<Map<String, dynamic>> vencenHoy,
}) partirVencimientos({
  required List<Map<String, dynamic>> filas,
  required String hoy,
  required String limIso,
  Set<int> congelados = const {},
}) {
  final porVencer = <Map<String, dynamic>>[];
  final vencenHoy = <Map<String, dynamic>>[];
  for (final c in filas) {
    if (esCuentaCasa(c)) continue;
    // Yunque de cambios 1.31 (M1): el pausado no vence hoy
    // ni está por vencer en el Dashboard (YB-FLU-01).
    if (_enPausa(c, congelados)) continue;
    final ph = pagadoHastaTexto(c['pagado_hasta']);
    if (ph == null) continue;
    if (ph == hoy) {
      vencenHoy.add(c);
    } else if (ph.compareTo(hoy) > 0 && ph.compareTo(limIso) <= 0) {
      porVencer.add(c);
    }
  }
  porVencer.sort(
      (a, b) => '${a['pagado_hasta']}'.compareTo('${b['pagado_hasta']}'));
  vencenHoy.sort(compararPorNombre);
  return (porVencer: porVencer, vencenHoy: vencenHoy);
}

/// Dashboard 1.19 (Q6 Argón): cumpleañeros de hoy (conteo; la
/// lista con nombres la lee la pantalla del entrenador con su
/// propio filtro de protegidos).
Future<int> cumpleanosHoyCount() async =>
    (await cumpleanosProximos(dias: 0))
        .where((c) => (c['_dias_para'] as int?) == 0)
        // 1.38: las cuentas de prueba no cuentan como
        // cumpleañeros del día (decisión de Jc 2026-11-20).
        .where((c) => !esClienteDePrueba(c))
        .length;

/// Dashboard 1.19 (Q6 Argón): cuentas Casa entre los activos
/// (el espejo `clientes` filtrado por estado, no toda la tabla).
Future<int> cuentasCasaActivasCount() async =>
    (await _activos()).where(esCuentaCasa).length;

/// Dashboard 1.19 (Q6 Argón), PURO: ¿el suplemento del espejo
/// cuenta como «stock bajo» para el bloque de urgencias? Misma
/// regla que el chip de la tarjeta (suplementos.dart): inactivo
/// fuera; bajo = stock <= umbral_stock (3 por defecto). A
/// diferencia del chip, el AGOTADO (stock <= 0) también cuenta:
/// en el bloque de urgencias un agotado es lo más urgente.
bool esAlertaStockBajo(Map<String, dynamic> s) {
  final act = s['activo'];
  final inactivo =
      act == 0 || act == false || s['eliminado'] == 1 || s['eliminado'] == true;
  if (inactivo) return false;
  final stock = (s['stock'] as num?)?.toInt() ?? 0;
  final umbral = (s['umbral_stock'] as num?)?.toInt() ?? 3;
  return stock <= umbral;
}

/// Rediseño 1.20 (PURO): estado de stock de un suplemento del
/// espejo — UNA sola regla para la lista y el detalle (antes el
/// badge de la foto usaba un umbral fijo de 5 y el chip de la
/// tarjeta el `umbral_stock` del producto). `activo`/`eliminado`
/// tolerantes al espejo (bool/int/ausentes), misma lectura que
/// esAlertaStockBajo.
enum EstadoStockSuplemento { inactivo, agotado, bajo, disponible }

EstadoStockSuplemento estadoStockSuplemento(
    Map<String, dynamic> s) {
  final act = s['activo'];
  final inactivo = act == 0 ||
      act == false ||
      s['eliminado'] == 1 ||
      s['eliminado'] == true;
  if (inactivo) return EstadoStockSuplemento.inactivo;
  final stock = (s['stock'] as num?)?.toInt() ?? 0;
  if (stock <= 0) return EstadoStockSuplemento.agotado;
  final umbral = (s['umbral_stock'] as num?)?.toInt() ?? 3;
  if (stock <= umbral) return EstadoStockSuplemento.bajo;
  return EstadoStockSuplemento.disponible;
}

/// Texto del estado de stock (SIEMPRE con texto, no solo
/// color): «Inactivo» / «Sin stock» / «Stock bajo · N» /
/// «N disponibles».
String textoEstadoStock(Map<String, dynamic> s) {
  final stock = (s['stock'] as num?)?.toInt() ?? 0;
  return switch (estadoStockSuplemento(s)) {
    EstadoStockSuplemento.inactivo => 'Inactivo',
    EstadoStockSuplemento.agotado => 'Sin stock',
    EstadoStockSuplemento.bajo => 'Stock bajo · $stock',
    EstadoStockSuplemento.disponible =>
        stock == 1 ? '1 disponible' : '$stock disponibles',
  };
}

/// Rediseño 1.20 (PURO): texto de presentación del envase de
/// un suplemento del espejo: «300 g · 60 servicios». Parseo
/// tolerante (el espejo puede traer el número como num o como
/// texto). Los servicios SOLO se muestran si son un entero
/// positivo: redondear un fraccionario legado (1.5 → «2
/// servicios») fabricaría un dato que no existe (panel
/// 2026-10-21). '' si no hay nada que mostrar. Extraído del
/// detalle (v1.4.3) para compartirlo con las tarjetas.
String textoPresentacion(Map<String, dynamic> suplemento) {
  final pesoV = suplemento['peso_valor'] is num
      ? (suplemento['peso_valor'] as num).toDouble()
      : double.tryParse('${suplemento['peso_valor'] ?? ''}');
  final pesoU = '${suplemento['peso_unidad'] ?? ''}'.trim();
  final servD = suplemento['servicios_estandar'] is num
      ? (suplemento['servicios_estandar'] as num).toDouble()
      : double.tryParse('${suplemento['servicios_estandar'] ?? ''}');
  final serv = (servD != null &&
          servD > 0 &&
          servD == servD.roundToDouble())
      ? servD.toInt()
      : null;
  return [
    if (pesoV != null && pesoV > 0 && pesoU.isNotEmpty)
      '${pesoV == pesoV.roundToDouble() ? pesoV.toInt() : pesoV} $pesoU',
    if (serv != null && serv > 0)
      '$serv servicio${serv == 1 ? '' : 's'}',
  ].join(' · ');
}

/// Dashboard 1.19 (Q6 Argón): suplementos con stock bajo o
/// agotado (sin inactivos). Solo suplementos: el stock de pomos
/// de servicio ya tiene su medidor en S1 con su propio umbral.
Future<List<Map<String, dynamic>>> alertasStockBajo() async =>
    (await LocalDb.instance.allMirror('suplementos'))
        .where(esAlertaStockBajo)
        .toList();

/// 1.32 (Oleada 2, Fase 3 — Momento 4 del plano, 5º):
/// ¿este suplemento pide una decisión del dueño sobre
/// el catálogo? Stock crítico — la regla ÚNICA de
/// [esAlertaStockBajo], que ya incluye el agotado — o
/// precio sin fijar: ni `precio_oficial` ni el legado
/// `precio` traen un valor positivo (en el catálogo se
/// enseñaría $0, que jamás debe salir a un cliente).
/// Inactivos y eliminados fuera, como en toda alerta.
bool esAlertaCatalogo(Map<String, dynamic> s) {
  if (estadoStockSuplemento(s) == EstadoStockSuplemento.inactivo) {
    return false;
  }
  if (esAlertaStockBajo(s)) return true;
  // F1A-21 (1.48): precio_oficial 0 o ausente es «sin fijar» y
  // cae al legado positivo antes de declarar la alerta (el ??
  // elegía el 0 por no ser nulo y fabricaba la alerta).
  final oficial = (s['precio_oficial'] as num?)?.toDouble();
  final precio = (oficial != null && oficial > 0)
      ? oficial
      : (s['precio'] as num?)?.toDouble();
  return precio == null || precio <= 0;
}

/// Cuántas alertas de catálogo hay en una foto del
/// espejo de suplementos (Momento 4, 5º de Por
/// Decidir).
int conteoAlertasCatalogo(List<Map<String, dynamic>> suplementos) =>
    suplementos.where(esAlertaCatalogo).length;

/// Dashboard 1.19 (Q1 Argón): turnos de AYER que quedaron
/// abiertos (apertura sin cierre que le corresponda). Lectura
/// por fecha en SQL en ambos espejos; el cruce es el puro
/// `aperturasSinCierre` (misma correspondencia que el hub).
Future<List<Map<String, dynamic>>> turnosAbiertosAyer() async {
  final ayer = _hace(1);
  final aperturas = await LocalDb.instance
      .mirrorPorFecha('turnos_apertura', 'fecha_turno', ayer, ayer);
  final cierres = await LocalDb.instance
      .mirrorPorFecha('turnos_cierre', 'fecha', ayer, ayer);
  return aperturasSinCierre(aperturas: aperturas, cierres: cierres);
}

/// P-GES-07 (1.48): la frase de confirmación de una entrega
/// de dinero — nombra a la PERSONA (o a todos), el IMPORTE
/// con su conteo de cobros y el ANTES → DESPUÉS de su
/// pendiente. Antes el diálogo de «Confirmar entrega» solo
/// decía el nombre: se confirmaban miles de CUP sin ver la
/// cifra en la propia confirmación. PURO.
String fraseConfirmacionEntrega({
  required String nombre,
  required double totalCup,
  double totalUsd = 0,
  required int nCobros,
  int? nEntrenadores,
}) {
  final cobros = nCobros == 1 ? '1 cobro' : '$nCobros cobros';
  final usd = totalUsd > 0 ? ' y ${fmtMonto(totalUsd)} USD' : '';
  if (nEntrenadores != null) {
    return 'Vas a confirmar la entrega de TODOS los '
        'entrenadores ($nEntrenadores): ${fmtMonto(totalCup)} '
        'CUP$usd ($cobros). El pendiente de todos pasa de '
        // 20×20 T3 · M07-05: el antes→después también
        // nombra el USD cuando lo hay — antes prometía
        // solo «CUP a 0» con el USD sumado en el importe.
        '${fmtMonto(totalCup)} CUP$usd a 0.';
  }
  return 'Vas a confirmar la entrega de $nombre: '
      '${fmtMonto(totalCup)} CUP$usd ($cobros). Su pendiente '
      'pasa de ${fmtMonto(totalCup)} CUP$usd a 0.';
}

/// Ids pendientes de entrega por categoría (extraído de
/// _confirmarEntrega para poder testearlo, panel Terra #5).
/// Misma regla que pendientePorEntrenador: efectivo + pendiente +
/// Casa fuera + responsable del efectivo, MENOS lo ya cubierto por
/// una liquidación parcial (idsLiquidados por categoría).
Future<({List<int> pagos, List<int> diarios, List<int> suplementos,
    List<int> servicios, List<int> adelantos})>
    idsPendientesEntrega({int? trainerId}) async {
  // CAMPO-15: para el dueño no hay ids que confirmar.
  if (AuthService.esDelDueno(trainerId)) {
    return (
      pagos: <int>[],
      diarios: <int>[],
      suplementos: <int>[],
      servicios: <int>[],
      adelantos: <int>[]
    );
  }
  final pagoIds = <int>[];
  final diarioIds = <int>[];
  final suplementoIds = <int>[];
  final servicioIds = <int>[];
  // Argón Dinero #2: los adelantos vivos de su gaveta YA se
  // descontaron del monto que el dueño espera recibir; al
  // confirmar la entrega hay que CERRARLOS (en_pendiente=0),
  // porque si no, el próximo cobro los vuelve a descontar
  // (doble descuento del mismo adelanto).
  final adelantoIds = <int>[];
  // 1.36 H-C3 (136-1063, GF-100): CAMPO-15 también sin
  // trainerId: el efectivo del dueño nunca es pendiente
  // a entregar, llame quien llame sin filtro.
  bool mismo(int? tid) =>
      tid != null &&
      !AuthService.esDelDueno(tid) &&
      (trainerId == null || tid == trainerId);
  final liqPorTid = <int, Set<String>>{};
  Future<Set<String>> liq(int tid) async {
    var s = liqPorTid[tid];
    if (s == null) {
      s = await idsLiquidados(tid);
      liqPorTid[tid] = s;
    }
    return s;
  }
  // (M2-A A2) lo cubierto por el libro C1 tampoco viaja: el
  // total ya lo restó y confirmarlo aquí lo cerraría dos
  // veces (misma exclusión que en las listas de detalle).
  final libroPorTid = <int, Set<String>>{};
  Future<Set<String>> libro(int tid) async {
    var s = libroPorTid[tid];
    if (s == null) {
      s = await idsCubiertosLibroC1(tid);
      libroPorTid[tid] = s;
    }
    return s;
  }

  // 1.23 (2ª auditoría): un pago con anulación viva en cola NO
  // viaja a la confirmación de entrega (misma regla que
  // idsPendienteArqueo #6): el total canónico ya lo excluye, y si
  // viajara quedaría cerrado como «entregado» — si el servidor
  // luego rechaza la anulación, el pago revive ya entregado y ese
  // efectivo no se vuelve a cobrar.
  final anuladosColaEntrega =
      await LocalDb.instance.pagosAnuladosEnCola();
  // F1A-04 (1.48): Casa fuera de la selección de pagos.
  final casasEntrega = await LocalDb.instance.idsCuentasCasa();
  for (final p in await LocalDb.instance.pagosEfectivoPorEntrenador(null)) {
    if (!esPendiente(p['entregado'])) continue;
    if (esPagoAnulado(p, anuladosColaEntrega)) continue;
    if (_esPagoCasa(p, casasEntrega)) continue;
    final tid = LocalDb.normalizarTelegramId(p['telegram_user_id']);
    if (tid == null || !mismo(tid)) continue;
    final id = (p['id'] as num?)?.toInt();
    if (id != null &&
        !(await liq(tid)).contains('pagos:$id') &&
        !(await libro(tid)).contains('pagos:$id')) {
      pagoIds.add(id);
    }
  }
  for (final d in await LocalDb.instance.allMirror('pagos_diarios')) {
    if (!esPendiente(d['entregado']) || !esPagoDiarioEfectivo(d)) {
      continue;
    }
    final tid = LocalDb.normalizarTelegramId(d['registrado_por']);
    if (tid == null || !mismo(tid)) continue;
    final id = (d['id'] as num?)?.toInt();
    if (id != null &&
        !(await liq(tid)).contains('pagos_diarios:$id') &&
        !(await libro(tid)).contains('pagos_diarios:$id')) {
      diarioIds.add(id);
    }
  }
  // v61 (P1): precorte por columnas (moneda CUP + registrado_por
  // del entrenador pedido; sin trainerId, solo moneda). El
  // chequeo residual de abajo usa monedaDe (M2-A A9).
  for (final v in await LocalDb.instance.ventasSuplementosPorFiltro(
      moneda: 'CUP', registradoPor: trainerId)) {
    if (!esPendiente(v['entregado'])) continue;
    // F1A-04 (1.48): transferencia y anulada fuera de la selección
    // (el total de pendiente nunca las incluyó; la selección sí).
    if (esVentaSuplementoTransferencia(v)) continue;
    if (esVentaSuplementoAnulada(v)) continue;
    // B-05 (1.21): el id de un fiado sin saldar NO puede viajar en
    // confirmarEntregaPorIds (dinero aún no cobrado).
    if (_esFiadoSinSaldar(v)) continue;
    // Campo 2026-11-02 (1.22): la venta que NO es CUP tampoco
    // viaja: la entrega que se confirma aquí es la del efectivo
    // CUP y el servidor valida moneda='CUP' — una venta USD en
    // la lista rechazaba la op ENTERA (la #5, USD de Gabriel,
    // bloqueó su confirmación del 2026-11-02). El USD se
    // liquida en el Arqueo principal. La suma ya la excluía
    // (totalVentaCup); faltaba en la selección de ids.
    // (M2-A A9) moneda por el normalizador canónico (recorta
    // espacios y mayúsculas, como el resto de lectores).
    if (LocalDb.monedaDe(v) != 'CUP') continue;
    final tid = LocalDb.normalizarTelegramId(v['registrado_por']);
    if (tid == null || !mismo(tid)) continue;
    final id = (v['id'] as num?)?.toInt();
    if (id != null &&
        !(await liq(tid)).contains('ventas_suplementos:$id') &&
        !(await libro(tid)).contains('ventas_suplementos:$id')) {
      suplementoIds.add(id);
    }
  }
  // v61 (P1): precorte por columnas (método + responsable del
  // entrenador pedido); mismo() y el resto siguen en Dart.
  for (final v in await LocalDb.instance.servicioVentasPorFiltro(
      metodo: 'efectivo', responsableId: trainerId)) {
    if (!esPendiente(v['entregado'])) continue;
    if ('${v['metodo']}' != 'efectivo') continue;
    if ((LocalDb.intTol(v['casa']) ?? 0) == 1) continue;
    final tid =
        LocalDb.normalizarTelegramId(v['responsable_efectivo_id']) ??
            LocalDb.normalizarTelegramId(v['registrado_por']);
    if (tid == null || !mismo(tid)) continue;
    final id = (v['id'] as num?)?.toInt();
    if (id != null &&
        !(await liq(tid)).contains('servicio_ventas:$id') &&
        !(await libro(tid)).contains('servicio_ventas:$id')) {
      servicioIds.add(id);
    }
  }
  // Panel final 1.21 (Terra por Zen, ALTO): la selección de
  // adelantos a cerrar debe usar el origen EFECTIVO (espejo +
  // correcciones/anulaciones aún en cola), como ya hace la suma
  // del pendiente (sumaAdelantosPendientes, Argón Dinero #5).
  // Sin esto, un adelanto corregido offline a fondo_dueno se
  // cerraba en la entrega sin haberse descontado de ella, y uno
  // corregido a caja_turno se descontaba pero quedaba abierto
  // y volvía a descontar en la próxima entrega.
  final overlay =
      overlayAdelantosEnCola(await LocalDb.instance.pendingOpsLectura());
  for (final a in await LocalDb.instance.allMirror('adelantos')) {
    if ((a['en_pendiente'] as num?)?.toInt() != 1) continue;
    if ((a['monto'] as num?)?.toDouble() == null) continue;
    final aId = (a['id'] as num?)?.toInt();
    if (aId != null && overlay.anuladosEnCola.contains(aId)) {
      continue;
    }
    final corr = aId == null ? null : overlay.correcciones[aId];
    if (corr != null) {
      // Con corrección en curso manda el origen NUEVO (misma
      // regla que la suma): solo cierra si pasa a (o sigue en)
      // caja_turno+efectivo y la gaveta es de este entrenador.
      if ('${corr['nuevo_origen'] ?? ''}' != 'caja_turno') continue;
      if ('${a['metodo'] ?? 'efectivo'}' != 'efectivo') continue;
      final gaveta = LocalDb.normalizarTelegramId(
          corr['descuenta_a'] ?? a['descuenta_a']);
      if (gaveta == null || !mismo(gaveta)) continue;
      if (aId != null) adelantoIds.add(aId);
      continue;
    }
    // Solo los de gaveta (caja_turno + efectivo) descuentan del
    // pendiente; misma regla que adelantosEnPendiente.
    if ('${a['origen'] ?? 'caja_turno'}' != 'caja_turno') continue;
    if ('${a['metodo'] ?? 'efectivo'}' != 'efectivo') continue;
    final tid =
        LocalDb.normalizarTelegramId(a['descuenta_a']) ??
            LocalDb.normalizarTelegramId(a['entrenador_telegram_id']);
    if (tid == null || !mismo(tid)) continue;
    if (aId != null) adelantoIds.add(aId);
  }
  return (
    pagos: pagoIds,
    diarios: diarioIds,
    suplementos: suplementoIds,
    servicios: servicioIds,
    adelantos: adelantoIds,
  );
}

/// 1.25 Panel 7: variación porcentual de [actual] contra
/// [anterior]. Null cuando no hay base de comparación
/// (anterior <= 0): la UI omite la línea en vez de inventar
/// un «+100 %» el primer mes con datos.
double? variacionPct(num actual, num anterior) {
  if (anterior <= 0) return null;
  return (actual - anterior) / anterior * 100;
}

/// Texto de la variación redondeada: '+8 %', '-3 %', '0 %';
/// null si no hay base (ver [variacionPct]).
String? textoVariacionPct(num actual, num anterior) {
  final v = variacionPct(actual, anterior);
  if (v == null) return null;
  final r = v.round();
  if (r == 0) return '0 %';
  return r > 0 ? '+$r %' : '$r %';
}

/// Ingresos del mes calendario actual (espejo `pagos` + diarios).
/// v1.0.15: ingresos del mes anterior (para comparativa).
Future<double> ingresosMesAnterior() async {
  final n = ahoraHabana();
  var mes = n.month - 1;
  var anio = n.year;
  if (mes < 1) {
    mes = 12;
    anio--;
  }
  final pref = '${anio.toString().padLeft(4, '0')}-'
      '${mes.toString().padLeft(2, '0')}';
  double t = 0;
  // Ronda 3-9 #2: Casa nunca suma en ingresos.
  final casasMesAnt = await LocalDb.instance.idsCuentasCasa();
  // Cierre 1.23 (B-1): overlay de anulados (ver ingresosMes).
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  final pruebaF1A11_1 = await idsClientesDePrueba();
  for (final p in await LocalDb.instance.pagosDelMes(pref)) {
    if (_esPagoCasa(p, casasMesAnt)) continue;
    if (esPagoAnulado(p, anuladosCola)) continue;
    if (pruebaF1A11_1.contains((p['cliente_id'] as num?)?.toInt())) continue;
    t += (p['monto'] as num?)?.toDouble() ?? 0;
  }
  for (final d in await LocalDb.instance.allMirror('pagos_diarios')) {
    if (fechaNegocioHabana(d['fecha']).startsWith(pref)) {
      t += (d['total'] as num?)?.toDouble() ?? 0;
    }
  }
  for (final v in await ventasSuplementosCupVivas()) {
    if (fechaNegocioHabana(v['fecha']).startsWith(pref)) {
      t += totalVentaCup(v);
    }
  }
  final ultimoDiaAnt = DateTime(anio, mes + 1, 0).day;
  for (final v in await _servicioVentasNetas(
      desdeIso: '$pref-01',
      hastaIso:
          '$pref-${ultimoDiaAnt.toString().padLeft(2, '0')}')) {
    if (fechaNegocioHabana(v['fecha']).startsWith(pref)) {
      t += _montoServicioVenta(v);
    }
  }
  return t;
}

/// v1.0.15: desglose de ingresos por método (efectivo vs transferencia).
Future<Map<String, double>> ingresosPorMetodo() async {
  final n = ahoraHabana();
  final pref = '${n.year.toString().padLeft(4, '0')}-'
      '${n.month.toString().padLeft(2, '0')}';
  double suplementos = 0, servicios = 0;
  // A3b-22: cajón canónico por método.
  final cajC = CajonesMetodoPago();
  double efectivo = 0, transferencia = 0;
  // Ronda 3-9 #2: Casa nunca suma en ingresos.
  final casas = await LocalDb.instance.idsCuentasCasa();
  // Cierre 1.23 (B-1): overlay de anulados (ver ingresosMes).
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  for (final p in await LocalDb.instance.pagosDelMes(pref)) {
    if (_esPagoCasa(p, casas)) continue;
    if (esPagoAnulado(p, anuladosCola)) continue;
    final m = (p['monto'] as num?)?.toDouble() ?? 0;
    cajC.sumar(p['metodo'], m);
  }
  efectivo = cajC.efectivo;
  transferencia = cajC.transferencia;
  for (final d in await LocalDb.instance.allMirror('pagos_diarios')) {
    if (fechaNegocioHabana(d['fecha']).startsWith(pref)) {
      // (M2-A A5) un diario por transferencia NO es efectivo:
      // el desglose lo sumaba entero a efectivo y el Panel
      // enseñaba un efectivo que no existía en caja.
      if (esPagoDiarioEfectivo(d)) {
        efectivo += (d['total'] as num?)?.toDouble() ?? 0;
      } else {
        transferencia += (d['total'] as num?)?.toDouble() ?? 0;
      }
    }
  }
  for (final v in await ventasSuplementosCupVivas()) {
    if (fechaNegocioHabana(v['fecha']).startsWith(pref)) {
      suplementos += totalVentaCup(v);
    }
  }
  for (final v in await _servicioVentasNetas()) {
    if (fechaNegocioHabana(v['fecha']).startsWith(pref)) {
      servicios += _montoServicioVenta(v);
    }
  }
  return {
    'efectivo': efectivo,
    'transferencia': transferencia,
    // A3b-22: cajón separado.
    'sin_metodo_valido': cajC.sinMetodoValido,
    'suplementos': suplementos,
    'servicios': servicios
  };
}

/// v1.0.15: desglose mensualidades vs pago diario.
Future<Map<String, double>> ingresosPorTipo() async {
  final n = ahoraHabana();
  final pref = '${n.year.toString().padLeft(4, '0')}-'
      '${n.month.toString().padLeft(2, '0')}';
  double mensual = 0, diario = 0, suplementos = 0, servicios = 0;
  // Ronda 3-9 #2: Casa nunca suma en ingresos.
  final casas = await LocalDb.instance.idsCuentasCasa();
  // Cierre 1.23 (B-1): overlay de anulados (ver ingresosMes).
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  for (final p in await LocalDb.instance.pagosDelMes(pref)) {
    if (_esPagoCasa(p, casas)) continue;
    if (esPagoAnulado(p, anuladosCola)) continue;
    mensual += (p['monto'] as num?)?.toDouble() ?? 0;
  }
  for (final d in await LocalDb.instance.allMirror('pagos_diarios')) {
    if (fechaNegocioHabana(d['fecha']).startsWith(pref)) {
      diario += (d['total'] as num?)?.toDouble() ?? 0;
    }
  }
  for (final v in await ventasSuplementosCupVivas()) {
    if (fechaNegocioHabana(v['fecha']).startsWith(pref)) {
      suplementos += totalVentaCup(v);
    }
  }
  for (final v in await _servicioVentasNetas()) {
    if (fechaNegocioHabana(v['fecha']).startsWith(pref)) {
      servicios += _montoServicioVenta(v);
    }
  }
  return {
    'mensual': mensual,
    'diario': diario,
    'suplementos': suplementos,
    'servicios': servicios
  };
}

/// v1.0.15: proyección de cierre de mes.
Future<double> proyeccionMes() async {
  final n = ahoraHabana();
  final dia = n.day;
  final diasMes = DateTime(n.year, n.month + 1, 0).day;
  if (dia < 1) return 0;
  // Cierre 1.23 (B-1): sin bucle propio — delega en ingresosMes,
  // que ya aplica el overlay de anulados.
  final actual = await ingresosMes();
  return actual / dia * diasMes;
}

/// v1.0.15: mejor y peor día del mes.
Future<Map<String, Map<String, dynamic>>> mejorPeorDia() async {
  final n = ahoraHabana();
  final pref = '${n.year.toString().padLeft(4, '0')}-'
      '${n.month.toString().padLeft(2, '0')}';
  final porDia = <String, double>{};
  // Ronda 3-9 #2: Casa nunca suma en ingresos.
  final casas = await LocalDb.instance.idsCuentasCasa();
  // Cierre 1.23 (B-1): overlay de anulados (ver ingresosMes).
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  for (final p in await LocalDb.instance.pagosDelMes(pref)) {
    if (_esPagoCasa(p, casas)) continue;
    if (esPagoAnulado(p, anuladosCola)) continue;
    final dia = fechaNegocioHabana(p['fecha']);
    if (dia.isNotEmpty) {
      porDia[dia] =
          (porDia[dia] ?? 0) + ((p['monto'] as num?)?.toDouble() ?? 0);
    }
  }
  for (final d in await LocalDb.instance.allMirror('pagos_diarios')) {
    final f = '${d['fecha'] ?? ''}';
    final dia = fechaNegocioHabana(f);
    if (dia.startsWith(pref)) {
      porDia[dia] =
          (porDia[dia] ?? 0) + ((d['total'] as num?)?.toDouble() ?? 0);
    }
  }
  for (final v in await ventasSuplementosCupVivas()) {
    final f = '${v['fecha'] ?? ''}';
    final dia = fechaNegocioHabana(f);
    if (dia.startsWith(pref)) {
      porDia[dia] = (porDia[dia] ?? 0) + totalVentaCup(v);
    }
  }
  // Ronda 3-9 #7: servicios del mes en mejor/peor día.
  for (final v in await _servicioVentasNetas()) {
    final f = '${v['fecha'] ?? ''}';
    final dia = fechaNegocioHabana(f);
    if (dia.startsWith(pref)) {
      porDia[dia] = (porDia[dia] ?? 0) + _montoServicioVenta(v);
    }
  }
  if (porDia.isEmpty) return {};
  // 20×20 T2 · M07-08: como en su gemela por entrenador:
  // un día que netea a CERO no es «mejor» ni «peor» día
  // de nada; si todos netean a cero, no hay mejor/peor.
  final diasConMovimiento =
      porDia.entries.where((e) => e.value != 0).toList();
  if (diasConMovimiento.isEmpty) return {};
  var mejor = diasConMovimiento.first;
  var peor = diasConMovimiento.first;
  for (final e in diasConMovimiento) {
    if (e.value > mejor.value) mejor = e;
    if (e.value < peor.value) peor = e;
  }
  return {
    'mejor': {'dia': mejor.key, 'monto': mejor.value},
    'peor': {'dia': peor.key, 'monto': peor.value},
  };
}

/// v1.0.15: clientes nuevos este mes.
/// 1.36 H-C3 (136-1065, GF-104): fuente CANÓNICA de la fecha
/// de alta de un cliente para todas las KPI de «clientes
/// nuevos»: `creado` (sello de creación) con respaldo en
/// `fecha_inscripcion`, normalizada a día de negocio Habana.
/// '' si la fila no trae ninguna legible. PURA.
// F1A-11 (1.48): la fuente canónica cae a fecha_inscripcion
// también cuando `creado` viene vacío o ilegible, no solo nulo
// (su contrato: «ninguna legible» → la otra).
String fechaAltaCliente(Map<String, dynamic> c) {
  final creada = fechaNegocioHabana('${c['creado'] ?? ''}');
  if (creada.isNotEmpty) return creada;
  return fechaNegocioHabana('${c['fecha_inscripcion'] ?? ''}');
}

/// 1.49 S-A3 (A3b-17): el conteo de altas del mes vive en un
/// solo cuerpo — [nuevosEsteMes] e [inscripcionesMes] eran
/// idénticos (mismo prefijo, mismos filtros, misma fuente
/// canónica fechaAltaCliente).
Future<int> _altasDelMes() async {
  final n = ahoraHabana();
  final pref = '${n.year.toString().padLeft(4, '0')}-'
      '${n.month.toString().padLeft(2, '0')}';
  int c = 0;
  for (final cl in await LocalDb.instance.allMirror('clientes')) {
    if (esClienteEliminado(cl)) continue; // v1.8.0: no es persona
    // 1.39 (nº 87): un alta de prueba no es un cliente nuevo.
    if (esClienteDePrueba(cl)) continue;
    // 1.36 H-C3 (136-1065, GF-104): fuente canónica única.
    if (fechaAltaCliente(cl).startsWith(pref)) c++;
  }
  return c;
}

Future<int> nuevosEsteMes() => _altasDelMes();

/// v1.0.15: clientes por vencer en 7 días.
Future<List<Map<String, dynamic>>> porVencer7Dias() async {
  // 1.24 B2: la ventana se compara por FECHAS (cadenas ISO, que
  // ordenan igual que el calendario), sin DateTime de pared ni
  // Duration: [hoy, hoy+7] inclusive en ambos extremos, igual
  // que la versión anterior con medianoches.
  final hoyIso = _hoyIso();
  final limIso = sumarDiasIso(hoyIso, 7);
  final congelados = await _congeladosEnCurso();
  final res = <Map<String, dynamic>>[];
  for (final c in await LocalDb.instance.allMirror('clientes')) {
    try {
      // v1.8.0: la cáscara conserva pagado_hasta (lo lee la
      // nómina) pero NO es una persona por vencer.
      if (esClienteEliminado(c)) continue;
      // F1A-11: una cuenta de prueba tampoco es «por vencer».
      if (esClienteDePrueba(c)) continue;
      // v1.7.0: la Cuenta a la Casa queda fuera (no vence nunca).
      if (esCuentaCasa(c)) continue;
      // Yunque B (YB-FLU-01): el cliente en pausa tampoco.
      if (_enPausa(c, congelados)) continue;
      final ph = '${c['pagado_hasta'] ?? ''}';
      if (ph.length < 10) continue;
      final phDia = ph.substring(0, 10);
      if (phDia.compareTo(hoyIso) >= 0 &&
          phDia.compareTo(limIso) <= 0) {
        res.add(c);
      }
    } catch (_) {}
  }
  res.sort((a, b) => '${a['pagado_hasta']}'.compareTo('${b['pagado_hasta']}'));
  return res;
}

/// v1.0.15: ingresos últimos 30 días (para gráfico extendido).
Future<List<Map<String, dynamic>>> ingresosUltimos30Dias() async {
  // 1.24 B2: ventana y serie por aritmética de fecha pura
  // (sumarDiasIso); el weekday sale del DateTime.utc de cada
  // fecha, no de restar Duration al wall-clock.
  final hastaIso = _hoyIso();
  final desdeIso = sumarDiasIso(hastaIso, -29);
  const dias = ['Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb', 'Dom'];
  // 1.49 S-A3 (A3b-16): la agrupación por día delega en
  // ingresosPorDia con ventana — los mismos predicados por
  // familia (Casa, anulados, prueba, fiado, neteo de
  // servicios) que ya usa ingresosUltimos7Dias; antes esta
  // función reimplementaba las cuatro fuentes a mano.
  final porDia =
      await ingresosPorDia(desdeIso: desdeIso, hastaIso: hastaIso);
  final res = <Map<String, dynamic>>[];
  for (var i = 29; i >= 0; i--) {
    final diaIso = sumarDiasIso(hastaIso, -i);
    final p = diaIso.split('-').map(int.parse).toList();
    final weekday = DateTime.utc(p[0], p[1], p[2]).weekday;
    res.add({
      'dia': dias[weekday - 1],
      'fecha': diaIso,
      'monto': porDia[diaIso] ?? 0.0,
    });
  }
  return res;
}

/// v1.0.15: ranking de entrenadores por cobros del mes.
Future<List<Map<String, dynamic>>> rankingEntrenadores() async {
  final n = ahoraHabana();
  final pref = '${n.year.toString().padLeft(4, '0')}-'
      '${n.month.toString().padLeft(2, '0')}';
  final porEntrenador = <String, double>{};
  // 1.49 S-A3 (A3b-14): fuera el mapa `nombres` — se declaraba
  // y se leía en el mapa final, pero ningún bucle lo escribía
  // (el mapa vivo es porId): siempre vacío, el respaldo era la
  // propia clave.
  // Ronda 3-9 #7: servicios del mes + Casa nunca suma (extensión
  // del #2, misma clase de bug).
  final casas = await LocalDb.instance.idsCuentasCasa();
  // 1.23 (2ª auditoría): el ranking tampoco suma anulados.
  final anuladosColaRank =
      await LocalDb.instance.pagosAnuladosEnCola();
  // 1.39 (G10-08, nº 87): las operaciones de cuentas de prueba
  // no acreditan a ningún entrenador (los diarios no llevan
  // cliente y no son atribuibles: quedan como están).
  final pruebaRank = await idsClientesDePrueba();
  // Ajuste A3 (Argón delta 3-9): id -> nombre del entrenador,
  // para acreditar los servicios al responsable efectivo con la
  // misma clave (nombre) que el resto de bucles.
  final porId = <int, String>{};
  void anotaNombre(dynamic idRaw, dynamic nombreRaw) {
    final id = LocalDb.normalizarTelegramId(idRaw);
    if (id != null && nombreRaw is String && nombreRaw.isNotEmpty) {
      porId.putIfAbsent(id, () => nombreRaw);
    }
  }

  // Panel A1-A4 (Terra MEDIO): la fuente canónica es usuarios_apk
  // (lista de usuarios APK con telegram_id + nombre). Sin ella, un
  // responsable sin operaciones en el mes quedaba sin nombre y su
  // servicio se acreditaba al registrador. Se siembra primero para
  // que tenga precedencia sobre los nombres de las operaciones.
  try {
    final rawApk = await LocalDb.instance.getMeta('usuarios_apk');
    if (rawApk != null && rawApk.isNotEmpty) {
      for (final u in jsonDecode(rawApk) as List) {
        final m = Map<String, dynamic>.from(u as Map);
        final tid = LocalDb.normalizarTelegramId(m['telegram_id']);
        final nom = '${m['nombre'] ?? m['username'] ?? ''}';
        if (tid != null && nom.isNotEmpty) porId[tid] = nom;
      }
    }
  } catch (_) {}

  // F1A-14 (1.48): la clave del ranking es el NOMBRE CANÓNICO
  // resuelto por tid (porId, sembrado desde usuarios_apk), para
  // TODAS las fuentes — nunca el nombre capturado al cobrar, que
  // partía a un entrenador en dos filas tras un renombre.
  String claveRank(dynamic tidRaw, dynamic nombreFila) {
    final tid = LocalDb.normalizarTelegramId(tidRaw);
    if (tid != null && porId[tid] != null) return porId[tid]!;
    return '${nombreFila ?? tidRaw ?? '?'}';
  }

  for (final p in await LocalDb.instance.pagosDelMes(pref)) {
    // El nombre no es dinero: se anota antes del filtro Casa para
    // que un entrenador con solo pagos Casa también resuelva.
    anotaNombre(p['registrado_por'], p['registrado_por_nombre']);
    if (_esPagoCasa(p, casas)) continue;
    if (esPagoAnulado(p, anuladosColaRank)) continue;
    if (pruebaRank.contains((p['cliente_id'] as num?)?.toInt())) {
      continue;
    }
    final ent = claveRank(p['registrado_por'], p['registrado_por_nombre']);
    porEntrenador[ent] =
        (porEntrenador[ent] ?? 0) + ((p['monto'] as num?)?.toDouble() ?? 0);
  }
  for (final d in await LocalDb.instance.allMirror('pagos_diarios')) {
    if (fechaNegocioHabana(d['fecha']).startsWith(pref)) {
      anotaNombre(d['registrado_por'], d['registrado_por_nombre']);
      final ent = claveRank(d['registrado_por'], d['registrado_por_nombre']);
      porEntrenador[ent] =
          (porEntrenador[ent] ?? 0) + ((d['total'] as num?)?.toDouble() ?? 0);
    }
  }
  for (final v in await ventasSuplementosCupVivas()) {
    if (fechaNegocioHabana(v['fecha']).startsWith(pref)) {
      // Nº 87: venta a cuenta de prueba (si la fila trae el
      // cliente) no acredita.
      if (pruebaRank.contains((v['cliente_id'] as num?)?.toInt())) {
        continue;
      }
      anotaNombre(v['registrado_por'], v['registrado_por_nombre']);
      final ent = claveRank(v['registrado_por'], v['registrado_por_nombre']);
      porEntrenador[ent] = (porEntrenador[ent] ?? 0) + totalVentaCup(v);
    }
  }
  for (final v in await _servicioVentasNetas()) {
    if (fechaNegocioHabana(v['fecha']).startsWith(pref)) {
      // Nº 87: servicio a cuenta de prueba no acredita.
      if (pruebaRank.contains((v['cliente_id'] as num?)?.toInt())) {
        continue;
      }
      // Ajuste A3: mismo criterio que las funciones PorEntrenador
      // (responsable efectivo, no quien registró); la clave sigue
      // siendo el nombre para no partir el ranking en dos filas.
      // Panel A1-A4 (Terra MEDIO): si el responsable no resuelve
      // a nombre por ninguna fuente, la clave es su id estable,
      // nunca el nombre del registrador.
      final respId =
          LocalDb.normalizarTelegramId(v['responsable_efectivo_id']) ??
              LocalDb.normalizarTelegramId(v['registrado_por']);
      final ent = respId != null
          ? (porId[respId] ?? '$respId')
          : '${v['registrado_por_nombre'] ?? v['registrado_por'] ?? '?'}';
      porEntrenador[ent] =
          (porEntrenador[ent] ?? 0) + _montoServicioVenta(v);
    }
  }
  // 20×20 T2 · M07-09: el ranking no devuelve filas en
  // CERO (un entrenador cuyas ventas netean a 0 no
  // rankea); los negativos se conservan (decisión de
  // Jc: son reversos reales).
  final res = porEntrenador.entries
      .where((e) => e.value != 0)
      .map((e) => {
            'entrenador': e.key,
            'nombre': e.key,
            'total': e.value,
          })
      .toList();
  res.sort(
      (a, b) => (b['total'] as double).compareTo(a['total'] as double));
  return res;
}

/// v1.0.15: clientes inactivos (pagado_hasta vencido hace 90+ días).
Future<int> inactivosCount() async {
  // F1A-15 (1.48): comparación por FECHA calendario — inactivo si
  // venció ANTES de hoy−90 (la cohorte de exactamente hoy−90 aún
  // está dentro de su día 90; con instantes se contaba desde las
  // 00:00 de ese día).
  final limiteIso = sumarDiasIso(_hoyIso(), -90);
  int c = 0;
  for (final cl in await LocalDb.instance.allMirror('clientes')) {
    try {
      if (esClienteEliminado(cl)) continue; // v1.8.0: no es persona
      // F1A-11: una cuenta de prueba no es un inactivo de negocio.
      if (esClienteDePrueba(cl)) continue;
      // v1.7.0: la Cuenta a la Casa no cuenta como inactiva por
      // vencimiento (no tiene vencimiento).
      if (esCuentaCasa(cl)) continue;
      final ph = fechaNegocioHabana(cl['pagado_hasta']);
      if (ph.isEmpty) continue;
      if (ph.compareTo(limiteIso) < 0) c++;
    } catch (_) {}
  }
  return c;
}

/// Ventas de Servicios netas (sin reversos ni Casa), con la misma regla
/// de neteo que ventasServicioSinReversos (servicios.dart): se descartan
/// las filas reverso (reverso_de != null) y las originales referenciadas
/// por un reverso. No se importa de servicios.dart para evitar un ciclo
/// (servicios.dart importa negocio.dart).
/// v61 (P1): sigue con allMirror a propósito — el neteo es GLOBAL
/// (un original de marzo revertido en abril debe excluirse igual),
/// así que ningún precorte por columnas (fecha/entrenador) puede
/// sustituir este escaneo sin cambiar la semántica.
/// Argón stats MEDIO (dashboard): el dinero de Servicios (dosis y agua)
/// no aparecía en ningún total del dashboard; es ingreso real y debe
/// sumar igual que mensualidades, diarios y suplementos.
Future<List<Map<String, dynamic>>> _servicioVentasNetas(
    {String? desdeIso, String? hastaIso}) async {
  final conVentana = desdeIso != null && hastaIso != null;
  // 1.39 (G-F-03): con ventana, las filas se leen por fecha
  // (mirrorPorFecha) en vez de traer el espejo entero — es la
  // tabla que más crece. El neteo sigue siendo GLOBAL: el
  // conjunto de originales revertidas se lee aparte, en una
  // pasada SQL ligera, así un original de la ventana
  // revertido FUERA de ella se excluye igual que antes.
  final ventas = conVentana
      ? await LocalDb.instance
          .mirrorPorFecha('servicio_ventas', 'fecha', desdeIso, hastaIso)
      : await LocalDb.instance.allMirror('servicio_ventas');
  final reversadas = conVentana
      ? await LocalDb.instance.idsOriginalesReversadasServicioVentas()
      : <int>{
          for (final v in ventas)
            // 1.50 (A3b-29): intTol — un reverso_de en texto
            // ya no tumba el cálculo entero con un cast.
            if (LocalDb.intTol(v['reverso_de']) != null)
              LocalDb.intTol(v['reverso_de'])!,
        };
  return ventas.where((v) {
    if (LocalDb.intTol(v['reverso_de']) != null) return false;
    final id = (v['id'] as num?)?.toInt();
    if (id != null && reversadas.contains(id)) return false;
    // Yunque R4-M4-6: detección Casa TOLERANTE (1/true/'1',
    // la de esCasaTolerante en estadisticas_servicios.dart,
    // que no se importa aquí por el sentido de la
    // dependencia): con el cast numérico, una fila Casa en
    // forma bool/'1' sumaba como ingreso neto de servicios.
    final casaV = v['casa'];
    if (casaV == 1 || casaV == true || casaV == '1') {
      return false;
    }
    return true;
  }).toList();
}

double _montoServicioVenta(Map<String, dynamic> v) =>
    ((v['precio_unitario'] as num?)?.toDouble() ?? 0) *
    ((v['cantidad'] as num?)?.toInt() ?? 0);

Future<double> ingresosMes() async {
  final n = ahoraHabana();
  final pref = '${n.year.toString().padLeft(4, '0')}-'
      '${n.month.toString().padLeft(2, '0')}';
  // Primer y último día del mes para mirrorPorFecha.
  final desde = '$pref-01';
  final ultimoDia = DateTime(n.year, n.month + 1, 0).day;
  final hasta = '$pref-${ultimoDia.toString().padLeft(2, '0')}';
  double t = 0;
  // Ronda 3-9 #2: Casa nunca suma en ingresos.
  final casas = await LocalDb.instance.idsCuentasCasa();
  // Cierre 1.23 (B-1): overlay de anulados, el mismo que
  // ingresosPorDia ya aplicaba — sin él, este total del mes
  // seguía contando un pago anulado offline hasta que el pull
  // retiraba la fila, y el Dashboard mostraba dos verdades.
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  final pruebaF1A11_0 = await idsClientesDePrueba();
  for (final p in await LocalDb.instance
      .mirrorPorFecha('pagos', 'fecha', desde, hasta)) {
    if (_esPagoCasa(p, casas)) continue;
    if (esPagoAnulado(p, anuladosCola)) continue;
    if (pruebaF1A11_0.contains((p['cliente_id'] as num?)?.toInt())) continue;
    t += (p['monto'] as num?)?.toDouble() ?? 0;
  }
  for (final d in await LocalDb.instance
      .mirrorPorFecha('pagos_diarios', 'fecha', desde, hasta)) {
    t += (d['total'] as num?)?.toDouble() ?? 0;
  }
  for (final v in await ventasSuplementosCupVivas()) {
    if (fechaNegocioHabana(v['fecha']).startsWith(pref)) {
      t += totalVentaCup(v);
    }
  }
  for (final v in await _servicioVentasNetas(desdeIso: desde, hastaIso: hasta)) {
    if (fechaNegocioHabana(v['fecha']).startsWith(pref)) {
      t += _montoServicioVenta(v);
    }
  }
  return t;
}

/// v1.0.16: mapa fecha (YYYY-MM-DD) -> total ingresos del día,
/// incluyendo pagos mensuales Y pagos diarios. Centraliza el cálculo
/// para que tarjetas, gráficos y desgloses usen los mismos números.
Future<Map<String, double>> ingresosPorDia(
    {String? desdeIso, String? hastaIso}) async {
  final porDia = <String, double>{};
  // Ronda 3-9 #2: Casa nunca suma en ingresos.
  final casas = await LocalDb.instance.idsCuentasCasa();
  // 1.23 (auditoría extra #6): lo anulado no es ingreso.
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  final pruebaF1A11_2 = await idsClientesDePrueba();
  // Auditoría 1.21 B-16 (W11): con ventana, pagos y pagos_diarios
  // se leen por la columna fecha indexada en vez de escanear TODO
  // el historial; ventas y servicios se filtran por la ventana
  // en memoria (sus helpers compartidos leen la tabla entera).
  // Sin ventana se conserva el barrido completo histórico.
  final conVentana = desdeIso != null && hastaIso != null;
  bool enVentana(String f) =>
      !conVentana || (f.compareTo(desdeIso) >= 0 && f.compareTo(hastaIso) <= 0);
  final pagos = conVentana
      ? await LocalDb.instance
          .mirrorPorFecha('pagos', 'fecha', desdeIso, hastaIso)
      : await LocalDb.instance.allMirror('pagos');
  for (final p in pagos) {
    if (_esPagoCasa(p, casas)) continue;
    // 1.23 (auditoría extra #6): lo anulado no es ingreso.
    if (esPagoAnulado(p, anuladosCola)) continue;
    if (pruebaF1A11_2.contains((p['cliente_id'] as num?)?.toInt())) continue;
    final dia = fechaNegocioHabana(p['fecha']);
    if (dia.isNotEmpty) {
      porDia[dia] =
          (porDia[dia] ?? 0) + ((p['monto'] as num?)?.toDouble() ?? 0);
    }
  }
  final diarios = conVentana
      ? await LocalDb.instance
          .mirrorPorFecha('pagos_diarios', 'fecha', desdeIso, hastaIso)
      : await LocalDb.instance.allMirror('pagos_diarios');
  for (final d in diarios) {
    final dia = fechaNegocioHabana(d['fecha']);
    if (dia.isNotEmpty) {
      porDia[dia] =
          (porDia[dia] ?? 0) + ((d['total'] as num?)?.toDouble() ?? 0);
    }
  }
  for (final v in await ventasSuplementosCupVivas()) {
    final dia = fechaNegocioHabana(v['fecha']);
    if (dia.isNotEmpty && enVentana(dia)) {
      porDia[dia] = (porDia[dia] ?? 0) + totalVentaCup(v);
    }
  }
  for (final v in await (conVentana
      ? _servicioVentasNetas(desdeIso: desdeIso, hastaIso: hastaIso)
      : _servicioVentasNetas())) {
    final dia = fechaNegocioHabana(v['fecha']);
    if (dia.isNotEmpty && enVentana(dia)) {
      porDia[dia] = (porDia[dia] ?? 0) + _montoServicioVenta(v);
    }
  }
  return porDia;
}

/// (M2-A A11) Foto de ingresos del Dashboard del dueño: UNA
/// pasada por tabla alimenta las diez cifras del grupo de
/// ingresos (hoy, semana, mes, mes anterior, proyección,
/// desglose por método y por tipo, mejor/peor día y las
/// series de 7 y 30 días). Antes cada cifra re-escaneaba
/// pagos, pagos_diarios, ventas y servicios: abrir el Panel
/// costaba decenas de barridos de espejo. Los predicados por
/// fila son EXACTAMENTE los de las funciones individuales
/// (que se quedan para las demás pantallas): pagos sin Casa
/// ni anulados en cola; diarios completos, partidos por su
/// método real en el desglose (A5); ventas CUP sin fiado sin
/// saldar; servicios netos de reversos y sin Casa. La
/// equivalencia está pinchada por test contra las sueltas.
/// 1.39 (nº 85): con la cola vacía la foto coincide exactamente
/// con las sueltas; con cobros de hoy aún en cola, el total del
/// día (EE-7) y los desgloses del mes suman ese delta, así que
/// la foto puede superar a las sueltas (que son solo espejo)
/// exactamente en lo cobrado hoy sin sincronizar.
typedef FotoIngresos = ({
  double hoy,
  double semana,
  double mes,
  double mesAnterior,
  double proyeccion,
  Map<String, double> porMetodo,
  Map<String, double> porTipo,
  Map<String, Map<String, dynamic>> mejorPeor,
  List<Map<String, dynamic>> ultimos7,
  List<Map<String, dynamic>> ultimos30,
});

Future<FotoIngresos> fotoIngresosDashboard() async {
  final hoyIso = _hoyIso();
  final pref = hoyIso.substring(0, 7);
  final n = ahoraHabana();
  // Mes anterior y ventana única por aritmética UTC.
  final primeroEsteMes = DateTime.utc(n.year, n.month, 1);
  final primeroAnt = DateTime.utc(
      primeroEsteMes.year, primeroEsteMes.month - 1, 1);
  final prefAnt = '${primeroAnt.year.toString().padLeft(4, '0')}-'
      '${primeroAnt.month.toString().padLeft(2, '0')}';
  final desdeIso = '$prefAnt-01';
  final ultimoDiaMes = DateTime.utc(n.year, n.month + 1, 0).day;
  final hastaIso =
      '$pref-${ultimoDiaMes.toString().padLeft(2, '0')}';
  final casas = await LocalDb.instance.idsCuentasCasa();
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  // 1.39 (G10-08, nº 87): las cuentas de prueba no son negocio:
  // sus pagos no entran en los bucles de espejo de esta foto
  // (ni sus ventas/servicios con cliente). Cota conocida: el
  // «hoy» de la foto ES el canónico de EE-7 (cobradoHoyPorMetodo
  // sin banderas, pinchado por su test de patrón), así que un
  // pago de prueba hecho HOY entra en el total del día — igual
  // que entra en la Caja — y desde mañana ya no entra en nada.
  // Los pagos diarios no llevan cliente y no son atribuibles.
  final pruebaFoto = await idsClientesDePrueba();
  final porDia = <String, double>{};
  void sumaDia(String dia, double monto) {
    if (dia.isEmpty) return;
    porDia[dia] = (porDia[dia] ?? 0) + monto;
  }

  // 1.39 (G10-02, nº 85): uuids ya espejados en la ventana,
  // para el cruce con la cola de los desgloses (patrón B-03
  // de cobradoHoyPorMetodo).
  final uuidsEspejo = <String>{};
  void notaUuid(Map<String, dynamic> fila) {
    final u = fila['op_uuid'];
    if (u != null) uuidsEspejo.add('$u');
  }

  double efMetodo = 0, trMetodo = 0, supMes = 0, servMes = 0;
  // 1.50 (A3b-22): cajón de métodos desconocidos de la foto
  // y clasificador único para sus ramas espejo/cola.
  double sinMetodoMetodo = 0;
  void sumarMetodoFoto(Object? crudo, double monto) {
    switch (clasificarMetodoPago(crudo)) {
      case ClaseMetodoPago.efectivo:
        efMetodo += monto;
      case ClaseMetodoPago.transferencia:
        trMetodo += monto;
      case ClaseMetodoPago.sinMetodoValido:
        sinMetodoMetodo += monto;
        auditarMetodoPagoDesconocido(crudo);
      case ClaseMetodoPago.sinCobro:
        break;
    }
  }
  double mensualMes = 0, diarioMes = 0;
  for (final p in await LocalDb.instance
      .mirrorPorFecha('pagos', 'fecha', desdeIso, hastaIso)) {
    notaUuid(p);
    if (_esPagoCasa(p, casas)) continue;
    if (esPagoAnulado(p, anuladosCola)) continue;
    if (pruebaFoto.contains((p['cliente_id'] as num?)?.toInt())) {
      continue;
    }
    final monto = (p['monto'] as num?)?.toDouble() ?? 0;
    final dia = fechaNegocioHabana(p['fecha']);
    sumaDia(dia, monto);
    if (dia.startsWith(pref)) {
      mensualMes += monto;
      sumarMetodoFoto(p['metodo'], monto);
    }
  }
  for (final d in await LocalDb.instance
      .mirrorPorFecha('pagos_diarios', 'fecha', desdeIso, hastaIso)) {
    notaUuid(d);
    final monto = (d['total'] as num?)?.toDouble() ?? 0;
    final dia = fechaNegocioHabana(d['fecha']);
    sumaDia(dia, monto);
    if (dia.startsWith(pref)) {
      diarioMes += monto;
      if (esPagoDiarioEfectivo(d)) {
        efMetodo += monto;
      } else {
        trMetodo += monto;
      }
    }
  }
  for (final v in await ventasSuplementosCupVivas()) {
    notaUuid(v);
    // Nº 87: venta a cuenta de prueba (la fila la trae solo si
    // el comprador es cliente) no es ingreso del negocio.
    if (pruebaFoto.contains((v['cliente_id'] as num?)?.toInt())) {
      continue;
    }
    final dia = fechaNegocioHabana(v['fecha']);
    if (dia.isEmpty ||
        dia.compareTo(desdeIso) < 0 ||
        dia.compareTo(hastaIso) > 0) {
      continue;
    }
    final monto = totalVentaCup(v);
    sumaDia(dia, monto);
    if (dia.startsWith(pref)) supMes += monto;
  }
  for (final v in await _servicioVentasNetas()) {
    notaUuid(v);
    // Nº 87: servicio a cuenta de prueba, fuera (la fila de
    // servicio_ventas siempre lleva su cliente).
    if (pruebaFoto.contains((v['cliente_id'] as num?)?.toInt())) {
      continue;
    }
    final dia = fechaNegocioHabana(v['fecha']);
    if (dia.isEmpty ||
        dia.compareTo(desdeIso) < 0 ||
        dia.compareTo(hastaIso) > 0) {
      continue;
    }
    final monto = _montoServicioVenta(v);
    sumaDia(dia, monto);
    if (dia.startsWith(pref)) servMes += monto;
  }
  double sumaVentana(String desde, String hasta) {
    var t = 0.0;
    porDia.forEach((dia, monto) {
      if (dia.compareTo(desde) >= 0 && dia.compareTo(hasta) <= 0) {
        t += monto;
      }
    });
    return t;
  }

  double sumaPref(String p) {
    var t = 0.0;
    porDia.forEach((dia, monto) {
      if (dia.startsWith(p)) t += monto;
    });
    return t;
  }

  // Yunque 1.36 exhaustivo (EE-7): el «hoy» de esta foto se
  // sustituye por el total de la vía canónica
  // (cobradoHoyPorMetodo: las mismas cuatro familias de
  // espejo MÁS el cruce con la cola offline). Antes el
  // Dashboard sumaba solo espejos y un cobro sin conexión
  // enseñaba aquí menos que en la principal hasta
  // sincronizar: dos cifras del mismo concepto en la misma
  // sesión. Si la vía canónica falla, la foto conserva su
  // cifra de espejo (degradación, no caída del panel).
  try {
    final canonico = await cobradoHoyPorMetodo();
    porDia[hoyIso] =
        canonico.values.fold<double>(0, (a, b) => a + b);
  } catch (_) {
    // La cifra de espejo ya está en porDia.
  }
  // 1.39 (G10-02, nº 85): el delta de cola de HOY también entra
  // en los desgloses del mes. La sustitución EE-7 de arriba ya
  // pone el total del día (y por tanto el del mes) por la vía
  // canónica, pero porMetodo/porTipo se acumulaban solo de los
  // bucles de espejo: un cobro de hoy aún en cola entraba en el
  // total y no en su desglose, y los bloques no sumaban el mes
  // (la regla D2 de la tarjeta del Panel). El cruce es el
  // patrón B-03 de cobradoHoyPorMetodo (uuid ya espejado fuera,
  // día de negocio del payload con respaldo en creada_ts,
  // guarda D-02 del fiado ya saldado en espejo) y la valoración
  // es la de montoCobradoCupOp (Casa, fiado sin saldar y USD ya
  // salen en 0 ahí); aquí solo se atribuye cada op a su familia.
  try {
    var noCalculadasDelta = 0;
    // 1.49 S-A3 (A3a-06): precios leídos UNA vez para
    // todo el bucle (antes: preciosVigentes() por op).
    final preciosOpsA3a06 = await preciosVigentes();
    for (final op in await LocalDb.instance.pendingOpsLectura()) {
      if (uuidsEspejo.contains('${op['op_uuid']}')) continue;
      try {
        final payload =
            jsonDecode(op['payload'] as String) as Map<String, dynamic>;
        var fechaOp = (payload['fecha'] as String?) ?? '';
        if (fechaOp.length < 10) {
          fechaOp = '${op['creada_ts'] ?? ''}';
        }
        if (fechaNegocioHabana(fechaOp) != hoyIso) continue;
        // 1.39 (Hydrogen H1-01, pata confirmada en adjudicación):
        // el delta atribuye a los desgloses SOLO negocio real.
        // Los bucles de espejo excluyen las cuentas de prueba
        // (nº 87) pero este bucle no lo hacía: una venta de
        // prueba aún en cola contaba HOY en supMes/servMes/
        // mensualMes (y su método) y desaparecía MAÑANA al
        // espejarse, sin que cambiara ningún dato real. El
        // total del día NO se toca: sigue siendo el canónico
        // EE-7, con la cota declarada del nº 87 (un pago de
        // prueba de hoy entra en el total, igual que en la
        // Caja; los desgloses nunca lo cuentan).
        final cidCrudoDelta = payload['cliente_id'];
        final cidDelta = cidCrudoDelta is num
            ? cidCrudoDelta.toInt()
            : (cidCrudoDelta is String
                ? int.tryParse(cidCrudoDelta)
                : null);
        if (cidDelta != null && pruebaFoto.contains(cidDelta)) {
          continue;
        }
        final tipo = '${op['tipo']}';
        if (tipo == 'saldar_fiado_suplemento' &&
            await _fiadoDeOpYaSaldadoEnEspejo(payload)) {
          continue;
        }
        final monto = await montoCobradoCupOpConPrecios(op, preciosOpsA3a06);
        if (monto <= 0) continue;
        if (tipo == 'venta_suplemento' ||
            tipo == 'saldar_fiado_suplemento') {
          supMes += monto;
        } else if (tipo == 'venta_servicio') {
          servMes += monto;
        } else if (tipo == 'pago_diario' || tipo == 'diario') {
          diarioMes += monto;
          sumarMetodoFoto(payload['metodo'] ?? 'efectivo', monto);
        } else if (tipo == 'inscripcion_venta_suplemento') {
          // La op mezcla mensualidad y venta: la parte de la
          // venta se valora como en montoCobradoCupOp (cantidad
          // × precio, CUP y no fiada) y el resto es mensualidad
          // por el método real de la inscripción.
          var ventaParte = 0.0;
          final v = payload['venta'];
          if (v is Map<String, dynamic> &&
              v['es_fiado'] != 1 &&
              v['es_fiado'] != true &&
              LocalDb.monedaDe(v) == 'CUP') {
            ventaParte =
                ((v['cantidad'] as num?)?.toDouble() ?? 0) *
                    ((v['precio'] as num?)?.toDouble() ?? 0);
            if (ventaParte > monto) ventaParte = monto;
          }
          supMes += ventaParte;
          final mensParte = monto - ventaParte;
          mensualMes += mensParte;
          sumarMetodoFoto(payload['metodo_pago'] ?? 'efectivo', mensParte);
        } else {
          // pago_mensual / pago / mensual / inscribir: los
          // demás tipos valoran 0 en montoCobradoCupOp y ya
          // quedaron fuera por el corte de monto.
          mensualMes += monto;
          final metodo = tipo == 'inscribir'
              ? '${payload['metodo_pago'] ?? 'efectivo'}'
              : '${payload['metodo'] ?? 'efectivo'}';
          sumarMetodoFoto(metodo, monto);
        }
      } catch (_) {
        // Contada, no tragada (patrón YB-TRA-08).
        noCalculadasDelta++;
      }
    }
    _registrarNoCalculadasCaja(
        noCalculadasDelta, 'fotoIngresosDashboard');
  } catch (_) {
    // Sin delta: los desgloses quedan solo de espejo
    // (degradación, no caída del panel).
  }
  final mes = sumaPref(pref);
  final diaDelMes = n.day;
  final diasMes = DateTime.utc(n.year, n.month + 1, 0).day;
  final porDiaMes = <String, double>{
    for (final e in porDia.entries)
      if (e.key.startsWith(pref)) e.key: e.value,
  };
  var mejorPeor = <String, Map<String, dynamic>>{};
  // 1.39 (G10-02, nº 85): mejor/peor se construyen SOLO sobre
  // días con ingreso (> 0). La sustitución canónica siembra
  // porDia[hoy] aunque valga 0, y el día 1 antes del primer
  // cobro el Panel pintaba «Mejor día: 01/… (0 CUP)»: un día
  // en cero no es el mejor día de nadie.
  final diasConIngreso =
      porDiaMes.entries.where((e) => e.value > 0).toList();
  if (diasConIngreso.isNotEmpty) {
    var mejor = diasConIngreso.first;
    var peor = diasConIngreso.first;
    for (final e in diasConIngreso) {
      if (e.value > mejor.value) mejor = e;
      if (e.value < peor.value) peor = e;
    }
    mejorPeor = {
      'mejor': {'dia': mejor.key, 'monto': mejor.value},
      'peor': {'dia': peor.key, 'monto': peor.value},
    };
  }
  const diasSem = ['Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb', 'Dom'];
  List<Map<String, dynamic>> serie(int diasAtras) => [
        for (var i = diasAtras; i >= 0; i--)
          () {
            final diaIso = sumarDiasIso(hoyIso, -i);
            final p = diaIso.split('-').map(int.parse).toList();
            final wd = DateTime.utc(p[0], p[1], p[2]).weekday;
            return <String, dynamic>{
              'dia': diasSem[wd - 1],
              'fecha': diaIso,
              'monto': porDia[diaIso] ?? 0.0,
            };
          }(),
      ];
  return (
    hoy: porDia[hoyIso] ?? 0.0,
    semana: sumaVentana(sumarDiasIso(hoyIso, -6), hoyIso),
    mes: mes,
    mesAnterior: sumaPref(prefAnt),
    proyeccion: diaDelMes < 1 ? 0.0 : mes / diaDelMes * diasMes,
    porMetodo: {
      'efectivo': efMetodo,
      'transferencia': trMetodo,
      // A3b-22: cajón separado, visible y reconciliable.
      'sin_metodo_valido': sinMetodoMetodo,
      'suplementos': supMes,
      'servicios': servMes,
    },
    porTipo: {
      'mensual': mensualMes,
      'diario': diarioMes,
      'suplementos': supMes,
      'servicios': servMes,
    },
    mejorPeor: mejorPeor,
    ultimos7: serie(6),
    ultimos30: serie(29),
  );
}

/// Ingresos de hoy (espejo `pagos` + diarios). v1.0.8.
Future<double> ingresosHoy() async {
  final hoy = _hoyIso();
  double t = 0;
  // Ronda 3-9 #2: Casa nunca suma en ingresos.
  final casas = await LocalDb.instance.idsCuentasCasa();
  // 1.23 (auditoría extra #6): lo anulado no es ingreso.
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  final pruebaF1A11_5 = await idsClientesDePrueba();
  for (final p
      in await LocalDb.instance.mirrorPorFecha('pagos', 'fecha', hoy, hoy)) {
    if (_esPagoCasa(p, casas)) continue;
    if (esPagoAnulado(p, anuladosCola)) continue;
    if (pruebaF1A11_5.contains((p['cliente_id'] as num?)?.toInt())) continue;
    t += (p['monto'] as num?)?.toDouble() ?? 0;
  }
  for (final d in await LocalDb.instance
      .mirrorPorFecha('pagos_diarios', 'fecha', hoy, hoy)) {
    t += (d['total'] as num?)?.toDouble() ?? 0;
  }
  for (final v in await ventasSuplementosCupVivas()) {
    if (fechaNegocioHabana(v['fecha']) == hoy) {
      t += totalVentaCup(v);
    }
  }
  // 1.49 (A3b-01): ventana de hoy (precorte con el mismo
  // criterio fechaNegocioHabana que el filtro del bucle).
  for (final v in await _servicioVentasNetas(
      desdeIso: hoy, hastaIso: hoy)) {
    if (fechaNegocioHabana(v['fecha']) == hoy) {
      t += _montoServicioVenta(v);
    }
  }
  return t;
}

/// Ingresos de los últimos 7 días (espejo `pagos` + diarios). v1.0.8.
Future<double> ingresosSemana() async {
  final hoyIso = _hoyIso();
  // (M2-A A9) resta de CALENDARIO (UTC, sumarDiasIso), no de
  // 24 h sobre la hora de pared: un cambio de horario dentro
  // de la ventana corría el «desde» un día.
  final desdeIso = sumarDiasIso(hoyIso, -6);
  double t = 0;
  // Ronda 3-9 #2: Casa nunca suma en ingresos.
  final casas = await LocalDb.instance.idsCuentasCasa();
  // 1.23 (auditoría extra #6): lo anulado no es ingreso.
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  final pruebaF1A11_6 = await idsClientesDePrueba();
  for (final p in await LocalDb.instance
      .mirrorPorFecha('pagos', 'fecha', desdeIso, hoyIso)) {
    if (_esPagoCasa(p, casas)) continue;
    if (esPagoAnulado(p, anuladosCola)) continue;
    if (pruebaF1A11_6.contains((p['cliente_id'] as num?)?.toInt())) continue;
    t += (p['monto'] as num?)?.toDouble() ?? 0;
  }
  for (final d in await LocalDb.instance
      .mirrorPorFecha('pagos_diarios', 'fecha', desdeIso, hoyIso)) {
    t += (d['total'] as num?)?.toDouble() ?? 0;
  }
  // v1.3.2 (Argón #5): incluir suplementos en CUP como en ingresosHoy/Mes.
  for (final v in await ventasSuplementosCupVivas()) {
    final dia = fechaNegocioHabana(v['fecha']);
    if (dia.isNotEmpty) {
      if (dia.compareTo(desdeIso) >= 0 && dia.compareTo(hoyIso) <= 0) {
        t += totalVentaCup(v);
      }
    }
  }
  // 1.49 (A3b-01): ventana de la semana (precorte con el
  // mismo criterio fechaNegocioHabana que el filtro del bucle).
  for (final v in await _servicioVentasNetas(
      desdeIso: desdeIso, hastaIso: hoyIso)) {
    final dia = fechaNegocioHabana(v['fecha']);
    if (dia.isNotEmpty) {
      if (dia.compareTo(desdeIso) >= 0 && dia.compareTo(hoyIso) <= 0) {
        t += _montoServicioVenta(v);
      }
    }
  }
  return t;
}

/// Pagos del período para desglose (v1.0.11).
/// periodo: 'hoy', 'semana', 'mes'. Devuelve lista con monto y método.
/// P-GES-04 (1.48, B01-P22): clasificación ÚNICA de un método
/// de pago crudo. El cobro mixto NO existe por regla de Jc:
/// lo que antes caía en una barra «Mixto» —y lo desconocido
/// caía en «Efectivo» por defecto— ahora se etiqueta
/// [ClaseMetodoPago.sinMetodoValido] y se enseña como tal.
enum ClaseMetodoPago { efectivo, transferencia, sinMetodoValido, sinCobro }

ClaseMetodoPago clasificarMetodoPago(Object? crudo) {
  final m = '${crudo ?? ''}'.trim().toLowerCase();
  // Sin método en la fila = legado en efectivo (la misma
  // regla que esPagoDiarioEfectivo: la UI vieja solo cobraba
  // en efectivo y no escribía método).
  if (m.isEmpty || m == 'efectivo') return ClaseMetodoPago.efectivo;
  if (m.contains('transfer')) return ClaseMetodoPago.transferencia;
  if (m == 'cortesia' || m == 'promo') return ClaseMetodoPago.sinCobro;
  return ClaseMetodoPago.sinMetodoValido;
}

/// 1.50 (A3b-22): métodos crudos ya avisados en bitácora
/// (una vez por valor y sesión): el origen de un método
/// desconocido se AUDITA, no se inventa como efectivo.
final Set<String> _metodosPagoDesconocidosAvisados = <String>{};

void auditarMetodoPagoDesconocido(Object? crudo) {
  final m = '${crudo ?? ''}'.trim();
  if (_metodosPagoDesconocidosAvisados.add(m)) {
    AppLog.aviso('negocio', 'metodo_pago_desconocido',
        d: 'metodo="$m": va al cajón sin_metodo_valido, '
            'no a efectivo');
  }
}

/// 1.50 (A3b-22): cajones de un desglose por método. Lo
/// desconocido va a su cajón PROPIO ([sinMetodoValido]),
/// visible y reconciliable, SIN sumarse a efectivo; la
/// cortesía/promo no es cobro y no suma (como el motor
/// P-GES-04). Antes los desgloses legacy hacían
/// `== 'transferencia'` y todo lo demás caía en efectivo:
/// un método desconocido inventaba efectivo en mano.
class CajonesMetodoPago {
  double efectivo = 0;
  double transferencia = 0;
  double sinMetodoValido = 0;

  void sumar(Object? metodoCrudo, double monto) {
    switch (clasificarMetodoPago(metodoCrudo)) {
      case ClaseMetodoPago.efectivo:
        efectivo += monto;
      case ClaseMetodoPago.transferencia:
        transferencia += monto;
      case ClaseMetodoPago.sinMetodoValido:
        sinMetodoValido += monto;
        auditarMetodoPagoDesconocido(metodoCrudo);
      case ClaseMetodoPago.sinCobro:
        break;
    }
  }
}

/// P-GES-04: resumen de pagos por método sobre filas ya
/// unificadas ({monto, metodo}) — la parte PURA del motor.
class ResumenPagosPorMetodo {
  double efectivo = 0;
  double transferencia = 0;
  double sinMetodoValido = 0;
  int nEfectivo = 0;
  int nTransferencia = 0;
  int nSinMetodoValido = 0;
  double get total => efectivo + transferencia + sinMetodoValido;
}

ResumenPagosPorMetodo resumenPagosPorMetodoFilas(
    List<Map<String, dynamic>> filas) {
  final r = ResumenPagosPorMetodo();
  for (final f in filas) {
    final monto = (f['monto'] as num?)?.toDouble() ?? 0;
    if (monto <= 0) continue;
    switch (clasificarMetodoPago(f['metodo'])) {
      case ClaseMetodoPago.efectivo:
        r.efectivo += monto;
        r.nEfectivo++;
      case ClaseMetodoPago.transferencia:
        r.transferencia += monto;
        r.nTransferencia++;
      case ClaseMetodoPago.sinMetodoValido:
        r.sinMetodoValido += monto;
        r.nSinMetodoValido++;
      case ClaseMetodoPago.sinCobro:
        break; // cortesía/promo: no es cobro, no suma ni cuenta.
    }
  }
  return r;
}

/// P-GES-04: EL motor de pagos por método (desde..hasta,
/// fechas ISO Habana). Los tres periodos de la pantalla
/// pasan por aquí — antes «Mes anterior» traía su propia
/// copia de las cuatro fuentes con sus propias cribas y su
/// propia clasificación (y lo desconocido caía a efectivo).
Future<ResumenPagosPorMetodo> resumenPagosPorMetodo(
        String desdeIso, String hastaIso) async =>
    resumenPagosPorMetodoFilas(
        await pagosEntreFechas(desdeIso, hastaIso));

Future<List<Map<String, dynamic>>> pagosDelPeriodo(
    String periodo) async {
  String desdeIso, hastaIso;
  final hoy = ahoraHabana();
  String iso(DateTime d) => '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
  if (periodo == 'hoy') {
    desdeIso = hastaIso = iso(hoy);
  } else if (periodo == 'semana') {
    // (M2-A A9) resta de calendario, como en ingresosSemana.
    desdeIso = sumarDiasIso(iso(hoy), -6);
    hastaIso = iso(hoy);
  } else {
    desdeIso =
        '${hoy.year.toString().padLeft(4, '0')}-${hoy.month.toString().padLeft(2, '0')}-01';
    // Ventana mensual ÚNICA del dashboard: el detalle del mes cubre
    // el mes completo, igual que la tarjeta «Este mes»
    // (ingresosMes). Antes cortaba en hoy y una fila con fecha
    // futura dentro del mes salía en la tarjeta pero no en su
    // detalle (panel 2026-10-21).
    hastaIso = iso(DateTime(hoy.year, hoy.month + 1, 0));
  }
  return pagosEntreFechas(desdeIso, hastaIso);
}

/// Las filas unificadas de ingresos (pagos + diarios +
/// suplementos CUP + servicios) entre dos fechas ISO: la
/// fuente de [pagosDelPeriodo] y de [resumenPagosPorMetodo].
Future<List<Map<String, dynamic>>> pagosEntreFechas(
    String desdeIso, String hastaIso) async {
  final out = <Map<String, dynamic>>[];
  // Cada fila lleva su ORIGEN ('pago' | 'diario' | 'suplemento' |
  // 'servicios') para que el detalle del dashboard haga una partición
  // real: antes diarios y suplementos viajaban plegados como
  // metodo='efectivo' y el detalle los sumaba dos veces
  // (panel 2026-10-21).
  // v1.3.4 (ítem 2): mirrorPorFecha usa la columna indexada `fecha`
  // para el espejo `pagos` (misma semántica que el filtro en Dart).
  // Ronda 3-9 #2: Casa nunca suma en ingresos.
  // Argón 1.25 MEDIA: tampoco suman los pagos cuya
  // anulación sigue en cola — el resto de funciones
  // financieras ya lo cruzaba y este detalle (y
  // PagosPorMetodo, que lo consume) quedaba inflado
  // hasta que el servidor procesaba la baja.
  final casas = await LocalDb.instance.idsCuentasCasa();
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  final pruebaF1A11_4 = await idsClientesDePrueba();
  for (final p in await LocalDb.instance
      .mirrorPorFecha('pagos', 'fecha', desdeIso, hastaIso)) {
    if (_esPagoCasa(p, casas)) continue;
    if (esPagoAnulado(p, anuladosCola)) continue;
    if (pruebaF1A11_4.contains((p['cliente_id'] as num?)?.toInt())) continue;
    out.add({
      'monto': (p['monto'] as num?)?.toDouble() ?? 0,
      'metodo': '${p['metodo'] ?? 'efectivo'}',
      'origen': 'pago',
    });
  }
  // v1.0.16: incluir pagos diarios (antes se excluían del desglose)
  for (final d in await LocalDb.instance.allMirror('pagos_diarios')) {
    final dia = fechaNegocioHabana(d['fecha']);
    if (dia.isNotEmpty) {
      if (dia.compareTo(desdeIso) >= 0 &&
          dia.compareTo(hastaIso) <= 0) {
        out.add({
          'monto': (d['total'] as num?)?.toDouble() ?? 0,
          // Argón Dinero #6: el método REAL de la fila (un diario
          // por transferencia no es efectivo).
          'metodo': esPagoDiarioEfectivo(d)
              ? 'efectivo'
              : 'transferencia',
          'origen': 'diario',
        });
      }
    }
  }
  // v1.3.2 (Argón #5): incluir suplementos en CUP en el desglose.
  for (final v in await ventasSuplementosCupVivas()) {
    final dia = fechaNegocioHabana(v['fecha']);
    if (dia.isNotEmpty) {
      if (dia.compareTo(desdeIso) >= 0 &&
          dia.compareTo(hastaIso) <= 0) {
        out.add({
          'monto': totalVentaCup(v),
          // Argón Dinero #6: método real de la venta.
          'metodo': '${v['metodo'] ?? 'efectivo'}',
          'origen': 'suplemento',
        });
      }
    }
  }
  // Argón stats MEDIO (dashboard): Servicios (dosis y agua) como
  // origen propio; sin esto el detalle no sumaba la tarjeta.
  // 1.49 (A3b-01): ventana del período (precorte con el mismo
  // criterio fechaNegocioHabana que el filtro del bucle).
  for (final v in await _servicioVentasNetas(
      desdeIso: desdeIso, hastaIso: hastaIso)) {
    final dia = fechaNegocioHabana(v['fecha']);
    if (dia.isNotEmpty) {
      if (dia.compareTo(desdeIso) >= 0 &&
          dia.compareTo(hastaIso) <= 0) {
        out.add({
          'monto': _montoServicioVenta(v),
          // Argón Dinero #6: método real de la venta.
          'metodo': '${v['metodo'] ?? 'efectivo'}',
          'origen': 'servicios',
        });
      }
    }
  }
  return out;
}

/// Ingresos por día de los últimos 7 días (v1.0.8).
/// Devuelve lista de {dia: 'Lun', fecha: 'YYYY-MM-DD', monto: 123.0}
/// ordenada de más antiguo a hoy. La `fecha` la necesita el gráfico
/// del dashboard para abrir el detalle del día tocado (sin ella, la
/// vista de 7 días lanzaba un TypeError al tocar una barra; la de
/// 30 días ya la traía).
/// v1.0.16: usa ingresosPorDia() centralizado (incluye pagos diarios).
Future<List<Map<String, dynamic>>> ingresosUltimos7Dias() async {
  // 1.36 H-C3 (136-1064, GF-102): sumarDiasIso, no Duration.
  final hoyIso = _hoyIso();
  const diasSem = ['Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb', 'Dom'];
  final porDia = await ingresosPorDia(
      desdeIso: sumarDiasIso(hoyIso, -6), hastaIso: hoyIso);
  final resultado = <Map<String, dynamic>>[];
  for (int i = 6; i >= 0; i--) {
    final diaIso = sumarDiasIso(hoyIso, -i);
    final d = fechaIsoEstricta(diaIso)!;
    resultado.add({
      'dia': diasSem[d.weekday - 1],
      'fecha': diaIso,
      'monto': porDia[diaIso] ?? 0.0,
    });
  }
  return resultado;
}

/// Nº de clientes activos. v1.0.8.
/// 1.39 (G10-08, nº 87): las cuentas de prueba no cuentan (la
/// lista _activos NO se filtra: la comparten Directorio,
/// ficha, caja y nómina, que no se tocan; la exclusión va en
/// cada contador de exhibición).
Future<int> activosCount() async =>
    (await _activos()).where((c) => !esClienteDePrueba(c)).length;

/// Inscripciones del mes calendario actual.
Future<int> inscripcionesMes() => _altasDelMes();

/// Inscripciones del mes agrupadas por entrenador (v1.0.7).
/// Devuelve lista de {nombre, cantidad}.
/// Inscripciones del mes [prefMes] ('AAAA-MM'; por defecto el
/// mes en curso) agrupadas por entrenador.
Future<List<Map<String, dynamic>>> inscripcionesPorEntrenador(
    {String? prefMes}) async {
  final n = ahoraHabana();
  final pref = prefMes ??
      '${n.year.toString().padLeft(4, '0')}-'
          '${n.month.toString().padLeft(2, '0')}';
  final porEntrenador = <String, int>{};
  for (final cl in await LocalDb.instance.allMirror('clientes')) {
    if (esClienteEliminado(cl)) continue; // v1.8.0: no es persona
    // F1A-11: ni prueba, y desde la fuente canónica de alta.
    if (esClienteDePrueba(cl)) continue;
    if (fechaAltaCliente(cl).startsWith(pref)) {
      final nombre =
          (cl['registrado_por_nombre'] as String?)?.trim() ?? 'Desconocido';
      porEntrenador[nombre] = (porEntrenador[nombre] ?? 0) + 1;
    }
  }
  final lista = porEntrenador.entries
      .map((e) => {'nombre': e.key, 'cantidad': e.value})
      .toList();
  lista.sort((a, b) =>
      ((b['cantidad'] as int)).compareTo((a['cantidad'] as int)));
  return lista;
}

/// Nº de morosos: clientes activos con pagado_hasta anterior a hoy
/// O que nunca pagaron (pagado_hasta NULL).
/// v1.7.0: la Cuenta a la Casa no es morosa (no debe nada).
/// Yunque Exhaustivo 1.37 (X3-02): el nunca-pagado cuenta como
/// moroso, el MISMO criterio que atrasados(masDe30: false) y el
/// Directorio ya usaban — en la base morosos() lo excluía y el
/// Dashboard lo contaba «al día» (alDia = activos − morosos) el
/// mismo día en que Listas lo enseñaba atrasado.
Future<int> morosos() async {
  final hoy = _hoyIso();
  final congelados = await _congeladosEnCurso();
  var c = 0;
  for (final cl in await _activos()) {
    if (esCuentaCasa(cl)) continue;
    // 1.39 (nº 87): una cuenta de prueba vencida no es un moroso.
    if (esClienteDePrueba(cl)) continue;
    // Yunque B (YB-FLU-01): en pausa no es moroso.
    if (_enPausa(cl, congelados)) continue;
    final ph = pagadoHastaTexto(cl['pagado_hasta']);
    if (ph == null || ph.compareTo(hoy) < 0) c++;
  }
  return c;
}

/// 1.23 (Delta Argón 4ª#3): activos y morosos de UNA sola
/// lectura del padrón activo, con los predicados EXACTOS de
/// [activosCount] y [morosos] (AdminScreen los pedía por
/// separado y el padrón se escaneaba dos veces).
Future<({int activos, int morosos})> resumenActivosMorosos() async {
  final lista = await _activos();
  final hoy = _hoyIso();
  final congelados = await _congeladosEnCurso();
  var mor = 0;
  for (final cl in lista) {
    if (esCuentaCasa(cl)) continue;
    // 1.39 (nº 87): la cuenta de prueba tampoco es morosa aquí
    // (gemela de morosos(): los predicados deben seguir siendo
    // exactos entre ambas).
    if (esClienteDePrueba(cl)) continue;
    // Yunque B (YB-FLU-01): en pausa no es moroso (sí sigue
    // contando como activo: la pausa no lo da de baja).
    if (_enPausa(cl, congelados)) continue;
    final ph = pagadoHastaTexto(cl['pagado_hasta']);
    // X3-02: el mismo predicado que morosos() — el
    // nunca-pagado (pagado_hasta NULL) también es moroso.
    if (ph == null || ph.compareTo(hoy) < 0) mor++;
  }
  // 1.39 (nº 87): activos con el predicado exacto de
  // activosCount() — sin cuentas de prueba.
  return (
    activos: lista.where((c) => !esClienteDePrueba(c)).length,
    morosos: mor
  );
}

/// Gastos del espejo, ordenados por fecha descendente.
/// Ops 'gasto' pendientes de sync (1.15, Panel A6): se ven en la
/// lista y en el total del día sin esperar al pull; al llegar el
/// espejo, la op ya no está pendiente y no hay duplicado. El id es
/// negativo temporal (rowid de la cola) para no chocar con ids del
/// espejo.
/// (M2-A A7) monto de un gasto leído con tolerancia: la fila
/// puede traerlo como texto ('1500') y el cast duro
/// `(g['monto'] as num?)` reventaba FUERA de todo try — la
/// pantalla de Gastos se quedaba en spinner y el grupo de
/// cifras del Dashboard caía entero por UNA fila sucia.
double _montoGastoTolerante(dynamic v) {
  if (v is num) return v.toDouble();
  if (v is String) {
    return double.tryParse(v.trim().replaceAll(',', '.')) ?? 0;
  }
  return 0;
}

/// 1.29 (Oleada 2, D-A1), PURO: normaliza el nombre de
/// autor de un gasto para compararlo: recorta espacios,
/// retira el sufijo «(APK)» con el que algunos caminos
/// anotan el origen y pasa a minúsculas. El servidor
/// publica el autor del gasto como NOMBRE (sync.py lo
/// resuelve desde sync_devices por telegram_id y el
/// puente lo baja así al espejo), así que la autoría de
/// los gastos del espejo se compara por nombre
/// normalizado, jamás por telegram_id contra un texto.
String normalizarNombreAutorGasto(String nombre) {
  var s = nombre.trim();
  s = s.replaceAll(RegExp(r'\s*\(apk\)\s*$', caseSensitive: false), '');
  return s.trim().toLowerCase();
}

/// 1.29 (Oleada 2, D-A1): el predicado ÚNICO de autoría
/// de gastos, compartido por [_gastosPendientes] y
/// [gastosTodos]. Devuelve los dos predicados ya
/// resueltos contra la sesión y el directorio del pull:
///
/// - `opEsMia(sello)`: la op de la cola es mía si soy el
///   dueño o su sello `telegram_id` — la columna ENTERA
///   que queueOp selló al encolar — es el mío. Sin
///   cambios: el sello de la cola SÍ es un id.
/// - `espejoEsMio(fila)`: la fila del espejo es mía si
///   soy el dueño; si su `registrado_por` trae forma de
///   id (filas viejas), se compara como id; si trae
///   NOMBRE — la forma real de producción — se compara
///   contra MI nombre canónico, resuelto desde MI
///   telegram_id contra el directorio `usuarios_apk`
///   ([nombresCanonEntrenadores]).
///
/// Reglas H-04 de Argón que este predicado impone:
/// - PROHIBIDO caer al nombre de exhibición de la
///   sesión (displayName): lo edita el propio usuario y
///   permitiría ver los gastos de otro poniéndose su
///   nombre. Solo manda el nombre que el DIRECTORIO
///   asocia a mi telegram_id (app_metadata, no
///   editable por el usuario).
/// - Fail-closed en arranque en frío: con sesión pero
///   sin nombre resuelto (directorio vacío o sin mi
///   fila), el espejo devuelve CERO filas; mis
///   pendientes se siguen viendo por su sello entero.
///   Jamás se compara el nombre contra '' (un autor
///   vacío no es «mío»).
/// - Sin sesión legible (telegram_id nulo; los tests
///   sin login) se conserva la semántica histórica de
///   H4 (id nulo == id nulo).
///
/// Acceso defensivo (patrón de queueOp): sin Supabase
/// inicializado la identidad es nula y la comparación
/// de sellos se comporta como siempre; AuthService no
/// debe tumbar una lectura de dinero.
Future<
    ({
      bool Function(dynamic sello) opEsMia,
      bool Function(Map<String, dynamic> fila) espejoEsMio,
    })> _filtroGastos() async {
  var esDueno = false;
  int? miTid;
  try {
    esDueno = AuthService().isOwner;
    miTid = AuthService().telegramId;
  } catch (_) {}
  final miNombre = (esDueno || miTid == null)
      ? null
      : (await nombresCanonEntrenadores())[miTid];
  final miNombreNorm =
      miNombre == null ? null : normalizarNombreAutorGasto(miNombre);
  bool opEsMia(dynamic sello) =>
      esDueno || LocalDb.normalizarTelegramId(sello) == miTid;
  bool espejoEsMio(Map<String, dynamic> g) {
    if (esDueno) return true;
    final regTid = LocalDb.normalizarTelegramId(g['registrado_por']);
    if (miTid == null) return regTid == null;
    if (regTid != null) return regTid == miTid;
    if (miNombreNorm == null || miNombreNorm.isEmpty) return false;
    return normalizarNombreAutorGasto('${g['registrado_por'] ?? ''}') ==
        miNombreNorm;
  }

  return (opEsMia: opEsMia, espejoEsMio: espejoEsMio);
}

/// F1A-16 (1.48): predicado tolerante ÚNICO de gasto anulado —
/// la marca del espejo puede bajar como 1, true o '1' (el patrón
/// de la casa para flags de espejo); gastosDe/gastosDelMes solo
/// miraban `== true`.
bool esGastoAnulado(Map<String, dynamic> g) {
  final a = g['anulado'];
  return a == 1 || a == true || a == '1';
}

Future<List<Map<String, dynamic>>> _gastosPendientes(
    {({bool Function(dynamic) opEsMia,
      bool Function(Map<String, dynamic>) espejoEsMio})? filtroPre,
    List<Map<String, dynamic>>? espejoPre}) async {
  final out = <Map<String, dynamic>>[];
  final db = await LocalDb.instance.db;
  // Ajuste Argón 1.28 (hallazgo #4): aislamiento por autor
  // (Decisión de Criterio #2: cada entrenador ve SOLO sus
  // gastos; el dueño, todos). La cola ops_queue NO se
  // purga al cambiar de sesión (una op sin subir es
  // trabajo que no puede perderse), así que en un
  // teléfono compartido las ops de gasto de otro usuario
  // quedaban visibles aquí hasta sincronizar. El autor
  // de la op es la columna telegram_id que queueOp selló
  // al encolar; el del espejo, su registrado_por. Sin
  // sesión (tests) ambas sellos son nulos y la comparación
  // nulo==nulo conserva el comportamiento histórico.
  // 1.29 (Oleada 2, D-A1): los dos sellos NO tienen la
  // misma forma — el de la cola es un telegram_id entero
  // y el del espejo es el NOMBRE del autor — así que la
  // autoría la decide el predicado único [_filtroGastos]
  // (opEsMia para la cola, espejoEsMio para el espejo).
  // 1.49 S-A3 (A3b-07): el llamador que ya resolvió el filtro
  // y/o leyó el espejo los pasa (gastosTodos lo hacía y esta
  // función los re-resolvía y re-leía enteros).
  final filtro = filtroPre ?? await _filtroGastos();
  bool gastoEsMio(dynamic selloAutor) => filtro.opEsMia(selloAutor);
  // Argón Dinero #4: también 'enviada' (en vuelo o retenida),
  // cruzando contra el espejo por (fecha, concepto, monto): la
  // tabla gastos no lleva op_uuid. Sin el cruce, un gasto ya
  // bajado se contaría dos veces; sin 'enviada', desaparecía
  // de los totales mientras el sync confirmaba.
  // (M2-A A7) el cruce es por MULTIPLICIDAD, no por conjunto:
  // con clave en un Set, un segundo gasto legítimo idéntico a
  // uno ya espejado (mismo día, concepto y monto: dos pomos de
  // agua iguales) desaparecía de la lista hasta sincronizar.
  // Cada op pendiente consume UNA ocurrencia del espejo. La
  // fecha se normaliza en ambos lados con fechaNegocioHabana.
  final conteoEspejo = <String, int>{};
  for (final g in espejoPre ?? await LocalDb.instance.allMirror('gastos')) {
    // Ajuste Argón 1.28 (hallazgo #4): el cruce solo
    // consume ocurrencias del PROPIO espejo visible: un
    // gasto espejado de otro autor no puede «tragarse»
    // un pendiente mío gemelo (misma fecha/concepto/
    // monto) ni el mío el suyo.
    // 1.29 (D-A1): «propio» en el espejo se decide por
    // el predicado de nombre/id de [_filtroGastos], no
    // por el sello entero de la cola: con el sello, una
    // fila espejo con autor en texto nunca contaba como
    // propia y la op gemela de otro entrenador podía
    // consumir la ocurrencia de la mía.
    if (!filtro.espejoEsMio(g)) continue;
    // F1A-16: una fila ANULADA no consume la ocurrencia de un
    // gasto nuevo idéntico (lo descartaba como «ya espejado»).
    if (esGastoAnulado(g)) continue;
    final clave = '${fechaNegocioHabana(g['fecha'])}|${g['concepto']}|'
        '${_montoGastoTolerante(g['monto'])}';
    conteoEspejo[clave] = (conteoEspejo[clave] ?? 0) + 1;
  }
  final rows = await db.rawQuery(
      "SELECT rowid, payload, telegram_id FROM ops_queue WHERE tipo = 'gasto' AND estado IN ('pendiente', 'enviada', 'error')");
  for (final r in rows) {
    // Ajuste Argón 1.28 (hallazgo #4): la op de gasto de
    // OTRO autor no entra ni en la lista ni en los
    // totales de este usuario.
    if (!gastoEsMio(r['telegram_id'])) continue;
    try {
      final p = jsonDecode(r['payload'] as String) as Map<String, dynamic>;
      final clave = '${fechaNegocioHabana(p['fecha'])}|${p['concepto'] ?? ''}|'
          '${_montoGastoTolerante(p['monto'])}';
      final quedan = conteoEspejo[clave] ?? 0;
      if (quedan > 0) {
        conteoEspejo[clave] = quedan - 1;
        continue;
      }
      out.add({
        'id': -((r['rowid'] as num?)?.toInt() ?? 0),
        'fecha': '${p['fecha'] ?? ''}',
        'concepto': '${p['concepto'] ?? ''}',
        'monto': _montoGastoTolerante(p['monto']),
        // 1.45 (GASTOS-AVISO-RENTA): la proyección
        // llevaba solo id/fecha/concepto/monto y la
        // fila recién registrada se pintaba «Otros ·
        // Efectivo» hasta que el espejo bajaba — y el
        // aviso de fijos no veía la renta pendiente
        // (busca categoria == 'Renta' sobre la lista
        // fusionada). El payload de la op SÍ trae los
        // tres campos: se proyectan tal cual.
        'categoria': p['categoria'],
        'metodo': p['metodo'],
        'nota': p['nota'],
        'pendiente_sync': 1,
      });
    } catch (_) {}
  }
  return out;
}

Future<List<Map<String, dynamic>>> gastosTodos() async {
  final espejo = await LocalDb.instance.allMirror('gastos');
  // Ajuste Argón 1.28 (hallazgo #4): la vista de gastos
  // filtra el espejo por autor cuando quien mira no es
  // el dueño (Decisión de Criterio #2). El dueño sigue
  // viendo todos.
  // 1.29 (Oleada 2, D-A1): el filtro anterior comparaba
  // `registrado_por` como telegram_id, pero el servidor
  // lo publica como NOMBRE: la comparación daba siempre
  // «no es mío» y al entrenador se le ocultaban TODOS
  // sus gastos ya sincronizados. Manda el predicado
  // único de [_filtroGastos] (nombre canónico desde el
  // telegram_id contra el directorio del pull;
  // fail-closed sin directorio; sin fallback al nombre
  // de exhibición).
  final filtro = await _filtroGastos();
  final rows = espejo.where(filtro.espejoEsMio).toList();
  // A3b-07: los pendientes reutilizan ESTE filtro y ESTE espejo.
  rows.addAll(await _gastosPendientes(filtroPre: filtro, espejoPre: espejo));
  rows.sort((a, b) => '${b['fecha']}'.compareTo('${a['fecha']}'));
  return rows;
}

/// Total de gastos de un día (fecha ISO yyyy-MM-dd).
Future<double> gastosDe(String fechaIso) async {
  double t = 0;
  // 1.36 H-C3 (136-1073, GF-112): el espejo también pasa
  // por espejoEsMio (antes solo la cola): un entrenador
  // sumaba gastos ajenos en su día y su neto.
  final filtroG = await _filtroGastos();
  for (final g in await LocalDb.instance.allMirror('gastos')) {
    if (!filtroG.espejoEsMio(g)) continue;
    // 1.44 (G-04): un gasto anulado no cuenta en ningún total.
    if (esGastoAnulado(g)) continue;
    if ('${g['fecha'] ?? ''}'.length >= 10 &&
        fechaNegocioHabana(g['fecha']) == fechaIso) {
      t += _montoGastoTolerante(g['monto']);
    }
  }
  for (final g in await _gastosPendientes()) {
    if ('${g['fecha'] ?? ''}'.length >= 10 &&
        fechaNegocioHabana(g['fecha']) == fechaIso) {
      t += _montoGastoTolerante(g['monto']);
    }
  }
  return t;
}

/// Total de gastos del mes [pref] ('YYYY-MM').
/// Contrato: todos los montos son CUP; desde la 1.44 (G-04)
/// los gastos ANULADOS no cuentan (misma regla que el
/// resumen_dinero del bot, aplicada en el mismo cambio).
/// Alimenta el «Neto del mes (CUP)» del dashboard
/// (ingresos − gastos).
Future<double> gastosDelMes(String pref) async {
  double t = 0;
  // 1.36 H-C3 (136-1073, GF-112): espejoEsMio también aquí.
  final filtroG = await _filtroGastos();
  for (final g in await LocalDb.instance.allMirror('gastos')) {
    if (!filtroG.espejoEsMio(g)) continue;
    if (esGastoAnulado(g)) continue;
    if (fechaNegocioHabana(g['fecha']).startsWith(pref)) {
      t += _montoGastoTolerante(g['monto']);
    }
  }
  // Auditoría 1.21 B-04: sumar también las ops gasto aún sin
  // sincronizar, como ya hace gastosDe (día) — sin esto el
  // «Neto del mes» se sobreestimaba en los gastos registrados
  // offline que aún no bajaron al espejo.
  for (final g in await _gastosPendientes()) {
    if (fechaNegocioHabana(g['fecha']).startsWith(pref)) {
      t += _montoGastoTolerante(g['monto']);
    }
  }
  return t;
}

/// Cobrado hoy por método (cierre de caja): {efectivo,
/// transferencia, sin_metodo_valido} (A3b-22).
Future<Map<String, double>> cobradoHoyPorMetodo(
    {int? soloTelegramId,
    bool excluirProtegidos = false,
    bool excluirPrueba = false}) async {
  final hoy = _hoyIso();
  double ef = 0, tr = 0;
  // A3b-22: cajón de métodos desconocidos de esta foto.
  final cajE = CajonesMetodoPago();
  void sumarMetodoE(Object? crudo, double monto) {
    final antesEf = cajE.efectivo, antesTr = cajE.transferencia;
    cajE.sumar(crudo, monto);
    ef += cajE.efectivo - antesEf;
    tr += cajE.transferencia - antesTr;
  }
  // B-03: uuids ya espejados, para el cruce con la cola de abajo.
  final uuidsEspejo = <String>{};
  void notaUuid(Map<String, dynamic> fila) {
    final u = fila['op_uuid'];
    if (u != null) uuidsEspejo.add('$u');
  }

  // 1.23 (auditoría extra #6): lo anulado no es cobrado de hoy.
  final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
  // Yunque 1.36 (C1-02): la Casa tampoco es cobrado de hoy
  // (miTurnoHoy la excluye desde ARG136-03; este bucle no lo
  // hacía y el desglose por método se inflaba frente al
  // «Cobrado hoy» de la misma pantalla).
  final casasMetodo = await LocalDb.instance.idsCuentasCasa();
  // 1.39 (G10-06, nº 86): exclusiones SOLO a petición del
  // llamante (Mi Día): los totales de esa pantalla excluyen lo
  // que sus listas ya excluyen — protegidos (para el no-dueño)
  // y cuentas de prueba — para que el titular no sume cobros
  // que la lista no enseña. Sin banderas (Caja, principal) el
  // comportamiento es el de siempre: la caja NO se filtra.
  var idsExcluidosTotales = const <int>{};
  if (excluirProtegidos || excluirPrueba) {
    final ids = <int>{};
    for (final c in await LocalDb.instance.allMirror('clientes')) {
      final id = (c['id'] as num?)?.toInt();
      if (id == null) continue;
      if (excluirProtegidos && clienteEstaProtegido(c)) ids.add(id);
      if (excluirPrueba && esClienteDePrueba(c)) ids.add(id);
    }
    idsExcluidosTotales = ids;
  }
  // v1.3.6: propagar el filtro por entrenador (usa columna indexada).
  for (final p
      in await LocalDb.instance.pagosDelDia(hoy, soloTelegramId: soloTelegramId)) {
    notaUuid(p);
    if (esPagoAnulado(p, anuladosCola)) continue;
    if (_esPagoCasa(p, casasMetodo)) continue;
    final cidPago = (p['cliente_id'] as num?)?.toInt();
    if (cidPago != null && idsExcluidosTotales.contains(cidPago)) {
      continue;
    }
    final m = (p['monto'] as num?)?.toDouble() ?? 0;
    sumarMetodoE(p['metodo'], m);
  }
  // v1.3.6 (Argón): filtro SQL + verificación de normalización.
  // 1.50 (A3a-21): sin precorte SQL crudo (doctrina F1A-22):
  // _diariosEspejoDe lee la tabla y filtra normalizado en Dart;
  // la verificación de abajo se queda como residual.
  final diarios = await _diariosEspejoDe(soloTelegramId);
  for (final d in diarios) {
    notaUuid(d);
    if (soloTelegramId != null &&
        LocalDb.normalizarTelegramId(d['registrado_por']) !=
            soloTelegramId) {
      continue;
    }
    // (M2-A A9) «hoy» ÚNICO: la fecha de negocio Habana, como
    // en ingresosHoy — antes este cierre comparaba el substring
    // crudo y cerca de medianoche (fechas con zona UTC) el
    // cobrado del cierre y los ingresos del Panel no cubrían
    // el mismo día. Sin zona, fechaNegocioHabana devuelve la
    // fecha escrita: idéntico al substring de antes.
    if (fechaNegocioHabana(d['fecha']) == hoy) {
      // 1.15-turnos (#5): un diario por transferencia va directo
      // a la cuenta del dueño, no al efectivo en mano.
      if (esPagoDiarioEfectivo(d)) {
        ef += (d['total'] as num?)?.toDouble() ?? 0;
      } else {
        tr += (d['total'] as num?)?.toDouble() ?? 0;
      }
    }
  }
  // v1.3.2 (Argón #5): suplementos en CUP van a efectivo.
  // 1.15-turnos (#5): ANTES no se filtraba por entrenador y el
  // arqueo de uno sumaba las ventas de los demás.
  for (final v in await ventasSuplementosCupVivas()) {
    notaUuid(v);
    if (soloTelegramId != null &&
        LocalDb.normalizarTelegramId(v['registrado_por']) !=
            soloTelegramId) {
      continue;
    }
    // 1.39 (Hydrogen H1-03, confirmado en adjudicación): la
    // exclusión del nº 86 también manda en el espejo — sin
    // banderas el conjunto está vacío y nada cambia (la caja
    // no se filtra); con banderas, la venta ya espejada de
    // un protegido/prueba salía del total igual que salía
    // en la cola y en pagos.
    if (idsExcluidosTotales
        .contains((v['cliente_id'] as num?)?.toInt())) {
      continue;
    }
    // (M2-A A9) «hoy» único (ver el bucle de diarios).
    // F1A-10 (1.48): la fila del ESPEJO sí trae su método real —
    // una venta por transferencia cierra como transferencia, no
    // como efectivo en gaveta (la regla «efectivo» es solo para
    // la op en cola, que no captura método: P-GES-04).
    if (fechaNegocioHabana(v['fecha']) == hoy) {
      if (esVentaSuplementoTransferencia(v)) {
        tr += totalVentaCup(v);
      } else {
        ef += totalVentaCup(v);
      }
    }
  }
  // v1.8.0: servicios del día por método (Casa fuera: precio 0).
  // 1.15-turnos (#5): la gaveta es del RESPONSABLE del efectivo,
  // no de quien registró la venta.
  // v61 (P1): NO se precorta por la columna fecha a propósito —
  // el desglose por método necesita igualmente todas las filas
  // del día. (M2-A A9) El día se compara por fechaNegocioHabana
  // (la definición única de «hoy»), no por substring crudo.
  // G#9 (Hy4): la fuente es el neteo GLOBAL
  // (_servicioVentasNetas), como en el dashboard: el reverso
  // nace con fecha de hoy y cantidad negativa, y sumarlo tal
  // cual dejaba un negativo suelto en el cierre del día (la
  // venta era de otro día) — diferencia falsa de arqueo con
  // neto entre días cero. Neteada la pareja, ninguno de los
  // dos días la cuenta.
  for (final v in await _servicioVentasNetas()) {
    notaUuid(v);
    if (soloTelegramId != null) {
      final resp =
          LocalDb.normalizarTelegramId(v['responsable_efectivo_id']) ??
              LocalDb.normalizarTelegramId(v['registrado_por']);
      if (resp != soloTelegramId) continue;
    }
    if (fechaNegocioHabana(v['fecha']) != hoy) continue;
    if (LocalDb.intTol(v['casa']) == 1) continue;
    // 1.39 (Hydrogen H1-03): la misma exclusión del nº 86
    // en el espejo de servicios (la fila siempre trae su
    // cliente); sin banderas el conjunto está vacío.
    if (idsExcluidosTotales
        .contains((v['cliente_id'] as num?)?.toInt())) {
      continue;
    }
    final monto = ((v['precio_unitario'] as num?)?.toDouble() ?? 0) *
        ((v['cantidad'] as num?)?.toDouble() ?? 0);
    sumarMetodoE(v['metodo'], monto);
  }
  // 1.23 (Delta Argón 5ª#6): cruce con la cola — hasta ahora el
  // cierre de caja solo veía el espejo, y un cobro offline no
  // aparecía en el «Neto hoy» hasta sincronizar (los gastos sí
  // cruzaban su cola: asimetría). Mismo patrón B-03 que
  // miTurnoHoy: pendingOpsLectura() + descarte por uuidsEspejo,
  // y el método se atribuye DESDE EL PAYLOAD (el resultado va
  // partido por método). En la cola se usa el criterio de
  // miTurnoHoy (fecha del payload con fallback a creada_ts,
  // por día de negocio), el mismo «hoy» de los bucles espejo.
    var noCalculadasMetodo = 0;
  // 1.49 S-A3 (A3a-06): precios leídos UNA vez para
  // todo el bucle (antes: preciosVigentes() por op).
  final preciosOpsA3a06 = await preciosVigentes();
  for (final op in await LocalDb.instance.pendingOpsLectura()) {
    if (uuidsEspejo.contains('${op['op_uuid']}')) continue;
    // F1A-10 (1.48): en venta_servicio la gaveta es del RESPONSABLE
    // del efectivo del payload, no de quien encola (como en el
    // bucle espejo de esta función, pendienteEntrega y
    // conteoPagosDia): el filtro por entrenador se resuelve tras
    // decodificar el payload de ese tipo; el resto, por autor.
    final esServicioCola = '${op['tipo']}' == 'venta_servicio';
    if (soloTelegramId != null &&
        !esServicioCola &&
        LocalDb.normalizarTelegramId(op['telegram_id']) !=
            soloTelegramId) {
      continue;
    }
    try {
      final payload =
          jsonDecode(op['payload'] as String) as Map<String, dynamic>;
      if (soloTelegramId != null && esServicioCola) {
        final benef = LocalDb.normalizarTelegramId(
                payload['responsable_efectivo_id']) ??
            LocalDb.normalizarTelegramId(op['telegram_id']);
        if (benef != soloTelegramId) continue;
      }
      // 1.39 (nº 86): la misma exclusión sobre la op en cola
      // cuando el payload trae el cliente a la vista.
      final cidCrudo = payload['cliente_id'];
      final cidOp = cidCrudo is num
          ? cidCrudo.toInt()
          : (cidCrudo is String ? int.tryParse(cidCrudo) : null);
      if (cidOp != null && idsExcluidosTotales.contains(cidOp)) {
        continue;
      }
      var fechaOp = (payload['fecha'] as String?) ?? '';
      if (fechaOp.length < 10) {
        fechaOp = '${op['creada_ts'] ?? ''}';
      }
      if (fechaNegocioHabana(fechaOp) != hoy) continue;
      final tipo = '${op['tipo']}';
      // Cierre 1.23 (D-02): si el espejo ya refleja el saldo de
      // este fiado, el bucle espejo de ventas ya sumó la venta
      // (marcarFiadoSaldado pone es_fiado=0 y la fecha del
      // cobro); sumar también la op contaría el cobro dos veces.
      if (tipo == 'saldar_fiado_suplemento' &&
          await _fiadoDeOpYaSaldadoEnEspejo(payload)) {
        continue;
      }
      final monto = await montoCobradoCupOpConPrecios(op, preciosOpsA3a06);
      if (monto <= 0) continue;
      // Paridad con los bucles espejo de arriba: inscribir/
      // inscripción+venta leen su método de 'metodo_pago'; el
      // resto, de 'metodo'.
      // 1.50 (A3b-21): la venta_suplemento en cola TAMBIÉN lee
      // metodo_pago (el payload lo trae desde P-GES-04): el
      // 'efectivo' fijo de v1.3.2 clasificaba mal las ventas
      // por transferencia hasta sincronizar.
      final metodo = (tipo == 'inscribir' ||
              tipo == 'inscripcion_venta_suplemento' ||
              tipo == 'venta_suplemento')
          ? '${payload['metodo_pago'] ?? 'efectivo'}'
          : '${payload['metodo'] ?? 'efectivo'}';
      sumarMetodoE(metodo, monto);
    } catch (_) {
      // Yunque B (YB-TRA-08): contada, no tragada.
      noCalculadasMetodo++;
    }
  }
  _registrarNoCalculadasCaja(noCalculadasMetodo, 'cobradoHoyPorMetodo');
  return {
    'efectivo': ef,
    'transferencia': tr,
    // A3b-22: cajón separado, visible y reconciliable.
    'sin_metodo_valido': cajE.sinMetodoValido,
  };
}

/// Comparación de precios en centavos enteros (candado (a) de auditoría,
/// B3/C-Auditoría): evita los falsos positivos/negativos del double
/// (p. ej. 0.1 + 0.2). Dos precios "iguales" en centavos no difieren.
bool precioDifiereEnCentavos(double a, double b) =>
    (a * 100).round() != (b * 100).round();

/// Registra una venta de suplemento — ÚNICO punto de venta de la app
/// (v1.3.4, B1-Unificación / C1 / C2 / C3).
///
/// La usan la tarjeta del catálogo, el detalle (`ventaRapidaSuplemento`) y
/// el diálogo (`VentaSuplementoScreen`): prohibido duplicar esta lógica en
/// la UI.
///
/// Transacción atómica: descuento optimista del stock en el JSON de
/// `suplementos.data` + encolado de la op `venta_suplemento`. Si [txn] se
/// pasa, todo corre dentro de esa transacción; si es null, se abre una.
///
/// NUNCA inserta en `ventas_suplementos`: es espejo puro poblado por pull
/// (evita doble conteo en `pendienteEntrega` y colisión de ids con el
/// servidor). El estado de sync vive en `ops_queue`, no en el payload.
///
/// Validación: `cantidad > 0` y `precioVenta > 0` se verifican ANTES de la
/// transacción; el stock se lee del JSON DENTRO de la transacción y si
/// `cantidad > stockActual` lanza `Exception('Stock insuficiente')`.
///
/// Devuelve el `op_uuid` generado. NO toca `ultimo_precio` (telemetría
/// muerta de v18: el precio mostrado es siempre `precio_oficial`).
Future<String> registrarVentaSuplemento({
  required int suplementoId,
  required int cantidad,
  required double precioOficial, // por unidad
  required double precioVenta, // por unidad (puede diferir del oficial)
  String moneda = 'USD',
  double? usdTasa,
  required String compradorTipo, // 'cliente' | 'externo'
  int? clienteId,
  required String compradorNombre,
  String? nota,
  String? notaPrecio,
  // v1.3.7 (Fase B §6.2): fiado — solo con cliente asociado. El fiado
  // NO suma al "Total cobrado" hasta que se salda (regla de negocio).
  bool esFiado = false,
  // P-GES-04 (1.48): método de pago de la venta ('efectivo' |
  // 'transferencia', nunca mixto). Obligatorio en ventas
  // pagadas; el FIADO va SIN método (nadie pagó todavía).
  String? metodoPago,
  DatabaseExecutor? txn,
}) async {
  // Validación PRE-transacción (no necesita BD).
  if (cantidad <= 0) throw Exception('Cantidad inválida');
  // Autoauditoría 1.22 #2 (D2-08, clase N-2): NaN no es <= 0 y
  // (NaN * 100).round() revienta; Infinity pasaba como precio.
  // La API de negocio valida finito aunque la UI ya lo haga.
  if (!precioVenta.isFinite || precioVenta <= 0) {
    throw Exception('Precio de venta inválido');
  }
  if (!precioOficial.isFinite || precioOficial < 0) {
    throw Exception('Precio oficial inválido');
  }
  // usdTasa (1.23 AT-15, auditoría total de Argón, verificado
  // contra el servidor): en ventas en USD el servidor EXIGE
  // la tasa (sync.py la valida > 0 y la guarda en la fila: es
  // el valor de conversión de la venta) — y el centinela 1.0
  // de antes la superaba, dejando la venta valorada 1:1
  // («30 USD» = «30 CUP») y el aviso al dueño con «tasa 1».
  // Sin tasa válida NO se vende en USD, igual que ya hacía el
  // payload de inscripción (lote 3). En CUP la tasa solo
  // convierte el oficial de un suplemento del catálogo en USD
  // y el servidor la tolera ausente: viaja si es válida y se
  // omite si no (nunca más el 1.0 inventado).
  if (moneda == 'USD' &&
      (usdTasa == null || !usdTasa.isFinite || usdTasa <= 0)) {
    throw Exception('Falta la tasa USD válida para la venta en USD');
  }
  if (compradorTipo != 'cliente' && compradorTipo != 'externo') {
    throw Exception('comprador_tipo inválido');
  }
  if (compradorTipo == 'cliente' && clienteId == null) {
    throw Exception('Falta el cliente comprador');
  }
  // 1.50 (A3b-31): un clienteId presente debe ser un id real
  // (> 0) — el 0/negativo pasaba y encolaba una op condenada
  // a rebotar en el servidor.
  if (clienteId != null && clienteId <= 0) {
    throw Exception('Cliente comprador inválido');
  }
  // v1.3.7 (Fase B §6.2): el fiado exige cliente asociado.
  if (esFiado && (compradorTipo != 'cliente' || clienteId == null)) {
    throw Exception('El fiado requiere un cliente asociado');
  }
  // P-GES-04: el método se valida ANTES de la transacción —
  // una venta pagada sin método (o con uno no reconocido) no
  // se registra; el fiado con método es una contradicción.
  if (esFiado) {
    if (metodoPago != null) {
      throw Exception('El fiado no lleva método de pago');
    }
  } else if (metodoPago != 'efectivo' && metodoPago != 'transferencia') {
    throw Exception(
        'Falta el método de pago de la venta (efectivo o transferencia)');
  }

  final db = LocalDb.instance;
  final oficialCent = (precioOficial * 100).round();
  final ventaCent = (precioVenta * 100).round();
  final opUuid = const Uuid().v4();
  // Contrato exacto con el servidor (candados de auditoría C2):
  // doubles por retrocompat + centavos enteros para comparar.
  final payload = <String, dynamic>{
    'suplemento_id': suplementoId,
    'cantidad': cantidad,
    'precio': precioVenta, // double retrocompat
    'precio_oficial': precioOficial, // double retrocompat
    'precio_oficial_centavos': oficialCent,
    'precio_venta_centavos': ventaCent,
    'descuento_autorizado_centavos': ventaCent - oficialCent,
    'moneda': moneda, // explícita, nunca implícita
    // D2-08: isFinite exigido — Infinity pasaba el `> 0` y
    // viajaba como tasa; NaN ya caía a 1.0 (comparación falsa).
    // 1.23 AT-15: la tasa viaja solo si es válida; en USD la
    // validación de arriba la garantiza (el servidor la
    // exige), en CUP se omite si no hay una válida en vez de
    // viajar el centinela 1.0.
    if (usdTasa != null && usdTasa.isFinite && usdTasa > 0)
      'usd_tasa': usdTasa,
    'comprador_tipo': compradorTipo,
    if (compradorTipo == 'cliente') 'cliente_id': clienteId,
    'comprador_nombre': compradorNombre,
    'fecha': hoyHabanaIso(), // PROHIBIDO DateTime.now()
    if (nota != null && nota.isNotEmpty) 'nota': nota,
    if (notaPrecio != null && notaPrecio.isNotEmpty)
      'nota_precio': notaPrecio,
    'entregado': 0, // int; el estado de sync va en ops_queue
    // P-GES-04: el método viaja en el payload; el fiado NO
    // (sin método hasta que se salde, y al saldarlo el método
    // lo lleva la op saldar_fiado_suplemento).
    if (!esFiado) 'metodo_pago': metodoPago,
    // v1.3.7 (Fase B §6.2): fiado — estado estructurado (no texto).
    if (esFiado) 'es_fiado': 1,
    if (esFiado && clienteId != null) 'fiado_cliente_id': clienteId,
  };

  Future<String> dentro(DatabaseExecutor ex) async {
    // Stock actual leído del JSON DENTRO de la transacción (evita TOCTOU).
    final rows = await ex.query('suplementos',
        columns: ['data'],
        where: 'id = ?',
        whereArgs: [suplementoId],
        limit: 1);
    if (rows.isEmpty) throw Exception('Suplemento no encontrado');
    final data = Map<String, dynamic>.from(
        jsonDecode(rows.first['data'] as String) as Map);
    // 1.39 (G4-03): un suplemento INACTIVO o ELIMINADO no se
    // vende, tampoco por esta vía — la guarda vive DENTRO de
    // la transacción (la foto de la UI puede venir vieja).
    // Lectura tolerante de flags, la misma de
    // estadoStockSuplemento.
    final actSup = data['activo'];
    if (actSup == 0 ||
        actSup == false ||
        data['eliminado'] == 1 ||
        data['eliminado'] == true) {
      throw Exception(
          'Suplemento inactivo o eliminado: no se puede vender');
    }
    final stockActual = (data['stock'] as num?)?.toInt() ?? 0;
    if (cantidad > stockActual) throw Exception('Stock insuficiente');
    // (a) decremento optimista del stock en el JSON.
    await db.actualizarSuplemento(
        suplementoId, {'stock': stockActual - cantidad}, ex);
    // (b) encolar la op.
    await db.queueOp(
        opUuid: opUuid, tipo: 'venta_suplemento', payload: payload, txn: ex);
    return opUuid;
  }

  final String resultado;
  if (txn != null) {
    resultado = await dentro(txn);
  } else {
    final d = await db.db;
    resultado = await d.transaction(dentro);
  }
  // Push en segundo plano SOLO si no hay txn externa: con txn externa
  // el commit aún no ocurrió y el push leería datos inconsistentes.
  // El onError evita errores no manejados en tests/entornos sin sesión.
  if (txn == null) {
    unawaited(SyncEngine.instance.push().then((_) {}, onError: (_) {}));
  }
  return resultado;
}
