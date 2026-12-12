/// Motor único de precio de cobro (Bloque 2 NÚCLEO, 1.10.0, Argón
/// AMARILLO ajustes 2, 4 y 5).
///
/// REGLA: D1–D3/D5 son insumos de ESTA función, nunca if/else sueltos
/// en la pantalla de Cobro. La pantalla de Cobro (diálogo de pago)
/// llama a [calcularPrecioCobro] (pura, testeable) con los datos ya
/// cargados, o a [precioCobroParaCliente] (carga la especial +
/// precios y luego llama a la pura).
///
/// Precedencia cerrada (ajuste 2 + respuesta 1 de Argón):
///   Casa (0) > especial vigente del cliente para ese método Y ese
///   periodo > MIN(menores, Oferta) > estándar global.
///
/// Fase A 2026-10-25 (MIN): entre precio de menor y precio de
/// oferta rige el MENOR de los dos. Antes el escalón menores
/// devolvía 1500 sin mirar la oferta: un menor con Oferta 50%
/// (1000) pagaba 1500. Ahora, si hay oferta y es más barata,
/// rige la oferta (escalón 'oferta'); si la oferta es más cara
/// que la tarifa de menores, rige menores. Sin oferta, menores
/// como siempre.
/// - Método en null en la especial → cae al siguiente escalón
///   (menores/Oferta), NUNCA directo al estándar.
/// - Especial vencida (hoy_habana > vigente_hasta) o aún no vigente
///   → NO pre-rellena + aviso no bloqueante, y se sigue evaluando.
/// - Casa con especial → rige Casa (0) + aviso.
/// - Menores con especial → rige la especial + aviso.
/// - Periodo cruzado (especial mensual, cobro semanal) → la especial
///   NO aplica (el periodo debe coincidir).
/// - Tipos personalizados (Oferta): el diálogo los resuelve con su
///   propio monto y NO pasa por aquí; si un llamador pasa
///   [montoOferta], ese es el escalón Oferta de la cadena. En
///   producción ningún llamador pasa [montoOferta] (1.19, Argón):
///   la oferta se aplica eligiendo ese TipoPago en el diálogo,
///   no reenviando el monto. Desde la 1.24 (decisión de Jc
///   2026-11-04) el diálogo tampoco preselecciona la oferta para
///   menores: tipoInicialPago abre siempre en la tarifa de
///   menores (1500). Los caminos sin diálogo (atrasados,
///   renovación rápida, mensajes) cobran la tarifa base del
///   menor (1500), no la promoción puntual.
///
/// El monto devuelto es UNITARIO (por periodo); el diálogo multiplica
/// por meses solo en mensual/menores, como siempre.
library;

import 'negocio.dart'
    show esCuentaCasa, esMenor, fmtMonto, preciosVigentes;
import 'tarifa_especial.dart';
import 'tiempo.dart';

/// P-GES-02 (1.48): el precio NO se puede calcular porque
/// falta una clave de ajustes (o el periodo/método no se
/// reconoce). Antes el motor caía a literales viejos
/// (2000/1500/2500/600/1200) y cobraba con un precio
/// inventado en silencio; ahora la vía que lo reciba se
/// bloquea y lo dice. NUNCA se cobra con un importe de
/// reserva.
class PrecioNoDisponible implements Exception {
  /// Clave que falta o es inválida ('mensual', 'menores',
  /// 'transfer', 'semanal', 'quincenal', 'periodo:…',
  /// 'metodo:…', 'oferta', 'tarifa_especial').
  final String clave;
  const PrecioNoDisponible(this.clave);
  @override
  String toString() =>
      'Precio no disponible: falta la tarifa «$clave» en los ajustes. '
      'No se cobra con un precio inventado: configúrala en Administración.';
}

