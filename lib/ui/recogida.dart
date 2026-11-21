/// 1.37 (H4, diseño de Jc del 2026-10-27, reconfirmado el
/// 2026-11-19): flujo COMPARTIDO «Registrar recogida» —
/// el dueño anota el efectivo que un entrenador le entrega
/// EN MANO antes de subir sus pagos; al llegar los pagos,
/// el pendiente neto descuenta lo recogido (por monto,
/// más viejos primero) vía el libro C1
/// (`registrarEntregaEfectivo` con `permitirAnticipada`).
///
/// Hasta la 1.36 este flujo vivía SOLO dentro de admin.dart
/// y su única puerta era «Caja de hoy», que lista únicamente
/// entrenadores con pagos ya pendientes: el caso central de
/// H4 (el entrenador entrega el dinero ANTES de reportar su
/// primer pago, o con pendiente cero) no aparecía en ninguna
/// lista y la recogida no se podía registrar. Aquí viven el
/// diálogo, el registro y el selector de entrenador para que
/// las dos puertas (Caja de hoy y «Pendiente a recoger»)
/// corran EXACTAMENTE el mismo código.
library;

import 'package:flutter/material.dart';

import '../app_log.dart';
import '../auth.dart';
import '../bloque2_resto.dart';
import '../entrenador_identidad.dart';
import '../errores_sync.dart' show mensajeErrorAmable;
import '../localdb.dart';
import '../models/pendiente.dart' show procesarPendientes;
import '../negocio.dart'
    show
        arrastreVivoCup,
        contribucionLibroC1,
        fmtMonto,
        pagosPendientesDetalle;
import 'componentes.dart';
import 'diseno.dart';

/// PURO (1.37 H4): del roster `usuarios_apk`, los
/// entrenadores a los que se les puede registrar una
/// recogida: rol entrenador (la meta trae 'entrenador' por
/// defecto), con telegram_id válido, sin bloquear y NUNCA
/// el dueño (CAMPO-15: el efectivo del dueño no entra en
/// este circuito; la op además lo rechaza en app y en
/// servidor). Un entrenador sin ningún pago reportado SÍ
/// sale: es el caso central de la recogida anticipada.
List<({int telegramId, String nombre})> filtrarEntrenadoresRecogida(
  List<Map<String, dynamic>> usuarios, {
  required int? duenoTid,
}) {
  final out = <({int telegramId, String nombre})>[];
  final vistos = <int>{};
  for (final u in usuarios) {
    final tid = LocalDb.normalizarTelegramId(u['telegram_id']);
    if (tid == null || tid <= 0) continue;
    if (tid == duenoTid) continue;
    if (AuthService.esDelDueno(tid)) continue;
    final rol = '${u['rol'] ?? 'entrenador'}'.trim().toLowerCase();
    if (rol != 'entrenador') continue;
    final bloqueado = u['bloqueado'];
    if (bloqueado == true || bloqueado == 1 || bloqueado == 'true') {
      continue;
    }
    if (!vistos.add(tid)) continue;
    final nombre = '${u['nombre'] ?? ''}'.trim();
    out.add((
      telegramId: tid,
      nombre: nombre.isEmpty ? 'Entrenador' : nombre,
    ));
  }
  return out;
}

/// PURO (1.37 H4): la parte de lo recogido (libro C1) que
/// aún NO tiene pagos que la cubran — el «recogido sin
/// aplicar» que el diseño exige VISIBLE, nunca un pendiente
/// negativo silencioso. La contribución del libro descuenta
/// primero contra la lista visible del entrenador y contra
/// su saldo de cobros parciales; solo lo que sobra por
/// encima de ambos es exceso sin aplicar.
double excesoRecogidoSinAplicar({
  required double contribucionLibro,
  required double listadoCup,
  required double arrastreCup,
}) {
  final e = contribucionLibro - listadoCup - arrastreCup;
  return e > 0 ? e : 0;
}

