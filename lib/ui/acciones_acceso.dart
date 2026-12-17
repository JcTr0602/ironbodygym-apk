// lib/ui/acciones_acceso.dart
// v1.4.1 (Pieza 2): acciones sobre el acceso de un cliente a la app,
// COMPARTIDAS entre la ficha del acceso (ficha_acceso.dart) y el menú
// ⋮ de la lista de Control de Acceso (control_acceso.dart). Antes las
// acciones solo vivían en la ficha; ahora ambas vías ejecutan el
// mismo código (misma confirmación, misma op encolada — cura
// offline de acceso —, mismo modal del PIN).
//
// Regla de Argón (hallazgo 2.1): quien llama pasa SIEMPRE el
// BuildContext de su pantalla anfitriona, nunca el de la hoja modal
// efímera: la hoja se cierra ANTES de confirmar/ejecutar, y tras cada
// await se comprueba `mounted` antes de abrir diálogos o el modal del
// PIN. Sin esto, la RPC cambiaría el PIN en el servidor pero el modal
// con el PIN nuevo nunca se abriría (contexto desmontado).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../acceso_app_cache.dart';
import '../acceso_offline.dart';
import '../auth.dart';
import '../negocio.dart' show validarTelefono, sanitizarTelefono;
import '../tiempo.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'modal_pin_acceso.dart';

void _snack(BuildContext ctx, String mensaje,
    {SignificadoChip significado = SignificadoChip.neutral,
    String? accion,
    VoidCallback? alAccion}) {
  if (!ctx.mounted) return;
  mostrarSnack(ctx, mensaje,
      significado: significado, accion: accion, alAccion: alAccion);
}

void _snackExito(BuildContext ctx, String mensaje) =>
    _snack(ctx, mensaje, significado: SignificadoChip.exito);

/// 1.32 (H-RPC-3/B1-H2): el mensaje que la generación
/// INDIVIDUAL de acceso debe enseñar cuando el servidor
/// OMITE la generación a propósito (conversión con vale de
/// canje vivo): la explicación del propio servidor
/// (`mensaje`), como aviso — no el error genérico «El
/// servidor no devolvió el PIN», que hacía al dueño
/// reintentar durante horas creyendo que era la conexión.
/// Devuelve null si la respuesta NO es una omisión (trae
/// PIN o es otro desenlace): el llamador sigue su curso.
String? mensajeOmitidoGeneracion(Map<String, dynamic> data) {
  if (data['omitido'] != true) return null;
  final m = '${data['mensaje'] ?? ''}'.trim();
  return m.isEmpty
      ? 'El servidor omitió la generación del PIN para este cliente.'
      : m;
}

/// 1.28 (M4-A5/R2M4-H1): guarda «en curso» del helper
/// COMPARTIDO (patrón de reportes_plus). Las acciones de un
/// mismo cliente se ejecutan DE UNA EN UNA: un segundo toque
/// con la confirmación o la RPC de la primera aún en vuelo se
/// rechaza con aviso, en vez de apilar dos diálogos o dos
/// mutaciones sobre el mismo acceso. La guarda cubre el flujo
/// ENTERO (confirmación incluida) y se libera en finally.
final Set<int> _accesoEnCurso = <int>{};

/// ¿Hay una acción de acceso en curso para este cliente?
bool accesoAccionEnCurso(int clienteId) =>
    _accesoEnCurso.contains(clienteId);

Future<void> _conGuardaAcceso(
  BuildContext ctx,
  int clienteId,
  Future<void> Function() accion,
) async {
  if (!_accesoEnCurso.add(clienteId)) {
    _snack(ctx,
        'Ya hay una acción en curso para este cliente; espera a que termine.',
        significado: SignificadoChip.alerta);
    return;
  }
  // 1.39 (corr139-g6 nº44 · G6-06): el «Procesando…» ya NO
  // se dispara aquí: salía ANTES de la confirmación y se
  // veía mientras el dueño escribía el motivo, ausente
  // como señal nueva durante la RPC real. Ahora lo dice
  // _snackProcesando, pegado a cada RPC (tras confirmar).
  try {
    await accion();
  } finally {
    _accesoEnCurso.remove(clienteId);
  }
}

/// 1.39 (nº44): señal de procesamiento PEGADA a la RPC —
/// se llama tras la confirmación/diálogo, justo antes de
/// enviar: lo que tarda hasta 12 s es la RPC, y es ahí
/// donde el aviso informa. El aviso final la reemplaza
/// (el helper no encola).
/// 1.48 (F2D-31 · 083-01): pese al nombre heredado (lo
/// fija un contrato de fuente), ya NO es un snack: es un
/// estado PERSISTENTE con bloqueo — un diálogo sin salida
/// por toque ni por Atrás, con su spinner y su texto, que
/// vive hasta que la RPC resuelve y [_ocultarProcesando]
/// lo retira. Un aviso flotante se podía perder de vista
/// o vencer mientras la acción seguía en vuelo.
final Map<BuildContext, BuildContext> _procesandoPorAnfitrion =
    <BuildContext, BuildContext>{};

/// A10-19·i: cierres pedidos ANTES de que el builder del
/// diálogo registrara su contexto (un cierre anterior al
/// primer frame no encontraba la entrada y el diálogo
/// «Procesando…» quedaba bloqueando la pantalla).
final Set<BuildContext> _procesandoCierrePendiente =
    <BuildContext>{};

