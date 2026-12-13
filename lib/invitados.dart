/// Bloque G de Invitados (v1.5.0): lógica de la bandeja de Gestión.
///
/// El invitado VIVE en Supabase (fuente de verdad suya); Gestión lo
/// lee y actúa por RPC de staff (`invitados_listar`,
/// `invitado_detalle`, `invitado_preparar_conversion`,
/// `invitado_confirmar_conversion`, `invitado_cancelar_conversion`,
/// `invitado_ajustar_clave`,
/// `invitado_eliminar`, `info_publica_guardar/listar`) con el
/// cliente Supabase de la sesión, el patrón de la casa
/// (ficha.dart, panel_permisos.dart, control_acceso.dart).
///
/// La conversión (diseño §7): preparar en Supabase → Inscribir
/// pre-llenado encola la op `inscribir` normal con `invitado_id`,
/// `conversion_uuid` y `medidas_invitado[]` → al confirmarse la
/// subida de la op se llama `invitado_confirmar_conversion`. El
/// estado local de cada conversión vive en `meta`
/// (durable ante cierres de la app: «Reanudar inscripción»).
library;

import 'dart:async';
import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import 'app_log.dart';
import 'auth.dart';
import 'localdb.dart';
import 'sync.dart';
import 'tiempo.dart';

// ---------------------------------------------------------------------------
// Errores legibles de las RPC de invitados
// ---------------------------------------------------------------------------

/// Error de una RPC de invitados con mensaje listo para la UI.
class InvitadoError implements Exception {
  final String codigo;
  final String mensaje;
  const InvitadoError(this.codigo, this.mensaje);
  @override
  String toString() => mensaje;
}

/// Traduce el error crudo de PostgREST (RAISE … USING ERRCODE
/// 'P0001': el código viaja en el texto del mensaje) a lenguaje
/// común. Lo que no se reconoce cae al genérico de conexión.
InvitadoError mapearErrorInvitado(Object e) {
  if (e is InvitadoError) return e;
  final texto = e is PostgrestException ? e.message : '$e';
  if (texto.contains('CONVERSION_EN_CURSO')) {
    return const InvitadoError('CONVERSION_EN_CURSO',
        'Ya hay una conversión en curso para este invitado '
        '(bloqueo de 15 minutos). Si la preparó otro entrenador, '
        'espera a que la complete o a que venza el bloqueo.');
  }
  if (texto.contains('INVITADO_NO_EXISTE')) {
    return const InvitadoError('INVITADO_NO_EXISTE',
        'Este invitado ya no existe: pudo ser eliminado o '
        'convertido desde otro teléfono.');
  }
  if (texto.contains('CONVERSION_INVALIDA')) {
    return const InvitadoError('CONVERSION_INVALIDA',
        'La conversión ya no es válida (fue confirmada o '
        'cancelada). Actualiza la bandeja.');
  }
  if (texto.contains('REPORTES_PLUS_PENDIENTES')) {
    // G142 (carril servidor, X2): al confirmar la conversión
    // el servidor rechaza con P0001 si el invitado tiene un
    // reporte Plus sin decidir — texto llano, no el genérico.
    return const InvitadoError('REPORTES_PLUS_PENDIENTES',
        'Tiene un reporte Plus sin decidir: decídelo antes '
        'de convertirlo.');
  }
  if (texto.contains('CLAVE_INVALIDA') ||
      (texto.contains('DATOS_INVALIDOS') && texto.contains('clave'))) {
    return const InvitadoError('CLAVE_INVALIDA',
        'La clave debe tener de 6 a 32 caracteres, sin espacios.');
  }
  if (texto.contains('reservada solo al dueño') ||
      texto.contains('42501')) {
    // G2 (Argón): error de dominio limpio de las guardas solo-dueño
    // (eliminar invitado, acciones Plus en lote).
    return const InvitadoError('SOLO_DUENO',
        'Acción reservada solo al dueño.');
  }
  if (texto.contains('No autorizado')) {
    return const InvitadoError('NO_AUTORIZADO',
        'Tu usuario no tiene permiso para esta acción.');
  }
  // 1.50 (A9a-15): una PostgrestException NO reconocida es
  // respuesta DEL SERVIDOR, no transporte: con 'SERVIDOR',
  // esErrorTransporteInvitado devuelve false y el llamador no
  // reusa el op_id cacheado como si nada hubiera respondido.
  if (e is PostgrestException) {
    return const InvitadoError('SERVIDOR',
        'El servidor respondió con un error no reconocido. '
        'Inténtalo de nuevo.');
  }
  return const InvitadoError('RED',
      'Sin conexión o error del servidor. Inténtalo de nuevo.');
}

// ---------------------------------------------------------------------------
// Modelos (formas EXACTAS que devuelven las RPC en producción)
// ---------------------------------------------------------------------------

double? _num(dynamic v) {
  if (v is num) return v.toDouble();
  // 1.28 (M4-A11): un número como texto también vale.
  if (v is String) return double.tryParse(v.trim());
  return null;
}

/// 1.28 (M4-A11/R3M4-H2): tolerancia de tipos en los modelos
/// de invitados. Los casts duros (`as num?`, `as String?`)
/// lanzaban con una fila sucia y tumbaban la lista ENTERA.
/// 1.36 (136-325): la migración queda TERMINADA en este
/// archivo — Conteos, PlusDetalle/PlusHistorialItem,
/// ResultadoLote/ItemLote,
/// ConversionServidor/ConversionInvitado y
/// ResultadoMedidasInvitado ya parsean solo con estos
/// helpers; ningún `as num?`/`as String?` queda sobre datos
/// del RPC en invitados.dart.
int? _enteroTolerante(dynamic v) {
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v.trim());
  return null;
}

String? _textoTolerante(dynamic v) {
  if (v == null) return null;
  if (v is String) return v;
  return '$v';
}

/// 1.28 (M4-A11): parsea UNA fila de resumen; si la fila
/// está sucia, se SALTA (lista vacía) en vez de tumbar la
/// lista completa.
List<InvitadoResumen> _resumenSeguro(dynamic j) {
  try {
    if (j is! Map) return const [];
    final r =
        InvitadoResumen.fromJson(j.map((k, v) => MapEntry('$k', v)));
    // F1E-04: una fila sin id válido NO es un invitado: es
    // una fila omitida (el llamador la cuenta en
    // omitidasUltimaLista). Antes un {} entraba como
    // fantasma id='' estado='activo'.
    if (r.id.trim().isEmpty) return const [];
    return [r];
  } catch (_) {
    return const [];
  }
}

/// G5 (panel Bloque G): los instantes que devuelve el servidor se
/// expresan en hora de La Habana con `aHabana` (lib/tiempo.dart),
/// como el resto de la app — NO con `toLocal()` (huso del
/// teléfono), que en un teléfono configurado fuera de Cuba
/// correría todas las fechas de la bandeja. `aHabana` normaliza
/// con `toUtc()` y aplica el offset habanero por fecha: el
/// resultado es el mismo sea cual sea la zona del dispositivo.
DateTime? instanteServidorHabana(dynamic v) {
  if (v is! String || v.isEmpty) return null;
  final d = DateTime.tryParse(v);
  return d == null ? null : aHabana(d);
}

DateTime? _ts(dynamic v) => instanteServidorHabana(v);

/// Medida autodeclarada del invitado tal como la devuelve
/// `invitado_detalle` (sin los datos que el servidor descarta).
class MedidaInvitado {
  final String id;
  final String? fecha; // 'YYYY-MM-DD'
  final double? pesoKg;
  final double? grasaPct;
  final double? pechoCm;
  final double? brazoCm;
  final double? cinturaCm;
  final double? caderaCm;
  final double? musloCm;
  final String? notas;

  const MedidaInvitado({
    required this.id,
    this.fecha,
    this.pesoKg,
    this.grasaPct,
    this.pechoCm,
    this.brazoCm,
    this.cinturaCm,
    this.caderaCm,
    this.musloCm,
    this.notas,
  });

  factory MedidaInvitado.fromJson(Map<String, dynamic> j) {
    return MedidaInvitado(
      id: '${j['id'] ?? ''}',
      fecha: _textoTolerante(j['fecha']),
      pesoKg: _num(j['peso_kg']),
      grasaPct: _num(j['grasa_pct']),
      pechoCm: _num(j['pecho_cm']),
      brazoCm: _num(j['brazo_cm']),
      cinturaCm: _num(j['cintura_cm']),
      caderaCm: _num(j['cadera_cm']),
      musloCm: _num(j['muslo_cm']),
      notas: _textoTolerante(j['notas']),
    );
  }

  /// Forma que espera el servidor en el payload de la op
  /// `inscribir` (Bloque B): la medida se identifica por
  /// `origen_medicion_id` y SOLO se importa si ese id pertenece
  /// a ESTE invitado según el detalle autoritativo.
  Map<String, dynamic> aPayload() {
    return {
      'origen_medicion_id': id,
      if (fecha != null) 'fecha': fecha,
      if (pesoKg != null) 'peso_kg': pesoKg,
      if (grasaPct != null) 'grasa_pct': grasaPct,
      if (pechoCm != null) 'pecho_cm': pechoCm,
      if (brazoCm != null) 'brazo_cm': brazoCm,
      if (cinturaCm != null) 'cintura_cm': cinturaCm,
      if (caderaCm != null) 'cadera_cm': caderaCm,
      if (musloCm != null) 'muslo_cm': musloCm,
      if (notas != null && notas!.isNotEmpty) 'notas': notas,
    };
  }

  /// Resumen corto para listas: «82 kg · 18 % grasa».
  String get resumen {
    final partes = <String>[];
    if (pesoKg != null) partes.add('${_fmtNum(pesoKg!)} kg');
    if (grasaPct != null) partes.add('${_fmtNum(grasaPct!)} % grasa');
    return partes.join(' · ');
  }
}

/// 1.36 H-B3 (136-710): máximo 2 decimales, sin ceros de
/// relleno ni la cola larga de `$v` (82.30000000000001).
/// Función PURA, probada por contrato.
String fmtNumInvitado(double v) {
  if (v == v.roundToDouble()) return '${v.toInt()}';
  var s = v.toStringAsFixed(2);
  while (s.contains('.') && s.endsWith('0')) {
    s = s.substring(0, s.length - 1);
  }
  if (s.endsWith('.')) s = s.substring(0, s.length - 1);
  return s;
}

String _fmtNum(double v) => fmtNumInvitado(v);

/// Fila de la bandeja (`invitados_listar`). SIN datos corporales.
class InvitadoResumen {
  final String id;
  final String nombre;
  final String telefono;
  final String estado; // activo | en_conversion | convertido
  final DateTime? creadoEn;
  final DateTime? caducaEn;
  final int diasRestantes;
  final DateTime? convertidoEn;
  final int? clienteId;
  // 1.40 (conversión automática): origen de la conversión
  // confirmada ('manual' | 'auto_inscripcion'), leído de
  // `invitado_conversiones.origen` vía la RPC. Con la RPC
  // anterior a la oleada llega ausente → null y el invitado
  // se pinta como siempre, sin insignia.
  final String? conversionOrigen;
  // v1.8.0 (Invitados desarrollados): bloque Plus de la lista.
  // Con la RPC vieja (sin la oleada SQL) llegan ausentes → el
  // invitado se pinta como regular, sin romper nada.
  final bool plusActivo;
  final DateTime? plusHasta;
  final int? plusDiasRestantes;
  final String? plusOrigen; // 'pago' | 'cortesia' | null
  final bool telefonoYaCliente;

  // 1.44 (Invitados V3, §12.2a): la solicitud de
  // inscripción que el invitado envió desde su app y
  // sigue pendiente. La RPC `invitados_listar` YA la
  // devuelve (`tiene_solicitud_pendiente`,
  // `solicitud_desde`) y su orden1 la pone por encima
  // de todo en TODOS los filtros — la app no la
  // parseaba: la señal más fuerte de la bandeja era
  // invisible. Sin el campo (RPC vieja), false/null.
  final bool tieneSolicitudPendiente;
  final DateTime? solicitudDesde;

  const InvitadoResumen({
    required this.id,
    required this.nombre,
    required this.telefono,
    required this.estado,
    this.creadoEn,
    this.caducaEn,
    this.diasRestantes = 0,
    this.convertidoEn,
    this.clienteId,
    this.conversionOrigen,
    this.plusActivo = false,
    this.plusHasta,
    this.plusDiasRestantes,
    this.plusOrigen,
    this.telefonoYaCliente = false,
    this.tieneSolicitudPendiente = false,
    this.solicitudDesde,
  });

  factory InvitadoResumen.fromJson(Map<String, dynamic> j) {
    return InvitadoResumen(
      id: '${j['id'] ?? ''}',
      nombre: '${j['nombre'] ?? ''}',
      telefono: '${j['telefono'] ?? ''}',
      estado: '${j['estado'] ?? 'activo'}',
      creadoEn: _ts(j['creado_en']),
      caducaEn: _ts(j['caduca_en']),
      diasRestantes: _enteroTolerante(j['dias_restantes']) ?? 0,
      convertidoEn: _ts(j['convertido_en']),
      clienteId: _enteroTolerante(j['cliente_id']),
      conversionOrigen: _textoTolerante(j['conversion_origen']),
      plusActivo: j['plus_activo'] == true,
      plusHasta: _ts(j['plus_hasta']),
      plusDiasRestantes: _enteroTolerante(j['plus_dias_restantes']),
      plusOrigen: _textoTolerante(j['plus_origen']),
      telefonoYaCliente: j['telefono_ya_cliente'] == true,
      tieneSolicitudPendiente:
          j['tiene_solicitud_pendiente'] == true,
      solicitudDesde: _ts(j['solicitud_desde']),
    );
  }

  // F1E-05: los instantes se serializan como el instante
  // UTC real (con 'Z'): los campos ya vienen convertidos
  // por aHabana (PARED habanera en un DateTime local sin
  // offset) y su toIso8601String desnudo, al releerse con
  // _ts/aHabana, convertía DOS veces y desplazaba las
  // fechas en teléfonos fuera del huso de Cuba.
  // instanteUtcDeHabana interpreta la pared como Habana y
  // devuelve el instante; _ts lo devuelve a pared una
  // sola vez.
  static String? _isoInstanteUtc(DateTime? d) =>
      d == null ? null : instanteUtcDeHabana(d).toIso8601String();

  Map<String, dynamic> toJson() => {
        'id': id,
        'nombre': nombre,
        'telefono': telefono,
        'estado': estado,
        'creado_en': _isoInstanteUtc(creadoEn),
        'caduca_en': _isoInstanteUtc(caducaEn),
        'dias_restantes': diasRestantes,
        'convertido_en': _isoInstanteUtc(convertidoEn),
        'cliente_id': clienteId,
        'conversion_origen': conversionOrigen,
        'plus_activo': plusActivo,
        'plus_hasta': _isoInstanteUtc(plusHasta),
        'plus_dias_restantes': plusDiasRestantes,
        'plus_origen': plusOrigen,
        'telefono_ya_cliente': telefonoYaCliente,
        'tiene_solicitud_pendiente': tieneSolicitudPendiente,
        'solicitud_desde': _isoInstanteUtc(solicitudDesde),
      };

  bool get convertido => estado == 'convertido';

  /// 1.40 (conversión automática): la conversión la hizo el
  /// sistema al inscribirlo el staff con su mismo teléfono
  /// (origen 'auto_inscripcion' de CONV-IMPL-1), no la vía
  /// manual de la ficha. Sin el campo de la RPC, false.
  bool get autoConvertido =>
      convertido && conversionOrigen == 'auto_inscripcion';
  bool get enConversion => estado == 'en_conversion';
  bool get caducaPronto => !convertido && diasRestantes <= 7;
  bool get caducado => !convertido && diasRestantes <= 0;
  bool get plusPorVencer =>
      plusActivo && (plusDiasRestantes ?? 99) <= 7;

