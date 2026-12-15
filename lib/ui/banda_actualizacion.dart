// lib/ui/banda_actualizacion.dart (Gestion)
// PORTE 1.43 · P2: la banda DELTA del aviso de version
// de Gestion y la ventana «una vez por version»
// extendida, sobre el sistema VER existente
// (lib/version_aviso.dart + la banda/ventana de
// lib/ui/home.dart).
//
// Regla de convivencia (espec, adaptacion 5): home NO
// duplica superficies — pinta ESTA banda solo cuando el
// GestorSesionActualizacion tiene oferta descargable;
// sin oferta pinta su banda VER de siempre, intacta. El
// texto con oferta sale de `textoBandaActualizacion`
// (lib/actualizacion_textos.dart) y la ligera solo se
// anuncia con el predicado compartido
// `esLigeraDisponible`/`esLigeraDisponibleAhora` en
// true (correccion N-13: texto coherente con el boton).
//
// RECTIFICACION VIGENTE (Jc, 2026-12-03): Firebase
// queda FUERA de la distribucion de Gestion y el
// respaldo es SOLO el ZIP de siempre — ni Firebase ni
// WhatsApp aparecen en los textos de la via delta. (La
// banda SIN oferta conserva el «Pedir» del VER, que es
// la superficie de siempre y no parte de esta via.)
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../actualizacion_app.dart';
import '../actualizacion_textos.dart';
import '../actualizador_estado.dart';
import '../tiempo.dart';
import '../version_aviso.dart';
import 'componentes.dart';
import 'diseno.dart';

/// F3B-26 (1.48): ¿la actualización pendiente es
/// OBLIGATORIA? Dos fuentes reales, una sola política:
/// el veredicto VER la dice «mínima» (la instalada quedó
/// bajo el suelo) y la oferta del gestor la trae marcada
/// «obligatoria»/«mínima» por el servidor. Cualquiera de
/// las dos basta; ninguna = opcional. Pura.
bool actualizacionEsObligatoria({
  VeredictoVersionGestion? veredicto,
  OfertaActualizacion? oferta,
}) =>
    (veredicto?.esMinima ?? false) || (oferta?.esObligatoria ?? false);

/// F3B-26 (1.48): la banda de Inicio SOLO aparece si la
/// actualización es obligatoria. Obligatoria = banda
/// visible al entrar; opcional = sin banda (espera en la
/// fila de Ajustes, con el mismo veredicto y su fecha);
/// al día = el veredicto ni siquiera pide aviso y no hay
/// banda permanente. Política única de presencia: vive
/// aquí, en la fuente común del §6, y Home la consume —
/// el motor y la lógica de sync no se tocan. Pura.
bool bandaActualizacionVisible({
  required bool requiereAviso,
  VeredictoVersionGestion? veredicto,
  OfertaActualizacion? oferta,
}) =>
    requiereAviso &&
    actualizacionEsObligatoria(veredicto: veredicto, oferta: oferta);

/// El subtítulo de estado de la fila «Actualización»
/// de Ajustes (P3): la foto real del controlador en el
/// vocabulario fijado — al día / disponible /
/// descargando / preparando / lista. Pura: las puertas
/// le pasan la oferta y el estado que el gestor conoce.
///
/// F3B-26: cuando la comprobación respondió, el
/// subtítulo lleva también SU FECHA — con la banda
/// reservada a lo obligatorio, esta fila es la única
/// superficie de la actualización opcional y dice el
/// veredicto entero: qué hay y cuándo se comprobó.
String textoEstadoFilaActualizacion({
  required OfertaActualizacion? oferta,
  required EstadoDescarga? estado,
  bool comprobada = false,
  DateTime? comprobadaEn,
}) {
  final base = _textoEstadoFilaActualizacion(
      oferta: oferta, estado: estado, comprobada: comprobada);
  if (comprobada && comprobadaEn != null) {
    return '$base · Comprobado el ${fmtFechaHabana(comprobadaEn)}';
  }
  return base;
}

