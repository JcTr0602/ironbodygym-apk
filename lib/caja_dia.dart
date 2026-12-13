/// Gestión 1.48 · P-GES-25 (residuos F-CAJA-2): el cargador
/// ÚNICO de la Caja del día.
///
/// Una sola foto del día — espejo + cola + ventas — como
/// movimientos TIPADOS ([MovimientoCajaDia]), fusionados con
/// la llave pura `dedupeMovimientosCaja` de caja_reglas.dart
/// `(opUuid, subtipo)`: el suplemento de una inscripción vive
/// en la misma op que su pago (mismo uuid, subtipo distinto),
/// así que ni desaparece al sincronizar (cuando el espejo ya
/// trae las dos filas) ni se duplica (mientras la op sigue en
/// cola Y ya bajó al espejo).
///
/// Los totales se CUENTAN movimiento a movimiento por método
/// y moneda ([totalesCajaDia]): nunca por resta entre métodos.
///
/// Contrato de carga (P-GES-08): cada fuente se lee en su
/// propio try/catch y su fallo queda nombrado en
/// [FotoCajaDia.fallosPorSeccion] sin tumbar las demás; el
/// resultado es triestado `({bool ok, FotoCajaDia? data})` —
/// `ok == false` solo si NINGUNA fuente pudo leerse.
library;

import 'dart:convert';

import 'caja_reglas.dart';
import 'localdb.dart';
import 'negocio.dart';
import 'tiempo.dart';

/// Clase de movimiento de la Caja del día.
enum TipoMovimientoCajaDia { pago, pagoDiario, ventaSuplemento, ventaServicio }

/// De dónde salió el movimiento: la cola manda en la fusión
/// (la foto de la cola es la viva mientras el espejo no baja).
enum OrigenMovimientoCajaDia { espejo, cola }

/// Alcance de la «Caja de hoy»: todo el gym o solo lo mío.
enum AlcanceCajaDia { gym, tuya }

/// Un movimiento de dinero del día, ya normalizado: mismo
/// modelo para pagos, diarios, suplementos y servicios,
/// vengan del espejo o de la cola.
class MovimientoCajaDia {
  final TipoMovimientoCajaDia tipo;

  /// Subtipo de la llave de dedupe: distingue las DOS partes
  /// de una misma op (el pago y el suplemento de una
  /// inscripción comparten opUuid, no subtipo).
  final String subtipo;
  final String opUuid;
  final String metodo; // 'efectivo' | 'transferencia' | 'sin_clasificar' (1.50 A5a-28)
  final String moneda; // 'CUP' | 'USD'
  final double monto;
  final String fecha; // día de negocio Habana (yyyy-mm-dd)
  final int? telegramId; // responsable del dinero / registrador
  final int? clienteId;
  final String descripcion;
  final OrigenMovimientoCajaDia origen;

  const MovimientoCajaDia({
    required this.tipo,
    required this.subtipo,
    required this.opUuid,
    required this.metodo,
    required this.moneda,
    required this.monto,
    required this.fecha,
    required this.telegramId,
    required this.clienteId,
    required this.descripcion,
    required this.origen,
  });

  /// La fila que consume `dedupeMovimientosCaja`.
  Map<String, dynamic> aMapaDedupe() =>
      {'op_uuid': opUuid, 'subtipo': subtipo};
}

/// Foto del día: los movimientos fusionados y los fallos
/// POR SECCIÓN (P-GES-08: el error se nombra por fuente y
/// no sustituye el contenido bueno de las demás).
class FotoCajaDia {
  final String fecha;
  final List<MovimientoCajaDia> movimientos;
  final Map<String, Object> fallosPorSeccion;

  /// Movimientos que no pudieron valorarse: ops de la cola
  /// con JSON ilegible y, desde DIN2-3-03 (1.49), FILAS
  /// sueltas (espejo o cola) cuya valoración lanzó — se
  /// descartan sin tumbar su sección y se cuentan aquí.
  final int opsNoValoradas;

  /// DIN2-3-02 (1.49): ops de la cola valoradas con la
  /// TARIFA VIGENTE porque su payload no trae el importe
  /// congelado (ops legadas sin `monto`/`total`): si la
  /// tarifa cambió desde el cobro, su cifra en la foto es
  /// la de HOY, no la cobrada. La pantalla lo declara en
  /// vez de afirmar el total como exacto.
  final int opsConPrecioVigente;

  /// DIN2-3-19 (1.49): pagos por transferencia del día
  /// cuya conciliación está RECHAZADA (el dinero no llegó
  /// al banco) y que aun así cuentan en el total de
  /// transferencias de la foto — la conciliación es
  /// CONTROL, no contabilidad (diseño aprobado: la marca
  /// no mueve dinero; sacarlo de la caja es anular el
  /// pago). Lo que faltaba era la SEÑAL en la Caja.
  final int transferenciasRechazadas;

