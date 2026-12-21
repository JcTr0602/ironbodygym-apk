/// v1.13.0 (Bloque 4, Estadísticas): cálculos PUROS de la vista de
/// Estadísticas de Servicios.
///
/// Reglas de Argón (ajuste 6):
/// - NUNCA dividir entre cero: con bote nuevo (0 vendidas) o solo
///   salidas Casa/mermas, punto de equilibrio y margen % devuelven
///   «pendiente» y la UI muestra «Pendiente de primeras ventas».
/// - Las agrupaciones truncan fechas explícitamente en America/Havana:
///   las ventas ya nacen con fecha Habana (hoyHabanaIso), así que el
///   día de semana se deriva de la fecha sin conversión de zona del
///   dispositivo (DateTime.utc evita el desplazamiento local).
/// - El agua se expresa en POMOS, nunca en litros.
/// - La franja horaria sale de la 'hora' HH:MM Habana que la venta
///   lleva en su payload desde la 1.13.0; las ventas viejas sin hora
///   caen en «Sin hora registrada», nunca se inventa una franja.
library;

import 'negocio.dart' show fmtMonto;

/// Indicadores de un bote. [pendiente] = true cuando no hay ventas
/// comerciales todavía (0 vendidas, o solo Casa/mermas): la UI debe
/// mostrar «Pendiente de primeras ventas» en punto de equilibrio y
/// margen %, nunca NaN ni Infinity.
({bool pendiente, double? margenPct, double? puntoEquilibrioDosis})
    indicadoresBote({
  required double costoBote,
  required int rendimiento,
  required double ingresosComerciales,
  required int dosisComerciales,
  required double costosComerciales,
}) {
  if (dosisComerciales <= 0 || ingresosComerciales <= 0) {
    return (pendiente: true, margenPct: null, puntoEquilibrioDosis: null);
  }
  final margenPct =
      (ingresosComerciales - costosComerciales) / ingresosComerciales * 100;
  // Argón stats MEDIO 1 (equilibrio): el costo unitario efectivo es el
  // costo real por dosis (costos/dosis, que ya incluye el agua de los
  // combos tras el fix de costoBoteV). Usar solo costoBote/rendimiento
  // (polvo) dejaba el agua fuera y subestimaba el punto de equilibrio.
  // Sin costos registrados, se cae al costo del bote.
  final costoPorDosis = dosisComerciales > 0 && costosComerciales > 0
      ? costosComerciales / dosisComerciales
      : (rendimiento > 0 ? costoBote / rendimiento : 0.0);
  final precioMedio = ingresosComerciales / dosisComerciales;
  final denominador = precioMedio - costoPorDosis;
  final puntoEquilibrio =
      denominador > 0 ? costoBote / denominador : null;
  return (
    pendiente: false,
    margenPct: margenPct,
    puntoEquilibrioDosis: puntoEquilibrio,
  );
}

/// Día de semana (1 = lunes … 7 = domingo) de una fecha Habana
/// 'YYYY-MM-DD'. null si la fecha no parsea. PURO y determinista:
/// DateTime.utc no aplica la zona del dispositivo.
int? diaSemanaHabana(String? fecha) {
  if (fecha == null || fecha.length < 10) return null;
  final y = int.tryParse(fecha.substring(0, 4));
  final m = int.tryParse(fecha.substring(5, 7));
  final d = int.tryParse(fecha.substring(8, 10));
  if (y == null || m == null || d == null) return null;
  final f = DateTime.utc(y, m, d);
  // 1.28 (M3-A9): validación de ida y vuelta. DateTime NORMALIZA
  // las fechas imposibles en vez de fallar (2026-02-31 → 3 de
  // marzo): una fecha sucia caía en el día de semana de OTRA
  // fecha sin que nadie lo notara. Si los componentes no
  // coinciden tras construir, la fecha no existe → null.
  if (f.year != y || f.month != m || f.day != d) return null;
  return f.weekday;
}

/// P-GES-55: cubeta de fecha ÚNICA de las estadísticas — el
/// día 'YYYY-MM-DD' si la fecha es válida, o la cubeta
/// «sin asignar» si falta o no existe (31 de febrero). Antes
/// cada agrupación decidía por su cuenta y las filas sin
/// fecha desaparecían de los cortes sin dejar rastro: ahora
/// se cuentan y la pantalla las nombra. PURO.
String cubetaFechaEstadistica(String? fecha) {
  if (fecha == null || fecha.length < 10) return 'sin asignar';
  final dia = fecha.substring(0, 10);
  return diaSemanaHabana(dia) == null ? 'sin asignar' : dia;
}

/// P-GES-55: cuántas filas caen en la cubeta «sin asignar».
/// PURO.
int contarSinFechaAsignada(List<Map<String, dynamic>> filas) =>
    filas.where((v) => cubetaFechaEstadistica('${v['fecha'] ?? ''}') == 'sin asignar').length;

/// P-GES-55: texto seguro para pintar/exportar un valor de
/// un mapa — null (o el texto 'null' que deja una
/// interpolación vieja) se lee «—», nunca «null». PURO.
String textoSeguroEstadistica(Object? v) {
  if (v == null) return '—';
  final t = '$v'.trim();
  return (t.isEmpty || t == 'null') ? '—' : t;
}

/// 1.28 (M3-A9), PURO: ¿la fila de venta es Cuenta a la Casa?
/// Tolerante con el dato sucio: acepta 1, true y '1'. El cast
/// directo `(v as num?)` reventaba con un bool true (una fila
/// Casa dejaba de contar como Casa o tumbaba la agrupación) y
/// perdía el '1' en texto. Es la misma tolerancia que NominaCalc
/// aplica a su flag eliminada (1 / true / '1'). Lo usan las
/// agrupaciones de estadísticas y las derivaciones de
/// servicios.dart: UN solo punto de verdad.
bool esCasaTolerante(dynamic v) => v == 1 || v == true || v == '1';

