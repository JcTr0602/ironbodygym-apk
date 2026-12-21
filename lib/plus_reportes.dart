/// G2 (v1.7.0, oleada A++): bandeja «Reportes A++» de Gestión.
///
/// Un invitado que paga el App Plus por transferencia REPORTA el
/// pago desde su app (RPC `plus_reportar` de S2); el reporte queda
/// `pendiente` hasta que SOLO el dueño lo confirma o rechaza aquí.
/// La decisión viaja como op normal de la cola (offline-first) y
/// el puente (B2) crea el ingreso «Acceso digital / App Plus» en
/// gym.db y aplica la decisión en S2.
///
/// CONTRATO DEFINITIVO DEL SERVIDOR (cerrado por B2):
/// - Confirmar: op `plus_confirmar_reporte`, payload
///   `{reporte_id: int, monto_cup: number, invitado_id?: string}`.
///   SIN campo `decision`. Solo dueño. Idempotente: re-emitir la
///   confirmación es seguro.
/// - Rechazar: op SEPARADA `plus_rechazar_reporte`, payload
///   `{reporte_id: int, motivo: string}` (motivo obligatorio).
///   Solo dueño. Si el reporte ya estaba resuelto, el servidor
///   responde REPORTE_YA_RESUELTO: la op queda rechazada y se ve
///   como AVISO en «Incidencias de sync», nunca como un cuelgue.
/// - Listado: RPC `plus_reportes_listar(p_estado, p_limite,
///   p_desde)` — visible al staff, orden FIFO; cada fila trae la
///   bandera calculada `alerta_referencia_rechazada` (la
///   referencia ya apareció en un reporte rechazado: se AVISA en
///   la fila, no se bloquea — ajuste 1 de Argón).
/// - Multimes (0.6, pieza 4 de Gestión): cada fila trae además
///   `meses` (la foto del paquete que la cotización vendió:
///   1/2/3/6/12) y `dias` (= meses × 30, derivado en el servidor
///   por la misma fórmula). La bandeja rotula el paquete en la
///   fila y en la confirmación: con paquetes, el monto solo ya
///   no dice qué se está aprobando.
library;

import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_log.dart';
import 'invitados.dart' show instanteServidorHabana;
import 'localdb.dart';

/// CONTRATO con el servidor (B2): tipos de las ops de decisión
/// sobre un reporte Plus (confirmar y rechazar son ops DISTINTAS).
/// Si el servidor renombra alguna, se cambia SOLO aquí (y su
/// etiqueta en tipos_operacion.dart).
const String kTipoOpConfirmarPlus = 'plus_confirmar_reporte';
const String kTipoOpRechazarPlus = 'plus_rechazar_reporte';

/// RPC de listado de reportes (contrato definitivo B2) y sus
/// parámetros para la bandeja de pendientes: `p_desde` es el
/// desplazamiento de paginación (0 = desde el primero, FIFO).
const String kRpcListarReportesPlus = 'plus_reportes_listar';
const String kEstadoReportesPendientes = 'pendiente';
const int kLimiteReportesPlus = 100;

/// Payload EXACTO de la op de CONFIRMACIÓN:
/// `{reporte_id, monto_cup, invitado_id?}` — sin campo decision
/// (el tipo de op ya dice la decisión). `monto_cup` viaja como
/// entero cuando es cerrado. El invitado_id es opcional según el
/// contrato; se incluye cuando se conoce porque ayuda al puente
/// a localizar el Plus sin consultas extra.
Map<String, dynamic> payloadConfirmarPlus({
  required int reporteId,
  required num montoCup,
  String? invitadoId,
}) {
  final inv = (invitadoId ?? '').trim();
  return {
    'reporte_id': reporteId,
    'monto_cup': montoCup % 1 == 0 ? montoCup.toInt() : montoCup,
    if (inv.isNotEmpty) 'invitado_id': inv,
  };
}

/// Payload EXACTO de la op de RECHAZO:
/// `{reporte_id, motivo}` — el motivo es OBLIGATORIO (la UI lo
/// exige antes de encolar) y viaja recortado.
Map<String, dynamic> payloadRechazarPlus({
  required int reporteId,
  required String motivo,
}) {
  return {
    'reporte_id': reporteId,
    'motivo': motivo.trim(),
  };
}

/// Gate de decisión de la bandeja: SOLO el dueño confirma o
/// rechaza (decisión cerrada de Jc: los entrenadores ven la
/// bandeja, no activan). Función pura y única: la pantalla de la
/// bandeja y el Panel la consultan igual (fail-closed: sin sesión
/// de dueño confirmada, no hay botones de decisión).
bool puedeDecidirReportesPlus({required bool esDueno}) => esDueno;

/// Validación del monto de confirmación de la bandeja: debe ser
/// un número FINITO mayor que 0. `double.tryParse` acepta los
/// textos «NaN» e «Infinity», y toda comparación con NaN da
/// falso, así que un `v <= 0` a secas los dejaría pasar: la
/// finitud se exige de forma explícita. Función pura.
bool montoConfirmacionPlusValido(num? v) =>
    v != null && v.isFinite && v > 0;

/// Multimes (pieza 4 de Gestión, D3): ¿el monto que el dueño
/// está confirmando DESCUADRA del precio del paquete cotizado?
/// El monto del reporte ES el precio congelado de la cotización
/// (nace de ella en `plus_reportar`): si el dueño lo edita en el
/// diálogo y deja de coincidir, los días del paquete se otorgan
/// IGUAL (manda el paquete, no el monto) y el monto editado solo
/// ajusta el ingreso — el diálogo lo avisa antes de confirmar.
/// Función pura: inválido o ausente no es descuadre (eso lo
/// juzga [montoConfirmacionPlusValido]); la tolerancia de 0.01
/// absorbe el ruido de teclear decimales equivalentes.
bool montoPlusDescuadrado({
  required num montoReportado,
  required num? montoEditado,
}) =>
    montoEditado != null &&
    montoEditado.isFinite &&
    (montoEditado - montoReportado).abs() > 0.01;

