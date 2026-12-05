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

  EstimadorDescarga({
    this.ventana = const Duration(seconds: 20),
    this.lapsoMinimo = const Duration(milliseconds: 1500),
  });

  /// Registra una muestra. Las muestras con bytes
  /// MENORES que la última (una vía nueva, un reinicio)
  /// reinician la ventana: mezclar dos descargas daría
  /// una velocidad falsa.
  void registrar(DateTime instante, int bytes) {
    if (_muestras.isNotEmpty && bytes < _muestras.last.bytes) {
      _muestras.clear();
    }
    _muestras.add(MuestraDescarga(instante, bytes));
    final corte = instante.subtract(ventana);
    _muestras.removeWhere((m) => m.instante.isBefore(corte));
  }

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
  void reiniciar() => _muestras.clear();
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
