import 'package:flutter/material.dart';

import '../tiempo.dart';

// 1.50 (A2-25·C): parseo tolerante de los fromMap de este
// archivo — un valor no canónico (bool/texto donde se espera
// num, num donde se espera texto) degrada la fila suelta a
// su default en vez de lanzar y tumbar la lista entera.
String? _textoTolInc(dynamic v) => v is String ? v : null;
int? _intTolInc(dynamic v) =>
    v is num ? v.toInt() : (v is String ? int.tryParse(v.trim()) : null);
bool _flagTolInc(dynamic v) => v == 1 || v == true || v == '1' || v == 'true';

/// Tipo personalizado de incidencia.
/// Revisado por Gemini 2026-10-13.
class TipoIncidencia {
  final String id;
  final String nombre;
  final String? icono;
  final int? color;
  final bool activo;
  final int orden;
  final String? plantillaDescripcion;

  const TipoIncidencia({
    required this.id,
    required this.nombre,
    this.icono,
    this.color,
    this.activo = true,
    this.orden = 0,
    this.plantillaDescripcion,
  });

  factory TipoIncidencia.fromMap(Map<String, dynamic> m) {
    return TipoIncidencia(
      id: '${m['id']}',
      nombre: '${m['nombre'] ?? ''}',
      icono: _textoTolInc(m['icono']),
      color: _intTolInc(m['color']),
      activo: _flagTolInc(m['activo']),
      orden: _intTolInc(m['orden']) ?? 0,
      plantillaDescripcion: _textoTolInc(m['plantilla_descripcion']),
    );
  }

  /// Serialización para SQLite y sync_ops.
  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'nombre': nombre,
      'icono': icono,
      'color': color,
      'activo': activo ? 1 : 0,
      'orden': orden,
      'plantilla_descripcion': plantillaDescripcion,
    };
  }

  /// Resuelve el nombre del icono a IconData.
  IconData get iconoData {
    switch (icono) {
      case 'fitness_center':
        return Icons.fitness_center_rounded;
      case 'build':
        return Icons.build_rounded;
      case 'cleaning_services':
        return Icons.cleaning_services_rounded;
      case 'report':
        return Icons.report_rounded;
      case 'electrical_services':
        return Icons.electrical_services_rounded;
      case 'water_drop':
        return Icons.water_drop_rounded;
      // SL-10 BG-09: los dos casos que el selector del
      // CRUD ya pintaba y el modelo degradaba a etiqueta.
      case 'warning':
        return Icons.warning_amber_rounded;
      case 'info':
        return Icons.info_rounded;
      default:
        return Icons.label_rounded;
    }
  }

  Color get colorData => color != null ? Color(color!) : Colors.grey;
}

/// Incidencia.
/// Revisado por Gemini 2026-10-13.
class Incidencia {
  final String id;
  final String? tipoId;
  final String descripcion;
  final String? detalle;
  final String estado; // pendiente, en_proceso, bloqueada, resuelta
  final String? asignadoA;
  final String prioridad; // alta, media, baja
  final DateTime? fechaLimite;
  final String? ubicacion;
  final String creadaPor;
  // Fix #24 (Sol): nullable para no inventar fechas.
  final DateTime? creadaEn;
  // Resolución
  final String? resueltaPor;
  final DateTime? resueltaEn;
  final String? notaResolucion;
  // Control de concurrencia y sync
  final int version;
  final String syncEstado;
  final DateTime? actualizadoEn;

  const Incidencia({
    required this.id,
    this.tipoId,
    required this.descripcion,
    this.detalle,
    this.estado = 'pendiente',
    this.asignadoA,
    this.prioridad = 'media',
    this.fechaLimite,
    this.ubicacion,
    required this.creadaPor,
    required this.creadaEn,
    this.resueltaPor,
    this.resueltaEn,
    this.notaResolucion,
    this.version = 1,
    this.syncEstado = 'synced',
    this.actualizadoEn,
  });