/// Yunque B (YB-FLU-03): ¿la cotización de un reporte está
/// SEGURAMENTE vencida? El reporte solo pudo nacer con su
/// cotización viva (el servidor lo exige en `plus_reportar`)
/// y la cotización vive 24 h desde SU creación, siempre
/// anterior a la del reporte: si el reporte tiene más de
/// 24 h, la cotización venció sí o sí, y confirmar sería
/// aceptar un precio que ya no está vigente. Con menos de
/// 24 h de reporte la cotización puede estar viva o vencida.
/// YUNQUE 1.42 (B-02): desde F5-servidor la RPC SÍ trae el
/// `expira_en` y el veredicto de vencida (ver
/// [ReportePlus.cotizacionVencidaEfectiva], que manda sobre
/// esta cota); esta función queda como el respaldo para
/// respuestas anteriores al contrato. Función pura: ambos
/// instantes van en el mismo marco (creadoEn nace de
/// instanteServidorHabana; el llamador pasa ahoraHabana()).
bool cotizacionPlusSeguramenteVencida({
  required DateTime? creadoEn,
  required DateTime ahora,
}) =>
    creadoEn != null &&
    ahora.difference(creadoEn) > const Duration(hours: 24);

/// 1.42 INV-BANDEJA (F23): ¿el identificador del reporte es
/// un entero válido para decidir? El contrato dice que el id
/// es entero, pero si alguna respuesta trajera un id dañado,
/// decidir encolaría `reporte_id: 0` y la decisión rebotaría
/// en el servidor como incidencia tras un «Decisión encolada»
/// falso. La guarda vive aquí (pura) y la aplican tanto la UI
/// (sin botones de decisión) como [encolarDecisionPlus]
/// (no encola nada). Función pura.
bool idReportePlusValido(String id) {
  final n = int.tryParse(id.trim());
  return n != null && n > 0;
}

/// 1.42 INV-BANDEJA (D3): el instante en que cierra la
/// ventana de decisión de un reporte. YUNQUE 1.42 (B-02):
/// manda el `expira_en` REAL de la cotización que trae la
/// RPC; la creación del reporte + 24 h queda como cota
/// para respuestas anteriores al contrato F5. Sin ninguna
/// fecha no hay ventana calculable: null, y la fila
/// ordena al final.
DateTime? ventanaCierrePlus(ReportePlus r) => r.ventanaCierreReal;

/// 1.42 INV-BANDEJA (D3): orden de la bandeja por la ventana
/// que se acaba — el reporte cuya ventana cierra ANTES va
/// primero (con ventanas uniformes de 24 h equivale al FIFO
/// por creación, pero el criterio queda explícito y sobrevive
/// a ventanas futuras no uniformes). Sin ventana legible, al
/// final; el desempate es la creación. Función pura: no
/// muta la lista recibida.
List<ReportePlus> ordenarPorVentanaPlus(List<ReportePlus> lista) {
  final copia = [...lista];
  copia.sort((a, b) {
    final va = ventanaCierrePlus(a);
    final vb = ventanaCierrePlus(b);
    if (va == null && vb == null) {
      return (a.creadoEn ?? DateTime(9999))
          .compareTo(b.creadoEn ?? DateTime(9999));
    }
    if (va == null) return 1;
    if (vb == null) return -1;
    final porVentana = va.compareTo(vb);
    if (porVentana != 0) return porVentana;
    // 20×20 T5 · M13-02: el contrato declara «el
    // desempate es la creación» también con ventanas
    // no nulas iguales — antes devolvía 0 y mandaba
    // el orden de entrada.
    return (a.creadoEn ?? DateTime(9999))
        .compareTo(b.creadoEn ?? DateTime(9999));
  });
  return copia;
}

/// 1.42 INV-BANDEJA (D3): el rótulo operativo de la tarjeta —
/// cuánto queda para decidir, no hace cuánto se reportó.
/// «quedan 21 h para decidir» / «quedan 45 min para
/// decidir» / «la ventana de 24 h ya cerró». Sin fecha de
/// creación, null (la tarjeta no inventa un plazo).
String? textoQuedanParaDecidirPlus({
  required DateTime? creadoEn,
  required DateTime ahora,
  DateTime? expiraEn,
}) {
  // YUNQUE 1.42 (B-02): con el expira_en de la cotización,
  // el plazo se mide contra él, no contra la cota del
  // reporte.
  final cierre =
      expiraEn ?? creadoEn?.add(const Duration(hours: 24));
  if (cierre == null) return null;
  final resto = cierre.difference(ahora);
  if (resto.isNegative || resto == Duration.zero) {
    return 'la ventana de 24 h ya cerró';
  }
  if (resto.inHours >= 1) return 'quedan ${resto.inHours} h para decidir';
  final min = resto.inMinutes < 1 ? 1 : resto.inMinutes;
  return 'quedan $min min para decidir';
}

/// 1.48 F3B-23: el resto de ventana MÁS URGENTE de la
/// bandeja — el menor tiempo hasta el cierre entre los
/// reportes con ventana legible. La lista llega ordenada
/// por ventana (D3), pero la función no lo supone: recorre
/// todos. Sin ninguna ventana legible, null. Función pura.
Duration? restoVentanaMasUrgentePlus(
  List<ReportePlus> lista,
  DateTime ahora,
) {
  Duration? menor;
  for (final r in lista) {
    final cierre = ventanaCierrePlus(r);
    if (cierre == null) continue;
    final resto = cierre.difference(ahora);
    // 20×20 T5 · M13-01: un resto ya vencido (≤ 0) NO
    // es «el más urgente»: tapaba el aviso de otro
    // reporte a ≤ 2 h de cerrar (ventanaPlusAprieta
    // exige resto > 0 y el mínimo vencido lo dejaba
    // siempre fuera). El vencido se dice en su
    // tarjeta; aquí manda la ventana ABIERTA más
    // próxima.
    if (resto <= Duration.zero) continue;
    if (menor == null || resto < menor) menor = resto;
  }
  return menor;
}