/// P-GES-02: lee una clave EXIGIDA del mapa de precios: debe
/// existir, ser finita y > 0; si no, [PrecioNoDisponible].
double _exigirPrecio(Map<String, double> precios, String clave) {
  final v = precios[clave];
  if (v == null || !v.isFinite || v <= 0) {
    throw PrecioNoDisponible(clave);
  }
  return v;
}

/// P-GES-03: cómo se nombra el escalón que de verdad rigió
/// tras caer de la especial, para que el aviso no mienta
/// («se aplica tarifa normal» solo si el escalón ES el
/// estándar).
String _fraseEscalonSiguiente(String escalon) {
  switch (escalon) {
    case 'estandar':
      return 'se aplica la tarifa normal';
    case 'menores':
      return 'se aplica la tarifa de menores';
    case 'oferta':
      return 'se aplica la oferta';
    case 'especial':
      return 'se aplica la tarifa especial';
    default:
      return 'se aplica la tarifa vigente';
  }
}

/// Escalón que decidió el precio.
class PrecioCobro {
  /// Monto unitario en CUP (0 para Casa).
  final double monto;

  /// 'casa' | 'especial' | 'menores' | 'oferta' | 'estandar'.
  final String escalon;

  /// Avisos NO bloqueantes para mostrar junto al precio
  /// (especial vencida, rige Casa, rige la especial...).
  final List<String> avisos;

  const PrecioCobro(this.monto, this.escalon, [this.avisos = const []]);
}

/// 1.15 (M1c-01): ¿la especial está vigente en [hoy]? Misma lógica
/// de fechas que el escalón 2 de [calcularPrecioCobro]: sin fecha
/// de inicio, vigente; sin fecha de fin, sin vencimiento.
bool _especialVigente(Map<String, dynamic> especial, String hoy) {
  // Comparación solo por día (FIN-11 de Argón, 1.20).
  // DIN2-5-15 (1.49): el día sale de diaHabanaDeSelloTarifa
  // (parseo + día de La Habana), no del truncado a 10
  // caracteres: un sello UTC de madrugada habanera cuenta
  // por SU día, el mismo que pinta la revisión T14.
  final desde = diaHabanaDeSelloTarifa(especial['vigente_desde']);
  if (desde.isNotEmpty && hoy.compareTo(desde) < 0) return false;
  final hasta = diaHabanaDeSelloTarifa(especial['vigente_hasta']);
  if (hasta.isNotEmpty && hoy.compareTo(hasta) > 0) {
    return false;
  }
  return true;
}

