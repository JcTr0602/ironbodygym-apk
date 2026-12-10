/// F3B-22 (1.48): VENTANA DE DETALLE COMÚN de un aviso —
/// Mis avisos, Avisos para entrenadores y la Bandeja
/// comparten la misma ventana al tocar un aviso: título
/// y cuerpo COMPLETOS, metadatos reales (etiqueta/valor,
/// solo los que existen) y las acciones de esa superficie
/// al pie, fijas. Sin acción de pie inventada: si la
/// superficie no pasa acciones, la ventana no lleva pie.
library;

import 'package:flutter/material.dart';

import 'diseno.dart';
import 'hoja_accion.dart';

/// Una fila de metadato real de la ventana de aviso.
typedef MetadatoAviso = ({String etiqueta, String valor});

/// Abre la ventana común de detalle de un aviso.
Future<void> mostrarVentanaDetalleAviso(
  BuildContext context, {
  required String titulo,
  required String cuerpo,
  List<MetadatoAviso> metadatos = const [],
  Widget? acciones,
  IconData icono = Icons.campaign_rounded,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => HojaAccion(
      titulo: titulo,
      icono: icono,
      cuerpo: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(cuerpo, style: AppTexto.cuerpo),
          for (final m in metadatos) ...[
            const SizedBox(height: AppEspacio.sm),
            Text('${m.etiqueta}: ${m.valor}',
                style: AppTexto.secundario),
          ],
        ],
      ),
      pie: acciones,
    ),
  );
}