/// 1.48 F3B-23: la ventana «aprieta» cuando al reporte más
/// urgente le quedan ≤ 2 h para decidir — solo entonces la
/// cabecera fija de la bandeja enseña el tiempo restante;
/// con más margen, el plazo vive en cada tarjeta y la
/// cabecera no grita. Ventana ya cerrada (resto ≤ 0) no
/// aprieta: ese reporte ya se dice vencido en su tarjeta.
bool ventanaPlusAprieta(Duration? resto) =>
    resto != null && resto > Duration.zero && resto <= const Duration(hours: 2);

/// 1.42 INV-BANDEJA (HD4): el precio VIGENTE del paquete de
/// [meses] meses con la base por mes [base] — la fórmula del
/// servidor (`privado.plus_precio_paquete` viva, 2026-12-01):
/// base × meses, con 20 % de descuento solo en el paquete de
/// 12 meses, redondeado. Función pura.
num precioVigentePaquetePlus({required num base, required int meses}) {
  final m = meses < 1 ? 1 : meses;
  return (base * m * (m == 12 ? 0.8 : 1)).round();
}

/// 1.42 INV-BANDEJA (HD4 acotado + F5, parte de app): el
/// caso en que la tarjeta debe enseñar «Reportado: X ·
/// Vigente: Y» y el botón «Confirmar por Y CUP» — la
/// cotización venció Y el precio vigente del paquete ya
/// no es el reportado. Si el precio no cambió, confirmar
/// al monto reportado es correcto y la tarjeta sigue como
/// siempre. Función pura. YUNQUE 1.42 (B-02): el
/// vencimiento ya no se limita a la cota de las 24 h del
/// reporte — mandan el veredicto y el `expira_en` que la
/// RPC trae desde F5-servidor (parámetros opcionales;
/// sin ellos, la cota histórica).
bool cotizacionVencidaConPrecioCambiadoPlus({
  required DateTime? creadoEn,
  required DateTime ahora,
  required num montoReportado,
  required num? precioVigentePaquete,
  bool vencidaServidor = false,
  DateTime? expiraEn,
}) =>
    precioVigentePaquete != null &&
    (precioVigentePaquete - montoReportado).abs() > 0.01 &&
    (vencidaServidor ||
        (expiraEn != null
            ? ahora.isAfter(expiraEn)
            : cotizacionPlusSeguramenteVencida(
                creadoEn: creadoEn, ahora: ahora)));

/// 1.42 INV-BANDEJA (F3): ¿el descuadre entre el monto
/// tecleado y el reportado es GRAVE — la clase de error de
/// tecleo que pide una segunda confirmación expresa (un
/// cero de menos/más)? Grave = fuera de la banda [½, 2×]
/// del reportado. Dentro de la banda manda el aviso ámbar
/// en vivo de siempre (Multimes D3). Función pura.
bool descuadreMontoPlusGrave({
  required num montoReportado,
  required num? montoEditado,
}) {
  if (!montoPlusDescuadrado(
      montoReportado: montoReportado, montoEditado: montoEditado)) {
    return false;
  }
  final e = montoEditado!;
  return e < montoReportado * 0.5 || e > montoReportado * 2;
}

/// 1.42 INV-BANDEJA (ND8): los reportes DECIDIDOS en el día
/// de [ahora] (hora de La Habana, la del llamador), del más
/// reciente al más viejo. La fecha de decisión es
/// `resueltoEn`; sin ella se cae a `creadoEn` (la misma
/// precedencia que usa C5 para fechar el ingreso). Función
/// pura.
List<ReportePlus> decididosDelDiaPlus(
    List<ReportePlus> decididos, DateTime ahora) {
  bool mismoDia(DateTime? f) =>
      f != null &&
      f.year == ahora.year &&
      f.month == ahora.month &&
      f.day == ahora.day;
  final delDia = [
    for (final r in decididos)
      if (mismoDia(r.resueltoEn ?? r.creadoEn)) r,
  ];
  delDia.sort((a, b) => (b.resueltoEn ?? b.creadoEn ?? DateTime(0))
      .compareTo(a.resueltoEn ?? a.creadoEn ?? DateTime(0)));
  return delDia;
}

/// Un reporte de pago App Plus pendiente, tal como lo devuelve
/// `plus_reportes_listar` (el parseo es tolerante: campos
/// ausentes caen a vacío/0 y la fila se descarta solo si falta el
/// id del reporte o del invitado).
class ReportePlus {
  final String id;
  final String invitadoId;
  final String nombre;
  final String telefono;
  final double monto;

  /// 20×20 T2 · M13-03: el importe llegó ausente o
  /// ilegible en la respuesta (ninguna clave del contrato
  /// trajo un número legible): [monto] vale 0 por relleno,
  /// no es un dato. La tarjeta lo salta como error visible
  /// en vez de afirmar «0 CUP» de un pago que se decide.
  final bool montoIlegible;
  final String referencia;
  final String banco;
  final String movilOrigen;

  /// Multimes (0.6): paquete de la cotización que originó el
  /// reporte — la foto que `plus_reportar` copió de la
  /// cotización (1/2/3/6/12). Las filas anteriores al multimes
  /// y cualquier respuesta sin el campo caen a 1 (el mes suelto
  /// de siempre): la bandeja nunca inventa un paquete.
  final int meses;

