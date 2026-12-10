/// F3B-21 (1.48): CÁSCARA COMÚN de los editores de
/// contenido (Guía, GymPedia y Equipos comparten editor):
///
/// - [PieFijoEditorContenido]: la acción principal vive
///   FIJA al pie, sobre el área segura, nunca al final del
///   scroll donde hay que cazarla.
/// - [ZonaDestructivaEditor]: las destructivas viven al
///   final del scroll, en su zona separada y rotulada,
///   nunca junto a la acción principal.
/// - [TarjetaImagenHeroeEditor]: la tarjeta de imagen
///   héroe con la misma carga/error que la previa que el
///   cliente verá.
library;

import 'package:flutter/material.dart';

import 'componentes.dart';
import 'diseno.dart';

/// Pie fijo de un editor de contenido: envuelve las
/// acciones (guardar/publicar) en el área segura con el
/// padding de la casa.
class PieFijoEditorContenido extends StatelessWidget {
  final Widget child;

  const PieFijoEditorContenido({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
            AppEspacio.sm, AppEspacio.lg, AppEspacio.md),
        child: child,
      ),
    );
  }
}

/// Zona final del scroll para las acciones destructivas
/// de un editor (retirar/eliminar): separada con divisor
/// y rótulo, lejos de la acción principal fija.
class ZonaDestructivaEditor extends StatelessWidget {
  final String rotulo;
  final List<Widget> hijos;

  const ZonaDestructivaEditor({
    super.key,
    this.rotulo = 'Zona de riesgo',
    required this.hijos,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: AppEspacio.lg),
        const Divider(height: 1),
        const SizedBox(height: AppEspacio.sm),
        Text(rotulo,
            style: AppTexto.metadato.copyWith(
                color: AppColores.textoSecundario(context))),
        const SizedBox(height: AppEspacio.sm),
        ...hijos,
      ],
    );
  }
}

/// Tarjeta de imagen héroe de un editor de contenido:
/// enseña la previa con la MISMA carga y el MISMO error
/// que verá el cliente; sin imagen, el hueco lo dice en
/// palabras y ofrece la acción de elegir.
class TarjetaImagenHeroeEditor extends StatelessWidget {
  final Widget? previa;
  final String textoSinImagen;
  final VoidCallback? alElegir;
  final VoidCallback? alQuitar;

  const TarjetaImagenHeroeEditor({
    super.key,
    required this.previa,
    required this.textoSinImagen,
    this.alElegir,
    this.alQuitar,
  });

  @override
  Widget build(BuildContext context) {
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (previa != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadio.md),
              child: previa!,
            )
          else
            Text(textoSinImagen, style: AppTexto.secundario),
          const SizedBox(height: AppEspacio.sm),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: alElegir,
                  icon: const Icon(Icons.image_rounded),
                  label: const Text('Elegir imagen'),
                ),
              ),
              if (alQuitar != null) ...[
                const SizedBox(width: AppEspacio.sm),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: alQuitar,
                    icon: const Icon(Icons.delete_outline_rounded),
                    label: const Text('Quitar imagen'),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
