/// 1.45 — Avisos entre apps (P-1…P-6): aviso LOCAL al usuario
/// cuando una bajada trae filas NUEVAS de OTRO autor (pagos e
/// inscripciones), agrupado por autor. Sin servidor: la
/// detección vive en el pull (gancho en SyncEngine._download),
/// el estado en metas de la BD local y la pintura en el canal
/// nativo `avisos_actividad` (método `mostrarAhora`).
///
/// Diseño y adjudicación: cola-123/gestion_145/avisos_entre_apps/
/// (DISENO.md + ADJUDICACION.md + DECISIONES_JC.md). Enmiendas
/// aplicadas: E-1/E-1b (vía de fondo con guarda), E-2
/// (mostrarAhora inmediato), E-3 (canal dedicado + silencio
/// 22:00–07:00 en fondo), E-4 (línea de anticipada SIN cifra),
/// E-5 (blindaje de P-1: pre-existencia por lote, semilla por
/// tabla, cubo «Sistema / Sin autor» solo-dueño, resta al
/// anular), E-6 (la anticipada persiste hasta el «visto»; sin
/// colapso anónimo), E-7 («visto» y cancelación POR AUTOR).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import 'app_log.dart';
import 'auth.dart';
import 'bloque2_resto.dart';
import 'entrenador_identidad.dart';
import 'localdb.dart';
import 'tiempo.dart';

/// Tablas que alimentan el aviso (D-6 del diseño: pagos +
/// clientes en la v1).
const tablasVigiladasAvisos = <String>['pagos', 'clientes'];

/// Clave del cubo sin autor (E-5f): solo lo ve el dueño.
const claveAutorSistema = 'sistema';

/// Id de notificación de un autor (A10-15·b): una sola
/// construcción para pintar, cancelar y resolver.
String idNotifAvisosActividad(String clave) =>
    'avisos_actividad_${clave.replaceAll(':', '_')}';
const idNotifAvisosResumen = 'avisos_actividad_resumen';

String claveAutorDeTid(int tid) => 'tid:$tid';

int? tidDeClaveAutor(String clave) =>
    clave.startsWith('tid:') ? int.tryParse(clave.substring(4)) : null;

/// Verdad tolerante de las marcas del espejo (anulado/borrado
/// llegan como bool, 1 o '1' según la vía).
bool marcaVerdad(dynamic v) =>
    v == true || v == 1 || v == '1' || v == 'true';

/// E-3: silencio nocturno SOLO para llegadas en segundo plano
/// (22:00–07:00 hora de La Habana). Puro, para tests.
bool enSilencioNocturnoAvisos(DateTime habana) =>
    habana.hour >= 22 || habana.hour < 7;

/// Gramática del cuerpo (una sola fuente para dueño y
/// entrenador; D-5/D-9). [ant] es 'parcial' | 'completa' | null
/// y su línea NUNCA lleva cifra (E-4, decisión de Jc).
String componerCuerpoAviso({
  required int pagos,
  required int inscripciones,
  required String? ant,
  required bool esAdmin,
  required bool marcoAusencia,
}) {
  final partes = <String>[];
  if (esAdmin) {
    if (pagos > 0) {
      partes.add(pagos == 1 ? '1 pago nuevo' : '$pagos pagos nuevos');
    }
    if (inscripciones > 0) {
      partes.add(inscripciones == 1
          ? '1 inscripción nueva'
          : '$inscripciones inscripciones nuevas');
    }
    if (ant == 'completa') {
      partes.add('usó toda su anticipada');
    } else if (ant == 'parcial') {
      partes.add('usó parte de su anticipada');
    }
  } else {
    // El entrenador solo ve pagos de otros sobre SUS clientes.
    if (pagos > 0) {
      partes.add(pagos == 1
          ? 'registró 1 pago de clientes tuyos'
          : 'registró $pagos pagos de clientes tuyos');
    }
  }
  var cuerpo = partes.join(' · ');
  if (cuerpo.isEmpty) return cuerpo;
  cuerpo = '${cuerpo[0].toUpperCase()}${cuerpo.substring(1)}.';
  // E-6: el marco «mientras no abrías la app» se mide desde la
  // marca «visto» del autor (lo decide el llamador).
  if (marcoAusencia) cuerpo = 'Mientras no abrías la app: $cuerpo';
  return cuerpo;
}