void _snackProcesando(BuildContext ctx) {
  if (!ctx.mounted || _procesandoPorAnfitrion.containsKey(ctx)) {
    return;
  }
  _procesandoCierrePendiente.remove(ctx);
  unawaited(showDialog<void>(
    context: ctx,
    barrierDismissible: false,
    builder: (dctx) {
      _procesandoPorAnfitrion[ctx] = dctx;
      // A10-19·i: si el cierre ya se pidió, el diálogo se
      // retira en cuanto exista su primer frame.
      if (_procesandoCierrePendiente.remove(ctx)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _procesandoPorAnfitrion.remove(ctx);
          if (dctx.mounted) Navigator.of(dctx).pop();
        });
      }
      return PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              const CircularProgressIndicator(
                  color: AppColores.naranja),
              const SizedBox(width: AppEspacio.lg),
              Expanded(
                child: Text('Procesando…', style: AppTexto.cuerpo),
              ),
            ],
          ),
        ),
      );
    },
  ));
}

void _ocultarProcesando(BuildContext ctx) {
  final dctx = _procesandoPorAnfitrion.remove(ctx);
  if (dctx != null && dctx.mounted) {
    Navigator.of(dctx).pop();
  } else if (dctx == null) {
    // A10-19·i: aún no hay contexto de diálogo (el builder
    // no corrió): el cierre queda pendiente y el builder
    // lo aplica al registrarse.
    _procesandoCierrePendiente.add(ctx);
  }
}

/// Autoauditoría 1.22 #2 (P-3): guarda de dueño COMPARTIDA.
/// Todas las acciones de este archivo son operaciones del
/// dueño; los llamadores ya filtran la UI, pero la función
/// compartida es el hogar natural de la guarda (defensa en
/// profundidad, fail-closed): si una vía futura la invoca sin
/// filtrar, no ejecuta la RPC.
bool _soloDueno(BuildContext ctx) {
  if (AuthService().isOwner) return true;
  _snackError(ctx, 'Solo el dueño puede hacer esto');
  return false;
}

/// 1.36 H-B1 (136-451): el error crudo («Error: $e») no le
/// dice nada al dueño — se mapea a su causa en sencillo:
/// tiempo agotado, red o el mensaje del servidor.
String mensajeErrorAcceso(Object e) {
  if (e is String) return e;
  if (e is TimeoutException) {
    return 'Se acabó el tiempo de espera. Revisa tu conexión '
        'e inténtalo de nuevo.';
  }
  if (e is PostgrestException) {
    final m = e.message.trim();
    // 1.48 (F2D-31 · 083-12): el mensaje del servidor solo
    // se enseña si YA viene en lenguaje sencillo (los
    // mensajes curados de las RPC de acceso lo son); si
    // huele a tecnicismo de base de datos (códigos,
    // restricciones, nombres internos), se traduce al
    // genérico amable en vez de volcarlo crudo.
    if (m.isNotEmpty && !_esMensajeTecnicoServidor(m)) return m;
  }
  final s = '$e'.toLowerCase();
  if (s.contains('socket') ||
      s.contains('network') ||
      s.contains('failed host lookup') ||
      s.contains('connection') ||
      s.contains('timeout')) {
    return 'Sin conexión: no se pudo completar la acción.';
  }
  return 'No se pudo completar la acción. Inténtalo de nuevo.';
}

/// 1.48 (F2D-31 · 083-12): ¿el texto del servidor es
/// jerga técnica (no lenguaje para el dueño)?
bool _esMensajeTecnicoServidor(String m) {
  final s = m.toLowerCase();
  return s.contains('pgrst') ||
      s.contains('violates') ||
      s.contains('constraint') ||
      s.contains('duplicate key') ||
      s.contains('null value in column') ||
      s.contains('does not exist') ||
      s.contains('permission denied for') ||
      s.contains('syntax error') ||
      RegExp(r'\b[a-z]+_[a-z]+_[a-z]+\b').hasMatch(s);
}

void _snackError(BuildContext ctx, Object e) {
  if (!ctx.mounted) return;
  mostrarSnack(ctx, mensajeErrorAcceso(e),
      significado: SignificadoChip.error);
}

/// Confirmación estándar de las acciones de acceso (extraída de la
/// ficha, que la usaba para todas sus acciones).
Future<bool> confirmarAccionAcceso(
  BuildContext ctx,
  String titulo,
  String texto, {
  String boton = 'Continuar',
  bool peligro = false,
}) async {
  if (!ctx.mounted) return false;
  // 1.48 (F2D-31): la confirmación vive en DialogoApp (la
  // casa: scroll con teclado, botones de la casa y el peso
  // de peligro resuelto por la primitiva — BotonPeligro si
  // [peligro], BotonPrimario si no), no en un AlertDialog a
  // mano con un FilledButton teñido.
  return DialogoApp.confirmar(
    ctx,
    titulo: titulo,
    mensaje: texto,
    aceptar: boton,
    peligro: peligro,
    icono: Icons.lock_rounded,
  );
}

