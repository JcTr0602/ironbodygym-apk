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
                    // 1.50 A7e-16: texto con rol *Texto.
                    color: estadoEsError
                        ? AppColores.errorTexto(context)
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
          // 1.49 (A7e-06): solo el aspecto viewInsets.
          EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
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
                style: AppTexto.etiqueta.copyWith(
                    // 1.50 A7e-16: el TEXTO va con el rol
                    // *Texto (medido sobre el fondo real);
                    // el icono y el borde conservan el
                    // error brillante.
                    color: AppColores.errorTexto(context))),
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

// ---------------------------------------------------------------------------
// F3B-30 · Tarjeta de decisión común para las colas de aprobación
// 1.50 (B5b-02): la clase se llama TarjetaDecisionCola —
// convivía con la TarjetaDecision de componentes.dart
// (incidencias) con el MISMO nombre y otra anatomía.
// ---------------------------------------------------------------------------

/// Tarjeta de decisión común de las colas de aprobación
/// (Incidencias, Reportes de Comunidad, Premios por revisar,
/// Adelantos): primero el dato que decide ([datoPrincipal]:
/// objeto, motivo o caso), el contexto debajo, UNA sola
/// palabra de estado ([estadoTexto], la misma en tarjeta,
/// pestaña y diálogo) y el mismo par de acciones en el mismo
/// sitio (primaria a la derecha, secundaria a la izquierda).
/// El [motivo] se expande DENTRO de la tarjeta, sin salir de
/// la cola. Consumidores previstos: E-F3B-ADMIN y E-F3B-SIS.
class TarjetaDecisionCola extends StatefulWidget {
  /// El dato que decide: objeto, motivo o caso.
  final String datoPrincipal;

  /// Contexto secundario (persona, fecha, importe…), una o
  /// dos líneas atenuadas bajo el dato principal.
  final String? contexto;

  /// Palabra de estado única de la cola («Pendiente»,
  /// «Por revisar»…): idéntica en tarjeta/pestaña/diálogo.
  final String? estadoTexto;
  final IconData? estadoIcono;

  /// Motivo expandible en sitio (Adelantos): si viene, la
  /// tarjeta enseña «Ver motivo» y lo despliega dentro.
  final String? motivo;

  /// Par de acciones común, en el mismo sitio en toda cola.
  final String? textoAccionPrimaria;
  final VoidCallback? onAccionPrimaria;
  final String? textoAccionSecundaria;
  final VoidCallback? onAccionSecundaria;

  final VoidCallback? onTap;

  const TarjetaDecisionCola({
    super.key,
    required this.datoPrincipal,
    this.contexto,
    this.estadoTexto,
    this.estadoIcono,
    this.motivo,
    this.textoAccionPrimaria,
    this.onAccionPrimaria,
    this.textoAccionSecundaria,
    this.onAccionSecundaria,
    this.onTap,
  });

  @override
  State<TarjetaDecisionCola> createState() => _TarjetaDecisionColaState();
}

class _TarjetaDecisionColaState extends State<TarjetaDecisionCola> {
  bool _motivoAbierto = false;