const Map<int, String> kNombresDiaSemana = {
  1: 'Lunes',
  2: 'Martes',
  3: 'Miércoles',
  4: 'Jueves',
  5: 'Viernes',
  6: 'Sábado',
  7: 'Domingo',
};

/// 1.25 T94, PURO: fracción 0..1 de una barra contra
/// el máximo de su serie (máximo 0 → barra vacía, sin
/// división por cero).
double fraccionBarra(num valor, num maximo) {
  if (maximo <= 0) return 0;
  final f = valor / maximo;
  if (f.isNaN || f < 0) return 0;
  return f > 1 ? 1 : f.toDouble();
}

/// 1.25 T94, PURO: nivel del medidor de autonomía de
/// un pomo por sus días estimados: 'holgada' (>= 14),
/// 'justa' (7-13), 'critica' (< 7), 'sin_dato'.
String nivelAutonomiaPomo(int? dias) {
  if (dias == null) return 'sin_dato';
  if (dias >= 14) return 'holgada';
  if (dias >= 7) return 'justa';
  return 'critica';
}

/// 1.25 T94, PURO: fracción del medidor de autonomía,
/// con tope visual de 30 días (un mes de colchón).
double fraccionAutonomiaPomo(int? dias) {
  if (dias == null || dias <= 0) return 0;
  final f = dias / 30;
  return f > 1 ? 1 : f;
}

/// Ventas agrupadas por día de semana: dosis e ingresos por día.
/// Solo ventas de dosis (no agua suelta) y sin Casa (precio 0).
/// Las filas sin fecha válida se ignoran (no se inventa un día).
Map<int, ({int dosis, double ingresos})> agruparPorDiaSemana(
    List<Map<String, dynamic>> ventas) {
  final out = <int, ({int dosis, double ingresos})>{};
  for (final v in ventas) {
    final tipo = '${v['tipo']}';
    if (!tipo.startsWith('dosis')) continue;
    if (esCasaTolerante(v['casa'])) continue;
    final dia = diaSemanaHabana('${v['fecha'] ?? ''}');
    if (dia == null) continue;
    final cant = (v['cantidad'] as num?)?.toInt() ?? 0;
    final ing =
        ((v['precio_unitario'] as num?)?.toDouble() ?? 0) * cant;
    final prev = out[dia] ?? (dosis: 0, ingresos: 0.0);
    out[dia] = (dosis: prev.dosis + cant, ingresos: prev.ingresos + ing);
  }
  return out;
}

/// Franjas horarias Habana: madrugada 00–06, mañana 06–12,
/// tarde 12–18, noche 18–24. La hora sale de la 'hora' HH:MM Habana
/// del payload (1.13.0); sin ella, «sin_hora».
String franjaDeHora(String? hora) {
  // Corrección panel 1.13 (BAJO): validar el rango completo
  // HH:MM; antes «99:99» caía en «noche» y contaminaba las
  // estadísticas con filas espejadas o datos viejos inválidos.
  if (hora == null || hora.length < 5) return 'sin_hora';
  // 1.36 H-B3 (136-736): el separador debe ser ':' — sin esta
  // validación «12x45» se aceptaba como 12:45.
  if (hora[2] != ':') return 'sin_hora';
  final h = int.tryParse(hora.substring(0, 2));
  final m = int.tryParse(hora.substring(3, 5));
  if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) {
    return 'sin_hora';
  }
  if (h < 6) return 'madrugada';
  if (h < 12) return 'manana';
  if (h < 18) return 'tarde';
  return 'noche';
}

const Map<String, String> kNombresFranja = {
  'madrugada': 'Madrugada (00–06)',
  'manana': 'Mañana (06–12)',
  'tarde': 'Tarde (12–18)',
  'noche': 'Noche (18–24)',
  'sin_hora': 'Sin hora registrada',
};

/// Ventas agrupadas por franja: dosis por franja (dosis comerciales,
/// sin Casa; el agua suelta no es dosis y no entra).
Map<String, int> agruparPorFranja(List<Map<String, dynamic>> ventas) {
  final out = <String, int>{};
  for (final v in ventas) {
    final tipo = '${v['tipo']}';
    if (!tipo.startsWith('dosis')) continue;
    if (esCasaTolerante(v['casa'])) continue;
    final franja = franjaDeHora('${v['hora'] ?? ''}');
    final cant = (v['cantidad'] as num?)?.toInt() ?? 0;
    out[franja] = (out[franja] ?? 0) + cant;
  }
  return out;
}

/// Texto del resumen semanal I3 (semana cerrada Habana, lunes a
/// domingo). SOLO se genera al abrir Estadísticas y se copia con
/// J1; jamás se envía solo. PURO.
String textoResumenSemanal({
  required String lunes,
  required String domingo,
  required int dosis,
  required int pomosSueltos,
  required double ingresos,
  required double comisiones,
}) {
  // Argón Estadísticas #8 + 1.39 (Argón M3B-09): el formato
  // es el de la casa (centavos enteros, miles con '.' y
  // decimales con ','). 1.49 (A8a-13): la réplica local `cup`
  // desaparece y se usa fmtMonto directamente — la copia ya
  // divergió una vez; para un double finito ambas componen
  // exactamente el mismo texto (mismos centavos, misma
  // agrupación, mismos decimales cortos).
  return 'Iron Body Gym — Semana $lunes al $domingo\n'
      'Dosis vendidas: $dosis\n'
      'Pomos sueltos: $pomosSueltos\n'
      'Ingresos: ${fmtMonto(ingresos)} CUP\n'
      'Comisiones: ${fmtMonto(comisiones)} CUP';
}