/// Acción simple de acceso con confirmación opcional, recarga del
/// anfitrión (`alTerminar`) y aviso de éxito. Equivale al
/// `_accionSimple` de la ficha. [tipo] es el TIPO DE OP de la
/// cola (cura offline de acceso), no una RPC: la acción se
/// encola y el servidor aplica la RPC de siempre al subir.
Future<void> accionSimpleAcceso(
  BuildContext ctx, {
  required int clienteId,
  required String tipo,
  required String mensajeOk,
  required Future<void> Function() alTerminar,
  bool confirmarAntes = false,
  String titulo = '',
  String texto = '',
  // 1.36 H-B1 (136-452): el peligro de la acción llega
  // hasta su confirmación (botón en rojo).
  bool peligro = false,
}) =>
    // 1.28 (M4-A5): guarda compartida anti-doble-acción.
    _conGuardaAcceso(
      ctx,
      clienteId,
      () => _accionSimpleAccesoInterna(
        ctx,
        clienteId: clienteId,
        tipo: tipo,
        mensajeOk: mensajeOk,
        alTerminar: alTerminar,
        confirmarAntes: confirmarAntes,
        titulo: titulo,
        texto: texto,
        peligro: peligro,
      ),
    );

/// Cura offline de acceso (post-1.51): el patrón de ejecución
/// de las acciones de acceso en un solo sitio — sustituye a la
/// antigua RPC directa (`_rpcAcceso`, que moría sin red sin
/// dejar rastro). La acción se ENCOLA como op con su reflejo
/// local inmediato (AccesoOfflineService), la señal de
/// «procesando» cubre la espera de confirmación (tope 12 s, el
/// histórico de la RPC) y el desenlace se dice en llano:
/// aplicada, pendiente de aplicar (sin red: subirá sola) o
/// rechazada por el servidor con su motivo (el aviso de error
/// sale aquí; el llamador solo se detiene).
Future<ResultadoAccesoOffline> _ejecutarAcceso(
  BuildContext ctx,
  Future<ResultadoAccesoOffline> Function() accion,
) async {
  _snackProcesando(ctx);
  try {
    final r = await accion();
    if (r.rechazada) {
      if (ctx.mounted) _ocultarProcesando(ctx);
      _snackError(ctx, r.error!);
    }
    return r;
  } catch (e) {
    if (ctx.mounted) _ocultarProcesando(ctx);
    _snackError(ctx, e);
    return ResultadoAccesoOffline.rechazada(mensajeErrorAcceso(e));
  }
}

/// El aviso de desenlace de una acción de acceso: éxito pleno
/// si el servidor confirmó; si quedó en cola, el mismo éxito
/// con la nota honesta de que se aplicará al volver la
/// conexión (la decisión YA se ve hecha en la app).
void _snackResultado(
    BuildContext ctx, ResultadoAccesoOffline r, String mensajeOk) {
  if (r.pendiente) {
    _snack(
        ctx,
        '$mensajeOk Quedó guardado en este teléfono y se '
        'aplicará al volver la conexión.',
        significado: SignificadoChip.alerta);
  } else {
    _snackExito(ctx, mensajeOk);
  }
}

/// Despacho tipo de op -> servicio de la cura (las acciones
/// simples comparten este mapa; bloquear, cambiar teléfono y
/// resetear PIN tienen su flujo propio con diálogo).
Future<ResultadoAccesoOffline> _llamarServicioAcceso(
    String tipo, int clienteId) {
  final s = AccesoOfflineService.instance;
  switch (tipo) {
    case 'acceso_desbloquear':
      return s.desbloquear(clienteId);
    case 'acceso_revocar':
      return s.revocar(clienteId);
    case 'acceso_reactivar':
      return s.reactivar(clienteId);
    case 'acceso_forzar_cambio_pin':
      return s.forzarCambioPin(clienteId);
    case 'acceso_cerrar_sesion':
      return s.cerrarSesion(clienteId);
    default:
      return Future.value(ResultadoAccesoOffline.rechazada(
          'Acción de acceso no soportada.'));
  }
}

Future<void> _accionSimpleAccesoInterna(
  BuildContext ctx, {
  required int clienteId,
  required String tipo,
  required String mensajeOk,
  required Future<void> Function() alTerminar,
  bool confirmarAntes = false,
  String titulo = '',
  String texto = '',
  bool peligro = false,
}) async {
  if (!_soloDueno(ctx)) return;
  if (confirmarAntes) {
    // 1.48 (F2D-31 · 083-13): un solo rótulo de confirmar
    // en todo el archivo — el «Continuar» por defecto de
    // confirmarAccionAcceso; fuera el «Sí, continuar»
    // paralelo que esta vía usaba para lo mismo.
    if (!await confirmarAccionAcceso(ctx, titulo, texto,
        peligro: peligro)) {
      return;
    }
    // Guarda de ciclo de vida (panel R2): si el anfitrión se desmontó
    // con la confirmación abierta, no ejecutar la acción.
    if (!ctx.mounted) return;
  }
  final r = await _ejecutarAcceso(
      ctx, () => _llamarServicioAcceso(tipo, clienteId));
  if (r.rechazada) return;
  // A10-19·i: la señal se oculta SIEMPRE tras la acción
  // (aunque alTerminar lance o el anfitrión se desmonte).
  try {
    if (ctx.mounted) await alTerminar();
  } finally {
    _ocultarProcesando(ctx);
  }
  if (!ctx.mounted) return;
  _snackResultado(ctx, r, mensajeOk);
}

