/// F3B-47 · La fila ÚNICA de las listas hermanas
/// Congelaciones y Congelados: 64 dp de alto mínimo,
/// avatar con iniciales, nombre y el vencimiento/pausa en
/// el subtítulo con la redacción que traiga quien la
/// monta (una sola redacción por superficie, nunca ISO
/// crudo). La acción (Descongelar, Aprobar…) vive en el
/// [trailing] de cada lista; la plantilla es la misma.
library;

import 'package:flutter/material.dart';

import 'componentes.dart';
import 'diseno.dart';

class FilaCongelacion extends StatelessWidget {
  final String nombre;
  final String subtitulo;
  final VoidCallback? onTap;
  final Widget? trailing;

  const FilaCongelacion({
    super.key,
    required this.nombre,
    required this.subtitulo,
    this.onTap,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final iniciales = nombre.trim().isEmpty
        ? '?'
        : nombre
            .trim()
            .split(RegExp(r'\s+'))
            .take(2)
            .map((p) => p[0].toUpperCase())
            .join();
    return Tarjeta(
      padding: EdgeInsets.zero,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadio.lg),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: AppEspacio.md, vertical: AppEspacio.sm),
              child: Row(
                children: [
                  CircleAvatar(
                    backgroundColor:
                        AppColores.info.withValues(alpha: 0.15),
                    child: Text(iniciales,
                        style: AppTexto.etiqueta.copyWith(
                            color: AppColores.info,
                            fontWeight: FontWeight.bold)),
                  ),
                  const SizedBox(width: AppEspacio.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(nombre, style: AppTexto.subtitulo),
                        Text(subtitulo,
                            style: AppTexto.secundario.copyWith(
                                color: AppColores.textoSecundario(
                                    context))),
                      ],
                    ),
                  ),
                  if (trailing != null) trailing!,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