/// Función pura: toda la precedencia, sin tocar la BD (testeable).
PrecioCobro calcularPrecioCobro({
  required String periodo,
  required String metodo,
  required bool esCasa,
  required bool esMenor,
  required Map<String, double> precios,
  Map<String, dynamic>? especial,
  double? montoOferta,
  required String hoyHabana,
}) {
  // 1. Casa: precio 0 aunque haya especial (con aviso si la hay).
  if (esCasa) {
    final avisos = <String>[];
    // 1.15 (M1c-01): el aviso solo si la especial regiría (mismo
    // periodo y vigente); una especial de otro periodo, aún no
    // vigente o vencida no cambia nada y no debe alarmar.
    if (especial != null &&
        '${especial['periodo'] ?? ''}' == periodo &&
        _especialVigente(especial, hoyHabana)) {
      avisos.add('Es Casa y tiene tarifa especial: rige Casa (0 CUP)');
    }
    return PrecioCobro(0, 'casa', avisos);
  }

  // 2. Especial: exige periodo + método + fechas, todo a la vez.
  if (especial != null && '${especial['periodo'] ?? ''}' == periodo) {
    // FIN-11 de Argón (1.20): las fechas se comparan solo por
    // día, igual que estadoRevisionTarifa.
    // DIN2-5-15 (1.49): el día es el de LA HABANA del sello
    // (diaHabanaDeSelloTarifa), no sus 10 primeros
    // caracteres: con `2026-12-01T02:30Z` la revisión decía
    // «vencida» el 30-nov (su día habanero) y el motor la
    // aplicaba hasta el 1-dic — dos relojes para la misma
    // vigencia. Sello ilegible → '' (sin fecha), como en
    // la revisión.
    final desde = diaHabanaDeSelloTarifa(especial['vigente_desde']);
    final hastaCruda = especial['vigente_hasta'];
    final hasta = diaHabanaDeSelloTarifa(hastaCruda);
    final hastaTxt = hasta.isEmpty ? null : hasta;
    if (desde.isNotEmpty && hoyHabana.compareTo(desde) < 0) {
      // P-GES-03: el aviso nombra el escalón que DE VERDAD
      // rigió, no «tarifa normal» por defecto.
      final sig = _siguienteEscalon(
          precios: precios,
          periodo: periodo,
          metodo: metodo,
          esMenor: esMenor,
          montoOferta: montoOferta);
      return PrecioCobro(sig.monto, sig.escalon, [
        'Especial aún no vigente (desde $desde) · '
            '${_fraseEscalonSiguiente(sig.escalon)}',
        ...sig.avisos,
      ]);
    }
    if (hastaTxt != null && hoyHabana.compareTo(hastaTxt) > 0) {
      // P-GES-03: ídem — con un menor, tras vencer la especial
      // rige la tarifa de MENORES, no la «normal».
      final sig = _siguienteEscalon(
          precios: precios,
          periodo: periodo,
          metodo: metodo,
          esMenor: esMenor,
          montoOferta: montoOferta);
      return PrecioCobro(sig.monto, sig.escalon, [
        'Especial vencida el $hastaTxt · '
            '${_fraseEscalonSiguiente(sig.escalon)}',
        ...sig.avisos,
      ]);
    }
    // DIN2-5-19 (1.49): un método NO reconocido no cae al
    // monto de efectivo en el escalón especial — el escalón
    // estándar ya lanzaba `metodo:…` (P-GES-02) y la especial
    // cobraba 2000 en vez de 2500 en silencio si un llamador
    // pasaba un método corrupto. Los métodos válidos no
    // cambian; el fail-open de CONFIGURACIÓN del diálogo
    // (metodosAceptadosEfectivos, decisión del panel 1.14)
    // queda intacto: esto es solo el motor.
    final double? montoMetodo;
    if (metodo == 'transferencia') {
      montoMetodo =
          (especial['monto_transferencia'] as num?)?.toDouble();
    } else if (metodo == 'efectivo') {
      montoMetodo = (especial['monto_efectivo'] as num?)?.toDouble();
    } else {
      throw PrecioNoDisponible('metodo:$metodo');
    }
    if (montoMetodo != null) {
      // P-GES-02: invariante — una especial con monto no
      // finito o ≤ 0 no se cobra: es un precio no disponible.
      if (!montoMetodo.isFinite || montoMetodo <= 0) {
        throw const PrecioNoDisponible('tarifa_especial');
      }
      final avisos = <String>[];
      if (esMenor) {
        // P-GES-03: el aviso de menores dice la DIFERENCIA
        // contra su tarifa, no solo que rige la especial.
        final tarifaMenores = precios['menores'];
        if (tarifaMenores != null &&
            tarifaMenores.isFinite &&
            tarifaMenores > 0) {
          final dif = montoMetodo - tarifaMenores;
          avisos.add('Tiene menores y especial: rige la especial '
              '(${fmtMonto(montoMetodo)} CUP frente a '
              '${fmtMonto(tarifaMenores)} CUP de menores: '
              '${dif == 0 ? 'sin diferencia' : 'diferencia de ${fmtMonto(dif.abs())} CUP'})');
        } else {
          avisos.add('Tiene menores y especial: rige la especial');
        }
      }
      return PrecioCobro(montoMetodo, 'especial', avisos);
    }
    // P-GES-03: método sin monto en la especial → cae al
    // siguiente escalón CON AVISO (antes caía «sin aviso» por
    // diseño escrito: el silencio era el defecto).
    final sig = _siguienteEscalon(
        precios: precios,
        periodo: periodo,
        metodo: metodo,
        esMenor: esMenor,
        montoOferta: montoOferta);
    return PrecioCobro(sig.monto, sig.escalon, [
      'La tarifa especial no tiene monto para '
          '${metodo == 'transferencia' ? 'transferencia' : 'efectivo'}: '
          '${_fraseEscalonSiguiente(sig.escalon)}',
      ...sig.avisos,
    ]);
  }

  return _siguienteEscalon(
      precios: precios,
      periodo: periodo,
      metodo: metodo,
      esMenor: esMenor,
      montoOferta: montoOferta);
}