  final DateTime? creadoEn;

  /// Fecha de resolución (confirmación/rechazo) si la RPC la trae.
  /// C5 (1.11.0) fecha el ingreso Plus por resueltoEn (cuando el
  /// dinero se confirmó) y solo si falta usa creadoEn (reporte).
  final DateTime? resueltoEn;

  /// Bandera calculada por el servidor: la referencia de ESTE
  /// reporte ya apareció en un reporte rechazado. Se muestra
  /// como alerta en la fila; NO bloquea la confirmación.
  final bool alertaReferenciaRechazada;

  /// v1.12.0 (C5): estado de atención del reporte (contrato
  /// servidor 59f2ffd: cada fila de plus_reportes_listar trae
  /// estado_atencion; la bandeja de pendientes filtra por
  /// 'pendiente', DESACOPLADO de telegram_enviado).
  final String? estadoAtencion;

  /// PLUS-IMPL-5 (contrato PLUS-IMPL-1): el tipo de la
  /// operación según el servidor, por el activo_hasta del
  /// invitado AL LISTAR: 'nuevo' | 'extension' |
  /// 'renovacion'. Null en respuestas anteriores al
  /// contrato: [tipoEfectivo] lo deriva de la vigencia.
  final String? tipo;

  /// La vigencia actual del Plus del invitado y la
  /// proyectada si el dueño confirma (fórmula D1 del
  /// servidor: se apila sobre el mayor entre la vigencia
  /// y ahora; en reportes confirmados, la resultante
  /// guardada). La bandeja pinta la línea «vigente →
  /// resultante» para que confirmar sea una decisión
  /// informada y conciliable con la pantalla del
  /// invitado.
  final DateTime? activoHasta;
  final DateTime? activoHastaProyectado;

  /// Compras confirmadas PREVIAS de este invitado: este
  /// reporte es su compra #[numeroCompra]. Es el
  /// historial que la bandeja no tenía: la segunda compra
  /// de un buen pagador y la quinta de uno problemático
  /// se veían idénticas.
  final int comprasPrevias;

  /// PLUS-IMPL-5: true si la referencia YA apareció en un
  /// reporte VENCIDO (re-reporte de una transferencia
  /// cuya solicitud caducó a las 24 h). Se avisa en la
  /// fila, no se bloquea: la transferencia hay que
  /// buscarla en la fecha de la solicitud vencida, no en
  /// la de este reporte.
  final bool alertaReferenciaVencida;

  /// 1.42 INV-BANDEJA (ND8): el estado del reporte tal como
  /// lo trae la RPC ('pendiente' | 'confirmado' |
  /// 'rechazado' | 'vencido'); la lista «Decidido hoy» lo
  /// rotula sin adivinar de qué lectura vino la fila.
  /// Ausente en respuestas anteriores → null.
  final String? estado;

  /// YUNQUE 1.42 (B-02): la cotización que originó el
  /// reporte, según la RPC (F5 del carril de servidor:
  /// `plus_reportes_listar` ya devuelve su `expira_en`, su
  /// estado y si venció). La app los ignoraba y calculaba
  /// la ventana desde la creación del REPORTE + 24 h —
  /// pero la cotización nace ANTES que el reporte: había
  /// una ventana real con la cotización vencida (y el
  /// precio quizá cambiado) en la que la bandeja confirmaba
  /// por el monto reportado sin aviso ni checkbox.
  /// Ausentes en respuestas anteriores → null/false y
  /// manda la cota de siempre.
  final DateTime? cotizacionExpiraEn;
  final String? cotizacionEstado;
  final bool cotizacionVencidaServidor;

  const ReportePlus({
    required this.id,
    required this.invitadoId,
    required this.nombre,
    required this.telefono,
    required this.monto,
    this.montoIlegible = false,
    required this.referencia,
    required this.banco,
    required this.movilOrigen,
    required this.creadoEn,
    this.meses = 1,
    this.resueltoEn,
    this.alertaReferenciaRechazada = false,
    this.estadoAtencion,
    this.tipo,
    this.activoHasta,
    this.activoHastaProyectado,
    this.comprasPrevias = 0,
    this.alertaReferenciaVencida = false,
    this.estado,
    this.cotizacionExpiraEn,
    this.cotizacionEstado,
    this.cotizacionVencidaServidor = false,
  });

  /// YUNQUE 1.42 (B-02): el cierre REAL de la ventana de
  /// decisión: el `expira_en` de la cotización; sin él, la
  /// aproximación histórica (creación del reporte + 24 h,
  /// una cota tardía porque la cotización nació antes).
  DateTime? get ventanaCierreReal =>
      cotizacionExpiraEn ??
      creadoEn?.add(const Duration(hours: 24));

  /// YUNQUE 1.42 (B-02): ¿la cotización está vencida con
  /// la mejor evidencia disponible? Manda el veredicto
  /// del servidor; sin él, su `expira_en`; sin ninguno,
  /// la cota de las 24 h del reporte.
  bool cotizacionVencidaEfectiva(DateTime ahora) {
    if (cotizacionVencidaServidor) return true;
    final e = cotizacionExpiraEn;
    if (e != null) return ahora.isAfter(e);
    return cotizacionPlusSeguramenteVencida(
        creadoEn: creadoEn, ahora: ahora);
  }

  /// El `reporte_id` del contrato es entero (el id viaja como
  /// texto en la UI; al encolar se convierte).
  int get reporteIdInt => int.tryParse(id) ?? 0;

  /// PLUS-IMPL-5: el número de compra de ESTE reporte
  /// para el invitado (1 = su primera compra).
  int get numeroCompra => comprasPrevias + 1;

