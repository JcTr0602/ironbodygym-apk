import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';

import '../app_log.dart';
import '../auth.dart';
import '../localdb.dart';
import '../usuarios_apk.dart';
import '../secuencia_recarga.dart';
import '../sis_admin.dart';
import '../negocio.dart';
import '../tiempo.dart';
import '../turno_service.dart';
import '../turnos_resolucion.dart'
    show cierreCorrespondeApertura, fechaDiaTurno, tokenFranjaTurno;
import 'app_bar.dart';
import 'auditoria.dart' show clienteIdDePayload, descripcionOp;
import 'auditoria_persona.dart';
import 'cola.dart' show etiquetaEstadoOp;
import 'componentes.dart';
import 'ficha.dart';
import 'salud_sync_screen.dart';
import 'skeleton.dart';
import 'diseno.dart';

/// v1.3.7 (Fase A, 6.3): auditoría silenciosa de anomalías (solo dueño).
///
/// Revisión automática SIN notificaciones: lista patrones sospechosos
/// para que el dueño los revise en bloque. No acusa a nadie.
/// Umbrales conservadores para evitar falsos positivos.
class AuditoriaSilenciosaScreen extends StatefulWidget {
  // 1.25 T112: embebida = pestaña del Centro de control.
  final bool embebida;
  const AuditoriaSilenciosaScreen({super.key, this.embebida = false});

  @override
  State<AuditoriaSilenciosaScreen> createState() =>
      _AuditoriaSilenciosaScreenState();
}

/// Un caso detectado por la auditoría.
class _Caso {
  final String tipo; // turno_corto | edicion | sin_sync
  final String titulo;
  final String detalle;
  final String fecha;

  /// 1.29 (Oleada 6, FB-17): la identidad del HECHO fuente
  /// del que nace el caso (el id del turno, el op_uuid de
  /// la edición, el valor de last_pull_ok). La huella de
  /// «ya revisado» se construye con tipo + idFuente: el
  /// caso marcado no reaparece, pero un hecho NUEVO del
  /// mismo tipo y persona (otro id fuente) sí vuelve a
  /// salir — por eso la huella no es tipo+persona.
  final String idFuente;

  /// Destino al tocar el caso: la ficha de este cliente
  /// si el hecho lo trae; si no, la auditoría de la
  /// persona de este telegram_id.
  final int? clienteId;
  final int? telegramId;

  const _Caso(this.tipo, this.titulo, this.detalle, this.fecha,
      {required this.idFuente, this.clienteId, this.telegramId});

  /// P-GES-81: la huella sale de claveCasoAuditoria — con
  /// id fuente VACÍO no existe clave de supresión compartida
  /// (antes «tipo|» suprimía TODOS los casos sin id de ese
  /// tipo): el caso sin id se distingue por su contenido.
  String get huella =>
      claveCasoAuditoria(tipo: tipo, id: idFuente) ??
      '$tipo|sin-id|$fecha|$titulo|$detalle';
}

/// 1.29 (Oleada 6, FB-17): huella de un caso para la marca
/// «ya revisado» (persistida en el almacén local de
/// metadatos, sin migración). Incluye el id del hecho
/// fuente, no solo tipo+persona.
String huellaCasoAnomalia(String tipo, String idFuente) =>
    claveCasoAuditoria(tipo: tipo, id: idFuente) ?? '$tipo|sin-id';

/// 1.29 (Oleada 6, D-B3-04): cómo terminó un detector.
/// Antes los detectores tragaban sus errores en silencio
/// y la pantalla decía «Sin anomalías» también cuando NO
/// había podido revisar: «limpio» y «no pude revisar»
/// eran indistinguibles.
enum EstadoDetector { ok, fallo, parcial }

/// A10-28·n (1.50, PURO): el veredicto del detector «sin
/// sync» sin ambigüedad de nulos — SIN sello confirmado
/// (last_pull_ok ausente/vacío/ilegible) la cuenta NO se da
/// por sincronizada: el estado es PARCIAL. Un sello solo
/// parcial (ultimo_pull_parcial_ts) tampoco confirma: se
/// avisa como caso. Solo un last_pull_ok confirmado y
/// reciente da ok; y vencido el umbral, caso «sin sync».
({EstadoDetector estado, bool casoSinSync, bool casoParcial})
    veredictoSinSync({
  required String? ultimoOk,
  required String? ultimoParcial,
  required DateTime ahora,
  required int umbralDias,
}) {
  final dtOk = (ultimoOk == null || ultimoOk.isEmpty)
      ? null
      : DateTime.tryParse(ultimoOk);
  if (dtOk == null) {
    final dtParcial = (ultimoParcial == null || ultimoParcial.isEmpty)
        ? null
        : DateTime.tryParse(ultimoParcial);
    return (
      estado: EstadoDetector.parcial,
      casoSinSync: false,
      casoParcial: dtParcial != null,
    );
  }
  final dias = ahora.difference(dtOk).inDays;
  return (
    estado: EstadoDetector.ok,
    casoSinSync: dias > umbralDias,
    casoParcial: false,
  );
}

