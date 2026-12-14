/// Diálogo «Crear/Cambiar PIN» de la casa.
///
/// Vive fuera de Ajustes desde la 1.38: el mismo diálogo
/// lo presenta Ajustes (crear, cambiar o reparar) y Home
/// tras la autocuración del PIN malformado
/// ([mostrarCrearPinTrasCuracion]).
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_log.dart';
import '../perfil.dart';
import 'componentes.dart';
import 'diseno.dart';

/// 1.28 (M5-A10/R1M5-7): diálogo «Crear/Cambiar PIN»
/// como StatefulWidget con dispose. La verificación
/// del PIN actual y el borrado del PIN viven en las
/// devoluciones del llamador (PerfilService); el
/// diálogo devuelve ('guardar', pin1, pin2) o
/// ('quitar', '', '') — la validación de los 4 dígitos
/// y el guardado del hash los hace el llamador, como
/// antes.
class DialogoConfigurarPin extends StatefulWidget {
  final bool tienePin;
  // Y2 (D-01): el guardado está dañado (v2 malformado):
  // el PIN actual no se puede verificar, así que el
  // diálogo ofrece la reparación sin pedirlo.
  final bool pinDanado;
  final Future<bool> Function(String pinActual) verificarActual;
  final Future<void> Function() quitarPinActual;

  const DialogoConfigurarPin({
    super.key,
    required this.tienePin,
    this.pinDanado = false,
    required this.verificarActual,
    required this.quitarPinActual,
  });

  @override
  State<DialogoConfigurarPin> createState() =>
      DialogoConfigurarPinState();
}

class DialogoConfigurarPinState extends State<DialogoConfigurarPin> {
  final _c0 = TextEditingController(); // PIN actual (si existe)
  final _c1 = TextEditingController();
  final _c2 = TextEditingController();

  // 1.36 H-B1 (136-321): errores dentro del diálogo.
  String? _errorPin1;
  String? _errorPin2;

  // 1.48 (F2D-35 · 085-06): el error del PIN ACTUAL también
  // vive en su campo (antes era un snack transitorio y el
  // campo ni lo recibía ni lo limpiaba al teclear).
  String? _errorActual;

  // ARGON-138 P2-B2: guarda anti-doble-toque durante la
  // verificación asíncrona del PIN actual — con los
  // botones vivos durante el await, un segundo toque
  // repetía la verificación y el segundo pop caía sobre
  // la ruta de debajo del diálogo ya cerrado.
  bool _procesando = false;

  @override
  void dispose() {
    _c0.dispose();
    _c1.dispose();
    _c2.dispose();
    super.dispose();
  }