  /// PLUS-IMPL-5: el tipo efectivo a rotular. Manda el
  /// del servidor; sin él (respuesta anterior al
  /// contrato) se deriva de la vigencia contra [ahora]:
  /// sin vigencia → nuevo; vigente → extensión; vencida
  /// → renovación.
  String tipoEfectivo(DateTime ahora) {
    final t = tipo;
    if (t == 'nuevo' || t == 'extension' || t == 'renovacion') {
      return t!;
    }
    final h = activoHasta;
    if (h == null) return 'nuevo';
    return h.isAfter(ahora) ? 'extension' : 'renovacion';
  }

  /// El instante en que un reporte VENCIDO cerró su
  /// ventana: resueltoEn (cuando el servidor lo caducó);
  /// sin él, creadoEn + 24 h (la ventana que lo cerró).
  DateTime? get instanteVencimiento =>
      resueltoEn ?? creadoEn?.add(const Duration(hours: 24));

  /// Días que el paquete otorga: la fórmula ÚNICA del diseño
  /// (meses × 30), la misma que el servidor aplica en
  /// `plus_confirmar` y rotula como `dias` en el listado.
  int get dias => meses * 30;

  /// Rótulo del paquete para la bandeja y los diálogos:
  /// «12 meses · 360 días» / «1 mes · 30 días» (la fila lo
  /// compone como «Paquete: …» junto al monto).
  String get rotuloPaquete =>
      meses == 1 ? '1 mes · 30 días' : '$meses meses · $dias días';

  static ReportePlus? fromJson(Map<String, dynamic> j) {
    final id = '${j['id'] ?? j['reporte_id'] ?? ''}';
    final invitadoId = '${j['invitado_id'] ?? ''}';
    if (id.isEmpty || invitadoId.isEmpty) return null;
    // El contrato B2 devuelve `monto_cup` (la fila real de
    // plus_reportes_listar); `monto`/`precio_cup` quedan como
    // tolerancia histórica. Sin `monto_cup` la tarjeta pintaba
    // 0 CUP con el dato correcto en el servidor (campo 2026-10-23).
    final montoRaw = j['monto_cup'] ?? j['monto'] ?? j['precio_cup'];
    final alerta = j['alerta_referencia_rechazada'];
    // Multimes: `meses` viaja como entero (puede venir como
    // texto en respuestas viejas); ausente o ilegible = 1, el
    // mes suelto — nunca 0 ni un paquete inventado.
    final mesesRaw = j['meses'];
    final mesesParse = mesesRaw is num
        ? mesesRaw.toInt()
        : int.tryParse('${mesesRaw ?? ''}') ?? 1;
    // M13-03: el importe legible o NADA — caer a 0 sin
    // marcarlo convertía una respuesta rota en un «0 CUP»
    // afirmado en la tarjeta.
    final montoLegible = montoRaw is num
        ? montoRaw.toDouble()
        : double.tryParse('${montoRaw ?? ''}');
    return ReportePlus(
      id: id,
      invitadoId: invitadoId,
      nombre: '${j['nombre'] ?? 'Invitado'}',
      telefono: '${j['telefono'] ?? ''}',
      monto: montoLegible ?? 0,
      montoIlegible: montoLegible == null,
      referencia: '${j['referencia'] ?? ''}',
      banco: '${j['banco'] ?? ''}',
      movilOrigen: '${j['movil_origen'] ?? ''}',
      meses: mesesParse >= 1 ? mesesParse : 1,
      creadoEn: instanteServidorHabana(j['creado_en']),
      resueltoEn: instanteServidorHabana(j['resuelto_en']),
      alertaReferenciaRechazada:
          alerta == true || alerta == 1 || alerta == 'true',
      // BG-01 (gemelo): un estado_atencion no-texto tumbaba el
      // parseo de la fila entera con el cast duro; tolerante.
      estadoAtencion: j['estado_atencion'] is String
          ? j['estado_atencion'] as String
          : null,
      // PLUS-IMPL-5 (contrato PLUS-IMPL-1): campos
      // aditivos, todos tolerantes — una respuesta
      // anterior al contrato parsea igual que antes.
      tipo: j['tipo'] is String ? j['tipo'] as String : null,
      activoHasta: instanteServidorHabana(j['activo_hasta']),
      activoHastaProyectado:
          instanteServidorHabana(j['activo_hasta_proyectado']),
      comprasPrevias: _enteroTolerante(j['compras_previas']),
      alertaReferenciaVencida: _banderaTolerante(
          j['alerta_referencia_vencida']),
      estado: j['estado'] is String ? j['estado'] as String : null,
      // YUNQUE 1.42 (B-02): la cotización según la RPC
      // (F5-servidor), tolerante como todo el contrato.
      cotizacionExpiraEn:
          instanteServidorHabana(j['cotizacion_expira_en']),
      cotizacionEstado: j['cotizacion_estado'] is String
          ? j['cotizacion_estado'] as String
          : null,
      cotizacionVencidaServidor:
          _banderaTolerante(j['cotizacion_vencida']),
    );
  }
}

/// PLUS-IMPL-5: entero tolerante del contrato (num, texto
/// numérico o ausente → 0; nunca negativo).
int _enteroTolerante(dynamic v) {
  final n = v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
  return n < 0 ? 0 : n;
}

/// PLUS-IMPL-5: bandera tolerante del contrato (la misma
/// lectura laxa que alerta_referencia_rechazada).
bool _banderaTolerante(dynamic v) =>
    v == true || v == 1 || v == 'true';

/// Rótulo del chip de tipo de la bandeja (PLUS-IMPL-5).
String rotuloTipoReportePlus(String tipo) => switch (tipo) {
      'extension' => 'EXTENSIÓN',
      'renovacion' => 'RENOVACIÓN',
      _ => 'COMPRA NUEVA',
    };

