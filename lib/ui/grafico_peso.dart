// lib/ui/grafico_peso.dart
// v1.3.9 Sprint 2: gráfico de evolución de peso (adaptado
// de app clientes v0.4). Usa el modelo Medicion local
// (pesoKg + createdAt).
//
// 1.25 T109: el dibujo vive ahora en el componente
// genérico GraficoMetricaGestion (eje de tiempo real,
// toque con valor y fecha, serie plana centrada y
// guías rotuladas, el estándar de Clientes 0.15). Esta
// clase queda como el adaptador del peso: misma firma
// de siempre para su llamador en la pestaña de progreso.
import 'package:flutter/material.dart';

import '../tiempo.dart';
import 'grafico_metrica.dart';
import 'pestana_progreso.dart';

/// 1.36 H-C1 (136-400): validez de fecha de un punto de
/// serie, UNA sola regla para los dos filtros: nada de
/// época (antes de 2000) y nada del futuro (una fecha
/// corrupta por delante de hoy aplastaba el eje igual
/// que la de 1970).
bool fechaPuntoSerieValida(DateTime f, DateTime ahora) =>
    f.year >= 2000 && !f.isAfter(ahora);

/// Yunque R5-M9-2/M9-4: los puntos de peso VÁLIDOS de la
/// lista (peso > 0 y fecha no época). Es la serie que
/// pinta el gráfico y el conteo que decide su rama.
// 1.49 (A6d-19): el peso ES el caso particular de la
// serie opcional con valor = pesoKg (el filtro de validez
// era el mismo literalmente duplicado en las dos).
List<PuntoSerie> puntosPesoValidos(List<Medicion> mediciones) =>
    serieMetricaOpcional(mediciones, (m) => m.pesoKg);

class GraficoPesoEntrenador extends StatelessWidget {
  final List<Medicion> mediciones;

  const GraficoPesoEntrenador({super.key, required this.mediciones});

  @override
  Widget build(BuildContext context) {
    return GraficoMetricaGestion(
      titulo: 'Evolución de peso',
      unidad: 'kg',
      puntos: puntosPesoValidos(mediciones),
    );
  }
}

/// 1.25 T109: la serie de una métrica opcional de las
/// mediciones (cintura, brazo, muslo...): solo entran
/// las mediciones que la traen, en el orden dado.
List<PuntoSerie> serieMetricaOpcional(
    List<Medicion> mediciones, double? Function(Medicion) valor) {
  // 1.49 (A6d-08): «ahora» se pide UNA vez por serie y el
  // valor de cada medicion se extrae UNA vez (antes
  // ahoraHabana() y valor(m) se repetian por punto).
  final ahora = ahoraHabana();
  return [
    for (final m in mediciones)
      // Yunque R5-M9-3: el mismo filtro de validez que el
      // peso y que validarMedicion (<= 0 o NaN no es una
      // medición): un 0 legado en el espejo caía como punto
      // real y arrastraba el eje a cero. Y sin fechas época
      // (R5-M9-2). 1.28 (M4-A12): sin valor no hay punto
      // (antes el peso ausente entraba como 0 inventado).
      if (_valorSerieValido(valor(m), m.createdAt, ahora)
          case final v?)
        PuntoSerie(m.createdAt, v),
  ];
}

/// El valor valido de una medicion para la serie: el
/// propio valor si pasa el filtro (presente, > 0, finito
/// y fecha ni epoca ni futura); null si no entra.
double? _valorSerieValido(double? v, DateTime fecha, DateTime ahora) =>
    (v != null && v > 0 && v.isFinite && fechaPuntoSerieValida(fecha, ahora))
        ? v
        : null;
