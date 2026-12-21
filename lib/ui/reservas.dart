import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../auth.dart';
import '../errores_sync.dart';
import '../cliente_protegido.dart';
import '../fotos.dart';
import '../localdb.dart';
import '../negocio.dart' show fmtMonto, fmtFecha;
import '../permisos_entrenador.dart';
import '../sync.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'dialogo_pago.dart' show metodosAceptadosEfectivos;
import 'diseno.dart';
import '../app_log.dart';

/// Reservas v2 — bandeja del gimnasio.
///
/// Lee el espejo `reservas` (proyección que publica el puente
/// desde gym.db, la autoridad) y actúa con ops de la cola:
/// confirmar_reserva / rechazar_reserva / cancelar_reserva /
/// cobrar_reserva (las 4 mapeadas a can_vender_suplementos en
/// el servidor). El estado que se muestra es SIEMPRE el del
/// servidor: nada de escrituras optimistas en el espejo — si
/// una reserva tiene una op encolada, su tarjeta lo dice y los
/// botones se bloquean hasta que la sincronización la resuelva.

// ------------------------------------------------------------------
// Helpers puros (tests en test/reservas_test.dart)
// ------------------------------------------------------------------

class ReservaVista {
  final int id;
  final int clienteId;
  final String clienteNombre;
  final int suplementoId;
  final String suplementoNombre;

  /// VIT-IMPL-7: el suplemento SIGUE en el espejo del
  /// catálogo. Si fue eliminado, la tarjeta lo dice y
  /// Confirmar/Cobrar se deshabilitan con el porqué (la op
  /// volvería SUPLEMENTO_NO_DISPONIBLE); Rechazar/Cancelar
  /// quedan disponibles. El nombre pintado es la FOTO de
  /// la reserva cuando el espejo ya no lo trae.
  final bool suplementoEnEspejo;
  final int cantidad;
  final double precioUnitario;
  final double? precioVigente;
  // v1.4.6: moneda snapshot de la reserva (la de la foto de
  // precio al reservar), no la del catálogo actual.
  final String moneda;
  // v1.4.6: moneda ACTUAL del suplemento en el catálogo. Si
  // difiere de [moneda] (el dueño cambió la moneda del producto
  // tras crearse la reserva), el precio vigente NO es comparable
  // con el snapshot: no hay diferencia numérica válida.
  final String monedaVigente;
  final String estado;
  final String creadaTs;
  final String? expiraEn;
  // 1.49 (A8e-04): vencimiento YA parseado (lo aporta quien
  // construye la vista desde el espejo); si falta, [vence]
  // parsea el texto como antes.
  final DateTime? venceEnDt;
  final String? notaResolucion;
  // R3 (estéticas 1.19): fotos para la tarjeta (opcionales; la
  // tarjeta muestra iniciales/icono cuando no hay).
  final String? fotoClienteLocal;
  final String? fotoClienteStorage;
  final String? fotoSuplementoLocal;
  final String? fotoSuplementoStorage;

  const ReservaVista({
    required this.id,
    required this.clienteId,
    required this.clienteNombre,
    required this.suplementoId,
    required this.suplementoNombre,
    // 20×20 T5 · m110-03: el default es FAIL-CLOSED —
    // quien no declara si el suplemento vive en el
    // espejo no habilita Confirmar/Cobrar (antes el
    // default true los habilitaba sin saberlo). La
    // construcción real (_vistaReserva) lo pasa
    // siempre explícito.
    this.suplementoEnEspejo = false,
    required this.cantidad,
    required this.precioUnitario,
    required this.precioVigente,
    this.moneda = 'CUP',
    this.monedaVigente = 'CUP',
    required this.estado,
    required this.creadaTs,
    required this.expiraEn,
    this.venceEnDt,
    required this.notaResolucion,
    this.fotoClienteLocal,
    this.fotoClienteStorage,
    this.fotoSuplementoLocal,
    this.fotoSuplementoStorage,
  });

  double get totalFoto => cantidad * precioUnitario;

  /// 1.49 (A8e-04): el vencimiento parseado UNA vez —
  /// apartadoVencido/solicitudVencida/estadoEfectivo lo
  /// consultan en comparadores, tarjetas y banderas, y cada
  /// consulta volvía a hacer DateTime.tryParse del texto.
  DateTime? get vence =>
      venceEnDt ??
      (expiraEn == null ? null : DateTime.tryParse(expiraEn!));

  /// 1.29 (Oleada 2, D-B2-03): apartado cuyo vencimiento
  /// ya pasó pero el espejo aún lo trae como 'reservada'
  /// (el servidor lo libera en su barrido; entre tanto la
  /// fila sigue aquí). Un apartado así NO se puede cobrar:
  /// cobrarlo encolaría un cobro que el servidor va a
  /// rechazar por expirado. Solo aplica a 'reservada'
  /// (las solicitadas no tienen stock apartado).
  bool apartadoVencido(DateTime ahora) {
    if (estado != 'reservada') return false;
    final v = vence;
    return v != null && v.isBefore(ahora);
  }

  /// Yunque B (YB-SER-07): SOLICITUD cuyo plazo ya pasó pero
  /// el espejo aún la trae como 'solicitada' (el servidor la
  /// expira en su barrido). Confirmarla encolaría un
  /// confirmar_reserva condenado al rebote por expirada, con
  /// el cliente esperando respuesta — la reservada vencida
  /// tenía su defensa en tres capas (apartadoVencido) y la
  /// solicitada no tenía ninguna.
  bool solicitudVencida(DateTime ahora) {
    if (estado != 'solicitada') return false;
    final v = vence;
    return v != null && v.isBefore(ahora);
  }

  /// P-GES-56: el ESTADO EFECTIVO único de la reserva —
  /// «vencida» manda sobre el estado crudo del espejo (una
  /// solicitada o reservada cuyo plazo ya pasó ES vencida
  /// aunque el barrido del servidor aún no la haya movido).
  /// Chip, ordenación y secciones consumen ESTE estado, no
  /// el crudo, para que ninguna superficie diga «Reservada»
  /// de lo que ya venció.
  String estadoEfectivo(DateTime ahora) =>
      (apartadoVencido(ahora) || solicitudVencida(ahora))
          ? 'vencida'
          : estado;

  /// Diferencia total contra el precio vigente del catálogo
  /// (null si el suplemento ya no está en el espejo, o si la
  /// moneda del catálogo difiere de la snapshot: restar unidades
  /// incompatibles fabricaría una diferencia falsa).
  double? get diferenciaTotal => precioVigente == null ||
          monedaVigente != moneda
      ? null
      : (precioVigente! - precioUnitario) * cantidad;
}


/// F3B-11 (1.48): la fecha ANCLA de la reserva — la de su
/// creación: la petición nace ese día y ese bloque manda
/// visualmente sobre la línea «Pedida el…». (El
/// vencimiento ya vive en su propia línea con reloj.)
/// Sin fecha parseable, null: la tarjeta no pinta bloque.
DateTime? fechaAnclaReserva(ReservaVista r) {
  final creada = DateTime.tryParse(r.creadaTs);
  if (creada != null) return creada;
  return r.expiraEn == null ? null : DateTime.tryParse(r.expiraEn!);
}

const _diasSemanaReserva = [
  'lunes', 'martes', 'miércoles', 'jueves', 'viernes',
  'sábado', 'domingo',
];
const _mesesCortosReserva = [
  'ene', 'feb', 'mar', 'abr', 'may', 'jun',
  'jul', 'ago', 'sep', 'oct', 'nov', 'dic',
];

/// F3B-11: nombre del día de semana de la fecha ancla.
String nombreDiaSemanaReserva(DateTime f) =>
    _diasSemanaReserva[f.weekday - 1];

/// F3B-11: nombre corto del mes de la fecha ancla.
String nombreMesCortoReserva(DateTime f) =>
    _mesesCortosReserva[f.month - 1];

/// F3B-11: el distintivo de estado solo nace si el estado
/// NO es el por defecto de la bandeja — la solicitud
/// recién llegada («solicitada»): repetirlo en cada
/// tarjeta de su sección era un chip suelto permanente;
/// el estado distinto (reservada, vencida, historial…)
/// sí se distingue.
bool muestraDistintivoEstadoReserva(String estadoEfectivo) =>
    estadoEfectivo != 'solicitada';

class BandejaReservas {
  final List<ReservaVista> solicitadas;
  final List<ReservaVista> reservadas;
  final List<ReservaVista> historial;
  const BandejaReservas(this.solicitadas, this.reservadas, this.historial);
}

