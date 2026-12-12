/// 1.48 (F3B-38): el detalle de un anuncio o aviso en la
/// hoja ÚNICA de la casa ([HojaAccion] vía [showHojaIron]):
/// procedencia, título, fecha/alcance, cuerpo markdown
/// desplazable (la hoja ya desplaza su cuerpo) y las
/// filas etiqueta/valor SOLO si el contenido las trae.
/// Sin pie: ninguna acción inventada — la hoja enseña,
/// no decide; las acciones del anuncio siguen en su
/// tarjeta del panel. Complementa a F3S-01 (el aviso
/// flotante abre su detalle): esto es el mismo gesto
/// para los anuncios del hub/panel, en hoja.
library;

import 'package:flutter/material.dart';

import '../anuncios_admin.dart';
import 'diseno.dart';
import 'hoja_accion.dart';
import 'markdown_anuncios.dart';

/// Los datos del detalle, ya redactados por quien conoce
/// el contenido. [filas] llega SIN huecos: el llamante
/// solo añade las filas que su contenido trae de verdad
/// (una fila ausente no se pinta, jamás se rellena).
class DetalleAnuncioData {
  /// De dónde viene el anuncio («Panel de anuncios»).
  final String procedencia;

  /// El título del anuncio (la cabecera de la hoja).
  final String titulo;

  /// Fecha y/o alcance en una línea ya redactada
  /// («Todos (clientes e invitados) · Sin ventana:
  /// visible hasta retirarlo»); null si no hay qué decir.
  final String? fechaAlcance;

  /// El cuerpo en markdown, tal como lo verán los
  /// clientes (la misma hoja de render de la tarjeta).
  final String cuerpoMd;

  /// Filas etiqueta/valor del contenido (categoría,
  /// botón, conteos…), solo las que el contenido trae.
  final List<({String etiqueta, String valor})> filas;

  const DetalleAnuncioData({
    required this.procedencia,
    required this.titulo,
    this.fechaAlcance,
    required this.cuerpoMd,
    this.filas = const [],
  });
}

/// A10-11·l: la etiqueta visible de la categoría, en un
/// solo sitio (la tarjeta del panel y este detalle la
/// comparten).
String etiquetaCategoriaAnuncio(String? categoria) {
  return switch (categoria) {
    'oferta' => 'Oferta',
    'urgente' => 'Urgente',
    _ => 'Aviso',
  };
}

/// A10-11·l: el icono del botón (CTA) según su destino,
/// compartido por la tarjeta y la previa del editor.
IconData iconoCtaAnuncio(String? ctaTipo) {
  return switch (ctaTipo) {
    'whatsapp' => Icons.chat_rounded,
    'web' => Icons.language_rounded,
    _ => Icons.smartphone_rounded,
  };
}

/// A10-11·l: el formato fecha/hora corto de los anuncios
/// (d/m/a HH:mm), compartido por la ventana de la tarjeta
/// y las fechas del editor.
String fechaHoraCortaAnuncio(DateTime v) {
  return '${v.day}/${v.month}/${v.year} '
      '${v.hour.toString().padLeft(2, '0')}:'
      '${v.minute.toString().padLeft(2, '0')}';
}

/// El detalle de un [AnuncioAdmin] del panel: la ventana
/// la redacta el panel (su `_ventanaTexto`, la misma de
/// la tarjeta) y aquí solo se recogen las filas que el
/// anuncio TRAE — categoría solo si la tiene, botón solo
/// si lo tiene, conteos solo si el servidor los expuso.
DetalleAnuncioData detalleDeAnuncioAdmin(
  AnuncioAdmin a, {
  required String ventanaTexto,
}) {
  return DetalleAnuncioData(
    procedencia: 'Panel de anuncios',
    titulo: (a.titulo != null && a.titulo!.trim().isNotEmpty)
        ? a.titulo!
        : 'Sin título',
    fechaAlcance: '${a.audienciaTexto} · $ventanaTexto',
    cuerpoMd: a.cuerpoMd,
    filas: [
      if (a.categoria != null)
        (
          etiqueta: 'Categoría',
          valor: etiquetaCategoriaAnuncio(a.categoria),
        ),
      if (a.fijado) (etiqueta: 'Fijado', valor: 'Arriba del todo'),
      (
        etiqueta: 'Descartable',
        valor: a.descartable
            ? 'El cliente puede descartarlo'
            : 'El cliente no puede descartarlo',
      ),
      if (a.ctaTexto != null && a.ctaTexto!.trim().isNotEmpty)
        (etiqueta: 'Botón', valor: a.ctaTexto!),
      if (a.vistoClientes != null || a.vistoInvitados != null)
        (
          etiqueta: 'Visto por',
          valor: '${a.vistoClientes ?? '—'} clientes · '
              '${a.vistoInvitados ?? '—'} invitados',
        ),
      if (a.descartadoClientes != null || a.descartadoInvitados != null)
        (
          etiqueta: 'Descartado por',
          valor:
              '${(a.descartadoClientes ?? 0) + (a.descartadoInvitados ?? 0)}',
        ),
    ],
  );
}

/// Abre el detalle en la [HojaAccion] de la casa, sin
/// pie (sin acción inventada).
Future<void> mostrarDetalleAnuncioHoja(
  BuildContext context,
  DetalleAnuncioData d,
) {
  return showHojaIron<void>(
    context,
    titulo: d.titulo,
    icono: Icons.campaign_rounded,
    cuerpo: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          d.procedencia,
          style: AppTexto.metadato.copyWith(
              color: AppColores.textoSecundario(context)),
        ),
        if (d.fechaAlcance != null &&
            d.fechaAlcance!.trim().isNotEmpty) ...[
          const SizedBox(height: AppEspacio.xs),
          Text(d.fechaAlcance!, style: AppTexto.secundario),
        ],
        if (d.filas.isNotEmpty) ...[
          const SizedBox(height: AppEspacio.md),
          for (final f in d.filas)
            Padding(
              padding:
                  const EdgeInsets.only(bottom: AppEspacio.xs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 110,
                    child: Text(f.etiqueta,
                        style: AppTexto.secundario.copyWith(
                            fontWeight: FontWeight.w700)),
                  ),
                  Expanded(
                      child:
                          Text(f.valor, style: AppTexto.cuerpo)),
                ],
              ),
            ),
        ],
        const SizedBox(height: AppEspacio.md),
        // El cuerpo markdown íntegro, con la hoja de
        // render de la casa (la misma de la tarjeta y de
        // la previa del editor).
        CuerpoAnuncioGestion(titulo: null, cuerpoMd: d.cuerpoMd),
      ],
    ),
  );
}
