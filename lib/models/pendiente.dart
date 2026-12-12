/// Modelos de dominio para "Pendiente a recoger" v2.
/// Agrupación Entrenador > Días. Testeable sin SQLite.
library;

import '../tiempo.dart';

/// Un pago individual pendiente de entrega.
class PagoPendiente {
  final int id;
  final double monto;
  final String moneda; // 'CUP' o 'USD'
  final DateTime fecha;
  final String tipo; // 'mensual', 'diario', etc.
  final String descripcion;
  final String entrenador;
  // Fix #17 (Sol): ID estable del entrenador para agrupar.
  // El nombre es solo presentación.
  final String trainerTelegramId;

  const PagoPendiente({
    required this.id,
    required this.monto,
    required this.moneda,
    required this.fecha,
    required this.tipo,
    required this.descripcion,
    required this.entrenador,
    this.trainerTelegramId = '',
  });

  /// Fix #26 (Sol): valida en vez de inventar defaults.
  /// Retorna null si el registro es inválido (sin ID, monto
  /// nulo o cero, fecha inválida). El llamador debe filtrar
  /// los null.
  /// 1.23 S2-1: un reverso de servicio trae monto NEGATIVO y
  /// debe contar — netea contra su venta en esta vista
  /// agrupada igual que en detallePendienteEntrenador. Solo
  /// el tipo 'servicio' admite monto < 0.
  static PagoPendiente? tryFromMap(Map<String, dynamic> map) {
    // 1.36 H-B2 (136-682): el id se lee TOLERANTE (num o
    // texto): el cast duro `as int?` lanzaba TypeError con
    // un id en double/texto y tumbaba la agrupación entera,
    // contra el contrato de esta función (null si inválido).
    final idCrudo = map['id'];
    final id = idCrudo is num
        ? idCrudo.toInt()
        : int.tryParse('${idCrudo ?? ''}');
    if (id == null || id <= 0) return null;
    // DIN2-2-01 (1.49): tipo y moneda se NORMALIZAN antes
    // de juzgarlos — el productor vivo ya los emite
    // canónicos, pero un 'usd' o un ' Mensual ' de una
    // fuente futura no debe volver la fila invisible ni
    // reclasificarla: se lee en su forma canónica o se
    // descarta si de verdad no es una moneda/tipo de la
    // casa.
    final tipo = '${map['tipo'] ?? 'mensual'}'.trim().toLowerCase();
    // 1.50 (A2-24·C): monto tolerante — un num o su texto
    // valen; cualquier otra cosa es fila inválida (null),
    // nunca un TypeError que tumbe la agrupación entera.
    final montoCrudo = map['monto'];
    final monto = montoCrudo is num
        ? montoCrudo.toDouble()
        : (montoCrudo is String
            ? double.tryParse(montoCrudo.trim())
            : null);
    if (monto == null || monto == 0) return null;
    if (monto < 0 && tipo != 'servicio') return null;
    final fechaRaw = map['creada_en'] ?? map['fecha'];
    final fechaParsed = fechaRaw == null
        ? null
        : DateTime.tryParse('$fechaRaw');
    if (fechaParsed == null) return null;
    final monedaCruda = map['moneda'];
    final moneda = monedaCruda == null
        ? null
        : '$monedaCruda'.trim().toUpperCase();
    if (moneda != null && moneda != 'CUP' && moneda != 'USD') {
      return null;
    }
    return PagoPendiente(
      id: id,
      monto: monto,
      moneda: moneda ?? 'CUP',
      fecha: aHabana(fechaParsed),
      tipo: tipo,
      // 1.50 (A2-24·C): textos tolerantes — un valor no
      // textual degrada al default, no lanza.
      descripcion:
          map['descripcion'] is String ? map['descripcion'] as String : '',
      entrenador: map['entrenador_nombre'] is String
          ? map['entrenador_nombre'] as String
          : 'Sin asignar',
      // Fix #17: conservar el ID aunque el nombre cambie.
      trainerTelegramId:
          '${map['trainer_telegram_id'] ?? map['entrenador_id'] ?? ''}',
    );
  }

  factory PagoPendiente.fromMap(Map<String, dynamic> map) {
    // Compatibilidad: delega a tryFromMap, lanza si inválido.
    final p = tryFromMap(map);
    if (p == null) {
      throw FormatException(
          'PagoPendiente inválido: $map');
    }
    return p;
  }
}

/// Pagos de un entrenador agrupados por día.
class PendienteDia {
  final DateTime fecha;
  final List<PagoPendiente> pagos;

  const PendienteDia({required this.fecha, required this.pagos});