/// El acumulador + emisor. El estado vive ligado a la
/// sesión que lo creó: si cambia la cuenta del aparato, el
/// estado se descarta en silencio (la atribución sigue la
/// sesión del aparato, E-5g).
///
/// A10-03·b (OPT): el estado YA NO es un único JSON en una
/// meta (`avisos_act_estado_v1`) que se reescribía ENTERO
/// por cada página comiteada — con la lista `pagos` de cada
/// autor sin cota, cada página pagaba el coste de todos.
/// Ahora cada autor tiene su PROPIA fila en la tabla meta
/// (`avisos_act_v2_autor_<clave>`) y la cabecera
/// (`avisos_act_v2_cab`: usuario, «vistos» e índice de
/// claves) es pequeña y acotada: guardar solo reescribe la
/// cabecera y los autores TOCADOS. El estado v1 se migra
/// al primer leer (se conserva tal cual) y la meta vieja
/// se vacía. (La tabla destino es la meta KV existente:
/// crear una tabla SQL nueva exigiría migración de
/// esquema de LocalDb, fuera del alcance de esta pieza.)
class AvisosActividad {
  AvisosActividad._();
  static final AvisosActividad instance = AvisosActividad._();

  static const _metaEstado = 'avisos_act_estado_v1';
  static const _metaCab = 'avisos_act_v2_cab';
  static String _metaAutor(String clave) => 'avisos_act_v2_autor_$clave';
  static const _metaSemilla = 'avisos_act_semilla_';
  static const _canal = MethodChannel('ironbody/recordatorios');

  LocalDb get _db => LocalDb.instance;

  // ── Semillas por tabla (E-5e) ─────────────────────────────

  Future<bool> semillaOk(String tabla) async =>
      await _db.getMeta('$_metaSemilla$tabla') == '1';

  Future<void> plantarSemilla(String tabla) async =>
      _db.setMeta('$_metaSemilla$tabla', '1');

  /// E-1b: la guarda de la vía de fondo — solo corre si hay
  /// semilla de AMBAS tablas vigiladas. (Las marcas > 0 y la
  /// ausencia de banderas de re-descarga las verifica el
  /// llamador, que conoce los cursores y las metas crudas.)
  Future<bool> semillasCompletas() async {
    for (final t in tablasVigiladasAvisos) {
      if (!await semillaOk(t)) return false;
    }
    return true;
  }

  // ── Estado ────────────────────────────────────────────────

  /// F1F-13: cancela las notificaciones de los autores de
  /// un estado que resultó ser de OTRA cuenta en este
  /// mismo teléfono (si no, quedan en la bandeja del
  /// sistema tras el cambio de cuenta).
  Future<void> _cancelarNotifsDeClaves(Iterable<String> claves) async {
    for (final clave in claves) {
      try {
        await _canal.invokeMethod('cancelar', {
          'id': idNotifAvisosActividad(clave),
        });
      } catch (_) {}
    }
    try {
      await _canal.invokeMethod('cancelar', {'id': idNotifAvisosResumen});
    } catch (_) {}
  }

  /// A10-27·b (SOL): normaliza un mapa del estado guardado.
  /// Un `autores`/`vistos` con el tipo corrupto (texto,
  /// lista) ya no tumba la lectura entera por el cast
  /// `as Map?`: se lee como mapa vacío y el resto del
  /// estado sobrevive. Las claves se fuerzan a texto.
  static Map<String, dynamic> _mapaSeguro(dynamic v) {
    if (v is Map) {
      return <String, dynamic>{
        for (final e in v.entries) '${e.key}': e.value,
      };
    }
    return <String, dynamic>{};
  }