PrecioCobro _siguienteEscalon({
  required Map<String, double> precios,
  required String periodo,
  required String metodo,
  required bool esMenor,
  double? montoOferta,
  List<String> avisos = const [],
}) {
  // P-GES-02: la oferta explícita del llamador también pasa
  // la invariante (finita y > 0); una oferta inválida no se
  // cobra en silencio.
  if (montoOferta != null &&
      (!montoOferta.isFinite || montoOferta <= 0)) {
    throw const PrecioNoDisponible('oferta');
  }
  // 3. Menores (solo aplica al periodo mensual). Fase A (MIN):
  // si hay oferta, rige el menor de ambos precios.
  if (esMenor && periodo == 'mensual') {
    // P-GES-02: sin literal 1500 — la clave 'menores' se exige.
    final menor = _exigirPrecio(precios, 'menores');
    if (montoOferta != null && montoOferta < menor) {
      return PrecioCobro(montoOferta, 'oferta', [
        ...avisos,
        // P-GES-03: la diferencia contra la tarifa de menores
        // va DENTRO del aviso.
        'Oferta más barata que la tarifa de menores: rige la '
            'oferta (${fmtMonto(montoOferta)} CUP frente a '
            '${fmtMonto(menor)} CUP de menores)',
      ]);
    }
    return PrecioCobro(menor, 'menores', avisos);
  }
  // 4. Oferta (monto personalizado explícito del llamador).
  if (montoOferta != null) {
    return PrecioCobro(montoOferta, 'oferta', avisos);
  }
  // 5. Estándar global. P-GES-02: periodo o método no
  // reconocidos → PrecioNoDisponible (antes lo desconocido
  // caía a «mensual» con el literal 2000 y se cobraba un
  // precio inventado); cada clave se exige, sin literales.
  final double std;
  if (periodo == 'semanal') {
    std = _exigirPrecio(precios, 'semanal');
  } else if (periodo == 'quincenal') {
    std = _exigirPrecio(precios, 'quincenal');
  } else if (periodo == 'mensual') {
    if (metodo == 'transferencia') {
      std = _exigirPrecio(precios, 'transfer');
    } else if (metodo == 'efectivo') {
      std = _exigirPrecio(precios, 'mensual');
    } else {
      throw PrecioNoDisponible('metodo:$metodo');
    }
  } else {
    throw PrecioNoDisponible('periodo:$periodo');
  }
  return PrecioCobro(std, 'estandar', avisos);
}

