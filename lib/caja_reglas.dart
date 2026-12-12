/// Gestión 1.48 · Familia F-CAJA: reglas puras de Administración,
/// arqueo y caja (P-GES-17…30). Sin Flutter: testeables en unidad.
///
/// Cada función nace de una pieza de
/// `~/workspace/cola-123/gestion_siguiente/LISTA.md` (la cita manda)
/// y las pantallas la consumen en vez de re-derivar la regla.
library;

/// P-GES-17: veredicto honesto de la sección de Cobros.

/// 1.49 (A5c-07): parseo del monto tecleado en las superficies
/// de liquidar — la coma decimal se normaliza a punto antes de
/// parsear, la expresión que arqueo y las dos hojas repetían
/// en cada sitio. Pura: mismo resultado para cada entrada.
double? parsearMontoTecleado(String texto) =>
    double.tryParse(texto.replaceAll(',', '.'));

/// 1.49 (A5c-07): formato del importe sembrado en el campo de
/// entregado (entero sin decimales; con decimales, dos) — la
/// expresión que _fmtEntregado/_fmt repetían e inlineaban en
/// el selector y en _cargar. Pura: misma salida para cada valor.
String fmtMontoTecleado(double v) =>
    v.toStringAsFixed(v == v.roundToDouble() ? 0 : 2);

enum VeredictoCobros { cuadrado, pendiente, sinAplicar, sinVerificar }

/// «Todo cuadrado» SOLO cuando es verdad: sin pendientes, sin
/// «Recogido sin aplicar» en NINGUNA moneda (CUP o USD) y con
/// todas las fuentes verificadas (contrato P-GES-08). Un recogido
/// sin aplicar en USD bloquea el titular de éxito igual que en CUP.
VeredictoCobros veredictoCobros({
  required double pendienteCup,
  required double pendienteUsd,
  required double sinAplicarCup,
  required double sinAplicarUsd,
  required bool fuentesVerificadas,
}) {
  if (!fuentesVerificadas) return VeredictoCobros.sinVerificar;
  // DIN2-3-10 (1.49): un pendiente NEGATIVO tampoco es
  // «cuadrado»: es una sobre-entrega sin explicar y no
  // puede compensar en silencio un faltante posterior.
  if (pendienteCup > 0 ||
      pendienteUsd > 0 ||
      pendienteCup < -0.01 ||
      pendienteUsd < -0.01) {
    return VeredictoCobros.pendiente;
  }
  if (sinAplicarCup > 0 || sinAplicarUsd > 0) {
    return VeredictoCobros.sinAplicar;
  }
  return VeredictoCobros.cuadrado;
}

/// P-GES-19 + titular de decisión nº 12: entregado CERO con
/// pendiente positivo es IMPOSIBLE (se bloquea, no hay caso
/// legítimo). Devuelve el motivo de rechazo o null si vale.
String? motivoEntregadoInvalido({
  required double entregado,
  required double esperado,
}) {
  if (!entregado.isFinite) return 'El importe entregado no es válido.';
  if (entregado < 0) return 'El importe entregado no puede ser negativo.';
  if (entregado == 0 && esperado > 0) {
    return 'No se puede entregar 0 con '
        '${esperado.toStringAsFixed(2)} pendiente: '
        'registra el importe realmente entregado.';
  }
  if (entregado - esperado > 0.01) {
    return 'Lo entregado no puede superar lo esperado.';
  }
  return null;
}

/// P-GES-20 · CAMPO-15 dicho en pantalla: el dueño que cobra su
/// PROPIO efectivo nunca genera «pendiente a entregar».
const String kTextoCampo15 =
    'Si el cobro lo hizo el dueño con su propio efectivo, no genera '
    'pendiente a entregar (CAMPO-15): ese dinero ya está en su caja.';

/// P-GES-21: un importe del historial que falta NUNCA se convierte
/// en 0: ausente es ausente (null), y se pinta «sin dato».
double? montoHistorial(Object? valor) {
  if (valor == null) return null;
  if (valor is num) return valor.isFinite ? valor.toDouble() : null;
  final t = '$valor'.trim().replaceAll('.', '').replaceAll(',', '.');
  if (t.isEmpty) return null;
  final n = double.tryParse(t);
  return (n != null && n.isFinite) ? n : null;
}

/// P-GES-21: estado de una liquidación del historial. Un estado
/// desconocido o anulado JAMÁS se pinta «Liquidado».
String etiquetaEstadoLiquidacion(String? estado) {
  switch ((estado ?? '').trim().toLowerCase()) {
    case 'liquidado':
    case 'completa':
    case 'completo':
      return 'Liquidado';
    case 'parcial':
      return 'Parcial';
    case 'anulado':
    case 'anulada':
      return 'Anulado';
    case 'en_cola':
    case 'encolada':
    case 'pendiente':
      return 'En cola';
    default:
      return 'Estado por revisar';
  }
}