  Future<bool> _verificarActualSiAplica() async {
    // v1.3.2 (Argón #19): verificar PIN actual antes de
    // cambiarlo o quitarlo.
    // Y2 (D-01): con el guardado dañado la verificación es
    // imposible (ningún PIN coincide con el literal roto):
    // la reparación — crear uno nuevo o quitarlo — va por
    // la vía segura existente sin exigirlo. La decisión la
    // fija PerfilService.verificacionActualExigible sobre
    // el guardado; aquí llega ya resuelta en [pinDanado].
    if (!widget.tienePin || widget.pinDanado) return true;
    final okPin = await widget.verificarActual(_c0.text.trim());
    if (!okPin) {
      // 1.48 (F2D-35 · 085-06/085-18): el fallo se dice EN
      // EL CAMPO, con su punto final, y se limpia al
      // teclear (onChanged del campo), como en el login.
      if (mounted) {
        setState(() => _errorActual = 'PIN actual incorrecto.');
      }
      return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    // A10-21·h: mientras una verificación/guardado corre
    // (_procesando), el diálogo no se puede cerrar por
    // Atrás — antes el PIN podía quedar retirado y el
    // llamador creía que se había cancelado.
    return PopScope(
      canPop: !_procesando,
      child: DialogoApp(
      titulo: widget.pinDanado
          ? 'Reparar PIN'
          : widget.tienePin
              ? 'Cambiar PIN'
              : 'Crear PIN rápido',
      iconoTitulo: Icons.pin_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Y2 (D-01): el daño se explica en lenguaje
          // sencillo y se ofrece la reparación directa.
          if (widget.pinDanado) ...[
            // 1.48 (F2D-35 · 085-05): la explicación CRÍTICA
            // de la reparación no va en estilo secundario:
            // es el cuerpo del diálogo, lo que decide si el
            // usuario entiende por qué no se pide su PIN.
            const Text(
              'El PIN guardado en este teléfono está dañado '
              'por un error de una versión anterior y no se '
              'puede comprobar. Crea un PIN nuevo o quítalo: '
              'no hace falta el PIN actual.',
              style: AppTexto.cuerpo,
            ),
            const SizedBox(height: 8),
          ],
          // 1.36 H-B3 (136-843): los tres campos del PIN
          // pasan a CampoTexto (con el maxLength nuevo de
          // la primitiva: el tope de 4 dígitos se conserva).
          // Y2 (D-01): con el guardado dañado el campo del
          // PIN actual ni se pinta (no hay nada que teclear
          // que pueda verificar).
          if (widget.tienePin && !widget.pinDanado)
            CampoTexto(
              controller: _c0,
              etiqueta: 'PIN actual',
              teclado: TextInputType.number,
              maxLength: 4,
              // Yunque 3 (K7-4): ni pegando entran signos —
              // el PIN son solo dígitos, como el teclado de
              // desbloqueo.
              formateadores: [
                FilteringTextInputFormatter.digitsOnly
              ],
              // 1.48 (F2D-35 · 085-06/085-07): error en el
              // campo, que se limpia al teclear; el ojo de
              // mostrar/ocultar lo aporta CampoTexto con
              // obscure (como la contraseña del login).
              obscure: true,
              errorText: _errorActual,
              onChanged: (_) {
                if (_errorActual != null) {
                  setState(() => _errorActual = null);
                }
              },
            ),
          if (widget.tienePin && !widget.pinDanado)
            // 1.50 (B10b-09): los campos del PIN respiran
            // con el aire de formulario de la casa (md),
            // no con 8 dp pegados.
            const SizedBox(height: AppEspacio.md),
          CampoTexto(
            controller: _c1,
            etiqueta: 'PIN (4 dígitos)',
            teclado: TextInputType.number,
            maxLength: 4,
            // Yunque 3 (K7-4): solo dígitos, como _c0.
            formateadores: [
              FilteringTextInputFormatter.digitsOnly
            ],
            obscure: true,
            errorText: _errorPin1,
            onChanged: (_) {
              if (_errorPin1 != null) {
                setState(() => _errorPin1 = null);
              }
            },
          ),
          // 1.50 (B10b-09): idem — aire md entre campos.
          const SizedBox(height: AppEspacio.md),
          CampoTexto(
            controller: _c2,
            etiqueta: 'Repite el PIN',
            teclado: TextInputType.number,
            maxLength: 4,
            // Yunque 3 (K7-4): solo dígitos, como _c0.
            formateadores: [
              FilteringTextInputFormatter.digitsOnly
            ],
            obscure: true,
            errorText: _errorPin2,
            onChanged: (_) {
              if (_errorPin2 != null) {
                setState(() => _errorPin2 = null);
              }
            },
          ),
          // 1.50 (B10b-08): «Quitar PIN» ya NO comparte
          // la fila de acciones con Cancelar y Guardar:
          // la acción destructiva vive en su propia zona,
          // a lo ancho al pie del formulario y separada
          // por el aire lg — el cortafuegos de la segunda
          // confirmación (F2D-35) no se toca.
          if (widget.tienePin) ...[
            const SizedBox(height: AppEspacio.lg),
            // 1.48 (F2D-35 · 085-04): «Quitar PIN» ya no se
            // ejecuta al instante tras verificar: pide su
            // confirmación como destructiva (DialogoApp con
            // peligro) y pesa como tal (BotonPeligro de la
            // casa, no un TextButton rojo suelto).
            BotonPeligro(
              texto: 'Quitar PIN',
              icono: null,
              expandido: true,
              cargando: _procesando,
              textoCargando: 'Comprobando…',
              onPressed: _procesando
                  ? null
                  : () async {
                      setState(() => _procesando = true);
                      try {
                        if (!await _verificarActualSiAplica()) {
                          return;
                        }
                        if (!mounted) return;
                        final confirmado = await DialogoApp.confirmar(
                          context,
                          titulo: 'Quitar PIN',
                          mensaje: 'Se quitará el PIN de este '
                              'teléfono: la app dejará de pedirlo '
                              'al volver. Podrás crear otro cuando '
                              'quieras en Ajustes.',
                          aceptar: 'Quitar PIN',
                          peligro: true,
                          icono: Icons.lock_open_rounded,
                        );
                        if (!confirmado) return;
                        await widget.quitarPinActual();
                        if (mounted) {
                          Navigator.pop(context,
                              (accion: 'quitar', pin1: '', pin2: ''));
                        }
                      } catch (e) {
                        // A10-21·h: el fallo se dice EN el
                        // diálogo (no escapa): el PIN no se da
                        // por quitado ni el llamador cree que
                        // se canceló.
                        AppLog.error('ui', 'quitar_pin_fallo', d: '$e');
                        if (mounted) {
                          setState(() => _errorActual =
                              'No se pudo quitar el PIN. Inténtalo de nuevo.');
                        }
                      } finally {
                        if (mounted) {
                          setState(() => _procesando = false);
                        }
                      }
                    },
            ),
          ],
        ],
      ),
      acciones: [
        TextButton(
            // G-A-04 (1.39): Cancelar también se deshabilita
            // mientras Guardar/Quitar procesan — antes el
            // diálogo se cerraba como cancelado con el cambio
            // ya ejecutándose por detrás.
            onPressed: _procesando
                ? null
                : () => Navigator.pop(context),
            child: const Text('Cancelar')),
        // 1.48 (F2D-35 · 085-05/085-12/085-13): la primaria
        // es BotonPrimario de la casa (fuera el
        // ElevatedButton manual naranja/blanco), se llama
        // como su acción en cada modo («Crear PIN nuevo» al
        // reparar/crear, no un «Guardar» genérico) y su
        // carga se NOMBRA y congela el diálogo.
        BotonPrimario(
            texto: widget.pinDanado
                ? 'Crear PIN nuevo'
                : widget.tienePin
                    ? 'Guardar PIN nuevo'
                    : 'Crear PIN',
            expandido: false,
            cargando: _procesando,
            textoCargando: 'Comprobando…',
            onPressed: _procesando
                ? null
                : () async {
                    // 136-321: formato y coincidencia del PIN
                    // nuevo se validan DENTRO antes de cerrar.
                    setState(() {
                      _errorPin1 =
                          PerfilService.esPinValido(_c1.text.trim())
                              ? null
                              : 'El PIN debe tener 4 dígitos';
                      _errorPin2 = _c1.text.trim() != _c2.text.trim()
                          ? 'Los PIN no coinciden'
                          : null;
                    });
                    if (_errorPin1 != null || _errorPin2 != null) {
                      return;
                    }
                    setState(() => _procesando = true);
                    try {
                      if (!await _verificarActualSiAplica()) {
                        return;
                      }
                      if (mounted) {
                        Navigator.pop(context, (
                          accion: 'guardar',
                          pin1: _c1.text,
                          pin2: _c2.text,
                        ));
                      }
                    } catch (e) {
                      // A10-21·h: como en Quitar — el fallo
                      // se dice en el diálogo, no escapa.
                      AppLog.error('ui', 'guardar_pin_fallo', d: '$e');
                      if (mounted) {
                        setState(() => _errorActual =
                            'No se pudo comprobar el PIN. Inténtalo de nuevo.');
                      }
                    } finally {
                      if (mounted) {
                        setState(() => _procesando = false);
                      }
                    }
                  }),
      ],
      ),
    );
  }
}