/// 1.39 (G11-03): alcance REAL de la revisión, rotulado en la
/// pantalla: los turnos cortos se cruzan con los espejos de
/// apertura/cierre de TODOS los teléfonos; las ediciones de
/// pagos solo se pueden ver en la cola de ESTE teléfono (las
/// ops ajenas nunca bajan aquí). Sin este rótulo, el verde
/// «Sin anomalías» declaraba una cobertura que no existía.
const alcanceAuditoriaSilenciosa =
    'Alcance de la revisión: turnos cortos de este teléfono '
    'y de los demás (espejos de apertura y cierre); ediciones '
    'de pagos solo de este teléfono.';

/// 1.39 (G11-03): turnos cortos detectados cruzando los
/// ESPEJOS de apertura y cierre (todos los teléfonos): pares
/// apertura↔cierre que se corresponden y cuya duración es
/// menor que [umbralMin]. Las filas sin hora legible en
/// alguno de los dos extremos se saltan (no se inventa una
/// duración). PURO.
List<Map<String, dynamic>> turnosCortosDeEspejos({
  required List<Map<String, dynamic>> aperturas,
  required List<Map<String, dynamic>> cierres,
  required int umbralMin,
}) {
  final out = <Map<String, dynamic>>[];
  // 1.49 (A10-01·n): índices de candidatos — antes cada
  // apertura barría TODOS los cierres (coste cuadrático
  // con el historial). Los cubos reproducen las
  // condiciones NECESARIAS de cierreCorrespondeApertura:
  // por turno_id cuando ambos lo traen como texto no
  // vacío, y si no, por día+franja (la correspondencia
  // exige día normalizado y token de franja iguales).
  // Cada candidato se re-verifica con el predicado
  // completo y se recorre en el orden original de
  // [cierres]: el primer match válido manda, como antes.
  final porTurnoId = <String, List<Map<String, dynamic>>>{};
  final porDiaFranja = <String, List<Map<String, dynamic>>>{};
  final posicion = <Map<String, dynamic>, int>{};
  for (var i = 0; i < cierres.length; i++) {
    final c = cierres[i];
    posicion[c] = i;
    final tid = c['turno_id'];
    if (tid is String && tid.isNotEmpty) {
      (porTurnoId[tid] ??= []).add(c);
    }
    final token = tokenFranjaTurno(c['turno']);
    if (token.isNotEmpty) {
      (porDiaFranja['${fechaDiaTurno(c['fecha'])}|$token'] ??= [])
          .add(c);
    }
  }
  List<Map<String, dynamic>> candidatosDe(Map<String, dynamic> a) {
    final tid = a['turno_id'];
    final porDia = porDiaFranja[
            '${fechaDiaTurno(a['fecha_turno'])}|${tokenFranjaTurno(a['turno'])}'] ??
        const <Map<String, dynamic>>[];
    final lista = <Map<String, dynamic>>[];
    if (tid is String && tid.isNotEmpty) {
      lista.addAll(porTurnoId[tid] ?? const []);
      // Con turno_id en la apertura, un cierre CON
      // turno_id distinto ya no puede corresponder (el
      // predicado decide solo por turno_id); el fallback
      // de día+franja solo alcanza a cierres SIN
      // turno_id de texto no vacío.
      for (final c in porDia) {
        final tc = c['turno_id'];
        if (tc is String && tc.isNotEmpty) continue;
        lista.add(c);
      }
    } else {
      lista.addAll(porDia);
    }
    lista.sort((x, y) => posicion[x]!.compareTo(posicion[y]!));
    return lista;
  }

  for (final a in aperturas) {
    final ap = parseParedHabana('${a['hora_apertura'] ?? ''}');
    if (ap == null) continue;
    for (final c in candidatosDe(a)) {
      if (!cierreCorrespondeApertura(c, a)) continue;
      final ci = parseParedHabana('${c['hora_cierre'] ?? ''}');
      if (ci == null) continue;
      final min = ci.difference(ap).inMinutes;
      if (min >= 0 && min < umbralMin) {
        out.add({
          'minutos': min,
          'turno': '${a['turno'] ?? c['turno'] ?? '?'}',
          'fecha': '${a['fecha_turno'] ?? c['fecha'] ?? ''}',
          'turno_id': '${a['turno_id'] ?? c['turno_id'] ?? ''}',
          'telegram_id': a['telegram_id'] ?? c['telegram_id'],
          'nombre': '${a['entrenador_nombre'] ?? ''}',
          'hora_apertura': '${a['hora_apertura'] ?? ''}',
          'hora_cierre': '${c['hora_cierre'] ?? ''}',
        });
      }
      break; // un cierre por apertura
    }
  }
  return out;
}