/// «Recogido sin aplicar» VISIBLE por entrenador
/// (telegramId → monto): la MISMA fórmula de «Pendiente
/// a recoger» ([excesoRecogidoSinAplicar] sobre la
/// contribución del libro, la lista visible agrupada y
/// el arrastre vivo). Solo trae a quien tiene exceso
/// (> 0,01): es la foto que las demás superficies de
/// dinero del dueño necesitan — la pestaña Caja, «Caja
/// de hoy» y el selector de recogida — para que una
/// recogida anticipada NUNCA quede invisible tras el
/// piso 0 del pendiente (ARGON-138 P3-A1: con el
/// entrenador fuera de toda lista, en campo se invitaba
/// a registrar la misma recogida dos veces).
Future<Map<int, double>> recogidoSinAplicarPorEntrenador() async {
  final conEntregas = await entrenadoresConEntregasC1();
  if (conEntregas.isEmpty) return const {};
  final lista = procesarPendientes(await pagosPendientesDetalle());
  final listadoPorTid = <int, double>{};
  for (final e in lista) {
    final t = int.tryParse(e.trainerTelegramId);
    if (t != null) listadoPorTid[t] = e.totalPorMoneda('CUP');
  }
  final out = <int, double>{};
  for (final t in conEntregas) {
    final ex = excesoRecogidoSinAplicar(
      contribucionLibro: await contribucionLibroC1(t),
      listadoCup: listadoPorTid[t] ?? 0,
      arrastreCup: await arrastreVivoCup(t),
    );
    if (ex > 0.01) out[t] = ex;
  }
  return out;
}

/// Las opciones del selector de recogida: TODOS los
/// entrenadores del roster con su pendiente neto vigente
/// (el delta C1; 0 si aún no reportó ningún pago).
Future<List<({int telegramId, String nombre, double pendiente})>>
    cargarOpcionesRecogida() async {
  final base = filtrarEntrenadoresRecogida(
    await usuariosApk(),
    duenoTid: AuthService().telegramId,
  );
  final out = <({int telegramId, String nombre, double pendiente})>[];
  for (final t in base) {
    out.add((
      telegramId: t.telegramId,
      nombre: t.nombre,
      pendiente: await pendienteDeltaC1(t.telegramId),
    ));
  }
  return out;
}

/// Diálogo «Registrar recogida» (1.30: StatefulWidget
/// propio que posee y dispone su controlador). Devuelve el
/// monto escrito o null si se cancela. Hasta la 1.36 vivía
/// privado en admin.dart; la 1.37 lo comparte sin cambiar
/// ni su texto ni su comportamiento.
class DialogoRegistrarRecogida extends StatefulWidget {
  final String nombre;
  final double pendiente;

  /// Lo que este entrenador YA tiene recogido y aún sin
  /// aplicar (su exceso del libro C1): el diálogo lo
  /// nombra para que registrar otra recogida sea una
  /// decisión informada, no un duplicado a ciegas
  /// (ARGON-138 P3-A1). 0 = nada recogido sin aplicar.
  final double sinAplicar;
  const DialogoRegistrarRecogida(
      {super.key,
      required this.nombre,
      required this.pendiente,
      this.sinAplicar = 0});

  @override
  State<DialogoRegistrarRecogida> createState() =>
      _DialogoRegistrarRecogidaState();
}