/// Carga todo lo que necesita la pura y la llama.
///
/// [cliente] es la fila del espejo (map con cuenta_casa, carnet...).
/// Q2 (Argón precios, 1.20): la columna legacy
/// tarifa_especial_transferencia YA NO se lee aquí — migró a
/// filas seed_legacy_<id> de tarifa_especial (siembra del
/// servidor + siembra local sembrarTarifasLegacy), así que la
/// especial de un cliente legacy llega por tarifaActivaPara
/// como cualquier otra.
Future<PrecioCobro> precioCobroParaCliente({
  required Map<String, dynamic> cliente,
  required String periodo,
  required String metodo,
  Map<String, double>? precios,
  // Fase A 2026-10-25 (MIN): oferta mensual vigente que el
  // llamador conozca (p. ej. una Oferta 50%): si es más barata
  // que la tarifa de menores, rige ella. Sin oferta, null.
  double? montoOferta,
}) async {
  final pr = precios ?? await preciosVigentes();
  final clienteId = (cliente['id'] as num?)?.toInt() ?? 0;
  // DIN2-5-22 (1.49): Casa con el lector TOLERANTE de la
  // casa (esCuentaCasa: 1/true/'1'), el mismo del embudo
  // real de cobro — la comparación estricta dejaba pasar
  // una Casa marcada como '1' por esta ruta de listas.
  final esCasa = esCuentaCasa(cliente);
  final menor = esMenor(cliente['carnet']?.toString());
  Map<String, dynamic>? especial;
  if (clienteId > 0) {
    especial = await tarifaActivaPara(clienteId, periodo);
  }
  return calcularPrecioCobro(
    periodo: periodo,
    metodo: metodo,
    esCasa: esCasa,
    esMenor: menor,
    precios: pr,
    especial: especial,
    montoOferta: montoOferta,
    hoyHabana: hoyHabanaIso(),
  );
}

/// 1.28 (M4-A2): gemela SINcrónica de [precioCobroParaCliente]
/// para listas: la tarifa especial llega YA resuelta en lote
/// ([especial], vía `tarifasActivasPorCliente`) y los precios
/// vigentes se cargan una sola vez. Misma cascada de precio,
/// cero consultas por cliente.
PrecioCobro precioCobroConEspecial({
  required Map<String, dynamic> cliente,
  required String periodo,
  required String metodo,
  required Map<String, double> precios,
  Map<String, dynamic>? especial,
  double? montoOferta,
}) {
  // DIN2-5-22 (1.49): Casa con el lector TOLERANTE de la
  // casa (esCuentaCasa: 1/true/'1'), el mismo del embudo
  // real de cobro — la comparación estricta dejaba pasar
  // una Casa marcada como '1' por esta ruta de listas.
  final esCasa = esCuentaCasa(cliente);
  final menor = esMenor(cliente['carnet']?.toString());
  return calcularPrecioCobro(
    periodo: periodo,
    metodo: metodo,
    esCasa: esCasa,
    esMenor: menor,
    precios: precios,
    especial: especial,
    montoOferta: montoOferta,
    hoyHabana: hoyHabanaIso(),
  );
}

/// --- Split B1 (Argón ajuste 4): payloads por dominio -----------.
///
/// BÁSICO (op 'editar_cliente', la de siempre, pero YA sin campos
/// sensibles): nombre, teléfono (8 dígitos, ya validado por la UI),
/// carnet, sexo, notas. Solo se incluyen las claves no null.
/// SENSIBLE (op NUEVA 'update_cliente_sensible', solo dueño; el
/// servidor deberá validarlo después): pagado_hasta, cuenta_casa,
/// permisos, accesos. La UI de hoy solo edita pagado_hasta desde el
/// modal sensible; Casa/permisos/accesos tienen sus flujos dedicados
/// y sus propias ops, pero el contrato del payload ya los admite.
Map<String, dynamic> payloadBasico({
  required int clienteId,
  String? nombre,
  String? telefono,
  String? movil,
  String? carnet,
  String? sexo,
  String? notas,
}) {
  final p = <String, dynamic>{'cliente_id': clienteId};
  if (nombre != null) p['nombre'] = nombre;
  // 1.28 (M4-A17): normalización EN LA FRONTERA — el teléfono
  // viaja SIEMPRE como dígitos limpios, venga de donde venga
  // (un contacto elegido o un valor legado con espacios no
  // puede colarse a la op ni al espejo).
  if (telefono != null) {
    p['telefono'] = telefono.replaceAll(RegExp(r'[^0-9]'), '');
  }
  // G#5 (Hy4): en los clientes migrados el número efectivo
  // vive en `movil` (el lector efectivo lo prefiere) y el
  // servidor lo acepta en editar_cliente: cuando la ficha
  // edita ESE número, `movil` viaja también o la edición
  // no cambia el número que de verdad se usa.
  if (movil != null) {
    p['movil'] = movil.replaceAll(RegExp(r'[^0-9]'), '');
  }
  if (carnet != null) p['carnet'] = carnet;
  if (sexo != null) p['sexo'] = sexo;
  if (notas != null) p['notas'] = notas;
  return p;
}