/// PLUS-IMPL-5: los vencidos de los últimos 7 días para
/// la sección plegada de conciliación de la bandeja, del
/// vencimiento más reciente al más viejo. Función pura:
/// el instante de vencimiento es [ReportePlus
/// .instanteVencimiento]; sin instante legible, la fila
/// no entra (no se inventa una fecha).
List<ReportePlus> vencidosRecientesPlus(
    List<ReportePlus> vencidos, DateTime ahora) {
  final corte = ahora.subtract(const Duration(days: 7));
  final recientes = [
    for (final r in vencidos)
      if (r.instanteVencimiento != null &&
          !r.instanteVencimiento!.isBefore(corte))
        r,
  ];
  recientes.sort((a, b) => (b.instanteVencimiento ?? DateTime(0))
      .compareTo(a.instanteVencimiento ?? DateTime(0)));
  return recientes;
}

/// Lee la lista cruda de la RPC y la convierte en reportes
/// (función pura sobre la respuesta: testeable sin red).
/// A10-28·a (1.50, PURO): ¿la respuesta de la RPC de
/// reportes tiene la forma esperada (lista directa, o mapa
/// con 'reportes'/'pendientes' como lista)? El parser es
/// TOLERANTE por contrato (forma rara = lista vacía), pero
/// en dinero de invitados un vacío-con-éxito puede esconder
/// reportes: la paginación valida la forma con esta función
/// y convierte la inesperada en ERROR visible con reintento.
bool formaReportesPlusValida(dynamic res) {
  if (res is List) return true;
  if (res is Map) {
    return res['reportes'] is List || res['pendientes'] is List;
  }
  return false;
}

/// 20×20 T5 · M13-04 (MATIZADO): cuántas filas crudas
/// descarta el parser (sin id/invitado o no-Map): la
/// bandeja puede quedar vacía-con-éxito solo si TODAS
/// vienen sin id, y ese caso ya no es invisible — el
/// servicio lo cuenta y lo deja en bitácora.
int contarDescartesReportesPlus(dynamic res) {
  final lista = res is Map ? (res['reportes'] ?? res['pendientes']) : res;
  if (lista is! List) return 0;
  var n = 0;
  for (final j in lista) {
    if (j is! Map) {
      n++;
    } else if (ReportePlus.fromJson(
            j.map((k, v) => MapEntry('$k', v))) ==
        null) {
      n++;
    }
  }
  return n;
}

List<ReportePlus> parsearReportesPlus(dynamic res) {
  final lista = res is Map ? (res['reportes'] ?? res['pendientes']) : res;
  // Lote 1.35 (SL-1 · BG-01): el contrato de esta función es
  // TOLERANTE (forma rara = lista vacía), pero el cast
  // `(lista as List?)` LANZABA TypeError si la RPC devolvía
  // una forma no-List (un Map, un número): guarda de tipo
  // real en vez de cast.
  return [
    for (final j in (lista is List ? lista : const []))
      if (j is Map)
        if (ReportePlus.fromJson(
                j.map((k, v) => MapEntry('$k', v)))
            case final r?)
          r,
  ];
}

/// Servicio de la bandeja: SOLO lectura (la decisión va por la
/// cola de ops). RPC inyectable en tests, patrón InvitadosService.
class PlusReportesService {
  PlusReportesService(
      {Future<dynamic> Function(
              String nombre, Map<String, dynamic>? params)?
          rpc})
      : _rpcInyectado = rpc;

  final Future<dynamic> Function(
      String nombre, Map<String, dynamic>? params)? _rpcInyectado;

  SupabaseClient get _c => Supabase.instance.client;

  /// Autoauditoría 1.22 #2: tope de las LECTURAS por RPC (12 s,
  /// el mismo de InvitadosService). Este servicio es SOLO lectura
  /// y sus llamadores esperaban sin tope: el segundo pase de Home
  /// y del Panel (conteos de atención), la bandeja de reportes y
  /// la línea Plus del C5 — en panel_resto_caja, confirmados()
  /// se espera ANTES del primer setState tras computar los datos
  /// LOCALES, así que una conexión colgada dejaba esa pantalla en
  /// spinner eterno con el resumen ya calculable en el teléfono
  /// (la clase del Dashboard 1C y de la ficha). Un cuelgue no es
  /// un error: ningún catch lo resolvía. Con el corte, cada
  /// llamador cae en su camino ya previsto (fail-silent por
  /// fuente, «sin datos» en el C5, error con reintento en la
  /// bandeja). confirmados() pagina: el tope es POR PÁGINA.
  static const duracionTimeoutLecturaRpc = Duration(seconds: 12);

  Future<dynamic> _rpcLectura(
      String nombre, Map<String, dynamic>? params) async {
    final f = _rpcInyectado;
    if (f != null) {
      return f(nombre, params).timeout(duracionTimeoutLecturaRpc);
    }
    return _c
        .rpc(nombre, params: params)
        .timeout(duracionTimeoutLecturaRpc);
  }

