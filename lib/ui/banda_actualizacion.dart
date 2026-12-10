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
import '../version_aviso.dart';
import 'componentes.dart';
import 'diseno.dart';

/// El subtítulo de estado de la fila «Actualización»
/// de Ajustes (P3): la foto real del controlador en el
/// vocabulario fijado — al día / disponible /
/// descargando / preparando / lista. Pura: las puertas
/// le pasan la oferta y el estado que el gestor conoce.
String textoEstadoFilaActualizacion({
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
    if (widget.ligeraDisponible != null ||
        oferta == null ||
        oferta.parche == null ||
        widget.alTocarActualizar == null) {
      return;
    }
    final clave = '${oferta.releaseId}:${oferta.parche!.sha256}';
    if (_claveEvaluada == clave) return;
    _claveEvaluada = clave;
    esLigeraDisponibleAhora(oferta).then((v) {
      if (mounted && _claveEvaluada == clave) {
        setState(() => _ligeraEvaluada = v);
      }
    }).catchError((_) {});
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
          if (descargable)
            TextButton(
              onPressed: alTocarActualizar,
              child: const Text('Actualizar'),
            )
          else
            TextButton(
              onPressed: () => unawaited(launchUrl(
                uriWhatsAppVersionGestion(v),
                mode: LaunchMode.externalApplication,
              ).catchError((_) => false)),
              child: const Text('Pedir'),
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
          cuerpoVentanaActualizacion(veredicto, oferta,
              ligera: ligera)),
      acciones: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Luego'),
        ),
        TextButton(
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