  Future<Map<String, dynamic>> _leerEstado(int miTid) async {
    try {
      // A10-03·b: formato v2 — cabecera + una fila por autor.
      final cabCruda = await _db.getMeta(_metaCab);
      if (cabCruda != null && cabCruda.isNotEmpty) {
        final cab = _mapaSeguro(jsonDecode(cabCruda));
        if ('${cab['usuario'] ?? ''}' == '$miTid') {
          final autores = <String, dynamic>{};
          final claves = cab['claves'];
          if (claves is List) {
            for (final c in claves) {
              final crudoAutor = await _db.getMeta(_metaAutor('$c'));
              if (crudoAutor != null && crudoAutor.isNotEmpty) {
                final cubo = jsonDecode(crudoAutor);
                if (cubo is Map<String, dynamic>) autores['$c'] = cubo;
              }
            }
          }
          return <String, dynamic>{
            'usuario': '$miTid',
            'autores': autores,
            'vistos': _mapaSeguro(cab['vistos']),
          };
        }
        // Otra cuenta: cancelar (F1F-13) y vaciar sus filas.
        final claves = cab['claves'];
        if (claves is List) {
          await _cancelarNotifsDeClaves(claves.map((c) => '$c'));
          for (final c in claves) {
            await _db.setMeta(_metaAutor('$c'), '');
          }
        }
        await _db.setMeta(_metaCab, '');
      }
      final crudo = await _db.getMeta(_metaEstado);
      if (crudo != null && crudo.isNotEmpty) {
        final m = _mapaSeguro(jsonDecode(crudo));
        if ('${m['usuario'] ?? ''}' == '$miTid') {
          // A10-03·b: migración v1 → v2 al primer leer: el
          // estado se conserva íntegro, partido por autor.
          final estado = <String, dynamic>{
            'usuario': '$miTid',
            'autores': _mapaSeguro(m['autores']),
            'vistos': _mapaSeguro(m['vistos']),
          };
          await _guardarEstado(estado);
          await _db.setMeta(_metaEstado, '');
          return estado;
        }
        // F1F-13: el estado guardado es de OTRA cuenta.
        final autoresPrevios = m['autores'];
        if (autoresPrevios is Map) {
          await _cancelarNotifsDeClaves(
              autoresPrevios.keys.map((c) => '$c'));
        }
        await _db.setMeta(_metaEstado, '');
      }
    } catch (_) {}
    return <String, dynamic>{
      'usuario': '$miTid',
      'autores': <String, dynamic>{},
      'vistos': <String, dynamic>{},
    };
  }

  /// A10-03·b: guarda el estado v2. La cabecera (acotada)
  /// se reescribe siempre; de los autores solo se tocan
  /// los de [soloAutores] (o todos si es null): un autor
  /// presente se reescribe y uno ausente se vacía (borrado
  /// por «visto»). Antes cada guardado reescribía el JSON
  /// entero con todas las listas de pagos.
  Future<void> _guardarEstado(Map<String, dynamic> estado,
      {Set<String>? soloAutores}) async {
    try {
      final autores = estado['autores'] as Map<String, dynamic>;
      final aTocar = soloAutores ?? autores.keys.toSet();
      for (final clave in aTocar) {
        final cubo = autores[clave];
        await _db.setMeta(
            _metaAutor(clave), cubo == null ? '' : jsonEncode(cubo));
      }
      await _db.setMeta(
        _metaCab,
        jsonEncode({
          'usuario': estado['usuario'],
          'vistos': estado['vistos'],
          'claves': autores.keys.toList(),
        }),
      );
    } catch (e) {
      AppLog.error('avisos', 'estado_guardar_fallo', d: '$e');
    }
  }

  Map<String, dynamic> _cubo(
      Map<String, dynamic> estado, String clave, String nombre) {
    final autores = estado['autores'] as Map<String, dynamic>;
    final previo = autores[clave];
    if (previo is Map<String, dynamic>) return previo;
    final cubo = <String, dynamic>{
      'nombre': nombre,
      'pagos': <dynamic>[],
      'insc': 0,
      'ant': null,
      'desde': ahoraHabana().toIso8601String(),
    };
    autores[clave] = cubo;
    return cubo;
  }

  // ── P-1: conteo al comitear cada página ───────────────────