/// Resetear PIN (también es "reenviar credenciales": PIN nuevo + modal
/// con botón de WhatsApp). El PIN viejo queda invalidado.
Future<void> resetearPinAcceso(
  BuildContext ctx, {
  required int clienteId,
  required String nombre,
  required String telefono,
  required bool? esReenvio,
  required Future<void> Function() alTerminar,
  String? titulo,
}) =>
    // 1.28 (M4-A5): guarda compartida anti-doble-acción.
    _conGuardaAcceso(
      ctx,
      clienteId,
      () => _resetearPinAccesoInterna(
        ctx,
        clienteId: clienteId,
        nombre: nombre,
        telefono: telefono,
        esReenvio: esReenvio,
        alTerminar: alTerminar,
        titulo: titulo,
      ),
    );

Future<void> _resetearPinAccesoInterna(
  BuildContext ctx, {
  required int clienteId,
  required String nombre,
  required String telefono,
  required bool? esReenvio,
  required Future<void> Function() alTerminar,
  String? titulo,
}) async {
  if (!_soloDueno(ctx)) return;
  // 1.25 T119 (F3-25): esReenvio == null = la confirmación misma
  // ofrece las dos salidas (ver el PIN aquí o prepararlo para
  // WhatsApp). Antes la ficha tenía DOS botones («Resetear PIN»
  // y «Reenviar credenciales») que ejecutaban esta misma función
  // cambiando solo el texto de este diálogo: la RPC y el
  // resultado (el modal con el PIN, que ya deja compartirlo)
  // eran idénticos.
  // 1.48 (F2D-31 · 083-03/083-04): UNA sola acción con UN
  // solo nombre — «Restablecer PIN» — en menú, título y
  // diálogo (fuera «Restablecer acceso»/«Resetear
  // PIN»/«Reenviar credenciales» para la misma RPC), la
  // misma advertencia en todas las ramas y peso de
  // PELIGRO: restablecer invalida el PIN vigente y cierra
  // la sesión, como revocar.
  if (esReenvio == null) {
    if (!ctx.mounted) return;
    final modo = await showDialog<bool>(
      context: ctx,
      builder: (dctx) => DialogoApp(
        titulo: titulo ?? 'Restablecer PIN',
        iconoTitulo: Icons.pin_rounded,
        colorIconoTitulo: AppColores.error,
        contenido: Text(
          'Se generará un PIN NUEVO para $nombre. El anterior '
          'dejará de funcionar y su sesión se cerrará. Al '
          'terminar verás el PIN y podrás enviárselo por '
          'WhatsApp desde la misma ventana.',
          style: AppTexto.cuerpo,
        ),
        acciones: [
          BotonSecundario(
            texto: 'Cancelar',
            expandido: false,
            onPressed: () => Navigator.of(dctx).pop(),
          ),
          BotonPeligro(
            texto: 'Generar PIN nuevo',
            icono: null,
            expandido: false,
            onPressed: () => Navigator.of(dctx).pop(true),
          ),
        ],
      ),
    );
    if (modo != true) return;
  } else {
    final ok = await confirmarAccionAcceso(
      ctx,
      titulo ?? 'Restablecer PIN',
      'Se generará un PIN NUEVO para $nombre. El anterior dejará '
          'de funcionar y su sesión se cerrará. Al terminar verás '
          'el PIN y podrás enviárselo por WhatsApp desde la '
          'misma ventana.',
      boton: 'Generar PIN nuevo',
      peligro: true,
    );
    if (!ok) return;
  }
  // Guarda de ciclo de vida (panel R2): con el anfitrión desmontado,
  // la acción invalidaría el PIN viejo sin poder mostrar el nuevo.
  if (!ctx.mounted) return;
  // Cura offline de acceso: el PIN se genera EN EL TELÉFONO
  // (mismo algoritmo que la RPC viva), se encola dentro de la
  // op y se enseña al momento — el cliente está en persona y
  // no puede esperar a que vuelva la red. El servidor fijará
  // ESTE PIN al subir la op (resetear_pin_cliente_fijado).
  final r = await _ejecutarAcceso(
      ctx, () => AccesoOfflineService.instance.resetearPin(clienteId));
  if (r.rechazada) return;
  final pin = r.pinTemporal ?? '';
  // A10-19·i: misma red que _accionSimpleAccesoInterna.
  try {
    if (ctx.mounted) await alTerminar();
  } finally {
    _ocultarProcesando(ctx);
  }
  if (!ctx.mounted) return;
  mostrarModalPin(
    ctx,
    pin,
    telefono,
    nombre,
    notaPendiente: r.pendiente
        ? 'Sin conexión: el PIN ya es el de este cliente en este '
            'teléfono y quedará activo en su app en cuanto vuelva '
            'la conexión. Entrégaselo ahora.'
        : null,
  );
}

/// Bloquear el acceso con motivo y duración (diálogo de la ficha).
Future<void> bloquearAcceso(
  BuildContext ctx, {
  required int clienteId,
  String? nombre,
  required Future<void> Function() alTerminar,
}) =>
    // 1.28 (M4-A5): guarda compartida anti-doble-acción.
    _conGuardaAcceso(
      ctx,
      clienteId,
      () => _bloquearAccesoInterna(
        ctx,
        clienteId: clienteId,
        nombre: nombre,
        alTerminar: alTerminar,
      ),
    );