/// Nombre legible de cada detector para el aviso de
/// «No se pudo revisar X».
const nombresDetectores = <String, String>{
  'turnos': 'los turnos cortos',
  'ediciones': 'las ediciones de pagos',
  'sync': 'la sincronización',
};

/// 1.32 (H-B7-1): ¿existe un `ajuste` de caja del mismo autor
/// dentro de la ventana ±[horas] alrededor de [instante]?
///
/// La comparación es por INSTANTE —epoch entero contra
/// `CAST(strftime('%s', creada_ts) AS INTEGER)`, el patrón A-05
/// de la casa—, nunca por texto: la columna `creada_ts` guarda
/// textos con offset habanero y el borde construido con
/// `toIso8601String()` salía con «Z»; el orden lexicográfico
/// entre designadores distintos desplazaba AMBOS bordes de la
/// ventana el offset completo (4-5 h): un ajuste legítimo a −23 h
/// parecía fuera (falsa anomalía) y uno a +25 h parecía dentro
/// (anomalía invisible). SQLite interpreta el offset de cada
/// texto al calcular su epoch, así que la comparación por
/// instante es inmune al formato guardado y al cambio de hora.
@visibleForTesting
Future<bool> ajusteRespaldaEnVentana(
    Database db, int telegramId, DateTime instante, int horas) async {
  final iniE =
      instante.subtract(Duration(hours: horas)).millisecondsSinceEpoch ~/
          1000;
  final finE =
      instante.add(Duration(hours: horas)).millisecondsSinceEpoch ~/ 1000;
  final ajustes = await db.query('ops_queue',
      columns: ['op_uuid'],
      where: "tipo = 'ajuste' AND telegram_id = ? "
          "AND CAST(strftime('%s', creada_ts) AS INTEGER) >= ? "
          "AND CAST(strftime('%s', creada_ts) AS INTEGER) <= ?",
      whereArgs: [telegramId, iniE, finE],
      limit: 1);
  return ajustes.isNotEmpty;
}

// v1.3.7 (Fase B, nota de Argón): umbrales centralizados como constantes
// nombradas (antes literales dispersos). Conservadores para evitar
// falsos positivos.
class _Umbrales {
  /// Turno sospechoso si duró menos de este tiempo.
  static const turnoCortoMin = 30;

  /// Ventana de búsqueda de ediciones de pago.
  static const edicionesDias = 30;

  /// Días sin sync para alertar.
  static const sinSyncDias = 3;

  /// Ventana para buscar el ajuste de caja que respalda una edición.
  static const ajusteVentanaHoras = 24;
}