  const FotoCajaDia({
    required this.fecha,
    required this.movimientos,
    required this.fallosPorSeccion,
    required this.opsNoValoradas,
    this.opsConPrecioVigente = 0,
    this.transferenciasRechazadas = 0,
  });

  /// Todas las fuentes verificadas: solo entonces los
  /// totales de la foto se afirman como la caja del día.
  bool get completa => fallosPorSeccion.isEmpty;

  /// DIN2-3-04 (1.49): algún movimiento sin op_uuid — la
  /// decisión de la casa lo CONSERVA siempre (nunca se
  /// borra dinero por no poder deduplicarlo), pero sin
  /// llave no se pudo contrastar contra su posible
  /// gemelo: la foto no se afirma como exacta.
  bool get tieneMovimientosSinUuid =>
      movimientos.any((m) => m.opUuid.isEmpty);

  /// 1.50 A5a-28: movimientos cuyo método no se pudo
  /// clasificar (ausente o desconocido): no suman en los
  /// totales y la caja no se afirma cuadrada hasta
  /// regularizarlos.
  int get movimientosSinClasificar =>
      movimientosSinClasificarCajaDia(movimientos).length;

  List<String> get seccionesEnFallo => fallosPorSeccion.keys.toList();

  /// Totales CONTADOS de la foto entera (alcance gym).
  ({double efectivoCup, double transferenciaCup, double efectivoUsd, double transferenciaUsd})
      get totales => totalesCajaDia(movimientos);

  /// Totales CONTADOS para un alcance (Del gym / Tuya).
  ({double efectivoCup, double transferenciaCup, double efectivoUsd, double transferenciaUsd})
      totalesDe(AlcanceCajaDia alcance, int? miTelegramId) =>
          totalesCajaDia(
              filtrarAlcanceCajaDia(movimientos, alcance, miTelegramId));
}

/// Totales por método y moneda CONTADOS movimiento a
/// movimiento. Nunca por resta: cada movimiento suma a SU
/// método (el dinero es efectivo O transferencia, jamás
/// mixto) y a SU moneda.
({double efectivoCup, double transferenciaCup, double efectivoUsd, double transferenciaUsd})
    totalesCajaDia(List<MovimientoCajaDia> movimientos) {
  var efCup = 0.0, trCup = 0.0, efUsd = 0.0, trUsd = 0.0;
  for (final m in movimientos) {
    // DIN2-3-05: la moneda se juzga con el normalizador
    // canónico (LocalDb.monedaDe: solo 'USD' —en cualquier
    // capitalización— es USD; el resto, CUP), no con la
    // comparación exacta que mandaba un 'usd' a CUP... y
    // un 'USD ' con espacio también.
    // 1.50 A5a-28: lo sin clasificar NO suma ni como
    // efectivo ni como transferencia (ver
    // [movimientosSinClasificarCajaDia]).
    if (m.metodo == 'sin_clasificar') continue;
    if (LocalDb.monedaDe({'moneda': m.moneda}) == 'USD') {
      if (m.metodo == 'transferencia') {
        trUsd += m.monto;
      } else {
        efUsd += m.monto;
      }
    } else {
      if (m.metodo == 'transferencia') {
        trCup += m.monto;
      } else {
        efCup += m.monto;
      }
    }
  }
  return (
    efectivoCup: efCup,
    transferenciaCup: trCup,
    efectivoUsd: efUsd,
    transferenciaUsd: trUsd
  );
}

/// Filtro de alcance PURO: «Tuya» conserva solo los
/// movimientos cuyo responsable/registrador es el usuario.
List<MovimientoCajaDia> filtrarAlcanceCajaDia(
    List<MovimientoCajaDia> movimientos,
    AlcanceCajaDia alcance,
    int? miTelegramId) {
  if (alcance == AlcanceCajaDia.gym) return movimientos;
  if (miTelegramId == null) return const [];
  return [
    for (final m in movimientos)
      if (m.telegramId == miTelegramId) m,
  ];
}

/// Fusión cola + espejo consumiendo la llave pura de
/// P-GES-25: la cola va PRIMERA (su foto manda mientras el
/// espejo no baja) y `dedupeMovimientosCaja` decide qué
/// aparición se conserva por `(opUuid, subtipo)`.
List<MovimientoCajaDia> fusionarMovimientosCajaDia({
  required List<MovimientoCajaDia> deCola,
  required List<MovimientoCajaDia> deEspejo,
}) {
  final ordenados = [...deCola, ...deEspejo];
  final mapas = [for (final m in ordenados) m.aMapaDedupe()];
  final unicos = dedupeMovimientosCaja(mapas);
  final conservar = Set<Map<String, dynamic>>.identity()..addAll(unicos);
  return [
    for (var i = 0; i < ordenados.length; i++)
      if (conservar.contains(mapas[i])) ordenados[i],
  ];
}