/// Simulador B6 (hoja calculadora efímera, SOLO memoria): a partir
/// del costo del bote actual y dos precios deslizables, devuelve
/// costo por dosis y margen por dosis en cada variante. No toca BD.
/// 20×20 T5 · M14-01 (MATIZADO): sin rendimiento real
/// (<= 0) NO hay simulación — devuelve null en vez de
/// poner el costo por dosis a 0 y regalar un margen
/// igual al precio entero (ganancia inventada). El
/// costo 0 en cambio puede ser un dato real (bote sin
/// costo registrado): no bloquea, pero la hoja lo avisa.
({double costoPorDosis, double margenSinAgua, double margenConAgua})?
    simularPrecios({
  required double costoBote,
  required int rendimiento,
  required double precioSinAgua,
  required double precioConAgua,
  // Argón stats MENOR: el margen con agua debe restar el pomo (~220);
  // sin esto el simulador decía 553 en vez de 333 por dosis.
  required double costoAgua,
}) {
  if (rendimiento <= 0) return null;
  final costoPorDosis = costoBote / rendimiento;
  return (
    costoPorDosis: costoPorDosis,
    margenSinAgua: precioSinAgua - costoPorDosis,
    margenConAgua: precioConAgua - costoPorDosis - costoAgua,
  );
}

