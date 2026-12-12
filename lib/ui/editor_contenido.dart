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

/// A10-13·j: el diálogo de «hay una versión más nueva» al
/// ABRIR un editor de contenido (Guía y GymPedia comparten
/// título, cuerpo y botones): true si el dueño elige
/// cargar lo publicado; false si abre el borrador o cierra.
Future<bool> preguntarCargarPublicadoAlAbrir(
  BuildContext context, {
  required int base,
  required int rev,
}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Hay una versión más nueva'),
      content: Text('Este borrador partió de la revisión $base '
          'y lo publicado ya va por la $rev.\n\n'
          'Puedes cargar lo publicado (el borrador viejo se '
          'elimina) o abrir el borrador de todas formas.'),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Abrir el borrador')),
        FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Cargar lo publicado')),
      ],
    ),
  );
  return r == true;
}

/// A10-13·j: el diálogo de obsolescencia al PUBLICAR un
/// editor de contenido: devuelve la respuesta cruda del
/// diálogo (true = recargar desde lo publicado); los
/// efectos de la recarga quedan en cada editor.
Future<bool?> preguntarRecargaAlPublicar(
  BuildContext context, {
  required String titulo,
  required int base,
  required int rev,
}) {
  return showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(titulo),
      content: Text('La versión publicada ya va por la revisión $rev y tu '
          'borrador partió de la $base. Si publicas ahora, '
          'pisas esa versión más nueva.\n\n'
          'Puedes recargar el borrador desde lo publicado (pierdes '
          'tus cambios sin guardar) o cancelar.'),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancelar')),
        FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Recargar desde lo publicado')),
      ],
    ),
  );
}
