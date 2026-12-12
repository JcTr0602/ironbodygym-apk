/// P-GES-08 (Gestión 1.48, familia F-CARGA): la cara pintable
/// del contrato de carga honesta (`lib/carga_honesta.dart`).
///
/// Las demás familias pintan cada fuente con [VistaFuente] y no
/// inventan su propia combinación cargando/datos/error.
library;

import 'package:flutter/material.dart';

import '../carga_honesta.dart';
import '../tiempo.dart';
import 'componentes.dart';
import 'diseno.dart'; // INTEGRACIÓN 1.48: AppEspacio vive en diseno.dart desde F2S

/// Banda de error que se pinta SOBRE el contenido bueno cuando
/// una recarga falla: nombra la hora del fallo (La Habana) y
/// ofrece reintentar la fuente. Nunca sustituye al contenido.
class BandaErrorSobreDatos extends StatelessWidget {
  /// Hora del error (de `EstadoFuente.horaError`).
  final DateTime? horaError;

  /// Texto corto del fallo, en llano. Por defecto el genérico
  /// del contrato.
  final String mensaje;

  final VoidCallback? onReintentar;

  const BandaErrorSobreDatos({
    super.key,
    required this.horaError,
    this.mensaje = 'No se pudo actualizar',
    this.onReintentar,
  });

  @override
  Widget build(BuildContext context) {
    final hora = horaError == null ? '' : ' · ${fechaAbsoluta(horaError)}';
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: ErrorInline('$mensaje$hora')),
          if (onReintentar != null)
            TextButton(
              onPressed: onReintentar,
              child: const Text('Reintentar'),
            ),
        ],
      ),
    );
  }
}

/// Pinta UNA fuente según su [EstadoFuente], aplicando el
/// contrato sin que la pantalla decida a mano:
///
/// - Con dato bueno (fresco o conservado): pinta [conDatos];
///   si además la fuente está en `error`, antepone
///   [BandaErrorSobreDatos] con la hora del fallo — el error va
///   SOBRE los datos, nunca en su lugar.
/// - `cargando` sin dato bueno: [EstadoCargando] con
///   [textoCargando].
/// - `error` sin dato bueno: [EstadoError] con la hora del
///   fallo en el detalle y Reintentar si hay [onReintentar].
class VistaFuente<T> extends StatelessWidget {
  final EstadoFuente<T> estado;

  /// Constructor del contenido con el dato pintable (fresco o
  /// último bueno conservado).
  final Widget Function(T valor) conDatos;

  final VoidCallback? onReintentar;
  final String textoCargando;

  const VistaFuente({
    super.key,
    required this.estado,
    required this.conDatos,
    this.onReintentar,
    this.textoCargando = 'Cargando…',
  });

  @override
  Widget build(BuildContext context) {
    // 1.50 (A7f-11): la rama manda por PRESENCIA explícita
    // (tieneDato), no por `valor != null` — un null
    // verificado de un T nullable es dato y se pinta con
    // conDatos, no se queda en «Cargando…» perpetuo.
    if (estado.tieneDato) {
      final valor = estado.valor as T;
      if (!estado.conError) return conDatos(valor);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          BandaErrorSobreDatos(
            horaError: estado.horaError,
            onReintentar: onReintentar,
          ),
          conDatos(valor),
        ],
      );
    }
    if (estado.conError) {
      return EstadoError(
        detalle: estado.horaError == null
            ? null
            : 'Falló a las ${fechaAbsoluta(estado.horaError)}',
        onReintentar: onReintentar,
      );
    }
    return EstadoCargando(texto: textoCargando);
  }
}
