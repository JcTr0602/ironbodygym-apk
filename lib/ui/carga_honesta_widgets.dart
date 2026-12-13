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

  /// 1.50 (B7-04): el nombre de la fuente que falló («los
  /// cobros», «el espejo»…) — la banda NOMBRA qué falló, no
  /// solo que algo falló. Sin nombre, el texto de siempre.
  final String? nombreFuente;

  final VoidCallback? onReintentar;

  const BandaErrorSobreDatos({
    super.key,
    required this.horaError,
    this.mensaje = 'No se pudo actualizar',
    this.nombreFuente,
    this.onReintentar,
  });

  @override
  Widget build(BuildContext context) {
    final hora = horaError == null ? '' : ' · ${fechaAbsoluta(horaError)}';
    final texto = nombreFuente == null
        ? '$mensaje$hora'
        : 'No se pudo actualizar $nombreFuente$hora';
    // 1.50 (B7-12): patrón de la casa en COLUMNA (texto →
    // acción debajo, como TarjetaAvisoPersistente): en Row
    // el botón estrangulaba el texto a 360 dp.
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ErrorInline(texto),
          if (onReintentar != null)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: onReintentar,
                child: const Text('Reintentar'),
              ),
            ),
        ],
      ),
    );
  }
}

/// 1.50 (B7-04): banda fina de RECARGA sobre datos — mientras
/// una fuente recarga conservando su último dato bueno, la
/// pantalla lo dice («Actualizando… · datos de las …») en vez
/// de quedarse muda sobre cifras que pueden estar viejas.
class BandaRecargaSobreDatos extends StatelessWidget {
  /// Hora del dato bueno que se sigue pintando.
  final DateTime? horaDatoBueno;

  /// Nombre de la fuente que recarga, si la pantalla lo da.
  final String? nombreFuente;

  const BandaRecargaSobreDatos({
    super.key,
    required this.horaDatoBueno,
    this.nombreFuente,
  });

  @override
  Widget build(BuildContext context) {
    final que = nombreFuente == null ? '' : ' $nombreFuente';
    final hora = horaDatoBueno == null
        ? ''
        : ' · datos de las ${fechaAbsoluta(horaDatoBueno)}';
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: Row(
        children: [
          const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text('Actualizando$que…$hora',
                style: AppTexto.secundario),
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

  /// 1.50 (B7-04): el nombre de esta fuente para las bandas
  /// («los cobros», «el espejo»…), si la pantalla lo da.
  final String? nombreFuente;

  /// 1.50 (B7-05): el esqueleto propio de esta fuente para
  /// la carga sin dato bueno — si la pantalla lo da, manda
  /// sobre el EstadoCargando genérico (UI-09 por fuente).
  final Widget? esqueleto;

  const VistaFuente({
    super.key,
    required this.estado,
    required this.conDatos,
    this.onReintentar,
    this.textoCargando = 'Cargando…',
    this.nombreFuente,
    this.esqueleto,
  });

  @override
  Widget build(BuildContext context) {
    // 1.50 (A7f-11): la rama manda por PRESENCIA explícita
    // (tieneDato), no por `valor != null` — un null
    // verificado de un T nullable es dato y se pinta con
    // conDatos, no se queda en «Cargando…» perpetuo.
    if (estado.tieneDato) {
      final valor = estado.valor as T;
      if (estado.conError) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            BandaErrorSobreDatos(
              horaError: estado.horaError,
              nombreFuente: nombreFuente,
              onReintentar: onReintentar,
            ),
            conDatos(valor),
          ],
        );
      }
      // 1.50 (B7-04): recarga SOBRE datos — antes esta rama
      // devolvía conDatos sin decir nada: la banda fina
      // anuncia la recarga y la hora del dato bueno.
      if (estado.estaCargando) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            BandaRecargaSobreDatos(
              horaDatoBueno: estado.horaDatoBueno,
              nombreFuente: nombreFuente,
            ),
            conDatos(valor),
          ],
        );
      }
      return conDatos(valor);
    }
    if (estado.conError) {
      return EstadoError(
        detalle: estado.horaError == null
            ? null
            : 'Falló a las ${fechaAbsoluta(estado.horaError)}',
        onReintentar: onReintentar,
      );
    }
    // 1.50 (B7-05): con esqueleto propio, la carga lo pinta.
    if (esqueleto != null) return esqueleto!;
    return EstadoCargando(texto: textoCargando);
  }
}