  /// C2 (Bloque 3, umbral fijado por Jc 2026-10-24): aviso urgente
  /// cuando al Plus le quedan 3 días o menos. Distinto del filtro
  /// 'plus_por_vencer' de la bandeja (servidor, 7 días): el aviso
  /// es el que apura, el filtro es el que explora.
  bool get plusPorVencerPronto =>
      plusActivo && (plusDiasRestantes ?? 99) <= kDiasAvisoPlusPorVencer;
}

/// C2 (Bloque 3): días del aviso «Plus por vencer» (Jc, 2026-10-24).
const int kDiasAvisoPlusPorVencer = 3;

/// Conteos de cabecera (`invitados_resumen`): vienen del servidor,
/// NUNCA de la página cargada (con paginación mentirían).
class InvitadosConteos {
  final int total;
  final int plus;
  final int plusPorVencer;
  final int porExpirar;
  final int nuevos;

  /// F4 (Bloque 3): totales de caducados y convertidos, con los
  /// mismos números que la lista. null = el servidor aún no los
  /// envía (oleada pendiente): la cabecera no los pinta en vez de
  /// inventarlos desde la página.
  final int? caducados;
  final int? convertidos;

  const InvitadosConteos({
    this.total = 0,
    this.plus = 0,
    this.plusPorVencer = 0,
    this.porExpirar = 0,
    this.nuevos = 0,
    this.caducados,
    this.convertidos,
  });
  factory InvitadosConteos.fromJson(Map<String, dynamic> j) =>
      InvitadosConteos(
        total: _enteroTolerante(j['total']) ?? 0,
        plus: _enteroTolerante(j['plus']) ?? 0,
        plusPorVencer: _enteroTolerante(j['plus_por_vencer']) ?? 0,
        porExpirar: _enteroTolerante(j['por_expirar']) ?? 0,
        nuevos: _enteroTolerante(j['nuevos']) ?? 0,
        caducados: _enteroTolerante(j['caducados']),
        convertidos: _enteroTolerante(j['convertidos']),
      );
  Map<String, dynamic> toJson() => {
        'total': total,
        'plus': plus,
        'plus_por_vencer': plusPorVencer,
        'por_expirar': porExpirar,
        'nuevos': nuevos,
        if (caducados != null) 'caducados': caducados,
        if (convertidos != null) 'convertidos': convertidos,
      };
}

/// Un movimiento del historial del Plus (reporte de pago o acción
/// de staff: cortesía / revocación — G5).
class PlusHistorialItem {
  final String tipo; // reporte_* | plus_cortesia | plus_quitar
  final DateTime? fecha;
  final String? actor;
  final String? motivo;
  final DateTime? hasta;
  final int? dias;
  final double? montoCup;
  const PlusHistorialItem({
    required this.tipo,
    this.fecha,
    this.actor,
    this.motivo,
    this.hasta,
    this.dias,
    this.montoCup,
  });
  factory PlusHistorialItem.fromJson(Map<String, dynamic> j) =>
      PlusHistorialItem(
        tipo: '${j['tipo'] ?? ''}',
        fecha: _ts(j['fecha']),
        actor: _textoTolerante(j['actor']),
        motivo: _textoTolerante(j['motivo']),
        hasta: _ts(j['hasta']),
        dias: _enteroTolerante(j['dias']),
        montoCup: _num(j['monto_cup']),
      );
}

/// Bloque Plus del detalle (v2): estado explícito — revocado NO
/// se confunde con vencido (G5).
class PlusDetalle {
  final String estado; // activo | vencido | revocado | nunca
  final bool activo;
  final DateTime? desde;
  final DateTime? hasta;
  final int? diasRestantes;
  final String? origen; // 'pago' | 'cortesia' | null
  final List<PlusHistorialItem> historial;
  const PlusDetalle({
    this.estado = 'nunca',
    this.activo = false,
    this.desde,
    this.hasta,
    this.diasRestantes,
    this.origen,
    this.historial = const [],
  });
  factory PlusDetalle.fromJson(Map<String, dynamic> j) {
    // SL-X2 (BG-01 residual): guarda de tipo real — un
    // historial que no sea List cae en vacío, no lanza.
    final histRaw = j['historial'];
    final hist = histRaw is List ? histRaw : const [];
    return PlusDetalle(
      estado: '${j['estado'] ?? 'nunca'}',
      activo: j['activo'] == true,
      desde: _ts(j['desde']),
      hasta: _ts(j['hasta']),
      diasRestantes: _enteroTolerante(j['dias_restantes']),
      origen: _textoTolerante(j['origen']),
      historial: [
        for (final h in hist)
          if (h is Map)
            PlusHistorialItem.fromJson(
                h.map((k, v) => MapEntry('$k', v))),
      ],
    );
  }
}

/// Una acción de staff sobre el invitado (invitado_auditoria).
class AccionStaffInvitado {
  final String accion;
  final String? actor;
  final DateTime? fecha;
  final Map<String, dynamic> detalle;
  const AccionStaffInvitado({
    required this.accion,
    this.actor,
    this.fecha,
    this.detalle = const {},
  });
  factory AccionStaffInvitado.fromJson(Map<String, dynamic> j) {
    final d = j['detalle'];
    return AccionStaffInvitado(
      accion: '${j['accion'] ?? ''}',
      actor: _textoTolerante(j['actor']),
      fecha: _ts(j['fecha']),
      detalle: d is Map ? d.map((k, v) => MapEntry('$k', v)) : const {},
    );
  }
}

/// Resultado por ítem de `invitado_accion_lote`.
class ItemLote {
  final String id;
  final bool ok;
  final String codigo; // aplicada | convertido | en_conversion |
  // sin_plus | no_existe | error
  final String? motivo;
  final DateTime? plusHasta;
  final DateTime? caducaEn;
  const ItemLote({
    required this.id,
    required this.ok,
    required this.codigo,
    this.motivo,
    this.plusHasta,
    this.caducaEn,
  });
  factory ItemLote.fromJson(Map<String, dynamic> j) => ItemLote(
        id: '${j['id'] ?? ''}',
        ok: j['ok'] == true,
        codigo: '${j['codigo'] ?? ''}',
        motivo: _textoTolerante(j['motivo']),
        plusHasta: _ts(j['plus_hasta']),
        caducaEn: _ts(j['caduca_en']),
      );
}

/// Resultado completo de un lote: la UI lo pinta desde ESTA
/// respuesta, no de recargar la lista (aunque el refetch falle,
/// el dueño ve qué pasó con cada invitado).
class ResultadoLote {
  final String accion;
  final int aplicados;
  final int omitidos;
  final int fallidos;
  final List<ItemLote> items;
  final bool repetida;
  const ResultadoLote({
    required this.accion,
    this.aplicados = 0,
    this.omitidos = 0,
    this.fallidos = 0,
    this.items = const [],
    this.repetida = false,
  });
  factory ResultadoLote.fromJson(Map<String, dynamic> j) {
    // SL-X2 (BG-01 residual): guarda de tipo real.
    final itemsRaw = j['items'];
    final items = itemsRaw is List ? itemsRaw : const [];
    return ResultadoLote(
      accion: '${j['accion'] ?? ''}',
      aplicados: _enteroTolerante(j['aplicados']) ?? 0,
      omitidos: _enteroTolerante(j['omitidos']) ?? 0,
      fallidos: _enteroTolerante(j['fallidos']) ?? 0,
      repetida: j['repetida'] == true,
      items: [
        for (final i in items)
          if (i is Map)
            ItemLote.fromJson(i.map((k, v) => MapEntry('$k', v))),
      ],
    );
  }
}

/// Conversión 'preparada' que el servidor ve (puede ser de OTRO
/// teléfono: sin registro local no se puede reanudar desde aquí).
class ConversionServidor {
  final String conversionUuid;
  final String? preparadaPor;
  final DateTime? preparadaEn;
  final DateTime? expiraLockEn;
  final bool lockVigente;
  const ConversionServidor({
    required this.conversionUuid,
    this.preparadaPor,
    this.preparadaEn,
    this.expiraLockEn,
    this.lockVigente = false,
  });
  factory ConversionServidor.fromJson(Map<String, dynamic> j) {
    return ConversionServidor(
      conversionUuid: '${j['conversion_uuid'] ?? ''}',
      preparadaPor: _textoTolerante(j['preparada_por']),
      preparadaEn: _ts(j['preparada_en']),
      expiraLockEn: _ts(j['expira_lock_en']),
      lockVigente: j['lock_vigente'] == true,
    );
  }
}

/// Detalle completo (`invitado_detalle`): datos declarados,
/// medidas autodeclaradas sincronizadas y ÚLTIMA SYNC — todo
/// visible ANTES de Convertir (ajuste 5 de Argón: lo que el
/// invitado aún no haya subido se pierde al revocarse su sesión).
class InvitadoDetalle {
  final String id;
  final String nombre;
  final String telefono;
  final String? fechaNac; // 'YYYY-MM-DD'
  // Carnet de invitado (obligatorio desde Clientes 0.9.1): 11
  // dígitos; null en registros viejos (muestran «Sin carnet»).
  final String? carnet;
  final String estado;
  final DateTime? creadoEn;
  final DateTime? caducaEn;
  final bool caducado;
  final DateTime? convertidoEn;
  final int? clienteId;
  final DateTime? ultimaSync;
  final int medicionesSincronizadas;
  final List<MedidaInvitado> mediciones;
  final ConversionServidor? conversionPreparada;
  // 1.40 (conversión automática): origen de la conversión
  // confirmada ('manual' | 'auto_inscripcion'). La RPC lo
  // expone desde la oleada de CONV-IMPL-1; antes llega
  // ausente → null, sin insignia.
  final String? conversionOrigen;
  // v1.8.0 (detalle v2): Plus con estado, acciones de staff y
  // aviso de teléfono compartido con un cliente. Con la RPC vieja
  // llegan ausentes (plus = null, listas vacías).
  final PlusDetalle? plus;
  final List<AccionStaffInvitado> staffAcciones;
  final bool telefonoYaCliente;

  const InvitadoDetalle({
    required this.id,
    required this.nombre,
    required this.telefono,
    this.fechaNac,
    this.carnet,
    required this.estado,
    this.creadoEn,
    this.caducaEn,
    this.caducado = false,
    this.convertidoEn,
    this.clienteId,
    this.ultimaSync,
    this.medicionesSincronizadas = 0,
    this.mediciones = const [],
    this.conversionPreparada,
    this.conversionOrigen,
    this.plus,
    this.staffAcciones = const [],
    this.telefonoYaCliente = false,
  });

  factory InvitadoDetalle.fromJson(Map<String, dynamic> j) {
    // SL-X2 (BG-01 residual): guarda de tipo real también
    // para el mapa del invitado.
    final invRaw = j['invitado'];
    final inv = invRaw is Map ? invRaw : const {};
    final invM = inv.map((k, v) => MapEntry('$k', v));
    // SL-X2 (BG-01 residual): guardas de tipo reales.
    final medsRaw = j['mediciones'];
    final meds = medsRaw is List ? medsRaw : const [];
    final conv = j['conversion_preparada'];
    final plusJ = j['plus'];
    final staffRaw = j['staff_acciones'];
    final staff = staffRaw is List ? staffRaw : const [];
    return InvitadoDetalle(
      id: '${invM['id'] ?? ''}',
      nombre: '${invM['nombre'] ?? ''}',
      telefono: '${invM['telefono'] ?? ''}',
      fechaNac: _textoTolerante(invM['fecha_nac']),
      carnet: _textoTolerante(invM['carnet']),
      estado: '${invM['estado'] ?? 'activo'}',
      creadoEn: _ts(invM['creado_en']),
      caducaEn: _ts(invM['caduca_en']),
      caducado: invM['caducado'] == true,
      convertidoEn: _ts(invM['convertido_en']),
      clienteId: _enteroTolerante(invM['cliente_id']),
      ultimaSync: _ts(j['ultima_sync']),
      medicionesSincronizadas:
          _enteroTolerante(j['mediciones_sincronizadas']) ?? meds.length,
      mediciones: [
        for (final m in meds)
          if (m is Map)
            MedidaInvitado.fromJson(m.map((k, v) => MapEntry('$k', v))),
      ],
      conversionOrigen: _textoTolerante(
          invM['conversion_origen'] ?? j['conversion_origen']),
      conversionPreparada: conv is Map
          ? ConversionServidor.fromJson(
              conv.map((k, v) => MapEntry('$k', v)))
          : null,
      plus: plusJ is Map
          ? PlusDetalle.fromJson(plusJ.map((k, v) => MapEntry('$k', v)))
          : null,
      staffAcciones: [
        for (final a in staff)
          if (a is Map)
            AccionStaffInvitado.fromJson(
                a.map((k, v) => MapEntry('$k', v))),
      ],
      telefonoYaCliente: invM['telefono_ya_cliente'] == true,
    );
  }

  bool get convertido => estado == 'convertido';

  /// 1.40 (conversión automática): convertido por el sistema
  /// al inscribirlo el staff con su mismo teléfono.
  bool get autoConvertido =>
      convertido && conversionOrigen == 'auto_inscripcion';
  bool get enConversion => estado == 'en_conversion';
}

// ---------------------------------------------------------------------------
// Resultado de medidas de la op `inscribir` (Bloque B, por el pull)
// ---------------------------------------------------------------------------

/// Resumen `medidas_invitado` que el servidor adjunta al resultado
/// de la op `inscribir` cuando la inscripción convierte a un
/// invitado: {estado, importadas, duplicadas, descartadas, motivo}.
class ResultadoMedidasInvitado {
  /// 'verificadas' | 'no_verificadas'
  final String estado;
  final int importadas;
  final int duplicadas;
  final int descartadas;
  final String? motivo;

  const ResultadoMedidasInvitado({
    required this.estado,
    this.importadas = 0,
    this.duplicadas = 0,
    this.descartadas = 0,
    this.motivo,
  });

  bool get verificadas => estado == 'verificadas';

  Map<String, dynamic> toJson() => {
        'estado': estado,
        'importadas': importadas,
        'duplicadas': duplicadas,
        'descartadas': descartadas,
        if (motivo != null) 'motivo': motivo,
      };

  factory ResultadoMedidasInvitado.fromJson(Map<String, dynamic> j) {
    return ResultadoMedidasInvitado(
      estado: '${j['estado'] ?? 'no_verificadas'}',
      importadas: _enteroTolerante(j['importadas']) ?? 0,
      duplicadas: _enteroTolerante(j['duplicadas']) ?? 0,
      descartadas: _enteroTolerante(j['descartadas']) ?? 0,
      motivo: _textoTolerante(j['motivo']),
    );
  }

  String get motivoLegible {
    switch (motivo) {
      case 'sin_invitado_id':
        return 'la inscripción no llevó el identificador del invitado';
      case 'consulta_fallida':
        return 'no se pudo consultar el detalle del invitado al aplicar la inscripción';
      case 'conversion_otro_cliente':
        return 'el invitado ya estaba convertido en otro cliente';
      default:
        return motivo ?? 'sin motivo registrado';
    }
  }

