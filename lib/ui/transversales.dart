/// 1.48 · Patrones transversales de mejora (oleada F3B-TRANS).
///
/// Primitivas comunes construidas sobre la cáscara de la casa
/// ([Tarjeta], [BotonPrimario], [DialogoApp], [HojaAccion]):
/// barra fija de acción (F3B-02), vista previa viva (F3B-07),
/// zona de riesgo (F3B-14), confirmación con la consecuencia
/// en el botón (F3B-24), tarjeta de decisión (F3B-30),
/// cabeceras pegajosas (F3B-31), barra de contexto (F3B-32),
/// resumen vivo (F3B-33), fila de persona (F3B-34) y
/// [AvatarPersona] (F3B-49). F3B-01 (MoneyHero) queda
/// DIFERIDA-POR-TENSIÓN: no vive aquí.
///
/// Marca: naranja #E8821A + grafito vía [AppColores]; sin
/// sombras nuevas; el dorado no se usa en estas primitivas.
/// Todas son PROPUESTA para el veredicto visual de Jc sobre
/// capturas reales del banco; no se cierran por compilar.
library;

import 'package:flutter/material.dart';

import 'componentes.dart';
import 'diseno.dart';

// ---------------------------------------------------------------------------
// F3B-02 · Barra fija de acción primaria con su estado justo encima
// ---------------------------------------------------------------------------

/// Primitiva única de pie fijo: la acción principal vive en
/// una barra inferior sobre el área segura (y sobre el
/// teclado si está abierto, vía `viewInsets`), con UNA línea
/// de estado / impedimento / error inmediatamente encima.
/// Nunca dos primarios fijos a la vez: la barra admite una
/// acción secundaria opcional a la izquierda, de peso menor.
/// El botón no cambia de tamaño según el estado: el estado
/// es solo la línea de texto, nunca un botón distinto.
class BarraAccionFija extends StatelessWidget {
  /// Texto de la acción principal (p. ej. «Cobrar»).
  final String textoAccion;

  /// Acción principal; null = deshabilitada (el motivo va en
  /// [estado]).
  final VoidCallback? onAccion;
  final IconData? iconoAccion;

  /// Línea de estado justo encima del botón: impedimento,
  /// error o resumen corto. Null = sin línea (sin hueco).
  final String? estado;

  /// True si [estado] es un error (color semántico de error;
  /// nunca solo por color: el texto lo dice).
  final bool estadoEsError;

  /// Acción secundaria opcional (peso menor, a la izquierda).
  final String? textoSecundaria;
  final VoidCallback? onSecundaria;

  final bool cargando;