class _DialogoRegistrarRecogidaState
    extends State<DialogoRegistrarRecogida> {
  late final TextEditingController _montoCtrl;

  @override
  void initState() {
    super.initState();
    _montoCtrl = TextEditingController(
        text: widget.pendiente > 0
            ? widget.pendiente.toStringAsFixed(0)
            : '');
  }

  @override
  void dispose() {
    _montoCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: 'Registrar recogida',
      iconoTitulo: Icons.handshake_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Entrenador: ${widget.nombre}',
              style: AppTexto.cuerpo),
          Text(
              'Pendiente visible: ${fmtMonto(widget.pendiente)} CUP',
              style: AppTexto.cuerpo),
          if (widget.sinAplicar > 0.01)
            Text(
                'Ya recogido sin aplicar: '
                '${fmtMonto(widget.sinAplicar)} CUP — se '
                'descuenta cuando sincronice sus pagos.',
                style: AppTexto.cuerpo),
          const SizedBox(height: 12),
          CampoTexto(
            controller: _montoCtrl,
            etiqueta: 'Monto recogido (CUP)',
            teclado:
                const TextInputType.numberWithOptions(decimal: true),
          ),
          const SizedBox(height: 8),
          const Text(
            // ARGON-138 P3-M2: el texto viejo decía que el
            // pendiente «quedará en negativo», contra el
            // diseño aprobado (piso 0 + «Recogido sin
            // aplicar», nunca negativo) y contra la hoja de
            // arqueo y «Pendiente a recoger». La frase es la
            // de la hoja: el exceso es anticipada y se
            // descuenta solo al sincronizar.
            'Si el monto supera el pendiente visible, el exceso '
            'queda como recogida anticipada («Recogido sin '
            'aplicar») y se descuenta solo cuando el entrenador '
            'sincronice sus pagos. El pendiente nunca queda en '
            'negativo.',
            style: AppTexto.metadato,
          ),
        ],
      ),
      acciones: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar')),
        ElevatedButton(
            onPressed: () => Navigator.pop(context, _montoCtrl.text),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColores.naranja,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius:
                    BorderRadius.circular(AppRadio.md),
              ),
            ),
            child: const Text('Registrar')),
      ],
    );
  }
}

/// El registro en sí (diálogo → validación → op C1 con
/// marca anticipada), con los mensajes de la casa. Devuelve
/// true si la recogida quedó registrada (la pantalla que
/// llama recarga su lista). La guarda de dueño y el candado
/// anti-doble-toque viven en cada pantalla, como hasta la
/// 1.36 en Admin; la op además se protege sola (solo dueño,
/// CAMPO-15, serialización de liquidaciones).
Future<bool> mostrarRegistrarRecogida(
  BuildContext context, {
  required int trainerId,
  required String nombre,
  required double pendiente,
  double sinAplicar = 0,
}) async {
  final montoTexto = await showDialog<String>(
    context: context,
    builder: (ctx) => DialogoRegistrarRecogida(
      nombre: nombre,
      pendiente: pendiente,
      sinAplicar: sinAplicar,
    ),
  );
  if (montoTexto == null || !context.mounted) return false;
  final monto =
      double.tryParse(montoTexto.trim().replaceAll(',', '.'));
  if (monto == null || !monto.isFinite || monto <= 0) {
    mostrarSnack(context, 'Monto inválido',
        significado: SignificadoChip.alerta);
    return false;
  }
  try {
    await registrarEntregaEfectivo(
      entrenadorTelegramId: trainerId,
      montoEntregado: monto,
      autorDuenoId: AuthService().telegramId ?? 0,
      permitirAnticipada: true,
    );
  } catch (e) {
    // La excepción va a la bitácora; a la pantalla solo
    // llega el mensaje amable de la casa — nunca el crudo
    // en un flujo de efectivo (regla SL-9/G09-4).
    AppLog.error('ui', 'recogida_fallo', d: '$e');
    if (!context.mounted) return false;
    mostrarSnack(context,
        'No se pudo registrar: ${mensajeErrorAmable(e)}',
        significado: SignificadoChip.error);
    return false;
  }
  if (!context.mounted) return false;
  mostrarSnack(context, 'Recogida registrada (se sincronizará)',
      significado: SignificadoChip.exito);
  return true;
}

/// PURO: el subtítulo de una fila del selector. Quien ya
/// entregó dinero en mano lo dice («Recogido sin
/// aplicar»), aunque su pendiente sea cero: el «Sin
/// pendiente» a secas escondía la recogida ya registrada
/// e invitaba a duplicarla (ARGON-138 P3-A1).
String subtituloOpcionRecogida(double pendiente, double sinAplicar) {
  final sin = sinAplicar > 0.01
      ? 'Recogido sin aplicar: ${fmtMonto(sinAplicar)} CUP'
      : null;
  if (pendiente > 0.01) {
    return sin == null
        ? 'Pendiente: ${fmtMonto(pendiente)} CUP'
        : 'Pendiente: ${fmtMonto(pendiente)} CUP · $sin';
  }
  return sin ?? 'Sin pendiente';
}