  /// Texto listo para la UI del detalle.
  /// 1.36 H-B3 (136-710): plural real (sin «(s)») y sin
  /// mayúsculas de máquina («NO» → «no»).
  String get texto {
    if (!verificadas) {
      return 'Las medidas del invitado no se importaron: no se '
          'pudieron verificar ($motivoLegible). La inscripción '
          'sí se completó.';
    }
    final partes = <String>[
      importadas == 1
          ? '1 importada'
          : '$importadas importadas',
    ];
    if (duplicadas > 0) partes.add('$duplicadas ya existían');
    if (descartadas > 0) {
      partes.add(descartadas == 1
          ? '1 descartada'
          : '$descartadas descartadas');
    }
    return 'Medidas del invitado verificadas: ${partes.join(' · ')}.';
  }
}

/// Extrae el resumen de medidas del resultado de una op (acepta el
/// JSON crudo de `resultado_servidor`, ya decodificado o el mapa
/// envuelto con clave `resultado`). Null si la op no traía medidas.
ResultadoMedidasInvitado? resultadoMedidasDeOp(dynamic resultadoOp) {
  final nucleo = nucleoResultado(resultadoOp);
  if (nucleo == null) return null;
  final m = nucleo['medidas_invitado'];
  if (m is! Map) return null;
  return ResultadoMedidasInvitado.fromJson(
      m.map((k, v) => MapEntry('$k', v)));
}

// ---------------------------------------------------------------------------
// Datos para abrir Inscribir pre-llenado (conversión)
// ---------------------------------------------------------------------------

/// Carnet de 6 dígitos (AAMMDD) derivado de una fecha de nacimiento
/// ISO 'YYYY-MM-DD' — el pre-llenado de la conversión. Null si la
/// fecha no viene o no es válida.
String? carnetDesdeFechaNac(String? fechaNac) {
  if (fechaNac == null || fechaNac.length < 10) return null;
  final entrada = fechaNac.substring(0, 10);
  final f = DateTime.tryParse(entrada);
  if (f == null) return null;
  // Ronda 17 M5-H1: DateTime normaliza desbordes (30-feb → 2-mar):
  // si la fecha reconstruida no es la entrada, la entrada no era real.
  final reconstruida = '${f.year.toString().padLeft(4, '0')}-'
      '${f.month.toString().padLeft(2, '0')}-'
      '${f.day.toString().padLeft(2, '0')}';
  if (reconstruida != entrada) return null;
  final yy = (f.year % 100).toString().padLeft(2, '0');
  final mm = f.month.toString().padLeft(2, '0');
  final dd = f.day.toString().padLeft(2, '0');
  return '$yy$mm$dd';
}

/// Valida un carnet de invitado (11 dígitos): formato + que los
/// primeros 6 (AAMMDD) formen una fecha real (con bisiestos).
/// Ronda 17 M5-H1. Regla espejo de fechaNacDeCarnet: ancla de
/// siglo + round-trip anti-desborde con DateTime.
bool validarCarnetInvitado11(String? carnet) {
  final d = (carnet ?? '').replaceAll(RegExp(r'[^0-9]'), '');
  if (!RegExp(r'^\d{11}$').hasMatch(d)) return false;
  final anio2 = int.tryParse(d.substring(0, 2)) ?? -1;
  final mes = int.tryParse(d.substring(2, 4)) ?? 0;
  final dia = int.tryParse(d.substring(4, 6)) ?? 0;
  if (anio2 < 0 || mes < 1 || mes > 12 || dia < 1 || dia > 31) {
    return false;
  }
  final hoy = ahoraHabana();
  final anio = anio2 + ((anio2 <= hoy.year % 100) ? 2000 : 1900);
  try {
    final f = DateTime(anio, mes, dia);
    return f.month == mes && f.day == dia;
  } catch (_) {
    return false;
  }
}

/// Lo que Inscribir necesita para convertir a un invitado: el
/// pre-llenado de `invitado_preparar_conversion` + las medidas del
/// detalle (las sincronizadas, visibles antes de convertir).
class DatosConversionInvitado {
  final String invitadoId;
  final String conversionUuid;
  final String nombre;
  final String telefono;
  final String? fechaNac;
  // Ronda 3-9 #9: carnet real del invitado (11 dígitos). Sin él,
  // reanudar solo llevaba el derivado de fechaNac y se perdía el
  // carnet cuando fechaNac faltaba o era inválida.
  final String? carnet;
  final List<MedidaInvitado> medidas;

  /// 1.35 (corrección E3, C10-01): la conversión nació SIN
  /// conexión (preparación local): su uuid es del teléfono y
  /// el servidor aún no la conoce. Viaja en el payload de la
  /// op `inscribir` para que una reconstrucción del registro
  /// desde la cola conserve la marca (ver
  /// [reconstruccionDesdeOps]).
  final bool nacidaOffline;

  const DatosConversionInvitado({
    required this.invitadoId,
    required this.conversionUuid,
    required this.nombre,
    required this.telefono,
    this.fechaNac,
    this.carnet,
    this.medidas = const [],
    this.nacidaOffline = false,
  });

  String? get carnetSugerido => carnetDesdeFechaNac(fechaNac);

  /// Medidas en la forma del payload de la op `inscribir`.
  List<Map<String, dynamic>> get medidasPayload =>
      [for (final m in medidas) m.aPayload()];
}

// ---------------------------------------------------------------------------
// Máquina de estados LOCAL de la conversión (durable en `meta`)
// ---------------------------------------------------------------------------

enum EstadoConversion {
  /// Preparada en Supabase; el formulario aún no se guardó.
  preparada,

  /// La op `inscribir` ya se encoló (opUuid guardado); falta que
  /// suba y que se confirme la conversión en Supabase.
  opEncolada,

  /// Confirmada en Supabase: el invitado ya es el cliente.
  confirmada,

  /// La op `inscribir` fue rechazada por el servidor.
  opRechazada,

  /// El staff canceló la preparación.
  cancelada,
}

class ConversionInvitado {
  final String invitadoId;

  /// Mutable desde 1.35 (campo nº 14 de Clientes): una
  /// conversión nacida sin conexión lleva un uuid LOCAL que
  /// la verificación sustituye por el que el servidor emite
  /// al prepararla ya con red, antes de confirmar.
  String conversionUuid;
  EstadoConversion estado;
  String? opUuid;
  int? clienteId;
  ResultadoMedidasInvitado? resultadoMedidas;

  /// 1.35 (campo nº 14 de Clientes): la preparación nació en
  /// este teléfono SIN conexión — el servidor aún no conoce
  /// [conversionUuid]. Al confirmar, la verificación primero
  /// prepara la conversión en el servidor y adopta su uuid
  /// (ver [InvitadosService.verificarConversiones]).
  bool nacidaOffline;

  /// 1.31 (Yunque A): mensaje legible del último intento de
  /// confirmar la conversión en el servidor que FALLÓ. Antes el
  /// barrido se tragaba el error y la conversión quedaba «en
  /// curso» para siempre sin que nadie viera por qué; ahora el
  /// fallo queda guardado y la ficha lo enseña con su reintento.
  /// Se limpia al confirmar.
  String? errorConfirmacion;
  final String creadaEn;
  String actualizadaEn;

  ConversionInvitado({
    required this.invitadoId,
    required this.conversionUuid,
    required this.estado,
    this.opUuid,
    this.clienteId,
    this.resultadoMedidas,
    this.errorConfirmacion,
    this.nacidaOffline = false,
    required this.creadaEn,
    required this.actualizadaEn,
  });

  Map<String, dynamic> toJson() => {
        'invitado_id': invitadoId,
        'conversion_uuid': conversionUuid,
        'estado': estado.name,
        if (opUuid != null) 'op_uuid': opUuid,
        if (clienteId != null) 'cliente_id': clienteId,
        if (resultadoMedidas != null)
          'resultado_medidas': resultadoMedidas!.toJson(),
        if (errorConfirmacion != null)
          'error_confirmacion': errorConfirmacion,
        if (nacidaOffline) 'nacida_offline': true,
        'creada_en': creadaEn,
        'actualizada_en': actualizadaEn,
      };

  factory ConversionInvitado.fromJson(Map<String, dynamic> j) {
    final rm = j['resultado_medidas'];
    return ConversionInvitado(
      invitadoId: '${j['invitado_id'] ?? ''}',
      conversionUuid: '${j['conversion_uuid'] ?? ''}',
      estado: EstadoConversion.values.firstWhere(
        (e) => e.name == '${j['estado'] ?? ''}',
        orElse: () => EstadoConversion.preparada,
      ),
      opUuid: _textoTolerante(j['op_uuid']),
      clienteId: _enteroTolerante(j['cliente_id']),
      resultadoMedidas: rm is Map
          ? ResultadoMedidasInvitado.fromJson(
              rm.map((k, v) => MapEntry('$k', v)))
          : null,
      errorConfirmacion: _textoTolerante(j['error_confirmacion']),
      nacidaOffline: j['nacida_offline'] == true,
      creadaEn: '${j['creada_en'] ?? ''}',
      actualizadaEn: '${j['actualizada_en'] ?? ''}',
    );
  }
}

/// 1.31 (Yunque A): ¿la conversión quedó con la confirmación en
/// el servidor PENDIENTE por un fallo ya registrado? Es el caso
/// que la ficha y la insignia de la lista enseñan como
/// «Conversión pendiente de confirmar» (distinto del «en curso»
/// normal que aún espera su sync). Función PURA.
bool confirmacionConversionPendiente(ConversionInvitado? c) =>
    c != null &&
    c.estado == EstadoConversion.opEncolada &&
    (c.errorConfirmacion ?? '').isNotEmpty;

/// Qué hacer con una conversión `opEncolada` según el estado que
/// la op tiene en la cola local y su resultado del servidor.
/// Función PURA (la cubren los tests del Bloque G).
enum AccionConversion {
  ninguna,
  confirmarEnServidor,
  marcarOpRechazada,
  yaConfirmada,

  /// (1.36 H-A2 136-708) la op se APLICÓ pero su resultado no
  /// trae el cliente creado: no es «todo bien» ni «esperar» —
  /// es un error de revisión que la ficha debe enseñar con
  /// acción de reintento.
  opAplicadaSinCliente,
}

AccionConversion accionParaConversion({
  required ConversionInvitado conv,
  required String? opEstado,
  required dynamic opResultado,
}) {
  if (conv.estado == EstadoConversion.confirmada) {
    return AccionConversion.yaConfirmada;
  }
  if (conv.estado != EstadoConversion.opEncolada) {
    return AccionConversion.ninguna;
  }
  if (opEstado == 'aplicada') {
    // Solo se confirma si el resultado trae el cliente creado;
    // sin él, algo va mal y no se toca Supabase — pero (136-708)
    // tampoco se espera en silencio: es revisión/error.
    return extraerIdDeResultado(opResultado, 'cliente_id') != null
        ? AccionConversion.confirmarEnServidor
        : AccionConversion.opAplicadaSinCliente;
  }
  if (opEstado == 'rechazada') return AccionConversion.marcarOpRechazada;
  // pendiente / enviada / error / necesita_revision / sin op: esperar.
  return AccionConversion.ninguna;
}

/// G3 (panel Bloque G): vigencia de una conversión local
/// `preparada` contrastada con la que el servidor ve AHORA. El
/// lock de la preparación dura 15 min (TTL del diseño §7): si
/// venció, la preparación del servidor desapareció o es OTRA
/// (otro teléfono preparó después), reanudar con el uuid local
/// solo produciría una op rechazada. Función PURA.
enum VigenciaConversionPreparada {
  /// Mismo uuid en el servidor y lock vigente: se puede reanudar.
  vigente,

  /// Mismo uuid pero el lock ya venció.
  vencida,

  /// El servidor ve OTRA preparación (la local ya no existe).
  ajena,

  /// El servidor ya no ve preparación alguna para el invitado.
  ausente,
}

VigenciaConversionPreparada vigenciaPreparada(
    ConversionInvitado local, ConversionServidor? enServidor) {
  if (enServidor == null) return VigenciaConversionPreparada.ausente;
  if (enServidor.conversionUuid != local.conversionUuid) {
    return VigenciaConversionPreparada.ajena;
  }
  if (!enServidor.lockVigente) return VigenciaConversionPreparada.vencida;
  return VigenciaConversionPreparada.vigente;
}

/// Cómo se retoma una conversión en el detalle («Reanudar
/// inscripción»), combinando el registro local con lo que el
/// servidor ve. Función PURA.
enum ReanudarConversion {
  ninguna,
  abrirInscribir,
  esperandoSync,
  verResultado,
  revisarFallo,
}

ReanudarConversion reanudarPara({
  required ConversionInvitado? local,
  required ConversionServidor? enServidor,
}) {
  if (local != null) {
    switch (local.estado) {
      case EstadoConversion.preparada:
        // (1.36 H-A2 136-708) la preparación NACIDA OFFLINE no
        // existe en el servidor (no hay lock que validar): se
        // reanuda en el propio teléfono, que es donde nació.
        if (local.nacidaOffline) return ReanudarConversion.abrirInscribir;
        // G3: «Reanudar» solo se ofrece si la preparación sigue
        // vigente en el servidor (uuid + lock). Con el lock
        // vencido o la preparación desaparecida, el registro
        // local se reconcilia a cancelada (ver
        // reconciliarPreparadaObsoleta) y el detalle ofrece
        // preparar una conversión NUEVA.
        return vigenciaPreparada(local, enServidor) ==
                VigenciaConversionPreparada.vigente
            ? ReanudarConversion.abrirInscribir
            : ReanudarConversion.ninguna;
      case EstadoConversion.opEncolada:
        return ReanudarConversion.esperandoSync;
      case EstadoConversion.confirmada:
        return ReanudarConversion.verResultado;
      case EstadoConversion.opRechazada:
        return ReanudarConversion.revisarFallo;
      case EstadoConversion.cancelada:
        return ReanudarConversion.ninguna;
    }
  }
  // Sin registro local: una preparación del servidor con el lock
  // vigente es de otro teléfono/entrenador — no se reanuda aquí;
  // «Convertir» responderá CONVERSION_EN_CURSO hasta que venza.
  return ReanudarConversion.ninguna;
}

/// Datos de conversión que lleva una fila de `ops_queue`
/// (payload de la op `inscribir` de una conversión).
class DatosOpConversion {
  final String invitadoId;
  final String conversionUuid;
  final String opUuid;
  final String? creadaTs;

  /// 1.35 (corrección E3, C10-01): la op declara si la
  /// conversión nació sin conexión (clave
  /// `conversion_nacida_offline` del payload, que solo se
  /// escribe cuando es cierta). Sin esta marca, un registro
  /// reconstruido desde la cola repetiría el desenlace del
  /// bloqueante: confirmar con un uuid que el servidor no
  /// conoce.
  final bool nacidaOffline;
  const DatosOpConversion({
    required this.invitadoId,
    required this.conversionUuid,
    required this.opUuid,
    this.creadaTs,
    this.nacidaOffline = false,
  });
}

/// Extrae los datos de conversión de una fila de la cola; null
/// si la op no es de conversión (inscripción normal, payload sin
/// los ids o corrupto).
DatosOpConversion? datosConversionDeOp(Map<String, dynamic> fila) {
  final crudo = fila['payload'];
  Map<String, dynamic>? payload;
  if (crudo is String && crudo.isNotEmpty) {
    try {
      final d = jsonDecode(crudo);
      if (d is Map) payload = d.map((k, v) => MapEntry('$k', v));
    } catch (_) {}
  } else if (crudo is Map) {
    payload = crudo.map((k, v) => MapEntry('$k', v));
  }
  if (payload == null) return null;
  final inv = payload['invitado_id'];
  final conv = payload['conversion_uuid'];
  final uuid = fila['op_uuid'];
  if (inv is! String || inv.isEmpty) return null;
  if (conv is! String || conv.isEmpty) return null;
  if (uuid is! String || uuid.isEmpty) return null;
  return DatosOpConversion(
    invitadoId: inv,
    conversionUuid: conv,
    opUuid: uuid,
    creadaTs: _textoTolerante(fila['creada_ts']),
    nacidaOffline: payload['conversion_nacida_offline'] == true,
  );
}

