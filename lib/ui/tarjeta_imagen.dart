/// 1.32 (Oleada 2, Fase 3) — el pie ÚNICO de las
/// tarjetas en imagen que la app genera para WhatsApp
/// (plano maestro §6: «se unifica el motor visual que
/// genera el comprobante de pago en imagen (G-14), el
/// resumen de cierre de nómina (G-39, G-40) y la
/// tarjeta de felicitación de cumpleaños (G-16, G-30),
/// firmando siempre al pie con la línea oficial del
/// sistema de gestión y el número de contacto del
/// gym»).
///
/// La línea oficial es la de siempre
/// (negocio.lineaMensajeAutomatico, decisión de Jc
/// 2026-11-01) sin la sintaxis de WhatsApp: dentro de
/// una imagen no hay markdown que interpretar, y el
/// número de respuestas del gym — 58191577 — queda
/// visible en la propia foto, no solo en el texto que
/// la acompaña (que el cliente puede no reenviar).
library;

import 'package:flutter/material.dart';

import 'diseno.dart' show AppColores;

/// La línea oficial del sistema de gestión, en texto
/// plano para imagen (la misma promesa que cierra los
/// mensajes de texto de la app).
const String lineaOficialTarjetaImagen =
    'Mensaje automático de nuestro sistema de gestión';

/// 1.49 (A7f-06): el número de contacto y el wordmark,
/// UNA sola vez — el pie volvía a escribir '58191577' a
/// mano en sus TextSpan (si el número cambia, la imagen
/// seguiría llevando el antiguo) y 'IRON BODY GYM' se
/// repetía entre la cabecera y el pie.
const String numeroContactoTarjetaImagen = '58191577';
const String wordmarkTarjetaImagen = 'IRON BODY GYM';

/// 1.50 (B9b-19): la receta del wordmark vive UNA vez —
/// cabecera y pie la comparten y solo cambia el tamaño
/// de cada sitio (13 la cabecera-banda, 12 la firma del
/// pie: jerarquía, no dos estilos escritos a mano que
/// puedan divergir). (La premisa del radio era falsa:
/// las tarjetas EN IMAGEN no usan AppRadio.tarjeta —
/// la de cierre de nómina cierra a 16 —; la banda va a
/// 15, pegada a su tarjeta.)
TextStyle estiloWordmarkTarjetaImagen(
  Color color, {
  required double tamano,
  required double tracking,
}) {
  return TextStyle(
    color: color,
    fontSize: tamano,
    fontWeight: FontWeight.w700,
    letterSpacing: tracking,
  );
}

/// El tramo inicial de la línea de contacto (sin el
/// número, que viaja en su propio tramo con peso).
const String prefijoContactoTarjetaImagen =
    'Si vas a responder, escríbenos al ';

/// La línea de contacto del pie: el número al que se
/// responde (el de Jc), visible en la imagen. Se compone
/// de sus tramos: una sola fuente para el número.
const String lineaContactoTarjetaImagen =
    '$prefijoContactoTarjetaImagen$numeroContactoTarjetaImagen';

/// 1.35 (UX-07): la cabecera única de las tarjetas en
/// imagen — banda grafito con el arte del rayo y el
/// wordmark «IRON BODY GYM». La estrena el ticket de
/// cobro (UX-05) DENTRO del RepaintBoundary, así la
/// foto del comprobante que sale por WhatsApp hereda
/// la plantilla entera: cabecera, dato y pie firmado.
class CabeceraTarjetaIron extends StatelessWidget {
  const CabeceraTarjetaIron({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding:
          const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: const BoxDecoration(
        color: AppColores.grafitoTactico,
        borderRadius:
            BorderRadius.vertical(top: Radius.circular(15)),
      ),
      // 1.41-12 (veredicto de campo de Jc, 2026-11-30):
      // fuera la miniatura del rayo (arte_marca_rayo.jpg)
      // — no es el logo del gym y junto al wordmark no
      // decía nada. El wordmark en texto queda solo.
      child: Row(
        children: [
          Text(
            wordmarkTarjetaImagen,
            style: estiloWordmarkTarjetaImagen(Colors.white,
                tamano: 13, tracking: 1.4),
          ),
        ],
      ),
    );
  }
}

/// El pie firmado de una tarjeta en imagen: wordmark
/// opcional (las tarjetas que ya lo llevan en la
/// cabecera no lo repiten), la línea oficial y la de
/// contacto con el 58191577 en peso fuerte.
class PieTarjetaImagen extends StatelessWidget {
  /// Color del wordmark y de la línea de contacto.
  final Color colorPrincipal;

  /// Color de la línea oficial (la secundaria).
  final Color colorSuave;

  /// 1.36 H-C1 (136-389): contrato — true SOLO en
  /// tarjetas SIN [CabeceraTarjetaIron] (que ya pinta el
  /// wordmark). Con cabecera, el pie va sin wordmark: el
  /// comprobante de cobro lo llevaba dos veces.
  final bool conWordmark;

  const PieTarjetaImagen({
    super.key,
    required this.colorPrincipal,
    required this.colorSuave,
    this.conWordmark = false,
  });

  @override
  Widget build(BuildContext context) {
    // 1.36 H-C1 (136-395): el pie trae su PROPIO padding
    // vertical y un cuerpo mayor (12): la imagen se
    // comparte por WhatsApp, que comprime, y el texto a
    // 10.5/11 se leía justo.
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (conWordmark) ...[
          Text(
            wordmarkTarjetaImagen,
            textAlign: TextAlign.center,
            style: estiloWordmarkTarjetaImagen(colorPrincipal,
                tamano: 12, tracking: 1.2),
          ),
          const SizedBox(height: 3),
        ],
        Text(
          lineaOficialTarjetaImagen,
          textAlign: TextAlign.center,
          style: TextStyle(color: colorSuave, fontSize: 12),
        ),
        const SizedBox(height: 2),
        // F2G-34: el número DESTACA de verdad, como promete
        // la documentación de la pieza — su propio tramo en
        // peso extra y un punto más que el resto de la línea.
        Text.rich(
          TextSpan(
            children: [
              const TextSpan(text: prefijoContactoTarjetaImagen),
              TextSpan(
                text: numeroContactoTarjetaImagen,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: colorPrincipal,
                ),
              ),
            ],
          ),
          textAlign: TextAlign.center,
          style: TextStyle(
            color: colorPrincipal,
            fontSize: 12,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
      ),
    );
  }
}
