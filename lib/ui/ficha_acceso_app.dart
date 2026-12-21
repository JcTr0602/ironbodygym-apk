// lib/ui/ficha_acceso_app.dart
// 1.28 (M4, ítem fijo «ficha perezosa» + A8): las dos secciones
// de la ficha que dependen de la RED viven aquí como widgets
// con estado PROPIO. Antes el Plus residual y el caché de
// accesos se consultaban desde _FichaScreenState y cada
// respuesta hacía setState de la PANTALLA ENTERA: la lista
// completa se reconstruía por un dato de una fila (una de las
// causas del lag de scroll de la ficha). Ahora cada sección
// carga, falla y se repinta sola; la ficha ni se entera.
//
// A8 (la sección «Acceso App» dice la verdad):
// - Mientras el caché de accesos carga, la sección dice
//   «Verificando acceso…»: antes pintaba «aún no tiene
//   acceso» con el botón de generar, y tocarlo REGENERABA el
//   PIN de un cliente que SÍ tenía acceso (invalidando el
//   suyo) porque la rama «sin acceso» era también la rama
//   «aún no sé».
// - TODA generación sobre un acceso EXISTENTE (activo,
//   bloqueado, revocado o inactivo) pasa por la confirmación
//   con las consecuencias; solo la primera generación
//   VERIFICADA (caché cargado y sin registro) va directa.
// - El entrenador con permiso de generar no puede verificar
//   (el listado es solo del dueño): su botón pide
//   confirmación avisando de que no se pudo verificar, y tras
//   generar, la sección enseña el acceso recién creado en vez
//   de seguir diciendo «sin acceso».
// - El PIN se comparte al teléfono EFECTIVO del cliente
//   (móvil primero, forma wa.me): antes iba al campo
//   `telefono` crudo, que en clientes migrados puede traer el
//   carnet — el PIN viajaba al destino equivocado cuando el
//   anterior ya había quedado invalidado (R3M4-H7).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../acceso_app_cache.dart';
import '../auth.dart';
import '../invitados.dart';
import '../negocio.dart' show fmtFecha, tiempoRelativo;
import '../plus_residual.dart';
import '../tiempo.dart';
import 'actividad_cliente.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'ficha_secciones.dart';
import 'modal_pin_acceso.dart';
import 'panel_comunidad.dart';
import 'vista_previa_cliente.dart';
import '../errores_sync.dart';
import '../app_log.dart';
import 'acciones_acceso.dart' show mensajeOmitidoGeneracion;

/// Fila «Plus» de la tarjeta Membresía: consulta SOLA el Plus
/// residual (todo el staff autenticado, como manda la guarda
/// es_staff() de la RPC desde IMP-14) y se repinta sola al
/// llegar.
class FilaPlusResidualFicha extends StatefulWidget {
  final int clienteId;
  const FilaPlusResidualFicha({super.key, required this.clienteId});

  @override
  State<FilaPlusResidualFicha> createState() =>
      _FilaPlusResidualFichaState();
}

class _FilaPlusResidualFichaState extends State<FilaPlusResidualFicha> {
  ({bool activo, String? hasta})? _plus;
  bool _sinVerificar = false;
  bool _listo = false;

  // 1.50 (A6b-20): generación de la consulta — la respuesta
  // del cliente anterior no pinta sobre el nuevo.
  int _consultaGen = 0;

  @override
  void initState() {
    super.initState();
    _consultar();
  }