int _entero(dynamic v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;

/// 1.50 A8e-34 (PURO): cuánto falta para el PRÓXIMO
/// vencimiento futuro de la bandeja — el temporizador de
/// la pantalla se programa a ese instante (sin chequeo
/// continuo) y al llegar se re-juzga con la hora nueva.
/// null si no hay ningún vencimiento futuro.
Duration? hastaProximoVencimientoReservas(
    Iterable<DateTime?> vencimientos, DateTime ahora) {
  Duration? mejor;
  for (final v in vencimientos) {
    if (v == null || !v.isAfter(ahora)) continue;
    final d = v.difference(ahora);
    if (mejor == null || d < mejor) mejor = d;
  }
  return mejor;
}

/// VIT-NEON-ADJ: texto útil o null — una cadena VACÍA no
/// vale como nombre (con `??` colaba y la tarjeta salía
/// con el título en blanco).
String? _textoNoVacio(dynamic v) {
  final s = v?.toString().trim() ?? '';
  return s.isEmpty ? null : s;
}
double _doble(dynamic v) =>
    v is num ? v.toDouble() : double.tryParse('$v') ?? 0;

/// 1.49 (A8e-06/e-16): la vista de UNA fila de reserva,
/// extraída de construirBandeja para que quien solo
/// necesita UNA reserva (la viva de un cliente) no arme la
/// bandeja entera con sus tres ordenaciones.
ReservaVista _vistaReserva(
  Map<String, dynamic> r,
  Map<int, Map<String, dynamic>> clientePorId,
  Map<int, Map<String, dynamic>> suplPorId,
) {
  final sid = _entero(r['suplemento_id']);
  final supl = suplPorId[sid];
  final cli = clientePorId[_entero(r['cliente_id'])];
  final nombreCli = '${cli?['nombre'] ?? ''}';
  return ReservaVista(
    id: _entero(r['id']),
    clienteId: _entero(r['cliente_id']),
    // G06-4 (familia, desbloqueo lote 141): sin nombre en
    // el espejo, genérico sin id — ningún id crudo a
    // pantalla (patrón de servicios_admin: «Suplemento
    // sin nombre» / «Persona sin nombre»).
    // F2B-06: nombre vacío ('') también cae al fallback —
    // la clave existe con '' y el título salía en blanco.
    clienteNombre:
        nombreCli.trim().isEmpty ? 'Cliente sin nombre' : nombreCli,
    suplementoId: sid,
    // VIT-IMPL-7: el nombre es el del espejo si el
    // producto vive; si fue eliminado, la FOTO que la
    // reserva trae (r['suplemento_nombre']) — no un
    // genérico que esconde qué se había reservado. El
    // último recurso conserva el patrón G06-4 (sin ids
    // crudos a pantalla).
    suplementoNombre: _textoNoVacio(supl?['nombre']) ??
        _textoNoVacio(r['suplemento_nombre']) ??
        'Suplemento sin nombre',
    suplementoEnEspejo: supl != null,
    cantidad: _entero(r['cantidad']),
    precioUnitario: _doble(r['precio_unitario']),
    // v1.4.6: moneda snapshot que trae la propia reserva.
    moneda: LocalDb.monedaDe(r),
    // v1.4.6: moneda vigente del catálogo; sin suplemento en
    // el espejo, la del snapshot (nada con qué comparar).
    monedaVigente:
        supl == null ? LocalDb.monedaDe(r) : LocalDb.monedaDe(supl),
    precioVigente:
        supl == null ? null : _doble(supl['precio_oficial']),
    estado: '${r['estado'] ?? ''}',
    creadaTs: '${r['creada_ts'] ?? ''}',
    expiraEn: r['expira_en']?.toString(),
    // A8e-04: el vencimiento se parsea aquí, una sola vez.
    venceEnDt: r['expira_en'] == null
        ? null
        : DateTime.tryParse('${r['expira_en']}'),
    notaResolucion: r['nota_resolucion']?.toString(),
    // R3 (estéticas 1.19): fotos para la tarjeta.
    fotoClienteLocal: cli?['foto_local']?.toString(),
    fotoClienteStorage: cli?['foto_storage']?.toString(),
    fotoSuplementoLocal: supl?['foto_local']?.toString(),
    fotoSuplementoStorage: supl?['foto_storage']?.toString(),
  );
}

/// Arma la bandeja desde los espejos: solicitadas en orden de
/// llegada (FIFO), reservadas por vencimiento más cercano,
/// historial (terminales) reciente primero, tope 30.
/// Argón P3#4: si no es dueño, se filtran las reservas de clientes
/// protegidos (la bandeja no debe revelar ni su existencia).
/// 1.50 A8e-22: doctrina fail-closed de la casa (la misma
/// de ventaHistorialProtegida y de Servicios): para el
/// NO-dueño, un cliente AUSENTE del espejo cuenta como
/// protegido — antes el mapa vacío caía a «no protegido» y
/// la reserva de un protegido se veía en la bandeja.
bool _protegidaParaNoDueno(Map<String, dynamic>? cli,
    {required bool esDueno}) {
  if (esDueno) return false;
  if (cli == null) return true;
  return esVistaProtegida(cli, esDueno: esDueno);
}

BandejaReservas construirBandeja(
  List<Map<String, dynamic>> reservas,
  List<Map<String, dynamic>> clientes,
  List<Map<String, dynamic>> suplementos, {
  bool esDueno = true,
}) {
  final clientePorId = {
    for (final c in clientes) _entero(c['id']): c,
  };
  final reservasVisibles = esDueno
      ? reservas
      : [
          for (final r in reservas)
            if (!_protegidaParaNoDueno(
                clientePorId[_entero(r['cliente_id'])],
                esDueno: esDueno))
              r,
        ];
  final suplPorId = {
    for (final s in suplementos) _entero(s['id']): s,
  };
  // 1.49 (A8e-16): fuera el mapa nombreCliente redundante —
  // la vista lee el nombre de la fila del cliente que ya
  // trae clientePorId.
  ReservaVista vista(Map<String, dynamic> r) =>
      _vistaReserva(r, clientePorId, suplPorId);

  final todas = [for (final r in reservasVisibles) vista(r)];
  // P-GES-56: la ORDENACIÓN también consume el estado
  // efectivo — dentro de su sección, las vencidas van
  // primero (son las que ya no admiten acción y hay que
  // verlas como cerradas, no mezcladas entre las vivas).
  final ahoraOrden = ahoraUtcReal();
  int rangoVencida(ReservaVista v) =>
      v.estadoEfectivo(ahoraOrden) == 'vencida' ? 0 : 1;
  final solicitadas = [
    for (final v in todas)
      if (v.estado == 'solicitada') v
  ]..sort((a, b) {
      final r = rangoVencida(a).compareTo(rangoVencida(b));
      return r != 0 ? r : a.creadaTs.compareTo(b.creadaTs);
    });
  final reservadas = [
    for (final v in todas)
      if (v.estado == 'reservada') v
  ]..sort((a, b) {
      final r = rangoVencida(a).compareTo(rangoVencida(b));
      return r != 0
          ? r
          : (a.expiraEn ?? '9999').compareTo(b.expiraEn ?? '9999');
    });
  final historial = [
    for (final v in todas)
      if (v.estado != 'solicitada' && v.estado != 'reservada') v
  ]..sort((a, b) => b.creadaTs.compareTo(a.creadaTs));
  return BandejaReservas(
      solicitadas, reservadas, historial.take(30).toList());
}

const tiposOpReserva = {
  'confirmar_reserva',
  'rechazar_reserva',
  'cancelar_reserva',
  'cobrar_reserva',
};

/// Yunque B (YB-SER-06): conteo de reservas SOLICITADAS
/// visibles para quien mira, con el MISMO filtro de
/// protegidos de [construirBandeja]. El contador de la
/// pestaña de Suplementos contaba todas las del espejo y la
/// insignia del entrenador («3») no cuadraba con su bandeja
/// («2»): el número solo ya revelaba que existía una
/// solicitud más, de un cliente protegido. Función pura.
/// 1.39 (Argón M6-09): con [ahora], las solicitadas ya
/// VENCIDAS tampoco cuentan — la bandeja las separa en su
/// propio grupo y el contador las sumaba igual, inflando
/// la insignia con solicitudes que ya no se pueden
/// atender. Sin [ahora] se conserva el conteo histórico
/// (los llamadores viejos no se mueven).
int contarSolicitadasVisibles(
  List<Map<String, dynamic>> reservas,
  List<Map<String, dynamic>> clientes, {
  bool esDueno = true,
  DateTime? ahora,
}) {
  final clientePorId = {
    for (final c in clientes) _entero(c['id']): c,
  };
  return reservas.where((r) {
    if (r['estado'] != 'solicitada') return false;
    if (ahora != null) {
      final expira = DateTime.tryParse('${r['expira_en'] ?? ''}');
      if (expira != null && expira.isBefore(ahora)) return false;
    }
    if (esDueno) return true;
    return !_protegidaParaNoDueno(
        clientePorId[_entero(r['cliente_id'])],
        esDueno: esDueno);
  }).length;
}

/// Aviso de «precio hoy» cuando la moneda del catálogo difiere
/// de la snapshot de la reserva: el precio vigente va con SU
/// moneda y SIN diferencia numérica (unidades incompatibles), y
/// queda claro que el cobro usa el precio al reservar. Null si
/// no hay precio vigente o si las monedas coinciden (en ese caso
/// manda la diferencia normal de [ReservaVista.diferenciaTotal]).
String? avisoMonedaReserva(ReservaVista r) {
  if (r.precioVigente == null || r.monedaVigente == r.moneda) {
    return null;
  }
  return 'Precio hoy: ${fmtMonto(r.precioVigente)} '
      '${r.monedaVigente}. Se cobra el precio al reservar: '
      '${fmtMonto(r.precioUnitario)} ${r.moneda}.';
}


/// 1.49 (A8e-14): el reserva_id del payload de una op, en
/// UN sitio — cinco bucles lo extraían con el mismo
/// try/jsonDecode/_entero. Null si el payload es ilegible
/// o el id no es positivo (cada llamador conserva su
/// «no bloquea / no se inventa» ante el null).
int? _reservaIdDeOp(Map<String, dynamic> op) {
  try {
    final payload = jsonDecode(op['payload'] as String) as Map;
    final rid = _entero(payload['reserva_id']);
    return rid > 0 ? rid : null;
  } catch (_) {
    return null;
  }
}

/// Ids de reservas con una op encolada (pendiente o en error):
/// su tarjeta se bloquea hasta que la sincronización resuelva.
Set<int> reservasConOpPendiente(List<Map<String, dynamic>> ops) {
  final ids = <int>{};
  for (final op in ops) {
    if (!tiposOpReserva.contains(op['tipo'])) continue;
    final rid = _reservaIdDeOp(op);
    if (rid != null) ids.add(rid);
  }
  return ids;
}

/// 1.36 H-B3 (136-746): reservas cuya op encolada está en
/// ERROR, con el detalle guardado en la cola. La tarjeta las
/// distingue de las pendientes: chip de error con salida
/// (detalle + reintento) en vez de «sincronizando» eterno.
Map<int, String> erroresOpsReserva(List<Map<String, dynamic>> ops) {
  final errores = <int, String>{};
  for (final op in ops) {
    if (!tiposOpReserva.contains(op['tipo'])) continue;
    if ('${op['estado'] ?? ''}' != 'error') continue;
    final rid = _reservaIdDeOp(op);
    if (rid != null) {
      final detalle = '${op['error'] ?? ''}'.trim();
      errores[rid] =
          detalle.isEmpty ? 'Sin detalle del error.' : detalle;
    }
  }
  return errores;
}

/// VIT-IMPL-6: el motivo legible de un código de rechazo
/// de `confirmar_reserva`; null si el código no es de los
/// conocidos.
String? _motivoDeCodigoConfirmacion(String codigo) {
  switch (codigo) {
    case 'STOCK_INSUFICIENTE':
      return 'Sin stock al confirmar';
    case 'RESERVA_EXPIRADA':
      return 'La solicitud venció antes de confirmarse';
    case 'SUPLEMENTO_NO_DISPONIBLE':
      return 'El suplemento ya no está disponible';
    case 'RESERVA_NO_DISPONIBLE':
      return 'La reserva ya no existe en el servidor';
  }
  return null;
}

/// VIT-NEON-ADJ: ¿[texto] tiene forma de CÓDIGO crudo
/// (MAYÚSCULAS_CON_GUIONES, solo o como cabeza de un
/// «CODIGO: detalle»)? Un código jamás se pinta tal cual
/// en la tarjeta.
bool _pareceCodigoCrudo(String texto) =>
    RegExp(r'^[A-Z][A-Z0-9_]{2,}(:|$)').hasMatch(texto);

/// VIT-NEON-ADJ: el código de rechazo de UNA op, venga en
/// el `resultado_servidor` (JSON con `error`) o, si aquel
/// falta o es ilegible, en el error de la cola. Devuelve
/// la CABEZA si el valor viene compuesto («CODIGO: …»).
/// Cadena vacía si no hay código en ninguna parte.
String codigoDeOpConfirmacion(Map<String, dynamic> op) {
  final crudo = op['resultado_servidor'];
  if (crudo is String && crudo.isNotEmpty) {
    try {
      final dec = jsonDecode(crudo);
      if (dec is Map) {
        final c = '${dec['error'] ?? ''}'.trim();
        if (c.isNotEmpty) return c.split(':').first.trim();
      }
    } catch (_) {
      // Resultado ilegible: se sigue con el error de la cola.
    }
  }
  final e = '${op['error'] ?? ''}'.trim();
  // Del error de la cola solo se toma código si TIENE forma
  // de código; un error humano («timeout») no es un código.
  return (e.isEmpty || !_pareceCodigoCrudo(e))
      ? ''
      : e.split(':').first.trim();
}

/// VIT-IMPL-6: motivo legible del rechazo de UNA op
/// `confirmar_reserva`. El código viaja en el
/// `resultado_servidor` que el push guardó (JSON con la
/// clave `error`); sin JSON o sin código conocido, manda
/// el texto de error de la cola y, en última instancia,
/// un genérico honesto — nunca el código crudo.
/// VIT-NEON-ADJ: el error de la cola TAMBIÉN pasa por el
/// mapa de códigos (antes, sin `resultado_servidor`, un
/// error «STOCK_INSUFICIENTE» de la cola llegaba crudo a
/// la tarjeta) y un código desconocido jamás se pinta.
String motivoConfirmacionRechazada(Map<String, dynamic> op) {
  final codigo = codigoDeOpConfirmacion(op);
  final porCodigo = _motivoDeCodigoConfirmacion(codigo);
  if (porCodigo != null) return porCodigo;
  // Sin código conocido: el error de la cola solo se pinta
  // si es texto humano; si tiene forma de código (conocido
  // o no), jamás sale crudo — genérico honesto.
  final detalle = '${op['error'] ?? ''}'.trim();
  if (detalle.isNotEmpty && !_pareceCodigoCrudo(detalle)) {
    return detalle;
  }
  return 'La confirmación no se pudo aplicar';
}

/// VIT-NEON-ADJ: el CÓDIGO del rechazo por reserva (la
/// última op `confirmar_reserva` rechazada), para que la
/// UI decida por código tipado y no comparando el texto
/// visible del motivo (la precarga de «Rechazar» colgaba
/// de un string de pantalla).
Map<int, String> codigosConfirmacionRechazada(
    List<Map<String, dynamic>> ops) {
  final codigos = <int, String>{};
  for (final op in ops) {
    if ('${op['tipo'] ?? ''}' != 'confirmar_reserva') continue;
    if ('${op['estado'] ?? ''}' != 'rechazada') continue;
    final rid = _reservaIdDeOp(op);
    if (rid != null) codigos[rid] = codigoDeOpConfirmacion(op);
  }
  return codigos;
}

/// VIT-IMPL-6: la ÚLTIMA palabra de `confirmar_reserva`
/// por reserva, cuando fue RECHAZADA: reserva_id → motivo.
/// [ops] debe venir en orden de creación ASCENDENTE (el
/// de `LocalDb.opsDeTipo`): cada fila pisa la anterior y
/// manda la más reciente. Sin filas rechazadas, el mapa
/// va vacío y la tarjeta no muestra nada nuevo (el
/// comportamiento de siempre).
Map<int, String> confirmacionesRechazadas(
    List<Map<String, dynamic>> ops) {
  final motivos = <int, String>{};
  for (final op in ops) {
    if ('${op['tipo'] ?? ''}' != 'confirmar_reserva') continue;
    if ('${op['estado'] ?? ''}' != 'rechazada') continue;
    final rid = _reservaIdDeOp(op);
    if (rid != null) motivos[rid] = motivoConfirmacionRechazada(op);
  }
  return motivos;
}

/// 1.36 H-B3 (136-749): las solicitadas VENCIDAS se separan
/// de las vigentes — la bandeja las pone arriba con su
/// conteo, no mezcladas en FIFO entre las válidas.
({List<ReservaVista> vencidas, List<ReservaVista> vigentes})
    partirSolicitadasVencidas(
        List<ReservaVista> solicitadas, DateTime ahora) {
  final vencidas = <ReservaVista>[];
  final vigentes = <ReservaVista>[];
  for (final r in solicitadas) {
    (r.solicitudVencida(ahora) ? vencidas : vigentes).add(r);
  }
  return (vencidas: vencidas, vigentes: vigentes);
}

/// Texto de vencimiento de un apartado/solicitud.
/// 1.32 (Oleada 2, Fase 3 — Momento 2C del plano): la
/// reserva VIVA de un cliente para el aviso de su
/// ficha: «Si el cliente tiene una reserva activa,
/// aparece un aviso directo en cabecera». Reutiliza la
/// bandeja entera —mismos estados vivos, misma guarda
/// de vista protegida para no-dueños y mismas defensas
/// de vencimiento (una solicitada o reservada ya
/// vencida en el espejo NO es viva: el servidor la
/// libera sola)— y devuelve la que antes vence. El
/// llamador pasa en [clientes] la fila del cliente (la
/// ficha ya la tiene): la guarda se evalúa con su fila
/// real, como en la bandeja.
ReservaVista? reservaVivaDeCliente({
  required List<Map<String, dynamic>> reservas,
  required List<Map<String, dynamic>> clientes,
  required List<Map<String, dynamic>> suplementos,
  required int clienteId,
  required DateTime ahora,
  bool esDueno = true,
}) {
  // 1.49 (A8e-06): sin armar la bandeja entera — se
  // filtran las filas del cliente en estado vivo y se
  // construye solo su vista, con la MISMA guarda de
  // protegidos (no-dueño + cliente protegido ⇒ ninguna) y
  // las MISMAS defensas de vencimiento.
  final clientePorId = {
    for (final c in clientes) _entero(c['id']): c,
  };
  if (_protegidaParaNoDueno(clientePorId[clienteId],
      esDueno: esDueno)) {
    return null;
  }
  final suplPorId = {
    for (final s in suplementos) _entero(s['id']): s,
  };
  final vivas = [
    for (final r in reservas)
      if (_entero(r['cliente_id']) == clienteId &&
          (r['estado'] == 'solicitada' || r['estado'] == 'reservada'))
        _vistaReserva(r, clientePorId, suplPorId),
  ]..removeWhere(
      (v) => v.apartadoVencido(ahora) || v.solicitudVencida(ahora));
  if (vivas.isEmpty) return null;
  vivas.sort(
      (a, b) => (a.expiraEn ?? '9999').compareTo(b.expiraEn ?? '9999'));
  return vivas.first;
}

/// El texto del aviso de la ficha (la forma del
/// plano): «Tiene reservado [Producto] (vence en
/// X h) · Entregar ahora». Sin vencimiento legible,
/// el paréntesis se omite.
String textoAvisoReservaViva(ReservaVista v, DateTime ahora) {
  final producto = v.cantidad > 1
      ? '${v.cantidad} × ${v.suplementoNombre}'
      : v.suplementoNombre;
  final vence = textoVenceEn(v.expiraEn, ahora);
  return vence.isEmpty
      ? 'Tiene reservado $producto · Entregar ahora'
      : 'Tiene reservado $producto (${vence.toLowerCase()}) · '
          'Entregar ahora';
}

String textoVenceEn(String? expiraEnIso, DateTime ahora) {
  if (expiraEnIso == null || expiraEnIso.isEmpty) return '';
  final vence = DateTime.tryParse(expiraEnIso);
  if (vence == null) return '';
  final dif = vence.difference(ahora);
  if (dif.isNegative) return 'Vencida — se libera solo';
  if (dif.inHours >= 24) {
    final d = dif.inDays;
    final h = dif.inHours - d * 24;
    return 'Vence en $d d${h > 0 ? ' $h h' : ''}';
  }
  if (dif.inHours >= 1) return 'Vence en ${dif.inHours} h';
  // 1.36 H-B3 (136-748): bajo un minuto no se dice
  // «Vence en 0 min»: vence ya.
  if (dif.inMinutes < 1) return 'Vence ya';
  return 'Vence en ${dif.inMinutes} min';
}

String etiquetaEstadoReserva(String estado) {
  switch (estado) {
    case 'vencida':
      // P-GES-56: el estado efectivo vencida tiene su
      // palabra propia (antes la fila vencida seguía
      // diciendo «Reservada»/«Solicitada»).
      return 'Vencida';
    case 'solicitada':
      return 'Solicitada';
    case 'reservada':
      return 'Reservada';
    case 'pagada':
      return 'Pagada';
    case 'rechazada':
      return 'Rechazada';
    case 'cancelada':
      return 'Cancelada';
    case 'expirada':
      return 'Expirada';
    default:
      // 1.36 H-B3 (136-748): un estado que el servidor
      // invente mañana no se pinta crudo en la tarjeta.
      return 'Estado desconocido';
  }
}

/// R1 (estéticas 1.19): color semántico del estado de reserva
/// (puro, sin contexto: el gris fijo vale en ambos modos).
Color colorEstadoReserva(String estado) {
  switch (estado) {
    case 'vencida':
      return AppColores.error;
    case 'solicitada':
      return AppColores.alerta;
    case 'reservada':
      return AppColores.info;
    case 'pagada':
      return AppColores.exito;
    case 'rechazada':
      return AppColores.error;
    case 'cancelada':
    case 'expirada':
    default:
      return Colors.grey;
  }
}

/// V27: significado del sistema de chips para el estado de
/// reserva — el mismo reparto de color que [colorEstadoReserva]
/// (solicitada ámbar, reservada azul, pagada verde, rechazada
/// roja, resto neutro), en el vocabulario V6.
SignificadoChip significadoEstadoReserva(String estado) {
  switch (estado) {
    case 'vencida':
      return SignificadoChip.error;
    case 'solicitada':
      return SignificadoChip.alerta;
    case 'reservada':
      return SignificadoChip.info;
    case 'pagada':
      return SignificadoChip.exito;
    case 'rechazada':
      return SignificadoChip.error;
    default:
      return SignificadoChip.neutral;
  }
}

/// V27: ¿el vencimiento de la reserva es urgente? (vence en 24 h
/// o ya pasó). Sin fecha parseable, no es urgente.
bool venceProntoReserva(ReservaVista r, DateTime ahora) {
  final f = r.expiraEn == null ? null : DateTime.tryParse(r.expiraEn!);
  if (f == null) return false;
  return !f.isAfter(ahora.add(const Duration(hours: 24)));
}

// ------------------------------------------------------------------
// Pantalla
// ------------------------------------------------------------------

class ReservasScreen extends StatefulWidget {
  /// Acceso a la bandeja. Null = se calcula de la sesión (dueño
  /// o can_vender_suplementos, la misma clave que exige el
  /// servidor para las ops). Inyectable en tests.
  final bool? accesoPermitido;

  const ReservasScreen({super.key, this.accesoPermitido});

  @override
  State<ReservasScreen> createState() => _ReservasScreenState();
}

class _ReservasScreenState extends State<ReservasScreen> {
  BandejaReservas? _bandeja;
  // A8e-27: token de generación de carga.
  int _genCarga = 0;
  // A8e-01: hijos de la lista principal (ver _hijosBandeja).
  List<Widget> _hijos = const [];
  // 1.49 (A8e-05): memo de las listas filtradas del build —
  // filtrar y partir por vencimiento en CADA build (cada
  // tecla, cada rebuild del padre) repetía el trabajo; la
  // clave es (bandeja, búsqueda, minuto): el corte de
  // vencidas se reevalúa al cambiar el minuto.
  Object? _memoListasClave;
  ({List<ReservaVista> vencidas, List<ReservaVista> solicitadas,
      List<ReservaVista> reservadas, List<ReservaVista> historial})?
      _memoListas;
  Set<int> _conOpPendiente = {};
  // 1.50 A8e-34: temporizador al próximo vencimiento —
  // vive solo mientras la pantalla está visible.
  Timer? _timerVencimiento;

  /// Reservas con una op encolándose AHORA (panel Gestión
  /// 2026-10-21): el bloqueo es inmediato y local, antes de
  /// cualquier await — un segundo toque no puede encolar una
  /// op contradictoria mientras la primera se persiste o la
  /// sincronización corre (o falla).
  final Set<int> _enCurso = {};
  bool _cargando = true;
  // (1.36 H-A2 136-741) fallo de la carga: no se pinta como
  // bandeja vacía sana.
  String? _errorCarga;
  // 1.36 H-B3 (136-746): detalle de error por reserva cuya
  // op encolada está en error (distinto de «sincronizando»).
  Map<int, String> _erroresOp = {};
  // VIT-IMPL-6: motivo por reserva cuya última op
  // confirmar_reserva volvió RECHAZADA del servidor (la
  // tarjeta lo muestra; antes volvía en silencio al
  // estado normal y el staff no sabía por qué no cuajó).
  Map<int, String> _confirmRechazada = {};

  /// VIT-NEON-ADJ: el código tipado junto al motivo, para
  /// decidir la precarga de «Rechazar» por código y no por
  /// el texto visible.
  Map<int, String> _confirmCodigos = {};
  // 1.36 H-B3 (136-749): refresco en curso (spinner + bloqueo
  // de toques múltiples), hora de la última sincronización
  // buena y búsqueda/filtro de la bandeja.
  bool _refrescando = false;
  DateTime? _ultimaSync;
  // P-GES-56: la frescura distingue el desenlace de la
  // última bajada: 'completa' | 'parcial' | 'local' (no
  // bajó nada: se muestran los datos de este teléfono).
  String? _bajadaTipo;
  String _busqueda = '';
  String _filtro = 'todas';

  bool get _puedeAcceder =>
      widget.accesoPermitido ??
      (AuthService().isOwner ||
          PermisosEntrenador().canVenderSuplementos);

  bool _bloqueada(int id) =>
      _enCurso.contains(id) || _conOpPendiente.contains(id);

  @override
  void initState() {
    super.initState();
    if (_puedeAcceder) _cargar();
  }

  @override
  void dispose() {
    // 1.50 A8e-34: el aviso de vencimiento se cancela al
    // salir de la pantalla.
    _timerVencimiento?.cancel();
    super.dispose();
  }

  /// 1.50 A8e-34: (re)programa el aviso para el próximo
  /// vencimiento de la bandeja cargada. Al llegar, se
  /// re-juzga el corte de vencidas con la hora nueva y se
  /// vuelve a programar para el siguiente. La acción
  /// sigue revalidándose al tocar, como siempre.
  void _programarAvisoVencimiento() {
    _timerVencimiento?.cancel();
    _timerVencimiento = null;
    final b = _bandeja;
    if (b == null || !mounted) return;
    final d = hastaProximoVencimientoReservas(
      [...b.solicitadas, ...b.reservadas].map((v) => v.vence),
      ahoraHabana(),
    );
    if (d == null) return;
    _timerVencimiento = Timer(d, () {
      if (!mounted) return;
      setState(() {});
      _programarAvisoVencimiento();
    });
  }

  Future<void> _cargar() async {
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una lectura local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02).
    try {
      await _cargarDatos();
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      // (136-741) y se PINTA como error con reintento.
      if (mounted) setState(() => _errorCarga = mensajeErrorAmable(e));
    } finally {
      if (mounted && _cargando) {
        setState(() => _cargando = false);
      }
    }
  }

  Future<void> _cargarDatos() async {
    // 1.49 (A8e-27): token de generación — una carga vieja
    // que termina tarde no pisa la bandeja de la nueva.
    final gen = ++_genCarga;
    final reservas = await LocalDb.instance.allMirror('reservas');
    final clientes = await LocalDb.instance.allMirror('clientes');
    final suplementos = await LocalDb.instance.allMirror('suplementos');
    // 1.29 (Oleada 2, D-B2-02): lectura de DINERO
    // (pendingOpsLectura: pendiente + enviada + error),
    // no la del push. Con pendingOps, una acción de
    // reserva en estado 'enviada' (ya subida, aún sin
    // bajar el espejo) dejaba de bloquear su tarjeta y
    // el doble cobro/rechazo pasaba — la misma clase de
    // fuga que M3-A2 de la 1.28 cerró en Servicios.
    final ops = await LocalDb.instance.pendingOpsLectura();
    // VIT-IMPL-6: el desenlace RECHAZADO de los
    // confirmar_reserva ya resueltos (no salen en
    // pendingOpsLectura: no están pendientes).
    final opsConfirmar = await LocalDb.instance
        .opsDeTipo('confirmar_reserva', estados: ['rechazada']);
    if (!mounted || gen != _genCarga) return;
    setState(() {
      _bandeja = construirBandeja(reservas, clientes, suplementos,
          esDueno: AuthService().isOwner);
      _conOpPendiente = reservasConOpPendiente(ops);
      _erroresOp = erroresOpsReserva(ops);
      _confirmRechazada = confirmacionesRechazadas(opsConfirmar);
      _confirmCodigos = codigosConfirmacionRechazada(opsConfirmar);
      _errorCarga = null;
      _cargando = false;
    });
    // 1.50 A8e-34: cada carga reprograma el aviso al
    // próximo vencimiento de la bandeja nueva.
    _programarAvisoVencimiento();
  }

  Future<void> _refrescar({bool silencioso = false}) async {
    // 1.34 Campo 2 (P-7): el gesto dice la verdad y sigue
    // la regla de Jc. Fresco (≤10 min) → solo relectura
    // local. Viejo → alcance detallado y se anuncia el
    // desenlace (bajó / al día / sin conexión / no corrió
    // / parcial), como en Buscar y en Admin; antes se
    // tragaba el resultado booleano y callaba siempre.
    // 1.36 H-B3 (136-745/749): [silencioso] suprime el snack
    // del desenlace — tras encolar una acción, el snack que
    // manda es el de la acción, no el del refresco que la
    // sigue. Y el refresco se guarda contra toques múltiples
    // y pinta su spinner en la barra.
    if (_refrescando) return;
    if (mounted) setState(() => _refrescando = true);
    try {
      ResultadoScopeDetallado? r;
      var lanzo = false;
      try {
        r = await refrescoScopeIron('suplementos');
      } catch (_) {
        lanzo = true;
      }
      await _cargar();
      if (!mounted) return;
      // 1.50 A8e-21: r == null significa que NO bajó nada
      // (datos frescos ≤10 min) — antes ese caso fijaba la
      // hora de ahora y «completa», fingiendo una bajada
      // recién hecha. Sin bajada → rama 'local', con la hora
      // de la última bajada de verdad intacta.
      if (!lanzo && r != null && r.corrio && !r.error) {
        final fueParcial = r.parcial;
        setState(() {
          _ultimaSync = ahoraHabana();
          // P-GES-56: la frescura nombra el desenlace.
          _bajadaTipo = fueParcial ? 'parcial' : 'completa';
        });
      } else {
        // P-GES-56: sin bajada, la frescura lo dice — la
        // hora guardada es la de la última bajada de verdad,
        // no se finge una actualización de ahora.
        setState(() => _bajadaTipo = 'local');
      }
      if (silencioso) return;
      if (lanzo) {
        mostrarSnack(context,
            // 1.36 H-B1 (136-319): el fallo de refresco no
            // siempre es la conexión — mensaje neutro.
            'No se pudo actualizar: mostrando datos locales',
            significado: SignificadoChip.alerta);
      } else if (r == null) {
        mostrarSnack(context, 'Reservas al día, sin cambios',
            significado: SignificadoChip.exito);
      } else if (!r.corrio) {
        mostrarSnack(
            context,
            r.motivo == SyncMotivoNoCorrio.sinSesion
                ? 'Sin sesión: vuelve a iniciar sesión para sincronizar'
                : 'Ya hay una sincronización en curso',
            significado: SignificadoChip.alerta);
      } else if (r.error) {
        mostrarSnack(context,
            // 1.36 H-B1 (136-319): el fallo de refresco no
            // siempre es la conexión — mensaje neutro.
            'No se pudo actualizar: mostrando datos locales',
            significado: SignificadoChip.alerta);
      } else if (r.parcial) {
        mostrarSnack(context,
            'Actualización incompleta: ${r.fallidas} datos no llegaron; mostrando lo que hay',
            significado: SignificadoChip.alerta);
      } else if (r.bajados == 0) {
        mostrarSnack(context, 'Reservas al día, sin cambios',
            significado: SignificadoChip.exito);
      } else {
        mostrarSnack(context, 'Reservas actualizadas',
            significado: SignificadoChip.exito);
      }
    } finally {
      if (mounted) setState(() => _refrescando = false);
    }
  }

  /// 1.36 H-C2 (136-744): marca el id en curso al ABRIR
  /// la acción (antes del diálogo) — dos toques ya no
  /// apilan dos diálogos. Devuelve false si ya estaba
  /// bloqueada. La liberación va en el finally de cada
  /// acción (si se cancela) o la consume _encolar.
  bool _abrirAccionReserva(int id) {
    if (_bloqueada(id)) return false;
    setState(() => _enCurso.add(id));
    return true;
  }

  void _liberarAccionReserva(int id) {
    if (mounted && _enCurso.contains(id)) {
      setState(() => _enCurso.remove(id));
    }
  }

  Future<void> _encolar(String tipo, Map<String, dynamic> payload,
      String mensajeOk,
      {bool accionYaMarcada = false}) async {
    final rid = _entero(payload['reserva_id']);
    if (rid <= 0) return;
    // 136-744: con la marca de la acción abierta, _enCurso
    // contiene NUESTRO id: solo rebota lo ya encolado.
    if (_conOpPendiente.contains(rid)) return;
    if (_enCurso.contains(rid) && !accionYaMarcada) return;
    // Lote 2 Argón: revalidar contra el espejo ACTUAL y la cola
    // fresca. La tarjeta se renderizó antes del diálogo; mientras
    // estaba abierto, un sync puede haber cambiado el estado
    // (expirada, pagada, cancelada) o encolado otra op. Sin esto se
    // encolaba una acción sobre un estado incompatible.
    const estadosRequeridos = {
      'confirmar_reserva': {'solicitada'},
      'rechazar_reserva': {'solicitada'},
      'cancelar_reserva': {'reservada'},
      'cobrar_reserva': {'reservada'},
    };
    final requeridos = estadosRequeridos[tipo];
    // 1.50 A8e-20: las lecturas de revalidación van DENTRO
    // de un try — un fallo de BD ahí moría en silencio sin
    // encolar nada ni avisar (riesgo de dinero: confirmar o
    // cobrar sin rastro).
    try {
      if (requeridos != null) {
      // 1.49 (A8e-07): la revalidación lee SOLO la fila y
      // las ops de reserva — antes cargaba el espejo
      // entero de reservas y TODAS las ops pendientes por
      // cada acción.
      final filas =
          await LocalDb.instance.mirrorPorIds('reservas', [rid]);
      final estadoActual =
          filas.isEmpty ? null : '${filas.first['estado'] ?? ''}';
      // 1.29 (D-B2-02): la revalidación mira la misma
      // lectura que la carga (con 'enviada'), no la del
      // push: si no, la ventana entre subir y bajar el
      // espejo dejaba encolar la acción contradictoria.
      final opsFrescas = <Map<String, dynamic>>[
        for (final t in tiposOpReserva)
          ...await LocalDb.instance.opsDeTipo(t,
              estados: const ['pendiente', 'enviada', 'error']),
      ];
      final conOp = reservasConOpPendiente(opsFrescas).contains(rid);
      // (1.36 H-A2 136-743) el VENCIMIENTO también se revalida
      // aquí, tras los awaits y junto al estado: la solicitud o
      // el apartado pudieron vencer mientras el diálogo estaba
      // abierto, y encolar sobre una reserva vencida es un
      // rebote seguro del servidor.
      var vencida = false;
      if (filas.isNotEmpty &&
          (estadoActual == 'solicitada' ||
              estadoActual == 'reservada')) {
        final venceTxt = '${filas.first['expira_en'] ?? ''}';
        final vence =
            venceTxt.isEmpty ? null : DateTime.tryParse(venceTxt);
        // 1.39 (Argón M6-06): el vencimiento se compara
        // contra el INSTANTE real (ahoraUtcReal), no contra
        // el wall-clock habanero reconstruido: expira_en es
        // un instante y en un teléfono fuera de la zona de
        // La Habana la comparación vieja corría el
        // vencimiento por el offset. (La ficha ya comparaba
        // así sus reservas vivas.)
        vencida = vence != null && vence.isBefore(ahoraUtcReal());
      }
      if (vencida) {
        if (mounted) {
          mostrarSnack(context, 'La reserva venció mientras confirmabas. '
                  'Se actualizó la bandeja; el servidor ya la liberó.', significado: SignificadoChip.alerta);
          await _cargar();
        }
        return;
      }
      if (estadoActual == null ||
          !requeridos.contains(estadoActual) ||
          conOp) {
        if (mounted) {
          mostrarSnack(context, 'La reserva cambió mientras confirmabas. '
                  'Se actualizó la bandeja; revisa su estado actual.', significado: SignificadoChip.alerta);
          await _cargar();
        }
        return;
      }
      }
    } catch (e) {
      AppLog.error('reservas', 'revalidar_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context, 'No se pudo comprobar la reserva. '
                'No se guardó nada; inténtalo de nuevo.', significado: SignificadoChip.error);
      }
      return;
    }
    // Lote 3 (panel Luna P2): revalidar el bloqueo DESPUÉS de los
    // awaits. Dos llamados simultáneos pasaban juntos el chequeo
    // inicial; entre este punto y el setState no hay awaits, así
    // que el segundo chequeo es atómico.
    // 136-744: si la marca es la de NUESTRA acción abierta,
    // no rebota; lo encolado por otra vía sí.
    if (_conOpPendiente.contains(rid)) return;
    if (_enCurso.contains(rid) && !accionYaMarcada) return;
    // Bloqueo SINCRÓNICO, antes del primer await (panel).
    // 1.49 (A8e-28): con mounted comprobado — el setState
    // tras los awaits de la revalidación podía caer sobre
    // un State ya desmontado.
    if (!mounted) return;
    setState(() => _enCurso.add(rid));
    try {
      await LocalDb.instance.queueOp(
        opUuid: const Uuid().v4(),
        tipo: tipo,
        payload: payload,
      );
    } catch (_) {
      if (mounted) {
        setState(() => _enCurso.remove(rid));
        mostrarSnack(context, 'No se pudo guardar la acción. '
                'Inténtalo de nuevo.', significado: SignificadoChip.error);
      }
      return;
    }
    if (!mounted) return;
    // La op ya está persistida: la tarjeta queda bloqueada
    // desde ya, sin esperar a que la sincronización termine.
    setState(() {
      _enCurso.remove(rid);
      _conOpPendiente = {..._conOpPendiente, rid};
    });
    mostrarSnack(context, mensajeOk, significado: SignificadoChip.exito);
    // 1.39 (Argón M6-06): el empujón sale YA — el diálogo
    // de error de la tarjeta promete «la sincronización
    // la vuelve a subir» y el refresco por frescura podía
    // no tocar la red en absoluto.
    unawaited(SyncEngine.instance.push().then((_) {},
        onError: (_) {}));
    // 1.36 H-B3 (136-745): el refresco que sigue a encolar
    // va SILENCIOSO: su snack tapaba el que confirma la
    // acción que el usuario acaba de hacer.
    await _refrescar(silencioso: true);
  }

  /// 1.39 (Argón M6-06): el «Reintentar» de una tarjeta
  /// con la op en error: empuja de verdad y recarga.
  /// Antes era _refrescar() a secas, que con los datos
  /// «frescos» (≤10 min) devuelve null sin tocar la red:
  /// el reintento podía no subir nada.
  // 1.50 A8e-32: marca de reintento en curso (doble toque
  // no duplica el push) y fallo VISIBLE con registro —
  // antes el catch era mudo y sin guarda.
  bool _reintentandoSync = false;

  Future<void> _reintentarSync() async {
    if (_reintentandoSync) return;
    _reintentandoSync = true;
    try {
      await SyncEngine.instance.push();
    } catch (e) {
      AppLog.error('reservas', 'reintento_sync_fallo',
          d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo reintentar la sincronización.',
            significado: SignificadoChip.alerta);
      }
    } finally {
      _reintentandoSync = false;
    }
    if (mounted) await _cargar();
  }

  Future<void> _confirmar(ReservaVista r) async {
    // 1.36 H-C2 (136-744): la marca nace al abrir la acción.
    if (!_abrirAccionReserva(r.id)) return;
    try {
      // Yunque B (YB-SER-07): defensa en el propio flujo, como
      // _cobrar con el apartado vencido — una solicitud vencida
      // no se confirma aunque la tarjeta se hubiera pintado
      // antes del vencimiento.
      if (r.solicitudVencida(ahoraUtcReal())) {
        mostrarSnack(context,
            'Esta solicitud ya venció: el servidor la expira sola y no se puede confirmar.',
            significado: SignificadoChip.alerta);
        return;
      }
      // 1.36 H-C2 (136-747): el plazo del mensaje es el REAL
      // de la reserva (textoVenceEn sobre expiraEn), no las
      // «72 horas» literales.
      // 1.39 (Argón M6-06): contra el instante real, como
      // toda comparación de vencimiento de esta pantalla.
      final venceTxt = textoVenceEn(r.expiraEn, ahoraUtcReal());
      final ok = await DialogoApp.confirmar(
        context,
        titulo: 'Confirmar reserva',
        // 20×20 T3 · m116-01: precio unitario y total en
        // líneas propias — antes iban enterrados en un
        // párrafo corrido con la explicación del apartado.
        mensaje: '${r.clienteNombre} aparta:\n'
            '${r.cantidad} × ${r.suplementoNombre}\n'
            'Precio: ${fmtMonto(r.precioUnitario)} ${r.moneda} c/u\n'
            'Total: ${fmtMonto(r.totalFoto)} ${r.moneda}\n\n'
            '${venceTxt.isEmpty ? 'El apartado dura hasta que pague o venza' : 'El apartado ${venceTxt.toLowerCase()}'}: ese stock no se puede vender '
            'a nadie más hasta que pague o venza.',
        aceptar: 'Confirmar',
        icono: Icons.bookmark_added_rounded,
      );
      if (ok && mounted) {
        await _encolar('confirmar_reserva', {'reserva_id': r.id},
            'Confirmación de la reserva de ${r.clienteNombre} '
            '(${r.cantidad} × ${r.suplementoNombre}) guardada',
            accionYaMarcada: true);
      }
    } finally {
      _liberarAccionReserva(r.id);
    }
  }

  Future<void> _rechazar(ReservaVista r) async {
    // 1.36 H-C2 (136-744): marca al abrir la acción.
    if (!_abrirAccionReserva(r.id)) return;
    try {
      // 20×20 T5 · m116-03: Rechazar y Cancelar llevan
      // el MISMO guard de vencimiento que Confirmar y
      // Cobrar — accionar sobre una vencida encolaba
      // una op inútil contra una reserva que el
      // servidor ya expiró.
      if (r.estadoEfectivo(ahoraUtcReal()) == 'vencida') {
        mostrarSnack(context,
            'Esta reserva ya venció: el servidor la expira sola, no hay nada que rechazar.',
            significado: SignificadoChip.alerta);
        return;
      }
      // 1.29 (Oleada 4, barrido): el diálogo vive en un
      // StatefulWidget dueño de su controlador
      // (_DialogoRechazarReserva). Antes se creaba aquí y se
      // disponía tras resolver el showDialog, con la
      // animación de salida aún reconstruyendo el campo (el
      // defecto D-B1-08).
      final nota = await showDialog<String>(
        context: context,
        builder: (_) => _DialogoRechazarReserva(
          clienteNombre: r.clienteNombre,
          cantidad: r.cantidad,
          suplementoNombre: r.suplementoNombre,
          // VIT-IMPL-6: desde el aviso de confirmación sin
          // stock, el motivo sale precargado (editable).
          // VIT-NEON-ADJ: la decisión cuelga del CÓDIGO
          // tipado, no del texto visible del motivo.
          notaInicial: _confirmCodigos[r.id] == 'STOCK_INSUFICIENTE'
              ? 'Sin stock disponible'
              : null,
        ),
      );
      if (nota != null && mounted) {
        await _encolar(
            'rechazar_reserva',
            {'reserva_id': r.id, if (nota.isNotEmpty) 'nota': nota},
            'Rechazo de la reserva de ${r.clienteNombre} '
                '(${r.cantidad} × ${r.suplementoNombre}) encolado',
            accionYaMarcada: true);
      }
    } finally {
      _liberarAccionReserva(r.id);
    }
  }

  Future<void> _cancelar(ReservaVista r) async {
    // 1.36 H-C2 (136-744): marca al abrir la acción.
    if (!_abrirAccionReserva(r.id)) return;
    try {
      // 20×20 T5 · m116-03: el guard de vencimiento,
      // también al cancelar.
      if (r.estadoEfectivo(ahoraUtcReal()) == 'vencida') {
        mostrarSnack(context,
            'Esta reserva ya venció: el servidor la expira sola, no hay nada que cancelar.',
            significado: SignificadoChip.alerta);
        return;
      }
      final ok = await DialogoApp.confirmar(
        context,
        titulo: 'Cancelar reserva',
        mensaje: 'Se cancela la reserva de ${r.clienteNombre} '
            '(${r.cantidad} × ${r.suplementoNombre})'
            '${r.estado == 'reservada' ? ' y el apartado se libera' : ''}.',
        aceptar: 'Cancelar reserva',
        icono: Icons.bookmark_remove_rounded,
        peligro: true,
      );
      if (ok && mounted) {
        await _encolar('cancelar_reserva', {'reserva_id': r.id},
            'Cancelación de la reserva de ${r.clienteNombre} '
            '(${r.cantidad} × ${r.suplementoNombre}) guardada',
            accionYaMarcada: true);
      }
    } finally {
      _liberarAccionReserva(r.id);
    }
  }

  Future<void> _cobrar(ReservaVista r) async {
    // 1.36 H-C2 (136-744): marca al abrir la acción; el
    // cuerpo va en _cobrarInterno y el finally libera.
    if (!_abrirAccionReserva(r.id)) return;
    try {
      await _cobrarInterno(r);
    } finally {
      _liberarAccionReserva(r.id);
    }
  }

  Future<void> _cobrarInterno(ReservaVista r) async {
    // 1.29 (Oleada 2, D-B2-03): defensa en el propio
    // flujo — un apartado vencido no se cobra aunque la
    // tarjeta se hubiera pintado antes del vencimiento.
    if (r.apartadoVencido(ahoraUtcReal())) {
      mostrarSnack(context,
          'Este apartado ya venció: se libera solo y no se puede cobrar.',
          significado: SignificadoChip.alerta);
      return;
    }
    // Lote 2 Argón: respetar los métodos aceptados del gimnasio
    // (antes ofrecía efectivo/transferencia fijos aunque el ajuste
    // H1 dijera otra cosa; mismo helper que pagoDialogo).
    // 1.50 A8e-20: la lectura de ajustes del cobro también
    // va protegida — su fallo era un toque mudo.
    Map<String, dynamic> aj;
    try {
      aj = await LocalDb.instance.getAjustes();
    } catch (e) {
      AppLog.error('reservas', 'cobrar_ajustes_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context, 'No se pudieron leer los ajustes. '
                'No se cobró nada; inténtalo de nuevo.', significado: SignificadoChip.error);
      }
      return;
    }
    if (!mounted) return;
    final metodos = metodosAceptadosEfectivos(aj['metodos_aceptados']);
    // 1.36 H-B1 (136-322): sin NINGÚN método aceptado no
    // se abre el cobro (el segmento nacería vacío y el
    // método por defecto sería falso).
    if (!metodos.efectivo && !metodos.transferencia) {
      mostrarSnack(context,
          'No hay métodos de pago aceptados en los ajustes: '
          'no se puede cobrar la reserva.',
          significado: SignificadoChip.error);
      return;
    }
    // P-GES-56: SIN método preseleccionado — el cobro de una
    // reserva se paga al recoger y el método lo elige quien
    // cobra, en el acto; el botón final nombra método y total.
    // F2B-06: con UN solo método aceptado no hay elección que
    // pedir: queda elegido y se dice en texto, sin un selector
    // de un segmento ocupando la fila.
    String? metodo =
        (metodos.efectivo ^ metodos.transferencia)
            ? (metodos.efectivo ? 'efectivo' : 'transferencia')
            : null;
    final dif = r.diferenciaTotal;
    final avisoMoneda = avisoMonedaReserva(r);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setStateDlg) => DialogoApp(
          titulo: 'Cobrar reserva',
          iconoTitulo: Icons.payments_rounded,
          contenido: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${r.clienteNombre} · ${r.cantidad} × '
                  '${r.suplementoNombre}'),
              const SizedBox(height: 8),
              Text('Total a cobrar: ${fmtMonto(r.totalFoto)} ${r.moneda}',
                  style: AppTexto.titulo),
              Text('Precio al reservar: '
                  '${fmtMonto(r.precioUnitario)} ${r.moneda}'),
              if (avisoMoneda != null)
                Text(
                  avisoMoneda,
                  // 1.36 H-B3 (136-748): un aviso informativo
                  // de precio va con token de ALERTA, no con el
                  // color de error del esquema.
                  style: TextStyle(
                      color: AppColores.alertaTexto(ctx)),
                ),
              if (dif != null && dif != 0)
                Text(
                  'Precio hoy: ${fmtMonto(r.precioVigente)} ${r.moneda} — '
                  '${dif > 0 ? '+' : ''}${fmtMonto(dif)} ${r.moneda} de '
                  'diferencia. Se cobra el de la reserva.',
                  style: TextStyle(
                      color: AppColores.alertaTexto(ctx)),
                ),
              const SizedBox(height: 12),
              if (metodos.efectivo ^ metodos.transferencia)
                Text(
                    'Método: ${metodo == 'efectivo' ? 'Efectivo' : 'Transferencia'} '
                    '(el único aceptado)',
                    style: AppTexto.cuerpo)
              else
              SegmentedButton<String>(
                segments: [
                  if (metodos.efectivo)
                    const ButtonSegment(
                        value: 'efectivo',
                        label: Text('Efectivo'),
                        icon: Icon(Icons.money_rounded)),
                  if (metodos.transferencia)
                    const ButtonSegment(
                        value: 'transferencia',
                        label: Text('Transferencia'),
                        icon: Icon(Icons.account_balance_rounded)),
                ],
                emptySelectionAllowed: true,
                selected: metodo == null ? <String>{} : {metodo!},
                // P-GES-56: la selección puede quedar vacía
                // (es el estado inicial): el botón de cobrar
                // se habilita solo con método elegido.
                onSelectionChanged: (s) {
                  setStateDlg(
                      () => metodo = s.isEmpty ? null : s.first);
                },
              ),
            ],
          ),
          acciones: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: metodo == null
                  ? null
                  : () => Navigator.pop(ctx, true),
              // P-GES-56: el botón nombra método y total.
              child: Text(metodo == null
                  ? 'Elige el método'
                  : 'Cobrar ${fmtMonto(r.totalFoto)} ${r.moneda} '
                      'en ${metodo == 'efectivo' ? 'efectivo' : 'transferencia'}'),
            ),
          ],
        ),
      ),
    );
    if (ok == true && mounted && metodo != null) {
      await _encolar(
          'cobrar_reserva',
          {'reserva_id': r.id, 'metodo': metodo},
          // P-GES-56: el acuse recapitula método y total.
          'Cobro encolado: ${fmtMonto(r.totalFoto)} ${r.moneda} '
              'en ${metodo == 'efectivo' ? 'efectivo' : 'transferencia'} '
              '— reserva de ${r.clienteNombre} '
              '(${r.cantidad} × ${r.suplementoNombre}); se sincroniza ahora',
          accionYaMarcada: true);
    }
  }

  /// 1.49 (A8e-15): la tarjeta de reserva se construye en
  /// UN sitio — las cuatro secciones la copiaban con los
  /// mismos 10 argumentos. El motivo de confirmación
  /// rechazada se pasa siempre: la tarjeta solo lo pinta
  /// para solicitadas, así que reservadas/historial quedan
  /// como estaban.
  Widget _tarjetaReserva(ReservaVista r) {
    return TarjetaReserva(
      // 1.36 H-B3 (136-749): clave estable por reserva —
      // la lista ya no salta al reconstruirse.
      key: ValueKey('reserva-${r.id}'),
      reserva: r,
      bloqueada: _bloqueada(r.id),
      errorSync: _erroresOp[r.id],
      motivoConfirmRechazada: _confirmRechazada[r.id],
      onReintentar: () => _reintentarSync(),
      onConfirmar: () => _confirmar(r),
      onRechazar: () => _rechazar(r),
      onCancelar: () => _cancelar(r),
      onCobrar: () => _cobrar(r),
    );
  }

  @override
  Widget build(BuildContext context) {
    // La puerta de acceso vive TAMBIÉN en la pantalla (panel
    // Gestión 2026-10-21): el botón de Suplementos no es la
    // única ruta posible hasta aquí.
    if (!_puedeAcceder) {
      return Scaffold(
        appBar: appBarIron( 'Reservas'),
        // 1.36 H-B3 (136-748): el acceso denegado es un
        // EstadoVacio de la casa, no un texto centrado crudo.
        body: const EstadoVacio(
          icono: Icons.lock_rounded,
          titulo: 'No tienes permiso para ver las reservas',
          subtitulo:
              'Pídele al dueño que te active «Vender suplementos».',
        ),
      );
    }
    final b = _bandeja;
    // 1.36 H-B3 (136-749): búsqueda + filtro de estado y las
    // solicitadas vencidas separadas arriba con su conteo.
    // 1.39 (Argón M6-06): la partición por vencimiento va
    // contra el instante real (ahoraUtcReal), no contra el
    // wall-clock habanero.
    final ahoraB = ahoraUtcReal();
    // A8e-05: filtrado+partición memoizados (ver campos).
    final claveListas = (
      identityHashCode(b),
      _busqueda,
      ahoraB.millisecondsSinceEpoch ~/ 60000,
    );
    if (_memoListas == null || _memoListasClave != claveListas) {
      bool coincideBusqueda(ReservaVista r) {
        final q = _busqueda.trim().toLowerCase();
        if (q.isEmpty) return true;
        return r.clienteNombre.toLowerCase().contains(q) ||
            r.suplementoNombre.toLowerCase().contains(q);
      }

      final partidas = b == null
          ? (vencidas: <ReservaVista>[], vigentes: <ReservaVista>[])
          : partirSolicitadasVencidas(
              b.solicitadas.where(coincideBusqueda).toList(), ahoraB);
      _memoListas = (
        vencidas: partidas.vencidas,
        solicitadas: partidas.vigentes,
        reservadas: b == null
            ? <ReservaVista>[]
            : b.reservadas.where(coincideBusqueda).toList(),
        historial: b == null
            ? <ReservaVista>[]
            : b.historial.where(coincideBusqueda).toList(),
      );
      _memoListasClave = claveListas;
    }
    final vencidasF = _memoListas!.vencidas;
    final solicitadasF = _memoListas!.solicitadas;
    final reservadasF = _memoListas!.reservadas;
    final historialF = _memoListas!.historial;
    final verSolicitadas = _filtro == 'todas' || _filtro == 'solicitadas';
    final verReservadas = _filtro == 'todas' || _filtro == 'reservadas';
    final verHistorial = _filtro == 'todas' || _filtro == 'historial';
    final nadaVisible = b != null &&
        !(verSolicitadas &&
                (vencidasF.isNotEmpty || solicitadasF.isNotEmpty)) &&
        !(verReservadas && reservadasF.isNotEmpty) &&
        !(verHistorial && historialF.isNotEmpty);
    _hijos = _hijosBandeja(
      vencidasF: vencidasF,
      solicitadasF: solicitadasF,
      reservadasF: reservadasF,
      historialF: historialF,
      verSolicitadas: verSolicitadas,
      verReservadas: verReservadas,
      verHistorial: verHistorial,
      nadaVisible: nadaVisible,
    );
    return Scaffold(
      appBar: appBarIron(
        'Reservas',
        acciones: [
          // 1.36 H-B3 (136-749): durante el refresco el botón
          // muestra el spinner y se deshabilita (antes no
          // había feedback ni bloqueo de toques).
          IconButton(
            icon: _refrescando
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
            tooltip: 'Sincronizar',
            onPressed: _refrescando ? null : () => _refrescar(),
          ),
        ],
      ),
      body: _cargando
          ? const EstadoCargando(texto: 'Cargando reservas…')
          : _errorCarga != null &&
                  (b == null ||
                      (b.solicitadas.isEmpty &&
                          b.reservadas.isEmpty &&
                          b.historial.isEmpty))
              // (136-741) un fallo de lectura NO es una bandeja
              // vacía: EstadoError con «Reintentar».
              ? EstadoError(
                  titulo: 'No se pudieron cargar las reservas',
                  detalle: _errorCarga,
                  onReintentar: () {
                    setState(() {
                      _errorCarga = null;
                      _cargando = true;
                    });
                    _cargar();
                  },
                )
              : b == null ||
                  (b.solicitadas.isEmpty &&
                      b.reservadas.isEmpty &&
                      b.historial.isEmpty)
              // 1.34 Campo 2 (P-7): el vacío también oye el
              // gesto — va dentro de una lista desplazable
              // bajo el RefrescoIron (antes el EstadoVacio
              // pelado se tragaba el tirar-para-actualizar).
              ? RefrescoIron(
                  onRefresh: _refrescar,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      // 1.36 H-B3 (136-748): el vacío se centra
                      // con un margen PROPORCIONAL a la pantalla,
                      // no con un SizedBox fijo de 120 que lo
                      // empujaba fuera del área cómoda.
                      SizedBox(
                          height:
                              MediaQuery.sizeOf(context).height * 0.16),
                      EstadoVacio(
                        icono: Icons.event_available_rounded,
                        titulo: 'Todavía no hay reservas.',
                        subtitulo:
                            'Cuando un cliente reserve un suplemento '
                            'desde su app, aparece aquí.',
                        textoAccion: 'Actualizar',
                        onAccion: _refrescar,
                      ),
                    ],
                  ),
                )
              : RefrescoIron(
                  onRefresh: _refrescar,
                  child: ListView.builder(
                    padding: const EdgeInsets.all(AppEspacio.md),
                    itemCount: _hijos.length,
                    itemBuilder: (_, i) => _hijos[i],
                  ),
                ),
    );
  }


  /// 1.49 (A8e-01): los hijos de la bandeja se arman en un
  /// método y la lista es ListView.builder — antes un
  /// ListView(children:) construía el árbol entero de
  /// tarjetas en cada build.
  List<Widget> _hijosBandeja({
    required List<ReservaVista> vencidasF,
    required List<ReservaVista> solicitadasF,
    required List<ReservaVista> reservadasF,
    required List<ReservaVista> historialF,
    required bool verSolicitadas,
    required bool verReservadas,
    required bool verHistorial,
    required bool nadaVisible,
  }) {
    return [
    // P-GES-56: con datos en pantalla, un
    // fallo de recarga se pinta SOBRE la
    // lista (no la sustituye ni se esconde):
    // la bandeja sigue usable y el error
    // tiene su reintento.
    if (_errorCarga != null)
      Padding(
        padding: const EdgeInsets.only(
            bottom: AppEspacio.sm),
        child: Row(
          children: [
            Expanded(
                child: ErrorInline(_errorCarga!)),
            TextButton(
              onPressed: () {
                setState(() => _errorCarga = null);
                _cargar();
              },
              child: const Text('Reintentar'),
            ),
          ],
        ),
      ),
    // 1.36 H-B3 (136-749): buscador, chips de
    // estado y hora de última sincronización
    // sobre la bandeja.
    TextField(
      decoration: const InputDecoration(
        hintText: 'Buscar por cliente o suplemento',
        prefixIcon: Icon(Icons.search_rounded),
        border: OutlineInputBorder(),
        isDense: true,
      ),
      onChanged: (v) =>
          setState(() => _busqueda = v),
    ),
    const SizedBox(height: AppEspacio.sm),
    SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final (valor, etiqueta) in const [
            ('todas', 'Todas'),
            ('solicitadas', 'Solicitadas'),
            ('reservadas', 'Reservadas'),
            ('historial', 'Historial'),
          ]) ...[
            FilterChip(
              label: Text(etiqueta),
              selected: _filtro == valor,
              onSelected: (_) =>
                  setState(() => _filtro = valor),
            ),
            const SizedBox(width: AppEspacio.xs),
          ],
        ],
      ),
    ),
    if (_bajadaTipo == 'local')
      Padding(
        padding:
            const EdgeInsets.only(top: AppEspacio.xs),
        child: Text(
          // P-GES-56: sin bajada no hay hora
          // que presumir: se dice que lo que
          // se ve es lo local.
          'Sin bajada nueva: mostrando los datos '
          'de este teléfono'
          '${_ultimaSync != null ? ' (última bajada: ${fmtFechaDeInstanteServidor(_ultimaSync!.toIso8601String())})' : ''}',
          style: AppTexto.secundario,
        ),
      )
    else if (_ultimaSync != null)
      Padding(
        padding:
            const EdgeInsets.only(top: AppEspacio.xs),
        child: Text(
          // P-GES-56: frescura con desenlace
          // y DÍA, no solo la hora.
          '${_bajadaTipo == 'parcial' ? 'Actualización incompleta' : 'Actualizado'} '
          'el ${fmtFechaDeInstanteServidor(_ultimaSync!.toIso8601String())} a las '
          '${_ultimaSync!.hour.toString().padLeft(2, '0')}:'
          '${_ultimaSync!.minute.toString().padLeft(2, '0')}',
          style: AppTexto.secundario,
        ),
      ),
    if (nadaVisible)
      const EstadoVacio(
        sinMarco: true,
        icono: Icons.search_off_rounded,
        titulo: 'Sin resultados',
        subtitulo:
            'Prueba con otra búsqueda o filtro.',
      ),
    if (verSolicitadas && vencidasF.isNotEmpty) ...[
      _tituloSeccion('Vencidas', vencidasF.length),
      for (final r in vencidasF)
        _tarjetaReserva(r),
    ],
    if (verSolicitadas && solicitadasF.isNotEmpty) ...[
      _tituloSeccion(
          'Solicitadas', solicitadasF.length),
      for (final r in solicitadasF)
        _tarjetaReserva(r),
    ],
    if (verReservadas && reservadasF.isNotEmpty) ...[
      _tituloSeccion('Reservadas', reservadasF.length),
      for (final r in reservadasF)
        _tarjetaReserva(r),
    ],
    if (verHistorial && historialF.isNotEmpty) ...[
      // 1.36 H-B3 (136-748): el historial se
      // rotula con su tope real (30).
      _tituloSeccion(
          'Historial · últimas 30', historialF.length),
      for (final r in historialF)
        _tarjetaReserva(r),
    ],
    ];
  }

  Widget _tituloSeccion(String titulo, int n) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
      child: Text('$titulo ($n)',
          style: AppTexto.titulo),
    );
  }

}

