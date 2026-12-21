/// Foto personal del cliente en su ficha de acceso (post-1.8.0,
/// ítem 12). Es la foto que el propio cliente se puso en su app.
///
/// SOLO el dueño: con rol entrenador este widget ni se construye
/// (la pantalla lo monta condicionalmente) ni se invoca la RPC —
/// que de todos modos es fail-closed con es_admin en el servidor.
///
/// Triestado explícito (Argón):
/// - con foto: imagen (tocable, abre el visor); «Retirar foto»
///   vive dentro del visor (20×20 S03-188), con su
///   confirmación previa.
/// - sin foto: no ocupa espacio (SizedBox.shrink).
/// - cargando: línea compacta «verificando» (1.25 T117 F1-45:
///   ya no se confunde con el estado sin foto).
/// - error al consultar: aviso compacto de una línea; dice
///   «sin conexión» SOLO si la causa es de red con certeza
///   (SL-2 G03-10), si no «no se pudo verificar».
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../fotos.dart';
import '../negocio.dart' show fmtFecha;
import 'componentes.dart';
import 'diseno.dart';

class SeccionFotoPersonal extends StatefulWidget {
  final int clienteId;

  /// 1.25 T58: la foto de gestión del cliente (la de la
  /// ficha) para pintar el PAR etiquetado «Gestión» /
  /// «Del cliente». Sin ella, la personal va grande como
  /// siempre.
  final File? fotoGestion;

  /// 1.25 T58: abrir la foto de gestión en el visor de la
  /// ficha (el mismo gesto que tocar el avatar).
  final VoidCallback? onVerFotoGestion;

  const SeccionFotoPersonal(
      {super.key,
      required this.clienteId,
      this.fotoGestion,
      this.onVerFotoGestion});

  @override
  State<SeccionFotoPersonal> createState() =>
      _SeccionFotoPersonalState();
}

enum _EstadoFoto { cargando, conFoto, sinFoto, error }

/// SL-2 G03-10: ¿el fallo al verificar la foto personal es
/// de RED con certeza? Solo entonces la pantalla puede
/// decir «sin conexión»: un 500 del servidor, un timeout o
/// un error de la RPC NO son «sin conexión» y afirmarlo
/// mentía sobre la causa. Ante la duda, false.
bool esFalloDeRedFotoPersonal(Object e) {
  if (e is SocketException) return true;
  if (e is TimeoutException) return false;
  final raw = e.toString().toLowerCase();
  return raw.contains('socketexception') ||
      raw.contains('failed host lookup') ||
      raw.contains('clientexception') ||
      raw.contains('handshakeexception') ||
      raw.contains('network is unreachable') ||
      raw.contains('connection closed') ||
      raw.contains('connection reset');
}

/// SL-2 G03-10: el texto del estado de error de la foto
/// personal según la causa CONOCIDA; sin causa conocida,
/// genérico-amable que no afirma conexión.
String textoErrorFotoPersonal({required bool fueDeRed}) => fueDeRed
    ? 'Foto personal: sin conexión para verificar.'
    : 'Foto personal: no se pudo verificar.';

class _SeccionFotoPersonalState extends State<SeccionFotoPersonal> {
  _EstadoFoto _estado = _EstadoFoto.cargando;
  // SL-2 G03-10: la causa del último fallo de verificación
  // era de red con certeza (solo entonces «sin conexión»).
  bool _falloFueDeRed = false;
  String? _path;
  File? _archivo;
  String? _actualizadaEn;
  bool _retirando = false;

  /// 1.28 (M4-A7): generación de la consulta en curso. Una
  /// respuesta tardía del cliente anterior no puede pintar
  /// (ni invalidar) sobre la ficha del cliente visible.
  int _consultaGen = 0;

  @override
  void initState() {
    super.initState();
    _consultar();
  }

