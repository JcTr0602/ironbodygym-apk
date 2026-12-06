// lib/foto_progreso.dart (Gestion) — 1.47 · G147-02
// (Fase 2 de la instrucción del anillo, adjudicada
// contra el código vivo de Clientes y alineada aquí):
// la FOTO ÚNICA de progreso de la actualización.
//
// Un objeto inmutable calculado sobre UNA instancia
// del estado persistido + el estimador + el progreso
// del aplicador, en un instante dado. La pantalla
// deriva de la foto TODO lo que pinta del progreso
// (la cifra del anillo, la fila de datos, la línea de
// estancamiento): alimentadas por la misma foto, las
// superficies no pueden contradecirse — que era el
// agujero de la pintura vieja, donde la barra, el %
// y la velocidad salían de tres cálculos distintos.
//
// Reglas que la foto garantiza:
// · El porcentaje entero se trunca y se acota a 99
//   mientras bajados < total; el 100 solo existe con
//   bajados >= total (sin 100 % falso). Sin total no
//   hay porcentaje (null: el anillo va indeterminado).
// · Con la red estancada (≥ 4 s sin bytes nuevos), la
//   velocidad y la ETA son null: la foto no congela
//   la última cifra como si fuera viva.
import 'actualizador_estado.dart';
import 'estimador_descarga.dart';

class FotoProgresoActualizacion {
  const FotoProgresoActualizacion({
    required this.fase,
    required this.via,
    required this.bajados,
    required this.total,
    required this.porcentajeEntero,
    required this.bytesPorSegundo,
    required this.eta,
    required this.redEstancada,
    required this.progresoAplicacion,
  });

  /// Calcula la foto sobre [estado] (una sola
  /// instancia: la que la pantalla acaba de leer),
  /// con el [estimador] alimentado por esa misma
  /// lectura y el reloj [ahora] para el estancamiento.
  factory FotoProgresoActualizacion.desde({
    required EstadoDescarga estado,
    required EstimadorDescarga estimador,
    required DateTime ahora,
    double? progresoAplicacion,
  }) {
    final esParche = estado.via == ViaDescarga.parche;
    final bajados =
        esParche ? estado.parcheDownloadedBytes : estado.downloadedBytes;
    final total = esParche ? estado.parcheSizeBytes : estado.sizeBytes;
    final int? porcentaje;
    if (total <= 0) {
      porcentaje = null;
    } else if (bajados >= total) {
      porcentaje = 100;
    } else {
      porcentaje = ((bajados * 100) ~/ total).clamp(0, 99);
    }
    final estancada = estado.fase == FaseDescarga.descargando &&
        estimador.redEstancada(ahora);
    return FotoProgresoActualizacion(
      fase: estado.fase,
      via: estado.via,
      bajados: bajados,
      total: total,
      porcentajeEntero: porcentaje,
      bytesPorSegundo:
          estancada ? null : estimador.velocidadEn(ahora),
      eta: estancada ? null : estimador.etaEn(ahora, total - bajados),
      redEstancada: estancada,
      progresoAplicacion: progresoAplicacion,
    );
  }

  final FaseDescarga fase;
  final ViaDescarga via;

  /// Los bytes y el total DE LA VÍA en curso (el
  /// parche manda sus contadores; la completa, los
  /// suyos — la lección H-21 de la 1.44).
  final int bajados;
  final int total;

  /// El % entero honesto (ver la regla de la clase);
  /// null sin total: progreso indeterminado.
  final int? porcentajeEntero;

  /// La velocidad viva; null sin base o con la red
  /// estancada.
  final double? bytesPorSegundo;

  /// El tiempo que queda; null sin velocidad útil o
  /// con la red estancada.
  final Duration? eta;

  /// Sin bytes nuevos en ≥ 4 s durante la descarga.
  final bool redEstancada;

  /// La fracción de la aplicación del parche (0..1)
  /// cuando el aplicador la reporta; null si no.
  final double? progresoAplicacion;

  /// La fracción para el anillo según la fase: la de
  /// la descarga en `descargando`/`pausada`, la del
  /// aplicador en `aplicando`, y null (indeterminado)
  /// en el resto.
  double? get fraccionAnillo {
    switch (fase) {
      case FaseDescarga.descargando:
      case FaseDescarga.pausada:
        if (total <= 0) return null;
        return (bajados / total).clamp(0.0, 1.0);
      case FaseDescarga.aplicando:
        return progresoAplicacion?.clamp(0.0, 1.0);
      default:
        return null;
    }
  }
}