  factory Incidencia.fromMap(Map<String, dynamic> m) {
    DateTime? _dt(dynamic v) {
      if (v == null) return null;
      if (v is DateTime) return v;
      try {
        return DateTime.parse('$v');
      } catch (_) {
        return null;
      }
    }

    return Incidencia(
      id: '${m['id']}',
      tipoId: _textoTolInc(m['tipo_id']),
      descripcion: '${m['descripcion'] ?? ''}',
      detalle: _textoTolInc(m['detalle']),
      // Argón 1.21 (pregunta 6): red de seguridad — un
      // 'en_revision' del servidor se lee como 'en_proceso'
      // (la UI solo conoce 4 estados con transiciones).
      estado: m['estado'] == 'en_revision'
          ? 'en_proceso'
          : '${m['estado'] ?? 'pendiente'}',
      asignadoA: _textoTolInc(m['asignado_a']),
      prioridad: '${m['prioridad'] ?? 'media'}',
      fechaLimite: _dt(m['fecha_limite']),
      ubicacion: _textoTolInc(m['ubicacion']),
      creadaPor: '${m['creada_por'] ?? ''}',
      // Fix #24: null si inválida, no DateTime.now().
      creadaEn: _dt(m['creada_en']),
      resueltaPor: _textoTolInc(m['resuelta_por']),
      resueltaEn: _dt(m['resuelta_en']),
      notaResolucion: _textoTolInc(m['nota_resolucion']),
      version: _intTolInc(m['version']) ?? 1,
      syncEstado: '${m['sync_estado'] ?? 'synced'}',
      actualizadoEn: _dt(m['actualizado_en']),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'tipo_id': tipoId,
      'descripcion': descripcion,
      'detalle': detalle,
      'estado': estado,
      'asignado_a': asignadoA,
      'prioridad': prioridad,
      'fecha_limite': fechaLimite?.toIso8601String(),
      'ubicacion': ubicacion,
      'creada_por': creadaPor,
      'creada_en': creadaEn?.toIso8601String(),
      'resuelta_por': resueltaPor,
      'resuelta_en': resueltaEn?.toIso8601String(),
      'nota_resolucion': notaResolucion,
      'version': version,
      'sync_estado': syncEstado,
      'actualizado_en': actualizadoEn?.toIso8601String(),
    };
  }

  /// Días abierta (congelado si está resuelta).
  /// Corrección Gemini: no sigue contando tras resolver.
  int get diasAbierta {
    // Fix #24: si creadaEn es null (fecha inválida), retornar 0.
    final inicio = creadaEn;
    if (inicio == null) return 0;
    final fin = (estado == 'resuelta' && resueltaEn != null)
        ? resueltaEn!
        // v1.3.4: hora de La Habana, no la del dispositivo.
        : ahoraHabana();
    // 1.50 (A2-29·C): suelo en 0 — una creadaEn en el futuro
    // (desfase de reloj) daba días NEGATIVOS en la tarjeta.
    final dias = fin.difference(inicio).inDays;
    return dias < 0 ? 0 : dias;
  }

  // v1.3.4: hora de La Habana, no la del dispositivo.
  // AA3 H14: la fecha límite es el ÚLTIMO día válido (la UI la pinta
  // como «Límite: d/m/aaaa»): solo vence cuando ese día ya terminó,
  // no a las 00:00 del propio día.
  bool get vencida {
    final f = fechaLimite;
    if (f == null || estado == 'resuelta') return false;
    final hoy = ahoraHabana();
    return DateTime(hoy.year, hoy.month, hoy.day)
        .isAfter(DateTime(f.year, f.month, f.day));
  }

  bool get estaResuelta => estado == 'resuelta';

  /// Auditoría Definitiva (B-16): política ÚNICA de
  /// transiciones por rol, consumida por el detalle y por el
  /// lote. La máquina de estados es [puedeTransicionarA]; el
  /// rol añade DOS reglas, que son las que el lote ya aplicaba
  /// (Argón #13) y el detalle no:
  /// - Resolver (pasar a 'resuelta') es SOLO del dueño.
  /// - Reabrir (salir de 'resuelta') es SOLO del dueño.
  /// Sin esta política, el mismo entrenador que en el lote no
  /// veía «Resolver» lo tenía en el menú del detalle.
  bool puedeTransicionarAConRol(String nuevo, {required bool esDueno}) {
    if (!puedeTransicionarA(nuevo)) return false;
    if (!esDueno && (nuevo == 'resuelta' || estado == 'resuelta')) {
      return false;
    }
    return true;
  }

  /// ¿Puede transicionar a este estado?
  /// Flujo Gemini: resolución directa, reapertura, bloqueo bidireccional.
  bool puedeTransicionarA(String nuevo) {
    switch (estado) {
      case 'pendiente':
        return nuevo == 'en_proceso' ||
            nuevo == 'bloqueada' ||
            nuevo == 'resuelta'; // resolución directa
      case 'en_proceso':
        return nuevo == 'bloqueada' ||
            nuevo == 'resuelta' ||
            nuevo == 'pendiente';
      case 'bloqueada':
        return nuevo == 'en_proceso' || nuevo == 'pendiente';
      case 'resuelta':
        return nuevo == 'en_proceso'; // reapertura (solo dueño)
      default:
        return false;
    }
  }
}