/// DIN2-3-05 (1.49) dejó la regla única; 1.50 A5a-28 la
/// endurece: ausente/desconocido ya NO se clasifica como
/// efectivo ni como transferencia (ver [metodoCajaDiaDe]).
/// 1.50 A5a-28: clasificador de método de la caja del día.
/// Solo el texto EXPLÍCITO clasifica: 'efectivo' →
/// efectivo, 'transferencia' → transferencia; ausente o
/// desconocido → 'sin_clasificar' (nunca suma como efectivo
/// ni se pinta cuadrado; se enseña «sin dato/sin
/// clasificar» hasta regularizarse). Sustituye la caída
/// anterior (todo lo no-transferencia era efectivo en el
/// espejo y transferencia en otros caminos: la misma venta
/// valía distinto antes y después de sincronizar).
String metodoCajaDiaDe(Map<String, dynamic> f) {
  final m = '${f['metodo'] ?? ''}'.trim().toLowerCase();
  if (m == 'efectivo') return 'efectivo';
  if (m == 'transferencia') return 'transferencia';
  return 'sin_clasificar';
}

/// Movimientos sin clasificar de una foto (1.50 A5a-28).
List<MovimientoCajaDia> movimientosSinClasificarCajaDia(
        List<MovimientoCajaDia> movimientos) =>
    movimientos.where((m) => m.metodo == 'sin_clasificar').toList();

String _metodoDe(Map<String, dynamic> f) => metodoCajaDiaDe(f);

/// DIN2-3-02 (1.49) PURO: ¿esta op de la cola se valora
/// con la tarifa VIGENTE por no traer su importe
/// congelado en el payload? Espejo de la prioridad de
/// [montoCobradoCupOpConPrecios]: con `monto` (mensualidad
/// e inscripción) o `total` (diario) en el payload manda
/// lo cobrado; sin él, la valoración cae a
/// `preciosVigentes()` del momento de abrir la foto.
bool opDeColaSinMontoCongelado(
    String tipo, Map<String, dynamic> payload) {
  switch (tipo) {
    case 'pago_mensual':
    case 'pago':
    case 'mensual':
    case 'inscribir':
      return payload['monto'] == null;
    case 'pago_diario':
    case 'diario':
      return payload['total'] == null;
    case 'inscripcion_venta_suplemento':
      final c = payload['cliente'];
      return c is Map && c['monto'] == null;
    default:
      return false;
  }
}

/// Pago del espejo → movimiento. Null si está anulado
/// (marca propia o anulación viva en cola) o es de una
/// Cuenta a la Casa (la Casa no es cobrado, CAMPO-15 y
/// regla de la casa: su mensualidad no es dinero del día).
MovimientoCajaDia? movimientoPagoEspejoCajaDia(
  Map<String, dynamic> p, {
  required Set<int> anuladosEnCola,
  required Set<int> casas,
}) {
  if (esPagoAnulado(p, anuladosEnCola)) return null;
  if (esPagoCasa(p, casas)) return null;
  // DIN2-3-06: la cola omite importes ≤ 0; el espejo los
  // incluía y la foto cambiaba al sincronizar. Sin importe
  // no hay movimiento de dinero.
  final montoPagoEsp = (p['monto'] as num?)?.toDouble() ?? 0;
  if (montoPagoEsp <= 0) return null;
  return MovimientoCajaDia(
    tipo: TipoMovimientoCajaDia.pago,
    subtipo: 'pago',
    opUuid: '${p['op_uuid'] ?? ''}',
    metodo: _metodoDe(p),
    moneda: 'CUP',
    monto: montoPagoEsp,
    fecha: fechaNegocioHabana(p['fecha']),
    telegramId: LocalDb.normalizarTelegramId(
        p['telegram_user_id'] ?? p['registrado_por']),
    clienteId: (p['cliente_id'] as num?)?.toInt(),
    descripcion: 'Pago de mensualidad',
    origen: OrigenMovimientoCajaDia.espejo,
  );
}