/// G1(b) (panel Bloque G): reconstrucción de registros locales
/// de conversión desde la cola de ops — ninguna op de conversión
/// puede quedar huérfana por un cierre de la app. Función PURA:
/// devuelve los registros a persistir (creados o actualizados).
/// - Sin registro: se crea `opEncolada` con el uuid de la op
///   (si hay varias ops del invitado, manda la ÚLTIMA: [ops]
///   viene ordenada por creada_ts ascendente).
/// - Registro `preparada` con el MISMO uuid: la op ya se encoló
///   → pasa a `opEncolada` con su op_uuid.
/// - Registro ya resuelto (cancelada/opRechazada) con OTRO uuid:
///   la op es de una conversión posterior → el registro la sigue.
/// - Registro activo con otro uuid o ya confirmado: no se toca.
List<ConversionInvitado> reconstruccionDesdeOps({
  required List<Map<String, dynamic>> ops,
  required List<ConversionInvitado> existentes,
}) {
  final ultimaPorInvitado = <String, DatosOpConversion>{};
  for (final fila in ops) {
    final datos = datosConversionDeOp(fila);
    if (datos != null) ultimaPorInvitado[datos.invitadoId] = datos;
  }
  final porId = {for (final c in existentes) c.invitadoId: c};
  final ahora = isoHabana(ahoraHabana());
  final res = <ConversionInvitado>[];
  for (final datos in ultimaPorInvitado.values) {
    final ex = porId[datos.invitadoId];
    if (ex == null) {
      res.add(ConversionInvitado(
        invitadoId: datos.invitadoId,
        conversionUuid: datos.conversionUuid,
        estado: EstadoConversion.opEncolada,
        opUuid: datos.opUuid,
        // E3 (C10-01): el registro que NACE de la op hereda
        // la marca que la op declara; la rama de mutación de
        // la previa (debajo) la conserva porque no reconstruye
        // el registro.
        nacidaOffline: datos.nacidaOffline,
        creadaEn: datos.creadaTs ?? ahora,
        actualizadaEn: ahora,
      ));
    } else if (ex.conversionUuid == datos.conversionUuid &&
        ex.estado == EstadoConversion.preparada) {
      ex.estado = EstadoConversion.opEncolada;
      ex.opUuid = datos.opUuid;
      res.add(ex);
    } else if (ex.conversionUuid != datos.conversionUuid &&
        (ex.estado == EstadoConversion.cancelada ||
            ex.estado == EstadoConversion.opRechazada)) {
      res.add(ConversionInvitado(
        invitadoId: datos.invitadoId,
        conversionUuid: datos.conversionUuid,
        estado: EstadoConversion.opEncolada,
        opUuid: datos.opUuid,
        nacidaOffline: datos.nacidaOffline,
        creadaEn: datos.creadaTs ?? ahora,
        actualizadaEn: ahora,
      ));
    }
  }
  return res;
}

/// G1(a) (panel Bloque G): secuencia durable al guardar la
/// inscripción de una conversión. El op_uuid lo genera el
/// llamador ANTES, y el registro local `opEncolada` con ESE uuid
/// se persiste ANTES de encolar la op (que se encola con ese
/// mismo uuid vía [encolar]). Si la app muere entre ambos pasos
/// queda un registro apuntando a una op inexistente — que la
/// verificación devuelve a `preparada` — pero JAMÁS una op
/// huérfana sin registro: esa era la fuga (la op subía, creaba
/// el cliente y nadie confirmaba la conversión).
Future<void> encolarInscripcionConversion({
  required String invitadoId,
  required String conversionUuid,
  required String opUuid,
  required Future<void> Function(String opUuid) encolar,
}) async {
  final store = ConversionInvitadoStore();
  final previa = await store.leer(invitadoId);
  final ahoraIso = isoHabana(ahoraHabana());
  // 1.35 (corrección E3, C10-01 — BLOQUEANTE): el registro
  // nuevo HEREDA de la previa lo que describe el ORIGEN de
  // la conversión y su resultado acumulado: `nacidaOffline`
  // (sin ella, la verificación confirma con el uuid local
  // que el servidor no conoce y la conversión jamás se
  // confirma), `creadaEn`, `clienteId` y `resultadoMedidas`.
  // NO hereda `errorConfirmacion`: es el fallo del intento
  // anterior y la op nueva nace limpia — la verificación lo
  // volverá a escribir si este intento también falla.
  await store.guardar(ConversionInvitado(
    invitadoId: invitadoId,
    conversionUuid: conversionUuid,
    estado: EstadoConversion.opEncolada,
    opUuid: opUuid,
    clienteId: previa?.clienteId,
    resultadoMedidas: previa?.resultadoMedidas,
    nacidaOffline: previa?.nacidaOffline ?? false,
    creadaEn: previa?.creadaEn ?? ahoraIso,
    actualizadaEn: ahoraIso,
  ));
  await encolar(opUuid);
}

/// G1(b): adopción de la conversión preparada que el servidor
/// ve cuando el registro local se perdió (la app murió entre la
/// RPC `invitado_preparar_conversion` y el guardado local: el
/// lock remoto existe pero este teléfono perdió el uuid). Solo
/// se adopta si la preparó EL USUARIO ACTUAL (`preparada_por`
/// trae su email alias o su usuario): la preparación de otro
/// entrenador no se adopta desde aquí. Función PURA.
ConversionInvitado? conversionAdoptableDesdeDetalle({
  required InvitadoDetalle detalle,
  required String usuarioActual,
}) {
  if (detalle.convertido) return null;
  final srv = detalle.conversionPreparada;
  if (srv == null || !srv.lockVigente) return null;
  // 1.50 (A9a-18): sin uuid no hay conversión adoptable.
  if (srv.conversionUuid.trim().isEmpty) return null;
  if (detalle.id.trim().isEmpty) return null;
  final por = (srv.preparadaPor ?? '').trim().toLowerCase();
  if (por.isEmpty) return null;
  final porUsuario = por.contains('@') ? por.split('@').first : por;
  final actual = usuarioActual.trim().toLowerCase();
  if (actual.isEmpty || porUsuario != actual) return null;
  final ahora = isoHabana(ahoraHabana());
  return ConversionInvitado(
    invitadoId: detalle.id,
    conversionUuid: srv.conversionUuid,
    estado: EstadoConversion.preparada,
    creadaEn:
        srv.preparadaEn != null ? isoHabana(srv.preparadaEn!) : ahora,
    actualizadaEn: ahora,
  );
}

/// G4 (panel Bloque G): «Eliminar invitado» se bloquea mientras
/// haya una conversión sin resolver: registro local activo
/// (preparada/opEncolada) o preparación vigente en el servidor.
/// Eliminar entonces dejaría una op `inscribir` capaz de crear
/// el cliente después, sin confirmación posible, y borraría el
/// meta local que la rastrea. Función PURA.
bool eliminarInvitadoBloqueado({
  required ConversionInvitado? local,
  required ConversionServidor? enServidor,
}) {
  if (local != null &&
      (local.estado == EstadoConversion.preparada ||
          local.estado == EstadoConversion.opEncolada)) {
    return true;
  }
  return enServidor != null && enServidor.lockVigente;
}

/// Registro durable de conversiones en la tabla `meta`
/// (sobrevive al cierre de la app; clave por invitado).
class ConversionInvitadoStore {
  static const prefijo = 'conversion_invitado_';

  Future<void> guardar(ConversionInvitado c) async {
    c.actualizadaEn = isoHabana(ahoraHabana());
    await LocalDb.instance
        .setMeta('$prefijo${c.invitadoId}', jsonEncode(c.toJson()));
  }

  /// Parseo de UN valor guardado (el de [leer], compartido
  /// con [todas] desde A9a-02).
  static ConversionInvitado? _desdeValor(String? v) {
    if (v == null || v.isEmpty) return null;
    try {
      final j = jsonDecode(v);
      if (j is Map) {
        return ConversionInvitado.fromJson(
            j.map((k, val) => MapEntry('$k', val)));
      }
    } catch (_) {}
    return null;
  }

  Future<ConversionInvitado?> leer(String invitadoId) async {
    final v = await LocalDb.instance.getMeta('$prefijo$invitadoId');
    return _desdeValor(v);
  }

  Future<List<ConversionInvitado>> todas() async {
    // 1.49 (A9a-02): UNA consulta con clave y valor
    // (metasValoresConPrefijo) en vez de un getMeta por
    // registro en serie; el orden de filas es el de la
    // misma consulta que antes traía solo las claves.
    final valores =
        await LocalDb.instance.metasValoresConPrefijo(prefijo);
    final res = <ConversionInvitado>[];
    for (final v in valores.values) {
      final c = _desdeValor(v);
      if (c != null) res.add(c);
    }
    return res;
  }

  Future<void> borrar(String invitadoId) async {
    await LocalDb.instance.setMeta('$prefijo$invitadoId', '');
  }
}

// ---------------------------------------------------------------------------
// Servicio RPC (staff) + verificación de conversiones pendientes
// ---------------------------------------------------------------------------

/// Ciclo de vida del op_id de un lote (G4.3 de Argón, el punto
/// crítico del diseño): el MISMO op_id se reutiliza SOLO cuando
/// la llamada falló por transporte (error RED: sin respuesta de
/// la RPC) y se reintenta la intención idéntica. En cuanto la RPC
/// responde — aunque traiga ítems fallidos — la intención queda
/// consumida: un reintento posterior (sobre el subconjunto que
/// sea) genera un op_id NUEVO, porque reusar el viejo devolvería
/// el resultado cacheado del lote original y los fallidos jamás
/// se ejecutarían.
class AccionLoteInvitados {
  String _opId = const Uuid().v4();
  String _huella = '';
  bool _enVuelo = false;

  /// F1E-02: la pareja (huella, op_id) se PERSISTE en meta
  /// hasta el desenlace del lote. La definición VIVA de
  /// `invitado_accion_lote` (verificada con
  /// pg_get_functiondef, 2026-12-10) deduplica SOLO por
  /// op_id dentro de 24 h y `plus_cortesia` apila días
  /// (GREATEST(activo_hasta, now()) + p_dias): si el
  /// proceso moría tras aplicar el servidor y el reintento
  /// manual generaba un op_id nuevo, los días se apilaban.
  /// Con la pareja durable, el reintento idéntico tras la
  /// muerte del proceso reutiliza el MISMO op_id y el
  /// servidor devuelve el resultado cacheado.
  static const _metaLotePendiente = 'invitado_lote_pendiente_v1';

  Future<void> _cargarLotePersistido() async {
    if (_huella.isNotEmpty) return;
    try {
      final raw =
          await LocalDb.instance.getMeta(_metaLotePendiente);
      if (raw == null || raw.isEmpty) return;
      final j = jsonDecode(raw);
      if (j is Map &&
          '${j['huella'] ?? ''}'.isNotEmpty &&
          '${j['op_id'] ?? ''}'.isNotEmpty) {
        _huella = '${j['huella']}';
        _opId = '${j['op_id']}';
      }
    } catch (_) {}
  }

  /// 1.50 A9a-14: persistir la intención es FAIL-CLOSED —
  /// antes el fallo se tragaba y la RPC salía igual: si el
  /// proceso moría tras aplicar el servidor, el reintento
  /// nacía con op_id nuevo y los días se apilaban. Ahora
  /// se reintenta la persistencia y, si sigue fallando,
  /// devuelve false y [ejecutar] NO llama a la RPC.
  Future<bool> _persistirLote() async {
    for (var intento = 0; intento < 2; intento++) {
      try {
        await LocalDb.instance.setMeta(
            _metaLotePendiente,
            jsonEncode({'huella': _huella, 'op_id': _opId}));
        return true;
      } catch (e) {
        AppLog.error('invitados', 'persistir_lote_fallo',
            d: 'intento=$intento $e');
      }
    }
    return false;
  }

  Future<void> _limpiarLotePersistido() async {
    _huella = '';
    try {
      await LocalDb.instance.setMeta(_metaLotePendiente, '');
    } catch (_) {}
  }

  /// El op_id (UUID de idempotencia) usado por la última llamada a
  /// [ejecutar]. E4 lo persiste como lote_id junto al resultado
  /// ANTES de pintar el resumen.
  String get opIdActual => _opId;

  /// 1.39 (Argón M6-08): ¿hay una ejecución en curso? El
  /// ejecutor es un singleton COMPARTIDO por la lista y el
  /// detalle y su huella/op_id son mutables sin lock: dos
  /// ejecuciones concurrentes se pisaban (una cambiaba el
  /// op_id a mitad de la otra). [ejecutar] rechaza la
  /// segunda mientras una vive; las pantallas consultan
  /// esto para no ofrecer el gesto.
  bool get enVuelo => _enVuelo;

  /// (1.36 H-A2 136-709) la huella se calcula sobre los ids
  /// ORDENADOS y ÚNICOS: el mismo conjunto elegido en otro
  /// orden (o con un duplicado de la selección) es la MISMA
  /// intención y debe reutilizar el op_id; antes, reordenar la
  /// selección generaba un op_id nuevo para el mismo lote.
  static String _huellaDe(
      List<String> ids, String accion, int? dias, String? motivo) {
    final unicos = ids.toSet().toList()..sort();
    return '$accion|${dias ?? ''}|${motivo ?? ''}|${unicos.join(',')}';
  }

  Future<ResultadoLote> ejecutar(
    InvitadosService svc, {
    required List<String> ids,
    required String accion,
    int? dias,
    String? motivo,
  }) async {
    // 1.39 (Argón M6-08): una sola ejecución a la vez —
    // ver [enVuelo].
    if (_enVuelo) {
      throw StateError(
          'Ya hay una acción de lote en curso: espera a que '
          'termine.');
    }
    _enVuelo = true;
    try {
      // F1E-02: recuperar la intención persistida de un
      // proceso anterior antes de decidir el op_id.
      await _cargarLotePersistido();
      final huella = _huellaDe(ids, accion, dias, motivo);
      if (huella != _huella) {
        _opId = const Uuid().v4();
        _huella = huella;
        // 1.50 A9a-14: sin intención persistida NO hay RPC
        // (fail-closed): un fallo de transporte tras la
        // llamada se distingue de la respuesta del
        // servidor, pero una intención no guardada no se
        // puede recuperar de ninguna de las dos maneras.
        if (!await _persistirLote()) {
          throw StateError(
              'No se pudo guardar la intención del lote en '
              'este teléfono: la acción NO se envió. '
              'Reintenta.');
        }
      }
      try {
        final r = await svc.accionLote(
          ids: ids,
          accion: accion,
          dias: dias,
          motivo: motivo,
          opId: _opId,
        );
        // respuesta válida: la intención se consumió
        await _limpiarLotePersistido();
        return r;
      } catch (e) {
        // (136-709) el op_id SOLO se reutiliza si el fallo fue de
        // TRANSPORTE (el servidor nunca respondió). Un error de
        // servidor — PostgrestException, InvitadoError de dominio
        // o una respuesta inesperada — consume la intención:
        // reusar el op_id devolvería el resultado cacheado del
        // lote original y los fallidos jamás se ejecutarían.
        if (!esErrorTransporteInvitado(e)) {
          await _limpiarLotePersistido();
        }
        rethrow;
      }
    } finally {
      _enVuelo = false;
    }
  }
}

