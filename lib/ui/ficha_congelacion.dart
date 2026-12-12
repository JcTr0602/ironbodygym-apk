/// Sección de congelación en la ficha del cliente
/// (Congelación 0.5, M2 — punto único, cualquier rol).
///
/// - Dueño: lee el espejo local. Si hay una solicitud
///   PENDIENTE, avisa y lleva a la bandeja a resolverla; si
///   hay una APROBADA, muestra el sello «❄️ Congelación
///   aprobada» con su ventana y el botón «Cerrar ahora».
/// - Entrenador: su espejo jamás contiene estas filas (el
///   motivo es privado). Lee la RPC congelacion_vigente_staff,
///   que solo devuelve la VENTANA de la pausa aprobada — sin
///   motivo ni categoría — y ofrece el mismo «Cerrar ahora»
///   (el cierre es de staff: es_staff() en el servidor).
///
/// Sin nada vigente, la sección no ocupa espacio. La lectura
/// remota del staff va DESPUÉS de pintar la ficha (widget con
/// estado propio, como SeccionAccesoAppFicha) y con timeout:
/// un fallo la deja invisible, nunca bloquea la ficha.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../app_log.dart';
import '../auth.dart';
import '../congelaciones_gestion.dart';
import '../errores_sync.dart';
import '../sync.dart';
import '../tiempo.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'congelaciones.dart';
import 'congelados.dart';

/// SL-2 G03-11: mensaje del snack cuando el cierre de la
/// congelación falla. El error del servidor (res['error'])
/// NUNCA se pinta crudo — códigos SQL y claves internas no
/// son texto para el staff —: la rama amable es la misma
/// para todos los fallos del cierre. El detalle técnico lo
/// conserva quien llama si lo registra en bitácora.
String mensajeCierreCongelacionFallido(Object? errorServidor) =>
    'No se pudo cerrar la congelación. Inténtalo de nuevo.';

/// 1.36 H-B1 (136-532): el texto de confirmación del
/// cierre se CALCULA según la vigencia real — futura (se
/// cancela con 0 días) o en curso (días hasta ayer, con
/// los ya materializados dichos) — no un texto fijo que
/// mezclaba ambos casos.
String textoCierreCongelacion({
  required DateTime hoy,
  DateTime? inicio,
  int diasYaAplicados = 0,
}) {
  final h = DateTime(hoy.year, hoy.month, hoy.day);
  if (inicio != null) {
    final i = DateTime(inicio.year, inicio.month, inicio.day);
    if (i.isAfter(h)) {
      return 'La congelación aún no ha empezado: se cancela '
          'con 0 días devueltos. Queda registrado que la '
          'cerraste tú.';
    }
    final dias = h.difference(i).inDays;
    // (1.39 G-A-14) empieza HOY: aún no terminó nada —
    // decir «terminó ayer» describe un ayer que no
    // existió; se cancela con 0 días devueltos.
    if (dias == 0) {
      return 'La congelación empieza hoy: se cancela '
          'con 0 días devueltos. Queda registrado que la '
          'cerraste tú.';
    }
    final aplicados = diasYaAplicados > 0
        ? ' De ellos, $diasYaAplicados ya están aplicados '
            'a su vigencia.'
        : '';
    return 'La congelación terminó ayer: los $dias días '
        'congelados hasta ayer se le devuelven al '
        'sincronizar y desde hoy su mensualidad corre '
        'normal.$aplicados Queda registrado que la '
        'cerraste tú.';
  }
  return 'La congelación terminó ayer: los días congelados '
      'hasta ayer se le devuelven al sincronizar y desde '
      'hoy su mensualidad corre normal. Queda registrado '
      'que la cerraste tú.';
}

String _fmtF(DateTime? d) {
  if (d == null) return '—';
  final dd = d.day.toString().padLeft(2, '0');
  final mm = d.month.toString().padLeft(2, '0');
  return '$dd/$mm/${d.year}';
}

DateTime? _f(Object? v) {
  if (v == null) return null;
  final s = '$v';
  if (s.length < 10) return null;
  return DateTime.tryParse(s.substring(0, 10));
}

class SeccionCongelacionFicha extends StatefulWidget {
  final int clienteId;

  /// 1.39 (Argón M2-05): tras cerrar una pausa, la ficha
  /// entera debe enterarse (insignia y badge se calculan
  /// fuera de esta sección): quien la monta pasa aquí su
  /// recarga.
  final VoidCallback? alCambiar;

  const SeccionCongelacionFicha(
      {super.key, required this.clienteId, this.alCambiar});
  @override
  State<SeccionCongelacionFicha> createState() =>
      _SeccionCongelacionFichaState();
}