/// Pago diario del espejo → movimiento (su método manda:
/// el diario por transferencia va a la cuenta del dueño).
MovimientoCajaDia movimientoDiarioEspejoCajaDia(Map<String, dynamic> d) {
  return MovimientoCajaDia(
    tipo: TipoMovimientoCajaDia.pagoDiario,
    subtipo: 'diario',
    opUuid: '${d['op_uuid'] ?? ''}',
    metodo: metodoCajaDiaDe(d),
    moneda: 'CUP',
    monto: (d['total'] as num?)?.toDouble() ?? 0,
    fecha: fechaNegocioHabana(d['fecha']),
    telegramId: LocalDb.normalizarTelegramId(d['registrado_por']),
    clienteId: (d['cliente_id'] as num?)?.toInt(),
    descripcion: 'Pago diario',
    origen: OrigenMovimientoCajaDia.espejo,
  );
}

/// Venta de suplemento del espejo → movimiento. El llamador
/// pasa las listas de `ventasSuplementosCup/Usd` (ya fuera
/// el fiado sin saldar); aquí se excluye la anulada y se
/// valora por su moneda con los totales canónicos.
MovimientoCajaDia? movimientoVentaSuplementoEspejoCajaDia(
    Map<String, dynamic> v,
    {Set<int> anuladasEnCola = const {}}) {
  if (esVentaSuplementoAnulada(v)) return null;
  // DIN2-3-07 (1.49): anulación viva en cola — la fila del
  // espejo sigue intacta hasta que el servidor la aplique
  // (la anulación de suplementos no marca la fila, a
  // diferencia de los diarios), así que la exclusión se
  // hace contra la cola, como con los pagos.
  final idVentaSup = (v['id'] as num?)?.toInt();
  if (idVentaSup != null && anuladasEnCola.contains(idVentaSup)) {
    return null;
  }
  final moneda = LocalDb.monedaDe(v);
  // DIN2-3-06: sin importe no hay movimiento (la cola ya
  // omitía los ≤ 0; el espejo no).
  final montoSupEsp = moneda == 'USD' ? totalVentaUsd(v) : totalVentaCup(v);
  if (montoSupEsp <= 0) return null;
  return MovimientoCajaDia(
    tipo: TipoMovimientoCajaDia.ventaSuplemento,
    subtipo: 'suplemento',
    opUuid: '${v['op_uuid'] ?? ''}',
    metodo: esVentaSuplementoTransferencia(v)
        ? 'transferencia'
        : 'efectivo',
    moneda: moneda,
    monto: montoSupEsp,
    fecha: fechaNegocioHabana(v['fecha']),
    telegramId: LocalDb.normalizarTelegramId(v['registrado_por']),
    clienteId: (v['cliente_id'] as num?)?.toInt(),
    descripcion: 'Venta de suplemento',
    origen: OrigenMovimientoCajaDia.espejo,
  );
}

/// Venta de servicio del espejo → movimiento, con el neteo
/// canónico: fuera los reversos y las originales reversadas
/// (el llamador pasa el conjunto de ids reversadas de TODO
/// el espejo) y fuera la Casa (precio 0, sin cobro).
MovimientoCajaDia? movimientoServicioEspejoCajaDia(
  Map<String, dynamic> v, {
  required Set<int> idsReversadas,
}) {
  if ((v['reverso_de'] as num?) != null) return null;
  final id = (v['id'] as num?)?.toInt();
  if (id != null && idsReversadas.contains(id)) return null;
  final casaV = v['casa'];
  if (casaV == 1 || casaV == true || casaV == '1') return null;
  // DIN2-3-06: sin importe no hay movimiento (la cola ya
  // omitía los ≤ 0; el espejo no).
  final montoServEsp = ((v['precio_unitario'] as num?)?.toDouble() ?? 0) *
      ((v['cantidad'] as num?)?.toDouble() ?? 0);
  if (montoServEsp <= 0) return null;
  return MovimientoCajaDia(
    tipo: TipoMovimientoCajaDia.ventaServicio,
    subtipo: 'servicio',
    opUuid: '${v['op_uuid'] ?? ''}',
    metodo: _metodoDe(v),
    moneda: 'CUP',
    monto: montoServEsp,
    fecha: fechaNegocioHabana(v['fecha']),
    // La gaveta es del RESPONSABLE del efectivo (regla de
    // cobradoHoyPorMetodo), no de quien registró la venta.
    telegramId: LocalDb.normalizarTelegramId(v['responsable_efectivo_id']) ??
        LocalDb.normalizarTelegramId(v['registrado_por']),
    clienteId: (v['cliente_id'] as num?)?.toInt(),
    descripcion: 'Venta de servicio',
    origen: OrigenMovimientoCajaDia.espejo,
  );
}