  /// 1.42 INV-BANDEJA (F2 + X3): lectura PAGINADA hasta agotar
  /// de un estado de la RPC — el núcleo que [confirmados] ya
  /// usaba desde la corrección del panel 1.11 y que pendientes
  /// y vencidos no tenían: pendientes() cortaba en silencio en
  /// 100 (los más nuevos no existían para el dueño) y
  /// vencidos() leía solo la primera página FIFO, así que con
  /// 100 vencidos viejos la sección «recientes» quedaba vacía
  /// para siempre. Dedup por id (H-04: el OFFSET sobre una
  /// lista viva puede repetir filas entre páginas), guarda de
  /// progreso y tope absoluto de 50 páginas (auditoría 1.21
  /// B-02). Lanza si la RPC falla: cada llamador decide.
  Future<List<ReportePlus>> _listarPaginado(String estado,
      {String? estadoAtencion}) async {
    final todos = <ReportePlus>[];
    final vistos = <String>{};
    var desde = 0;
    while (true) {
      final params = {
        'p_estado': estado,
        if (estadoAtencion != null)
          'p_estado_atencion': estadoAtencion,
        'p_limite': kLimiteReportesPlus,
        'p_desde': desde,
      };
      final res = await _rpcLectura(kRpcListarReportesPlus, params);
      // A10-28·a: forma inesperada = error (el llamador lo
      // muestra con reintento), nunca una página vacía con
      // éxito que escondería reportes de dinero.
      if (!formaReportesPlusValida(res)) {
        throw StateError(
            '$kRpcListarReportesPlus: forma inesperada en la '
            'respuesta de reportes Plus');
      }
      final pagina = parsearReportesPlus(res);
      // 20×20 T5 · M13-04: los descartes del parser se
      // cuentan en bitácora (antes la fila sin id se
      // perdía en silencio).
      final descartes = contarDescartesReportesPlus(res);
      if (descartes > 0) {
        AppLog.error('plus_reportes', 'filas_descartadas_sin_id',
            d: '$descartes');
      }
      // F1F-19: el fin de página se decide por la página
      // CRUDA del servidor, no por la parseada — una fila
      // descartada por el parser en una página llena
      // cerraba la paginación y el resto no cargaba.
      final cruda = res is Map ? (res['reportes'] ?? res['pendientes']) : res;
      final nCruda = cruda is List ? cruda.length : pagina.length;
      var nuevos = 0;
      for (final r in pagina) {
        if (vistos.add(r.id)) {
          todos.add(r);
          nuevos++;
        }
      }
      if (nCruda < kLimiteReportesPlus) break;
      if (nuevos == 0) break;
      if (desde ~/ kLimiteReportesPlus >= 50) break;
      desde += kLimiteReportesPlus;
    }
    return todos;
  }

  /// Reportes Plus pendientes de decisión, más antiguos primero
  /// (FIFO, como la bandeja de reservas; la RPC ya ordena así y
  /// el orden local es solo un seguro). Lanza si la RPC falla:
  /// el llamador decide (el Panel la envuelve en su segundo pase
  /// tolerante; la pantalla muestra error con reintento).
  /// v1.12.0 (C5): se filtra por estado_atencion = 'pendiente'
  /// (DESACOPLADO de telegram_enviado; contrato servidor 59f2ffd).
  /// 1.42 (F2): pagina hasta agotar — la bandeja dice el total
  /// real y llega a TODOS los pendientes, sin corte en 100.
  Future<List<ReportePlus>> pendientes() async {
    final lista = await _listarPaginado(kEstadoReportesPendientes,
        estadoAtencion: 'pendiente');
    lista.sort((a, b) => (a.creadoEn ?? DateTime(9999))
        .compareTo(b.creadoEn ?? DateTime(9999)));
    return lista;
  }

  /// Reportes Plus VENCIDOS (la ventana de 24 h cerró sin
  /// decisión): la materia prima de la sección plegada
  /// «Vencidos recientes (7 días)» de la bandeja
  /// (PLUS-IMPL-5, G2). La RPC filtra por estado; el
  /// recorte a 7 días lo hace la UI con
  /// [vencidosRecientesPlus]. Lanza si la RPC falla: el
  /// llamador de la sección lo tolera en silencio (la
  /// sección simplemente no se pinta).
  /// 1.42 (X3): pagina hasta agotar — los recientes se buscan
  /// entre TODOS los vencidos, no solo entre los 100 más
  /// viejos que traía la primera página FIFO.
  Future<List<ReportePlus>> vencidos() async {
    return _listarPaginado('vencido');
  }

  /// Reportes Plus CONFIRMADOS (para la línea propia de C5 en la
  /// 1.11.0). El llamador filtra por rango y tolera el fallo: si la
  /// RPC no acepta el estado o no hay red, la pantalla C5 muestra
  /// la línea Plus como «sin datos del servidor» en vez de inventar
  /// un número (el espejo local de ingresos_plus no existe en la app).
  /// Corrección panel 1.11 (ALTO): pagina hasta agotar. Antes era
  /// una sola llamada con límite 100 y al superar 100 confirmados
  /// en total, los meses viejos desaparecían del C5 en silencio
  /// (la pantalla contaba solo lo recibido).
  Future<List<ReportePlus>> confirmados() async {
    final todos = await _listarPaginado('confirmado');
    todos.sort((a, b) => (a.creadoEn ?? DateTime(9999))
        .compareTo(b.creadoEn ?? DateTime(9999)));
    return todos;
  }

  /// 1.42 INV-BANDEJA (ND8): reportes Plus RECHAZADOS, con la
  /// misma paginación que [confirmados] — la mitad que le
  /// faltaba a la lista «Decidido hoy» de la bandeja (los
  /// datos de los confirmados ya llegaban con [confirmados]).
  Future<List<ReportePlus>> rechazados() async {
    final todos = await _listarPaginado('rechazado');
    todos.sort((a, b) => (a.creadoEn ?? DateTime(9999))
        .compareTo(b.creadoEn ?? DateTime(9999)));
    return todos;
  }
}