/// R3 (estéticas 1.19): miniatura con la misma resolución que
/// la foto del catálogo (local → caché → descarga si [descargar];
/// el cliente no descarga, igual que ClienteAvatarThumb). Sin
/// foto, icono neutro en vez de un hueco vacío.
class _MiniFotoReserva extends StatefulWidget {
  final String? fotoLocal;
  final String? fotoStorage;
  final bool descargar;
  const _MiniFotoReserva({
    required this.fotoLocal,
    required this.fotoStorage,
    required this.descargar,
  });

  @override
  State<_MiniFotoReserva> createState() => _MiniFotoReservaState();
}

class _MiniFotoReservaState extends State<_MiniFotoReserva> {
  late Future<File?> _futura;

  @override
  void initState() {
    super.initState();
    _futura = _resolver();
  }

  @override
  void didUpdateWidget(_MiniFotoReserva old) {
    super.didUpdateWidget(old);
    if (old.fotoLocal != widget.fotoLocal ||
        old.fotoStorage != widget.fotoStorage) {
      _futura = _resolver();
    }
  }

  Future<File?> _resolver() async {
    final local = widget.fotoLocal;
    // 1.50 A8e-02: existencia ASÍNCRONA — el chequeo
    // síncrono bloqueaba un frame del hilo de UI por foto.
    if (local != null && local.isNotEmpty && await File(local).exists()) {
      return File(local);
    }
    final storage = widget.fotoStorage;
    if (storage == null || storage.isEmpty) return null;
    final enCache = await FotoCache.instance.enCache(storage);
    if (enCache != null) return enCache;
    if (!widget.descargar) return null;
    return FotoCache.instance.obtener(storage);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<File?>(
      future: _futura,
      builder: (ctx, snap) {
        // 1.36 H-B3 (136-748): el ERROR de foto tiene su
        // propio placeholder — no cae en el mismo que
        // «sin foto» (eran indistinguibles).
        if (snap.hasError) return const _ErrorFotoReserva();
        // 20×20 T4 · S09 m120a-01: en espera NO se pinta
        // el dato anterior — el FutureBuilder conserva el
        // data del futuro viejo mientras el nuevo resuelve
        // y una tarjeta RECICLADA enseñaba la foto de la
        // reserva anterior. Solo el futuro completado
        // pinta su foto; en espera, el placeholder neutro.
        final f =
            snap.connectionState == ConnectionState.done ? snap.data : null;
        if (f != null) {
          // 1.34 Campo 2 (P-1): hueco de 48 dp — decodificar
          // acotado al ancho físico, no la foto entera.
          return Image.file(
            f,
            fit: BoxFit.cover,
            cacheWidth:
                (48 * MediaQuery.devicePixelRatioOf(ctx)).round(),
            // 1.49 (A8e-03): el hueco es cuadrado (48×48) —
            // también se acota el alto de decodificación.
            cacheHeight:
                (48 * MediaQuery.devicePixelRatioOf(ctx)).round(),
            // 1.36 H-B3 (136-749): la foto entra con fundido,
            // no de golpe sobre el placeholder.
            frameBuilder: (_, child, frame, __) => AnimatedOpacity(
              opacity: frame == null ? 0 : 1,
              duration: AppMovimiento.corta,
              child: child,
            ),
            errorBuilder: (_, __, ___) => const _ErrorFotoReserva(),
          );
        }
        return const _SinFotoReserva();
      },
    );
  }
}