  const BarraAccionFija({
    super.key,
    required this.textoAccion,
    required this.onAccion,
    this.iconoAccion,
    this.estado,
    this.estadoEsError = false,
    this.textoSecundaria,
    this.onSecundaria,
    this.cargando = false,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        decoration: BoxDecoration(
          color: AppColores.superficie(context),
          border: Border(
            top: BorderSide(color: AppColores.borde(context)),
          ),
        ),
        padding: const EdgeInsets.fromLTRB(
            AppEspacio.lg, AppEspacio.sm, AppEspacio.lg, AppEspacio.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (estado != null && estado!.isNotEmpty) ...[
              Semantics(
                liveRegion: true,
                child: Text(
                  estado!,
                  style: AppTexto.secundario.copyWith(
                    color: estadoEsError
                        ? AppColores.error
                        : AppColores.textoSecundario(context),
                  ),
                ),
              ),
              const SizedBox(height: AppEspacio.sm),
            ],
            Row(
              children: [
                if (textoSecundaria != null) ...[
                  BotonSecundario(
                    texto: textoSecundaria!,
                    expandido: false,
                    onPressed: onSecundaria,
                  ),
                  const SizedBox(width: AppEspacio.sm),
                ],
                Expanded(
                  child: BotonPrimario(
                    texto: textoAccion,
                    icono: iconoAccion,
                    cargando: cargando,
                    onPressed: cargando ? null : onAccion,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Envuelve el cuerpo de una pantalla, hoja o lista de
/// decisión con su [BarraAccionFija] al pie: el cuerpo ocupa
/// el resto y la barra queda anclada al pulgar, por encima
/// del teclado cuando este se abre.
class ConBarraAccionFija extends StatelessWidget {
  final Widget cuerpo;
  final BarraAccionFija barra;

  const ConBarraAccionFija({
    super.key,
    required this.cuerpo,
    required this.barra,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Column(
        children: [
          Expanded(child: cuerpo),
          barra,
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// F3B-07 · Vista previa viva en los editores
// ---------------------------------------------------------------------------

/// Marco de vista previa viva: mientras se escribe en un
/// editor, enseña el resultado TAL COMO SALDRÁ (aviso del
/// cliente, tarjeta de catálogo, anuncio). Dos formas con la
/// misma API: bloque dentro del scroll del formulario, o
/// tira fija expandible ([fija]=true) que no desplaza el
/// formulario ni hace perder el campo: la tira se ancla y se
/// expande sobre su propio alto acotado.
class VistaPreviaViva extends StatefulWidget {
  /// El contenido ya renderizado tal como lo verá el
  /// destinatario; el editor lo reconstruye al teclear.
  final Widget hijo;

  /// Rótulo de la previa; por defecto «Así se verá».
  final String rotulo;

  /// True = tira fija expandible (editores largos); false =
  /// bloque normal dentro del scroll.
  final bool fija;

  const VistaPreviaViva({
    super.key,
    required this.hijo,
    this.rotulo = 'Así se verá',
    this.fija = false,
  });

  @override
  State<VistaPreviaViva> createState() => _VistaPreviaVivaState();
}

class _VistaPreviaVivaState extends State<VistaPreviaViva> {
  bool _expandida = false;

  @override
  Widget build(BuildContext context) {
    final cabecera = Row(
      children: [
        Icon(Icons.visibility_outlined,
            size: 18, color: AppColores.textoNaranja(context)),
        const SizedBox(width: AppEspacio.sm),
        Expanded(
          child: Text(widget.rotulo, style: AppTexto.etiqueta),
        ),
        if (widget.fija)
          IconButton(
            icon: Icon(_expandida
                ? Icons.expand_less_rounded
                : Icons.expand_more_rounded),
            tooltip: _expandida ? 'Contraer previa' : 'Ampliar previa',
            onPressed: () => setState(() => _expandida = !_expandida),
          ),
      ],
    );
    final cuerpo = widget.fija && !_expandida
        ? ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 120),
            child: SingleChildScrollView(
              physics: const NeverScrollableScrollPhysics(),
              child: widget.hijo,
            ),
          )
        : widget.hijo;
    return Tarjeta(
      padding: const EdgeInsets.all(AppEspacio.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          cabecera,
          const SizedBox(height: AppEspacio.sm),
          cuerpo,
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// F3B-14 · Zona de riesgo separada al final, en todas partes
// ---------------------------------------------------------------------------

/// Grupo final separado y rotulado para las acciones
/// destructivas o irreversibles: vive AL FINAL del scroll,
/// lejos de las acciones seguras, con rótulo propio y borde
/// de peligro. Nunca aloja un primario neutro: sus hijos
/// deben ser [BotonPeligro] o filas equivalentes de peligro.
class ZonaRiesgo extends StatelessWidget {
  final List<Widget> hijos;
  final String rotulo;

  const ZonaRiesgo({
    super.key,
    required this.hijos,
    this.rotulo = 'Zona de riesgo',
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: AppEspacio.xxl),
        Row(
          children: [
            const Icon(Icons.warning_amber_rounded,
                size: 18, color: AppColores.error),
            const SizedBox(width: AppEspacio.sm),
            Text(rotulo,
                style: AppTexto.etiqueta
                    .copyWith(color: AppColores.error)),
          ],
        ),
        const SizedBox(height: AppEspacio.sm),
        Tarjeta(
          colorBorde: AppColores.error,
          padding: const EdgeInsets.all(AppEspacio.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < hijos.length; i++) ...[
                if (i > 0) const SizedBox(height: AppEspacio.sm),
                hijos[i],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// F3B-24 · Confirmaciones: la consecuencia va en el botón
// ---------------------------------------------------------------------------

/// Confirmación destructiva de la casa sobre [DialogoApp]:
/// el título es verbo + persona, la PRIMERA línea del cuerpo
/// es la consecuencia crítica (importe exacto, conteo,
/// duración) y el botón destructivo la nombra en corto
/// ([etiquetaBoton], p. ej. «Purgar 12 caducados» o
/// «Suspender a Ana») en vez de un «Confirmar» genérico.
/// Devuelve true solo si se pulsa el botón destructivo.
Future<bool> mostrarConfirmacionConsecuencia(
  BuildContext context, {
  required String titulo,
  required String consecuencia,
  required String etiquetaBoton,
  String? detalle,
  String cancelar = 'Cancelar',
  IconData icono = Icons.warning_amber_rounded,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => DialogoApp(
      titulo: titulo,
      iconoTitulo: icono,
      colorIconoTitulo: AppColores.error,
      contenido: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(consecuencia,
              style: AppTexto.cuerpo
                  .copyWith(fontWeight: FontWeight.w600)),
          if (detalle != null && detalle.isNotEmpty) ...[
            const SizedBox(height: AppEspacio.sm),
            Text(detalle, style: AppTexto.secundario),
          ],
        ],
      ),
      acciones: [
        BotonSecundario(
          texto: cancelar,
          expandido: false,
          onPressed: () => Navigator.pop(ctx, false),
        ),
        BotonPeligro(
          texto: etiquetaBoton,
          icono: null,
          expandido: false,
          onPressed: () => Navigator.pop(ctx, true),
        ),
      ],
    ),
  );
  return ok == true;
}