/// (1.36 H-A2 136-709) ¿El fallo fue de TRANSPORTE (sin
/// respuesta del servidor)? Solo entonces reutilizar el op_id
/// de un lote es seguro. PURO.
/// - PostgrestException: el servidor respondió (error suyo).
/// - InvitadoError de dominio (codigo != 'RED'): respondió.
/// - InvitadoError 'RED' con «Respuesta inesperada»: respondió,
///   aunque malformada.
/// - InvitadoError 'RED' genérico y cualquier otra excepción
///   (socket, timeout…): transporte.
bool esErrorTransporteInvitado(Object e) {
  if (e is PostgrestException) return false;
  if (e is InvitadoError) {
    if (e.codigo != 'RED') return false;
    if (e.mensaje.startsWith('Respuesta inesperada')) return false;
    return true;
  }
  return true;
}

class InvitadosService {
  /// Seam de testeo (patrón de la casa, cf. manifiestoDiarioSiToca):
  /// en producción las RPC van por el cliente Supabase de la
  /// sesión; en tests se inyecta un fake y nada toca la red.
  InvitadosService(
      {Future<dynamic> Function(
              String nombre, Map<String, dynamic>? params)?
          rpc})
      : _rpcInyectado = rpc;

  final Future<dynamic> Function(
      String nombre, Map<String, dynamic>? params)? _rpcInyectado;

  // 1.36 H-B3 (136-711): lo que el servicio antes tragaba en
  // silencio queda expuesto tras cada llamada, para que la UI
  // pueda avisar de datos parciales o del motivo de un fallo.
  /// Filas omitidas por sucias en el último [listar].
  int omitidasUltimaLista = 0;

  /// Error legible del último [resumen] fallido; null si el
  /// último resumen respondió (aunque la RPC no exista y el
  /// resultado sea null: eso NO es un error).
  String? errorUltimoResumen;

  /// Motivo legible del último [purgarVencidos] sin éxito.
  String? motivoUltimoPurgar;


  /// Serialización de las operaciones sobre las marcas de info
  /// pública pendiente (v1.7.0, delta del panel): guardar y
  /// republicar NUNCA se solapan dentro del mismo isolate. Sin
  /// esto, el gancho de fin de sync podía estar republicando un
  /// valor mientras Ajustes guardaba otro más nuevo. La cadena
  /// es ESTÁTICA porque los puntos de llamada crean instancias
  /// nuevas del servicio (main.dart, admin.dart): solo protege
  /// si la comparten todas. Entre isolates (el dispatcher de
  /// fondo corre en otro) mandan la BD y el servidor: las marcas
  /// son filas con DELETE condicional atómico (v37, ver
  /// [LocalDb.limpiarInfoPublicaPendiente]) y la reconciliación
  /// de [republicarYReconciliarInfoPublica] corrige cualquier
  /// inversión de orden entre RPCs en la siguiente sync.
  static Future<void> _cadenaInfoPublica = Future<void>.value();

  /// Encola [operacion] tras todo lo que ya espera en la cadena
  /// y devuelve su futuro. La cadena en sí nunca queda en error:
  /// una operación fallida no bloquea a las siguientes.
  static Future<void> _enSerieInfoPublica(
      Future<void> Function() operacion) {
    final resultado = _cadenaInfoPublica.then((_) => operacion());
    _cadenaInfoPublica = resultado.catchError((_) {});
    return resultado;
  }

  SupabaseClient get _c => Supabase.instance.client;

  Future<dynamic> _rpc(String nombre,
      [Map<String, dynamic>? params]) async {
    try {
      final f = _rpcInyectado;
      if (f != null) return await f(nombre, params);
      return await _c.rpc(nombre, params: params);
    } catch (e) {
      throw mapearErrorInvitado(e);
    }
  }

  /// Campo 2026-11-02 (1.22): tope de las LECTURAS por RPC.
  /// Sin timeout, una conexión colgada dejaba el Dashboard en
  /// «Cargando panel…» eterno: la lectura de Plus vigentes
  /// (hoy resumen(), INV-RESTOS-G142/F12) espera la RPC dentro
  /// de la carga inicial y un cuelgue no es un
  /// error, así que ningún catch lo resolvía (la misma clase
  /// de fallo que la ficha offline del 2026-11-02). Las
  /// ESCRITURAS llevan su propio tope largo (A9a-16, ver
  /// [duracionTimeoutEscrituraRpc]): un corte del lado
  /// cliente no finge que el servidor no aplicó; el lote es
  /// idempotente por opId y se reconcilia por su resultado.
  static const duracionTimeoutLecturaRpc = Duration(seconds: 12);

  /// Como [_rpc] pero para lecturas: corta a los
  /// [duracionTimeoutLecturaRpc] y el corte se mapea como un
  /// fallo de conexión más.
  Future<dynamic> _rpcLectura(String nombre,
      [Map<String, dynamic>? params]) async {
    try {
      return await _rpc(nombre, params)
          .timeout(duracionTimeoutLecturaRpc);
    } catch (e) {
      throw mapearErrorInvitado(e);
    }
  }

  /// 1.50 A9a-16: tope LARGO de las ESCRITURAS por RPC. Sin
  /// tope, una conexión colgada dejaba la acción en vuelo
  /// para siempre; con un tope corto se fingiría un fracaso
  /// que el servidor pudo no tener. 60 s: al vencer, el
  /// resultado se declara AMBIGUO (sin respuesta ≠ no
  /// aplicado), la idempotencia por opId se conserva
  /// (esErrorTransporteInvitado lo trata como transporte)
  /// y el reintento reconcilia por el resultado cacheado
  /// del servidor antes de cualquier efecto nuevo.
  static const duracionTimeoutEscrituraRpc = Duration(seconds: 60);

  /// Como [_rpc] pero para escrituras: corta a los
  /// [duracionTimeoutEscrituraRpc] y el corte se mapea
  /// SOLO como resultado ambiguo.
  Future<dynamic> _rpcEscritura(String nombre,
      [Map<String, dynamic>? params]) async {
    try {
      return await _rpc(nombre, params)
          .timeout(duracionTimeoutEscrituraRpc);
    } on TimeoutException {
      throw const InvitadoError('RED',
          'Sin respuesta del servidor: el resultado es '
          'incierto — la acción puede haberse aplicado. '
          'Verifica el estado antes de reintentar.');
    } catch (e) {
      throw mapearErrorInvitado(e);
    }
  }

  Future<List<InvitadoResumen>> listar({
    String filtro = 'todos',
    int limite = 50,
    int desde = 0,
  }) async {
    final res = await _rpcLectura('invitados_listar', {
      'p_filtro': filtro,
      'p_limite': limite,
      'p_desde': desde,
    });
    // F1E-04 (triestado de la casa): respuesta malformada
    // ≠ lista vacía real. Sin mapa o sin la clave de lista
    // es un fallo de respuesta, no «no hay invitados».
    if (res is! Map || res['invitados'] is! List) {
      throw const InvitadoError(
          'RED', 'Respuesta inesperada del servidor.');
    }
    final lista = res['invitados'];
    // 1.28 (M4-A11): fila a fila con red de seguridad — una
    // fila sucia se salta; la lista sobrevive.
    final crudas = lista is List ? lista : const [];
    final limpias = [
      for (final j in crudas) ..._resumenSeguro(j),
    ];
    // 1.36 H-B3 (136-711): las omitidas ya no se tragan: la
    // UI avisa de datos parciales con este conteo.
    omitidasUltimaLista = crudas.length - limpias.length;
    return limpias;
  }

  /// Conteos de cabecera (RPC `invitados_resumen`). Devuelve null
  /// si la RPC aún no existe (oleada SQL sin aplicar): la cabecera
  /// simplemente no se pinta, sin romper la bandeja.
  /// INV-RESTOS-G142 (F12): `plus` de este resumen es LA fuente
  /// de «Plus vigentes» en toda la app — también en el
  /// Dashboard, que antes contaba la página de `listar()`
  /// (contarPlusVigentes, retirado) y sobrecontaba a los
  /// convertidos con Plus residual. El resumen del servidor
  /// excluye convertidos, igual que el filtro «plus» de la
  /// lista: una sola cifra, una sola fuente.
  Future<InvitadosConteos?> resumen() async {
    try {
      final res = await _rpcLectura('invitados_resumen');
      if (res is Map && res.isNotEmpty) {
        errorUltimoResumen = null;
        return InvitadosConteos.fromJson(
            res.map((k, v) => MapEntry('$k', v)));
      }
      if (res is Map) {
        // F1E-04: un Map vacío NO son conteos a cero (este
        // resumen es la fuente única de «Plus vigentes»):
        // es una respuesta malformada y se declara como
        // error, devolviendo null como el fallo de red.
        errorUltimoResumen =
            'El servidor devolvió un resumen vacío.';
        return null;
      }
      errorUltimoResumen = null;
    } catch (e) {
      // 1.36 H-B3 (136-711): el fallo queda distinguible de
      // «la RPC aún no existe» (res no-Map → null sin error).
      errorUltimoResumen =
          e is InvitadoError ? e.mensaje : '$e';
    }
    return null;
  }

  /// UNA RPC para acciones individuales (ids de 1) y masivas:
  /// plus_cortesia / plus_quitar (solo dueño) y vida_extender
  /// (staff). El [opId] lo gobierna [AccionLoteInvitados] (G4).
  Future<ResultadoLote> accionLote({
    required List<String> ids,
    required String accion,
    int? dias,
    String? motivo,
    required String opId,
  }) async {
    if (ids.isEmpty) {
      throw const InvitadoError(
          'DATOS', 'No hay invitados seleccionados.');
    }
    if (ids.length > 50) {
      // G3: tope duro también en el cliente.
      throw const InvitadoError('DATOS',
          'El lote supera el máximo de 50 invitados.');
    }
    final res = await _rpcEscritura('invitado_accion_lote', {
      // F1E-02: ids deduplicados, como la huella presupone —
      // la RPC viva recorre p_ids SIN deduplicar y un id
      // repetido recibía la acción dos veces en el mismo
      // lote (en plus_cortesia, días apilados).
      'p_ids': ids.toSet().toList(),
      'p_accion': accion,
      if (dias != null) 'p_dias': dias,
      if (motivo != null && motivo.isNotEmpty) 'p_motivo': motivo,
      'p_op_id': opId,
    });
    if (res is! Map) {
      throw const InvitadoError(
          'RED', 'Respuesta inesperada del servidor.');
    }
    return ResultadoLote.fromJson(
        res.map((k, v) => MapEntry('$k', v)));
  }

  // ---------------------------------------------------------------
  // Caché offline de SOLO LECTURA (J3 + G1 de Argón): únicamente
  // el par {resumen, lista de «Todos»} con su marca de tiempo.
  // PROHIBIDO cachear otros filtros ni filtrar localmente.
  // ---------------------------------------------------------------

  static const _cacheKey = 'invitados_cache_v1';

  Future<void> guardarCacheInvitados({
    required InvitadosConteos? resumen,
    required List<InvitadoResumen> listaTodos,
  }) async {
    try {
      await LocalDb.instance.setMeta(
        _cacheKey,
        jsonEncode({
          'cached_at': isoHabana(ahoraHabana()),
          'resumen': resumen?.toJson(),
          'lista': [for (final r in listaTodos) r.toJson()],
        }),
      );
    } catch (_) {}
  }

  Future<
      ({
        InvitadosConteos? resumen,
        List<InvitadoResumen> lista,
        DateTime? cachedAt
      })?> leerCacheInvitados() async {
    try {
      final raw = await LocalDb.instance.getMeta(_cacheKey);
      if (raw == null || raw.isEmpty) return null;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      // SL-X2 (BG-01 residual): guarda de tipo real.
      final listaJRaw = j['lista'];
      final listaJ = listaJRaw is List ? listaJRaw : const [];
      final resJ = j['resumen'];
      return (
        resumen: resJ is Map
            ? InvitadosConteos.fromJson(
                resJ.map((k, v) => MapEntry('$k', v)))
            : null,
        lista: [
          for (final r in listaJ) ..._resumenSeguro(r),
        ],
        cachedAt: instanteServidorHabana(j['cached_at']),
      );
    } catch (_) {
      return null;
    }
  }

  /// 1.32 (Disparador 2B · Compuerta 2 del veredicto g132):
  /// busca en una lista YA CACHEADA de invitados el que tenga
  /// este teléfono (dígitos limpios, últimos 8). Es una
  /// función pura sobre la caché local: al teclear en
  /// Inscribir está PROHIBIDO tocar la red — la detección
  /// cruzada vive o muere con la caché que Invitados ya
  /// guardó. Los ya convertidos no cuentan (su teléfono ya
  /// es de un cliente).
  static InvitadoResumen? invitadoPorTelefonoEnCache(
      List<InvitadoResumen> lista, String telefono) {
    final digitos = telefono.replaceAll(RegExp(r'\D'), '');
    if (digitos.length < 8) return null;
    final buscado = digitos.substring(digitos.length - 8);
    for (final r in lista) {
      if (r.estado == 'convertido') continue;
      final t = r.telefono.replaceAll(RegExp(r'\D'), '');
      if (t.length < 8) continue;
      if (t.substring(t.length - 8) == buscado) return r;
    }
    return null;
  }

  Future<InvitadoDetalle> detalle(String invitadoId) async {
    // Autoauditoría 1.22 #1 (2026-11-03): detalle es LECTURA y
    // va por _rpcLectura (timeout 12 s), como listar/resumen
    // desde la 1C. Con _rpc crudo, una conexión colgada dejaba
    // la ficha del invitado en spinner eterno: la pantalla
    // espera esta llamada antes de pintar y el timeout es lo
    // que produce el error RED que dispara su fallback a la
    // caché offline (D5).
    final res = await _rpcLectura(
        'invitado_detalle', {'p_invitado_id': invitadoId});
    if (res is! Map) {
      throw const InvitadoError(
          'RED', 'Respuesta inesperada del servidor.');
    }
    final detalle = InvitadoDetalle.fromJson(
        res.map((k, v) => MapEntry('$k', v)));
    // 1.50 (A9a-18): un detalle con id vacío o distinto del
    // pedido NO se devuelve (antes solo se evitaba cachearlo
    // y eliminar/conversión consumían la ficha fantasma o
    // ajena): se rechaza como respuesta inesperada y la UI
    // cae a su caché buena.
    if (detalle.id.isEmpty || detalle.id != invitadoId) {
      throw const InvitadoError(
          'RED', 'Respuesta inesperada del servidor.');
    }
    // F1E-04: solo se cachea un detalle con id válido y
    // coincidente con el pedido — una respuesta vacía o
    // parcial NO sobrescribe el último detalle bueno (la
    // ficha offline pintaba el fantasma).
    if (detalle.id.isNotEmpty && detalle.id == invitadoId) {
      // D5: la respuesta cruda queda en caché local para abrir el
      // detalle sin red (con marca de frescura). Nunca se cachea un
      // detalle de otro invitado bajo esta clave.
      try {
        await LocalDb.instance.guardarDetalleCacheInvitado(
            invitadoId, jsonEncode(res));
      } catch (_) {}
    }
    return detalle;
  }

  /// D5: detalle cacheado (solo lectura offline) con su marca de
  /// frescura. null si nunca se abrió este detalle con red.
  Future<({InvitadoDetalle detalle, DateTime? cachedAt})?>
      leerDetalleCache(String invitadoId) async {
    try {
      final c =
          await LocalDb.instance.leerDetalleCacheInvitado(invitadoId);
      if (c == null) return null;
      final j = jsonDecode(c.json) as Map<String, dynamic>;
      return (
        detalle: InvitadoDetalle.fromJson(
            j.map((k, v) => MapEntry('$k', v))),
        cachedAt: c.cachedAt,
      );
    } catch (_) {
      return null;
    }
  }