  // Caza Fotos L5-MEDIA (Argón): sin didUpdateWidget, si el padre
  // reutiliza este hueco para OTRO cliente, la sección seguía
  // mostrando la foto personal del anterior. Al cambiar el
  // clienteId se resetea el estado y se consulta de nuevo.
  @override
  void didUpdateWidget(SeccionFotoPersonal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.clienteId != widget.clienteId) {
      _estado = _EstadoFoto.cargando;
      _path = null;
      _archivo = null;
      _actualizadaEn = null;
      _retirando = false;
      _consultar();
    }
  }

  Future<void> _consultar() async {
    // 1.28 (M4-A7): se captura el cliente y la generación al
    // arrancar; tras CADA await se verifica que la sección
    // sigue montada, que no hay una consulta más nueva y que
    // el cliente visible sigue siendo este. Sin esto, la
    // respuesta del cliente A podía pintar su foto en la
    // ficha de B (y «Retirar» retiraba con el RPC de B
    // habiendo invalidado el path de A).
    final id = widget.clienteId;
    final gen = ++_consultaGen;
    bool vigente() =>
        mounted && gen == _consultaGen && widget.clienteId == id;
    try {
      // Autoauditoría 1.22 #2: lectura con timeout (12 s): la
      // sección quedaba en «cargando» para siempre si la RPC
      // colgaba (un cuelgue no llega al catch de abajo, que ya
      // sabe pintar el estado de error).
      final res = await Supabase.instance.client
          .rpc(
            'admin_foto_personal_de',
            params: {'p_cliente_id': id},
          )
          .timeout(const Duration(seconds: 12));
      if (!vigente()) return;
      final data = Map<String, dynamic>.from(res as Map);
      if (data['ok'] != true) {
        throw Exception('${data['codigo'] ?? 'ERROR'}');
      }
      final path = data['foto_personal'] as String?;
      if (path == null || path.isEmpty) {
        setState(() => _estado = _EstadoFoto.sinFoto);
        return;
      }
      final archivo = await FotoCache.instance.obtener(path);
      if (!vigente()) return;
      setState(() {
        _path = path;
        _archivo = archivo;
        _actualizadaEn = data['actualizada_en'] as String?;
        _estado = _EstadoFoto.conFoto;
      });
    } catch (e) {
      if (vigente()) {
        setState(() {
          // SL-2 G03-10: se guarda la causa conocida para
          // que el texto no afirme «sin conexión» sin
          // saberlo (un 500 no es un corte de red).
          _falloFueDeRed = esFalloDeRedFotoPersonal(e);
          _estado = _EstadoFoto.error;
        });
      }
    }
  }

  Future<void> _retirar() async {
    // 1.50 (A6b-29): cliente, generación y path se capturan
    // ANTES del diálogo y de la RPC (como _consultar): si el
    // padre reutiliza la sección para otro cliente en vuelo,
    // la retirada no invalida el path ni pinta sobre la ficha
    // nueva con los datos del anterior.
    final idRetiro = widget.clienteId;
    final genRetiro = ++_consultaGen;
    final pathRetiro = _path;
    bool vigenteRetiro() =>
        mounted &&
        genRetiro == _consultaGen &&
        widget.clienteId == idRetiro;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Retirar foto personal'),
        content: const Text(
            'El cliente perderá la foto que se puso en su app. '
            'Podrá subirse otra cuando quiera.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar')),
          ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                  backgroundColor: AppColores.error),
              child: const Text('Retirar')),
        ],
      ),
    );
    if (ok != true || !vigenteRetiro()) return;
    setState(() => _retirando = true);
    try {
      final res = await Supabase.instance.client
          .rpc(
            'admin_retirar_foto_personal',
            params: {'p_cliente_id': idRetiro},
          )
          // 1.24 Bloque 4: timeout de escritura (12 s).
          .timeout(const Duration(seconds: 12));
      final data = Map<String, dynamic>.from(res as Map);
      if (data['ok'] != true) {
        throw Exception('${data['codigo'] ?? 'ERROR'}');
      }
      await FotoCache.instance.invalidar(pathRetiro);
      if (!vigenteRetiro()) return;
      setState(() {
        _estado = _EstadoFoto.sinFoto;
        _path = null;
        _archivo = null;
      });
      mostrarSnack(context, 'Foto personal retirada', significado: SignificadoChip.exito);
    } catch (_) {
      if (vigenteRetiro()) {
        mostrarSnack(context, 'No se pudo retirar la foto',
            significado: SignificadoChip.error);
      }
    } finally {
      if (mounted) setState(() => _retirando = false);
    }
  }

  /// 1.25 T58: una miniatura del par, con su etiqueta.
  Widget _miniaturaPar({
    required String etiqueta,
    required File archivo,
    required VoidCallback? alTocar,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 136-540: la miniatura tocable se anuncia (Semantics
        // de botón + tooltip con su etiqueta).
        Semantics(
          button: true,
          label: 'Ver foto grande: $etiqueta',
          child: Tooltip(
            message: etiqueta,
            child: GestureDetector(
              onTap: alTocar,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppRadio.md),
                // 1.48 (F2A-11): TODA Image.file lleva
                // errorBuilder — un archivo roto enseña el
                // estado de error con el mismo alto (180),
                // no un hueco ni un icono roto (025-04).
                child: Image.file(archivo,
                    height: 180,
                    width: double.infinity,
                    fit: BoxFit.cover,
                    // 1.49 (A6b-04): decodificación acotada al
                    // ancho físico de pantalla (la miniatura
                    // nunca pinta más ancha que eso).
                    cacheWidth: (MediaQuery.sizeOf(context).width *
                            MediaQuery.devicePixelRatioOf(context))
                        .round(),
                    errorBuilder: (_, __, ___) => Container(
                          height: 180,
                          width: double.infinity,
                          color:
                              AppColores.superficieHundida(context),
                          child: const Center(
                            child: Text('No se pudo cargar la foto'),
                          ),
                        )),
              ),
            ),
          ),
        ),
        const SizedBox(height: AppEspacio.xs),
        Text(etiqueta, style: AppTexto.etiqueta),
      ],
    );
  }

  // 1.25 T117 (F1-45): tocar la foto la abre grande, como la
  // foto de la ficha (_verFotoGrande).
  void _verGrande() {
    final f = _archivo;
    if (f == null) return;
    // 20×20 T3 · S03-199: si la imagen del visor no se
    // ve (falla al abrirla), «Retirar foto» NO aparece:
    // no se retira a ciegas lo que no se está viendo.
    final imagenFallo = ValueNotifier<bool>(false);
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(AppEspacio.lg),
        // 1.48 (F2A-11): el visor se cierra con una señal
        // VISIBLE (botón de cerrar), no solo tocando la
        // imagen, y su error lleva fondo propio (025-05).
        child: Stack(
          children: [
            GestureDetector(
              onTap: () => Navigator.of(ctx).pop(),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppRadio.lg),
                child: Image.file(f,
                    fit: BoxFit.contain,
                    // 1.49 (A6b-04): el visor no pinta más ancho
                    // que la pantalla física.
                    cacheWidth: (MediaQuery.sizeOf(ctx).width *
                            MediaQuery.devicePixelRatioOf(ctx))
                        .round(),
                    errorBuilder: (_, __, ___) {
                          // S03-199: la imagen no se ve —
                          // la retirada se oculta.
                          WidgetsBinding.instance
                              .addPostFrameCallback((_) {
                            if (!imagenFallo.value) {
                              imagenFallo.value = true;
                            }
                          });
                          return Container(
                          padding: const EdgeInsets.all(AppEspacio.lg),
                          decoration: BoxDecoration(
                            color: AppColores.superficie(ctx),
                            borderRadius:
                                BorderRadius.circular(AppRadio.lg),
                          ),
                          child: const Text(
                              'No se pudo abrir la foto'),
                        );
                        }),
              ),
            ),
            // F3B-06 (1.48): el cierre del visor va en la
            // zona de pulgar (abajo a la derecha, 48 dp),
            // como en el visor de la nube — mismo
            // tratamiento visible para las dos fotos.
            Positioned(
              bottom: AppEspacio.xs,
              right: AppEspacio.xs,
              child: IconButton.filled(
                tooltip: 'Cerrar',
                icon: const Icon(Icons.close_rounded),
                onPressed: () => Navigator.of(ctx).pop(),
              ),
            ),
            // 20×20 T2 · S03-188: «Retirar foto» vive
            // AQUÍ, dentro del visor (abajo a la
            // izquierda): es una acción ocasional y
            // destructiva y ocupaba un botón permanente
            // junto a la imagen. Su confirmación previa
            // se conserva (la pide _retirar al volver).
            Positioned(
              bottom: AppEspacio.xs,
              left: AppEspacio.xs,
              // S03-199: el botón solo existe si la imagen
              // se está viendo.
              child: ValueListenableBuilder<bool>(
                valueListenable: imagenFallo,
                builder: (_, fallo, __) => fallo
                    ? const SizedBox.shrink()
                    : TextButton.icon(
                icon: const Icon(Icons.delete_outline_rounded,
                    size: 18),
                label: const Text('Retirar foto'),
                style: TextButton.styleFrom(
                    foregroundColor: AppColores.error,
                    backgroundColor:
                        AppColores.superficie(ctx).withValues(alpha: 0.85)),
                onPressed: _retirando
                    ? null
                    : () {
                        Navigator.of(ctx).pop();
                        _retirar();
                      },
              ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 1.36 H-B2 (136-540): los estados de la foto cruzan con
    // fundido por clave de estado, no de golpe.
    return AnimatedSwitcher(
      duration: AppMovimiento.resuelta(context, AppMovimiento.corta),
      child: KeyedSubtree(
        key: ValueKey(_estado),
        child: _contenido(context),
      ),
    );
  }

  Widget _contenido(BuildContext context) {
    switch (_estado) {
      case _EstadoFoto.cargando:
        // 1.25 T117 (F1-45): cargando ya no se confunde con
        // «sin foto» (antes ambos eran el mismo hueco vacío y
        // la ficha saltaba al aparecer la foto): una línea
        // compacta lo dice mientras se verifica.
        // 1.36 FICHA (136-212): el estado de carga RESERVA
        // el alto del bloque con foto (180 de imagen +
        // cabecera) en vez de nacer compacto y recolocar
        // la pestaña al resolver.
        return const Tarjeta(
          child: SizedBox(
            height: 236,
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: AppEspacio.sm),
                  Text('Foto personal: verificando…'),
                ],
              ),
            ),
          ),
        );
      case _EstadoFoto.sinFoto:
        // Sin foto: sin espacio muerto.
        return const SizedBox.shrink();
      case _EstadoFoto.error:
        // 136-212: el error también reserva el alto del
        // bloque (no recoloca la pestaña al aparecer).
        return Tarjeta(
          child: SizedBox(
            height: 236,
            child: Row(
            children: [
              Icon(
                  _falloFueDeRed
                      ? Icons.wifi_off_rounded
                      : Icons.help_outline_rounded,
                  size: 18),
              const SizedBox(width: AppEspacio.sm),
              Expanded(
                child: Text(
                    textoErrorFotoPersonal(fueDeRed: _falloFueDeRed),
                    // 136-540: el error con su token, no gris.
                    style: AppTexto.secundario.copyWith(
                        color: AppColores.errorTexto(context))),
              ),
              TextButton(
                  onPressed: _consultar,
                  child: const Text('Reintentar')),
            ],
            ),
          ),
        );
      case _EstadoFoto.conFoto:
        return Tarjeta(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Foto personal del cliente',
                  style: AppTexto.subtitulo.copyWith(fontWeight: FontWeight.bold)),
              Text('La que se puso en su app de cliente.',
                  style: AppTexto.secundario),
              const SizedBox(height: AppEspacio.sm),
              if (widget.fotoGestion != null)
                // 1.25 T58: el par etiquetado — la de
                // gestión y la del cliente, lado a lado,
                // cada una con su visor.
                // 20×20 T3 · S03-197: el par se enseña
                // AUNQUE la del cliente no se haya podido
                // descargar (su lado muestra el aviso con
                // reintento): la de gestión disponible ya
                // no se oculta tras el placeholder vacío.
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _miniaturaPar(
                        etiqueta: 'Gestión',
                        archivo: widget.fotoGestion!,
                        alTocar: widget.onVerFotoGestion,
                      ),
                    ),
                    const SizedBox(width: AppEspacio.sm),
                    Expanded(
                      child: _archivo != null
                          ? _miniaturaPar(
                              etiqueta: 'Del cliente',
                              archivo: _archivo!,
                              alTocar: _verGrande,
                            )
                          : Container(
                              height: 180,
                              decoration: BoxDecoration(
                                color: AppColores.superficieHundida(
                                    context),
                                borderRadius: BorderRadius.circular(
                                    AppRadio.md),
                              ),
                              child: Center(
                                child: Column(
                                  mainAxisAlignment:
                                      MainAxisAlignment.center,
                                  children: [
                                    const Text(
                                        'No se pudo descargar la foto'),
                                    TextButton(
                                      onPressed: _consultar,
                                      child: const Text('Reintentar'),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                    ),
                  ],
                )
              else if (_archivo != null)
                GestureDetector(
                  onTap: _verGrande,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadio.md),
                    // 1.48 (F2A-11): errorBuilder también en
                    // la foto sola (025-04).
                    child: Image.file(_archivo!,
                        height: 180,
                        width: double.infinity,
                        fit: BoxFit.cover,
                        // 1.49 (A6b-04): acotada como su gemela
                        // del par (180 dp, ancho de pantalla).
                        cacheWidth:
                            (MediaQuery.sizeOf(context).width *
                                    MediaQuery.devicePixelRatioOf(
                                        context))
                                .round(),
                        errorBuilder: (_, __, ___) => Container(
                              height: 180,
                              width: double.infinity,
                              color: AppColores.superficieHundida(
                                  context),
                              child: const Center(
                                child:
                                    Text('No se pudo cargar la foto'),
                              ),
                            )),
                  ),
                )
              else
                Container(
                  // 1.36 FICHA (136-226): un solo alto
                  // (180) para el área de foto en todos
                  // sus estados — miniaturas, foto sola y
                  // error de descarga ya no hacen saltar
                  // lo de debajo.
                  height: 180,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    // 1.23 (Delta Argón 6ª): token del tema en
                    // vez de grey.shade200 fijo (parche claro en
                    // modo oscuro).
                    color: AppColores.superficieHundida(context),
                    borderRadius: BorderRadius.circular(AppRadio.md),
                  ),
                  // Argón #8-5: sin botón de reintento, el dueño
                  // tenía que salir y volver a entrar a la ficha.
                  child: Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Text('No se pudo descargar la foto'),
                        TextButton(
                          onPressed: _consultar,
                          child: const Text('Reintentar'),
                        ),
                      ],
                    ),
                  ),
                ),
              if (_actualizadaEn != null) ...[
                const SizedBox(height: AppEspacio.xs),
                // F1-45: fecha legible (dd/mm/aaaa), no el ISO crudo.
                Text('Actualizada: ${fmtFecha(_actualizadaEn)}',
                    style: AppTexto.secundario),
              ],
              // S03-188: el botón permanente «Retirar
              // foto» salió de junto a la imagen: vive en
              // el visor (ver _verGrande).
            ],
          ),
        );
    }
  }
}