Map<String, dynamic> payloadSensible({
  required int clienteId,
  String? pagadoHasta,
  bool? cuentaCasa,
  Map<String, dynamic>? permisos,
  Map<String, dynamic>? accesos,
}) {
  final p = <String, dynamic>{'cliente_id': clienteId};
  if (pagadoHasta != null) p['pagado_hasta'] = pagadoHasta;
  if (cuentaCasa != null) p['cuenta_casa'] = cuentaCasa ? 1 : 0;
  if (permisos != null) p['permisos'] = permisos;
  if (accesos != null) p['accesos'] = accesos;
  return p;
}

/// --- Extracto E4 (Argón ajuste 5): resumen puro ----------------.
///
/// [filas]: {tipo: 'suplemento'|'servicio', monto, anulada,
/// moneda: 'CUP'|'USD'}. Las anuladas NO suman.
///
/// Corrección 2026-10-26: los totales van POR MONEDA, nunca
/// mezclados. La venta trae su moneda (ventas_suplementos.moneda);
/// la versión anterior sumaba USD + CUP en un solo número y lo
/// etiquetaba «CUP», así que 25 USD aparecían como 25 CUP.
class ResumenExtracto {
  final Map<String, double> total;
  final Map<String, double> suplementos;
  final Map<String, double> servicios;
  const ResumenExtracto(this.total, this.suplementos, this.servicios);
}

/// Formatea un mapa moneda→monto: «1200 CUP · 125 USD» (CUP
/// primero, resto alfabético). Mapa vacío o todo cero → «0 CUP».
String textoMontosPorMoneda(Map<String, double> montos) {
  final partes = <String>[];
  for (final moneda in ['CUP', ...montos.keys.where((m) => m != 'CUP').toList()..sort()]) {
    final v = montos[moneda] ?? 0;
    if (v != 0) partes.add('${fmtMonto(v)} $moneda');
  }
  return partes.isEmpty ? '0 CUP' : partes.join(' · ');
}

ResumenExtracto resumenExtracto(List<Map<String, dynamic>> filas) {
  final total = <String, double>{};
  final sup = <String, double>{};
  final ser = <String, double>{};
  for (final f in filas) {
    // DIN2-5-25 (1.49): `anulada` con la tolerancia de la
    // casa (1/true/'1'/'true') — una anulada marcada como
    // texto desde el bot/SQL sumaba en el extracto y
    // falseaba el cuadre contra el que el dueño arquea.
    final an = f['anulada'];
    if (an == 1 || an == true || an == '1' || an == 'true') {
      continue;
    }
    final monto = (f['monto'] as num?)?.toDouble() ?? 0;
    // 1.15 (M1c-01): la moneda se normaliza (espacios y minúsculas):
    // 'usd' y 'USD' son la misma moneda y no deben sumar aparte.
    final cruda = '${f['moneda'] ?? 'CUP'}'.trim().toUpperCase();
    final moneda = cruda.isEmpty ? 'CUP' : cruda;
    total[moneda] = (total[moneda] ?? 0) + monto;
    if (f['tipo'] == 'servicio') {
      ser[moneda] = (ser[moneda] ?? 0) + monto;
    } else {
      sup[moneda] = (sup[moneda] ?? 0) + monto;
    }
  }
  return ResumenExtracto(total, sup, ser);
}