/// Movimientos de UNA op de la cola. [montoPago] es la
/// valoración canónica del pago de la op (la calcula el
/// cargador con `montoCobradoCupOpConPrecios`, que conoce
/// tarifas y Casa); el suplemento de una inscripción se
/// valora con `suplementoDeInscripcionVentaOp`, la misma
/// regla del motor. Una inscripción con venta produce DOS
/// movimientos con el mismo opUuid y subtipos distintos:
/// la pareja que la llave de dedupe protege.
/// 1.49 (A5a-18): la fecha de una op de la cola se derivaba
/// igual en el conversor de movimientos y en el cargador
/// (payload['fecha'], con caída a creada_ts si viene corta):
/// una sola derivación para que ambos no diverjan.
String fechaDeOpCajaDia(
    Map<String, dynamic> payload, Map<String, dynamic> op) {
  var fechaOp = (payload['fecha'] as String?) ?? '';
  if (fechaOp.length < 10) fechaOp = '${op['creada_ts'] ?? ''}';
  return fechaOp;
}

List<MovimientoCajaDia> movimientosDeOpColaCajaDia(
  Map<String, dynamic> op,
  Map<String, dynamic> payload, {
  required double montoPago,
}) {
  final tipo = '${op['tipo']}';
  final uuid = '${op['op_uuid'] ?? ''}';
  final tid = LocalDb.normalizarTelegramId(op['telegram_id']);
  final fecha = fechaNegocioHabana(fechaDeOpCajaDia(payload, op));
  final clienteId = (payload['cliente_id'] as num?)?.toInt();
  final salida = <MovimientoCajaDia>[];

  MovimientoCajaDia pago(double monto, String metodo, String desc) =>
      MovimientoCajaDia(
        tipo: TipoMovimientoCajaDia.pago,
        subtipo: 'pago',
        opUuid: uuid,
        metodo: metodo,
        moneda: 'CUP',
        monto: monto,
        fecha: fecha,
        telegramId: tid,
        clienteId: clienteId,
        descripcion: desc,
        origen: OrigenMovimientoCajaDia.cola,
      );

  switch (tipo) {
    case 'pago_mensual':
    case 'pago':
    case 'mensual':
    case 'inscribir':
      if (montoPago > 0) {
        salida.add(pago(montoPago, _metodoDe(payload), 'Pago de mensualidad'));
      }
    case 'inscripcion_venta_suplemento':
      if (montoPago > 0) {
        salida.add(pago(montoPago, _metodoDe(payload), 'Pago de inscripción'));
      }
      // El suplemento se cobra APARTE, en efectivo (D-04).
      final sup = suplementoDeInscripcionVentaOp(payload);
      if (sup > 0) {
        salida.add(MovimientoCajaDia(
          tipo: TipoMovimientoCajaDia.ventaSuplemento,
          subtipo: 'suplemento',
          opUuid: uuid,
          metodo: 'efectivo',
          moneda: 'CUP',
          monto: sup,
          fecha: fecha,
          telegramId: tid,
          clienteId: clienteId,
          descripcion: 'Suplemento de la inscripción',
          origen: OrigenMovimientoCajaDia.cola,
        ));
      }
    case 'venta_suplemento':
      final esFiado = payload['es_fiado'] == 1 || payload['es_fiado'] == true;
      if (!esFiado) {
        final moneda = LocalDb.monedaDe(payload);
        final monto =
            moneda == 'USD' ? totalVentaUsd(payload) : totalVentaCup(payload);
        if (monto > 0) {
          salida.add(MovimientoCajaDia(
            tipo: TipoMovimientoCajaDia.ventaSuplemento,
            subtipo: 'suplemento',
            opUuid: uuid,
            metodo: esVentaSuplementoTransferencia(payload)
                ? 'transferencia'
                : 'efectivo',
            moneda: moneda,
            monto: monto,
            fecha: fecha,
            telegramId: tid,
            clienteId: clienteId,
            descripcion: 'Venta de suplemento',
            origen: OrigenMovimientoCajaDia.cola,
          ));
        }
      }
    case 'saldar_fiado_suplemento':
      final monto = (payload['monto'] as num?)?.toDouble() ?? 0;
      if (monto > 0) {
        salida.add(MovimientoCajaDia(
          tipo: TipoMovimientoCajaDia.ventaSuplemento,
          subtipo: 'suplemento',
          opUuid: uuid,
          metodo: _metodoDe(payload),
          moneda: LocalDb.monedaDe(payload),
          monto: monto,
          fecha: fecha,
          telegramId: tid,
          clienteId: clienteId,
          descripcion: 'Saldo de fiado de suplemento',
          origen: OrigenMovimientoCajaDia.cola,
        ));
      }
    case 'venta_servicio':
      // DIN2-3-06 (1.49, MATIZADA): la valoración de la
      // cola se alinea con la canónica del motor y del
      // espejo — precio SOLO `precio_unitario` (sin el
      // fallback `precio`, que el espejo no conoce) y
      // cantidad con defecto 0 (el `?? 1` de la cola movía
      // el importe entero de una venta sin cantidad al
      // sincronizar: la foto cambiaba sola). El
      // suplemento forzado a efectivo CUP NO se toca: es
      // diseño D-04, no divergencia.
      final monto = ((payload['precio_unitario'] as num?)?.toDouble() ?? 0) *
          ((payload['cantidad'] as num?)?.toDouble() ?? 0);
      if (monto > 0) {
        salida.add(MovimientoCajaDia(
          tipo: TipoMovimientoCajaDia.ventaServicio,
          subtipo: 'servicio',
          opUuid: uuid,
          metodo: _metodoDe(payload),
          moneda: 'CUP',
          monto: monto,
          fecha: fecha,
          // DIN2-3-06: la gaveta es del RESPONSABLE del
          // efectivo si el payload lo trae (regla 1.15 V6
          // del pendiente), no siempre del autor de la op —
          // el espejo usa responsable_efectivo_id ??
          // registrado_por y la foto cambiaba de gaveta al
          // sincronizar.
          telegramId: LocalDb.normalizarTelegramId(
                  payload['responsable_efectivo_id']) ??
              tid,
          clienteId: clienteId,
          descripcion: 'Venta de servicio',
          origen: OrigenMovimientoCajaDia.cola,
        ));
      }
    case 'pago_diario':
      // DIN2-3-06: solo `total`, como el espejo y como el
      // productor (el payload de pago_diario siempre trae
      // total, nunca monto): el fallback `?? monto` valoraba
      // en cola lo que el espejo después leía como 0.
      final monto = (payload['total'] as num?)?.toDouble() ?? 0;
      if (monto > 0) {
        salida.add(MovimientoCajaDia(
          tipo: TipoMovimientoCajaDia.pagoDiario,
          subtipo: 'diario',
          opUuid: uuid,
          metodo: _metodoDe(payload),
          moneda: 'CUP',
          monto: monto,
          fecha: fecha,
          telegramId: tid,
          clienteId: clienteId,
          descripcion: 'Pago diario',
          origen: OrigenMovimientoCajaDia.cola,
        ));
      }
  }
  return salida;
}

