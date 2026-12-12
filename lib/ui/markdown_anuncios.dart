/// ANUNCIOS P-10/P-06 — el render Markdown de los
/// anuncios en Gestión, equivalente a hojaMarkdownIron
/// de Clientes (hoja_markdown_iron.dart) pero con los
/// tokens de Gestión: cuerpo Barlow de la casa,
/// titulares con los roles de la casa (tituloPagina /
/// titulo / subtitulo en negrita), cita con borde
/// naranja de 4 dp y enlaces en naranja subrayados. Antes la previa del editor y la tarjeta
/// del panel pintaban MarkdownBody SIN hoja, sin
/// onTapLink y sin imageBuilder (adjudicación AH-01):
/// lo que el dueño veía NO era lo que ve el cliente.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:url_launcher/url_launcher.dart';

import 'componentes.dart';
import 'diseno.dart';

/// La hoja de los anuncios en Gestión (previa del
/// editor y cuerpo de la tarjeta del panel).
/// INT-CORR-G: los titulares salen de los ROLES de la
/// casa (tituloPagina 20 · titulo 18 · subtitulo en
/// negrita 15) y el strong del peso declarado
/// (AppPesos.bold) — la primera versión componía
/// TextStyle sueltos con Barlow Condensed, fontSize
/// literales y w800, fuera de la frontera de familias
/// y de la escalera (censos gestion130_oleada8 y
/// tipografia_136 313/315/316 en rojo). Condensed
/// queda, por ADJ-TIPO-02, solo en cifras grandes y
/// en el nombre de la ficha.
MarkdownStyleSheet hojaMarkdownAnuncios(BuildContext context) {
  final base = AppTexto.cuerpo.copyWith(height: 1.55);
  return MarkdownStyleSheet(
    p: base,
    listBullet: base.copyWith(color: AppColores.naranjaOscuro),
    h1: AppTexto.tituloPagina,
    h2: AppTexto.titulo,
    h3: AppTexto.subtitulo.copyWith(fontWeight: AppPesos.bold),
    strong: base.copyWith(fontWeight: AppPesos.bold),
    em: base.copyWith(fontStyle: FontStyle.italic),
    blockquote: base.copyWith(color: AppColores.carbon),
    // F2G-20 (125-11): la cita NO repite la banda naranja del
    // anuncio (un color, un significado): fondo y sangría,
    // sin segunda raya naranja.
    blockquoteDecoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(AppRadio.sm),
    ),
    code: AppTexto.codigo.copyWith(
      backgroundColor:
          Theme.of(context).colorScheme.surfaceContainerHighest,
    ),
    a: base.copyWith(
      color: AppColores.naranjaOscuro,
      decoration: TextDecoration.underline,
    ),
  );
}

/// ANUNCIOS P-06 (adjudicación A3 = AH-02): las imágenes
/// Markdown de un anuncio, bajo control — placeholder de
/// la casa mientras cargan, tope de altura ≈220 dp y,
/// si la carga falla (sin red), un sustituto discreto
/// en vez del recuadro roto por defecto.
Widget imagenMarkdownAnuncio(Uri uri, String? titulo, String? alt) {
  // La firma de flutter_markdown no pasa BuildContext:
  // el Builder lo captura para el tema.
  return Builder(
    builder: (context) => ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 220),
      child: Image.network(
        uri.toString(),
        // A10-08·l: decodificación acotada al tope visible
        // (220 dp de alto, ancho de pantalla) — antes la
        // imagen de red se decodificaba a tamaño completo.
        cacheWidth: 1080,
        // F2G-20 (125-12): el alt recibido se usa (semántica).
        semanticLabel: (alt != null && alt.trim().isNotEmpty)
            ? alt
            : titulo,
        fit: BoxFit.contain,
        loadingBuilder: (context, hijo, progreso) {
          if (progreso == null) return hijo;
          return Container(
            // F2G-20 (125-13): los tres estados reservan la
            // MISMA altura — el anuncio no salta al leer.
            height: 120,
            alignment: Alignment.center,
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: const CircularProgressIndicator(strokeWidth: 2),
          );
        },
        errorBuilder: (context, error, stack) => Container(
          height: 120,
          alignment: Alignment.center,
          padding:
              const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.image_not_supported_outlined, size: 18),
              const SizedBox(width: 8),
              // F2G-20 (125-12): no se afirma una causa no
              // probada (un 404 no es «sin conexión»).
              Text(
                  (alt != null && alt.trim().isNotEmpty)
                      ? 'No se pudo cargar la imagen ($alt)'
                      : 'No se pudo cargar la imagen',
                  style: AppTexto.secundario),
            ],
          ),
        ),
      ),
    ),
  );
}