/// 1.36 H-B3 (136-748): placeholder de ERROR de foto de
/// reserva — icono de imagen rota con color de error, para
/// no confundirlo con «este suplemento no tiene foto».
class _ErrorFotoReserva extends StatelessWidget {
  const _ErrorFotoReserva();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColores.superficieHundida(context),
      alignment: Alignment.center,
      child: Icon(Icons.broken_image_rounded,
          size: 20, color: AppColores.errorTexto(context)),
    );
  }
}

/// 1.29 (Oleada 4, barrido de diálogos): «Rechazar reserva»
/// como StatefulWidget DUEÑO de su controlador, dispuesto
/// en dispose() — el patrón de la casa. Devuelve el motivo
/// tecleado (recortado) al confirmar; null al cancelar.
class _DialogoRechazarReserva extends StatefulWidget {
  const _DialogoRechazarReserva({
    required this.clienteNombre,
    required this.cantidad,
    required this.suplementoNombre,
    this.notaInicial,
  });

  final String clienteNombre;
  final int cantidad;
  final String suplementoNombre;

  /// VIT-IMPL-6: motivo precargado (editable) cuando el
  /// rechazo nace del aviso de confirmación sin stock.
  final String? notaInicial;

  @override
  State<_DialogoRechazarReserva> createState() =>
      _DialogoRechazarReservaState();
}