String _textoEstadoFilaActualizacion({
  required OfertaActualizacion? oferta,
  required EstadoDescarga? estado,
  bool comprobada = false,
}) {
  final fase = estado?.fase;
  // F2E-01: una fase de error o una release retirada
  // NUNCA se traduce como disponibilidad ni como «al
  // día»: la fila dice el desenlace real de la fase.
  if (fase == FaseDescarga.error) return 'No se pudo comprobar';
  if (fase == FaseDescarga.revocada) return 'Versión retirada';
  if (fase == FaseDescarga.lista) return 'Lista para instalar';
  if (fase == FaseDescarga.aplicando ||
      fase == FaseDescarga.verificando) {
    return 'Preparando…';
  }
  if (fase == FaseDescarga.descargando) return 'Descargando…';
  if (fase == FaseDescarga.pausada) return 'Descarga en pausa';
  if (oferta != null) {
    final v = oferta.version ?? '${oferta.versionCode}';
    return 'Disponible: la $v';
  }
  if (estado != null) return 'Disponible';
  // F2E-01 (cara de diseño de F1F-11): sin oferta y sin
  // estado solo se afirma «Al día» cuando la última
  // comprobación RESPONDIÓ; si nadie ha comprobado o la
  // comprobación falló, la fila lo dice, no lo inventa.
  return comprobada ? 'Al día' : 'Sin comprobar todavía';
}

/// La banda delta de Inicio: la misma franja del VER
/// (icono + texto + botón a la derecha, sobre la
/// superficie de la casa) con el texto y la acción de la
/// actualización descargable. Con oferta y
/// [alTocarActualizar], el botón es «Actualizar» y abre
/// la habitación única (P4); sin oferta queda el
/// comportamiento del VER («Pedir», el ZIP por el canal
/// de siempre) — home solo la usa con oferta, el resto
/// es red de seguridad para no prometer lo que no hay.
class BandaActualizacionGestion extends StatefulWidget {
  final VeredictoVersionGestion veredicto;

  /// La oferta descargable del gestor de sesión, si la
  /// hay.
  final OfertaActualizacion? oferta;
  final VoidCallback? alTocarActualizar;

  /// ¿La vía ligera está disponible para este teléfono?
  /// Si el llamador no lo sabe (null) y la oferta trae
  /// parche, la banda lo evalúa EN VIVO una vez (disco +
  /// puente) y se repinta: el tamaño ligero solo se
  /// anuncia con el predicado en true.
  final bool? ligeraDisponible;

  const BandaActualizacionGestion({
    super.key,
    required this.veredicto,
    this.oferta,
    this.alTocarActualizar,
    this.ligeraDisponible,
  });

  @override
  State<BandaActualizacionGestion> createState() =>
      _BandaActualizacionGestionState();
}