/// 1.36 FICHA (136-227): la cabecera de la sección, una
/// sola para las tres ramas (pendiente / aprobada /
/// staff) — antes cada rama la componía a mano.
Widget _cabeceraCongelacion(String texto) => Row(
      children: [
        const Icon(Icons.ac_unit_rounded, size: 20),
        const SizedBox(width: AppEspacio.sm),
        Expanded(
          child: Text(texto, style: AppTexto.subtitulo),
        ),
      ],
    );

class _SeccionCongelacionFichaState
    extends State<SeccionCongelacionFicha> {
  // 1.36 FICHA (136-196): mientras carga, la sección
  // pinta su estado (alto reservado) en vez de nacer
  // vacía y materializarse empujando la ficha.
  bool _cargandoCongelacion = true;
  CongelacionGestion? _pendiente;
  CongelacionGestion? _aprobada;

  /// 1.39 (Argón M2-05): la pausa MATERIALIZADA más
  /// reciente se enseña SOLO como información (sus días ya
  /// están aplicados): sin «Cerrar ahora» y sin prometer
  /// devoluciones en ningún texto.
  CongelacionGestion? _materializada;
  Map<String, dynamic>? _vigenteStaff;

  /// 1.39 (Argón M2-05): el fallo de lectura se PROPAGA
  /// (triestado): antes un fallo del espejo o de la RPC
  /// pintaba «sin congelación» (SizedBox.shrink), un vacío
  /// falso; ahora pinta error + «Reintentar».
  bool _errorCarga = false;
  bool _actuando = false;

  // 1.50 (A6b-19): generación de carga de la sección — una
  // respuesta del cliente anterior no pinta sobre el nuevo.
  int _cargaGen = 0;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  // 1.50 (A6b-19): si el padre reutiliza el hueco para OTRO
  // cliente, la sección se resetea ENTERA y recarga: sin esto,
  // «Cerrar ahora» podía actuar sobre la pausa del cliente
  // anterior (patrón de foto_personal_ficha.dart).
  @override
  void didUpdateWidget(SeccionCongelacionFicha oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.clienteId != widget.clienteId) {
      _cargaGen++;
      _pendiente = null;
      _aprobada = null;
      _materializada = null;
      _vigenteStaff = null;
      _errorCarga = false;
      _actuando = false;
      _cargandoCongelacion = true;
      _cargar();
    }
  }

  Future<void> _cargar() async {
    if (mounted) setState(() => _cargandoCongelacion = true);
    try {
      await _cargarInterno();
    } catch (e) {
      // 1.50 (A6b-24): antes try/finally SIN catch — una
      // excepción de _cargarInterno dejaba _errorCarga en
      // false y la sección pintaba «sin congelación», un
      // vacío falso. Ahora el fallo marca error (con su
      // Reintentar ya pintado) y queda en bitácora.
      AppLog.error('ficha congelación cargar', '$e');
      if (mounted) setState(() => _errorCarga = true);
    } finally {
      if (mounted) setState(() => _cargandoCongelacion = false);
    }
  }

  Future<void> _cargarInterno() async {
    // 1.50 (A6b-19): cliente y generación capturados al
    // arrancar; la respuesta vieja se descarta.
    final gen = ++_cargaGen;
    final idCarga = widget.clienteId;
    bool vigente() =>
        mounted && gen == _cargaGen && widget.clienteId == idCarga;
    if (AuthService().isOwner) {
      final r = await CongelacionesService.instance
          .deClienteTri(widget.clienteId);
      if (!vigente()) return;
      if (!r.ok) {
        setState(() => _errorCarga = true);
        return;
      }
      final filas = r.datos;
      setState(() {
        _errorCarga = false;
        _pendiente = null;
        _materializada = null;
        for (final f in filas) {
          if (f.esPendiente && _pendiente == null) _pendiente = f;
          // filas viene en creadoEn DESC: la primera
          // materializada es la más reciente.
          if (f.esAprobada && f.materializada && _materializada == null) {
            _materializada = f;
          }
        }
        // 1.39 (Argón M2-05): la aprobada que se enseña la
        // elige el selector de G-A-61 (en curso primero;
        // si no, fin efectivo más próximo) sobre las NO
        // materializadas — antes mandaba «la primera por
        // creadoEn DESC» y una pausa vieja en curso podía
        // quedar tapada por una programada recién creada.
        _aprobada = pausasPorClienteCongelados(
          [
            for (final f in filas)
              if (!f.materializada) f,
          ],
          ahoraHabana(),
        )[widget.clienteId];
      });
    } else {
      final r = await CongelacionesService.instance
          .vigenteStaffTri(widget.clienteId);
      if (!vigente()) return;
      setState(() {
        _errorCarga = !r.ok;
        _vigenteStaff = r.datos;
      });
    }
  }

  // 1.36 H-B1 (136-531): el snack lleva su significado.
  void _snack(String texto,
      {SignificadoChip significado = SignificadoChip.info}) {
    if (!mounted) return;
    mostrarSnack(context, texto, significado: significado);
  }

  Future<void> _cerrar(String id,
      {DateTime? inicio, int diasYaAplicados = 0}) async {
    final confirma = await showDialog<bool>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: 'Cerrar la congelación ahora',
        iconoTitulo: Icons.ac_unit_rounded,
        contenido: Text(textoCierreCongelacion(
          hoy: ahoraHabana(),
          inicio: inicio,
          diasYaAplicados: diasYaAplicados,
        )),
        acciones: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Volver'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Cerrar ahora'),
          ),
        ],
      ),
    );
    if (confirma != true || !mounted) return;
    setState(() => _actuando = true);
    try {
      final res = await CongelacionesService.instance.cerrar(
        id: id,
        cerradoPorNombre: AuthService().displayName,
      );
      if (!mounted) return;
      if (res['ok'] == true) {
        _snack(
            res['ya_cerrada'] == true
                ? 'La congelación ya estaba cerrada.'
                : 'Congelación cerrada.',
            significado: SignificadoChip.exito);
        // 1.50 (A6b-24): la recarga post-cierre va AISLADA:
        // dentro del mismo try, un fallo al recargar
        // convertía un cierre bueno en «No se pudo cerrar».
        try {
          await _cargar();
        } catch (_) {
          // _cargar ya marca su propio error; el cierre
          // sigue siendo bueno.
        }
        // 1.39 (Argón M2-05): el cierre mueve el
        // pagado_hasta EN EL SERVIDOR; sin avisar fuera, la
        // insignia de la ficha seguía pintando el
        // vencimiento viejo hasta salir y volver. Se
        // notifica a la ficha y se dispara el pull para
        // que espejo e insignia converjan ya.
        widget.alCambiar?.call();
        unawaited(SyncEngine.instance
            .pull()
            .then((_) {}, onError: (_) {}));
      } else {
        // SL-2 G03-11: antes esta rama pintaba res['error']
        // crudo en el snack; ahora pasa por la rama amable,
        // como el catch de abajo.
        _snack(mensajeCierreCongelacionFallido(res['error']),
            significado: SignificadoChip.error);
      }
    } catch (e) {
      _snack('No se pudo cerrar: ${mensajeErrorAmable(e)}',
          significado: SignificadoChip.error);
    } finally {
      if (mounted) setState(() => _actuando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // 1.36 H-B2 (136-534): la aparición/cambio de la tarjeta
    // de congelación se anima en altura y fundido (antes la
    // tarjeta saltaba de golpe al resolver la verificación).
    final contenido = _contenido(context);
    return AnimatedSize(
      duration: AppMovimiento.resuelta(context, AppMovimiento.media),
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: AppMovimiento.resuelta(context, AppMovimiento.media),
        child: KeyedSubtree(
          key: ValueKey(_cargandoCongelacion
              ? 'cargando'
              : 'p${_pendiente?.id}-a${_aprobada?.id}-v${_vigenteStaff?['id']}'),
          child: contenido,
        ),
      ),
    );
  }

  Widget _contenido(BuildContext context) {
    final hoy = ahoraHabana();
    // 1.39 (Argón M2-05): fallo de lectura ≠ «sin
    // congelación»: error con reintento, nunca el vacío.
    if (_errorCarga && !_cargandoCongelacion) {
      return Tarjeta(
        child: EstadoError(
          titulo: 'No se pudo verificar la congelación',
          detalle: 'Revisa la conexión y vuelve a intentarlo.',
          onReintentar: _cargar,
        ),
      );
    }
    if (_cargandoCongelacion &&
        _pendiente == null &&
        _aprobada == null &&
        _vigenteStaff == null) {
      // 136-196: estado pintado desde el primer frame.
      return const Tarjeta(
        child: FilaVerificandoFicha(texto: 'Congelación: verificando…'),
      );
    }
    // Vista del dueño (espejo completo).
    if (AuthService().isOwner) {
      if (_pendiente == null &&
          _aprobada == null &&
          _materializada == null) {
        return const SizedBox.shrink();
      }
      // 1.36 FICHA (136-227): la primitiva Tarjeta de la
      // casa (antes Card crudo con Padding 12 y literales).
      return Tarjeta(
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_pendiente != null) ...[
                // 136-531: un solo glifo (el icono de la
                // cabecera); fuera el ❄️ del texto.
                _cabeceraCongelacion(
                    'Solicitud de congelación pendiente'),
                const SizedBox(height: AppEspacio.xs),
                Text(
                  '${_fmtF(_pendiente!.desde)} → '
                  '${_fmtF(_pendiente!.hasta)} · '
                  '${etiquetaCategoriaCongelacion(_pendiente!.motivoCategoria)}',
                ),
                const SizedBox(height: AppEspacio.sm),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton(
                    onPressed: () => Navigator.push(
                      context,
                      // 1.36 FICHA (136-222): ruta de la
                      // casa (token de 220 ms).
                      RutaIron(
                        builder: (_) => const CongelacionesScreen(),
                      ),
                    ).then((_) => _cargar()),
                    child: const Text('Resolver'),
                  ),
                ),
              ],
              if (_aprobada != null) ...[
                if (_pendiente != null) const Divider(),
                _cabeceraCongelacion('Congelación aprobada · '
                    '${_aprobada!.etiquetaEstado(hoy)}'),
                const SizedBox(height: AppEspacio.xs),
                // F3B-47: la fecha de fin de la tarjeta de
                // estado va EN GRANDE (es el dato que decide).
                Text(
                  'Termina el ${_fmtF(_aprobada!.finEfectivo)}',
                  style: AppTexto.titulo,
                ),
                const SizedBox(height: AppEspacio.xs),
                Text(
                  '${_fmtF(_aprobada!.inicioEfectivo ?? _aprobada!.desde)}'
                  ' → ${_fmtF(_aprobada!.finEfectivo)}'
                  // 1.39 (Argón M2-05): _aprobada NUNCA es
                  // materializada (el selector las excluye):
                  // sus días aún no están aplicados y se
                  // extienden al terminar — sin promesas
                  // cruzadas.
                  ' · su vigencia se extiende al terminar',
                ),
                const SizedBox(height: AppEspacio.sm),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.tonal(
                    // 1.37 (HOME-D2): tonal de verdad.
                    style: AppTema.estiloBotonTonal(context),
                    onPressed: _actuando
                        ? null
                        : () => _cerrar(_aprobada!.id,
                            inicio: _aprobada!.inicioEfectivo ??
                                _aprobada!.desde,
                            diasYaAplicados: 0),
                    // 136-533: mientras actúa, el botón
                    // enseña el progreso.
                    child: _actuando
                        ? const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2),
                              ),
                              SizedBox(width: AppEspacio.sm),
                              Text('Cerrando…'),
                            ],
                          )
                        : const Text('Cerrar ahora'),
                  ),
                ),
              ],
              // 1.39 (Argón M2-05): la pausa materializada
              // se enseña SOLO como información cuando no
              // hay otra accionable: sus días YA están en
              // el pagado_hasta — sin botón de cierre y sin
              // promesa de devolución.
              if (_aprobada == null && _materializada != null) ...[
                if (_pendiente != null) const Divider(),
                _cabeceraCongelacion('Congelación terminada · '
                    'días aplicados'),
                const SizedBox(height: AppEspacio.xs),
                Text(
                  '${_fmtF(_materializada!.inicioEfectivo ?? _materializada!.desde)}'
                  ' → ${_fmtF(_materializada!.finEfectivo)}'
                  ' · +${_materializada!.diasMaterializados} días '
                  'ya aplicados a su vigencia',
                ),
              ],
            ],
          ),
      );
    }
    // Vista del staff (solo la ventana, sin motivo).
    final v = _vigenteStaff;
    if (v == null) return const SizedBox.shrink();
    final inicio = _f(v['inicio_efectivo']) ?? _f(v['desde']);
    final fin = _f(v['hasta_efectivo']) ?? _f(v['hasta']);
    final mat = (v['dias_materializados'] as num?)?.toInt();
    // 136-227: también la vista del staff va en Tarjeta.
    return Tarjeta(
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _cabeceraCongelacion('Congelación aprobada'),
            const SizedBox(height: AppEspacio.xs),
            Text(
              '${_fmtF(inicio)} → ${_fmtF(fin)}'
              // (1.39 G-A-14) con mat == 0 no se imprime
              // «+0 días ya aplicados»: sin días aplicados
              // manda el texto de extensión, como decide la
              // vista del dueño por su flag materializada.
              '${mat != null && mat > 0 ? ' · +$mat días ya aplicados' : ' · su vigencia se extiende al terminar'}',
            ),
            // 1.39 (Argón M2-05): si la RPC devuelve una
            // pausa ya materializada (días aplicados), no
            // hay nada que cerrar: sin botón, como en la
            // vista del dueño.
            if (mat == null) ...[
              const SizedBox(height: AppEspacio.sm),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.tonal(
                  // 1.37 (HOME-D2): tonal de verdad.
                  style: AppTema.estiloBotonTonal(context),
                  onPressed: _actuando
                      ? null
                      : () => _cerrar('${v['id']}',
                          inicio: inicio, diasYaAplicados: 0),
                  // 136-533: progreso mientras actúa.
                  child: _actuando
                      ? const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2),
                            ),
                            SizedBox(width: AppEspacio.sm),
                            Text('Cerrando…'),
                          ],
                        )
                      : const Text('Cerrar ahora'),
                ),
              ),
            ],
          ],
      ),
    );
  }
}