  /// Alimenta el acumulador con las filas de una página YA
  /// comiteada. [filas] trae (id, fila decodificada, existia).
  /// Devuelve las claves de autor tocadas en esta llamada
  /// (para que el cierre solo re-pinte a esos: contrato de
  /// descarte de E-7). Nunca lanza.
  Future<Set<String>> registrarFilas(
    String tabla,
    List<({Object id, Map<String, dynamic> fila, bool existia})> filas, {
    required int miTid,
  }) async {
    final tocados = <String>{};
    if (filas.isEmpty) return tocados;
    try {
      final estado = await _leerEstado(miTid);
      final autores = estado['autores'] as Map<String, dynamic>;
      for (final f in filas) {
        if (tabla == 'pagos') {
          final anulado = marcaVerdad(f.fila['anulado']);
          if (f.existia) {
            // E-5d: si un pago contado y aún no visto se
            // anula, sale del acumulador.
            if (anulado) {
              for (final e in autores.entries) {
                final cubo = e.value as Map<String, dynamic>;
                final pagos = cubo['pagos'] as List<dynamic>;
                final antes = pagos.length;
                pagos.removeWhere(
                    (p) => p is Map && '${p['id']}' == '${f.id}');
                if (pagos.length != antes) tocados.add(e.key);
              }
            }
            continue; // una edición no es noticia
          }
          if (anulado) continue; // nació anulado: no cuenta
          final tid = LocalDb.normalizarTelegramId(
              f.fila['telegram_user_id']);
          if (tid != null && tid == miTid) continue; // mío
          final clave =
              tid != null ? claveAutorDeTid(tid) : claveAutorSistema;
          final nombre = tid != null
              ? nombreEntrenadorDeFila(f.fila)
              : 'Sistema';
          final cubo = _cubo(estado, clave, nombre);
          (cubo['pagos'] as List<dynamic>).add({
            'id': f.id,
            'c': f.fila['cliente_id'],
          });
          tocados.add(clave);
        } else if (tabla == 'clientes') {
          if (f.existia) continue;
          if (marcaVerdad(f.fila['borrado'])) continue;
          final tid =
              LocalDb.normalizarTelegramId(f.fila['registrado_por']);
          if (tid != null && tid == miTid) continue; // mío
          final clave =
              tid != null ? claveAutorDeTid(tid) : claveAutorSistema;
          final nombre = tid != null
              ? ('${f.fila['registrado_por_nombre'] ?? ''}'.trim().isNotEmpty
                  ? '${f.fila['registrado_por_nombre']}'.trim()
                  : nombreEntrenadorDeFila(f.fila))
              : 'Sistema';
          final cubo = _cubo(estado, clave, nombre);
          cubo['insc'] = (cubo['insc'] as num? ?? 0).toInt() + 1;
          tocados.add(clave);
        }
      }
      // A10-03·b: solo se reescriben los autores tocados.
      await _guardarEstado(estado, soloAutores: tocados);
    } catch (e) {
      AppLog.error('avisos', 'registrar_fallo', d: '$tabla: $e');
    }
    return tocados;
  }

  // ── P-3: anticipadas (solo dueño) ─────────────────────────

  /// Foto del resto vigente por entrega: op_uuid →
  /// (tid del entrenador, resto). El resto es el de la casa:
  /// `resto_sin_ids` + los montos de los ids del libro aún sin
  /// marcar como entregados en el espejo.
  Future<Map<String, ({int tid, double resto})>> fotoAnticipadas() async {
    final foto = <String, ({int tid, double resto})>{};
    try {
      final d = await _db.db;
      final locales = await d.query('entregas_efectivo');
      List<Map<String, dynamic>> espejo = const [];
      try {
        espejo = await _db.allMirrorEntregas();
      } catch (_) {}
      final fusion = fusionarEntregasEfectivo(
          locales.map((r) => Map<String, dynamic>.from(r)).toList(),
          espejo);
      // 1.49 (A10-01·b): los ids de cada entrega se decodifican
      // UNA vez y se piden al espejo SOLO esos pagos
      // (mirrorPorIds), no el espejo entero de pagos en cada
      // corrida de sync. La clave de búsqueda sigue siendo el
      // texto del id tal cual venía en el JSON: solo los ids
      // cuya forma textual es el entero canónico pueden casar
      // con un pago (su id de columna es entero), así que solo
      // esos se piden; cualquier otra forma fallaba el lookup
      // antes y lo sigue fallando.
      final idsPorEntrega = <Map<String, dynamic>, List<Object?>>{};
      final idsPedir = <int>{};
      for (final e in fusion) {
        final idsCrudos = e['op_ids_json'];
        if (idsCrudos is String && idsCrudos.isNotEmpty) {
          try {
            final dec = jsonDecode(idsCrudos);
            final ids = <Object?>[
              if (dec is List) ...dec,
              if (dec is Map)
                ...dec.values.expand((v) => v is List ? v : const []),
            ];
            idsPorEntrega[e] = ids;
            for (final id in ids) {
              final n = int.tryParse('$id');
              if (n != null && '$n' == '$id') idsPedir.add(n);
            }
          } catch (_) {}
        }
      }
      // Montos y marca de los pagos pedidos, para el resto por ids.
      final porId = <String, Map<String, dynamic>>{};
      if (idsPedir.isNotEmpty) {
        for (final p in await _db.mirrorPorIds('pagos', idsPedir.toList())) {
          porId['${p['id']}'] = p;
        }
      }
      for (final e in fusion) {
        final uuid = '${e['op_uuid'] ?? ''}';
        final tid =
            LocalDb.normalizarTelegramId(e['entrenador_telegram_id']);
        if (uuid.isEmpty || tid == null) continue;
        if (marcaVerdad(e['anulado'])) continue;
        var resto = (e['resto_sin_ids'] as num?)?.toDouble() ?? 0;
        final ids = idsPorEntrega[e];
        if (ids != null) {
          for (final id in ids) {
            final p = porId['$id'];
            if (p == null) continue;
            final entregado = p['entregado'];
            final marcado = entregado == 1 ||
                entregado == true ||
                entregado == '1';
            if (!marcado) {
              resto += (p['monto'] as num?)?.toDouble() ?? 0;
            }
          }
        }
        foto[uuid] = (tid: tid, resto: resto);
      }
    } catch (e) {
      AppLog.error('avisos', 'foto_anticipadas_fallo', d: '$e');
    }
    return foto;
  }