/// Selector de entrenador para registrar una recogida sin
/// tarjeta previa: lista el roster COMPLETO (también quien
/// aún no subió ningún pago, con «Sin pendiente»).
class DialogoSelectorRecogida extends StatelessWidget {
  final List<({int telegramId, String nombre, double pendiente})>
      opciones;

  /// «Recogido sin aplicar» por entrenador (telegramId →
  /// monto): la fila de quien ya entregó dinero en mano
  /// lo DICE, en vez de esconderlo tras un «Sin
  /// pendiente» (ARGON-138 P3-A1). Vacío = nadie tiene
  /// exceso (o el llamador no lo cargó).
  final Map<int, double> sinAplicarPorTid;
  const DialogoSelectorRecogida(
      {super.key,
      required this.opciones,
      this.sinAplicarPorTid = const {}});

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: 'Registrar recogida',
      iconoTitulo: Icons.handshake_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Elige el entrenador que te entregó el dinero. '
            'Se puede registrar aunque aún no haya subido '
            'ningún pago: se descuenta solo cuando sincronice.',
            style: AppTexto.metadato,
          ),
          const SizedBox(height: 8),
          for (final o in opciones)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                backgroundColor:
                    AppColores.naranja.withValues(alpha: 0.15),
                child: Text(
                  o.nombre.isNotEmpty
                      ? o.nombre[0].toUpperCase()
                      : '?',
                  style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: AppColores.naranja),
                ),
              ),
              title: Text(o.nombre),
              subtitle: Text(subtituloOpcionRecogida(
                  o.pendiente, sinAplicarPorTid[o.telegramId] ?? 0)),
              onTap: () => Navigator.pop(context, o),
            ),
        ],
      ),
      acciones: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar')),
      ],
    );
  }
}

/// Carga el roster y abre el selector; devuelve la opción
/// elegida o null (cancelado, o roster vacío — con su
/// aviso: sin una primera sync no hay lista de
/// entrenadores en el teléfono).
Future<({int telegramId, String nombre, double pendiente})?>
    mostrarSelectorRecogida(BuildContext context) async {
  // ARGON-138 P3-B1: guarda de rol en el propio helper
  // compartido (defensa en profundidad): la escritura ya
  // se protegía sola y cada pantalla guardaba la puerta,
  // pero el helper cargaba roster y pendientes sin mirar
  // el rol — una puerta futura sin guarda habría ofrecido
  // el flujo entero a un no-dueño.
  if (!AuthService().isOwner) return null;
  final opciones = await cargarOpcionesRecogida();
  if (!context.mounted) return null;
  if (opciones.isEmpty) {
    mostrarSnack(context,
        'Este teléfono aún no conoce a ningún entrenador: '
        'sincroniza una vez para descargar la lista.',
        significado: SignificadoChip.alerta);
    return null;
  }
  final sinAplicar = await recogidoSinAplicarPorEntrenador();
  if (!context.mounted) return null;
  return showDialog<({int telegramId, String nombre, double pendiente})>(
    context: context,
    builder: (ctx) => DialogoSelectorRecogida(
        opciones: opciones, sinAplicarPorTid: sinAplicar),
  );
}