/// ¿El enlace se puede abrir? Solo http/https (wa.me
/// entra por https). Cualquier otro esquema no se abre.
bool esEnlaceAbribleAnuncio(String? href) {
  if (href == null) return false;
  final uri = Uri.tryParse(href.trim());
  return uri != null && (uri.scheme == 'http' || uri.scheme == 'https');
}

/// Apertura de enlaces de la previa/tarjeta con la
/// misma validación de esquemas que Clientes (P-05):
/// http/https se abre fuera; otro esquema se copia al
/// portapapeles y se avisa con texto honesto.
Future<void> abrirEnlaceAnuncio(BuildContext context, String? href) async {
  final destino = (href ?? '').trim();
  if (!esEnlaceAbribleAnuncio(destino)) {
    // F2G-20 (125-15): con destino vacío no se copia nada y no
    // se dice que se copió; el texto solo afirma lo hecho.
    if (destino.isEmpty) {
      if (context.mounted) {
        mostrarSnack(context,
            'Ese enlace no lleva a ninguna dirección.',
            significado: SignificadoChip.alerta);
      }
      return;
    }
    await Clipboard.setData(ClipboardData(text: destino));
    if (context.mounted) {
      mostrarSnack(context,
          'Ese enlace no se puede abrir desde la app: se copió '
          'para que lo revises.',
          significado: SignificadoChip.alerta);
    }
    return;
  }
  final ok = await launchUrl(Uri.parse(destino),
      mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) {
    // F2G-20 (125-15): si abrir falla, la copia es el respaldo
    // — un solo canal de error y con salida.
    await Clipboard.setData(ClipboardData(text: destino));
    if (context.mounted) {
      mostrarSnack(context,
          'No se pudo abrir el enlace: se copió para que lo '
          'revises.',
          significado: SignificadoChip.error);
    }
  }
}

/// El cuerpo de un anuncio tal como lo pinta Clientes:
/// barra lateral naranja de la banda + título (si lo
/// hay) + el Markdown con la hoja de la casa. Lo usan la
/// tarjeta del panel (P-10) y la vista previa del editor.
class CuerpoAnuncioGestion extends StatelessWidget {
  final String? titulo;
  final String cuerpoMd;

  const CuerpoAnuncioGestion({
    super.key,
    required this.titulo,
    required this.cuerpoMd,
  });

  @override
  Widget build(BuildContext context) {
    // F2G-20 (125-16): cuerpo vacío no pinta contenedor con
    // borde y sangría sin contenido.
    if (cuerpoMd.trim().isEmpty) {
      if (titulo == null || titulo!.trim().isEmpty) {
        return const SizedBox.shrink();
      }
      return Text(titulo!, style: AppTexto.tituloPagina);
    }
    return Container(
      decoration: const BoxDecoration(
        border: Border(
          left: BorderSide(color: AppColores.naranja, width: 4),
        ),
      ),
      padding: const EdgeInsets.only(left: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (titulo != null && titulo!.trim().isNotEmpty) ...[
            Text(titulo!, style: AppTexto.tituloPagina),
            const SizedBox(height: 4),
          ],
          MarkdownBody(
            data: cuerpoMd,
            // F2G-20 (125-14): con título propio, el h1 del
            // cuerpo baja un escalón — dos titulares al mismo
            // nivel no.
            styleSheet: (titulo != null && titulo!.trim().isNotEmpty)
                ? hojaMarkdownAnuncios(context)
                    .copyWith(h1: AppTexto.titulo)
                : hojaMarkdownAnuncios(context),
            imageBuilder: imagenMarkdownAnuncio,
            onTapLink: (texto, href, tituloEnlace) =>
                abrirEnlaceAnuncio(context, href),
          ),
        ],
      ),
    );
  }
}
