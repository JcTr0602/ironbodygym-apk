/// Modal seguro para mostrar el PIN de acceso a la App de Clientes.
/// v1.3.9 (F1, ajuste de Argón): helper compartido entre ficha.dart,
/// ficha_acceso.dart y el menú ⋮ de Control de Acceso (vía
/// acciones_acceso.dart). El modal NO se cierra solo: tiene Copiar PIN,
/// Enviar por WhatsApp y cierre explícito "Ya lo envié (Cerrar)".
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../clientes_cli.dart';
import '../negocio.dart' show normalizarTelefonoWaMe, mensajePinAcceso;
import '../perfil.dart';
import 'diseno.dart';
import 'componentes.dart';

/// Muestra el modal del PIN. barrierDismissible: false.
/// 1.23 AT-01 (auditoría total de Argón): el teléfono se
/// normaliza con la función ÚNICA del proyecto
/// (normalizarTelefonoWaMe: exige móvil cubano 5/6, '' si no
/// vale) — el sanitizador propio que vivía aquí era laxo (no
/// exigía 5/6) y el mensaje imprimía el teléfono CRUDO, con el
/// prefijo o los separadores que trajera la ficha.
/// A10-12·h (LIM): los 8 dígitos que el cliente teclea en
/// la app, con UNA sola regla para el modal individual y
/// el lote masivo de Control de Acceso (que la llevaban
/// copiada y DIVERGENTE: ante un teléfono no normalizable,
/// el modal caía a los dígitos del crudo y el lote al
/// crudo tal cual, con espacios o prefijo — y ese texto es
/// la clave `telefono8` del mensaje). Con un móvil válido
/// el resultado es el de siempre: los últimos 8 del número
/// normalizado.
String telefono8PinAcceso(String telefonoCrudo, String telWa) =>
    telWa.length >= 8
        ? telWa.substring(telWa.length - 8)
        : telefonoCrudo.replaceAll(RegExp(r'[^0-9]'), '');

void mostrarModalPin(
    BuildContext context, String pin, String telefono, String nombre,
    {String? notaPendiente}) {
  final telWa = normalizarTelefonoWaMe(telefono);
  // Los 8 dígitos limpios que el cliente teclea en la app.
  final tel8 = telefono8PinAcceso(telefono, telWa);
  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => _ModalPin(
        pin: pin,
        telWa: telWa,
        tel8: tel8,
        telefono: telefono,
        nombre: nombre,
        notaPendiente: notaPendiente),
  );
}

/// 1.36 H-B1 (136-443): el modal solo se cierra por sus
/// botones — el atrás del sistema no lo despacha
/// (PopScope con canPop falso hasta que el botón de
/// cierre lo permite explícitamente).
class _ModalPin extends StatefulWidget {
  final String pin;
  final String telWa;
  final String tel8;
  final String telefono;
  final String nombre;

  /// Cura offline de acceso: nota visible cuando el PIN se
  /// fijó en local y su activación en el servidor quedó
  /// pendiente (sin conexión). null = PIN ya confirmado.
  final String? notaPendiente;

  const _ModalPin({
    required this.pin,
    required this.telWa,
    required this.tel8,
    required this.telefono,
    required this.nombre,
    this.notaPendiente,
  });

  @override
  State<_ModalPin> createState() => _ModalPinState();
}

class _ModalPinState extends State<_ModalPin> {
  bool _cierrePermitido = false;
  // A10-23·h: guarda SÍNCRONA del cierre — el botón hace
  // dos operaciones async antes del pop y un doble toque
  // colaba dos cierres (doble pop).
  bool _cerrando = false;