  // A2-10·C: memos por instancia (Expando: la clase sigue
  // siendo const). Los totales no dependen del día; la
  // antigüedad se memoiza POR DÍA de La Habana (al cambiar
  // el día se recalcula, como mandaba la adjudicación).
  static final _totalesExpando =
      Expando<Map<String, double>>('pendienteDiaTotales');
  static final _antiguedadExpando =
      Expando<int>('pendienteDiaAntiguedad');
  static final _antiguedadDiaExpando =
      Expando<int>('pendienteDiaAntiguedadDia');

  double totalPorMoneda(String moneda) {
    final memo = _totalesExpando[this] ??= <String, double>{};
    return memo[moneda] ??= pagos
        .where((p) => p.moneda == moneda)
        .fold(0.0, (acc, p) => acc + p.monto);
  }

  int get diasDeAntiguedad {
    // Gemini: usar UTC para evitar problemas con DST.
    // v1.3.4: hora de La Habana, no la del dispositivo.
    final hoy = ahoraHabana();
    final selloDia = hoy.year * 10000 + hoy.month * 100 + hoy.day;
    if (_antiguedadDiaExpando[this] == selloDia) {
      return _antiguedadExpando[this]!;
    }
    final f =
        DateTime.utc(fecha.year, fecha.month, fecha.day);
    final h =
        DateTime.utc(hoy.year, hoy.month, hoy.day);
    final d = h.difference(f).inDays;
    _antiguedadExpando[this] = d;
    _antiguedadDiaExpando[this] = selloDia;
    return d;
  }

  String get etiquetaFecha {
    final d = diasDeAntiguedad;
    if (d == 0) return 'HOY';
    if (d == 1) return 'AYER';
    // 136-682: una fecha futura (reloj/reloj del servidor)
    // no es «HACE -1 DÍAS»: sale con su fecha.
    if (d >= 2 && d <= 3) return 'HACE $d DÍAS';
    return '${fecha.day.toString().padLeft(2, '0')}/'
        '${fecha.month.toString().padLeft(2, '0')}';
  }

  /// Nivel de alerta: 0=normal, 1=aviso (2-3 días), 2=crítico (4+).
  int get nivelAlerta {
    final d = diasDeAntiguedad;
    if (d >= 4) return 2;
    if (d >= 2) return 1;
    return 0;
  }

  List<int> get ids => pagos.map((p) => p.id).toList();

  /// IDs separados por tipo (Gemini: evita colisión pagos/pagos_diarios).
  List<int> get mensualIds => pagos
      .where((p) => p.tipo == 'mensual')
      .map((p) => p.id)
      .toList();
  List<int> get diarioIds => pagos
      .where((p) => p.tipo == 'diario')
      .map((p) => p.id)
      .toList();

  /// v1.3.1 (Alto #1): IDs de ventas de suplementos para confirmar entrega.
  List<int> get suplementoIds => pagos
      .where((p) => p.tipo == 'suplemento')
      .map((p) => p.id)
      .toList();

  /// post-1.8.0 (ítem 10): IDs de ventas de servicios (dosis, combos
  /// y pomos de agua en efectivo) para confirmar su entrega.
  List<int> get servicioIds => pagos
      .where((p) => p.tipo == 'servicio')
      .map((p) => p.id)
      .toList();
}

/// UID único para optimistic UI (tipo + id).
extension PagoPendienteUid on PagoPendiente {
  String get uid => '${tipo}_$id';
}

/// Todo lo pendiente de un entrenador, agrupado por días.
class EntrenadorPendiente {
  final String nombre;
  // Fix #17 (Sol): ID estable para agrupar/identificar.
  final String trainerTelegramId;
  final List<PendienteDia> dias;

  const EntrenadorPendiente(
      {required this.nombre,
      this.trainerTelegramId = '',
      required this.dias});

  // A2-10·C: total por moneda memoizado por instancia.
  static final _totalesExpando =
      Expando<Map<String, double>>('entrenadorPendienteTotales');

  double totalPorMoneda(String moneda) {
    final memo = _totalesExpando[this] ??= <String, double>{};
    return memo[moneda] ??= dias.fold(
        0.0, (acc, d) => acc + d.totalPorMoneda(moneda));
  }

  int get totalPagos =>
      dias.fold(0, (acc, d) => acc + d.pagos.length);

  bool get tieneRetraso =>
      dias.any((d) => d.nivelAlerta > 0);

  /// (M2-BC C3) días del pago pendiente más viejo del
  /// entrenador (0 si no tiene días): la antigüedad que
  /// colorea su tarjeta (verde → ámbar → rojo).
  int get diasMasViejo => dias.fold(
      0, (m, d) => d.diasDeAntiguedad > m ? d.diasDeAntiguedad : m);

