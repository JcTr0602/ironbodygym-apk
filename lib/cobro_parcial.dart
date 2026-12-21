/// 1.26.1 — «Cobrar Parcial» en Pendiente a recoger
/// (pedido de Jc 2026-11-06; diseño aprobado por Argón
/// con restricciones críticas de aritmética).
///
/// El dueño teclea cuánto recogió del entrenador y el
/// monto se aplica FIFO sobre su pendiente CUP en
/// efectivo, reutilizando la op `liquidar_caja` (la del
/// Arqueo, ya auditada) SIN partir ningún pago:
///
/// - El saldo de arrastre vivo (lo que quedó debiendo de
///   una liquidación parcial anterior, sin estar atado a
///   ningún pago) va en la CABEZA de la cola: si el monto
///   no lo supera, no se consume ningún pago nuevo y la
///   op viaja con op_ids vacío (el servidor lo permite
///   cuando hay arrastre pendiente).
/// - Si lo supera, se consume el prefijo FIFO mínimo de
///   pagos vivos con arrastre + suma(prefijo) >= monto.
/// - monto_esperado = arrastre + suma(prefijo) — la
///   igualdad exacta que el servidor exige
///   (esperado = suma_ids + arrastre_previo - resto C1;
///   en el mundo limpio de las guardas H11, resto C1 = 0
///   y no hay adelantos vivos).
/// - El nuevo arrastre es esperado - monto: el pendiente
///   baja exactamente en lo tecleado.
///
/// Compositor puro, sin SQLite ni Flutter: la UI le pasa
/// la foto (filas + arrastre) y los tests lo fijan sin BD.
library;

/// Una fila del pendiente CUP en efectivo de un
/// entrenador. [tabla] usa el vocabulario de op_ids del
/// servidor; [tipoCrudo] el de los registros planos de
/// la pantalla Pendiente (para el retiro optimista).
class FilaCobro {
  final String tabla;
  final int id;

  /// Puede ser negativo: un reverso de servicio netea
  /// contra su venta dentro del prefijo.
  final double monto;
  final DateTime fecha;

  /// Solo en filas `servicio_ventas` que son reverso:
  /// el id de la venta que revierten. El compositor lo
  /// usa para no cerrar un cobro dejando el reverso
  /// fuera de su pareja (G#4 de la auditoría Hy4).
  final int? reversoDe;

  const FilaCobro({
    required this.tabla,
    required this.id,
    required this.monto,
    required this.fecha,
    this.reversoDe,
  });

  String get tipoCrudo => switch (tabla) {
        'pagos' => 'mensual',
        'pagos_diarios' => 'diario',
        'ventas_suplementos' => 'suplemento',
        'servicio_ventas' => 'servicio',
        _ => tabla,
      };

  /// UID con el vocabulario de la pantalla (tipo_id),
  /// el mismo que usa el retiro optimista de
  /// _confirmarPorIds.
  String get uid => '${tipoCrudo}_$id';
}

/// El cobro parcial ya compuesto, listo para
/// `crearLiquidacion`.
class CobroParcialCompuesto {
  final Map<String, List<int>> opIds;
  final double montoEsperado;
  final double montoEntregado;
  final double nuevoArrastre;

  /// Prefijo FIFO consumido (vacío si el monto se
  /// cubrió solo con el arrastre).
  final List<FilaCobro> cubiertas;

  const CobroParcialCompuesto({
    required this.opIds,
    required this.montoEsperado,
    required this.montoEntregado,
    required this.nuevoArrastre,
    required this.cubiertas,
  });
}

double _redondear2(double v) => (v * 100).roundToDouble() / 100;

/// 1.36 H-B2 (136-616): validez del monto de un cobro
/// parcial — positivo y NO por encima del total redondeado
/// a 2 decimales (sin margen superior: cobrar de más
/// dejaba el pendiente en negativo).
bool montoCobroParcialValido(double? monto, double total) =>
    monto != null && monto > 0 && monto <= _redondear2(total);