/// 1B Inversión y margen (PURO, testeable): agregados de la tarjeta
/// 1B de Estadísticas de Servicios a partir de los espejos.
///
/// Lote Stats (reporte de Jc 2026-10-28: la pantalla mostraba
/// inversión en botes 0, margen -2913 y neto -3311 con 8 dosis
/// vendidas a 600):
/// - Inversión en botes = Σ costo_bote de los botes. Antes leía
///   compras con claves tipo/costo que NO existen (la tabla trae
///   insumo/costo_unitario) y daba 0 aunque el bote costó 20800.
/// - Costo de dosis = dosis COMERCIALES × costo ACTUAL del bote
///   (costo_bote/rendimiento). Antes sumaba los snapshots de la
///   venta: las 2 primeras dosis llevaban 800 (de cuando el bote
///   figuraba a 48000) y mezclaban dos bases; y la Casa entraba
///   aquí y también en su línea propia (doble conteo).
/// - Costo de agua = solo comercial (la Casa va en casaCosto).
/// - Mermas = solo motivo 'merma'. Antes cualquier salida (incluso
///   agua del staff) se valorizaba como dosis.
/// - Margen medio y % con agua: solo dosis comerciales (la Casa no
///   es venta y distorsionaba ambos).
/// - Los agregados por bote (ingBote/dosisBote/costoBoteV) usan la
///   MISMA base que el costo, para que Margen % (indicadoresBote)
///   y Margen coincidan (antes el % excluía agua y mermas y el
///   Margen los incluía: 23.3 % frente a un margen negativo).
/// - nDosis: solo comerciales (alimenta la autonomía).
/// Devuelve el mapa 1B (sin autonomía/saldo, que son asíncronos y
/// los pone la pantalla) más los agregados por bote y nDosis.
({
  Map<String, dynamic> b,
  Map<int, double> ingBote,
  Map<int, int> dosisBote,
  Map<int, double> costoBoteV,
  int nDosis,
}) calcular1B({
  required List<Map<String, dynamic>> ventas,
  required List<Map<String, dynamic>> salidas,
  required List<Map<String, dynamic>> botes,
  required Map<int, int> boteDeLote,
  // Argón pasada 3 #3-parte: desde v1.15 las ventas/salidas
  // llevan pomo_id. Si viene, el bote se resuelve por pomo
  // primero y solo se cae a lote_id con ventas viejas.
  // El respaldo costo_dosis_snapshot NO se toca: costo total
  // y costo Casa ya lo usan y deben seguir igual.
  Map<int, int>? boteDePomo,
  // Argón Estadísticas #2: pomo -> suplemento. Si viene, el
  // bote de cada venta se resuelve por la VENTANA del bote
  // (abierto_en..cerrado_en) que contiene la fecha de la
  // venta, no por «el bote abierto actual»: con dos botes
  // del mismo suplemento, las ventas del bote cerrado ya no
  // se le atribuyen al nuevo.
  Map<int, int>? suplementoDePomo,
  // Argón Estadísticas #1: mes 'YYYY-MM' para la INVERSIÓN.
  // Si viene, inversionBotes suma solo los botes abiertos en
  // ese mes (abierto_en) e inversionAgua solo las entradas
  // con fecha en ese mes. El catálogo costoDosisPorBote NO
  // se filtra: una venta de este mes puede salir de un bote
  // comprado el mes pasado y su costo debe resolver igual.
  String? mesInversion,
  required List<Map<String, dynamic>> movsAgua,
}) {
  final botesPorSuplemento = <int, List<Map<String, dynamic>>>{};
  for (final b in botes) {
    final sup = (b['suplemento_id'] as num?)?.toInt();
    if (sup == null) continue;
    (botesPorSuplemento[sup] ??= []).add(b);
  }

  int? boteDe(Map<String, dynamic> r) {
    // F1E-11: ids tolerantes a texto, como el resto del
    // archivo (_tidToleranteEst): un pomo_id como cadena
    // tumbaba TODO el bloque 1B en vez de degradar la fila.
    final pomoId = _tidToleranteEst(r['pomo_id']);
    if (pomoId != null) {
      final sup = suplementoDePomo?[pomoId];
      if (sup != null) {
        final porVentana = botePorVentana(
          botesPorSuplemento[sup] ?? const [],
          r['fecha'] as String?,
          respaldo: boteDePomo?[pomoId],
        );
        if (porVentana != null) return porVentana;
      }
      final porPomo = boteDePomo?[pomoId];
      if (porPomo != null) return porPomo;
    }
    return boteDeLote[_tidToleranteEst(r['lote_id'])];
  }

  final costoDosisPorBote = <int, double>{};
  var inversionBotes = 0.0;
  for (final b in botes) {
    final id = (b['id'] as num?)?.toInt();
    if (id == null) continue;
    final rend = (b['dosis_rendimiento'] as num?)?.toInt() ?? 0;
    final costo = (b['costo_bote'] as num?)?.toDouble() ?? 0;
    costoDosisPorBote[id] = rend > 0 ? costo / rend : 0;
    // Sin mesInversion: acumulado histórico (modo «Todo»).
    // Con mes: solo si el bote se abrió en ese mes; un
    // abierto_en ausente no se puede ubicar en el tiempo y
    // no cuenta como inversión del mes.
    if (mesInversion == null ||
        '${b['abierto_en'] ?? ''}'.startsWith(mesInversion)) {
      inversionBotes += costo;
    }
  }
  var inversionAgua = 0.0;
  for (final m in movsAgua) {
    if ('${m['tipo']}' == 'entrada' &&
        (mesInversion == null ||
            '${m['fecha'] ?? ''}'.startsWith(mesInversion))) {
      inversionAgua += ((m['cantidad'] as num?)?.toDouble() ?? 0) *
          ((m['costo_unitario'] as num?)?.toDouble() ?? 0);
    }
  }
  var ingSin = 0.0, ingCon = 0.0, ingAgua = 0.0;
  var costoDosis = 0.0, costoAguaVendida = 0.0, comision = 0.0;
  // Argón stats MEDIO 1 (margen_medio): costo del agua SOLO de los
  // combos (no del agua suelta), para restarlo del margen por dosis.
  var costoAguaCombos = 0.0;
  var nDosis = 0, nConAgua = 0;
  final ingBote = <int, double>{};
  final dosisBote = <int, int>{};
  final costoBoteV = <int, double>{};
  for (final v in ventas) {
    final cant = (v['cantidad'] as num?)?.toInt() ?? 0;
    final precio = (v['precio_unitario'] as num?)?.toDouble() ?? 0;
    final esCasa = esCasaTolerante(v['casa']);
    final tipo = '${v['tipo']}';
    switch (tipo) {
      case 'dosis_sin_agua':
        // Terra stats MEDIO: la Casa sumaba en ingSin/ingCon (y por
        // tanto en ingresos y margen) si su precio era > 0, aunque
        // costo y dosis ya la excluían. Casa no es venta comercial:
        // fuera del ingreso también (solo casa_n/casa_costo).
        if (!esCasa) ingSin += precio * cant;
        if (!esCasa) nDosis += cant;
      case 'dosis_con_agua':
        if (!esCasa) ingCon += precio * cant;
        if (!esCasa) {
          nDosis += cant;
          nConAgua += cant;
        }
      case 'agua_suelta':
        // Sin variante Casa: el agua suelta siempre es comercial.
        ingAgua += precio * cant;
    }
    if (!esCasa && tipo.startsWith('dosis')) {
      final boteId = boteDe(v);
      // Panel Luna P2a: la Casa ya usaba el snapshot como respaldo;
      // la comercial huérfana (sin bote) quedaba a costo 0. Mismo
      // respaldo aquí: sin bote no hay costo actual que usar.
      final unit = costoDosisPorBote[boteId] ??
          ((v['costo_dosis_snapshot'] as num?)?.toDouble() ?? 0);
      costoDosis += unit * cant;
      // Argón stats MEDIO 1: el ingreso del combo (900) incluye el
      // pomo de agua; el costo del bote debe incluirlo también, o el
      // Margen % del bote trata el agua como ganancia pura del polvo.
      final aguaSnap = tipo == 'dosis_con_agua'
          ? ((v['costo_agua_snapshot'] as num?)?.toDouble() ?? 0)
          : 0.0;
      if (tipo == 'dosis_con_agua') costoAguaCombos += aguaSnap * cant;
      if (boteId != null) {
        ingBote[boteId] = (ingBote[boteId] ?? 0) + precio * cant;
        dosisBote[boteId] = (dosisBote[boteId] ?? 0) + cant;
        costoBoteV[boteId] =
            (costoBoteV[boteId] ?? 0) + (unit + aguaSnap) * cant;
      }
    }
    if (!esCasa) {
      costoAguaVendida +=
          ((v['costo_agua_snapshot'] as num?)?.toDouble() ?? 0) * cant;
      // Yunque R4-M4-4: el snapshot comision_monto MANDA,
      // como en los cortes de este mismo archivo
      // (agruparPorVendedor/agruparPorPomo) y en la nómina:
      // con solo unitaria×cantidad, el «comisión» y el
      // «neto_dueno» del bloque 1B divergían de ambas
      // cuando el snapshot difería del producto.
      comision += (v['comision_monto'] as num?)?.toDouble() ??
          ((v['comision_unitaria'] as num?)?.toDouble() ?? 0) *
              cant;
    }
  }
  var mermasCosto = 0.0;
  for (final s in salidas) {
    if ('${s['motivo']}' != 'merma') continue;
    final boteId = boteDe(s);
    final costo = ((s['dosis'] as num?)?.toDouble() ?? 0) *
        (costoDosisPorBote[boteId] ?? 0);
    mermasCosto += costo;
    // F1E-10: la merma también es costo DE SU BOTE — sin
    // esto, indicadoresBote (que lee costoBoteV) inflaba el
    // margen y el punto de equilibrio de cada bote con
    // mermas, contra la base común del margen global.
    if (boteId != null) {
      costoBoteV[boteId] = (costoBoteV[boteId] ?? 0) + costo;
    }
  }
  var casaCosto = 0.0, casaN = 0;
  for (final v in ventas) {
    if (!esCasaTolerante(v['casa'])) continue;
    final cant = (v['cantidad'] as num?)?.toInt() ?? 0;
    casaN += cant;
    final boteId = boteDe(v);
    final unit = costoDosisPorBote[boteId] ??
        ((v['costo_dosis_snapshot'] as num?)?.toDouble() ?? 0);
    casaCosto += unit * cant +
        ((v['costo_agua_snapshot'] as num?)?.toDouble() ?? 0) * cant;
  }
  final ingresos = ingSin + ingCon + ingAgua;
  final costos = costoDosis + costoAguaVendida + mermasCosto;
  final margen = ingresos - costos;
  return (
    b: {
      'inversion_botes': inversionBotes,
      'inversion_agua': inversionAgua,
      'ing_sin': ingSin,
      'ing_con': ingCon,
      'ing_agua': ingAgua,
      'ingresos': ingresos,
      'costo_dosis': costoDosis,
      'costo_agua': costoAguaVendida,
      'mermas_costo': mermasCosto,
      'margen': margen,
      'comision': comision,
      'neto_dueno': margen - comision,
      'casa_costo': casaCosto,
      'casa_n': casaN,
      // 20×20 T5 · M14-02 (MATIZADO): sin dosis el
      // margen medio es null («—»), no 0.0 — un 0 se
      // leía como margen real calculado.
      'margen_medio': nDosis > 0
          ? (ingSin + ingCon - costoDosis - costoAguaCombos) / nDosis
          : null,
      'pct_con_agua': nDosis > 0 ? (nConAgua * 100 / nDosis) : 0.0,
    },
    ingBote: ingBote,
    dosisBote: dosisBote,
    costoBoteV: costoBoteV,
    nDosis: nDosis,
  );
}