  /// Compara las dos fotos de una corrida y anota la línea de
  /// anticipada del autor (E-4: sin cifra; E-6: persiste en el
  /// acumulador hasta el «visto»). Devuelve autores tocados.
  Future<Set<String>> aplicarDeltaAnticipadas(
    Map<String, ({int tid, double resto})> antes,
    Map<String, ({int tid, double resto})> despues, {
    required int miTid,
  }) async {
    final tocados = <String>{};
    if (antes.isEmpty || despues.isEmpty) return tocados;
    try {
      final estado = await _leerEstado(miTid);
      // A10-28·b (SOL): el cubo NO se siembra con nombre '':
      // al cerrar, un nombre vacío cae a «Sistema» y el uso
      // de dinero anticipado quedaba atribuido al sistema
      // siendo de un entrenador. Se siembra con el nombre
      // del directorio canónico (el mismo que usa el
      // cierre); si el directorio no lo conoce, queda ''
      // y manda el respaldo de siempre.
      Map<int, String> canon = const {};
      try {
        canon = await nombresCanonEntrenadores();
      } catch (_) {}
      for (final e in despues.entries) {
        final previo = antes[e.key];
        if (previo == null) continue; // entrega nueva: no es uso
        if (e.value.resto >= previo.resto - 0.001) continue;
        if (e.value.tid == miTid) continue;
        final clave = claveAutorDeTid(e.value.tid);
        final cubo = _cubo(estado, clave, (canon[e.value.tid] ?? '').trim());
        cubo['ant'] = e.value.resto <= 0.001 ? 'completa' : 'parcial';
        tocados.add(clave);
      }
      if (tocados.isNotEmpty) {
        await _guardarEstado(estado, soloAutores: tocados);
      }
    } catch (e) {
      AppLog.error('avisos', 'delta_anticipadas_fallo', d: '$e');
    }
    return tocados;
  }

  // ── P-2: emisión al cerrar la corrida ─────────────────────