  @override
  Widget build(BuildContext context) {
    final w = widget;
    return Tarjeta(
      onTap: w.onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (w.estadoTexto != null) ...[
            Row(
              children: [
                if (w.estadoIcono != null) ...[
                  Icon(w.estadoIcono,
                      size: 16,
                      color: AppColores.textoNaranja(context)),
                  const SizedBox(width: AppEspacio.xs),
                ],
                Text(w.estadoTexto!, style: AppTexto.etiqueta),
              ],
            ),
            const SizedBox(height: AppEspacio.sm),
          ],
          Text(w.datoPrincipal, style: AppTexto.subtitulo),
          if (w.contexto != null && w.contexto!.isNotEmpty) ...[
            const SizedBox(height: AppEspacio.xs),
            Text(w.contexto!, style: AppTexto.secundario),
          ],
          if (w.motivo != null && w.motivo!.isNotEmpty) ...[
            const SizedBox(height: AppEspacio.sm),
            InkWell(
              onTap: () =>
                  setState(() => _motivoAbierto = !_motivoAbierto),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_motivoAbierto ? 'Ocultar motivo' : 'Ver motivo',
                      style: AppTexto.etiqueta.copyWith(
                          color: AppColores.textoNaranja(context))),
                  Icon(
                      _motivoAbierto
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      size: 18,
                      color: AppColores.textoNaranja(context)),
                ],
              ),
            ),
            if (_motivoAbierto) ...[
              const SizedBox(height: AppEspacio.xs),
              Text(w.motivo!, style: AppTexto.cuerpo),
            ],
          ],
          if (w.textoAccionPrimaria != null ||
              w.textoAccionSecundaria != null) ...[
            const SizedBox(height: AppEspacio.md),
            Row(
              children: [
                if (w.textoAccionSecundaria != null)
                  BotonSecundario(
                    texto: w.textoAccionSecundaria!,
                    expandido: false,
                    onPressed: w.onAccionSecundaria,
                  ),
                const Spacer(),
                if (w.textoAccionPrimaria != null)
                  BotonPrimario(
                    texto: w.textoAccionPrimaria!,
                    expandido: false,
                    onPressed: w.onAccionPrimaria,
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// F3B-31 · Cabeceras pegajosas de día/sección con su subtotal
// ---------------------------------------------------------------------------

/// Cabecera pegajosa de día/sección: al hacer scroll queda
/// anclada arriba con su subtotal/total visible (por moneda,
/// sin mezclar: el llamador pasa ya la línea de subtotal
/// compuesta). Generaliza el único precedente de la casa
/// (`SliverPersistentHeader` en Actividad). Con
/// [compactaAlBajar], la cabecera reduce su padding cuando
/// está anclada (variante de la cabecera de compras).
class CabeceraPegajosaSeccion extends StatelessWidget {
  final String titulo;
  final String? subtotalTexto;
  final bool compactaAlBajar;
  final bool anclada;

  const CabeceraPegajosaSeccion({
    super.key,
    required this.titulo,
    this.subtotalTexto,
    this.compactaAlBajar = false,
    this.anclada = false,
  });

  @override
  Widget build(BuildContext context) {
    final compacta = compactaAlBajar && anclada;
    return Container(
      // 1.50 (B5b-17): la cabecera pegajosa se separa del
      // contenido con su borde inferior, como BarraContexto
      // (antes era superficie a secas y se fundía con la
      // lista al quedar anclada).
      decoration: BoxDecoration(
        color: AppColores.superficie(context),
        border: Border(
          bottom: BorderSide(color: AppColores.borde(context)),
        ),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: AppEspacio.lg,
        vertical: compacta ? AppEspacio.xs : AppEspacio.sm,
      ),
      child: Row(
        children: [
          Expanded(child: Text(titulo, style: AppTexto.cabeceraSeccion)),
          if (subtotalTexto != null && subtotalTexto!.isNotEmpty)
            Text(subtotalTexto!,
                style: AppTexto.conTabulares(AppTexto.subtitulo)),
        ],
      ),
    );
  }
}

/// Delegado listo para `SliverPersistentHeader(pinned: true)`
/// con una [CabeceraPegajosaSeccion]: informa a la cabecera
/// si está anclada para que pueda compactarse.
class DelegadoCabeceraPegajosa extends SliverPersistentHeaderDelegate {
  final String titulo;
  final String? subtotalTexto;
  final bool compactaAlBajar;

  /// 1.50 (A7e-17): escala de texto vigente al construir
  /// el delegado (MediaQuery.textScaler del llamador):
  /// las alturas 40/44 eran fijas y con letra grande la
  /// cabecera desbordaba; ahora escalan con SUELO 40/44
  /// (a escala 1.0 el delegado mide exactamente lo mismo).
  final double escalaTexto;

  const DelegadoCabeceraPegajosa({
    required this.titulo,
    this.subtotalTexto,
    this.compactaAlBajar = false,
    this.escalaTexto = 1.0,
  });

  @override
  double get minExtent => escalaTexto <= 1 ? 40 : 40 * escalaTexto;

  @override
  double get maxExtent => escalaTexto <= 1 ? 44 : 44 * escalaTexto;

  @override
  Widget build(
      BuildContext context, double shrinkOffset, bool overlapsContent) {
    return CabeceraPegajosaSeccion(
      titulo: titulo,
      subtotalTexto: subtotalTexto,
      compactaAlBajar: compactaAlBajar,
      anclada: shrinkOffset > 0 || overlapsContent,
    );
  }

  @override
  bool shouldRebuild(DelegadoCabeceraPegajosa oldDelegate) =>
      titulo != oldDelegate.titulo ||
      subtotalTexto != oldDelegate.subtotalTexto ||
      compactaAlBajar != oldDelegate.compactaAlBajar ||
      escalaTexto != oldDelegate.escalaTexto;
}

/// Atajo: el sliver de cabecera pegajosa de una sección.
SliverPersistentHeader cabeceraPegajosaSliver({
  required String titulo,
  String? subtotalTexto,
  bool compactaAlBajar = false,
}) {
  return SliverPersistentHeader(
    pinned: true,
    delegate: DelegadoCabeceraPegajosa(
      titulo: titulo,
      subtotalTexto: subtotalTexto,
      compactaAlBajar: compactaAlBajar,
    ),
  );
}

// ---------------------------------------------------------------------------
// F3B-32 · Barra de contexto pegajosa generalizada
// ---------------------------------------------------------------------------

/// Barra de contexto INTEGRADA (no chip suelto) para poner
/// bajo la cabecera de historiales, ventas, Listas, Riesgo y
/// Mi Día/Pagaron en modo Mes: período/rango con sus flechas,
/// alcance «visibles de total» y frescura dicha UNA sola vez.
/// En Por Decidir, el slot de frescura lleva el estado de
/// verificación único (mismo parámetro, otra palabra).
class BarraContexto extends StatelessWidget {
  /// Rango visible, p. ej. «1 – 10 dic 2026».
  final String periodo;
  final VoidCallback? onAnterior;
  final VoidCallback? onSiguiente;

  /// Alcance, p. ej. «12 visibles de 40»; null = sin slot.
  final String? alcance;

  /// Frescura o estado único, dicho una vez («Actualizado
  /// hace 5 min» / «Verificado»); null = sin slot.
  final String? frescura;

  const BarraContexto({
    super.key,
    required this.periodo,
    this.onAnterior,
    this.onSiguiente,
    this.alcance,
    this.frescura,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColores.superficie(context),
        border: Border(
          bottom: BorderSide(color: AppColores.borde(context)),
        ),
      ),
      padding: const EdgeInsets.symmetric(
          horizontal: AppEspacio.sm, vertical: AppEspacio.xs),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.chevron_left_rounded),
            tooltip: 'Período anterior',
            onPressed: onAnterior,
          ),
          Expanded(
            child: Text(periodo,
                style: AppTexto.subtitulo, textAlign: TextAlign.center),
          ),
          IconButton(
            icon: const Icon(Icons.chevron_right_rounded),
            tooltip: 'Período siguiente',
            onPressed: onSiguiente,
          ),
          if (alcance != null || frescura != null) ...[
            const SizedBox(width: AppEspacio.sm),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (alcance != null)
                  Text(alcance!, style: AppTexto.metadato),
                if (frescura != null)
                  Text(frescura!, style: AppTexto.metadato),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// F3B-33 · Resumen vivo antes de guardar
// ---------------------------------------------------------------------------

/// Slot de resumen vivo para el espacio justo sobre el pie
/// (pensado para vivir sobre una [BarraAccionFija]): por
/// defecto enseña UNA frase con lo ya tecleado (personas,
/// importes, período, método) para verificar en el último
/// vistazo; si falta un obligatorio, el ERROR ocupa este
/// mismo slot ([error] manda sobre [frase]). La redacción
/// literal de la frase la compone —y la aprueba— cada
/// pantalla; esta primitiva solo fija el sitio y el peso.
class ResumenVivoPie extends StatelessWidget {
  /// Frase con lo ya tecleado; null/vacía = slot colapsado.
  final String? frase;

  /// Error de obligatorio que ocupa el slot en su lugar.
  final String? error;

  const ResumenVivoPie({super.key, this.frase, this.error});

  @override
  Widget build(BuildContext context) {
    final hayError = error != null && error!.isNotEmpty;
    final texto = hayError ? error! : frase;
    if (texto == null || texto.isEmpty) {
      return const SizedBox.shrink();
    }
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.only(bottom: AppEspacio.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              hayError
                  ? Icons.error_outline_rounded
                  : Icons.fact_check_outlined,
              size: 18,
              color: hayError
                  ? AppColores.error
                  : AppColores.textoNaranja(context),
            ),
            const SizedBox(width: AppEspacio.sm),
            Expanded(
              child: Text(
                texto,
                style: AppTexto.secundario.copyWith(
                  // 1.50 A7e-16: texto con rol *Texto; el
                  // icono de al lado conserva el brillante.
                  color: hayError
                      ? AppColores.errorTexto(context)
                      : null,
                  fontWeight: hayError ? FontWeight.w600 : null,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// F3B-49 · AvatarPersona único
// ---------------------------------------------------------------------------

/// Tamaño canónico del avatar: lista o ficha.
enum TamanoAvatarPersona { lista, ficha }

/// Iniciales de un nombre completo: primera letra de la
/// primera y de la última palabra (una sola si solo hay una).
String inicialesPersona(String nombre) {
  final partes =
      nombre.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (partes.isEmpty) return '?';
  if (partes.length == 1) return partes.first[0].toUpperCase();
  return (partes.first[0] + partes.last[0]).toUpperCase();
}

/// Avatar ÚNICO de persona para todas las listas: 40 dp en
/// listas y 56 dp en fichas, foto real si la hay o iniciales,
/// etiqueta semántica con el nombre completo, y el estado
/// importante SIEMPRE con icono/palabra ([estadoIcono] /
/// [estadoTexto]) — nunca solo con un aro de color.
/// Sustituye gradualmente los avatares dispersos; no toca
/// [AvatarCliente] ni el avatar del entrenador, que migran
/// en sus propias piezas.
class AvatarPersona extends StatefulWidget {
  final String nombre;

  /// Foto ya resuelta por el llamador (ImageProvider); null =
  /// iniciales sobre grafito.
  final ImageProvider? foto;

  final TamanoAvatarPersona tamano;

  /// Estado importante: icono y/o palabra junto al avatar.
  /// Sin ellos, el avatar no afirma ningún estado.
  final IconData? estadoIcono;
  final String? estadoTexto;

  const AvatarPersona({
    super.key,
    required this.nombre,
    this.foto,
    this.tamano = TamanoAvatarPersona.lista,
    this.estadoIcono,
    this.estadoTexto,
  });

  @override
  State<AvatarPersona> createState() => _AvatarPersonaState();
}

class _AvatarPersonaState extends State<AvatarPersona> {
  // 1.50 (A7e-20): si la foto falla al decodificar, el
  // avatar cae a las iniciales — antes foto != null dejaba
  // el hijo nulo y un fallo de imagen pintaba un círculo
  // vacío sin iniciales. (La clase pasa a StatefulWidget
  // solo por esta marca; su API no cambia.)
  bool _fotoFallo = false;

  @override
  void didUpdateWidget(covariant AvatarPersona oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.foto != widget.foto) _fotoFallo = false;
  }

  double get _diametro =>
      widget.tamano == TamanoAvatarPersona.ficha ? 56 : 40;

  @override
  Widget build(BuildContext context) {
    // 1.49 (A7e-02): la foto se decodifica a la medida
    // del avatar (40/56 dp × densidad) — el provider ya
    // no pasa tal cual a CircleAvatar, que decodificaba
    // a resolución completa. Los llamadores que ya
    // entregan la foto acotada (providerFotoAcotada)
    // conservan su cota si es menor.
    final foto = widget.foto;
    final sinFoto = foto == null || _fotoFallo;
    final fotoAcotada = sinFoto
        ? null
        : ResizeImage(foto,
            width:
                (_diametro * MediaQuery.devicePixelRatioOf(context))
                    .round(),
            height:
                (_diametro * MediaQuery.devicePixelRatioOf(context))
                    .round());
    // 1.50 (B5b-08): la receta del avatar se UNIFICA con
    // la de AvatarCliente — aro con el borde del tema y
    // respaldo de iniciales en el rol naranja sobre su
    // tinte (antes: sin aro, fondo grafito constante e
    // iniciales blancas, una segunda receta para la
    // misma persona). Las escalas (40/56) no cambian.
    final avatar = Semantics(
      label: widget.nombre,
      image: true,
      child: Container(
        width: _diametro,
        height: _diametro,
        padding: const EdgeInsets.all(1),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: AppColores.borde(context)),
        ),
        child: CircleAvatar(
        radius: (_diametro - 2) / 2,
        backgroundColor:
            AppColores.naranja.withValues(alpha: 0.15),
        backgroundImage: fotoAcotada,
        // 1.50 (A7e-20): el fallo de la foto cae a las
        // iniciales (la marca la pone el callback y el
        // rebuild retira la imagen y pinta el hijo).
        onBackgroundImageError: fotoAcotada == null
            ? null
            : (_, __) {
                if (mounted) setState(() => _fotoFallo = true);
              },
        child: sinFoto
            ? Text(
                inicialesPersona(widget.nombre),
                style: AppTexto.subtitulo.copyWith(
                  // 1.50 (B5b-08): iniciales en el rol de
                  // texto naranja, como AvatarCliente.
                  color: AppColores.textoNaranja(context),
                  fontWeight: FontWeight.bold,
                  fontSize:
                      widget.tamano == TamanoAvatarPersona.ficha
                          ? 20
                          : 15,
                ),
              )
            : null,
        ),
      ),
    );
    if (widget.estadoIcono == null && widget.estadoTexto == null) {
      return avatar;
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        avatar,
        const SizedBox(width: AppEspacio.sm),
        Icon(widget.estadoIcono ?? Icons.info_outline_rounded,
            size: 16, color: AppColores.textoSecundario(context)),
        if (widget.estadoTexto != null) ...[
          const SizedBox(width: AppEspacio.xs),
          Text(widget.estadoTexto!, style: AppTexto.metadato),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// F3B-34 · Fila de persona: dinero y acción anclados, un solo distintivo
// ---------------------------------------------------------------------------

/// Prioridad del ÚNICO distintivo de una [FilaPersona]:
/// bloqueante > pendiente > secundario. La fila pinta como
/// mucho uno; el resto de señales baja al subtítulo.
enum PrioridadDistintivo { bloqueante, pendiente, secundario }

/// Un distintivo de fila: icono + palabra (nunca solo color).
class DistintivoFila {
  final String texto;
  final IconData icono;
  final PrioridadDistintivo prioridad;

  const DistintivoFila({
    required this.texto,
    required this.icono,
    this.prioridad = PrioridadDistintivo.secundario,
  });
}

/// Fila de persona/transacción transversal: a la izquierda,
/// avatar ([AvatarPersona]) + nombre y metadato; a la
/// derecha, el importe tabular y debajo UNA sola cosa — el
/// botón «Cobrar» en columna de ancho fijo donde esa acción
/// ya existe en la lista, o un único distintivo por
/// prioridad —; el resto baja a subtítulo atenuado y el slot
/// derecho vacío colapsa sin dejar hueco.
class FilaPersona extends StatelessWidget {
  final String nombre;
  final String? metadato;
  final ImageProvider? foto;

  /// Importe ya formateado por el llamador (fmtMonto de la
  /// casa); null = sin importe (el slot colapsa).
  final String? importeTexto;

  /// Distintivos candidatos: se pinta SOLO el de mayor
  /// prioridad. Si hay acción de cobro, esta manda y ningún
  /// distintivo se pinta a la derecha.
  final List<DistintivoFila> distintivos;

  /// Acción «Cobrar» de la fila, donde la lista ya la tiene:
  /// se pinta en columna de ancho fijo bajo el importe.
  final VoidCallback? onCobrar;
  final String textoCobrar;

  final VoidCallback? onTap;

  const FilaPersona({
    super.key,
    required this.nombre,
    this.metadato,
    this.foto,
    this.importeTexto,
    this.distintivos = const [],
    this.onCobrar,
    this.textoCobrar = 'Cobrar',
    this.onTap,
  });

  DistintivoFila? get _distintivoElegido {
    if (onCobrar != null || distintivos.isEmpty) return null;
    // 1.50 (A7e-11): barrido lineal al mínimo en vez de
    // copiar y ordenar la lista en cada build. El elegido
    // es el mismo (el de mayor prioridad); ante empate de
    // prioridad manda el PRIMERO de la lista — List.sort
    // no es estable y podía variar el elegido entre builds.
    var elegido = distintivos.first;
    for (final d in distintivos) {
      if (d.prioridad.index < elegido.prioridad.index) {
        elegido = d;
      }
    }
    return elegido;
  }

  @override
  Widget build(BuildContext context) {
    final distintivo = _distintivoElegido;
    final hayDerecha =
        importeTexto != null || onCobrar != null || distintivo != null;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: AppEspacio.lg, vertical: AppEspacio.sm),
        child: Row(
          children: [
            AvatarPersona(nombre: nombre, foto: foto),
            const SizedBox(width: AppEspacio.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(nombre,
                      style: AppTexto.cuerpo
                          .copyWith(fontWeight: FontWeight.w600),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                  if (metadato != null && metadato!.isNotEmpty)
                    Text(metadato!,
                        style: AppTexto.secundario,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            if (hayDerecha) ...[
              const SizedBox(width: AppEspacio.md),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (importeTexto != null)
                    Text(importeTexto!,
                        style:
                            AppTexto.conTabulares(AppTexto.subtitulo)),
                  if (onCobrar != null) ...[
                    const SizedBox(height: AppEspacio.xs),
                    // 1.50 (A7e-17): el «Cobrar» ya no va en
                    // una caja rígida de 96 dp — ancho MÍNIMO
                    // 96 y crece con la letra grande en vez
                    // de desbordar (a escala 1.0 mide igual).
                    ConstrainedBox(
                      constraints:
                          const BoxConstraints(minWidth: 96),
                      child: BotonPrimario(
                        texto: textoCobrar,
                        expandido: false,
                        onPressed: onCobrar,
                      ),
                    ),
                  ] else if (distintivo != null) ...[
                    const SizedBox(height: AppEspacio.xs),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(distintivo.icono,
                            size: 16,
                            color: distintivo.prioridad ==
                                    PrioridadDistintivo.bloqueante
                                ? AppColores.error
                                : AppColores.textoSecundario(context)),
                        const SizedBox(width: AppEspacio.xs),
                        Text(distintivo.texto, style: AppTexto.metadato),
                      ],
                    ),
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