/// Encola la decisión del dueño sobre un reporte (offline-first):
/// confirmar y rechazar son ops DISTINTAS según el contrato.
/// [montoCup] solo aplica al confirmar (por defecto, el monto
/// del reporte; la UI permite ajustarlo si la transferencia
/// difiere). Devuelve el op_uuid encolado.
Future<String> encolarDecisionPlus(
  LocalDb db, {
  required ReportePlus reporte,
  required bool confirmar,
  String? motivo,
  num? montoCup,
  required String opUuid,
}) async {
  // 1.42 INV-BANDEJA (F23): un identificador dañado se
  // rechaza AQUÍ, en el teléfono: encolar con reporte_id 0
  // viajaría a fallar en el servidor y la UI ya habría dicho
  // «Decisión encolada». Lanza ArgumentError; la UI además
  // ni ofrece los botones en ese caso.
  if (!idReportePlusValido(reporte.id)) {
    throw ArgumentError.value(
        reporte.id, 'reporte.id', 'identificador de reporte dañado');
  }
  // F1F-19: la defensa vive también en la capa de datos,
  // no solo en el diálogo — monto de confirmación válido
  // (incluido el monto por defecto del reporte) y motivo
  // obligatorio al rechazar.
  if (confirmar &&
      !montoConfirmacionPlusValido(montoCup ?? reporte.monto)) {
    throw ArgumentError.value(montoCup ?? reporte.monto, 'montoCup',
        'monto de confirmación Plus inválido');
  }
  if (!confirmar && (motivo == null || motivo.trim().isEmpty)) {
    throw ArgumentError.value(
        motivo, 'motivo', 'rechazar un reporte Plus exige motivo');
  }
  if (confirmar) {
    await db.queueOp(
      opUuid: opUuid,
      tipo: kTipoOpConfirmarPlus,
      payload: payloadConfirmarPlus(
        reporteId: reporte.reporteIdInt,
        montoCup: montoCup ?? reporte.monto,
        invitadoId: reporte.invitadoId,
      ),
    );
  } else {
    await db.queueOp(
      opUuid: opUuid,
      tipo: kTipoOpRechazarPlus,
      payload: payloadRechazarPlus(
        reporteId: reporte.reporteIdInt,
        motivo: motivo ?? '',
      ),
    );
  }
  return opUuid;
}

/// P-GES-50 (1.48): el estado de la op de decisión encolada
/// de UN reporte: en qué estado vive en la cola, qué se
/// decidió, con qué monto y qué error trae si lo trae. La
/// bandeja lo pinta en la fila de «Decidido hoy» y en el
/// bloqueo de la tarjeta — antes solo se sabía «hay op».
class EstadoOpReportePlus {
  /// Estado crudo de la op en la cola (pendiente | enviada |
  /// error | …).
  final String estado;

  /// true = confirmar, false = rechazar.
  final bool confirmar;

  /// Monto de la confirmación (null en rechazos).
  final num? monto;

  /// Error de la op, si la fila lo trae.
  final String? error;

  const EstadoOpReportePlus({
    required this.estado,
    required this.confirmar,
    this.monto,
    this.error,
  });

  bool get conError => estado == 'error' || (error?.isNotEmpty ?? false);

  /// La palabra del estado para la fila: «en camino»,
  /// «enviada» o «con error».
  String get palabra => conError
      ? 'con error'
      : (estado == 'enviada' ? 'enviada' : 'en camino');
}

/// P-GES-50 (1.48): mapa reporte_id → [EstadoOpReportePlus]
/// desde las filas crudas de la cola (solo ops de decisión
/// Plus). Función pura; un payload ilegible no aporta
/// entrada (no bloquea ni afirma nada).
Map<String, EstadoOpReportePlus> mapaOpsReportesPlus(
    List<Map<String, dynamic>> ops) {
  final mapa = <String, EstadoOpReportePlus>{};
  for (final op in ops) {
    final tipo = op['tipo'];
    if (tipo != kTipoOpConfirmarPlus &&
        tipo != kTipoOpRechazarPlus) {
      continue;
    }
    try {
      final payload = op['payload'];
      final p = payload is Map
          ? Map<String, dynamic>.from(payload)
          : (payload is String && payload.isNotEmpty
              ? Map<String, dynamic>.from(
                  jsonDecode(payload) as Map)
              : null);
      final rid = '${p?['reporte_id'] ?? ''}';
      if (rid.isEmpty) continue;
      final montoCrudo = p?['monto_cup'];
      mapa[rid] = EstadoOpReportePlus(
        estado: '${op['estado'] ?? 'pendiente'}',
        confirmar: tipo == kTipoOpConfirmarPlus,
        monto: montoCrudo is num ? montoCrudo : null,
        error: () {
          final e = '${op['error'] ?? ''}'.trim();
          return e.isEmpty ? null : e;
        }(),
      );
    } catch (_) {
      // Payload ilegible: no aporta entrada.
    }
  }
  return mapa;
}

/// Ids de reportes con una op de decisión ya encolada (pendiente
/// o en error, de cualquiera de los dos tipos): su tarjeta se
/// bloquea hasta que la sync resuelva (mismo criterio que
/// reservasConOpPendiente). Función pura sobre las filas crudas
/// de la cola. (P-GES-50: se deriva del mapa de ops, una sola
/// lectura del payload.)
Set<String> reportesPlusConOpPendiente(
        List<Map<String, dynamic>> ops) =>
    mapaOpsReportesPlus(ops).keys.toSet();

/// P-GES-50 (1.48): el total «Decidido hoy» SEPARADO por
/// dónde vive la verdad: lo ya confirmado/rechazado EN EL
/// SERVIDOR y lo decidido en esta sesión que sigue EN
/// CAMINO (encolado, aún no baja). Mezclarlos en una sola
/// cifra hacía pasar lo encolado por hecho. Puro.
({num servidor, num enCamino}) totalesDecididoHoyPlus({
  required List<ReportePlus> servidor,
  required List<({ReportePlus reporte, bool confirmado, num monto})>
      sesion,
}) {
  final vistos = <String>{};
  num enCamino = 0;
  for (final d in sesion) {
    if (d.confirmado && vistos.add(d.reporte.id)) enCamino += d.monto;
  }
  num enServidor = 0;
  for (final r in servidor) {
    if (r.estado != 'rechazado' && vistos.add(r.id)) {
      enServidor += r.monto;
    }
  }
  return (servidor: enServidor, enCamino: enCamino);
}