class _AuditoriaSilenciosaScreenState
    extends State<AuditoriaSilenciosaScreen> {
  bool _cargando = true;
  final List<_Caso> _casos = [];
  // 1.29 (Oleada 6, D-B3-04): el resultado de cada
  // detector en la última carga — la pantalla distingue
  // «limpio» de «no pude revisar».
  Map<String, EstadoDetector> _estados = {};
  // 1.29 (Oleada 6, FB-17): huellas marcadas «ya
  // revisado» (meta local, sin migración).
  Set<String> _revisadas = {};
  // 1.25 T123 (F6-05): telegram_id → nombre, desde el meta
  // usuarios_apk (la misma fuente que usa Nómina).
  Map<int, String> _nombresTelegram = {};

  String _nombreEntrenador(dynamic tid) {
    final id = tid is num ? tid.toInt() : int.tryParse('${tid ?? ''}');
    final n = id != null ? _nombresTelegram[id] : null;
    return (n != null && n.isNotEmpty) ? n : 'Un entrenador';
  }

  Future<void> _cargarNombres() async {
    try {
      // A10-16·n: lectura compartida (leerUsuariosApk);
      // el filtro de ESTA pantalla (telegram_id + nombre
      // no vacío) y su tolerancia muda no cambian.
      final filas = await leerUsuariosApk();
      if (filas.isEmpty) return;
      final mapa = <int, String>{};
      for (final m in filas) {
        final tid = (m['telegram_id'] as num?)?.toInt() ??
            int.tryParse('${m['telegram_id'] ?? ''}');
        final nombre = '${m['nombre'] ?? ''}'.trim();
        if (tid != null && nombre.isNotEmpty) mapa[tid] = nombre;
      }
      _nombresTelegram = mapa;
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  // A10-25·n (1.50): token de secuencia de esta pantalla.
  final TokenRecarga _tokenCarga = TokenRecarga();

  Future<void> _cargar() async {
    final token = _tokenCarga.siguiente();
    setState(() {
      _cargando = true;
      _casos.clear();
    });
    // FB-17: las marcas «ya revisado» viven en meta (una
    // sola clave con la lista de huellas).
    try {
      final raw =
          await LocalDb.instance.getMeta('anomalias_revisadas');
      if (raw != null && raw.isNotEmpty) {
        final dec = jsonDecode(raw);
        if (dec is List) {
          _revisadas = {for (final h in dec) '$h'};
        }
      }
    } catch (_) {}
    final estados = <String, EstadoDetector>{};
    try {
      await _cargarNombres();
      estados['turnos'] = await _detectarTurnosCortos();
      estados['ediciones'] = await _detectarEdiciones();
      estados['sync'] = await _detectarSinSync();
    } catch (_) {
      // Un fallo fuera de los detectores no debe pintar
      // «limpio»: lo que no tenga estado cuenta como fallo.
      estados.putIfAbsent('turnos', () => EstadoDetector.fallo);
      estados.putIfAbsent('ediciones', () => EstadoDetector.fallo);
      estados.putIfAbsent('sync', () => EstadoDetector.fallo);
    }
    // A10-25·n: una pasada obsoleta no aplica sus estados ni
    // baja la bandera de la recarga vigente.
    if (!_tokenCarga.esVigente(token)) return;
    _estados = estados;
    // FB-17: lo ya revisado no vuelve a salir (la marca es
    // por hecho fuente: un hecho nuevo sí reaparece).
    _casos.removeWhere((c) => _revisadas.contains(c.huella));
    if (mounted) setState(() => _cargando = false);
  }

  /// FB-17: marca un caso como revisado y lo retira de la
  /// lista. La marca persiste en meta (sin migración).
  Future<void> _marcarRevisado(_Caso c) async {
    // A10-27·n (1.50): si la persistencia de la marca falla,
    // se REVIERTE (la marca y la retirada de la lista) y se
    // avisa breve y reintentable — en una auditoría, creer
    // revisado lo que no quedó guardado es el daño.
    final anteriores = _revisadas;
    _revisadas = {..._revisadas, c.huella};
    try {
      await LocalDb.instance.setMeta(
          'anomalias_revisadas', jsonEncode(_revisadas.toList()));
    } catch (e) {
      AppLog.error('auditoria_silenciosa', 'marcar_revisado_fallo',
          d: '$e');
      _revisadas = anteriores;
      if (mounted) {
        mostrarSnack(context,
            'No se pudo guardar la marca de revisado. '
            'Inténtalo de nuevo.',
            significado: SignificadoChip.error);
      }
      return;
    }
    if (mounted) {
      setState(() => _casos.removeWhere((x) => x.huella == c.huella));
      // F2F-10 (106-03): marcar revisado BORRA el caso de
      // forma persistente: se ofrece DESHACER en el aviso
      // (antes un IconButton sin texto lo borraba en
      // silencio, sin confirmación ni vuelta atrás).
      mostrarSnack(context, 'Caso marcado como revisado',
          significado: SignificadoChip.exito,
          accion: 'Deshacer',
          alAccion: () => _desmarcarRevisado(c));
    }
  }

  /// F2F-10 (106-03): revierte la marca de revisado y el
  /// caso vuelve a la lista.
  Future<void> _desmarcarRevisado(_Caso c) async {
    // A10-27·n: la desmarca sigue la misma regla — si la
    // escritura falla, se revierte y se avisa.
    final anteriores = _revisadas;
    _revisadas = {..._revisadas}..remove(c.huella);
    try {
      await LocalDb.instance.setMeta(
          'anomalias_revisadas', jsonEncode(_revisadas.toList()));
    } catch (e) {
      AppLog.error('auditoria_silenciosa', 'desmarcar_revisado_fallo',
          d: '$e');
      _revisadas = anteriores;
      if (mounted) {
        mostrarSnack(context,
            'No se pudo guardar la desmarca. Inténtalo de nuevo.',
            significado: SignificadoChip.error);
      }
      return;
    }
    if (mounted) {
      setState(() {
        if (!_casos.any((x) => x.huella == c.huella)) _casos.add(c);
      });
    }
  }

  /// FB-17: tocar un caso lleva a su contexto: la ficha
  /// del cliente si el hecho lo trae; la auditoría de la
  /// persona si es de un entrenador; la salud del sync si
  /// es el caso de sincronización.
  void _abrirCaso(_Caso c) {
    if (c.clienteId != null) {
      Navigator.of(context).push(
        RutaIron(
            builder: (_) => FichaScreen(clienteId: c.clienteId!)),
      );
    } else if (c.tipo == 'sin_sync') {
      Navigator.of(context).push(
        RutaIron(builder: (_) => const SaludSyncScreen()),
      );
    } else if (c.telegramId != null) {
      Navigator.of(context).push(
        RutaIron(
            builder: (_) => AuditoriaPersonaScreen(
                telegramIdInicial: c.telegramId)),
      );
    }
  }

  /// (a) Turnos cerrados que duraron menos de [_Umbrales.turnoCortoMin].
  /// Tope declarado: 100 turnos (si se alcanza, el estado
  /// es PARCIAL: se revisó hasta el tope, no todo).
  Future<EstadoDetector> _detectarTurnosCortos() async {
    final db = await LocalDb.instance.db;
    List<Map<String, dynamic>> turnos = [];
    try {
      turnos = await db.query('turnos',
          where: "hora_cierre IS NOT NULL AND estado LIKE 'cerrado%'",
          orderBy: 'fecha_turno DESC',
          limit: 100);
    } catch (_) {
      return EstadoDetector.fallo;
    }
    for (final t in turnos) {
      DateTime ap, ci;
      try {
        ap = DateTime.parse('${t['hora_apertura']}');
        ci = DateTime.parse('${t['hora_cierre']}');
      } catch (_) {
        continue;
      }
      final min = ci.difference(ap).inMinutes;
      if (min >= 0 && min < _Umbrales.turnoCortoMin) {
        _casos.add(_Caso(
          'turno_corto',
          'Turno de $min min (${t['turno'] ?? '?'})',
          '${_nombreEntrenador(t['telegram_id'])} · '
              // 1.14 (D12): la misma hora corrida del Home: usar la
              // horaCorta compartida (Habana) en vez del helper
              // local que pintaba en zona del teléfono.
              'apertura ${horaCorta('${t['hora_apertura']}')} · '
              'cierre ${horaCorta('${t['hora_cierre']}')}',
          '${t['fecha_turno'] ?? ''}',
          idFuente: '${t['turno_id'] ?? ''}',
          telegramId: (t['telegram_id'] as num?)?.toInt() ??
              int.tryParse('${t['telegram_id'] ?? ''}'),
        ));
      }
    }
    // 1.39 (G11-03): cruce con los espejos de apertura y
    // cierre de los DEMÁS teléfonos (antes el detector solo
    // veía la tabla local `turnos` de este aparato y declaraba
    // «Sin anomalías» a ciegas del resto del staff).
    var espejosOk = true;
    try {
      final aperturas =
          await LocalDb.instance.allMirror('turnos_apertura');
      final cierres = await LocalDb.instance.allMirror('turnos_cierre');
      final yaVistos = <String>{
        for (final caso in _casos)
          if (caso.tipo == 'turno_corto') caso.idFuente,
      };
      for (final t in turnosCortosDeEspejos(
          aperturas: aperturas,
          cierres: cierres,
          umbralMin: _Umbrales.turnoCortoMin)) {
        final idFuente = '${t['turno_id'] ?? ''}';
        if (idFuente.isNotEmpty && yaVistos.contains(idFuente)) {
          continue; // el mismo turno ya salió de la tabla local
        }
        _casos.add(_Caso(
          'turno_corto',
          'Turno de ${t['minutos']} min (${t['turno']})',
          '${(t['nombre'] as String).isNotEmpty ? t['nombre'] : _nombreEntrenador(t['telegram_id'])} · '
              'apertura ${horaCorta('${t['hora_apertura']}')} · '
              'cierre ${horaCorta('${t['hora_cierre']}')}',
          '${t['fecha'] ?? ''}',
          idFuente: idFuente,
          telegramId: (t['telegram_id'] as num?)?.toInt() ??
              int.tryParse('${t['telegram_id'] ?? ''}'),
        ));
      }
    } catch (_) {
      espejosOk = false;
    }
    if (!espejosOk) return EstadoDetector.parcial;
    return turnos.length >= 100
        ? EstadoDetector.parcial
        : EstadoDetector.ok;
  }

  /// (b) Ediciones de pagos en los últimos [_Umbrales.edicionesDias] días.
  /// Nota de Argón: solo se listan las ediciones SIN movimiento de caja
  /// asociado (un `ajuste` del mismo autor en ±24h la respalda como
  /// corrección legítima con asiento contable).
  /// Tope declarado: 50 ediciones (si se alcanza, PARCIAL).
  Future<EstadoDetector> _detectarEdiciones() async {
    final db = await LocalDb.instance.db;
    List<Map<String, dynamic>> ops = [];
    try {
      // 1.32 (H-B7-1, residuo del mismo detector): el corte de
      // días también compara por instante (epoch entero), no
      // por texto: el toIso8601String() salía SIN zona y la
      // columna guarda offset, así que el borde se desplazaba
      // las horas del día de corte.
      final desdeE = ahoraHabana()
              .subtract(Duration(days: _Umbrales.edicionesDias))
              .millisecondsSinceEpoch ~/
          1000;
      ops = await db.query('ops_queue',
          columns: [
            'op_uuid',
            'tipo',
            'creada_ts',
            'telegram_id',
            'estado',
            'payload'
          ],
          where: "tipo IN ('editar_pago', 'editar_pago_diario') "
              "AND CAST(strftime('%s', creada_ts) AS INTEGER) >= ?",
          whereArgs: [desdeE],
          orderBy: 'creada_ts DESC',
          limit: 50);
    } catch (_) {
      return EstadoDetector.fallo;
    }
    // A10-11·n: los ajustes de caja se leen UNA vez y la
    // ventana ±24 h se comprueba en memoria por instante
    // (antes, una consulta por edición, hasta 50). Si la
    // lectura de ajustes falla, cada caso queda «pendiente
    // de comprobación», como con el fallo por fila.
    final ajustesPorAutor = <int, List<int>>{};
    var ajustesFallo = false;
    try {
      final filasAjustes = await db.query('ops_queue',
          columns: ['telegram_id', 'creada_ts'],
          where: "tipo = 'ajuste'");
      for (final a in filasAjustes) {
        final t = a['telegram_id'];
        final tidA = t is num ? t.toInt() : null;
        final f = DateTime.tryParse('${a['creada_ts'] ?? ''}');
        if (tidA == null || f == null) continue;
        (ajustesPorAutor[tidA] ??= [])
            .add(f.millisecondsSinceEpoch ~/ 1000);
      }
    } catch (_) {
      ajustesFallo = true;
    }
    bool respaldoEnMemoria(int tid, DateTime instante) {
      final ep = instante.millisecondsSinceEpoch ~/ 1000;
      final vent = _Umbrales.ajusteVentanaHoras * 3600;
      return (ajustesPorAutor[tid] ?? const <int>[])
          .any((e) => e >= ep - vent && e <= ep + vent);
    }

    for (final op in ops) {
      final ts = '${op['creada_ts'] ?? ''}';
      final tid = op['telegram_id'];
      // ¿Hay un ajuste de caja del mismo autor cerca en el tiempo?
      var respaldada = false;
      // P-GES-05 (1.48): si la comprobación de respaldo no se
      // pudo HACER (falla la consulta o el autor no se puede
      // identificar), el caso NO se presenta como «sin
      // respaldo»: queda «pendiente de comprobación».
      var respaldoNoVerificable = false;
      if (tid != null && ts.isNotEmpty) {
        try {
          // 1.32 (H-B7-1): comparación por instante (epoch),
          // no por texto ISO de formatos mezclados — ver
          // ajusteRespaldaEnVentana.
          final tidInt = tid is num ? tid.toInt() : null;
          if (tidInt != null) {
            if (ajustesFallo) {
              respaldoNoVerificable = true;
            } else {
              respaldada =
                  respaldoEnMemoria(tidInt, DateTime.parse(ts));
            }
          } else {
            respaldoNoVerificable = true;
          }
        } catch (_) {
          respaldoNoVerificable = true;
        }
      } else {
        respaldoNoVerificable = true;
      }
      if (respaldada) continue;
      // FB-17: el cliente del pago editado sale del payload
      // (editar_pago trae cliente_id): tocar el caso abre
      // su ficha. Sin cliente_id, el destino es la
      // auditoría del autor.
      int? clienteIdEdicion;
      try {
        final p = jsonDecode('${op['payload'] ?? ''}');
        if (p is Map) {
          clienteIdEdicion =
              clienteIdDePayload(Map<String, dynamic>.from(p));
        }
      } catch (_) {}
      _casos.add(_Caso(
        'edicion',
        // P-GES-05: lo no comprobable se nombra como tal.
        respaldoNoVerificable
            ? 'Edición pendiente de comprobación: ${descripcionOp('${op['tipo']}')}'
            : 'Edición sin respaldo: ${descripcionOp('${op['tipo']}')}',
        'Por ${_nombreEntrenador(tid)} · ${etiquetaEstadoOp('${op['estado']}')} · '
            // F2F-10 (106-22): sin jerga «±24h»: la ventana
            // se dice en palabras.
            '${respaldoNoVerificable ? 'no se pudo comprobar si hay ajuste de caja en las ${_Umbrales.ajusteVentanaHoras} h alrededor' : 'sin ajuste de caja en las ${_Umbrales.ajusteVentanaHoras} h alrededor'}',
        ts.length >= 10 ? ts.substring(0, 10) : '',
        idFuente: '${op['op_uuid'] ?? ''}',
        clienteId: clienteIdEdicion,
        telegramId:
            (tid as num?)?.toInt() ?? int.tryParse('${tid ?? ''}'),
      ));
    }
    return ops.length >= 50
        ? EstadoDetector.parcial
        : EstadoDetector.ok;
  }

  /// (c) Este dispositivo lleva más de [_Umbrales.sinSyncDias] días
  /// sin sincronizar.
  Future<EstadoDetector> _detectarSinSync() async {
    try {
      // A10-28·n: se leen AMBOS sellos y juzga la función
      // pura — sin sello confirmado no hay «sincronizado»
      // (antes null/vacío/ilegible devolvía ok: un teléfono
      // que nunca confirmó una bajada completa parecía al
      // día). El aviso es el estado PARCIAL de la pantalla
      // (no bloqueante, con su reintento al recargar) y se
      // conserva lo ya cargado.
      final ultimo =
          await LocalDb.instance.getMeta('last_pull_ok');
      final parcial =
          await LocalDb.instance.getMeta('ultimo_pull_parcial_ts');
      final v = veredictoSinSync(
        ultimoOk: ultimo,
        ultimoParcial: parcial,
        ahora: ahoraHabana(),
        umbralDias: _Umbrales.sinSyncDias,
      );
      if (v.casoParcial) {
        _casos.add(_Caso(
          'sin_sync',
          'La última sincronización quedó parcial',
          'Bajaron cambios, pero la sincronización completa '
              'aún no se ha confirmado en este teléfono.',
          (parcial ?? '').length >= 10
              ? parcial!.substring(0, 10)
              : '',
          idFuente: 'parcial:$parcial',
        ));
      }
      if (v.casoSinSync) {
        final dt = DateTime.tryParse(ultimo!);
        final dias = ahoraHabana().difference(dt!).inDays;
        _casos.add(_Caso(
          'sin_sync',
          'Sin sincronizar hace $dias días',
          // F2F-10 (106-22): «pull» no se le dice al dueño.
          'Última sincronización recibida: ${fmtFecha(ultimo.substring(0, 10))}',
          ultimo.substring(0, 10),
          // El hecho fuente es el último pull: si el
          // teléfono vuelve a sincronizar y se vuelve a
          // atrasar, el valor cambia y el caso es NUEVO.
          idFuente: ultimo,
        ));
      }
      return v.estado;
    } catch (_) {
      return EstadoDetector.fallo;
    }
  }

  IconData _iconoCaso(String tipo) {
    switch (tipo) {
      case 'turno_corto':
        return Icons.timer_off_rounded;
      case 'edicion':
        return Icons.edit_note_rounded;
      case 'sin_sync':
        return Icons.sync_problem_rounded;
      default:
        return Icons.flag_rounded;
    }
  }

  String _tituloTipo(String tipo) {
    switch (tipo) {
      case 'turno_corto':
        return 'Turnos cortos';
      case 'edicion':
        return 'Ediciones de pagos';
      case 'sin_sync':
        return 'Sincronización';
      default:
        return 'Otros';
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthService().isOwner) {
      return Scaffold(
        appBar: widget.embebida
            ? null
            : appBarIron( 'Auditoría'),
        body: const Center(
          child: Text('Solo el dueño puede ver la auditoría.'),
        ),
      );
    }
    final grupos = <String, List<_Caso>>{};
    for (final c in _casos) {
      grupos.putIfAbsent(c.tipo, () => []).add(c);
    }
    // D-B3-04: «limpio» solo si TODOS los detectores
    // terminaron bien. Un fallo o un parcial se DICE.
    final fallos = <String>[
      for (final e in _estados.entries)
        if (e.value == EstadoDetector.fallo)
          nombresDetectores[e.key] ?? e.key,
    ];
    final parciales = <String>[
      for (final e in _estados.entries)
        if (e.value == EstadoDetector.parcial)
          nombresDetectores[e.key] ?? e.key,
    ];
    final todoOk = fallos.isEmpty && parciales.isEmpty;
    return Scaffold(
      appBar: widget.embebida
          ? null
          : appBarIron(
        'Auditoría silenciosa',
        acciones: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Actualizar',
            onPressed: _cargar,
          ),
        ],
      ),
      body: _cargando
          // 1.25 T114: esqueleto con la forma de la lista.
          ? const Padding(
              padding: EdgeInsets.all(AppEspacio.lg),
              child: SkeletonLista(items: 3))
          : _casos.isEmpty && todoOk
              ? const EstadoVacio(
                  icono: Icons.verified_rounded,
                  titulo: 'Sin anomalías',
                  // G11-03: el verde declara su ALCANCE —
                  // qué se miró y qué no se puede ver aquí.
                  subtitulo: 'No se detectaron patrones '
                      'sospechosos. $alcanceAuditoriaSilenciosa',
                )
              : _casos.isEmpty
                  // D-B3-04: sin casos pero con detectores
                  // que no pudieron revisar: NO es «limpio».
                  ? EstadoVacio(
                      icono: Icons.sync_problem_rounded,
                      titulo: 'Revisión incompleta',
                      subtitulo: [
                        if (fallos.isNotEmpty)
                          'No se pudo revisar: '
                              '${fallos.join(', ')}.',
                        if (parciales.isNotEmpty)
                          'Revisión parcial de: '
                              '${parciales.join(', ')} '
                              '(se alcanzó el tope de lectura).',
                      ].join(' '),
                      textoAccion: 'Reintentar',
                      onAccion: _cargar,
                    )
                  : ListView(
                  padding: const EdgeInsets.all(AppEspacio.lg),
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: AppEspacio.md, vertical: AppEspacio.sm),
                      decoration: BoxDecoration(
                        color: AppColores.textoSecundario(
                                context)
                            .withValues(alpha: 0.1),
                        borderRadius:
                            BorderRadius.circular(AppRadio.md),
                      ),
                      child: Text(
                        'Revisión automática sin notificaciones. '
                        'Estos casos son para revisar, no acusaciones. '
                        '$alcanceAuditoriaSilenciosa',
                        style: AppTexto.etiqueta.copyWith(
                          color: AppColores.textoSecundario(
                              context),
                        ),
                      ),
                    ),
                    // D-B3-04: con casos en la lista, un
                    // detector que falló o llegó a su tope
                    // también se dice (la revisión no fue
                    // completa aunque haya casos que enseñar).
                    if (!todoOk) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: AppEspacio.md,
                            vertical: AppEspacio.sm),
                        decoration: BoxDecoration(
                          color: AppColores.alerta
                              .withValues(alpha: 0.12),
                          borderRadius:
                              BorderRadius.circular(AppRadio.md),
                        ),
                        child: Text(
                          [
                            if (fallos.isNotEmpty)
                              'No se pudo revisar: '
                                  '${fallos.join(', ')}.',
                            if (parciales.isNotEmpty)
                              'Revisión parcial de: '
                                  '${parciales.join(', ')} '
                                  '(tope de lectura alcanzado).',
                          ].join(' '),
                          style: AppTexto.etiqueta.copyWith(
                            color: AppColores.alerta,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    for (final tipo in grupos.keys) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                            4, 8, 4, 4),
                        child: Text(
                          '${_tituloTipo(tipo)} '
                          '(${grupos[tipo]!.length})',
                          style: AppTexto.subtitulo.copyWith(
                              fontWeight: FontWeight.bold),
                        ),
                      ),
                      for (final c in grupos[tipo]!)
                        Padding(
                          padding: const EdgeInsets.only(
                              bottom: AppEspacio.sm),
                          // FB-17: el caso se toca para ir a
                          // su contexto (ficha / auditoría de
                          // la persona / salud del sync) y se
                          // marca «Ya revisado» con el botón:
                          // la marca es por hecho fuente y no
                          // vuelve a salir; un hecho nuevo sí.
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _abrirCaso(c),
                            child: Tarjeta(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 10),
                              child: Row(
                                children: [
                                  IconoModuloBadge.naranja(
                                      _iconoCaso(c.tipo)),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment
                                              .start,
                                      children: [
                                        Text(c.titulo,
                                            style: AppTexto
                                                .subtitulo
                                                .copyWith(
                                                    fontWeight:
                                                        FontWeight
                                                            .bold)),
                                        const SizedBox(
                                            height: 2),
                                        Text(c.detalle,
                                            style: AppTexto
                                                .etiqueta
                                                .copyWith(
                                              color: AppColores
                                                  .textoSecundario(
                                                      context),
                                            )),
                                        // F2F-10 (106-04):
                                        // fecha con fmtFecha
                                        // como en Persona (antes
                                        // ISO crudo) y sin
                                        // duplicar la del caso
                                        // sin_sync, que ya la
                                        // trae en su detalle.
                                        if (c.fecha.isNotEmpty &&
                                            c.tipo != 'sin_sync')
                                          Text(fmtFecha(c.fecha),
                                              style: AppTexto
                                                  .etiqueta
                                                  .copyWith(
                                                color: AppColores
                                                    .textoSecundario(
                                                        context),
                                              )),
                                      ],
                                    ),
                                  ),
                                  // F2F-10 (106-03): la
                                  // acción se LEE, no es un
                                  // icono sin texto.
                                  TextButton.icon(
                                    icon: const Icon(
                                        Icons.check_circle_outline_rounded,
                                        size: 18),
                                    label: const Text('Ya revisado'),
                                    onPressed: () =>
                                        _marcarRevisado(c),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
    );
  }
}