  /// Resuelve la visibilidad por rol y pinta (o re-pinta) las
  /// notificaciones de los autores TOCADOS en esta corrida.
  /// Nunca lanza; con el permiso denegado o en silencio
  /// nocturno de fondo no pinta nada y el estado queda.
  Future<void> cerrarCorrida({
    required Set<String> tocados,
    required int miTid,
    required bool esAdmin,
    required bool enFondo,
  }) async {
    if (tocados.isEmpty) return;
    try {
      if (enFondo && enSilencioNocturnoAvisos(ahoraHabana())) return;
      final estado = await _leerEstado(miTid);
      final autores = estado['autores'] as Map<String, dynamic>;
      if (autores.isEmpty) return;
      if (!await _permisoNotificaciones()) return;

      // Directorio de nombres (E-5f: el nombre embebido es el
      // respaldo si el directorio no conoce al autor).
      Map<int, String> canon = const {};
      try {
        canon = await nombresCanonEntrenadores();
      } catch (_) {}

      // Visibilidad del entrenador (E-5c, resuelta AL CIERRE):
      // cliente_id → quién lo inscribió.
      Map<String, int?> duenoDeCliente = const {};
      if (!esAdmin) {
        duenoDeCliente = {};
        try {
          // A10-02·b: solo los clientes citados en los pagos
          // de la corrida, por ids (antes: padrón completo).
          final ids = <int>{};
          for (final e in autores.entries) {
            final cubo = e.value as Map<String, dynamic>;
            for (final p in (cubo['pagos'] as List<dynamic>? ?? const [])) {
              if (p is Map) {
                final n = (p['c'] as num?)?.toInt() ??
                    int.tryParse('${p['c'] ?? ''}');
                if (n != null) ids.add(n);
              }
            }
          }
          for (final c in await _db.mirrorPorIds('clientes', ids.toList())) {
            duenoDeCliente['${c['id']}'] =
                LocalDb.normalizarTelegramId(c['registrado_por']);
          }
        } catch (_) {}
      }

      final visibles = <({String clave, String titulo, String cuerpo, int total})>[];
      final vistos = estado['vistos'] as Map<String, dynamic>;
      for (final e in autores.entries) {
        final cubo = e.value as Map<String, dynamic>;
        final pagosTodos = (cubo['pagos'] as List<dynamic>? ?? const []);
        var pagos = pagosTodos.length;
        var insc = (cubo['insc'] as num? ?? 0).toInt();
        String? ant = cubo['ant'] as String?;
        if (!esAdmin) {
          if (e.key == claveAutorSistema) continue; // solo-dueño
          pagos = pagosTodos.where((p) {
            if (p is! Map) return false;
            return duenoDeCliente['${p['c']}'] == miTid;
          }).length;
          insc = 0;
          ant = null;
        }
        if (pagos == 0 && insc == 0 && ant == null) continue;
        final tid = tidDeClaveAutor(e.key);
        var nombre = tid != null ? (canon[tid] ?? '') : '';
        if (nombre.isEmpty) nombre = '${cubo['nombre'] ?? ''}'.trim();
        if (nombre.isEmpty) nombre = 'Sistema';
        final titulo = esAdmin || tid != null
            ? nombre
            : 'Actividad de tus clientes';
        final vistoIso = vistos[e.key] as String?;
        final desdeIso = vistoIso ?? '${cubo['desde'] ?? ''}';
        final desde = DateTime.tryParse(desdeIso);
        final marco = desde != null &&
            ahoraHabana().difference(desde) > const Duration(hours: 24);
        final cuerpo = componerCuerpoAviso(
          pagos: pagos,
          inscripciones: insc,
          ant: ant,
          esAdmin: esAdmin,
          marcoAusencia: marco,
        );
        if (cuerpo.isEmpty) continue;
        visibles.add((
          clave: e.key,
          titulo: titulo,
          cuerpo: cuerpo,
          total: pagos + insc + (ant != null ? 1 : 0),
        ));
      }
      if (visibles.isEmpty) return;
      visibles.sort((a, b) => b.total.compareTo(a.total));

      // Tope (D-5): máx. 3 por flush; con más autores, la
      // tercera ranura es el resumen de los restantes.
      final aPintar = <({String id, String titulo, String cuerpo, String? clave})>[];
      if (visibles.length <= 3) {
        for (final v in visibles) {
          if (!tocados.contains(v.clave)) continue;
          aPintar.add((
            id: idNotifAvisosActividad(v.clave),
            titulo: v.titulo,
            cuerpo: v.cuerpo,
            clave: v.clave,
          ));
        }
      } else {
        // 1.50 (A10-23·b): el filtro por TOCADOS va ANTES
        // del take(2), alineado con la rama de ≤3 — antes
        // el take(2) por total se comía las dos ranuras
        // con autores NO tocados y el autor tocado caía
        // al resumen genérico (o no se pintaba).
        final tocadosV =
            visibles.where((v) => tocados.contains(v.clave)).toList();
        for (final v in tocadosV.take(2)) {
          aPintar.add((
            id: idNotifAvisosActividad(v.clave),
            titulo: v.titulo,
            cuerpo: v.cuerpo,
            clave: v.clave,
          ));
        }
        final resto = tocadosV.skip(2).toList();
        if (resto.isNotEmpty) {
          aPintar.add((
            id: idNotifAvisosResumen,
            clave: null,
            titulo: esAdmin ? 'Más actividad' : 'Actividad de tus clientes',
            cuerpo:
                '…y actividad de ${resto.length} ${resto.length == 1 ? 'entrenador más' : 'entrenadores más'}.',
          ));
        }
      }
      for (final n in aPintar) {
        // A10-15·b: la clave viaja CON la notificación a
        // pintar; antes se resolvía al revés, recomponiendo
        // el id por autor con orElse al primer autor.
        final clave = n.clave;
        final tid = clave != null ? tidDeClaveAutor(clave) : null;
        final cubo = clave != null
            ? autores[clave] as Map<String, dynamic>?
            : null;
        final desdeIso = (vistos[clave] as String?) ??
            (cubo != null ? '${cubo['desde'] ?? ''}' : '');
        final ruta = Uri(
          path: 'actividad',
          queryParameters: {
            if (tid != null) 'autor': '$tid',
            if (clave == claveAutorSistema) 'autor': 'sistema',
            if (desdeIso.isNotEmpty) 'desde': desdeIso,
          },
        ).toString();
        await _mostrarAhora(
            id: n.id, titulo: n.titulo, texto: n.cuerpo, ruta: ruta);
      }
    } catch (e) {
      AppLog.error('avisos', 'cerrar_corrida_fallo', d: '$e');
    }
  }