/// Días de operación desde la primera venta (modo 'todo' de
/// Estadísticas): el denominador de autonomía no puede ser 30 fijos
/// cuando hay más de un mes de historia (Argón stats MEDIO 2: con 30
/// fijos, dosisDia se infla y la autonomía se subestima).
/// PURO. Fechas ISO (YYYY-MM-DD o datetime); [hoy] en hora Habana.
int diasDesdePrimeraVenta(
    List<Map<String, dynamic>> ventas, DateTime hoy) {
  DateTime? primera;
  for (final v in ventas) {
    final f = DateTime.tryParse('${v['fecha'] ?? ''}');
    if (f != null && (primera == null || f.isBefore(primera))) {
      primera = f;
    }
  }
  if (primera == null) return 30;
  // Terra stats MEDIO: difference() mide periodos de 24 h, no días
  // calendario (una primera venta a las 23:00 contaba un día menos).
  // Se truncan ambas fechas a día calendario antes de restar.
  // F1E-11: la resta va en UTC, como rangoPeriodoAnterior —
  // con DateTime locales, el día del salto de primavera de
  // America/Havana (47 h entre medianoche y medianoche)
  // perdía un día y el ritmo dosis/día se inflaba.
  final inicio =
      DateTime.utc(primera.year, primera.month, primera.day);
  final fin = DateTime.utc(hoy.year, hoy.month, hoy.day);
  final dias = fin.difference(inicio).inDays + 1;
  return dias > 0 ? dias : 1;
}

/// Argón Estadísticas #2: resuelve a qué bote pertenece una
/// venta/salida de fecha [fecha] entre los botes de UN
/// suplemento, por la ventana [abierto_en, cerrado_en) que
/// contiene la fecha. Las ventas llevan pomo (→ suplemento),
/// no bote: sin esta resolución, TODAS las ventas históricas
/// del pomo se atribuían al bote abierto actual y el bote
/// cerrado quedaba con 0 dosis servidas.
/// - Si varias ventanas contienen la fecha (datos solapados),
///   manda la de apertura más reciente.
/// - Si ninguna la contiene pero hay botes abiertos antes de
///   la fecha SIN cierre utilizable (cerrado_en sin registrar),
///   se toma el último de esos. Un bote con cerrado_en
///   registrado y anterior a la fecha nunca recibe la venta:
///   no pudo salir de él.
/// - Sin fecha o sin botes con abierto_en utilizable: el
///   [respaldo] (la resolución estática por pomo de antes).
// 1.49 (A8a-05): ventanas de bote PREPARSEADAS una vez por
// lista. calcular1B resuelve el bote de CADA venta contra la
// misma lista de botes y cada llamada volvía a trocear/parsear
// abierto_en y cerrado_en de todos los botes. La preparación
// se cachea por identidad de la lista (las filas del espejo
// no se mutan mientras vive la lista) y las dos vías (día e
// instante) consumen los mismos campos parseados, con la
// semántica exacta de antes.
typedef _VentanaBote = ({
  int? id,
  String aperturaTxt,
  String? apDia,
  bool cierreCorto,
  String? cierreDia,
  DateTime? aperturaInst,
  DateTime? cierreInst,
});

final _cacheVentanasBotes =
    Expando<List<_VentanaBote>>('ventanasBotes');

