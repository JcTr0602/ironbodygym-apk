// lib/estimador_descarga.dart (Gestion) — porte verbatim de la canonica GymCuba (ley de paridad del actualizador)
// 0.4.2 · §B + SUMA 5: la capa de PRESENTACIÓN del
// progreso de la descarga, separada del motor a
// propósito: estima velocidad y tiempo restante SOLO
// de las muestras (instante, bytes) que la pantalla va
// leyendo del estado PERSISTIDO — el mismo estado que
// pinta la notificación del sistema, para que ambas
// superficies cuenten lo mismo.
//
// Las reglas de fluidez que lleguen de la cadena de
// revisión (suavizado de la barra, textos por etapa) se
// aplican AQUÍ y en la pantalla, sin tocar el motor de
// descarga: esta clase no conoce archivos, red ni
// estados; solo muestras y aritmética.

/// Una muestra de progreso: bytes acumulados en un
/// instante.
class MuestraDescarga {
  final DateTime instante;
  final int bytes;
  const MuestraDescarga(this.instante, this.bytes);
}

/// Estimador de velocidad por ventana deslizante.
class EstimadorDescarga {
  /// Cuánto pasado mira la ventana: lo bastante para no
  /// bailar con cada ráfaga, lo bastante poco para notar
  /// un corte en segundos.
  final Duration ventana;

  /// Lapso mínimo entre la primera y la última muestra
  /// para atreverse a dar una cifra.
  final Duration lapsoMinimo;

  final List<MuestraDescarga> _muestras = [];

  /// 1.47 (foto única de progreso): el instante del
  /// último AVANCE real (bytes nuevos) y el último
  /// conteo registrado — la base del estancamiento
  /// honesto: sin bytes nuevos en ≥ 4 s, la foto
  /// expone red estancada y velocidad/ETA nulas, en
  /// vez de congelar la última cifra (instrucción del
  /// anillo, Fase 2.1).
  DateTime? _ultimoAvanceEn;
  int? _ultimosBytes;

  EstimadorDescarga({
    this.ventana = const Duration(seconds: 20),
    this.lapsoMinimo = const Duration(milliseconds: 1500),
  });

  /// El instante del último avance real, o null si la
  /// pasada aún no registra muestras.
  DateTime? get ultimoAvanceEn => _ultimoAvanceEn;

  /// Registra una muestra. Las muestras con bytes
  /// MENORES que la última (una vía nueva, un reinicio)
  /// reinician la ventana: mezclar dos descargas daría
  /// una velocidad falsa.
  void registrar(DateTime instante, int bytes) {
    final previos = _ultimosBytes;
    if (previos != null && bytes < previos) {
      // Reinicio de ventana: la muestra que la abre
      // es la base de la pasada nueva (su instante
      // cuenta como el arranque para el estancamiento).
      _muestras.clear();
      _ultimoAvanceEn = instante;
    } else if (previos == null || bytes > previos) {
      _ultimoAvanceEn = instante;
    }
    _ultimosBytes = bytes;
    _muestras.add(MuestraDescarga(instante, bytes));
    final corte = instante.subtract(ventana);
    _muestras.removeWhere((m) => m.instante.isBefore(corte));
  }

  /// ¿La red está estancada a las [ahora]? Sin bytes
  /// nuevos desde hace [umbral] (4 s por defecto, el
  /// de la instrucción del anillo) habiendo muestras
  /// de una pasada: la velocidad y la ETA dejan de
  /// decirse (ver [velocidadEn] y [etaEn]).
  bool redEstancada(DateTime ahora,
      {Duration umbral = const Duration(seconds: 4)}) {
    final avance = _ultimoAvanceEn;
    if (avance == null || _muestras.isEmpty) return false;
    return ahora.difference(avance) >= umbral;
  }

  /// La velocidad a las [ahora]: null si la red está
  /// estancada — la cifra congelada no se sigue
  /// enseñando como si fuera viva.
  double? velocidadEn(DateTime ahora) =>
      redEstancada(ahora) ? null : bytesPorSegundo();

  /// La ETA a las [ahora]: null si la red está
  /// estancada o no hay velocidad útil.
  Duration? etaEn(DateTime ahora, int restantes) =>
      redEstancada(ahora) ? null : etaPara(restantes);

  /// Velocidad media de la ventana, en bytes/segundo.
  /// Null si aún no hay base para decir una cifra (la
  /// pantalla enseña entonces solo los bytes). Cero si
  /// hay base y los bytes NO avanzan: la pantalla lo
  /// dice en llano («Esperando respuesta de la red…»).
  double? bytesPorSegundo() {
    if (_muestras.length < 2) return null;
    final primera = _muestras.first;
    final ultima = _muestras.last;
    final segundos =
        ultima.instante.difference(primera.instante).inMilliseconds /
            1000.0;
    if (segundos * 1000 < lapsoMinimo.inMilliseconds) return null;
    return (ultima.bytes - primera.bytes) / segundos;
  }

  /// Tiempo estimado para bajar [restantes] bytes a la
  /// velocidad actual. Null si no hay velocidad útil.
  Duration? etaPara(int restantes) {
    final v = bytesPorSegundo();
    if (v == null || v <= 0 || restantes <= 0) return null;
    return Duration(seconds: (restantes / v).ceil());
  }

  /// Olvida las muestras (cambio de vía o de release).
  /// Tras reiniciar no se expone velocidad ni ETA
  /// hasta la primera muestra fresca de la pasada
  /// actual (la ventana nace vacía y el avance, sin
  /// base).
  void reiniciar() {
    _muestras.clear();
    _ultimoAvanceEn = null;
    _ultimosBytes = null;
  }
}

/// El tiempo restante en palabras de la casa: «Quedan
/// unos 40 s», «Quedan unos 2 min», «Queda ~1 min».
/// Función pura, compartida por la pantalla y sus tests.
String textoQuedan(Duration eta) {
  final s = eta.inSeconds;
  if (s <= 45) return 'Quedan unos $s s';
  final min = (s / 60).round();
  if (min <= 1) return 'Queda ~1 min';
  return 'Quedan unos $min min';
}