/// P-GES-16 (1.48, B10-P7): partición de un lote por
/// ELEGIBILIDAD — cada seleccionada se juzga con la misma
/// política del detalle ([Incidencia.puedeTransicionarAConRol])
/// ANTES de tocar nada: las inelegibles no entran al lote,
/// se nombran con su motivo y su selección se conserva
/// para que el dueño decida. PURA.
({
  List<Incidencia> elegibles,
  List<({Incidencia inc, String motivo})> inelegibles
}) partirLoteIncidencias(
  List<Incidencia> seleccionadas,
  String destino, {
  required bool esDueno,
}) {
  final elegibles = <Incidencia>[];
  final inelegibles = <({Incidencia inc, String motivo})>[];
  for (final inc in seleccionadas) {
    if (inc.puedeTransicionarAConRol(destino, esDueno: esDueno)) {
      elegibles.add(inc);
    } else {
      inelegibles.add((
        inc: inc,
        motivo: !esDueno && (destino == 'resuelta' || inc.estado == 'resuelta')
            ? 'solo el dueño puede hacerlo'
            : 'desde «${etiquetaEstadoIncidencia(inc.estado)}» no '
                'puede pasar a «${etiquetaEstadoIncidencia(destino)}»',
      ));
    }
  }
  return (elegibles: elegibles, inelegibles: inelegibles);
}

/// SL-10 G13-3: humanizadores ÚNICOS de estado y
/// prioridad — los mismos textos que pinta la tarjeta
/// de la lista; el detalle los consume en vez de las
/// claves crudas.
String etiquetaEstadoIncidencia(String estado) {
  switch (estado) {
    case 'pendiente':
      return 'Pendiente';
    case 'en_proceso':
      return 'En proceso';
    case 'bloqueada':
      return 'Bloqueada';
    case 'resuelta':
      return 'Resuelta';
    default:
      return estado;
  }
}

/// Como la etiqueta de prioridad de la tarjeta: mapa
/// conocido y capitalización segura (Fix #24).
String etiquetaPrioridadIncidencia(String p) {
  const mapa = {
    'alta': 'Alta',
    'media': 'Media',
    'baja': 'Baja',
  };
  final v = mapa[p.toLowerCase()];
  if (v != null) return v;
  if (p.isEmpty) return 'Sin prioridad';
  return p[0].toUpperCase() + p.substring(1);
}

/// SL-10 G13-3: el nombre humano del campo del
/// historial; un campo nuevo se capitaliza, no se
/// pinta la clave cruda tal cual.
String etiquetaCampoIncidencia(String campo) {
  const mapa = {
    'estado': 'Estado',
    'prioridad': 'Prioridad',
    'descripcion': 'Descripción',
    'detalle': 'Detalle',
    'asignado_a': 'Responsable',
    'fecha_limite': 'Límite',
    'ubicacion': 'Ubicación',
    'tipo_id': 'Tipo',
    'nota_resolucion': 'Nota de resolución',
  };
  final v = mapa[campo];
  if (v != null) return v;
  if (campo.isEmpty) return 'Cambio';
  final limpio = campo.replaceAll('_', ' ');
  return limpio[0].toUpperCase() + limpio.substring(1);
}

/// SL-10 G13-3: el valor de un cambio del historial,
/// humanizado cuando el campo tiene vocabulario
/// (estado/prioridad); el resto va tal cual.
String valorHistorialIncidencia(String campo, String? valor) {
  final v = (valor ?? '').trim();
  if (v.isEmpty) return '-';
  switch (campo) {
    case 'estado':
      return etiquetaEstadoIncidencia(v);
    case 'prioridad':
      return etiquetaPrioridadIncidencia(v);
    default:
      return v;
  }
}

/// Foto de incidencia (offline-first).
class IncidenciaFoto {
  final String id;
  final String incidenciaId;
  final String localPath;
  final String? storagePath;
  final String tipo; // evidencia | resolucion
  final String syncEstado; // pending | uploading | synced | error
  // SL-10 BG-10b: nullable como el `creadaEn` del padre
  // (Fix #24): una fecha ausente/ilegible NO se inventa
  // como «hoy».
  final DateTime? creadoEn;

  const IncidenciaFoto({
    required this.id,
    required this.incidenciaId,
    required this.localPath,
    this.storagePath,
    this.tipo = 'evidencia',
    this.syncEstado = 'pending',
    required this.creadoEn,
  });

  factory IncidenciaFoto.fromMap(Map<String, dynamic> m) {
    return IncidenciaFoto(
      id: '${m['id']}',
      incidenciaId: '${m['incidencia_id']}',
      localPath: '${m['local_path']}',
      storagePath: _textoTolInc(m['storage_path']),
      tipo: '${m['tipo'] ?? 'evidencia'}',
      syncEstado: '${m['sync_estado'] ?? 'pending'}',
      creadoEn: DateTime.tryParse('${m['creado_en'] ?? ''}'),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'incidencia_id': incidenciaId,
      'local_path': localPath,
      'storage_path': storagePath,
      'tipo': tipo,
      'sync_estado': syncEstado,
      'creado_en': creadoEn?.toIso8601String(),
    };
  }
}