/// Flujo completo «Registrar recogida» desde el roster:
/// selector de entrenador (también quien no debe nada)
/// → diálogo de monto → op C1 con marca anticipada.
/// Devuelve true si la recogida quedó registrada (la
/// pantalla que llama recarga su lista). El candado
/// anti-doble-toque vive en cada pantalla, como en el
/// resto de puertas; la guarda de dueño vive en cada
/// pantalla Y en el propio flujo (ARGON-138 P3-B1). Lo
/// comparten «Pendiente a recoger», la pestaña Caja de
/// Mi Caja y
/// «Caja de hoy»: el caso pendiente = 0 no puede depender
/// de que una sola pantalla lo ofrezca (campo 2026-11-20:
/// en Caja y en Caja de hoy el entrenador sin pendiente
/// no aparecía en ninguna lista y la recogida adelantada
/// no tenía puerta).
Future<bool> registrarRecogidaDesdeRoster(
    BuildContext context) async {
  // ARGON-138 P3-B1: la guarda de rol vive también aquí,
  // en la entrada del flujo completo (ver
  // mostrarSelectorRecogida).
  if (!AuthService().isOwner) return false;
  final opcion = await mostrarSelectorRecogida(context);
  if (opcion == null || !context.mounted) return false;
  // ARGON-138 P3-A1: el diálogo de monto nombra lo que
  // este entrenador ya tiene recogido sin aplicar.
  final sinAplicar =
      (await recogidoSinAplicarPorEntrenador())[opcion.telegramId] ??
          0;
  if (!context.mounted) return false;
  return mostrarRegistrarRecogida(
    context,
    trainerId: opcion.telegramId,
    nombre: opcion.nombre,
    pendiente: opcion.pendiente,
    sinAplicar: sinAplicar,
  );
}

/// Diálogo «Anular recogida» (1.37 H4-B1): confirma con
/// el monto y el entrenador, y avisa de antemano de qué
/// pasa si la recogida ya entró en un cierre (el servidor
/// la rechaza con ese motivo, sin error crudo).
class DialogoAnularRecogida extends StatelessWidget {
  final String nombre;
  final double monto;
  final String fecha;
  const DialogoAnularRecogida({
    super.key,
    required this.nombre,
    required this.monto,
    required this.fecha,
  });

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: 'Anular recogida',
      iconoTitulo: Icons.undo_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Entrenador: $nombre', style: AppTexto.cuerpo),
          Text(
            'Recogida: ${fmtMonto(monto)} CUP'
            '${fecha.isNotEmpty ? ' · $fecha' : ''}',
            style: AppTexto.cuerpo,
          ),
          const SizedBox(height: 8),
          const Text(
            'Si la anulas, ese monto vuelve al pendiente '
            'del entrenador, como si la recogida no se '
            'hubiera hecho. Si la recogida ya entró en un '
            'cierre de caja, el servidor no la anula y te '
            'lo avisa.',
            style: AppTexto.metadato,
          ),
        ],
      ),
      acciones: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, true),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColores.naranja,
            foregroundColor: Colors.white,
          ),
          child: const Text('Anular recogida'),
        ),
      ],
    );
  }
}

/// Flujo completo «Anular recogida» (1.37 H4-B1):
/// confirmación → op en cola (la fila local deja de
/// descontar en el acto) → aviso en lenguaje sencillo.
/// Devuelve true si la anulación quedó registrada.
Future<bool> mostrarAnularRecogida(
  BuildContext context, {
  required Map<String, dynamic> entrega,
  required String nombre,
}) async {
  final monto = (entrega['monto_entregado'] as num?)?.toDouble() ?? 0;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => DialogoAnularRecogida(
      nombre: nombre,
      monto: monto,
      fecha: '${entrega['fecha_habana'] ?? ''}',
    ),
  );
  if (ok != true || !context.mounted) return false;
  try {
    await anularEntregaEfectivo(
      entregaOpUuid: '${entrega['op_uuid']}',
      entrenadorTelegramId: LocalDb.normalizarTelegramId(
              entrega['entrenador_telegram_id']) ??
          0,
      montoEntregado: monto,
      autorDuenoId: AuthService().telegramId ?? 0,
    );
  } catch (e) {
    AppLog.error('ui', 'anulacion_recogida_fallo', d: '$e');
    if (!context.mounted) return false;
    mostrarSnack(context, 'No se pudo anular: ${mensajeErrorAmable(e)}',
        significado: SignificadoChip.error);
    return false;
  }
  if (!context.mounted) return false;
  mostrarSnack(context, 'Recogida anulada (se sincronizará)',
      significado: SignificadoChip.exito);
  return true;
}