List<_VentanaBote> _ventanasDe(
    List<Map<String, dynamic>> botesDelSuplemento) {
  final cache = _cacheVentanasBotes[botesDelSuplemento];
  if (cache != null) return cache;
  final out = <_VentanaBote>[];
  for (final b in botesDelSuplemento) {
    final apertura = (b['abierto_en'] as String?) ?? '';
    final cierre = (b['cerrado_en'] as String?) ?? '';
    out.add((
      id: (b['id'] as num?)?.toInt(),
      aperturaTxt: apertura,
      apDia: apertura.length >= 10 ? apertura.substring(0, 10) : null,
      cierreCorto: cierre.length < 10,
      cierreDia: cierre.length >= 10 ? cierre.substring(0, 10) : null,
      aperturaInst: DateTime.tryParse(apertura),
      cierreInst: cierre.isEmpty ? null : DateTime.tryParse(cierre),
    ));
  }
  _cacheVentanasBotes[botesDelSuplemento] = out;
  return out;
}

int? botePorVentana(
  List<Map<String, dynamic>> botesDelSuplemento,
  String? fecha, {
  int? respaldo,
}) {
  if (fecha == null || fecha.length < 10) return respaldo;
  // F1E-10: si la venta trae HORA, la ventana se resuelve
  // por INSTANTE (apertura/cierre con su hora), no solo
  // por día: el día de rotación, el bote cerrado a las
  // 12:00 quedaba fuera para todo su día y el sucesor
  // recibía también las ventas de antes de abrirse. Con
  // fecha sin hora se mantiene la comparación por día.
  if (fecha.length > 10) {
    final fInst = DateTime.tryParse(fecha);
    if (fInst != null) {
      return _botePorVentanaInstante(
          botesDelSuplemento, fInst, respaldo);
    }
  }
  final f = fecha.substring(0, 10);
  int? enVentana;
  String? aperturaEnVentana;
  int? ultimoAntes;
  String? aperturaUltimoAntes;
  for (final b in _ventanasDe(botesDelSuplemento)) {
    final id = b.id;
    final ap = b.apDia;
    if (id == null || ap == null) continue;
    if (ap.compareTo(f) > 0) continue; // abierto después: no
    final dentro = b.cierreCorto || f.compareTo(b.cierreDia!) < 0;
    if (dentro &&
        (aperturaEnVentana == null ||
            ap.compareTo(aperturaEnVentana) > 0)) {
      enVentana = id;
      aperturaEnVentana = ap;
    }
    // El fallback «último abierto antes» solo vale si el bote
    // no tiene un cierre UTILIZABLE: con cerrado_en registrado
    // y anterior a la fecha, la venta no pudo salir de ese bote
    // (Panel final 1.21, Terra por Zen: se le atribuían dosis,
    // ingreso y margen a un bote ya cerrado). Sin cierre
    // registrado, el último abierto antes sigue siendo la
    // atribución plausible: el caso que el fallback cubre.
    if (b.cierreCorto &&
        (aperturaUltimoAntes == null ||
            ap.compareTo(aperturaUltimoAntes) > 0)) {
      ultimoAntes = id;
      aperturaUltimoAntes = ap;
    }
  }
  return enVentana ?? ultimoAntes ?? respaldo;
}

/// F1E-10: la ventana del bote comparada por INSTANTE
/// (la venta trae hora): [abierto_en, cerrado_en) con sus
/// horas. Mismas reglas que la vía por día: manda la
/// apertura más reciente entre las ventanas que contienen
/// el instante; el respaldo «último abierto antes» solo
/// vale sin cierre utilizable.
int? _botePorVentanaInstante(
  List<Map<String, dynamic>> botesDelSuplemento,
  DateTime fInst,
  int? respaldo,
) {
  int? enVentana;
  DateTime? aperturaEnVentana;
  int? ultimoAntes;
  DateTime? aperturaUltimoAntes;
  for (final b in _ventanasDe(botesDelSuplemento)) {
    final id = b.id;
    final apertura = b.aperturaInst;
    if (id == null || apertura == null) continue;
    if (apertura.isAfter(fInst)) continue; // abierto después
    final cierre = b.cierreInst;
    final dentro = cierre == null || fInst.isBefore(cierre);
    if (dentro &&
        (aperturaEnVentana == null ||
            apertura.isAfter(aperturaEnVentana))) {
      enVentana = id;
      aperturaEnVentana = apertura;
    }
    if (cierre == null &&
        (aperturaUltimoAntes == null ||
            apertura.isAfter(aperturaUltimoAntes))) {
      ultimoAntes = id;
      aperturaUltimoAntes = apertura;
    }
  }
  return enVentana ?? ultimoAntes ?? respaldo;
}

/// Costo de la entrada de agua más reciente (simulador): el espejo
/// no garantiza orden, así que se elige por fecha y, ante empate,
/// por id. PURO. Terra stats MENOR: el bucle anterior tomaba la
/// última fila recibida, que no era necesariamente la más reciente.
/// Sin entradas devuelve 0.
double ultimaEntradaAguaCosto(List<Map<String, dynamic>> movs) {
  Map<String, dynamic>? mejor;
  for (final m in movs) {
    if ('${m['tipo']}' != 'entrada') continue;
    if (mejor == null) {
      mejor = m;
      continue;
    }
    final f = '${m['fecha'] ?? ''}';
    final mf = '${mejor['fecha'] ?? ''}';
    final id = (m['id'] as num?)?.toInt() ?? 0;
    final mid = (mejor['id'] as num?)?.toInt() ?? 0;
    if (f.compareTo(mf) > 0 || (f == mf && id > mid)) mejor = m;
  }
  return (mejor?['costo_unitario'] as num?)?.toDouble() ?? 0;
}