/// P-GES-21: cuánto falta en una liquidación parcial; null si el
/// dato no permite decirlo (nunca un 0 inventado).
double? faltaLiquidacion({double? esperado, double? entregado}) {
  if (esperado == null || entregado == null) return null;
  final f = esperado - entregado;
  return f > 0 ? f : 0;
}

/// DIN2-3-15 (1.49) PURO: ¿la variación de un precio es
/// tan grande que huele a dígito de más (o de menos)?
/// ×3 o ÷3 contra el vigente: el autoguardado pide
/// confirmación expresa antes de que esa tarifa rija
/// todos los cobros nuevos del gimnasio. Sin precio
/// anterior no hay variación que juzgar.
bool variacionPrecioGrande({
  required double? anterior,
  required double nuevo,
}) {
  if (anterior == null || anterior <= 0) return false;
  return nuevo >= anterior * 3 || nuevo <= anterior / 3;
}

/// P-GES-24: la resolución de una diferencia nace SIN elegir
/// (null); el primario queda deshabilitado hasta elegir una.
bool resolucionDiferenciaElegida(String? resolucion) =>
    resolucion != null && resolucion.trim().isNotEmpty;

/// P-GES-26: tras guardar, el valor APLICADO se verifica contra
/// lo pedido; si difiere, el guardado NO se da por bueno.
bool valorGuardadoVerificado({
  required Object? esperado,
  required Object? leido,
}) =>
    esperado != null && '$esperado' == '$leido';

/// P-GES-28: teléfono de transferencia = 8 dígitos, con o sin el
/// prefijo 53. Devuelve los 8 dígitos o null si no valida.
String? telefonoTransferenciaValido(String? crudo) {
  var d = (crudo ?? '').replaceAll(RegExp(r'\D'), '');
  if (d.length == 10 && d.startsWith('53')) d = d.substring(2);
  return d.length == 8 ? d : null;
}

/// P-GES-28: tarjeta bancaria cubana = 16 dígitos (con o sin
/// espacios/guiones). Devuelve los dígitos o null.
String? tarjetaValida(String? cruda) {
  final d = (cruda ?? '').replaceAll(RegExp(r'\D'), '');
  return d.length == 16 ? d : null;
}

/// P-GES-29: el pago diario NUNCA nace en un precio de reserva:
/// «Registrar» solo se habilita con la tarifa vigente CARGADA
/// (un monto finito > 0 leído de ajustes).
bool pagoDiarioListo(double? precioCargado) =>
    precioCargado != null && precioCargado.isFinite && precioCargado > 0;

/// P-GES-25: dedupe de movimientos de la Caja del día por
/// `(opUuid, subtipo)`: el suplemento de una inscripción vive en
/// la cola Y en el espejo tras sincronizar — sin esta llave el
/// movimiento desaparece al sincronizar o se cuenta dos veces.
/// Conserva la PRIMERA aparición (la foto de la cola manda
/// mientras no hay espejo) y el orden.
List<Map<String, dynamic>> dedupeMovimientosCaja(
    List<Map<String, dynamic>> movimientos) {
  final vistos = <String>{};
  final salida = <Map<String, dynamic>>[];
  for (final m in movimientos) {
    final uuid = '${m['op_uuid'] ?? m['opUuid'] ?? ''}';
    final subtipo = '${m['subtipo'] ?? ''}';
    // Sin uuid no hay llave fiable: el movimiento se conserva
    // (nunca se borra dinero por no poder deduplicarlo).
    if (uuid.isEmpty) {
      salida.add(m);
      continue;
    }
    if (vistos.add('$uuid|$subtipo')) salida.add(m);
  }
  return salida;
}

/// P-GES-25: por qué una fila de la pantalla de cobrar NO
/// se puede cobrar desde la fila (null = se puede cobrar).
/// La fila lo DICE con este motivo en vez de limitarse a
/// esconder el botón: Casa (no cobra mensualidad), pausa
/// (no se cobra mientras dura) y protegido (su cobro va
/// desde la ficha, no desde la vista general). El orden es
/// el de la propia fila: sin ficha no hay nada que juzgar.
String? motivoNoCobrableFila({
  required bool tieneId,
  required bool protegido,
  required bool esCasa,
  required bool enPausa,
}) {
  if (!tieneId) return 'Sin ficha válida: no se puede cobrar desde esta fila.';
  if (protegido) return 'Cliente protegido: el cobro va desde su ficha.';
  if (esCasa) return 'Cuenta a la Casa: no cobra mensualidad.';
  if (enPausa) return 'En pausa: no se cobra mientras dura la pausa.';
  return null;
}

/// P-GES-30: resumen previo a compartir la exportación — nombra
/// hojas, totales y lo excluido ANTES de compartir nada.
String resumenExportacion({
  required int hojas,
  required int filas,
  required int excluidos,
  required bool incluyeNomina,
}) {
  final partes = <String>[
    '$hojas hojas · $filas filas',
    if (!incluyeNomina) 'sin nómina',
    if (excluidos > 0) '$excluidos excluidos',
  ];
  return partes.join(' · ');
}