class _DialogoRechazarReservaState
    extends State<_DialogoRechazarReserva> {
  late final _ctrl =
      TextEditingController(text: widget.notaInicial ?? '');
  late bool _hayMotivo = (widget.notaInicial ?? '').trim().isNotEmpty;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: 'Rechazar reserva',
      iconoTitulo: Icons.bookmark_remove_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${widget.clienteNombre} · ${widget.cantidad} × '
              '${widget.suplementoNombre}'),
          const SizedBox(height: 12),
          TextField(
            controller: _ctrl,
            decoration: const InputDecoration(
              // 1.39 (Argón M6-09): el motivo es
              // OBLIGATORIO, como en Plus y en adelantos —
              // el rótulo decía «opcional» y el llamador
              // solo enviaba la nota si venía escrita: el
              // cliente se quedaba sin explicación.
              labelText: 'Motivo (lo ve el cliente)',
              border: OutlineInputBorder(),
            ),
            maxLength: 200,
            onChanged: (v) {
              final hay = v.trim().isNotEmpty;
              if (hay != _hayMotivo) {
                setState(() => _hayMotivo = hay);
              }
            },
          ),
        ],
      ),
      acciones: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _hayMotivo
              ? () => Navigator.pop(context, _ctrl.text.trim())
              : null,
          child: const Text('Rechazar'),
        ),
      ],
    );
  }
}