Future<void> _bloquearAccesoInterna(
  BuildContext ctx, {
  required int clienteId,
  String? nombre,
  required Future<void> Function() alTerminar,
}) async {
  if (!_soloDueno(ctx)) return;
  if (!ctx.mounted) return;
  final datos = await showDialog<({int dias, String motivo})>(
    context: ctx,
    builder: (dctx) => _DialogoBloquearAcceso(nombre: nombre),
  );
  if (datos == null) return;
  if (!ctx.mounted) return;
  final dias = datos.dias;
  final motivo =
      datos.motivo.trim().isEmpty ? null : datos.motivo.trim();
  // 1.28 (M4-A5/R1M4-B16): la duración es de CALENDARIO
  // (misma hora, N días después), no 24 h × N sobre el
  // reloj: cruzando el cambio de hora, «1 día» duraba 23
  // o 25 horas reales.
  final hastaIso = dias < 0
      ? null
      : isoHabana(sumarDiasCalendario(ahoraHabana(), dias));
  // Cura offline de acceso: se encola como op (antes era RPC
  // directa y sin red la acción moría sin dejar rastro).
  final r = await _ejecutarAcceso(
      ctx,
      () => AccesoOfflineService.instance
          .bloquear(clienteId, hastaIso: hastaIso, motivo: motivo));
  if (r.rechazada) return;
  if (!ctx.mounted) return;
  await alTerminar();
  if (!ctx.mounted) return;
  _ocultarProcesando(ctx);
  // 1.48 (F2D-31 · 083-11): el éxito nombra a la persona.
  _snackResultado(
      ctx,
      r,
      nombre == null
          ? 'Acceso bloqueado.'
          : 'Acceso de $nombre bloqueado.');
}

/// Cambiar el teléfono de entrada a la app (no el de la ficha del
/// cliente, que se edita en su ficha).
Future<void> cambiarTelefonoAcceso(
  BuildContext ctx, {
  required int clienteId,
  String? nombre,
  required String telefonoActual,
  required Future<void> Function() alTerminar,
}) =>
    // 1.28 (M4-A5): guarda compartida anti-doble-acción.
    _conGuardaAcceso(
      ctx,
      clienteId,
      () => _cambiarTelefonoAccesoInterna(
        ctx,
        clienteId: clienteId,
        nombre: nombre,
        telefonoActual: telefonoActual,
        alTerminar: alTerminar,
      ),
    );

Future<void> _cambiarTelefonoAccesoInterna(
  BuildContext ctx, {
  required int clienteId,
  String? nombre,
  required String telefonoActual,
  required Future<void> Function() alTerminar,
}) async {
  if (!_soloDueno(ctx)) return;
  if (!ctx.mounted) return;
  final texto = await showDialog<String>(
    context: ctx,
    builder: (dctx) =>
        _DialogoCambiarTelefonoAcceso(telefonoActual: telefonoActual),
  );
  if (texto == null) return;
  if (!ctx.mounted) return;
  // Yunque B (YB-CLI-11): a la RPC viaja el teléfono
  // SANITIZADO (8 dígitos), no el texto crudo del campo.
  final nuevoTelefono = sanitizarTelefono(texto) ?? '';
  // 1.28 (M4-A5/R1M4-B18): validación LOCAL de la casa (8
  // dígitos empezando por 5 o 6) ANTES de la RPC — el campo
  // solo limitaba el largo al teclear (maxLength) y un valor
  // pegado o corto llegaba al servidor y rebotaba como un
  // error genérico sin decir qué estaba mal.
  if (!validarTelefono(nuevoTelefono)) {
    // 1.48 (F2D-31 · 083-07): la validación VIVE en el
    // campo del diálogo (ver _DialogoCambiarTelefonoAcceso:
    // no cierra ni pierde lo tecleado si no vale); esta
    // queda como defensa tras la frontera, con su
    // significado de alerta.
    _snack(ctx, 'Teléfono inválido: 8 dígitos empezando con 5 o 6.',
        significado: SignificadoChip.alerta);
    return;
  }
  // Cura offline de acceso: se encola como op (antes era RPC
  // directa y sin red la acción moría sin dejar rastro).
  final r = await _ejecutarAcceso(
      ctx,
      () => AccesoOfflineService.instance
          .cambiarTelefono(clienteId, nuevoTelefono));
  if (r.rechazada) return;
  if (!ctx.mounted) return;
  await alTerminar();
  if (!ctx.mounted) return;
  _ocultarProcesando(ctx);
  _snackResultado(
      ctx,
      r,
      nombre == null
          ? 'Teléfono actualizado.'
          : 'Teléfono de acceso de $nombre actualizado.');
}

