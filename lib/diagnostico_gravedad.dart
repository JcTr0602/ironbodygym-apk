/// 1.48 F3B-39 · Gravedad común de Diagnóstico y
/// Verificación: las comprobaciones se leen en tres
/// grupos — «Requiere atención» (expandido y ordenado),
/// «Revisar» (solo si hay elementos) y «En orden» (plegado
/// a una línea con conteo). La clasificación vive aquí,
/// pura, para que ambas pantallas hablen la misma gravedad
/// (antes cada una ordenaba por su cuenta: F2D-28 en
/// Diagnóstico, el chip resumen en Verificación).
library;

/// Gravedad de una comprobación de sistema.
enum GravedadAdmin { atencion, revisar, enOrden }

/// La gravedad de un VALOR de fila de diagnóstico, con el
/// vocabulario que ya traen los datos: «ERROR…» exige
/// atención; «SIN VERIFICAR…» pide revisar (la cifra puede
/// ser de una lectura anterior); el resto está en orden.
GravedadAdmin gravedadDeValorDiagnostico(String valor) {
  if (valor.startsWith('ERROR')) return GravedadAdmin.atencion;
  if (valor.startsWith('SIN VERIFICAR')) return GravedadAdmin.revisar;
  return GravedadAdmin.enOrden;
}

/// Agrupa [items] por gravedad conservando el orden
/// relativo dentro de cada grupo. Los tres grupos vienen
/// siempre en el mapa (vacíos si no hay elementos): quien
/// pinta decide — «Revisar» solo se pinta si tiene
/// elementos y «En orden» se pliega a una línea con su
/// conteo (F3B-39).
Map<GravedadAdmin, List<T>> agruparPorGravedad<T>(
  Iterable<T> items,
  GravedadAdmin Function(T) gravedadDe,
) {
  final grupos = <GravedadAdmin, List<T>>{
    GravedadAdmin.atencion: <T>[],
    GravedadAdmin.revisar: <T>[],
    GravedadAdmin.enOrden: <T>[],
  };
  for (final item in items) {
    grupos[gravedadDe(item)]!.add(item);
  }
  return grupos;
}