/// 20×20 T5 · M07-12: el MOTIVO por el que un cobro
/// parcial no compone — antes `componerCobroParcial`
/// devolvía null indistinto para cuatro causas y la hoja
/// solo podía decir «cantidad inválida». Null = compone.
/// Las causas, en el orden en que el compositor las corta.
String? motivoCobroParcialInvalido({
  required List<FilaCobro> filasFifo,
  required double arrastre,
  required double monto,
}) {
  if (!monto.isFinite) return 'El importe no es un número válido.';
  if (monto <= 0) return 'El importe debe ser mayor que cero.';
  if (!arrastre.isFinite ||
      filasFifo.any((f) => !f.monto.isFinite)) {
    return 'Hay movimientos con un importe ilegible: no se '
        'puede componer el cobro.';
  }
  if (arrastre < 0) {
    return 'El saldo arrastrado es negativo: revísalo '
        'antes de cobrar.';
  }
  final vistas = <String>{};
  var total = arrastre;
  for (final f in filasFifo) {
    if (vistas.add('${f.tabla}|${f.id}')) total += f.monto;
  }
  if (_redondear2(monto) > _redondear2(total)) {
    return 'El importe supera el pendiente total.';
  }
  return null;
}

/// Compone el cobro parcial. Devuelve null si el monto
/// es inválido: no finito, <= 0 o mayor que el pendiente
/// total (arrastre + suma de filas). El motivo concreto
/// lo da [motivoCobroParcialInvalido] (M07-12).
CobroParcialCompuesto? componerCobroParcial({
  required List<FilaCobro> filasFifo,
  required double arrastre,
  required double monto,
}) {
  if (motivoCobroParcialInvalido(
        filasFifo: filasFifo,
        arrastre: arrastre,
        monto: monto,
      ) !=
      null) {
    return null;
  }
  // DIN2-5-05 (1.49, pata segura del contrato débil de
  // FilaCobro): el compositor puro ya no confía a ciegas en
  // la foto — un arrastre o un monto de fila NO finitos
  // (NaN/Infinity de una fila corrupta) invalidan la
  // composición entera en vez de bajar el pendiente con
  // una cifra sin billete detrás. Las filas negativas
  // legítimas (reversos) no cambian.
  if (!arrastre.isFinite ||
      filasFifo.any((f) => !f.monto.isFinite)) {
    return null;
  }
  // 1.50 A5a-21 (residuo adjudicado): un arrastre NEGATIVO
  // tampoco compone — es un saldo a favor disfrazado que
  // bajaría el esperado por debajo de la suma de filas.
  if (arrastre < 0) return null;
  // DIN2-5-24 (1.49): la foto se deduplica por (tabla, id)
  // ANTES de componer — la misma fila dos veces (un cruce
  // espejo+cola del llamador) sumaba dos veces en el
  // esperado y viajaba duplicada en op_ids: arrastre
  // fantasma contra el esperado exacto del servidor. La
  // primera aparición manda (orden FIFO intacto); una
  // foto sin duplicados compone exactamente igual.
  final vistas = <String>{};
  final filas = <FilaCobro>[
    for (final f in filasFifo)
      if (vistas.add('${f.tabla}|${f.id}')) f,
  ];
  final total =
      arrastre + filas.fold(0.0, (a, f) => a + f.monto);
  // SL-4 · BG-02: SIN tolerancia hacia arriba — la misma
  // regla del servidor. La tolerancia de 0.01 solo vale por
  // debajo (redondeos al teclear de menos); con monto =
  // total + 0.01 el compositor entregaba MÁS que el
  // esperado y el «restante» salía negativo. La comparación
  // va redondeada a 2 decimales: el ruido de float
  // (100.01 - 100 = 0.010000000000005) no puede decidir.
  final meta = _redondear2(monto);
  if (meta > _redondear2(total)) return null;
  final cubiertas = <FilaCobro>[];
  var acumulado = arrastre;
  if (meta > _redondear2(arrastre)) {
    var n = 0;
    while (n < filas.length && acumulado < meta) {
      cubiertas.add(filas[n]);
      acumulado += filas[n].monto;
      n++;
    }
    // G#4 (auditoría Hy4): cierre de neteo. Si fuera del
    // prefijo queda el reverso de una venta ya consumida,
    // cerrar sin él deja el reverso huérfano restando en
    // la foto para siempre y un arrastre fantasma (el
    // servidor acepta: su esperado es la suma de los ids
    // incluidos). El prefijo se extiende en orden FIFO
    // hasta ese reverso y, si al netear baja de la meta,
    // sigue consumiendo hasta cubrir el monto otra vez;
    // la pareja venta+reverso siempre viaja junta.
    var extendido = true;
    // 1.49 (A5a-10): el conjunto de ids consumidos se mantiene
    // INCREMENTALMENTE (se añade cada fila al cubrirla) en vez
    // de reconstruirlo desde cero en cada vuelta del cierre de
    // neteo — era O(n²) con pendientes largos. El contenido del
    // conjunto en cada comprobación es idéntico al de antes:
    // los ids de servicio_ventas de las filas ya cubiertas.
    // (Integración DIN2-5: el recorrido va sobre `filas`, la
    // foto ya deduplicada por DIN2-5-24, no sobre filasFifo.)
    final idsConsumidos = <int>{
      for (final f in cubiertas)
        if (f.tabla == 'servicio_ventas') f.id,
    };
    void cubrir(FilaCobro f) {
      cubiertas.add(f);
      if (f.tabla == 'servicio_ventas') idsConsumidos.add(f.id);
    }

    while (extendido && n < filas.length) {
      extendido = false;
      var hasta = -1;
      for (var i = n; i < filas.length; i++) {
        final f = filas[i];
        if (f.tabla == 'servicio_ventas' &&
            f.reversoDe != null &&
            idsConsumidos.contains(f.reversoDe)) {
          hasta = i;
          break;
        }
      }
      // DIN2-5-07 (1.49): el caso INVERSO de G#4 — un
      // reverso YA consumido en el prefijo cuya VENTA quedó
      // fuera (orden no cronológico en la foto): cerrar sin
      // la venta deja la venta huérfana en la foto y podría
      // recogerse después por segunda vez, sin su reverso.
      // La pareja viaja junta en las dos direcciones.
      if (hasta < 0) {
        final ventasDeReversosConsumidos = <int>{
          for (final f in cubiertas)
            if (f.tabla == 'servicio_ventas' && f.reversoDe != null)
              f.reversoDe!,
        };
        for (var i = n; i < filas.length; i++) {
          final f = filas[i];
          if (f.tabla == 'servicio_ventas' &&
              f.reversoDe == null &&
              ventasDeReversosConsumidos.contains(f.id)) {
            hasta = i;
            break;
          }
        }
      }
      if (hasta >= 0) {
        while (n <= hasta) {
          cubrir(filas[n]);
          acumulado += filas[n].monto;
          n++;
        }
        extendido = true;
      }
      while (acumulado < meta && n < filas.length) {
        cubrir(filas[n]);
        acumulado += filas[n].monto;
        n++;
        extendido = true;
      }
    }
  }
  final esperado = _redondear2(
      arrastre + cubiertas.fold(0.0, (a, f) => a + f.monto));
  final opIds = <String, List<int>>{
    'pagos': [],
    'pagos_diarios': [],
    'ventas_suplementos': [],
    'servicio_ventas': [],
    'adelantos': [],
  };
  for (final f in cubiertas) {
    // 1.50 A5a-21: sin `!` sobre la tabla — una fila de una
    // tabla fuera del conjunto fijo se omite de op_ids en
    // vez de tumbar la composición entera con un null-check.
    opIds[f.tabla]?.add(f.id);
  }
  return CobroParcialCompuesto(
    opIds: opIds,
    montoEsperado: esperado,
    // 1.26.1 (ajuste 3 de Argón): el entregado también
    // viaja redondeado a 2 decimales, como el esperado
    // y el nuevo arrastre.
    montoEntregado: _redondear2(monto),
    // 1.50 A5a-21: el nuevo arrastre se calcula con la meta
    // REDONDEADA (la misma cifra que viaja como entregado):
    // con el monto crudo quedaba una desalineación de hasta
    // 0,01 entre entregado y arrastre.
    nuevoArrastre: _redondear2(
        (esperado - meta).clamp(0, double.infinity).toDouble()),
    cubiertas: cubiertas,
  );
}

/// Atajos de cantidad para la hoja: redondos útiles, la
/// mitad y el total, sin duplicados y en orden. Máximo 4.
List<({double valor, String etiqueta})> atajosCobroParcial(
    double total) {
  final res = <double, String>{};
  if (total > 1000) res[1000] = '1000';
  if (total > 2000) res[2000] = '2000';
  final mitad = (total / 2).floorToDouble();
  if (mitad > 0 && mitad < total && !res.containsKey(mitad)) {
    res[mitad] = 'Mitad';
  }
  res[total] = 'Todo';
  final ordenados = res.entries.toList()
    ..sort((a, b) => a.key.compareTo(b.key));
  return [
    for (final e in ordenados) (valor: e.key, etiqueta: e.value)
  ];
}