/// 1.28 (M4-B1): puerta de entrada al menú de acceso desde
/// una FILA (pulsación larga en Listas, menú rápido en
/// Buscar). Resuelve el acceso del cliente desde el caché
/// (cargándolo si hace falta) y abre EL MISMO menú del
/// helper A5 — nada de una segunda vía sin guarda. Si el
/// cliente NO tiene acceso verificado, el alta vive en la
/// sección «Acceso App» de su ficha (con las guardas de
/// A8): se delega en [alDarAcceso]. Sin caché ni red, se
/// dice la verdad en vez de adivinar un estado. Solo dueño:
/// el dominio de accesos es suyo (la ficha sigue siendo la
/// vía del entrenador con permiso de generar PIN).
Future<void> abrirMenuAccesoDesdeLista(
  BuildContext ctx, {
  required int clienteId,
  required Future<void> Function() alTerminar,
  required Future<void> Function() alAbrirFicha,
  required Future<void> Function() alDarAcceso,
}) async {
  if (!_soloDueno(ctx)) return;
  if (!AccesoAppCache.instance.cargado) {
    await AccesoAppCache.instance.cargar();
    if (!ctx.mounted) return;
  }
  // 1.39 (nº44 · G6-06): la decisión se toma con la VERDAD
  // PERSISTIDA primero: si lo que hay es la foto guardada
  // sin verificar en esta sesión, no se CREA acceso con
  // ella: si el cliente no aparecía, se caía a «dar acceso»
  // como si su ausencia estuviera verificada, y se podía
  // crear un acceso duplicado sobre datos viejos.
  // Cura offline de acceso (post-1.51): la guarda se acota a
  // CREAR — las acciones sobre un acceso que SÍ está en la
  // foto ya no necesitan red (se encolan como ops y el
  // servidor juzga al subir), así que el menú se abre también
  // desde la foto persistida. La ausencia sigue sin decidirse
  // desde datos sin verificar.
  final a = AccesoAppCache.instance.obtener(clienteId);
  if (a != null) {
    await mostrarMenuAccionesAcceso(
      ctx,
      a: a,
      alTerminar: alTerminar,
      alAbrirFicha: alAbrirFicha,
    );
  } else if (AccesoAppCache.instance.esPersistido) {
    // 1.48 (F2D-31 · 083-06): sin conexión, la salida no es
    // un aviso muerto: el snack OFRECE abrir la ficha a un
    // toque, con su significado de alerta.
    _snack(ctx,
        'Sin conexión: el acceso guardado no está verificado.',
        significado: SignificadoChip.alerta,
        accion: 'Abrir ficha',
        alAccion: () => unawaited(alAbrirFicha()));
  } else if (AccesoAppCache.instance.cargado) {
    await alDarAcceso();
  } else {
    _snack(ctx, 'Sin conexión para verificar el acceso.',
        significado: SignificadoChip.alerta,
        accion: 'Abrir ficha',
        alAccion: () => unawaited(alAbrirFicha()));
  }
}