  /// (M2-BC C3) peor nivel de alerta entre sus días
  /// (0 normal, 1 aviso, 2 crítico): el color de urgencia
  /// de la tarjeta sale de aquí, no de un día suelto.
  int get nivelAlertaMax =>
      dias.fold(0, (m, d) => d.nivelAlerta > m ? d.nivelAlerta : m);

  List<int> get todosLosIds =>
      dias.expand((d) => d.ids).toList();
}

/// Agrupa una lista plana de pagos en entrenadores > días.
/// Orden descendente por fecha dentro de cada entrenador.
/// Fix #17 (Sol): agrupa por trainerTelegramId (estable),
/// no por nombre (puede duplicarse).
/// Fix #26: filtra registros inválidos vía tryFromMap.
/// Fix #15: separa pagos por moneda en días distintos para evitar
/// confirmar CUP+USD juntos.
List<EntrenadorPendiente> procesarPendientes(
    List<Map<String, dynamic>> registrosPlanos) {
  final porEntrenador =
      <String, List<PagoPendiente>>{};
  final nombres = <String, String>{};
  for (final raw in registrosPlanos) {
    final pago = PagoPendiente.tryFromMap(raw);
    if (pago == null) continue; // Fix #26: descartar inválidos
    // Clave: telegram_id si existe, si no el nombre (legacy).
    final clave = pago.trainerTelegramId.isNotEmpty
        ? 'id:${pago.trainerTelegramId}'
        : 'nom:${pago.entrenador}';
    porEntrenador.putIfAbsent(clave, () => []).add(pago);
    nombres[clave] = pago.entrenador;
  }

  return porEntrenador.entries.map((entry) {
    // Fix #15: agrupar por fecha+moneda para no mezclar CUP/USD.
    final porFechaMoneda =
        <String, List<PagoPendiente>>{};
    for (final pago in entry.value) {
      final key =
          '${pago.fecha.year}-${pago.fecha.month.toString().padLeft(2, '0')}-${pago.fecha.day.toString().padLeft(2, '0')}'
          '|${pago.moneda}';
      porFechaMoneda.putIfAbsent(key, () => []).add(pago);
    }

    final dias = porFechaMoneda.entries.map((f) {
      final partes = f.key.split('|');
      // 136-682: dentro del día, lo más reciente primero
      // (antes el orden era el de llegada de la lista).
      final ordenados = [...f.value]
        ..sort((a, b) => b.fecha.compareTo(a.fecha));
      return PendienteDia(
        fecha: DateTime.parse(partes[0]),
        pagos: ordenados,
      );
    }).toList()
      ..sort((a, b) => b.fecha.compareTo(a.fecha));

    final clave = entry.key;
    final tid = clave.startsWith('id:')
        ? clave.substring(3)
        : '';
    return EntrenadorPendiente(
        nombre: nombres[clave] ?? 'Sin asignar',
        trainerTelegramId: tid,
        dias: dias);
  }).toList();
}

/// 1.26.1 (ajuste 1 de Argón): como [procesarPendientes],
/// pero reinyecta la tarjeta sintética (sin días) de
/// cada entrenador que sigue debiendo solo saldo de
/// cobros parciales ([arrastres] vivo > 0.01) y ya no
/// tiene pagos en los crudos. Sin ella, la vista
/// optimista tras un cobro parcial haría desaparecer
/// la tarjeta de un saldo que sigue vivo.
List<EntrenadorPendiente> reconstruirEntrenadores(
  List<Map<String, dynamic>> crudos,
  Map<String, double> arrastres, {
  Map<String, String> nombresPrevios = const {},
  // 1.39 (Argón M3B-02): arrastres USD y claves a
  // conservar — la reconstrucción optimista solo miraba
  // el arrastre CUP: una tarjeta sintética USD o una de
  // solo-exceso/solo-historial desaparecía de la lista
  // tras cualquier cobro optimista aunque su saldo o su
  // historial siguieran vivos.
  Map<String, double> arrastresUsd = const {},
  Set<String> conservar = const {},
}) {
  final lista = procesarPendientes(crudos);
  final presentes = {for (final e in lista) e.trainerTelegramId};
  void sintetizar(String clave) {
    if (presentes.contains(clave)) return;
    presentes.add(clave);
    lista.add(EntrenadorPendiente(
      nombre: nombresPrevios[clave] ?? 'Entrenador',
      trainerTelegramId: clave,
      dias: const [],
    ));
  }

  for (final entry in arrastres.entries) {
    if (entry.value <= 0.01) continue;
    sintetizar(entry.key);
  }
  for (final entry in arrastresUsd.entries) {
    if (entry.value <= 0.01) continue;
    sintetizar(entry.key);
  }
  for (final clave in conservar) {
    sintetizar(clave);
  }
  return lista;
}
