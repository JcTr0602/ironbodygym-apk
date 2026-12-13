/// Editor de foto con RECORTE REAL (v1.4.1, etapa 4 · F1).
///
/// El usuario ajusta zoom/pan con InteractiveViewer y al pulsar
/// «Usar foto» se aplica ESE encuadre sobre la imagen (ver
/// foto_recorte.dart). Antes de editar se prepara una copia de
/// trabajo ya orientada (EXIF aplicado): lo que se ve es
/// exactamente lo que se recorta. Si el recorte falla, se avisa y
/// el usuario decide (reintentar, usar la foto completa o
/// cancelar): jamás se guarda el original en silencio tras un
/// encuadre. (Hasta la v1.4.0 el editor era solo visual y
/// devolvía el archivo original: el "recorte" nunca se aplicó.)
///
/// 1.39 (campo 2026-11-23): el gesto se rehízo sobre la
/// geometría real — el diálogo ya no envuelve el visor en el
/// scroll de DialogoApp (la arena de gestos le robaba el
/// primer dedo a la pinza) y la frontera del InteractiveViewer
/// es la foto pintada en cover (margen = desborde de cada
/// eje). La geometría del recorte (foto_recorte.dart) no
/// cambió: su contrato ya era «región visible ∩ imagen
/// pintada»; lo que mentía era el visor, que no dejaba ver ni
/// encuadrar toda la pintada. Alejar por debajo del encuadre
/// cover (ver la foto entera con bandas) sigue fuera: el
/// modelo del InteractiveViewer exige que la frontera cubra
/// siempre el marco (su escala mínima efectiva es
/// max(anchoMarco/anchoFrontera, altoMarco/altoFrontera) = 1
/// con la frontera = la pintada); es el comportamiento cover
/// estándar de los editores de recorte.
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../foto_recorte.dart';
import 'componentes.dart';
import 'diseno.dart';

class EditorFotoDialog extends StatefulWidget {
  final File foto;

  const EditorFotoDialog({super.key, required this.foto});

  @override
  State<EditorFotoDialog> createState() => _EditorFotoDialogState();
}