/// Hoja de opciones rápidas de un acceso (menú ⋮ de la lista).
/// [ctx] debe ser el contexto de la pantalla anfitriona: la hoja se
/// cierra antes de ejecutar cualquier acción y todo lo posterior
/// (confirmaciones, RPC, modal del PIN) usa ese contexto.
Future<void> mostrarMenuAccionesAcceso(
  BuildContext ctx, {
  required AccesoCliente a,
  required Future<void> Function() alTerminar,
  required Future<void> Function() alAbrirFicha,
}) async {
  if (!ctx.mounted) return;
  final revocado = a.estado == 'revocado';
  // 1.28 (M4-A6): un acceso INACTIVO (no revocado) también
  // ofrece «Reactivar acceso»; antes la etiqueta única
  // 'revocado' lo escondía en esa misma rama.
  final inactivo = a.estado == 'inactivo';
  final bloqueado = a.estado == 'bloqueado';

  // Panel R2 (Luna): la hoja solo ANOTA la opción elegida y se
  // cierra; la acción se ejecuta cuando showModalBottomSheet ya
  // terminó, nunca sobre la transición de cierre de la hoja.
  Future<void> Function()? elegida;

  await showModalBottomSheet<void>(
    context: ctx,
    showDragHandle: true,
    builder: (sheetCtx) {
      Widget item(
          IconData icono, String texto, Future<void> Function() accion,
          {bool peligro = false}) {
        return ListTile(
          leading: Icon(icono,
              color: peligro ? AppColores.error : null, size: 22),
          title: Text(texto,
              style: peligro
                  ? const TextStyle(color: AppColores.error)
                  : null),
          onTap: () {
            elegida = accion;
            Navigator.of(sheetCtx).pop();
          },
        );
      }

      return SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AppEspacio.lg, AppEspacio.sm, AppEspacio.lg, AppEspacio.sm),
            // 1.48 (F2D-31 · 083-02/083-10): la cabecera de la
            // hoja nombra a la persona Y dice su estado — el
            // mismo estado con el que la hoja decide qué
            // opciones ofrece — para que ninguna acción se
            // ejecute sobre la persona equivocada por perder
            // el contexto al cerrarse la hoja.
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(a.nombre, style: AppTexto.subtitulo),
                const SizedBox(height: AppEspacio.xs),
                Text(
                  'Acceso: ${switch (a.estado) {
                    'activo' => 'Activo',
                    'bloqueado' => 'Bloqueado',
                    'revocado' => 'Revocado',
                    'inactivo' => 'Inactivo',
                    _ => a.estado,
                  }}',
                  style: AppTexto.secundario.copyWith(
                    color: switch (a.estado) {
                      'bloqueado' || 'revocado' =>
                        AppColores.errorTexto(sheetCtx),
                      'activo' => AppColores.exitoTexto(sheetCtx),
                      _ => AppColores.textoSecundario(sheetCtx),
                    },
                  ),
                ),
              ],
            ),
          ),
          if (!revocado)
            item(
              Icons.pin_rounded,
              'Restablecer PIN',
              () => resetearPinAcceso(
                ctx,
                clienteId: a.clienteId,
                nombre: a.nombre,
                telefono: a.telefono,
                esReenvio: true,
                titulo: 'Restablecer PIN',
                alTerminar: alTerminar,
              ),
            ),
          if (!revocado && !bloqueado)
            item(
              Icons.lock_rounded,
              'Bloquear acceso',
              () => bloquearAcceso(ctx,
                  clienteId: a.clienteId,
                  nombre: a.nombre,
                  alTerminar: alTerminar),
            ),
          if (!revocado && bloqueado)
            item(
              Icons.lock_open_rounded,
              'Desbloquear acceso',
              () => accionSimpleAcceso(
                ctx,
                clienteId: a.clienteId,
                tipo: 'acceso_desbloquear',
                mensajeOk: '${a.nombre} desbloqueado.',
                // 1.25 T88: desbloquear pide la MISMA
                // confirmacion en las tres puertas (lista,
                // menu y ficha); era la unica accion del
                // menu que entraba sin preguntar.
                confirmarAntes: true,
                titulo: 'Desbloquear acceso',
                texto: '¿Desbloquear el acceso de ${a.nombre}?',
                alTerminar: alTerminar,
              ),
            ),
          if (!revocado)
            item(
              Icons.key_rounded,
              'Forzar cambio de PIN',
              () => accionSimpleAcceso(
                ctx,
                clienteId: a.clienteId,
                tipo: 'acceso_forzar_cambio_pin',
                // 1.48 (F2D-31 · 083-03/083-11): forzar el
                // cambio pesa como peligro (invalida el PIN
                // vigente al entrar) y todo nombra a la
                // persona, en la confirmación y en el éxito.
                mensajeOk:
                    'A ${a.nombre} se le pedirá cambiar el PIN en su próximo ingreso.',
                confirmarAntes: true,
                titulo: 'Forzar cambio de PIN',
                texto:
                    'En el próximo ingreso, ${a.nombre} deberá cambiar el PIN antes de entrar.',
                peligro: true,
                alTerminar: alTerminar,
              ),
            ),
          if (!revocado)
            item(
              Icons.logout_rounded,
              'Cerrar sesión remota',
              () => accionSimpleAcceso(
                ctx,
                clienteId: a.clienteId,
                tipo: 'acceso_cerrar_sesion',
                mensajeOk:
                    'Sesión de ${a.nombre} cerrada. Deberá entrar de nuevo.',
                confirmarAntes: true,
                titulo: 'Cerrar sesión remota',
                texto:
                    'La sesión actual de ${a.nombre} dejará de funcionar al instante.',
                peligro: true,
                alTerminar: alTerminar,
              ),
            ),
          if (!revocado)
            item(
              Icons.phone_rounded,
              'Cambiar teléfono',
              () => cambiarTelefonoAcceso(
                ctx,
                clienteId: a.clienteId,
                nombre: a.nombre,
                telefonoActual: a.telefono,
                alTerminar: alTerminar,
              ),
            ),
          if (!revocado)
            item(
              Icons.block_rounded,
              'Revocar acceso',
              () => accionSimpleAcceso(
                ctx,
                clienteId: a.clienteId,
                tipo: 'acceso_revocar',
                mensajeOk: 'Acceso de ${a.nombre} revocado.',
                confirmarAntes: true,
                titulo: 'Revocar acceso',
                texto:
                    '${a.nombre} ya no podrá entrar a la app. Puedes reactivarlo cuando quieras.',
                alTerminar: alTerminar,
                // 136-452: el peligro también va DENTRO de
                // la acción, no solo en la fila del menú.
                peligro: true,
              ),
              peligro: true,
            ),
          if (revocado || inactivo)
            item(
              Icons.restore_rounded,
              'Reactivar acceso',
              () => accionSimpleAcceso(
                ctx,
                clienteId: a.clienteId,
                tipo: 'acceso_reactivar',
                mensajeOk: 'Acceso de ${a.nombre} reactivado.',
                // 1.28 (M4-A5/R1M4-M14): reactivar también
                // confirma — era la única acción del menú
                // que entraba sin preguntar.
                confirmarAntes: true,
                titulo: 'Reactivar acceso',
                texto:
                    '¿Reactivar el acceso de ${a.nombre}? Podrá entrar a la app con su PIN actual.',
                alTerminar: alTerminar,
              ),
            ),
            const Divider(),
            item(Icons.person_rounded, 'Abrir ficha', alAbrirFicha),
          ],
        ),
      );
    },
  );

  if (elegida != null && ctx.mounted) {
    try {
      await elegida!();
    } catch (e) {
      _snackError(ctx, e);
    }
  }
}

/// 1.30 (Oleada 7, clase B): diálogo «Bloquear acceso» como
/// StatefulWidget propio: posee y dispone el controlador del
/// motivo (antes se creaba en la función y nunca se liberaba;
/// disponerlo tras showDialog estaba prohibido por Argón
/// G-05). Devuelve días y motivo al bloquear, o null.
class _DialogoBloquearAcceso extends StatefulWidget {
  // 1.48 (F2D-31): el diálogo nombra a la persona sobre la
  // que se bloquea, como el resto de pasos de la pieza.
  final String? nombre;
  const _DialogoBloquearAcceso({this.nombre});