/// 1.49 (DIN2-3-01): ¿la venta de un payload
/// `saldar_fiado_suplemento` ya figura saldada en el
/// espejo? Es el corte D-02 de la 1.23 (el de
/// `pendienteEntrega` en negocio.dart) aplicado a la
/// Caja del día: al saldar, la UI marca la fila espejo en
/// la misma transacción que encola la op
/// (LocalDb.marcarFiadoSaldado: es_fiado=0 y fecha del
/// cobro), así que el movimiento de ESPEJO ya trae este
/// dinero el día del cobro — pero la fila conserva el
/// op_uuid de la VENTA y la op de saldo trae el suyo: la
/// fusión por (opUuid, subtipo) no los deduplica y el
/// mismo cobro se contaba DOS veces. Sin fila en el
/// espejo, o si la venta sigue al fiado sin saldar, la
/// op aporta como siempre (su movimiento es el único
/// registro del cobro).
Future<bool> fiadoDeSaldoYaEnEspejo(
    Map<String, dynamic> payload) async {
  final ventaId = (payload['venta_id'] as num?)?.toInt();
  if (ventaId == null) return false;
  try {
    final filas = await LocalDb.instance
        .mirrorPorIds('ventas_suplementos', [ventaId]);
    if (filas.isEmpty) return false;
    return !esFiadoPendienteVenta(filas.first);
  } catch (_) {
    return false;
  }
}