/// Comentario de incidencia.
class IncidenciaComentario {
  final String id;
  final String incidenciaId;
  final String texto;
  final String creadoPor;
  // SL-10 BG-10b: nullable (Fix #24 del padre): sin
  // fecha válida no se inventa «hoy».
  final DateTime? creadoEn;
  final String syncEstado;

  const IncidenciaComentario({
    required this.id,
    required this.incidenciaId,
    required this.texto,
    required this.creadoPor,
    required this.creadoEn,
    this.syncEstado = 'pending',
  });

  factory IncidenciaComentario.fromMap(Map<String, dynamic> m) {
    return IncidenciaComentario(
      id: '${m['id']}',
      incidenciaId: '${m['incidencia_id']}',
      texto: '${m['texto'] ?? ''}',
      creadoPor: '${m['creado_por'] ?? ''}',
      creadoEn: DateTime.tryParse('${m['creado_en'] ?? ''}'),
      syncEstado: '${m['sync_estado'] ?? 'pending'}',
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'incidencia_id': incidenciaId,
      'texto': texto,
      'creado_por': creadoPor,
      'creado_en': creadoEn?.toIso8601String(),
      'sync_estado': syncEstado,
    };
  }
}

/// Entrada del historial de cambios.
class IncidenciaHistorial {
  final String id;
  final String incidenciaId;
  final String campo;
  final String? valorAnterior;
  final String? valorNuevo;
  final String cambiadoPor;
  // SL-10 BG-10b: nullable (Fix #24 del padre).
  final DateTime? cambiadoEn;

  const IncidenciaHistorial({
    required this.id,
    required this.incidenciaId,
    required this.campo,
    this.valorAnterior,
    this.valorNuevo,
    required this.cambiadoPor,
    required this.cambiadoEn,
  });

  factory IncidenciaHistorial.fromMap(Map<String, dynamic> m) {
    return IncidenciaHistorial(
      id: '${m['id']}',
      incidenciaId: '${m['incidencia_id']}',
      campo: '${m['campo']}',
      valorAnterior: _textoTolInc(m['valor_anterior']),
      valorNuevo: _textoTolInc(m['valor_nuevo']),
      cambiadoPor: '${m['cambiado_por']}',
      cambiadoEn: DateTime.tryParse('${m['cambiado_en'] ?? ''}'),
    );
  }
}

/// 22/25, PURO: autor a GUARDAR en una fila nueva de incidencia.
/// Antes se guardaba `userId ?? 'desconocido'`: un UUID ilegible
/// o el literal 'desconocido' sin sesión. Ahora: el nombre de la
/// sesión (Duany/Gabriel/Jc) si existe; si no, el telegram_id; si
/// tampoco hay identidad, cadena vacía (la vista muestra 'Sin
/// autor registrado', nunca un nombre inventado). El servidor, por
/// su lado, ya estampa `dev["nombre"]` en sus filas: el nombre
/// local y el del servidor coinciden en el caso normal.
String autorIncidenciaActual({
  String? displayName,
  int? telegramId,
}) {
  final n = (displayName ?? '').trim();
  if (n.isNotEmpty) return n;
  if (telegramId != null) return '$telegramId';
  return '';
}

/// 22/25, PURO: ¿un valor guardado como autor es un nombre
/// fiable? No lo son: vacío, 'desconocido' (filas viejas sin
/// sesión) ni un UUID de Supabase (filas viejas con userId).
bool autorIncidenciaFiable(String? valor) {
  if (valor == null) return false;
  final v = valor.trim();
  if (v.isEmpty || v == 'desconocido') return false;
  if (_reUuid.hasMatch(v)) return false;
  return true;
}

final _reUuid = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
    r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');

/// 22/25, PURO: nombre a MOSTRAR para un autor guardado.
/// - '' o 'desconocido' → 'Sin autor registrado' (honesto: la
///   fila vieja no registró quién; no se inventa un nombre).
/// - El UUID del usuario actual → su nombre de sesión (cubre las
///   filas viejas propias, que guardaban el UUID).
/// - Cualquier otro valor fiable se muestra tal cual (nombres
///   nuevos). Un UUID ajeno no se puede mapear sin tabla de
///   usuarios: se etiqueta 'Sin autor registrado' (la fila no
///   guardó un nombre recuperable, no se inventa uno).
String nombreAutorIncidencia(
  String? valor, {
  String? userIdActual,
  String? displayNameActual,
}) {
  final v = (valor ?? '').trim();
  if (!autorIncidenciaFiable(v)) {
    if (v.isNotEmpty &&
        userIdActual != null &&
        v == userIdActual &&
        (displayNameActual ?? '').trim().isNotEmpty) {
      return displayNameActual!.trim();
    }
    return 'Sin autor registrado';
  }
  return v;
}