  /// v1.12.0 (F1): limpiar caducados en un toque. RPC del dueño
  /// (contrato servidor 59f2ffd): `invitados_purgar_vencidos`
  /// (p_dias_convertido, por defecto 90) — purga las cuentas de
  /// invitado vencidas; las ya convertidas se conservan 90 días
  /// desde la conversión. NO es un lote: es una sola llamada.
  Future<({bool ok, int purgados})> purgarVencidos(
      {int diasConvertido = 90}) async {
    final res = await _rpcEscritura(
        'invitados_purgar_vencidos', {'p_dias_convertido': diasConvertido});
    if (res is Map) {
      final n = res['purgados'] ?? res['eliminados'] ?? res['borrados'];
      // F1E-03: una purga DESTRUCTIVA solo anuncia éxito con
      // `ok` explícito true; su ausencia es fallo con motivo,
      // nunca (ok: true, purgados: 0).
      final ok = res['ok'] == true;
      // 1.36 H-B3 (136-711): motivo legible cuando no hay éxito.
      motivoUltimoPurgar = ok
          ? null
          : (_textoTolerante(
                  res['motivo'] ?? res['error'] ?? res['mensaje']) ??
              'El servidor no confirmó la limpieza.');
      return (
        ok: ok,
        purgados: _enteroTolerante(n) ?? 0,
      );
    }
    // Yunque R3-M6-7c: respuesta malformada de una op
    // DESTRUCTIVA no es «no quedaba nada»: es fallo. Antes el
    // llamador mostraba «Limpieza completada» con 0 purgados
    // ante una respuesta que no se pudo interpretar.
    motivoUltimoPurgar =
        'El servidor no devolvió una respuesta válida.';
    return (ok: false, purgados: 0);
  }

  /// Prepara la conversión en Supabase y registra el estado local
  /// `preparada` (durable: si la app se cierra en el formulario,
  /// el detalle ofrecerá «Reanudar inscripción» con ESTE uuid).
  /// 1.49 (A9a-12): parseo ÚNICO de la respuesta de
  /// `invitado_preparar_conversion` (la compartían
  /// prepararConversion y _adoptarUuidDelServidor): exige
  /// Map y lo re-clavea a texto. La VALIDACIÓN del uuid
  /// queda en cada llamador: no es la misma (preparar
  /// recorta y lanza DATOS con su mensaje; adoptar lanza
  /// RED con el suyo) y unificarla cambiaría errores
  /// visibles.
  static Map<String, dynamic> _mapaRespuestaPreparar(dynamic res) {
    if (res is! Map) {
      throw const InvitadoError(
          'RED', 'Respuesta inesperada del servidor.');
    }
    return res.map((k, v) => MapEntry('$k', v));
  }

  Future<DatosConversionInvitado> prepararConversion(
      InvitadoDetalle detalle) async {
    final res = await _rpcEscritura(
        'invitado_preparar_conversion', {'p_invitado_id': detalle.id});
    final m = _mapaRespuestaPreparar(res);
    // (1.36 H-A2 136-709) el conversion_uuid se valida ANTES de
    // guardar la conversión local: un uuid vacío persistido
    // dejaba un registro `preparada` inservible que ninguna
    // reanudación podía confirmar.
    if ('${m['conversion_uuid'] ?? ''}'.trim().isEmpty) {
      throw const InvitadoError('DATOS',
          'El servidor no devolvió una conversión válida. '
          'Inténtalo de nuevo.');
    }
    // SL-X2 (BG-01 residual): guarda de tipo real.
    final prefillRaw = m['prefill'];
    final prefill = prefillRaw is Map ? prefillRaw : const {};
    final pf = prefill.map((k, v) => MapEntry('$k', v));
    final datos = DatosConversionInvitado(
      invitadoId: detalle.id,
      conversionUuid: '${m['conversion_uuid'] ?? ''}',
      nombre: '${pf['nombre'] ?? detalle.nombre}',
      telefono: '${pf['telefono'] ?? detalle.telefono}',
      fechaNac: _textoTolerante(pf['fecha_nac']) ?? detalle.fechaNac,
      carnet: detalle.carnet,
      medidas: detalle.mediciones,
    );
    final ahora = isoHabana(ahoraHabana());
    await ConversionInvitadoStore().guardar(ConversionInvitado(
      invitadoId: datos.invitadoId,
      conversionUuid: datos.conversionUuid,
      estado: EstadoConversion.preparada,
      creadaEn: ahora,
      actualizadaEn: ahora,
    ));
    return datos;
  }

  /// 1.35 (campo nº 14 de Clientes): prepara la conversión
  /// SIN conexión, con los datos que el teléfono ya tiene
  /// del invitado (el detalle en caché). El conversion_uuid
  /// nace local y el registro queda marcado `nacidaOffline`:
  /// la inscripción se encola como cualquier op y, cuando
  /// la verificación la confirme ya con red, primero se
  /// prepara la conversión en el servidor y se adopta SU
  /// uuid (ver [_adoptarUuidDelServidor]). El invitado pasa
  /// a ser cliente en el teléfono desde que la op se
  /// encola; su acceso a la app se crea al confirmarse.
  Future<DatosConversionInvitado> prepararConversionLocal(
      InvitadoDetalle detalle) async {
    final datos = DatosConversionInvitado(
      invitadoId: detalle.id,
      conversionUuid: const Uuid().v4(),
      nombre: detalle.nombre,
      telefono: detalle.telefono,
      fechaNac: detalle.fechaNac,
      carnet: detalle.carnet,
      medidas: detalle.mediciones,
      nacidaOffline: true,
    );
    final ahora = isoHabana(ahoraHabana());
    await ConversionInvitadoStore().guardar(ConversionInvitado(
      invitadoId: datos.invitadoId,
      conversionUuid: datos.conversionUuid,
      estado: EstadoConversion.preparada,
      nacidaOffline: true,
      creadaEn: ahora,
      actualizadaEn: ahora,
    ));
    return datos;
  }

  /// 1.35 (campo nº 14 de Clientes): una conversión nacida
  /// sin conexión no existe en el servidor: antes de
  /// confirmarla hay que prepararla allá (la verificación
  /// solo corre con la op ya aplicada, es decir, con red) y
  /// adoptar el uuid que el servidor emite. El registro se
  /// persiste con el uuid nuevo y la marca quitada ANTES de
  /// confirmar: si la app muere entre ambos pasos, la
  /// siguiente pasada confirma directo, sin repreparar.
  Future<void> _adoptarUuidDelServidor(ConversionInvitado conv) async {
    final res = await _rpcEscritura('invitado_preparar_conversion',
        {'p_invitado_id': conv.invitadoId});
    final m = _mapaRespuestaPreparar(res);
    final uuid = '${m['conversion_uuid'] ?? ''}';
    if (uuid.isEmpty) {
      throw const InvitadoError(
          'RED', 'El servidor no devolvió la conversión.');
    }
    conv.conversionUuid = uuid;
    conv.nacidaOffline = false;
    await ConversionInvitadoStore().guardar(conv);
  }

  Future<void> cancelarConversion(String conversionUuid,
      {String? invitadoId}) async {
    // 1.35 (campo nº 14 de Clientes): una preparación nacida
    // sin conexión y aún no adoptada no existe en el
    // servidor: no hay nada que cancelar allá.
    if (invitadoId != null) {
      final previa = await ConversionInvitadoStore().leer(invitadoId);
      if (previa != null &&
          previa.nacidaOffline &&
          previa.conversionUuid == conversionUuid) {
        previa.estado = EstadoConversion.cancelada;
        await ConversionInvitadoStore().guardar(previa);
        return;
      }
    }
    try {
      await _rpcEscritura('invitado_cancelar_conversion',
          {'p_conversion_uuid': conversionUuid});
    } on InvitadoError catch (e) {
      // G3: si el servidor dice que la conversión ya no es
      // válida (confirmada, cancelada o con el lock vencido), no
      // queda nada que cancelar allá: el cierre local procede
      // igual y el invitado puede convertirse de nuevo. Antes
      // este error dejaba el registro local bloqueado sin salida.
      if (e.codigo != 'CONVERSION_INVALIDA') rethrow;
    }
    if (invitadoId != null) {
      final store = ConversionInvitadoStore();
      final c = await store.leer(invitadoId);
      if (c != null && c.conversionUuid == conversionUuid) {
        c.estado = EstadoConversion.cancelada;
        await store.guardar(c);
      }
    }
  }

  /// G1(b): si el detalle trae una conversión preparada que
  /// este usuario preparó y NO hay registro local (se perdió
  /// por un cierre entre la RPC y el guardado), la adopta con
  /// el uuid del servidor para que «Reanudar inscripción»
  /// funcione. Devuelve el registro adoptado o null.
  Future<ConversionInvitado?> adoptarConversionDelServidor(
      InvitadoDetalle detalle) async {
    final store = ConversionInvitadoStore();
    if (await store.leer(detalle.id) != null) return null;
    // Acceso defensivo (patrón de queueOp): sin sesión legible
    // no se adopta nada.
    var usuario = '';
    try {
      usuario = AuthService().username;
    } catch (_) {}
    final adoptable = conversionAdoptableDesdeDetalle(
      detalle: detalle,
      usuarioActual: usuario,
    );
    if (adoptable == null) return null;
    await store.guardar(adoptable);
    return adoptable;
  }

  /// G3: un registro local `preparada` cuya preparación ya no
  /// es vigente en el servidor (lock vencido, preparación ajena
  /// o desaparecida) se cierra como `cancelada`: el detalle deja
  /// de ofrecer «Reanudar» con un uuid muerto y permite preparar
  /// una conversión NUEVA. Devuelve el registro (posiblemente
  /// actualizado y ya persistido).
  Future<ConversionInvitado> reconciliarPreparadaObsoleta(
      InvitadoDetalle detalle, ConversionInvitado local) async {
    if (local.estado != EstadoConversion.preparada) return local;
    // Lote 1.35 (SL-1 · A-12): una preparación NACIDA OFFLINE
    // no existe en el servidor por definición — que el detalle
    // no la vea no es obsolescencia, es lo esperado hasta que
    // la verificación la prepare allá y adopte su uuid. Sin
    // esta exención, la reconciliación cancelaba preparaciones
    // locales legítimas recién creadas sin conexión.
    if (local.nacidaOffline) return local;
    if (vigenciaPreparada(local, detalle.conversionPreparada) ==
        VigenciaConversionPreparada.vigente) {
      return local;
    }
    local.estado = EstadoConversion.cancelada;
    await ConversionInvitadoStore().guardar(local);
    return local;
  }

  Future<void> confirmarConversion(
      String conversionUuid, int clienteId, String? opUuid) async {
    await _rpcEscritura('invitado_confirmar_conversion', {
      'p_conversion_uuid': conversionUuid,
      'p_cliente_id': clienteId,
      'p_op_uuid': opUuid,
    });
  }

  /// Ajuste administrativo de clave (SOLO dueño; regla anti-fuga
  /// del diseño §12.3: la UI exige confirmar nombre + fecha de
  /// creación del invitado antes de llegar aquí).
  Future<void> ajustarClave(String invitadoId, String claveNueva) async {
    await _rpcEscritura('invitado_ajustar_clave', {
      'p_invitado_id': invitadoId,
      'p_clave_nueva': claveNueva,
    });
  }

  Future<void> eliminar(String invitadoId) async {
    final store = ConversionInvitadoStore();
    final local = await store.leer(invitadoId);
    // G4 (defensa en profundidad; la UI ya deshabilita el
    // botón): con una conversión activa NO se elimina ni se
    // borra el meta — la op `inscribir` podría crear el cliente
    // después y la conversión quedaría sin confirmación posible.
    if (local != null &&
        (local.estado == EstadoConversion.preparada ||
            local.estado == EstadoConversion.opEncolada)) {
      throw const InvitadoError(
          'CONVERSION_ACTIVA',
          'Hay una conversión en curso para este invitado: '
          'termínala o cancélala antes de eliminarlo.');
    }
    // G4 (resto): el registro local no lo ve todo — una
    // preparación VIGENTE pudo hacerse desde OTRO teléfono y
    // aquí no dejó rastro. Antes de eliminar se contrasta con
    // el servidor, con el MISMO criterio que usa la UI
    // (eliminarInvitadoBloqueado: uuid presente y lock no
    // vencido). Si el detalle no se puede obtener, el error se
    // propaga y no se borra nada (fail-closed: eliminar es una
    // RPC, sin red no hay eliminación posible de todos modos).
    final det = await detalle(invitadoId);
    if (eliminarInvitadoBloqueado(
        local: local, enServidor: det.conversionPreparada)) {
      throw const InvitadoError(
          'CONVERSION_ACTIVA',
          'Hay una conversión en curso para este invitado: '
          'termínala o cancélala antes de eliminarlo.');
    }
    await _rpcEscritura('invitado_eliminar', {'p_invitado_id': invitadoId});
    await store.borrar(invitadoId);
  }

  Future<Map<String, String>> infoPublica() async {
    // Autoauditoría 1.22 #1: lectura → _rpcLectura (timeout),
    // igual que el resto de lecturas del servicio.
    final res = await _rpcLectura('info_publica_listar');
    final info = res is Map ? res['info_publica'] : null;
    // F1E-04 (triestado): sin la clave `info_publica` como
    // mapa la respuesta es malformada, no «sin información
    // pública» — un {} como éxito dejaba «sin dato» y
    // «vacío real» indistinguibles. Los llamadores ya
    // tratan el fallo (la reconciliación lo reintenta; el
    // panel pinta su error).
    if (info is! Map) {
      throw const InvitadoError(
          'RED', 'Respuesta inesperada del servidor.');
    }
    return info.map((k, v) => MapEntry('$k', '${v ?? ''}'));
  }

  /// Guarda una clave de información pública (valor vacío = la
  /// RPC la borra, y la app de clientes oculta ese botón/dato).
  Future<void> guardarInfoPublica(String clave, String valor) async {
    await _rpcEscritura('info_publica_guardar',
        {'p_clave': clave, 'p_valor': valor});
  }

  /// Lote 1.35 (SL-1 · A-20): guardado EN BLOQUE de la
  /// información pública. La pantalla guardaba clave a clave
  /// por RPC inmediata, sin durabilidad: un corte a mitad
  /// dejaba unas claves nuevas y otras viejas, en silencio.
  /// Aquí TODAS las claves se marcan primero como pendientes
  /// (durable, tabla v37) y después se republica el bloque en
  /// serie: o todo queda aplicado, o lo no aplicado queda
  /// pendiente y VISIBLE — la función devuelve exactamente
  /// las claves que no se aplicaron, que son las que la marca
  /// conserva para el reintento de fin de sync. Nunca lanza
  /// por red: el desenlace va en el valor devuelto.
  Future<Map<String, String>> guardarInfoPublicaEnBloque(
      Map<String, String> cambios) async {
    var quedan = <String, String>{};
    // F02-PB (z03_invitados-1): solo las claves EFECTIVAMENTE
    // marcadas son durables; una clave nunca marcada nunca
    // puede anunciarse como pendiente.
    final marcadas = <String, String>{};
    try {
      await _enSerieInfoPublica(() async {
        for (final e in cambios.entries) {
          await LocalDb.instance
              .marcarInfoPublicaPendiente(e.key, e.value);
          marcadas[e.key] = e.value;
        }
        await _republicarInfoPublicaPendienteEnSerie();
        final pendientes =
            await LocalDb.instance.infoPublicaPendientes();
        quedan = {
          for (final e in cambios.entries)
            if (pendientes.containsKey(e.key))
              e.key: pendientes[e.key]!,
        };
      });
    } catch (_) {
      // F02-PB: el resultado debe ser veraz también en el
      // fallo: se recomputa desde la tabla durable
      // restringido a las marcadas (una ya publicada ya no
      // está en la tabla; una nunca marcada nunca entra).
      // Si ni esa lectura es posible, las marcadas son
      // durables por construcción.
      try {
        final pendientes =
            await LocalDb.instance.infoPublicaPendientes();
        quedan = {
          for (final e in marcadas.entries)
            if (pendientes.containsKey(e.key))
              e.key: pendientes[e.key]!,
        };
      } catch (_) {
        quedan = Map<String, String>.of(marcadas);
      }
    }
    return quedan;
  }