  @override
  State<_DialogoBloquearAcceso> createState() =>
      _DialogoBloquearAccesoState();
}

class _DialogoBloquearAccesoState
    extends State<_DialogoBloquearAcceso> {
  final _ctrlMotivo = TextEditingController();
  var _dias = 7; // -1 = indefinido

  @override
  void dispose() {
    _ctrlMotivo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 1.48 (F2D-31 · 083-08/083-09): DialogoApp de la casa
    // (scroll y ajuste al teclado en la primitiva, no una
    // Column pelada en un AlertDialog); la DURACIÓN — la
    // decisión principal — va PRIMERO y con peso de
    // subtítulo, no tras el motivo en estilo secundario;
    // los chips garantizan 48 dp de diana.
    return DialogoApp(
      titulo: 'Bloquear acceso',
      iconoTitulo: Icons.lock_rounded,
      colorIconoTitulo: AppColores.error,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.nombre != null) ...[
            Text('Bloquear el acceso de ${widget.nombre}',
                style: AppTexto.cuerpo),
            const SizedBox(height: AppEspacio.md),
          ],
          const Text('Duración del bloqueo', style: AppTexto.subtitulo),
          const SizedBox(height: AppEspacio.sm),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (d, et) in [
                (1, '1 día'),
                (7, '7 días'),
                (30, '30 días'),
                (-1, 'Indefinido'),
              ])
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: ChoiceChip(
                    label: Text(et),
                    selected: _dias == d,
                    onSelected: (_) => setState(() => _dias = d),
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppEspacio.md),
          TextField(
            controller: _ctrlMotivo,
            decoration: const InputDecoration(
              labelText: 'Motivo (opcional)',
              hintText: 'Ej.: Pago pendiente de aclarar',
            ),
          ),
        ],
      ),
      acciones: [
        BotonSecundario(
          texto: 'Cancelar',
          expandido: false,
          onPressed: () => Navigator.of(context).pop(),
        ),
        BotonPeligro(
          texto: 'Bloquear',
          icono: null,
          expandido: false,
          onPressed: () => Navigator.of(context)
              .pop((dias: _dias, motivo: _ctrlMotivo.text)),
        ),
      ],
    );
  }
}

/// 1.30 (Oleada 7, clase B): diálogo «Cambiar teléfono del
/// acceso» como StatefulWidget propio: posee y dispone su
/// controlador (antes se creaba en la función y nunca se
/// liberaba). Devuelve el texto escrito o null si se cancela.
class _DialogoCambiarTelefonoAcceso extends StatefulWidget {
  final String telefonoActual;
  const _DialogoCambiarTelefonoAcceso(
      {required this.telefonoActual});

  @override
  State<_DialogoCambiarTelefonoAcceso> createState() =>
      _DialogoCambiarTelefonoAccesoState();
}

class _DialogoCambiarTelefonoAccesoState
    extends State<_DialogoCambiarTelefonoAcceso> {
  late final TextEditingController _ctrl;

  // 1.48 (F2D-31 · 083-07): el error de validación vive EN
  // EL CAMPO: el diálogo ya no se cierra con el texto para
  // descubrir fuera que no vale (y perder lo tecleado).
  String? _errorTelefono;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.telefonoActual);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _guardar() {
    // Yunque 3 (K5-5): SIN maxLength en el campo — pegar
    // «5358191577» no se trunca: quien juzga es
    // sanitizarTelefono (acepta el prefijo 53 y los
    // espacios) + validarTelefono, AQUÍ, antes de cerrar.
    final limpio = sanitizarTelefono(_ctrl.text) ?? '';
    if (!validarTelefono(limpio)) {
      setState(() => _errorTelefono =
          'Teléfono inválido: 8 dígitos empezando con 5 o 6.');
      return;
    }
    Navigator.of(context).pop(_ctrl.text);
  }

  @override
  Widget build(BuildContext context) {
    // 1.48 (F2D-31 · 083-09): DialogoApp de la casa (scroll
    // y teclado resueltos en la primitiva) y botones de la
    // casa, como el resto de diálogos del archivo.
    return DialogoApp(
      titulo: 'Cambiar teléfono del acceso',
      iconoTitulo: Icons.phone_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _ctrl,
            keyboardType: TextInputType.phone,
            onChanged: (_) {
              if (_errorTelefono != null) {
                setState(() => _errorTelefono = null);
              }
            },
            decoration: InputDecoration(
              labelText: 'Nuevo teléfono (8 dígitos)',
              errorText: _errorTelefono,
            ),
          ),
          const SizedBox(height: AppEspacio.sm),
          const Text(
            'Solo cambia el teléfono de entrada a la app. El teléfono '
            'de la ficha del cliente se edita en su ficha.',
            style: AppTexto.secundario,
          ),
        ],
      ),
      acciones: [
        BotonSecundario(
          texto: 'Cancelar',
          expandido: false,
          onPressed: () => Navigator.of(context).pop(),
        ),
        BotonPrimario(
          texto: 'Guardar',
          expandido: false,
          onPressed: _guardar,
        ),
      ],
    );
  }
}