/// CSV para J2/J3 (exportar a CSV/Excel). PURO.
/// Yunque R5-M3-3: mismo criterio que csvDeExportacion —
/// neutraliza las celdas que empiezan por `=`/`+`/`-`/`@`
/// (inyección de fórmulas en Excel) y entrecomilla también
/// con `\r`; antes esta copia solo escapaba `,`/`"`/`\n` y
/// un nombre de bote/suplemento tecleado podía abrirse como
/// fórmula viva.
String csvEstadisticas(
    List<String> cabecera, List<List<String>> filas) {
  // 1.36 H-B3 (136-736): la guardia anti-inyección solo
  // protege celdas NO numéricas — un número (también
  // negativo, patrón -?número con decimales) es un dato,
  // no una fórmula, y ya no abre como texto en Excel.
  final patronNumero = RegExp(r'^-?\d+([.,]\d+)?$');
  String esc(String s) {
    var v = s;
    final esNumero = patronNumero.hasMatch(v.trim());
    // F1E-11: el carácter peligroso se detecta sobre el
    // valor RECORTADO — " =…" o "\t=…" escapaban la
    // neutralización porque startsWith miraba el crudo y
    // las hojas de cálculo sí recortan al interpretar.
    final recortado = v.trim();
    if (!esNumero &&
        (recortado.startsWith('=') ||
            recortado.startsWith('+') ||
            recortado.startsWith('-') ||
            recortado.startsWith('@'))) {
      v = "'$v";
    }
    if (v.contains(',') ||
        v.contains('"') ||
        v.contains('\n') ||
        v.contains('\r')) {
      return '"${v.replaceAll('"', '""')}"';
    }
    return v;
  }

  final sb = StringBuffer();
  sb.writeln(cabecera.map(esc).join(','));
  for (final f in filas) {
    sb.writeln(f.map(esc).join(','));
  }
  return sb.toString();
}

// ------------------------------------------------------------
// 1.28 (M3-B3/C1/C4): período a medida, cortes por vendedor y
// por pomo, deltas contra el período anterior y autonomía.
// ------------------------------------------------------------

/// ¿[f] es una fecha ISO 'yyyy-mm-dd' REAL (con día válido
/// en su mes)? La comparación lexicográfica engaña con
/// fechas imposibles (2026-02-31 «cae» dentro de febrero):
/// el filtro de período las deja fuera, como hace
/// [diaSemanaHabana] con los agregados por día (M3-A9).
bool esFechaIsoValida(String? f) {
  if (f == null) return false;
  return diaSemanaHabana(f) != null;
}

/// Filtra [ventas] a las cuya fecha cae en [desde, hasta]
/// (ISO 'yyyy-mm-dd', ambos extremos INCLUIDOS; null = sin
/// cota en ese extremo). Las filas sin fecha válida quedan
/// fuera de cualquier rango: no se sabe cuándo pasaron.
List<Map<String, dynamic>> ventasEnRango(
  List<Map<String, dynamic>> ventas, {
  String? desde,
  String? hasta,
}) {
  return [
    for (final v in ventas)
      if (_fechaEnRango(v, desde, hasta)) v,
  ];
}

bool _fechaEnRango(Map<String, dynamic> v, String? desde, String? hasta) {
  final f = '${v['fecha'] ?? ''}';
  final dia = f.length >= 10 ? f.substring(0, 10) : f;
  if (!esFechaIsoValida(dia)) return false;
  if (desde != null && dia.compareTo(desde) < 0) return false;
  if (hasta != null && dia.compareTo(hasta) > 0) return false;
  return true;
}

/// El rango de IGUAL longitud inmediatamente anterior a
/// [desde, hasta]: para un rango de N días, el anterior va
/// de (desde − N) a (desde − 1). Aritmética de calendario
/// en UTC (regla de la casa: el DST no roba días). Si las
/// fechas no son válidas devuelve null.
({String desde, String hasta})? rangoPeriodoAnterior(
    String desde, String hasta) {
  final d = DateTime.tryParse(desde);
  final h = DateTime.tryParse(hasta);
  if (d == null || h == null) return null;
  if (!esFechaIsoValida(desde) || !esFechaIsoValida(hasta)) {
    return null;
  }
  final du = DateTime.utc(d.year, d.month, d.day);
  final hu = DateTime.utc(h.year, h.month, h.day);
  final dias = hu.difference(du).inDays + 1;
  if (dias <= 0) return null;
  final antH = du.subtract(const Duration(days: 1));
  final antD = antH.subtract(Duration(days: dias - 1));
  String iso(DateTime x) =>
      '${x.year.toString().padLeft(4, '0')}-'
      '${x.month.toString().padLeft(2, '0')}-'
      '${x.day.toString().padLeft(2, '0')}';
  return (desde: iso(antD), hasta: iso(antH));
}

/// Variación porcentual de [actual] contra [anterior]:
/// null cuando no hay base comparable (anterior <= 0): la
/// UI pinta «sin base» en vez de un porcentaje inventado.
double? deltaPct(double actual, double anterior) {
  if (anterior <= 0) return null;
  return (actual - anterior) / anterior * 100;
}

/// 1.49 (A8a-10): parseo tolerante de id ÚNICO de Servicios —
/// `parseIdClienteServicio` (servicios.dart) y el lector de
/// estadísticas comparten esta implementación (antes coexistían
/// dos copias con la misma semántica: num → toInt; cualquier
/// otro valor se stringifica, se recorta y se parsea).
int? parseIdToleranteEst(dynamic v) {
  if (v is num) return v.toInt();
  return int.tryParse('${v ?? ''}'.trim());
}

