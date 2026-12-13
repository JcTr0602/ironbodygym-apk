/// 1.46 · G146-10 (pedido de Jc, 2026-12-05): «Vista
/// del cliente» del editor de planes — ver el plan TAL
/// COMO lo verá la persona en su app (objetivo de
/// cabecera, línea de macros y el cuerpo en Markdown)
/// ANTES de guardarlo, para corregir sobre lo que se
/// va a ver y no sobre el texto crudo.
///
/// Es una VISTA de solo lectura del contenido en curso
/// del editor (incluye cambios sin guardar): no lee ni
/// escribe nada en el servidor.
library;

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import 'app_bar.dart';
import 'diseno.dart';
import 'editor_plan_nutricional.dart' show MacrosPlan;
import 'markdown_anuncios.dart';

class VistaPlanCliente extends StatelessWidget {
  const VistaPlanCliente({
    super.key,
    required this.nombreCliente,
    required this.objetivo,
    required this.contenido,
    required this.macros,
  });

  final String nombreCliente;
  final String objetivo;
  final String contenido;
  final MacrosPlan macros;

  /// La línea de macros tal como se resume para la
  /// persona: solo las cifras que existen, en su orden.
  String get _lineaMacros {
    final partes = <String>[
      if (macros.kcal != null) '${macros.kcal} kcal',
      if (macros.proteinaG != null)
        'Proteína ${macros.proteinaG} g',
      if (macros.carbosG != null)
        'Carbohidratos ${macros.carbosG} g',
      if (macros.grasasG != null) 'Grasas ${macros.grasasG} g',
    ];
    return partes.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final texto = contenido.trim();
    return Scaffold(
      appBar: appBarIron( 'Vista del cliente'),
      // 1.50 A6d-07 (CONSERVAR): SingleChildScrollView +
      // MarkdownBody(shrinkWrap) con cabecera desplazable —
      // diseño vigente mientras no haya planes reales lo
      // bastante largos para notar el coste.
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppEspacio.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.visibility_rounded,
                    size: 16,
                    color: AppColores.textoSecundario(context)),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Así verá el plan $nombreCliente en su app',
                    style: AppTexto.secundario.copyWith(
                        color:
                            AppColores.textoSecundario(context)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppEspacio.md),
            Text(objetivo, style: AppTexto.tituloPagina),
            if (!macros.vacio) ...[
              const SizedBox(height: AppEspacio.sm),
              Text(_lineaMacros,
                  style: AppTexto.subtitulo.copyWith(
                      color: AppColores.exitoOscuro)),
            ],
            const SizedBox(height: AppEspacio.md),
            if (texto.isEmpty)
              Text('(El plan aún no tiene texto)',
                  style: AppTexto.secundario.copyWith(
                      color: AppColores.textoSecundario(context)))
            else
              MarkdownBody(
                data: texto,
                shrinkWrap: true,
                styleSheet: hojaMarkdownAnuncios(context),
              ),
          ],
        ),
      ),
    );
  }
}