class _SinFotoReserva extends StatelessWidget {
  const _SinFotoReserva();

  @override
  Widget build(BuildContext context) {
    // 1.35 (UI-14): el placeholder compartido, rellenando
    // el hueco de 48 dp (antes un gris propio con alfa).
    return const PlaceholderSuplemento(
        alto: null, tamanoIcono: 20);
  }
}

/// V27/V19: avatar del cliente de la tarjeta con el componente
/// común. Resuelve la foto como _MiniFotoReserva (local → caché,
/// SIN descargar: el cliente no descarga) y, sin foto, muestra
/// las iniciales del sistema.
class _AvatarReservaCliente extends StatefulWidget {
  final String nombre;
  final String? fotoLocal;
  final String? fotoStorage;
  const _AvatarReservaCliente({
    required this.nombre,
    required this.fotoLocal,
    required this.fotoStorage,
  });

  @override
  State<_AvatarReservaCliente> createState() =>
      _AvatarReservaClienteState();
}

class _AvatarReservaClienteState extends State<_AvatarReservaCliente> {
  late Future<File?> _futura;

  @override
  void initState() {
    super.initState();
    _futura = _resolver();
  }

  @override
  void didUpdateWidget(_AvatarReservaCliente old) {
    super.didUpdateWidget(old);
    if (old.fotoLocal != widget.fotoLocal ||
        old.fotoStorage != widget.fotoStorage) {
      _futura = _resolver();
    }
  }