  /// A10-23·h: limpia el PIN del portapapeles si aún
  /// contiene ESTE PIN (si el usuario copió otra cosa
  /// después, eso no se toca). La usan el botón de cierre
  /// y el dispose: salir por otra vía (repliegue de la
  /// pila, desmontaje) no dejaba el PIN pegable atrás.
  Future<void> _limpiarPinDelPortapapeles() async {
    try {
      final datos = await Clipboard.getData('text/plain');
      if (datos?.text == widget.pin) {
        await Clipboard.setData(const ClipboardData(text: ''));
      }
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    // Y2 (D-02): mientras el modal vive, la ventana es
    // segura (FLAG_SECURE): el PIN de acceso del cliente
    // se muestra EN CLARO y no debe salir en capturas ni
    // en la vista de recientes. Mismo patrón de ciclo de
    // vida que PinLockScreen (137-04). El PIN no se
    // registra ni sale de esta pantalla por ningún canal:
    // solo se pide activar/desactivar la ventana.
    unawaited(PerfilService.ventanaSegura(true));
  }

  @override
  void dispose() {
    // Y2 (D-02): el dispose corre por TODAS las vías de
    // cierre (botón, repliegue de la pila, desmontaje del
    // árbol): la ventana vuelve a ser normal y nunca queda
    // protegida para el resto de la app.
    unawaited(PerfilService.ventanaSegura(false));
    // A10-23·h: la limpieza del PIN del portapapeles
    // también corre aquí, no solo en el botón de cierre.
    unawaited(_limpiarPinDelPortapapeles());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pin = widget.pin;
    final telWa = widget.telWa;
    final tel8 = widget.tel8;
    final telefono = widget.telefono;
    final nombre = widget.nombre;
    final ctx = context;
    return PopScope(
      canPop: _cierrePermitido,
      // DES-PR-11 (aprobada por Jc 2026-11-21): el modal
      // pasa del AlertDialog crudo al DialogoApp de la
      // casa (forma, título y ancho máximo comunes). El
      // PopScope y el ciclo de ventana segura no cambian.
      child: DialogoApp(
      titulo: 'PIN de acceso',
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // P-GES-40: el modal nombra al destinatario COMPLETO
          // (nombre + número normalizado) antes de enviar.
          Text('Para: ${destinatarioPin(nombre: nombre, telefonoCrudo: telefono)}',
              style: AppTexto.cuerpo),
          const SizedBox(height: AppEspacio.sm),
          Center(
            // 1.37 (137-06 · G-13): el PIN va acotado — con
            // letterSpacing 8 y la escala grande del sistema
            // desbordaba el diálogo. Encoge si no cabe; el
            // PIN se lee siempre completo.
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(pin,
                  maxLines: 1,
                  softWrap: false,
                  style: AppTexto.display.copyWith(
                      letterSpacing: 8, color: AppColores.naranja)),
            ),
          ),
          const SizedBox(height: AppEspacio.sm),
          const Text(
            'Envía o copia este PIN ahora; por seguridad no se volverá a mostrar al cerrar.',
            style: AppTexto.secundario,
          ),
          if (widget.notaPendiente != null) ...[
            const SizedBox(height: AppEspacio.sm),
            Text(
              widget.notaPendiente!,
              style: AppTexto.secundario
                  .copyWith(color: AppColores.errorTexto(context)),
            ),
          ],
          const SizedBox(height: AppEspacio.md),
          // 1.50 (B10b-07): Copiar y WhatsApp salen de la
          // fila de acciones — vivían como dos TextButton
          // pequeños pegados al «Cerrar» que LIMPIA el
          // portapapeles al salir: un toque errado entre
          // vecinos costaba el PIN. Ahora son botones de
          // la casa en su propia fila del contenido, con
          // su suelo de 48 y su aire, y la fila de
          // acciones queda solo para cerrar.
          Row(
            children: [
              Expanded(
                child: BotonSecundario(
                  texto: 'Copiar PIN',
                  icono: Icons.copy_rounded,
                  accion: () async {
                    // A10-22·h: se ESPERA la copia antes de anunciarla:
                    // anunciar «copiado» sin esperar dejaba una
                    // confirmación falsa si el portapapeles fallaba.
                    try {
                      await Clipboard.setData(ClipboardData(text: pin));
                    } catch (_) {
                      if (ctx.mounted) {
                        mostrarSnack(ctx, 'No se pudo copiar el PIN.',
                            significado: SignificadoChip.error);
                      }
                      return;
                    }
                    if (ctx.mounted) mostrarSnack(ctx, 'PIN copiado');
                  },
                ),
              ),
              const SizedBox(width: AppEspacio.sm),
              Expanded(
                // Botón WhatsApp siempre visible (Argón):
                // si el teléfono es inválido, muestra
                // alerta en vez de ocultar el botón.
                child: BotonSecundario(
                  texto: 'WhatsApp',
                  icono: Icons.chat_rounded,
                  accion: () async {
                    if (telWa.isEmpty) {
                      mostrarSnack(ctx, 'Teléfono inválido para WhatsApp ("$telefono"). Usa Copiar PIN.', significado: SignificadoChip.alerta);
                      return;
                    }
                    final mensaje = mensajePinAcceso(
                        nombre: nombre, telefono8: tel8, pin: pin);
                    final url = Uri.parse(
                        'https://wa.me/$telWa?text=${Uri.encodeComponent(mensaje)}');
                    // 1.36 H-B1 (136-320): el bool de launchUrl se
                    // comprueba — si WhatsApp no abre, se dice y
                    // se ofrece la alternativa (Copiar PIN).
                    // A10-22·h: una EXCEPCIÓN de launchUrl vale lo
                    // mismo que el bool en falso; sin el catch
                    // escapaba sin aviso.
                    var ok = false;
                    try {
                      ok = await launchUrl(url,
                          mode: LaunchMode.externalApplication);
                    } catch (_) {}
                    if (!ok && ctx.mounted) {
                      mostrarSnack(ctx,
                          'No se pudo abrir WhatsApp. Usa Copiar PIN.',
                          significado: SignificadoChip.alerta);
                    }
                    // El modal NO se cierra (regla de Argón).
                  },
                ),
              ),
            ],
          ),
        ],
      ),
      acciones: [
        // F2D-35 (085-15): la acción primaria del flujo va
        // con la primitiva de la casa, no un FilledButton.
        BotonPrimario(
          texto: 'Ya lo envié (Cerrar)',
          expandido: false,
          onPressed: () async {
            // A10-23·h: guarda síncrona contra el doble
            // toque (doble pop); la limpieza del PIN es la
            // compartida con dispose.
            if (_cerrando) return;
            _cerrando = true;
            // Yunque R5-M2-6: el PIN copiado no queda en el
            // portapapeles del sistema tras cerrar el modal
            // (pegable en cualquier app).
            await _limpiarPinDelPortapapeles();
            if (ctx.mounted) {
              // 136-443: el botón autoriza el cierre y el
              // PopScope lo deja pasar en el siguiente frame.
              setState(() => _cierrePermitido = true);
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (ctx.mounted) Navigator.of(ctx).pop();
              });
            }
          },
        ),
      ],
      ),
    );
  }
}
