// lib/ui/aviso_persistente.dart (Gestión)
// F3B-27 (1.48, E-F3B-SIS): «lo que exige un siguiente
// paso nunca va en un snack» — umbral ÚNICO de canal
// para los avisos de la app:
//
// - Lo CERRADO (una confirmación sin nada pendiente:
//   «PIN configurado», «Copia copiada») va en snack: se
//   lee y desaparece, porque no queda nada que hacer.
// - Lo que EXIGE un siguiente paso va en un canal que
//   NO se borra solo: tarjeta persistente en su sección,
//   con su estado y su siguiente acción (PIN dañado,
//   respaldo incompleto, batería sin exención, resync
//   de fotos con seguimiento).
// - Si además es un PROCEDIMIENTO paso a paso, va en
//   diálogo: dura lo que su lectura (la vía que F2E-07
//   ya abrió para la exención de batería manual).
//
// La política es pura y testeable; la tarjeta es la
// superficie común que las secciones reutilizan.
import 'package:flutter/material.dart';

import 'componentes.dart';
import 'diseno.dart';

/// El canal que le toca a un aviso según el umbral
/// único de F3B-27.
enum CanalAviso {
  /// Confirmación de algo cerrado: snack transitorio.
  snackCierre,

  /// Exige un siguiente paso: tarjeta persistente en
  /// su sección, con estado y acción.
  tarjetaPersistente,

  /// Exige un siguiente paso Y es un procedimiento:
  /// diálogo que dura lo que su lectura.
  dialogoProcedimiento,
}

/// F3B-27: el umbral, en una sola función. [cerrado]
/// dice si tras el aviso no queda nada que hacer;
/// [esProcedimiento] si el siguiente paso es una
/// secuencia de pasos que hay que leer entera.
CanalAviso canalDeAviso({
  required bool cerrado,
  bool esProcedimiento = false,
}) {
  if (cerrado) return CanalAviso.snackCierre;
  if (esProcedimiento) return CanalAviso.dialogoProcedimiento;
  return CanalAviso.tarjetaPersistente;
}

/// La tarjeta persistente de F3B-27: vive en su sección
/// mientras el estado viva (la sección la pinta solo
/// cuando el estado existe — resuelto el paso, la
/// tarjeta desaparece sola). Anatomía fija: icono +
/// estado en una frase, la consecuencia en sencillo y
/// UNA acción primaria que ES el siguiente paso.
class TarjetaAvisoPersistente extends StatelessWidget {
  final IconData icono;

  /// El estado, en una frase («Tu PIN rápido está dañado»).
  final String titulo;

  /// Qué pasa si no se atiende / qué sigue, en sencillo.
  final String texto;

  /// La palabra de la única acción (el siguiente paso).
  final String textoAccion;
  final VoidCallback? onAccion;

  /// true = el estado es un fallo (borde e icono de
  /// error); false = aviso que pide paso (naranja).
  final bool esError;

  const TarjetaAvisoPersistente({
    super.key,
    required this.icono,
    required this.titulo,
    required this.texto,
    required this.textoAccion,
    required this.onAccion,
    this.esError = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = esError ? AppColores.error : AppColores.naranja;
    return Tarjeta(
      colorBorde: esError ? AppColores.error : AppColores.naranja,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icono, size: 20, color: color),
              const SizedBox(width: AppEspacio.sm),
              Expanded(
                child: Text(titulo,
                    style: AppTexto.cuerpo
                        .copyWith(fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          const SizedBox(height: AppEspacio.xs),
          Text(texto, style: AppTexto.secundario),
          // 1.50 (B7-15): sin acción no hay botón — antes se
          // pintaba un FilledButton deshabilitado sin
          // explicación, contra la política de la tarjeta
          // (UNA acción que es el siguiente paso: si no hay
          // paso, no hay botón fantasma).
          if (onAccion != null) ...[
            const SizedBox(height: AppEspacio.sm),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                onPressed: onAccion,
                child: Text(textoAccion),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 1.50 (B4a-05): franja persistente de «pausas sin
/// verificar» — cuando la lectura de congelaciones falla,
/// el conjunto de pausados queda vacío SIN ser verdad: la
/// superficie no puede limitarse a un snack que se borra;
/// la franja vive mientras el estado viva y su acción es
/// reintentar la carga. Compacta: una línea + botón.
class FranjaPausasSinVerificar extends StatelessWidget {
  final VoidCallback onReintentar;
  const FranjaPausasSinVerificar({super.key, required this.onReintentar});

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('franja-pausas-sin-verificar'),
      width: double.infinity,
      color: AppColores.alerta.withValues(alpha: 0.12),
      padding: const EdgeInsets.symmetric(
          horizontal: AppEspacio.lg, vertical: AppEspacio.xs),
      child: Row(
        children: [
          const Icon(Icons.pause_circle_outline_rounded,
              size: 18, color: AppColores.alerta),
          const SizedBox(width: AppEspacio.sm),
          const Expanded(
            child: Text(
                'Pausas por congelación sin verificar: '
                'un cliente en pausa podría parecer vencido.',
                maxLines: 2,
                overflow: TextOverflow.ellipsis),
          ),
          TextButton(
              onPressed: onReintentar,
              child: const Text('Reintentar')),
        ],
      ),
    );
  }
}