  /// v1.7.0 (panel): guarda una clave de info pública con
  /// REINTENTO DURABLE. Primero deja la pareja (clave, valor)
  /// marcada como pendiente en su fila de la tabla
  /// `info_publica_pendiente` (v37: un INSERT OR REPLACE, sin
  /// leer-modificar-escribir) y después intenta republicar todo
  /// lo pendiente. Si la red falla, la marca queda y el gancho
  /// de fin de sync ([republicarYReconciliarInfoPublica])
  /// reintenta tras cada sincronización exitosa hasta lograrlo:
  /// el valor público nunca queda obsoleto en silencio (caso
  /// del panel: el precio del App Plus guardado sin conexión).
  /// NUNCA lanza: el guardado local del ajuste no depende de
  /// la red.
  /// F1E-07: motivo del último guardado de info pública que
  /// NO quedó marcado como pendiente (la marca es la única
  /// garantía de reintento: sin ella el valor se pierde en
  /// silencio). null si el último guardado marcó bien.
  String? errorUltimoGuardadoInfoPublica;

  Future<void> guardarInfoPublicaConReintento(
      String clave, String valor) async {
    // F1E-07: marcar y republicar son pasos DISTINTOS. Antes
    // iban en un único try y, si lo que fallaba era la MARCA,
    // el catch afirmaba «la marca ya quedó escrita» y
    // devolvía normalidad: sin marca ni reintento, el valor
    // público quedaba viejo en silencio. Ahora el fallo de
    // la marca se registra y se hace visible en
    // [errorUltimoGuardadoInfoPublica] (la vía en bloque,
    // guardarInfoPublicaEnBloque, ya distinguía marcadas de
    // no marcadas: este es el mismo patrón).
    try {
      await _enSerieInfoPublica(() async {
        await LocalDb.instance
            .marcarInfoPublicaPendiente(clave, valor);
      });
      errorUltimoGuardadoInfoPublica = null;
    } catch (e) {
      errorUltimoGuardadoInfoPublica =
          'No se pudo marcar «$clave» como pendiente de '
          'publicar: el cambio no quedó guardado para '
          'reintento ($e).';
      return;
    }
    try {
      // En serie (delta del panel): la republicación espera
      // su turno en la misma cadena que el resto de
      // operaciones sobre las marcas. Un fallo de red no se
      // propaga: la marca queda y el fin de sync reintenta.
      await _enSerieInfoPublica(
          _republicarInfoPublicaPendienteEnSerie);
    } catch (_) {
      // La marca ya quedó escrita antes del intento; el próximo
      // fin de sync reintenta. Nada que propagar.
    }
  }

  /// v1.7.0 (panel): reintenta republicar las claves de info
  /// pública marcadas como pendientes. Sin pendientes no toca
  /// la red. La marca de cada clave SOLO se limpia si su
  /// republicación tuvo éxito; si vuelve a fallar, la clave
  /// queda marcada y se reintenta en la siguiente sync.
  ///
  /// Corre EN SERIE con los guardados (ver [_cadenaInfoPublica])
  /// y limpia con el DELETE condicional atómico de la tabla
  /// (ver [_republicarInfoPublicaPendienteEnSerie]).
  Future<void> republicarInfoPublicaPendiente() =>
      _enSerieInfoPublica(_republicarInfoPublicaPendienteEnSerie);

  /// Núcleo de [republicarInfoPublicaPendiente]; quien llama
  /// ya va dentro de la cadena de serialización.
  ///
  /// LIMPIEZA ATÓMICA (v37): cada clave publicada se limpia con
  /// UN DELETE condicional por (clave, valor) sobre su fila —
  /// sentencia única que SQLite serializa entre conexiones. Si
  /// un guardado más nuevo cambió el valor mientras la RPC
  /// estaba en vuelo (p. ej. desde el isolate de fondo, donde
  /// la cadena no alcanza), el DELETE afecta 0 filas y la marca
  /// nueva SOBREVIVE para republicarse con el valor vigente.
  /// No hay leer-modificar-escribir en ninguna parte.
  Future<void> _republicarInfoPublicaPendienteEnSerie() async {
    final db = LocalDb.instance;
    final pendientes = await db.infoPublicaPendientes();
    if (pendientes.isEmpty) return;
    final quedan = await republicarInfoPublicaPendientes(
        pendientes, guardarInfoPublica);
    for (final e in pendientes.entries) {
      if (quedan.containsKey(e.key)) continue;
      await db.limpiarInfoPublicaPendiente(e.key, e.value);
      // F1E-07: el valor publicado queda en el registro
      // durable, verdad de referencia de la reconciliación
      // para las claves sin ajuste local.
      await _registrarPublicadaInfoPublica(e.key, e.value);
    }
  }

  /// Paso completo de fin de sync para la info pública: primero
  /// RECONCILIA contra el ajuste local y después republica todo
  /// lo pendiente (incluido lo que la reconciliación acabe de
  /// marcar). Es el gancho que registra main.dart.
  ///
  /// RECONCILIACIÓN (delta del panel): las marcas por filas no
  /// pueden impedir que dos RPC de publicación de isolates
  /// distintos COMPLETEN en orden inverso al deseado en el
  /// servidor (la lenta del fondo pisa a la rápida de la app y
  /// el público queda en el valor viejo, sin marcas en ningún
  /// sitio). La verdad de referencia no es la marca: es el
  /// AJUSTE LOCAL. Aquí se lee el valor público actual de cada
  /// clave gestionada ([kClavesInfoPublicaDesdeAjustes]) y, si
  /// difiere del ajuste, se (re)marca su fila con el valor local
  /// para que la republicación de este mismo paso lo corrija:
  /// cualquier inversión se autocorrige en la siguiente sync
  /// como muy tarde. Si la lectura pública falla por red, la
  /// reconciliación no hace nada (y NUNCA lanza): se reintenta
  /// en la siguiente sync y la republicación de pendientes sigue
  /// su curso normal.
  Future<void> republicarYReconciliarInfoPublica() =>
      _enSerieInfoPublica(() async {
        try {
          await _reconciliarInfoPublicaEnSerie();
        } catch (_) {
          // La reconciliación jamás bloquea la republicación.
        }
        await _republicarInfoPublicaPendienteEnSerie();
      });

  /// Núcleo de la reconciliación; quien llama ya va dentro de
  /// la cadena. Sin ajustes locales gestionados no toca la red.
  /// F1E-07: registro durable (meta) del último valor
  /// PUBLICADO con éxito por la vía durable, por clave. Es
  /// la verdad de referencia de las claves SIN ajuste local
  /// (grupo, Instagram, teléfonos, textos): sin él, una RPC
  /// lenta de otro isolate que completaba tras el guardado
  /// nuevo dejaba el servidor en el valor viejo sin marca
  /// ni detector. Con el registro, la reconciliación
  /// detecta la inversión y re-marca el valor bueno.
  static const _metaRegistroInfoPublica =
      'info_publica_registro_v1';

  /// 1.50 A9a-17: el registro migra a clave POR ENTRADA
  /// (`info_publica_registro_v2_<clave>` → valor): el blob
  /// único v1 obligaba a leer-reescribir el mapa entero por
  /// cada publicada y dos escrituras cercanas se pisaban.
  /// La LECTURA es dual (por-clave manda; el legado v1
  /// aporta lo que aún no migró) y la ESCRITURA nueva va
  /// solo por clave.
  static const _prefijoRegistroInfoPublicaV2 =
      'info_publica_registro_v2_';

  Future<Map<String, String>> _registroInfoPublica() async {
    final porClave = <String, String>{};
    try {
      final crudas = await LocalDb.instance
          .metasCrudasConPrefijo(_prefijoRegistroInfoPublicaV2);
      for (final e in crudas.entries) {
        porClave[e.key.substring(_prefijoRegistroInfoPublicaV2.length)] =
            e.value;
      }
    } catch (_) {}
    try {
      final raw = await LocalDb.instance
          .getMeta(_metaRegistroInfoPublica);
      if (raw == null || raw.isEmpty) return porClave;
      final j = jsonDecode(raw);
      if (j is! Map) return porClave;
      return {
        for (final e in j.entries) '${e.key}': '${e.value}',
        ...porClave,
      };
    } catch (_) {
      return porClave;
    }
  }

  Future<void> _registrarPublicadaInfoPublica(
      String clave, String valor) async {
    try {
      final reg = await _registroInfoPublica();
      if (reg[clave] == valor) return;
      // 1.50 A9a-17: escritura nueva SOLO por clave.
      await LocalDb.instance.setMeta(
          '$_prefijoRegistroInfoPublicaV2$clave', valor);
    } catch (_) {}
  }

  Future<void> _reconciliarInfoPublicaEnSerie() async {
    // F1E-07: el gancho de fin de sync solo reconcilia con
    // rol admin — un teléfono que hereda los ajustes del
    // dueño sin serlo no debe imponer sus valores a lo
    // público.
    if (!AuthService().isAdmin) return;
    final locales = ajustesComoInfoPublica(
        await LocalDb.instance.getAjustes());
    // F1E-07: las claves sin ajuste local entran por el
    // registro de publicadas (ver _registroInfoPublica);
    // el ajuste local, cuando existe, manda sobre él.
    final registro = await _registroInfoPublica();
    for (final e in registro.entries) {
      locales.putIfAbsent(e.key, () => e.value);
    }
    if (locales.isEmpty) return;
    final Map<String, String> publicos;
    try {
      publicos = await infoPublica();
    } catch (_) {
      // Sin red (o error de lectura): nada que reconciliar en
      // esta pasada; la siguiente sync reintenta.
      return;
    }
    // 1.43 (C-3b): la deriva se calcula TAMBIÉN contra las
    // marcas pendientes durables: una marca vieja que ya no
    // refleja el ajuste local se sobrescribe en este pase,
    // antes de la republicación, en vez de salir una vez.
    final Map<String, String> pendientes;
    try {
      pendientes = await LocalDb.instance.infoPublicaPendientes();
    } catch (_) {
      // F1E-07: una lectura de pendientes FALLIDA nunca vale
      // «sin pendientes»: con el conjunto vacío la deriva no
      // vería la marca vieja que debía sobrescribir y la
      // republicación inmediata publicaría el valor viejo.
      // Se aborta la reconciliación de esta pasada; la
      // siguiente sync reintenta.
      return;
    }
    final deriva = derivaInfoPublica(
        locales: locales, publicos: publicos, pendientes: pendientes);
    for (final e in deriva.entries) {
      await LocalDb.instance
          .marcarInfoPublicaPendiente(e.key, e.value);
    }
  }

  /// G1(b): reconstruye los registros locales de conversión
  /// desde la cola de ops (todo local, sin red): una op
  /// `inscribir` de conversión cuyo registro se perdió (cierre
  /// entre encolar y guardar el estado, con el orden viejo)
  /// vuelve a tener su registro `opEncolada` con su op_uuid.
  /// Devuelve cuántos registros se crearon/actualizaron.
  Future<int> reconstruirConversionesDesdeCola() async {
    final filas = await LocalDb.instance.opsPorTipo('inscribir');
    if (filas.isEmpty) return 0;
    final store = ConversionInvitadoStore();
    final cambios = reconstruccionDesdeOps(
      ops: filas,
      existentes: await store.todas(),
    );
    for (final c in cambios) {
      await store.guardar(c);
    }
    return cambios.length;
  }

  /// 1.35 (campo nº 14 de Clientes): clientes cuya conversión
  /// ya creó el cliente (su op `inscribir` se aplicó) pero
  /// cuya confirmación en el servidor — la que crea su
  /// acceso a la app — aún no ha ocurrido. La ficha del
  /// cliente lo dice con su fórmula: «Acceso a la app:
  /// pendiente de sincronizar», en vez de «aún no tiene
  /// acceso» con un botón de generar PIN que competiría con
  /// el traslado de la conversión. Todo local, sin red.
  Future<Set<int>> clientesConConversionPendiente() async {
    final store = ConversionInvitadoStore();
    // Misma reconstrucción que la verificación: un registro
    // aún `preparada` cuya op ya se encoló se lee como
    // opEncolada (la ficha puede abrirse antes de la
    // primera pasada de verificarConversiones).
    await reconstruirConversionesDesdeCola();
    final res = <int>{};
    final convs = await store.todas();
    // 1.49 (A9a-02): las ops de TODAS las conversiones en
    // UNA consulta por uuids (antes opsPorUuids de una en
    // una, en serie). opsPorUuids ordena creada_ts DESC:
    // la primera fila de cada uuid es la misma que leía
    // la consulta individual.
    final uuids = <String>{
      for (final c in convs)
        if (c.estado == EstadoConversion.opEncolada && c.opUuid != null)
          c.opUuid!,
    };
    final primeraPorUuid = <String, Map<String, dynamic>>{};
    if (uuids.isNotEmpty) {
      for (final op in await LocalDb.instance
          .opsPorUuids(uuids.toList())) {
        primeraPorUuid.putIfAbsent('${op['op_uuid']}', () => op);
      }
    }
    for (final conv in convs) {
      if (conv.estado != EstadoConversion.opEncolada ||
          conv.opUuid == null) {
        continue;
      }
      final op = primeraPorUuid[conv.opUuid!];
      if (op == null) continue;
      final crudo = op['resultado_servidor'];
      dynamic resultado;
      if (crudo is String && crudo.isNotEmpty) {
        try {
          resultado = jsonDecode(crudo);
        } catch (_) {}
      }
      final id = extraerIdDeResultado(resultado, 'cliente_id');
      if (id != null) res.add(id);
    }
    return res;
  }

  /// Cierra las conversiones locales cuya op `inscribir` ya se
  /// aplicó: lee el resultado (cliente_id + medidas) de la cola y
  /// llama `invitado_confirmar_conversion`. Idempotente: la RPC
  /// acepta repetir la confirmación del mismo cliente. Devuelve
  /// cuántas conversiones quedaron confirmadas en esta pasada.
  ///
  /// G2: la invoca el SyncEngine tras cada push/pull exitoso
  /// (gancho registrado en main.dart) y al volver la app a
  /// primer plano, no solo al abrir la bandeja. Es barata cuando
  /// no hay conversiones en curso: la reconstrucción y el barrido
  /// son locales y NO se llama a la red si ninguna conversión
  /// está `opEncolada` con su op ya aplicada.
  // 1.50 (A9a-13): single-flight ESTÁTICO (los llamadores
  // crean instancias nuevas): una pasada en vuelo absorbe los
  // disparos solapados de sync y primer plano; si hubo disparo
  // intermedio, al terminar corre UNA re-pasada. Sin esto, una
  // pasada vieja podía degradar una conversión ya confirmada.
  static Future<int>? _verificacionEnVuelo;
  static bool _verificacionRepasada = false;

  Future<int> verificarConversiones() async {
    final enVuelo = _verificacionEnVuelo;
    if (enVuelo != null) {
      _verificacionRepasada = true;
      return enVuelo;
    }
    final f = _verificarConversionesPasada();
    _verificacionEnVuelo = f;
    try {
      var total = await f;
      while (_verificacionRepasada) {
        _verificacionRepasada = false;
        total += await _verificarConversionesPasada();
      }
      return total;
    } finally {
      if (identical(_verificacionEnVuelo, f)) {
        _verificacionEnVuelo = null;
      }
    }
  }