  // 1.50 (A6b-20): si el padre reutiliza el hueco para otro
  // cliente, el Plus del anterior no se queda visible en la
  // ficha equivocada: reset y reconsulta.
  @override
  void didUpdateWidget(FilaPlusResidualFicha oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.clienteId != widget.clienteId) {
      _consultaGen++;
      _plus = null;
      _sinVerificar = false;
      _listo = false;
      _consultar();
    }
  }

  Future<void> _consultar() async {
    final gen = ++_consultaGen;
    final idConsulta = widget.clienteId;
    bool vigente() =>
        mounted && gen == _consultaGen && widget.clienteId == idConsulta;
    // plu06_ H5a: la consulta ya no es solo del dueño —
    // la RPC responde el residual real a todo el staff
    // (es_staff()) y el entrenador debe poder devolverlo.
    // Sin sesión no hay llamador posible: se queda lista
    // y sin fila, como antes para el no-dueño.
    if (AuthService().session == null) {
      if (mounted) setState(() => _listo = true);
      return;
    }
    try {
      final res = await Supabase.instance.client
          .rpc(
            'cliente_plus_residual_staff',
            params: {'p_cliente_id': widget.clienteId},
          )
          // 1.32: 12 s, la norma de lectura de Gestión
          // (antes 8 s, fuera de norma según el barrido).
          .timeout(const Duration(seconds: 12));
      if (!vigente()) return;
      // Cola menor del estudio (R1M4-B7): una RPC que devuelve
      // null SIN lanzar no es «sin Plus»: es «no se pudo
      // verificar». plusResidualDe(null) cerraba en inactivo
      // silencioso y la fila desaparecía como si no hubiera
      // Plus que comprobar.
      if (res == null) {
        setState(() {
          _sinVerificar = true;
          _listo = true;
        });
        return;
      }
      setState(() {
        _plus = plusResidualDe(res);
        _listo = true;
      });
    } catch (_) {
      // 1.25 T117 (F1-41): sin red o sin la RPC, la fila dice
      // «Sin verificar en esta visita» — no verificar no es
      // lo mismo que no tener Plus.
      if (vigente()) {
        setState(() {
          _sinVerificar = true;
          _listo = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // 1.36 H-B1 (136-528): la altura de la fila se anima
    // al aterrizar el resultado (la fila nace, cambia o
    // desaparece sin salto seco de la tarjeta).
    return AnimatedSize(
      duration: AppMovimiento.corta,
      curve: AppMovimiento.curva,
      alignment: Alignment.topCenter,
      child: _fila(context),
    );
  }

  Widget _fila(BuildContext context) {
    // 1.36 FICHA (136-196): mientras la RPC del residual
    // resuelve (hasta 12 s), la fila pinta su estado en
    // el hueco que ocupará — la tarjeta Membresía ya no
    // crece de golpe cuando el Plus aterriza.
    if (!_listo) {
      return const FilaInfoFicha(
          icono: Icons.star_rounded,
          etiqueta: 'Plus',
          // 136-528: el placeholder nombra QUÉ se verifica.
          valor: 'Verificando Plus…');
    }
    final p = _plus;
    final texto = p == null
        ? null
        : textoPlusResidual(
            activo: p.activo, hasta: p.hasta, hoyIso: hoyHabanaIso());
    if (texto != null) {
      return FilaInfoFicha(
          icono: Icons.star_rounded, etiqueta: 'Plus', valor: texto);
    }
    if (_sinVerificar && AuthService().isOwner) {
      return const FilaInfoFicha(
          icono: Icons.star_rounded,
          etiqueta: 'Plus',
          valor: 'Sin verificar en esta visita');
    }
    return const SizedBox.shrink();
  }
}

/// Sección «Acceso App» de la ficha, con su carga y sus
/// acciones locales (generar/regenerar/revocar PIN).
class SeccionAccesoAppFicha extends StatefulWidget {
  final int clienteId;
  final String nombreCliente;

  /// Teléfono efectivo en forma wa.me ('53' + 8 dígitos) para
  /// compartir el PIN; '' si el cliente no tiene válido.
  final String telefonoEfectivoWa;

  const SeccionAccesoAppFicha({
    super.key,
    required this.clienteId,
    required this.nombreCliente,
    required this.telefonoEfectivoWa,
  });

  @override
  State<SeccionAccesoAppFicha> createState() =>
      _SeccionAccesoAppFichaState();
}

class _SeccionAccesoAppFichaState extends State<SeccionAccesoAppFicha> {
  bool _sinConexion = false;
  bool _verificando = false;
  bool _generandoPin = false;
  // 1.50 A6b-26: la última generación/revocación venció
  // por timeout — su resultado es INCIERTO (puede haberse
  // aplicado): no se anuncia fracaso ni se reintenta solo;
  // se verifica el estado y el reintento es manual.
  bool _sinConfirmar = false;

  /// 1.29 (D-B1-09 FIJO): bandera de vuelo de la revocación
  /// (diálogo + RPC). «Regenerar PIN» y «Revocar» no la
  /// tenían: un doble toque abría dos diálogos de
  /// confirmación y la revocación podía dispararse dos
  /// veces, mientras las demás ramas sí respetaban la suya.
  bool _revocando = false;

  /// El último PIN se generó desde ESTA sección sin poder
  /// recargar el listado (entrenador): el acceso existe
  /// aunque el caché no lo enseñe.
  bool _recienGenerado = false;

  /// 1.35 (campo nº 14 de Clientes): el cliente nació de
  /// una conversión de invitado cuya confirmación — la que
  /// crea su acceso — aún no ha llegado al servidor. Su
  /// ficha lo dice («pendiente de sincronizar») en vez de
  /// ofrecer un PIN que competiría con el traslado.
  bool _conversionPendiente = false;

  /// 1.50 (A6b-25): la lectura de la conversión FALLÓ —
  /// «no verificado»: el PIN queda bloqueado hasta reintentar
  /// (fail-closed), no ofrecido como si no hubiera conversión.
  bool _conversionNoVerificada = false;

  /// 20×20 T4 · S03-140: la lectura de la conversión está
  /// EN VUELO (nace en true y solo baja cuando la lectura
  /// asienta, bien o mal). Sin este estado, la ventana
  /// inicial pintaba la rama «sin acceso» — y ofrecía
  /// «Generar PIN» — antes de saber si el cliente viene
  /// de una conversión: PIN sobre información sin verificar.
  bool _conversionEnVerificacion = true;

  @override
  void initState() {
    super.initState();
    _alMontar();
  }

  void _alMontar() {
    // Solo el dueño puede cargar el listado (RPC solo-dueño);
    // el entrenador con permiso ve la rama «sin verificar».
    // 1.36 H-B1 (136-529): se refresca AL ENTRAR aunque el
    // caché ya esté cargado (antes, con el caché caliente,
    // la sección enseñaba la foto vieja sin re-verificar);
    // el «verificando» visible solo sale si aún no hay
    // caché que pintar.
    if (AuthService().isOwner) {
      _verificando = !AccesoAppCache.instance.cargado;
      unawaited(_cargarCache());
    }
    unawaited(_cargarConversionPendiente());
  }

  // 1.50 (A6b-20): si el padre reutiliza el hueco para otro
  // cliente, el acceso/PIN/conversión del anterior no se
  // quedan en la ficha equivocada: reset entero y recarga.
  @override
  void didUpdateWidget(SeccionAccesoAppFicha oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.clienteId != widget.clienteId) {
      _sinConexion = false;
      _verificando = false;
      _generandoPin = false;
      _revocando = false;
      _recienGenerado = false;
      _conversionPendiente = false;
      _conversionNoVerificada = false;
      // 20×20 T4 · S03-141: el reset olvidaba
      // _sinConfirmar — el aviso «puede haberse aplicado»
      // del cliente ANTERIOR se filtraba a la ficha nueva.
      // Y la conversión del nuevo cliente nace sin
      // verificar (S03-140), como al montar.
      _sinConfirmar = false;
      _conversionEnVerificacion = true;
      _alMontar();
    }
  }

  Future<void> _cargarConversionPendiente() async {
    // 1.50 (A6b-20): el cliente se captura al arrancar — la
    // respuesta de una ficha anterior no marca a la nueva.
    final idCarga = widget.clienteId;
    try {
      final ids =
          await InvitadosService().clientesConConversionPendiente();
      if (mounted && widget.clienteId == idCarga) {
        setState(() {
          // 1.50 (A6b-25): lectura buena = verificado, haya
          // o no conversión.
          _conversionNoVerificada = false;
          _conversionPendiente = ids.contains(idCarga);
          // 20×20 T4 · S03-140: la lectura asentó.
          _conversionEnVerificacion = false;
        });
      }
    } catch (e) {
      // 1.50 (A6b-25): fail-closed — el fallo NO es «sin
      // conversión»: queda registrado y el PIN se bloquea
      // (ver la rama de build), como _cargarCache ya hacía
      // con su lectura.
      AppLog.error('ficha acceso conversión pendiente', '$e');
      if (mounted && widget.clienteId == idCarga) {
        setState(() {
          _conversionNoVerificada = true;
          // 20×20 T4 · S03-142: un reintento fallido no
          // deja un _conversionPendiente previo vivo: la
          // rama que manda es la de no-verificada (y su
          // clave en CruceEstados ya existe).
          _conversionPendiente = false;
          _conversionEnVerificacion = false;
        });
      }
    }
  }

  Future<void> _cargarCache() async {
    // (Yunque R2-X1) red de seguridad: «Verificando
    // acceso…» baja SIEMPRE. AccesoAppCache.cargar ya
    // devuelve false sin lanzar en sus caminos conocidos;
    // si algo lanzara, el «verificando» quedaba eterno
    // (la clase de la ficha 2026-11-02) — y un fallo de
    // lectura NO es «sin acceso»: se lee como no
    // verificado, con su reintento visible.
    bool ok;
    try {
      ok = await AccesoAppCache.instance.cargar();
    } catch (e) {
      // El error NO se traga: queda en bitácora.
      AppLog.error('ui', 'carga_fallo', d: '$e');
      ok = false;
    }
    if (!mounted) return;
    setState(() {
      _verificando = false;
      _sinConexion = !ok && !AccesoAppCache.instance.cargado;
    });
  }

  Future<void> _reintentarCargaAcceso() async {
    if (_verificando) return;
    setState(() => _verificando = true);
    await _cargarCache();
  }

  @override
  Widget build(BuildContext context) {
    final cache = AccesoAppCache.instance;
    final acceso = cache.obtener(widget.clienteId);

    Widget contenido;
    if (acceso == null && _verificando) {
      // A8: estado «verificando» explícito — jamás la rama
      // «sin acceso» mientras no se sabe.
      contenido = const FilaVerificandoFicha(
        texto: 'Verificando acceso…',
        expandido: false,
        estilo: AppTexto.secundario,
      );
    } else if (acceso == null && _sinConexion && !cache.cargado) {
      // 1.36 H-B1 (136-525): la rama sin conexión es el
      // AvisoEstado de error de la casa, con su reintento
      // dentro (antes texto pelado + botón suelto).
      contenido = AvisoEstado(
        tipo: TipoAviso.error,
        texto: 'Sin conexión para verificar el acceso.',
        icono: Icons.wifi_off_rounded,
        acciones: [
          OutlinedButton.icon(
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('Reintentar'),
            onPressed: _reintentarCargaAcceso,
          ),
        ],
      );
    } else if (acceso == null && _conversionPendiente) {
      // 1.35 (campo nº 14 de Clientes): la conversión creó
      // al cliente en este teléfono y su acceso se crea al
      // confirmarse en el servidor. Sin botón de PIN: el
      // traslado de la conversión lo trae.
      contenido = const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ChipEstado.semantico(
            texto: 'Pendiente de sincronizar',
            significado: SignificadoChip.info,
            icono: Icons.sync_rounded,
          ),
          SizedBox(height: AppEspacio.sm),
          Text(
              'Acceso a la app: pendiente de sincronizar. '
              'Viene de una conversión de invitado: su acceso '
              'se crea cuando la conversión se confirme en '
              'el servidor.',
              style: AppTexto.secundario),
        ],
      );
    } else if (acceso == null && _conversionNoVerificada) {
      // 1.50 (A6b-25): conversión NO verificada (la lectura
      // local falló): sin botón de PIN — generarlo aquí es
      // justo el caso a bloquear — y con reintento.
      contenido = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
              'No se pudo verificar si este cliente viene de '
              'una conversión de invitado. Por seguridad no se '
              'ofrece generar el PIN hasta comprobarlo.',
              style: AppTexto.secundario),
          const SizedBox(height: AppEspacio.sm),
          OutlinedButton.icon(
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('Reintentar'),
            // 20×20 T4 · S03-147: el reintento de la
            // conversión lleva su guarda en vuelo — antes
            // cada toque lanzaba otra lectura concurrente.
            onPressed: _conversionEnVerificacion
                ? null
                : () {
                    setState(() => _conversionEnVerificacion = true);
                    unawaited(_cargarConversionPendiente());
                  },
          ),
        ],
      );
    } else if (acceso == null && _recienGenerado) {
      contenido = const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ChipEstado.semantico(
            texto: 'Activo',
            significado: SignificadoChip.exito,
            icono: Icons.check_circle_rounded,
          ),
          SizedBox(height: AppEspacio.sm),
          Text('PIN recién generado desde esta ficha.',
              style: AppTexto.secundario),
        ],
      );
    } else if (acceso == null && _conversionEnVerificacion) {
      // 20×20 T4 · S03-140: la conversión aún se está
      // comprobando — la sección se pinta «verificando»,
      // jamás la rama «sin acceso» con su botón de PIN
      // sobre información sin verificar.
      contenido = const FilaVerificandoFicha(
        texto: 'Verificando acceso…',
        expandido: false,
        estilo: AppTexto.secundario,
      );
    } else if (acceso == null) {
      // Sin acceso VERIFICADO (dueño con el caché cargado) o
      // sin posibilidad de verificar (entrenador): el segundo
      // caso pide confirmación antes de generar (ver
      // _generarPinSinAcceso).
      final verificado = cache.cargado;
      contenido = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
              verificado
                  ? 'Este cliente aún no tiene acceso a la app.'
                  : 'No se pudo verificar si ya tiene acceso '
                      '(el listado solo lo ve el dueño).',
              style: AppTexto.secundario),
          const SizedBox(height: AppEspacio.sm),
          FilledButton.icon(
            // 20×20 T4 · S03-147: en vuelo se VE — spinner
            // y etiqueta de la acción, no un botón mudo
            // deshabilitado.
            icon: _generandoPin
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.key_rounded, size: 18),
            label: Text(
                _generandoPin ? 'Generando…' : 'Generar PIN para App'),
            // 20×20 T4 · S03-151: la guarda mira las DOS
            // operaciones en vuelo, como el resto de ramas.
            // 20×20 T4 · S03-140: la vía directa exige la
            // verificación de ESTA sesión — con la foto
            // solo persistida se va por la confirmación,
            // como cuando no se pudo verificar.
            onPressed: (_generandoPin || _revocando)
                ? null
                : () => _generarPinSinAcceso(
                    verificado: verificado && !cache.esPersistido),
          ),
        ],
      );
    } else if (acceso.estado == 'revocado' ||
        acceso.estado == 'inactivo') {
      contenido = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ChipEstado.semantico(
            texto: acceso.estado == 'revocado' ? 'Revocado' : 'Inactivo',
            // 1.36 H-B1 (136-526): Revocado es un estado
            // DURO (error); Inactivo se queda neutral.
            significado: acceso.estado == 'revocado'
                ? SignificadoChip.error
                : SignificadoChip.neutral,
            icono: Icons.block_rounded,
          ),
          const SizedBox(height: AppEspacio.sm),
          // R5-M2-2: reactivar un revocado/inactivo es solo
          // del dueño: el botón ni se pinta para el resto
          // (la guarda del método manda igualmente).
          if (AuthService().isOwner)
            FilledButton.icon(
              // 1.48 (F2A-06): emitir un PIN nuevo se llama,
              // se icona y se confirma IGUAL en todas las
              // ramas: «<verbo del estado> con PIN nuevo»,
              // icono de llave y el mismo diálogo
              // «Generar PIN nuevo» (020-01, 020-02).
              // 20×20 T4 · S03-147: en vuelo, spinner y
              // «Generando…» en vez de botón mudo.
              icon: _generandoPin
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.key_rounded, size: 18),
              label: Text(
                  _generandoPin ? 'Generando…' : 'Reactivar con PIN nuevo'),
              onPressed:
                  _generandoPin ? null : _confirmarYGenerar,
            ),
        ],
      );
    } else if (acceso.estaBloqueado) {
      // Bloqueado por intentos fallidos.
      contenido = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const ChipEstado.semantico(
            texto: 'Bloqueado',
            significado: SignificadoChip.alerta,
            icono: Icons.lock_rounded,
          ),
          const SizedBox(height: AppEspacio.sm),
          Text(
              'Intentos fallidos: ${acceso.intentosFallidos}',
              style: AppTexto.secundario),
          const SizedBox(height: AppEspacio.sm),
          // R5-M2-2: desbloquear un acceso bloqueado TAMPOCO
          // es «generar un PIN» para un entrenador: solo el
          // dueño (misma guarda que _confirmarYGenerar).
          if (AuthService().isOwner)
            FilledButton.icon(
              // 1.48 (F2A-06): misma emisión de PIN que en
              // la rama revocado/inactivo — «Desbloquear con
              // PIN nuevo», icono de llave, mismo diálogo
              // (020-01, 020-02). El «Desbloquear» a secas
              // de la pantalla de detalle conserva el PIN:
              // son operaciones distintas y ya no comparten
              // nombre.
              // 20×20 T4 · S03-147: en vuelo, spinner y
              // «Generando…» en vez de botón mudo.
              icon: _generandoPin
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.key_rounded, size: 18),
              label: Text(
                  _generandoPin ? 'Generando…' : 'Desbloquear con PIN nuevo'),
              onPressed:
                  _generandoPin ? null : _confirmarYGenerar,
            ),
        ],
      );
    } else {
      // Activo.
      final ultimo = acceso.ultimoAccesoEn == null
          ? 'Nunca ha entrado'
          : 'Último acceso: ${fmtFecha(acceso.ultimoAccesoEn!.toIso8601String())}';
      contenido = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const ChipEstado.semantico(
            texto: 'Activo',
            significado: SignificadoChip.exito,
            icono: Icons.check_circle_rounded,
          ),
          const SizedBox(height: AppEspacio.sm),
          Text(ultimo, style: AppTexto.secundario),
          const SizedBox(height: AppEspacio.sm),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  // 20×20 T4 · S03-147: en vuelo, spinner y
                  // etiqueta de la acción en curso.
                  icon: _generandoPin
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child:
                              CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded, size: 18),
                  label: Text(
                      _generandoPin ? 'Regenerando…' : 'Regenerar PIN'),
                  // 1.29 (D-B1-09): deshabilitado con cualquier
                  // operación en vuelo, como las demás ramas.
                  onPressed: (_generandoPin || _revocando)
                      ? null
                      : () => _confirmarRegenerar(),
                ),
              ),
              // R5-M2-2: «Revocar» solo se pinta al dueño.
              if (AuthService().isOwner) ...[
                const SizedBox(width: AppEspacio.sm),
                Expanded(
                  child: OutlinedButton.icon(
                    // 1.36 H-C1 (136-527): mientras genera
                    // o revoca, el botón deshabilitado se
                    // APAGA (icono y texto en secundario);
                    // el rojo fijo se leía como activo.
                    // 20×20 T4 · S03-147: si la operación en
                    // vuelo es la PROPIA revocación, el botón
                    // lo dice (spinner + «Revocando…»).
                    icon: _revocando
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: AppColores.textoSecundario(context)),
                          )
                        : Icon(Icons.block_rounded,
                            size: 18,
                            color: (_generandoPin || _revocando)
                                ? AppColores.textoSecundario(context)
                                : AppColores.error),
                    label: Text(_revocando ? 'Revocando…' : 'Revocar',
                        style: TextStyle(
                            color: (_generandoPin || _revocando)
                                ? AppColores.textoSecundario(context)
                                : AppColores.error)),
                    onPressed: (_generandoPin || _revocando)
                        ? null
                        : () => _confirmarRevocar(acceso),
                  ),
                ),
              ],
            ],
          ),
        ],
      );
    }

    // Etapa 4 · F3: «Vista previa» va DENTRO de la tarjeta, al
    // final y FUERA de las ramas de estado (el RPC no requiere
    // PIN activo).
    return Column(
      children: [
        Tarjeta(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Acceso App', style: AppTexto.titulo),
              // A14: sello honesto cuando lo pintado es la
              // última lista verificada persistida, no una
              // lectura de esta sesión.
              if (cache.esPersistido && cache.verificadoEn != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    // 1.36 H-B1 (136-524): el sello dice
                    // lo que ES — una verificación
                    // GUARDADA — sin afirmar el estado de
                    // la conexión, que esta sección no
                    // mide.
                    'Verificación guardada: '
                    '${tiempoRelativo(cache.verificadoEn!.toIso8601String())}'
                    ' · datos de otra sesión',
                    style: AppTexto.secundario,
                  ),
                ),
              const SizedBox(height: AppEspacio.sm),
              // 1.50 A6b-26: estado incierto visible tras
              // un timeout (la verificación ya recargó el
              // estado; la marca queda hasta un éxito real).
              // 20×20 T4 · S03-146: el aviso crítico ya no
              // va en metadato BAJO el contenido y los
              // botones — ese aviso decide reintentos sobre
              // la cuenta del cliente: va protagonista,
              // antes del estado, como AvisoEstado.
              if (_sinConfirmar) ...[
                const AvisoEstado(
                  tipo: TipoAviso.aviso,
                  texto: 'Última acción sin confirmar: puede '
                      'haberse aplicado. El estado de abajo es '
                      'el verificado; reintentar es manual.',
                ),
                const SizedBox(height: AppEspacio.sm),
              ],
              // 1.36 H-B1 (136-323): las ramas del
              // contenido (verificando → sin conexión →
              // estados del acceso) cruzan con la
              // transición de la casa.
              CruceEstados(
                estado: acceso == null
                    ? (_verificando
                        ? 'verificando'
                        : _sinConexion && !cache.cargado
                            ? 'sin-conexion'
                            : _conversionPendiente
                                ? 'conversion'
                                : _conversionNoVerificada
                                    ? 'conversion-no-verificada'
                                    : _recienGenerado
                                        ? 'recien'
                                        : _conversionEnVerificacion
                                            ? 'conversion-verificando'
                                            : 'sin-acceso')
                    : acceso.estado,
                child: contenido,
              ),
              const SizedBox(height: AppEspacio.md),
              // 1.39 (Argón M2-16c): el pie es SOLO del
              // dueño (los tres botones del Wrap lo son):
              // para el entrenador con canGeneratePin, el
              // Divider y su aire quedaban como espacio
              // muerto sobre un Wrap vacío.
              if (AuthService().isOwner) ...[
                const Divider(height: 1),
                const SizedBox(height: AppEspacio.xs),
              ],
              // SL-2 G03-3: las tres salidas secundarias
              // (Vista previa · Comunidad · Actividad) ya NO
              // son botones a ancho completo que empujan lo
              // importante: fila compacta de texto, al final
              // de la tarjeta. Sus destinos no cambian:
              // FB-20 (Comunidad, solo dueño) y FICHA-08
              // (actividad en la app, solo dueño).
              Wrap(
                spacing: AppEspacio.xs,
                runSpacing: 0,
                children: [
                  // 1.36 H-C1 (136-499): «Vista previa App»
                  // también es solo del dueño, como sus
                  // dos hermanas de la fila (la pantalla
                  // deniega al no dueño: la fila no lo
                  // ofrece).
                  if (AuthService().isOwner)
                    TextButton.icon(
                      icon: const Icon(Icons.preview_rounded, size: 18),
                      label: const Text('Vista previa App'),
                      onPressed: _abrirVistaPrevia,
                    ),
                  if (AuthService().isOwner)
                    TextButton.icon(
                      icon: const Icon(Icons.groups_rounded, size: 18),
                      label: const Text('Ver en Comunidad'),
                      onPressed: _verEnComunidad,
                    ),
                  if (AuthService().isOwner)
                    TextButton.icon(
                      icon: const Icon(
                          Icons.phone_android_rounded, size: 18),
                      label: const Text('Ver su actividad en la app'),
                      onPressed: _verActividadApp,
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: AppEspacio.md),
      ],
    );
  }

  /// A8: la primera generación SOLO va directa cuando está
  /// verificado que no hay registro. Sin verificación posible
  /// (entrenador), la confirmación avisa de que un PIN
  /// anterior, si lo hubiera, dejaría de funcionar.
  /// 1.49 (A6b-10): el protocolo bandera→diálogo→bandera
  /// de la generación de PIN, UNA sola vez (antes copiado
  /// en _generarPinSinAcceso, _confirmarYGenerar y
  /// _confirmarRegenerar, con sus textos como única
  /// diferencia real). La bandera se levanta ANTES del
  /// diálogo (patrón D-B1-09: un doble toque no apila dos
  /// confirmaciones); sin confirmación la baja este
  /// finally; con ella, la baja el finally de
  /// _generarPinCuerpo al terminar la RPC.
  Future<void> _confirmarYGenerarPin({
    required String titulo,
    required String mensaje,
    required String textoAccion,
  }) async {
    if (_generandoPin || _revocando) return;
    setState(() => _generandoPin = true);
    var confirmado = false;
    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(titulo),
          content: Text(mensaje),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancelar')),
            FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(textoAccion)),
          ],
        ),
      );
      confirmado = ok == true;
    } finally {
      if (!confirmado && mounted) {
        setState(() => _generandoPin = false);
      }
    }
    if (confirmado && mounted) {
      await _generarPinCuerpo();
    }
  }

  /// A8: la primera generación SOLO va directa cuando está
  /// verificado que no hay registro. Sin verificación posible
  /// (entrenador), la confirmación avisa de que un PIN
  /// anterior, si lo hubiera, dejaría de funcionar.
  Future<void> _generarPinSinAcceso({required bool verificado}) async {
    if (!verificado) {
      await _confirmarYGenerarPin(
        titulo: 'Generar PIN',
        mensaje: 'No se pudo verificar si este cliente ya tenía '
            'acceso. Si ya tenía un PIN, dejará de funcionar '
            'y su sesión se cerrará. ¿Continuar?',
        textoAccion: 'Generar PIN',
      );
      return;
    }
    await _generarPin();
  }

  /// A8: regenerar sobre un acceso EXISTENTE no activo
  /// (revocado/inactivo/bloqueado) también confirma: la RPC
  /// es la misma que regenera y sus efectos también.
  Future<void> _confirmarYGenerar() async {
    // Yunque R5-M2-2: REACTIVAR un acceso que el dueño
    // revocó no es «generar un PIN»: deshacer una
    // revocación es solo del dueño (guarda antes del
    // protocolo común, como siempre).
    if (!AuthService().isOwner) return;
    await _confirmarYGenerarPin(
      titulo: 'Generar PIN nuevo',
      mensaje: 'Se invalidará el PIN anterior y se cerrará la '
          'sesión del cliente en su app. ¿Continuar?',
      textoAccion: 'Generar PIN',
    );
  }

  // 1.49 (A6b-10): _confirmarRegenerar ya no recibe el
  // acceso que nunca usaba.
  Future<void> _confirmarRegenerar() async {
    await _confirmarYGenerarPin(
      titulo: 'Regenerar PIN',
      mensaje: 'Se invalidará el PIN anterior y se cerrará la sesión del cliente en su app. ¿Continuar?',
      textoAccion: 'Regenerar',
    );
  }

  Future<void> _confirmarRevocar(AccesoCliente acceso) async {
    // Yunque R5-M2-2: revocar es SOLO del dueño (el permiso
    // de generar PIN no alcanza): guarda en el método, como
    // el patrón de acciones_acceso.dart — no basta con que
    // el botón no se pinte.
    if (!AuthService().isOwner) return;
    // 1.29 (D-B1-09): bandera de vuelo propia cubriendo
    // diálogo + RPC — antes no había ninguna y el doble toque
    // apilaba diálogos y repetía la revocación.
    if (_revocando || _generandoPin) return;
    setState(() => _revocando = true);
    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Revocar acceso'),
          content: Text(
              'Se desactivará el acceso de ${acceso.nombre} a la app y se cerrará su sesión. ¿Continuar?'),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancelar')),
            FilledButton(
                style: FilledButton.styleFrom(
                    backgroundColor: AppColores.error),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Revocar')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
      try {
        await Supabase.instance.client
            .rpc('revocar_acceso_cliente', params: {
              'p_cliente_id': widget.clienteId,
            })
            // 1.24 Bloque 4: timeout de escritura (12 s).
            .timeout(const Duration(seconds: 12));
        // A6: la mutación invalida cualquier carga en vuelo —
        // la recarga posterior lee la foto NUEVA, no se une a
        // un vuelo anterior a la revocación.
        AccesoAppCache.instance.invalidar();
        await AccesoAppCache.instance.cargar();
        if (mounted) {
          // 1.50 A6b-26: éxito real — fuera incertidumbre.
          setState(() => _sinConfirmar = false);
          mostrarSnack(context, 'Acceso revocado',
              significado: SignificadoChip.exito);
        }
      } catch (e) {
        if (mounted) {
          AppLog.error('ficha_acceso_app', 'revocar_fallo', d: '$e');
          // 1.50 A6b-26: timeout = resultado incierto,
          // como en la generación: verificación de solo
          // lectura y nada de fracaso anunciado.
          if (e is TimeoutException) {
            AccesoAppCache.instance.invalidar();
            // 20×20 T4 · S03-150: la recarga ahora SÍ se
            // lee — antes se recargaba y se marcaba «sin
            // confirmar» SIEMPRE, también cuando la foto
            // verificada ya decía que la revocación se
            // aplicó (o que no se aplicó): el aviso
            // incierto empujaba a reintentar a ciegas una
            // revocación que ya constaba hecha.
            final okRecarga =
                await AccesoAppCache.instance.cargar();
            if (!mounted) return;
            final tras =
                AccesoAppCache.instance.obtener(widget.clienteId);
            if (okRecarga &&
                (tras == null ||
                    tras.estado == 'revocado' ||
                    tras.estado == 'inactivo')) {
              // Verificado: la revocación SE aplicó.
              setState(() => _sinConfirmar = false);
              mostrarSnack(context, 'Acceso revocado',
                  significado: SignificadoChip.exito);
            } else if (okRecarga) {
              // Verificado: NO se aplicó (sigue activo) —
              // sin incertidumbre: el reintento es seguro.
              setState(() => _sinConfirmar = false);
              mostrarSnack(context,
                  'La revocación no se aplicó: el acceso '
                  'sigue activo. Puedes reintentarlo.',
                  significado: SignificadoChip.error,
                  duracion: const Duration(seconds: 6));
            } else {
              setState(() => _sinConfirmar = true);
              mostrarSnack(context,
                  'Sin confirmar: la revocación tardó '
                  'demasiado y puede haberse aplicado. Se '
                  'intentó verificar el estado: revisa la '
                  'ficha antes de reintentar.',
                  significado: SignificadoChip.alerta,
                  duracion: const Duration(seconds: 8));
            }
            return;
          }
          mostrarSnack(context, 'Error al revocar: ${mensajeErrorAmable(e)}',
              significado: SignificadoChip.error);
        }
      }
    } finally {
      if (mounted) setState(() => _revocando = false);
    }
  }

  /// Genera (o regenera) el PIN vía RPC y muestra el modal.
  /// La guarda anti-doble-toque vive aquí (1.26): un segundo
  /// toque lanzaba dos RPC y el segundo PIN invalidaba al
  /// primero, pudiendo compartirse el inválido.
  Future<void> _generarPin() async {
    // 20×20 T4 · S03-151: la guarda mira también
    // _revocando — solo _generandoPin dejaba una carrera
    // generar-PIN contra una revocación en vuelo.
    if (_generandoPin || _revocando) return;
    setState(() => _generandoPin = true);
    await _generarPinCuerpo();
  }

  /// El cuerpo de la generación, con la bandera YA levantada
  /// (la levantan _generarPin o _confirmarRegenerar, que la
  /// marca antes de su diálogo — 1.29 D-B1-09); su finally
  /// siempre la baja.
  Future<void> _generarPinCuerpo() async {
    try {
      final res = await Supabase.instance.client
          .rpc('generar_acceso_cliente', params: {
            'p_cliente_id': widget.clienteId,
            'p_creado_por': AuthService().username,
          })
          // 1.24 Bloque 4: timeout de escritura (12 s).
          .timeout(const Duration(seconds: 12));
      final data = Map<String, dynamic>.from(res as Map);
      // 1.32 (H-RPC-3/B1-H2): la omisión deliberada del
      // servidor (conversión con vale vivo) trae su
      // explicación en `mensaje`: se enseña como aviso y
      // NO se invalida ni se recarga como si se hubiera
      // generado un PIN.
      final omitido = mensajeOmitidoGeneracion(data);
      if (omitido != null) {
        if (mounted) {
          mostrarSnack(context, omitido,
              significado: SignificadoChip.alerta,
              duracion: const Duration(seconds: 6));
        }
        return;
      }
      final pin = '${data['pin_temporal'] ?? ''}';
      if (pin.isEmpty) throw 'El servidor no devolvió el PIN';
      // A6: invalidar antes de recargar (foto post-mutación).
      AccesoAppCache.instance.invalidar();
      // 20×20 T4 · S03-149: el PIN YA existe en el
      // servidor — si la recarga de la foto falla, el modal
      // sale IGUAL: antes el fallo caía en el catch y se
      // anunciaba «Error al generar PIN» con el PIN válido
      // sin entregar. La recarga fallida se registra y la
      // sección se lee «recién generado» si la foto no lo
      // enseña (ese es justamente su para qué).
      try {
        await AccesoAppCache.instance.cargar();
      } catch (e) {
        AppLog.error('ficha_acceso_app', 'pin_recarga_fallo', d: '$e');
      }
      if (mounted) {
        setState(() {
          _sinConexion = false;
          // 1.50 A6b-26: éxito real — se levanta la
          // incertidumbre de un intento anterior.
          _sinConfirmar = false;
          _recienGenerado =
              AccesoAppCache.instance.obtener(widget.clienteId) == null;
        });
        // A8/R3M4-H7: el PIN va al teléfono EFECTIVO (wa.me),
        // no al campo crudo de la ficha.
        mostrarModalPin(
            context, pin, widget.telefonoEfectivoWa, widget.nombreCliente);
      }
    } catch (e) {
      if (mounted) {
        AppLog.error('ficha_acceso_app', 'generar_pin_fallo', d: '$e');
        // 1.50 A6b-26: el TIMEOUT no es un fracaso — la
        // RPC puede haberse aplicado. No se reintenta en
        // automático ni se anuncia error: se hace UNA
        // verificación de solo lectura del estado y el
        // resultado queda «sin confirmar»; reintentar es
        // una decisión manual y consciente.
        if (e is TimeoutException) {
          AccesoAppCache.instance.invalidar();
          await AccesoAppCache.instance.cargar();
          if (!mounted) return;
          final existe =
              AccesoAppCache.instance.obtener(widget.clienteId) !=
                  null;
          setState(() => _sinConfirmar = true);
          mostrarSnack(context,
              existe
                  ? 'Sin confirmar: la generación tardó '
                      'demasiado, pero el acceso ya consta '
                      'activo en la verificación. Revisa la '
                      'ficha antes de regenerar.'
                  : 'Sin confirmar: la generación tardó '
                      'demasiado y no consta aplicada en la '
                      'verificación. Si lo necesitas, '
                      'reinténtalo tú.',
              significado: SignificadoChip.alerta,
              duracion: const Duration(seconds: 8));
          return;
        }
        mostrarSnack(context, 'Error al generar PIN: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
    } finally {
      if (mounted) setState(() => _generandoPin = false);
    }
  }

  /// Abre la vista previa de la app del cliente (F6).
  void _abrirVistaPrevia() {
    Navigator.of(context).push(
      RutaIron(
        builder: (_) => VistaPreviaClienteScreen(
          clienteId: widget.clienteId,
          nombreCliente: widget.nombreCliente,
        ),
      ),
    );
  }

  /// FB-20: salta al panel de Comunidad con el buscador
  /// filtrado por el nombre de este cliente.
  /// 1.30 (Oleada 10, FICHA-08): abre la actividad en la
  /// app de ESTE cliente (la sección de Auditoría con el
  /// cliente fijo, sin selector).
  void _verActividadApp() {
    Navigator.of(context).push(
      RutaIron(
        builder: (_) => ActividadAppPorClienteScreen(
          clienteId: widget.clienteId,
          nombreCliente: widget.nombreCliente,
        ),
      ),
    );
  }

  void _verEnComunidad() {
    Navigator.of(context).push(
      RutaIron(
        builder: (_) => ComunidadPanelScreen(
          busquedaInicial: widget.nombreCliente,
        ),
      ),
    );
  }
}