/// EL cargador único de la Caja del día. Triestado de la
/// casa: `ok == false` (con `error`) solo si ninguna fuente
/// pudo leerse; con `ok == true`, la foto trae los fallos
/// por sección que hubiere y `completa` dice si los totales
/// se pueden afirmar enteros.
Future<({bool ok, FotoCajaDia? data, Object? error})> cargarCajaDia({
  String? fecha,
  int? soloTelegramId,
}) async {
  final dia = fecha ?? hoyHabanaIso();
  final fallos = <String, Object>{};
  final deEspejo = <MovimientoCajaDia>[];
  final deCola = <MovimientoCajaDia>[];
  var noValoradas = 0;
  // DIN2-3-02: ops valoradas con tarifa vigente (sin
  // importe congelado en su payload).
  var conPrecioVigente = 0;
  // DIN2-3-19: transferencias del día marcadas
  // rechazadas en conciliación (señal, no resta).
  var rechazadas = 0;
  final db = LocalDb.instance;

  var anulados = <int>{};
  var casas = <int>{};
  // DIN2-3-07 (1.49): anulaciones/reversos vivos en cola
  // (suplementos y servicios): sin fila optimista en el
  // espejo, la foto los netea desde la cola.
  var suplementosAnuladosEnCola = <int>{};
  var serviciosReversadosEnCola = <int>{};
  // 1.50 A5a-27: cada prelectura en SU try — antes las cuatro
  // compartían el de `fallos['pagos']` y un fallo auxiliar
  // (p. ej. los reversos de servicios) vaciaba la fuente
  // principal de pagos saltándose su bloque del espejo.
  // 1.50 A5a-23: cada FILTRO en su try — si uno falla, el
  // espejo de pagos se enseña igual omitiendo SOLO ese
  // filtro, con el fallo nombrado en la foto (aviso visible
  // de foto incompleta); antes el fallo de un filtro
  // vaciaba la sección entera de pagos.
  try {
    anulados = await db.pagosAnuladosEnCola();
  } catch (e) {
    fallos['filtro_anulados'] = e;
  }
  try {
    casas = await db.idsCuentasCasa();
  } catch (e) {
    fallos['filtro_casas'] = e;
  }
  try {
    suplementosAnuladosEnCola =
        await db.ventasSuplementosAnuladasEnCola();
  } catch (e) {
    fallos['suplementos'] = e;
  }
  try {
    serviciosReversadosEnCola = await db.serviciosReversadosEnCola();
  } catch (e) {
    fallos['servicios'] = e;
  }

  // DIN2-3-03 (1.49): la valoración es POR FILA, no solo
  // por sección — un cast que lance a mitad del bucle
  // (monto con tipo inesperado, fecha ilegible) abortaba la
  // sección ENTERA y sus movimientos válidos desaparecían
  // de los totales por UNA fila mala. Ahora la fila mala se
  // descarta y CUENTA en noValoradas (la pantalla ya avisa
  // de operaciones sin valorar); las demás filas de la
  // sección sobreviven. El try/catch de sección queda para
  // el fallo de la LECTURA misma.

  // -- Espejo: pagos del día.
  if (!fallos.containsKey('pagos')) {
    try {
      for (final p
          in await db.pagosDelDia(dia, soloTelegramId: soloTelegramId)) {
        try {
          final m = movimientoPagoEspejoCajaDia(p,
              anuladosEnCola: anulados, casas: casas);
          if (m != null) {
            deEspejo.add(m);
            // DIN2-3-19: la rechazada cuenta en el total
            // (control, no contabilidad) pero se CUENTA
            // aparte para la señal de la pantalla.
            if (m.metodo == 'transferencia' &&
                '${p['conciliacion'] ?? ''}'.trim() ==
                    'rechazada') {
              rechazadas++;
            }
          }
        } catch (_) {
          noValoradas++;
        }
      }
    } catch (e) {
      fallos['pagos'] = e;
    }
  }

  // -- Espejo: pagos diarios del día.
  try {
    // 1.49 (A5a-02, MATIZADA): sin filtro de entrenador la
    // lectura va por la ventana del día (mirrorPorFecha
    // filtra fino por fechaNegocioHabana, el mismo criterio
    // del bucle) en vez del espejo entero; con entrenador
    // manda la vía filtrada de siempre.
    final diarios = soloTelegramId == null
        ? await db.mirrorPorFecha('pagos_diarios', 'fecha', dia, dia)
        : await db.mirrorFiltrado(
            'pagos_diarios', {'registrado_por': soloTelegramId});
    for (final d in diarios) {
      try {
        if (fechaNegocioHabana(d['fecha']) != dia) continue;
        if (soloTelegramId != null &&
            LocalDb.normalizarTelegramId(d['registrado_por']) !=
                soloTelegramId) {
          continue;
        }
        final movDiario = movimientoDiarioEspejoCajaDia(d);
        // DIN2-3-06: sin importe no hay movimiento (la
        // cola ya omitía los ≤ 0; el espejo no).
        if (movDiario.monto <= 0) continue;
        deEspejo.add(movDiario);
      } catch (_) {
        noValoradas++;
      }
    }
  } catch (e) {
    fallos['diarios'] = e;
  }

  // -- Espejo: ventas de suplementos del día (CUP + USD, ya
  // sin el fiado sin saldar por los lectores canónicos).
  try {
    // 1.49 (A5a-02): solo el día — los lectores con ventana
    // devuelven el mismo conjunto que el filtro de abajo.
    final ventas = [
      ...await ventasSuplementosCup(diaDesde: dia, diaHasta: dia),
      ...await ventasSuplementosUsd(diaDesde: dia, diaHasta: dia),
    ];
    for (final v in ventas) {
      try {
        if (fechaNegocioHabana(v['fecha']) != dia) continue;
        if (soloTelegramId != null &&
            LocalDb.normalizarTelegramId(v['registrado_por']) !=
                soloTelegramId) {
          continue;
        }
        final m = movimientoVentaSuplementoEspejoCajaDia(v,
            anuladasEnCola: suplementosAnuladosEnCola);
        if (m != null) deEspejo.add(m);
      } catch (_) {
        noValoradas++;
      }
    }
  } catch (e) {
    fallos['suplementos'] = e;
  }

  // -- Espejo: ventas de servicios del día (neteadas).
  try {
    // 1.49 (A5a-02): las ventas se leen por la ventana del
    // día; el neteo de reversos sigue siendo GLOBAL (un
    // original de hoy revertido mañana se excluye igual),
    // pero su conjunto sale de la pasada SQL ligera de la
    // casa (idsOriginalesReversadasServicioVentas, 1.39
    // G-F-03) en vez de decodificar el espejo entero.
    // DIN2-3-07 (1.49): el conjunto incluye además las
    // reversadas SOLO en cola (el reverso aún no bajó al
    // espejo): la original sale de la foto ya, no al
    // sincronizar.
    final todas =
        await db.mirrorPorFecha('servicio_ventas', 'fecha', dia, dia);
    final reversadas = await db.idsOriginalesReversadasServicioVentas()
      ..addAll(serviciosReversadosEnCola);
    for (final v in todas) {
      try {
        if (fechaNegocioHabana(v['fecha']) != dia) continue;
        final m =
            movimientoServicioEspejoCajaDia(v, idsReversadas: reversadas);
        if (m == null) continue;
        if (soloTelegramId != null && m.telegramId != soloTelegramId) {
          continue;
        }
        deEspejo.add(m);
      } catch (_) {
        noValoradas++;
      }
    }
  } catch (e) {
    fallos['servicios'] = e;
  }

  // -- Cola: ops vivas del día (la fusión deduplica contra
  // el espejo por (opUuid, subtipo)).
  try {
    final precios = await preciosVigentes();
    for (final op in await db.pendingOpsLectura()) {
      if (soloTelegramId != null &&
          LocalDb.normalizarTelegramId(op['telegram_id']) !=
              soloTelegramId) {
        continue;
      }
      Map<String, dynamic> payload;
      try {
        payload = jsonDecode(op['payload'] as String) as Map<String, dynamic>;
      } catch (_) {
        noValoradas++;
        continue;
      }
      // DIN2-3-03 (1.49): valoración por op — un cast del
      // payload que lance no aborta la cola entera.
      try {
        if (fechaNegocioHabana(fechaDeOpCajaDia(payload, op)) != dia) {
          continue;
        }
        final tipo = '${op['tipo']}';
        // 1.49 (DIN2-3-01): corte D-02 — el saldo de un
        // fiado cuya venta ya figura saldada en el espejo
        // NO aporta desde la cola: el movimiento de espejo
        // de la venta (con la fecha del cobro) ya lo trae
        // y los uuids distintos impedían deduplicarlo.
        if (tipo == 'saldar_fiado_suplemento' &&
            await fiadoDeSaldoYaEnEspejo(payload)) {
          continue;
        }
        var montoPago = 0.0;
        if (tipo == 'pago_mensual' ||
            tipo == 'pago' ||
            tipo == 'mensual' ||
            tipo == 'inscribir' ||
            tipo == 'inscripcion_venta_suplemento') {
          montoPago = await montoCobradoCupOpConPrecios(op, precios);
          // DIN2-3-02: sin importe congelado, la cifra
          // salió de la tarifa de hoy — se cuenta.
          if (opDeColaSinMontoCongelado(tipo, payload)) {
            conPrecioVigente++;
          }
        }
        deCola.addAll(movimientosDeOpColaCajaDia(op, payload,
            montoPago: montoPago));
      } catch (_) {
        noValoradas++;
      }
    }
  } catch (e) {
    fallos['cola'] = e;
  }

  // 1.50 A5a-27: fuera el conteo mágico `>= 5` — `ok:false`
  // solo si cayeron TODAS las fuentes (el contrato del
  // cargador: con alguna fuente viva hay foto, con sus
  // fallos por sección declarados).
  const fuentes = ['pagos', 'diarios', 'suplementos', 'servicios', 'cola'];
  if (fuentes.every(fallos.containsKey)) {
    return (ok: false, data: null, error: fallos.values.first);
  }
  final foto = FotoCajaDia(
    fecha: dia,
    movimientos:
        fusionarMovimientosCajaDia(deCola: deCola, deEspejo: deEspejo),
    fallosPorSeccion: fallos,
    opsNoValoradas: noValoradas,
    opsConPrecioVigente: conPrecioVigente,
    transferenciasRechazadas: rechazadas,
  );
  return (ok: true, data: foto, error: null);
}