  Future<int> _verificarConversionesPasada() async {
    final store = ConversionInvitadoStore();
    await reconstruirConversionesDesdeCola();
    var confirmadas = 0;
    for (final conv in await store.todas()) {
      if (conv.estado != EstadoConversion.opEncolada ||
          conv.opUuid == null) {
        continue;
      }
      final ops = await LocalDb.instance.opsPorUuids([conv.opUuid!]);
      if (ops.isEmpty) {
        // G1(a): el registro se persiste ANTES de encolar la op;
        // si la op no está en la cola, nunca llegó a encolarse
        // (la app murió entre ambos pasos) → el registro vuelve
        // a `preparada` y «Reanudar inscripción» reabre el
        // formulario con el mismo conversion_uuid.
        conv.estado = EstadoConversion.preparada;
        conv.opUuid = null;
        await store.guardar(conv);
        continue;
      }
      final op = ops.first;
      dynamic resultado;
      final crudo = op['resultado_servidor'];
      if (crudo is String && crudo.isNotEmpty) {
        try {
          resultado = jsonDecode(crudo);
        } catch (_) {}
      }
      final accion = accionParaConversion(
        conv: conv,
        opEstado: _textoTolerante(op['estado']),
        opResultado: resultado,
      );
      if (accion == AccionConversion.confirmarEnServidor) {
        final clienteId = extraerIdDeResultado(resultado, 'cliente_id')!;
        try {
          // 1.35 (campo nº 14 de Clientes): nacida sin
          // conexión, la conversión no existe en el servidor:
          // se prepara ahora y se adopta su uuid antes de
          // confirmar (si preparar falla — p. ej. otro
          // teléfono la tiene en curso — el error queda
          // guardado como cualquier fallo de confirmación y
          // la siguiente pasada lo reintenta).
          if (conv.nacidaOffline) {
            await _adoptarUuidDelServidor(conv);
          }
          await confirmarConversion(
              conv.conversionUuid, clienteId, conv.opUuid);
        } catch (e) {
          // 1.31 (Yunque A): el fallo ya NO muere en silencio
          // (antes un catch mudo lo dejaba «para la próxima
          // pasada» sin rastro: el cliente existía pero el
          // invitado seguía siendo invitado en su app y nadie
          // veía por qué). Se guarda el mensaje legible en el
          // registro y la ficha lo enseña como «Conversión
          // pendiente de confirmar» con su reintento. El
          // reintento en la próxima verificación se conserva.
          conv.errorConfirmacion = mapearErrorInvitado(e).mensaje;
          await store.guardar(conv);
          continue;
        }
        conv.estado = EstadoConversion.confirmada;
        conv.clienteId = clienteId;
        conv.errorConfirmacion = null;
        conv.resultadoMedidas = resultadoMedidasDeOp(resultado);
        await store.guardar(conv);
        confirmadas++;
      } else if (accion == AccionConversion.marcarOpRechazada) {
        conv.estado = EstadoConversion.opRechazada;
        conv.resultadoMedidas = resultadoMedidasDeOp(resultado);
        await store.guardar(conv);
      } else if (accion == AccionConversion.opAplicadaSinCliente) {
        // (136-708) la op se aplicó sin devolver el cliente: el
        // fallo queda registrado en el registro local y la ficha
        // lo enseña como «Conversión pendiente de confirmar» con
        // su botón de reintento («Sincronizar / verificar
        // ahora»), en vez de esperar para siempre en silencio.
        conv.errorConfirmacion =
            'La inscripción se aplicó en el servidor pero no '
            'devolvió el cliente creado. Reintenta la '
            'verificación; si persiste, revisa la cola de '
            'operaciones.';
        await store.guardar(conv);
      }
    }
    return confirmadas;
  }
}

// ---------------------------------------------------------------------------
// Información pública editable desde Gestión (panel del dueño)
// ---------------------------------------------------------------------------

/// Claves de `info_publica` que la app de clientes lee (Bloque C):
/// si una clave no está, su botón/dato no se muestra.
const clavesInfoPublica = <({String clave, String etiqueta, String ayuda})>[
  (
    clave: 'whatsapp_grupo_url',
    etiqueta: 'Enlace del grupo de WhatsApp',
    ayuda: 'Enlace de invitación chat.whatsapp.com/… del grupo del gym',
  ),
  (
    clave: 'instagram_usuario',
    etiqueta: 'Usuario de Instagram',
    ayuda: 'Sin @ (ej. iron_body_tdad)',
  ),
  (
    clave: 'whatsapp_dueno',
    etiqueta: 'WhatsApp del dueño',
    ayuda: 'Teléfono de contacto directo (8 dígitos)',
  ),
  (
    clave: 'whatsapp_entrenador_duany',
    etiqueta: 'WhatsApp de Duany',
    ayuda: 'Teléfono de trabajo del entrenador (8 dígitos)',
  ),
  (
    clave: 'whatsapp_entrenador_gabriel',
    etiqueta: 'WhatsApp de Gabriel',
    ayuda: 'Teléfono de trabajo del entrenador (8 dígitos)',
  ),
  (
    clave: 'precio_mensualidad',
    etiqueta: 'Precio: mensualidad',
    // F1E-08: el ejemplo cita la tarifa vigente desde
    // 2026-12-01 (4000 CUP en efectivo), no la retirada.
    ayuda: 'Texto libre que ve el invitado (ej. 4000 CUP)',
  ),
  (
    clave: 'precio_diario',
    etiqueta: 'Precio: pase diario',
    ayuda: 'Texto libre que ve el invitado',
  ),
  (
    clave: 'precio_semanal',
    etiqueta: 'Precio: semanal',
    ayuda: 'Texto libre que ve el invitado',
  ),
  (
    clave: 'precio_quincenal',
    etiqueta: 'Precio: quincenal',
    ayuda: 'Texto libre que ve el invitado',
  ),
  (
    clave: 'horario_texto',
    etiqueta: 'Horario del gym',
    ayuda: 'Texto libre (ej. L–V 6–12 y 14–20, Sáb 7–12)',
  ),
  (
    clave: 'ubicacion_texto',
    etiqueta: 'Ubicación',
    ayuda: 'Dirección o referencia que ve el invitado',
  ),
];

/// G6 (panel Bloque G): claves de `info_publica` que son
/// TELÉFONOS de contacto. La app de clientes arma con ellas el
/// enlace wa.me: un valor con espacios, «+53» o dígitos de menos
/// rompe el botón, así que se guardan SIEMPRE como 8 dígitos
/// limpios. Las demás claves quedan como texto libre.
const clavesInfoPublicaTelefono = <String>{
  'whatsapp_dueno',
  'whatsapp_entrenador_duany',
  'whatsapp_entrenador_gabriel',
};

bool esClaveTelefonoInfoPublica(String clave) =>
    clavesInfoPublicaTelefono.contains(clave);

/// Normaliza un teléfono de información pública: deja solo
/// dígitos y quita el prefijo de país 53 si vienen 10 (ej.
/// «+53 5819 1577» → «58191577»). Devuelve los 8 dígitos o null
/// si no cumple. Función PURA.
String? normalizarTelefonoInfoPublica(String crudo) {
  var d = crudo.replaceAll(RegExp(r'[^0-9]'), '');
  if (d.length == 10 && d.startsWith('53')) d = d.substring(2);
  return d.length == 8 ? d : null;
}

/// Validación al guardar información pública: para las claves
/// de teléfono exige exactamente 8 dígitos tras normalizar
/// (vacío = borrar la clave, válido). Devuelve el mensaje de
/// aviso o null si el valor es aceptable. Función PURA.
String? validarValorInfoPublica(String clave, String valor) {
  final v = valor.trim();
  if (v.isEmpty) return null;
  // 1.36 H-B3 (136-711): la URL del grupo de WhatsApp sí se
  // valida (antes pasaba cualquier texto y el enlace público
  // quedaba roto en la app de clientes).
  if (clave == 'whatsapp_grupo_url') {
    final uri = Uri.tryParse(v);
    final host = uri?.host.toLowerCase() ?? '';
    if (uri == null ||
        uri.scheme != 'https' ||
        !(host == 'chat.whatsapp.com' ||
            host.endsWith('.whatsapp.com') ||
            host == 'wa.me')) {
      return 'debe ser un enlace válido de WhatsApp '
          '(https://chat.whatsapp.com/…)';
    }
    // F1E-08: el enlace del grupo exige el código de
    // invitación tras el dominio: 'https://chat.whatsapp.com/'
    // desnudo pasaba y se publicaba un enlace sin grupo.
    // 1.50 (A9a-26): el borde wa.me de F1E-08: el enlace
    // desnudo 'https://wa.me' (sin segmento) tampoco vale.
    if ((host == 'chat.whatsapp.com' || host == 'wa.me') &&
        uri.pathSegments
            .where((s) => s.trim().isNotEmpty)
            .isEmpty) {
      return 'debe incluir el código de invitación del grupo '
          '(https://chat.whatsapp.com/…)';
    }
    return null;
  }
  if (!esClaveTelefonoInfoPublica(clave)) return null;
  if (normalizarTelefonoInfoPublica(v) == null) {
    return 'debe ser un teléfono de 8 dígitos '
        '(se acepta con +53 y espacios)';
  }
  return null;
}

/// Valor listo para `info_publica_guardar`: las claves de
/// teléfono se guardan NORMALIZADAS (8 dígitos); el resto, tal
/// cual (recortado).
String valorAGuardarInfoPublica(String clave, String valor) {
  final v = valor.trim();
  if (esClaveTelefonoInfoPublica(clave) && v.isNotEmpty) {
    return normalizarTelefonoInfoPublica(v) ?? v;
  }
  return v;
}

/// P-GES-49 (1.48): el texto de contraste que enseña el
/// diálogo de ajuste de una clave pendiente de publicar:
/// para una clave de teléfono, EL TELÉFONO a contrastar
/// (normalizado a 8 dígitos, con su forma wa.me); para el
/// resto, el valor tal cual se publicará. Puro.
String textoContrasteClaveInfoPublica(String clave, String valor) {
  final v = valorAGuardarInfoPublica(clave, valor);
  if (!esClaveTelefonoInfoPublica(clave)) return v;
  final tel = normalizarTelefonoInfoPublica(v);
  if (tel == null) return v;
  return 'Teléfono a contrastar: $tel · se publica como '
      'wa.me/53$tel';
}

// ---------------------------------------------------------------------------
// Republicación durable de información pública (v1.7.0, panel)
// ---------------------------------------------------------------------------
// Las marcas viven en la tabla `info_publica_pendiente` (v37),
// UNA FILA POR CLAVE: marcar = INSERT OR REPLACE, limpiar tras
// publicar = DELETE condicional por (clave, valor). Sentencias
// únicas y atómicas a nivel de BD, sin leer-modificar-escribir
// (la representación anterior — un JSON en meta — dejaba una
// ventana entre isolates que el panel tumbó dos veces). Ver
// LocalDb.marcarInfoPublicaPendiente y compañía.

/// Claves de `info_publica` gestionadas por el mecanismo de
/// pendientes cuya VERDAD DE REFERENCIA es el ajuste local
/// homónimo: la reconciliación de fin de sync compara el valor
/// público contra el ajuste y (re)marca la diferencia. Para
/// sumar una clave futura basta añadirla aquí si su valor local
/// vive en los ajustes con el mismo nombre.
const kClavesInfoPublicaDesdeAjustes = [
  'precio_app_plus',
  // PLUS-TOGGLES (orden de Jc 2026-11-26): los interruptores
  // de venta del Plus se republican igual que el precio — su
  // ajuste local homónimo es la verdad y la reconciliación
  // de fin de sync (re)marca la diferencia contra lo público.
  // Los ajustes los guardan como números 0/1 y la forma
  // publicada es su entero en texto ('0'/'1'), la que leen
  // plus_cotizar y plus_estado.
  'plus_venta_activa',
  'plus_venta_transferencia',
  'plus_venta_cripto',
];

/// El mapa clave → valor local (en su FORMA PUBLICADA) de las
/// claves gestionadas que tienen ajuste local. Los ajustes
/// guardan los montos como números y la publicación los escribe
/// como enteros (Ajustes redondea al guardar), así que un valor
/// numérico se normaliza a su entero en texto; un valor de texto
/// va recortado. Clave sin ajuste local = sin verdad que imponer
/// (no entra en el mapa). Función PURA.
/// YUNQUE 1.42 (Y-1, adjudicación sobre F4): el forzado a
/// '0' de `plus_venta_cripto` se retira. F4 nació del
/// descarte del cripto del 2026-11-30, pero Jc lo reabrió
/// el 2026-12-02 (NOWPayments probado con pago real; la
/// venta cripto nace encendida con Clientes 1.2 y su
/// interruptor en Administración es del dueño, como los
/// demás métodos). Con el '0' forzado, cualquier sync de
/// Gestión 1.42 apagaba la venta en el servidor en
/// silencio y el dueño no tenía vía en la app para
/// reencenderla. La clave se publica como las demás: el
/// valor del ajuste local manda, y sin ajuste local no
/// entra en el mapa (sin verdad que imponer).
Map<String, String> ajustesComoInfoPublica(
    Map<String, dynamic> ajustes) {
  final res = <String, String>{};
  for (final clave in kClavesInfoPublicaDesdeAjustes) {
    final v = ajustes[clave];
    if (v == null) continue;
    res[clave] = v is num ? '${v.round()}' : '$v'.trim();
  }
  return res;
}

/// Las parejas de [locales] cuyo valor público actual difiere
/// (o no existe en [publicos]): son las que la reconciliación
/// debe (re)marcar con el valor local. Función PURA.
///
/// 1.43 (YUNQUE 1.42 · C-3b): la deriva mira TAMBIÉN las
/// marcas pendientes durables ([pendientes]). Una marca con
/// un valor VIEJO (encolada por una app anterior) sobrevivía
/// a la reconciliación cuando el valor público ya igualaba
/// al local — sin deriva no había re-marca que la
/// sobrescribiera — y se republicaba UNA vez, dejando el
/// servidor en el valor viejo hasta la sync siguiente
/// (oscilación de un ciclo). Si la marca difiere del ajuste
/// local, hay deriva: la re-marca (INSERT OR REPLACE) la
/// sobrescribe antes de republicar en el mismo pase. Una
/// marca de una clave SIN ajuste local no se toca: sin
/// verdad local que imponer (regla Y-1), es un guardado
/// deliberado en vuelo.
Map<String, String> derivaInfoPublica({
  required Map<String, String> locales,
  required Map<String, String> publicos,
  Map<String, String> pendientes = const {},
}) {
  return {
    for (final e in locales.entries)
      if (publicos[e.key] != e.value ||
          (pendientes.containsKey(e.key) &&
              pendientes[e.key] != e.value))
        e.key: e.value,
  };
}

/// Reintenta publicar cada pareja pendiente con [publicar] y
/// devuelve las que SIGUEN pendientes (las que fallaron). Un
/// fallo no detiene a las demás claves. La publicación va
/// inyectada para poder probarlo sin red. Función pura de red.
Future<Map<String, String>> republicarInfoPublicaPendientes(
  Map<String, String> pendientes,
  Future<void> Function(String clave, String valor) publicar,
) async {
  final quedan = Map<String, String>.of(pendientes);
  for (final e in pendientes.entries) {
    try {
      await publicar(e.key, e.value);
      quedan.remove(e.key);
    } catch (_) {
      // Sigue pendiente: se reintenta en la próxima sync.
    }
  }
  return quedan;
}