  Future<File?> _resolver() async {
    final local = widget.fotoLocal;
    // 1.50 A8e-02: existencia ASÍNCRONA — el chequeo
    // síncrono bloqueaba un frame del hilo de UI por foto.
    if (local != null && local.isNotEmpty && await File(local).exists()) {
      return File(local);
    }
    final storage = widget.fotoStorage;
    if (storage == null || storage.isEmpty) return null;
    return FotoCache.instance.enCache(storage);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<File?>(
      future: _futura,
      // 1.36 H-B3 (136-749): el avatar cruza con fundido
      // entre iniciales y foto (clave por ruta resuelta).
      builder: (ctx, snap) => AnimatedSwitcher(
        duration: AppMovimiento.corta,
        child: AvatarCliente(
          key: ValueKey(snap.data?.path ?? 'sin-foto'),
          nombre: widget.nombre,
          foto: snap.data,
          tamano: TamanoAvatar.s,
        ),
      ),
    );
  }
}

/// Tarjeta de una reserva. Widget sin estado y sin dependencias
/// de BD/sync (testeable directo): la pantalla le pasa si está
/// [bloqueada] (op encolada o encolándose) y los callbacks; con
/// bloqueo muestra el chip y NINGÚN botón de acción.
class TarjetaReserva extends StatelessWidget {
  final ReservaVista reserva;
  final bool bloqueada;

  /// 1.36 H-B3 (136-746): detalle si la op encolada de esta
  /// reserva está en ERROR (null si no): la tarjeta muestra
  /// el chip de error con salida, no «sincronizando».
  final String? errorSync;

  /// VIT-IMPL-6: motivo si la última op confirmar_reserva
  /// de esta solicitada volvió RECHAZADA del servidor
  /// (null si no): la tarjeta lo muestra sobre las
  /// acciones en vez de volver en silencio a la normalidad.
  final String? motivoConfirmRechazada;
  final VoidCallback? onReintentar;
  final VoidCallback onConfirmar;
  final VoidCallback onRechazar;
  final VoidCallback onCancelar;
  final VoidCallback onCobrar;

  const TarjetaReserva({
    super.key,
    required this.reserva,
    required this.bloqueada,
    this.errorSync,
    this.motivoConfirmRechazada,
    this.onReintentar,
    required this.onConfirmar,
    required this.onRechazar,
    required this.onCancelar,
    required this.onCobrar,
  });