/// 1.38: presenta el diálogo de CREAR PIN (el de primera
/// vez: título «Crear PIN rápido», sin PIN actual que
/// verificar) tras la autocuración del guardado malformado
/// y guarda el PIN elegido, con la misma validación y el
/// mismo reinicio de la escala de esperas que hace Ajustes
/// al configurar uno. Sin textos de error ni de daño: para
/// el entrenador es crear su PIN, como si lo hiciera por
/// primera vez. Si cancela, no se guarda nada (podrá
/// crearlo cuando quiera en Ajustes). Devuelve true si se
/// creó un PIN nuevo.
Future<bool> mostrarCrearPinTrasCuracion(BuildContext context) async {
  final perfil = PerfilService.instance;
  final res = await showDialog<({String accion, String pin1, String pin2})>(
    context: context,
    builder: (_) => DialogoConfigurarPin(
      tienePin: false,
      // Sin PIN vigente no hay actual que verificar ni
      // nada que quitar: las devoluciones son neutras.
      verificarActual: (_) async => true,
      quitarPinActual: () async {},
    ),
  );
  if (res == null || res.accion != 'guardar') return false;
  final p1 = res.pin1.trim();
  // La misma doble comprobación del llamador de Ajustes:
  // el diálogo ya validó dentro, y aquí se revalida antes
  // de guardar (4 dígitos exactos y coincidencia).
  if (!PerfilService.esPinValido(p1) || p1 != res.pin2.trim()) {
    return false;
  }
  await perfil.setPinHash(await perfil.hashPinNuevo(p1));
  await perfil.reiniciarBloqueoPin();
  // ARGON-138 P2-B2: la creación se CONFIRMA, como en
  // Ajustes («PIN configurado»): sin el aviso, el
  // entrenador no sabía si el PIN había quedado puesto.
  if (context.mounted) {
    mostrarSnack(context, 'PIN configurado',
        significado: SignificadoChip.exito);
  }
  return true;
}