int? _tidToleranteEst(dynamic v) => parseIdToleranteEst(v);

/// Corte por vendedor (M3-B3): cuánto vendió cada quién en
/// el período. Solo ventas COMERCIALES (la Cuenta a la Casa
/// no es venta y no genera comisión). [dosis] cuenta solo
/// dosis; [unidades] suma dosis + pomos de agua suelta;
/// [ingresos] es todo lo comercial; [comision] la suma de
/// `comision_monto` (o unitaria × cantidad cuando la fila
/// no trae el monto). Orden: ingresos descendente. La
/// entrada espera ventas ya sin reversos
/// (ventasServicioSinReversos).
List<
    ({
      int? tid,
      int dosis,
      int unidades,
      double ingresos,
      double comision
    })> agruparPorVendedor(List<Map<String, dynamic>> ventas) {
  final acc = <int?, ({int dosis, int u, double ing, double com})>{};
  for (final v in ventas) {
    if (esCasaTolerante(v['casa'])) continue;
    final tipo = '${v['tipo'] ?? ''}';
    // Yunque R4-M4-5: ?? 0, la convención del archivo
    // (una fila sin cantidad no es una venta fantasma).
    final cant = (v['cantidad'] as num?)?.toInt() ?? 0;
    final esDosis = tipo == 'dosis_sin_agua' || tipo == 'dosis_con_agua';
    if (!esDosis && tipo != 'agua_suelta') continue;
    final tid = _tidToleranteEst(v['vendedor_id']) ??
        _tidToleranteEst(v['registrado_por']);
    final precio = (v['precio_unitario'] as num?)?.toDouble() ?? 0;
    final com = (v['comision_monto'] as num?)?.toDouble() ??
        ((v['comision_unitaria'] as num?)?.toDouble() ?? 0) * cant;
    final a = acc[tid] ?? (dosis: 0, u: 0, ing: 0.0, com: 0.0);
    acc[tid] = (
      dosis: a.dosis + (esDosis ? cant : 0),
      u: a.u + cant,
      ing: a.ing + precio * cant,
      com: a.com + com,
    );
  }
  final out = [
    for (final e in acc.entries)
      (
        tid: e.key,
        dosis: e.value.dosis,
        unidades: e.value.u,
        ingresos: e.value.ing,
        comision: e.value.com,
      ),
  ];
  out.sort((a, b) => b.ingresos.compareTo(a.ingresos));
  return out;
}

/// Corte por pomo/producto (M3-B3): cuánto vendió cada
/// pomo. El MARGEN de cada pomo sale de los costos
/// CONGELADOS en la propia venta (costo_dosis_snapshot +
/// costo_agua_snapshot): es el margen que cada venta dejó
/// AL VENDERSE, distinto a propósito del margen de
/// [calcular1B], que revalúa todo al costo ACTUAL del bote.
/// Sin pomo (el agua suelta es stock común) se agrupa bajo
/// `tid == null` con la etiqueta de agua común en la UI.
/// Orden: margen descendente.
List<
    ({
      int? pomoId,
      int dosis,
      double ingresos,
      double comision,
      double margen
    })> agruparPorPomo(List<Map<String, dynamic>> ventas) {
  final acc = <int?, ({int dosis, double ing, double com, double mar})>{};
  for (final v in ventas) {
    if (esCasaTolerante(v['casa'])) continue;
    final tipo = '${v['tipo'] ?? ''}';
    // Yunque R4-M4-5: ?? 0, la convención del archivo
    // (una fila sin cantidad no es una venta fantasma).
    final cant = (v['cantidad'] as num?)?.toInt() ?? 0;
    final esDosis = tipo == 'dosis_sin_agua' || tipo == 'dosis_con_agua';
    if (!esDosis && tipo != 'agua_suelta') continue;
    final pomo = _tidToleranteEst(v['pomo_id']);
    final precio = (v['precio_unitario'] as num?)?.toDouble() ?? 0;
    final costo = ((v['costo_dosis_snapshot'] as num?)?.toDouble() ?? 0) +
        ((v['costo_agua_snapshot'] as num?)?.toDouble() ?? 0);
    final com = (v['comision_monto'] as num?)?.toDouble() ??
        ((v['comision_unitaria'] as num?)?.toDouble() ?? 0) * cant;
    final a = acc[pomo] ?? (dosis: 0, ing: 0.0, com: 0.0, mar: 0.0);
    acc[pomo] = (
      dosis: a.dosis + (esDosis ? cant : 0),
      ing: a.ing + precio * cant,
      com: a.com + com,
      mar: a.mar + (precio - costo) * cant - com,
    );
  }
  final out = [
    for (final e in acc.entries)
      (
        pomoId: e.key,
        dosis: e.value.dosis,
        ingresos: e.value.ing,
        comision: e.value.com,
        margen: e.value.mar,
      ),
  ];
  out.sort((a, b) => b.margen.compareTo(a.margen));
  return out;
}

/// Días de autonomía de UN pomo al ritmo de venta observado
/// (M3-C4): saldo ÷ (dosis vendidas ÷ días de la ventana).
/// null cuando no hay ritmo computable (sin ventas en la
/// ventana): el nivel queda 'sin_dato', como en
/// [nivelAutonomiaPomo]. Un saldo de 0 con ritmo da 0 días
/// (se agota ya).
int? autonomiaPomoDias({
  required int saldo,
  required int dosisVendidas,
  required int diasVentana,
}) {
  if (diasVentana <= 0 || dosisVendidas <= 0) return null;
  final ritmo = dosisVendidas / diasVentana;
  if (ritmo <= 0) return null;
  return (saldo / ritmo).floor();
}