  /// F3B-11 (1.48): el bloque-ancla de fecha — día grande
  /// y, debajo, mes y día de semana. Manda sobre la línea
  /// «Pedida el…» del cuerpo: es la fecha que se lee
  /// primero al barrer la bandeja.
  Widget _bloqueAnclaFecha(BuildContext context, DateTime fecha) {
    return Container(
      width: 58,
      padding: const EdgeInsets.symmetric(
          vertical: AppEspacio.sm, horizontal: AppEspacio.xs),
      decoration: BoxDecoration(
        color: AppColores.naranja.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadio.md),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${fecha.day}',
            style: AppTexto.titulo.copyWith(
                color: AppColores.textoNaranja(context),
                fontFeatures: const [FontFeature.tabularFigures()]),
          ),
          Text(
            nombreMesCortoReserva(fecha),
            style: AppTexto.metadato.copyWith(
                color: AppColores.textoNaranja(context),
                fontWeight: FontWeight.bold),
          ),
          Text(
            nombreDiaSemanaReserva(fecha),
            style: AppTexto.minuscula,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  /// F3B-11 (1.48): la hoja de detalle de la reserva —
  /// los mismos campos y las mismas acciones de la
  /// tarjeta, sin salir de la bandeja.
  Future<void> _abrirDetalle(BuildContext context) async {
    final r = reserva;
    final ahora = ahoraUtcReal();
    final solicitada = r.estado == 'solicitada';
    final reservada = r.estado == 'reservada';
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppEspacio.lg, 0,
              AppEspacio.lg, AppEspacio.lg),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(r.clienteNombre, style: AppTexto.subtitulo),
                const SizedBox(height: AppEspacio.sm),
                _filaDetalle('Producto',
                    '${r.cantidad} × ${r.suplementoNombre}'),
                _filaDetalle('Total',
                    '${fmtMonto(r.totalFoto)} ${r.moneda}'),
                if (r.cantidad > 1)
                  _filaDetalle('Precio al reservar',
                      '${fmtMonto(r.precioUnitario)} ${r.moneda} c/u'),
                if (r.creadaTs.isNotEmpty)
                  _filaDetalle(
                      'Pedida el', fmtFecha(r.creadaTs)),
                if ((solicitada || reservada) && r.expiraEn != null)
                  _filaDetalle('Vence',
                      '${textoVenceEn(r.expiraEn, ahora)} · '
                      '${fmtFechaDeInstanteServidor(r.expiraEn)}'),
                _filaDetalle('Estado',
                    etiquetaEstadoReserva(r.estadoEfectivo(ahora))),
                if (r.notaResolucion != null &&
                    r.notaResolucion!.isNotEmpty)
                  _filaDetalle('Nota', r.notaResolucion!),
                if (bloqueada)
                  const Padding(
                    padding: EdgeInsets.only(top: AppEspacio.sm),
                    child: ChipEstado.semantico(
                      texto: 'Acción guardada — sincronizando',
                      significado: SignificadoChip.info,
                      icono: Icons.hourglass_top_rounded,
                    ),
                  ),
                const SizedBox(height: AppEspacio.md),
                if (solicitada &&
                    !bloqueada &&
                    !r.solicitudVencida(ahora))
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          onRechazar();
                        },
                        icon: const Icon(Icons.close_rounded,
                            size: 18),
                        label: const Text('Rechazar'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        onPressed: r.suplementoEnEspejo
                            ? () {
                                Navigator.of(ctx).pop();
                                onConfirmar();
                              }
                            : null,
                        icon: const Icon(Icons.check_rounded,
                            size: 18),
                        label: const Text('Confirmar'),
                      ),
                    ],
                  ),
                if (reservada &&
                    !bloqueada &&
                    !r.apartadoVencido(ahora))
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          onCancelar();
                        },
                        icon: const Icon(Icons.undo_rounded,
                            size: 18),
                        label: const Text('Cancelar'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        onPressed: r.suplementoEnEspejo
                            ? () {
                                Navigator.of(ctx).pop();
                                onCobrar();
                              }
                            : null,
                        icon: const Icon(Icons.payments_rounded,
                            size: 18),
                        label: const Text('Cobrar'),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _filaDetalle(String concepto, String valor) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
              child: Text(concepto, style: AppTexto.secundario)),
          Flexible(
            child: Text(valor,
                style: AppTexto.cuerpo.copyWith(
                    fontFeatures: const [
                      FontFeature.tabularFigures()
                    ]),
                textAlign: TextAlign.end),
          ),
        ],
      ),
    );
  }

  Future<void> _verDetalleError(BuildContext context) async {
    await showDialog<void>(
      context: context,
      // 1.36 (cierre de Aplica-136): migrado a DialogoApp — la
      // compuerta 136-264 (test compuertas_136) prohíbe
      // AlertDialog nuevos fuera de la primitiva y este diálogo
      // nació crudo en H-B3 (136-745..749).
      builder: (ctx) => DialogoApp(
        titulo: 'Error al sincronizar',
        contenido: Text(
          'La acción quedó guardada en este teléfono, pero la '
          'sincronización la devolvió con error:\n\n$errorSync\n\n'
          'Al reintentar, la sincronización la vuelve a subir.',
        ),
        acciones: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cerrar'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              onReintentar?.call();
            },
            child: const Text('Reintentar'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = reserva;
    final solicitada = r.estado == 'solicitada';
    final reservada = r.estado == 'reservada';
    // 1.39 (Argón M6-06): instante real para los
    // vencimientos que la tarjeta juzga (vencida / vence
    // pronto), como el resto de la pantalla.
    final ahora = ahoraUtcReal();
    // F3B-11: el bloque-ancla de fecha a la izquierda; sin
    // fecha parseable, la tarjeta conserva su ancho pleno.
    final ancla = fechaAnclaReserva(r);
    return Tarjeta(
      // F3B-11: tocar el cuerpo abre la hoja de detalle
      // (los botones de acción conservan su propio toque).
      onTap: () => _abrirDetalle(context),
      padding: const EdgeInsets.all(AppEspacio.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (ancla != null) ...[
            _bloqueAnclaFecha(context, ancla),
            const SizedBox(width: AppEspacio.md),
          ],
          Expanded(
            child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  // V27/V19: avatar del cliente con el componente
                  // común (foto resuelta sin descargar, o iniciales).
                  _AvatarReservaCliente(
                    nombre: r.clienteNombre,
                    fotoLocal: r.fotoClienteLocal,
                    fotoStorage: r.fotoClienteStorage,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(r.clienteNombre,
                        // 1.36 H-B3 (136-748): nombre acotado a
                        // 2 líneas con ellipsis.
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTexto.subtitulo
                            .copyWith(fontWeight: FontWeight.bold)),
                  ),
                  // V27: chip de estado del sistema V6 (el significado
                  // conserva el reparto de colorEstadoReserva).
                  // P-GES-56: el chip consume el estado EFECTIVO
                  // (vencida manda), no el crudo del espejo.
                  // F3B-11 (1.48): el distintivo solo nace si
                  // el estado no es el por defecto («solicitada»).
                  if (muestraDistintivoEstadoReserva(
                      r.estadoEfectivo(ahora)))
                    ChipEstado.semantico(
                      texto:
                          etiquetaEstadoReserva(r.estadoEfectivo(ahora)),
                      significado: significadoEstadoReserva(
                          r.estadoEfectivo(ahora)),
                    ),
                ],
              ),
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // R3: miniatura del suplemento reservado.
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(AppRadio.sm),
                        border:
                            Border.all(color: AppColores.borde(context)),
                      ),
                      child: ClipRRect(
                        // 1.36 H-B3 (136-748): radio del token,
                        // como el borde que lo envuelve.
                        borderRadius: BorderRadius.circular(AppRadio.sm),
                        child: _MiniFotoReserva(
                          fotoLocal: r.fotoSuplementoLocal,
                          fotoStorage: r.fotoSuplementoStorage,
                          descargar: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${r.cantidad} × ${r.suplementoNombre}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: AppTexto.cuerpo),
                          // F2B-06: el total manda (peso de cifra);
                          // el «c/u» solo cuando aporta (cantidad > 1);
                          // y la fecha de creación (FIFO) se pinta.
                          Text(
                              'Total: ${fmtMonto(r.totalFoto)} ${r.moneda}',
                              style: AppTexto.subtitulo.copyWith(
                                  fontWeight: FontWeight.bold,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures()
                                  ])),
                          if (r.cantidad > 1)
                            Text(
                                '${fmtMonto(r.precioUnitario)} ${r.moneda} c/u al reservar',
                                style: AppTexto.secundario),
                          if (r.creadaTs.isNotEmpty)
                            Text('Pedida el ${fmtFecha(r.creadaTs)}',
                                style: AppTexto.secundario),
                        ],
                      ),
                    ),
                  ],
                ),
                if (r.diferenciaTotal != null && r.diferenciaTotal != 0)
                  Text(
                      'El precio cambió desde la reserva: hoy '
                      '${fmtMonto(r.precioVigente)} ${r.moneda} '
                      '(${r.diferenciaTotal! > 0 ? '+' : ''}${fmtMonto(r.diferenciaTotal)} ${r.moneda}). '
                      'Se cobra el de la reserva.',
                      style: AppTexto.secundario.copyWith(
                          color: AppColores.alertaTexto(context))),
                if (avisoMonedaReserva(r) != null)
                  Text(avisoMonedaReserva(r)!,
                      // 1.36 H-B3 (136-748): aviso informativo con
                      // token de alerta, no color de error.
                      style: AppTexto.secundario.copyWith(
                          color: AppColores.alertaTexto(context))),
                // V27: el vencimiento va siempre en el mismo sitio
                // (línea con reloj bajo el total): en alerta si vence
                // en 24 h o ya venció; si no, en secundario.
                if (solicitada || reservada)
                  Padding(
                    padding: const EdgeInsets.only(top: AppEspacio.xs),
                    child: Row(
                      children: [
                        Icon(Icons.schedule_rounded,
                            size: 14,
                            color: venceProntoReserva(r, ahora)
                                ? AppColores.alerta
                                : AppColores.textoSecundario(context)),
                        const SizedBox(width: 4),
                        // FIX-SUITE 1.48 (b): la línea es un
                        // Row y el texto, alargado por la
                        // fecha absoluta de P-GES-56, desbordaba
                        // la tarjeta (102 px a 420 dp): el texto
                        // va en Expanded y parte dentro de la
                        // tarjeta, no fuera.
                        Expanded(
                            child: Text(
                            // P-GES-56: el vencimiento lleva su
                            // FECHA ABSOLUTA junto al relativo —
                            // «vence en 2 d» sin decir qué día es
                            // obligaba a calcular de cabeza.
                            '${textoVenceEn(r.expiraEn, ahora)}'
                            '${r.expiraEn != null && r.expiraEn!.isNotEmpty ? ' · ${fmtFechaDeInstanteServidor(r.expiraEn)}' : ''}',
                            style: AppTexto.secundario.copyWith(
                                color: venceProntoReserva(r, ahora)
                                    ? AppColores.alerta
                                    : null))),
                      ],
                    ),
                  ),
                if (r.notaResolucion != null &&
                    r.notaResolucion!.isNotEmpty)
                  Text('Nota: ${r.notaResolucion}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTexto.secundario),
                if (!r.suplementoEnEspejo && (solicitada || reservada))
                  // VIT-IMPL-7: el producto salió del catálogo:
                  // se dice en la tarjeta y Confirmar/Cobrar
                  // quedan deshabilitados abajo, con este
                  // porqué visible (antes el staff lo descubría
                  // recién cuando la op volvía rechazada).
                  Padding(
                    padding: const EdgeInsets.only(top: AppEspacio.xs),
                    child: Text(
                      'Producto eliminado del catálogo: no se '
                      'puede confirmar ni cobrar. Puedes '
                      'rechazar o cancelar la reserva.',
                      style: AppTexto.secundario.copyWith(
                          color: AppColores.alertaTexto(context)),
                    ),
                  ),
                if (solicitada &&
                    motivoConfirmRechazada != null &&
                    errorSync == null &&
                    !bloqueada &&
                    r.suplementoEnEspejo)
                  // VIT-IMPL-6: la confirmación anterior volvió
                  // rechazada del servidor: el motivo queda a
                  // la vista y «Rechazar» precarga la nota.
                  // VIT-NEON-ADJ: si el producto ya no está en
                  // el espejo, el aviso de «Producto eliminado»
                  // de arriba manda y este sobra (la vía de
                  // confirmar está muerta de todos modos).
                  Padding(
                    padding: const EdgeInsets.only(top: AppEspacio.xs),
                    child: Text(
                      'La confirmación volvió rechazada: '
                      '$motivoConfirmRechazada.',
                      style: AppTexto.secundario.copyWith(
                          color: AppColores.alertaTexto(context)),
                    ),
                  ),
                if (errorSync != null)
                  // 1.36 H-B3 (136-746): la op en ERROR se dice
                  // como error, con salida (detalle + reintento);
                  // no se disfraza de «sincronizando».
                  Padding(
                    padding: const EdgeInsets.only(top: AppEspacio.sm),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const ChipEstado.semantico(
                          texto: 'Error al sincronizar',
                          significado: SignificadoChip.error,
                          icono: Icons.error_outline_rounded,
                        ),
                        Row(
                          children: [
                            TextButton.icon(
                              onPressed: () => _verDetalleError(context),
                              icon: const Icon(Icons.info_rounded,
                                  size: 16),
                              label: const Text('Ver detalle'),
                            ),
                            TextButton.icon(
                              onPressed: onReintentar,
                              icon: const Icon(Icons.refresh_rounded,
                                  size: 16),
                              label: const Text('Reintentar'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  )
                else if (bloqueada)
                  const Padding(
                    padding: EdgeInsets.only(top: AppEspacio.sm),
                    child: ChipEstado.semantico(
                      texto: 'Acción guardada — sincronizando',
                      significado: SignificadoChip.info,
                      icono: Icons.hourglass_top_rounded,
                    ),
                  ),
                if (solicitada && !bloqueada && r.solicitudVencida(ahora))
                  // Yunque B (YB-SER-07): solicitud vencida que el
                  // servidor aún no expira en el espejo: SIN
                  // botones (confirmarla encolaría un
                  // confirmar_reserva condenado al rebote), el
                  // mismo tratamiento que el apartado vencido.
                  Padding(
                    padding: const EdgeInsets.only(top: AppEspacio.sm),
                    child: Text(
                      'Solicitud vencida: el servidor la expira '
                      'sola; ya no se puede confirmar.',
                      style: AppTexto.secundario.copyWith(
                          color: AppColores.alertaTexto(context)),
                    ),
                  ),
                if (solicitada && !bloqueada && !r.solicitudVencida(ahora))
                  // 1.36 H-B3 (136-749): acciones con icono, como
                  // en los diálogos de la casa.
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      OutlinedButton.icon(
                        onPressed: onRechazar,
                        icon: const Icon(Icons.close_rounded, size: 18),
                        label: const Text('Rechazar'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        // VIT-IMPL-7: sin producto en el
                        // catálogo, confirmar está deshabilitado
                        // (el porqué va en la línea de arriba).
                        onPressed:
                            r.suplementoEnEspejo ? onConfirmar : null,
                        icon: const Icon(Icons.check_rounded, size: 18),
                        label: const Text('Confirmar'),
                      ),
                    ],
                  ),
                if (reservada && !bloqueada && r.apartadoVencido(ahora))
                  // 1.29 (Oleada 2, D-B2-03): apartado vencido
                  // que el servidor aún no libera: SIN botones
                  // (cobrarlo encolaría un cobro condenado al
                  // rechazo por expirado; cancelarlo es
                  // innecesario, se libera solo). La línea de
                  // vencimiento de arriba ya dice «Vencida —
                  // se libera sola»; esta lo deja explícito
                  // junto a donde estarían las acciones.
                  Padding(
                    padding: const EdgeInsets.only(top: AppEspacio.sm),
                    child: Text(
                      'Apartado vencido: se libera solo, no se puede cobrar.',
                      style: AppTexto.secundario.copyWith(
                          color: AppColores.alertaTexto(context)),
                    ),
                  ),
                if (reservada && !bloqueada && !r.apartadoVencido(ahora))
                  // FIX-SUITE 1.48 (b): la fila de acciones
                  // como Wrap — en Row, «Cancelar» + «Cobrar»
                  // desbordaban la tarjeta estrecha de la
                  // bandeja (37 px a 420 dp); el Wrap los
                  // parte a otra línea si no caben, alineados
                  // al final como mandaba el Row.
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: onCancelar,
                        icon: const Icon(Icons.undo_rounded, size: 18),
                        label: const Text('Cancelar'),
                      ),
                      FilledButton.icon(
                        // VIT-IMPL-7: sin producto en el
                        // catálogo, cobrar está deshabilitado
                        // (el porqué va en la línea de arriba).
                        onPressed: r.suplementoEnEspejo ? onCobrar : null,
                        icon: const Icon(Icons.payments_rounded,
                            size: 18),
                        label: const Text('Cobrar'),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