class _BandaActualizacionGestionState
    extends State<BandaActualizacionGestion> {
  bool? _ligeraEvaluada;
  String? _claveEvaluada;

  @override
  void initState() {
    super.initState();
    _quizasEvaluar();
  }

  @override
  void didUpdateWidget(BandaActualizacionGestion oldWidget) {
    super.didUpdateWidget(oldWidget);
    _quizasEvaluar();
  }

  void _quizasEvaluar() {
    final oferta = widget.oferta;
    // 1.51 · PORTE ACT (pieza 2 de GymCuba 0.6.3, A-04
    // adaptada): la clave de la oferta ACTUAL manda — si
    // cambió (otra release, otro parche, o la oferta ya
    // no trae parche), la evaluación anterior queda
    // ANULADA antes de pintar: una `ligera` rancia
    // anunciaba la disponibilidad ligera de la oferta
    // anterior aplicada a la nueva durante el primer
    // pintado. Con la anulación, la forma sin resolver
    // pinta la forma completa hasta que la evaluación
    // de ESTA oferta aterrice.
    final claveActual = (oferta != null && oferta.parche != null)
        ? '${oferta.releaseId}:${oferta.parche!.sha256}'
        : null;
    final cambioClave = claveActual != _claveEvaluada;
    if (cambioClave) {
      _claveEvaluada = claveActual;
      _ligeraEvaluada = null;
    }
    if (widget.ligeraDisponible != null ||
        oferta == null ||
        oferta.parche == null ||
        widget.alTocarActualizar == null) {
      return;
    }
    final clave = claveActual!;
    // Misma clave ya evaluada o en vuelo: no se relanza
    // (la suelta de la clave del catchError de abajo
    // vuelve a pasar por aquí como cambio de clave).
    if (!cambioClave) return;
    esLigeraDisponibleAhora(oferta).then((v) {
      if (mounted && _claveEvaluada == clave) {
        setState(() => _ligeraEvaluada = v);
      }
    }).catchError((_) {
      // 1.50 (A4B-16): un error de evaluación no deja la
      // clave instalada — se suelta para que la próxima
      // pasada reevalúe en vez de cachear el fallo como
      // «sin vía ligera» para siempre.
      if (_claveEvaluada == clave) _claveEvaluada = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.veredicto;
    final oferta = widget.oferta;
    final alTocarActualizar = widget.alTocarActualizar;
    final color = v.esMinima ? AppColores.error : AppColores.naranja;
    final descargable = oferta != null && alTocarActualizar != null;
    final ligera = widget.ligeraDisponible ?? _ligeraEvaluada ?? false;
    return Container(
      width: double.infinity,
      color: AppColores.superficie(context),
      padding: const EdgeInsets.symmetric(
          horizontal: AppEspacio.md, vertical: AppEspacio.sm),
      child: Row(
        children: [
          Icon(Icons.system_update_rounded, size: 18, color: color),
          const SizedBox(width: AppEspacio.sm),
          Expanded(
            child: Text(
              // N-13: con oferta descargable, el texto es
              // el de la actualización (coherente con su
              // botón); el del VER queda para cuando NO
              // hay oferta.
              descargable
                  ? textoBandaActualizacion(v, oferta,
                      ligera: ligera)
                  : textoBandaVersionGestion(v),
              style: AppTexto.cuerpo.copyWith(
                  fontWeight: FontWeight.w600,
                  color: AppColores.texto(context)),
            ),
          ),
          // F2E-03: la versión MÍNIMA se distingue de la
          // opcional en la propia banda, no solo por el
          // color del icono.
          if (v.esMinima && !descargable)
            Padding(
              padding: const EdgeInsets.only(right: AppEspacio.xs),
              child: Text('Obligatoria',
                  style: AppTexto.metadato.copyWith(
                      color: AppColores.errorTexto(context),
                      fontWeight: FontWeight.w700)),
            ),
          if (descargable)
            TextButton(
              onPressed: alTocarActualizar,
              child: const Text('Actualizar'),
            )
          else
            TextButton(
              // F2E-03: el botón nombra su destino
              // (WhatsApp, fuera de la app) y un fallo al
              // abrirlo se AVISA, no se traga en silencio.
              onPressed: () => unawaited(launchUrl(
                uriWhatsAppVersionGestion(v),
                mode: LaunchMode.externalApplication,
              ).then((ok) {
                if (!ok && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                          content: Text(
                              'No se pudo abrir WhatsApp para pedir '
                              'la versión. Inténtalo de nuevo.')));
                }
                return ok;
              }).catchError((_) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                          content: Text(
                              'No se pudo abrir WhatsApp para pedir '
                              'la versión. Inténtalo de nuevo.')));
                }
                return false;
              })),
              child: const Text('Pedir por WhatsApp'),
            ),
        ],
      ),
    );
  }
}

/// P1: la ventana «una vez por versión» del VER cuando
/// hay oferta descargable — la misma DialogoApp de la
/// casa que home usa sin oferta, con el cuerpo y la
/// etiqueta del delta (el tamaño ligero solo con el
/// predicado en true) y el botón «Actualizar» que abre
/// la habitación única. La marca de «ya mostrada» la
/// pone el llamador (home), como en el VER.
Future<void> mostrarVentanaActualizacionGestion(
  BuildContext context,
  VeredictoVersionGestion veredicto,
  OfertaActualizacion oferta,
  VoidCallback alActualizar, {
  bool ligera = false,
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => DialogoApp(
      titulo: tituloVentanaVersionGestion(veredicto),
      iconoTitulo: Icons.system_update_rounded,
      contenido: Text(
          // F2E-03: la obligación se lee al entrar en la
          // ventana, no solo en el color de un icono.
          (veredicto.esMinima
                  ? 'Esta versión es obligatoria.\n\n'
                  : '') +
              cuerpoVentanaActualizacion(veredicto, oferta,
                  ligera: ligera)),
      acciones: [
        // F2E-02: «Luego» nunca pesa como la acción
        // afirmativa: esta va rellena, aquella plana.
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Luego'),
        ),
        FilledButton(
          onPressed: () {
            Navigator.of(ctx).pop();
            alActualizar();
          },
          child: Text(etiquetaBotonVentanaActualizacion(oferta,
              ligera: ligera)),
        ),
      ],
    ),
  );
}