  Future<bool> _permisoNotificaciones() async {
    try {
      return await _canal.invokeMethod<bool>('tienePermisoNotificacion') ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> _mostrarAhora({
    required String id,
    required String titulo,
    required String texto,
    String? ruta,
  }) async {
    try {
      await _canal.invokeMethod('mostrarAhora', {
        'id': id,
        'titulo': titulo,
        'texto': texto,
        if (ruta != null) 'ruta': ruta,
      });
    } catch (e) {
      AppLog.error('avisos', 'mostrar_ahora_fallo', d: '$e');
    }
  }

  // ── E-7: «visto» por autor ────────────────────────────────

  /// Al abrir Actividad: con [autorTid] limpia solo a ese
  /// autor (y su notificación); sin filtro, limpieza total
  /// (todos los autores + el resumen).
  Future<void> marcarVisto({int? autorTid, bool sistema = false}) async {
    try {
      final auth = AuthService();
      final miTid = auth.telegramId;
      if (miTid == null) return;
      final estado = await _leerEstado(miTid);
      final autores = estado['autores'] as Map<String, dynamic>;
      final vistos = estado['vistos'] as Map<String, dynamic>;
      final ahora = ahoraHabana().toIso8601String();
      final claves = <String>[];
      if (autorTid != null) {
        claves.add(claveAutorDeTid(autorTid));
      } else if (sistema) {
        claves.add(claveAutorSistema);
      } else {
        claves.addAll(autores.keys.toList());
      }
      for (final clave in claves) {
        if (autores.remove(clave) != null || autorTid != null || sistema) {
          vistos[clave] = ahora;
        }
        try {
          await _canal.invokeMethod('cancelar', {
            'id': idNotifAvisosActividad(clave),
          });
        } catch (_) {}
      }
      if (autorTid == null && !sistema) {
        try {
          await _canal
              .invokeMethod('cancelar', {'id': idNotifAvisosResumen});
        } catch (_) {}
      }
      // A10-03·b: los autores limpiados se vacían en su
      // fila; el resto no se reescribe.
      await _guardarEstado(estado, soloAutores: claves.toSet());
    } catch (e) {
      AppLog.error('avisos', 'marcar_visto_fallo', d: '$e');
    }
  }

  /// Nº de autores con actividad sin ver (para superficies de
  /// la app que quieran pintar el punto; la v1 no lo exige).
  Future<int> autoresSinVer() async {
    final miTid = AuthService().telegramId;
    if (miTid == null) return 0;
    final estado = await _leerEstado(miTid);
    return (estado['autores'] as Map<String, dynamic>).length;
  }
}