class _EditorFotoDialogState extends State<EditorFotoDialog>
    with SingleTickerProviderStateMixin {
  // 1.36 H-B2 (136-551): el restablecer anima la vuelta a la
  // identidad en vez de saltar de golpe.
  late final AnimationController _animReset = AnimationController(
    vsync: this,
    duration: AppMovimiento.corta,
  );
  Matrix4 _desdeReset = Matrix4.identity();
  final TransformationController _controller =
      TransformationController();

  FotoTrabajo? _trabajo;
  bool _preparando = true;
  bool _preparacionFallo = false;
  bool _guardando = false;
  Size _viewport = Size.zero;

  /// Archivos creados por el editor (copia orientada, recortes
  /// fallidos): se borran al salir si no son el devuelto.
  final List<String> _creados = [];
  String? _devuelto;

  @override
  void initState() {
    super.initState();
    _preparar();
  }

  @override
  void dispose() {
    _animReset.dispose();
    _controller.dispose();
    for (final ruta in _creados) {
      if (ruta != _devuelto) {
        File(ruta).delete().ignore();
        File('$ruta.tmp').delete().ignore();
      }
    }
    super.dispose();
  }

  String _rutaUnica(String sufijo) {
    final dir = widget.foto.parent.path;
    final nombre = widget.foto.uri.pathSegments.last;
    final sinExt = nombre.contains('.')
        ? nombre.substring(0, nombre.lastIndexOf('.'))
        : nombre;
    // UUID: un timestamp en ms NO garantiza unicidad entre
    // operaciones (corrección del panel).
    return '$dir/${sinExt}_${sufijo}_${const Uuid().v4()}.jpg';
  }

  Future<void> _preparar() async {
    final ruta = _rutaUnica('orientada');
    // Propiedad desde el inicio: si el diálogo muere durante la
    // preparación, dispose intenta limpiar esta ruta.
    _creados.add(ruta);
    final t =
        await prepararFotoTrabajo(widget.foto, rutaOrientada: ruta);
    if (!mounted) {
      // dispose() pudo correr ANTES de que el archivo existiera:
      // la limpieza definitiva del resultado es aquí.
      if (t != null && t.archivo.path != widget.foto.path) {
        try {
          await File(t.archivo.path).delete();
        } catch (_) {}
        try {
          await File('${t.archivo.path}.tmp').delete();
        } catch (_) {}
      }
      return;
    }
    if (t == null) {
      // A10-33·k: la preparación fallida puede dejar la
      // copia a medias y su .tmp — se limpian AHORA, no
      // solo al dispose (que es la red, no el camino).
      _creados.remove(ruta);
      try {
        await File(ruta).delete();
      } catch (_) {}
      try {
        await File('$ruta.tmp').delete();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _preparando = false;
        _preparacionFallo = true;
      });
      return;
    }
    if (t.archivo.path == widget.foto.path) {
      // No se creó copia: la ruta registrada no tiene archivo.
      _creados.remove(ruta);
    }
    setState(() {
      _trabajo = t;
      _preparando = false;
    });
  }

  void _reset() {
    // UI136-07: el controlador nace como campo (sin
    // contexto); su duración se resuelve AQUÍ, al disparar,
    // por la guarda de «Reducir movimiento».
    final duracion =
        AppMovimiento.resuelta(context, AppMovimiento.corta);
    if (duracion == Duration.zero) {
      // «Reducir movimiento»: salto directo, sin animación
      // (la misma regla que jumpTo en el resto de la casa);
      // no se depende de que un controlador de duración cero
      // notifique a sus oyentes.
      _detenerReset();
      _controller.value = Matrix4.identity();
      return;
    }
    _desdeReset = _controller.value.clone();
    _animReset.duration = duracion;
    // Sin oyentes duplicados si un Restablecer anterior quedó
    // interrumpido a mitad (cada disparo deja exactamente uno).
    _animReset.removeListener(_aplicarReset);
    _animReset
      ..reset()
      // 1.39 (Argón M2-16d): fuera antes de dentro — un
      // doble toque dentro de la animación duplicaba el
      // listener (la aplicación es idempotente, pero el
      // registro no debe crecer).
      ..removeListener(_aplicarReset)
      ..addListener(_aplicarReset)
      ..forward();
  }

  /// Corta la vuelta animada de [_reset]: un gesto del usuario
  /// sobre el visor manda — la animación no puede seguir
  /// escribiendo la matriz mientras la mano está en la foto
  /// (se peleaban y el encuadre temblaba/saltaba).
  void _detenerReset() {
    if (_animReset.isAnimating) _animReset.stop();
    _animReset.removeListener(_aplicarReset);
  }

  void _aplicarReset() {
    final t = AppMovimiento.curva.transform(_animReset.value);
    _controller.value =
        Matrix4Tween(begin: _desdeReset, end: Matrix4.identity())
            .evaluate(AlwaysStoppedAnimation(t));
    if (_animReset.isCompleted || _animReset.isDismissed) {
      _animReset.removeListener(_aplicarReset);
    }
  }

  void _salir(File f) {
    _devuelto = f.path;
    Navigator.of(context).pop(f);
  }

  /// El recorte no se pudo aplicar: el usuario decide, informado.
  /// Devuelve la acción elegida ('reintentar', 'completa' o
  /// 'cancelar'); quien llama ejecuta la decisión.
  Future<String?> _ofrecerFallo() {
    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => DialogoApp(
        titulo: 'No se pudo aplicar el recorte',
        contenido: const Text(
            'Puedes reintentar, o usar la foto completa sin '
            'recortar.'),
        acciones: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('cancelar'),
            child: const Text('Seguir ajustando'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('completa'),
            child: const Text('Usar foto completa'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop('reintentar'),
            child: const Text('Reintentar'),
          ),
        ],
      ),
    );
  }

  /// La preparación falló: decisión informada con reintento de
  /// la preparación misma (corrección del panel: «Usar foto» no
  /// puede ser una aceptación inmediata del original).
  Future<void> _ofrecerFalloPreparacion() async {
    final accion = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => DialogoApp(
        titulo: 'No se pudo preparar la foto',
        contenido: const Text(
            'La foto no se pudo procesar para recortarla. '
            'Puedes reintentar la preparación o usar la foto '
            'completa sin recortar.'),
        acciones: [
          TextButton(
            // F2G-05 (119-03): «Cancelar» SALE, como el Cancelar
            // del editor — la misma palabra, el mismo efecto.
            onPressed: () => Navigator.of(ctx).pop('salir'),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('completa'),
            child: const Text('Usar foto completa'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop('reintentar'),
            child: const Text('Reintentar'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (accion == 'salir') {
      Navigator.of(context).pop(null);
      return;
    }
    if (accion == 'completa') {
      _salir(widget.foto);
      return;
    }
    if (accion == 'reintentar') {
      setState(() {
        _preparando = true;
        _preparacionFallo = false;
      });
      await _preparar();
    }
  }

  Future<void> _usarFoto() async {
    if (_guardando) return;
    if (_preparacionFallo) {
      await _ofrecerFalloPreparacion();
      return;
    }
    final trabajo = _trabajo;
    if (trabajo == null) return;
    setState(() => _guardando = true);
    try {
      // Bucle de reintento REAL (corrección del panel: antes
      // «Reintentar» solo cerraba el aviso y no repetía nada).
      while (true) {
        final rect = calcularRecorteFoto(
          matriz: _controller.value,
          viewport: _viewport,
          imagen: trabajo.tamano,
        );
        // El encuadre es EXACTAMENTE la imagen completa: no hay
        // nada que recortar; se devuelve el trabajo tal cual
        // (sin tolerancia de 1 px que pudiera comerse un
        // recorte pedido, corrección del panel).
        if (rect != null &&
            rect.left == 0 &&
            rect.top == 0 &&
            rect.right == trabajo.ancho &&
            rect.bottom == trabajo.alto) {
          _salir(trabajo.archivo);
          return;
        }
        File? f;
        if (rect != null) {
          final destino = _rutaUnica('recortada');
          _creados.add(destino);
          f = await aplicarRecorteFoto(
            trabajo: trabajo.archivo,
            recorte: rect,
            rutaDestino: destino,
          );
          if (!mounted) {
            // El diálogo murió durante el guardado: el resultado
            // es del editor y nadie lo va a usar; borrarlo aquí
            // (dispose pudo correr antes de que existiera).
            if (f != null) {
              try {
                await f.delete();
              } catch (_) {}
            }
            try {
              await File('$destino.tmp').delete();
            } catch (_) {}
            return;
          }
          if (f != null) {
            _salir(f);
            return;
          }
        }
        final accion = await _ofrecerFallo();
        if (!mounted) return;
        if (accion == 'completa') {
          _salir(trabajo.archivo);
          return;
        }
        if (accion != 'reintentar') return; // seguir ajustando
        // 'reintentar': otra vuelta del bucle.
      }
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Mientras se aplica el recorte no se puede abandonar el
    // editor (ni con el botón atrás): la operación asíncrona
    // termina siempre con el diálogo vivo (corrección del
    // panel; la limpieza tras await cubre el resto de casos).
    // 1.39: sin el scroll de DialogoApp, el alto del marco se
    // acota contra la pantalla — en un teléfono bajo, el marco
    // fijo de 300 desbordaba el diálogo (título y acciones no
    // ceden). La geometría del recorte mide el visor real en
    // cada build, así que un marco más bajo sigue exacto.
    final altoMarco = math.min(
        300.0, math.max(190.0, MediaQuery.sizeOf(context).height - 470));
    return PopScope(
      canPop: !_guardando,
      child: DialogoApp(
      titulo: 'Ajusta la foto',
      iconoTitulo: Icons.crop_rounded,
      // Sin el scroll de DialogoApp: dentro de un
      // SingleChildScrollView el arrastre vertical del scroll
      // compite por el primer dedo y la pinza se forma mal
      // (campo 2026-11-23). El contenido es de alto acotado.
      contenidoSinScroll: true,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _preparacionFallo
                ? 'No se pudo preparar la foto para recortarla; '
                    'puedes usarla completa tal cual.'
                : 'Usa dos dedos para zoom, arrastra para mover. '
                    // 136-551: el motivo no siempre es una cara.
                    'Centra el motivo principal: al guardar se '
                    'aplica este encuadre.',
            textAlign: TextAlign.center,
            style: AppTexto.secundario.copyWith(
                color: _preparacionFallo
                    ? AppColores.errorTexto(context)
                    : AppColores.textoSecundario(context)),
          ),
          const SizedBox(height: 12),
          // Área de edición con marco (el LayoutBuilder mide el
          // área INTERIOR real del visor, sin el borde: esa es
          // la medida que usa la geometría del recorte).
          Stack(
            children: [
          Container(
            height: altoMarco,
            decoration: BoxDecoration(
              border: Border.all(
                  // F2G-05 (119-04): preparando o en fallo el marco
                  // NO se presenta como editable (borde de error).
                  color: _preparacionFallo
                      ? AppColores.error
                      : AppColores.naranja,
                  width: 2),
              borderRadius:
                  BorderRadius.circular(AppRadio.md),
            ),
            clipBehavior: Clip.hardEdge,
            child: AnimatedSwitcher(
              // UI136-07: por la guarda de «Reducir movimiento».
              duration: AppMovimiento.resuelta(
                  context, AppMovimiento.corta),
              child: LayoutBuilder(
              key: ValueKey(
                  _preparando ? 'prep' : (_preparacionFallo ? 'fallo' : 'edicion')),
              builder: (ctx, constraints) {
                _viewport = constraints.biggest;
                if (_preparando) {
                  return const Center(
                      child: CircularProgressIndicator());
                }
                if (_preparacionFallo) {
                  // A10-09·k (OPT): decodificación acotada
                  // al tamaño útil del marco por DPR — la
                  // foto original entera no hace falta en
                  // memoria para pintarla en el marco.
                  final dprF = MediaQuery.devicePixelRatioOf(ctx);
                  return Image.file(
                    widget.foto,
                    fit: BoxFit.cover,
                    width: double.infinity,
                    height: double.infinity,
                    cacheWidth:
                        (constraints.maxWidth * dprF).round(),
                    cacheHeight:
                        (constraints.maxHeight * dprF).round(),
                  );
                }
                // 1.39 (campo 2026-11-23): la frontera del
                // visor es la FOTO PINTADA, no el hijo. El hijo
                // ocupa el marco y la imagen se pinta en cover
                // desbordando por un eje; con la frontera por
                // defecto (el hijo, sin margen) el visor hacía
                // sus cuentas de límite contra el marco: a
                // escala 1 el arrastre quedaba anulado por
                // completo y las franjas de la foto fuera de la
                // ventana cover inicial no se podían encuadrar
                // a NINGÚN zoom (el recorte nacía siempre
                // dentro de esa ventana). El margen de
                // frontera es exactamente el desborde cover de
                // cada eje: el modelo del visor coincide con lo
                // pintado y con la geometría de
                // foto_recorte.dart.
                final vp = constraints.biggest;
                final im = _trabajo!.tamano;
                final s0 = math.max(
                    vp.width / im.width, vp.height / im.height);
                final pintadaW = im.width * s0;
                final pintadaH = im.height * s0;
                return InteractiveViewer(
                  transformationController: _controller,
                  minScale: 1.0,
                  maxScale: 4.0,
                  boundaryMargin: EdgeInsets.symmetric(
                    horizontal:
                        math.max(0, (pintadaW - vp.width) / 2),
                    vertical:
                        math.max(0, (pintadaH - vp.height) / 2),
                  ),
                  // Un gesto nuevo cancela la vuelta animada
                  // de Restablecer: la mano manda, la animación
                  // no sigue escribiendo la matriz.
                  onInteractionStart: (_) => _detenerReset(),
                  child: SizedBox(
                    width: vp.width,
                    height: vp.height,
                    child: Image.file(
                      _trabajo!.archivo,
                      fit: BoxFit.cover,
                      // A10-09·k (OPT): la decodificación se
                      // acota al tamaño útil del visor por
                      // DPR (antes se decodificaba la foto
                      // completa, p. ej. 4000×3000, para un
                      // marco de unos cientos de dp).
                      cacheWidth: (vp.width *
                              MediaQuery.devicePixelRatioOf(ctx))
                          .round(),
                      cacheHeight: (vp.height *
                              MediaQuery.devicePixelRatioOf(ctx))
                          .round(),
                    ),
                  ),
                );
              },
              ),
            ),
          ),
          // 1.39: «Aplicando el recorte…» va SOBRE el marco,
          // no como fila de la columna: al aparecer crecía el
          // diálogo (y lo desbordaba en pantallas justas) y su
          // texto podía desbordar el ancho. La píldora no mueve
          // ni un píxel del encuadre y de paso bloquea el visor
          // mientras se guarda.
          if (_guardando)
            Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius:
                      BorderRadius.circular(AppRadio.md),
                ),
                child: Center(
                  child: Container(
                    constraints:
                        const BoxConstraints(maxWidth: 300),
                    padding: const EdgeInsets.symmetric(
                        horizontal: AppEspacio.md,
                        vertical: AppEspacio.sm),
                    decoration: BoxDecoration(
                      color: AppColores.superficie(context),
                      borderRadius:
                          BorderRadius.circular(AppRadio.md),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                              strokeWidth: 2),
                        ),
                        SizedBox(width: 8),
                        Flexible(
                          child: Text('Aplicando el recorte…'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            ],
          ),
        ],
      ),
      acciones: [
        TextButton.icon(
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Restablecer'),
          onPressed: (_guardando || _preparacionFallo || _preparando)
              ? null
              : _reset,
        ),
        TextButton(
          onPressed: _guardando
              ? null
              : () => Navigator.of(context).pop(null),
          child: const Text('Cancelar'),
        ),
        ElevatedButton(
          onPressed:
              (_guardando || _preparando) ? null : _usarFoto,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColores.naranja,
            foregroundColor: AppColores.sobreMarca,
            shape: RoundedRectangleBorder(
              borderRadius:
                  BorderRadius.circular(AppRadio.md),
            ),
          ),
          child: const Text('Usar foto'),
        ),
      ],
      ),
    );
  }
}

/// Muestra el editor y devuelve el archivo a usar (recortado, la
/// copia orientada si el encuadre era la foto completa, o el
/// original si el usuario eligió usarla completa), o null si
/// cancela. Del archivo devuelto es dueño el llamador; los
/// intermedios del editor se limpian solos.
Future<File?> mostrarEditorFoto(BuildContext context, File foto) {
  return showDialog<File>(
    context: context,
    // Modal de verdad: tocar fuera no lo cierra (hay Cancelar);
    // durante el guardado, PopScope bloquea también el atrás.
    barrierDismissible: false,
    builder: (_) => EditorFotoDialog(foto: foto),
  );
}
