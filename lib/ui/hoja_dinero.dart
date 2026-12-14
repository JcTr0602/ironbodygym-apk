/// F3B-18 (1.48): piezas de superficie de la HOJA DE
/// DINERO ÚNICA — el esqueleto entrada→confirmación→recibo
/// que comparten liquidación, recogida y confirmaciones
/// de arqueo vive en `HojaAccion`/`DialogoApp`; aquí vive
/// lo que faltaba para que las tres hablen igual:
///
/// - [ResumenDineroTresColumnas]: el resumen vivo de tres
///   columnas (esperado · entregado · lo que queda) que se
///   repinta mientras se teclea, SIN fórmulas propias: el
///   llamador pasa las tres cifras ya calculadas con sus
///   predicados de siempre (esta pieza no toca dinero,
///   solo lo presenta).
/// - [FilaReciboHojaDinero]: la fila etiqueta/valor del
///   estado-recibo en la misma hoja.
library;

import 'package:flutter/material.dart';

import '../negocio.dart' show fmtMonto;
import 'componentes.dart';
import 'diseno.dart';

/// Resumen vivo de tres columnas de una hoja de dinero.
/// Las cifras llegan calculadas por el llamador; una
/// columna con cero NO se pinta como «0» protagonista:
/// la tercera columna dice su palabra («Completo») cuando
/// no queda nada, en la línea de la cáscara honesta.
class ResumenDineroTresColumnas extends StatelessWidget {
  final double esperado;
  final double entregado;
  final double queda;
  final String moneda;
  final String etiquetaEsperado;
  final String etiquetaEntregado;
  final String etiquetaQueda;

  /// 1.50 (A5c-18, ADJ-150-09): el campo de entregado está
  /// vacío o es inválido — no hay cifra que resumir: las
  /// columnas Entregado/Queda pintan «—» y jamás un
  /// «Completo» falso calculado contra el esperado.
  final bool entregadoSinDato;

  const ResumenDineroTresColumnas({
    super.key,
    required this.esperado,
    required this.entregado,
    required this.queda,
    required this.moneda,
    this.etiquetaEsperado = 'Esperado',
    this.etiquetaEntregado = 'Entregado',
    this.etiquetaQueda = 'Queda',
    this.entregadoSinDato = false,
  });

  Widget _columna(String etiqueta, String valor, {bool manda = false}) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(etiqueta,
              style: AppTexto.metadato,
              maxLines: 1,
              overflow: TextOverflow.ellipsis),
          const SizedBox(height: 2),
          // 1.50 (B9b-13): la cifra va con tabulares, a
          // una línea y escalando si no cabe (FittedBox) —
          // como la fila del recibo de esta misma hoja;
          // antes la columna ni alineaba dígitos ni
          // acotaba el texto.
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(valor,
                maxLines: 1,
                style: AppTexto.cuerpo.copyWith(
                    fontWeight:
                        manda ? FontWeight.w700 : FontWeight.w600,
                    fontFeatures: const [
                      FontFeature.tabularFigures()
                    ])),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 1.50 (B9b-13): «Completo» es SOLO sin resto y sin
    // sobrante — antes queda <= 0,01 también pintaba
    // «Completo» con un queda NEGATIVO (sobró dinero) y
    // el sobrante se disimulaba; ahora el sobrante se
    // pinta como su cifra, con su signo.
    final completo =
        !entregadoSinDato && queda >= -0.01 && queda <= 0.01;
    return Semantics(
      label: entregadoSinDato
          ? '$etiquetaEsperado: ${fmtMonto(esperado)} $moneda. '
              '$etiquetaEntregado: sin importe escrito.'
          : '$etiquetaEsperado: ${fmtMonto(esperado)} $moneda. '
              '$etiquetaEntregado: ${fmtMonto(entregado)} $moneda. '
              '${completo ? 'Completo' : '$etiquetaQueda: ${fmtMonto(queda)} $moneda'}',
      child: Tarjeta(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _columna(etiquetaEsperado, '${fmtMonto(esperado)} $moneda'),
            _columna(etiquetaEntregado,
                entregadoSinDato ? '—' : '${fmtMonto(entregado)} $moneda'),
            _columna(
              etiquetaQueda,
              entregadoSinDato
                  ? '—'
                  : completo
                      ? 'Completo'
                      : '${fmtMonto(queda)} $moneda',
              // 1.50 (B9b-13): la columna del queda MANDA
              // también cuando dice «Completo» — es el
              // mensaje de la hoja; antes el completo iba
              // con MENOS peso que un resto cualquiera.
              manda: !entregadoSinDato,
            ),
          ],
        ),
      ),
    );
  }
}

/// Fila etiqueta/valor del recibo que cierra una hoja de
/// dinero (la misma anatomía en liquidación, recogida y
/// confirmación de arqueo).
class FilaReciboHojaDinero extends StatelessWidget {
  final String etiqueta;
  final String valor;
  final bool manda;

  /// 1.49 (A5c-09): la anatomía que el diálogo de confirmar
  /// liquidación de arqueo reimplementaba por su cuenta —
  /// destacado (cifra a 18), color del valor y relleno
  /// vertical propio. Sin llamadores previos, la fila
  /// compartida los expone sin cambiar a nadie más.
  final bool destacado;
  final Color? color;
  final double? rellenoVertical;

  const FilaReciboHojaDinero({
    super.key,
    required this.etiqueta,
    required this.valor,
    this.manda = false,
    this.destacado = false,
    this.color,
    this.rellenoVertical,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding:
          EdgeInsets.symmetric(vertical: rellenoVertical ?? AppEspacio.xs),
      child: Row(
        children: [
          Expanded(child: Text(etiqueta, style: AppTexto.secundario)),
          Text(valor,
              style: AppTexto.cuerpo.copyWith(
                  fontWeight:
                      manda ? FontWeight.w700 : FontWeight.w600,
                  fontSize: destacado ? 18 : null,
                  color: color,
                  fontFeatures: const [
                    FontFeature.tabularFigures()
                  ])),
        ],
      ),
    );
  }
}
